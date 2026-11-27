import 'dart:html' as html;

class Sistema {
  static Stream<int> get progreso => const Stream<int>.empty();

  /// Abre un enlace en una pestaña nueva.
  static Future<void> abrirUrl(String url) async {
    if (url.trim().isEmpty) return;
    html.window.open(url, '_blank');
  }

  /// En web no hay instalador de APK: se abre el enlace igualmente.
  static Future<void> descargarEInstalar(String url) async {
    if (url.trim().isEmpty) throw 'sin url';
    html.window.open(url, '_blank');
  }

  /// Versión de la app (en web no aplica).
  static Future<String> versionApp() async => '';
}
