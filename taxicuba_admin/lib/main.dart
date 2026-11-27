import 'dart:async';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'splash.dart';
import 'actualizacion.dart';
import 'servicio.dart';

const navy = Color(0xFF0A1E3C);
const gold = Color(0xFFFFC107);

void main() => runApp(const TaxiXpressAdminApp());

class TaxiXpressAdminApp extends StatelessWidget {
  const TaxiXpressAdminApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaxiXpress Admin',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: navy),
      home: const PantallaCarga(child: PuertaAdmin()),
    );
  }
}

// ---------------- LOGIN ----------------
class PuertaAdmin extends StatefulWidget {
  const PuertaAdmin({super.key});
  @override
  State<PuertaAdmin> createState() => _PuertaAdminState();
}

class _PuertaAdminState extends State<PuertaAdmin> {
  final claveC = TextEditingController();
  bool cargando = false;
  bool pidiendoHuella = false;
  bool hayClaveGuardada = false;
  String? error;
  final _auth = LocalAuthentication();
  static const _prefClave = 'admin_clave_guardada';

  @override
  void initState() {
    super.initState();
    ApiAdmin.cargarProvincia().then((_) async {
      if (mounted) setState(() {});
      await _intentarBiometrico();
    });
  }

  Future<void> _intentarBiometrico() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final guardada = prefs.getString(_prefClave);
      if (mounted) setState(() => hayClaveGuardada = (guardada != null && guardada.isNotEmpty));
      if (guardada == null || guardada.isEmpty) return; // primera vez: pide la clave
      bool puede = false;
      try {
        puede = await _auth.isDeviceSupported() &&
            (await _auth.canCheckBiometrics || (await _auth.getAvailableBiometrics()).isNotEmpty);
      } catch (_) {}
      if (!puede) return; // sin biométrico: pide la clave (el usuario debe poder entrar)
      if (!mounted) return;
      setState(() { pidiendoHuella = true; error = null; });
      bool ok = false;
      try {
        ok = await _auth.authenticate(
          localizedReason: 'Desbloquea TaxiXpress Admin',
          options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true, useErrorDialogs: true),
        );
      } catch (_) { ok = false; }
      if (!mounted) return;
      setState(() => pidiendoHuella = false);
      if (ok) {
        final valida = await ApiAdmin.validar(guardada);
        if (!mounted) return;
        if (valida) {
          ServicioAdmin.iniciar(guardada, ApiAdmin.base);
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const PanelAdmin()));
        } else {
          setState(() => error = 'Sesión expirada, escribe la clave');
        }
      }
    } catch (_) {
      if (mounted) setState(() => pidiendoHuella = false);
    }
  }

  Future<void> entrar() async {
    if (claveC.text.trim().isEmpty) {
      setState(() => error = 'Escribe la clave');
      return;
    }
    setState(() { cargando = true; error = null; });
    final k = claveC.text.trim();
    final ok = await ApiAdmin.validar(k);
    if (!mounted) return;
    if (ok) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefClave, k);
      ServicioAdmin.iniciar(k, ApiAdmin.base);
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const PanelAdmin()));
    } else {
      setState(() { cargando = false; error = 'Clave incorrecta'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 96, height: 96,
                decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(24)),
                child: const Icon(Icons.admin_panel_settings, color: navy, size: 54),
              ),
              const SizedBox(height: 20),
              const Text('TaxiXpress Admin',
                  style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text('Panel de administración',
                  style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 28),
              DropdownButtonFormField<Provincia>(
                initialValue: ApiAdmin.provincia,
                dropdownColor: const Color(0xFF16324F),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Provincia',
                  labelStyle: const TextStyle(color: Colors.white70),
                  filled: true, fillColor: Colors.white10,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
                items: provincias.map((p) => DropdownMenuItem(value: p, child: Text(p.nombre))).toList(),
                onChanged: (p) { if (p != null) ApiAdmin.elegirProvincia(p).then((_) => setState((){})); },
              ),
              const SizedBox(height: 14),
              TextField(
                controller: claveC,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Clave de administrador',
                  labelStyle: const TextStyle(color: Colors.white70),
                  filled: true, fillColor: Colors.white10,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onSubmitted: (_) => entrar(),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: const TextStyle(color: Color(0xFFFF8A8A))),
              ],
              if (pidiendoHuella) ...[
                const SizedBox(height: 16),
                const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: gold)),
                  SizedBox(width: 10),
                  Text('Esperando huella…', style: TextStyle(color: Colors.white70)),
                ]),
              ] else if (hayClaveGuardada) ...[
                const SizedBox(height: 14),
                SizedBox(width: double.infinity, child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: gold, side: const BorderSide(color: gold),
                      padding: const EdgeInsets.all(14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: _intentarBiometrico,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('DESBLOQUEAR CON HUELLA', style: TextStyle(fontWeight: FontWeight.bold)))),
              ],
              const SizedBox(height: 18),
              SizedBox(width: double.infinity, child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: navy,
                    padding: const EdgeInsets.all(16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: cargando ? null : entrar,
                child: cargando
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: navy))
                    : const Text('ENTRAR', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              )),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------- PANEL ----------------
class PanelAdmin extends StatefulWidget {
  const PanelAdmin({super.key});
  @override
  State<PanelAdmin> createState() => _PanelAdminState();
}

class _PanelAdminState extends State<PanelAdmin> {
  int tab = 0;
  Map<String, dynamic>? _actualizacion;
  int pendChoferes = 0, pendVehiculos = 0, pendRecargas = 0;
  Timer? _tPend;

  @override
  void initState() {
    super.initState();
    _revisarVersion(manual: false);
    _cargarPendientes();
    _tPend = Timer.periodic(const Duration(seconds: 20), (_) => _cargarPendientes());
  }

  @override
  void dispose() { _tPend?.cancel(); super.dispose(); }

  Future<void> _cargarPendientes() async {
    try {
      final d = await ApiAdmin.drivers();
      final v = await ApiAdmin.vehiculosPend();
      final r = await ApiAdmin.recargas();
      if (!mounted) return;
      setState(() {
        pendChoferes = d.where((x) => x['aprobado'] != 1).length;
        pendVehiculos = v.length;
        pendRecargas = r.where((x) => x['estado'] == 'pendiente').length;
      });
    } catch (_) {}
  }

