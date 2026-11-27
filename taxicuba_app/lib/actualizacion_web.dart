import 'package:flutter/material.dart';

/// En web no hay "In-App Updates" (eso es de Google Play/Android):
/// este vigilante simplemente muestra la app tal cual.
class VigilanteVersion extends StatelessWidget {
  final Widget child;
  final String app; // 'cliente' o 'chofer'
  const VigilanteVersion({super.key, required this.child, required this.app});

  @override
  Widget build(BuildContext context) => child;
}
