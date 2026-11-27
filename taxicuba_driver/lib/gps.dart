import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

class Gps {
  static const _canal = MethodChannel('cu.taxicuba/gps');
  static const _canalPos = EventChannel('cu.taxicuba/posicion');
  static const _canalRumbo = EventChannel('cu.taxicuba/rumbo');

  /// Flujo del rumbo (brújula + giroscopio), en tiempo real y local.
  static Stream<double> get rumbo =>
      _canalRumbo.receiveBroadcastStream().map((e) {
        final m = Map<dynamic, dynamic>.from(e as Map);
        return (m['heading'] as num?)?.toDouble() ?? -1;
      });

  /// Flujo continuo de ubicación (el GPS del teléfono lo empuja solo).
  /// Emite posición, rumbo y precisión (metros) para filtrar lecturas malas.
  static Stream<(LatLng, double, double)> get flujo =>
      _canalPos.receiveBroadcastStream().map((e) {
        final m = Map<dynamic, dynamic>.from(e as Map);
        final pos = LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
        final h = (m['heading'] as num?)?.toDouble() ?? -1;
        final acc = (m['acc'] as num?)?.toDouble() ?? 999;
        return (pos, h, acc);
      });

  /// Devuelve posición GPS real o lanza error (permiso/timeout).
  static Future<LatLng> posicion() async {
    final m = await _canal.invokeMethod<Map>('posicion');
    return LatLng((m!['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
  }

  /// Posición + rumbo (grados, 0-360). Rumbo = -1 si no se conoce.
  static Future<(LatLng, double)> posicionConDireccion() async {
    final m = await _canal.invokeMethod<Map>('posicion');
    final pos = LatLng((m!['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final h = (m['heading'] as num?)?.toDouble() ?? -1;
    return (pos, h);
  }

  /// Última posición conocida al instante (no bloquea esperando señal).
  static Future<(LatLng, double)> posicionRapida() async {
    final m = await _canal.invokeMethod<Map>('posicionRapida');
    final pos = LatLng((m!['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final h = (m['heading'] as num?)?.toDouble() ?? -1;
    return (pos, h);
  }
}
