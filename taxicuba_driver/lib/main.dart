import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sms_autofill/sms_autofill.dart';

import 'api.dart';
import 'actualizacion.dart';
import 'gps.dart';
import 'telefono.dart';
import 'servicio.dart';
import 'sistema.dart';
import 'splash.dart';

// Distancia en metros entre dos puntos (Haversine).
double distM(LatLng a, LatLng b) {
  const R = 6371000.0;
  final dLat = (b.latitude - a.latitude) * pi / 180;
  final dLng = (b.longitude - a.longitude) * pi / 180;
  final la1 = a.latitude * pi / 180, la2 = b.latitude * pi / 180;
  final h = (sin(dLat / 2) * sin(dLat / 2)) + (cos(la1) * cos(la2) * sin(dLng / 2) * sin(dLng / 2));
  return 2 * R * asin(sqrt(h));
}

// Identidad TaxiXpress
class CM {
  static const navy = Color(0xFF0A1E3C);
  static const navyLight = Color(0xFF14305C);
  static const gold = Color(0xFFFFC107);
}

// Límites de Cuba: restringe el mapa para que no se pueda salir del país.
final _cubaLatLngBounds = ml.LatLngBounds(
  southwest: const ml.LatLng(19.60, -85.10), // suroeste
  northeast: const ml.LatLng(23.50, -73.85), // noreste
);

// Reintenta una operación de red (conexiones lentas/inestables, típicas de Cuba).
bool _esErrorRed(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('socketexception') || s.contains('timeoutexception') ||
      s.contains('clientexception') || s.contains('timed out') ||
      s.contains('failed host lookup') || s.contains('connection') ||
      s.contains('network');
}

Future<T> _conReintentos<T>(Future<T> Function() fn, {int veces = 3}) async {
  Object? last;
  for (var i = 0; i < veces; i++) {
    try {
      return await fn();
    } catch (e) {
      last = e;
      if (i == veces - 1 || !_esErrorRed(e)) rethrow;
      await Future.delayed(Duration(milliseconds: 500 * (i + 1)));
    }
  }
  throw last!;
}

void main() {
  // TextureView en vez de SurfaceView: evita el parpadeo negro del mapa
  // al cambiar de pantalla.
  ml.MapLibreMap.useHybridComposition = true;
  runApp(const ChoferApp());
}

class ChoferApp extends StatelessWidget {
  const ChoferApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaxiXpress Conductores',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.green),
      home: const PantallaCarga(
        child: VigilanteVersion(app: 'chofer', child: PuertaChofer()),
      ),
    );
  }
}

class PuertaChofer extends StatefulWidget {
  const PuertaChofer({super.key});
  @override
  State<PuertaChofer> createState() => _PuertaChoferState();
}

// Datos del registro de chofer (compartidos entre las secciones)
class RegistroChofer {
  String? fotoPerfil, licFrente, licAtras, fotoCarro, fotoMatricula;
  String? categoria; // moto | triciclo | auto | confort
  final nombre = TextEditingController();
  final tel = TextEditingController(text: '+53');
  final clave = TextEditingController();
  final clave2 = TextEditingController();
  final marca = TextEditingController();
  final modelo = TextEditingController();
  final color = TextEditingController();
  final chapa = TextEditingController();
}

// Normaliza el teléfono a +53XXXXXXXX (evita fallos por formato al entrar/registrar).
String telLimpio(String entrada) {
  var d = entrada.replaceAll(RegExp(r'\D'), '');
  while (d.startsWith('53') && d.length > 8) { d = d.substring(2); }
  if (d.startsWith('0') && d.length == 9) d = d.substring(1);
  return d.length >= 6 ? '+53$d' : entrada.trim();
}

Future<String?> elegirImagen() async {
  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, imageQuality: 82);
  return f?.path;
}

class CajaFoto extends StatelessWidget {
  final String etiqueta;
  final String? path;
  final IconData icono;
  final VoidCallback onTap;
  const CajaFoto({super.key, required this.etiqueta, required this.path, required this.icono, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final listo = path != null;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 130,
        decoration: BoxDecoration(
          color: listo ? null : const Color(0xFFF1F5F9),
          border: Border.all(color: listo ? Colors.green : Colors.grey.shade300, width: listo ? 2 : 1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: listo
          ? ClipRRect(borderRadius: BorderRadius.circular(13),
              child: Stack(children: [
                Image.file(File(path!), fit: BoxFit.cover, width: double.infinity, height: 130),
                Positioned(right: 6, top: 6, child: Container(padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle),
                  child: const Icon(Icons.check, color: Colors.white, size: 15))),
              ]))
          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icono, color: Colors.grey, size: 30),
              const SizedBox(height: 6),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(etiqueta, style: const TextStyle(fontSize: 12.5, color: Colors.grey), textAlign: TextAlign.center)),
            ]),
      ));
  }
}

class _PuertaChoferState extends State<PuertaChofer> with CodeAutoFill {
  bool logueado = false, esRegistro = true, enviado = false;
  bool mostrarEstado = false;
  bool enviando = false, validando = true;
  bool verClave = false;
  final reg = RegistroChofer();
  String rechazoCampo = ''; // campo específico que debe corregir (rechazo parcial)
  bool enviandoOtp = false;
  bool pasoCodigo = false;      // mostrando la pantalla del código (sin ventana modal)
  int segReenvio = 0;           // segundos para poder reenviar el código
  Timer? _timerReenvio;
  final codigoC = TextEditingController();
  final loginTelC = TextEditingController(text: '+53');
  final loginClaveC = TextEditingController();

  @override
  void initState() {
    super.initState();
    ApiChofer.cargarProvincia().then((_) => ApiChofer.cargarToken()).then((_) async {
      if (ApiChofer.token != null) {
        final prefs = await SharedPreferences.getInstance();
        final cache = prefs.getBool('chofer_aprobado');
        // Con aprobación cacheada entramos al instante (offline-first):
        // no dependemos de la red para abrir en Cuba.
        if (cache == true) {
          ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
          if (mounted) setState(() { logueado = true; validando = false; });
          _validarEnSegundoPlano();
          return;
        }
        // Primera vez: consultamos (con reintentos por red lenta).
        try {
          final p = await _conReintentos(() => ApiChofer.perfil());
          final d = p['driver'];
          final aprob = (d != null && (d['aprobado'] ?? 0) == 1);
          await prefs.setBool('chofer_aprobado', aprob);
          if (aprob) {
            ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
            setState(() { logueado = true; validando = false; });
          } else {
            setState(() { mostrarEstado = true; validando = false; });
          }
          return;
        } catch (e) {
          // Si falló por red (no por token inválido), no cerramos sesión:
          // dejamos entrar y validamos cuando haya conexión.
          if (_esErrorRed(e)) {
            ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
            if (mounted) setState(() { logueado = true; validando = false; });
            _validarEnSegundoPlano();
            return;
          }
          await ApiChofer.borrarSesion();
        }
      }
      setState(() => validando = false);
    });
  }

