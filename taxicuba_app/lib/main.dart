import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'gps.dart';
import 'lugares.dart';
import 'telefono.dart';
import 'splash.dart';
import 'sistema.dart';

// Identidad TaxiXpress — "Tu viaje, más cerca"
class CM {
  static const navy = Color(0xFF0A1E3C);
  static const navyLight = Color(0xFF14305C);
  static const gold = Color(0xFFFFC107);
  static const cyan = Color(0xFF29B6F6);
  static const cardShadow = [
    BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, -4)),
  ];
}

void main() {
  runApp(const TaxiXpressApp());
}

class TaxiXpressApp extends StatelessWidget {
  const TaxiXpressApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaxiXpress',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: CM.navy),
      home: const PantallaCarga(child: Puerta()),
    );
  }
}

// Puerta VPS: login con teléfono cubano (+53). Google llega en fase 2.
class Puerta extends StatefulWidget {
  const Puerta({super.key});
  @override
  State<Puerta> createState() => _PuertaState();
}

class _PuertaState extends State<Puerta> {
  bool cargando = true;
  bool logueado = false;
  String modo = 'entrar'; // 'entrar' | 'registrar'
  int paso = 0; // 0 = datos, 1 = código SMS (solo al registrarse)
  bool enviando = false;
  bool verClave = false;
  final nombreC = TextEditingController();
  final telC = TextEditingController(text: '+53');
  final claveC = TextEditingController();
  final clave2C = TextEditingController();
  final codigoC = TextEditingController();
  @override
  void initState() {
    super.initState();
    Api.cargarProvincia().then((_) => Api.cargarToken()).then((_) async {
      if (Api.token != null) {
        try {
          await Api.perfil(); // valida que el token siga vivo en el servidor
          await cargarTarifas();
          setState(() { logueado = true; cargando = false; });
          return;
        } catch (_) {
          await Api.borrarSesion();
        }
      }
      await cargarTarifas();
      setState(() => cargando = false);
    });
  }

  void snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void ir(String m) => setState(() { modo = m; paso = 0; });

  // ENTRAR: teléfono + contraseña, sin código (ya está registrado).
  Future<void> login() async {
    if (telC.text.trim().length < 8 || claveC.text.isEmpty) {
      snack('Pon tu teléfono y tu contraseña');
      return;
    }
    setState(() => enviando = true);
    try {
      await Api.loginCliente(telefono: telC.text.trim(), clave: claveC.text);
      if (mounted) setState(() { logueado = true; enviando = false; });
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      snack('$e');
    }
  }

  // REGISTRO paso 1: valida, avisa si el número ya existe y pide el SMS.
  Future<void> registrarPedirCodigo() async {
    if (nombreC.text.trim().isEmpty || telC.text.trim().length < 8) {
      snack('Pon tu nombre y teléfono');
      return;
    }
    if (claveC.text.length < 6) {
      snack('La contraseña debe tener al menos 6 caracteres');
      return;
    }
    if (claveC.text != clave2C.text) {
      snack('Las contraseñas no coinciden');
      return;
    }
    setState(() => enviando = true);
    try {
      final ex = await Api.clienteExiste(telC.text.trim());
      if (ex['existe'] == true && ex['tiene_clave'] == true) {
        if (mounted) setState(() => enviando = false);
        snack('Ese número ya está registrado. Entra o recupera tu contraseña.');
        return;
      }
      await Api.enviarOtp(telC.text.trim());
      if (mounted) setState(() { paso = 1; enviando = false; });
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      snack('No se pudo enviar el código: $e');
    }
  }

  // REGISTRO paso 2: verifica el código y crea la cuenta (una sola vez).
  Future<void> registrar() async {
    final codigo = codigoC.text.trim();
    if (codigo.length < 4) { snack('Escribe el código que te llegó'); return; }
    setState(() => enviando = true);
    try {
      await Api.verificarOtp(telC.text.trim(), codigo);
      await Api.registrarCliente(
          nombre: nombreC.text.trim(), telefono: telC.text.trim(), clave: claveC.text);
      if (mounted) setState(() { logueado = true; enviando = false; });
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      snack('$e');
    }
  }

  // RECUPERAR paso 1: comprueba que la cuenta exista y pide el SMS.
  Future<void> recuperarPedirCodigo() async {
    if (telC.text.trim().length < 8) { snack('Pon tu teléfono'); return; }
    setState(() => enviando = true);
    try {
      final ex = await Api.clienteExiste(telC.text.trim());
      if (ex['existe'] != true) {
        if (mounted) setState(() => enviando = false);
        snack('No tienes cuenta con ese teléfono. Regístrate primero.');
        return;
      }
      await Api.enviarOtp(telC.text.trim());
      if (mounted) setState(() { paso = 1; enviando = false; });
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      snack('No se pudo enviar el código: $e');
    }
  }

  // RECUPERAR paso 2: verifica el código y cambia la contraseña.
  Future<void> recuperar() async {
    final codigo = codigoC.text.trim();
    if (codigo.length < 4) { snack('Escribe el código que te llegó'); return; }
    if (claveC.text.length < 6) { snack('La contraseña debe tener al menos 6 caracteres'); return; }
    if (claveC.text != clave2C.text) { snack('Las contraseñas no coinciden'); return; }
    setState(() => enviando = true);
    try {
      await Api.verificarOtp(telC.text.trim(), codigo);
      await Api.resetCliente(telefono: telC.text.trim(), clave: claveC.text);
      if (mounted) setState(() { logueado = true; enviando = false; });
    } catch (e) {
      if (mounted) setState(() => enviando = false);
      snack('$e');
    }
  }

  // ---- Estilos reutilizables ----
  Widget _input(TextEditingController c, String label, IconData icon,
      {bool oculto = false, TextInputType? tipo, bool ojo = true}) {
    return TextField(
      controller: c,
      obscureText: oculto && !verClave,
      keyboardType: tipo,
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

  Widget _boton(String txt, VoidCallback? fn) => SizedBox(
        width: double.infinity,
        height: 54,
        child: ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: CM.navy,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: enviando ? null : fn,
            child: enviando
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(txt, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: .4))),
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
                value: Api.provincia,
                isExpanded: true,
                icon: const Icon(Icons.keyboard_arrow_down),
                items: provincias.map((p) => DropdownMenuItem(value: p, child: Text(p.nombre))).toList(),
                onChanged: (p) { if (p != null) Api.elegirProvincia(p).then((_) => setState(() {})); },
              ),
            ),
          ),
        ]),
      );

  Widget _link(String txt, VoidCallback fn, {bool negrita = false}) => TextButton(
        onPressed: enviando ? null : fn,
        child: Text(txt,
            textAlign: TextAlign.center,
            style: TextStyle(color: CM.navy, fontSize: 13.5, fontWeight: negrita ? FontWeight.bold : FontWeight.w500)),
      );

  String get _titulo {
    if (modo == 'registrar') return paso == 0 ? 'Crear cuenta' : 'Verifica tu teléfono';
    if (modo == 'recuperar') return paso == 0 ? 'Recuperar contraseña' : 'Nueva contraseña';
    return 'Bienvenido';
  }

  String get _subtitulo {
    if (modo == 'registrar') {
      return paso == 0 ? 'Regístrate una sola vez' : 'Escribe el código que te enviamos por SMS';
    }
    if (modo == 'recuperar') {
      return paso == 0
          ? 'Te enviaremos un SMS para confirmar tu teléfono'
          : 'Escribe el código y tu nueva contraseña';
    }
    return 'Entra con tu teléfono y contraseña';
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
          const Text('Tu viaje, más cerca', style: TextStyle(color: CM.gold, fontSize: 13)),
        ]),
      );

  List<Widget> _contenido() {
    final l = <Widget>[];
    l.add(Row(children: [
      if (modo != 'entrar')
        IconButton(
          onPressed: enviando ? null : () => ir('entrar'),
          icon: const Icon(Icons.arrow_back),
          color: CM.navy,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          tooltip: 'Volver',
        ),
      if (modo != 'entrar') const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_titulo, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: CM.navy)),
          const SizedBox(height: 2),
          Text(_subtitulo, style: TextStyle(color: Colors.grey[600], fontSize: 13.5)),
        ]),
      ),
    ]));
    l.add(const SizedBox(height: 18));
    l.add(_provincia());
    l.add(const SizedBox(height: 16));

    if (modo == 'entrar') {
      l.add(_input(telC, 'Teléfono +53...', Icons.phone, tipo: TextInputType.phone));
      l.add(const SizedBox(height: 12));
      l.add(_input(claveC, 'Contraseña', Icons.lock, oculto: true));
      l.add(const SizedBox(height: 22));
      l.add(_boton('ENTRAR', login));
      l.add(const SizedBox(height: 4));
      l.add(_link('¿Olvidaste tu contraseña?', () => ir('recuperar')));
      l.add(_link('¿No tienes cuenta? Regístrate', () => ir('registrar'), negrita: true));
    } else if (modo == 'registrar' && paso == 0) {
      l.add(_input(nombreC, 'Tu nombre', Icons.person));
      l.add(const SizedBox(height: 12));
      l.add(_input(telC, 'Teléfono +53...', Icons.phone, tipo: TextInputType.phone));
      l.add(const SizedBox(height: 12));
      l.add(_input(claveC, 'Contraseña (mínimo 6)', Icons.lock, oculto: true));
      l.add(const SizedBox(height: 12));
      l.add(_input(clave2C, 'Repetir contraseña', Icons.lock_outline, oculto: true, ojo: false));
      l.add(const SizedBox(height: 22));
      l.add(_boton('ENVIAR CÓDIGO', registrarPedirCodigo));
      l.add(const SizedBox(height: 8));
      l.add(const Text('Te enviaremos un código por SMS. Solo hace falta una vez.',
          style: TextStyle(color: Colors.grey, fontSize: 12), textAlign: TextAlign.center));
      l.add(const SizedBox(height: 4));
      l.add(_link('¿Ya tienes cuenta? Entra', () => ir('entrar')));
    } else if (modo == 'registrar' && paso == 1) {
      l.add(_input(codigoC, 'Código de 6 dígitos', Icons.sms, tipo: TextInputType.number));
      l.add(const SizedBox(height: 22));
      l.add(_boton('VERIFICAR Y CREAR CUENTA', registrar));
      l.add(const SizedBox(height: 4));
      l.add(_link('Cambiar número', () => setState(() => paso = 0)));
    } else if (modo == 'recuperar' && paso == 0) {
      l.add(_input(telC, 'Teléfono +53...', Icons.phone, tipo: TextInputType.phone));
      l.add(const SizedBox(height: 22));
      l.add(_boton('ENVIAR CÓDIGO', recuperarPedirCodigo));
      l.add(const SizedBox(height: 4));
      l.add(_link('Volver a Entrar', () => ir('entrar')));
    } else {
      l.add(_input(codigoC, 'Código de 6 dígitos', Icons.sms, tipo: TextInputType.number));
      l.add(const SizedBox(height: 12));
      l.add(_input(claveC, 'Nueva contraseña (mínimo 6)', Icons.lock, oculto: true));
      l.add(const SizedBox(height: 12));
      l.add(_input(clave2C, 'Repetir contraseña', Icons.lock_outline, oculto: true, ojo: false));
      l.add(const SizedBox(height: 22));
      l.add(_boton('CAMBIAR CONTRASEÑA', recuperar));
      l.add(const SizedBox(height: 4));
      l.add(_link('Cambiar número', () => setState(() => paso = 0)));
    }
    return l;
  }

  @override
  Widget build(BuildContext context) {
    if (cargando) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (logueado) return const Home();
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
}

