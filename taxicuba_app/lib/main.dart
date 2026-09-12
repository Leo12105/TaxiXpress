import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'api.dart';
import 'gps.dart';
import 'lugares.dart';
import 'telefono.dart';
import 'actualizacion.dart';
import 'splash.dart';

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
      home: const PantallaCarga(child: VigilanteVersion(app: 'cliente', child: Puerta())),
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
  final nombreC = TextEditingController();
  final telC = TextEditingController(text: '+53');
  @override
  void initState() {
    super.initState();
    Api.cargarToken().then((_) async {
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

  Future<void> entrar() async {
    if (nombreC.text.trim().isEmpty || telC.text.trim().length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pon tu nombre y teléfono')));
      return;
    }
    try {
      await Api.entrar(nombre: nombreC.text.trim(), telefono: telC.text.trim());
      setState(() => logueado = true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (cargando) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (logueado) return const Home();
    return Scaffold(
      appBar: AppBar(title: const Text('TaxiXpress'),
          backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: Padding(padding: const EdgeInsets.all(16),
        child: Column(children: [
          const SizedBox(height: 20),
          const Text('Bienvenido', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
          const Text('Pon tus datos para pedir taxi'),
          const SizedBox(height: 12),
          TextField(controller: nombreC, decoration: const InputDecoration(labelText: 'Tu nombre', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: telC, decoration: const InputDecoration(labelText: 'Teléfono +53...', border: OutlineInputBorder()),
              keyboardType: TextInputType.phone),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity,
            child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy,
                  padding: const EdgeInsets.all(14)),
                onPressed: entrar, child: const Text('ENTRAR', style: TextStyle(fontSize: 17)))),
          const SizedBox(height: 12),
          const Text('La foto de perfil es opcional, la pones dentro en Mi perfil.',
              style: TextStyle(color: Colors.grey, fontSize: 12), textAlign: TextAlign.center),
        ])),
    );
  }
}

// Estado global del viaje
class TripStore extends ChangeNotifier {
  LatLng? origen;
  LatLng? destino;
  List<LatLng> ruta = [];
  double km = 0;
  double min = 0;
  double base = 100;
  double precioKm = 250;
  List<Map<String, dynamic>> tipos = []; // tipos de vehículo (moto, triciclo, auto, confort)
  String tipoSel = 'auto';
  String pago = 'efectivo'; // efectivo | transferencia
  String estado = 'idle'; // idle, buscando, ofrecido, aceptado, terminado
  String choferNombre = '';
  String choferId = '';
  int tripId = 0;
  Map<String, dynamic>? oferta;
  LatLng? posTaxi; // posición en vivo del chofer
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

  double get total => precioDe(tipoSel);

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
  final mapCtrl = MapController();
  final mapCtrlVivo = MapController();
  final mapCtrlAjuste = MapController();
  CameraFit? _cameraVivo;
  bool calculando = false;
  bool ajustandoOrigen = false;
  int tab = 0;
  Timer? timerChequeo;
  Timer? timerDrivers;
  List<Map<String, dynamic>> choferesCercanos = [];

  @override
  void initState() {
    super.initState();
    store.addListener(() => setState(() {}));
    _cargarDrivers();
    _origenAutomatico();
    cargarTarifas();
    timerDrivers = Timer.periodic(const Duration(seconds: 10), (_) => _cargarDrivers());
  }

  @override
  void dispose() {
    timerDrivers?.cancel();
    timerChequeo?.cancel();
    super.dispose();
  }

  /// Al abrir: pone tu ubicación GPS como origen automáticamente.
  Future<void> _origenAutomatico() async {
    try {
      final p = await Gps.posicion();
      store.origen = p;
      mapCtrl.move(p, 15);
      store.origenTxt = await Lugares.nombreDe(p);
      store.mensaje = 'Origen detectado. Elige tu destino.';
      store.update();
    } catch (_) {
      store.origenTxt = 'La Habana, Cuba';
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
        };
      }).toList();
      if (mounted) setState(() => choferesCercanos = nuevos);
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
    setState(() => calculando = true);
    try {
      final url = Uri.parse(
          'https://router.project-osrm.org/route/v1/driving/${o.longitude},${o.latitude};${d.longitude},${d.latitude}?overview=full&geometries=geojson');
      final resp = await http.get(url).timeout(const Duration(seconds: 12));
      final j = json.decode(resp.body);
      if (j['code'] == 'Ok' && (j['routes'] as List).isNotEmpty) {
        final r = j['routes'][0];
        store.km = (r['distance'] as num) / 1000.0;
        store.min = (r['duration'] as num) / 60.0;
        final coords = (r['geometry']['coordinates'] as List);
        store.ruta = coords.map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())).toList();
        store.mensaje = 'Ruta por calles OK: ${store.km.toStringAsFixed(2)} km';
      } else {
        throw 'sin ruta';
      }
    } catch (e) {
      // Fallback: línea recta + factor 1.3 para que SIEMPRE muestre algo en Cuba
      final recto = _haversine(o, d);
      store.km = recto * 1.3;
      store.min = store.km / 30 * 60; // 30 km/h promedio Habana
      store.ruta = [o, d];
      store.mensaje = 'Sin ruta por calles (internet/OSM). Estimado recto: ${store.km.toStringAsFixed(2)} km';
    }
    store.update();
    setState(() => calculando = false);
    if (store.ruta.isNotEmpty) {
      mapCtrl.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(store.ruta), padding: const EdgeInsets.all(40)));
    }
  }

  Future<void> usarGPS() async {
    try {
      snack('Buscando GPS...');
      final p = await Gps.posicion();
      store.origen = p;
      mapCtrl.move(p, 15);
      store.origenTxt = await Lugares.nombreDe(p);
      store.mensaje = 'Origen = tu GPS. Ahora marca destino.';
      store.update();
      if (store.destino != null) trazarRuta();
    } catch (e) {
      snack('${e.toString().replaceAll('Exception:', '').trim()} Toca el mapa manual.');
    }
  }

  // ---- Ajustar el punto de origen en el mapa (alfiler fijo al centro) ----
  void abrirAjusteOrigen() {
    setState(() => ajustandoOrigen = true);
    final centro = store.origen ?? const LatLng(23.1136, -82.3666);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try { mapCtrlAjuste.move(centro, 17); } catch (_) {}
    });
  }

  Future<void> confirmarOrigenAjustado() async {
    LatLng centro = store.origen ?? const LatLng(23.1136, -82.3666);
    try { centro = mapCtrlAjuste.camera.center; } catch (_) {}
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

  void onMapTap(LatLng p) async {
    // Tocar el mapa = elegir destino (el origen siempre es tu GPS)
    if (store.origen == null) {
      snack('Espera el GPS o tócalo arriba para fijar tu origen.');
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
        oDireccion: store.origenTxt, dDireccion: store.destinoTxt);
      final int tripId = (trip['id'] as num).toInt();
      store.tripId = tripId;
      store.mensaje = '📡 Viaje #$tripId enviado a choferes. Esperando...';
      store.update();
      snack('Solicitud enviada. Esperando chofer...');
      Api.conectarSocket(
        onActualizado: (d) => aplicarEstado(d),
        onPos: (p) {
          store.posTaxi = LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble());
          if (store.estado == 'aceptado') {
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
              store.posTaxi = nuevaPos;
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
    } else if (status == 'confirmado') {
      if (store.estado == 'aceptado') return;
      store.estado = 'aceptado';
      store.mensaje = '✅ Chofer en camino. ¡Míralo en el mapa!';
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
    _cameraVivo = null;
    store.destino = null; store.destinoTxt = ''; store.ruta = [];
    store.posTaxi = null; // Reset taxi position when cleaning/starting new
    store.km = 0; store.estado = 'idle'; store.choferNombre = '';
    store.choferId = ''; store.tripId = 0; store.oferta = null; store.posTaxi = null;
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
    return FlutterMap(
      key: const ValueKey('mapa-busqueda'),
      mapController: mapCtrl,
      options: MapOptions(
        initialCenter: store.origen ?? const LatLng(23.1136, -82.3666),
        initialZoom: 13,
        onTap: (_, p) => onMapTap(p),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'cu.taxicuba.taxicuba',
        ),
        if (store.ruta.length >= 2)
          PolylineLayer(polylines: [Polyline(points: store.ruta, strokeWidth: 5, color: Colors.blue)]),
        MarkerLayer(markers: [
          if (store.origen != null)
            Marker(point: store.origen!, width: 50, height: 50,
              child: const Icon(Icons.location_on, color: Colors.green, size: 42)),
          if (store.destino != null)
            Marker(point: store.destino!, width: 50, height: 50,
              child: const Icon(Icons.flag, color: Colors.red, size: 38)),
          if (store.posTaxi != null)
            Marker(point: store.posTaxi!, width: 50, height: 50,
              child: const Icon(Icons.local_taxi, color: Colors.green, size: 40)),
          ...choferesCercanos.map((c) => Marker(
              point: c['pos'], width: 42, height: 42,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white, shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)],
                  border: Border.all(color: CM.gold, width: 2)),
                padding: const EdgeInsets.all(3),
                child: Image.asset(_assetVehiculo(c['categoria']?.toString() ?? 'auto'),
                    fit: BoxFit.contain),
              ))),
        ]),
      ],
    );
  }

  Widget _vistaCliente() {
    // Ajuste del punto de origen
    if (ajustandoOrigen) return _vistaAjusteOrigen();
    // Si hay un viaje activo, mostramos el mapa en vivo completo
    if (store.estado == 'aceptado') {
      return _mapaEnVivo();
    }

    final hayDestino = store.destino != null && store.destinoTxt.isNotEmpty;
    final puedePedir = hayDestino && store.km > 0 && (store.estado == 'idle');
    return Column(children: [
      Expanded(flex: 5, child: _mapa()),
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
                              Text('${store.precioDe(id).toStringAsFixed(0)} CUP',
                                  style: const TextStyle(color: Colors.grey, fontSize: 11)),
                            ]),
                          ),
                        ),
                      );
                    }).toList()),
                  ),
                  const SizedBox(height: 14),
                ],
                // Forma de pago
                const Text('Forma de pago',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                const SizedBox(height: 8),
                Row(children: [
                  _chipPago('efectivo', '💵 Efectivo'),
                  const SizedBox(width: 8),
                  _chipPago('transferencia', '📲 Transferencia'),
                ]),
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
            if (store.estado == 'aceptado')
              Container(margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.green[50], border: Border.all(color: Colors.green), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  const Icon(Icons.check_circle, color: Colors.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Chofer: ${store.choferNombre}\nVa en camino. Míralo en el mapa.',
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
      Positioned.fill(child: FlutterMap(
        key: const ValueKey('mapa-ajuste'),
        mapController: mapCtrlAjuste,
        options: MapOptions(
          initialCenter: store.origen ?? const LatLng(23.1136, -82.3666),
          initialZoom: 17,
        ),
        children: [
          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'cu.taxicuba.taxicuba'),
        ],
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
            try { mapCtrlAjuste.move(mapCtrlAjuste.camera.center, mapCtrlAjuste.camera.zoom + 1); } catch (_) {}
          }),
          const SizedBox(height: 8),
          _botonZoom(Icons.remove, () {
            try { mapCtrlAjuste.move(mapCtrlAjuste.camera.center, mapCtrlAjuste.camera.zoom - 1); } catch (_) {}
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
    // Construir lista de puntos: [chofer, origen, destino]
    final puntos = <LatLng>[];
    if (store.posTaxi != null) puntos.add(store.posTaxi!);
    if (store.origen != null) puntos.add(store.origen!);
    if (store.destino != null) puntos.add(store.destino!);
    // Encuadre inicial estable (se calcula una sola vez por viaje)
    if (_cameraVivo == null && puntos.length >= 2) {
      _cameraVivo = CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(puntos),
        padding: const EdgeInsets.all(60),
      );
    }

    return Stack(children: [
      Positioned.fill(
        child: FlutterMap(
          key: const ValueKey('mapa-vivo'),
          mapController: mapCtrlVivo,
          options: _cameraVivo != null
              ? MapOptions(initialCameraFit: _cameraVivo)
              : MapOptions(
                  initialCenter: store.posTaxi ?? store.origen ?? const LatLng(23.1136, -82.3666),
                  initialZoom: 14,
                ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'cu.taxicuba.taxicuba',
            ),
            if (store.ruta.isNotEmpty)
              PolylineLayer(polylines: [Polyline(points: store.ruta, strokeWidth: 5, color: Colors.blue)]),
            MarkerLayer(markers: [
              if (store.posTaxi != null)
                Marker(point: store.posTaxi!, width: 50, height: 50,
                  child: const Icon(Icons.directions_car, color: CM.navy, size: 40)),
              if (store.origen != null)
                Marker(point: store.origen!, width: 40, height: 40,
                  child: const Icon(Icons.person_pin_circle, color: Colors.blue, size: 36)),
              if (store.destino != null)
                Marker(point: store.destino!, width: 40, height: 40,
                  child: const Icon(Icons.flag, color: Colors.red, size: 32)),
            ]),
          ],
        ),
      ),
      // Tarjeta de detalles
      Positioned(left: 12, right: 12, bottom: 30,
        child: _tarjetaViajeDetalles()),
    ]);
  }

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
    mapCtrl.move(store.destino!, 15);
    trazarRuta();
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
