import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'gps.dart';
import 'telefono.dart';
import 'servicio.dart';
import 'sistema.dart';
import 'actualizacion.dart';
import 'splash.dart';

// Identidad TaxiXpress
class CM {
  static const navy = Color(0xFF0A1E3C);
  static const gold = Color(0xFFFFC107);
}

void main() {
  runApp(const ChoferApp());
}

class ChoferApp extends StatelessWidget {
  const ChoferApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaxiXpress Chofer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.green),
      home: const PantallaCarga(child: VigilanteVersion(app: 'chofer', child: PuertaChofer())),
    );
  }
}

class PuertaChofer extends StatefulWidget {
  const PuertaChofer({super.key});
  @override
  State<PuertaChofer> createState() => _PuertaChoferState();
}

// Datos del registro de chofer (compartidos entre las secciones)
class RegistroChofer {
  String? fotoPerfil, licFrente, licAtras, fotoCarro, fotoMatricula;
  String? categoria; // moto | triciclo | auto | confort
  final nombre = TextEditingController();
  final tel = TextEditingController(text: '+53');
  final clave = TextEditingController();
  final clave2 = TextEditingController();
  final marca = TextEditingController();
  final modelo = TextEditingController();
  final color = TextEditingController();
  final chapa = TextEditingController();
}

Future<String?> elegirImagen() async {
  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, imageQuality: 82);
  return f?.path;
}

class CajaFoto extends StatelessWidget {
  final String etiqueta;
  final String? path;
  final IconData icono;
  final VoidCallback onTap;
  const CajaFoto({super.key, required this.etiqueta, required this.path, required this.icono, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final listo = path != null;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 130,
        decoration: BoxDecoration(
          color: listo ? null : const Color(0xFFF1F5F9),
          border: Border.all(color: listo ? Colors.green : Colors.grey.shade300, width: listo ? 2 : 1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: listo
          ? ClipRRect(borderRadius: BorderRadius.circular(13),
              child: Stack(children: [
                Image.file(File(path!), fit: BoxFit.cover, width: double.infinity, height: 130),
                Positioned(right: 6, top: 6, child: Container(padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle),
                  child: const Icon(Icons.check, color: Colors.white, size: 15))),
              ]))
          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icono, color: Colors.grey, size: 30),
              const SizedBox(height: 6),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(etiqueta, style: const TextStyle(fontSize: 12.5, color: Colors.grey), textAlign: TextAlign.center)),
            ]),
      ));
  }
}

class _PuertaChoferState extends State<PuertaChofer> {
  bool logueado = false, esRegistro = true, enviado = false;
  bool mostrarEstado = false;
  bool enviando = false, validando = true;
  bool verClave = false;
  final reg = RegistroChofer();
  final loginTelC = TextEditingController(text: '+53');
  final loginClaveC = TextEditingController();

