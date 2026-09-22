import 'package:flutter/services.dart';

class Sistema {
  static const _canal = MethodChannel('cu.taxicuba/sistema');
  static const _canalProgreso = EventChannel('cu.taxicuba/progreso');

  static Stream<int> get progreso =>
      _canalProgreso.receiveBroadcastStream().map((e) => (e as num).toInt());

  static Future<void> descargarEInstalar(String url) async {
    if (url.trim().isEmpty) throw 'sin url';
    await _canal.invokeMethod('descargarEInstalar', {'url': url});
  }

  /// Versión instalada de la app (versionName real del APK).
  static Future<String> versionApp() async {
    try { return await _canal.invokeMethod<String>('versionApp') ?? ''; } catch (_) { return ''; }
  }

  /// Abre los ajustes para excluir la app de la optimización de batería.
  static Future<void> ignorarBateria() async {
    try { await _canal.invokeMethod('ignorarBateria'); } catch (_) {}
  }
}
