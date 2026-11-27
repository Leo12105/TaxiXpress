import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

// URLs de producción. Para pruebas locales se sobreescriben con --dart-define.
const _apiHabana = String.fromEnvironment('API_HABANA',
    defaultValue: 'https://taxixpress.solution-webs.com/api');
const _apiHolguin = String.fromEnvironment('API_HOLGUIN',
    defaultValue: 'https://taxixpress.solution-webs.com/api-holguin');

class Provincia {
  final String id;
  final String nombre;
  final String base;
  final double lat;
  final double lng;
  const Provincia(this.id, this.nombre, this.base, this.lat, this.lng);
  LatLng get centro => LatLng(lat, lng);
}

const provincias = <Provincia>[
  Provincia('habana', 'La Habana', _apiHabana, 23.1136, -82.3666),
  Provincia('holguin', 'Holguín', _apiHolguin, 20.8869, -76.2592),
];

class ApiChofer {
  static String base = provincias.first.base;
  static Provincia provincia = provincias.first;
  // El proxy PHP no soporta WebSockets: usamos sondeo HTTP.
  static const usarSocket = false;
  static String? token;
  static io.Socket? socket;

  // Cliente HTTP persistente (keep-alive) + timeout. En conexiones lentas
  // evita repetir el handshake TLS en cada llamada y no deja colgada la UI.
  static final http.Client _c = _TmClient();
  static http.Client get cliente => _c;

  static Future<void> cargarProvincia() async {
    final id = (await SharedPreferences.getInstance()).getString('provincia_ch');
    provincia = provincias.firstWhere((p) => p.id == id, orElse: () => provincias.first);
    base = provincia.base;
  }

  static Future<void> elegirProvincia(Provincia p) async {
    provincia = p;
    base = p.base;
    (await SharedPreferences.getInstance()).setString('provincia_ch', p.id);
  }

  static Future<void> cargarToken() async {
    token = (await SharedPreferences.getInstance()).getString('token_ch');
  }

  static Future<void> guardarToken(String t) async {
    token = t;
    (await SharedPreferences.getInstance()).setString('token_ch', t);
  }

  static Future<void> borrarSesion() async {
    token = null;
    socket?.disconnect();
    (await SharedPreferences.getInstance()).remove('token_ch');
  }

  // Estado de la sesión guardada: 'ok' | 'invalida' | 'sinred'.
  // Solo cerramos la sesión si el token realmente no vale (no por mala red).
  static Future<String> estadoSesion() async {
    try {
      final r = await _c.get(Uri.parse('$base/perfil'), headers: headers());
      if (r.statusCode == 200) return 'ok';
      if (r.statusCode == 401 || r.statusCode == 403) return 'invalida';
      return 'sinred';
    } catch (_) {
      return 'sinred';
    }
  }

  static Map<String, String> headers() =>
      {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};

  // Solicitud de chofer: datos personales + licencia + vehículo + contraseña
  static Future<Map<String, dynamic>> solicitud({
      required String nombre, required String telefono,
      required String marca, required String modelo, required String color,
      required String chapa, required String clave, required String categoria,
      String? fotoPerfil, String? licFrente, String? licAtras, String? fotoCarro,
      String? fotoMatricula}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/drivers/solicitud'))
      ..fields['nombre'] = nombre
      ..fields['telefono'] = telefono
      ..fields['marca'] = marca
      ..fields['modelo'] = modelo
      ..fields['color'] = color
      ..fields['chapa'] = chapa
      ..fields['clave'] = clave
      ..fields['categoria'] = categoria;
    Future<void> add(String campo, String? path) async {
      if (path != null) req.files.add(await http.MultipartFile.fromPath(campo, path));
    }
    await add('foto_perfil', fotoPerfil);
    await add('licencia_frente', licFrente);
    await add('licencia_atras', licAtras);
    await add('foto_carro', fotoCarro);
    await add('foto_matricula', fotoMatricula);
    final resp = await _c.send(req);
    final j = json.decode(await resp.stream.bytesToString());
    if (resp.statusCode != 200) throw j['error'] ?? 'error';
    return Map<String, dynamic>.from(j);
  }

