require('dotenv').config();
const express = require('express');
const http = require('http');
const cors = require('cors');
const jwt = require('jsonwebtoken');
const { OAuth2Client } = require('google-auth-library');
const Database = require('better-sqlite3');
const { Server } = require('socket.io');
const multer = require('multer');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const PORT = process.env.PORT || 3000;
const JWT_SECRET = process.env.JWT_SECRET || crypto.randomBytes(32).toString('hex');
const GOOGLE_CLIENT_ID = process.env.GOOGLE_CLIENT_ID || '';
const REGION_LAT = process.env.REGION_LAT || '23.1136';
const REGION_LNG = process.env.REGION_LNG || '-82.3666';
const TELEGRAM_BOT_TOKEN = process.env.TELEGRAM_BOT_TOKEN || '';
const TELEGRAM_CHAT_ID = process.env.TELEGRAM_CHAT_ID || '';
const client = new OAuth2Client(GOOGLE_CLIENT_ID);

const db = new Database('taxicuba.db');
db.exec(`
CREATE TABLE IF NOT EXISTS users(id TEXT PRIMARY KEY, nombre TEXT, email TEXT, foto TEXT, telefono TEXT, rol TEXT DEFAULT 'cliente', creado INTEGER);
CREATE TABLE IF NOT EXISTS drivers(id TEXT PRIMARY KEY, nombre TEXT, email TEXT, foto TEXT, foto_carro TEXT, carro TEXT, chapa TEXT, telefono TEXT, aprobado INTEGER DEFAULT 0, online INTEGER DEFAULT 0, lat REAL, lng REAL, rating_sum INTEGER DEFAULT 0, rating_n INTEGER DEFAULT 0, actualizado INTEGER);
CREATE TABLE IF NOT EXISTS trips(id INTEGER PRIMARY KEY AUTOINCREMENT, clientId TEXT, clienteNombre TEXT, oLat REAL, oLng REAL, dLat REAL, dLng REAL, km REAL, precio REAL, status TEXT DEFAULT 'buscando', driverId TEXT, driverNombre TEXT, carro TEXT, chapa TEXT, driverTelefono TEXT, estrellas INTEGER, comentario TEXT, creado INTEGER);
CREATE TABLE IF NOT EXISTS ratings(tripId INTEGER PRIMARY KEY, driverId TEXT, clientId TEXT, estrellas INTEGER, comentario TEXT, creado INTEGER);
CREATE TABLE IF NOT EXISTS config(clave TEXT PRIMARY KEY, valor TEXT);
CREATE TABLE IF NOT EXISTS otp(telefono TEXT PRIMARY KEY, code TEXT, exp INTEGER);
CREATE TABLE IF NOT EXISTS recargas(id INTEGER PRIMARY KEY AUTOINCREMENT, driverId TEXT, monto REAL, comprobante TEXT, estado TEXT DEFAULT 'pendiente', creado INTEGER, resuelto INTEGER);
INSERT OR IGNORE INTO config(clave,valor) VALUES('base','100'),('precioKm','250');
INSERT OR IGNORE INTO config(clave,valor) VALUES
 ('version_cliente','1.1.0'),
 ('version_chofer','1.1.0'),
 ('url_cliente','https://taxixpress.solution-webs.com/descargas/taxixpress-cliente.apk'),
 ('url_chofer','https://taxixpress.solution-webs.com/descargas/taxixpress-chofer.apk'),
 ('novedades_cliente','[]'),
 ('novedades_chofer','[]'),
 ('obligatoria_cliente','1'),
 ('obligatoria_chofer','1'),
  ('comision_porc','15'),
  ('saldo_minimo','500'),
  ('sms_gateway','0'),
  ('smsgw_key',''),
 ('recarga_minima','1500'),
 ('pago_tarjeta',''),
 ('pago_telefono',''),
 ('datos_pago','Paga por Transfermóvil y sube el comprobante'),
 ('whatsapp_choferes',''),
 ('saldo_inicial_activo','0'),
 ('saldo_inicial_monto','1000'),
 ('version_admin','1.3.0'),
 ('novedades_admin','[]'),
 ('obligatoria_admin','1'),
  ('tarifas_tipos','[{"id":"moto","nombre":"Moto","base":50,"km":150,"activo":true},{"id":"triciclo","nombre":"Triciclo","base":80,"km":180,"activo":true},{"id":"auto","nombre":"Auto básico","base":100,"km":250,"activo":true},{"id":"confort","nombre":"Confort","base":200,"km":350,"activo":true}]'),
  ('lluvia_activo','1'),
  ('lluvia_recargo','350'),
  ('lluvia_lat','23.1136'),
  ('lluvia_lng','-82.3666');
`);
// Migración suave para DB ya creadas
for (const sql of [
  'ALTER TABLE drivers ADD COLUMN foto_carro TEXT',
  'ALTER TABLE drivers ADD COLUMN radio_km REAL DEFAULT 3',
  'ALTER TABLE drivers ADD COLUMN radio_todos INTEGER DEFAULT 1',
  'ALTER TABLE drivers ADD COLUMN rating_sum INTEGER DEFAULT 0',
  'ALTER TABLE drivers ADD COLUMN rating_n INTEGER DEFAULT 0',
  'ALTER TABLE drivers ADD COLUMN licencia_frente TEXT',
  'ALTER TABLE drivers ADD COLUMN licencia_atras TEXT',
  'ALTER TABLE drivers ADD COLUMN foto_matricula TEXT',
  'ALTER TABLE drivers ADD COLUMN marca TEXT',
  'ALTER TABLE drivers ADD COLUMN modelo TEXT',
  'ALTER TABLE drivers ADD COLUMN color TEXT',
  'ALTER TABLE drivers ADD COLUMN clave_hash TEXT',
  'ALTER TABLE drivers ADD COLUMN clave_salt TEXT',
  'ALTER TABLE drivers ADD COLUMN categoria TEXT',
  'ALTER TABLE drivers ADD COLUMN bearing REAL',
  'ALTER TABLE drivers ADD COLUMN saldo REAL DEFAULT 0',
  'ALTER TABLE drivers ADD COLUMN rechazado INTEGER DEFAULT 0',
  'ALTER TABLE drivers ADD COLUMN motivo TEXT',
  'ALTER TABLE drivers ADD COLUMN rechazo_campo TEXT',
  'ALTER TABLE trips ADD COLUMN comision REAL',
  'ALTER TABLE trips ADD COLUMN comision_aplicada INTEGER DEFAULT 0',
  'ALTER TABLE trips ADD COLUMN base REAL',
  'ALTER TABLE trips ADD COLUMN precio_km REAL',
  'ALTER TABLE trips ADD COLUMN recargo_lluvia REAL',
  `CREATE TABLE IF NOT EXISTS ofertas(id INTEGER PRIMARY KEY AUTOINCREMENT, tripId INTEGER, driverId TEXT, nombre TEXT, carro TEXT, chapa TEXT, telefono TEXT, creado INTEGER)`,
  `CREATE UNIQUE INDEX IF NOT EXISTS oferta_unica ON ofertas(tripId, driverId)`,
  `CREATE TABLE IF NOT EXISTS notificaciones(id INTEGER PRIMARY KEY AUTOINCREMENT, titulo TEXT, mensaje TEXT, creado INTEGER)`,
  `CREATE TABLE IF NOT EXISTS notif_estado(notifId INTEGER, driverId TEXT, leida INTEGER DEFAULT 0, borrada INTEGER DEFAULT 0, PRIMARY KEY(notifId, driverId))`,
  'ALTER TABLE trips ADD COLUMN estrellas INTEGER',
  'ALTER TABLE trips ADD COLUMN comentario TEXT',
  'ALTER TABLE trips ADD COLUMN vehiculo TEXT',
  'ALTER TABLE trips ADD COLUMN pago TEXT',
  'ALTER TABLE trips ADD COLUMN oDireccion TEXT',
  'ALTER TABLE trips ADD COLUMN dDireccion TEXT',
  'ALTER TABLE trips ADD COLUMN pasajeros INTEGER DEFAULT 1',
  'ALTER TABLE trips ADD COLUMN mascotas INTEGER DEFAULT 0',
  'ALTER TABLE trips ADD COLUMN equipaje INTEGER DEFAULT 0',
  'ALTER TABLE trips ADD COLUMN paradas TEXT',
  `CREATE TABLE IF NOT EXISTS ayudas(id INTEGER PRIMARY KEY AUTOINCREMENT, driverId TEXT, nombre TEXT, telefono TEXT, lat REAL, lng REAL, creado INTEGER, activo INTEGER DEFAULT 1)`,
  'ALTER TABLE ayudas ADD COLUMN tipo TEXT',
  'ALTER TABLE ayudas ADD COLUMN subtipo TEXT',
  'ALTER TABLE ayudas ADD COLUMN responden TEXT',
  `CREATE TABLE IF NOT EXISTS otps(telefono TEXT PRIMARY KEY, codigo TEXT, expira INTEGER, verificado INTEGER DEFAULT 0, creado INTEGER)`,
  `CREATE TABLE IF NOT EXISTS vehiculos(id INTEGER PRIMARY KEY AUTOINCREMENT, driverId TEXT, categoria TEXT, marca TEXT, modelo TEXT, color TEXT, chapa TEXT, foto TEXT, foto_matricula TEXT, foto_chofer TEXT, aprobado INTEGER DEFAULT 0, rechazado INTEGER DEFAULT 0, motivo TEXT, activo INTEGER DEFAULT 0, creado INTEGER)`,
  'ALTER TABLE users ADD COLUMN token_version INTEGER DEFAULT 0',
  'ALTER TABLE drivers ADD COLUMN token_version INTEGER DEFAULT 0',
  'ALTER TABLE users ADD COLUMN clave_hash TEXT',
  'ALTER TABLE users ADD COLUMN clave_salt TEXT',
  'ALTER TABLE users ADD COLUMN usuario TEXT',
  'ALTER TABLE users ADD COLUMN activo INTEGER DEFAULT 1',
  'ALTER TABLE trips ADD COLUMN llegado INTEGER',
  'ALTER TABLE trips ADD COLUMN encurso INTEGER',
  'ALTER TABLE trips ADD COLUMN terminado INTEGER',
  'ALTER TABLE trips ADD COLUMN ofrecido_en INTEGER',
  'ALTER TABLE trips ADD COLUMN share_token TEXT',
  'ALTER TABLE trips ADD COLUMN tarifa_fija_usd REAL',
  'ALTER TABLE trips ADD COLUMN tarifa_fija_nombre TEXT',
  `CREATE TABLE IF NOT EXISTS mensajes(id INTEGER PRIMARY KEY AUTOINCREMENT, driverId TEXT, de TEXT, operadorId TEXT, operadorNombre TEXT, texto TEXT, leido INTEGER DEFAULT 0, creado INTEGER)`,
  `CREATE TABLE IF NOT EXISTS reservas(id INTEGER PRIMARY KEY AUTOINCREMENT, clientId TEXT, clienteNombre TEXT, oLat REAL, oLng REAL, dLat REAL, dLng REAL, oDireccion TEXT, dDireccion TEXT, km REAL, precio REAL, vehiculo TEXT, pago TEXT, pasajeros INTEGER DEFAULT 1, mascotas INTEGER DEFAULT 0, equipaje INTEGER DEFAULT 0, paradas TEXT, fecha TEXT, hora TEXT, cuando INTEGER, status TEXT DEFAULT 'disponible', driverId TEXT, driverNombre TEXT, driverTelefono TEXT, carro TEXT, chapa TEXT, creado INTEGER, confirmada INTEGER)`,
  `CREATE TABLE IF NOT EXISTS tarifas_fijas(id INTEGER PRIMARY KEY AUTOINCREMENT, nombre TEXT, tipo TEXT, oTexto TEXT, dTexto TEXT, oLat REAL, oLng REAL, dLat REAL, dLng REAL, vehiculo TEXT, precioUsd REAL, activa INTEGER DEFAULT 1, orden INTEGER DEFAULT 0, creado INTEGER)`,
  `CREATE TABLE IF NOT EXISTS favoritos(id INTEGER PRIMARY KEY AUTOINCREMENT, userId TEXT, nombre TEXT, lat REAL, lng REAL, direccion TEXT, creado INTEGER)`,
  `CREATE TABLE IF NOT EXISTS sms_cola(id INTEGER PRIMARY KEY AUTOINCREMENT, telefono TEXT, texto TEXT, estado TEXT DEFAULT 'pendiente', enviado INTEGER, creado INTEGER)`,
  'ALTER TABLE sms_cola ADD COLUMN intentos INTEGER DEFAULT 0',
  // ---- Billetera del cliente + recargas automáticas por SMS ----
  'ALTER TABLE users ADD COLUMN saldo REAL DEFAULT 0',
  'ALTER TABLE recargas ADD COLUMN via TEXT',
  'ALTER TABLE recargas ADD COLUMN txid TEXT',
  `CREATE TABLE IF NOT EXISTS recargas_clientes(id INTEGER PRIMARY KEY AUTOINCREMENT, userId TEXT, telefono TEXT, monto REAL, estado TEXT DEFAULT 'aprobada', via TEXT, txid TEXT, comprobante TEXT, motivo TEXT, creado INTEGER, resuelto INTEGER)`,
  `CREATE TABLE IF NOT EXISTS recargas_sms(id INTEGER PRIMARY KEY AUTOINCREMENT, telefono TEXT, monto REAL, txid TEXT, cuenta TEXT, estado TEXT, motivo TEXT, texto TEXT, creado INTEGER)`,
  'ALTER TABLE recargas_sms ADD COLUMN remitente TEXT',
  `CREATE UNIQUE INDEX IF NOT EXISTS rc_cli_txid ON recargas_clientes(txid)`,
  `CREATE UNIQUE INDEX IF NOT EXISTS rc_ch_txid ON recargas(txid)`,
]) { try { db.exec(sql); } catch (_) {} }

// Migración "Mi Garaje": cada chofer existente recibe su vehículo de inscripción
// (ya aprobado y activo, porque el chofer ya fue aprobado por el admin).
try {
  const ds = db.prepare('SELECT id,categoria,marca,modelo,color,chapa,foto,foto_carro,foto_matricula FROM drivers').all();
  const tiene = db.prepare('SELECT COUNT(*) n FROM vehiculos WHERE driverId=?');
  const ins = db.prepare(`INSERT INTO vehiculos(driverId,categoria,marca,modelo,color,chapa,foto,foto_matricula,foto_chofer,aprobado,rechazado,activo,creado)
    VALUES(?,?,?,?,?,?,?,?,?,1,0,?,?)`);
  for (const d of ds) {
    if (tiene.get(d.id).n > 0) continue;
    if (!d.chapa && !d.marca && !d.modelo && !d.foto_carro) continue; // sin datos de vehículo
    ins.run(d.id, d.categoria || 'auto', d.marca || '', d.modelo || '', d.color || '',
      d.chapa || '', d.foto_carro || null, d.foto_matricula || null, d.foto || null, 1, Date.now());
  }
} catch (e) { console.error('migracion vehiculos:', e.message); }

const app = express();
// CORS: solo orígenes propios (las apps móviles no usan CORS).
app.use(cors({ origin: ['https://taxixpress.solution-webs.com', 'https://cubamovil.solution-webs.com'] }));
// Cabeceras de seguridad básicas.
app.use((req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  next();
});
app.use(express.json({ limit: '8mb' }));

// Limitador de intentos en memoria (por identificador: teléfono del cuerpo o IP real del proxy).
const _lim = new Map();
function limitar(max, ventanaMs, claveDe) {
  return (req, res, next) => {
    let id = '?';
    try {
      id = typeof claveDe === 'function' ? claveDe(req) : (req.headers['x-real-ip'] || req.socket.remoteAddress || '?');
    } catch (_) {}
    id = String(id || '?');
    const k = req.path + '|' + id;
    const t = Date.now();
    let e = _lim.get(k);
    if (!e || t > e.exp) { e = { n: 0, exp: t + ventanaMs }; _lim.set(k, e); }
    if (++e.n > max) return res.status(429).json({ error: 'Demasiados intentos. Espera un momento e inténtalo de nuevo.' });
    next();
  };
}
setInterval(() => { const t = Date.now(); for (const [k, v] of _lim) if (t > v.exp) _lim.delete(k); }, 60000);
// Frena la fuerza bruta contra el panel admin (por IP real del proxy).
app.use('/admin', limitar(300, 60000));
// Fotos: se guardan en disco y se sirven en /fotos/xxx.jpg
fs.mkdirSync('fotos', { recursive: true });
app.use('/fotos', express.static(path.join(__dirname, 'fotos')));
const subir = multer({ dest: 'fotos/', limits: { fileSize: 5 * 1024 * 1024 } });
const server = http.createServer(app);
const io = new Server(server, { cors: { origin: '*' } });

// Versión de token del usuario (para poder revocar sesiones).
function versionToken(uid) {
  try {
    const r = db.prepare('SELECT COALESCE(token_version,0) AS v FROM users WHERE id=?').get(uid)
      || db.prepare('SELECT COALESCE(token_version,0) AS v FROM drivers WHERE id=?').get(uid);
    return r ? r.v : 0;
  } catch (_) { return 0; }
}
function token(uid, rol) { return jwt.sign({ uid, rol, tv: versionToken(uid) }, JWT_SECRET, { expiresIn: '30d' }); }
function auth(req, res, next) {
  const h = req.headers.authorization || '';
  const t = h.startsWith('Bearer ') ? h.slice(7) : null;
  if (!t) return res.status(401).json({ error: 'sin token' });
  try {
    const p = jwt.verify(t, JWT_SECRET);
    // Si se revocó la sesión (token_version cambió), el token deja de valer.
    if ((p.tv || 0) !== versionToken(p.uid)) return res.status(401).json({ error: 'sesión cerrada, vuelve a entrar' });
    req.u = p; next();
  } catch { return res.status(401).json({ error: 'token malo' }); }
}
const normTel = (t) => String(t || '').replace(/[\s\-().]/g, '');