  Future<void> _revisarVersion({required bool manual}) async {
    final v = await revisarVersionAdmin();
    if (!mounted) return;
    if (v != null) {
      setState(() => _actualizacion = v);
    } else if (manual) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Estás en la última versión')));
    }
  }

  NavigationDestination _dest(IconData icon, IconData sel, String label, int n) {
    return NavigationDestination(
      icon: n > 0 ? Badge(label: Text('$n'), child: Icon(icon)) : Icon(icon),
      selectedIcon: n > 0 ? Badge(label: Text('$n'), child: Icon(sel)) : Icon(sel),
      label: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_actualizacion != null) {
      return PantallaActualizar(
        info: _actualizacion!,
        clave: ApiAdmin.clave ?? '',
        onRetry: () async {
          final v = await revisarVersionAdmin();
          if (mounted && v == null) setState(() => _actualizacion = null);
        },
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaxiXpress Admin', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: navy, foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Buscar actualización',
            icon: const Icon(Icons.system_update_alt),
            onPressed: () => _revisarVersion(manual: true),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              ServicioAdmin.detener();
              ApiAdmin.clave = null;
              try {
                final p = await SharedPreferences.getInstance();
                await p.remove('admin_clave_guardada');
              } catch (_) {}
              if (!mounted) return;
              Navigator.of(context).pushReplacement(
                  MaterialPageRoute(builder: (_) => const PuertaAdmin()));
            },
          ),
        ],
      ),
      body: IndexedStack(
        index: tab,
        children: const [TabChoferes(), TabVehiculos(), TabTarifas(), TabViajes(), TabComisiones(), TabNotificaciones(), TabOperadores()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) { setState(() => tab = i); _cargarPendientes(); },
        indicatorColor: gold.withOpacity(0.28),
        destinations: [
          _dest(Icons.people_outline, Icons.people, 'Choferes', pendChoferes),
          _dest(Icons.garage_outlined, Icons.garage, 'Garaje', pendVehiculos),
          const NavigationDestination(icon: Icon(Icons.price_change_outlined), selectedIcon: Icon(Icons.price_change), label: 'Tarifas'),
          const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Viajes'),
          _dest(Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Comisiones', pendRecargas),
          _dest(Icons.campaign_outlined, Icons.campaign, 'Avisos', 0),
          const NavigationDestination(icon: Icon(Icons.support_agent), label: 'Operadores'),
        ],
      ),
    );
  }
}

String urlFoto(String? u) {
  if (u == null || u.isEmpty) return '';
  return u.startsWith('http') ? u : ApiAdmin.base + u;
}

// ---------------- CHOFERES ----------------
class TabChoferes extends StatefulWidget {
  const TabChoferes({super.key});
  @override
  State<TabChoferes> createState() => _TabChoferesState();
}

class _TabChoferesState extends State<TabChoferes> {
  List<Map<String, dynamic>>? lista;
  String? error;
  Timer? timer;
  final buscador = TextEditingController();
  String _q = '';
  int _filtro = 0; // 0 = todos, 1 = pendientes, 2 = aprobados

