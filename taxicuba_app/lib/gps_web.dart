import 'dart:async';
import 'dart:html' as html;
import 'package:latlong2/latlong.dart';

/// Versión web del GPS: usa la ubicación del navegador (Geolocation API).
class Gps {
  static Stream<double> get rumbo => const Stream<double>.empty();

  /// Flujo continuo de ubicación del navegador.
  /// Emite posición, rumbo y precisión (metros).
  static Stream<(LatLng, double, double)> get flujo {
    try {
      return html.window.navigator.geolocation.watchPosition().map((g) {
        final c = g.coords;
        return (
          LatLng((c?.latitude ?? 0).toDouble(), (c?.longitude ?? 0).toDouble()),
          (c?.heading ?? -1).toDouble(),
          (c?.accuracy ?? 999).toDouble(),
        );
      });
    } catch (_) {
      return const Stream<(LatLng, double, double)>.empty();
    }
  }

  /// Posición actual del navegador (pide permiso si hace falta).
  static Future<LatLng> posicion() async {
    final g = await html.window.navigator.geolocation.getCurrentPosition();
    final c = g.coords;
    return LatLng((c?.latitude ?? 0).toDouble(), (c?.longitude ?? 0).toDouble());
  }

  /// Última posición conocida (en web equivale a pedir la actual).
  static Future<(LatLng, double)> posicionRapida() async {
    final g = await html.window.navigator.geolocation.getCurrentPosition();
    final c = g.coords;
    return (
      LatLng((c?.latitude ?? 0).toDouble(), (c?.longitude ?? 0).toDouble()),
      (c?.heading ?? -1).toDouble(),
    );
  }
}
