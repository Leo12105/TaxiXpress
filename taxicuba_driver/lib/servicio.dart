import 'package:flutter/services.dart';

/// Controla el servicio en primer plano que avisa de viajes
/// aunque la app esté cerrada o en segundo plano.
class ServicioChofer {
  static const _canal = MethodChannel('cu.taxicuba/servicio');

  static Future<void> iniciar(String token, String base) async {
    try {
      await _canal.invokeMethod('iniciar', {'token': token, 'base': base});
    } catch (_) {}
  }

  static Future<void> detener() async {
    try {
      await _canal.invokeMethod('detener');
    } catch (_) {}
  }

  /// Pide todos los permisos de una vez (al entrar al mapa).
  static Future<void> pedirPermisos() async {
    try {
      await _canal.invokeMethod('pedirPermisos');
    } catch (_) {}
  }
}