// Nombre válido: solo letras (con acentos/ñ), espacios, ' . - ; sin números.
// Debe tener al menos 2 letras.
const nombreValido = (n) => {
  const s = String(n || '').trim();
  if (!s) return false;
  if (!/^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ' .-]+$/.test(s)) return false;
  return (s.match(/[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]/g) || []).length >= 2;
};

// Guarda un archivo subido en /fotos y devuelve su URL pública.
// Comprueba que el archivo sea realmente una imagen leyendo sus "magic bytes".
function tipoImagenReal(ruta) {
  try {
    const fd = fs.openSync(ruta, 'r');
    const b = Buffer.alloc(12);
    fs.readSync(fd, b, 0, 12, 0);
    fs.closeSync(fd);
    if (b[0] === 0xFF && b[1] === 0xD8 && b[2] === 0xFF) return 'jpg';
    if (b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4E && b[3] === 0x47) return 'png';
    if (b.slice(0, 4).toString('ascii') === 'RIFF' && b.slice(8, 12).toString('ascii') === 'WEBP') return 'webp';
    return null;
  } catch (_) { return null; }
}

function guardarFoto(f) {
  if (!f) return null;
  const tipo = tipoImagenReal(f.path);
  if (!tipo) { try { fs.unlinkSync(f.path); } catch (_) {} return null; }
  const final = f.filename + '.' + tipo;
  fs.renameSync(f.path, path.join('fotos', final));
  return `/fotos/${final}`;
}

// Notificación a Telegram (choferes inscritos, etc.). No bloquea la respuesta.
function notifyTelegram(text) {
  if (!TELEGRAM_BOT_TOKEN || !TELEGRAM_CHAT_ID) return;
  fetch(`https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ chat_id: TELEGRAM_CHAT_ID, text }),
  }).catch(() => {});
}

// Auth teléfono Cuba: paso 1 pide código, paso 2 verifica (OTP en SQLite, sobrevive reinicios)
app.post('/auth/phone/pedir', limitar(5, 10 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  const code = String(crypto.randomInt(100000, 1000000));
  db.prepare('INSERT INTO otp(telefono,code,exp) VALUES(?,?,?) ON CONFLICT(telefono) DO UPDATE SET code=excluded.code,exp=excluded.exp')
    .run(telefono, code, Date.now() + 10 * 60 * 1000);
  console.log(`OTP ${telefono}: ${code}`);
  // En devolvemos el código solo si DEV_OTP=1 (para pruebas). En producción enviar por WhatsApp/SMS manual.
  const dev = process.env.DEV_OTP === '1' ? code : undefined;
  res.json({ ok: true, devCode: dev, msg: 'Código generado. Revisa WhatsApp.' });
});
app.post('/auth/phone/verificar', limitar(15, 10 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const { code, nombre, rol, carro, chapa } = req.body;
  const o = db.prepare('SELECT * FROM otp WHERE telefono=?').get(telefono);
  if (!o || o.code !== String(code || '').trim() || Date.now() > o.exp)
    return res.status(401).json({ error: 'código malo o vencido. Pide uno nuevo.' });
  db.prepare('DELETE FROM otp WHERE telefono=?').run(telefono);
  // Registra la verificación también en la tabla `otps` (usada por telefonoVerificado).
  db.prepare('INSERT INTO otps(telefono,codigo,expira,verificado,creado) VALUES(?,?,?,1,?) ON CONFLICT(telefono) DO UPDATE SET verificado=1,expira=excluded.expira')
    .run(telefono, o.code, Date.now() + 60 * 60 * 1000, Date.now());
  const uid = 't_' + telefono.replace(/\D/g, '');
  if (rol === 'chofer') {
    db.prepare(`INSERT INTO users(id,nombre,email,foto,telefono,rol,creado) VALUES(?,?,null,null,?,'chofer',?)
      ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,telefono=excluded.telefono`).run(uid, nombre || telefono, telefono, Date.now());
    db.prepare(`INSERT INTO drivers(id,nombre,telefono,carro,chapa,aprobado,online,actualizado) VALUES(?,?,?,?,?,0,0,?)
      ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,carro=excluded.carro,chapa=excluded.chapa`).run(uid, nombre || telefono, telefono, carro || '', chapa || '', Date.now());
    const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(uid);
    return res.json({ token: token(uid, 'chofer'), aprobado: !!d.aprobado, uid });
  }
  db.prepare(`INSERT INTO users(id,nombre,telefono,rol,creado) VALUES(?,?,?,'cliente',?) ON CONFLICT(id) DO NOTHING`).run(uid, nombre || telefono, telefono, Date.now());
  res.json({ token: token(uid, 'cliente'), uid });
});

// Salud
app.get('/salud', (req, res) => res.json({ ok: true, hora: Date.now() }));
app.get('/admin', (req, res) => res.sendFile(__dirname + '/admin.html'));

// Descarga de la app de administración (protegida por la clave del panel).
// No está enlazada en el sitio público.
app.get('/admin/apk', (req, res) => {
  const k = req.query.clave || req.headers['x-admin'];
  if (k !== (process.env.ADMIN_KEY || 'admin123')) return res.status(403).send('No autorizado');
  res.sendFile(__dirname + '/taxixpress-admin.apk');
});
// Descarga de la app de operadores (se comparte solo con los operadores).
app.get('/operadores/apk', (req, res) => {
  res.sendFile(__dirname + '/taxixpress-operadores.apk');
});
// Descarga de la app pasarela SMS (para el tablet de la pasarela).
app.get('/smsgw/apk', (req, res) => {
  res.sendFile(__dirname + '/taxixpress-smsgw.apk');
});
app.get('/tarifas', (req, res) => {
  const b = db.prepare("SELECT valor FROM config WHERE clave='base'").get().valor;
  const p = db.prepare("SELECT valor FROM config WHERE clave='precioKm'").get().valor;
  const rr = db.prepare("SELECT valor FROM config WHERE clave='lluvia_recargo'").get();
  let tipos = [];
  try { tipos = JSON.parse(db.prepare("SELECT valor FROM config WHERE clave='tarifas_tipos'").get().valor); } catch (_) {}
  res.json({ base: Number(b), precioKm: Number(p), tipos: Array.isArray(tipos) ? tipos : [],
    lluvia: !!lluviaAhora, recargoLluvia: Number(rr ? rr.valor : 350) || 0 });
});

// Tarifas fijas (aeropuerto, interprovincial). Público: la app las lista.
app.get('/tarifas-fijas', (req, res) => {
  const rows = db.prepare('SELECT * FROM tarifas_fijas WHERE activa=1 ORDER BY orden ASC, id ASC').all();
  res.json(rows);
});

// ==================== FAVORITOS (del cliente) ====================
app.get('/favoritos', auth, (req, res) => {
  const rows = db.prepare('SELECT * FROM favoritos WHERE userId=? ORDER BY creado ASC').all(req.u.uid);
  res.json(rows);
});

app.post('/favoritos', auth, (req, res) => {
  const { nombre, lat, lng, direccion } = req.body || {};
  if (!nombre || lat == null || lng == null) return res.status(400).json({ error: 'faltan datos' });
  const n = String(nombre).trim().slice(0, 40);
  const r = db.prepare('INSERT INTO favoritos(userId,nombre,lat,lng,direccion,creado) VALUES(?,?,?,?,?,?)')
    .run(req.u.uid, n, Number(lat), Number(lng), String(direccion || '').trim(), Date.now());
  res.json({ ok: true, id: r.lastInsertRowid });
});

app.post('/favoritos/:id/eliminar', auth, (req, res) => {
  db.prepare('DELETE FROM favoritos WHERE id=? AND userId=?').run(req.params.id, req.u.uid);
  res.json({ ok: true });
});

// Versión publicada de cada app (público). La app lo consulta al abrir.
function cfg(clave, def = '') {
  const r = db.prepare('SELECT valor FROM config WHERE clave=?').get(clave);
  return r ? r.valor : def;
}
app.get('/version/:app', (req, res) => {
  const app = ['chofer', 'admin'].includes(req.params.app) ? req.params.app : 'cliente';
  let novedades = [];
  try { novedades = JSON.parse(cfg('novedades_' + app, '[]')); } catch (_) {}
  const urlDef = app === 'admin' ? 'https://taxixpress.solution-webs.com/api/admin/apk' : '';
  res.json({
    version: cfg('version_' + app, '1.0.0'),
    url: cfg('url_' + app, urlDef),
    obligatoria: cfg('obligatoria_' + app, '1') === '1',
    novedades: Array.isArray(novedades) ? novedades : [],
  });
});

// ---- Buscador de lugares (geocodificación) con caché ----
// Usa Photon (komoot) y cae a Nominatim. Se hace desde el servidor para
// evitar los límites del servidor público desde cada teléfono.
const _cacheBuscar = new Map();
const _UA = { 'User-Agent': 'TaxiXpress/1.0 (cu.taxixpress)' };

function nombreLugar(p) {
  const partes = [p.name, p.street, p.district, p.locality, p.city, p.state, p.country]
    .map((x) => (x == null ? '' : String(x).trim()))
    .filter((x) => x.length > 0);
  const vistos = [];
  for (const x of partes) if (!vistos.includes(x)) vistos.push(x);
  return vistos.slice(0, 3).join(', ');
}

// Caché de geocodificación inversa (por rejilla de ~11 m, 1 día).
const _cacheReversa = new Map();
const _claveGeo = (lat, lng) => lat.toFixed(4) + ',' + lng.toFixed(4);

// fetch con timeout real (aborta la conexión para no quedarnos esperando).
function fetchT(url, ms) {
  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), ms);
  return fetch(url, { headers: _UA, signal: ctrl.signal }).finally(() => clearTimeout(t));
}

// Devuelve el primer resultado NO vacío de una lista de promesas (o '' si todas fallan).
function primeroNoVacio(proms) {
  const vacio = (v) => v == null || v === '' || (Array.isArray(v) && v.length === 0);
  return new Promise((resolve) => {
    let pend = proms.length;
    let listo = false;
    const fin = (v) => {
      if (listo) return;
      if (!vacio(v)) { listo = true; resolve(v); }
      else if (--pend === 0) resolve('');
    };
    for (const p of proms) p.then(fin).catch(() => fin(''));
  });
}

// ---- Recargo por lluvia (automático, vía Open-Meteo) ----
// El servidor consulta el clima de la ciudad cada 10 min y activa el recargo
// solo mientras está lloviendo. No depende de ningún interruptor manual.
let lluviaAhora = false;   // ¿llueve en la ciudad ahora mismo?
let lluviaChequeo = 0;     // cuándo se consultó por última vez
function esCodigoLluvia(code, prec) {
  if (code >= 51 && code <= 67) return true;   // llovizna / lluvia
  if (code >= 80 && code <= 82) return true;   // chubascos
  if (code >= 95) return true;                 // tormenta
  return prec > 0;                             // cualquier precipitación
}
async function consultarLluvia() {
  try {
    if (cfg('lluvia_activo', '1') !== '1') { lluviaAhora = false; return; }
    const lat = cfg('lluvia_lat', '23.1136');
    const lng = cfg('lluvia_lng', '-82.3666');
    const r = await fetchT(`https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lng}&current=precipitation,weather_code`, 9000);
    if (!r.ok) return;
    const j = await r.json();
    const c = (j && j.current) || {};
    lluviaAhora = esCodigoLluvia(Number(c.weather_code) || 0, Number(c.precipitation) || 0);
    lluviaChequeo = Date.now();
  } catch (_) {}
}
consultarLluvia();
setInterval(consultarLluvia, 10 * 60 * 1000); // cada 10 minutos

app.get('/buscar', async (req, res) => {
  const q = String(req.query.q || '').trim();
  if (q.length < 3) return res.json([]);
  const clave = q.toLowerCase();
  const c = _cacheBuscar.get(clave);
  if (c && Date.now() - c.t < 30 * 60 * 1000) return res.json(c.v);

  // Photon y Nominatim EN PARALELO: devuelve lo primero que llegue con datos.
  const photon = (async () => {
    try {
      const r = await fetchT(
        `https://photon.komoot.io/api/?q=${encodeURIComponent(q)}&limit=10&lat=${REGION_LAT}&lon=${REGION_LNG}`, 8000);
      if (!r.ok) return [];
      const j = await r.json();
      const out = [];
      for (const f of (j.features || [])) {
        const p = f.properties || {};
        if (String(p.countrycode || '').toUpperCase() !== 'CU') continue;
        const co = (f.geometry || {}).coordinates || [];
        if (co.length < 2) continue;
        const nombre = nombreLugar(p);
        if (!nombre) continue;
        out.push({ nombre, lat: co[1], lng: co[0] });
      }
      return out;
    } catch (_) { return []; }
  })();

  const nominatim = (async () => {
    try {
      const r = await fetchT(
        `https://nominatim.openstreetmap.org/search?format=jsonv2&q=${encodeURIComponent(q)}&countrycodes=cu&limit=8&addressdetails=1&accept-language=es`, 9000);
      if (!r.ok) return [];
      const lista = await r.json();
      return lista.map((e) => ({
        nombre: String(e.display_name || '').split(',').slice(0, 3).join(',').trim(),
        lat: parseFloat(e.lat),
        lng: parseFloat(e.lon),
      })).filter((x) => x.nombre && !isNaN(x.lat) && !isNaN(x.lng));
    } catch (_) { return []; }
  })();

  const out = await primeroNoVacio([photon, nominatim]);
  const lista = Array.isArray(out) ? out : [];
  if (lista.length > 0) _cacheBuscar.set(clave, { t: Date.now(), v: lista });
  res.json(lista);
});

app.get('/reversa', async (req, res) => {
  const lat = parseFloat(req.query.lat);
  const lng = parseFloat(req.query.lng);
  if (isNaN(lat) || isNaN(lng)) return res.json({ nombre: '' });

  const k = 'r_' + _claveGeo(lat, lng);
  const c = _cacheReversa.get(k);
  if (c && Date.now() - c.t < 24 * 60 * 60 * 1000) return res.json({ nombre: c.v });

  // Photon y Nominatim EN PARALELO: la primera respuesta con nombre gana.
  const photon = (async () => {
    try {
      const r = await fetchT(`https://photon.komoot.io/reverse?lat=${lat}&lon=${lng}&limit=1`, 7000);
      if (!r.ok) return '';
      const j = await r.json();
      const f = (j.features || [])[0];
      return (f && f.properties) ? nombreLugar(f.properties) : '';
    } catch (_) { return ''; }
  })();

  const nominatim = (async () => {
    try {
      const r = await fetchT(
        `https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${lat}&lon=${lng}&zoom=16&addressdetails=1&accept-language=es`, 9000);
      if (!r.ok) return '';
      const j = await r.json();
      const a = j.address || {};
      const partes = [a.road, a.suburb, a.city || a.town || a.village || a.state].filter(Boolean);
      return partes.slice(0, 3).join(', ');
    } catch (_) { return ''; }
  })();

  const nombre = await primeroNoVacio([photon, nominatim]);
  if (nombre) _cacheReversa.set(k, { t: Date.now(), v: nombre });
  res.json({ nombre: nombre || '' });
});

// Auth Google: verifica idToken con Google, crea user/driver
app.post('/auth/google', async (req, res) => {
  try {
    const { idToken, rol, carro, chapa, telefono, nombre } = req.body;
    if (!idToken) return res.status(400).json({ error: 'falta idToken' });
    const ticket = await client.verifyIdToken({ idToken, audience: GOOGLE_CLIENT_ID });
    const p = ticket.getPayload();
    const uid = 'g_' + p.sub;
    const email = p.email, foto = p.picture, nom = nombre || p.name;
    if (rol === 'chofer') {
      db.prepare(`INSERT INTO users(id,nombre,email,foto,telefono,rol,creado) VALUES(?,?,?,?,?,'chofer',?)
        ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,email=excluded.email,foto=excluded.foto,telefono=excluded.telefono`)
        .run(uid, nom, email, foto, telefono || '');
      db.prepare(`INSERT INTO drivers(id,nombre,email,foto,carro,chapa,telefono,aprobado,online,actualizado) VALUES(?,?,?,?,?,?,?,0,0,?)
        ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,carro=excluded.carro,chapa=excluded.chapa,telefono=excluded.telefono,actualizado=excluded.actualizado`)
        .run(uid, nom, email, foto, carro || '', chapa || '', telefono || '', Date.now());
      const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(uid);
      return res.json({ token: token(uid, 'chofer'), aprobado: !!d.aprobado, uid });
    } else {
      db.prepare(`INSERT INTO users(id,nombre,email,foto,telefono,rol,creado) VALUES(?,?,?,?,?,'cliente',?)
        ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,email=excluded.email,foto=excluded.foto`)
        .run(uid, nom, email, foto, telefono || '', Date.now());
      return res.json({ token: token(uid, 'cliente'), uid });
    }
  } catch (e) { return res.status(401).json({ error: 'google invalido: ' + e.message }); }
});

// Entrada cliente SIN código: solo nombre + teléfono (+ foto opcional después)
app.post('/auth/cliente', limitar(20, 60 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const nombreRaw = String(req.body.nombre || '').trim();
  const nombre = nombreValido(nombreRaw) ? nombreRaw : 'Cliente';
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  // Exigir teléfono verificado por SMS cuando el interruptor esté encendido
  // (así no se corta el acceso a las apps viejas mientras se publica la nueva).
  if (cfg('requiere_otp_cliente', '0') === '1' && !telefonoVerificado(telefono))
    return res.status(401).json({ error: 'Verifica tu teléfono con el código SMS antes de entrar.', requiere_otp: true });
  const uid = 't_' + telefono.replace(/\D/g, '');
  db.prepare(`INSERT INTO users(id,nombre,telefono,rol,creado) VALUES(?,?,?,'cliente',?)
    ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,telefono=excluded.telefono`)
    .run(uid, nombre, telefono, Date.now());
  res.json({ token: token(uid, 'cliente'), uid });
});

// Registro de cliente (una sola vez): nombre + teléfono + contraseña.
// El teléfono debe estar verificado por el código SMS.
app.post('/auth/cliente/registro', limitar(10, 60 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const nombre = String(req.body.nombre || '').trim();
  const clave = String(req.body.clave || '');
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  if (telefono.startsWith('+53') && !/^\+53\d{8}$/.test(telefono))
    return res.status(400).json({ error: 'Teléfono incompleto: deben ser 8 dígitos después de +53.' });
  if (!nombreValido(nombre)) return res.status(400).json({ error: 'Escribe tu nombre real: solo letras, sin números.' });
  if (clave.length < 6) return res.status(400).json({ error: 'La contraseña debe tener al menos 6 caracteres' });
  if (cfg('requiere_otp_cliente', '0') === '1' && !telefonoVerificado(telefono))
    return res.status(401).json({ error: 'Verifica tu teléfono con el código SMS antes de registrarte.', requiere_otp: true });
  const uid = 't_' + telefono.replace(/\D/g, '');
  const existente = db.prepare('SELECT id, clave_hash FROM users WHERE id=?').get(uid);
  if (existente && existente.clave_hash)
    return res.status(409).json({ error: 'Ya tienes una cuenta con ese teléfono. Entra con tu contraseña.' });
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(clave, salt, 32).toString('hex');
  db.prepare(`INSERT INTO users(id,nombre,telefono,rol,clave_hash,clave_salt,creado) VALUES(?,?,?,'cliente',?,?,?)
    ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre, telefono=excluded.telefono, clave_hash=excluded.clave_hash, clave_salt=excluded.clave_salt`)
    .run(uid, nombre, telefono, hash, salt, Date.now());
  res.json({ token: token(uid, 'cliente'), uid });
});

// Entrada de cliente: teléfono + contraseña (sin código SMS, ya está registrado).
app.post('/auth/cliente/login', limitar(10, 10 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const clave = String(req.body.clave || '');
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  const uid = 't_' + telefono.replace(/\D/g, '');
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(uid);
  if (!u) return res.status(404).json({ error: 'No tienes cuenta con ese teléfono. Regístrate primero.' });
  if (!u.clave_hash || !u.clave_salt)
    return res.status(401).json({ error: 'Tu cuenta no tiene contraseña todavía. Regístrate de nuevo para crearla.' });
  const h = crypto.scryptSync(clave, u.clave_salt, 32).toString('hex');
  if (h !== u.clave_hash) return res.status(401).json({ error: 'contraseña incorrecta' });
  res.json({ token: token(uid, 'cliente'), uid });
});

