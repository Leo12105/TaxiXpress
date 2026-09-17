import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

class Gps {
  static const _canal = MethodChannel('cu.taxicuba/gps');

  /// Devuelve posición GPS real o lanza error (permiso/timeout).
  static Future<LatLng> posicion() async {
    final m = await _canal.invokeMethod<Map>('posicion');
    return LatLng((m!['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
  }

  /// Última posición conocida al instante (para seguimiento continuo).
  /// Devuelve (posición, rumbo). Rumbo = -1 si no se conoce.
  static Future<(LatLng, double)> posicionRapida() async {
    final m = await _canal.invokeMethod<Map>('posicionRapida');
    final pos = LatLng((m!['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final h = (m['heading'] as num?)?.toDouble() ?? -1;
    return (pos, h);
  }
}
