import 'dart:async';
import 'package:flutter/material.dart';
import 'actualizacion.dart';
import 'api.dart';
import 'servicio.dart';
import 'sistema.dart';
import 'splash.dart';

const navy = Color(0xFF0A1E3C);
const navyLight = Color(0xFF14305C);
const gold = Color(0xFFFFC107);

void main() => runApp(const OperadoresApp());

class OperadoresApp extends StatelessWidget {
  const OperadoresApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaxiXpress Operadores',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: navy),
      home: const PantallaCarga(child: RaizOp()),
    );
  }
}

// Comprueba actualizacion al abrir y luego muestra el login/panel.
class RaizOp extends StatefulWidget {
  const RaizOp({super.key});
  @override
  State<RaizOp> createState() => _RaizOpState();
}

class _RaizOpState extends State<RaizOp> {
  Map<String, dynamic>? _act;
  bool _listo = false;

  @override
  void initState() {
    super.initState();
    _revisar();
  }

  Future<void> _revisar() async {
    final v = await revisarVersionOperador();
    if (!mounted) return;
    setState(() { _act = v; _listo = true; });
  }

  @override
  Widget build(BuildContext context) {
    if (!_listo) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_act != null) {
      return PantallaActualizarOperador(
        info: _act!,
        onRetry: () async {
          final v = await revisarVersionOperador();
          if (mounted && v == null) setState(() => _act = null);
        },
      );
    }
    return const PuertaOp();
  }
}

// ---------------- LOGIN ----------------
class PuertaOp extends StatefulWidget {
  const PuertaOp({super.key});
  @override
  State<PuertaOp> createState() => _PuertaOpState();
}

class _PuertaOpState extends State<PuertaOp> {
  final usuarioC = TextEditingController();
  final claveC = TextEditingController();
  bool verClave = false, cargando = true, enviando = false;

  @override
  void initState() {
    super.initState();
    ApiOp.cargar().then((_) {
      if (!mounted) return;
      if (ApiOp.token != null) {
        Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const PanelOp()));
        return;
      }
      setState(() => cargando = false);
    });
  }

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> entrar() async {
    if (usuarioC.text.trim().isEmpty || claveC.text.isEmpty) {
      _snack('Pon tu usuario y contraseña');
      return;
    }
    setState(() => enviando = true);
    try {
      await ApiOp.login(usuarioC.text.trim(), claveC.text);
    } catch (e) {
      if (mounted) {
        setState(() => enviando = false);
        _snack('$e');
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const PanelOp()));
  }

  @override
  Widget build(BuildContext context) {
    if (cargando) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: Column(children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [navyLight, navy], begin: Alignment.topCenter, end: Alignment.bottomCenter),
            ),
            child: Column(children: [
              Container(
                width: 64, height: 64,
                decoration: const BoxDecoration(color: gold, shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 4))]),
                child: const Icon(Icons.support_agent, color: navy, size: 34),
              ),
              const SizedBox(height: 12),
              const Text('TaxiXpress',
                  style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: .5)),
              const SizedBox(height: 2),
              const Text('Operadores', style: TextStyle(color: gold, fontSize: 13, fontWeight: FontWeight.w600)),
            ]),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 26),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Entrar', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: navy)),
                  const SizedBox(height: 2),
                  Text('Acceso para operadores de soporte', style: TextStyle(color: Colors.grey[600], fontSize: 13.5)),
                  const SizedBox(height: 16),
                  _provincia(),
                  const SizedBox(height: 16),
                  TextField(
                      controller: usuarioC,
                      decoration: const InputDecoration(labelText: 'Usuario', border: OutlineInputBorder(), prefixIcon: Icon(Icons.person))),
                  const SizedBox(height: 12),
                  TextField(
                      controller: claveC,
                      obscureText: !verClave,
                      onSubmitted: (_) => entrar(),
                      decoration: InputDecoration(
                          labelText: 'Contraseña', border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.lock),
                          suffixIcon: IconButton(
                              icon: Icon(verClave ? Icons.visibility_off : Icons.visibility),
                              onPressed: () => setState(() => verClave = !verClave)))),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 54,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: navy, foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      onPressed: enviando ? null : entrar,
                      child: enviando
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('ENTRAR', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: .4)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _provincia() => Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE3E8F0))),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(children: [
          const Icon(Icons.location_on_outlined, size: 20, color: navy),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<Provincia>(
                value: ApiOp.provincia,
                isExpanded: true,
                icon: const Icon(Icons.keyboard_arrow_down),
                items: provincias.map((p) => DropdownMenuItem(value: p, child: Text(p.nombre))).toList(),
                onChanged: (p) { if (p != null) ApiOp.elegirProvincia(p).then((_) => setState(() {})); },
              ),
            ),
          ),
        ]),
      );
}

// ---------------- BANDEJA ----------------
class PanelOp extends StatefulWidget {
  const PanelOp({super.key});
  @override
  State<PanelOp> createState() => _PanelOpState();
}