// ¿Ese teléfono ya tiene cuenta de cliente? (para avisar antes de mandar el SMS)
app.get('/auth/cliente/existe', limitar(30, 60 * 60 * 1000, (r) => normTel(r.query && r.query.telefono)), (req, res) => {
  const telefono = normTel(req.query.telefono);
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  const uid = 't_' + telefono.replace(/\D/g, '');
  const u = db.prepare('SELECT clave_hash FROM users WHERE id=?').get(uid);
  res.json({ existe: !!u, tiene_clave: !!(u && u.clave_hash) });
});

// Restablece la contraseña de un cliente (exige el teléfono verificado por SMS).
app.post('/auth/cliente/reset', limitar(10, 60 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const clave = String(req.body.clave || '');
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  if (clave.length < 6) return res.status(400).json({ error: 'La contraseña debe tener al menos 6 caracteres' });
  if (cfg('requiere_otp_cliente', '0') === '1' && !telefonoVerificado(telefono))
    return res.status(401).json({ error: 'Verifica tu teléfono con el código SMS antes de cambiar la contraseña.', requiere_otp: true });
  const uid = 't_' + telefono.replace(/\D/g, '');
  const u = db.prepare('SELECT id FROM users WHERE id=?').get(uid);
  if (!u) return res.status(404).json({ error: 'No tienes cuenta con ese teléfono. Regístrate primero.' });
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(clave, salt, 32).toString('hex');
  // Cambiar la contraseña cierra las sesiones abiertas en otros dispositivos.
  db.prepare('UPDATE users SET clave_hash=?, clave_salt=?, token_version=COALESCE(token_version,0)+1 WHERE id=?').run(hash, salt, uid);
  res.json({ token: token(uid, 'cliente'), uid });
});

// Solicitud de chofer: datos + foto perfil + licencia (frente/atrás) + vehículo
const fotosChofer = subir.fields([
  { name: 'foto_perfil', maxCount: 1 },
  { name: 'foto_carro', maxCount: 1 },
  { name: 'licencia_frente', maxCount: 1 },
  { name: 'licencia_atras', maxCount: 1 },
  { name: 'foto_matricula', maxCount: 1 },
]);
// ---- Verificación de teléfono por SMS ----
// Usa la PASARELA propia (tu SIM) si está activada; si no, TrustID.
app.post('/otp/enviar', limitar(5, 15 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), async (req, res) => {
  const telefono = normTel(req.body.telefono);
  if (!telefono) return res.status(400).json({ error: 'teléfono inválido' });
  console.log('[OTP]', telefono, 'ip=' + (req.headers['x-real-ip'] || req.socket.remoteAddress), 'ua=' + (req.headers['user-agent'] || ''));
  // Si ya se pidió un código hace menos de 60 s, NO encolamos otro SMS
  // (evita el doble envío cuando el usuario toca dos veces o reintenta).
  const previo = db.prepare('SELECT creado FROM otps WHERE telefono=?').get(telefono);
  if (previo && Date.now() - previo.creado < 60 * 1000) {
    return res.json({ ok: true, via: 'reciente' });
  }
  const codigo = String(crypto.randomInt(100000, 1000000));
  const expira = Date.now() + 5 * 60 * 1000;
  db.prepare(`INSERT INTO otps(telefono,codigo,expira,verificado,creado) VALUES(?,?,?,0,?)
    ON CONFLICT(telefono) DO UPDATE SET codigo=excluded.codigo, expira=excluded.expira, verificado=0, creado=excluded.creado`)
    .run(telefono, codigo, expira, Date.now());
  let texto = `Bienvenido a TaxiXpress. Tu codigo es ${codigo}. No lo compartas con nadie.`;
  // SMS Retriever: si la app manda su hash (11 caracteres), se agrega al final
  // para que el sistema rellene el código automáticamente.
  const hash = String((req.body && req.body.hash) || '').trim();
  if (/^[A-Za-z0-9+/]{11}$/.test(hash)) texto += '\n' + hash;
  // 1) Pasarela propia (tu SIM): encola el SMS.
  if (cfg('sms_gateway', '0') === '1') {
    db.prepare('INSERT INTO sms_cola(telefono,texto,estado,creado) VALUES(?,?,?,?)')
      .run(telefono, texto, 'pendiente', Date.now());
    despertarPasarela();
    return res.json({ ok: true, via: 'gateway' });
  }
  // 2) TrustID (proveedor externo).
  const key = process.env.TRUSTID_API_KEY || '';
  if (!key) return res.status(500).json({ error: 'SMS no configurado' });
  try {
    const r = await fetch('https://trustid.cu/api-v1', {
      method: 'POST',
      headers: { 'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json' },
      body: JSON.stringify({ to: telefono.replace(/\D/g, ''), text: texto }),
    });
    const j = await r.json().catch(() => ({}));
    if (!r.ok || j.status === 'error') return res.status(502).json({ error: j.message || 'no se pudo enviar el SMS' });
    res.json({ ok: true, via: 'trustid' });
  } catch (e) {
    res.status(502).json({ error: 'no se pudo enviar el SMS' });
  }
});
app.post('/otp/verificar', limitar(15, 10 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const codigo = String(req.body.codigo || '').trim();
  if (!telefono || !codigo) return res.status(400).json({ error: 'faltan datos' });
  const o = db.prepare('SELECT * FROM otps WHERE telefono=?').get(telefono);
  if (!o || o.codigo !== codigo) return res.status(400).json({ error: 'código incorrecto' });
  if (Date.now() > o.expira) return res.status(400).json({ error: 'el código expiró, pide otro' });
  db.prepare('UPDATE otps SET verificado=1 WHERE telefono=?').run(telefono);
  res.json({ ok: true });
});

// ---- Pasarela SMS propia (la app en tu tablet con tu SIM) ----
// Clave de la pasarela (se configura en el admin y en la app).
function esGateway(req) {
  const k = cfg('smsgw_key', '') || '';
  return k && String(req.get('x-gw-key') || '') === k;
}
// Long-poll: la pasarela deja la petición ABIERTA y el servidor responde al
// instante cuando hay un SMS nuevo (o al vencer el tiempo). Baja muchísimo el
// consumo de internet frente al sondeo cada 3 s, sin perder velocidad.
let esperandoPasarela = [];
function despertarPasarela() {
  const copia = esperandoPasarela; esperandoPasarela = [];
  for (const e of copia) { clearTimeout(e.timer); try { e.entregar(); } catch (_) {} }
}
app.get('/gateway/sms/pendientes', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const esperar = Math.max(0, Math.min(Number(req.query.wait) || 0, 55));
  const entregar = () => {
    if (res.headersSent) return;
    // Reintenta los que llevan >60 s en 'enviando' (máx 3 intentos).
    db.prepare(`UPDATE sms_cola SET estado='pendiente'
      WHERE estado='enviando' AND enviado IS NOT NULL AND enviado < ? AND COALESCE(intentos,0) < 3`)
      .run(Date.now() - 60 * 1000);
    const rows = db.prepare("SELECT id,telefono,texto FROM sms_cola WHERE estado='pendiente' ORDER BY creado ASC LIMIT 20").all();
    const ids = rows.map((r) => r.id);
    if (ids.length) {
      db.prepare(`UPDATE sms_cola SET estado='enviando', enviado=?, intentos=COALESCE(intentos,0)+1
        WHERE id IN (${ids.map(() => '?').join(',')})`).run(Date.now(), ...ids);
    }
    res.json(rows);
  };
  const hay = db.prepare("SELECT 1 FROM sms_cola WHERE estado='pendiente' LIMIT 1").get()
    || db.prepare("SELECT 1 FROM sms_cola WHERE estado='enviando' AND enviado IS NOT NULL AND enviado < ? AND COALESCE(intentos,0) < 3 LIMIT 1").get(Date.now() - 60 * 1000);
  if (hay || esperar <= 0) return entregar();
  const entry = { entregar };
  entry.timer = setTimeout(() => {
    esperandoPasarela = esperandoPasarela.filter((e) => e !== entry);
    entregar();
  }, esperar * 1000);
  esperandoPasarela.push(entry);
});
app.post('/gateway/sms/resultado', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const { id, ok } = req.body || {};
  if (!id) return res.status(400).json({ error: 'falta id' });
  db.prepare("UPDATE sms_cola SET estado=?, enviado=? WHERE id=?")
    .run(ok ? 'enviado' : 'fallido', Date.now(), id);
  res.json({ ok: true });
});

// Estado de los avisos de recarga (para que la app de recargas muestre si ya
// se acreditaron). Solo la pasarela.
app.get('/gateway/recargas-estado', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const ids = String(req.query.ids || '').split(',').map((x) => Number(x)).filter((x) => x > 0).slice(0, 50);
  if (!ids.length) return res.json([]);
  const rows = db.prepare(`SELECT id, telefono, monto, estado, motivo FROM recargas_sms WHERE id IN (${ids.map(() => '?').join(',')})`).all(...ids);
  res.json(rows);
});

// Historial de avisos de recarga (para la app de recargas).
app.get('/gateway/recargas-historial', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const rows = db.prepare("SELECT id, telefono, monto, estado, motivo, creado FROM recargas_sms ORDER BY creado DESC LIMIT 200").all();
  res.json(rows);
});

// Recargas manuales pendientes de aprobar (clientes y choferes).
app.get('/gateway/recargas-pendientes', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const out = [];
  for (const r of db.prepare("SELECT r.id, r.monto, r.creado, u.nombre as quien FROM recargas_clientes r LEFT JOIN users u ON u.id=r.userId WHERE r.estado='pendiente' ORDER BY r.creado DESC LIMIT 100").all())
    out.push({ tipo: 'cliente', id: r.id, monto: r.monto, quien: r.quien || '', creado: r.creado });
  for (const r of db.prepare("SELECT r.id, r.monto, r.creado, d.nombre as quien FROM recargas r LEFT JOIN drivers d ON d.id=r.driverId WHERE r.estado='pendiente' ORDER BY r.creado DESC LIMIT 100").all())
    out.push({ tipo: 'chofer', id: r.id, monto: r.monto, quien: r.quien || '', creado: r.creado });
  out.sort((a, b) => b.creado - a.creado);
  res.json(out);
});

app.post('/gateway/recarga-aprobar', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const tipo = String(req.body.tipo || ''); const id = req.body.id;
  if (tipo === 'cliente') {
    const r = db.prepare('SELECT * FROM recargas_clientes WHERE id=?').get(id);
    if (!r || r.estado !== 'pendiente') return res.status(409).json({ error: 'ya fue resuelta' });
    db.prepare('UPDATE users SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(Number(r.monto) || 0, r.userId);
    db.prepare("UPDATE recargas_clientes SET estado='aprobada', resuelto=? WHERE id=?").run(Date.now(), id);
  } else if (tipo === 'chofer') {
    const r = db.prepare('SELECT * FROM recargas WHERE id=?').get(id);
    if (!r || r.estado !== 'pendiente') return res.status(409).json({ error: 'ya fue resuelta' });
    db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(Number(r.monto) || 0, r.driverId);
    db.prepare("UPDATE recargas SET estado='aprobada', resuelto=? WHERE id=?").run(Date.now(), id);
  } else return res.status(400).json({ error: 'tipo inválido' });
  res.json({ ok: true });
});

app.post('/gateway/recarga-rechazar', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const tipo = String(req.body.tipo || ''); const id = req.body.id;
  if (tipo === 'cliente') db.prepare("UPDATE recargas_clientes SET estado='rechazada', resuelto=? WHERE id=?").run(Date.now(), id);
  else if (tipo === 'chofer') db.prepare("UPDATE recargas SET estado='rechazada', resuelto=? WHERE id=?").run(Date.now(), id);
  res.json({ ok: true });
});

// ---- Recarga automática por SMS (Transfermóvil) ----
// La app "TaxiXpress Recargas" manda el TEXTO del SMS; aquí se aprueba o
// rechaza solo, comparando los datos con la cuenta y el teléfono.
// Formato esperado:
//   "El titular del telefono 5354138857 le ha realizado una transferencia a la
//    cuenta 9227959878773261 de 1000.00 CUP. Nro. Transaccion AY600RYDL9999. ..."
app.post('/recarga-sms', (req, res) => {
  if (!esGateway(req)) return res.status(403).json({ error: 'no autorizado' });
  const texto = String((req.body && req.body.texto) || '').trim();
  if (!texto) return res.status(400).json({ error: 'falta texto' });
  const remitente = String((req.body && req.body.remitente) || '').trim();
  const remitentePago = String(cfg('sms_remitente', 'PAGOxMOVIL')).trim();

  const mTel = texto.match(/titular del tel[eé]fono\s+(\d{6,})/i) || texto.match(/tel[eé]fono\s*:?\s*(\d{6,})/i);
  const mMonto = texto.match(/de\s+([\d.,]+)\s*CUP/i) || texto.match(/([\d.,]+)\s*CUP/i);
  const mTx = texto.match(/transacci[oó]n\s*:?\s*([A-Za-z0-9]+)/i);
  const mCta = texto.match(/cuenta\s+(\d{6,})/i);

  const telDigits = mTel ? mTel[1].replace(/\D/g, '') : '';
  const monto = mMonto ? parseFloat(mMonto[1].replace(/,/g, '')) : 0;
  const txid = mTx ? String(mTx[1]).toUpperCase() : null;
  const cuenta = mCta ? mCta[1].replace(/\D/g, '') : '';
  const cuentaDestino = String(cfg('pago_tarjeta', '')).replace(/\D/g, '');

  const registrarSms = (estado, motivo) => {
    try {
      const r = db.prepare('INSERT INTO recargas_sms(telefono,monto,txid,cuenta,estado,motivo,texto,remitente,creado) VALUES(?,?,?,?,?,?,?,?,?)')
        .run(telDigits, monto, txid, cuenta, estado, motivo, texto.slice(0, 300), remitente || null, Date.now());
      return r.lastInsertRowid;
    } catch (_) { return 0; }
  };

  // Solo procesar avisos de TRANSFERENCIA que vengan del remitente autorizado
  // (PAGOxMOVIL). El resto de SMS (ETECSA, planes, etc.) se ignora y se registra.
  if (!/transferencia/i.test(texto)) {
    registrarSms('ignorada', 'no es un aviso de transferencia');
    return res.json({ ok: false, ignorado: true, motivo: 'no es transferencia' });
  }
  if (remitentePago && remitente && remitente.toUpperCase().indexOf(remitentePago.toUpperCase()) < 0) {
    registrarSms('ignorada', 'remitente no autorizado: ' + remitente);
    return res.json({ ok: false, ignorado: true, motivo: 'remitente no autorizado' });
  }

  // La app NO acredita con el solo SMS: guarda el aviso y espera la solicitud
  // del cliente/chofer para casar (en cualquier orden).
  if (!(monto > 0)) { registrarSms('ignorada', 'sin monto'); return res.json({ ok: false, ignorado: true, motivo: 'sin monto' }); }
  if (cuentaDestino && cuenta && cuenta !== cuentaDestino) {
    registrarSms('ignorada', 'cuenta destino no coincide');
    return res.json({ ok: false, ignorado: true, motivo: 'cuenta no coincide' });
  }
  if (txid) {
    const dupC = db.prepare("SELECT id FROM recargas_clientes WHERE txid=? AND estado='aprobada'").get(txid);
    const dupD = db.prepare("SELECT id FROM recargas WHERE txid=? AND estado='aprobada'").get(txid);
    const dupS = db.prepare("SELECT id FROM recargas_sms WHERE txid=? AND estado IN ('recibido','usada')").get(txid);
    if (dupC || dupD || dupS) { registrarSms('duplicada', 'transacción ya registrada'); return res.json({ ok: true, duplicado: true }); }
  }
  const dry = !!(req.body && req.body.dry);
  if (dry) return res.json({ ok: true, recibido: true, dry: true, monto });
  const idSms = registrarSms('recibido', 'aviso de transferencia (esperando solicitud)');
  casarRecargas();
  res.json({ ok: true, recibido: true, monto, telDigits, id: idSms });
});

// Extrae el Nro. de transacción de un texto de comprobante.
function extraerTxid(texto) {
  const m = String(texto || '').match(/transacci[oó]n\s*:?\s*([A-Za-z0-9]+)/i);
  return m ? m[1].toUpperCase() : null;
}

