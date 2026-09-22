import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// URLs de producción.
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

class ApiOp {
  static String base = provincias.first.base;
  static Provincia provincia = provincias.first;
  static String? token;
  static String nombre = '';

  static Future<void> cargar() async {
    final sp = await SharedPreferences.getInstance();
    final id = sp.getString('provincia_op');
    provincia = provincias.firstWhere((p) => p.id == id, orElse: () => provincias.first);
    base = provincia.base;
    token = sp.getString('token_op');
    nombre = sp.getString('nombre_op') ?? '';
  }

  static Future<void> elegirProvincia(Provincia p) async {
    provincia = p;
    base = p.base;
    token = null;
    final sp = await SharedPreferences.getInstance();
    await sp.setString('provincia_op', p.id);
    await sp.remove('token_op');
  }

  static Map<String, String> headers() => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  static Future<void> login(String usuario, String clave) async {
    final r = await http.post(Uri.parse('$base/operadores/login'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'usuario': usuario, 'clave': clave}));
    final j = json.decode(r.body);
    if (r.statusCode != 200) throw (j['error'] ?? 'no se pudo entrar');
    token = j['token'];
    nombre = (j['nombre'] ?? usuario).toString();
    final sp = await SharedPreferences.getInstance();
    await sp.setString('token_op', token!);
    await sp.setString('nombre_op', nombre);
  }

  static Future<void> salir() async {
    token = null;
    (await SharedPreferences.getInstance()).remove('token_op');
  }

  static Future<List<Map<String, dynamic>>> chats() async {
    final r = await http
        .get(Uri.parse('$base/operadores/chats'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'sin chats';
    return (json.decode(r.body) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<List<Map<String, dynamic>>> mensajes(String driverId) async {
    final r = await http
        .get(Uri.parse('$base/operadores/chats/$driverId'), headers: headers())
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'sin mensajes';
    return (json.decode(r.body) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<void> enviar(String driverId, String texto) async {
    final r = await http.post(Uri.parse('$base/operadores/chats/$driverId'),
        headers: headers(), body: json.encode({'texto': texto}));
    if (r.statusCode != 200) throw (json.decode(r.body)['error'] ?? 'no se pudo enviar');
  }

  // Version publicada de la app (para auto-actualizacion).
  static Future<Map<String, dynamic>> versionOperador() async {
    final r = await http
        .get(Uri.parse('$base/operadores/version'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw 'sin version';
    return Map<String, dynamic>.from(json.decode(r.body));
  }

  static String get urlApk => '$base/operadores/apk';
}
