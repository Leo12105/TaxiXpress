import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// URLs de producción. Para pruebas locales se sobreescriben con --dart-define.
const _apiHabana = String.fromEnvironment('API_HABANA',
    defaultValue: 'https://taxixpress.solution-webs.com/api');
const _apiHolguin = String.fromEnvironment('API_HOLGUIN',
    defaultValue: 'https://taxixpress.solution-webs.com/api-holguin');

class Provincia {
  final String id;
  final String nombre;
  final String base;
  const Provincia(this.id, this.nombre, this.base);
}

const provincias = <Provincia>[
  Provincia('habana', 'La Habana', _apiHabana),
  Provincia('holguin', 'Holguín', _apiHolguin),
];

class ApiAdmin {
  static String base = provincias.first.base;
  static Provincia provincia = provincias.first;
  static String? clave;

  static Future<void> cargarProvincia() async {
    final id = (await SharedPreferences.getInstance()).getString('provincia_admin');
    provincia = provincias.firstWhere((p) => p.id == id, orElse: () => provincias.first);
    base = provincia.base;
  }

  static Future<void> elegirProvincia(Provincia p) async {
    provincia = p;
    base = p.base;
    clave = null; // la clave se valida contra la provincia elegida
    (await SharedPreferences.getInstance()).setString('provincia_admin', p.id);
  }

  static Map<String, String> headers() => {
        'Content-Type': 'application/json',
        if (clave != null) 'x-admin': clave!,
      };