  // Comprueba en segundo plano que el token siga válido. Si el servidor dice
  // que NO vale (401/403), ahí sí cerramos la sesión.
  Future<void> _validarEnSegundoPlano() async {
    final est = await ApiChofer.estadoSesion();
    if (est == 'invalida') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('chofer_aprobado');
      await ApiChofer.borrarSesion();
      if (mounted) setState(() { logueado = false; });
    }
  }

  @override
  void dispose() {
    _timerReenvio?.cancel();
    try { cancel(); } catch (_) {}
    try { unregisterListener(); } catch (_) {}
    super.dispose();
  }

  // El SMS Retriever avisa cuando llega el código: lo rellenamos solo.
  @override
  void codeUpdated() {
    if (!mounted) return;
    setState(() { if (code != null && code!.isNotEmpty) codigoC.text = code!; });
  }

  Future<String> _hashApp() async {
    try { return await SmsAutoFill().getAppSignature; } catch (_) { return ''; }
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  // Valida todo y envía la solicitud directamente (sin SMS).
  Future<void> verificarCuenta() async {
    final faltan = <String>[];
    if (reg.nombre.text.trim().isEmpty) faltan.add('nombre');
    if (reg.tel.text.trim().length < 8) faltan.add('teléfono');
    if (reg.clave.text.trim().length < 6) faltan.add('contraseña (mínimo 6)');
    if (reg.clave2.text.trim().isEmpty) faltan.add('confirmar contraseña');
    if (reg.categoria == null) faltan.add('tipo de vehículo');
    if (reg.marca.text.trim().isEmpty) faltan.add('marca');
    if (reg.modelo.text.trim().isEmpty) faltan.add('modelo');
    if (reg.chapa.text.trim().isEmpty) faltan.add('matrícula');
    if (faltan.isNotEmpty) { _snack('Falta completar: ${faltan.join(', ')}'); return; }
    if (reg.clave.text != reg.clave2.text) { _snack('Las contraseñas no coinciden'); return; }
    final faltanFotos = <String>[];
    if (reg.fotoPerfil == null) faltanFotos.add('foto de perfil');
    if (reg.licFrente == null) faltanFotos.add('licencia (frente)');
    if (reg.licAtras == null) faltanFotos.add('licencia (atrás)');
    if (reg.fotoCarro == null) faltanFotos.add('foto del vehículo');
    if (reg.fotoMatricula == null) faltanFotos.add('foto de la matrícula');
    if (faltanFotos.isNotEmpty) { _snack('Falta subir: ${faltanFotos.join(', ')}'); return; }

    await enviarSolicitud();
  }

  // Muestra el paso del código EN LA MISMA PANTALLA (sin ventana que se pueda cerrar).
  void _irACodigo() {
    codigoC.clear();
    setState(() => pasoCodigo = true);
    _iniciarContador();
  }

  void _iniciarContador() {
    _timerReenvio?.cancel();
    setState(() => segReenvio = 180);
    _timerReenvio = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() { if (segReenvio > 0) segReenvio--; });
      if (segReenvio <= 0) t.cancel();
    });
  }

  Future<void> _reenviarCodigo() async {
    if (segReenvio > 0 || enviandoOtp) return;
    setState(() => enviandoOtp = true);
    try {
      listenForCode();
      await ApiChofer.enviarOtp(telLimpio(reg.tel.text), hash: await _hashApp());
      _snack('Código reenviado');
      _iniciarContador();
    } catch (e) {
      _snack('No se pudo reenviar: $e');
    }
    if (mounted) setState(() => enviandoOtp = false);
  }

  Future<void> _verificarCodigo() async {
    final codigo = codigoC.text.trim();
    if (codigo.length < 4) { _snack('Escribe el código que llegó por SMS'); return; }
    setState(() => enviando = true);
    try {
      await ApiChofer.verificarOtp(telLimpio(reg.tel.text), codigo);
      _timerReenvio?.cancel();
      if (mounted) setState(() { pasoCodigo = false; enviando = false; });
      await enviarSolicitud();
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      _snack('$e');
    }
  }

  Future<void> enviarSolicitud() async {
    // Si hay un rechazo con campo específico, solo se exige ese campo
    final soloCampo = rechazoCampo.isNotEmpty ? rechazoCampo : null;
    if (soloCampo != null) {
      // Reenvío parcial: solo validar el campo rechazado
      String? error;
      if (soloCampo == 'foto_perfil' && reg.fotoPerfil == null) error = 'Debes subir la foto de perfil corregida';
      else if (soloCampo == 'licencia_frente' && reg.licFrente == null) error = 'Debes subir la licencia (frente) corregida';
      else if (soloCampo == 'licencia_atras' && reg.licAtras == null) error = 'Debes subir la licencia (atrás) corregida';
      else if (soloCampo == 'foto_carro' && reg.fotoCarro == null) error = 'Debes subir la foto del vehículo corregida';
      else if (soloCampo == 'foto_matricula' && reg.fotoMatricula == null) error = 'Debes subir la foto de la matrícula corregida';
      else if (soloCampo == 'nombre' && reg.nombre.text.trim().isEmpty) error = 'Debes escribir tu nombre';
      else if (soloCampo == 'marca' && reg.marca.text.trim().isEmpty) error = 'Debes escribir la marca';
      else if (soloCampo == 'modelo' && reg.modelo.text.trim().isEmpty) error = 'Debes escribir el modelo';
      else if (soloCampo == 'chapa' && reg.chapa.text.trim().isEmpty) error = 'Debes escribir la matrícula';
      else if (soloCampo == 'color' && reg.color.text.trim().isEmpty) error = 'Debes escribir el color';
      if (error != null) { _snack(error); return; }
      if (reg.tel.text.trim().length < 8) { _snack('Falta el teléfono'); return; }
    } else {
      // Registro completo: validar todo
      final faltanDatos = <String>[];
      if (reg.nombre.text.trim().isEmpty) faltanDatos.add('nombre');
      if (reg.tel.text.trim().length < 8) faltanDatos.add('teléfono');
      if (reg.clave.text.trim().length < 6) faltanDatos.add('contraseña (mínimo 6)');
      if (reg.clave2.text.trim().isEmpty) faltanDatos.add('confirmar contraseña');
      if (reg.categoria == null) faltanDatos.add('tipo de vehículo');
      if (reg.marca.text.trim().isEmpty) faltanDatos.add('marca');
      if (reg.modelo.text.trim().isEmpty) faltanDatos.add('modelo');
      if (reg.chapa.text.trim().isEmpty) faltanDatos.add('matrícula');
      if (faltanDatos.isNotEmpty) {
        _snack('Falta completar: ${faltanDatos.join(', ')}');
        return;
      }
      if (reg.clave.text != reg.clave2.text) {
        _snack('Las contraseñas no coinciden');
        return;
      }
      final faltanFotos = <String>[];
      if (reg.fotoPerfil == null) faltanFotos.add('foto de perfil');
      if (reg.licFrente == null) faltanFotos.add('licencia (frente)');
      if (reg.licAtras == null) faltanFotos.add('licencia (atrás)');
      if (reg.fotoCarro == null) faltanFotos.add('foto del vehículo');
      if (reg.fotoMatricula == null) faltanFotos.add('foto de la matrícula');
      if (faltanFotos.isNotEmpty) {
        _snack('Falta subir: ${faltanFotos.join(', ')}');
        return;
      }
    }
    setState(() => enviando = true);
    try {
      final j = await ApiChofer.solicitud(
        nombre: reg.nombre.text.trim(), telefono: telLimpio(reg.tel.text),
        marca: reg.marca.text.trim(), modelo: reg.modelo.text.trim(), color: reg.color.text.trim(),
        chapa: reg.chapa.text.trim(), clave: reg.clave.text.trim(),
        categoria: reg.categoria ?? 'auto',
        fotoPerfil: reg.fotoPerfil, licFrente: reg.licFrente,
        licAtras: reg.licAtras, fotoCarro: reg.fotoCarro, fotoMatricula: reg.fotoMatricula);
      final t = (j['token'] ?? '').toString();
      if (t.isNotEmpty) {
        await ApiChofer.guardarToken(t);
        ServicioChofer.iniciar(t, ApiChofer.base);
      }
      rechazoCampo = ''; // limpiar después de enviar
      setState(() { enviado = true; mostrarEstado = true; });
    } catch (e) {
      if (mounted) _snack('Error: $e');
    }
    setState(() => enviando = false);
  }

  Future<void> entrar() async {
    try {
      final j = await _conReintentos(
          () => ApiChofer.login(telLimpio(loginTelC.text), loginClaveC.text));
      if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
      final aprob = j['aprobado'] == true;
      rechazoCampo = (j['rechazo_campo'] ?? '').toString();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('chofer_aprobado', aprob);
      if (aprob) {
        setState(() => logueado = true);
      } else {
        setState(() => mostrarEstado = true);
      }
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (validando) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (logueado) return const PantallaChofer();
    if (mostrarEstado) {
      return PantallaEstado(
        onAprobado: () => setState(() { logueado = true; mostrarEstado = false; }),
        onCorregir: () async {
          // Ir a la pestaña Registro y pre-llenar con los datos actuales
          try {
            final d = await ApiChofer.misDatos();
            reg.nombre.text = (d['nombre'] ?? '').toString();
            reg.tel.text = (d['telefono'] ?? '+53').toString();
            reg.marca.text = (d['marca'] ?? '').toString();
            reg.modelo.text = (d['modelo'] ?? '').toString();
            reg.color.text = (d['color'] ?? '').toString();
            reg.chapa.text = (d['chapa'] ?? '').toString();
            reg.categoria = (d['categoria'] ?? 'auto').toString();
            // Las fotos existentes se muestran como "ya subidas" (no se repiten)
            // No pre-cargamos las fotos porque son archivos locales; el chofer solo sube la nueva
          } catch (_) {}
          if (mounted) setState(() { esRegistro = true; mostrarEstado = false; enviado = false; });
        },
        onSalir: () async {
          await ServicioChofer.detener();
          (await SharedPreferences.getInstance()).remove('chofer_aprobado');
          await ApiChofer.borrarSesion();
          if (mounted) setState(() { mostrarEstado = false; enviado = false; esRegistro = false; });
        },
      );
    }
    return Scaffold(
      backgroundColor: CM.navy,
      body: SafeArea(
        child: Column(children: [
          _cabecera(),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _contenido()),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _cabecera() => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 26),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              colors: [CM.navyLight, CM.navy], begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: Column(children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
                color: CM.gold,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 4))]),
            child: const Icon(Icons.local_taxi, color: CM.navy, size: 34),
          ),
          const SizedBox(height: 12),
          const Text('TaxiXpress',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: .5)),
          const SizedBox(height: 2),
          const Text('Conductores', style: TextStyle(color: CM.gold, fontSize: 13, fontWeight: FontWeight.w600)),
        ]),
      );

  // Paso del código (misma pantalla, sin ventana modal).
  List<Widget> _contenidoCodigo() {
    return [
      Row(children: [
        IconButton(
          onPressed: enviando ? null : () { _timerReenvio?.cancel(); setState(() => pasoCodigo = false); },
          icon: const Icon(Icons.arrow_back),
          color: CM.navy, padding: EdgeInsets.zero, constraints: const BoxConstraints(), tooltip: 'Volver'),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Verifica tu teléfono',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: CM.navy)),
          const SizedBox(height: 2),
          Text('Escribe el código que enviamos a ${reg.tel.text.trim()}',
              style: TextStyle(color: Colors.grey[600], fontSize: 13)),
        ])),
      ]),
      const SizedBox(height: 22),
      TextField(
        controller: codigoC,
        autofocus: true,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        maxLength: 6,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.bold),
        decoration: InputDecoration(
          counterText: '',
          hintText: '______',
          filled: true,
          fillColor: const Color(0xFFF3F5F9),
          contentPadding: const EdgeInsets.symmetric(vertical: 18),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: CM.navy, width: 1.6)),
        ),
      ),
      const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Esperando para autocompletar el código',
              style: TextStyle(color: Colors.grey, fontSize: 12.5), textAlign: TextAlign.center)),
      const SizedBox(height: 20),
      _boton('VERIFICAR', _verificarCodigo, icono: Icons.check_circle),
      const SizedBox(height: 10),
      Center(
        child: segReenvio > 0
            ? Text('Reenviar código en ${(segReenvio ~/ 60)}:${(segReenvio % 60).toString().padLeft(2, '0')}',
                style: TextStyle(color: Colors.grey[600], fontWeight: FontWeight.w600))
            : TextButton(
                onPressed: enviandoOtp ? null : _reenviarCodigo,
                child: const Text('Reenviar código',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy))),
      ),
    ];
  }

  List<Widget> _contenido() {
    if (esRegistro && pasoCodigo) return _contenidoCodigo();
    final l = <Widget>[];
    l.add(Row(children: [
      if (esRegistro)
        IconButton(
          onPressed: enviando ? null : () => setState(() => esRegistro = false),
          icon: const Icon(Icons.arrow_back),
          color: CM.navy,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          tooltip: 'Volver',
        ),
      if (esRegistro) const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(esRegistro ? 'Solicita tu cuenta de chofer' : 'Entrar',
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: CM.navy)),
          const SizedBox(height: 2),
          Text(
              esRegistro
                  ? 'Completa tus datos, sube tus documentos y los de tu vehículo.'
                  : 'Entra con tu teléfono y contraseña',
              style: TextStyle(color: Colors.grey[600], fontSize: 13)),
        ]),
      ),
    ]));
    l.add(const SizedBox(height: 16));
    l.add(_provincia());
    l.add(const SizedBox(height: 16));

    if (!esRegistro) {
      l.add(_input(loginTelC, 'Teléfono +53...', Icons.phone, tipo: TextInputType.phone));
      l.add(const SizedBox(height: 12));
      l.add(_input(loginClaveC, 'Contraseña', Icons.lock, oculto: true));
      l.add(const SizedBox(height: 22));
      l.add(_boton('ENTRAR', entrar));
      l.add(const SizedBox(height: 4));
      l.add(_link('¿No tienes cuenta? Regístrate como conductor',
          () => setState(() { esRegistro = true; enviado = false; }), negrita: true));
    } else {
      // ---- Foto de perfil ----
      l.add(Center(
          child: InkWell(
              onTap: () async {
                final p = await elegirImagen();
                if (p != null) setState(() => reg.fotoPerfil = p);
              },
              child: Column(children: [
                CircleAvatar(
                    radius: 46,
                    backgroundImage: reg.fotoPerfil != null ? FileImage(File(reg.fotoPerfil!)) : null,
                    child: reg.fotoPerfil == null ? const Icon(Icons.person, size: 42, color: Colors.grey) : null),
                const SizedBox(height: 4),
                Text(reg.fotoPerfil == null ? 'Foto de perfil *' : 'Cambiar foto',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
              ]))));
      l.add(const SizedBox(height: 16));
      l.add(_input(reg.nombre, 'Nombre completo *', Icons.person));
      l.add(const SizedBox(height: 12));
      l.add(_input(reg.tel, 'Teléfono +53 *', Icons.phone, tipo: TextInputType.phone));
      l.add(const SizedBox(height: 12));
      l.add(_input(reg.clave, 'Contraseña (mínimo 6) *', Icons.lock,
          oculto: true, onChanged: (_) => setState(() {})));
      l.add(const SizedBox(height: 12));
      l.add(_input(reg.clave2, 'Confirmar contraseña *', Icons.lock_outline,
          oculto: true, ojo: false, onChanged: (_) => setState(() {})));
      if (reg.clave2.text.isNotEmpty && reg.clave.text != reg.clave2.text) {
        l.add(const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Las contraseñas no coinciden', style: TextStyle(color: Colors.red, fontSize: 12.5))));
      }
      l.add(const SizedBox(height: 16));
      // ---- Sección: Documentos ----
      l.add(_seccion(
        titulo: 'Documentos',
        subtitulo: 'Licencia de conducción (frente y atrás)',
        completo: reg.licFrente != null && reg.licAtras != null,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => DocumentosChofer(reg: reg, onCambio: () => setState(() {})))),
      ));
      l.add(const SizedBox(height: 10));
      // ---- Sección: Vehículo ----
      l.add(_seccion(
        titulo: 'Datos del vehículo',
        subtitulo: 'Tipo, marca, modelo, color, matrícula y fotos',
        completo: reg.categoria != null &&
            reg.marca.text.trim().isNotEmpty &&
            reg.modelo.text.trim().isNotEmpty &&
            reg.chapa.text.trim().isNotEmpty &&
            reg.fotoCarro != null &&
            reg.fotoMatricula != null,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => VehiculoChofer(reg: reg, onCambio: () => setState(() {})))),
      ));
      l.add(const SizedBox(height: 18));
      l.add(_boton('VERIFICAR CUENTA', verificarCuenta, icono: Icons.verified_user));
      l.add(const SizedBox(height: 6));
      l.add(const Text('Al verificar, te enviamos un código por SMS para confirmar tu teléfono.',
          style: TextStyle(color: Colors.grey, fontSize: 12), textAlign: TextAlign.center));
      l.add(const SizedBox(height: 4));
      l.add(_link('¿Ya tienes cuenta? Entra',
          () => setState(() { esRegistro = false; enviado = false; })));
    }
    return l;
  }

  // ---- Estilos reutilizables ----
  Widget _input(TextEditingController c, String label, IconData icon,
      {bool oculto = false, TextInputType? tipo, bool ojo = true, ValueChanged<String>? onChanged}) {
    return TextField(
      controller: c,
      obscureText: oculto && !verClave,
      keyboardType: tipo,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20, color: CM.navy),
        filled: true,
        fillColor: const Color(0xFFF3F5F9),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: CM.navy, width: 1.6)),
        suffixIcon: (oculto && ojo)
            ? IconButton(
                icon: Icon(verClave ? Icons.visibility_off : Icons.visibility, size: 20),
                onPressed: () => setState(() => verClave = !verClave))
            : null,
      ),
    );
  }

  Widget _boton(String txt, VoidCallback? fn, {IconData? icono}) => SizedBox(
        width: double.infinity,
        height: 54,
        child: ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: CM.navy,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: (enviando || enviandoOtp) ? null : fn,
            child: (enviando || enviandoOtp)
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    if (icono != null) ...[Icon(icono, size: 20), const SizedBox(width: 8)],
                    Text(txt, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: .4)),
                  ])),
      );

  Widget _provincia() => Container(
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE3E8F0))),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(children: [
          const Icon(Icons.location_on_outlined, size: 20, color: CM.navy),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<Provincia>(
                value: ApiChofer.provincia,
                isExpanded: true,
                icon: const Icon(Icons.keyboard_arrow_down),
                items: provincias.map((p) => DropdownMenuItem(value: p, child: Text(p.nombre))).toList(),
                onChanged: (p) { if (p != null) ApiChofer.elegirProvincia(p).then((_) => setState(() {})); },
              ),
            ),
          ),
        ]),
      );

  Widget _link(String txt, VoidCallback fn, {bool negrita = false}) => TextButton(
        onPressed: (enviando || enviandoOtp) ? null : fn,
        child: Text(txt,
            textAlign: TextAlign.center,
            style: TextStyle(color: CM.navy, fontSize: 13.5, fontWeight: negrita ? FontWeight.bold : FontWeight.w500)),
      );

  Widget _seccion({required String titulo, required String subtitulo, required bool completo, required VoidCallback onTap}) {
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(14),
      child: Container(padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          border: Border.all(color: completo ? Colors.green : Colors.grey.shade300, width: completo ? 2 : 1),
          borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(completo ? Icons.check_circle : Icons.radio_button_unchecked,
              color: completo ? Colors.green : Colors.grey),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: CM.navy)),
            Text(subtitulo, style: const TextStyle(color: Colors.grey, fontSize: 12.5)),
          ])),
          const Icon(Icons.chevron_right, color: CM.navy),
        ])));
  }
}

// -------- Estado de la solicitud (pendiente / rechazado) --------
class PantallaEstado extends StatefulWidget {
  final VoidCallback onAprobado;
  final Future<void> Function() onSalir;
  final VoidCallback? onCorregir; // ir a la pestaña Registro para corregir
  const PantallaEstado({super.key, required this.onAprobado, required this.onSalir, this.onCorregir});
  @override
  State<PantallaEstado> createState() => _PantallaEstadoState();
}

class _PantallaEstadoState extends State<PantallaEstado> {
  Timer? timer;
  bool cargando = true;
  bool rechazado = false;
  String motivo = '';
  String nombre = '';
  String campoRechazado = '';

  // Labels legibles para cada campo
  static const _campoLabels = {
    'foto_perfil': '📷 Foto de perfil',
    'licencia_frente': '🪪 Licencia (frente)',
    'licencia_atras': '🪪 Licencia (atrás)',
    'foto_carro': '🚗 Foto del vehículo',
    'foto_matricula': '🔖 Foto de la matrícula',
    'nombre': '👤 Nombre',
    'marca': '🏷️ Marca del vehículo',
    'modelo': '🏷️ Modelo del vehículo',
    'chapa': '🔖 Matrícula',
    'color': '🎨 Color',
  };

  @override
  void initState() {
    super.initState();
    _revisar();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _revisar());
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  Future<void> _revisar() async {
    try {
      final e = await ApiChofer.miEstado();
      if (!mounted) return;
      setState(() {
        cargando = false;
        rechazado = e['rechazado'] == true;
        motivo = (e['motivo'] ?? '').toString();
        nombre = (e['nombre'] ?? '').toString();
        campoRechazado = (e['rechazo_campo'] ?? '').toString();
      });
      if (e['aprobado'] == true) {
        timer?.cancel();
        if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
        widget.onAprobado();
      }
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labelCampo = _campoLabels[campoRechazado] ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('TaxiXpress Conductores'),
          backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (cargando)
            const CircularProgressIndicator()
          else if (rechazado) ...[
            const Icon(Icons.cancel, color: Colors.red, size: 72),
            const SizedBox(height: 14),
            const Text('Solicitud rechazada',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.red)),
            const SizedBox(height: 10),
            // Campo específico a corregir
            if (labelCampo.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.orange)),
                child: Column(children: [
                  const Text('Debes corregir:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 4),
                  Text(labelCampo, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ])),
            if (motivo.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                child: Text(motivo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15))),
            const SizedBox(height: 12),
            Text(
              labelCampo.isNotEmpty
                ? 'Solo necesitas corregir $labelCampo. El resto de tus datos se mantiene.'
                : 'Corrige lo indicado y vuelve a enviar tu solicitud desde la pestaña Registro.',
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
            // Botón directo para ir a corregir
            if (labelCampo.isNotEmpty && widget.onCorregir != null) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: widget.onCorregir,
                style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12)),
                icon: const Icon(Icons.edit),
                label: const Text('Corregir ahora', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            ],
          ] else ...[
            const SizedBox(width: 56, height: 56, child: CircularProgressIndicator()),
            const SizedBox(height: 20),
            Text(nombre.isEmpty ? '¡Solicitud enviada!' : '¡Solicitud enviada, $nombre!',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            const Text('Estamos revisando tus documentos. En cuanto el administrador te apruebe, te avisamos aquí y con una notificación.',
                textAlign: TextAlign.center),
            const SizedBox(height: 10),
            const Text('Puedes cerrar la app: te avisaremos igual.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, fontSize: 12.5)),
          ],
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: _revisar,
            icon: const Icon(Icons.refresh),
            label: const Text('Comprobar ahora')),
          TextButton(
            onPressed: () => widget.onSalir(),
            child: const Text('Cerrar sesión', style: TextStyle(color: Colors.red))),
        ]),
      )),
    );
  }
}

// ---- Sección Documentos (licencia frente y atrás) ----
class DocumentosChofer extends StatefulWidget {
  final RegistroChofer reg;
  final VoidCallback onCambio;
  const DocumentosChofer({super.key, required this.reg, required this.onCambio});
  @override
  State<DocumentosChofer> createState() => _DocumentosChoferState();
}