  // Entrada chofer: teléfono + contraseña
  static Future<Map<String, dynamic>> login(String telefono, String clave) async {
    final r = await _c.post(Uri.parse('$base/drivers/login'),
        headers: headers(), body: json.encode({'telefono': telefono, 'clave': clave}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
    await guardarToken(j['token']);
    return Map<String, dynamic>.from(j);
  }

  // Estado de la solicitud: pendiente / aprobado / rechazado
  static Future<Map<String, dynamic>> miEstado() async {
    final r = await _c.get(Uri.parse('$base/driver/estado'), headers: headers());
    if (r.statusCode != 200) throw 'sin estado';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Datos completos del chofer (para pre-llenar el formulario al corregir un rechazo)
  static Future<Map<String, dynamic>> misDatos() async {
    final r = await _c.get(Uri.parse('$base/driver/mis-datos'), headers: headers());
    if (r.statusCode != 200) throw 'sin datos';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Verificación de teléfono por SMS (OTP)
  static Future<void> enviarOtp(String telefono, {String? hash}) async {
    final r = await _c.post(Uri.parse('$base/otp/enviar'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, if (hash != null && hash.isNotEmpty) 'hash': hash}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo enviar el SMS');
  }

  static Future<void> verificarOtp(String telefono, String codigo) async {
    final r = await _c.post(Uri.parse('$base/otp/verificar'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, 'codigo': codigo}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'código incorrecto');
  }

  static Future<Map<String, dynamic>> version(String app) async {
    final r = await _c.get(Uri.parse('$base/version/$app'));
    if (r.statusCode != 200) throw 'sin version';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<List> buscando() async {    final r = await _c.get(Uri.parse('$base/trips/buscando'), headers: headers());
    if (r.statusCode != 200) throw json.decode(r.body)['error'] ?? 'error';
    return json.decode(r.body) as List;
  }

  static Future<void> setOnline(bool on) async {
    try {
      await _c.post(Uri.parse('$base/driver/online'),
          headers: headers(), body: json.encode({'online': on}));
    } catch (_) {}
  }

  // Elimina la propia cuenta y sus datos (requisito de Google Play).
  static Future<void> eliminarCuenta() async {
    final r = await _c.post(Uri.parse('$base/cuenta/eliminar'), headers: headers());
    if (r.statusCode != 200) throw 'no se pudo eliminar la cuenta';
  }

  static Future<Map<String, dynamic>> aceptar(int id) async {
    final r = await _c.post(Uri.parse('$base/trips/$id/aceptar'), headers: headers());
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'no disponible';
    return Map<String, dynamic>.from(j);
  }

  static Future<void> estado(int id, String est) async {
    await _c.post(Uri.parse('$base/trips/$id/estado'),
        headers: headers(), body: json.encode({'estado': est}));
  }

  static Future<Map<String, dynamic>> perfil() async {
    final r = await _c.get(Uri.parse('$base/perfil'), headers: headers());
    if (r.statusCode != 200) throw 'sin perfil';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Tarifas de todos los tipos de vehículo (para mostrar la del chofer)
  static Future<List<Map<String, dynamic>>> tarifas() async {
    final r = await _c.get(Uri.parse('$base/tarifas'));
    if (r.statusCode != 200) throw 'error tarifas';
    final j = Map<String, dynamic>.from(json.decode(r.body));
    return ((j['tipos'] ?? []) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  // Nombre de la dirección a partir de coordenadas (para mostrar direcciones)
  static Future<String> reversa(double lat, double lng) async {
    try {
      final r = await _c.get(Uri.parse('$base/reversa?lat=$lat&lng=$lng'))
          .timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) return '';
      final j = json.decode(r.body);
      return (j['nombre'] ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  // ---- Ayuda en la vía ----
  static Future<void> pedirAyuda({String tipo = 'ayuda', String subtipo = ''}) async {
    final r = await _c.post(Uri.parse('$base/driver/ayuda'),
        headers: headers(), body: json.encode({'tipo': tipo, 'subtipo': subtipo}));
    if (r.statusCode != 200) throw 'no se pudo pedir ayuda';
  }

  static Future<void> ayudaVoy(int id) async {
    try {
      await _c.post(Uri.parse('$base/driver/ayuda/voy'),
          headers: headers(), body: json.encode({'id': id}));
    } catch (_) {}
  }

  static Future<void> cerrarAyuda() async {
    try { await _c.post(Uri.parse('$base/driver/ayuda/cerrar'), headers: headers()); } catch (_) {}
  }

  static Future<Map<String, dynamic>?> miAyuda() async {
    try {
      final r = await _c.get(Uri.parse('$base/driver/mi-ayuda'), headers: headers());
      if (r.statusCode != 200) return null;
      final j = json.decode(r.body);
      return j is Map ? Map<String, dynamic>.from(j) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>> ayudasActivas() async {
    final r = await _c.get(Uri.parse('$base/driver/ayuda/activas'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<String> whatsapp() async {
    try {
      final r = await _c.get(Uri.parse('$base/driver/whatsapp'), headers: headers());
      if (r.statusCode != 200) return '';
      return (json.decode(r.body)['url'] ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  // ---- Billetera ----
  static Future<Map<String, dynamic>> billetera() async {
    final r = await _c.get(Uri.parse('$base/driver/billetera'), headers: headers());
    if (r.statusCode != 200) throw 'error billetera';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<String> recargar(double monto, String comprobante) async {
    final r = await _c.post(Uri.parse('$base/driver/recarga'),
        headers: headers(),
        body: json.encode({'monto': monto.toStringAsFixed(0), 'comprobante': comprobante}));
    if (r.statusCode != 200) {
      String err = 'error recarga';
      try { err = (json.decode(r.body)['error'] ?? err).toString(); } catch (_) {}
      throw err;
    }
    try { return (json.decode(r.body)['estado'] ?? 'pendiente').toString(); } catch (_) { return 'pendiente'; }
  }

  static Future<void> guardarPerfil({String? nombre, String? carro, String? chapa, double? radioKm, bool? radioTodos}) async {
    await _c.put(Uri.parse('$base/perfil'), headers: headers(),
        body: json.encode({'nombre': nombre, 'carro': carro, 'chapa': chapa, 'radio_km': radioKm, 'radio_todos': radioTodos}));
  }

  static Future<String> subirFoto(String pathLocal, String tipo) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/subir-foto'))
      ..headers.addAll(headers())
      ..fields['tipo'] = tipo
      ..files.add(await http.MultipartFile.fromPath('foto', pathLocal));
    final resp = await _c.send(req);
    final j = json.decode(await resp.stream.bytesToString());
    if (resp.statusCode != 200) throw j['error'] ?? 'error foto';
    return base + (j['url'] as String);
  }

  // ---- Mi Garaje ----
  static Future<List<Map<String, dynamic>>> vehiculos() async {
    final r = await _c.get(Uri.parse('$base/driver/vehiculos'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<void> agregarVehiculo({
      required String categoria, required String marca, required String modelo,
      required String color, required String chapa,
      required String foto, required String fotoMatricula}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/driver/vehiculos'));
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    req.fields['categoria'] = categoria;
    req.fields['marca'] = marca;
    req.fields['modelo'] = modelo;
    req.fields['color'] = color;
    req.fields['chapa'] = chapa;
    req.files.add(await http.MultipartFile.fromPath('foto', foto));
    req.files.add(await http.MultipartFile.fromPath('foto_matricula', fotoMatricula));
    final resp = await _c.send(req);
    final j = json.decode(await resp.stream.bytesToString());
    if (resp.statusCode != 200) throw j['error'] ?? 'error';
  }

  static Future<void> setVehiculoActivo(int id) async {
    final r = await _c.post(Uri.parse('$base/driver/vehiculo-activo'),
        headers: headers(), body: json.encode({'id': id}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
  }

  static void conectar({required Function(Map) onNuevo, required Function(Map) onTomado}) {
    if (!usarSocket) return;
    socket?.disconnect();
    socket = io.io(base, io.OptionBuilder()
      .setTransports(['websocket', 'polling']).setAuth({'token': token}).build());
    socket!.connect();
    socket!.onConnect((_) => socket!.emit('soy_chofer'));
    socket!.on('nuevo_viaje', (d) => onNuevo(Map<String, dynamic>.from(d)));
    socket!.on('viaje_tomado', (d) => onTomado(Map<String, dynamic>.from(d)));
  }

  static Future<Map<String, dynamic>> estadoViaje(int id) async {
    final r = await _c.get(Uri.parse('$base/trips/$id'), headers: headers());
    if (r.statusCode != 200) throw 'sin estado';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Viaje activo del chofer (para retomarlo si cerró la app).
  static Future<Map<String, dynamic>?> viajeActivo() async {
    final r = await _c.get(Uri.parse('$base/driver/viaje-activo'), headers: headers());
    if (r.statusCode != 200) return null;
    final d = json.decode(r.body);
    if (d == null) return null;
    return Map<String, dynamic>.from(d as Map);
  }

  // Mis viajes (historial) del chofer, para ver los tickets.
  static Future<List<Map<String, dynamic>>> misViajes() async {
    final r = await _c.get(Uri.parse('$base/mis-viajes'), headers: headers());
    if (r.statusCode != 200) throw 'sin viajes';
    final v = json.decode(r.body) as List;
    return v.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static void verViaje(int id, Function(Map) onUpdate) {
    if (!usarSocket) return;
    socket?.emit('ver_viaje', id);
    socket?.off('viaje_actualizado');
    socket?.on('viaje_actualizado', (d) => onUpdate(Map<String, dynamic>.from(d)));
  }

  // Reporta la posición del chofer (para el mapa del cliente)
  static Future<bool> enviarPos(double lat, double lng, {double? heading}) async {
    try {
      final mapa = <String, dynamic>{'lat': lat, 'lng': lng};
      if (heading != null) mapa['heading'] = heading;
      final r = await _c.post(Uri.parse('$base/driver/pos'),
          headers: headers(), body: json.encode(mapa));
      return r.statusCode == 200;
    } catch (_) { return false; }
  }

  // ---- Soporte en línea (chat con operadores) ----
  static Future<List<Map<String, dynamic>>> soporte() async {
    final r = await _c.get(Uri.parse('$base/soporte'), headers: headers());
    if (r.statusCode != 200) throw 'sin soporte';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<void> enviarSoporte(String texto) async {
    final r = await _c.post(Uri.parse('$base/soporte'),
        headers: headers(), body: json.encode({'texto': texto}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo enviar');
  }

  // ---- Reservas (viajes programados) ----
  static Future<List<Map<String, dynamic>>> reservasDisponibles() async {
    final r = await _c.get(Uri.parse('$base/reservas/disponibles'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<List<Map<String, dynamic>>> reservasChofer() async {
    final r = await _c.get(Uri.parse('$base/reservas/chofer'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<Map<String, dynamic>> aceptarReserva(int id) async {
    final r = await _c.post(Uri.parse('$base/reservas/$id/aceptar'), headers: headers());
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'no disponible';
    return Map<String, dynamic>.from(j);
  }

  static Future<void> cancelarReserva(int id) async {
    final r = await _c.post(Uri.parse('$base/reservas/$id/cancelar'), headers: headers());
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo cancelar');
  }

  // ---- Notificaciones del administrador ----
  static Future<Map<String, dynamic>> notificaciones() async {
    final r = await _c.get(Uri.parse('$base/driver/notificaciones'), headers: headers());
    if (r.statusCode != 200) return {'no_leidas': 0, 'notificaciones': []};
    return Map<String, dynamic>.from(json.decode(r.body));
  }
  static Future<void> leerNotificacion(int id) async {
    await _c.post(Uri.parse('$base/driver/notificacion/$id/leer'), headers: headers());
  }
  static Future<void> borrarNotificacion(int id) async {
    await _c.post(Uri.parse('$base/driver/notificacion/$id/borrar'), headers: headers());
  }
}

/// Cliente HTTP con timeout aplicado a todas las peticiones (redes lentas).
class _TmClient extends http.BaseClient {
  final http.Client _i = http.Client();
  static const Duration _t = Duration(seconds: 25);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _i.send(request).timeout(_t);
}
