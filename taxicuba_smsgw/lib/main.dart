import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _navy = Color(0xFF0A1E3C);
const _gold = Color(0xFFF2B203);

void main() => runApp(const SmsGwApp());

class SmsGwApp extends StatelessWidget {
  const SmsGwApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TaxiXpress SMS',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: _navy),
        home: const PantallaGateway(),
      );
}

class PantallaGateway extends StatefulWidget {
  const PantallaGateway({super.key});
  @override
  State<PantallaGateway> createState() => _PantallaGatewayState();
}

class _PantallaGatewayState extends State<PantallaGateway> {
  static const _canal = MethodChannel('cu.taxicuba/sms');

  final claveC = TextEditingController();
  bool cargando = true;
  bool activo = false;
  int enviados = 0;
  int fallidos = 0;
  String estado = 'Detenido';
  Timer? _refresco;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final prefs = await SharedPreferences.getInstance();
    claveC.text = prefs.getString('gw_key') ?? '';
    await _refrescar();
    // Si ya estaba activa, asegura que el servicio siga corriendo (y el botón
    // encendido) aunque el teléfono se haya reiniciado o el sistema la matara.
    if (activo && claveC.text.trim().isNotEmpty) {
      try { await _canal.invokeMethod('iniciar', {'clave': claveC.text.trim()}); } catch (_) {}
    }
    setState(() => cargando = false);
    // Refresca el estado real cada 2 segundos.
    _refresco = Timer.periodic(const Duration(seconds: 2), (_) => _refrescar());
  }

  Future<void> _refrescar() async {
    try {
      final m = await _canal.invokeMethod<Map>('estado');
      if (m == null || !mounted) return;
      setState(() {
        activo = m['on'] == true;
        enviados = (m['enviados'] as num?)?.toInt() ?? enviados;
        fallidos = (m['fallidos'] as num?)?.toInt() ?? fallidos;
        final e = (m['estado'] ?? '').toString();
        if (e.isNotEmpty) estado = e;
      });
    } catch (_) {}
  }

  Future<void> _guardarClave() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gw_key', claveC.text.trim());
  }

  Future<void> _iniciar() async {
    if (claveC.text.trim().isEmpty) {
      _snack('Escribe la clave de la pasarela');
      return;
    }
    try {
      final ok = await _canal.invokeMethod<bool>('permiso');
      if (ok == false) {
        _snack('Concede el permiso de SMS para que la pasarela funcione');
      }
    } catch (_) {}
    await _guardarClave();
    try { await _canal.invokeMethod('iniciar', {'clave': claveC.text.trim()}); } catch (_) {}
    await _refrescar();
  }

  Future<void> _detener() async {
    try { await _canal.invokeMethod('detener'); } catch (_) {}
    await _refrescar();
  }

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  @override
  void dispose() {
    _refresco?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(
        title: const Text('TaxiXpress SMS'),
        backgroundColor: _navy,
        foregroundColor: Colors.white),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(18), children: [
              Container(padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: _navy, borderRadius: BorderRadius.circular(18)),
                child: Column(children: [
                  Icon(activo ? Icons.sms : Icons.sms_failed, color: _gold, size: 54),
                  const SizedBox(height: 8),
                  Text(activo ? 'ACTIVA · siempre encendida' : estado,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text('$enviados enviados · $fallidos fallidos',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                ])),
              const SizedBox(height: 18),
              const Text('Clave de la pasarela', style: TextStyle(fontWeight: FontWeight.bold, color: _navy)),
              const SizedBox(height: 6),
              TextField(controller: claveC,
                decoration: InputDecoration(
                  hintText: 'Pega aquí la clave del panel admin',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
                enabled: !activo),
              const SizedBox(height: 8),
              const Text('Esta clave se genera en el panel admin → sección SMS Gateway.',
                  style: TextStyle(color: Colors.grey, fontSize: 12.5)),
              const SizedBox(height: 22),
              if (!activo)
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: _gold, foregroundColor: _navy, padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: _iniciar,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('ACTIVAR PASARELA', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
              if (activo)
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white, padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: _detener,
                  icon: const Icon(Icons.stop),
                  label: const Text('DETENER', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
              const SizedBox(height: 22),
              Container(padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.black12)),
                child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Cómo funciona', style: TextStyle(fontWeight: FontWeight.bold, color: _navy)),
                  SizedBox(height: 6),
                  Text('1. Genera la clave en el panel admin.\n'
                       '2. Pégala aquí y toca ACTIVAR una sola vez.\n'
                       '3. Deja el teléfono con tu SIM y con internet.\n'
                       '4. La pasarela queda encendida siempre: se reinicia sola al\n'
                       '   apagar/encender el teléfono o si cambia de red.\n'
                       '5. Los códigos SMS de tus clientes y choferes se envían solos.',
                      style: TextStyle(color: Colors.black54, fontSize: 13, height: 1.5)),
                ])),
            ]),
    );
  }
}
