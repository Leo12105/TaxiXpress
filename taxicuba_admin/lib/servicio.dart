import 'package:flutter/services.dart';

class ServicioAdmin {
  static const _canal = MethodChannel('cu.taxicuba/servicio');

  static Future<void> iniciar(String clave, String base) async {
    try { await _canal.invokeMethod('iniciar', {'clave': clave, 'base': base}); } catch (_) {}
  }

  static Future<void> detener() async {
    try { await _canal.invokeMethod('detener'); } catch (_) {}
  }
}
