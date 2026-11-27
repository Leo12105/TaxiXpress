import 'dart:html' as html;

class Telefono {
  /// En web abre el enlace tel: (el sistema decide cómo marcar).
  static Future<void> llamar(String numero) async {
    if (numero.trim().isEmpty) return;
    html.window.location.href = 'tel:$numero';
  }
}
