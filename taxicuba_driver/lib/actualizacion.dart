import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';
import 'sistema.dart';

/// Versión de esta build. Súbela junto con la del panel admin en cada release.
const appVersion = '1.3.16';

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

/// Envuelve la app: si hay una versión más nueva publicada, la bloquea
/// con la pantalla de actualización (obligatoria u opcional).
class VigilanteVersion extends StatefulWidget {
  final Widget child;
  final String app; // 'cliente' o 'chofer'
  const VigilanteVersion({super.key, required this.child, required this.app});

  @override
  State<VigilanteVersion> createState() => _VigilanteVersionState();
}

class _VigilanteVersionState extends State<VigilanteVersion>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _info;
  bool _omitida = false; // el usuario tocó "Más tarde" (solo si no es obligatoria)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _revisar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _revisar();
  }

  Future<void> _revisar() async {
    try {
      final v = await ApiChofer.version(widget.app);
      final ultima = (v['version'] ?? '').toString();
      final obligatoria = v['obligatoria'] != false;
      // Si no es obligatoria y el usuario pidió "más tarde", no se la volvemos
      // a mostrar hasta la próxima vez que abra la app.
      if (_ultimaEsMayor(ultima, appVersion) && !(_omitida && !obligatoria)) {
        if (mounted) setState(() => _info = v);
      } else if (mounted && _info != null) {
        setState(() => _info = null);
      }
    } catch (_) {
      // Si no hay conexión, no bloqueamos.
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info != null) {
      return _PantallaActualizar(
        info: info,
        app: widget.app,
        onRetry: _revisar,
        onOmitir: () => setState(() { _omitida = true; _info = null; }),
      );
    }
    return widget.child;
  }
}

class _PantallaActualizar extends StatefulWidget {
  final Map<String, dynamic> info;
  final String app;
  final VoidCallback onRetry;
  final VoidCallback? onOmitir;
  const _PantallaActualizar({required this.info, required this.app, required this.onRetry, this.onOmitir});
  @override
  State<_PantallaActualizar> createState() => _PantallaActualizarState();
}

class _PantallaActualizarState extends State<_PantallaActualizar> {
  bool _descargando = false;
  String? _error;
  int _pct = 0;
  StreamSubscription<int>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _actualizar() async {
    final url = (widget.info['url'] ?? '').toString();
    if (url.isEmpty) {
      setState(() => _error = 'No hay enlace de descarga.');
      return;
    }
    setState(() { _descargando = true; _error = null; _pct = 0; });
    _sub?.cancel();
    _sub = Sistema.progreso.listen((p) {
      if (mounted) setState(() => _pct = p);
    });
    try {
      await Sistema.descargarEInstalar(url);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _descargando = false;
        _error = 'No se pudo descargar la actualización.';
      });
    } finally {
      _sub?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final obligatoria = info['obligatoria'] != false;
    final novedades = (info['novedades'] as List?)
            ?.map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList() ??
        [];
    final nombre = widget.app == 'chofer' ? 'TaxiXpress Conductores' : 'TaxiXpress';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: _navy,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.system_update_alt, color: _gold, size: 76),
                const SizedBox(height: 18),
                Text(obligatoria ? 'Actualización obligatoria' : 'Actualización disponible',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Text('Hay una versión nueva de $nombre. Actualiza para seguir usando la aplicación.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, height: 1.4)),
                const SizedBox(height: 10),
                Text('Versión ${info['version']}',
                    style: const TextStyle(color: _gold, fontWeight: FontWeight.bold)),
                if (novedades.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(16)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Novedades', style: TextStyle(color: _gold, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 10),
                      ...novedades.map((n) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Text('•  ', style: TextStyle(color: _gold, fontWeight: FontWeight.bold)),
                              Expanded(child: Text(n, style: const TextStyle(color: Colors.white, height: 1.3))),
                            ]),
                          )),
                    ]),
                  ),
                ],
                const SizedBox(height: 26),
                if (_descargando) ...[
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    const Text('Descargando actualización...',
                        style: TextStyle(color: Colors.white70)),
                    Text('$_pct%',
                        style: const TextStyle(color: _gold, fontWeight: FontWeight.bold, fontSize: 18)),
                  ]),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _pct > 0 ? _pct / 100 : null,
                      minHeight: 12,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation<Color>(_gold),
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: _gold, foregroundColor: _navy,
                        padding: const EdgeInsets.all(16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    onPressed: _descargando ? null : _actualizar,
                    icon: _descargando
                        ? const SizedBox(width: 20, height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: _navy))
                        : const Icon(Icons.download),
                    label: Text(_descargando ? 'Descargando... $_pct%' : 'Actualizar app',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8A)), textAlign: TextAlign.center),
                ],
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _descargando ? null : widget.onRetry,
                  child: const Text('Ya actualicé, volver a comprobar',
                      style: TextStyle(color: Colors.white70)),
                ),
                if (!obligatoria && widget.onOmitir != null)
                  TextButton(
                    onPressed: _descargando ? null : widget.onOmitir,
                    child: const Text('Más tarde',
                        style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