  @override
  void initState() {
    super.initState();
    _cargar();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _cargar());
  }

  @override
  void dispose() { timer?.cancel(); buscador.dispose(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final d = await ApiAdmin.drivers();
      if (mounted) setState(() { lista = d; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _accion(Future<void> f) async { await f; _cargar(); }

  @override
  Widget build(BuildContext context) {
    if (lista == null && error == null) return const Center(child: CircularProgressIndicator());
    if (error != null) return _ErrorVista(msg: error!, onReintentar: _cargar);

    final q = _q.trim().toLowerCase();
    var orden = [...(lista ?? [])];
    orden.sort((a, b) {
      final pa = (a['aprobado'] == 1) ? 1 : 0;
      final pb = (b['aprobado'] == 1) ? 1 : 0;
      return pa.compareTo(pb);
    });
    if (_filtro == 1) orden = orden.where((d) => d['aprobado'] != 1).toList();
    if (_filtro == 2) orden = orden.where((d) => d['aprobado'] == 1).toList();
    if (q.isNotEmpty) {
      orden = orden.where((d) =>
          '${d['nombre'] ?? ''}'.toLowerCase().contains(q) ||
          '${d['telefono'] ?? ''}'.toLowerCase().contains(q)).toList();
    }
    final pend = (lista ?? []).where((d) => d['aprobado'] != 1).length;

    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child: Column(children: [
        TextField(
          controller: buscador,
          onChanged: (v) => setState(() => _q = v),
          decoration: InputDecoration(
            hintText: 'Buscar por nombre o teléfono',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _q.isEmpty ? null : IconButton(icon: const Icon(Icons.close),
                onPressed: () { buscador.clear(); setState(() => _q = ''); }),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            isDense: true),
        ),
        const SizedBox(height: 8),
        Row(children: [
          _chip('Todos', 0, lista!.length),
          const SizedBox(width: 8),
          _chip('Pendientes', 1, pend),
          const SizedBox(width: 8),
          _chip('Aprobados', 2, lista!.length - pend),
        ]),
      ])),
      const SizedBox(height: 6),
      Expanded(child: lista!.isEmpty
          ? const Center(child: Text('No hay choferes registrados.'))
          : orden.isEmpty
              ? const Center(child: Text('Sin resultados.'))
              : RefreshIndicator(onRefresh: _cargar, child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                  itemCount: orden.length,
                  itemBuilder: (_, i) => _tarjeta(orden[i]),
                ))),
    ]);
  }

  Widget _chip(String label, int valor, int n) {
    return ChoiceChip(
      selected: _filtro == valor,
      onSelected: (_) => setState(() => _filtro = valor),
      label: Text('$label ($n)'),
    );
  }

  Widget _tarjeta(Map<String, dynamic> d) {
    final aprobado = d['aprobado'] == 1;
    final rating = ((d['rating_n'] ?? 0) as num) > 0
        ? (((d['rating_sum'] as num) / (d['rating_n'] as num))).toStringAsFixed(1)
        : '—';
    final f = urlFoto(d['foto']?.toString());
    final fc = urlFoto(d['foto_carro']?.toString());
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.black.withOpacity(0.08))),
      child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(radius: 24,
            backgroundColor: navy.withOpacity(0.08),
            backgroundImage: f.isNotEmpty ? NetworkImage(f) : null,
            child: f.isEmpty ? const Icon(Icons.person, color: navy) : null),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${d['nombre'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text('${d['telefono'] ?? ''}', style: const TextStyle(color: Colors.grey, fontSize: 13)),
            const SizedBox(height: 2),
            Text('${d['carro'] ?? ''} ${d['chapa'] ?? ''}  ·  ★ $rating',
                style: const TextStyle(color: Colors.grey, fontSize: 12.5),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: 8),
          if (fc.isNotEmpty)
            ClipRRect(borderRadius: BorderRadius.circular(10),
              child: Image.network(fc, width: 56, height: 56, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(width: 56, height: 56))),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          _estadoChip(aprobado),
          const Spacer(),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: navy),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => DetalleChofer(d: d))),
            icon: const Icon(Icons.badge_outlined, size: 18), label: const Text('Documentos')),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          if (!aprobado) ...[
            Expanded(child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
              onPressed: () => _accion(ApiAdmin.aprobar(d['id'].toString())),
              icon: const Icon(Icons.check, size: 18), label: const Text('Aprobar'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
              onPressed: () => _rechazar(d),
              icon: const Icon(Icons.close, size: 18), label: const Text('Rechazar'))),
          ] else
            Expanded(child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
              onPressed: () => _eliminar(d),
              icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Eliminar'))),
        ]),
      ])),
    );
  }

  Widget _estadoChip(bool aprobado) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: (aprobado ? Colors.green : Colors.orange).withOpacity(0.14),
        borderRadius: BorderRadius.circular(20)),
      child: Text(aprobado ? 'Aprobado' : 'Pendiente',
        style: TextStyle(color: aprobado ? Colors.green[800] : Colors.orange[800],
            fontWeight: FontWeight.bold, fontSize: 12)),
    );
  }

  Future<void> _rechazar(Map<String, dynamic> d) async {
    final motivoC = TextEditingController();
    final campos = <String, bool>{
      'foto_perfil': false, 'licencia_frente': false, 'licencia_atras': false,
      'foto_carro': false, 'foto_matricula': false,
      'nombre': false, 'marca': false, 'modelo': false, 'chapa': false, 'color': false,
    };
    final labels = <String, String>{
      'foto_perfil': '📷 Foto de perfil', 'licencia_frente': '🪪 Licencia (frente)',
      'licencia_atras': '🪪 Licencia (atrás)', 'foto_carro': '🚗 Foto del vehículo',
      'foto_matricula': '🔖 Foto de la matrícula', 'nombre': '👤 Nombre',
      'marca': '🏷️ Marca', 'modelo': '🏷️ Modelo', 'chapa': '🔖 Matrícula', 'color': '🎨 Color',
    };
    final seleccion = await showDialog<List<String>?>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: Text('Rechazar a ${d['nombre']}'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Selecciona qué debe corregir:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          ...campos.entries.map((e) => CheckboxListTile(
            value: e.value,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(labels[e.key]!, style: const TextStyle(fontSize: 14)),
            onChanged: (v) => setSt(() => campos[e.key] = v ?? false),
          )),
          const SizedBox(height: 8),
          const Text('Motivo adicional (opcional):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          TextField(controller: motivoC, maxLines: 2,
            decoration: const InputDecoration(hintText: 'Ej.: La foto no se lee bien', border: OutlineInputBorder())),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () {
              final sel = campos.entries.where((e) => e.value).map((e) => e.key).toList();
              Navigator.pop(ctx, sel);
            },
            child: const Text('Rechazar')),
        ],
      )));
    if (seleccion == null) return; // cancelado
    final sel = seleccion.where((c) => campos[c] == true).toList();
    if (sel.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Selecciona al menos un campo'))); return; }
    final motivo = motivoC.text.trim();
    // 1 campo → reenvío parcial; varios → se listan en el motivo
    final campo = sel.length == 1 ? sel[0] : null;
    final motivoFinal = sel.length > 1
      ? 'Corrige: ${sel.map((c) => labels[c]).join(', ')}. $motivo'
      : motivo;
    _accion(ApiAdmin.rechazar(d['id'].toString(), motivo: motivoFinal, campo: campo));
  }

  Future<void> _eliminar(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Eliminar chofer'),
      content: Text('¿Eliminar definitivamente a ${d['nombre']}? Se borra su perfil de la base de datos.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(context, true), child: const Text('Sí, eliminar')),
      ]));
    if (ok == true) _accion(ApiAdmin.eliminar(d['id'].toString()));
  }
}

// ---------------- DETALLE DEL CHOFER ----------------
class DetalleChofer extends StatelessWidget {
  final Map<String, dynamic> d;
  const DetalleChofer({super.key, required this.d});
  @override
  Widget build(BuildContext context) {
    final rating = ((d['rating_n'] ?? 0) as num) > 0
        ? (((d['rating_sum'] as num) / (d['rating_n'] as num))).toStringAsFixed(1)
        : '—';
    Widget fila(String k, String? v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 130, child: Text(k, style: const TextStyle(color: Colors.grey))),
        Expanded(child: Text((v == null || v.isEmpty) ? '—' : v, style: const TextStyle(fontWeight: FontWeight.bold))),
      ]));
    Widget foto(String t, String? u) {
      final url = urlFoto(u);
      return Column(children: [
        Container(height: 170, width: double.infinity,
          decoration: BoxDecoration(color: Colors.black12, borderRadius: BorderRadius.circular(12)),
          child: url.isEmpty
              ? const Center(child: Icon(Icons.image_not_supported, color: Colors.grey))
              : ClipRRect(borderRadius: BorderRadius.circular(12),
                  child: Image.network(url, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image, color: Colors.grey)))),
        ),
        const SizedBox(height: 4),
        Text(t, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: Text('${d['nombre'] ?? 'Chofer'}'), backgroundColor: navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        fila('Nombre', '${d['nombre'] ?? ''}'),
        fila('Teléfono', '${d['telefono'] ?? ''}'),
        fila('Tipo de vehículo', '${d['categoria'] ?? ''}'),
        fila('Marca', '${d['marca'] ?? ''}'),
        fila('Modelo', '${d['modelo'] ?? ''}'),
        fila('Color', '${d['color'] ?? ''}'),
        fila('Matrícula', '${d['chapa'] ?? ''}'),
        fila('Calificación', rating),
        fila('Estado', (d['aprobado'] == 1) ? 'Aprobado' : 'Pendiente'),
        const Divider(height: 30),
        const Text('Documentos', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: foto('Foto de perfil', d['foto']?.toString())),
          const SizedBox(width: 10),
          Expanded(child: foto('Foto del vehículo', d['foto_carro']?.toString())),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: foto('Licencia — Frente', d['licencia_frente']?.toString())),
          const SizedBox(width: 10),
          Expanded(child: foto('Licencia — Atrás', d['licencia_atras']?.toString())),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: foto('Foto de la matrícula', d['foto_matricula']?.toString())),
          const SizedBox(width: 10),
          const Expanded(child: SizedBox()),
        ]),
        const SizedBox(height: 20),
      ]),
    );
  }
}