// Casa avisos de transferencia recibidos con solicitudes pendientes (cliente o
// chofer) y acredita UNA sola vez, sin importar el orden en que lleguen.
function casarRecargas() {
  const sms = db.prepare("SELECT * FROM recargas_sms WHERE estado='recibido' ORDER BY creado ASC").all();
  for (const s of sms) {
    const monto = Number(s.monto) || 0;
    if (!(monto > 0)) continue;
    let req = null, tipo = null;
    // 1) por Nro. de transacción (lo más confiable)
    if (s.txid) {
      req = db.prepare("SELECT * FROM recargas_clientes WHERE estado='pendiente' AND txid=? LIMIT 1").get(s.txid);
      if (req) tipo = 'cliente';
      if (!req) { req = db.prepare("SELECT * FROM recargas WHERE estado='pendiente' AND txid=? LIMIT 1").get(s.txid); if (req) tipo = 'chofer'; }
    }
    // 2) por teléfono del remitente + monto
    if (!req && s.telefono) {
      req = db.prepare("SELECT * FROM recargas_clientes WHERE estado='pendiente' AND userId=? AND monto=? ORDER BY creado ASC LIMIT 1").get('t_' + s.telefono, monto);
      if (req) tipo = 'cliente';
      if (!req) { req = db.prepare("SELECT * FROM recargas WHERE estado='pendiente' AND driverId=? AND monto=? ORDER BY creado ASC LIMIT 1").get('t_' + s.telefono, monto); if (req) tipo = 'chofer'; }
    }
    if (!req) continue;
    const ahora = Date.now();
    if (tipo === 'cliente') {
      db.prepare('UPDATE users SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(monto, req.userId);
      db.prepare("UPDATE recargas_clientes SET estado='aprobada', via='sms', resuelto=? WHERE id=?").run(ahora, req.id);
    } else {
      db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(monto, req.driverId);
      db.prepare("UPDATE recargas SET estado='aprobada', via='sms', resuelto=? WHERE id=?").run(ahora, req.id);
    }
    db.prepare("UPDATE recargas_sms SET estado='usada', motivo=? WHERE id=?").run('casada y acreditada (' + tipo + ' +' + monto + ')', s.id);
  }
}

function telefonoVerificado(telefono, maxMs = 60 * 60 * 1000) {
  const o = db.prepare('SELECT verificado, creado FROM otps WHERE telefono=?').get(telefono);
  return !!(o && o.verificado && Date.now() - o.creado < maxMs);
}

app.post('/drivers/solicitud', fotosChofer, (req, res) => {
  const telefono = normTel(req.body.telefono);
  const nombre = String(req.body.nombre || '').trim();
  const marca = String(req.body.marca || '').trim();
  const modelo = String(req.body.modelo || '').trim();
  const color = String(req.body.color || '').trim();
  const chapa = String(req.body.chapa || '').trim();
  const clave = String(req.body.clave || '');
  const categoria = String(req.body.categoria || '').trim() || 'auto';
  if (!telefono)
    return res.status(400).json({ error: 'Falta el teléfono' });
  const uid = 't_' + telefono.replace(/\D/g, '');

  // ¿El chofer ya existe y fue rechazado con un campo específico?
  const ex = db.prepare('SELECT id, rechazado, rechazo_campo, nombre, marca, modelo, color, chapa, categoria FROM drivers WHERE id=?').get(uid);
  const soloCampo = (ex && ex.rechazado && ex.rechazo_campo) ? ex.rechazo_campo : null;

  if (soloCampo) {
    // Reenvío parcial: solo se exige el campo rechazado
    const archivosOk = {
      foto_perfil: () => !!pick('foto_perfil'),
      licencia_frente: () => !!pick('licencia_frente'),
      licencia_atras: () => !!pick('licencia_atras'),
      foto_carro: () => !!pick('foto_carro'),
      foto_matricula: () => !!pick('foto_matricula'),
    };
    const textosOk = {
      nombre: () => !!nombre && nombreValido(nombre),
      marca: () => !!marca,
      modelo: () => !!modelo,
      chapa: () => !!chapa,
      color: () => !!color,
    };
    const ok = archivosOk[soloCampo] ? archivosOk[soloCampo]() : (textosOk[soloCampo] ? textosOk[soloCampo]() : false);
    if (!ok) {
      const labels = { foto_perfil:'foto de perfil', licencia_frente:'licencia (frente)', licencia_atras:'licencia (atrás)', foto_carro:'foto del vehículo', foto_matricula:'foto de la matrícula', nombre:'nombre', marca:'marca', modelo:'modelo', chapa:'matrícula', color:'color' };
      return res.status(400).json({ error: `Debes corregir: ${labels[soloCampo] || soloCampo}` });
    }
  } else {
    // Registro completo o rechazo sin campo específico: validar todo
    if (!nombre || !marca || !modelo || !chapa || clave.length < 6)
      return res.status(400).json({ error: 'Completa todos los datos y una contraseña de al menos 6 caracteres' });
    if (!nombreValido(nombre)) return res.status(400).json({ error: 'Escribe tu nombre real: solo letras, sin números.' });
  }

  const lugar = (f) => {
    if (!f) return null;
    const ext = { 'image/jpeg': '.jpg', 'image/png': '.png', 'image/webp': '.webp' }[f.mimetype] || '.jpg';
    const final = f.filename + ext;
    fs.renameSync(f.path, path.join('fotos', final));
    return `/fotos/${final}`;
  };
  const pick = (n) => (req.files && req.files[n] ? lugar(req.files[n][0]) : null);
  const fp = pick('foto_perfil');
  const fc = pick('foto_carro');
  const lf = pick('licencia_frente');
  const la = pick('licencia_atras');
  const fm = pick('foto_matricula');

  // En reenvío parcial, los campos vacíos heredan los valores actuales
  const datos = soloCampo ? {
    nombre: nombre || ex.nombre,
    marca: marca || ex.marca,
    modelo: modelo || ex.modelo,
    color: color || ex.color,
    chapa: chapa || ex.chapa,
    categoria: categoria || ex.categoria || 'auto',
  } : { nombre, marca, modelo, color, chapa, categoria };
  const carro = `${datos.marca} ${datos.modelo}`.trim();

  let hash, salt;
  if (clave.length >= 6) {
    salt = crypto.randomBytes(16).toString('hex');
    hash = crypto.scryptSync(clave, salt, 32).toString('hex');
  }

  db.prepare(`INSERT INTO users(id,nombre,telefono,rol,creado) VALUES(?,?,?,'chofer',?)
    ON CONFLICT(id) DO UPDATE SET nombre=excluded.nombre,telefono=excluded.telefono`)
    .run(uid, datos.nombre, telefono, Date.now());

  if (!ex) {
    if (!hash) return res.status(400).json({ error: 'Falta la contraseña' });
    db.prepare(`INSERT INTO drivers(id,nombre,telefono,carro,chapa,marca,modelo,color,categoria,foto,foto_carro,licencia_frente,licencia_atras,foto_matricula,clave_hash,clave_salt,aprobado,online,actualizado)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,0,?)`)
      .run(uid, datos.nombre, telefono, carro, datos.chapa, datos.marca, datos.modelo, datos.color, datos.categoria, fp, fc, lf, la, fm, hash, salt, Date.now());
  } else {
    const campos = {
      nombre: datos.nombre, telefono, carro, chapa: datos.chapa,
      marca: datos.marca, modelo: datos.modelo, color: datos.color, categoria: datos.categoria,
      actualizado: Date.now(),
      rechazado: 0, motivo: null, rechazo_campo: null, aprobado: ex.aprobado,
    };
    if (hash) { campos.clave_hash = hash; campos.clave_salt = salt; }
    // En reenvío parcial solo se actualiza el campo corregido; en completo, todos los que vengan
    if (soloCampo) {
      if (soloCampo === 'foto_perfil' && fp) campos.foto = fp;
      else if (soloCampo === 'foto_carro' && fc) campos.foto_carro = fc;
      else if (soloCampo === 'licencia_frente' && lf) campos.licencia_frente = lf;
      else if (soloCampo === 'licencia_atras' && la) campos.licencia_atras = la;
      else if (soloCampo === 'foto_matricula' && fm) campos.foto_matricula = fm;
    } else {
      if (fp) campos.foto = fp;
      if (fc) campos.foto_carro = fc;
      if (lf) campos.licencia_frente = lf;
      if (la) campos.licencia_atras = la;
      if (fm) campos.foto_matricula = fm;
    }
    const cols = Object.keys(campos);
    db.prepare(`UPDATE drivers SET ${cols.map((c) => c + '=?').join(',')} WHERE id=?`)
      .run(...cols.map((c) => campos[c]), uid);
  }

  // Actualiza el vehículo de inscripción si ya existe
  if (ex) {
    db.prepare(`UPDATE vehiculos SET categoria=?, marca=?, modelo=?, color=?, chapa=? WHERE driverId=? AND activo=1`)
      .run(datos.categoria, datos.marca, datos.modelo, datos.color, datos.chapa, uid);
  } else {
    db.prepare(`INSERT INTO vehiculos(driverId,categoria,marca,modelo,color,chapa,foto,foto_matricula,foto_chofer,aprobado,rechazado,activo,creado)
      VALUES(?,?,?,?,?,?,?,?,?,1,0,1,?)`)
      .run(uid, datos.categoria, datos.marca, datos.modelo, datos.color, datos.chapa, fc, fm, fp, Date.now());
  }

  res.json({ ok: true, uid, token: token(uid, 'chofer'), msg: soloCampo ? 'Corrección enviada. Espera nueva revisión del admin.' : 'Solicitud enviada. Espera aprobación del admin.' });
  notifyTelegram(
    (soloCampo ? '🔧 Corrección de solicitud de chofer\n' : '🚕 Nueva solicitud de chofer\n') +
    `👤 ${datos.nombre}\n` +
    `📞 ${telefono}\n` +
    `🚗 ${datos.marca} ${datos.modelo} (${datos.categoria})\n` +
    `🔖 Chapa: ${datos.chapa}`);
});

// Entrada chofer: teléfono + contraseña (si la tiene)
app.post('/drivers/login', limitar(10, 10 * 60 * 1000, (r) => normTel(r.body && r.body.telefono)), (req, res) => {
  const telefono = normTel(req.body.telefono);
  const clave = String(req.body.clave || '');
  if (!telefono) return res.status(400).json({ error: 'falta telefono' });
  const uid = 't_' + telefono.replace(/\D/g, '');
  const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(uid);
  if (!d) return res.status(404).json({ error: 'no existe solicitud con ese teléfono. Regístrate primero.' });
  // Exigir contraseña SIEMPRE (antes, las cuentas sin clave entraban con solo el teléfono).
  if (!d.clave_hash || !d.clave_salt)
    return res.status(401).json({ error: 'Tu cuenta no tiene contraseña establecida. Contacta al administrador.' });
  const h = crypto.scryptSync(clave, d.clave_salt, 32).toString('hex');
  if (h !== d.clave_hash) return res.status(401).json({ error: 'contraseña incorrecta' });
  res.json({
    token: token(uid, 'chofer'), uid,
    aprobado: !!d.aprobado,
    rechazado: !!d.rechazado,
    motivo: d.motivo || '',
    rechazo_campo: d.rechazo_campo || '',
  });
});

// ---- Operadores de soporte ----
// Entrada de operador: usuario + contraseña.
app.post('/operadores/login', limitar(10, 10 * 60 * 1000, (r) => String((r.body && r.body.usuario) || '').toLowerCase()), (req, res) => {
  const usuario = String(req.body.usuario || '').trim().toLowerCase();
  const clave = String(req.body.clave || '');
  if (!usuario || !clave) return res.status(400).json({ error: 'faltan datos' });
  const u = db.prepare("SELECT * FROM users WHERE rol='operador' AND lower(usuario)=?").get(usuario);
  if (!u) return res.status(404).json({ error: 'operador no encontrado' });
  if (u.activo === 0) return res.status(403).json({ error: 'Tu cuenta está desactivada. Avisa al administrador.' });
  if (!u.clave_hash || !u.clave_salt) return res.status(401).json({ error: 'Tu cuenta no tiene contraseña. Avisa al administrador.' });
  const h = crypto.scryptSync(clave, u.clave_salt, 32).toString('hex');
  if (h !== u.clave_hash) return res.status(401).json({ error: 'contraseña incorrecta' });
  res.json({ token: token(u.id, 'operador'), nombre: u.nombre || usuario, uid: u.id });
});

// Version publicada de la app de operadores (la app la consulta al abrir).
app.get('/operadores/version', (req, res) => {
  let nov = [];
  try { nov = JSON.parse(cfg('novedades_operadores', '[]')); } catch (_) {}
  res.json({
    version: cfg('version_operadores', '1.0.0'),
    obligatoria: cfg('obligatoria_operadores', '1') === '1',
    novedades: Array.isArray(nov) ? nov : [],
  });
});

// ---- Soporte en línea (chat chofer <-> operadores) ----
// El chofer ve y contesta su conversación.
app.get('/soporte', auth, (req, res) => {
  const ms = db.prepare('SELECT id,de,operadorNombre,texto,leido,creado FROM mensajes WHERE driverId=? ORDER BY id ASC').all(req.u.uid);
  db.prepare("UPDATE mensajes SET leido=1 WHERE driverId=? AND de='operador'").run(req.u.uid);
  res.json(ms);
});
app.post('/soporte', auth, (req, res) => {
  const texto = String(req.body.texto || '').trim();
  if (!texto) return res.status(400).json({ error: 'Escribe un mensaje' });
  if (texto.length > 2000) return res.status(400).json({ error: 'El mensaje es muy largo' });
  db.prepare('INSERT INTO mensajes(driverId,de,texto,leido,creado) VALUES(?,?,?,0,?)')
    .run(req.u.uid, 'chofer', texto, Date.now());
  res.json({ ok: true });
});

// El operador ve la bandeja de conversaciones y responde.
app.get('/operadores/chats', auth, (req, res) => {
  if (req.u.rol !== 'operador') return res.status(403).json({ error: 'no operador' });
  const rows = db.prepare(`
    SELECT m.driverId AS driverId, d.nombre AS nombre, d.telefono AS telefono,
      (SELECT texto FROM mensajes WHERE driverId=m.driverId ORDER BY id DESC LIMIT 1) AS ultimo,
      (SELECT creado FROM mensajes WHERE driverId=m.driverId ORDER BY id DESC LIMIT 1) AS fecha,
      SUM(CASE WHEN m.de='chofer' AND m.leido=0 THEN 1 ELSE 0 END) AS no_leidos
    FROM mensajes m LEFT JOIN drivers d ON d.id=m.driverId
    GROUP BY m.driverId ORDER BY fecha DESC`).all();
  res.json(rows);
});
app.get('/operadores/chats/:driverId', auth, (req, res) => {
  if (req.u.rol !== 'operador') return res.status(403).json({ error: 'no operador' });
  const id = req.params.driverId;
  const ms = db.prepare('SELECT id,de,operadorNombre,texto,leido,creado FROM mensajes WHERE driverId=? ORDER BY id ASC').all(id);
  db.prepare("UPDATE mensajes SET leido=1 WHERE driverId=? AND de='chofer'").run(id);
  res.json(ms);
});
app.post('/operadores/chats/:driverId', auth, (req, res) => {
  if (req.u.rol !== 'operador') return res.status(403).json({ error: 'no operador' });
  const texto = String(req.body.texto || '').trim();
  if (!texto) return res.status(400).json({ error: 'Escribe un mensaje' });
  if (texto.length > 2000) return res.status(400).json({ error: 'El mensaje es muy largo' });
  const o = db.prepare('SELECT nombre FROM users WHERE id=?').get(req.u.uid);
  const nombre = (o && o.nombre) || 'Operador';
  db.prepare('INSERT INTO mensajes(driverId,de,operadorId,operadorNombre,texto,leido,creado) VALUES(?,?,?,?,?,0,?)')
    .run(req.params.driverId, 'operador', req.u.uid, nombre, texto, Date.now());
  res.json({ ok: true });
});

// Estado del chofer (pendiente / aprobado / rechazado). La app lo consulta
// para avisar al chofer aunque tenga la app cerrada.
app.get('/driver/estado', auth, (req, res) => {
  const d = db.prepare('SELECT nombre,categoria,aprobado,rechazado,motivo,rechazo_campo FROM drivers WHERE id=?').get(req.u.uid);
  if (!d) return res.status(404).json({ error: 'no existe' });
  res.json({
    nombre: d.nombre || '',
    categoria: d.categoria || '',
    aprobado: !!d.aprobado,
    rechazado: !!d.rechazado,
    motivo: d.motivo || '',
    rechazo_campo: d.rechazo_campo || '',
  });
});

// Datos completos del chofer (para pre-llenar el formulario al corregir un rechazo)
app.get('/driver/mis-datos', auth, (req, res) => {
  const d = db.prepare(`SELECT nombre,telefono,marca,modelo,color,chapa,categoria,foto,foto_carro,licencia_frente,licencia_atras,foto_matricula,aprobado,rechazado,motivo,rechazo_campo
    FROM drivers WHERE id=?`).get(req.u.uid);
  if (!d) return res.status(404).json({ error: 'no existe' });
  res.json(d);
});

// ==================== NOTIFICACIONES A CHOFERES ====================
// Admin envía un mensaje a todos los choferes.
app.post('/admin/notificacion', (req, res) => {
  if (!esAdmin(req, res)) return;
  const titulo = String(req.body.titulo || '').trim().slice(0, 80);
  const mensaje = String(req.body.mensaje || '').trim().slice(0, 500);
  if (!titulo && !mensaje) return res.status(400).json({ error: 'escribe un título o mensaje' });
  const r = db.prepare('INSERT INTO notificaciones(titulo,mensaje,creado) VALUES(?,?,?)').run(titulo, mensaje, Date.now());
  io.to('choferes').emit('nueva_notificacion', { id: r.lastInsertRowid, titulo, mensaje });
  res.json({ ok: true, id: r.lastInsertRowid });
});

// Admin: lista de notificaciones enviadas.
app.get('/admin/notificaciones', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare('SELECT * FROM notificaciones ORDER BY creado DESC LIMIT 100').all();
  res.json(rows);
});

// Admin: elimina una notificación (para todos).
app.post('/admin/notificacion/eliminar', (req, res) => {
  if (!esAdmin(req, res)) return;
  db.prepare('DELETE FROM notificaciones WHERE id=?').run(req.body.id);
  db.prepare('DELETE FROM notif_estado WHERE notifId=?').run(req.body.id);
  res.json({ ok: true });
});

// Chofer: notificaciones no borradas + cuántas sin leer.
app.get('/driver/notificaciones', auth, (req, res) => {
  const rows = db.prepare(`SELECT n.id, n.titulo, n.mensaje, n.creado, COALESCE(e.leida,0) as leida
    FROM notificaciones n LEFT JOIN notif_estado e ON e.notifId=n.id AND e.driverId=?
    WHERE COALESCE(e.borrada,0)=0 ORDER BY n.creado DESC LIMIT 100`).all(req.u.uid);
  res.json({ no_leidas: rows.filter((r) => !r.leida).length, notificaciones: rows });
});

app.post('/driver/notificacion/:id/leer', auth, (req, res) => {
  db.prepare('INSERT INTO notif_estado(notifId,driverId,leida) VALUES(?,?,1) ON CONFLICT(notifId,driverId) DO UPDATE SET leida=1').run(req.params.id, req.u.uid);
  res.json({ ok: true });
});
app.post('/driver/notificacion/:id/borrar', auth, (req, res) => {
  db.prepare('INSERT INTO notif_estado(notifId,driverId,leida,borrada) VALUES(?,?,1,1) ON CONFLICT(notifId,driverId) DO UPDATE SET borrada=1, leida=1').run(req.params.id, req.u.uid);
  res.json({ ok: true });
});

