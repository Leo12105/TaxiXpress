# Security — TaxiXpress

Resumen de la auditoría de seguridad no invasiva (2026-09-15) y estado de
remediación. No contiene secretos: los valores sensibles se mantienen solo en
los `.env` de cada servidor.

## Estado de remediación

| # | Hallazgo | Severidad | Estado |
|---|---|---|---|
| H1 | Login de cliente solo con nombre+teléfono (sin verificación) | Alta | Pendiente |
| H2 | Sin rate-limiting (login, OTP, clave admin) | Alta | Pendiente |
| H3 | Clave de administrador corta / reutilizada | Alta | Pendiente (rotar) |
| H4 | `/otp/enviar` público sin límite (abuso de SMS) | Alta | Pendiente |
| M1 | `/fotos` sirve documentos de chofer sin autenticación | Media | Pendiente |
| M2 | Clave de admin en query string (`/admin/apk?clave=`) | Media | Pendiente |
| M3 | Permisos de `.env`/`taxicuba.db` demasiado abiertos | Media | **Corregido** (chmod 600) |
| M4 | OTP con `Math.random()` (no criptográfico) | Media | **Corregido** (`crypto.randomInt`) |
| M5 | Subida de archivos sin validar contenido real | Media | Pendiente |
| L1 | CORS abierto en el backend | Baja | Pendiente |
| L2 | Valores por defecto inseguros (JWT/ADMIN_KEY) | Baja | **Corregido** (JWT fallback aleatorio) |
| L3 | APK de admin firmado con clave de debug | Baja | Pendiente |
| L4 | Cabeceras de seguridad ausentes (HSTS/CSP/X-Frame-Options) | Baja | Pendiente |
| L5 | JWT de 60 días sin revocación | Baja | Pendiente |
| L6 | 4 vulnerabilidades moderadas (`qs`, `uuid`) | Baja | Pendiente (`npm audit fix`) |
| L7 | Backup en el home sin revisar | Baja | Pendiente |

## Hallazgos (detalle)

### Alta

- **H1 · Login de cliente sin verificación.** `POST /auth/cliente` autentica
  solo con `nombre` + `telefono` (sin OTP ni contraseña). Permite suplantar a
  cualquier cliente. *Fix:* exigir OTP antes de emitir token.
- **H2 · Sin rate-limiting.** No hay límite de intentos en login, OTP ni clave
  de admin. *Fix:* `express-rate-limit` (o limitador en memoria) en rutas
  sensibles.
- **H3 · Clave admin débil.** La clave de Habana es corta y coincide con otra
  credencial del usuario. *Fix:* clave aleatoria larga, distinta de cualquier
  otra credencial.
- **H4 · Abuso de SMS.** `/otp/enviar` es público y envía un SMS real a
  cualquier número. *Fix:* limitar por número/IP o captcha.

### Media

- **M1 · Documentos expuestos.** `/fotos/<archivo>` sirve licencias, matrículas
  y selfies sin autenticación. *Fix:* servir `/fotos` tras autenticación o con
  URLs firmadas.
- **M2 · Clave en query.** `/admin/apk?clave=` deja la clave en logs e
  historial. *Fix:* usar cabecera `x-admin` (ya soportada) en vez de query.
- **M3 · Permisos de archivos.** `.env` y `taxicuba.db` eran legibles por
  otros usuarios locales. **Corregido** (`chmod 600`).
- **M4 · OTP predecible.** `Math.random()` en vez de CSPRNG. **Corregido**
  (`crypto.randomInt`).
- **M5 · Uploads sin validar.** La extensión se decide por el `mimetype` que
  declara el cliente; no se comprueba que sea una imagen. *Fix:* validar magic
  bytes (`file-type`/`sharp`).

### Baja

- **L1** CORS `*` (mitigado: backend no expuesto y el proxy no reenvía la
  cabecera).
- **L2** Fallback inseguro de `JWT_SECRET`/`ADMIN_KEY`. **Corregido** para
  `JWT_SECRET` (fallback aleatorio).
- **L3** APK admin firmado con debug.
- **L4** Sin HSTS/CSP/X-Frame-Options/X-Content-Type-Options.
- **L5** JWT de 60 días sin revocación.
- **L6** `npm audit`: 4 moderadas (`qs` vía express, `uuid` vía gaxios).
- **L7** `~/backend_leo.tgz` sin revisar.

## Controles correctos (verificados)

- Puertos de backend y base de datos no expuestos a Internet.
- TLS 1.2/1.3 (sin TLS 1.0/1.1); certificado Let's Encrypt válido.
- `.env`, `.git`, `server.js` y `package.json` no servidos por la web.
- Sin listados de directorio.
- `DEV_OTP=0` en producción.
- Aislamiento de provincias (claves admin independientes por backend).
- Hashes de contraseña con `scryptSync` + salt; SQL con prepared statements.

## Actualización (2026-09-17)

Correcciones aplicadas y desplegadas (Habana y Holguín):

| # | Hallazgo | Estado |
|---|---|---|
| H2 | Sin rate-limiting | **Corregido** (límites por identificador en login/OTP y por IP en `/admin`) |
| H3 | Clave admin corta | **Corregido** (rotada a 48 caracteres aleatorios en ambas provincias) |
| H4 | Abuso de `/otp/enviar` | **Corregido** (máx. 3 por teléfono / 15 min) |
| M5 | Uploads sin validar contenido | **Corregido** (se validan los *magic bytes*: solo jpg/png/webp reales) |
| L1 | CORS abierto | **Corregido** (solo orígenes propios) |
| L4 | Sin cabeceras de seguridad | **Corregido** (`nosniff`, `X-Frame-Options`, `HSTS`, `Referrer-Policy`, vía proxy PHP) |

Nuevos hallazgos corregidos en esta revisión:

| Hallazgo | Severidad | Estado |
|---|---|---|
| El precio y la distancia del viaje los ponía el cliente (se podía pedir por 1 CUP) | Alta | **Corregido** (se calculan en el servidor; se respeta la distancia de la app si es ≥ la línea recta) |
| `/drivers/login` emitía token sin contraseña si la cuenta no tenía clave | Alta | **Corregido** (ahora exige contraseña siempre) |
| Node escuchaba en `0.0.0.0` (3000/3001) | Media | **Corregido** (solo `127.0.0.1`; el acceso va por el proxy) |
| Permisos de `server.js`/`admin.html` en 664 | Baja | **Corregido** (640) |

Pendientes conocidos:
- **H1** OTP para clientes (decisión de producto; hoy el cliente entra solo con nombre+teléfono).
- **M1** `/fotos` público (requiere que las apps envíen token al pedir imágenes).
- **M2** clave admin en query al descargar el APK del panel.
- **L3** la app admin sigue firmada con la clave de debug.
- **L5** JWT de 60 días sin revocación.
- **L6** `npm audit fix` (4 moderadas).
- `allowBackup` de las apps y verificación de firma del auto-actualizador.

## Cómo reportar vulnerabilidades

Abre un issue o contacta al administrador del proyecto. No publiques
explotaciones ni datos sensibles.