  /// Valida la clave contra el backend.
  static Future<bool> validar(String k) async {
    clave = k;
    try {
      final r = await http
          .get(Uri.parse('$base/admin/drivers'), headers: headers())
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) return true;
    } catch (_) {}
    clave = null;
    return false;
  }

  static Future<List<Map<String, dynamic>>> drivers() async {
    final r = await http
        .get(Uri.parse('$base/admin/drivers'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<List<Map<String, dynamic>>> viajes() async {
    final r = await http
        .get(Uri.parse('$base/admin/trips'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<Map<String, dynamic>> tarifas() async {
    final r = await http
        .get(Uri.parse('$base/tarifas'))
        .timeout(const Duration(seconds: 20));
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<void> aprobar(String id) async {
    await http.post(Uri.parse('$base/admin/aprobar'),
        headers: headers(), body: json.encode({'driverId': id}));
  }

  static Future<void> rechazar(String id, {String motivo = '', String? campo}) async {
    await http.post(Uri.parse('$base/admin/rechazar'),
        headers: headers(), body: json.encode({'driverId': id, 'motivo': motivo, if (campo != null && campo.isNotEmpty) 'campo': campo}));
  }

  static Future<void> eliminar(String id) async {
    await http.post(Uri.parse('$base/admin/eliminar'),
        headers: headers(), body: json.encode({'driverId': id}));
  }

  // ---- Mi Garaje: vehículos pendientes de aprobación ----
  static Future<List<Map<String, dynamic>>> vehiculosPend() async {
    final r = await http.get(Uri.parse('$base/admin/vehiculos'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<void> aprobarVehiculo(int id) async {
    await http.post(Uri.parse('$base/admin/vehiculo/aprobar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  static Future<void> rechazarVehiculo(int id, {String motivo = ''}) async {
    await http.post(Uri.parse('$base/admin/vehiculo/rechazar'),
        headers: headers(), body: json.encode({'id': id, 'motivo': motivo}));
  }

  static Future<void> guardarTarifas(List<Map<String, dynamic>> tipos) async {
    await http.post(Uri.parse('$base/admin/tarifas'),
        headers: headers(), body: json.encode({'tipos': tipos}));
  }

  static Future<Map<String, dynamic>> comision() async {
    final r = await http.get(Uri.parse('$base/admin/comision'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static Future<void> guardarComision(Map<String, dynamic> c) async {
    await http.post(Uri.parse('$base/admin/comision'),
        headers: headers(), body: json.encode(c));
  }

  static Future<String> whatsapp() async {
    final r = await http.get(Uri.parse('$base/admin/whatsapp'), headers: headers());
    if (r.statusCode != 200) return '';
    return (json.decode(r.body)['url'] ?? '').toString();
  }

  static Future<void> guardarWhatsapp(String url) async {
    await http.post(Uri.parse('$base/admin/whatsapp'),
        headers: headers(), body: json.encode({'url': url}));
  }

  static Future<List<Map<String, dynamic>>> recargas() async {
    final r = await http.get(Uri.parse('$base/admin/recargas'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<void> aprobarRecarga(int id) async {
    await http.post(Uri.parse('$base/admin/recarga/aprobar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  static Future<void> rechazarRecarga(int id) async {
    await http.post(Uri.parse('$base/admin/recarga/rechazar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  // ---- Recargas SMS en revisión ----
  static Future<List<Map<String, dynamic>>> recargasSmsPend() async {
    final r = await http.get(Uri.parse('$base/admin/recargas-sms-pend'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<String?> aprobarRecargaSms(
      {required int id, required String telefono, required num monto}) async {
    final r = await http.post(Uri.parse('$base/admin/recarga-sms/aprobar'),
        headers: headers(), body: json.encode({'id': id, 'telefono': telefono, 'monto': monto}));
    if (r.statusCode != 200) {
      try {
        return (json.decode(r.body)['error'] ?? 'No se pudo acreditar').toString();
      } catch (_) {
        return 'No se pudo acreditar';
      }
    }
    return null;
  }

  static Future<void> rechazarRecargaSms(int id) async {
    await http.post(Uri.parse('$base/admin/recarga-sms/rechazar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  // ---- Recargas manuales de clientes (comprobante pegado) ----
  static Future<List<Map<String, dynamic>>> recargasCliente() async {
    final r = await http.get(Uri.parse('$base/admin/recargas-cliente'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<String?> aprobarRecargaCliente({required int id, required num monto}) async {
    final r = await http.post(Uri.parse('$base/admin/recarga-cliente/aprobar'),
        headers: headers(), body: json.encode({'id': id, 'monto': monto}));
    if (r.statusCode != 200) {
      try { return (json.decode(r.body)['error'] ?? 'No se pudo acreditar').toString(); } catch (_) { return 'No se pudo acreditar'; }
    }
    return null;
  }

  static Future<void> rechazarRecargaCliente(int id) async {
    await http.post(Uri.parse('$base/admin/recarga-cliente/rechazar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  // ---- Notificaciones a choferes ----
  static Future<List<Map<String, dynamic>>> notificaciones() async {
    final r = await http.get(Uri.parse('$base/admin/notificaciones'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }
  static Future<void> enviarNotificacion({required String titulo, required String mensaje}) async {
    await http.post(Uri.parse('$base/admin/notificacion'),
        headers: headers(), body: json.encode({'titulo': titulo, 'mensaje': mensaje}));
  }
  static Future<void> eliminarNotificacion(int id) async {
    await http.post(Uri.parse('$base/admin/notificacion/eliminar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  static Future<List<Map<String, dynamic>>> saldos() async {
    final r = await http.get(Uri.parse('$base/admin/saldos'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> versionAdmin() async {
    final r = await http.get(Uri.parse('$base/admin/version-admin'), headers: headers())
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw 'sin version';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  // ---- Operadores de soporte ----
  static Future<List<Map<String, dynamic>>> operadores() async {
    final r = await http.get(Uri.parse('$base/admin/operadores'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'No autorizado';
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<void> crearOperador(
      {required String nombre, required String usuario, required String clave}) async {
    final r = await http.post(Uri.parse('$base/admin/operadores'),
        headers: headers(),
        body: json.encode({'nombre': nombre, 'usuario': usuario, 'clave': clave}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo crear');
  }

  static Future<void> estadoOperador(String id, bool activo) async {
    await http.post(Uri.parse('$base/admin/operadores/estado'),
        headers: headers(), body: json.encode({'id': id, 'activo': activo}));
  }

  static Future<void> claveOperador(String id, String clave) async {
    final r = await http.post(Uri.parse('$base/admin/operadores/clave'),
        headers: headers(), body: json.encode({'id': id, 'clave': clave}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo cambiar');
  }

  static Future<void> eliminarOperador(String id) async {
    await http.post(Uri.parse('$base/admin/operadores/eliminar'),
        headers: headers(), body: json.encode({'id': id}));
  }

  // ---- Tarifas fijas (aeropuerto, interprovincial) ----
  static Future<List<Map<String, dynamic>>> tarifasFijas() async {
    final r = await http.get(Uri.parse('$base/admin/tarifas-fijas'), headers: headers());
    if (r.statusCode != 200) return [];
    return (json.decode(r.body) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<void> guardarTarifaFija(Map<String, dynamic> t) async {
    final r = await http.post(Uri.parse('$base/admin/tarifas-fijas'),
        headers: headers(), body: json.encode(t));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo guardar');
  }

  static Future<void> eliminarTarifaFija(int id) async {
    await http.post(Uri.parse('$base/admin/tarifas-fijas/eliminar'),
        headers: headers(), body: json.encode({'id': id}));
  }
}