// ---------------- GARAJE (vehículos pendientes) ----------------
class TabVehiculos extends StatefulWidget {
  const TabVehiculos({super.key});
  @override
  State<TabVehiculos> createState() => _TabVehiculosState();
}

class _TabVehiculosState extends State<TabVehiculos> {
  List<Map<String, dynamic>>? lista;
  String? error;
  Timer? timer;
  final buscador = TextEditingController();
  String _q = '';

  static const _cats = {'moto': '🏍️ Moto', 'triciclo': '🚲 Triciclo', 'auto': '🚗 Carro', 'confort': '🚙 Confort'};

  @override
  void initState() {
    super.initState();
    _cargar();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _cargar());
  }

  @override
  void dispose() { timer?.cancel(); buscador.dispose(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final d = await ApiAdmin.vehiculosPend();
      if (mounted) setState(() { lista = d; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _accion(Future<void> f) async { await f; _cargar(); }

  Future<void> _rechazar(int id) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Rechazar vehículo'),
      content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Motivo (opcional)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true), child: const Text('Rechazar')),
      ]));
    if (ok == true) await _accion(ApiAdmin.rechazarVehiculo(id, motivo: c.text.trim()));
  }

  Widget _foto(String etiqueta, String? u) {
    final url = urlFoto(u);
    return Expanded(child: Column(children: [
      Text(etiqueta, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      const SizedBox(height: 4),
      Container(height: 96,
        decoration: BoxDecoration(border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(8)),
        child: url.isNotEmpty
            ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(url, fit: BoxFit.cover, width: double.infinity))
            : const Icon(Icons.image_not_supported)),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    if (lista == null && error == null) return const Center(child: CircularProgressIndicator());
    if (error != null) return _ErrorVista(msg: error!, onReintentar: _cargar);
    final q = _q.trim().toLowerCase();
    final lista2 = q.isEmpty
        ? (lista ?? [])
        : (lista ?? []).where((v) =>
            '${v['driverNombre'] ?? ''}'.toLowerCase().contains(q) ||
            '${v['driverTelefono'] ?? ''}'.toLowerCase().contains(q) ||
            '${v['chapa'] ?? ''}'.toLowerCase().contains(q)).toList();
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child: TextField(
        controller: buscador,
        onChanged: (v) => setState(() => _q = v),
        decoration: InputDecoration(
          hintText: 'Buscar por chofer o matrícula',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _q.isEmpty ? null : IconButton(icon: const Icon(Icons.close),
              onPressed: () { buscador.clear(); setState(() => _q = ''); }),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          isDense: true),
      )),
      const SizedBox(height: 6),
      Expanded(child: lista!.isEmpty
          ? const Center(child: Text('No hay vehículos pendientes de aprobación.'))
          : lista2.isEmpty
              ? const Center(child: Text('Sin resultados.'))
              : RefreshIndicator(onRefresh: _cargar, child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                  itemCount: lista2.length,
                  itemBuilder: (_, i) {
        final v = lista2[i];
        final cat = _cats[(v['categoria'] ?? '').toString()] ?? (v['categoria'] ?? '').toString();
        return Card(margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${v['driverNombre'] ?? ''}  •  ${v['driverTelefono'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.bold, color: navy)),
            const SizedBox(height: 4),
            Text('$cat  ·  ${v['marca'] ?? ''} ${v['modelo'] ?? ''}  ·  ${v['color'] ?? ''}  ·  ${v['chapa'] ?? ''}',
                style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 10),
            Row(children: [
              _foto('Vehículo', v['foto']?.toString()),
              const SizedBox(width: 8),
              _foto('Matrícula', v['foto_matricula']?.toString()),
              if ((v['foto_chofer'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(width: 8),
                _foto('Chofer', v['foto_chofer']?.toString()),
              ],
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                onPressed: () => _accion(ApiAdmin.aprobarVehiculo((v['id'] as num).toInt())),
                icon: const Icon(Icons.check), label: const Text('Aprobar'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                onPressed: () => _rechazar((v['id'] as num).toInt()),
                icon: const Icon(Icons.close), label: const Text('Rechazar'))),
            ]),
          ])),
        );
      }))),
    ]);
  }
}

// ---------------- TARIFAS ----------------
class TabTarifas extends StatefulWidget {
  const TabTarifas({super.key});
  @override
  State<TabTarifas> createState() => _TabTarifasState();
}

class _TabTarifasState extends State<TabTarifas> {
  List<Map<String, dynamic>>? tipos;
  final Map<int, TextEditingController> baseC = {};
  final Map<int, TextEditingController> kmC = {};
  final Map<int, bool> activoC = {};
  String? error;
  bool guardando = false;

  // Tarifas fijas
  List<Map<String, dynamic>> fijas = [];
  final tfNombre = TextEditingController();
  final tfO = TextEditingController();
  final tfD = TextEditingController();
  final tfPrecio = TextEditingController();
  String tfTipo = 'aeropuerto';
  String tfVeh = 'auto';

  @override
  void initState() { super.initState(); _cargar(); _cargarFijas(); }

  Future<void> _cargarFijas() async {
    try {
      final f = await ApiAdmin.tarifasFijas();
      if (mounted) setState(() => fijas = f);
    } catch (_) {}
  }