class _DocumentosChoferState extends State<DocumentosChofer> {
  @override
  Widget build(BuildContext context) {
    final r = widget.reg;
    return Scaffold(
      appBar: AppBar(title: const Text('Documentos'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Licencia de conducción', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 4),
        const Text('Sube una foto de la cara frontal y otra de la cara posterior de tu licencia.',
            style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 18),
        CajaFoto(etiqueta: 'Licencia — Frente', path: r.licFrente, icono: Icons.badge_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.licFrente = p); widget.onCambio(); }
          }),
        const SizedBox(height: 14),
        CajaFoto(etiqueta: 'Licencia — Atrás', path: r.licAtras, icono: Icons.badge_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.licAtras = p); widget.onCambio(); }
          }),
        const SizedBox(height: 22),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(14)),
          onPressed: () => Navigator.pop(context),
          child: const Text('LISTO', style: TextStyle(fontWeight: FontWeight.bold)))),
      ]),
    );
  }
}

// ---- Sección Vehículo (marca, modelo, color, matrícula y foto) ----
class VehiculoChofer extends StatefulWidget {
  final RegistroChofer reg;
  final VoidCallback onCambio;
  const VehiculoChofer({super.key, required this.reg, required this.onCambio});
  @override
  State<VehiculoChofer> createState() => _VehiculoChoferState();
}

class _VehiculoChoferState extends State<VehiculoChofer> {
  List<(String, String, String)> _tipos() => const [
    ('moto', 'assets/veh_moto.png', 'Moto'),
    ('triciclo', 'assets/veh_triciclo.png', 'Triciclo'),
    ('auto', 'assets/veh_auto.png', 'Auto'),
    ('confort', 'assets/veh_confort.png', 'Confort'),
  ];

  @override
  Widget build(BuildContext context) {
    final r = widget.reg;
    return Scaffold(
      appBar: AppBar(title: const Text('Datos del vehículo'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('¿Con qué vehículo vas a trabajar?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 4),
        const Text('Solo te llegarán solicitudes del tipo que elijas.', style: TextStyle(color: Colors.grey, fontSize: 12.5)),
        const SizedBox(height: 10),
        Row(children: _tipos().map((t) {
          final sel = r.categoria == t.$1;
          return Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: InkWell(
              onTap: () { setState(() => r.categoria = t.$1); widget.onCambio(); },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: sel ? CM.gold : const Color(0xFFF1F5F9),
                  border: Border.all(color: sel ? CM.gold : Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  Image.asset(t.$2, width: 44, height: 44, fit: BoxFit.contain),
                  const SizedBox(height: 2),
                  Text(t.$3, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: CM.navy)),
                ]),
              ),
            )));
        }).toList()),
        const SizedBox(height: 18),
        const Text('Información del vehículo', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 14),
        TextField(controller: r.marca, decoration: const InputDecoration(labelText: 'Marca *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 10),
        TextField(controller: r.modelo, decoration: const InputDecoration(labelText: 'Modelo *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 10),
        TextField(controller: r.color, decoration: const InputDecoration(labelText: 'Color', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: r.chapa, decoration: const InputDecoration(labelText: 'Matrícula *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 14),
        CajaFoto(etiqueta: 'Foto del vehículo', path: r.fotoCarro, icono: Icons.directions_car,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.fotoCarro = p); widget.onCambio(); }
          }),
        const SizedBox(height: 10),
        CajaFoto(etiqueta: 'Foto de la matrícula * (que se lea bien)', path: r.fotoMatricula, icono: Icons.confirmation_number_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.fotoMatricula = p); widget.onCambio(); }
          }),
        const SizedBox(height: 22),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(14)),
          onPressed: () => Navigator.pop(context),
          child: const Text('LISTO', style: TextStyle(fontWeight: FontWeight.bold)))),
      ]),
    );
  }
}

class Viaje {
  final int id;
  final String cliente;
  final String telefono;
  final LatLng origen;
  String origenTxt;
  final LatLng destino;
  String destinoTxt;
  final double km;
  final double precio;
  final double min;
  final String vehiculo;
  final String pago;
  final int pasajeros;
  final bool mascotas;
  final bool equipaje;
  final List<String> paradas;
  final List<LatLng> paradasPos;
  final double? tarifaFijaUsd; // precio fijo en USD (aeropuerto/interprovincial)
  final String? tarifaFijaNombre;
  final double? base;
  final double? precioKm;
  final double? recargoLluvia;
  int miOferta; // 0 = no me he ofrecido; >0 = ya me ofrecí (esperando al cliente)
  Viaje({required this.id, required this.cliente, required this.telefono,
    required this.origen, required this.origenTxt, required this.destino,
    required this.destinoTxt, required this.km, required this.precio, required this.min,
    this.vehiculo = 'auto', this.pago = 'efectivo',
    this.pasajeros = 1, this.mascotas = false, this.equipaje = false,
    this.paradas = const [], this.paradasPos = const [],
    this.tarifaFijaUsd, this.tarifaFijaNombre, this.base, this.precioKm, this.recargoLluvia, this.miOferta = 0});
  bool get esFijo => tarifaFijaUsd != null && tarifaFijaUsd! > 0;
}

class PantallaChofer extends StatefulWidget {
  const PantallaChofer({super.key});
  @override
  State<PantallaChofer> createState() => _PantallaChoferState();
}

class _PantallaChoferState extends State<PantallaChofer> {
  bool online = true; // conectado = listo para recibir viajes
  ml.MapLibreMapController? _mlCtrl; // un solo mapa (menos memoria)
  LatLng miPos = ApiChofer.provincia.centro;
  List<Viaje> solicitudes = [];
  Viaje? viajeActivo;
  String faseViaje = ''; // aceptado, llegado, encurso
  List<LatLng> ruta = [];
  List<Map<String, dynamic>> historial = [];
  double gananciasHoy = 0;
  bool cargando = false;
  bool sinConexion = false;
  bool ayudaActiva = false;
  Map<String, dynamic>? miAyuda; // mi ayuda/emergencia activa
  List<Map<String, dynamic>> ayudas = []; // ayudas de otros choferes
  double saldo = 0, saldoMin = 500;
  int noLeidas = 0;
  String? _miFoto;
  Timer? timerPos;
  Timer? timerChequeo;
  Timer? timerRuta;
  Timer? timerSolicitudes;
  bool hayReservas = false; // hay reservas disponibles (para el punto rojo)
  StreamSubscription<(LatLng, double, double)>? _subPos;
  StreamSubscription<double>? _subRumbo;

  Future<void> _cargarBilletera() async {
    try {
      final b = await ApiChofer.billetera();
      if (!mounted) return;
      setState(() {
        saldo = (b['saldo'] as num?)?.toDouble() ?? 0;
        saldoMin = (b['saldo_minimo'] as num?)?.toDouble() ?? 500;
      });
    } catch (_) {}
  }

  Future<void> _cargarFoto() async {
    try {
      final p = await ApiChofer.perfil();
      final d = p['driver'];
      final f = (d?['foto'] ?? '').toString();
      if (!mounted) return;
      setState(() => _miFoto = f.isEmpty ? null : (f.startsWith('http') ? f : ApiChofer.base + f));
    } catch (_) {}
  }