// Estado global del viaje
class TripStore extends ChangeNotifier {
  LatLng? origen;
  LatLng? destino;
  List<LatLng> paradas = [];      // paradas intermedias
  List<String> paradasTxt = [];
  List<LatLng> ruta = [];
  double km = 0;
  double min = 0;
  double base = 100;
  double precioKm = 250;
  List<Map<String, dynamic>> tipos = []; // tipos de vehículo (moto, triciclo, auto, confort)
  String tipoSel = 'auto';
  String pago = 'efectivo'; // efectivo | transferencia
  int pasajeros = 1;        // 1..4
  bool mascotas = false;
  bool equipaje = false;
  String estado = 'idle'; // idle, buscando, ofrecido, aceptado, terminado
  String choferNombre = '';
  String choferId = '';
  int tripId = 0;
  Map<String, dynamic>? oferta;
  LatLng? posTaxi; // posición en vivo del chofer
  LatLng? posTaxiPrev; // posición anterior (para interpolar el movimiento)
  int posTaxiMs = 0; // instante en que llegó la última posición
  String origenTxt = 'Detectando ubicación...';
  String destinoTxt = '';
  String mensaje = 'Toca "Origen" y luego toca el mapa. Después "Destino" y toca el mapa.';

  /// Tipos activos, para el selector.
  List<Map<String, dynamic>> get tiposActivos =>
      tipos.where((t) => t['activo'] != false).toList();

  Map<String, dynamic>? tipoPorId(String id) {
    for (final t in tipos) {
      if (t['id'] == id) return t;
    }
    return null;
  }

  double precioDe(String id) {
    final t = tipoPorId(id);
    if (t == null) return base + km * precioKm;
    return (t['base'] as num).toDouble() + km * (t['km'] as num).toDouble();
  }

  // Pago en transferencia: se suma un 10% de recargo.
  double get _recargoTransferencia => pago == 'transferencia' ? 1.10 : 1.0;

  double precioFinalDe(String id) => precioDe(id) * _recargoTransferencia;

  double get total => precioFinalDe(tipoSel);

  void update() => notifyListeners();
}
final store = TripStore();

