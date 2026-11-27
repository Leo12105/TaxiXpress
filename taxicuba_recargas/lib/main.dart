import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _navy = Color(0xFF0A1E3C);
const _gold = Color(0xFFF2B203);
const _base = 'https://taxixpress.solution-webs.com/api';

void main() => runApp(const RecargasApp());

class RecargasApp extends StatelessWidget {
  const RecargasApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TaxiXpress Recargas',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: _navy),
        home: const PantallaRecargas(),
      );
}

// ------------------------------- HTTP -------------------------------
Future<String> _gwKey() async =>
    (await SharedPreferences.getInstance()).getString('rec_key') ?? '';

Future<dynamic> _apiGet(String path) async {
  final key = await _gwKey();
  final c = HttpClient();
  try {
    final req = await c.getUrl(Uri.parse('$_base$path'));
    req.headers.set('x-gw-key', key);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) return null;
    return json.decode(body);
  } catch (_) {
    return null;
  } finally {
    c.close(force: true);
  }
}

Future<bool> _apiPost(String path, Map<String, dynamic> data) async {
  final key = await _gwKey();
  final c = HttpClient();
  try {
    final req = await c.postUrl(Uri.parse('$_base$path'));
    req.headers.set('x-gw-key', key);
    req.headers.contentType = ContentType.json;
    req.write(json.encode(data));
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    c.close(force: true);
  }
}