  Future<void> _guardarFija() async {
    if (tfNombre.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Escribe un nombre')));
      return;
    }
    try {
      await ApiAdmin.guardarTarifaFija({
        'nombre': tfNombre.text.trim(),
        'tipo': tfTipo,
        'oTexto': tfO.text.trim(),
        'dTexto': tfD.text.trim(),
        'vehiculo': tfVeh,
        'precioUsd': double.tryParse(tfPrecio.text) ?? 0,
        'activa': true,
      });
      tfNombre.clear(); tfO.clear(); tfD.clear(); tfPrecio.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tarifa fija guardada')));
      _cargarFijas();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _eliminarFija(int id) async {
    await ApiAdmin.eliminarTarifaFija(id);
    _cargarFijas();
  }

  Future<void> _cargar() async {
    try {
      final t = await ApiAdmin.tarifas();
      final lista = ((t['tipos'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
      baseC.clear(); kmC.clear(); activoC.clear();
      for (var i = 0; i < lista.length; i++) {
        baseC[i] = TextEditingController(text: '${lista[i]['base'] ?? 0}');
        kmC[i] = TextEditingController(text: '${lista[i]['km'] ?? 0}');
        activoC[i] = lista[i]['activo'] != false;
      }
      if (mounted) setState(() { tipos = lista; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _guardar() async {
    if (tipos == null) return;
    setState(() => guardando = true);
    final nuevos = <Map<String, dynamic>>[];
    for (var i = 0; i < tipos!.length; i++) {
      nuevos.add({
        'id': tipos![i]['id'],
        'nombre': tipos![i]['nombre'],
        'base': int.tryParse(baseC[i]!.text) ?? 0,
        'km': int.tryParse(kmC[i]!.text) ?? 0,
        'activo': activoC[i],
      });
    }
    try {
      await ApiAdmin.guardarTarifas(nuevos);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tarifas guardadas')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
    setState(() => guardando = false);
  }

  @override
  Widget build(BuildContext context) {
    if (tipos == null && error == null) return const Center(child: CircularProgressIndicator());
    if (error != null) return _ErrorVista(msg: error!, onReintentar: _cargar);
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Tarifas por tipo de vehículo',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: navy)),
          const SizedBox(height: 4),
          const Text('Precio = base + (km × precio por km)', style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 16),
          ...List.generate(tipos!.length, (i) {
            final t = tipos![i];
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('${t['nombre']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
                  const Spacer(),
                  Switch(value: activoC[i] ?? true, activeColor: gold,
                    onChanged: (v) => setState(() => activoC[i] = v)),
                ]),
                Row(children: [
                  Expanded(child: TextField(
                    controller: baseC[i],
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Base (CUP)', border: OutlineInputBorder()),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(
                    controller: kmC[i],
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Precio/km (CUP)', border: OutlineInputBorder()),
                  )),
                ]),
              ])),
            );
          }),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: navy, padding: const EdgeInsets.all(16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: guardando ? null : _guardar,
            icon: guardando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
            label: const Text('GUARDAR TARIFAS', style: TextStyle(fontWeight: FontWeight.bold)),
          )),
          const Divider(height: 40),
          // ---------- TARIFAS FIJAS ----------
          const Text('Tarifas fijas (aeropuerto, interprovincial)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: navy)),
          const SizedBox(height: 4),
          const Text('Precio FIJO en USD (no por km). El cliente las ve y pide el viaje con ese precio.',
              style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 14),
          TextField(controller: tfNombre, decoration: const InputDecoration(
              labelText: 'Nombre (ej: Aeropuerto — llevar)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: DropdownButtonFormField<String>(
              value: tfTipo,
              decoration: const InputDecoration(labelText: 'Tipo', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'aeropuerto', child: Text('Aeropuerto')),
                DropdownMenuItem(value: 'interprovincial', child: Text('Interprovincial')),
                DropdownMenuItem(value: 'otro', child: Text('Otro')),
              ],
              onChanged: (v) => setState(() => tfTipo = v ?? 'aeropuerto'))),
            const SizedBox(width: 10),
            Expanded(child: DropdownButtonFormField<String>(
              value: tfVeh,
              decoration: const InputDecoration(labelText: 'Vehículo', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('Auto básico')),
                DropdownMenuItem(value: 'confort', child: Text('Confort')),
                DropdownMenuItem(value: 'moto', child: Text('Moto')),
                DropdownMenuItem(value: 'triciclo', child: Text('Triciclo')),
              ],
              onChanged: (v) => setState(() => tfVeh = v ?? 'auto'))),
          ]),
          const SizedBox(height: 10),
          TextField(controller: tfO, decoration: const InputDecoration(
              labelText: 'Origen (texto, ej: La Habana)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: tfD, decoration: const InputDecoration(
              labelText: 'Destino (texto, ej: Aeropuerto José Martí)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: tfPrecio, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Precio en USD (ej: 35)', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: navy, foregroundColor: Colors.white, padding: const EdgeInsets.all(14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: _guardarFija,
            icon: const Icon(Icons.add),
            label: const Text('AÑADIR TARIFA FIJA', style: TextStyle(fontWeight: FontWeight.bold)),
          )),
          const SizedBox(height: 18),
          ...fijas.map((t) => Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ListTile(
              leading: CircleAvatar(backgroundColor: gold, child: Text('\$${((t['precioUsd'] as num?)?.toInt() ?? 0)}',
                  style: const TextStyle(color: navy, fontWeight: FontWeight.bold, fontSize: 13))),
              title: Text('${t['nombre']}', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('${t['oTexto'] ?? ''} → ${t['dTexto'] ?? ''}\n${t['tipo']} · ${t['vehiculo']}'),
              isThreeLine: true,
              trailing: IconButton(icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: () => _eliminarFija((t['id'] as num).toInt())),
            ),
          )),
          if (fijas.isEmpty)
            const Text('No hay tarifas fijas todavía.', style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 30),
        ],
      ),
    );
  }
}

// ---------------- VIAJES ----------------
class TabViajes extends StatefulWidget {
  const TabViajes({super.key});
  @override
  State<TabViajes> createState() => _TabViajesState();
}