/// Carga tarifas y tipos de vehículo desde el backend.
Future<void> cargarTarifas() async {
  try {
    final t = await Api.tarifas();
    store.base = (t['base'] as num).toDouble();
    store.precioKm = (t['precioKm'] as num).toDouble();
    if (t['tipos'] is List) {
      store.tipos = (t['tipos'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (store.tiposActivos.isNotEmpty && store.tipoPorId(store.tipoSel) == null) {
        store.tipoSel = store.tiposActivos.first['id'].toString();
      }
    }
    store.update();
  } catch (_) {}
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String modoTap = 'destino'; // el mapa siempre marca destino; el origen es tu GPS
  bool esperandoParada = false; // el próximo toque en el mapa coloca una parada
  ml.MapLibreMapController? _mlCtrl; // controlador del mapa MapLibre
  ml.MapLibreMapController? _mlCtrlVivo; // mapa del viaje en vivo
  ml.MapLibreMapController? _mlCtrlAjuste; // mapa de ajustar origen
  Timer? _tapTimer; // para distinguir un toque normal de un doble toque
  bool calculando = false;
  bool ajustandoOrigen = false;
  int tab = 0;
  Timer? timerChequeo;
  Timer? timerDrivers;
  Timer? timerMiPos; // (ya no se usa; la posición llega por el flujo)
  StreamSubscription<(LatLng, double, double)>? _subPos;
  bool _origenManual = false; // true si el usuario fijó el origen a mano
  LatLng? _ultimoGeo; // última posición usada para geocodificar la dirección
  LatLng? _miUbicacion; // mi posición real (para la flecha azul)
  double _rumbo = -1; // rumbo (brújula) para la flecha de mi ubicación
  List<Map<String, dynamic>> choferesCercanos = [];
  // --- Interpolación del taxi (para que se mueva suave, sin brincos) ---
  ml.Symbol? _taxiSymbol; // ícono del taxi (se mueve, no se redibuja)
  Timer? timerTaxi; // anima el deslizamiento del taxi
  LatLng? _taxiDesde; // posición inicial del tramo
  LatLng? _taxiHasta; // posición final del tramo
  double _taxiT = 1; // 0..1 avance del tramo
  int _taxiIni = 0; // ms en que arrancó el tramo
  int _taxiDur = 1200; // duración del deslizamiento (ms)
  // --- Interpolación de MI ubicación (punto azul) ---
  ml.Symbol? _yoSymbol; // ícono de mi ubicación (se mueve, no se redibuja)
  LatLng? _yoDesde;
  LatLng? _yoHasta;
  double _yoT = 1;
  int _yoIni = 0;
  int _yoDur = 900;

  @override
  void initState() {
    super.initState();
    store.addListener(() { setState(() {}); _redibujarSiCambio(); });
    _cargarDrivers();
    _disclosureUbicacion();
    cargarTarifas();
    timerDrivers = Timer.periodic(const Duration(seconds: 5), (_) => _cargarDrivers());
    // Ubicación en vivo: el GPS empuja cada lectura (sin preguntar cada 3 s).
    _subPos = Gps.flujo.listen(_onPosicion);
    // Anima el taxi y mi punto suavemente (interpolación).
    timerTaxi = Timer.periodic(const Duration(milliseconds: 50), (_) { _animarTaxi(); _animarYo(); });
  }

  /// Redibuja el mapa solo si cambió algo "estático" (ruta, destino, paradas,
  /// origen, choferes cercanos). Así el punto y el taxi no parpadean al moverse.
  int _firmaMapa = 0;
  void _redibujarSiCambio() {
    final firma = Object.hash(
        store.ruta.length, store.destino?.latitude, store.destino?.longitude,
        store.paradas.length, _origenManual, store.origen?.latitude,
        store.origen?.longitude, choferesCercanos.length);
    if (firma == _firmaMapa) return;
    _firmaMapa = firma;
    _redibujarMapa();
    _redibujarVivo();
  }

  /// Guarda mi nueva posición y arranca el deslizamiento desde la anterior.
  double _suavizarAngulo(double viejo, double nuevo) {
    if (viejo < 0) return nuevo;
    var diff = ((nuevo - viejo + 540) % 360) - 180;
    var r = viejo + diff * 0.25; // 25% hacia el nuevo valor
    if (r < 0) r += 360;
    if (r >= 360) r -= 360;
    return r;
  }

  void _setMiUbicacion(LatLng nueva, double rumbo) {
    final prev = _miUbicacion;
    // Suavizado ligero: sigue bien el movimiento pero quita el temblor.
    LatLng objetivo = nueva;
    if (prev != null) {
      objetivo = LatLng(
          prev.latitude * 0.35 + nueva.latitude * 0.65,
          prev.longitude * 0.35 + nueva.longitude * 0.65);
    }
    _miUbicacion = objetivo;
    // Rumbo suavizado (la flecha gira liso, sin brincos).
    _rumbo = _suavizarAngulo(_rumbo, rumbo);
    _yoDesde = prev ?? objetivo;
    _yoHasta = objetivo;
    _yoIni = DateTime.now().millisecondsSinceEpoch;
    final d = _haversine(_yoDesde!, _yoHasta!);
    _yoDur = (400 + d * 400).clamp(400, 1500).toInt();
    _yoT = 0;
  }

  /// Desliza mi punto azul entre la posición anterior y la nueva.
  void _animarYo() {
    final c = _mlCtrlVivo ?? _mlCtrl;
    if (c == null || _yoSymbol == null || _yoDesde == null || _yoHasta == null) return;
    final ahora = DateTime.now().millisecondsSinceEpoch;
    _yoT = ((ahora - _yoIni) / _yoDur).clamp(0.0, 1.0);
    final a = _yoDesde!, b = _yoHasta!;
    final lat = a.latitude + (b.latitude - a.latitude) * _yoT;
    final lng = a.longitude + (b.longitude - a.longitude) * _yoT;
    try {
      c.updateSymbol(_yoSymbol!, ml.SymbolOptions(
          geometry: ml.LatLng(lat, lng),
          iconRotate: _rumbo >= 0 ? _rumbo : 0));
    } catch (_) {}
  }

  /// Guarda la nueva posición del taxi y arranca el deslizamiento desde la anterior.
  void _setPosTaxi(LatLng nueva) {
    final prev = store.posTaxi;
    store.posTaxi = nueva;
    _taxiDesde = prev ?? nueva;
    _taxiHasta = nueva;
    _taxiIni = DateTime.now().millisecondsSinceEpoch;
    final d = _haversine(_taxiDesde!, _taxiHasta!);
    // A más distancia, más tiempo de deslizamiento (entre 0.8 y 3 s).
    _taxiDur = (800 + d * 300).clamp(800, 3000).toInt();
    _taxiT = 0;
  }

  /// Desliza el ícono del taxi entre la posición anterior y la nueva.
  void _animarTaxi() {
    final c = _mlCtrlVivo ?? _mlCtrl;
    if (c == null || _taxiSymbol == null || _taxiDesde == null || _taxiHasta == null) return;
    final ahora = DateTime.now().millisecondsSinceEpoch;
    _taxiT = ((ahora - _taxiIni) / _taxiDur).clamp(0.0, 1.0);
    final a = _taxiDesde!, b = _taxiHasta!;
    final lat = a.latitude + (b.latitude - a.latitude) * _taxiT;
    final lng = a.longitude + (b.longitude - a.longitude) * _taxiT;
    // Rumbo del tramo (para girar el ícono en el sentido de la marcha).
    final br = (atan2(b.longitude - a.longitude, b.latitude - a.latitude) * 180 / pi + 360) % 360;
    try {
      c.updateSymbol(_taxiSymbol!, ml.SymbolOptions(
          geometry: ml.LatLng(lat, lng),
          iconRotate: (b.latitude != a.latitude || b.longitude != a.longitude) ? br : 0));
    } catch (_) {}
  }

  /// Recibe una posición nueva del GPS (llega sola, en tiempo real).
  void _onPosicion((LatLng, double, double) dato) {
    if (!mounted) return;
    final (p, h, acc) = dato;
    // Descarta lecturas malas (GPS impreciso, ej. al perder señal o al mover
    // bruscamente el teléfono). Precisión > 40 m = basura.
    if (acc > 40) return;
    // Descarta "saltos" imposibles (> 120 m de golpe): ruido del GPS.
    if (_miUbicacion != null && _haversine(_miUbicacion!, p) > 0.12) return;
    _setMiUbicacion(p, h);
    // El origen sigue tu GPS solo si no lo fijaste a mano.
    if (!_origenManual) {
      final prev = store.origen;
      if (prev == null || _haversine(prev, p) > 0.008) store.origen = p;
    }
    // Refresca la dirección mostrada al moverte lo suficiente.
    final g = _ultimoGeo;
    if (g == null || _haversine(g, p) > 0.25) {
      _ultimoGeo = p;
      Lugares.nombreDe(p).then((nombre) {
        if (mounted && !_origenManual) { store.origenTxt = nombre; store.update(); }
      });
    }
    setState(() {});
  }

  // Aviso de uso de ubicación (una sola vez, antes del permiso del sistema).
  Future<void> _disclosureUbicacion() async {
    bool visto = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      visto = prefs.getBool('disclosure_ubicacion') == true;
      await prefs.setBool('disclosure_ubicacion', true);
    } catch (_) {}
    if (!mounted) { return; }
    if (!visto) {
      await showDialog(context: context, builder: (_) => AlertDialog(
        title: const Text('Uso de tu ubicación'),
        content: const Text('TaxiXpress usa tu ubicación para mostrarte en el mapa, calcular tu viaje y encontrar choferes cerca. Puedes desactivar el permiso cuando quieras en los ajustes del teléfono.'),
        actions: [
          TextButton(
            onPressed: () => Sistema.abrirUrl('https://taxixpress.solution-webs.com/privacidad.html'),
            child: const Text('Política de privacidad')),
          ElevatedButton(onPressed: () => Navigator.pop(context), child: const Text('Entendido')),
        ]));
    }
    _origenAutomatico();
  }

  @override
  void dispose() {
    timerDrivers?.cancel();
    timerChequeo?.cancel();
    timerMiPos?.cancel();
    timerTaxi?.cancel();
    _subPos?.cancel();
    super.dispose();
  }

  /// Al abrir: pone tu ubicación GPS como origen automáticamente.
  Future<void> _origenAutomatico() async {
    try {
      final p = await Gps.posicion();
      store.origen = p;
      _miUbicacion = p;
      _moverMapa(p, 15);
      store.origenTxt = await Lugares.nombreDe(p);
      store.mensaje = 'Origen detectado. Elige tu destino.';
      store.update();
    } catch (_) {
      store.origenTxt = '${Api.provincia.nombre}, Cuba';
      store.update();
    }
  }

  // Carga los choferes disponibles reales (para verlos en el mapa)
  Future<void> _cargarDrivers() async {
    try {
      final lista = await Api.driversCerca();
      final nuevos = lista.map<Map<String, dynamic>>((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return {
          'id': m['id'],
          'categoria': (m['categoria'] ?? 'auto').toString(),
          'pos': LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble()),
          'bearing': (m['bearing'] as num?)?.toDouble() ?? -1,
        };
      }).toList();
      if (mounted) setState(() => choferesCercanos = nuevos);
      _redibujarMapa();
    } catch (_) {}
  }

  double _haversine(LatLng a, LatLng b) {
    const r = 6371;
    final dLat = (b.latitude - a.latitude) * pi / 180;
    final dLon = (b.longitude - a.longitude) * pi / 180;
    final la1 = a.latitude * pi / 180, la2 = b.latitude * pi / 180;
    final h = sin(dLat / 2) * sin(dLat / 2) + cos(la1) * cos(la2) * sin(dLon / 2) * sin(dLon / 2);
    return 2 * r * asin(sqrt(h));
  }

  Future<void> trazarRuta() async {
    final o = store.origen, d = store.destino;
    if (o == null || d == null) return;
    final puntos = <LatLng>[o, ...store.paradas, d];
    setState(() => calculando = true);
    try {
      final coords = puntos.map((p) => '${p.longitude},${p.latitude}').join(';');
      final url = Uri.parse(
          'https://router.project-osrm.org/route/v1/driving/$coords?overview=full&geometries=geojson');
      final resp = await http.get(url).timeout(const Duration(seconds: 12));
      final j = json.decode(resp.body);
      if (j['code'] == 'Ok' && (j['routes'] as List).isNotEmpty) {
        final r = j['routes'][0];
        store.km = (r['distance'] as num) / 1000.0;
        store.min = (r['duration'] as num) / 60.0;
        final c2 = (r['geometry']['coordinates'] as List);
        store.ruta = c2.map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())).toList();
        store.mensaje = 'Ruta por calles OK: ${store.km.toStringAsFixed(2)} km';
      } else {
        throw 'sin ruta';
      }
    } catch (e) {
      // Fallback: suma recta + factor 1.3 para que SIEMPRE muestre algo en Cuba
      double recto = 0;
      for (var i = 0; i < puntos.length - 1; i++) {
        recto += _haversine(puntos[i], puntos[i + 1]);
      }
      store.km = recto * 1.3;
      store.min = store.km / 30 * 60; // 30 km/h promedio
      store.ruta = puntos;
      store.mensaje = 'Sin ruta por calles (internet/OSM). Estimado recto: ${store.km.toStringAsFixed(2)} km';
    }
    store.update();
    setState(() => calculando = false);
    if (store.ruta.isNotEmpty) {
      _encuadrarRuta(store.ruta);
    }
  }

  Future<void> usarGPS() async {
    try {
      snack('Buscando GPS...');
      final p = await Gps.posicion();
      _origenManual = false; // vuelve a seguir tu GPS en vivo
      store.origen = p;
      _miUbicacion = p;
      _moverMapa(p, 15);
      store.origenTxt = await Lugares.nombreDe(p);
      store.mensaje = 'Origen = tu GPS. Ahora marca destino.';
      store.update();
      if (store.destino != null) trazarRuta();
    } catch (e) {
      snack('${e.toString().replaceAll('Exception:', '').trim()} Toca el mapa manual.');
    }
  }

  /// Centra el mapa en la ubicación actual (sin cambiar el origen).
  Future<void> centrarMiUbicacion() async {
    try {
      final p = await Gps.posicion();
      _moverMapa(p, 16);
    } catch (_) {
      snack('No se pudo obtener tu ubicación.');
    }
  }

  // ---- Ajustar el punto de origen en el mapa (alfiler fijo al centro) ----
  void abrirAjusteOrigen() {
    setState(() => ajustandoOrigen = true);
  }

  Future<void> confirmarOrigenAjustado() async {
    LatLng centro = store.origen ?? Api.provincia.centro;
    final t = _mlCtrlAjuste?.cameraPosition?.target;
    if (t != null) centro = LatLng(t.latitude, t.longitude);
    _origenManual = true; // el usuario fijó el origen a mano
    store.origen = centro;
    store.origenTxt = 'Buscando nombre...';
    setState(() => ajustandoOrigen = false);
    store.update();
    final nombre = await Lugares.nombreDe(centro);
    store.origenTxt = nombre;
    store.mensaje = 'Origen ajustado. Elige tu destino.';
    store.update();
    if (store.destino != null) trazarRuta();
  }

  void onMapTap(LatLng p) {
    // Distingue un toque normal de un doble toque (que es para hacer zoom).
    if (_tapTimer != null && _tapTimer!.isActive) {
      _tapTimer!.cancel();
      _tapTimer = null;
      return;
    }
    _tapTimer = Timer(const Duration(milliseconds: 320), () {
      _tapTimer = null;
      _aplicarTap(p);
    });
  }

  void _aplicarTap(LatLng p) async {
    // Tocar el mapa = elegir destino (el origen siempre es tu GPS)
    if (store.origen == null) {
      snack('Espera el GPS o tócalo arriba para fijar tu origen.');
      return;
    }
    // Si estamos esperando una parada, este toque la coloca.
    if (esperandoParada) {
      setState(() {
        esperandoParada = false;
        store.paradas.add(p);
        store.paradasTxt.add('Buscando nombre...');
      });
      store.update();
      final nombre = await Lugares.nombreDe(p);
      final i = store.paradas.length - 1;
      if (i >= 0 && i < store.paradasTxt.length) { store.paradasTxt[i] = nombre; store.update(); }
      if (store.destino != null) trazarRuta();
      snack('Parada agregada.');
      return;
    }
    setState(() {
      store.destino = p;
      store.destinoTxt = 'Buscando nombre...';
      store.mensaje = 'Calculando ruta...';
    });
    store.destinoTxt = await Lugares.nombreDe(p);
    store.update();
    if (store.origen != null && store.destino != null) trazarRuta();
  }

  void snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  void solicitarChofer() async {
    if (store.origen == null || store.destino == null || store.km == 0) {
      snack('Marca origen y destino primero');
      return;
    }
    store.estado = 'buscando';
    store.mensaje = '📡 Enviando al VPS...';
    store.update();
    try {
      final trip = await Api.crearViaje(
        oLat: store.origen!.latitude, oLng: store.origen!.longitude,
        dLat: store.destino!.latitude, dLng: store.destino!.longitude,
        km: store.km, precio: store.total,
        vehiculo: store.tipoSel, pago: store.pago,
        oDireccion: store.origenTxt, dDireccion: store.destinoTxt,
        pasajeros: store.pasajeros, mascotas: store.mascotas, equipaje: store.equipaje,
        paradas: List.generate(store.paradas.length, (i) => {
          'lat': store.paradas[i].latitude,
          'lng': store.paradas[i].longitude,
          'direccion': store.paradasTxt[i],
        }));
      final int tripId = (trip['id'] as num).toInt();
      store.tripId = tripId;
      store.mensaje = '📡 Viaje #$tripId enviado a choferes. Esperando...';
      store.update();
      snack('Solicitud enviada. Esperando chofer...');
      Api.conectarSocket(
        onActualizado: (d) => aplicarEstado(d),
        onPos: (p) {
          _setPosTaxi(LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()));
          if (store.estado == 'aceptado' || store.estado == 'confirmado' ||
              store.estado == 'llegado' || store.estado == 'encurso') {
            store.mensaje = '🚕 Tu taxi viene en camino. Míralo en el mapa.';
          }
          store.update();
        },
      );
      Api.verViaje(tripId);
      // Chequeo cada 8 seg por si el socket falla en la red
      timerChequeo?.cancel();
      timerChequeo = Timer.periodic(const Duration(seconds: 8), (_) async {
        if (store.tripId == 0) return;
        if (store.estado == 'terminado' || store.estado == 'idle') {
          timerChequeo?.cancel();
          return;
        }
        try {
          final datos = await Api.estadoViaje(store.tripId);
          aplicarEstado(datos);
          // Actualizar posición del taxi si viene del backend
          if (datos['driverLat'] != null && datos['driverLng'] != null) {
            final nuevaPos = LatLng((datos['driverLat'] as num).toDouble(), (datos['driverLng'] as num).toDouble());
            if (store.posTaxi == null || store.posTaxi!.latitude != nuevaPos.latitude || store.posTaxi!.longitude != nuevaPos.longitude) {
              _setPosTaxi(nuevaPos);
              store.update();
            }
          }
        } catch (_) {}
      });
      Future.delayed(const Duration(seconds: 30), () {
        if (store.estado == 'buscando') {
          store.mensaje = 'Aún buscando chofer... hay pocos conectados.';
          store.update();
        }
      });
    } catch (e) {
      store.estado = 'idle';
      store.mensaje = 'Error enviando: $e';
      store.update();
      snack('Error: $e');
    }
  }

  // Unifica socket + chequeo: mismo manejo de estados
  void aplicarEstado(Map d) {
    final status = d['status'] ?? '';
    if (status == 'ofrecido') {
      if (store.estado == 'ofrecido' && store.choferId == (d['driverId'] ?? '').toString()) return;
      store.choferId = (d['driverId'] ?? '').toString();
      // Actualizamos datos del chofer con los que vienen del backend
      store.oferta = {'nombre': d['driverNombre'], 'carro': d['carro'], 'chapa': d['chapa'],
          'tel': d['driverTelefono'], 'foto': d['driverFoto'], 'rating': d['driverRating'] ?? 0, 'n': d['driverRatingN'] ?? 0};
      store.estado = 'ofrecido';
      store.mensaje = '🚗 ${d['driverNombre']} quiere llevarte.';
      store.update();
    } else if (status == 'confirmado' || status == 'llegado' || status == 'encurso') {
      if (store.estado == status) return;
      store.estado = status;
      if (status == 'confirmado') store.mensaje = '✅ Chofer en camino. ¡Míralo en el mapa!';
      if (status == 'llegado') store.mensaje = '📍 Tu chofer llegó. ¡Sube al vehículo!';
      if (status == 'encurso') store.mensaje = '🚕 Viaje en curso hacia tu destino.';
      store.update();
      // Forzar actualización de posición para ver el taxi
      _consultarPosicionActiva();
    } else if (status == 'terminado') {
      if (store.estado == 'terminado') return;
      timerChequeo?.cancel();
      store.estado = 'terminado';
      store.mensaje = 'Viaje terminado. ¡Valora a tu chofer!';
      store.update();
      mostrarValoracion();
    }
  }

  // Función para consultar el estado del viaje (incluye posición si el chofer se mueve)
  // Esto ya se llama en el timer, pero añadimos un refresco de datos de chofer si es necesario
  void _consultarPosicionActiva() async {
    // No necesitamos llamar API explícitamente aquí porque el timer ya lo hace cada 8 seg.
    // Solo nos aseguramos de que si llega por socket, se refresque.
  }

  // Llega oferta de un chofer: muestra tarjeta con fotos para que el cliente decida
  void mostrarOferta(String nombre, String choferId, String carro, String chapa, String tel) async {
    store.estado = 'ofrecido';
    store.choferNombre = nombre;
    store.choferId = choferId;
    store.mensaje = '🚗 $nombre se ofrece. Revísalo abajo.';
    store.oferta = {'nombre': nombre, 'carro': carro, 'chapa': chapa, 'tel': tel,
      'foto': '', 'fotoCarro': '', 'rating': 0.0, 'n': 0};
    store.update();
    try {
      final info = await Api.infoChofer(choferId);
      final r = (info['rating'] as num?)?.toDouble() ?? 0;
      store.oferta = {'nombre': nombre, 'carro': carro, 'chapa': chapa, 'tel': tel,
        'foto': (info['foto'] ?? '').toString(), 'fotoCarro': (info['foto_carro'] ?? '').toString(),
        'rating': r, 'n': (info['rating_n'] ?? 0)};
      store.update();
    } catch (_) {}
  }

  Future<void> confirmarChofer() async {
    try {
      await Api.confirmarOferta(store.tripId);
      store.estado = 'aceptado';
      store.mensaje = '✅ Aceptaste a ${store.choferNombre}. Va en camino.';
      store.update();
    } catch (e) {
      snack('Error: $e');
    }
  }

  Future<void> rechazarChofer() async {
    try {
      await Api.rechazarOferta(store.tripId);
      store.estado = 'buscando';
      store.oferta = null;
      store.mensaje = 'Rechazaste al chofer. Sigues buscando...';
      store.update();
    } catch (e) {
      snack('Error: $e');
    }
  }

  void limpiar() {
    timerChequeo?.cancel();
    store.destino = null; store.destinoTxt = ''; store.ruta = [];
    store.posTaxi = null; // Reset taxi position when cleaning/starting new
    store.km = 0; store.estado = 'idle'; store.choferNombre = '';
    store.choferId = ''; store.tripId = 0; store.oferta = null; store.posTaxi = null;
    _taxiSymbol = null; _taxiDesde = null; _taxiHasta = null;
    _yoSymbol = null; _yoDesde = null; _yoHasta = null;
    store.mensaje = 'Limpio. Marca origen de nuevo.';
    store.update();
  }

  // Cancelar el viaje en cualquier momento (con confirmación)
  Future<void> cancelarViaje() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('¿Cancelar el viaje?'),
        content: const Text('Se cancela la solicitud y el chofer dejará de verla.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sí, cancelar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      if (store.tripId != 0) await Api.cancelarViaje(store.tripId);
    } catch (_) {}
    timerChequeo?.cancel();
    limpiar();
    snack('Viaje cancelado');
  }

  Future<void> mostrarValoracion() async {
    int estrellas = 5;
    final comC = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (_) => StatefulBuilder(builder: (_, setD) => AlertDialog(
              title: Text('Valora a ${store.choferNombre}'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (i) => IconButton(
                    icon: Icon(i < estrellas ? Icons.star : Icons.star_border,
                        color: CM.gold, size: 36),
                    onPressed: () => setD(() => estrellas = i + 1),
                  ))),
                TextField(controller: comC, decoration: const InputDecoration(labelText: 'Comentario (opcional)')),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Omitir')),
                ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Enviar')),
              ],
            )));
    if (ok == true && store.tripId != 0) {
      try {
        await Api.valorar(store.tripId, estrellas, comC.text.trim());
        snack('¡Gracias por tu valoración!');
      } catch (e) {
        snack('Error valorando: $e');
      }
    }
    limpiar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
          Text('TaxiXpress', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          Text('Tu viaje, más cerca', style: TextStyle(fontSize: 11, color: CM.gold)),
        ]),
        backgroundColor: CM.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
              onPressed: () => setState(() => tab = 2),
              icon: const Icon(Icons.person), tooltip: 'Mi perfil'),
          IconButton(
              onPressed: () async {
                await Api.borrarSesion();
                if (!context.mounted) return;
                Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const Puerta()), (_) => false);
              },
              icon: const Icon(Icons.logout), tooltip: 'Cerrar sesión'),
        ],
      ),
      body: IndexedStack(
        index: tab,
        children: [
          _vistaCliente(),
          const HistorialViajes(),
          const PerfilCliente(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        indicatorColor: CM.gold.withOpacity(0.25),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Inicio'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Viajes'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
        ],
      ),
    );
  }

  Widget _mapa() {
    final o = store.origen ?? Api.provincia.centro;
    return ml.MapLibreMap(
      key: const ValueKey('mapa-busqueda'),
      styleString: 'https://tiles.openfreemap.org/styles/liberty',
      initialCameraPosition: ml.CameraPosition(
        target: ml.LatLng(o.latitude, o.longitude), zoom: 13),
      cameraTargetBounds: ml.CameraTargetBounds(ml.LatLngBounds(
        southwest: const ml.LatLng(19.60, -85.10), northeast: const ml.LatLng(23.50, -73.85))),
      minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
      logoEnabled: false,
      attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
      onMapCreated: (c) => _mlCtrl = c,
      onStyleLoadedCallback: _estiloListo,
      onMapClick: (point, latlng) => onMapTap(LatLng(latlng.latitude, latlng.longitude)),
    );
  }

  Future<void> _cargarImagenes(ml.MapLibreMapController? c) async {
    if (c == null) return;
    for (final id in ['moto', 'triciclo', 'auto', 'confort']) {
      try {
        final data = await rootBundle.load('assets/veh_$id.png');
        await c.addImage('veh_$id', data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      } catch (_) {}
    }
    try {
      final data = await rootBundle.load('assets/yo_azul.png');
      await c.addImage('yo_azul', data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {}
  }

  Future<void> _estiloListo() async {
    await _cargarImagenes(_mlCtrl);
    await _redibujarMapa();
  }

  Future<void> _redibujarMapa() async {
    final c = _mlCtrl;
    if (c == null) return;
    try {
      await c.clearLines();
      await c.clearCircles();
      // NO borramos los símbolos: así mi punto azul y el taxi no parpadean.
    } catch (_) { return; }
    try {
      if (store.ruta.length >= 2) {
        await c.addLine(ml.LineOptions(
            geometry: store.ruta.map((p) => ml.LatLng(p.latitude, p.longitude)).toList(),
            lineColor: '#1565C0', lineWidth: 4));
      }
      // Mi ubicación: se crea una sola vez y luego se mueve interpolada.
      if (_miUbicacion != null && _yoSymbol == null) {
        try {
          _yoSymbol = await c.addSymbol(ml.SymbolOptions(
              geometry: ml.LatLng(_miUbicacion!.latitude, _miUbicacion!.longitude),
              iconImage: 'yo_azul', iconSize: 0.42,
              iconRotate: _rumbo >= 0 ? _rumbo : 0));
          _yoDesde = _miUbicacion; _yoHasta = _miUbicacion; _yoT = 1;
        } catch (_) {}
      }
      // Si fijaste el origen a mano, se marca aparte (verde).
      if (_origenManual && store.origen != null) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(store.origen!.latitude, store.origen!.longitude),
            circleRadius: 9, circleColor: '#2E7D32',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
      if (store.destino != null) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(store.destino!.latitude, store.destino!.longitude),
            circleRadius: 9, circleColor: '#D32F2F',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
      for (final p in store.paradas) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(p.latitude, p.longitude),
            circleRadius: 8, circleColor: '#F57C00',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
      if (store.posTaxi != null && _taxiSymbol == null) {
        try {
          _taxiSymbol = await c.addSymbol(ml.SymbolOptions(
              geometry: ml.LatLng(store.posTaxi!.latitude, store.posTaxi!.longitude),
              iconImage: 'veh_auto', iconSize: 0.8));
          _taxiDesde = store.posTaxi; _taxiHasta = store.posTaxi; _taxiT = 1;
        } catch (_) {}
      }
      for (final ch in choferesCercanos) {
        final pos = ch['pos'];
        if (pos is LatLng) {
          final cat = ch['categoria']?.toString() ?? 'auto';
          final br = (ch['bearing'] as num?)?.toDouble() ?? -1;
          try {
            await c.addSymbol(ml.SymbolOptions(
                geometry: ml.LatLng(pos.latitude, pos.longitude),
                iconImage: 'veh_$cat', iconSize: 0.7,
                iconRotate: br >= 0 ? br : 0));
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  ml.LatLngBounds _boundsDe(List<LatLng> pts) {
    double s = pts.first.latitude, n = pts.first.latitude;
    double w = pts.first.longitude, e = pts.first.longitude;
    for (final p in pts) {
      s = min(s, p.latitude); n = max(n, p.latitude);
      w = min(w, p.longitude); e = max(e, p.longitude);
    }
    return ml.LatLngBounds(southwest: ml.LatLng(s, w), northeast: ml.LatLng(n, e));
  }

  void _moverMapa(LatLng p, double z) {
    _mlCtrl?.animateCamera(ml.CameraUpdate.newLatLngZoom(ml.LatLng(p.latitude, p.longitude), z));
  }

  void _encuadrarRuta(List<LatLng> pts) {
    if (pts.isEmpty) return;
    _mlCtrl?.animateCamera(ml.CameraUpdate.newLatLngBounds(_boundsDe(pts),
        left: 40, right: 40, top: 40, bottom: 40));
  }

  Widget _vistaCliente() {
    // Ajuste del punto de origen
    if (ajustandoOrigen) return _vistaAjusteOrigen();
    // Si hay un viaje activo, mostramos el mapa en vivo completo
    if (store.estado == 'aceptado' || store.estado == 'confirmado' ||
        store.estado == 'llegado' || store.estado == 'encurso') {
      return _mapaEnVivo();
    }

    final hayDestino = store.destino != null && store.destinoTxt.isNotEmpty;
    final puedePedir = hayDestino && store.km > 0 && (store.estado == 'idle');
    return Column(children: [
      Expanded(flex: 5, child: Stack(children: [
        Positioned.fill(child: _mapa()),
        Positioned(right: 12, bottom: 12,
          child: FloatingActionButton(
            heroTag: 'centrar-cliente',
            tooltip: 'Centrar mi ubicación',
            backgroundColor: Colors.white,
            onPressed: centrarMiUbicacion,
            child: const Icon(Icons.my_location, color: CM.navy))),
      ])),
      Expanded(
        flex: 5,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.97),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: CM.cardShadow,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 44, height: 5,
                decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(3)))),
              const SizedBox(height: 10),
              // Campo 1: ubicación actual (GPS automático)
              InkWell(onTap: usarGPS, child: Row(children: [
                const Text('📍', style: TextStyle(fontSize: 22)),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Tu ubicación actual',
                      style: TextStyle(fontSize: 13, color: Colors.grey)),
                  Text(store.origenTxt,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: CM.navy)),
                ])),
                IconButton(
                  icon: const Icon(Icons.edit_location_alt, color: CM.navy, size: 22),
                  tooltip: 'Ajustar punto en el mapa',
                  onPressed: abrirAjusteOrigen),
              ])),
              const Padding(padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1)),
              // Campo 2: destino (abre buscador)
              InkWell(onTap: abrirBuscador, child: Row(children: [
                const Text('📌', style: TextStyle(fontSize: 22)),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Destino', style: TextStyle(fontSize: 13, color: Colors.grey)),
                  Text(hayDestino ? store.destinoTxt : '¿A dónde quieres ir?',
                      style: TextStyle(fontSize: 16,
                        fontWeight: hayDestino ? FontWeight.bold : FontWeight.normal,
                        color: hayDestino ? CM.navy : Colors.grey)),
                ])),
                if (hayDestino)
                  IconButton(icon: const Icon(Icons.clear, size: 20),
                    onPressed: () {
                      store.destino = null; store.destinoTxt = '';
                      store.ruta = []; store.km = 0; store.update();
                    })
                else
                  const Icon(Icons.search, color: CM.navy),
              ])),
              // Paradas intermedias
              ...store.paradas.asMap().entries.map((e) => Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Container(width: 22, height: 22,
                    decoration: const BoxDecoration(color: Colors.orange, shape: BoxShape.circle),
                    child: Center(child: Text('${e.key + 1}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)))),
                  const SizedBox(width: 8),
                  Expanded(child: Text(store.paradasTxt[e.key].isEmpty ? 'Parada ${e.key + 1}' : store.paradasTxt[e.key],
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, color: CM.navy))),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => quitarParada(e.key)),
                ]))),
              Align(alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: agregarParada,
                  icon: const Icon(Icons.add_location_alt, size: 18, color: CM.navy),
                  label: const Text('Añadir parada',
                      style: TextStyle(color: CM.navy, fontWeight: FontWeight.bold)))),
              if (esperandoParada)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: CM.gold.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(12), border: Border.all(color: CM.gold)),
                  child: Row(children: [
                    const Icon(Icons.touch_app, color: CM.navy, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Toca en el mapa dónde quieres la parada',
                        style: TextStyle(color: CM.navy, fontWeight: FontWeight.bold, fontSize: 13))),
                    TextButton(onPressed: () => setState(() => esperandoParada = false),
                        child: const Text('Cancelar')),
                  ])),
              // Resumen del viaje (solo con destino válido)
              if (hayDestino && store.km > 0) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity, padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(16)),
                  child: calculando
                      ? const Text('Calculando ruta...')
                      : Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                          _datoViaje(Icons.route, '${store.km.toStringAsFixed(1)} km', 'Distancia'),
                          _datoViaje(Icons.schedule, '${store.min.toStringAsFixed(0)} min', 'Llegada'),
                          _datoViaje(Icons.payments, '${store.total.toStringAsFixed(0)} CUP', 'Precio'),
                        ]),
                ),
                const SizedBox(height: 14),
                // Selector de tipo de vehículo
                if (store.tiposActivos.isNotEmpty) ...[
                  const Text('Elige tu vehículo',
                      style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: store.tiposActivos.map((t) {
                      final id = t['id'].toString();
                      final sel = store.tipoSel == id;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          onTap: () { store.tipoSel = id; store.update(); },
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: sel ? CM.gold : Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: sel ? CM.gold : Colors.grey.shade300),
                            ),
                            child: Column(children: [
                              Image.asset(_assetVehiculo(id), width: 52, height: 52, fit: BoxFit.contain),
                              const SizedBox(height: 4),
                              Text(t['nombre'].toString(),
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 12)),
                              Text('${store.precioFinalDe(id).toStringAsFixed(0)} CUP',
                                  style: const TextStyle(color: Colors.grey, fontSize: 11)),
                            ]),
                          ),
                        ),
                      );
                    }).toList()),
                  ),
                  const SizedBox(height: 14),
                ],
                // Detalles del viaje
                const Text('Detalles del viaje',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(16)),
                  child: Column(children: [
                    Row(children: [
                      const Icon(Icons.people_alt, color: CM.navy, size: 18),
                      const SizedBox(width: 6),
                      const Text('Pasajeros', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                      const Spacer(),
                      ...[1, 2, 3, 4].map((n) {
                        final sel = store.pasajeros == n;
                        return GestureDetector(
                          onTap: () { store.pasajeros = n; store.update(); },
                          child: AnimatedContainer(duration: const Duration(milliseconds: 150),
                            width: 38, height: 38, margin: const EdgeInsets.only(left: 6),
                            decoration: BoxDecoration(shape: BoxShape.circle,
                              color: sel ? CM.navy : Colors.white,
                              border: Border.all(color: sel ? CM.navy : Colors.grey.shade300),
                              boxShadow: sel ? [BoxShadow(color: CM.navy.withOpacity(0.25), blurRadius: 6)] : []),
                            child: Center(child: Text(n == 4 ? '4+' : '$n',
                              style: TextStyle(color: sel ? Colors.white : CM.navy,
                                fontWeight: FontWeight.bold, fontSize: 15))),
                          ));
                      }),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: _tileDetalle('🐾', 'Mascotas', store.mascotas,
                          () { store.mascotas = !store.mascotas; store.update(); })),
                      const SizedBox(width: 8),
                      Expanded(child: _tileDetalle('🧳', 'Equipaje', store.equipaje,
                          () { store.equipaje = !store.equipaje; store.update(); })),
                    ]),
                  ]),
                ),
                const SizedBox(height: 14),
                // Forma de pago
                const Text('Forma de pago',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                const SizedBox(height: 8),
                Row(children: [
                  _chipPago('efectivo', '💵 Efectivo'),
                  const SizedBox(width: 8),
                  _chipPago('transferencia', '📲 Transferencia'),
                ]),
                if (store.pago == 'transferencia')
                  Padding(padding: const EdgeInsets.only(top: 6),
                    child: Text('El pago en transferencia tiene un recargo del 10%.',
                        style: TextStyle(color: Colors.orange.shade800, fontSize: 12, fontWeight: FontWeight.w600))),
                const SizedBox(height: 14),
                SizedBox(width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy,
                      padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    onPressed: puedePedir ? solicitarChofer : null,
                    child: Text(store.estado == 'buscando' ? 'BUSCANDO...' : 'Solicitar por ${store.total.toStringAsFixed(0)} CUP',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  )),
              ],
              if (store.estado == 'buscando')
                Padding(padding: const EdgeInsets.only(top: 8),
                  child: SizedBox(width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.red,
                          side: const BorderSide(color: Colors.red)),
                      onPressed: cancelarViaje,
                      icon: const Icon(Icons.cancel, color: Colors.red),
                      label: const Text('Cancelar viaje',
                          style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold))))),
            if (store.estado == 'ofrecido' && store.oferta != null)
              _tarjetaOferta(),
            if (store.estado == 'aceptado' || store.estado == 'confirmado' ||
                store.estado == 'llegado' || store.estado == 'encurso')
              Container(margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.green[50], border: Border.all(color: Colors.green), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  const Icon(Icons.check_circle, color: Colors.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Chofer: ${store.choferNombre}\n${store.mensaje}',
                    style: const TextStyle(fontWeight: FontWeight.bold))),
                ])),
          ]),
        ),
      ),
      ),
    ]);
  }

  Widget _datoViaje(IconData icono, String valor, String etiqueta) {
    return Column(children: [
      Icon(icono, color: CM.navy, size: 22),
      Text(valor, style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 15)),
      Text(etiqueta, style: const TextStyle(fontSize: 12, color: Colors.grey)),
    ]);
  }

  Widget _tileDetalle(String emoji, String label, bool sel, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: sel ? CM.gold.withOpacity(0.28) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: sel ? CM.gold : Colors.grey.shade300, width: sel ? 2 : 1)),
        child: Row(children: [
          Text(emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy))),
          Icon(sel ? Icons.check_circle : Icons.radio_button_unchecked,
              color: sel ? Colors.green : Colors.grey.shade400, size: 20),
        ])),
    );
  }

  String _assetVehiculo(String id) {
    switch (id) {
      case 'moto': return 'assets/veh_moto.png';
      case 'triciclo': return 'assets/veh_triciclo.png';
      case 'confort': return 'assets/veh_confort.png';
      case 'auto':
      default: return 'assets/veh_auto.png';
    }
  }

  Widget _chipPago(String id, String label) {
    final sel = store.pago == id;
    return Expanded(child: InkWell(
      onTap: () { store.pago = id; store.update(); },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: sel ? CM.navy : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: sel ? CM.navy : Colors.grey.shade300),
        ),
        child: Center(child: Text(label,
            style: TextStyle(color: sel ? Colors.white : CM.navy, fontWeight: FontWeight.bold))),
      ),
    ));
  }

  // Vista para ajustar el punto de origen arrastrando un alfiler
  Widget _vistaAjusteOrigen() {
    return Stack(children: [
      Positioned.fill(child: ml.MapLibreMap(
        key: const ValueKey('mapa-ajuste'),
        styleString: 'https://tiles.openfreemap.org/styles/liberty',
        initialCameraPosition: ml.CameraPosition(
          target: ml.LatLng((store.origen ?? Api.provincia.centro).latitude,
                            (store.origen ?? Api.provincia.centro).longitude),
          zoom: 17),
        cameraTargetBounds: ml.CameraTargetBounds(ml.LatLngBounds(
          southwest: const ml.LatLng(19.60, -85.10), northeast: const ml.LatLng(23.50, -73.85))),
        minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
        logoEnabled: false,
        attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
        trackCameraPosition: true,
        onMapCreated: (c) => _mlCtrlAjuste = c,
      )),
      // Alfiler 📍 fijo en el centro: la punta marca el punto
      Center(child: Transform.translate(
        offset: const Offset(0, -28),
        child: const Icon(Icons.location_pin, color: Color(0xFFE53935), size: 56,
            shadows: [Shadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 4))]),
      )),
      // Controles de zoom
      Positioned(right: 14, bottom: 118,
        child: Column(children: [
          _botonZoom(Icons.add, () {
            final c = _mlCtrlAjuste; final p = c?.cameraPosition;
            if (c != null && p != null) c.animateCamera(ml.CameraUpdate.newLatLngZoom(p.target, p.zoom + 1));
          }),
          const SizedBox(height: 8),
          _botonZoom(Icons.remove, () {
            final c = _mlCtrlAjuste; final p = c?.cameraPosition;
            if (c != null && p != null) c.animateCamera(ml.CameraUpdate.newLatLngZoom(p.target, p.zoom - 1));
          }),
        ])),
      Positioned(left: 16, right: 16, top: 16,
        child: Container(padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
              boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 8)]),
          child: const Row(children: [
            Icon(Icons.pan_tool_alt, color: CM.navy),
            SizedBox(width: 8),
            Expanded(child: Text('Mueve el mapa para fijar tu ubicación. El alfiler marca el punto exacto.',
                style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy))),
          ]))),
      Positioned(left: 16, right: 16, bottom: 24,
        child: Row(children: [
          Expanded(child: OutlinedButton(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14), backgroundColor: Colors.white),
            onPressed: () => setState(() => ajustandoOrigen = false),
            child: const Text('Cancelar'))),
          const SizedBox(width: 10),
          Expanded(child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy,
                padding: const EdgeInsets.all(14)),
            onPressed: confirmarOrigenAjustado,
            child: const Text('Confirmar punto',
                style: TextStyle(fontWeight: FontWeight.bold)))),
        ])),
    ]);
  }

  Widget _botonZoom(IconData icono, VoidCallback onTap) {
    return Material(color: Colors.white, elevation: 3, borderRadius: BorderRadius.circular(12),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12),
        child: Padding(padding: const EdgeInsets.all(10), child: Icon(icono, color: CM.navy, size: 24))));
  }

  // Mapa en vivo del viaje (cliente)
  Widget _mapaEnVivo() {
    final target = store.posTaxi ?? store.origen ?? Api.provincia.centro;
    return Stack(children: [
      Positioned.fill(
        child: ml.MapLibreMap(
          key: const ValueKey('mapa-vivo'),
          styleString: 'https://tiles.openfreemap.org/styles/liberty',
          initialCameraPosition: ml.CameraPosition(
            target: ml.LatLng(target.latitude, target.longitude), zoom: 14),
          cameraTargetBounds: ml.CameraTargetBounds(ml.LatLngBounds(
            southwest: const ml.LatLng(19.60, -85.10), northeast: const ml.LatLng(23.50, -73.85))),
          minMaxZoomPreference: const ml.MinMaxZoomPreference(3, 20),
          logoEnabled: false,
          attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
          onMapCreated: (c) => _mlCtrlVivo = c,
          onStyleLoadedCallback: _estiloListoVivo,
        ),
      ),
      // Tarjeta de detalles
      Positioned(left: 12, right: 12, bottom: 30,
        child: _tarjetaViajeDetalles()),
    ]);
  }

  Future<void> _estiloListoVivo() async {
    await _cargarImagenes(_mlCtrlVivo);
    await _redibujarVivo();
    _encuadrarVivo();
  }

  Future<void> _redibujarVivo() async {
    final c = _mlCtrlVivo;
    if (c == null) return;
    try {
      await c.clearLines();
      await c.clearCircles();
      // OJO: NO borramos los símbolos aquí, porque eso recrearía el taxi y
      // volvería a "saltar". El ícono del taxi se crea una vez y se mueve.
    } catch (_) { return; }
    try {
      if (store.ruta.length >= 2) {
        await c.addLine(ml.LineOptions(
            geometry: store.ruta.map((p) => ml.LatLng(p.latitude, p.longitude)).toList(),
            lineColor: '#1565C0', lineWidth: 4));
      }
      // Crea el ícono del taxi una sola vez; luego la animación lo desliza.
      if (store.posTaxi != null && _taxiSymbol == null) {
        try {
          _taxiSymbol = await c.addSymbol(ml.SymbolOptions(
              geometry: ml.LatLng(store.posTaxi!.latitude, store.posTaxi!.longitude),
              iconImage: 'veh_auto', iconSize: 0.8));
          _taxiDesde = store.posTaxi;
          _taxiHasta = store.posTaxi;
        } catch (_) {}
      }
      // Mi ubicación (flecha azul): se crea una sola vez y se mueve interpolada.
      if (_miUbicacion != null && _yoSymbol == null) {
        try {
          _yoSymbol = await c.addSymbol(ml.SymbolOptions(
              geometry: ml.LatLng(_miUbicacion!.latitude, _miUbicacion!.longitude),
              iconImage: 'yo_azul', iconSize: 0.42,
              iconRotate: _rumbo >= 0 ? _rumbo : 0));
          _yoDesde = _miUbicacion; _yoHasta = _miUbicacion; _yoT = 1;
        } catch (_) {}
      }
      if (store.destino != null) {
        await c.addCircle(ml.CircleOptions(
            geometry: ml.LatLng(store.destino!.latitude, store.destino!.longitude),
            circleRadius: 9, circleColor: '#D32F2F',
            circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      }
    } catch (_) {}
  }

  void _encuadrarVivo() {
    final c = _mlCtrlVivo;
    if (c == null) return;
    final pts = <LatLng>[];
    if (store.posTaxi != null) pts.add(store.posTaxi!);
    if (store.origen != null) pts.add(store.origen!);
    if (store.destino != null) pts.add(store.destino!);
    if (pts.length < 2) return;
    c.animateCamera(ml.CameraUpdate.newLatLngBounds(_boundsDe(pts),
        left: 60, right: 60, top: 60, bottom: 230));
  }

  Widget _fase(String txt, Color color) => Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
        width: double.infinity,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
        child: Text(txt, textAlign: TextAlign.center,
            style: TextStyle(color: color, fontWeight: FontWeight.bold)),
      );

  Widget _tarjetaViajeDetalles() {
    final o = store.oferta ?? {};
    final f = _urlFoto(o['foto']?.toString());
    return Container(padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)]),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          CircleAvatar(radius: 26,
            backgroundImage: f.isNotEmpty ? NetworkImage(f) : null,
            child: f.isEmpty ? const Icon(Icons.person, size: 26, color: CM.navy) : null),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${o['nombre'] ?? 'Chofer'}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
            Text('${o['carro'] ?? ''} • ${o['chapa'] ?? ''}', style: const TextStyle(color: Colors.grey)),
          ])),
          IconButton(icon: const Icon(Icons.phone, color: Colors.green),
            onPressed: () {
              final tel = (o['tel'] ?? '').toString();
              if (tel.isEmpty) { snack('Sin teléfono del chofer'); return; }
              Telefono.llamar(tel);
            }),
        ]),
        if (store.estado == 'confirmado') _fase('🚕 En camino a recogerte', Colors.orange),
        if (store.estado == 'llegado') _fase('📍 Tu chofer llegó', Colors.green),
        if (store.estado == 'encurso') _fase('➡️ Viaje en curso', CM.navy),
        const Divider(),
        Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
          Column(children: [
            const Icon(Icons.location_on, color: CM.navy, size: 18),
            Text('${store.km.toStringAsFixed(1)} km', style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
          Column(children: [
            const Icon(Icons.schedule, color: CM.navy, size: 18),
            Text('~${store.min.toStringAsFixed(0)} min', style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
          Column(children: [
            const Icon(Icons.payments, color: CM.navy, size: 18),
            Text('${store.total.toStringAsFixed(0)} CUP', style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
        ]),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.red, padding: const EdgeInsets.all(12),
            side: const BorderSide(color: Colors.red)),
          onPressed: cancelarViaje,
          icon: const Icon(Icons.cancel, color: Colors.red),
          label: const Text('Cancelar viaje',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)))),
      ]));
  }

  /// Abre el buscador de destino. Al volver con punto, traza la ruta.
  Future<void> abrirBuscador() async {
    final res = await Navigator.of(context).push<Map<String, dynamic>>(
        MaterialPageRoute(builder: (_) => const BuscarDestino()));
    if (res == null) return;
    if (res['enMapa'] == true) {
      // Elegir tocando el mapa
      setState(() => modoTap = 'destino');
      snack('Toca el destino en el mapa');
      return;
    }
    store.destino = LatLng((res['lat'] as num).toDouble(), (res['lng'] as num).toDouble());
    store.destinoTxt = (res['nombre'] ?? '').toString();
    store.mensaje = 'Calculando ruta...';
    store.update();
    _moverMapa(store.destino!, 15);
    trazarRuta();
  }

  /// Añade una parada intermedia: buscar dirección o tocar el mapa.
  Future<void> agregarParada() async {
    final opcion = await showModalBottomSheet<String>(context: context, builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(14),
            child: Text('Añadir parada', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: CM.navy))),
        ListTile(leading: const Icon(Icons.search, color: CM.navy), title: const Text('Buscar dirección'),
            onTap: () => Navigator.pop(context, 'buscar')),
        ListTile(leading: const Icon(Icons.my_location, color: CM.navy), title: const Text('Tocar en el mapa'),
            onTap: () => Navigator.pop(context, 'mapa')),
        const SizedBox(height: 8),
      ])));
    if (opcion == null) return;
    if (opcion == 'mapa') {
      setState(() => esperandoParada = true);
      snack('Toca en el mapa dónde quieres la parada.');
      return;
    }
    final res = await Navigator.of(context).push<Map<String, dynamic>>(
        MaterialPageRoute(builder: (_) => const BuscarDestino()));
    if (res == null) return;
    if (res['enMapa'] == true) {
      setState(() => esperandoParada = true);
      snack('Toca en el mapa dónde quieres la parada.');
      return;
    }
    final p = LatLng((res['lat'] as num).toDouble(), (res['lng'] as num).toDouble());
    setState(() {
      store.paradas.add(p);
      store.paradasTxt.add((res['nombre'] ?? '').toString());
    });
    store.update();
    if (store.destino != null) trazarRuta();
  }

  void quitarParada(int i) {
    setState(() {
      if (i >= 0 && i < store.paradas.length) {
        store.paradas.removeAt(i);
        store.paradasTxt.removeAt(i);
      }
    });
    store.update();
    if (store.destino != null) trazarRuta();
  }

  String _urlFoto(String? u) {
    if (u == null || u.isEmpty) return '';
    return u.startsWith('http') ? u : Api.base + u;
  }

  Widget _tarjetaOferta() {
    final o = store.oferta!;
    final f = _urlFoto(o['foto']?.toString());
    final fc = _urlFoto(o['fotoCarro']?.toString());
    final r = (o['rating'] as num?)?.toDouble() ?? 0;
    return Container(margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white,
          border: Border.all(color: CM.gold, width: 2), borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        const Text('🚗 CHOFER EN CAMINO? REVÍSALO', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Row(children: [
          CircleAvatar(radius: 30,
            backgroundImage: f.isNotEmpty ? NetworkImage(f) : null,
            child: f.isEmpty ? const Icon(Icons.person, size: 30) : null),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${o['nombre']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            Text('★ ${r.toStringAsFixed(1)} (${o['n']}) • ${o['carro']} • ${o['chapa']}'),
            Text('📞 ${o['tel']}'),
          ])),
          if (fc.isNotEmpty)
            ClipRRect(borderRadius: BorderRadius.circular(8),
              child: Image.network(fc, width: 80, height: 60, fit: BoxFit.cover)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
            onPressed: confirmarChofer, child: const Text('ACEPTAR'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(
            onPressed: rechazarChofer, child: const Text('Rechazar'))),
        ]),
        TextButton.icon(
          onPressed: cancelarViaje,
          icon: const Icon(Icons.cancel, color: Colors.red, size: 18),
          label: const Text('Cancelar viaje', style: TextStyle(color: Colors.red))),
      ]));
  }
}

