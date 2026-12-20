# Caffè Amalfi POS — Desktop Flutter

Aplicación Flutter de escritorio, separada de la Beta React/Tauri que se
conserva en `apps/beta`.

## Funcionalidad

- POS local, mesas y salón, precuentas, comandas, cocina/barra, inventario,
  caja, reportes, auditoría y configuración;
- perfiles locales y permisos, con un entorno demo aislado en memoria;
- ventas y movimientos de inventario transaccionales en SQLite;
- tema claro, oscuro y sistema, con preferencia guardada por terminal;
- identidad visual Amalfi con iconos SVG y fotografía de café integrada como
  fondo de pantalla completa, viñeta suave y onda vectorial inferior;
- eslogan del Dashboard y firma de marca del sidebar en tipografía nativa,
  sin usar imágenes rasterizadas de texto;
- Dashboard con tarjetas de superficie limpia, estados vacíos informativos y
  onda inferior vectorial adaptada al tema.

La integración con Supabase está implementada para enviar la outbox de
`confirm_sale` (recibos estrictos, conflictos retenidos y snapshot del motor).
El resto de operaciones de la outbox y la impresión física siguen pendientes.

## Datos locales

La base se crea en el directorio Application Support de Windows, bajo
`Caffe Amalfi POS/amalfi_pos.sqlite3`. La aplicación no lee ni modifica el
`localStorage` de la Beta.

Los recursos visuales compartidos están en
[`packages/amalfi_brand_assets`](../../packages/amalfi_brand_assets/README.md).

## Ejecución

```powershell
Set-Location apps/desktop
flutter pub get
flutter run -d windows
```

Acceso remoto opcional (sin estas variables el inicio/PIN/demo son
explícitamente locales, sin login Supabase ni sincronización):

```powershell
flutter run -d windows `
  --dart-define=SUPABASE_ENVIRONMENT=staging `
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=<publishable-key>
```

`SUPABASE_ENVIRONMENT` es obligatorio cuando hay URL y clave: acepta `staging` o
`production` y solo admite el host explícito de cada entorno (allowlist). Se
rechazan HTTP, hosts desconocidos, credenciales incrustadas, puertos distintos de
443, rutas, consultas y fragmentos. No existe un valor por defecto de producción.
La clave debe ser `sb_publishable_...` o un JWT anon estructuralmente válido;
se rechazan claves secretas, service_role y referencias JWT de otro proyecto.
La verificación criptográfica y pertenencia de la clave pública corresponde al servidor.
El botón de prueba de conexión de Configuración lee la misma URL desde
`SUPABASE_URL` y la clave desde `SUPABASE_PUBLISHABLE_KEY`.

La sesión de Supabase ya no se guarda en SQLite. En Windows se almacena en el
Credential Manager mediante `SecureSessionStore`; si el almacenamiento seguro no
está disponible o falla, la sincronización queda deshabilitada y la app no
reutiliza ningún token inseguro. Un token legacy en la preferencia
`supabase.access_token` se migra una sola vez y solo se borra tras verificar la
copia segura. La migración legacy se conserva; un access token legacy solo
puede adoptarse si también tiene refresh token, tras comprobar issuer/exp y
verificar `/auth/v1/user`. Sin refresh token no se autoriza: exige login real y
se conserva la copia legacy segura sin reenviarla.

Con configuración completa, el inicio requiere correo/contraseña Supabase,
verificación de usuario y lecturas RLS de perfil activo, organización activa,
roles/permisos, sucursales y recursos activos (terminal/almacén/caja). El almacén de sesión nuevo se aísla por entorno y
host. Las peticiones Auth no siguen redirects; refresh es serializado y logout
bloquea inmediatamente el acceso local incluso si falla la revocación remota.
Si falla el borrado del vault, se informa y login/restore quedan bloqueados en
ese proceso hasta reintentar el cierre; no se declara borrada una credencial
que el sistema operativo no permitió borrar.
Una falla de red conserva la sesión recuperable en el vault, pero suspende el
acceso y la sincronización; no habilita un fallback local. Configuración parcial
o inválida y vault no disponible se muestran como bloqueos explícitos.

**Límite pendiente de integración:** una instalación limpia NO está provisionada
para operar remotamente. El asistente local genera UUIDs y grants de administrador
sin relación con Supabase. Después del login se muestra un bloqueo, sin modificar
el workspace, crear permisos ni sincronizar contra otra empresa/sucursal. Para
abrir el escritorio se requiere un workspace ya provisionado con los mismos IDs
de empresa/sucursal/perfil y recursos de terminal/almacén/caja activos y visibles
por RLS en la misma sucursal, un perfil/PIN local existente y permisos locales que
no excedan los permisos remotos. Los módulos se permiten por intersección
explícita de permisos backend/locales; el runner requiere además una sesión local
activa. La creación/provisión de terminal/almacén/caja y la reconciliación de
IDs/catálogos siguen pendientes y no se sustituyen por grants locales. Las RLS actuales exigen
`settings.read` para leer roles, role_permissions y branches: una cuenta sin esas
lecturas queda bloqueada; no se cambia el backend para eludirlo.

La validación de auth usa HTTP mock y un vault falso, nunca una conexión real.
No prueba integración staging/producción, ni instalación/provisión real.

## Validación

```powershell
Set-Location apps/desktop
flutter analyze
flutter test
flutter build windows
```
