import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'gps.dart';
import 'telefono.dart';
import 'servicio.dart';
import 'sistema.dart';
import 'splash.dart';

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

void main() {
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
      home: const PantallaCarga(child: PuertaChofer()),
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

class _PuertaChoferState extends State<PuertaChofer> {
  bool logueado = false, esRegistro = true, enviado = false;
  bool mostrarEstado = false;
  bool enviando = false, validando = true;
  bool verClave = false;
  final reg = RegistroChofer();
  bool telVerificado = false;
  bool enviandoOtp = false;
  final codigoC = TextEditingController();
  final loginTelC = TextEditingController(text: '+53');
  final loginClaveC = TextEditingController();

  @override
  void initState() {
    super.initState();
    ApiChofer.cargarProvincia().then((_) => ApiChofer.cargarToken()).then((_) async {
      if (ApiChofer.token != null) {
        try {
          final p = await ApiChofer.perfil();
          final d = p['driver'];
          if (d != null && (d['aprobado'] ?? 0) == 1) {
            ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
            setState(() { logueado = true; validando = false; });
          } else {
            setState(() { mostrarEstado = true; validando = false; });
          }
          return;
        } catch (_) {
          await ApiChofer.borrarSesion();
        }
      }
      setState(() => validando = false);
    });
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  // Valida todo y, si está bien, envía el SMS y abre la ventana del código.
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

    setState(() => enviandoOtp = true);
    try {
      await ApiChofer.enviarOtp(reg.tel.text.trim());
    } catch (e) {
      if (mounted) setState(() => enviandoOtp = false);
      _snack('No se pudo enviar el SMS: $e');
      return;
    }
    if (!mounted) return;
    setState(() => enviandoOtp = false);
    _dialogoCodigo();
  }

  // Ventana para introducir el código enviado por SMS.
  void _dialogoCodigo() {
    codigoC.clear();
    bool verificando = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Introducir código enviado por SMS',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: CM.navy)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Te enviamos un código al ${reg.tel.text.trim()}.',
                style: const TextStyle(color: Colors.grey, fontSize: 13)),
            const SizedBox(height: 14),
            TextField(
                controller: codigoC,
                keyboardType: TextInputType.number,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Código de 6 dígitos', border: OutlineInputBorder())),
          ]),
          actions: [
            TextButton(
                onPressed: verificando ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
              onPressed: verificando
                  ? null
                  : () async {
                      final codigo = codigoC.text.trim();
                      if (codigo.length < 4) { _snack('Escribe el código que llegó por SMS'); return; }
                      setD(() => verificando = true);
                      try {
                        await ApiChofer.verificarOtp(reg.tel.text.trim(), codigo);
                      } catch (e) {
                        setD(() => verificando = false);
                        _snack('$e');
                        return;
                      }
                      if (!mounted) return;
                      telVerificado = true;
                      Navigator.pop(ctx);
                      await enviarSolicitud();
                    },
              child: verificando
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Aceptar'),
            ),
          ],
        );
      }),
    );
  }

  Future<void> enviarSolicitud() async {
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
    if (!telVerificado) {
      _snack('Verifica tu teléfono por SMS antes de enviar la solicitud.');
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
    setState(() => enviando = true);
    try {
      final j = await ApiChofer.solicitud(
        nombre: reg.nombre.text.trim(), telefono: reg.tel.text.trim(),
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
      setState(() { enviado = true; mostrarEstado = true; });
    } catch (e) {
      if (mounted) _snack('Error: $e');
    }
    setState(() => enviando = false);
  }

  Future<void> entrar() async {
    try {
      final j = await ApiChofer.login(loginTelC.text.trim(), loginClaveC.text);
      if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
      if (j['aprobado'] == true) {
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
        onSalir: () async {
          await ServicioChofer.detener();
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

  List<Widget> _contenido() {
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
  const PantallaEstado({super.key, required this.onAprobado, required this.onSalir});
  @override
  State<PantallaEstado> createState() => _PantallaEstadoState();
}

class _PantallaEstadoState extends State<PantallaEstado> {
  Timer? timer;
  bool cargando = true;
  bool rechazado = false;
  String motivo = '';
  String nombre = '';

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
            if (motivo.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.red.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
                child: Text(motivo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15))),
            const SizedBox(height: 12),
            const Text('Corrige lo indicado y vuelve a enviar tu solicitud desde la pestaña Registro.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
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
  Viaje({required this.id, required this.cliente, required this.telefono,
    required this.origen, required this.origenTxt, required this.destino,
    required this.destinoTxt, required this.km, required this.precio, required this.min,
    this.vehiculo = 'auto', this.pago = 'efectivo',
    this.pasajeros = 1, this.mascotas = false, this.equipaje = false,
    this.paradas = const [], this.paradasPos = const []});
}

class PantallaChofer extends StatefulWidget {
  const PantallaChofer({super.key});
  @override
  State<PantallaChofer> createState() => _PantallaChoferState();
}

class _PantallaChoferState extends State<PantallaChofer> {
  bool online = true; // conectado = listo para recibir viajes
  ml.MapLibreMapController? _mlCtrl;
  ml.MapLibreMapController? _mlCtrlViaje;
  ml.MapLibreMapController? _miCtrl; // controlador que dibuja mi ubicación
  LatLng miPos = ApiChofer.provincia.centro;
  double _pulso = 0;
  Timer? timerPulso;
  ml.Circle? _ondaCirculo;
  ml.Symbol? _yoFlecha;
  double _rumbo = -1;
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
  String? _miFoto;
  Timer? timerPos;
  Timer? timerChequeo;
  Timer? timerRuta;
  Timer? timerSolicitudes;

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

  @override
  void initState() {
    super.initState();
    _disclosureUbicacion();
    _cargar();
    _cargarBilletera();
    _cargarFoto();
    // Sin WebSockets: refrescamos la lista de solicitudes cada 6 seg
    timerSolicitudes = Timer.periodic(const Duration(seconds: 6), (_) {
      if (viajeActivo == null) { _cargar(); _cargarBilletera(); }
    _cargarAyuda();
    _cargarAyudasCercanas();
      _cargarAyudasCercanas();
    });
    // Asegura el servicio de notificaciones activo
    ApiChofer.cargarToken().then((_) {
      if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
    });
    // Reporta mi posición cada 12 seg (para el mapa del cliente)
    Future.delayed(const Duration(seconds: 2), () => _reportarPos());
    timerPos = Timer.periodic(const Duration(seconds: 4), (_) => _reportarPos());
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
    // Onda pulsante: solo actualiza el circulo (sin borrar el mapa).
    timerPulso = Timer.periodic(const Duration(milliseconds: 50), (_) => _animarPulso());
  }

  void _animarPulso() {
    final c = _miCtrl;
    if (c == null) return;
    _pulso += 0.025;
    if (_pulso > 1) _pulso = 0;
    try {
      if (_ondaCirculo != null) {
        c.updateCircle(_ondaCirculo!, ml.CircleOptions(
            circleRadius: 10 + 26 * _pulso,
            circleStrokeOpacity: (1 - _pulso) * 0.55));
      }
      if (_yoFlecha != null) {
        c.updateSymbol(_yoFlecha!, ml.SymbolOptions(
            geometry: ml.LatLng(miPos.latitude, miPos.longitude),
            iconRotate: _rumbo >= 0 ? _rumbo : 0));
      }
    } catch (_) {}
  }

  /// Dibuja mi posición: bola+flecha con onda (anillo) pulsante.
  Future<void> _miPunto(ml.MapLibreMapController c) async {
    _miCtrl = c;
    try {
      // Onda: anillo que se expande (sin relleno → no tapa la bola).
      _ondaCirculo = await c.addCircle(ml.CircleOptions(
          geometry: ml.LatLng(miPos.latitude, miPos.longitude),
          circleRadius: 10 + 26 * _pulso,
          circleColor: '#1E88E5',
          circleOpacity: 0,
          circleStrokeColor: '#1E88E5',
          circleStrokeWidth: 3,
          circleStrokeOpacity: (1 - _pulso) * 0.55));
      // Bola + flecha (dentro del PNG), girando según el rumbo.
      _yoFlecha = await c.addSymbol(ml.SymbolOptions(
          geometry: ml.LatLng(miPos.latitude, miPos.longitude),
          iconImage: 'yo_azul',
          iconSize: 0.42,
          iconRotate: _rumbo >= 0 ? _rumbo : 0));
    } catch (_) {}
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
      snack('Retomaste tu viaje #${v.id}');
    } catch (_) {}
  }

  Future<void> _reportarPos() async {
    try {
      final (p, h) = await Gps.posicionRapida();
      if (mounted) setState(() => miPos = p);
      _rumbo = h;
      ApiChofer.enviarPos(p.latitude, p.longitude, heading: h >= 0 ? h : null);
      // La bola/flecha se mueve sola con el timer de pulso (sin redibujar → sin parpadeo).
    } catch (_) {}
  }

  // Aviso de uso de ubicación (se muestra una sola vez, antes del permiso del sistema).
  Future<void> _disclosureUbicacion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('disclosure_ubicacion') == true) return;
      await prefs.setBool('disclosure_ubicacion', true);
      if (!mounted) return;
      await showDialog(context: context, builder: (_) => AlertDialog(
        title: const Text('Uso de tu ubicación'),
        content: const Text('TaxiXpress usa tu ubicación para mostrarte en el mapa, calcular el viaje y avisarte de solicitudes cercanas. Puedes desactivar el permiso cuando quieras en los ajustes del teléfono.'),
        actions: [
          TextButton(
            onPressed: () => Sistema.abrirUrl('https://taxixpress.solution-webs.com/privacidad.html'),
            child: const Text('Política de privacidad')),
          ElevatedButton(onPressed: () => Navigator.pop(context), child: const Text('Entendido')),
        ]));
    } catch (_) {}
  }

  @override
  void dispose() {
    timerSolicitudes?.cancel();
    timerPos?.cancel();
    timerChequeo?.cancel();
    timerRuta?.cancel();
    timerPulso?.cancel();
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
      setState(() => miPos = p);
      (viajeActivo != null ? _mlCtrlViaje : _mlCtrl)?.animateCamera(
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
        await c.addImage('veh_$id', data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      } catch (_) {}
    }
    // Mi ubicación (bola azul con flecha).
    try {
      final data = await rootBundle.load('assets/yo_azul.png');
      await c.addImage('yo_azul', data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {}
  }

  Future<void> _estiloListoBusqueda() async {
    await _cargarImagenes(_mlCtrl);
    await _redibujarBusqueda();
  }

  Future<void> _estiloListoViaje() async {
    await _cargarImagenes(_mlCtrlViaje);
    await _redibujarViaje();
  }

  Future<void> _redibujarBusqueda() async {
    final c = _mlCtrl;
    if (c == null) return;
    try { await c.clearCircles(); _ondaCirculo=null; _yoFlecha=null; } catch (_) { return; }
    try {
      await _miPunto(c);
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
  }

  void _tapCirculo(ml.Circle circle) {
    final id = circle.data?['ayudaId'];
    if (id == null) return;
    for (final a in ayudas) {
      if (a['id'] == id) { _verAyuda(a); return; }
    }
  }

  Future<void> _redibujarViaje() async {
    final c = _mlCtrlViaje;
    if (c == null) return;
    try { await c.clearLines(); await c.clearCircles(); _ondaCirculo=null; _yoFlecha=null; } catch (_) { return; }
    final v = viajeActivo;
    try {
      if (ruta.length >= 2) {
        await c.addLine(ml.LineOptions(
            geometry: ruta.map((p) => ml.LatLng(p.latitude, p.longitude)).toList(),
            lineColor: '#1565C0', lineWidth: 4));
      }
      await _miPunto(c);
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
  }

  void _encuadrarViaje(List<LatLng> pts) {
    if (pts.isEmpty) return;
    _mlCtrlViaje?.animateCamera(ml.CameraUpdate.newLatLngBounds(_boundsDe(pts),
        left: 40, right: 40, top: 40, bottom: 260));
  }

  void iniciarEnvio(Viaje v) {
    detenerEnvio();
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
  }

  void toggleOnline(bool v) {
    setState(() {
      online = v;
      if (!v) solicitudes = [];
    });
    Sistema.setOnline(v);
    ApiChofer.setOnline(v);
    if (v) _cargar();
    snack(v ? 'Listo para recibir viajes' : 'Desconectado');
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
      _redibujarBusqueda();
    } catch (e) {
      if (mounted) setState(() => sinConexion = true);
    }
  }

  Set<int> rechazados = {};

  Future<void> aceptar(Viaje v) async {
    setState(() => cargando = true);
    try {
      await ApiChofer.aceptar(v.id);
      setState(() { viajeActivo = v; faseViaje = 'esperando'; solicitudes = []; });
      // Traza la ruta desde mi ubicación hasta el cliente (recogida).
      // No forzamos encuadre: el mapa usa initialCameraFit al crearse.
      try { miPos = await Gps.posicion(); } catch (_) {}
      await trazar(miPos, v.origen, encuadrar: false);
      iniciarEnvio(v);
      ApiChofer.verViaje(v.id, (m) => aplicarEstadoViaje(m));
      // Chequeo cada 8 seg por si el socket falla
      timerChequeo?.cancel();
      timerChequeo = Timer.periodic(const Duration(seconds: 8), (_) async {
        if (viajeActivo == null) {
          timerChequeo?.cancel();
          return;
        }
        try {
          aplicarEstadoViaje(await ApiChofer.estadoViaje(viajeActivo!.id));
        } catch (_) {}
      });
    } catch (e) {
      snack('No se pudo aceptar: $e');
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
      snack('Cobrado ${v.precio.toStringAsFixed(0)} CUP');
      viajeActivo = null; faseViaje = ''; ruta = [];
      if (online) _cargar();
    });
  }

  // Vista de viaje activo: mapa a pantalla completa + tarjeta de control
  Widget _vistaViaje() {
    final v = viajeActivo!;
    return Stack(children: [
      Positioned.fill(
        child: ml.MapLibreMap(
          key: const ValueKey('mapa-viaje'),
          styleString: 'https://taxixpress.solution-webs.com/mapas/estilo.json',
          initialCameraPosition: ml.CameraPosition(
            target: ml.LatLng(v.origen.latitude, v.origen.longitude), zoom: 14),
          cameraTargetBounds: ml.CameraTargetBounds(_cubaLatLngBounds),
          minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
          logoEnabled: false,
          attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
          onMapCreated: (c) => _mlCtrlViaje = c,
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
                Text('${v.km.toStringAsFixed(1)} km • ${v.precio.toStringAsFixed(0)} CUP',
                    style: const TextStyle(color: Colors.grey)),
                Text('${_etiquetaVehiculo(v.vehiculo)} • paga en ${v.pago}',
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
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: () { setState(() => faseViaje = 'encurso');
                    ApiChofer.estado(v.id, 'encurso');
                    trazar(miPos, v.destino, encuadrar: true, via: v.paradasPos); },
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('INICIAR VIAJE',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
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
    if (!online) { if (mounted) setState(() => ayudas = []); _redibujarBusqueda(); return; }
    try {
      final list = await ApiChofer.ayudasActivas();
      if (mounted) setState(() => ayudas = list);
      _redibujarBusqueda();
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
                  key: const ValueKey('mapa-busqueda'),
                  styleString: 'https://taxixpress.solution-webs.com/mapas/estilo.json',
                  initialCameraPosition: ml.CameraPosition(
                    target: ml.LatLng(miPos.latitude, miPos.longitude), zoom: 12),
                  cameraTargetBounds: ml.CameraTargetBounds(_cubaLatLngBounds),
                  minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
                  logoEnabled: false,
                  attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
                  onMapCreated: (c) { _mlCtrl = c; c.onCircleTapped.add(_tapCirculo); },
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
                    Switch(value: online, activeColor: CM.navy, onChanged: toggleOnline),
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
                            child: Padding(padding: const EdgeInsets.all(10),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('#${s.id} • ${s.cliente}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                Text('📍 ${s.origenTxt}\n🏁 ${s.destinoTxt}\n${s.km.toStringAsFixed(1)} km • ~${s.min.toStringAsFixed(0)} min • ${s.precio.toStringAsFixed(0)} CUP\n${_etiquetaVehiculo(s.vehiculo)} • ${s.pago}'),
                                const SizedBox(height: 4),
                                Text(_detallesViaje(s), style: const TextStyle(fontSize: 12.5, color: CM.navy, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 8),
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
class PerfilChofer extends StatefulWidget {
  const PerfilChofer({super.key});
  @override
  State<PerfilChofer> createState() => _PerfilChoferState();
}

class _PerfilChoferState extends State<PerfilChofer> {
  Map<String, dynamic>? datos;
  List<Map<String, dynamic>> tarifas = [];
  bool avisosAyuda = true;
  final nombreC = TextEditingController(), carroC = TextEditingController(), chapaC = TextEditingController();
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
                      border: Border.all(color: CM.navy.withOpacity(0.25), width: 1.5)),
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
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
                onPressed: () async {
                  await ApiChofer.guardarPerfil(nombre: nombreC.text.trim(), carro: carroC.text.trim(), chapa: chapaC.text.trim());
                  if (context.mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado'))); Navigator.pop(context); }
                }, child: const Text('GUARDAR'))),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: avisosAyuda,
                activeColor: CM.navy,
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
  String? comprobante;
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
    if (comprobante == null) { _snack('Sube la foto del comprobante'); return; }
    setState(() => enviando = true);
    try {
      await ApiChofer.recargar(monto, comprobante!);
      if (mounted) { _snack('Recarga enviada. Espera la aprobación del administrador.'); Navigator.pop(context); }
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
        border: Border.all(color: CM.navy.withOpacity(0.18)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 8, offset: const Offset(0, 3))],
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
            const Text('Luego sube la foto del comprobante aquí abajo.',
                style: TextStyle(color: Colors.grey, fontSize: 12.5)),
          ])),
        const SizedBox(height: 16),
        TextField(controller: montoC, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Monto a recargar (mínimo ${minRec.toStringAsFixed(0)})', border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        CajaFoto(etiqueta: 'Foto del comprobante', path: comprobante, icono: Icons.receipt_long,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) setState(() => comprobante = p);
          }),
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
                              decoration: BoxDecoration(color: colorEstado.withOpacity(0.15), borderRadius: BorderRadius.circular(20)),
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