// Pantalla Mi Perfil (cliente)
class PerfilCliente extends StatefulWidget {
  const PerfilCliente({super.key});
  @override
  State<PerfilCliente> createState() => _PerfilClienteState();
}

class _PerfilClienteState extends State<PerfilCliente> {
  Map<String, dynamic>? datos;
  final nombreC = TextEditingController();
  @override
  void initState() {
    super.initState();
    Api.perfil().then((p) => setState(() {
      datos = p;
      nombreC.text = (p['user']['nombre'] ?? '').toString();
    })).catchError((e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    });
  }
  String fotoUrl(String? u) {
    if (u == null || u.isEmpty) return '';
    return u.startsWith('http') ? u : Api.base + u;
  }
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
      await Api.eliminarCuenta();
      await Api.borrarSesion();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const Puerta()), (_) => false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo eliminar: $e')));
    }
  }
  Future<void> cambiarFoto() async {
    final pk = ImagePicker();
    final f = await pk.pickImage(source: ImageSource.gallery, maxWidth: 800);
    if (f == null) return;
    try {
      await Api.subirFoto(f.path, 'perfil');
      final p = await Api.perfil();
      setState(() => datos = p);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Foto actualizada')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }
  @override
  Widget build(BuildContext context) {
    final u = datos?['user'];
    final foto = u != null ? fotoUrl(u['foto']?.toString()) : '';
    return Scaffold(
      appBar: AppBar(title: const Text('Mi perfil'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: datos == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(padding: const EdgeInsets.all(16),
              child: Column(children: [
                GestureDetector(onTap: cambiarFoto, child: CircleAvatar(radius: 48,
                  backgroundImage: foto.isNotEmpty ? NetworkImage(foto) : null,
                  child: foto.isEmpty ? const Icon(Icons.person, size: 48) : null)),
                TextButton(onPressed: cambiarFoto, child: const Text('Cambiar foto')),
                TextField(controller: nombreC, decoration: const InputDecoration(labelText: 'Nombre')),
                const SizedBox(height: 8),
                Text('Tel: ${u['telefono'] ?? ''}'),
                const SizedBox(height: 12),
                SizedBox(width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy),
                    onPressed: () async {
                      await Api.guardarPerfil(nombreC.text.trim());
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado')));
                        Navigator.pop(context);
                      }
                    },
                    child: const Text('GUARDAR'))),
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () => Sistema.abrirUrl(
                      'https://wa.me/529616712359?text=${Uri.encodeComponent('Hola, necesito ayuda con TaxiXpress')}'),
                  icon: const Icon(Icons.support_agent, color: Color(0xFF25D366)),
                  label: const Text('Soporte por WhatsApp', style: TextStyle(color: Color(0xFF25D366)))),
                TextButton.icon(
                  onPressed: () => Sistema.abrirUrl('https://taxixpress.solution-webs.com/privacidad.html'),
                  icon: const Icon(Icons.privacy_tip_outlined, color: CM.navy),
                  label: const Text('Política de privacidad', style: TextStyle(color: CM.navy))),
                TextButton.icon(
                  onPressed: _eliminarMiCuenta,
                  icon: const Icon(Icons.delete_forever, color: Colors.red),
                  label: const Text('Eliminar mi cuenta', style: TextStyle(color: Colors.red))),
              ])),
    );
  }
}

