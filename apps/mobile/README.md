# Café Amalfi — Aplicación móvil

Aplicación Flutter. El flujo gerencial inicial usa Supabase solo cuando se
selecciona y configura explícitamente un entorno autorizado. Autentica, valida
el perfil y muestra el alcance de la cuenta; no incluye métricas ni operaciones
comerciales. Las pruebas locales con dobles no acreditan una integración real.

## Estructura

- `lib/core/`: routing, seguridad, tema y sesión.
- `lib/features/authentication/`: autenticación.
- `lib/features/manager/`: dashboard, ventas, inventario, auditoría y reportes.
- `lib/features/customer/`: vinculación de tablet, menú, producto, modificadores,
  carrito, pedidos y seguimiento.
- `android/` y `ios/`: proyectos nativos generados por Flutter.

## Configuración local de Staging

1. Copia `config/staging.example.json` como `.env.staging.json`.
2. Mantén `SUPABASE_ENVIRONMENT` en `staging`, `SUPABASE_URL` en
   `https://qkvwvaykkblpgzabvtkx.supabase.co` y completa únicamente
   `SUPABASE_PUBLISHABLE_KEY` con la clave pública del proyecto de staging.
   El archivo local está ignorado por Git.
3. Ejecuta desde `apps/mobile`:

```powershell
flutter run --dart-define-from-file=.env.staging.json
```

`SUPABASE_ENVIRONMENT` es obligatorio, sin valor predeterminado:

- `development`: reconocido pero deshabilitado; no existe endpoint autorizado.
- `staging`: solo `qkvwvaykkblpgzabvtkx.supabase.co`.
- `production`: solo `sqgjtcfjkoolpcoyyqph.supabase.co`, reservado para futuro uso.
  Esta allowlist no acredita que producción esté lista ni autoriza conectarse.

Los entornos ausentes/desconocidos y hosts cruzados se rechazan antes del SDK.
La URL debe ser únicamente un origen HTTPS, con `/` final y puerto `443`
opcionales, sin userinfo, espacios, ruta, query ni fragmento. La clave debe tener
prefijo público `sb_publishable_` con contenido válido o ser un JWT legado
estructuralmente válido (`HS256`, `JWT`, firma de 32 bytes, rol `anon` y `ref`
coincidente si existe). Se rechazan secretos, roles desconocidos/privilegiados y
JWT malformados. La comprobación local no verifica criptográficamente la firma
ni la pertenencia de una clave publishable al proyecto; Supabase debe validarla.
Nunca incluyas claves privilegiadas, contraseñas ni tokens en los dart-defines.

## Persistencia de sesión del piloto

La app inyecta `SecureSessionStorage` en `localStorage` y `pkceAsyncStorage` del
SDK, respaldado por `flutter_secure_storage`, no por preferencias en claro. La
sesión completa (incluido refresh token) y el verificador PKCE se aíslan por
entorno y host. El cierre de sesión elimina la sesión segura. Los errores del
almacenamiento se sanitizan y nunca generan fallback a preferencias ni logs de
tokens; si falla el inicio seguro, la app bloquea el acceso.

Al iniciar se eliminan las dos claves antiguas de sesión de SharedPreferences
para los proyectos autorizados; no se migran sus tokens y será necesario volver
a autenticarse. No se garantiza borrar copias históricas de backups del sistema.
La persistencia del piloto requiere app nativa: web se bloquea. Las pruebas con
almacenamiento falso no validan Keychain/Keystore, backups, reinicio de un equipo
real ni borrado físico. La dependencia segura y su lockfile se resolvieron
con `flutter pub get --offline` desde caché local; el registro y funcionamiento
nativos todavía requieren validación en un dispositivo Android.

## Desarrollo

```powershell
Set-Location apps/mobile
# Con dependencias previamente resueltas; no instalar durante la validación.
Get-ChildItem Env:STAGING_* | Remove-Item
flutter analyze --no-pub
flutter test --no-pub
```

La app consume los recursos compartidos de `packages/amalfi_brand_assets`.
Para probar autenticación y RLS reales contra staging, configura estas variables
localmente en el proceso que ejecuta `flutter test`:

- `STAGING_SUPABASE_URL`
- `STAGING_SUPABASE_PUBLISHABLE_KEY`
- `STAGING_USER_PASSWORD`

`test/staging_backend_integration_test.dart` es una prueba remota opcional: fija
el entorno seleccionado a `staging` y aplica la misma validación de origen y
clave antes de crear el cliente. Requiere autorización independiente para usar
cuentas reales. En la validación local del piloto se eliminan todas las variables
`STAGING_*`, por lo que sus dos casos se omiten incluso si estaban configurados.
No se ha validado autenticación, refresh ni RLS reales con las pruebas mock.

El cliente obtiene perfil, organización, sucursales, roles y permisos mediante
las tablas existentes y sus políticas RLS; si no puede verificar el perfil o
los permisos requeridos, bloquea el acceso. El backend sigue siendo la autoridad
de autorización para cada consulta.

Consulta [el alcance móvil](../../docs/MOBILE_APP.md),
[la arquitectura del backend](../../docs/BACKEND_ARCHITECTURE.md) y
[los contratos existentes](../../docs/API_CONTRACTS.md).