  Future<void> _cargarNotificaciones() async {
    try {
      final r = await ApiChofer.notificaciones();
      final n = (r['no_leidas'] as num?)?.toInt() ?? 0;
      if (mounted && n != noLeidas) setState(() => noLeidas = n);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _arranqueUbicacion();
    _cargar();
    _cargarBilletera();
    _cargarFoto();
    _cargarNotificaciones();
    // Sin WebSockets: refrescamos la lista de solicitudes cada 8 seg
    timerSolicitudes = Timer.periodic(const Duration(seconds: 8), (_) {
      if (viajeActivo == null) { _cargar(); _cargarBilletera(); _recuperarViajeActivo(); }
      _cargarAyuda();
      _cargarAyudasCercanas();
      _revisarReservasPunto();
      _cargarNotificaciones();
    });
    // Ubicación en vivo: el GPS del teléfono empuja cada lectura (fluido).
    _subPos = Gps.flujo.listen(_onPosicion, onError: (_) {});
    // Rumbo en tiempo real (brújula + giroscopio) → la flecha gira fluido.
    _subRumbo = Gps.rumbo.listen((h) {
      if (h >= 0) _rumboObjetivo = h;
    }, onError: (_) {});
    // Animación de la flecha (interpola entre lecturas → sin saltos).
    _timerAnim = Timer.periodic(const Duration(milliseconds: 50), (_) => _animarFlecha());
    // Respaldo: reporta posición cada 10 seg por si el flujo no llega.
    Future.delayed(const Duration(seconds: 2), () => _reportarPos());
    timerPos = Timer.periodic(const Duration(seconds: 10), (_) => _reportarPos());
    _cargarAyuda();
    // Recupera el estado conectado/desconectado guardado (persiste aunque cierre la app)
    Sistema.getOnline().then((v) {
      if (!mounted) return;
      setState(() => online = v);
      ApiChofer.setOnline(v);
      if (v) _cargar();
    });
    // Si el chofer cerró la app con un viaje en marcha, lo retoma.
    _recuperarViajeActivo();
  }

  Future<void> _recuperarViajeActivo() async {
    try {
      final m = await ApiChofer.viajeActivo();
      if (m == null || !mounted) return;
      final v = _parse(m);
      final est = (m['status'] ?? '').toString();
      final fase = est == 'encurso' ? 'encurso' : (est == 'llegado' ? 'llegado' : 'aceptado');
      setState(() { viajeActivo = v; faseViaje = fase; });
      try { miPos = await Gps.posicion(); } catch (_) {}
      final objetivo = (fase == 'encurso') ? v.destino : v.origen;
      await trazar(miPos, objetivo, encuadrar: true,
          via: fase == 'encurso' ? v.paradasPos : const []);
      iniciarEnvio(v);
      timerChequeo?.cancel();
      timerChequeo = Timer.periodic(const Duration(seconds: 8), (_) async {
        if (viajeActivo == null) { timerChequeo?.cancel(); return; }
        try { aplicarEstadoViaje(await ApiChofer.estadoViaje(viajeActivo!.id)); } catch (_) {}
      });
      snack('🚕 Viaje #${v.id} asignado');
    } catch (_) {}
  }

  int _posFallos = 0;
  Future<void> _reportarPos() async {
    try {
      final (p, h) = await Gps.posicionRapida();
      _setMiPos(p, h);
      final ok = await ApiChofer.enviarPos(p.latitude, p.longitude, heading: h >= 0 ? h : null);
      if (ok) _posFallos = 0;
      else _posFallos++;
      _redibujarBusqueda();
    } catch (_) { _posFallos++; }
    // Si falló 3 veces seguidas, reintenta ya mismo (sin esperar al próximo tick)
    if (_posFallos >= 3 && viajeActivo != null) {
      _posFallos = 0;
      Future.delayed(const Duration(seconds: 2), _reportarPos);
    }
  }

  /// Ajusta cada cuánto reporta posición: rápido con viaje activo, normal sin viaje.
  void _ajustarTimerPos({bool rapido = false}) {
    timerPos?.cancel();
    timerPos = Timer.periodic(Duration(seconds: rapido ? 3 : 10), (_) => _reportarPos());
  }

  // Aviso destacado sobre el uso de la ubicación (obligatorio ANTES de pedir el permiso).
  Future<void> _disclosureUbicacion() async {
    bool visto = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      visto = prefs.getBool('disclosure_ubicacion') == true;
    } catch (_) {}
    if (visto || !mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Aviso: uso de tu ubicación',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: const SingleChildScrollView(
          child: Text(
            'TaxiXpress Conductores recopila y usa tu ubicación precisa —incluso '
            'cuando la app está cerrada o en segundo plano— para:\n\n'
            '• Mostrarte en el mapa a los clientes, para que te encuentren.\n'
            '• Calcular la ruta hacia el pasajero y hacia su destino.\n'
            '• Avisarte al instante de solicitudes de viaje cercanas.\n\n'
            'Estos datos son necesarios para que la app funcione. Si no aceptas, '
            'no podrás usar la app. Puedes revocar el permiso cuando quieras en los '
            'Ajustes del teléfono.',
            style: TextStyle(height: 1.4),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Sistema.abrirUrl('https://taxixpress.solution-webs.com/privacidad.html'),
              child: const Text('Política de privacidad')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context),
            child: const Text('Acepto', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    try { (await SharedPreferences.getInstance()).setBool('disclosure_ubicacion', true); } catch (_) {}
  }

  // Aviso primero, y SOLO después se piden los permisos del sistema.
  Future<void> _arranqueUbicacion() async {
    await _disclosureUbicacion();
    if (!mounted) return;
    ServicioChofer.pedirPermisos();
    await ApiChofer.cargarToken();
    if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
  }

  @override
  void dispose() {
    timerSolicitudes?.cancel();
    timerPos?.cancel();
    timerChequeo?.cancel();
    timerRuta?.cancel();
    _timerAnim?.cancel();
    _subPos?.cancel();
    _subRumbo?.cancel();
    // Libera los mapas para devolver memoria (evita que Android mate la app).
    try { _mlCtrl?.dispose(); } catch (_) {}
    _mlCtrl = null;
    super.dispose();
  }

  void snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  String _etiquetaVehiculo(String id) {
    switch (id) {
      case 'moto': return '🏍️ Moto';
      case 'triciclo': return '🚲 Triciclo';
      case 'confort': return '🚙 Confort';
      case 'auto':
      default: return '🚗 Auto básico';
    }
  }

  String _etiquetaPago(String pago) {
    switch (pago) {
      case 'billetera': return '💳 Billetera';
      case 'transferencia': return '📲 Transferencia';
      case 'efectivo':
      default: return '💵 Efectivo';
    }
  }

  Widget _chip(String t, {Color? color}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color ?? Colors.white, borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.black12)),
        child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)));

  String _detallesViaje(Viaje v) {
    final partes = <String>['👥 ${v.pasajeros} pasajero${v.pasajeros > 1 ? 's' : ''}'];
    if (v.mascotas) partes.add('🐾 Mascotas');
    if (v.equipaje) partes.add('🧳 Equipaje');
    final linea = partes.join(' · ');
    if (v.paradas.isEmpty) return linea;
    final stops = v.paradas.asMap().entries
        .map((e) => '${e.key + 1}. ${e.value.isEmpty ? 'Parada ${e.key + 1}' : e.value}')
        .join('\n');
    return '$linea\nParadas:\n$stops';
  }

  Future<void> centrarme() async {
    try {
      final p = await Gps.posicion();
      setState(() { miPos = p; _seguir = true; _yaCentre = true; });
      _mlCtrl?.moveCamera(
          ml.CameraUpdate.newLatLngZoom(ml.LatLng(p.latitude, p.longitude), 15));
    } catch (e) {
      snack('$e');
    }
  }

  ml.LatLngBounds _boundsDe(List<LatLng> pts) {
    double s = pts.first.latitude, n = pts.first.latitude;
    double w = pts.first.longitude, e = pts.first.longitude;
    for (final p in pts) {
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
    }
    return ml.LatLngBounds(southwest: ml.LatLng(s, w), northeast: ml.LatLng(n, e));
  }

  Future<void> _cargarImagenes(ml.MapLibreMapController? c) async {
    if (c == null) return;
    for (final id in ['moto', 'triciclo', 'auto', 'confort']) {
      try {
        final data = await rootBundle.load('assets/veh_$id.png');
        await c.addImage('veh_$id', data.buffer.asUint8List());
      } catch (_) {}
    }
    try {
      final data = await rootBundle.load('assets/flecha_chofer.png');
      await c.addImage('flecha_chofer', data.buffer.asUint8List());
    } catch (_) {}
  }

  Future<void> _estiloListoBusqueda() async {
    await _cargarImagenes(_mlCtrl);
    await _redibujarSolicitudes();
  }

  Future<void> _estiloListoViaje() async {
    await _cargarImagenes(_mlCtrl);
    await _redibujarViaje();
  }

  ml.Symbol? _yoFlecha; // mi posición (flecha que rota con el rumbo)
  double _rumbo = 0;         // rumbo dibujado (interpolado, suave)
  double _rumboObjetivo = 0; // rumbo recibido del sensor (destino)
  bool _rumboListo = false;
  // Interpolación para mover la flecha suave (sin saltos).
  LatLng? _yoDesde;
  LatLng? _yoHasta;
  int _yoIni = 0;
  int _yoDur = 700;
  double _yoT = 0;
  Timer? _timerAnim;

  // Crea la flecha una sola vez (no parpadea); luego solo se mueve y rota.
  Future<void> _crearMiFlecha() async {
    final c = _mlCtrl;
    if (c == null || _yoFlecha != null) return;
    try {
      _yoFlecha = await c.addSymbol(ml.SymbolOptions(
        geometry: ml.LatLng(miPos.latitude, miPos.longitude),
        iconImage: 'flecha_chofer',
        iconSize: 0.72,
        iconAnchor: 'center',
        iconRotate: _rotParaMapa(_rumbo),
      ));
    } catch (_) {}
  }

  // Coloca la nueva posición y arranca el deslizamiento desde la anterior.
  void _setMiPos(LatLng nueva, double rumbo) {
    if (rumbo >= 0) _rumboObjetivo = rumbo;
    // Parte desde la posición ACTUAL renderizada (no desde la lectura previa),
    // así el movimiento es continuo aunque las lecturas lleguen irregulares.
    final desde = _posRender ?? _yoHasta ?? nueva;
    _yoDesde = desde;
    _yoHasta = nueva;
    _yoIni = DateTime.now().millisecondsSinceEpoch;
    final d = const Distance().as(LengthUnit.Meter, desde, nueva);
    _yoDur = (300 + d * 8).clamp(300, 900).toInt();
    _yoT = 0;
    miPos = nueva;
  }

  LatLng? _posRender; // última posición dibujada (para interpolación continua)

  // Rumbo de la cámara (0 = norte arriba). Compensa la rotación del mapa.
  double _bearingMapa() => _mlCtrl?.cameraPosition?.bearing ?? 0.0;

  // Ángulo para que el icono apunte a [rumbo] aunque el mapa esté rotado
  // (los símbolos se alinean al viewport).
  double _rotParaMapa(double rumbo) {
    if (rumbo < 0) return 0;
    return ((rumbo - _bearingMapa()) % 360 + 360) % 360;
  }

  // Centra el mapa en mi posición para seguir mi recorrido.
  // Solo sigue si el conductor no ha movido el mapa por su cuenta.
  bool _seguir = true;
  bool _yaCentre = false;

  void _seguirUbicacion(LatLng p) {
    if (!_seguir) return;
    final c = _mlCtrl;
    if (c == null) return;
    try {
      c.moveCamera(ml.CameraUpdate.newLatLng(ml.LatLng(p.latitude, p.longitude)));
      _yaCentre = true;
    } catch (_) {}
  }

  // Si el centro del mapa se aleja de mi posición, el usuario lo movió:
  // dejamos de seguir hasta que toque "Mi GPS".
  void _onCamaraMove(ml.CameraPosition pos) {
    if (!_seguir || !_yaCentre) return;
    if (const Distance().as(LengthUnit.Meter, miPos,
            LatLng(pos.target.latitude, pos.target.longitude)) > 50) {
      setState(() => _seguir = false);
    }
  }

  // Gira el rumbo dibujado hacia el objetivo, por el camino más corto, suave.
  void _interpolarRumbo() {
    if (!_rumboListo) { _rumbo = _rumboObjetivo; _rumboListo = true; return; }
    var diff = ((_rumboObjetivo - _rumbo + 540.0) % 360.0) - 180.0;
    // Avanza un 22% del giro pendiente en cada frame (50 ms) → muy fluido.
    _rumbo = (_rumbo + diff * 0.22 + 360.0) % 360.0;
    if (diff.abs() < 0.3) _rumbo = _rumboObjetivo;
  }

  // Desliza la flecha entre la posición anterior y la nueva.
  void _animarFlecha() {
    final c = _mlCtrl;
    final f = _yoFlecha;
    if (c == null || f == null) return;
    _interpolarRumbo();
    if (_yoDesde == null || _yoHasta == null) return;
    final ahora = DateTime.now().millisecondsSinceEpoch;
    _yoT = ((ahora - _yoIni) / _yoDur).clamp(0.0, 1.0);
    final a = _yoDesde!, b = _yoHasta!;
    final lat = a.latitude + (b.latitude - a.latitude) * _yoT;
    final lng = a.longitude + (b.longitude - a.longitude) * _yoT;
    _posRender = LatLng(lat, lng);
    try {
      c.updateSymbol(f, ml.SymbolOptions(
        geometry: ml.LatLng(lat, lng),
        iconRotate: _rotParaMapa(_rumbo),
      ));
    } catch (_) {}
  }

  Future<void> _redibujarBusqueda() async {
    await _crearMiFlecha();
    _animarFlecha();
  }

  // Recibe una posición nueva del GPS (llega sola, en tiempo real).
  LatLng? _posFiltrada; // posición "estable" (media móvil, quita el ruido)

  void _onPosicion((LatLng, double, double) dato) {
    if (!mounted) return;
    final (p, h, acc) = dato;
    // Descarta lecturas muy imprecisas (GPS perdido).
    if (acc > 40) return;
    // Descarta "saltos" imposibles (>150 m de golpe): ruido grave.
    if (_yoHasta != null && const Distance().as(LengthUnit.Meter, _yoHasta!, p) > 150) return;
    // ---- Filtro de media móvil (tipo Kalman suave) ----
    // Mezcla cada lectura con la posición estable: el ruido de pocos metros
    // casi no mueve la bola, pero caminar de verdad (desplazamiento sostenido)
    // sí la arrastra. Esto evita que "se mueva sola" estando quieto.
    if (_posFiltrada == null) {
      _posFiltrada = p;
    } else {
      final dist = const Distance().as(LengthUnit.Meter, _posFiltrada!, p);
      // Cuanto más te alejas de la posición estable, más "confianza" damos a la
      // lectura nueva (responde rápido a movimiento real, lento al ruido).
      final factor = (0.12 + dist * 0.08).clamp(0.12, 0.9);
      _posFiltrada = LatLng(
          _posFiltrada!.latitude + (p.latitude - _posFiltrada!.latitude) * factor,
          _posFiltrada!.longitude + (p.longitude - _posFiltrada!.longitude) * factor);
    }
    _setMiPos(_posFiltrada!, h);
    _seguirUbicacion(_posFiltrada!);
    ApiChofer.enviarPos(p.latitude, p.longitude, heading: h >= 0 ? h : null);
  }

  /// Redibuja solicitudes y ayudas (capa aparte, se refresca cuando cambian).
  Future<void> _redibujarSolicitudes() async {
    final c = _mlCtrl;
    if (c == null) return;
    try { await c.clearCircles(); } catch (_) { return; }
    try {
      for (final s in solicitudes) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(s.origen.latitude, s.origen.longitude),
            circleRadius: 9, circleColor: '#1565C0',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
      for (final a in ayudas) {
        final lat = a['lat'], lng = a['lng'];
        if (lat == null || lng == null) continue;
        final esEmerg = a['tipo'] == 'emergencia';
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng((lat as num).toDouble(), (lng as num).toDouble()),
            circleRadius: 16,
            circleColor: esEmerg ? '#D32F2F' : '#F57C00',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 4),
            {'ayudaId': a['id']});
      }
    } catch (_) {}
    // La flecha va aparte de los círculos (clearCircles no la borra).
    await _crearMiFlecha();
    _animarFlecha();
  }

  void _tapCirculo(ml.Circle circle) {
    final id = circle.data?['ayudaId'];
    if (id == null) return;
    for (final a in ayudas) {
      if (a['id'] == id) { _verAyuda(a); return; }
    }
  }

  Future<void> _redibujarViaje() async {
    final c = _mlCtrl;
    if (c == null) return;
    try { await c.clearLines(); await c.clearCircles(); } catch (_) { return; }
    final v = viajeActivo;
    try {
      if (ruta.length >= 2) {
        await c.addLine(ml.LineOptions(
            geometry: ruta.map((p) => ml.LatLng(p.latitude, p.longitude)).toList(),
            lineColor: '#1565C0', lineWidth: 4));
      }
      if (v != null) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(v.origen.latitude, v.origen.longitude),
            circleRadius: 9, circleColor: '#1565C0',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
        for (final p in v.paradasPos) {
          await c.addCircle(ml.CircleOptions(
              geometry: ml.LatLng(p.latitude, p.longitude),
              circleRadius: 8, circleColor: '#F57C00',
              circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
        }
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(v.destino.latitude, v.destino.longitude),
            circleRadius: 9, circleColor: '#D32F2F',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
    } catch (_) {}
    // Mi flecha (persiste aunque clearCircles la pase por alto).
    await _crearMiFlecha();
    _animarFlecha();
  }

  void _encuadrarViaje(List<LatLng> pts) {
    if (pts.isEmpty) return;
    _mlCtrl?.animateCamera(ml.CameraUpdate.newLatLngBounds(_boundsDe(pts),
        left: 40, right: 40, top: 40, bottom: 260));
  }

  void iniciarEnvio(Viaje v) {
    detenerEnvio();
    // Con viaje activo reporta posición cada 3 seg (el cliente ve el taxi moverse)
    _ajustarTimerPos(rapido: true);
    // Re-calcula la mejor ruta cada 20 seg según a dónde vas
    timerRuta = Timer.periodic(const Duration(seconds: 20), (_) async {
      if (viajeActivo == null) return;
      try {
        final p = await Gps.posicion();
        setState(() => miPos = p);
        final objetivo = (faseViaje == 'encurso') ? viajeActivo!.destino : viajeActivo!.origen;
        await trazar(p, objetivo, encuadrar: false);
      } catch (_) {}
    });
  }

  void detenerEnvio() {
    timerRuta?.cancel();
    timerRuta = null;
    // Sin viaje activo vuelve al ritmo normal (cada 10 seg, ahorra batería)
    _ajustarTimerPos(rapido: false);
  }

  void toggleOnline(bool v) {
    setState(() {
      online = v;
      if (!v) solicitudes = [];
    });
    Sistema.setOnline(v);
    ApiChofer.setOnline(v);
    if (v) _cargar();
  }

  Viaje _parse(Map m) {
    final oLat = (m['oLat'] as num).toDouble();
    final oLng = (m['oLng'] as num).toDouble();
    final dLat = (m['dLat'] as num).toDouble();
    final dLng = (m['dLng'] as num).toDouble();
    final oDir = (m['oDireccion'] ?? '').toString().trim();
    final dDir = (m['dDireccion'] ?? '').toString().trim();
    final paradasList = <String>[];
    final paradasPos = <LatLng>[];
    try {
      final arr = json.decode((m['paradas'] ?? '[]').toString()) as List;
      for (final e in arr) {
        final em = Map<String, dynamic>.from(e as Map);
        paradasPos.add(LatLng((em['lat'] as num).toDouble(), (em['lng'] as num).toDouble()));
        paradasList.add((em['direccion'] ?? '').toString());
      }
    } catch (_) {}
    return Viaje(
      id: (m['id'] as num).toInt(),
      cliente: (m['clienteNombre'] ?? 'Cliente').toString(),
      telefono: (m['clienteTelefono'] ?? '').toString(),
      origen: LatLng(oLat, oLng),
      origenTxt: oDir.isNotEmpty ? oDir : '${oLat.toStringAsFixed(5)}, ${oLng.toStringAsFixed(5)}',
      destino: LatLng(dLat, dLng),
      destinoTxt: dDir.isNotEmpty ? dDir : '${dLat.toStringAsFixed(5)}, ${dLng.toStringAsFixed(5)}',
      km: (m['km'] as num).toDouble(),
      precio: (m['precio'] as num).toDouble(),
      min: (m['km'] as num).toDouble() / 30 * 60,
      vehiculo: (m['vehiculo'] ?? 'auto').toString(),
      pago: (m['pago'] ?? 'efectivo').toString(),
      pasajeros: (m['pasajeros'] as num?)?.toInt() ?? 1,
      mascotas: (m['mascotas'] == 1 || m['mascotas'] == true),
      equipaje: (m['equipaje'] == 1 || m['equipaje'] == true),
      paradas: paradasList,
      paradasPos: paradasPos,
      tarifaFijaUsd: (m['tarifa_fija_usd'] as num?)?.toDouble(),
      tarifaFijaNombre: (m['tarifa_fija_nombre'] ?? '').toString().isEmpty ? null : m['tarifa_fija_nombre'].toString(),
      base: (m['base'] as num?)?.toDouble(),
      precioKm: (m['precio_km'] as num?)?.toDouble(),
      recargoLluvia: (m['recargo_lluvia'] as num?)?.toDouble(),
      miOferta: (m['miOferta'] as num?)?.toInt() ?? 0,
    );
  }

  // Caché de direcciones ya resueltas (para no repetir la consulta)
  final Map<String, String> _dirCache = {};
  bool _pareceCoord(String s) => RegExp(r'^-?\d+(\.\d+)?,\s*-?\d+(\.\d+)?$').hasMatch(s.trim());

  Future<void> _resolverDirecciones(List<Viaje> lista) async {
    for (final v in lista) {
      // Origen
      if (_pareceCoord(v.origenTxt)) {
        final k = 'o_${v.origen.latitude.toStringAsFixed(5)},${v.origen.longitude.toStringAsFixed(5)}';
        final n = _dirCache[k] ?? await ApiChofer.reversa(v.origen.latitude, v.origen.longitude);
        if (n.isNotEmpty) { _dirCache[k] = n; if (mounted) setState(() => v.origenTxt = n); }
      }
      // Destino
      if (_pareceCoord(v.destinoTxt)) {
        final k = 'd_${v.destino.latitude.toStringAsFixed(5)},${v.destino.longitude.toStringAsFixed(5)}';
        final n = _dirCache[k] ?? await ApiChofer.reversa(v.destino.latitude, v.destino.longitude);
        if (n.isNotEmpty) { _dirCache[k] = n; if (mounted) setState(() => v.destinoTxt = n); }
      }
    }
  }

  // Consulta si hay reservas disponibles (para el punto rojo del icono).
  Future<void> _revisarReservasPunto() async {
    if (!online) { if (mounted) setState(() => hayReservas = false); return; }
    try {
      final r = await ApiChofer.reservasDisponibles();
      if (mounted) setState(() => hayReservas = r.isNotEmpty);
    } catch (_) {}
  }

  Future<void> _cargar() async {
    if (!online) {
      if (mounted) setState(() { solicitudes = []; sinConexion = false; });
      return;
    }
    try {
      final list = await ApiChofer.buscando();
      if (!mounted) return;
      setState(() {
        sinConexion = false;
        solicitudes = list
            .map((m) => _parse(Map<String, dynamic>.from(m)))
            .where((s) => !rechazados.contains(s.id))
            .toList();
      });
      _resolverDirecciones(solicitudes);
      _redibujarSolicitudes();
    } catch (e) {
      if (mounted) setState(() => sinConexion = true);
    }
  }

  Set<int> rechazados = {};

  Future<void> aceptar(Viaje v) async {
    setState(() => cargando = true);
    try {
      await ApiChofer.aceptar(v.id);
      // Solo nos OFRECEMOS: el cliente verá todas las ofertas y elegirá una.
      v.miOferta = DateTime.now().millisecondsSinceEpoch;
      setState(() {});
      snack('✅ Oferta enviada. Esperando que el cliente te elija.');
    } catch (e) {
      final msg = e.toString().replaceAll('Exception:', '').trim();
      if (msg.toLowerCase().contains('disponible')) {
        snack('⚠️ Ese viaje ya no está disponible (otro chofer lo tomó).');
      } else {
        snack('No se pudo ofertar: $msg');
      }
      _cargar();
    }
    setState(() => cargando = false);
  }

  void aplicarEstadoViaje(Map m) {
    final est = (m['status'] ?? '').toString();
    if (est == 'confirmado' || est == 'llegado' || est == 'encurso') {
      // Sigue el avance real del viaje en el servidor (no vuelve atrás).
      final f = est == 'encurso' ? 'encurso' : (est == 'llegado' ? 'llegado' : 'aceptado');
      const orden = {'': 0, 'esperando': 0, 'aceptado': 1, 'llegado': 2, 'encurso': 3};
      if ((orden[f] ?? 0) > (orden[faseViaje] ?? 0)) {
        setState(() => faseViaje = f);
      }
    } else if (est == 'buscando') {
      if (viajeActivo == null) return;
      detenerEnvio();
      timerChequeo?.cancel();
      setState(() { viajeActivo = null; faseViaje = ''; ruta = []; });
      _cargar();
    } else if (est == 'cancelado') {
      if (viajeActivo == null) return;
      detenerEnvio();
      timerChequeo?.cancel();
      setState(() { viajeActivo = null; faseViaje = ''; ruta = []; });
      snack('El viaje fue cancelado');
      _cargar();
    } else if (est == 'terminado') {
      if (viajeActivo == null) return;
      terminarViaje();
    }
  }

  void rechazar(Viaje v) {
    rechazados.add(v.id);
    setState(() => solicitudes.removeWhere((s) => s.id == v.id));
    snack('Viaje #${v.id} rechazado. No te llegará más.');
  }

  Future<void> trazar(LatLng o, LatLng d, {bool encuadrar = true, List<LatLng> via = const []}) async {
    final puntos = <LatLng>[o, ...via, d];
    try {
      final coords = puntos.map((p) => '${p.longitude},${p.latitude}').join(';');
      final url = Uri.parse(
          'https://router.project-osrm.org/route/v1/driving/$coords?overview=full&geometries=geojson');
      final r = await http.get(url).timeout(const Duration(seconds: 12));
      final j = json.decode(r.body);
      if (j['code'] == 'Ok') {
        final coords2 = (j['routes'][0]['geometry']['coordinates'] as List);
        setState(() {
          ruta = coords2.map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())).toList();
        });
        _redibujarViaje();
        if (encuadrar) {
          final pts = List<LatLng>.from(ruta);
          Future.delayed(const Duration(milliseconds: 500), () {
            if (!mounted) return;
            _encuadrarViaje(pts);
          });
        }
        return;
      }
      throw 'x';
    } catch (_) {
      setState(() => ruta = puntos);
      _redibujarViaje();
    }
  }

  void terminarViaje() async {
    if (viajeActivo == null) return;
    final v = viajeActivo!;
    try {
      await ApiChofer.estado(v.id, 'terminado');
    } catch (_) {}
    detenerEnvio();
    timerChequeo?.cancel();
    setState(() {
      gananciasHoy += v.precio;
      historial.insert(0, {'id': v.id, 'precio': v.precio, 'km': v.km, 'hora': DateTime.now()});
      viajeActivo = null; faseViaje = ''; ruta = [];
      if (online) _cargar();
    });
    if (mounted) _mostrarTicket(v);
  }

  Widget _lineaTicket(String a, String b, {bool negrita = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: negrita ? FontWeight.bold : FontWeight.normal))),
          Text(b, style: TextStyle(fontWeight: negrita ? FontWeight.bold : FontWeight.normal)),
        ]),
      );

  // Ticket del viaje (desglose del cobro) al terminar.
  void _mostrarTicket(Viaje v) {
    if (!mounted) return;
    final base = v.base ?? 0;
    final porKm = v.precioKm ?? 0;
    final comision = v.precio * 0.15;
    final rLluvia = v.recargoLluvia ?? 0;
    final bruto = base + v.km * porKm;
    final recargo = v.pago == 'transferencia' ? (v.precio - bruto - rLluvia).clamp(0, double.infinity).toDouble() : 0;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.receipt_long, color: CM.navy), SizedBox(width: 8),
          Text('Ticket del viaje'),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('#${v.id} · ${v.cliente}', style: const TextStyle(fontWeight: FontWeight.bold)),
          const Divider(),
          _lineaTicket('Precio base', '${base.toStringAsFixed(0)} CUP'),
          _lineaTicket('Distancia', '${v.km.toStringAsFixed(1)} km'),
          _lineaTicket('Precio por km', '${porKm.toStringAsFixed(0)} CUP'),
          if (recargo > 0.5) _lineaTicket('Recargo transferencia', '${recargo.toStringAsFixed(0)} CUP'),
          if (rLluvia > 0.5) _lineaTicket('🌧️ Recargo por lluvia', '${rLluvia.toStringAsFixed(0)} CUP'),
          const Divider(),
          _lineaTicket('Total', '${v.precio.toStringAsFixed(0)} CUP', negrita: true),
          const SizedBox(height: 4),
          Text('Método de pago: ${_etiquetaPago(v.pago)}', style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
          const Divider(),
          _lineaTicket('Comisión (15%)', '−${comision.toStringAsFixed(0)} CUP'),
          _lineaTicket('Recibes', '${(v.precio - comision).toStringAsFixed(0)} CUP', negrita: true),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
      ),
    );
  }

  // Vista de viaje activo: mapa a pantalla completa + tarjeta de control
  Widget _vistaViaje() {
    final v = viajeActivo!;
    return Stack(children: [
      Positioned.fill(
        child: ml.MapLibreMap(
                  key: const ValueKey('mapa-chofer-busqueda'),
          styleString: 'https://tiles.openfreemap.org/styles/liberty',
          initialCameraPosition: ml.CameraPosition(
            target: ml.LatLng(v.origen.latitude, v.origen.longitude), zoom: 14),
          cameraTargetBounds: ml.CameraTargetBounds(_cubaLatLngBounds),
          minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
          logoEnabled: false,
          attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
          trackCameraPosition: true,
          onCameraMove: _onCamaraMove,
          onMapCreated: (c) { _mlCtrl = c; _yoFlecha = null; _posRender = null; },
          onStyleLoadedCallback: _estiloListoViaje,
        ),
      ),
      Positioned(left: 12, top: 44,
        child: Material(color: Colors.white, borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: () { detenerEnvio(); timerChequeo?.cancel();
              setState(() { viajeActivo = null; faseViaje = ''; ruta = []; }); _cargar(); },
            borderRadius: BorderRadius.circular(20),
            child: const Padding(padding: EdgeInsets.all(8),
                child: Icon(Icons.close, color: CM.navy))))),
      Positioned(left: 0, right: 0, bottom: 0,
        child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              CircleAvatar(radius: 24, backgroundColor: CM.navy,
                  child: const Icon(Icons.person, color: Colors.white)),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v.cliente, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: CM.navy)),
                Text(v.esFijo
                    ? '${v.tarifaFijaNombre ?? "Tarifa fija"} • \$${v.tarifaFijaUsd!.toStringAsFixed(0)} USD'
                    : '${v.km.toStringAsFixed(1)} km • ${v.precio.toStringAsFixed(0)} CUP',
                    style: const TextStyle(color: Colors.grey)),
                Text('${_etiquetaVehiculo(v.vehiculo)} · Método de pago: ${_etiquetaPago(v.pago)}',
                    style: const TextStyle(color: Colors.grey, fontSize: 13)),
              ])),
            ]),
            if (v.telefono.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white,
                    padding: const EdgeInsets.all(13)),
                onPressed: () => Telefono.llamar(v.telefono),
                icon: const Icon(Icons.call),
                label: Text('LLAMAR AL CLIENTE  ${v.telefono}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              )),
            ],
            const Divider(height: 16),
            if (faseViaje == 'esperando')
              Container(width: double.infinity, padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.amber[100], borderRadius: BorderRadius.circular(8)),
                  child: const Text('⏳ Esperando que el cliente confirme...',
                      style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center)),
            if (faseViaje == 'aceptado')
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: () {
                    setState(() => faseViaje = 'llegado');
                    ApiChofer.estado(v.id, 'llegado');
                    trazar(miPos, v.origen, encuadrar: true, via: v.paradasPos);
                  },
                  icon: const Icon(Icons.navigation),
                  label: const Text('LLEGAR AL PASAJERO',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
            if (faseViaje == 'llegado')
              Column(children: [
                if (!(miPos != null && distM(miPos!, v.origen) <= 150))
                  Container(width: double.infinity, padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.amber[100], borderRadius: BorderRadius.circular(8)),
                    child: Text('🚩 Acércate al punto de recogida para iniciar'
                        '${miPos != null ? ' (faltan ~${distM(miPos!, v.origen).toStringAsFixed(0)} m)' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center)),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: (miPos != null && distM(miPos!, v.origen) <= 150) ? Colors.green : Colors.grey,
                        foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                    onPressed: (miPos != null && distM(miPos!, v.origen) <= 150)
                        ? () { setState(() => faseViaje = 'encurso');
                            ApiChofer.estado(v.id, 'encurso');
                            trazar(miPos, v.destino, encuadrar: true, via: v.paradasPos); }
                        : null,
                    icon: const Icon(Icons.play_arrow),
                    label: Text((miPos != null && distM(miPos!, v.origen) <= 150) ? 'INICIAR VIAJE' : 'ACÉRCATE AL PASAJERO',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
              ]),
            if (faseViaje == 'encurso')
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: terminarViaje,
                  icon: const Icon(Icons.check_circle),
                  label: const Text('VIAJE COMPLETADO',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
          ])),
      ),
    ]);
  }

  bool get soyEmergencia => miAyuda != null && (miAyuda!['tipo'] ?? 'ayuda') == 'emergencia';

  Future<void> _cargarAyuda() async {
    try {
      final a = await ApiChofer.miAyuda();
      if (!mounted) return;
      setState(() { miAyuda = a; ayudaActiva = a != null; });
    } catch (_) {}
  }

  Future<void> _cargarAyudasCercanas() async {
    if (!online) { if (mounted) setState(() => ayudas = []); _redibujarSolicitudes(); return; }
    try {
      final list = await ApiChofer.ayudasActivas();
      if (mounted) setState(() => ayudas = list);
      _redibujarSolicitudes();
    } catch (_) {}
  }

  String _motivoTexto(String s) {
    switch (s) {
      case 'averia': return 'Avería del vehículo';
      case 'accidente': return 'Accidente';
      case 'otro': return 'Otra situación';
      case 'peligro': return 'En peligro';
      default: return s;
    }
  }

  Future<void> _ayudaNormal() async {
    if (ayudaActiva) { await _cerrarAyuda(); return; }
    final motivo = await showModalBottomSheet<String>(context: context, builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(14),
            child: Text('¿Qué necesitas?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: CM.navy))),
        ListTile(leading: const Icon(Icons.build, color: Colors.orange), title: const Text('Avería del vehículo'),
            onTap: () => Navigator.pop(context, 'averia')),
        ListTile(leading: const Icon(Icons.car_crash, color: Colors.orange), title: const Text('Accidente'),
            onTap: () => Navigator.pop(context, 'accidente')),
        ListTile(leading: const Icon(Icons.help_outline, color: Colors.orange), title: const Text('Otro'),
            onTap: () => Navigator.pop(context, 'otro')),
        const SizedBox(height: 8),
      ])));
    if (motivo == null) return;
    try {
      await ApiChofer.pedirAyuda(tipo: 'ayuda', subtipo: motivo);
      await _cargarAyuda();
      snack('Ayuda solicitada. Los choferes fueron avisados.');
    } catch (e) { snack('No se pudo: $e'); }
  }

  Future<void> _emergencia() async {
    if (soyEmergencia) { snack('Ya tienes una emergencia activa.'); return; }
    try {
      await ApiChofer.pedirAyuda(tipo: 'emergencia', subtipo: 'peligro');
      await _cargarAyuda();
      snack('🚨 EMERGENCIA enviada. Todos fueron avisados.');
    } catch (e) { snack('No se pudo enviar: $e'); }
  }

  Future<void> _cerrarAyuda() async {
    final esEmerg = soyEmergencia;
    await ApiChofer.cerrarAyuda();
    if (mounted) setState(() { ayudaActiva = false; miAyuda = null; });
    snack(esEmerg ? 'Avisaste a los demás que estás a salvo.' : 'Ayuda cerrada.');
  }

  Future<void> _ayudaVoy(int id) async {
    await ApiChofer.ayudaVoy(id);
    await _cargarAyudasCercanas();
    snack('Avisaste que vas en camino.');
  }

  Future<void> _comoLlegar(double lat, double lng) async {
    await Sistema.abrirUrl('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
  }

  void _verAyuda(Map<String, dynamic> a) {
    final esEmerg = (a['tipo'] ?? 'ayuda') == 'emergencia';
    showModalBottomSheet(context: context, builder: (_) => SafeArea(child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(esEmerg ? Icons.emergency : Icons.health_and_safety,
              color: esEmerg ? Colors.red : Colors.orange, size: 28),
          const SizedBox(width: 8),
          Expanded(child: Text(esEmerg ? '🚨 EMERGENCIA' : 'Ayuda en la vía',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: esEmerg ? Colors.red : CM.navy))),
        ]),
        const SizedBox(height: 8),
        Text(a['nombre']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        if ((a['carro'] ?? '').toString().isNotEmpty)
          Text('${a['carro']} • ${a['chapa'] ?? ''}', style: const TextStyle(color: Colors.grey)),
        if ((a['subtipo'] ?? '').toString().isNotEmpty)
          Text(_motivoTexto(a['subtipo'].toString()), style: const TextStyle(color: Colors.grey)),
        if (((a['cuantos'] ?? 0) as num) > 0)
          Text('${a['cuantos']} chofer(es) van en camino',
              style: const TextStyle(color: Colors.green, fontSize: 13, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
            onPressed: () { Navigator.pop(context); Telefono.llamar(a['telefono'].toString()); },
            icon: const Icon(Icons.call), label: const Text('Llamar'))),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
            onPressed: (a['lat'] == null || a['lng'] == null) ? null : () { Navigator.pop(context); _comoLlegar((a['lat'] as num).toDouble(), (a['lng'] as num).toDouble()); },
            icon: const Icon(Icons.directions), label: const Text('Cómo llegar'))),
        ]),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: () { Navigator.pop(context); _ayudaVoy(a['id'] as int); },
          icon: const Icon(Icons.directions_car),
          label: Text((a['yoVoy'] == true) ? 'Ya avisaste que vas' : 'Voy en camino'))),
        const SizedBox(height: 4),
      ]))));
  }

  Future<void> _abrirWhatsapp() async {
    final url = await ApiChofer.whatsapp();
    if (url.isEmpty) { snack('El grupo de WhatsApp aún no está configurado.'); return; }
    await Sistema.abrirUrl(url);
  }

  Widget _bannerAyuda() {
    final esEmerg = soyEmergencia;
    final enCamino = (miAyuda?['cuantos'] ?? 0) as num;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: esEmerg ? Colors.red : Colors.orange,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)]),
      child: Row(children: [
        Icon(esEmerg ? Icons.emergency : Icons.health_and_safety, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(child: Text(esEmerg ? '🚨 EMERGENCIA ACTIVA' : 'Ayuda activa',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
        if (enCamino > 0)
          Padding(padding: const EdgeInsets.only(right: 8),
              child: Text('$enCamino en camino',
                  style: const TextStyle(color: Colors.white, fontSize: 12))),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white, foregroundColor: esEmerg ? Colors.red : Colors.orange),
          onPressed: _cerrarAyuda,
          child: Text(esEmerg ? 'Fuera de peligro' : 'Resuelto')),
      ]));
  }

  Widget _barraSaldo() {
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RecargarSaldo()));
        _cargarBilletera();
      },
      child: Container(
        width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
        color: (saldo < saldoMin) ? const Color(0xFFB00020) : CM.navy,
        child: Row(children: [
          Icon(saldo < saldoMin ? Icons.account_balance_wallet
                  : (sinConexion ? Icons.wifi_off : (online ? Icons.check_circle : Icons.portable_wifi_off)),
              color: saldo < saldoMin ? Colors.white : (sinConexion ? Colors.orange : (online ? Colors.green : Colors.grey)), size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(
              saldo < saldoMin
                  ? 'Saldo insuficiente: ${saldo.toStringAsFixed(0)} CUP. Toca para recargar'
                  : (sinConexion
                      ? 'Sin conexión — reintentando...'
                      : (online ? 'Disponible · saldo ${saldo.toStringAsFixed(0)} CUP'
                                : 'Desconectado · saldo ${saldo.toStringAsFixed(0)} CUP')),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
          if (saldo < saldoMin) const Icon(Icons.chevron_right, color: Colors.white),
        ]),
      ),
    );
  }

  Widget _botonRedondo(IconData icono, String tip, Color color, VoidCallback onTap) {
    return Material(color: color, shape: const CircleBorder(), elevation: 4,
      child: Tooltip(message: tip, child: InkWell(onTap: onTap, customBorder: const CircleBorder(),
        child: Padding(padding: const EdgeInsets.all(12), child: Icon(icono, color: Colors.white, size: 24)))));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaxiXpress Conductores', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: CM.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            onPressed: () async {
              await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const NotificacionesChofer()));
              _cargarNotificaciones();
            },
            tooltip: 'Notificaciones',
            icon: Stack(clipBehavior: Clip.none, children: [
              const Icon(Icons.notifications),
              if (noLeidas > 0)
                Positioned(right: -1, top: -1,
                  child: Container(width: 11, height: 11,
                    decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle))),
            ])),
          IconButton(
            onPressed: () async {
              await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ReservasChofer()));
              _revisarReservasPunto();
            },
            tooltip: 'Reservas',
            icon: Stack(clipBehavior: Clip.none, children: [
              const Icon(Icons.event_available),
              if (hayReservas)
                Positioned(right: -1, top: -1,
                  child: Container(width: 11, height: 11,
                    decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle))),
            ])),
          IconButton(onPressed: centrarme,
              icon: const Icon(Icons.my_location), tooltip: 'Mi GPS'),
          InkWell(
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PerfilChofer()));
              _cargarFoto();
            },
            customBorder: const CircleBorder(),
            child: CircleAvatar(radius: 16, backgroundColor: Colors.white24,
              backgroundImage: _miFoto != null ? NetworkImage(_miFoto!) : null,
              child: _miFoto == null ? const Icon(Icons.person, color: Colors.white, size: 20) : null),
          ),
          Padding(padding: const EdgeInsets.only(left: 8, right: 12),
            child: Center(child: Text('${saldo.toStringAsFixed(0)} CUP', style: const TextStyle(fontWeight: FontWeight.bold)))),
        ],
      ),
      body: viajeActivo != null
          ? _vistaViaje()
          : Stack(children: [
              // Mapa a pantalla completa
              Positioned.fill(
                child: ml.MapLibreMap(
          key: const ValueKey('mapa-chofer-viaje'),
                  styleString: 'https://tiles.openfreemap.org/styles/liberty',
                  initialCameraPosition: ml.CameraPosition(
                    target: ml.LatLng(miPos.latitude, miPos.longitude), zoom: 12),
                  cameraTargetBounds: ml.CameraTargetBounds(_cubaLatLngBounds),
                  minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
                  logoEnabled: false,
                  attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
                  trackCameraPosition: true,
                  onCameraMove: _onCamaraMove,
                  onMapCreated: (c) { _mlCtrl = c; _yoFlecha = null; _posRender = null; c.onCircleTapped.add(_tapCirculo); },
                  onStyleLoadedCallback: _estiloListoBusqueda,
                ),
              ),
              // Barra de saldo (arriba)
              Positioned(top: 0, left: 0, right: 0, child: _barraSaldo()),
              if (ayudaActiva) Positioned(top: 54, left: 12, right: 12, child: _bannerAyuda()),
              // Botones flotantes: ayuda en la vía y WhatsApp
              Positioned(right: 12, top: 62, child: Column(children: [
                _botonRedondo(Icons.health_and_safety, 'Pedir ayuda en la vía',
                    Colors.orange, _ayudaNormal),
                const SizedBox(height: 10),
                _SosButton(onActivate: _emergencia),
                const SizedBox(height: 10),
                _botonRedondo(Icons.chat, 'Grupo de WhatsApp de choferes',
                    const Color(0xFF25D366), _abrirWhatsapp),
              ])),
              // Interruptor conectado / desconectado
              if (solicitudes.isEmpty)
                Positioned(left: 0, right: 0, bottom: 22, child: Center(child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)]),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(online ? Icons.wifi_tethering : Icons.portable_wifi_off,
                        color: online ? Colors.green : Colors.grey),
                    const SizedBox(width: 8),
                    Text(online ? 'Listo para recibir viajes' : 'Desconectado',
                        style: TextStyle(fontWeight: FontWeight.bold,
                            color: online ? CM.navy : Colors.grey)),
                    Switch(value: online, activeThumbColor: CM.navy, onChanged: toggleOnline),
                  ]),
                ))),
              // Tarjeta blanca con las solicitudes (solo cuando hay)
              if (solicitudes.isNotEmpty)
                Positioned(left: 0, right: 0, bottom: 0, child: Container(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
                  decoration: const BoxDecoration(color: Colors.white,
                      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)]),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(children: [
                        const Icon(Icons.local_taxi, color: CM.navy),
                        const SizedBox(width: 8),
                        Text('${solicitudes.length} solicitud${solicitudes.length > 1 ? 'es' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                      ])),
                    Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
                      ...solicitudes.map((s) => Card(
                            color: Colors.amber[50],
                            child: Padding(padding: const EdgeInsets.all(12),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Expanded(child: Text('#${s.id} · ${s.cliente}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
                                  Text(s.esFijo ? '\$${s.tarifaFijaUsd!.toStringAsFixed(0)} USD' : '${s.precio.toStringAsFixed(0)} CUP',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                                ]),
                                if (s.esFijo)
                                  Text('📋 ${s.tarifaFijaNombre ?? 'Tarifa fija'}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                                const SizedBox(height: 6),
                                Text('📍 ${s.origenTxt}\n🏁 ${s.destinoTxt}', style: const TextStyle(fontSize: 13)),
                                const SizedBox(height: 6),
                                Text(s.esFijo ? 'Tarifa fija' : '${s.km.toStringAsFixed(1)} km · ~${s.min.toStringAsFixed(0)} min',
                                    style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, runSpacing: 6, children: [
                                  _chip(_etiquetaVehiculo(s.vehiculo)),
                                  _chip('Método de pago: ${_etiquetaPago(s.pago)}',
                                      color: s.pago == 'billetera' ? Colors.green.shade50
                                          : (s.pago == 'transferencia' ? Colors.blue.shade50 : Colors.orange.shade50)),
                                ]),
                                const SizedBox(height: 6),
                                Text(_detallesViaje(s), style: const TextStyle(fontSize: 12.5, color: CM.navy, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 8),
                                if (s.miOferta > 0)
                                  const Padding(padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text('✓ Ya te ofreciste · esperando que el cliente te elija',
                                        style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)))
                                else
                                  Row(children: [
                                    Expanded(child: ElevatedButton(
                                        style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                                        onPressed: cargando ? null : () => aceptar(s),
                                        child: const Text('ACEPTAR'))),
                                    const SizedBox(width: 8),
                                    Expanded(child: OutlinedButton(
                                        onPressed: () => rechazar(s),
                                        child: const Text('Rechazar'))),
                                  ]),
                              ])),
                          )),
                    ])),
                  ]),
                )),
            ]),
    );
  }
}

