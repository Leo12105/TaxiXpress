import 'package:flutter/services.dart';

class Telefono {
  static const _canal = MethodChannel('cu.taxicuba/telefono');

  /// Abre el marcador del teléfono con el número dado.
  static Future<void> llamar(String numero) async {
    if (numero.trim().isEmpty) return;
    await _canal.invokeMethod('llamar', {'numero': numero});
  }
}