  @override
  void initState() {
    super.initState();
    ApiChofer.cargarToken().then((_) async {
      if (ApiChofer.token != null) {
        try {
          final p = await ApiChofer.perfil();
          final d = p['driver'];
          if (d != null && (d['aprobado'] ?? 0) == 1) {
            ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
            setState(() { logueado = true; validando = false; });
          } else {
            setState(() { mostrarEstado = true; validando = false; });
          }
          return;
        } catch (_) {
          await ApiChofer.borrarSesion();
        }
      }
      setState(() => validando = false);
    });
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> enviarSolicitud() async {
    final faltanDatos = <String>[];
    if (reg.nombre.text.trim().isEmpty) faltanDatos.add('nombre');
    if (reg.tel.text.trim().length < 8) faltanDatos.add('teléfono');
    if (reg.clave.text.trim().length < 6) faltanDatos.add('contraseña (mínimo 6)');
    if (reg.clave2.text.trim().isEmpty) faltanDatos.add('confirmar contraseña');
    if (reg.categoria == null) faltanDatos.add('tipo de vehículo');
    if (reg.marca.text.trim().isEmpty) faltanDatos.add('marca');
    if (reg.modelo.text.trim().isEmpty) faltanDatos.add('modelo');
    if (reg.chapa.text.trim().isEmpty) faltanDatos.add('matrícula');
    if (faltanDatos.isNotEmpty) {
      _snack('Falta completar: ${faltanDatos.join(', ')}');
      return;
    }
    if (reg.clave.text != reg.clave2.text) {
      _snack('Las contraseñas no coinciden');
      return;
    }
    final faltanFotos = <String>[];
    if (reg.fotoPerfil == null) faltanFotos.add('foto de perfil');
    if (reg.licFrente == null) faltanFotos.add('licencia (frente)');
    if (reg.licAtras == null) faltanFotos.add('licencia (atrás)');
    if (reg.fotoCarro == null) faltanFotos.add('foto del vehículo');
    if (reg.fotoMatricula == null) faltanFotos.add('foto de la matrícula');
    if (faltanFotos.isNotEmpty) {
      _snack('Falta subir: ${faltanFotos.join(', ')}');
      return;
    }
    setState(() => enviando = true);
    try {
      final j = await ApiChofer.solicitud(
        nombre: reg.nombre.text.trim(), telefono: reg.tel.text.trim(),
        marca: reg.marca.text.trim(), modelo: reg.modelo.text.trim(), color: reg.color.text.trim(),
        chapa: reg.chapa.text.trim(), clave: reg.clave.text.trim(),
        categoria: reg.categoria ?? 'auto',
        fotoPerfil: reg.fotoPerfil, licFrente: reg.licFrente,
        licAtras: reg.licAtras, fotoCarro: reg.fotoCarro, fotoMatricula: reg.fotoMatricula);
      final t = (j['token'] ?? '').toString();
      if (t.isNotEmpty) {
        await ApiChofer.guardarToken(t);
        ServicioChofer.iniciar(t, ApiChofer.base);
      }
      setState(() { enviado = true; mostrarEstado = true; });
    } catch (e) {
      if (mounted) _snack('Error: $e');
    }
    setState(() => enviando = false);
  }

  Future<void> entrar() async {
    try {
      final j = await ApiChofer.login(loginTelC.text.trim(), loginClaveC.text);
      if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
      if (j['aprobado'] == true) {
        setState(() => logueado = true);
      } else {
        setState(() => mostrarEstado = true);
      }
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (validando) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (logueado) return const PantallaChofer();
    if (mostrarEstado) {
      return PantallaEstado(
        onAprobado: () => setState(() { logueado = true; mostrarEstado = false; }),
        onSalir: () async {
          await ServicioChofer.detener();
          await ApiChofer.borrarSesion();
          if (mounted) setState(() { mostrarEstado = false; enviado = false; esRegistro = false; });
        },
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('TaxiXpress Chofer'),
          backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: SingleChildScrollView(padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: ChoiceChip(label: const Text('Registro'),
              selected: esRegistro, onSelected: (_) => setState(() => esRegistro = true))),
            const SizedBox(width: 8),
            Expanded(child: ChoiceChip(label: const Text('Entrar'),
              selected: !esRegistro, onSelected: (_) => setState(() => esRegistro = false))),
          ]),
          const SizedBox(height: 16),
          if (!esRegistro) ...[
            const Text('Entra con tu teléfono y contraseña',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
            const SizedBox(height: 8),
            TextField(controller: loginTelC, decoration: const InputDecoration(labelText: 'Teléfono +53', border: OutlineInputBorder()),
                keyboardType: TextInputType.phone),
            const SizedBox(height: 10),
            TextField(controller: loginClaveC, obscureText: !verClave,
                decoration: InputDecoration(
                  labelText: 'Contraseña',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: verClave ? 'Ocultar' : 'Mostrar',
                    icon: Icon(verClave ? Icons.visibility_off : Icons.visibility, color: CM.navy),
                    onPressed: () => setState(() => verClave = !verClave),
                  ),
                ),
                onSubmitted: (_) => entrar()),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white,
                padding: const EdgeInsets.all(14)),
              onPressed: entrar, child: const Text('ENTRAR', style: TextStyle(fontSize: 17)))),
          ] else ...[
            const Text('Solicita tu cuenta de chofer',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
            const SizedBox(height: 4),
            const Text('Completa tus datos, sube tus documentos y los de tu vehículo.',
                style: TextStyle(color: Colors.grey, fontSize: 13)),
            const SizedBox(height: 14),

            // ---- Foto de perfil ----
            Center(child: InkWell(onTap: () async {
              final p = await elegirImagen();
              if (p != null) setState(() => reg.fotoPerfil = p);
            }, child: Column(children: [
              CircleAvatar(radius: 46,
                backgroundImage: reg.fotoPerfil != null ? FileImage(File(reg.fotoPerfil!)) : null,
                child: reg.fotoPerfil == null ? const Icon(Icons.person, size: 42, color: Colors.grey) : null),
              const SizedBox(height: 4),
              Text(reg.fotoPerfil == null ? 'Foto de perfil *' : 'Cambiar foto',
                style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
            ]))),
            const SizedBox(height: 16),

            TextField(controller: reg.nombre, decoration: const InputDecoration(labelText: 'Nombre completo *', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: reg.tel, decoration: const InputDecoration(labelText: 'Teléfono +53 *', border: OutlineInputBorder()),
                keyboardType: TextInputType.phone),
            const SizedBox(height: 10),
            TextField(controller: reg.clave, obscureText: !verClave,
                decoration: InputDecoration(
                  labelText: 'Contraseña (mínimo 6) *',
                  helperText: 'La usarás para entrar a tu cuenta',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: verClave ? 'Ocultar' : 'Mostrar',
                    icon: Icon(verClave ? Icons.visibility_off : Icons.visibility, color: CM.navy),
                    onPressed: () => setState(() => verClave = !verClave),
                  ),
                )),
            const SizedBox(height: 10),
            TextField(controller: reg.clave2, obscureText: !verClave,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Confirmar contraseña *',
                  border: const OutlineInputBorder(),
                  suffixIcon: reg.clave2.text.isEmpty
                      ? null
                      : Icon(
                          reg.clave.text == reg.clave2.text ? Icons.check_circle : Icons.cancel,
                          color: reg.clave.text == reg.clave2.text ? Colors.green : Colors.red),
                )),
            if (reg.clave2.text.isNotEmpty && reg.clave.text != reg.clave2.text)
              const Padding(padding: EdgeInsets.only(top: 4),
                child: Text('Las contraseñas no coinciden',
                    style: TextStyle(color: Colors.red, fontSize: 12.5))),
            const SizedBox(height: 16),

            // ---- Sección: Documentos ----
            _seccion(
              titulo: 'Documentos',
              subtitulo: 'Licencia de conducción (frente y atrás)',
              completo: reg.licFrente != null && reg.licAtras != null,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => DocumentosChofer(reg: reg, onCambio: () => setState(() {})))),
            ),
            const SizedBox(height: 10),
            // ---- Sección: Vehículo ----
            _seccion(
              titulo: 'Datos del vehículo',
              subtitulo: 'Tipo, marca, modelo, color, matrícula y fotos',
              completo: reg.categoria != null && reg.marca.text.trim().isNotEmpty &&
                        reg.modelo.text.trim().isNotEmpty &&
                        reg.chapa.text.trim().isNotEmpty && reg.fotoCarro != null &&
                        reg.fotoMatricula != null,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => VehiculoChofer(reg: reg, onCambio: () => setState(() {})))),
            ),
            const SizedBox(height: 18),

            SizedBox(width: double.infinity,
              child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy,
                    padding: const EdgeInsets.all(15)),
                  onPressed: enviando ? null : enviarSolicitud,
                  child: Text(enviando ? 'ENVIANDO...' : 'ENVIAR SOLICITUD',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)))),
          ],
        ])),
    );
  }

  Widget _seccion({required String titulo, required String subtitulo, required bool completo, required VoidCallback onTap}) {
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(14),
      child: Container(padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          border: Border.all(color: completo ? Colors.green : Colors.grey.shade300, width: completo ? 2 : 1),
          borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(completo ? Icons.check_circle : Icons.radio_button_unchecked,
              color: completo ? Colors.green : Colors.grey),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: CM.navy)),
            Text(subtitulo, style: const TextStyle(color: Colors.grey, fontSize: 12.5)),
          ])),
          const Icon(Icons.chevron_right, color: CM.navy),
        ])));
  }
}

// -------- Estado de la solicitud (pendiente / rechazado) --------
class PantallaEstado extends StatefulWidget {
  final VoidCallback onAprobado;
  final Future<void> Function() onSalir;
  const PantallaEstado({super.key, required this.onAprobado, required this.onSalir});
  @override
  State<PantallaEstado> createState() => _PantallaEstadoState();
}

class _PantallaEstadoState extends State<PantallaEstado> {
  Timer? timer;
  bool cargando = true;
  bool rechazado = false;
  String motivo = '';
  String nombre = '';