class _TabViajesState extends State<TabViajes> {
  List<Map<String, dynamic>>? lista;
  String? error;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    try {
      final v = await ApiAdmin.viajes();
      if (mounted) setState(() { lista = v; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Color _color(String e) {
    switch (e) {
      case 'terminado': return Colors.green;
      case 'cancelado': return Colors.red;
      case 'confirmado': return navy;
      case 'buscando':
      case 'ofrecido': return Colors.orange;
      default: return Colors.grey;
    }
  }

  String _fecha(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final p = (int n) => n.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)} ${p(d.hour)}:${p(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    if (lista == null && error == null) return const Center(child: CircularProgressIndicator());
    if (error != null) return _ErrorVista(msg: error!, onReintentar: _cargar);
    if (lista!.isEmpty) return const Center(child: Text('Aún no hay viajes.'));
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: lista!.length,
        itemBuilder: (_, i) {
          final v = lista![i];
          final est = '${v['status']}';
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ListTile(
              leading: CircleAvatar(backgroundColor: navy, child: const Icon(Icons.local_taxi, color: gold, size: 20)),
              title: Text('${v['clienteNombre'] ?? v['clientId']}',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                '${(v['km'] as num?)?.toStringAsFixed(1) ?? '-'} km • ${(v['precio'] as num?)?.toStringAsFixed(0) ?? '-'} CUP'
                '\n${v['vehiculo'] ?? 'auto'} • ${v['pago'] ?? 'efectivo'}'
                '\n${_fecha((v['creado'] as num?)?.toInt() ?? 0)}',
              ),
              isThreeLine: true,
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: _color(est).withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                child: Text(est, style: TextStyle(color: _color(est), fontWeight: FontWeight.bold, fontSize: 12)),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ErrorVista extends StatelessWidget {
  final String msg;
  final VoidCallback onReintentar;
  const _ErrorVista({required this.msg, required this.onReintentar});
  @override
  Widget build(BuildContext context) {
    return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.wifi_off, size: 48, color: Colors.grey),
      const SizedBox(height: 10),
      Text('No se pudo cargar.\n$msg', textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
      const SizedBox(height: 12),
      ElevatedButton(onPressed: onReintentar, child: const Text('Reintentar')),
    ])));
  }
}

// ---------------- COMISIONES / BILLETERA ----------------
class TabComisiones extends StatefulWidget {
  const TabComisiones({super.key});
  @override
  State<TabComisiones> createState() => _TabComisionesState();
}

class _TabComisionesState extends State<TabComisiones> {
  Map<String, dynamic>? cfg;
  List<Map<String, dynamic>>? recargas;
  List<Map<String, dynamic>>? smsPend;
  List<Map<String, dynamic>>? clientesPend;
  List<Map<String, dynamic>>? saldos;
  String? error;
  bool guardando = false;
  bool primeraCarga = true;
  bool saldoInicial = false;
  Timer? timer;
  final porcC = TextEditingController(), minC = TextEditingController(),
      recC = TextEditingController(), tarjetaC = TextEditingController(),
      telC = TextEditingController(), notaC = TextEditingController(),
      montoInicialC = TextEditingController(),
      whatsappC = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cargar();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _cargar());
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  Future<void> _cargar() async {
    try {
      final c = await ApiAdmin.comision();
      final r = await ApiAdmin.recargas();
      final sm = await ApiAdmin.recargasSmsPend();
      final cli = await ApiAdmin.recargasCliente();
      final s = await ApiAdmin.saldos();
      final w = primeraCarga ? await ApiAdmin.whatsapp() : '';
      if (!mounted) return;
      setState(() {
        cfg = c; recargas = r; smsPend = sm; clientesPend = cli; saldos = s; error = null;
        if (primeraCarga) {
          primeraCarga = false;
          porcC.text = '${c['comision_porc']}';
          minC.text = '${c['saldo_minimo']}';
          recC.text = '${c['recarga_minima']}';
          tarjetaC.text = '${c['pago_tarjeta'] ?? ''}';
          telC.text = '${c['pago_telefono'] ?? ''}';
          notaC.text = '${c['datos_pago'] ?? ''}';
          saldoInicial = c['saldo_inicial_activo'] == true;
          montoInicialC.text = '${c['saldo_inicial_monto'] ?? 1000}';
          whatsappC.text = w;
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _acreditarSms(Map<String, dynamic> r) async {
    final telC = TextEditingController(text: '${r['telefono'] ?? ''}');
    final montoC = TextEditingController(text: '${(r['monto'] as num?)?.toStringAsFixed(0) ?? 0}');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Acreditar recarga SMS'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: telC, keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Teléfono (cliente o chofer)', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: montoC, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Monto (CUP)', border: OutlineInputBorder())),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Acreditar')),
      ],
    ));
    if (ok != true) return;
    final err = await ApiAdmin.aprobarRecargaSms(
        id: (r['id'] as num).toInt(),
        telefono: telC.text.replaceAll(RegExp(r'\D'), ''),
        monto: num.tryParse(montoC.text.trim()) ?? 0);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? 'Saldo acreditado')));
    if (err == null) _cargar();
  }

  Future<void> _acreditarRecargaCliente(Map<String, dynamic> r) async {
    final montoC = TextEditingController(text: '${(r['monto'] as num?)?.toStringAsFixed(0) ?? 0}');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Acreditar recarga de cliente'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Cliente: ${r['clienteNombre'] ?? r['userId']}', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        TextField(controller: montoC, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Monto (CUP)', border: OutlineInputBorder())),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Acreditar')),
      ],
    ));
    if (ok != true) return;
    final err = await ApiAdmin.aprobarRecargaCliente(
        id: (r['id'] as num).toInt(), monto: num.tryParse(montoC.text.trim()) ?? 0);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? 'Saldo acreditado')));
    if (err == null) _cargar();
  }

  Future<void> _guardar() async {
    setState(() => guardando = true);
    try {
      await ApiAdmin.guardarComision({
        'comision_porc': int.tryParse(porcC.text) ?? 15,
        'saldo_minimo': int.tryParse(minC.text) ?? 500,
        'recarga_minima': int.tryParse(recC.text) ?? 1500,
        'pago_tarjeta': tarjetaC.text.trim(),
        'pago_telefono': telC.text.trim(),
        'datos_pago': notaC.text.trim(),
        'saldo_inicial_activo': saldoInicial,
        'saldo_inicial_monto': int.tryParse(montoInicialC.text) ?? 1000,
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Configuración guardada')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
    setState(() => guardando = false);
  }

  Widget _campo(String label, TextEditingController c, {TextInputType? tipo}) {
    return Padding(padding: const EdgeInsets.only(bottom: 10),
      child: TextField(controller: c, keyboardType: tipo,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));
  }

  @override
  Widget build(BuildContext context) {
    if (cfg == null && error == null) return const Center(child: CircularProgressIndicator());
    if (error != null) return _ErrorVista(msg: error!, onReintentar: _cargar);
    final pend = recargas!.where((x) => x['estado'] == 'pendiente').toList();
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Comisión y billetera', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: navy)),
        const SizedBox(height: 12),
        _campo('Comisión (%)', porcC, tipo: TextInputType.number),
        _campo('Saldo mínimo para trabajar (CUP)', minC, tipo: TextInputType.number),
        _campo('Recarga mínima (CUP)', recC, tipo: TextInputType.number),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Column(children: [
            SwitchListTile(
              value: saldoInicial,
              activeColor: navy,
              title: const Text('Saldo de bienvenida al aprobar',
                  style: TextStyle(fontWeight: FontWeight.bold, color: navy)),
              subtitle: const Text('Cada chofer nuevo aprobado recibe este saldo'),
              onChanged: (v) => setState(() => saldoInicial = v),
            ),
            if (saldoInicial)
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: TextField(controller: montoInicialC, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Monto de bienvenida (CUP)', border: OutlineInputBorder()))),
          ]),
        ),
        const SizedBox(height: 4),
        _campo('Enlace del grupo de WhatsApp de choferes', whatsappC),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF25D366),
              side: const BorderSide(color: Color(0xFF25D366)), padding: const EdgeInsets.all(12)),
          onPressed: () async {
            await ApiAdmin.guardarWhatsapp(whatsappC.text.trim());
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Enlace de WhatsApp guardado')));
          },
          icon: const Icon(Icons.chat), label: const Text('GUARDAR ENLACE DE WHATSAPP'))),
        const SizedBox(height: 10),
        _campo('Número de tarjeta (para transferir)', tarjetaC),
        _campo('Número de teléfono (a transferir)', telC),
        _campo('Nota adicional (opcional)', notaC),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: navy, padding: const EdgeInsets.all(14)),
          onPressed: guardando ? null : _guardar,
          icon: guardando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
          label: const Text('GUARDAR', style: TextStyle(fontWeight: FontWeight.bold)))),
        const Divider(height: 36),
        const Text('Recargas por aprobar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
        const SizedBox(height: 8),
        if (pend.isEmpty)
          const Text('No hay recargas pendientes.', style: TextStyle(color: Colors.grey))
        else
          ...pend.map((r) {
            final compRaw = r['comprobante']?.toString() ?? '';
            final esFoto = compRaw.startsWith('/fotos/') || compRaw.startsWith('http');
            final comp = esFoto ? urlFoto(compRaw) : '';
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['driverNombre'] ?? r['driverId']}', style: const TextStyle(fontWeight: FontWeight.bold, color: navy)),
                Text('${(r['monto'] as num?)?.toStringAsFixed(0)} CUP · ${r['driverTelefono'] ?? ''}', style: const TextStyle(color: Colors.grey)),
                const SizedBox(height: 8),
                if (esFoto && comp.isNotEmpty)
                  ClipRRect(borderRadius: BorderRadius.circular(10),
                    child: Image.network(comp, height: 160, width: double.infinity, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox(height: 40)))
                else if (compRaw.isNotEmpty)
                  Container(width: double.infinity, padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(10)),
                    child: Text(compRaw, style: const TextStyle(fontSize: 12.5))),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                    onPressed: () async { await ApiAdmin.aprobarRecarga((r['id'] as num).toInt()); _cargar(); },
                    icon: const Icon(Icons.check, size: 18), label: const Text('Aprobar'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                    onPressed: () async { await ApiAdmin.rechazarRecarga((r['id'] as num).toInt()); _cargar(); },
                    icon: const Icon(Icons.close, size: 18), label: const Text('Rechazar'))),
                ]),
              ])),
            );
          }),
        const Divider(height: 36),
        const Text('Avisos de transferencia sin casar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
        const SizedBox(height: 4),
        const Text('Avisos recibidos que aún no tienen una solicitud que coincida.',
            style: TextStyle(color: Colors.grey, fontSize: 12)),
        const SizedBox(height: 8),
        if ((smsPend ?? []).isEmpty)
          const Text('No hay recargas SMS por revisar.', style: TextStyle(color: Colors.grey))
        else
          ...smsPend!.map((r) {
            final id = (r['id'] as num).toInt();
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.sms, size: 18, color: navy),
                  const SizedBox(width: 6),
                  Text('${r['telefono'] ?? '¿?'} · ${(r['monto'] as num?)?.toStringAsFixed(0) ?? 0} CUP',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: navy)),
                ]),
                const SizedBox(height: 4),
                Text('${r['motivo'] ?? ''}', style: const TextStyle(color: Colors.orange, fontSize: 12, fontWeight: FontWeight.w600)),
                if ((r['texto'] ?? '').toString().isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 6),
                    child: Text('${r['texto']}', style: const TextStyle(color: Colors.black54, fontSize: 12))),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                    onPressed: () => _acreditarSms(r),
                    icon: const Icon(Icons.check, size: 18), label: const Text('Acreditar'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                    onPressed: () async { await ApiAdmin.rechazarRecargaSms(id); _cargar(); },
                    icon: const Icon(Icons.close, size: 18), label: const Text('Rechazar'))),
                ]),
              ])),
            );
          }),
        const Divider(height: 36),
        const Text('Recargas de clientes por revisar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
        const SizedBox(height: 4),
        const Text('Clientes que pegaron su comprobante. Revisa y acredita el monto.',
            style: TextStyle(color: Colors.grey, fontSize: 12)),
        const SizedBox(height: 8),
        if ((clientesPend ?? []).where((x) => x['estado'] == 'pendiente').isEmpty)
          const Text('No hay recargas de clientes por revisar.', style: TextStyle(color: Colors.grey))
        else
          ...clientesPend!.where((x) => x['estado'] == 'pendiente').map((r) {
            final id = (r['id'] as num).toInt();
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['clienteNombre'] ?? r['userId']}', style: const TextStyle(fontWeight: FontWeight.bold, color: navy)),
                Text('${(r['monto'] as num?)?.toStringAsFixed(0) ?? 0} CUP · ${r['telefono'] ?? ''}', style: const TextStyle(color: Colors.grey)),
                if ((r['comprobante'] ?? '').toString().isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 6),
                    child: Container(width: double.infinity, padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(10)),
                      child: Text('${r['comprobante']}', style: const TextStyle(fontSize: 12.5)))),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                    onPressed: () => _acreditarRecargaCliente(r),
                    icon: const Icon(Icons.check, size: 18), label: const Text('Acreditar'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                    onPressed: () async { await ApiAdmin.rechazarRecargaCliente(id); _cargar(); },
                    icon: const Icon(Icons.close, size: 18), label: const Text('Rechazar'))),
                ]),
              ])),
            );
          }),
        const Divider(height: 36),
        const Text('Saldos de choferes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
        const SizedBox(height: 8),
        ...saldos!.map((x) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ListTile(
            leading: CircleAvatar(backgroundColor: navy, child: const Icon(Icons.person, color: gold, size: 20)),
            title: Text('${x['nombre'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${x['categoria'] ?? '—'} · ${x['telefono'] ?? ''}'),
            trailing: Text('${(x['saldo'] as num?)?.toStringAsFixed(0)} CUP',
                style: const TextStyle(fontWeight: FontWeight.bold, color: navy, fontSize: 15)),
          ),
        )),
        const SizedBox(height: 20),
      ]),
    );
  }
}

