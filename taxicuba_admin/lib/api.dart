import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiAdmin {
  static const base = 'https://taxixpress.solution-webs.com/api';
  static String? clave;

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

  static Future<void> rechazar(String id, {String motivo = ''}) async {
    await http.post(Uri.parse('$base/admin/rechazar'),
        headers: headers(), body: json.encode({'driverId': id, 'motivo': motivo}));
  }

  static Future<void> eliminar(String id) async {
    await http.post(Uri.parse('$base/admin/eliminar'),
        headers: headers(), body: json.encode({'driverId': id}));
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
}