// Mi perfil chofer: foto, carro, rating, editar
// Ticket del viaje desde un Map (para el historial).
Future<void> mostrarTicketMap(BuildContext context, Map d) {
  Widget linea(String a, String b, {bool negrita = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: negrita ? FontWeight.bold : FontWeight.normal))),
          Text(b, style: TextStyle(fontWeight: negrita ? FontWeight.bold : FontWeight.normal)),
        ]),
      );
  final base = (d['base'] as num?)?.toDouble() ?? 0;
  final porKm = (d['precio_km'] as num?)?.toDouble() ?? 0;
  final km = (d['km'] as num?)?.toDouble() ?? 0;
  final precio = (d['precio'] as num?)?.toDouble() ?? 0;
  final pago = (d['pago'] ?? 'efectivo').toString();
  final bruto = base + km * porKm;
  final rLluvia = (d['recargo_lluvia'] as num?)?.toDouble() ?? 0;
  final recargo = pago == 'transferencia' ? (precio - bruto - rLluvia).clamp(0, double.infinity).toDouble() : 0;
  final comision = precio * 0.15;
  final etiqueta = pago == 'billetera' ? '💳 Billetera' : (pago == 'transferencia' ? '📲 Transferencia' : '💵 Efectivo');
  return showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Row(children: [Icon(Icons.receipt_long, color: CM.navy), SizedBox(width: 8), Text('Ticket del viaje')]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('#${d['id']} · ${(d['clienteNombre'] ?? 'Cliente').toString()}', style: const TextStyle(fontWeight: FontWeight.bold)),
        const Divider(),
        linea('Precio base', '${base.toStringAsFixed(0)} CUP'),
        linea('Distancia', '${km.toStringAsFixed(1)} km'),
        linea('Precio por km', '${porKm.toStringAsFixed(0)} CUP'),
        if (recargo > 0.5) linea('Recargo transferencia', '${recargo.toStringAsFixed(0)} CUP'),
        if (rLluvia > 0.5) linea('🌧️ Recargo por lluvia', '${rLluvia.toStringAsFixed(0)} CUP'),
        const Divider(),
        linea('Total', '${precio.toStringAsFixed(0)} CUP', negrita: true),
        Text('Método de pago: $etiqueta', style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
        const Divider(),
        linea('Comisión (15%)', '−${comision.toStringAsFixed(0)} CUP'),
        linea('Recibes', '${(precio - comision).toStringAsFixed(0)} CUP', negrita: true),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
    ),
  );
}