// ---------------- OPERADORES DE SOPORTE ----------------
class TabOperadores extends StatefulWidget {
  const TabOperadores({super.key});
  @override
  State<TabOperadores> createState() => _TabOperadoresState();
}

class _TabOperadoresState extends State<TabOperadores> {
  List<Map<String, dynamic>> ops = [];
  bool cargando = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    if (mounted) setState(() { cargando = true; error = null; });
    try {
      final r = await ApiAdmin.operadores();
      if (mounted) setState(() { ops = r; cargando = false; });
    } catch (e) {
      if (mounted) setState(() { error = '$e'; cargando = false; });
    }
  }

  Future<void> _crear() async {
    final nombre = TextEditingController();
    final usuario = TextEditingController();
    final clave = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Nuevo operador'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nombre, decoration: const InputDecoration(labelText: 'Nombre (el que verá el chofer)')),
            TextField(controller: usuario, decoration: const InputDecoration(labelText: 'Usuario (para entrar)')),
            TextField(controller: clave, obscureText: true, decoration: const InputDecoration(labelText: 'Contraseña (mínimo 6)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: navy, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(context, true), child: const Text('Crear')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiAdmin.crearOperador(
          nombre: nombre.text.trim(), usuario: usuario.text.trim(), clave: clave.text);
      await _cargar();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Operador creado')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _cambiarClave(Map<String, dynamic> o) async {
    final clave = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Cambiar contraseña de ${o['nombre']}'),
        content: TextField(controller: clave, obscureText: true, decoration: const InputDecoration(labelText: 'Nueva contraseña (mínimo 6)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: navy, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(context, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiAdmin.claveOperador(o['id'].toString(), clave.text);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Contraseña cambiada')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _eliminar(Map<String, dynamic> o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Eliminar operador'),
        content: Text('¿Eliminar a ${o['nombre']}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(context, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiAdmin.eliminarOperador(o['id'].toString());
      await _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (cargando) return const Center(child: CircularProgressIndicator());
    if (error != null) return Center(child: Text('Error: $error'));
    return Stack(children: [
      RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(children: [
          if (ops.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No hay operadores. Crea el primero con el botón de abajo.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
            ),
          for (final o in ops)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: navy,
                  child: Text(
                    (o['nombre'] ?? '?').toString().substring(0, 1).toUpperCase(),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                title: Text('${o['nombre']}'),
                subtitle: Text('Usuario: ${o['usuario']} · ${(o['activo'] ?? 1) == 1 ? "Activo" : "Desactivado"}'),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'clave') _cambiarClave(o);
                    if (v == 'eliminar') _eliminar(o);
                    if (v == 'estado') {
                      ApiAdmin.estadoOperador(o['id'].toString(), (o['activo'] ?? 1) != 1).then((_) => _cargar());
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'estado', child: Text((o['activo'] ?? 1) == 1 ? 'Desactivar' : 'Activar')),
                    const PopupMenuItem(value: 'clave', child: Text('Cambiar contraseña')),
                    const PopupMenuItem(value: 'eliminar', child: Text('Eliminar')),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 90),
        ]),
      ),
      Positioned(
        right: 16,
        bottom: 16,
        child: FloatingActionButton.extended(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          onPressed: _crear,
          icon: const Icon(Icons.person_add),
          label: const Text('Nuevo operador'),
        ),
      ),
    ]);
  }
}

// ==================== NOTIFICACIONES (admin) ====================
class TabNotificaciones extends StatefulWidget {
  const TabNotificaciones({super.key});
  @override
  State<TabNotificaciones> createState() => _TabNotificacionesState();
}

class _TabNotificacionesState extends State<TabNotificaciones> {
  final tituloC = TextEditingController();
  final mensajeC = TextEditingController();
  List<Map<String, dynamic>>? lista;
  bool enviando = false;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    try {
      final r = await ApiAdmin.notificaciones();
      if (mounted) setState(() => lista = r);
    } catch (_) {
      if (mounted) setState(() => lista = []);
    }
  }

  void _msg(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _enviar() async {
    final titulo = tituloC.text.trim();
    final mensaje = mensajeC.text.trim();
    if (titulo.isEmpty && mensaje.isEmpty) { _msg('Escribe un título o un mensaje'); return; }
    setState(() => enviando = true);
    try {
      await ApiAdmin.enviarNotificacion(titulo: titulo, mensaje: mensaje);
      tituloC.clear(); mensajeC.clear();
      if (mounted) _msg('✅ Enviada a los choferes');
      _cargar();
    } catch (e) {
      if (mounted) _msg('Error: $e');
    }
    if (mounted) setState(() => enviando = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Enviar notificación', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: navy)),
      const SizedBox(height: 4),
      const Text('Les llega a todos los choferes (campanita 🔔).', style: TextStyle(color: Colors.grey, fontSize: 12.5)),
      const SizedBox(height: 12),
      TextField(controller: tituloC, decoration: const InputDecoration(labelText: 'Título', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: mensajeC, maxLines: 3, decoration: const InputDecoration(labelText: 'Mensaje', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: navy, padding: const EdgeInsets.all(14)),
        onPressed: enviando ? null : _enviar,
        icon: enviando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.campaign),
        label: const Text('ENVIAR A LOS CHOFERES', style: TextStyle(fontWeight: FontWeight.bold)))),
      const Divider(height: 36),
      const Text('Enviadas', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: navy)),
      const SizedBox(height: 8),
      if (lista == null)
        const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
      else if (lista!.isEmpty)
        const Text('No has enviado notificaciones.', style: TextStyle(color: Colors.grey))
      else
        ...lista!.map((n) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ListTile(
            leading: const Icon(Icons.notifications, color: navy),
            title: Text('${n['titulo'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${n['mensaje'] ?? ''}'),
            trailing: IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red),
                tooltip: 'Eliminar',
                onPressed: () async { await ApiAdmin.eliminarNotificacion((n['id'] as num).toInt()); _cargar(); }),
          ),
        )),
    ]);
  }
}