// Pantalla Historial de viajes (cliente)
class HistorialViajes extends StatefulWidget {
  const HistorialViajes({super.key});
  @override
  State<HistorialViajes> createState() => _HistorialViajesState();
}

class _HistorialViajesState extends State<HistorialViajes> {
  List? viajes;
  String? error;
  @override
  void initState() {
    super.initState();
    Api.misViajes().then((v) => setState(() => viajes = v)).catchError((e) {
      setState(() => error = '$e');
    });
  }
  String fecha(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final p = (int n) => n.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
  }
  Color colorEstado(String e) {
    switch (e) {
      case 'terminado': return Colors.green;
      case 'confirmado': return CM.navy;
      case 'buscando': return Colors.orange;
      case 'ofrecido': return Colors.orange;
      default: return Colors.grey;
    }
  }
  @override
  Widget build(BuildContext context) {
    if (viajes == null && error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (error != null) return Center(child: Text('Error: $error'));
    if (viajes!.isEmpty) {
      return const Center(child: Text('Aún no tienes viajes.\nPide tu primer taxi en Inicio.',
          textAlign: TextAlign.center));
    }
    return RefreshIndicator(
      onRefresh: () async {
        final v = await Api.misViajes();
        setState(() => viajes = v);
      },
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: viajes!.length,
        itemBuilder: (_, i) {
          final v = Map<String, dynamic>.from(viajes![i] as Map);
          final est = (v['status'] ?? '').toString();
          return Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ListTile(
              leading: CircleAvatar(backgroundColor: CM.navy,
                  child: const Icon(Icons.local_taxi, color: CM.gold, size: 20)),
              title: Text('${(v['km'] as num?)?.toStringAsFixed(1) ?? '-'} km • ${(v['precio'] as num?)?.toStringAsFixed(0) ?? '-'} CUP',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                  '${fecha((v['creado'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch)}\n'
                  '📍 ${v['oLat']}, ${v['oLng']} → 🏁 ${v['dLat']}, ${v['dLng']}\n'
                  'Chofer: ${v['driverNombre'] ?? '—'}${v['estrellas'] != null ? " • ★${v['estrellas']}" : ""}'),
              isThreeLine: true,
              trailing: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: colorEstado(est).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8)),
                child: Text(est, style: TextStyle(color: colorEstado(est), fontWeight: FontWeight.bold, fontSize: 12))),
            ),
          );
        },
      ),
    );
  }
}