// Historial de viajes del chofer (para ver sus tickets).
class MisViajesChofer extends StatefulWidget {
  const MisViajesChofer({super.key});
  @override
  State<MisViajesChofer> createState() => _MisViajesChoferState();
}
class _MisViajesChoferState extends State<MisViajesChofer> {
  List? viajes; String? error;
  @override
  void initState() {
    super.initState();
    ApiChofer.misViajes().then((v) => setState(() => viajes = v)).catchError((e) => setState(() => error = '$e'));
  }
  String fecha(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final p = (int n) => n.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)}/${p(d.year)} ${p(d.hour)}:${p(d.minute)}';
  }
  @override
  Widget build(BuildContext context) {
    Widget cuerpo;
    if (viajes == null && error == null) {
      cuerpo = const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      cuerpo = Center(child: Text('Error: $error'));
    } else if (viajes!.isEmpty) {
      cuerpo = const Center(child: Text('Aún no tienes viajes.', textAlign: TextAlign.center));
    } else {
      cuerpo = RefreshIndicator(
        onRefresh: () async { final v = await ApiChofer.misViajes(); setState(() => viajes = v); },
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: viajes!.length,
          itemBuilder: (_, i) {
            final v = Map<String, dynamic>.from(viajes![i] as Map);
            final est = (v['status'] ?? '').toString();
            final dDir = (v['dDireccion'] ?? '').toString().trim();
            return Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                onTap: () => mostrarTicketMap(context, v),
                leading: const CircleAvatar(backgroundColor: CM.navy, child: Icon(Icons.receipt_long, color: CM.gold, size: 20)),
                title: Text('${(v['km'] as num?)?.toStringAsFixed(1) ?? '-'} km • ${(v['precio'] as num?)?.toStringAsFixed(0) ?? '-'} CUP', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${fecha((v['creado'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch)}\n🏁 ${dDir.isNotEmpty ? dDir : 'Destino'}\nCliente: ${v['clienteNombre'] ?? '—'}'),
                trailing: Text(est, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: est == 'terminado' ? Colors.green : Colors.grey)),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Mis viajes'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: cuerpo,
    );
  }
}

class PerfilChofer extends StatefulWidget {
  const PerfilChofer({super.key});
  @override
  State<PerfilChofer> createState() => _PerfilChoferState();
}

class _PerfilChoferState extends State<PerfilChofer> {
  Map<String, dynamic>? datos;
  List<Map<String, dynamic>> tarifas = [];
  bool avisosAyuda = true;
  bool radioTodos = true;
  final nombreC = TextEditingController(), carroC = TextEditingController(), chapaC = TextEditingController();
  final radioKmC = TextEditingController(text: '3');
  @override
  void initState() {
    super.initState();
    Sistema.getAvisosAyuda().then((v) { if (mounted) setState(() => avisosAyuda = v); });
    ApiChofer.tarifas().then((t) { if (mounted) setState(() => tarifas = t); }).catchError((_) {});
    ApiChofer.perfil().then((p) => setState(() {
      datos = p;
      final d = p['driver'] ?? p['user'];
      nombreC.text = (d['nombre'] ?? '').toString();
      carroC.text = (d['carro'] ?? '').toString();
      chapaC.text = (d['chapa'] ?? '').toString();
      radioTodos = ((d['radio_todos'] ?? 1) == 1);
      radioKmC.text = '${((d['radio_km'] as num?) ?? 3).toStringAsFixed(0)}';
    })).catchError((e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    });
  }
  String url(String? u) => (u == null || u.isEmpty) ? '' : (u.startsWith('http') ? u : ApiChofer.base + u);
  Future<void> _eliminarMiCuenta() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Eliminar mi cuenta'),
      content: const Text('Se borrarán tu cuenta y tus datos personales. Esta acción no se puede deshacer.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true), child: const Text('Eliminar')),
      ]));
    if (ok != true) return;
    try {
      await ApiChofer.eliminarCuenta();
      await ServicioChofer.detener();
      await ApiChofer.borrarSesion();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const PuertaChofer()), (_) => false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo eliminar: $e')));
    }
  }
  Future<void> foto(String tipo) async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 80);
    if (f == null) return;
    try {
      await ApiChofer.subirFoto(f.path, tipo);
      final p = await ApiChofer.perfil();
      setState(() => datos = p);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Foto subida')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }
  @override
  Widget build(BuildContext context) {
    final d = datos?['driver'];
    final rating = d != null ? (((d['rating_n'] ?? 0) as num) > 0 ? ((d['rating_sum'] as num) / (d['rating_n'] as num)) : 0).toDouble() : 0;
    final n = d != null ? (d['rating_n'] ?? 0).toString() : '0';
    final cat = (d?['categoria'] ?? '').toString();
    Map<String, dynamic>? tar;
    for (final t in tarifas) {
      if (t['id'] == cat) { tar = t; break; }
    }
    final tarNombre = tar != null ? (tar['nombre'] ?? cat).toString() : cat;
    return Scaffold(
      appBar: AppBar(title: const Text('Mi perfil chofer'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: datos == null
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(children: [
              // Billetera
              Container(width: double.infinity, padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: CM.navy, borderRadius: BorderRadius.circular(16)),
                child: Row(children: [
                  const Icon(Icons.account_balance_wallet, color: CM.gold, size: 30),
                  const SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Mi saldo', style: TextStyle(color: Colors.white70)),
                    Text('${((d?['saldo'] ?? 0) as num).toStringAsFixed(0)} CUP',
                        style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                  ]),
                  const Spacer(),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy),
                    onPressed: () async {
                      await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const RecargarSaldo()));
                      try { final p = await ApiChofer.perfil(); setState(() => datos = p); } catch (_) {}
                    },
                    child: const Text('Recargar')),
                ])),
              const SizedBox(height: 12),
              // Mi Garaje
              InkWell(
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MiGaraje()));
                  try { final p = await ApiChofer.perfil(); if (mounted) setState(() => datos = p); } catch (_) {}
                },
                child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: CM.navy.withValues(alpha: 0.25), width: 1.5)),
                  child: Row(children: [
                    const Icon(Icons.garage, color: CM.navy, size: 28),
                    const SizedBox(width: 12),
                    const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Mi Garaje', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                      Text('Gestiona tus vehículos y con cuál trabajas hoy', style: TextStyle(color: Colors.black54, fontSize: 12)),
                    ])),
                    const Icon(Icons.chevron_right, color: CM.navy),
                  ])),
              ),
              const SizedBox(height: 12),
              const SizedBox(height: 12),
              // Mis viajes (tickets)
              InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MisViajesChofer())),
                child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: CM.navy.withValues(alpha: 0.25), width: 1.5)),
                  child: const Row(children: [
                    Icon(Icons.receipt_long, color: CM.navy, size: 28),
                    SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Mis viajes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                      Text('Mira los tickets de tus viajes', style: TextStyle(color: Colors.black54, fontSize: 12)),
                    ])),
                    Icon(Icons.chevron_right, color: CM.navy),
                  ])),
              ),
              const SizedBox(height: 12),
              // Mi tarifa según el tipo de vehículo
              Container(width: double.infinity, padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: CM.gold, width: 1.5)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.local_offer, color: CM.navy, size: 22),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tar != null ? 'Mi tarifa · $tarNombre' : 'Mi tarifa',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy))),
                  ]),
                  const SizedBox(height: 12),
                  if (tar == null)
                    const Text('No hay tarifa configurada para tu tipo de vehículo.',
                        style: TextStyle(color: Colors.black54, fontSize: 13))
                  else
                    Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                      Column(children: [
                        Text('${((tar['base'] ?? 0) as num).toStringAsFixed(0)} CUP',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: CM.navy)),
                        const Text('Tarifa base', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      ]),
                      Container(width: 1, height: 40, color: Colors.black12),
                      Column(children: [
                        Text('${((tar['km'] ?? 0) as num).toStringAsFixed(0)} CUP',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: CM.navy)),
                        const Text('Por km', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      ]),
                    ]),
                  if (tar != null) ...[
                    const SizedBox(height: 10),
                    Text('Precio = base + (km × ${((tar['km'] ?? 0) as num).toStringAsFixed(0)}) para $tarNombre.',
                        style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  ],
                ])),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.star, color: Colors.amber, size: 28),
                Text(' ${rating.toStringAsFixed(1)} ($n valoraciones)', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: InkWell(onTap: () => foto('perfil'), child: Column(children: [
                  CircleAvatar(radius: 44,
                    backgroundImage: url(d?['foto']?.toString()).isNotEmpty ? NetworkImage(url(d?['foto']?.toString())) : null,
                    child: url(d?['foto']?.toString()).isEmpty ? const Icon(Icons.person, size: 40) : null),
                  const Text('Mi foto', style: TextStyle(fontSize: 12)),
                ]))),
                Expanded(child: InkWell(onTap: () => foto('carro'), child: Column(children: [
                  Container(height: 88, width: 130, decoration: BoxDecoration(border: Border.all(color: Colors.grey), borderRadius: BorderRadius.circular(10)),
                    child: url(d?['foto_carro']?.toString()).isNotEmpty
                        ? ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(url(d?['foto_carro']?.toString()), fit: BoxFit.cover))
                        : const Icon(Icons.directions_car, size: 40)),
                  const Text('Foto carro', style: TextStyle(fontSize: 12)),
                ]))),
              ]),
              TextField(controller: nombreC, decoration: const InputDecoration(labelText: 'Nombre')),
              TextField(controller: carroC, decoration: const InputDecoration(labelText: 'Vehículo')),
              TextField(controller: chapaC, decoration: const InputDecoration(labelText: 'Matrícula')),
              const SizedBox(height: 10),
              Text('Estado: ${(d?['aprobado'] ?? 0) == 1 ? "✅ Aprobado" : "⏳ Pendiente de aprobación"}'),
              const Divider(height: 26),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: radioTodos,
                activeThumbColor: CM.navy,
                title: const Text('Recibir todos los viajes',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                subtitle: const Text('Apágalo para recibir solo los viajes dentro de tu radio'),
                onChanged: (v) => setState(() => radioTodos = v),
              ),
              if (!radioTodos) ...[
                const SizedBox(height: 4),
                TextField(
                  controller: radioKmC,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Radio de alcance (km)',
                    helperText: 'Solo verás viajes a menos de esa distancia de ti',
                    border: OutlineInputBorder()),
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
                onPressed: () async {
                  await ApiChofer.guardarPerfil(
                      nombre: nombreC.text.trim(), carro: carroC.text.trim(), chapa: chapaC.text.trim(),
                      radioKm: double.tryParse(radioKmC.text.trim()) ?? 3, radioTodos: radioTodos);
                  if (context.mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado'))); Navigator.pop(context); }
                }, child: const Text('GUARDAR'))),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: avisosAyuda,
                activeThumbColor: CM.navy,
                title: const Text('Recibir avisos de ayuda en la vía',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                subtitle: const Text('Si lo apagas, no te suenan las ayudas de otros choferes'),
                onChanged: (v) { setState(() => avisosAyuda = v); Sistema.setAvisosAyuda(v); },
              ),
              const SizedBox(height: 6),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: CM.navy,
                    side: const BorderSide(color: CM.navy), padding: const EdgeInsets.all(12)),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatSoporte())),
                icon: const Icon(Icons.support_agent), label: const Text('Soporte en línea'))),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF25D366),
                    side: const BorderSide(color: Color(0xFF25D366)), padding: const EdgeInsets.all(12)),
                onPressed: () async {
                  final url = await ApiChofer.whatsapp();
                  if (url.isEmpty) {
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('El grupo de WhatsApp aún no está configurado')));
                    return;
                  }
                  await Sistema.abrirUrl(url);
                },
                icon: const Icon(Icons.chat), label: const Text('Unirme al grupo de WhatsApp de choferes'))),
              TextButton.icon(
                onPressed: () => Sistema.abrirUrl('https://taxixpress.solution-webs.com/privacidad.html'),
                icon: const Icon(Icons.privacy_tip_outlined, size: 18, color: CM.navy),
                label: const Text('Política de privacidad', style: TextStyle(color: CM.navy))),
              TextButton.icon(
                onPressed: _eliminarMiCuenta,
                icon: const Icon(Icons.delete_forever, size: 18, color: Colors.red),
                label: const Text('Eliminar mi cuenta', style: TextStyle(color: Colors.red))),
              TextButton(
                onPressed: () async {
                  await ServicioChofer.detener();
                  await ApiChofer.borrarSesion();
                  if (context.mounted) {
                    Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const PuertaChofer()), (_) => false);
                  }
                },
                child: const Text('Cerrar sesión', style: TextStyle(color: Colors.red))),
            ])),
    );
  }
}

