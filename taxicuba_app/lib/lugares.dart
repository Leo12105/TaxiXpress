import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'api.dart';

/// Geocodificación a través del backend de TaxiXpress.
/// (El backend consulta Photon/Nominatim con caché, evitando los límites
/// del servidor público directo desde cada teléfono.)
class Lugares {
  /// Nombre corto tipo "Vedado, La Habana" desde coordenadas.
  static Future<String> nombreDe(LatLng p) async {
    try {
      final u = Uri.parse('${Api.base}/reversa?lat=${p.latitude}&lng=${p.longitude}');
      final r = await http.get(u).timeout(const Duration(seconds: 12));
      if (r.statusCode == 200) {
        final j = json.decode(r.body) as Map<String, dynamic>;
        final n = (j['nombre'] ?? '').toString();
        if (n.isNotEmpty) return n;
      }
    } catch (_) {}
    return _coords(p);
  }

  static String _coords(LatLng p) =>
      '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}';

  /// Buscar lugares en Cuba por texto.
  static Future<List<Map<String, dynamic>>> buscar(String q) async {
    if (q.trim().length < 3) return [];
    try {
      final u = Uri.parse('${Api.base}/buscar?q=${Uri.encodeComponent(q.trim())}');
      final r = await http.get(u).timeout(const Duration(seconds: 14));
      if (r.statusCode != 200) return [];
      final lista = json.decode(r.body) as List;
      return lista.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return {
          'nombre': (m['nombre'] ?? '').toString(),
          'lat': (m['lat'] as num).toDouble(),
          'lng': (m['lng'] as num).toDouble(),
        };
      }).where((m) => (m['nombre'] as String).isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }
}
