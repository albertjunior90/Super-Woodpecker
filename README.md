# Super Woodpecker

Aplicación multiplataforma en Flutter (Android, iOS y Web) para sincronizar tus partidas de Lichess y Chess.com, revisar errores con Maia-3 (600–2600 Elo) y Stockfish 19, explorar variantes estilo Lichess y entrenar con colecciones estilo Woodpecker.

## Configuración de Supabase (100% independiente de Antigravity)

Tu proyecto de Supabase vive en tu propia cuenta y no depende de Antigravity ni de ningún plugin externo.

### 1. Crear tablas y políticas RLS
1. Crea un proyecto en [Supabase](https://supabase.com/dashboard).
2. Abre **SQL Editor** en tu proyecto y ejecuta completo el archivo [`supabase/migrations/001_initial_collections.sql`](supabase/migrations/001_initial_collections.sql) (o usa la CLI oficial: `supabase db push`).
3. Esto crea las tablas `user_profiles`, `collections` y `collected_analyses` con Row-Level Security (`TO authenticated` + `(select auth.uid()) = user_id`) y permisos explícitos.

### 2. Activar Auth (Correo/Contraseña + Google)
1. En **Authentication → Providers**:
   - Activa **Email** (correo y contraseña).
   - Activa **Google** y coloca el `Client ID` y `Client Secret` de Google Cloud Console (agregando la Redirect URI que muestra Supabase).
2. En **Authentication → URL Configuration → Redirect URLs**, agrega:
   - La URL de tu sitio web (por ejemplo `https://tu-dominio.com` o `http://localhost:8080`)
   - El deep link móvil: `super-woodpecker://login-callback`

### 3. Conectar la app (Web y Móvil)
Puedes pasar tu URL y `publishable` / `anon` key al compilar (recomendado para producción, activa las rutas protegidas desde el arranque):

```bash
flutter build web \
  --dart-define=SUPABASE_URL=https://tu-proyecto.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=tu_anon_key
```

O en desarrollo/móvil:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://tu-proyecto.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=tu_anon_key
```

Cuando Supabase está configurado, todas las rutas de la app (`/`, `/collections`, `/collection`, `/review`) quedan protegidas por [`ProtectedRouteGate`](lib/routing/app_routes.dart) y exigen iniciar sesión con correo/contraseña o Google.