  @override
  void initState() {
    super.initState();
    _revisar();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _revisar());
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  Future<void> _revisar() async {
    try {
      final e = await ApiChofer.miEstado();
      if (!mounted) return;
      setState(() {
        cargando = false;
        rechazado = e['rechazado'] == true;
        motivo = (e['motivo'] ?? '').toString();
        nombre = (e['nombre'] ?? '').toString();
      });
      if (e['aprobado'] == true) {
        timer?.cancel();
        if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
        widget.onAprobado();
      }
    } catch (_) {
      if (mounted) setState(() => cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('TaxiXpress Chofer'),
          backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (cargando)
            const CircularProgressIndicator()
          else if (rechazado) ...[
            const Icon(Icons.cancel, color: Colors.red, size: 72),
            const SizedBox(height: 14),
            const Text('Solicitud rechazada',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.red)),
            const SizedBox(height: 10),
            if (motivo.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.red.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
                child: Text(motivo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15))),
            const SizedBox(height: 12),
            const Text('Corrige lo indicado y vuelve a enviar tu solicitud desde la pestaña Registro.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
          ] else ...[
            const SizedBox(width: 56, height: 56, child: CircularProgressIndicator()),
            const SizedBox(height: 20),
            Text(nombre.isEmpty ? '¡Solicitud enviada!' : '¡Solicitud enviada, $nombre!',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            const Text('Estamos revisando tus documentos. En cuanto el administrador te apruebe, te avisamos aquí y con una notificación.',
                textAlign: TextAlign.center),
            const SizedBox(height: 10),
            const Text('Puedes cerrar la app: te avisaremos igual.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, fontSize: 12.5)),
          ],
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: _revisar,
            icon: const Icon(Icons.refresh),
            label: const Text('Comprobar ahora')),
          TextButton(
            onPressed: () => widget.onSalir(),
            child: const Text('Cerrar sesión', style: TextStyle(color: Colors.red))),
        ]),
      )),
    );
  }
}

// ---- Sección Documentos (licencia frente y atrás) ----
class DocumentosChofer extends StatefulWidget {
  final RegistroChofer reg;
  final VoidCallback onCambio;
  const DocumentosChofer({super.key, required this.reg, required this.onCambio});
  @override
  State<DocumentosChofer> createState() => _DocumentosChoferState();
}

class _DocumentosChoferState extends State<DocumentosChofer> {
  @override
  Widget build(BuildContext context) {
    final r = widget.reg;
    return Scaffold(
      appBar: AppBar(title: const Text('Documentos'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Licencia de conducción', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 4),
        const Text('Sube una foto de la cara frontal y otra de la cara posterior de tu licencia.',
            style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 18),
        CajaFoto(etiqueta: 'Licencia — Frente', path: r.licFrente, icono: Icons.badge_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.licFrente = p); widget.onCambio(); }
          }),
        const SizedBox(height: 14),
        CajaFoto(etiqueta: 'Licencia — Atrás', path: r.licAtras, icono: Icons.badge_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.licAtras = p); widget.onCambio(); }
          }),
        const SizedBox(height: 22),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(14)),
          onPressed: () => Navigator.pop(context),
          child: const Text('LISTO', style: TextStyle(fontWeight: FontWeight.bold)))),
      ]),
    );
  }
}

// ---- Sección Vehículo (marca, modelo, color, matrícula y foto) ----
class VehiculoChofer extends StatefulWidget {
  final RegistroChofer reg;
  final VoidCallback onCambio;
  const VehiculoChofer({super.key, required this.reg, required this.onCambio});
  @override
  State<VehiculoChofer> createState() => _VehiculoChoferState();
}

class _VehiculoChoferState extends State<VehiculoChofer> {
  List<(String, String, String)> _tipos() => const [
    ('moto', 'assets/veh_moto.png', 'Moto'),
    ('triciclo', 'assets/veh_triciclo.png', 'Triciclo'),
    ('auto', 'assets/veh_auto.png', 'Auto'),
    ('confort', 'assets/veh_confort.png', 'Confort'),
  ];

  @override
  Widget build(BuildContext context) {
    final r = widget.reg;
    return Scaffold(
      appBar: AppBar(title: const Text('Datos del vehículo'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('¿Con qué vehículo vas a trabajar?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 4),
        const Text('Solo te llegarán solicitudes del tipo que elijas.', style: TextStyle(color: Colors.grey, fontSize: 12.5)),
        const SizedBox(height: 10),
        Row(children: _tipos().map((t) {
          final sel = r.categoria == t.$1;
          return Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: InkWell(
              onTap: () { setState(() => r.categoria = t.$1); widget.onCambio(); },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: sel ? CM.gold : const Color(0xFFF1F5F9),
                  border: Border.all(color: sel ? CM.gold : Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  Image.asset(t.$2, width: 44, height: 44, fit: BoxFit.contain),
                  const SizedBox(height: 2),
                  Text(t.$3, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: CM.navy)),
                ]),
              ),
            )));
        }).toList()),
        const SizedBox(height: 18),
        const Text('Información del vehículo', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: CM.navy)),
        const SizedBox(height: 14),
        TextField(controller: r.marca, decoration: const InputDecoration(labelText: 'Marca *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 10),
        TextField(controller: r.modelo, decoration: const InputDecoration(labelText: 'Modelo *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 10),
        TextField(controller: r.color, decoration: const InputDecoration(labelText: 'Color', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: r.chapa, decoration: const InputDecoration(labelText: 'Matrícula *', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 14),
        CajaFoto(etiqueta: 'Foto del vehículo', path: r.fotoCarro, icono: Icons.directions_car,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.fotoCarro = p); widget.onCambio(); }
          }),
        const SizedBox(height: 10),
        CajaFoto(etiqueta: 'Foto de la matrícula * (que se lea bien)', path: r.fotoMatricula, icono: Icons.confirmation_number_outlined,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) { setState(() => r.fotoMatricula = p); widget.onCambio(); }
          }),
        const SizedBox(height: 22),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(14)),
          onPressed: () => Navigator.pop(context),
          child: const Text('LISTO', style: TextStyle(fontWeight: FontWeight.bold)))),
      ]),
    );
  }
}

class Viaje {
  final int id;
  final String cliente;
  final String telefono;
  final LatLng origen;
  String origenTxt;
  final LatLng destino;
  String destinoTxt;
  final double km;
  final double precio;
  final double min;
  final String vehiculo;
  final String pago;
  Viaje({required this.id, required this.cliente, required this.telefono,
    required this.origen, required this.origenTxt, required this.destino,
    required this.destinoTxt, required this.km, required this.precio, required this.min,
    this.vehiculo = 'auto', this.pago = 'efectivo'});
}

class PantallaChofer extends StatefulWidget {
  const PantallaChofer({super.key});
  @override
  State<PantallaChofer> createState() => _PantallaChoferState();
}

