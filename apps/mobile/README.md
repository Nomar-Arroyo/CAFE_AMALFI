# Café Amalfi — Aplicación móvil

Aplicación Flutter multiplataforma. El flujo gerencial inicial ya se conecta a
Supabase Staging para autenticar, validar el perfil y mostrar el alcance real de
la cuenta. No incluye métricas ni operaciones comerciales.

## Estructura

- `lib/core/`: routing, seguridad, tema y sesión.
- `lib/features/authentication/`: autenticación.
- `lib/features/manager/`: dashboard, ventas, inventario, auditoría y reportes.
- `lib/features/customer/`: vinculación de tablet, menú, producto, modificadores,
  carrito, pedidos y seguimiento.
- `android/` y `ios/`: proyectos nativos generados por Flutter.

## Configuración local de Staging

1. Copia `config/staging.example.json` como `.env.staging.json`.
2. Completa únicamente `SUPABASE_URL` y `SUPABASE_PUBLISHABLE_KEY` con los
   valores públicos del proyecto de staging. El archivo local está ignorado
   por Git.
3. Ejecuta desde `apps/mobile`:

```powershell
flutter run --dart-define-from-file=.env.staging.json
```

La app rechaza claves secretas y claves JWT con el rol `service_role`. Nunca
incluyas `service_role`, contraseñas ni tokens en Flutter.

## Desarrollo

```powershell
Set-Location apps/mobile
flutter pub get
flutter analyze
flutter test
```

La app consume los recursos compartidos de `packages/amalfi_brand_assets`.
Para probar autenticación y RLS reales contra staging, configura estas variables
localmente en el proceso que ejecuta `flutter test`:

- `STAGING_SUPABASE_URL`
- `STAGING_SUPABASE_PUBLISHABLE_KEY`
- `STAGING_USER_PASSWORD`

`test/staging_backend_integration_test.dart` valida el usuario gerente de
lectura y el usuario restringido. No imprime credenciales y solo acepta el ref
de Staging conocido.

El cliente obtiene perfil, organización, sucursales, roles y permisos mediante
las tablas existentes y sus políticas RLS; si no puede verificar el perfil o
los permisos requeridos, bloquea el acceso. El backend sigue siendo la autoridad
de autorización para cada consulta.

Consulta [el alcance móvil](../../docs/MOBILE_APP.md),
[la arquitectura del backend](../../docs/BACKEND_ARCHITECTURE.md) y
[los contratos existentes](../../docs/API_CONTRACTS.md).