String _fecha(int? ms) {
  if (ms == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

String _estadoTxt(String e) {
  switch (e) {
    case 'usada':
    case 'aprobada':
      return 'Acreditada';
    case 'recibido':
      return 'Sin casar';
    case 'rechazada':
      return 'Rechazada';
    case 'ignorada':
      return 'Ignorada';
    case 'duplicada':
      return 'Duplicada';
    case 'pendiente':
      return 'Pendiente';
    default:
      return e;
  }
}

Color _estadoColor(String e) {
  switch (e) {
    case 'usada':
    case 'aprobada':
      return Colors.green;
    case 'recibido':
    case 'pendiente':
      return Colors.orange;
    default:
      return Colors.red;
  }
}

// --------------------------- PANTALLA PRINCIPAL ---------------------------
class PantallaRecargas extends StatefulWidget {
  const PantallaRecargas({super.key});
  @override
  State<PantallaRecargas> createState() => _PantallaRecargasState();
}

class _PantallaRecargasState extends State<PantallaRecargas> {
  static const _canal = MethodChannel('cu.taxicuba/recargas');

  final claveC = TextEditingController();
  bool cargando = true;
  bool activo = false;
  int aprobadas = 0;
  int rechazadas = 0;
  String ultimo = '';
  Timer? _refresco;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final prefs = await SharedPreferences.getInstance();
    claveC.text = prefs.getString('rec_key') ?? '';
    await _refrescar();
    await _sincUltimo();
    if (activo && claveC.text.trim().isNotEmpty) {
      try { await _canal.invokeMethod('activar'); } catch (_) {}
    }
    setState(() => cargando = false);
    _refresco = Timer.periodic(const Duration(seconds: 2), (_) => _refrescar());
  }

  // Refresca el "último" con el estado REAL del aviso más reciente.
  Future<void> _sincUltimo() async {
    final r = await _apiGet('/gateway/recargas-historial');
    if (r is! List || r.isEmpty) return;
    final v = Map<String, dynamic>.from(r.first as Map);
    final est = (v['estado'] ?? '').toString();
    final monto = (v['monto'] as num?)?.toInt() ?? 0;
    final msg = (est == 'usada' || est == 'aprobada')
        ? 'Acreditada: $monto CUP'
        : ((est == 'recibido') ? 'Aviso recibido: $monto CUP' : 'No acreditada: $monto CUP');
    try { await _canal.invokeMethod('ponerUltimo', {'texto': msg}); } catch (_) {}
  }

  Future<void> _refrescar() async {
    try {
      final m = await _canal.invokeMethod<Map>('estado');
      if (m == null || !mounted) return;
      setState(() {
        activo = m['on'] == true;
        aprobadas = (m['aprobadas'] as num?)?.toInt() ?? aprobadas;
        rechazadas = (m['rechazadas'] as num?)?.toInt() ?? rechazadas;
        ultimo = (m['ultimo'] ?? '').toString();
      });
    } catch (_) {}
  }

  Future<void> _guardarClave() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('rec_key', claveC.text.trim());
    try {
      await _canal.invokeMethod('guardarClave', {'clave': claveC.text.trim()});
    } catch (_) {}
  }

  Future<void> _iniciar() async {
    if (claveC.text.trim().isEmpty) {
      _snack('Escribe la clave de la pasarela');
      return;
    }
    try {
      final ok = await _canal.invokeMethod<bool>('permiso');
      if (ok == false) {
        _snack('Concede el permiso de SMS para poder leer los mensajes');
      }
    } catch (_) {}
    await _guardarClave();
    try { await _canal.invokeMethod('activar'); } catch (_) {}
    await _refrescar();
  }

  Future<void> _detener() async {
    try { await _canal.invokeMethod('desactivar'); } catch (_) {}
    await _refrescar();
  }

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void _abrir(Widget w) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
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
        title: const Text('TaxiXpress Recargas'),
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'historial') _abrir(const PantallaHistorial());
              if (v == 'pendientes') _abrir(const PantallaPendientes());
              if (v == 'total') _abrir(const PantallaTotal());
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'historial', child: ListTile(leading: Icon(Icons.receipt_long), title: Text('Historial de recargas'))),
              PopupMenuItem(value: 'pendientes', child: ListTile(leading: Icon(Icons.pending_actions), title: Text('Recargas pendientes'))),
              PopupMenuItem(value: 'total', child: ListTile(leading: Icon(Icons.summarize), title: Text('Total transferido'))),
            ],
          ),
        ],
      ),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(18), children: [
              Container(padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: _navy, borderRadius: BorderRadius.circular(18)),
                child: Column(children: [
                  Icon(activo ? Icons.sms : Icons.sms_failed, color: _gold, size: 54),
                  const SizedBox(height: 8),
                  Text(activo ? 'ACTIVA · leyendo SMS' : 'Detenida',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text('$aprobadas aprobadas · $rechazadas rechazadas',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  if (ultimo.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(ultimo, textAlign: TextAlign.center,
                        style: const TextStyle(color: _gold, fontSize: 13, fontWeight: FontWeight.w600)),
                  ],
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
              const Text('Es la misma clave de la pasarela SMS (panel admin → SMS Gateway).',
                  style: TextStyle(color: Colors.grey, fontSize: 12.5)),
              const SizedBox(height: 22),
              if (!activo)
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: _gold, foregroundColor: _navy, padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: _iniciar,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('ACTIVAR', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
              if (activo)
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white, padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: _detener,
                  icon: const Icon(Icons.stop),
                  label: const Text('DETENER', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
              const SizedBox(height: 22),
              const Text('Usa el menú de arriba (⋮) para ver el historial, las recargas pendientes y el total transferido.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, fontSize: 13, height: 1.4)),
            ]),
    );
  }
}

// --------------------------- HISTORIAL ---------------------------
class PantallaHistorial extends StatefulWidget {
  const PantallaHistorial({super.key});
  @override
  State<PantallaHistorial> createState() => _PantallaHistorialState();
}

class _PantallaHistorialState extends State<PantallaHistorial> {
  List<Map<String, dynamic>>? lista;
  String? error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final r = await _apiGet('/gateway/recargas-historial');
    if (!mounted) return;
    setState(() {
      if (r is List) {
        lista = r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        error = null;
      } else {
        error = 'No se pudo cargar (revisa la clave).';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(title: const Text('Historial de recargas'), backgroundColor: _navy, foregroundColor: Colors.white),
      body: RefreshIndicator(onRefresh: _cargar, child: _cuerpo()),
    );
  }

  Widget _cuerpo() {
    if (error != null) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(error!))]);
    if (lista == null) return const Center(child: CircularProgressIndicator());
    if (lista!.isEmpty) return ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('No hay recargas todavía.'))]);
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: lista!.length,
      itemBuilder: (_, i) {
        final v = lista![i];
        final est = (v['estado'] ?? '').toString();
        return Card(
          child: ListTile(
            leading: CircleAvatar(backgroundColor: _navy, child: const Icon(Icons.sms, color: _gold, size: 20)),
            title: Text('${(v['monto'] as num?)?.toStringAsFixed(0) ?? 0} CUP', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${(v['telefono'] ?? '')}\n${_fecha((v['creado'] as num?)?.toInt())}\n${(v['motivo'] ?? '')}'),
            isThreeLine: true,
            trailing: Text(_estadoTxt(est), style: TextStyle(color: _estadoColor(est), fontWeight: FontWeight.bold, fontSize: 12)),
          ),
        );
      },
    );
  }
}