// Buscador de destino: escribe, elige sugerencia o marca en el mapa
class BuscarDestino extends StatefulWidget {
  const BuscarDestino({super.key});
  @override
  State<BuscarDestino> createState() => _BuscarDestinoState();
}

class _BuscarDestinoState extends State<BuscarDestino> {
  final q = TextEditingController();
  List<Map<String, dynamic>> res = [];
  bool buscando = false;

  Future<void> buscar() async {
    if (q.text.trim().length < 3) return;
    setState(() => buscando = true);
    try {
      res = await Lugares.buscar(q.text.trim());
    } catch (_) {
      res = [];
    }
    setState(() => buscando = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('¿A dónde quieres ir?'),
          backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12),
          child: TextField(controller: q, autofocus: true,
            decoration: InputDecoration(
              hintText: 'Escribe una dirección o lugar en Cuba...',
              prefixIcon: const Icon(Icons.search, color: CM.navy),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onChanged: (_) => buscar(),
            onSubmitted: (_) => buscar())),
        if (buscando) const LinearProgressIndicator(),
        Expanded(
          child: res.isEmpty
              ? const Center(child: Text('Escribe al menos 3 letras.\nEj: Vedado, Coppelia, Aeropuerto.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  itemCount: res.length,
                  itemBuilder: (_, i) => ListTile(
                    leading: const Icon(Icons.place, color: CM.navy),
                    title: Text(res[i]['nombre'].toString()),
                    onTap: () => Navigator.pop(context, {
                      'lat': res[i]['lat'], 'lng': res[i]['lng'],
                      'nombre': res[i]['nombre'],
                    }),
                  ),
                ),
        ),
        Padding(padding: const EdgeInsets.all(12),
          child: SizedBox(width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.map, color: CM.navy),
              label: const Text('Elegir punto en el mapa', style: TextStyle(color: CM.navy)),
              onPressed: () => Navigator.pop(context, {'enMapa': true}),
            ))),
      ]),
    );
  }
}
