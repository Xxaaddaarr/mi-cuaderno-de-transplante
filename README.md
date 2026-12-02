# Mi Cuaderno Tx

App de control de medicación y automonitoreo para pacientes con trasplante renal. Reemplaza el cuaderno de papel: recuerda cada toma a su hora, registra controles y análisis, y deja que el equipo de trasplante vea el seguimiento.

Esta app registra y recuerda. No da indicaciones médicas: las dosis las define el equipo de trasplante.

## Partes

| Carpeta | Qué es |
|---|---|
| `web/` | La interfaz (una sola página). Se publica en GitHub Pages y va incluida dentro de la app de Android. |
| `web/equipo/` | Manifiesto, íconos y service worker de la **app del equipo** (PC y celular, instalable): la misma página en modo panel, en `…/equipo/`. |
| `app/` | App de Android (Expo). Muestra la página y programa las alarmas nativas. |
| `supabase/` | Base de datos: tablas y reglas de acceso. |

## Cómo funciona

- **Datos:** Supabase (Postgres). La página guarda primero en el celular y sube los cambios cuando hay internet (`outbox` en `web/src/app.html`).
- **Acceso:** cada paciente escribe solo sus datos. El paciente da acceso de solo lectura a un médico con `grant_access(email)`.
- **Cambios de tratamiento:** cada cambio de dosis, horario o frecuencia es una versión con fecha en `med_versions`, así el historial conserva la dosis de cada día.
- **Alarmas:** la página envía a la app las tomas de los próximos días y la app las programa como alarmas de reloj (`setAlarmClock`), que Android no retrasa por ahorro de batería. Si no se confirma, repite a los 10, 20, 30, 45 y 60 minutos.

## Comandos

```bash
cd web && npm install && npm run build      # genera web/dist/index.html, web/dist/equipo/ y app/src/webapp.js
```

```bash
cd app && npx eas-cli@latest build -p android --profile preview   # APK en la nube de Expo
```

La página publicada vive en la rama `gh-pages` (copia de `web/dist/`): la del paciente en la raíz y la app del equipo en `equipo/`.

## Cuentas de pacientes y alta

- Las cuentas las crea la unidad: **Pacientes → Crear cuenta de paciente** (admin o médico), con contraseña temporal y un mensaje listo para WhatsApp. La app del paciente ya no ofrece registrarse.
- Un paciente solo aparece en el panel cuando la unidad lo **da de alta** (`patients.enrolled`). Quien se registre por otra vía queda en **Esperando alta**.
- El admin puede dar una **nueva contraseña temporal** (no a otro admin). Todo queda en `staff_log`.
- Al primer ingreso el paciente acepta el **consentimiento de datos** (Ley N.° 29733); queda `consent_at` y `consent_version`.

## Receta con foto

**Mi plan → Actualizar con foto de la receta.** El texto se lee dentro del celular con Tesseract.js (sin servicios externos; la foto no sale del equipo). Los archivos del lector se publican en `ocr/` y se descargan la primera vez (~6 MB). `parseReceta()` entiende el formato MINSA/SIS (C/12 HORAS, MEDIA DOSIS, 1 VEZ SEMANAL, POR N DÍAS, pasos de bajada en OBS) y arma una pantalla de revisión: nada se guarda sin confirmar.

## Respaldos

Cada día a las 05:17 (Lima) el workflow `.github/workflows/respaldo.yml` exporta todas las tablas (`scripts/respaldo.py`, solo lectura), las cifra con AES-256 y las guarda 90 días como artefacto **respaldo-cifrado** en GitHub Actions. Necesita dos secretos del repositorio: `SUPABASE_ACCESS_TOKEN` (Supabase → Account → Access Tokens) y `BACKUP_PASSPHRASE` (frase larga que guardas tú; sin ella el respaldo no se puede abrir). El workflow tiene que estar en la rama `main`.

Restaurar:

```bash
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in respaldo-AAAA-MM-DD.tgz.enc -out respaldo.tgz
tar -xzf respaldo.tgz
python3 scripts/restaurar.py respaldo > restaurar.sql   # luego pegar en Supabase → SQL Editor
```

La restauración solo agrega lo que falte (no borra ni pisa filas).

## Guía para pacientes

`web/guia/` se publica en `…/guia/`: instalar, entrar, cargar la receta, dejar lista la alarma, el día a día y qué hacer si algo falla.
