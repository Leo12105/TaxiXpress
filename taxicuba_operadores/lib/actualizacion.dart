import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';
import 'sistema.dart';

const _navy = Color(0xFF0A1E3C);
const _gold = Color(0xFFFFC107);

bool _ultimaEsMayor(String ultima, String actual) {
  List<int> partes(String s) {
    final solo = s.replaceAll(RegExp(r'[^0-9.]'), '');
    return solo.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  }
  final a = partes(ultima), b = partes(actual);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Devuelve la info de actualización si hay una versión nueva, o null.
Future<Map<String, dynamic>?> revisarVersionOperador() async {
  try {
    final actual = await Sistema.versionApp();
    final v = await ApiOp.versionOperador();
    if (actual.isNotEmpty && _ultimaEsMayor('${v['version']}', actual)) return v;
  } catch (_) {}
  return null;
}

/// Pantalla de actualización de la app de Operadores.
class PantallaActualizarOperador extends StatefulWidget {
  final Map<String, dynamic> info;
  final VoidCallback onRetry;
  const PantallaActualizarOperador({super.key, required this.info, required this.onRetry});
  @override
  State<PantallaActualizarOperador> createState() => _PantallaActualizarOperadorState();
}

class _PantallaActualizarOperadorState extends State<PantallaActualizarOperador> {
  bool _descargando = false;
  int _pct = 0;
  StreamSubscription<int>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _actualizar() async {
    setState(() { _descargando = true; _pct = 0; });
    _sub?.cancel();
    _sub = Sistema.progreso.listen((p) { if (mounted) setState(() => _pct = p); });
    try {
      await Sistema.descargarEInstalar(ApiOp.urlApk);
    } catch (e) {
      if (mounted) {
        setState(() => _descargando = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo descargar: $e')));
      }
    } finally {
      _sub?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final nov = (widget.info['novedades'] as List?)
            ?.map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList() ??
        [];
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: _navy,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.system_update_alt, color: _gold, size: 70),
                const SizedBox(height: 16),
                const Text('Actualización de TaxiXpress Operadores',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('Hay una versión nueva: ${widget.info['version']}',
                    style: const TextStyle(color: _gold, fontWeight: FontWeight.bold)),
                if (nov.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                        color: Colors.white10, borderRadius: BorderRadius.circular(14)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final n in nov)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text('• $n',
                                style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (_descargando) ...[
                  LinearProgressIndicator(
                      value: _pct / 100, color: _gold, backgroundColor: Colors.white24),
                  const SizedBox(height: 8),
                  Text('Descargando… $_pct%', style: const TextStyle(color: Colors.white70)),
                ] else
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _gold, foregroundColor: _navy),
                      onPressed: _actualizar,
                      icon: const Icon(Icons.download),
                      label: const Text('Actualizar app',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),
                const SizedBox(height: 10),
                TextButton(
                    onPressed: _descargando ? null : widget.onRetry,
                    child: const Text('Ya actualicé, comprobar de nuevo',
                        style: TextStyle(color: Colors.white70))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