class _PantallaChoferState extends State<PantallaChofer> {
  bool online = true; // el chofer siempre está disponible
  final mapCtrl = MapController();
  final mapCtrlViaje = MapController();
  CameraFit? _cameraViaje;
  LatLng miPos = const LatLng(23.1136, -82.3666);
  List<Viaje> solicitudes = [];
  Viaje? viajeActivo;
  String faseViaje = ''; // aceptado, llegado, encurso
  List<LatLng> ruta = [];
  List<Map<String, dynamic>> historial = [];
  double gananciasHoy = 0;
  bool cargando = false;
  bool sinConexion = false;
  bool ayudaActiva = false;
  double saldo = 0, saldoMin = 500;
  Timer? timerPos;
  Timer? timerChequeo;
  Timer? timerRuta;
  Timer? timerSolicitudes;

  Future<void> _cargarBilletera() async {
    try {
      final b = await ApiChofer.billetera();
      if (!mounted) return;
      setState(() {
        saldo = (b['saldo'] as num?)?.toDouble() ?? 0;
        saldoMin = (b['saldo_minimo'] as num?)?.toDouble() ?? 500;
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _cargar();
    _cargarBilletera();
    // Sin WebSockets: refrescamos la lista de solicitudes cada 6 seg
    timerSolicitudes = Timer.periodic(const Duration(seconds: 6), (_) {
      if (viajeActivo == null) { _cargar(); _cargarBilletera(); }
    });
    // Asegura el servicio de notificaciones activo
    ApiChofer.cargarToken().then((_) {
      if (ApiChofer.token != null) ServicioChofer.iniciar(ApiChofer.token!, ApiChofer.base);
    });
    // Reporta mi posición cada 12 seg (para el mapa del cliente)
    Future.delayed(const Duration(seconds: 2), () => _reportarPos());
    timerPos = Timer.periodic(const Duration(seconds: 12), (_) => _reportarPos());
    _cargarAyuda();
  }

  Future<void> _reportarPos() async {
    try {
      final p = await Gps.posicion();
      if (mounted) setState(() => miPos = p);
      ApiChofer.enviarPos(p.latitude, p.longitude);
    } catch (_) {}
  }

  @override
  void dispose() {
    timerSolicitudes?.cancel();
    timerPos?.cancel();
    timerChequeo?.cancel();
    timerRuta?.cancel();
    super.dispose();
  }

  void snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  String _etiquetaVehiculo(String id) {
    switch (id) {
      case 'moto': return '🏍️ Moto';
      case 'triciclo': return '🚲 Triciclo';
      case 'confort': return '🚙 Confort';
      case 'auto':
      default: return '🚗 Auto básico';
    }
  }

  Future<void> centrarme() async {
    try {
      final p = await Gps.posicion();
      setState(() => miPos = p);
      (viajeActivo != null ? mapCtrlViaje : mapCtrl).move(p, 15);
    } catch (e) {
      snack('$e');
    }
  }

  void iniciarEnvio(Viaje v) {
    detenerEnvio();
    // Re-calcula la mejor ruta cada 20 seg según a dónde vas
    timerRuta = Timer.periodic(const Duration(seconds: 20), (_) async {
      if (viajeActivo == null) return;
      try {
        final p = await Gps.posicion();
        setState(() => miPos = p);
        final objetivo = (faseViaje == 'encurso') ? viajeActivo!.destino : viajeActivo!.origen;
        await trazar(p, objetivo, encuadrar: false);
      } catch (_) {}
    });
  }

  void detenerEnvio() {
    timerRuta?.cancel();
    timerRuta = null;
  }

  void toggleOnline(bool v) {
    // Redundante: el chofer ahora siempre está disponible.
  }

  Viaje _parse(Map m) {
    final oLat = (m['oLat'] as num).toDouble();
    final oLng = (m['oLng'] as num).toDouble();
    final dLat = (m['dLat'] as num).toDouble();
    final dLng = (m['dLng'] as num).toDouble();
    final oDir = (m['oDireccion'] ?? '').toString().trim();
    final dDir = (m['dDireccion'] ?? '').toString().trim();
    return Viaje(
      id: (m['id'] as num).toInt(),
      cliente: (m['clienteNombre'] ?? 'Cliente').toString(),
      telefono: (m['clienteTelefono'] ?? '').toString(),
      origen: LatLng(oLat, oLng),
      origenTxt: oDir.isNotEmpty ? oDir : '${oLat.toStringAsFixed(5)}, ${oLng.toStringAsFixed(5)}',
      destino: LatLng(dLat, dLng),
      destinoTxt: dDir.isNotEmpty ? dDir : '${dLat.toStringAsFixed(5)}, ${dLng.toStringAsFixed(5)}',
      km: (m['km'] as num).toDouble(),
      precio: (m['precio'] as num).toDouble(),
      min: (m['km'] as num).toDouble() / 30 * 60,
      vehiculo: (m['vehiculo'] ?? 'auto').toString(),
      pago: (m['pago'] ?? 'efectivo').toString(),
    );
  }

  // Caché de direcciones ya resueltas (para no repetir la consulta)
  final Map<String, String> _dirCache = {};
  bool _pareceCoord(String s) => RegExp(r'^-?\d+(\.\d+)?,\s*-?\d+(\.\d+)?$').hasMatch(s.trim());

  Future<void> _resolverDirecciones(List<Viaje> lista) async {
    for (final v in lista) {
      // Origen
      if (_pareceCoord(v.origenTxt)) {
        final k = 'o_${v.origen.latitude.toStringAsFixed(5)},${v.origen.longitude.toStringAsFixed(5)}';
        final n = _dirCache[k] ?? await ApiChofer.reversa(v.origen.latitude, v.origen.longitude);
        if (n.isNotEmpty) { _dirCache[k] = n; if (mounted) setState(() => v.origenTxt = n); }
      }
      // Destino
      if (_pareceCoord(v.destinoTxt)) {
        final k = 'd_${v.destino.latitude.toStringAsFixed(5)},${v.destino.longitude.toStringAsFixed(5)}';
        final n = _dirCache[k] ?? await ApiChofer.reversa(v.destino.latitude, v.destino.longitude);
        if (n.isNotEmpty) { _dirCache[k] = n; if (mounted) setState(() => v.destinoTxt = n); }
      }
    }
  }

  Future<void> _cargar() async {
    try {
      final list = await ApiChofer.buscando();
      if (!mounted) return;
      setState(() {
        sinConexion = false;
        solicitudes = list
            .map((m) => _parse(Map<String, dynamic>.from(m)))
            .where((s) => !rechazados.contains(s.id))
            .toList();
      });
      _resolverDirecciones(solicitudes);
    } catch (e) {
      if (mounted) setState(() => sinConexion = true);
    }
  }

  Set<int> rechazados = {};

  Future<void> aceptar(Viaje v) async {
    setState(() => cargando = true);
    try {
      await ApiChofer.aceptar(v.id);
      // Encuadre inicial estable (se calcula una sola vez)
      _cameraViaje = CameraFit.bounds(
        bounds: LatLngBounds.fromPoints([miPos, v.origen, v.destino]),
        padding: const EdgeInsets.all(60),
      );
      setState(() { viajeActivo = v; faseViaje = 'esperando'; solicitudes = []; });
      // Traza la ruta desde mi ubicación hasta el cliente (recogida).
      // No forzamos encuadre: el mapa usa initialCameraFit al crearse.
      try { miPos = await Gps.posicion(); } catch (_) {}
      await trazar(miPos, v.origen, encuadrar: false);
      iniciarEnvio(v);
      ApiChofer.verViaje(v.id, (m) => aplicarEstadoViaje(m));
      // Chequeo cada 8 seg por si el socket falla
      timerChequeo?.cancel();
      timerChequeo = Timer.periodic(const Duration(seconds: 8), (_) async {
        if (viajeActivo == null) {
          timerChequeo?.cancel();
          return;
        }
        try {
          aplicarEstadoViaje(await ApiChofer.estadoViaje(viajeActivo!.id));
        } catch (_) {}
      });
    } catch (e) {
      snack('No se pudo aceptar: $e');
      _cargar();
    }
    setState(() => cargando = false);
  }

  void aplicarEstadoViaje(Map m) {
    final est = (m['status'] ?? '').toString();
    if (est == 'confirmado') {
      // Solo avanza a "aceptado" la primera vez; no reinicia si ya avanzó
      // (llegado / en curso), que es lo que hacía volver el botón atrás.
      if (faseViaje == '' || faseViaje == 'esperando') {
        setState(() => faseViaje = 'aceptado');
      }
    } else if (est == 'buscando') {
      if (viajeActivo == null) return;
      detenerEnvio();
      timerChequeo?.cancel();
      setState(() { viajeActivo = null; faseViaje = ''; ruta = []; });
      _cargar();
    } else if (est == 'cancelado') {
      if (viajeActivo == null) return;
      detenerEnvio();
      timerChequeo?.cancel();
      setState(() { viajeActivo = null; faseViaje = ''; ruta = []; });
      snack('El cliente canceló el viaje');
      _cargar();
    } else if (est == 'terminado') {
      if (viajeActivo == null) return;
      terminarViaje();
    }
  }

  void rechazar(Viaje v) {
    rechazados.add(v.id);
    setState(() => solicitudes.removeWhere((s) => s.id == v.id));
    snack('Viaje #${v.id} rechazado. No te llegará más.');
  }

  Future<void> trazar(LatLng o, LatLng d, {bool encuadrar = true}) async {
    try {
      final url = Uri.parse(
          'https://router.project-osrm.org/route/v1/driving/${o.longitude},${o.latitude};${d.longitude},${d.latitude}?overview=full&geometries=geojson');
      final r = await http.get(url).timeout(const Duration(seconds: 12));
      final j = json.decode(r.body);
      if (j['code'] == 'Ok') {
        final coords = (j['routes'][0]['geometry']['coordinates'] as List);
        setState(() {
          ruta = coords.map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())).toList();
        });
        if (encuadrar) {
          final puntos = List<LatLng>.from(ruta);
          Future.delayed(const Duration(milliseconds: 500), () {
            if (!mounted) return;
            try {
              mapCtrlViaje.fitCamera(CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(puntos),
                padding: const EdgeInsets.all(40),
              ));
            } catch (_) {}
          });
        }
        return;
      }
      throw 'x';
    } catch (_) {
      setState(() => ruta = [o, d]);
    }
  }