// Cliente crea viaje
// Distancia en km entre dos puntos (haversine).
function distKm(aLat, aLng, bLat, bLng) {
  const R = 6371, rad = (x) => x * Math.PI / 180;
  const dLat = rad(bLat - aLat), dLng = rad(bLng - aLng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(aLat)) * Math.cos(rad(bLat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

// Calcula km y precio OFICIALES en el servidor (no confía en lo que manda la app).
function calcularViaje(oLat, oLng, dLat, dLng, paradas, vehiculo, pago, kmCliente) {
  const pts = [{ lat: oLat, lng: oLng }];
  if (Array.isArray(paradas)) for (const p of paradas) if (p && p.lat != null && p.lng != null) pts.push({ lat: p.lat, lng: p.lng });
  pts.push({ lat: dLat, lng: dLng });
  let recto = 0;
  for (let i = 0; i < pts.length - 1; i++) recto += distKm(pts[i].lat, pts[i].lng, pts[i + 1].lat, pts[i + 1].lng);
  // Se respeta la distancia que manda la app si es >= la línea recta (una ruta
  // real nunca es menor); si viene manipulada, se usa el estimado recto*1.3.
  let km = Number(kmCliente) || 0;
  if (!(km > 0) || km < recto) km = recto * 1.3;
  let base = Number(cfg('base', '100')) || 100;
  let porKm = Number(cfg('precioKm', '250')) || 250;
  try {
    const tipos = JSON.parse(cfg('tarifas_tipos', '[]'));
    const t = (Array.isArray(tipos) ? tipos : []).find((x) => x && x.id === (vehiculo || 'auto'));
    if (t) { base = Number(t.base) || 0; porKm = Number(t.km) || 0; }
  } catch (_) {}
  let precio = base + km * porKm;
  if (pago === 'transferencia') precio *= 1.10;
  // Recargo por lluvia (automático, vía Open-Meteo).
  let recargoLluvia = 0;
  if (lluviaAhora) recargoLluvia = Number(cfg('lluvia_recargo', '350')) || 0;
  precio += recargoLluvia;
  return { km, base, porKm, recargo: pago === 'transferencia' ? 0.10 : 0, recargoLluvia, precio: Math.round(precio) };
}

app.post('/trips', auth, (req, res) => {
  const { oLat, oLng, dLat, dLng, km, vehiculo, pago, oDireccion, dDireccion,
    pasajeros, mascotas, equipaje, paradas } = req.body;
  if (oLat == null || dLat == null) return res.status(400).json({ error: 'faltan coords' });
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.u.uid);
  const CATS = ['moto', 'triciclo', 'auto', 'confort'];
  const veh = CATS.includes(String(vehiculo)) ? String(vehiculo) : 'auto';
  const pagoOk = String(pago) === 'transferencia' ? 'transferencia'
    : (String(pago) === 'billetera' ? 'billetera' : 'efectivo');
  const paradasArr = Array.isArray(paradas) ? paradas.slice(0, 5) : [];
  const calc = calcularViaje(Number(oLat), Number(oLng), Number(dLat), Number(dLng), paradasArr, veh, pagoOk, km);
  // Pago con billetera: al SOLICITAR solo se VERIFICA el saldo. El cobro al
  // cliente y el abono al chofer se hacen cuando el viaje TERMINA.
  if (pagoOk === 'billetera') {
    const s = db.prepare('SELECT COALESCE(saldo,0) s FROM users WHERE id=?').get(req.u.uid);
    if (!s || Number(s.s) < Number(calc.precio))
      return res.status(400).json({ error: 'Saldo insuficiente en tu billetera. Recarga e intenta de nuevo.' });
  }
  const paradasJson = JSON.stringify(paradasArr);
  // Evita viajes huérfanos: si el cliente tenía viajes previos en curso, se cancelan.
  db.prepare("UPDATE trips SET status='cancelado' WHERE clientId=? AND status IN ('buscando','ofrecido')").run(req.u.uid);
  const r = db.prepare(`INSERT INTO trips(clientId,clienteNombre,oLat,oLng,dLat,dLng,km,precio,vehiculo,pago,oDireccion,dDireccion,pasajeros,mascotas,equipaje,paradas,base,precio_km,recargo_lluvia,status,creado)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?, 'buscando',?)`)
    .run(req.u.uid, u ? u.nombre : 'Cliente', oLat, oLng, dLat, dLng, calc.km, calc.precio,
         veh, pagoOk,
         String(oDireccion || '').trim() || null, String(dDireccion || '').trim() || null,
         Number(pasajeros) || 1, mascotas ? 1 : 0, equipaje ? 1 : 0, paradasJson, calc.base, calc.porKm, calc.recargoLluvia || 0, Date.now());
  const trip = db.prepare('SELECT * FROM trips WHERE id=?').get(r.lastInsertRowid);
  io.to('choferes').emit('nuevo_viaje', trip);
  res.json(trip);
});

// ==================== RESERVAS (viajes programados) ====================

// Cliente crea una reserva para una fecha/hora futura.
app.post('/reservas', auth, (req, res) => {
  const { oLat, oLng, dLat, dLng, km, vehiculo, pago, oDireccion, dDireccion,
    pasajeros, mascotas, equipaje, paradas, fecha, hora, cuando } = req.body || {};
  if (oLat == null || dLat == null) return res.status(400).json({ error: 'faltan coords' });
  if (!fecha || !hora) return res.status(400).json({ error: 'falta fecha u hora' });
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.u.uid);
  const vehiculoOk = CATS_VEHICULO.includes(String(vehiculo)) ? String(vehiculo) : 'auto';
  const pagoOk = String(pago) === 'transferencia' ? 'transferencia' : 'efectivo';
  const paradasArr = Array.isArray(paradas) ? paradas.slice(0, 5) : [];
  const calc = calcularViaje(Number(oLat), Number(oLng), Number(dLat), Number(dLng), paradasArr, vehiculoOk, pagoOk, km);
  const paradasJson = JSON.stringify(paradasArr);
  const cuandoMs = Number(cuando) || 0;
  const r = db.prepare(`INSERT INTO reservas(clientId,clienteNombre,oLat,oLng,dLat,dLng,oDireccion,dDireccion,km,precio,vehiculo,pago,pasajeros,mascotas,equipaje,paradas,fecha,hora,cuando,status,creado)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?, 'disponible',?)`)
    .run(req.u.uid, u ? u.nombre : 'Cliente', oLat, oLng, dLat, dLng,
         String(oDireccion || '').trim() || null, String(dDireccion || '').trim() || null,
         calc.km, calc.precio, vehiculoOk, pagoOk,
         Number(pasajeros) || 1, mascotas ? 1 : 0, equipaje ? 1 : 0, paradasJson,
         String(fecha), String(hora), cuandoMs, Date.now());
  const reserva = db.prepare('SELECT * FROM reservas WHERE id=?').get(r.lastInsertRowid);
  // Avisa a los choferes online de esa categoría (igual que un viaje nuevo).
  io.to('choferes').emit('nueva_reserva', reserva);
  res.json(reserva);
});

// Cliente ve sus reservas.
app.get('/reservas/mis', auth, (req, res) => {
  const rows = db.prepare('SELECT * FROM reservas WHERE clientId=? ORDER BY creado DESC LIMIT 100').all(req.u.uid);
  res.json(rows);
});

// Chofer ve reservas disponibles de SU categoría.
app.get('/reservas/disponibles', auth, (req, res) => {
  const d = db.prepare('SELECT categoria, aprobado, COALESCE(rechazado,0) as rechazado, COALESCE(saldo,0) as saldo, COALESCE(online,0) as online FROM drivers WHERE id=?').get(req.u.uid);
  if (!d || !d.aprobado || d.rechazado || !d.online) return res.json([]);
  const saldoMin = Number(cfg('saldo_minimo', '500')) || 500;
  if (Number(d.saldo) < saldoMin) return res.json([]);
  const vAct = db.prepare('SELECT categoria FROM vehiculos WHERE driverId=? AND activo=1 AND aprobado=1 AND COALESCE(rechazado,0)=0 LIMIT 1').get(req.u.uid);
  const categoria = (vAct && vAct.categoria) || d.categoria;
  const rows = db.prepare("SELECT * FROM reservas WHERE status='disponible' AND vehiculo=? ORDER BY cuando ASC, creado DESC LIMIT 50").all(categoria);
  const conTel = rows.map(t => {
    const u = db.prepare('SELECT telefono FROM users WHERE id=?').get(t.clientId);
    return { ...t, clienteTelefono: u ? u.telefono : '' };
  });
  res.json(conTel);
});

// Chofer confirma (acepta) una reserva.
app.post('/reservas/:id/aceptar', auth, (req, res) => {
  const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(req.u.uid);
  if (!d) return res.status(403).json({ error: 'no eres chofer' });
  const r = db.prepare('SELECT * FROM reservas WHERE id=?').get(req.params.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  if (r.status !== 'disponible') return res.status(409).json({ error: 'reserva ya tomada' });
  const carro = `${d.marca || ''} ${d.modelo || ''}`.trim();
  const info = db.prepare(`UPDATE reservas SET status='confirmada', driverId=?, driverNombre=?, driverTelefono=?, carro=?, chapa=?, confirmada=? WHERE id=? AND status='disponible'`)
    .run(d.id, d.nombre, d.telefono, carro, d.chapa || '', Date.now(), r.id);
  if (info.changes === 0) return res.status(409).json({ error: 'reserva ya tomada' });
  res.json({ ok: true, reserva: db.prepare('SELECT * FROM reservas WHERE id=?').get(r.id) });
});

// Cancelar (cliente o chofer asignado).
app.post('/reservas/:id/cancelar', auth, (req, res) => {
  const r = db.prepare('SELECT * FROM reservas WHERE id=?').get(req.params.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  if (r.clientId !== req.u.uid && r.driverId !== req.u.uid) return res.status(403).json({ error: 'no autorizado' });
  db.prepare("UPDATE reservas SET status='cancelada' WHERE id=?").run(r.id);
  res.json({ ok: true });
});

// Chofer ve las reservas que ya confirmó.
app.get('/reservas/chofer', auth, (req, res) => {
  const rows = db.prepare("SELECT * FROM reservas WHERE driverId=? AND status IN ('confirmada','cancelada') ORDER BY cuando ASC LIMIT 100").all(req.u.uid);
  res.json(rows);
});

// Cliente crea una reserva con TARIFA FIJA (aeropuerto/interprovincial).
app.post('/reservas-fijo', auth, (req, res) => {
  const { tarifaId, vehiculo, pago, pasajeros, mascotas, equipaje, fecha, hora, cuando } = req.body || {};
  if (!fecha || !hora) return res.status(400).json({ error: 'falta fecha u hora' });
  const tf = db.prepare('SELECT * FROM tarifas_fijas WHERE id=? AND activa=1').get(tarifaId);
  if (!tf) return res.status(404).json({ error: 'tarifa no existe' });
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.u.uid);
  // El vehículo debe ser uno de los válidos; el confort cuesta +5 USD.
  const veh = ['moto','triciclo','auto','confort'].includes(String(vehiculo)) ? String(vehiculo) : (tf.vehiculo || 'auto');
  const esConfort = veh === 'confort';
  const usd = (Number(tf.precioUsd) || 0) + (esConfort ? 5 : 0);
  const pagoOk = String(pago) === 'transferencia' ? 'transferencia' : 'efectivo';
  const oLat = Number(tf.oLat) || Number(cfg('centro_lat', '23.1136'));
  const oLng = Number(tf.oLng) || Number(cfg('centro_lng', '-82.3666'));
  const dLat = Number(tf.dLat) || oLat;
  const dLng = Number(tf.dLng) || oLng;
  const r = db.prepare(`INSERT INTO reservas(clientId,clienteNombre,oLat,oLng,dLat,dLng,oDireccion,dDireccion,km,precio,vehiculo,pago,pasajeros,mascotas,equipaje,paradas,fecha,hora,cuando,status,creado)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?, 'disponible',?)`)
    .run(req.u.uid, u ? u.nombre : 'Cliente', oLat, oLng, dLat, dLng,
         tf.oTexto || tf.nombre, tf.dTexto || '', 0, usd, veh, pagoOk,
         Number(pasajeros) || 1, mascotas ? 1 : 0, equipaje ? 1 : 0, '[]',
         String(fecha), String(hora), Number(cuando) || 0, Date.now());
  const reserva = db.prepare('SELECT * FROM reservas WHERE id=?').get(r.lastInsertRowid);
  io.to('choferes').emit('nueva_reserva', reserva);
  res.json(reserva);
});

// ==================== VIAJES CON TARIFA FIJA ====================
// El cliente pide un viaje de tarifa fija (aeropuerto, interprovincial).
app.post('/trips-fijo', auth, (req, res) => {
  const { tarifaId, precioUsd, pago, pasajeros, mascotas, equipaje } = req.body || {};
  const tf = db.prepare('SELECT * FROM tarifas_fijas WHERE id=? AND activa=1').get(tarifaId);
  if (!tf) return res.status(404).json({ error: 'tarifa no existe' });
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.u.uid);
  const pagoOk = String(pago) === 'transferencia' ? 'transferencia' : 'efectivo';
  // Precio en USD el que tenga configurado el admin (no confía en la app).
  const usd = Number(tf.precioUsd) || 0;
  const oLat = Number(tf.oLat) || Number(cfg('centro_lat', '23.1136'));
  const oLng = Number(tf.oLng) || Number(cfg('centro_lng', '-82.3666'));
  const dLat = Number(tf.dLat) || oLat;
  const dLng = Number(tf.dLng) || oLng;
  const r = db.prepare(`INSERT INTO trips(clientId,clienteNombre,oLat,oLng,dLat,dLng,km,precio,vehiculo,pago,oDireccion,dDireccion,pasajeros,mascotas,equipaje,paradas,status,creado,tarifa_fija_usd,tarifa_fija_nombre)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?, 'buscando',?,?,?)`)
    .run(req.u.uid, u ? u.nombre : 'Cliente',
         oLat, oLng, dLat, dLng,
         0, usd, tf.vehiculo || 'auto', pagoOk,
         tf.oTexto || null, tf.dTexto || null,
         Number(pasajeros) || 1, mascotas ? 1 : 0, equipaje ? 1 : 0, '[]',
         Date.now(), usd, tf.nombre || 'Tarifa fija');
  const trip = db.prepare('SELECT * FROM trips WHERE id=?').get(r.lastInsertRowid);
  io.to('choferes').emit('nuevo_viaje', trip);
  res.json(trip);
});

// Chofer reporta su posición (mientras está en la app, disponible)
app.post('/driver/pos', auth, (req, res) => {
  const { lat, lng, heading } = req.body || {};
  if (lat == null || lng == null) return res.status(400).json({ error: 'faltan coords' });
  const h = (heading == null || isNaN(Number(heading))) ? null : Number(heading);
  if (h == null) {
    db.prepare('UPDATE drivers SET lat=?, lng=?, actualizado=? WHERE id=?')
      .run(lat, lng, Date.now(), req.u.uid);
  } else {
    db.prepare('UPDATE drivers SET lat=?, lng=?, bearing=?, actualizado=? WHERE id=?')
      .run(lat, lng, h, Date.now(), req.u.uid);
  }
  res.json({ ok: true });
});

// Chofer se conecta/desconecta para recibir viajes
app.post('/driver/online', auth, (req, res) => {
  const on = (req.body && (req.body.online === true || req.body.online === 1)) ? 1 : 0;
  db.prepare('UPDATE drivers SET online=?, actualizado=? WHERE id=?').run(on, Date.now(), req.u.uid);
  // Si se desconecta, libera los viajes que solo estaban "ofrecido" (aún no
  // confirmados) para que otro chofer los pueda tomar.
  if (!on) {
    db.prepare(`UPDATE trips SET status='buscando',driverId=NULL,driverNombre=NULL,carro=NULL,chapa=NULL,driverTelefono=NULL
      WHERE driverId=? AND status='ofrecido'`).run(req.u.uid);
  }
  res.json({ ok: true, online: on });
});

// ---- Mi Garaje: vehículos del chofer ----
const CATS_VEHICULO = ['moto', 'triciclo', 'auto', 'confort'];
const fotosVehiculo = subir.fields([
  { name: 'foto', maxCount: 1 },
  { name: 'foto_matricula', maxCount: 1 },
  { name: 'foto_chofer', maxCount: 1 },
]);

// Copia la categoría/datos del vehículo activo a la tabla drivers (compatibilidad).
function sincronizarChofer(driverId) {
  const v = db.prepare('SELECT * FROM vehiculos WHERE driverId=? AND activo=1 AND aprobado=1 AND COALESCE(rechazado,0)=0 LIMIT 1').get(driverId);
  if (!v) return;
  db.prepare(`UPDATE drivers SET categoria=?, carro=?, chapa=?, marca=?, modelo=?, color=?, foto_carro=?, foto_matricula=?, actualizado=? WHERE id=?`)
    .run(v.categoria, `${v.marca || ''} ${v.modelo || ''}`.trim(), v.chapa || '', v.marca || '', v.modelo || '',
      v.color || '', v.foto || null, v.foto_matricula || null, Date.now(), driverId);
}

app.get('/driver/vehiculos', auth, (req, res) => {
  const rows = db.prepare(`SELECT id,categoria,marca,modelo,color,chapa,foto,foto_matricula,foto_chofer,
      COALESCE(aprobado,0) as aprobado, COALESCE(rechazado,0) as rechazado, motivo, COALESCE(activo,0) as activo
    FROM vehiculos WHERE driverId=? ORDER BY creado DESC`).all(req.u.uid);
  res.json(rows);
});

app.post('/driver/vehiculos', auth, fotosVehiculo, (req, res) => {
  const categoria = String(req.body.categoria || '').trim();
  const marca = String(req.body.marca || '').trim();
  const modelo = String(req.body.modelo || '').trim();
  const color = String(req.body.color || '').trim();
  const chapa = String(req.body.chapa || '').trim();
  if (!CATS_VEHICULO.includes(categoria)) return res.status(400).json({ error: 'Tipo de vehículo inválido' });
  if (!marca || !modelo || !chapa) return res.status(400).json({ error: 'Completa marca, modelo y matrícula' });
  const foto = guardarFoto(req.files && req.files.foto ? req.files.foto[0] : null);
  const fotoMatricula = guardarFoto(req.files && req.files.foto_matricula ? req.files.foto_matricula[0] : null);
  const fotoChofer = guardarFoto(req.files && req.files.foto_chofer ? req.files.foto_chofer[0] : null);
  if (!foto || !fotoMatricula)
    return res.status(400).json({ error: 'Faltan fotos: la del vehículo y la de la matrícula son obligatorias' });
  const r = db.prepare(`INSERT INTO vehiculos(driverId,categoria,marca,modelo,color,chapa,foto,foto_matricula,foto_chofer,aprobado,rechazado,activo,creado)
    VALUES(?,?,?,?,?,?,?,?,?,0,0,0,?)`)
    .run(req.u.uid, categoria, marca, modelo, color, chapa, foto, fotoMatricula, fotoChofer, Date.now());
  const d = db.prepare('SELECT nombre,telefono FROM drivers WHERE id=?').get(req.u.uid);
  notifyTelegram(
    `🚗 Nueva solicitud de vehículo\n` +
    `👤 ${d ? d.nombre : ''}\n` +
    `📞 ${d ? d.telefono : ''}\n` +
    `🏷 ${categoria}\n` +
    `🚙 ${marca} ${modelo} (${color})\n` +
    `🔖 Chapa: ${chapa}`);
  res.json({ ok: true, id: r.lastInsertRowid, msg: 'Vehículo enviado. Espera aprobación del admin.' });
});

// Elige con qué vehículo trabajar (debe estar aprobado)
app.post('/driver/vehiculo-activo', auth, (req, res) => {
  const id = req.body && req.body.id;
  const v = db.prepare('SELECT * FROM vehiculos WHERE id=? AND driverId=?').get(id, req.u.uid);
  if (!v) return res.status(404).json({ error: 'vehículo no existe' });
  if (!v.aprobado || v.rechazado) return res.status(403).json({ error: 'Ese vehículo aún no está aprobado' });
  db.prepare('UPDATE vehiculos SET activo=0 WHERE driverId=?').run(req.u.uid);
  db.prepare('UPDATE vehiculos SET activo=1 WHERE id=?').run(id);
  sincronizarChofer(req.u.uid);
  res.json({ ok: true, categoria: v.categoria });
});

// ---- Ayuda en la vía entre choferes ----
app.post('/driver/ayuda', auth, (req, res) => {
  const d = db.prepare('SELECT nombre,telefono,lat,lng,carro,chapa,categoria,aprobado,COALESCE(rechazado,0) as rechazado FROM drivers WHERE id=?').get(req.u.uid);
  if (!d || !d.aprobado || d.rechazado) return res.status(403).json({ error: 'no aprobado' });
  const tipo = (req.body && req.body.tipo === 'emergencia') ? 'emergencia' : 'ayuda';
  const subtipo = (req.body && req.body.subtipo ? String(req.body.subtipo) : '').slice(0, 20);
  // Cierra ayudas anteriores del mismo chofer.
  db.prepare('UPDATE ayudas SET activo=0 WHERE driverId=?').run(req.u.uid);
  const r = db.prepare('INSERT INTO ayudas(driverId,nombre,telefono,lat,lng,creado,activo,tipo,subtipo,responden) VALUES(?,?,?,?,?,?,1,?,?,?)')
    .run(req.u.uid, d.nombre, d.telefono, d.lat, d.lng, Date.now(), tipo, subtipo, '[]');
  io.emit('ayuda_nueva', { id: r.lastInsertRowid, nombre: d.nombre, telefono: d.telefono, lat: d.lat, lng: d.lng, tipo, subtipo });
  res.json({ ok: true, id: r.lastInsertRowid, tipo });
});
app.post('/driver/ayuda/cerrar', auth, (req, res) => {
  db.prepare('UPDATE ayudas SET activo=0 WHERE driverId=? AND activo=1').run(req.u.uid);
  res.json({ ok: true });
});
app.post('/driver/ayuda/voy', auth, (req, res) => {
  const id = req.body && req.body.id;
  const a = db.prepare('SELECT * FROM ayudas WHERE id=? AND activo=1').get(id);
  if (!a) return res.status(404).json({ error: 'no existe' });
  let arr = [];
  try { arr = JSON.parse(a.responden || '[]'); } catch (_) {}
  if (!arr.includes(req.u.uid)) arr.push(req.u.uid);
  db.prepare('UPDATE ayudas SET responden=? WHERE id=?').run(JSON.stringify(arr), id);
  io.emit('ayuda_voy', { id, driverId: req.u.uid, cuantos: arr.length });
  res.json({ ok: true, cuantos: arr.length });
});
app.get('/driver/ayuda/activas', auth, (req, res) => {
  const hace = Date.now() - 15 * 60 * 1000;
  db.prepare('UPDATE ayudas SET activo=0 WHERE activo=1 AND creado < ?').run(hace);
  const rows = db.prepare(`SELECT a.id,a.driverId,a.nombre,a.telefono,a.lat,a.lng,a.creado,
      COALESCE(a.tipo,'ayuda') as tipo, COALESCE(a.subtipo,'') as subtipo, COALESCE(a.responden,'[]') as responden,
      d.carro, d.chapa, d.categoria, d.foto
    FROM ayudas a LEFT JOIN drivers d ON d.id=a.driverId
    WHERE a.activo=1 AND a.driverId<>? ORDER BY a.creado DESC`).all(req.u.uid);
  res.json(rows.map((r) => {
    let arr = [];
    try { arr = JSON.parse(r.responden || '[]'); } catch (_) {}
    return { ...r, responden: undefined, cuantos: arr.length, yoVoy: arr.includes(req.u.uid) };
  }));
});
app.get('/driver/mi-ayuda', auth, (req, res) => {
  const a = db.prepare('SELECT * FROM ayudas WHERE driverId=? AND activo=1 ORDER BY creado DESC LIMIT 1').get(req.u.uid);
  if (!a) return res.json(null);
  let arr = [];
  try { arr = JSON.parse(a.responden || '[]'); } catch (_) {}
  res.json({ ...a, cuantos: arr.length });
});
// Admin: emergencias activas para avisar en el panel
app.get('/admin/ayuda-pend', (req, res) => {
  if (!esAdmin(req, res)) return;
  const hace = Date.now() - 2 * 60 * 60 * 1000;
  const rows = db.prepare(`SELECT id,driverId,nombre,telefono,lat,lng,creado,COALESCE(tipo,'ayuda') as tipo,COALESCE(subtipo,'') as subtipo,
      COALESCE(responden,'[]') as responden
    FROM ayudas WHERE activo=1 AND COALESCE(tipo,'ayuda')='emergencia' AND creado > ? ORDER BY creado DESC LIMIT 50`).all(hace);
  const lista = rows.map((r) => {
    let arr = [];
    try { arr = JSON.parse(r.responden || '[]'); } catch (_) {}
    return { ...r, responden: undefined, cuantos: arr.length };
  });
  res.json({ count: lista.length, ultima: lista[0] || null });
});

// Enlace del grupo de WhatsApp de los choferes (lo configura el admin)
app.get('/driver/whatsapp', auth, (req, res) => {
  res.json({ url: cfg('whatsapp_choferes', '') });
});

// El propio usuario (chofer o cliente) elimina su cuenta y sus datos personales.
// Se conservan las carreras pero anonimizadas.
app.post('/cuenta/eliminar', auth, (req, res) => {
  const uid = req.u.uid;
  try {
    db.prepare('UPDATE ayudas SET activo=0 WHERE driverId=?').run(uid);
    db.prepare("UPDATE trips SET clienteNombre='(cuenta eliminada)' WHERE clientId=?").run(uid);
    db.prepare('UPDATE trips SET driverNombre=NULL, driverTelefono=NULL WHERE driverId=?').run(uid);
    db.prepare('DELETE FROM recargas WHERE driverId=?').run(uid);
    db.prepare('DELETE FROM drivers WHERE id=?').run(uid);
    db.prepare('DELETE FROM users WHERE id=?').run(uid);
    res.json({ ok: true });
  } catch (e) {
    res.status(500).json({ error: 'no se pudo eliminar la cuenta' });
  }
});

// Choferes disponibles cerca (para el mapa del cliente)
app.get('/drivers-cerca', auth, (req, res) => {
  const hace = Date.now() - 90 * 1000; // posición de los últimos 90 s (evita choferes "congelados")
  const rows = db.prepare(`SELECT d.id, d.nombre, COALESCE(v.categoria, d.categoria) as categoria, d.lat, d.lng, COALESCE(d.bearing,-1) as bearing
    FROM drivers d
    LEFT JOIN vehiculos v ON v.driverId=d.id AND v.activo=1 AND v.aprobado=1 AND COALESCE(v.rechazado,0)=0
    WHERE d.aprobado=1 AND d.online=1 AND d.lat IS NOT NULL AND d.lng IS NOT NULL AND d.actualizado > ?
    LIMIT 100`).all(hace);
  res.json(rows);
});

// Chofer ve buscando (solo viajes de SU categoría y que su saldo pueda cubrir)
app.get('/trips/buscando', auth, (req, res) => {
  // (Ya NO se toca el saldo al cancelar/expirar: el cobro de la billetera ocurre
  //  solo al TERMINAR el viaje, así que no hay nada que devolver.)
  // Expira viajes viejos que quedaron en 'buscando' (el cliente cerró la app
  // sin cancelar). Así no siguen avisando a los choferes como falsas alertas.
  db.prepare("UPDATE trips SET status='cancelado' WHERE status='buscando' AND creado < ?")
    .run(Date.now() - 30 * 60 * 1000);
  // Libera viajes pegados: un chofer que se ofreció y el cliente nunca confirmó
  // (más de 3 min) o que aceptó pero lleva demasiado sin avanzar (más de 40 min).
  db.prepare(`UPDATE trips SET status='buscando',driverId=NULL,driverNombre=NULL,carro=NULL,chapa=NULL,driverTelefono=NULL
    WHERE status='ofrecido' AND COALESCE(ofrecido_en,creado) < ?`).run(Date.now() - 3 * 60 * 1000);
  db.prepare(`UPDATE trips SET status='cancelado'
    WHERE status IN ('confirmado','llegado','encurso') AND COALESCE(encurso,creado) < ?`)
    .run(Date.now() - 40 * 60 * 1000);
  const d = db.prepare('SELECT categoria, aprobado, COALESCE(rechazado,0) as rechazado, COALESCE(saldo,0) as saldo, COALESCE(online,0) as online, COALESCE(lat,0) as lat, COALESCE(lng,0) as lng, COALESCE(radio_todos,1) as radio_todos, COALESCE(radio_km,3) as radio_km FROM drivers WHERE id=?').get(req.u.uid);
  const porc = Number(cfg('comision_porc', '15')) || 15;
  const saldoMin = Number(cfg('saldo_minimo', '500')) || 500;
  const saldo = d ? Number(d.saldo) : 0;
  // Solo choferes aprobados ven carreras.
  if (!d || !d.aprobado || d.rechazado) return res.json([]);
  // Si está desconectado (interruptor apagado) no ve carreras.
  if (!d.online) return res.json([]);
  // Si no llega al mínimo, no ve ninguna carrera (debe recargar).
  if (saldo < saldoMin) return res.json([]);
  // La categoría es la del vehículo ACTIVO del garaje (si tenía uno activo aprobado).
  const vAct = db.prepare('SELECT categoria FROM vehiculos WHERE driverId=? AND activo=1 AND aprobado=1 AND COALESCE(rechazado,0)=0 LIMIT 1').get(req.u.uid);
  const categoria = (vAct && vAct.categoria) || d.categoria;
  let rows;
  if (categoria) {
    rows = db.prepare("SELECT * FROM trips WHERE status='buscando' AND vehiculo=? ORDER BY creado DESC LIMIT 30").all(categoria);
  } else {
    rows = db.prepare("SELECT * FROM trips WHERE status='buscando' ORDER BY creado DESC LIMIT 30").all();
  }
  // Solo las carreras cuyo 15% el saldo puede cubrir
  rows = rows.filter((t) => saldo >= (Number(t.precio) || 0) * porc / 100);
  // Radio de alcance del chofer (si eligió "solo dentro de mi radio").
  if (!d.radio_todos && d.lat && d.lng) {
    const R = Number(d.radio_km) || 3;
    rows = rows.filter((t) => distKm(d.lat, d.lng, Number(t.oLat), Number(t.oLng)) <= R);
  }
  const conTel = rows.map(t => {
    const miOf = db.prepare('SELECT creado FROM ofertas WHERE tripId=? AND driverId=?').get(t.id, req.u.uid);
    // Privacidad: NO se expone el teléfono del cliente hasta que el cliente
    // elija al chofer (llega por /driver/viaje-activo). Solo la oferta propia.
    return { ...t, clienteTelefono: '', miOferta: miOf ? miOf.creado : 0 };
  });
  res.json(conTel);
});

// Chofer SE OFRECE: queda como oferta y el viaje SIGUE disponible para otros.
// El cliente verá TODAS las ofertas y elegirá una.
app.post('/trips/:id/aceptar', auth, (req, res) => {
  const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(req.u.uid);
  if (!d) return res.status(403).json({ error: 'no eres chofer' });
  if (!d.aprobado) return res.status(403).json({ error: 'chofer no aprobado' });
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.status !== 'buscando') return res.status(409).json({ error: 'viaje no disponible' });
  const vAct = db.prepare('SELECT categoria FROM vehiculos WHERE driverId=? AND activo=1 AND aprobado=1 AND COALESCE(rechazado,0)=0 LIMIT 1').get(req.u.uid);
  const categoria = (vAct && vAct.categoria) || d.categoria;
  if (categoria && t.vehiculo && categoria !== t.vehiculo)
    return res.status(409).json({ error: 'el cliente pidió ' + t.vehiculo + ', tú eres ' + categoria });
  db.prepare(`INSERT INTO ofertas(tripId,driverId,nombre,carro,chapa,telefono,creado) VALUES(?,?,?,?,?,?,?)
    ON CONFLICT(tripId,driverId) DO UPDATE SET nombre=excluded.nombre, carro=excluded.carro, chapa=excluded.chapa, telefono=excluded.telefono, creado=excluded.creado`)
    .run(t.id, d.id, d.nombre, d.carro, d.chapa, d.telefono, Date.now());
  io.to('trip_' + t.id).emit('nueva_oferta', { id: t.id });
  res.json({ ok: true, oferta: true });
});