class _PanelOpState extends State<PanelOp> {
  List<Map<String, dynamic>> chats = [];
  bool cargando = true;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    if (ApiOp.token != null) ServicioOperador.iniciar(ApiOp.token!, ApiOp.base);
    _cargar();
    _t = Timer.periodic(const Duration(seconds: 4), (_) => _cargar());
  }

  @override
  void dispose() { _t?.cancel(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final c = await ApiOp.chats();
      if (mounted) setState(() { chats = c; cargando = false; });
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  Future<void> _salir() async {
    await ServicioOperador.detener();
    await ApiOp.salir();
    if (mounted) Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const PuertaOp()));
  }

  String _hora(dynamic ms) {
    if (ms == null) return '';
    final n = ms is int ? ms : int.tryParse('$ms');
    if (n == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(n);
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Soporte', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          Text(ApiOp.nombre, style: const TextStyle(fontSize: 12, color: gold)),
        ]),
        backgroundColor: navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
              onPressed: () => Sistema.ignorarBateria(),
              icon: const Icon(Icons.battery_alert),
              tooltip: 'Permitir avisos en segundo plano'),
          IconButton(onPressed: _salir, icon: const Icon(Icons.logout), tooltip: 'Cerrar sesión'),
        ],
      ),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : (chats.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No hay conversaciones todavía.', style: TextStyle(color: Colors.grey))))
              : RefreshIndicator(
                  onRefresh: _cargar,
                  child: ListView.builder(
                    itemCount: chats.length,
                    itemBuilder: (_, i) {
                      final c = chats[i];
                      final n = (c['no_leidos'] ?? 0) as num;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: navy,
                          child: Text((c['nombre'] ?? 'Chofer').toString().substring(0, 1).toUpperCase(),
                              style: const TextStyle(color: Colors.white)),
                        ),
                        title: Text((c['nombre'] ?? c['driverId']).toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text((c['ultimo'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(_hora(c['fecha']), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                          if (n > 0)
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(10)),
                              child: Text('${n.toInt()}', style: const TextStyle(color: navy, fontWeight: FontWeight.bold, fontSize: 11)),
                            ),
                        ]),
                        onTap: () => Navigator.of(context)
                            .push(MaterialPageRoute(
                                builder: (_) => ChatOp(driverId: c['driverId'].toString(), nombre: (c['nombre'] ?? 'Chofer').toString())))
                            .then((_) => _cargar()),
                      );
                    },
                  ))),
    );
  }
}

// ---------------- CHAT ----------------
class ChatOp extends StatefulWidget {
  final String driverId, nombre;
  const ChatOp({super.key, required this.driverId, required this.nombre});
  @override
  State<ChatOp> createState() => _ChatOpState();
}

class _ChatOpState extends State<ChatOp> {
  List<Map<String, dynamic>> ms = [];
  final msgC = TextEditingController();
  final scroll = ScrollController();
  Timer? _t;
  bool cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
    _t = Timer.periodic(const Duration(seconds: 4), (_) => _cargar());
  }

  @override
  void dispose() { _t?.cancel(); msgC.dispose(); scroll.dispose(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final r = await ApiOp.mensajes(widget.driverId);
      if (!mounted) return;
      setState(() { ms = r; cargando = false; });
      _abajo();
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  void _abajo() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  Future<void> _enviar() async {
    final t = msgC.text.trim();
    if (t.isEmpty) return;
    msgC.clear();
    setState(() => ms.add({'id': -1, 'de': 'operador', 'operadorNombre': ApiOp.nombre, 'texto': t}));
    _abajo();
    try {
      await ApiOp.enviar(widget.driverId, t);
      await _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _burbuja(Map<String, dynamic> m) {
    final mio = m['de'] == 'operador';
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
        decoration: BoxDecoration(
          color: mio ? const Color(0xFFDCF3FF) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.black12),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (mio && m['operadorNombre'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(m['operadorNombre'].toString(),
                  style: const TextStyle(fontWeight: FontWeight.bold, color: navy, fontSize: 12.5)),
            ),
          Text(m['texto'].toString(), style: const TextStyle(fontSize: 15)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5F9),
      appBar: AppBar(title: Text(widget.nombre), backgroundColor: navy, foregroundColor: Colors.white),
      body: Column(children: [
        Expanded(
          child: cargando
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(controller: scroll, itemCount: ms.length, itemBuilder: (_, i) => _burbuja(ms[i])),
        ),
        SafeArea(
          child: Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: Row(children: [
              Expanded(
                child: TextField(
                    controller: msgC,
                    decoration: const InputDecoration(hintText: 'Escribe una respuesta...', border: OutlineInputBorder()),
                    onSubmitted: (_) => _enviar()),
              ),
              const SizedBox(width: 8),
              IconButton(onPressed: _enviar, icon: const Icon(Icons.send, color: navy)),
            ]),
          ),
        ),
      ]),
    );
  }
}
