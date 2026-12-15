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

Sincronización opcional (sin estas variables la app funciona offline y no
intenta llamar al backend):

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
El botón de prueba de conexión de Configuración lee la misma URL desde
`SUPABASE_URL` y la clave desde `SUPABASE_PUBLISHABLE_KEY`.

La sesión de Supabase ya no se guarda en SQLite. En Windows se almacena en el
Credential Manager mediante `SecureSessionStore`; si el almacenamiento seguro no
está disponible o falla, la sincronización queda deshabilitada y la app no
reutiliza ningún token inseguro. Un token legacy en la preferencia
`supabase.access_token` se migra una sola vez y solo se borra tras verificar la
copia segura.

## Validación

```powershell
Set-Location apps/desktop
flutter analyze
flutter test
flutter build windows
```