  void terminarViaje() async {
    if (viajeActivo == null) return;
    final v = viajeActivo!;
    try {
      await ApiChofer.estado(v.id, 'terminado');
    } catch (_) {}
    detenerEnvio();
    timerChequeo?.cancel();
    setState(() {
      gananciasHoy += v.precio;
      historial.insert(0, {'id': v.id, 'precio': v.precio, 'km': v.km, 'hora': DateTime.now()});
      snack('Cobrado ${v.precio.toStringAsFixed(0)} CUP');
      viajeActivo = null; faseViaje = ''; ruta = [];
      if (online) _cargar();
    });
  }

  // Vista de viaje activo: mapa a pantalla completa + tarjeta de control
  Widget _vistaViaje() {
    final v = viajeActivo!;
    return Stack(children: [
      Positioned.fill(
        child: FlutterMap(
          key: const ValueKey('mapa-viaje'),
          mapController: mapCtrlViaje,
          options: MapOptions(
            initialCameraFit: _cameraViaje,
          ),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'cu.taxicuba.taxicuba_driver'),
            if (ruta.isNotEmpty)
              PolylineLayer(polylines: [Polyline(points: ruta, strokeWidth: 5, color: Colors.blue)]),
          MarkerLayer(markers: [
            Marker(point: miPos, width: 50, height: 50,
                child: const Icon(Icons.location_on, color: Colors.green, size: 48)),
            Marker(point: v.origen, width: 45, height: 45,
                child: const Icon(Icons.person_pin_circle, color: Colors.blue, size: 40)),
            Marker(point: v.destino, width: 40, height: 40,
                child: const Icon(Icons.flag, color: Colors.red, size: 34)),
          ]),
        ],
        ),
      ),
      Positioned(left: 12, top: 44,
        child: Material(color: Colors.white, borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: () { detenerEnvio(); timerChequeo?.cancel();
              setState(() { viajeActivo = null; faseViaje = ''; ruta = []; }); _cargar(); },
            borderRadius: BorderRadius.circular(20),
            child: const Padding(padding: EdgeInsets.all(8),
                child: Icon(Icons.close, color: CM.navy))))),
      Positioned(left: 0, right: 0, bottom: 0,
        child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              CircleAvatar(radius: 24, backgroundColor: CM.navy,
                  child: const Icon(Icons.person, color: Colors.white)),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v.cliente, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: CM.navy)),
                Text('${v.km.toStringAsFixed(1)} km • ${v.precio.toStringAsFixed(0)} CUP',
                    style: const TextStyle(color: Colors.grey)),
                Text('${_etiquetaVehiculo(v.vehiculo)} • paga en ${v.pago}',
                    style: const TextStyle(color: Colors.grey, fontSize: 13)),
              ])),
            ]),
            if (v.telefono.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white,
                    padding: const EdgeInsets.all(13)),
                onPressed: () => Telefono.llamar(v.telefono),
                icon: const Icon(Icons.call),
                label: Text('LLAMAR AL CLIENTE  ${v.telefono}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              )),
            ],
            const Divider(height: 16),
            if (faseViaje == 'esperando')
              Container(width: double.infinity, padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.amber[100], borderRadius: BorderRadius.circular(8)),
                  child: const Text('⏳ Esperando que el cliente confirme...',
                      style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center)),
            if (faseViaje == 'aceptado')
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: () => setState(() => faseViaje = 'llegado'),
                  icon: const Icon(Icons.navigation),
                  label: const Text('LLEGAR AL PASAJERO',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
            if (faseViaje == 'llegado')
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: () { setState(() => faseViaje = 'encurso');
                    trazar(miPos, v.destino, encuadrar: true); },
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('INICIAR VIAJE',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
            if (faseViaje == 'encurso')
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                  onPressed: terminarViaje,
                  icon: const Icon(Icons.check_circle),
                  label: const Text('VIAJE COMPLETADO',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
          ])),
      ),
    ]);
  }

  Future<void> _cargarAyuda() async {
    try {
      final a = await ApiChofer.miAyuda();
      if (mounted) setState(() => ayudaActiva = a != null);
    } catch (_) {}
  }

  Future<void> _toggleAyuda() async {
    if (ayudaActiva) {
      await ApiChofer.cerrarAyuda();
      setState(() => ayudaActiva = false);
      snack('Ayuda cerrada.');
      return;
    }
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Pedir ayuda en la vía'),
      content: const Text('Se avisará a TODOS los choferes con tu nombre y tu teléfono.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true), child: const Text('Pedir ayuda')),
      ]));
    if (ok != true) return;
    try {
      await ApiChofer.pedirAyuda();
      setState(() => ayudaActiva = true);
      snack('Ayuda solicitada. Los choferes fueron avisados.');
    } catch (e) { snack('No se pudo: $e'); }
  }

  Future<void> _abrirWhatsapp() async {
    final url = await ApiChofer.whatsapp();
    if (url.isEmpty) { snack('El grupo de WhatsApp aún no está configurado.'); return; }
    await Sistema.abrirUrl(url);
  }

  Widget _barraSaldo() {
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RecargarSaldo()));
        _cargarBilletera();
      },
      child: Container(
        width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
        color: (saldo < saldoMin) ? const Color(0xFFB00020) : CM.navy,
        child: Row(children: [
          Icon(saldo < saldoMin ? Icons.account_balance_wallet
                  : (sinConexion ? Icons.wifi_off : Icons.check_circle),
              color: saldo < saldoMin ? Colors.white : (sinConexion ? Colors.orange : Colors.green), size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(
              saldo < saldoMin
                  ? 'Saldo insuficiente: ${saldo.toStringAsFixed(0)} CUP. Toca para recargar'
                  : (sinConexion ? 'Sin conexión — reintentando...' : 'Disponible · saldo ${saldo.toStringAsFixed(0)} CUP'),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
          if (saldo < saldoMin) const Icon(Icons.chevron_right, color: Colors.white),
        ]),
      ),
    );
  }

  Widget _botonRedondo(IconData icono, String tip, Color color, VoidCallback onTap) {
    return Material(color: color, shape: const CircleBorder(), elevation: 4,
      child: Tooltip(message: tip, child: InkWell(onTap: onTap, customBorder: const CircleBorder(),
        child: Padding(padding: const EdgeInsets.all(12), child: Icon(icono, color: Colors.white, size: 24)))));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaxiXpress Chofer', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: CM.navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(onPressed: centrarme,
              icon: const Icon(Icons.my_location), tooltip: 'Mi GPS'),
          IconButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const PerfilChofer())),
              icon: const Icon(Icons.person), tooltip: 'Mi perfil'),
          Padding(padding: const EdgeInsets.only(right: 12),
            child: Center(child: Text('${gananciasHoy.toStringAsFixed(0)} CUP', style: const TextStyle(fontWeight: FontWeight.bold)))),
        ],
      ),
      body: viajeActivo != null
          ? _vistaViaje()
          : Stack(children: [
              // Mapa a pantalla completa
              Positioned.fill(
                child: FlutterMap(
                  key: const ValueKey('mapa-busqueda'),
                  mapController: mapCtrl,
                  options: const MapOptions(initialCenter: LatLng(23.1136, -82.3666), initialZoom: 12),
                  children: [
                    TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'cu.taxicuba.taxicuba_driver'),
                    MarkerLayer(markers: [
                      Marker(point: miPos, width: 50, height: 50,
                          child: const Icon(Icons.location_on, color: Colors.green, size: 46)),
                      ...solicitudes.map((s) => Marker(point: s.origen, width: 45, height: 45,
                          child: const Icon(Icons.person_pin_circle, color: Colors.blue, size: 38))),
                    ]),
                  ],
                ),
              ),
              // Barra de saldo (arriba)
              Positioned(top: 0, left: 0, right: 0, child: _barraSaldo()),
              // Botones flotantes: ayuda en la vía y WhatsApp
              Positioned(right: 12, top: 62, child: Column(children: [
                _botonRedondo(ayudaActiva ? Icons.close : Icons.health_and_safety,
                    ayudaActiva ? 'Cerrar ayuda' : 'Ayuda en la vía',
                    ayudaActiva ? Colors.grey : Colors.red, _toggleAyuda),
                const SizedBox(height: 10),
                _botonRedondo(Icons.chat, 'Grupo de WhatsApp de choferes',
                    const Color(0xFF25D366), _abrirWhatsapp),
              ])),
              // Esperando solicitudes
              if (solicitudes.isEmpty)
                Positioned(left: 0, right: 0, bottom: 22, child: Center(child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)]),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Text(sinConexion ? 'Sin conexión — reintentando...' : 'Esperando solicitudes...',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                  ]),
                ))),
              // Tarjeta blanca con las solicitudes (solo cuando hay)
              if (solicitudes.isNotEmpty)
                Positioned(left: 0, right: 0, bottom: 0, child: Container(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
                  decoration: const BoxDecoration(color: Colors.white,
                      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)]),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(children: [
                        const Icon(Icons.local_taxi, color: CM.navy),
                        const SizedBox(width: 8),
                        Text('${solicitudes.length} solicitud${solicitudes.length > 1 ? 'es' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy)),
                      ])),
                    Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
                      ...solicitudes.map((s) => Card(
                            color: Colors.amber[50],
                            child: Padding(padding: const EdgeInsets.all(10),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('#${s.id} • ${s.cliente}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                Text('📍 ${s.origenTxt}\n🏁 ${s.destinoTxt}\n${s.km.toStringAsFixed(1)} km • ~${s.min.toStringAsFixed(0)} min • ${s.precio.toStringAsFixed(0)} CUP\n${_etiquetaVehiculo(s.vehiculo)} • ${s.pago}'),
                                const SizedBox(height: 8),
                                Row(children: [
                                  Expanded(child: ElevatedButton(
                                      style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                                      onPressed: cargando ? null : () => aceptar(s),
                                      child: const Text('ACEPTAR'))),
                                  const SizedBox(width: 8),
                                  Expanded(child: OutlinedButton(
                                      onPressed: () => rechazar(s),
                                      child: const Text('Rechazar'))),
                                ]),
                              ])),
                          )),
                    ])),
                  ]),
                )),
            ]),
    );
  }
}

