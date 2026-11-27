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

class Api {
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
    final id = (await SharedPreferences.getInstance()).getString('provincia');
    provincia = provincias.firstWhere((p) => p.id == id, orElse: () => provincias.first);
    base = provincia.base;
  }

  static Future<void> elegirProvincia(Provincia p) async {
    provincia = p;
    base = p.base;
    (await SharedPreferences.getInstance()).setString('provincia', p.id);
  }

  static Future<void> cargarToken() async {
    token = (await SharedPreferences.getInstance()).getString('token');
  }

  static Future<void> guardarToken(String t) async {
    token = t;
    (await SharedPreferences.getInstance()).setString('token', t);
  }

  static Future<void> borrarSesion() async {
    token = null;
    socket?.disconnect();
    (await SharedPreferences.getInstance()).remove('token');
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

  // Elimina la propia cuenta y sus datos (requisito de Google Play).
  static Future<void> eliminarCuenta() async {
    final r = await _c.post(Uri.parse('$base/cuenta/eliminar'), headers: headers());
    if (r.statusCode != 200) throw 'no se pudo eliminar la cuenta';
  }

  static Map<String, String> headers() =>
      {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};

  // Entrada cliente (nombre + teléfono). El backend exige el teléfono verificado.
  static Future<void> entrar({required String nombre, required String telefono}) async {
    final r = await _c.post(Uri.parse('$base/auth/cliente'),
        headers: headers(),
        body: json.encode({'nombre': nombre, 'telefono': telefono}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
    await guardarToken(j['token']);
  }

  // Registro de cliente (una sola vez): nombre + teléfono + contraseña.
  // El backend exige que el teléfono esté verificado con el código SMS.
  static Future<void> registrarCliente(
      {required String nombre, required String telefono, required String clave}) async {
    final r = await _c.post(Uri.parse('$base/auth/cliente/registro'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'nombre': nombre, 'telefono': telefono, 'clave': clave}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo registrar');
    await guardarToken(j['token']);
  }

  // Entrada de cliente: teléfono + contraseña (sin código SMS, ya está registrado).
  static Future<void> loginCliente(
      {required String telefono, required String clave}) async {
    final r = await _c.post(Uri.parse('$base/auth/cliente/login'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, 'clave': clave}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo entrar');
    await guardarToken(j['token']);
  }

  // ¿Ese teléfono ya tiene cuenta? (para avisar antes de mandar el SMS)
  static Future<Map<String, dynamic>> clienteExiste(String telefono) async {
    final r = await _c.get(
        Uri.parse('$base/auth/cliente/existe?telefono=${Uri.encodeComponent(telefono)}'));
    if (r.statusCode != 200) return {'existe': false, 'tiene_clave': false};
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Restablece la contraseña (el backend exige el teléfono verificado por SMS).
  static Future<void> resetCliente(
      {required String telefono, required String clave}) async {
    final r = await _c.post(Uri.parse('$base/auth/cliente/reset'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, 'clave': clave}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo cambiar la contraseña');
    await guardarToken(j['token']);
  }

  // Envía el código de verificación por SMS al teléfono.
  static Future<void> enviarOtp(String telefono, {String? hash}) async {
    final r = await _c.post(Uri.parse('$base/otp/enviar'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, if (hash != null && hash.isNotEmpty) 'hash': hash}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo enviar el SMS');
  }

  // Comprueba el código recibido por SMS.
  static Future<void> verificarOtp(String telefono, String codigo) async {
    final r = await _c.post(Uri.parse('$base/otp/verificar'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'telefono': telefono, 'codigo': codigo}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'código incorrecto');
  }

  static Future<Map<String, dynamic>> tarifas() async {
    final r = await _c.get(Uri.parse('$base/tarifas'));
    return json.decode(r.body);
  }

  static Future<Map<String, dynamic>> version(String app) async {
    final r = await _c.get(Uri.parse('$base/version/$app'));
    if (r.statusCode != 200) throw 'sin version';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // Choferes disponibles cerca (para el mapa)
  static Future<List> driversCerca() async {
    final r = await _c.get(Uri.parse('$base/drivers-cerca'), headers: headers());
    if (r.statusCode != 200) return [];
    return json.decode(r.body) as List;
  }

  static Future<Map<String, dynamic>> crearViaje(
      {required double oLat, required double oLng, required double dLat,
      required double dLng, required double km, required double precio,
      String vehiculo = 'auto', String pago = 'efectivo',
      String oDireccion = '', String dDireccion = '',
      int pasajeros = 1, bool mascotas = false, bool equipaje = false,
      List<Map<String, dynamic>> paradas = const []}) async {
    final r = await _c.post(Uri.parse('$base/trips'),
        headers: headers(),
        body: json.encode({'oLat': oLat, 'oLng': oLng, 'dLat': dLat, 'dLng': dLng,
          'km': km, 'precio': precio, 'vehiculo': vehiculo, 'pago': pago,
          'oDireccion': oDireccion, 'dDireccion': dDireccion,
          'pasajeros': pasajeros, 'mascotas': mascotas, 'equipaje': equipaje,
          'paradas': paradas}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error viaje';
    return j;
  }

  static void conectarSocket({required Function(Map) onActualizado, Function(Map)? onPos}) {
    // Sin WebSockets en este despliegue; el sondeo HTTP cubre las actualizaciones.
    if (!usarSocket) return;
    socket?.disconnect();
    socket = io.io(base, io.OptionBuilder()
      .setTransports(['websocket', 'polling']).setAuth({'token': token}).build());
    socket!.connect();
    socket!.onConnect((_) {});
    socket!.on('viaje_actualizado', (d) => onActualizado(Map<String, dynamic>.from(d)));
    if (onPos != null) socket!.on('pos_chofer', (d) => onPos(Map<String, dynamic>.from(d)));
  }

  // Chequeo directo por si el socket falla en la red
  static Future<Map<String, dynamic>> estadoViaje(int id) async {
    final r = await _c.get(Uri.parse('$base/trips/$id'), headers: headers());
    if (r.statusCode != 200) throw 'sin estado';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<void> confirmarOferta(int tripId) async {
    final r = await _c.post(Uri.parse('$base/trips/$tripId/confirmar'), headers: headers());
    if (r.statusCode != 200) throw json.decode(r.body)['error'] ?? 'error';
  }

  static Future<void> rechazarOferta(int tripId) async {
    final r = await _c.post(Uri.parse('$base/trips/$tripId/rechazar-oferta'), headers: headers());
    if (r.statusCode != 200) throw json.decode(r.body)['error'] ?? 'error';
  }

  /// Lista de ofertas (choferes) para el viaje.
  static Future<List<Map<String, dynamic>>> ofertas(int tripId) async {
    final r = await _c.get(Uri.parse('$base/trips/$tripId/ofertas'), headers: headers());
    if (r.statusCode != 200) return [];
    final l = json.decode(r.body) as List;
    return l.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// El cliente elige a un chofer de las ofertas.
  static Future<void> elegirChofer(int tripId, String driverId) async {
    final r = await _c.post(Uri.parse('$base/trips/$tripId/elegir'),
        headers: headers(), body: json.encode({'driverId': driverId}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'error');
  }

  static Future<void> quitarOferta(int tripId, String driverId) async {
    await _c.post(Uri.parse('$base/trips/$tripId/rechazar-oferta'),
        headers: headers(), body: json.encode({'driverId': driverId}));
  }

  /// Cancela el viaje (el chofer deja de verlo).
  static Future<void> cancelarViaje(int tripId) async {
    await _c.post(Uri.parse('$base/trips/$tripId/estado'),
        headers: headers(), body: json.encode({'estado': 'cancelado'}));
  }

  static void verViaje(int id) => socket?.emit('ver_viaje', id);

  static Future<List> misViajes() async {
    final r = await _c.get(Uri.parse('$base/mis-viajes'), headers: headers());
    if (r.statusCode != 200) throw 'error historial';
    return json.decode(r.body) as List;
  }

  static Future<Map<String, dynamic>> perfil() async {
    final r = await _c.get(Uri.parse('$base/perfil'), headers: headers());
    if (r.statusCode != 200) throw 'sin perfil';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<void> guardarPerfil(String nombre) async {
    await _c.put(Uri.parse('$base/perfil'),
        headers: headers(), body: json.encode({'nombre': nombre}));
  }

  static Future<String> subirFoto(String pathLocal, String tipo) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/subir-foto'))
      ..headers.addAll(headers())
      ..fields['tipo'] = tipo
      ..files.add(await http.MultipartFile.fromPath('foto', pathLocal));
    final resp = await _c.send(req);
    final j = json.decode(await resp.stream.bytesToString());
    if (resp.statusCode != 200) throw j['error'] ?? 'error foto';
    final url = j['url'] as String;
    return base + url;
  }

  static Future<Map<String, dynamic>> infoChofer(String id) async {
    final r = await _c.get(Uri.parse('$base/drivers/$id'), headers: headers());
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<void> valorar(int tripId, int estrellas, String comentario) async {
    final r = await _c.post(Uri.parse('$base/trips/$tripId/valorar'),
        headers: headers(),
        body: json.encode({'estrellas': estrellas, 'comentario': comentario}));
    if (r.statusCode != 200) throw json.decode(r.body)['error'] ?? 'error';
  }

  // ---- Reservas (viajes programados) ----
  static Future<Map<String, dynamic>> crearReserva({
      required double oLat, required double oLng, required double dLat, required double dLng,
      required double km, required String vehiculo, required String pago,
      String? oDireccion, String? dDireccion, String? fecha, String? hora,
      int? cuando, int pasajeros = 1, bool mascotas = false, bool equipaje = false}) async {
    final r = await _c.post(Uri.parse('$base/reservas'), headers: headers(),
        body: json.encode({
          'oLat': oLat, 'oLng': oLng, 'dLat': dLat, 'dLng': dLng, 'km': km,
          'vehiculo': vehiculo, 'pago': pago, 'oDireccion': oDireccion, 'dDireccion': dDireccion,
          'fecha': fecha, 'hora': hora, 'cuando': cuando,
          'pasajeros': pasajeros, 'mascotas': mascotas, 'equipaje': equipaje}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
    return Map<String, dynamic>.from(j);
  }

  static Future<List<Map<String, dynamic>>> misReservas() async {
    final r = await _c.get(Uri.parse('$base/reservas/mis'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<void> cancelarReserva(int id) async {
    final r = await _c.post(Uri.parse('$base/reservas/$id/cancelar'), headers: headers());
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo cancelar');
  }

  // ---- Tarifas fijas (aeropuerto, interprovincial) ----
  static Future<List<Map<String, dynamic>>> tarifasFijas() async {
    final r = await _c.get(Uri.parse('$base/tarifas-fijas'));
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<Map<String, dynamic>> pedirViajeFijo({
      required int tarifaId, required String pago,
      int pasajeros = 1, bool mascotas = false, bool equipaje = false}) async {
    final r = await _c.post(Uri.parse('$base/trips-fijo'), headers: headers(),
        body: json.encode({'tarifaId': tarifaId, 'pago': pago,
          'pasajeros': pasajeros, 'mascotas': mascotas, 'equipaje': equipaje}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
    return Map<String, dynamic>.from(j);
  }

  static Future<Map<String, dynamic>> crearReservaFija({
      required int tarifaId, required String vehiculo, required String pago,
      String? fecha, String? hora, int? cuando,
      int pasajeros = 1, bool mascotas = false, bool equipaje = false}) async {
    final r = await _c.post(Uri.parse('$base/reservas-fijo'), headers: headers(),
        body: json.encode({'tarifaId': tarifaId, 'vehiculo': vehiculo, 'pago': pago,
          'fecha': fecha, 'hora': hora, 'cuando': cuando,
          'pasajeros': pasajeros, 'mascotas': mascotas, 'equipaje': equipaje}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw j['error'] ?? 'error';
    return Map<String, dynamic>.from(j);
  }

  // ---- Compartir viaje ----
  static Future<String> compartirViaje(int tripId) async {
    final r = await _c.post(Uri.parse('$base/trips/$tripId/compartir'), headers: headers());
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'error');
    return (json.decode(r.body)['url'] ?? '').toString();
  }

  // ---- Favoritos (casa, trabajo, etc.) ----
  static Future<List<Map<String, dynamic>>> favoritos() async {
    final r = await _c.get(Uri.parse('$base/favoritos'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<void> agregarFavorito({
      required String nombre, required double lat, required double lng, String? direccion}) async {
    final r = await _c.post(Uri.parse('$base/favoritos'), headers: headers(),
        body: json.encode({'nombre': nombre, 'lat': lat, 'lng': lng, 'direccion': direccion}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'error');
  }

  static Future<void> eliminarFavorito(int id) async {
    await _c.post(Uri.parse('$base/favoritos/$id/eliminar'), headers: headers());
  }

  // ---- Billetera del cliente ----
  static Future<Map<String, dynamic>> billetera() async {
    final r = await _c.get(Uri.parse('$base/cliente/billetera'), headers: headers());
    if (r.statusCode != 200) throw 'sin billetera';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<String> recargarCliente({required double monto, required String comprobante}) async {
    final r = await _c.post(Uri.parse('$base/cliente/recarga'),
        headers: headers(), body: json.encode({'monto': monto.toStringAsFixed(0), 'comprobante': comprobante}));
    if (r.statusCode != 200) {
      String err = 'No se pudo enviar';
      try { err = (json.decode(r.body)['error'] ?? err).toString(); } catch (_) {}
      throw err;
    }
    try { return (json.decode(r.body)['estado'] ?? 'pendiente').toString(); } catch (_) { return 'pendiente'; }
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
