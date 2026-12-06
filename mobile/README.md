# CyberGraph AI — Flutter client

Flutter client for the CyberGraph AI FastAPI backend. It uses Riverpod for state, go_router for navigation, Dio for HTTP and flutter_markdown for grounded answers.

## Screens

- **Home** — backend health, graph statistics and suggested questions.
- **Chat** — Markdown answers, tappable `[E1]` citations, graph paths, GAP cards and local conversation history.
- **Explorer** — entity search, details and relationships.
- **Settings** — backend URL, API key, connection test, data sources, model info, theme and app info.

## Backend URL

| Target | URL |
|---|---|
| Android emulator | `http://10.0.2.2:8000` (default) |
| Web / desktop | `http://localhost:8000` (default) |
| Physical Android device | `http://<PC-LAN-IP>:8000`, set in Settings |

Start the backend with `--host 0.0.0.0` for a phone or emulator. Enter the backend `APP_API_KEY` in Settings; no production key is bundled. For development builds you can provide a default:

```bash
flutter run --dart-define=BACKEND_URL=http://10.0.2.2:8000 --dart-define=APP_API_KEY=...
```

## Run and test

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

Live backend contract test (skipped unless `LIVE_API_KEY` is supplied):

```bash
flutter test test/live_api_test.dart \
  --dart-define=LIVE_API_KEY="$APP_API_KEY" \
  --dart-define=LIVE_BASE_URL=http://127.0.0.1:8000
```

Release web build:

```bash
flutter build web --release
# Set CORS_ORIGINS on the backend to the origin serving build/web.
```

The app permits cleartext HTTP only for local development (`usesCleartextTraffic="true"` in the Android manifest). Use HTTPS in production.

See the repository [`README.md`](../README.md) and [`docs/CHAPTER16_VALIDATION.md`](../docs/CHAPTER16_VALIDATION.md) for backend setup, data sources and validation results.