// Mi perfil chofer: foto, carro, rating, editar
class PerfilChofer extends StatefulWidget {
  const PerfilChofer({super.key});
  @override
  State<PerfilChofer> createState() => _PerfilChoferState();
}

class _PerfilChoferState extends State<PerfilChofer> {
  Map<String, dynamic>? datos;
  List<Map<String, dynamic>> tarifas = [];
  bool avisosAyuda = true;
  final nombreC = TextEditingController(), carroC = TextEditingController(), chapaC = TextEditingController();
  @override
  void initState() {
    super.initState();
    Sistema.getAvisosAyuda().then((v) { if (mounted) setState(() => avisosAyuda = v); });
    ApiChofer.tarifas().then((t) { if (mounted) setState(() => tarifas = t); }).catchError((_) {});
    ApiChofer.perfil().then((p) => setState(() {
      datos = p;
      final d = p['driver'] ?? p['user'];
      nombreC.text = (d['nombre'] ?? '').toString();
      carroC.text = (d['carro'] ?? '').toString();
      chapaC.text = (d['chapa'] ?? '').toString();
    })).catchError((e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    });
  }
  String url(String? u) => (u == null || u.isEmpty) ? '' : (u.startsWith('http') ? u : ApiChofer.base + u);
  Future<void> foto(String tipo) async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 80);
    if (f == null) return;
    try {
      await ApiChofer.subirFoto(f.path, tipo);
      final p = await ApiChofer.perfil();
      setState(() => datos = p);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Foto subida')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }
  @override
  Widget build(BuildContext context) {
    final d = datos?['driver'];
    final rating = d != null ? (((d['rating_n'] ?? 0) as num) > 0 ? ((d['rating_sum'] as num) / (d['rating_n'] as num)) : 0).toDouble() : 0;
    final n = d != null ? (d['rating_n'] ?? 0).toString() : '0';
    final cat = (d?['categoria'] ?? '').toString();
    Map<String, dynamic>? tar;
    for (final t in tarifas) {
      if (t['id'] == cat) { tar = t; break; }
    }
    final tarNombre = tar != null ? (tar['nombre'] ?? cat).toString() : cat;
    return Scaffold(
      appBar: AppBar(title: const Text('Mi perfil chofer'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: datos == null
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(children: [
              // Billetera
              Container(width: double.infinity, padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: CM.navy, borderRadius: BorderRadius.circular(16)),
                child: Row(children: [
                  const Icon(Icons.account_balance_wallet, color: CM.gold, size: 30),
                  const SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Mi saldo', style: TextStyle(color: Colors.white70)),
                    Text('${((d?['saldo'] ?? 0) as num).toStringAsFixed(0)} CUP',
                        style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                  ]),
                  const Spacer(),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy),
                    onPressed: () async {
                      await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const RecargarSaldo()));
                      try { final p = await ApiChofer.perfil(); setState(() => datos = p); } catch (_) {}
                    },
                    child: const Text('Recargar')),
                ])),
              const SizedBox(height: 12),
              // Mi tarifa según el tipo de vehículo
              Container(width: double.infinity, padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: CM.gold, width: 1.5)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.local_offer, color: CM.navy, size: 22),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tar != null ? 'Mi tarifa · $tarNombre' : 'Mi tarifa',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: CM.navy))),
                  ]),
                  const SizedBox(height: 12),
                  if (tar == null)
                    const Text('No hay tarifa configurada para tu tipo de vehículo.',
                        style: TextStyle(color: Colors.black54, fontSize: 13))
                  else
                    Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                      Column(children: [
                        Text('${((tar['base'] ?? 0) as num).toStringAsFixed(0)} CUP',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: CM.navy)),
                        const Text('Tarifa base', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      ]),
                      Container(width: 1, height: 40, color: Colors.black12),
                      Column(children: [
                        Text('${((tar['km'] ?? 0) as num).toStringAsFixed(0)} CUP',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: CM.navy)),
                        const Text('Por km', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      ]),
                    ]),
                  if (tar != null) ...[
                    const SizedBox(height: 10),
                    Text('Precio = base + (km × ${((tar['km'] ?? 0) as num).toStringAsFixed(0)}) para $tarNombre.',
                        style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  ],
                ])),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.star, color: Colors.amber, size: 28),
                Text(' ${rating.toStringAsFixed(1)} ($n valoraciones)', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: InkWell(onTap: () => foto('perfil'), child: Column(children: [
                  CircleAvatar(radius: 44,
                    backgroundImage: url(d?['foto']?.toString()).isNotEmpty ? NetworkImage(url(d?['foto']?.toString())) : null,
                    child: url(d?['foto']?.toString()).isEmpty ? const Icon(Icons.person, size: 40) : null),
                  const Text('Mi foto', style: TextStyle(fontSize: 12)),
                ]))),
                Expanded(child: InkWell(onTap: () => foto('carro'), child: Column(children: [
                  Container(height: 88, width: 130, decoration: BoxDecoration(border: Border.all(color: Colors.grey), borderRadius: BorderRadius.circular(10)),
                    child: url(d?['foto_carro']?.toString()).isNotEmpty
                        ? ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(url(d?['foto_carro']?.toString()), fit: BoxFit.cover))
                        : const Icon(Icons.directions_car, size: 40)),
                  const Text('Foto carro', style: TextStyle(fontSize: 12)),
                ]))),
              ]),
              TextField(controller: nombreC, decoration: const InputDecoration(labelText: 'Nombre')),
              TextField(controller: carroC, decoration: const InputDecoration(labelText: 'Vehículo')),
              TextField(controller: chapaC, decoration: const InputDecoration(labelText: 'Matrícula')),
              const SizedBox(height: 10),
              Text('Estado: ${(d?['aprobado'] ?? 0) == 1 ? "✅ Aprobado" : "⏳ Pendiente de aprobación"}'),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: CM.navy, foregroundColor: Colors.white),
                onPressed: () async {
                  await ApiChofer.guardarPerfil(nombre: nombreC.text.trim(), carro: carroC.text.trim(), chapa: chapaC.text.trim());
                  if (context.mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado'))); Navigator.pop(context); }
                }, child: const Text('GUARDAR'))),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: avisosAyuda,
                activeColor: CM.navy,
                title: const Text('Recibir avisos de ayuda en la vía',
                    style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
                subtitle: const Text('Si lo apagas, no te suenan las ayudas de otros choferes'),
                onChanged: (v) { setState(() => avisosAyuda = v); Sistema.setAvisosAyuda(v); },
              ),
              const SizedBox(height: 6),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF25D366),
                    side: const BorderSide(color: Color(0xFF25D366)), padding: const EdgeInsets.all(12)),
                onPressed: () async {
                  final url = await ApiChofer.whatsapp();
                  if (url.isEmpty) {
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('El grupo de WhatsApp aún no está configurado')));
                    return;
                  }
                  await Sistema.abrirUrl(url);
                },
                icon: const Icon(Icons.chat), label: const Text('Unirme al grupo de WhatsApp de choferes'))),
              TextButton(
                onPressed: () async {
                  await ServicioChofer.detener();
                  await ApiChofer.borrarSesion();
                  if (context.mounted) {
                    Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const PuertaChofer()), (_) => false);
                  }
                },
                child: const Text('Cerrar sesión', style: TextStyle(color: Colors.red))),
            ])),
    );
  }
}

