import 'dart:async';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';

const _navy = Color(0xFF0A1E3C);
const _gold = Color(0xFFFFC107);

/// Vigila si Google Play tiene una versión nueva (API oficial In-App Updates).
///
/// Al abrir la app y al volver del segundo plano:
///   - Si Play permite la actualización **inmediata** → muestra la pantalla
///     completa de Play; al terminar, Play reinicia la app.
///   - Si no, y permite la **flexible** → descarga en segundo plano y, cuando
///     está lista, ofrece reiniciar.
///
/// En apps NO instaladas desde Google Play (APKlis / APK a mano) no hace nada:
/// Play responde que la actualización no está disponible.
class VigilanteVersion extends StatefulWidget {
  final Widget child;
  final String app; // 'cliente' o 'chofer'
  const VigilanteVersion({super.key, required this.child, required this.app});

  @override
  State<VigilanteVersion> createState() => _VigilanteVersionState();
}

class _VigilanteVersionState extends State<VigilanteVersion>
    with WidgetsBindingObserver {
  StreamSubscription<InstallStatus>? _sub;
  bool _flexIniciado = false;
  bool _avisoMostrado = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _revisar();
  }

  @override
  void dispose() {
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _revisar();
  }

  Future<void> _revisar() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability != UpdateAvailability.updateAvailable) return;
      if (info.immediateUpdateAllowed) {
        // Google muestra su propia pantalla bloqueante y reinicia la app.
        await InAppUpdate.performImmediateUpdate();
        return;
      }
      if (info.flexibleUpdateAllowed) {
        _flexible();
      }
    } catch (_) {
      // No instalada desde Google Play: no hacemos nada.
    }
  }

  Future<void> _flexible() async {
    if (_flexIniciado) return;
    _flexIniciado = true;
    try {
      final r = await InAppUpdate.startFlexibleUpdate();
      if (r != AppUpdateResult.success) {
        _flexIniciado = false;
        return;
      }
      _sub?.cancel();
      _sub = InAppUpdate.installUpdateListener.listen((st) {
        if (st == InstallStatus.downloaded) _ofrecerReinicio();
      });
    } catch (_) {
      _flexIniciado = false;
    }
  }

  void _ofrecerReinicio() {
    if (_avisoMostrado || !mounted) return;
    _avisoMostrado = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Actualización lista',
            style: TextStyle(color: _navy, fontWeight: FontWeight.bold)),
        content: const Text(
            'Ya se descargó la nueva versión de TaxiXpress. Reinicia la app para aplicarla.'),
        actions: [
          TextButton(
            onPressed: () {
              _avisoMostrado = false;
              Navigator.pop(ctx);
            },
            child: const Text('Más tarde'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _gold, foregroundColor: _navy),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await InAppUpdate.completeFlexibleUpdate();
              } catch (_) {}
            },
            child: const Text('Reiniciar y aplicar',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