// ---------------- BILLETERA / RECARGA ----------------
class RecargarSaldo extends StatefulWidget {
  const RecargarSaldo({super.key});
  @override
  State<RecargarSaldo> createState() => _RecargarSaldoState();
}

class _RecargarSaldoState extends State<RecargarSaldo> {
  Map<String, dynamic>? datos;
  final montoC = TextEditingController();
  final comprobanteC = TextEditingController();
  bool enviando = false;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    try {
      final b = await ApiChofer.billetera();
      if (!mounted) return;
      setState(() {
        datos = b;
        if (montoC.text.isEmpty) montoC.text = '${b['recarga_minima'] ?? 1500}';
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _enviar() async {
    final monto = double.tryParse(montoC.text.trim()) ?? 0;
    final min = (datos?['recarga_minima'] as num?)?.toDouble() ?? 1500;
    if (monto < min) { _snack('La recarga mínima es ${min.toStringAsFixed(0)} CUP'); return; }
    if (comprobanteC.text.trim().isEmpty) { _snack('Copia y pega el texto de tu comprobante'); return; }
    setState(() => enviando = true);
    try {
      final estado = await ApiChofer.recargar(monto, comprobanteC.text.trim());
      if (mounted) {
        _snack(estado == 'aprobada' ? '¡Recarga acreditada! Ya tienes el saldo.' : 'Recarga enviada. Quedó en revisión.');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) _snack('Error: $e');
    }
    setState(() => enviando = false);
  }

  Widget _ovalDato(IconData icono, String etiqueta, String valor) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.only(left: 18, right: 6, top: 6, bottom: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: CM.navy.withValues(alpha: 0.18)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 8, offset: const Offset(0, 3))],
      ),
      child: Row(children: [
        Icon(icono, color: CM.navy, size: 24),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(etiqueta, style: const TextStyle(fontSize: 11, color: Colors.grey)),
          SelectableText(valor,
              style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 17)),
        ])),
        IconButton(
          tooltip: 'Copiar',
          icon: const Icon(Icons.copy_rounded, color: CM.navy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: valor));
            _snack('Copiado: $valor');
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (datos == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final saldo = (datos!['saldo'] as num?)?.toDouble() ?? 0;
    final minimo = (datos!['saldo_minimo'] as num?)?.toDouble() ?? 500;
    final minRec = (datos!['recarga_minima'] as num?)?.toDouble() ?? 1500;
    final recargas = (datos!['recargas'] as List?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('Mi saldo'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: saldo >= minimo ? CM.navy : const Color(0xFFB00020),
            borderRadius: BorderRadius.circular(18)),
          child: Column(children: [
            const Text('Saldo disponible', style: TextStyle(color: Colors.white70)),
            Text('${saldo.toStringAsFixed(0)} CUP',
                style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold)),
            if (saldo < minimo)
              Text('Mínimo para trabajar: ${minimo.toStringAsFixed(0)} CUP',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.account_balance_wallet, color: CM.navy, size: 18),
              SizedBox(width: 6),
              Text('Recargar saldo', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 16)),
            ]),
            const SizedBox(height: 8),
            const Text('Transfiere a:', style: TextStyle(color: Colors.grey)),
            if ((datos!['pago_tarjeta'] ?? '').toString().isNotEmpty)
              _ovalDato(Icons.credit_card, 'Tarjeta', '${datos!['pago_tarjeta']}'),
            if ((datos!['pago_telefono'] ?? '').toString().isNotEmpty)
              _ovalDato(Icons.phone, 'Teléfono', '${datos!['pago_telefono']}'),
            if ((datos!['datos_pago'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('${datos!['datos_pago']}', style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
            ],
            const SizedBox(height: 4),
            const Text('Luego copia y pega el texto de tu comprobante aquí abajo.',
                style: TextStyle(color: Colors.grey, fontSize: 12.5)),
          ])),
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFFF8E1), borderRadius: BorderRadius.circular(12), border: Border.all(color: CM.gold)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Para que se acredite automáticamente', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
            const SizedBox(height: 6),
            const Text('Al transferir en Transfermóvil, marca la casilla "El destinatario recibe mi número de móvil" (la primera):',
                style: TextStyle(fontSize: 12.5, color: Colors.black87)),
            const SizedBox(height: 8),
            ClipRRect(borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/ejemplo_movil.png', fit: BoxFit.contain)),
          ])),
        const SizedBox(height: 16),
        TextField(controller: montoC, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Monto a recargar (mínimo ${minRec.toStringAsFixed(0)})', border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: comprobanteC, maxLines: 4, minLines: 2,
          decoration: const InputDecoration(
            labelText: 'Copie y pegue aquí su comprobante de pago',
            hintText: 'Pega el texto del mensaje de la transferencia',
            border: OutlineInputBorder(), alignLabelWithHint: true)),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(15)),
          onPressed: enviando ? null : _enviar,
          icon: enviando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload),
          label: Text(enviando ? 'ENVIANDO...' : 'ENVIAR RECARGA', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
        if (recargas.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text('Mis recargas', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
          const SizedBox(height: 6),
          ...recargas.map((r) {
            final est = '${r['estado']}';
            final color = est == 'aprobada' ? Colors.green : est == 'rechazada' ? Colors.red : Colors.orange;
            return ListTile(dense: true,
              leading: Icon(est == 'aprobada' ? Icons.check_circle : est == 'rechazada' ? Icons.cancel : Icons.hourglass_bottom, color: color),
              title: Text('${(r['monto'] as num?)?.toStringAsFixed(0)} CUP'),
              trailing: Text(est, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)));
          }),
        ],
      ]),
    );
  }
}

// Botón SOS: hay que mantenerlo pulsado 2 segundos para enviar la emergencia.
class _SosButton extends StatefulWidget {
  final VoidCallback onActivate;
  const _SosButton({required this.onActivate});
  @override
  State<_SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<_SosButton> {
  Timer? _disparo;
  Timer? _anim;
  final Stopwatch _reloj = Stopwatch();
  double _progreso = 0;
  bool _presionando = false;

  void _start() {
    if (_presionando) return;
    _reloj.reset();
    setState(() { _presionando = true; _progreso = 0; });
    _reloj.start();
    _anim?.cancel();
    _anim = Timer.periodic(const Duration(milliseconds: 40), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() => _progreso = (_reloj.elapsedMilliseconds / 2000).clamp(0.0, 1.0));
      if (_progreso >= 1) t.cancel();
    });
    _disparo = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _cancel();
      widget.onActivate();
    });
  }

  void _cancel() {
    _disparo?.cancel();
    _anim?.cancel();
    if (mounted) setState(() { _presionando = false; _progreso = 0; });
  }

  @override
  void dispose() {
    _disparo?.cancel();
    _anim?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Mantén 2 segundos para emergencia',
      child: Listener(
        onPointerDown: (_) => _start(),
        onPointerUp: (_) => _cancel(),
        onPointerCancel: (_) => _cancel(),
        child: SizedBox(width: 62, height: 62, child: Stack(alignment: Alignment.center, children: [
          if (_presionando)
            SizedBox(width: 62, height: 62, child: CircularProgressIndicator(
                value: _progreso.clamp(0, 1), color: Colors.white,
                backgroundColor: Colors.white24, strokeWidth: 4)),
          Container(width: 56, height: 56,
            decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 6)]),
            child: const Center(child: Text('SOS',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)))),
        ])),
      ),
    );
  }
}

// ---------------- MI GARAJE ----------------
String _nombreCat(String id) {
  switch (id) {
    case 'moto': return '🏍️ Moto';
    case 'triciclo': return '🚲 Triciclo';
    case 'confort': return '🚙 Confort';
    case 'auto':
    default: return '🚗 Carro';
  }
}

