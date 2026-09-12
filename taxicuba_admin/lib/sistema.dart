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
}
