import 'package:flutter/services.dart';

class Sistema {
  static const _canal = MethodChannel('cu.taxicuba/sistema');
  static const _canalProgreso = EventChannel('cu.taxicuba/progreso');

  /// Porcentaje (0-100) de la descarga de actualización.
  static Stream<int> get progreso =>
      _canalProgreso.receiveBroadcastStream().map((e) => (e as num).toInt());

  /// Abre un enlace en el navegador.
  static Future<void> abrirUrl(String url) async {
    if (url.trim().isEmpty) return;
    try {
      await _canal.invokeMethod('abrirUrl', {'url': url});
    } catch (_) {}
  }

  /// Descarga la nueva APK y abre el instalador del sistema (sin navegador).
  static Future<void> descargarEInstalar(String url) async {
    if (url.trim().isEmpty) throw 'sin url';
    await _canal.invokeMethod('descargarEInstalar', {'url': url});
  }

  /// Versión instalada de la app (versionName real del APK).
  static Future<String> versionApp() async {
    try { return await _canal.invokeMethod<String>('versionApp') ?? ''; } catch (_) { return ''; }
  }

  /// Activa/desactiva las notificaciones de ayuda en la vía.
  static Future<void> setAvisosAyuda(bool on) async {
    try { await _canal.invokeMethod('setAvisosAyuda', {'on': on}); } catch (_) {}
  }

  static Future<bool> getAvisosAyuda() async {
    try { return (await _canal.invokeMethod('getAvisosAyuda')) == true; } catch (_) { return true; }
  }

  /// Chofer conectado (recibiendo viajes) o desconectado.
  static Future<void> setOnline(bool on) async {
    try { await _canal.invokeMethod('setOnline', {'on': on}); } catch (_) {}
  }

  static Future<bool> getOnline() async {
    try { return (await _canal.invokeMethod('getOnline')) == true; } catch (_) { return true; }
  }
}