// El cliente ve TODAS las ofertas de su viaje.
app.get('/trips/:id/ofertas', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t) return res.status(404).json({ error: 'no existe' });
  if (t.clientId !== req.u.uid && t.driverId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  const rows = db.prepare(`SELECT o.driverId, o.nombre, o.carro, o.chapa, o.telefono, o.creado, d.foto, d.rating_sum, d.rating_n, d.color, d.marca, d.modelo
    FROM ofertas o LEFT JOIN drivers d ON d.id=o.driverId WHERE o.tripId=? ORDER BY o.creado ASC`).all(t.id);
  res.json(rows.map((r) => ({ ...r, rating: r.rating_n ? r.rating_sum / r.rating_n : 0 })));
});

// El cliente ELIGE a un chofer de entre las ofertas -> asigna el viaje.
app.post('/trips/:id/elegir', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.clientId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  if (t.status !== 'buscando') return res.status(409).json({ error: 'el viaje ya no está disponible' });
  const o = db.prepare('SELECT * FROM ofertas WHERE tripId=? AND driverId=?').get(t.id, String(req.body.driverId || ''));
  if (!o) return res.status(404).json({ error: 'esa oferta ya no existe' });
  db.prepare(`UPDATE trips SET status='confirmado',driverId=?,driverNombre=?,carro=?,chapa=?,driverTelefono=?,ofrecido_en=? WHERE id=?`)
    .run(o.driverId, o.nombre, o.carro, o.chapa, o.telefono, Date.now(), t.id);
  db.prepare('DELETE FROM ofertas WHERE tripId=?').run(t.id);
  const up = db.prepare('SELECT * FROM trips WHERE id=?').get(t.id);
  io.to('trip_' + t.id).emit('viaje_actualizado', up);
  io.to('choferes').emit('viaje_tomado', { id: t.id });
  io.to('driver_' + o.driverId).emit('viaje_asignado', up);
  res.json(up);
});

// Viaje activo del chofer (confirmado/llegado/en curso). Le permite retomar
// el viaje si cerró la app, y libera viajes pegados viejos.
app.get('/driver/viaje-activo', auth, (req, res) => {
  db.prepare(`UPDATE trips SET status='cancelado'
    WHERE driverId=? AND status IN ('confirmado','llegado','encurso') AND COALESCE(encurso,creado) < ?`)
    .run(req.u.uid, Date.now() - 40 * 60 * 1000);
  const t = db.prepare("SELECT * FROM trips WHERE driverId=? AND status IN ('confirmado','llegado','encurso') ORDER BY id DESC LIMIT 1").get(req.u.uid);
  if (!t) return res.json(null);
  const resp = { ...t };
  const uc = db.prepare('SELECT telefono FROM users WHERE id=?').get(t.clientId);
  resp.clienteTelefono = uc ? uc.telefono : '';
  res.json(resp);
});

// Chofer actualiza su posición por HTTP (para el proxy PHP sin WebSockets)
app.post('/trips/:id/pos', auth, (req, res) => {
  const { lat, lng } = req.body || {};
  if (lat == null || lng == null) return res.status(400).json({ error: 'faltan coords' });
  db.prepare('UPDATE drivers SET lat=?,lng=?,actualizado=? WHERE id=?')
    .run(lat, lng, Date.now(), req.u.uid);
  // Propaga en vivo por socket si hay alguno conectado
  io.to('trip_' + req.params.id).emit('pos_chofer',
    { lat, lng, driverId: req.u.uid, tripId: req.params.id });
  res.json({ ok: true });
});

// Estado de un viaje (dueño o chofer asignado). Para chequeo si falla el socket.
app.get('/trips/:id', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t) return res.status(404).json({ error: 'no existe' });
  if (t.clientId !== req.u.uid && t.driverId !== req.u.uid)
    return res.status(403).json({ error: 'no es tu viaje' });
  const resp = { ...t };
  const uc = db.prepare('SELECT telefono FROM users WHERE id=?').get(t.clientId);
  resp.clienteTelefono = uc ? uc.telefono : '';
  if (t.driverId) {
    const d = db.prepare('SELECT foto, rating_sum, rating_n, lat, lng FROM drivers WHERE id=?').get(t.driverId);
    if (d) {
      resp.driverFoto = d.foto;
      resp.driverRating = d.rating_n ? (d.rating_sum / d.rating_n) : 0;
      resp.driverRatingN = d.rating_n;
      resp.driverLat = d.lat;
      resp.driverLng = d.lng;
    }
  }
  res.json(resp);
});

// Cliente CONFIRMA al chofer ofrecido -> 'confirmado'
app.post('/trips/:id/confirmar', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.clientId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  if (t.status !== 'ofrecido') return res.status(409).json({ error: 'sin oferta que confirmar' });
  db.prepare(`UPDATE trips SET status='confirmado' WHERE id=?`).run(t.id);
  const up = db.prepare('SELECT * FROM trips WHERE id=?').get(t.id);
  io.to('trip_' + t.id).emit('viaje_actualizado', up);
  res.json(up);
});

// Cliente RECHAZA/QUITA la oferta de un chofer (el viaje sigue disponible).
app.post('/trips/:id/rechazar-oferta', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.clientId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  const did = String(req.body.driverId || '');
  if (did) db.prepare('DELETE FROM ofertas WHERE tripId=? AND driverId=?').run(t.id, did);
  else db.prepare('DELETE FROM ofertas WHERE tripId=?').run(t.id);
  res.json({ ok: true });
});

// Cambiar estado del viaje. Estados validos y quien puede hacerlo:
//   llegado  -> solo el chofer asignado (va a buscar al cliente)
//   encurso  -> solo el chofer asignado (inicio el viaje)
//   terminado-> solo el chofer asignado -> aplica la comision del 15%
//   cancelado-> el cliente o el chofer del viaje
app.post('/trips/:id/estado', auth, (req, res) => {
  const estado = String(req.body.estado || '');
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t) return res.status(404).json({ error: 'no existe' });
  const esChofer = t.driverId && t.driverId === req.u.uid;
  const esCliente = t.clientId === req.u.uid;
  if (!esChofer && !esCliente) return res.status(403).json({ error: 'no es tu viaje' });

  const PERMITIDOS = ['llegado', 'encurso', 'terminado', 'cancelado'];
  if (!PERMITIDOS.includes(estado)) return res.status(400).json({ error: 'estado invalido' });
  // Los avances del viaje solo los marca el chofer asignado.
  if (['llegado', 'encurso', 'terminado'].includes(estado) && !esChofer)
    return res.status(403).json({ error: 'solo el chofer puede marcar eso' });

  // No permitir avanzar un viaje ya terminado/cancelado.
  if (t.status === 'terminado' || t.status === 'cancelado')
    return res.status(409).json({ error: 'el viaje ya finalizo' });

  const ahora = Date.now();
  const campos = ['status=?'];
  const vals = [estado];
  if (estado === 'llegado') { campos.push('llegado=?'); vals.push(ahora); }
  if (estado === 'encurso') { campos.push('encurso=?'); vals.push(ahora); }

  // Al TERMINAR el viaje se mueve el dinero:
  // - Billetera: se COBRA al cliente y al chofer le llega el precio − 15%.
  // - Efectivo: al chofer se le descuenta la comisión del 15%.
  // (Al solicitar o al aceptar NO se toca ningún saldo.)
  if (estado === 'terminado') {
    campos.push('terminado=?'); vals.push(ahora);
    if (t.driverId && !t.comision_aplicada) {
      const porc = Number(cfg('comision_porc', '15')) || 15;
      const comision = Math.round((Number(t.precio) || 0) * porc / 100);
      campos.push('comision=?', 'comision_aplicada=1');
      vals.push(comision);
      if (t.pago === 'billetera') {
        db.prepare('UPDATE users SET saldo = COALESCE(saldo,0) - ? WHERE id=?').run(Number(t.precio) || 0, t.clientId);
        db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run((Number(t.precio) || 0) - comision, t.driverId);
      } else {
        db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) - ? WHERE id=?').run(comision, t.driverId);
      }
    }
  }

  vals.push(req.params.id);
  db.prepare(`UPDATE trips SET ${campos.join(', ')} WHERE id=?`).run(...vals);
  const up = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  io.to('trip_' + req.params.id).emit('viaje_actualizado', up);
  res.json(up);
});

