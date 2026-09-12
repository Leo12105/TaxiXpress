import 'package:flutter/material.dart';

/// Pantalla de carga: muestra la foto a pantalla completa unos segundos
/// mientras la app termina de iniciar.
class PantallaCarga extends StatefulWidget {
  final Widget child;
  final Duration duracion;
  const PantallaCarga({super.key, required this.child, this.duracion = const Duration(milliseconds: 2200)});

  @override
  State<PantallaCarga> createState() => _PantallaCargaState();
}

class _PantallaCargaState extends State<PantallaCarga> {
  bool _listo = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.duracion, () {
      if (mounted) setState(() => _listo = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_listo) {
      return widget.child;
    }
    return Scaffold(
      backgroundColor: const Color(0xFF02102E),
      body: SizedBox.expand(
        child: Image.asset('assets/pantalladecarga.jpg', fit: BoxFit.cover),
      ),
    );
  }
}