class MiGaraje extends StatefulWidget {
  const MiGaraje({super.key});
  @override
  State<MiGaraje> createState() => _MiGarajeState();
}

class _MiGarajeState extends State<MiGaraje> {
  List<Map<String, dynamic>> vehiculos = [];
  bool cargando = true;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    final v = await ApiChofer.vehiculos();
    if (!mounted) return;
    setState(() { vehiculos = v; cargando = false; });
  }

  String _url(String? u) => (u == null || u.isEmpty) ? '' : (u.startsWith('http') ? u : ApiChofer.base + u);

  Future<void> _activar(Map<String, dynamic> v) async {
    try {
      await ApiChofer.setVehiculoActivo((v['id'] as num).toInt());
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ahora trabajas con ${_nombreCat((v['categoria'] ?? '').toString())}')));
      await _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mi Garaje'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: CM.gold, foregroundColor: CM.navy,
        icon: const Icon(Icons.add),
        label: const Text('Añadir vehículo'),
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AgregarVehiculo()));
          _cargar();
        }),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : vehiculos.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(24),
                  child: Text('No tienes vehículos. Toca "Añadir vehículo".', textAlign: TextAlign.center)))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                  itemCount: vehiculos.length,
                  itemBuilder: (_, i) {
                    final v = vehiculos[i];
                    final aprobado = (v['aprobado'] ?? 0) == 1;
                    final rechazado = (v['rechazado'] ?? 0) == 1;
                    final activo = (v['activo'] ?? 0) == 1;
                    final foto = _url(v['foto']?.toString());
                    final estado = rechazado ? 'Rechazado' : (aprobado ? (activo ? 'Activo' : 'Aprobado') : 'Pendiente');
                    final colorEstado = rechazado ? Colors.red : (aprobado ? (activo ? Colors.green : Colors.blueGrey) : Colors.orange);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: activo ? CM.gold : Colors.black12, width: activo ? 2 : 1)),
                      child: Column(children: [
                        Row(children: [
                          ClipRRect(borderRadius: BorderRadius.circular(10),
                            child: foto.isNotEmpty
                                ? Image.network(foto, width: 84, height: 64, fit: BoxFit.cover)
                                : Container(width: 84, height: 64, color: Colors.black12, child: const Icon(Icons.directions_car, size: 34))),
                          const SizedBox(width: 12),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(_nombreCat((v['categoria'] ?? '').toString()),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                            Text('${v['marca'] ?? ''} ${v['modelo'] ?? ''}'.trim(), style: const TextStyle(fontSize: 14)),
                            Text('${v['color'] ?? ''} · ${v['chapa'] ?? ''}'.trim(), style: const TextStyle(color: Colors.black54, fontSize: 12)),
                            const SizedBox(height: 4),
                            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: colorEstado.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                              child: Text(estado, style: TextStyle(color: colorEstado, fontWeight: FontWeight.bold, fontSize: 12))),
                            if (rechazado && (v['motivo'] ?? '').toString().isNotEmpty)
                              Padding(padding: const EdgeInsets.only(top: 4),
                                  child: Text('Motivo: ${v['motivo']}', style: const TextStyle(color: Colors.red, fontSize: 12))),
                          ])),
                        ]),
                        const SizedBox(height: 8),
                        if (aprobado && !activo)
                          SizedBox(width: double.infinity, child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
                            onPressed: () => _activar(v),
                            icon: const Icon(Icons.check_circle_outline),
                            label: const Text('Trabajar con este'))),
                        if (activo)
                          const Row(children: [Icon(Icons.check_circle, color: Colors.green), SizedBox(width: 8),
                              Text('Trabajando con este', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold))]),
                      ]),
                    );
                  }),
    );
  }
}

class AgregarVehiculo extends StatefulWidget {
  const AgregarVehiculo({super.key});
  @override
  State<AgregarVehiculo> createState() => _AgregarVehiculoState();
}

class _AgregarVehiculoState extends State<AgregarVehiculo> {
  String categoria = 'auto';
  final marca = TextEditingController(), modelo = TextEditingController(), color = TextEditingController(), chapa = TextEditingController();
  String? foto, fotoMatricula;
  bool enviando = false;

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _pick(String cual) async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, imageQuality: 80);
    if (f == null) return;
    setState(() {
      if (cual == 'v') foto = f.path;
      else fotoMatricula = f.path;
    });
  }

  Future<void> _enviar() async {
    if (marca.text.trim().isEmpty || modelo.text.trim().isEmpty || chapa.text.trim().isEmpty) {
      _snack('Completa marca, modelo y matrícula'); return;
    }
    if (foto == null || fotoMatricula == null) {
      _snack('La foto del vehículo y la de la matrícula son obligatorias'); return;
    }
    setState(() => enviando = true);
    try {
      await ApiChofer.agregarVehiculo(
          categoria: categoria, marca: marca.text.trim(), modelo: modelo.text.trim(),
          color: color.text.trim(), chapa: chapa.text.trim(),
          foto: foto!, fotoMatricula: fotoMatricula!);
      if (mounted) { _snack('Vehículo enviado. Espera la aprobación del admin.'); Navigator.pop(context); }
    } catch (e) {
      if (mounted) _snack('$e');
    }
    if (mounted) setState(() => enviando = false);
  }

  Widget _fotoBox(String etiqueta, String? path, String cual) {
    return Expanded(child: InkWell(onTap: () => _pick(cual), child: Column(children: [
      Container(height: 96, width: double.infinity,
        decoration: BoxDecoration(border: Border.all(color: Colors.grey), borderRadius: BorderRadius.circular(10)),
        child: path != null
            ? ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.file(File(path), fit: BoxFit.cover))
            : const Icon(Icons.add_a_photo, size: 32)),
      const SizedBox(height: 4),
      Text(etiqueta, style: const TextStyle(fontSize: 12), textAlign: TextAlign.center),
    ])));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Añadir vehículo'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Tipo de vehículo *', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: ['auto', 'moto', 'triciclo', 'confort'].map((c) {
          return ChoiceChip(label: Text(_nombreCat(c)), selected: categoria == c,
              onSelected: (_) => setState(() => categoria = c));
        }).toList()),
        const SizedBox(height: 16),
        TextField(controller: marca, decoration: const InputDecoration(labelText: 'Marca *', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: modelo, decoration: const InputDecoration(labelText: 'Modelo *', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: color, decoration: const InputDecoration(labelText: 'Color', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: chapa, textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Número de matrícula *', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        const Text('Fotos (obligatorias) *', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Row(children: [
          _fotoBox('Foto del vehículo', foto, 'v'),
          const SizedBox(width: 8),
          _fotoBox('Foto de la matrícula', fotoMatricula, 'm'),
        ]),
        const SizedBox(height: 20),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
          onPressed: enviando ? null : _enviar,
          child: enviando
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : const Text('ENVIAR SOLICITUD'))),
        const SizedBox(height: 8),
        const Text('El administrador revisará tu vehículo antes de que puedas usarlo.',
            style: TextStyle(color: Colors.black54, fontSize: 12)),
      ])),
    );
  }
}

// ---- Soporte en línea: chat del chofer con los operadores ----
class ChatSoporte extends StatefulWidget {
  const ChatSoporte({super.key});
  @override
  State<ChatSoporte> createState() => _ChatSoporteState();
}

class _ChatSoporteState extends State<ChatSoporte> {
  List<Map<String, dynamic>> ms = [];
  final msgC = TextEditingController();
  final scroll = ScrollController();
  Timer? _timer;
  bool cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _cargar());
  }

  @override
  void dispose() {
    _timer?.cancel();
    msgC.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final r = await ApiChofer.soporte();
      if (!mounted) return;
      setState(() { ms = r; cargando = false; });
      _abajo();
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  void _abajo() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  Future<void> _enviar() async {
    final t = msgC.text.trim();
    if (t.isEmpty) return;
    msgC.clear();
    setState(() => ms.add({'id': -1, 'de': 'chofer', 'texto': t}));
    _abajo();
    try {
      await ApiChofer.enviarSoporte(t);
      await _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _burbuja(Map<String, dynamic> m) {
    final mio = m['de'] == 'chofer';
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
        decoration: BoxDecoration(
          color: mio ? const Color(0xFFFFF3C4) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.black12),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!mio && m['operadorNombre'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(m['operadorNombre'].toString(),
                  style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 12.5)),
            ),
          Text(m['texto'].toString(), style: const TextStyle(fontSize: 15)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(
          title: const Text('Soporte en línea'),
          backgroundColor: CM.navy,
          foregroundColor: Colors.white),
      body: Column(children: [
        Expanded(
          child: cargando
              ? const Center(child: CircularProgressIndicator())
              : (ms.isEmpty
                  ? const Center(
                      child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Escribe tu mensaje y un operador te responderá lo antes posible.',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                    ))
                  : ListView.builder(
                      controller: scroll,
                      itemCount: ms.length,
                      itemBuilder: (_, i) => _burbuja(ms[i]))),
        ),
        SafeArea(
          child: Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: Row(children: [
              Expanded(
                child: TextField(
                    controller: msgC,
                    decoration: const InputDecoration(
                        hintText: 'Escribe un mensaje...', border: OutlineInputBorder()),
                    onSubmitted: (_) => _enviar()),
              ),
              const SizedBox(width: 8),
              IconButton(onPressed: _enviar, icon: const Icon(Icons.send, color: CM.navy)),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ---------------- RESERVAS (vista del chofer) ----------------
class ReservasChofer extends StatefulWidget {
  const ReservasChofer({super.key});
  @override
  State<ReservasChofer> createState() => _ReservasChoferState();
}

class _ReservasChoferState extends State<ReservasChofer> with SingleTickerProviderStateMixin {
  late TabController _tab;
  List<Map<String, dynamic>> disponibles = [];
  List<Map<String, dynamic>> misReservas = [];
  bool cargando = true;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _cargar();
  }

  @override
  void dispose() { _tab.dispose(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final d = await ApiChofer.reservasDisponibles();
      final m = await ApiChofer.reservasChofer();
      if (!mounted) return;
      setState(() { disponibles = d; misReservas = m; cargando = false; });
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  String _fechaHora(Map<String, dynamic> r) {
    final f = (r['fecha'] ?? '').toString();
    final h = (r['hora'] ?? '').toString();
    return '$f  $h';
  }

  Future<void> _aceptar(Map<String, dynamic> r) async {
    try {
      await ApiChofer.aceptarReserva((r['id'] as num).toInt());
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reserva confirmada. El cliente fue avisado.')));
      _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _tarjeta(Map<String, dynamic> r, {bool conBoton = false}) {
    final est = (r['status'] ?? '').toString();
    final color = est == 'confirmada' ? Colors.green : est == 'cancelada' ? Colors.red : Colors.orange;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.4), width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.event, color: CM.navy, size: 20),
          const SizedBox(width: 6),
          Expanded(child: Text(_fechaHora(r),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy))),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
            child: Text(est == 'confirmada' ? 'Confirmada' : est == 'disponible' ? 'Disponible' : 'Cancelada',
                style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12))),
        ]),
        const SizedBox(height: 8),
        Text('📍 ${(r['oDireccion'] ?? 'Origen').toString()}',
            style: const TextStyle(fontSize: 14)),
        Text('🏁 ${(r['dDireccion'] ?? 'Destino').toString()}',
            style: const TextStyle(fontSize: 14)),
        const SizedBox(height: 4),
        if (((r['km'] as num?)?.toDouble() ?? 0) == 0)
          Text('💵 \$${(r['precio'] as num?)?.toStringAsFixed(0) ?? '0'} USD (tarifa fija)',
              style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 13.5))
        else
          Text('${(r['km'] as num?)?.toStringAsFixed(1) ?? '0'} km • ~${((r['km'] as num?)?.toDouble() ?? 0) / 30 * 60}.0 min • ${(r['precio'] as num?)?.toStringAsFixed(0) ?? '0'} CUP',
              style: const TextStyle(color: Colors.grey, fontSize: 13)),
        Text('${_etiquetaVeh(r['vehiculo'])} • paga en ${r['pago'] ?? 'efectivo'}',
            style: const TextStyle(color: Colors.grey, fontSize: 13)),
        if (conBoton) ...[
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
            onPressed: () => _aceptar(r),
            icon: const Icon(Icons.check_circle),
            label: const Text('CONFIRMAR RESERVA'))),
        ],
      ]),
    );
  }

  String _etiquetaVeh(dynamic id) {
    switch (id.toString()) {
      case 'moto': return '🏍️ Moto';
      case 'triciclo': return '🚲 Triciclo';
      case 'confort': return '🚙 Confort';
      default: return '🚗 Auto básico';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reservas'),
        backgroundColor: CM.navy, foregroundColor: Colors.white,
        bottom: TabBar(controller: _tab, indicatorColor: CM.gold, tabs: const [
          Tab(text: 'Disponibles'), Tab(text: 'Confirmadas'),
        ]),
      ),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(controller: _tab, children: [
              RefreshIndicator(onRefresh: _cargar, child: disponibles.isEmpty
                  ? ListView(children: const [Padding(padding: EdgeInsets.all(40),
                      child: Center(child: Text('No hay reservas disponibles ahora.')))])
                  : ListView(padding: const EdgeInsets.all(12),
                      children: disponibles.map((r) => _tarjeta(r, conBoton: true)).toList())),
              RefreshIndicator(onRefresh: _cargar, child: misReservas.isEmpty
                  ? ListView(children: const [Padding(padding: EdgeInsets.all(40),
                      child: Center(child: Text('No tienes reservas confirmadas.')))])
                  : ListView(padding: const EdgeInsets.all(12),
                      children: misReservas.map((r) => _tarjeta(r)).toList())),
            ]),
    );
  }
}

// ==================== NOTIFICACIONES (chofer) ====================
class NotificacionesChofer extends StatefulWidget {
  const NotificacionesChofer({super.key});
  @override
  State<NotificacionesChofer> createState() => _NotificacionesChoferState();
}

class _NotificacionesChoferState extends State<NotificacionesChofer> {
  List<Map<String, dynamic>>? lista;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    final r = await ApiChofer.notificaciones();
    if (!mounted) return;
    final l = (r['notificaciones'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    setState(() => lista = l);
    // Al abrirlas, se marcan como leídas (quita el puntito rojo).
    for (final n in l) {
      if (n['leida'] != 1) { try { await ApiChofer.leerNotificacion((n['id'] as num).toInt()); } catch (_) {} }
    }
  }

  Future<void> _borrar(int id) async {
    try { await ApiChofer.borrarNotificacion(id); } catch (_) {}
    if (mounted) setState(() => lista?.removeWhere((x) => x['id'] == id));
  }

  String _fecha(int? ms) {
    if (ms == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(title: const Text('Notificaciones'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: RefreshIndicator(onRefresh: _cargar, child: _cuerpo()),
    );
  }

  Widget _cuerpo() {
    if (lista == null) return const Center(child: CircularProgressIndicator());
    if (lista!.isEmpty) return ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('No tienes notificaciones.'))]);
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: lista!.length,
      itemBuilder: (_, i) {
        final n = lista![i];
        return Card(child: ListTile(
          leading: const Icon(Icons.notifications, color: CM.navy),
          title: Text('${n['titulo'] ?? 'Notificación'}', style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text('${n['mensaje'] ?? ''}\n${_fecha((n['creado'] as num?)?.toInt())}'),
          isThreeLine: true,
          trailing: IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red),
              tooltip: 'Eliminar', onPressed: () => _borrar((n['id'] as num).toInt())),
        ));
      },
    );
  }
}