// ---------------- BILLETERA / RECARGA ----------------
class RecargarSaldo extends StatefulWidget {
  const RecargarSaldo({super.key});
  @override
  State<RecargarSaldo> createState() => _RecargarSaldoState();
}

class _RecargarSaldoState extends State<RecargarSaldo> {
  Map<String, dynamic>? datos;
  final montoC = TextEditingController();
  String? comprobante;
  bool enviando = false;

  @override
  void initState() { super.initState(); _cargar(); }

  Future<void> _cargar() async {
    try {
      final b = await ApiChofer.billetera();
      if (!mounted) return;
      setState(() {
        datos = b;
        if (montoC.text.isEmpty) montoC.text = '${b['recarga_minima'] ?? 1500}';
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _enviar() async {
    final monto = double.tryParse(montoC.text.trim()) ?? 0;
    final min = (datos?['recarga_minima'] as num?)?.toDouble() ?? 1500;
    if (monto < min) { _snack('La recarga mínima es ${min.toStringAsFixed(0)} CUP'); return; }
    if (comprobante == null) { _snack('Sube la foto del comprobante'); return; }
    setState(() => enviando = true);
    try {
      await ApiChofer.recargar(monto, comprobante!);
      if (mounted) { _snack('Recarga enviada. Espera la aprobación del administrador.'); Navigator.pop(context); }
    } catch (e) {
      if (mounted) _snack('Error: $e');
    }
    setState(() => enviando = false);
  }

  Widget _ovalDato(IconData icono, String etiqueta, String valor) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.only(left: 18, right: 6, top: 6, bottom: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: CM.navy.withOpacity(0.18)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 8, offset: const Offset(0, 3))],
      ),
      child: Row(children: [
        Icon(icono, color: CM.navy, size: 24),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(etiqueta, style: const TextStyle(fontSize: 11, color: Colors.grey)),
          SelectableText(valor,
              style: const TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 17)),
        ])),
        IconButton(
          tooltip: 'Copiar',
          icon: const Icon(Icons.copy_rounded, color: CM.navy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: valor));
            _snack('Copiado: $valor');
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (datos == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final saldo = (datos!['saldo'] as num?)?.toDouble() ?? 0;
    final minimo = (datos!['saldo_minimo'] as num?)?.toDouble() ?? 500;
    final minRec = (datos!['recarga_minima'] as num?)?.toDouble() ?? 1500;
    final recargas = (datos!['recargas'] as List?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('Mi saldo'), backgroundColor: CM.navy, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: saldo >= minimo ? CM.navy : const Color(0xFFB00020),
            borderRadius: BorderRadius.circular(18)),
          child: Column(children: [
            const Text('Saldo disponible', style: TextStyle(color: Colors.white70)),
            Text('${saldo.toStringAsFixed(0)} CUP',
                style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold)),
            if (saldo < minimo)
              Text('Mínimo para trabajar: ${minimo.toStringAsFixed(0)} CUP',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.account_balance_wallet, color: CM.navy, size: 18),
              SizedBox(width: 6),
              Text('Recargar saldo', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy, fontSize: 16)),
            ]),
            const SizedBox(height: 8),
            const Text('Transfiere a:', style: TextStyle(color: Colors.grey)),
            if ((datos!['pago_tarjeta'] ?? '').toString().isNotEmpty)
              _ovalDato(Icons.credit_card, 'Tarjeta', '${datos!['pago_tarjeta']}'),
            if ((datos!['pago_telefono'] ?? '').toString().isNotEmpty)
              _ovalDato(Icons.phone, 'Teléfono', '${datos!['pago_telefono']}'),
            if ((datos!['datos_pago'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('${datos!['datos_pago']}', style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
            ],
            const SizedBox(height: 4),
            const Text('Luego sube la foto del comprobante aquí abajo.',
                style: TextStyle(color: Colors.grey, fontSize: 12.5)),
          ])),
        const SizedBox(height: 16),
        TextField(controller: montoC, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Monto a recargar (mínimo ${minRec.toStringAsFixed(0)})', border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        CajaFoto(etiqueta: 'Foto del comprobante', path: comprobante, icono: Icons.receipt_long,
          onTap: () async {
            final p = await elegirImagen();
            if (p != null) setState(() => comprobante = p);
          }),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: CM.gold, foregroundColor: CM.navy, padding: const EdgeInsets.all(15)),
          onPressed: enviando ? null : _enviar,
          icon: enviando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload),
          label: Text(enviando ? 'ENVIANDO...' : 'ENVIAR RECARGA', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)))),
        if (recargas.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text('Mis recargas', style: TextStyle(fontWeight: FontWeight.bold, color: CM.navy)),
          const SizedBox(height: 6),
          ...recargas.map((r) {
            final est = '${r['estado']}';
            final color = est == 'aprobada' ? Colors.green : est == 'rechazada' ? Colors.red : Colors.orange;
            return ListTile(dense: true,
              leading: Icon(est == 'aprobada' ? Icons.check_circle : est == 'rechazada' ? Icons.cancel : Icons.hourglass_bottom, color: color),
              title: Text('${(r['monto'] as num?)?.toStringAsFixed(0)} CUP'),
              trailing: Text(est, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)));
          }),
        ],
      ]),
    );
  }
}