// ---- Billetera del chofer ----
// Saldo + datos de configuración
app.get('/driver/billetera', auth, (req, res) => {
  const d = db.prepare('SELECT COALESCE(saldo,0) as saldo FROM drivers WHERE id=?').get(req.u.uid);
  const porc = Number(cfg('comision_porc', '15')) || 15;
  const pend = db.prepare("SELECT id,monto,estado,creado FROM recargas WHERE driverId=? ORDER BY creado DESC LIMIT 20").all(req.u.uid);
  res.json({
    saldo: d ? Number(d.saldo) : 0,
    comision_porc: porc,
    saldo_minimo: Number(cfg('saldo_minimo', '500')) || 500,
    recarga_minima: Number(cfg('recarga_minima', '1500')) || 1500,
    pago_tarjeta: cfg('pago_tarjeta', ''),
    pago_telefono: cfg('pago_telefono', ''),
    datos_pago: cfg('datos_pago', ''),
    recargas: pend,
  });
});

// ---- Billetera del cliente ----
app.get('/cliente/billetera', auth, (req, res) => {
  const u = db.prepare('SELECT COALESCE(saldo,0) as saldo FROM users WHERE id=?').get(req.u.uid);
  const rec = db.prepare("SELECT id,monto,estado,via,txid,creado FROM recargas_clientes WHERE userId=? ORDER BY creado DESC LIMIT 30").all(req.u.uid);
  res.json({
    saldo: u ? Number(u.saldo) : 0,
    recarga_minima: Number(cfg('recarga_cliente_minima', '100')) || 100,
    pago_tarjeta: cfg('pago_tarjeta', ''),
    pago_telefono: cfg('pago_telefono', ''),
    datos_pago: cfg('datos_pago', ''),
    recargas: rec,
  });
});

// El cliente envía su comprobante de recarga (texto pegado). Se casa con el aviso.
app.post('/cliente/recarga', auth, (req, res) => {
  const comprobante = String(req.body.comprobante || '').trim();
  if (!comprobante) return res.status(400).json({ error: 'Pega el texto de tu comprobante de pago' });
  const monto = Number(req.body.monto) || 0;
  if (!(monto > 0)) return res.status(400).json({ error: 'Escribe el monto transferido' });
  const u = db.prepare('SELECT telefono FROM users WHERE id=?').get(req.u.uid);
  const txid = extraerTxid(comprobante);
  let r;
  try {
    r = db.prepare('INSERT INTO recargas_clientes(userId,telefono,monto,estado,via,comprobante,txid,creado) VALUES(?,?,?,?,?,?,?,?)')
      .run(req.u.uid, u ? u.telefono : null, monto, 'pendiente', 'manual', comprobante.slice(0, 2000), txid, Date.now());
  } catch (_) {
    return res.status(409).json({ error: 'Ese comprobante (Nro. de transacción) ya fue usado.' });
  }
  casarRecargas();
  const rec = db.prepare('SELECT estado FROM recargas_clientes WHERE id=?').get(r.lastInsertRowid);
  res.json({ ok: true, id: r.lastInsertRowid, estado: rec ? rec.estado : 'pendiente' });
});

// El chofer envía su comprobante de recarga (texto pegado). Se casa con el aviso.
app.post('/driver/recarga', auth, (req, res) => {
  const monto = Number(req.body.monto) || 0;
  const comprobante = String(req.body.comprobante || '').trim();
  const minimo = Number(cfg('recarga_minima', '1500')) || 1500;
  if (monto < minimo) return res.status(400).json({ error: 'La recarga mínima es ' + minimo + ' CUP' });
  if (!comprobante) return res.status(400).json({ error: 'Pega el texto de tu comprobante de pago' });
  const txid = extraerTxid(comprobante);
  let r;
  try {
    r = db.prepare('INSERT INTO recargas(driverId,monto,comprobante,estado,via,txid,creado) VALUES(?,?,?,?,?,?,?)')
      .run(req.u.uid, monto, comprobante.slice(0, 2000), 'pendiente', 'manual', txid, Date.now());
  } catch (_) {
    return res.status(409).json({ error: 'Ese comprobante (Nro. de transacción) ya fue usado.' });
  }
  casarRecargas();
  const rec = db.prepare('SELECT estado FROM recargas WHERE id=?').get(r.lastInsertRowid);
  res.json({ ok: true, id: r.lastInsertRowid, estado: rec ? rec.estado : 'pendiente' });
});

app.get('/mis-viajes', auth, (req, res) => {
  const rows = db.prepare('SELECT * FROM trips WHERE clientId=? OR driverId=? ORDER BY creado DESC LIMIT 50').all(req.u.uid, req.u.uid);
  res.json(rows);
});

// Subir foto perfil o carro (multipart campo "foto"). Devuelve {url}
app.post('/subir-foto', auth, subir.single('foto'), (req, res) => {
  if (!req.file) return res.status(400).json({ error: 'sin foto' });
  const tipoImg = tipoImagenReal(req.file.path);
  if (!tipoImg) { try { fs.unlinkSync(req.file.path); } catch (_) {} return res.status(400).json({ error: 'El archivo no es una imagen válida' }); }
  const final = req.file.filename + '.' + tipoImg;
  fs.renameSync(req.file.path, path.join('fotos', final));
  const url = `/fotos/${final}`;
  const { tipo } = req.body; // 'perfil' o 'carro'
  if (req.u.rol === 'chofer') {
    if (tipo === 'carro') db.prepare('UPDATE drivers SET foto_carro=? WHERE id=?').run(url, req.u.uid);
    else { db.prepare('UPDATE drivers SET foto=? WHERE id=?').run(url, req.u.uid); }
    db.prepare('UPDATE users SET foto=? WHERE id=?').run(url, req.u.uid);
  } else {
    db.prepare('UPDATE users SET foto=? WHERE id=?').run(url, req.u.uid);
  }
  res.json({ url });
});

// Mi perfil (cliente o chofer con rating)
app.get('/perfil', auth, (req, res) => {
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.u.uid);
  if (!u) return res.status(404).json({ error: 'no existe' });
  let extra = null;
  if (req.u.rol === 'chofer') {
    const d = db.prepare('SELECT * FROM drivers WHERE id=?').get(req.u.uid);
    if (d) extra = { ...d, rating: d.rating_n ? (d.rating_sum / d.rating_n) : 0 };
  }
  res.json({ user: u, driver: extra });
});

// Editar perfil: solo el nombre. El vehículo se gestiona en "Mi Garaje" y el
// teléfono es la identidad de la cuenta (no se cambia sin re-verificar).
app.put('/perfil', auth, (req, res) => {
  const { nombre, radio_km, radio_todos } = req.body;
  const n = String(nombre || '').trim().slice(0, 60);
  if (n) {
    db.prepare('UPDATE users SET nombre=? WHERE id=?').run(n, req.u.uid);
    if (req.u.rol === 'chofer') db.prepare('UPDATE drivers SET nombre=? WHERE id=?').run(n, req.u.uid);
  }
  if (req.u.rol === 'chofer') {
    if (radio_km != null) {
      const r = Math.max(1, Math.min(50, Number(radio_km) || 3));
      db.prepare('UPDATE drivers SET radio_km=? WHERE id=?').run(r, req.u.uid);
    }
    if (radio_todos != null) {
      db.prepare('UPDATE drivers SET radio_todos=? WHERE id=?').run(radio_todos ? 1 : 0, req.u.uid);
    }
  }
  res.json({ ok: true });
});

// Cliente valora al chofer (1-5 estrellas + comentario) al terminar el viaje
app.post('/trips/:id/valorar', auth, (req, res) => {
  const { estrellas, comentario } = req.body;
  const e = Number(estrellas);
  if (!e || e < 1 || e > 5) return res.status(400).json({ error: 'estrellas 1-5' });
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.clientId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  if (!t.driverId) return res.status(409).json({ error: 'sin chofer' });
  db.prepare('INSERT INTO ratings(tripId,driverId,clientId,estrellas,comentario,creado) VALUES(?,?,?,?,?,?) ON CONFLICT(tripId) DO UPDATE SET estrellas=excluded.estrellas,comentario=excluded.comentario')
    .run(t.id, t.driverId, req.u.uid, e, comentario || '', Date.now());
  db.prepare('UPDATE trips SET estrellas=?,comentario=? WHERE id=?').run(e, comentario || '', t.id);
  const d = db.prepare('SELECT rating_sum,rating_n FROM drivers WHERE id=?').get(t.driverId);
  if (d) db.prepare('UPDATE drivers SET rating_sum=?,rating_n=? WHERE id=?').run((d.rating_sum || 0) + e, (d.rating_n || 0) + 1, t.driverId);
  res.json({ ok: true });
});

// ==================== COMPARTIR VIAJE ====================
// El cliente genera un link secreto para compartir su viaje en vivo.
app.post('/trips/:id/compartir', auth, (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE id=?').get(req.params.id);
  if (!t || t.clientId !== req.u.uid) return res.status(403).json({ error: 'no es tu viaje' });
  let tok = t.share_token;
  if (!tok) {
    tok = crypto.randomBytes(9).toString('hex');
    db.prepare('UPDATE trips SET share_token=? WHERE id=?').run(tok, t.id);
  }
  res.json({ token: tok, url: `https://taxixpress.solution-webs.com/viaje/${tok}` });
});

// Público: datos del viaje compartido + posición del taxi en vivo.
app.get('/compartir/:token', (req, res) => {
  const t = db.prepare('SELECT * FROM trips WHERE share_token=?').get(req.params.token);
  if (!t) return res.status(404).json({ error: 'no existe' });
  let chofer = null;
  if (t.driverId) {
    const d = db.prepare('SELECT nombre,carro,chapa,lat,lng,bearing FROM drivers WHERE id=?').get(t.driverId);
    if (d) chofer = { nombre: d.nombre, carro: d.carro, chapa: d.chapa, lat: d.lat, lng: d.lng, bearing: d.bearing };
  }
  res.json({
    status: t.status,
    oLat: t.oLat, oLng: t.oLng, dLat: t.dLat, dLng: t.dLng,
    oDireccion: t.oDireccion, dDireccion: t.dDireccion,
    vehiculo: t.vehiculo, chofer,
  });
});

// Info pública del chofer (foto, carro, rating) para mostrar al cliente
app.get('/drivers/:id', auth, (req, res) => {
  const d = db.prepare('SELECT id,nombre,foto,foto_carro,carro,chapa,rating_sum,rating_n FROM drivers WHERE id=?').get(req.params.id);
  if (!d) return res.status(404).json({ error: 'no existe' });
  res.json({ ...d, rating: d.rating_n ? (d.rating_sum / d.rating_n) : 0 });
});

// Admin: aprobar chofer, cambiar tarifas
function esAdmin(req, res) {
  if (req.headers['x-admin'] !== (process.env.ADMIN_KEY || 'admin123')) {
    res.status(403).json({ error: 'clave admin mala' });
    return false;
  }
  return true;
}
app.get('/admin/drivers', (req, res) => {
  if (!esAdmin(req, res)) return;
  res.json(db.prepare('SELECT * FROM drivers WHERE COALESCE(rechazado,0)=0 ORDER BY actualizado DESC LIMIT 100').all());
});
app.get('/admin/trips', (req, res) => {
  if (!esAdmin(req, res)) return;
  res.json(db.prepare('SELECT * FROM trips ORDER BY creado DESC LIMIT 50').all());
});
app.post('/admin/aprobar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const d = db.prepare('SELECT COALESCE(saldo,0) as saldo FROM drivers WHERE id=?').get(req.body.driverId);
  db.prepare('UPDATE drivers SET aprobado=1, rechazado=0, motivo=NULL WHERE id=?').run(req.body.driverId);
  // Saldo de bienvenida al aprobar (si está activado en el panel).
  if (cfg('saldo_inicial_activo', '0') === '1' && d && Number(d.saldo) === 0) {
    const monto = Number(cfg('saldo_inicial_monto', '1000')) || 0;
    if (monto > 0) db.prepare('UPDATE drivers SET saldo=? WHERE id=?').run(monto, req.body.driverId);
  }
  res.json({ ok: true });
});
app.post('/admin/rechazar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const id = req.body.driverId;
  const motivo = String(req.body.motivo || '').trim();
  const campo = String(req.body.campo || '').trim() || null;
  // No se borra: se marca como rechazado para poder avisarle al chofer.
  db.prepare('UPDATE drivers SET aprobado=0, rechazado=1, motivo=?, rechazo_campo=?, online=0 WHERE id=?')
    .run(motivo || null, campo, id);
  res.json({ ok: true });
});
// Elimina un chofer definitivamente (perfil, usuario y sus recargas).
app.post('/admin/eliminar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const id = req.body.driverId;
  db.prepare('DELETE FROM recargas WHERE driverId=?').run(id);
  db.prepare('DELETE FROM drivers WHERE id=?').run(id);
  db.prepare("DELETE FROM users WHERE id=? AND rol='chofer'").run(id);
  res.json({ ok: true });
});
app.post('/admin/tarifas', (req, res) => {
  if (req.headers['x-admin'] !== (process.env.ADMIN_KEY || 'admin123'))
    return res.status(403).json({ error: 'no admin' });
  if (req.body.base != null)
    db.prepare("UPDATE config SET valor=? WHERE clave='base'").run(String(req.body.base));
  if (req.body.precioKm != null)
    db.prepare("UPDATE config SET valor=? WHERE clave='precioKm'").run(String(req.body.precioKm));
  if (Array.isArray(req.body.tipos)) {
    const limpio = req.body.tipos.map((t) => ({
      id: String(t.id || '').trim() || 'auto',
      nombre: String(t.nombre || '').trim() || 'Auto',
      base: Number(t.base) || 0,
      km: Number(t.km) || 0,
      activo: t.activo !== false,
    }));
    db.prepare('INSERT INTO config(clave,valor) VALUES(?,?) ON CONFLICT(clave) DO UPDATE SET valor=excluded.valor')
      .run('tarifas_tipos', JSON.stringify(limpio));
  }
  res.json({ ok: true });
});

// ---- Admin: recargo por lluvia (automático) ----
app.get('/admin/lluvia', (req, res) => {
  if (!esAdmin(req, res)) return;
  res.json({
    lluvia: lluviaAhora,
    chequeo: lluviaChequeo,
    activo: cfg('lluvia_activo', '1') === '1',
    recargo: Number(cfg('lluvia_recargo', '350')) || 0,
    lat: cfg('lluvia_lat', '23.1136'),
    lng: cfg('lluvia_lng', '-82.3666'),
  });
});
app.post('/admin/lluvia', (req, res) => {
  if (!esAdmin(req, res)) return;
  const b = req.body || {};
  const put = db.prepare('INSERT INTO config(clave,valor) VALUES(?,?) ON CONFLICT(clave) DO UPDATE SET valor=excluded.valor');
  if (b.activo != null) put.run('lluvia_activo', b.activo ? '1' : '0');
  if (b.recargo != null) put.run('lluvia_recargo', String(Number(b.recargo) || 0));
  if (b.lat != null) put.run('lluvia_lat', String(Number(b.lat)));
  if (b.lng != null) put.run('lluvia_lng', String(Number(b.lng)));
  consultarLluvia();
  res.json({ ok: true });
});

// ---- Admin: tarifas fijas (aeropuerto, interprovincial) ----
app.get('/admin/tarifas-fijas', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare('SELECT * FROM tarifas_fijas ORDER BY orden ASC, id ASC').all();
  res.json(rows);
});
app.post('/admin/tarifas-fijas', (req, res) => {
  if (!esAdmin(req, res)) return;
  const b = req.body || {};
  const nombre = String(b.nombre || '').trim();
  if (!nombre) return res.status(400).json({ error: 'Falta el nombre' });
  const id = b.id ? Number(b.id) : null;
  const campos = {
    nombre,
    tipo: String(b.tipo || 'aeropuerto'),
    oTexto: String(b.oTexto || '').trim(),
    dTexto: String(b.dTexto || '').trim(),
    oLat: b.oLat != null ? Number(b.oLat) : null,
    oLng: b.oLng != null ? Number(b.oLng) : null,
    dLat: b.dLat != null ? Number(b.dLat) : null,
    dLng: b.dLng != null ? Number(b.dLng) : null,
    vehiculo: ['moto','triciclo','auto','confort'].includes(String(b.vehiculo)) ? String(b.vehiculo) : 'auto',
    precioUsd: Number(b.precioUsd) || 0,
    activa: b.activa === false || b.activa === 0 ? 0 : 1,
    orden: Number(b.orden) || 0,
  };
  if (id) {
    db.prepare(`UPDATE tarifas_fijas SET nombre=?,tipo=?,oTexto=?,dTexto=?,oLat=?,oLng=?,dLat=?,dLng=?,vehiculo=?,precioUsd=?,activa=?,orden=? WHERE id=?`)
      .run(campos.nombre, campos.tipo, campos.oTexto, campos.dTexto, campos.oLat, campos.oLng,
           campos.dLat, campos.dLng, campos.vehiculo, campos.precioUsd, campos.activa, campos.orden, id);
    res.json({ ok: true, id });
  } else {
    const r = db.prepare(`INSERT INTO tarifas_fijas(nombre,tipo,oTexto,dTexto,oLat,oLng,dLat,dLng,vehiculo,precioUsd,activa,orden,creado)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`)
      .run(campos.nombre, campos.tipo, campos.oTexto, campos.dTexto, campos.oLat, campos.oLng,
           campos.dLat, campos.dLng, campos.vehiculo, campos.precioUsd, campos.activa, campos.orden, Date.now());
    res.json({ ok: true, id: r.lastInsertRowid });
  }
});
app.post('/admin/tarifas-fijas/eliminar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const id = Number(req.body && req.body.id);
  if (!id) return res.status(400).json({ error: 'falta id' });
  db.prepare('DELETE FROM tarifas_fijas WHERE id=?').run(id);
  res.json({ ok: true });
});