// --------------------------- PENDIENTES ---------------------------
class PantallaPendientes extends StatefulWidget {
  const PantallaPendientes({super.key});
  @override
  State<PantallaPendientes> createState() => _PantallaPendientesState();
}

class _PantallaPendientesState extends State<PantallaPendientes> {
  List<Map<String, dynamic>>? lista;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final r = await _apiGet('/gateway/recargas-pendientes');
    if (!mounted) return;
    setState(() => lista = (r is List) ? r.map((e) => Map<String, dynamic>.from(e as Map)).toList() : []);
  }

  Future<void> _accion(String tipo, int id, bool aprobar) async {
    final ok = await _apiPost(aprobar ? '/gateway/recarga-aprobar' : '/gateway/recarga-rechazar', {'tipo': tipo, 'id': id});
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? (aprobar ? 'Acreditada' : 'Rechazada') : 'No se pudo')));
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(title: const Text('Recargas pendientes'), backgroundColor: _navy, foregroundColor: Colors.white),
      body: RefreshIndicator(onRefresh: _cargar, child: _cuerpo()),
    );
  }

  Widget _cuerpo() {
    if (lista == null) return const Center(child: CircularProgressIndicator());
    if (lista!.isEmpty) return ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('No hay recargas pendientes. 🎉'))]);
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: lista!.length,
      itemBuilder: (_, i) {
        final v = lista![i];
        final tipo = (v['tipo'] ?? '').toString();
        final id = (v['id'] as num).toInt();
        return Card(
          child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${tipo == 'chofer' ? '🚕 Chofer' : '🧍 Cliente'}: ${v['quien'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('${(v['monto'] as num?)?.toStringAsFixed(0) ?? 0} CUP · ${_fecha((v['creado'] as num?)?.toInt())}', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                onPressed: () => _accion(tipo, id, true), child: const Text('Acreditar'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                onPressed: () => _accion(tipo, id, false), child: const Text('Rechazar'))),
            ]),
          ])),
        );
      },
    );
  }
}

// --------------------------- TOTAL ---------------------------
class PantallaTotal extends StatefulWidget {
  const PantallaTotal({super.key});
  @override
  State<PantallaTotal> createState() => _PantallaTotalState();
}

class _PantallaTotalState extends State<PantallaTotal> {
  List<Map<String, dynamic>>? lista;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final r = await _apiGet('/gateway/recargas-historial');
    if (!mounted) return;
    setState(() {
      final todas = (r is List) ? r.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];
      // Solo las acreditadas, de la más vieja a la más nueva.
      final cred = todas.where((e) => e['estado'] == 'usada' || e['estado'] == 'aprobada').toList();
      cred.sort((a, b) => ((a['creado'] ?? 0) as num).compareTo((b['creado'] ?? 0) as num));
      lista = cred;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cred = lista ?? [];
    double total = 0;
    for (final e in cred) total += ((e['monto'] as num?)?.toDouble() ?? 0);
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(title: const Text('Total transferido'), backgroundColor: _navy, foregroundColor: Colors.white),
      body: RefreshIndicator(onRefresh: _cargar, child: lista == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(14), children: [
              Container(padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: _navy, borderRadius: BorderRadius.circular(18)),
                child: Column(children: [
                  const Text('Total recibido', style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 4),
                  Text('${total.toStringAsFixed(0)} CUP', style: const TextStyle(color: _gold, fontSize: 32, fontWeight: FontWeight.bold)),
                  Text('${cred.length} transferencias acreditadas', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                ])),
              const SizedBox(height: 14),
              if (cred.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('Aún no hay transferencias acreditadas.'))
              else
                ...() {
                  double acum = 0;
                  final filas = <Widget>[];
                  for (final e in cred) {
                    final m = (e['monto'] as num?)?.toDouble() ?? 0;
                    acum += m;
                    filas.add(Card(child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.arrow_downward, color: Colors.green),
                      title: Text('+${m.toStringAsFixed(0)} CUP', style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(_fecha((e['creado'] as num?)?.toInt())),
                      trailing: Text('Acum: ${acum.toStringAsFixed(0)}', style: const TextStyle(color: _navy, fontWeight: FontWeight.w600, fontSize: 12.5)),
                    )));
                  }
                  return filas;
                }(),
            ])),
    );
  }
}
