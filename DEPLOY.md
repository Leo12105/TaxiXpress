# TaxiXpress — Despliegue multi-provincia

La app soporta **provincias** (La Habana y Holguín) con un selector al
entrar/autenticar en cliente, chofer y admin. Cada provincia es una **instancia
de backend independiente** (base de datos, tarifas, choferes y clave de admin
propias). El código del backend es el mismo; la provincia se configura por
variables de entorno.

## Provincias

| id | Nombre | Backend | Centro (lat, lng) |
|---|---|---|---|
| `habana` | La Habana | `https://taxixpress.solution-webs.com/api` | 23.1136, -82.3666 |
| `holguin` | Holguín | `https://taxixpress.solution-webs.com/api-holguin` | 20.8869, -76.2592 |

Las URLs por provincia se definen en `lib/api.dart` de cada app vía
`String.fromEnvironment` (default = producción). Para compilar contra un
entorno local se pasan con `--dart-define`:

```
flutter build web --release \
  --dart-define=API_HABANA=http://192.168.0.109:3000 \
  --dart-define=API_HOLGUIN=http://192.168.0.109:3001
```

## Backend (variables de entorno)

`taxicuba_backend/server.js` lee:

| Variable | Default | Uso |
|---|---|---|
| `PORT` | `3000` | Puerto HTTP |
| `JWT_SECRET` | — | Firma de tokens |
| `ADMIN_KEY` | — | Clave del panel admin (`x-admin`) |
| `TRUSTID_API_KEY` | — | Envío de OTP por SMS (TrustID) |
| `DEV_OTP` | — | `1` = devuelve el código OTP en la respuesta (pruebas) |
| `REGION_LAT` | `23.1136` | Bias de geocodificación (Photon) |
| `REGION_LNG` | `-82.3666` | Bias de geocodificación (Photon) |
| `TELEGRAM_BOT_TOKEN` | — | Token del bot de Telegram para notificaciones |
| `TELEGRAM_CHAT_ID` | — | Chat de Telegram que recibe las notificaciones |

Al registrarse un chofer (`POST /drivers/solicitud`), el backend envía un
mensaje a Telegram con sus datos (nombre, teléfono, vehículo y chapa). Si las
variables de Telegram están vacías, la notificación se omite silenciosamente.

## Producción (bare Node + Apache)

Cada provincia corre su propio proceso `server.js` con su DB y `.env`. El
frontend Apache usa un proxy PHP por provincia:

- La Habana: `public_html/api/index.php` → `http://127.0.0.1:3000`
- Holguín: `public_html/api-holguin/index.php` → `http://127.0.0.1:3001`

### Añadir una provincia nueva (ej. Holguín)

1. Copiar el backend a una carpeta propia, p. ej. `~/cubamovil_backend_holguin/`.
2. `.env` con `PORT=3001`, `REGION_LAT=20.8869`, `REGION_LNG=-76.2592`,
   `ADMIN_KEY` propia, `TRUSTID_API_KEY` y `JWT_SECRET`.
3. `npm install` y arrancar: `node server.js`.
4. Cron de arranque + health-check (ver `crontab_cubamovil`):

```
@reboot cd /home/leo/cubamovil_backend_holguin && /home/leo/node/bin/node server.js >> backend.log 2>&1 &
*/3 * * * * curl -s --max-time 5 http://127.0.0.1:3001/salud > /dev/null || (cd /home/leo/cubamovil_backend_holguin && setsid /home/leo/node/bin/node server.js >> backend.log 2>&1 < /dev/null &)
```

5. Proxy Apache: crear `public_html/api-holguin/` con un `index.php` idéntico
   al de `/api` pero apuntando `$BACKEND = 'http://127.0.0.1:3001'`, y el
   `.htaccess` de rewrite igual.
6. Compilar los APKs (cliente/chofer/admin) con el selector y publicarlos en
   `public_html/descargas/`.

## Añadir otra provincia a las apps

En cada `lib/api.dart` (cliente, chofer y admin) añadir la entrada al listado
`provincias` con su `id`, `nombre`, `base` y (en cliente/chofer) `lat`/`lng`.
El selector y el centro del mapa se adaptan automáticamente.