// ---- Admin: pasarela SMS propia (app en tablet con tu SIM) ----
app.get('/admin/smsgw', (req, res) => {
  if (!esAdmin(req, res)) return;
  const pend = db.prepare("SELECT COUNT(*) n FROM sms_cola WHERE estado='pendiente'").get().n;
  res.json({ activa: cfg('sms_gateway', '0') === '1', key: cfg('smsgw_key', ''), pendientes: pend });
});
app.post('/admin/smsgw', (req, res) => {
  if (!esAdmin(req, res)) return;
  const activa = req.body && (req.body.activa === true || req.body.activa === 1);
  let key = req.body && req.body.key != null ? String(req.body.key).trim() : null;
  if (key === 'generar') {
    key = crypto.randomBytes(12).toString('hex');
  }
  const put = db.prepare('INSERT INTO config(clave,valor) VALUES(?,?) ON CONFLICT(clave) DO UPDATE SET valor=excluded.valor');
  put.run('sms_gateway', activa ? '1' : '0');
  if (key != null) put.run('smsgw_key', key);
  res.json({ ok: true, activa, key: cfg('smsgw_key', '') });
});
// Historial/estadísticas de SMS para el panel admin.
app.get('/admin/sms-historial', (req, res) => {
  if (!esAdmin(req, res)) return;
  const total = {};
  for (const r of db.prepare('SELECT estado, COUNT(*) n FROM sms_cola GROUP BY estado').all()) total[r.estado] = r.n;
  const hoyIni = new Date(); hoyIni.setHours(0, 0, 0, 0);
  const hoy = db.prepare(`SELECT
      SUM(CASE WHEN estado='enviado' THEN 1 ELSE 0 END) enviado,
      SUM(CASE WHEN estado='fallido' THEN 1 ELSE 0 END) fallido,
      COUNT(*) total
    FROM sms_cola WHERE creado >= ?`).get(hoyIni.getTime()) || {};
  const porDia = db.prepare(`SELECT
      strftime('%Y-%m-%d', creado/1000, 'unixepoch', 'localtime') dia,
      SUM(CASE WHEN estado='enviado' THEN 1 ELSE 0 END) enviado,
      SUM(CASE WHEN estado='fallido' THEN 1 ELSE 0 END) fallido,
      COUNT(*) total
    FROM sms_cola GROUP BY dia ORDER BY dia DESC LIMIT 14`).all();
  const ultimos = db.prepare('SELECT id,telefono,estado,intentos,creado,enviado FROM sms_cola ORDER BY id DESC LIMIT 50').all();
  res.json({ total, hoy, porDia, ultimos });
});
app.get('/admin/operadores', (req, res) => {
  if (!esAdmin(req, res)) return;
  const ops = db.prepare("SELECT id,nombre,usuario,activo,creado FROM users WHERE rol='operador' ORDER BY creado DESC").all();
  res.json(ops);
});
app.post('/admin/operadores', (req, res) => {
  if (!esAdmin(req, res)) return;
  const nombre = String(req.body.nombre || '').trim();
  const usuario = String(req.body.usuario || '').trim().toLowerCase();
  const clave = String(req.body.clave || '');
  if (!nombre || !usuario) return res.status(400).json({ error: 'Faltan el nombre o el usuario' });
  if (clave.length < 6) return res.status(400).json({ error: 'La contraseña debe tener al menos 6 caracteres' });
  const existe = db.prepare("SELECT id FROM users WHERE rol='operador' AND lower(usuario)=?").get(usuario);
  if (existe) return res.status(409).json({ error: 'Ese usuario ya existe' });
  const id = 'op_' + crypto.randomBytes(6).toString('hex');
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(clave, salt, 32).toString('hex');
  db.prepare("INSERT INTO users(id,nombre,usuario,rol,clave_hash,clave_salt,activo,creado) VALUES(?,?,?,'operador',?,?,1,?)")
    .run(id, nombre, usuario, hash, salt, Date.now());
  res.json({ ok: true, id });
});
app.post('/admin/operadores/estado', (req, res) => {
  if (!esAdmin(req, res)) return;
  db.prepare("UPDATE users SET activo=? WHERE id=? AND rol='operador'").run(req.body.activo ? 1 : 0, req.body.id);
  res.json({ ok: true });
});
app.post('/admin/operadores/clave', (req, res) => {
  if (!esAdmin(req, res)) return;
  const clave = String(req.body.clave || '');
  if (clave.length < 6) return res.status(400).json({ error: 'La contraseña debe tener al menos 6 caracteres' });
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(clave, salt, 32).toString('hex');
  db.prepare("UPDATE users SET clave_hash=?, clave_salt=? WHERE id=? AND rol='operador'").run(hash, salt, req.body.id);
  res.json({ ok: true });
});
app.post('/admin/operadores/eliminar', (req, res) => {
  if (!esAdmin(req, res)) return;
  db.prepare("DELETE FROM users WHERE id=? AND rol='operador'").run(req.body.id);
  res.json({ ok: true });
});

// Versiones y novedades (admin)
function setCfg(clave, valor) {
  db.prepare('INSERT INTO config(clave,valor) VALUES(?,?) ON CONFLICT(clave) DO UPDATE SET valor=excluded.valor')
    .run(clave, String(valor));
}
app.get('/admin/version', (req, res) => {
  if (!esAdmin(req, res)) return;
  const leer = (app) => {
    let nov = [];
    try { nov = JSON.parse(cfg('novedades_' + app, '[]')); } catch (_) {}
    return {
      version: cfg('version_' + app, '1.0.0'),
      url: cfg('url_' + app, ''),
      obligatoria: cfg('obligatoria_' + app, '1') === '1',
      novedades: Array.isArray(nov) ? nov : [],
    };
  };
  res.json({ cliente: leer('cliente'), chofer: leer('chofer') });
});
app.post('/admin/version', (req, res) => {
  if (!esAdmin(req, res)) return;
  for (const app of ['cliente', 'chofer']) {
    const d = req.body[app];
    if (!d) continue;
    if (d.version != null) setCfg('version_' + app, String(d.version).trim());
    if (d.url != null) setCfg('url_' + app, String(d.url).trim());
    if (d.obligatoria != null) setCfg('obligatoria_' + app, d.obligatoria ? '1' : '0');
    if (d.novedades != null) {
      let lista = d.novedades;
      if (typeof lista === 'string') lista = lista.split('\n').map(s => s.trim()).filter(Boolean);
      setCfg('novedades_' + app, JSON.stringify(Array.isArray(lista) ? lista : []));
    }
  }
  res.json({ ok: true });
});

// ---- Admin: comisión, billetera y recargas ----
app.get('/admin/comision', (req, res) => {
  if (!esAdmin(req, res)) return;
  res.json({
    comision_porc: Number(cfg('comision_porc', '15')) || 15,
    saldo_minimo: Number(cfg('saldo_minimo', '500')) || 500,
    recarga_minima: Number(cfg('recarga_minima', '1500')) || 1500,
    pago_tarjeta: cfg('pago_tarjeta', ''),
    pago_telefono: cfg('pago_telefono', ''),
    datos_pago: cfg('datos_pago', ''),
    saldo_inicial_activo: cfg('saldo_inicial_activo', '0') === '1',
    saldo_inicial_monto: Number(cfg('saldo_inicial_monto', '1000')) || 0,
  });
});
app.post('/admin/comision', (req, res) => {
  if (!esAdmin(req, res)) return;
  const { comision_porc, saldo_minimo, recarga_minima, pago_tarjeta, pago_telefono, datos_pago, saldo_inicial_activo, saldo_inicial_monto } = req.body;
  if (comision_porc != null) setCfg('comision_porc', String(Number(comision_porc) || 0));
  if (saldo_minimo != null) setCfg('saldo_minimo', String(Number(saldo_minimo) || 0));
  if (recarga_minima != null) setCfg('recarga_minima', String(Number(recarga_minima) || 0));
  if (pago_tarjeta != null) setCfg('pago_tarjeta', String(pago_tarjeta));
  if (pago_telefono != null) setCfg('pago_telefono', String(pago_telefono));
  if (datos_pago != null) setCfg('datos_pago', String(datos_pago));
  if (saldo_inicial_activo != null) setCfg('saldo_inicial_activo', saldo_inicial_activo ? '1' : '0');
  if (saldo_inicial_monto != null) setCfg('saldo_inicial_monto', String(Number(saldo_inicial_monto) || 0));
  res.json({ ok: true });
});
// Enlace del grupo de WhatsApp de choferes
app.get('/admin/whatsapp', (req, res) => {
  if (!esAdmin(req, res)) return;
  res.json({ url: cfg('whatsapp_choferes', '') });
});
app.post('/admin/whatsapp', (req, res) => {
  if (!esAdmin(req, res)) return;
  setCfg('whatsapp_choferes', String(req.body.url || '').trim());
  res.json({ ok: true });
});

// Saldos de los choferes
app.get('/admin/saldos', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare('SELECT id,nombre,telefono,categoria,categoria as tipo,COALESCE(saldo,0) as saldo,aprobado FROM drivers WHERE COALESCE(rechazado,0)=0 ORDER BY saldo ASC').all();
  res.json(rows);
});

// Clientes registrados (nombre y teléfono)
app.get('/admin/clientes', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT id, nombre, telefono, usuario, COALESCE(activo,1) as activo, COALESCE(saldo,0) as saldo, creado
    FROM users WHERE rol='cliente' ORDER BY creado DESC`).all();
  res.json(rows);
});

// Recargas (pendientes primero)
app.get('/admin/recargas', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT r.*, d.nombre as driverNombre, d.telefono as driverTelefono, COALESCE(d.saldo,0) as saldo
    FROM recargas r LEFT JOIN drivers d ON d.id=r.driverId
    ORDER BY (r.estado='pendiente') DESC, r.creado DESC LIMIT 100`).all();
  res.json(rows);
});

// Recargas de clientes
app.get('/admin/recargas-cliente', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT r.*, u.nombre as clienteNombre, u.telefono as clienteTelefono, COALESCE(u.saldo,0) as saldo
    FROM recargas_clientes r LEFT JOIN users u ON u.id=r.userId
    ORDER BY r.creado DESC LIMIT 100`).all();
  res.json(rows);
});

// Registro de SMS de recarga (auto): aprobadas, pendientes, rechazadas o duplicadas.
app.get('/admin/recargas-sms', (req, res) => {
  if (!esAdmin(req, res)) return;
  const estado = String(req.query.estado || '').trim();
  const rows = estado
    ? db.prepare('SELECT * FROM recargas_sms WHERE estado=? ORDER BY creado DESC LIMIT 100').all(estado)
    : db.prepare('SELECT * FROM recargas_sms ORDER BY creado DESC LIMIT 100').all();
  res.json(rows);
});

// Recargas SMS que quedaron en revisión (el auto-proceso no pudo acreditarlas).
app.get('/admin/recargas-sms-pend', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare("SELECT * FROM recargas_sms WHERE estado='recibido' ORDER BY creado DESC LIMIT 100").all();
  res.json(rows);
});

// Acredita manualmente una recarga SMS en revisión al usuario/chofer elegido.
app.post('/admin/recarga-sms/aprobar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const r = db.prepare('SELECT * FROM recargas_sms WHERE id=?').get(req.body.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  if (r.estado !== 'pendiente' && r.estado !== 'recibido') return res.status(409).json({ error: 'ya fue resuelta' });
  const monto = Number(req.body.monto) > 0 ? Number(req.body.monto) : (Number(r.monto) || 0);
  if (!(monto > 0)) return res.status(400).json({ error: 'monto inválido' });
  const tel = String(req.body.telefono || r.telefono || '').replace(/\D/g, '');
  const uid = String(req.body.userId || ('t_' + tel));
  const txid = r.txid || null;
  if (txid) {
    const dupC = db.prepare('SELECT id FROM recargas_clientes WHERE txid=?').get(txid);
    const dupD = db.prepare('SELECT id FROM recargas WHERE txid=?').get(txid);
    if (dupC || dupD) return res.status(409).json({ error: 'esa transacción (txid) ya fue acreditada' });
  }
  const esChofer = !!db.prepare('SELECT id FROM drivers WHERE id=?').get(uid);
  const esCliente = !!db.prepare('SELECT id FROM users WHERE id=?').get(uid);
  if (!esChofer && !esCliente) return res.status(404).json({ error: 'el teléfono no es cliente ni chofer' });
  let tipo;
  if (esChofer) {
    db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(monto, uid);
    db.prepare('INSERT INTO recargas(driverId,monto,estado,via,txid,creado,resuelto) VALUES(?,?,?,?,?,?,?)')
      .run(uid, monto, 'aprobada', 'sms-manual', txid, Date.now(), Date.now());
    tipo = 'chofer';
  } else {
    db.prepare('UPDATE users SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(monto, uid);
    db.prepare('INSERT INTO recargas_clientes(userId,telefono,monto,estado,via,txid,creado,resuelto) VALUES(?,?,?,?,?,?,?,?)')
      .run(uid, '+' + tel, monto, 'aprobada', 'sms-manual', txid, Date.now(), Date.now());
    tipo = 'cliente';
  }
  db.prepare("UPDATE recargas_sms SET estado='aprobada', motivo=? WHERE id=?").run('aprobada manual (' + tipo + ' +' + monto + ')', r.id);
  res.json({ ok: true, tipo, uid, monto });
});

app.post('/admin/recarga-sms/rechazar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const r = db.prepare('SELECT id FROM recargas_sms WHERE id=?').get(req.body.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  db.prepare("UPDATE recargas_sms SET estado='rechazada', motivo=? WHERE id=?")
    .run(String(req.body.motivo || 'rechazada por el admin'), req.body.id);
  res.json({ ok: true });
});

// Solo el conteo/última recarga pendiente (para notificaciones de la app admin)
app.get('/admin/recargas-pend', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT r.id, r.monto, r.creado, d.nombre as driverNombre, d.telefono as driverTelefono
    FROM recargas r LEFT JOIN drivers d ON d.id=r.driverId
    WHERE r.estado='pendiente' ORDER BY r.creado DESC`).all();
  const smsCount = db.prepare("SELECT COUNT(*) c FROM recargas_sms WHERE estado='recibido'").get().c;
  res.json({ count: rows.length + smsCount, smsCount, ultima: rows[0] || null });
});
// Choferes pendientes de aprobación (para avisar a la app admin)
app.get('/admin/choferes-pend', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT id, nombre, telefono, categoria, actualizado
    FROM drivers WHERE COALESCE(aprobado,0)=0 AND COALESCE(rechazado,0)=0
    ORDER BY actualizado DESC`).all();
  res.json({ count: rows.length, ultimo: rows[0] || null });
});

// Admin: vehículos ("Mi Garaje") pendientes de aprobación
app.get('/admin/vehiculos', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT v.*, d.nombre as driverNombre, d.telefono as driverTelefono
    FROM vehiculos v LEFT JOIN drivers d ON d.id=v.driverId
    WHERE COALESCE(v.aprobado,0)=0 AND COALESCE(v.rechazado,0)=0 ORDER BY v.creado DESC LIMIT 100`).all();
  res.json(rows);
});
app.get('/admin/vehiculos-pend', (req, res) => {
  if (!esAdmin(req, res)) return;
  const rows = db.prepare(`SELECT v.id, v.categoria, v.marca, v.modelo, v.creado, d.nombre as driverNombre
    FROM vehiculos v LEFT JOIN drivers d ON d.id=v.driverId
    WHERE COALESCE(v.aprobado,0)=0 AND COALESCE(v.rechazado,0)=0 ORDER BY v.creado DESC`).all();
  res.json({ count: rows.length, ultimo: rows[0] || null });
});
// Resumen de vehículos por categoría (para el panel)
app.get('/admin/vehiculos-resumen', (req, res) => {
  if (!esAdmin(req, res)) return;
  const filas = db.prepare("SELECT COALESCE(categoria,'?') as categoria, COUNT(*) as total, SUM(CASE WHEN aprobado=1 THEN 1 ELSE 0 END) as aprobados FROM vehiculos GROUP BY categoria ORDER BY total DESC").all();
  const total = filas.reduce((a, x) => a + (Number(x.total) || 0), 0);
  res.json({ total, filas });
});
app.post('/admin/vehiculo/aprobar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const v = db.prepare('SELECT * FROM vehiculos WHERE id=?').get(req.body.id);
  if (!v) return res.status(404).json({ error: 'no existe' });
  db.prepare('UPDATE vehiculos SET aprobado=1, rechazado=0, motivo=NULL WHERE id=?').run(v.id);
  // Si el chofer no tiene un vehículo activo, este queda como activo.
  const act = db.prepare('SELECT COUNT(*) n FROM vehiculos WHERE driverId=? AND activo=1 AND aprobado=1 AND COALESCE(rechazado,0)=0').get(v.driverId).n;
  if (!act) { db.prepare('UPDATE vehiculos SET activo=1 WHERE id=?').run(v.id); sincronizarChofer(v.driverId); }
  res.json({ ok: true });
});
app.post('/admin/vehiculo/rechazar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const motivo = String(req.body.motivo || '').trim();
  db.prepare('UPDATE vehiculos SET aprobado=0, rechazado=1, activo=0, motivo=? WHERE id=?').run(motivo || null, req.body.id);
  res.json({ ok: true });
});
app.post('/admin/recarga/aprobar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const r = db.prepare('SELECT * FROM recargas WHERE id=?').get(req.body.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  if (r.estado !== 'pendiente') return res.status(409).json({ error: 'ya fue resuelta' });
  db.prepare("UPDATE recargas SET estado='aprobada', resuelto=? WHERE id=?").run(Date.now(), r.id);
  db.prepare('UPDATE drivers SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(Number(r.monto) || 0, r.driverId);
  res.json({ ok: true });
});
app.post('/admin/recarga/rechazar', (req, res) => {
  if (!esAdmin(req, res)) return;
  db.prepare("UPDATE recargas SET estado='rechazada', resuelto=? WHERE id=?").run(Date.now(), req.body.id);
  res.json({ ok: true });
});
// Recargas manuales de clientes (comprobante pegado) - aprobar/rechazar
app.post('/admin/recarga-cliente/aprobar', (req, res) => {
  if (!esAdmin(req, res)) return;
  const r = db.prepare('SELECT * FROM recargas_clientes WHERE id=?').get(req.body.id);
  if (!r) return res.status(404).json({ error: 'no existe' });
  if (r.estado !== 'pendiente') return res.status(409).json({ error: 'ya fue resuelta' });
  const monto = Number(req.body.monto) > 0 ? Number(req.body.monto) : (Number(r.monto) || 0);
  if (!(monto > 0)) return res.status(400).json({ error: 'monto inválido' });
  db.prepare('UPDATE users SET saldo = COALESCE(saldo,0) + ? WHERE id=?').run(monto, r.userId);
  db.prepare("UPDATE recargas_clientes SET estado='aprobada', monto=?, resuelto=? WHERE id=?").run(monto, Date.now(), r.id);
  res.json({ ok: true, monto });
});
app.post('/admin/recarga-cliente/rechazar', (req, res) => {
  if (!esAdmin(req, res)) return;
  db.prepare("UPDATE recargas_clientes SET estado='rechazada', motivo=?, resuelto=? WHERE id=?")
    .run(String(req.body.motivo || 'rechazada por el admin'), Date.now(), req.body.id);
  res.json({ ok: true });
});

// Versión de la app de administración (protegida)
app.get('/admin/version-admin', (req, res) => {
  if (!esAdmin(req, res)) return;
  let nov = [];
  try { nov = JSON.parse(cfg('novedades_admin', '[]')); } catch (_) {}
  res.json({
    version: cfg('version_admin', '1.0.0'),
    url: cfg('url_admin', 'https://taxixpress.solution-webs.com/api/admin/apk'),
    obligatoria: cfg('obligatoria_admin', '1') === '1',
    novedades: Array.isArray(nov) ? nov : [],
  });
});

io.use((socket, next) => {
  const t = socket.handshake.auth && socket.handshake.auth.token;
  if (!t) return next();
  try { socket.u = jwt.verify(t, JWT_SECRET); } catch {}
  next();
});
io.on('connection', (socket) => {
  socket.on('soy_chofer', () => socket.join('choferes'));
  socket.on('ver_viaje', (id) => socket.join('trip_' + id));
  socket.on('mi_pos', (d) => {
    if (!socket.u || d == null || d.lat == null) return;
    db.prepare('UPDATE drivers SET lat=?,lng=?,actualizado=? WHERE id=?')
      .run(d.lat, d.lng, Date.now(), socket.u.uid);
    // Retransmite al viaje activo para que el cliente vea su taxi en vivo
    if (d.tripId != null) {
      io.to('trip_' + d.tripId).emit('pos_chofer',
        { lat: d.lat, lng: d.lng, driverId: socket.u.uid, tripId: d.tripId });
    }
  });
});

// Solo escucha en localhost: el acceso público va por el proxy (nginx+PHP) con HTTPS.
server.listen(PORT, '127.0.0.1', () => console.log('TaxiXpress backend en puerto ' + PORT));
