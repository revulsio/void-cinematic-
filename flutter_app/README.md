# Void Cinema Flutter

This client uses the [Next.js JSON API](../server/api.mjs). It supports Mongolian and English, with the language and theme saved on device. Movie titles and summaries use whatever translations the API provider offers.

## Local preview

Follow [the root README](../README.md) to build Flutter Web and run Next.js on port 5001. The web build is served from the same origin as the API so session and CSRF handling work.

- **Android emulator:** run `flutter run` in this directory. Debug builds default to `http://10.0.2.2:5001`; to listen on all interfaces, run `npx next dev --hostname 0.0.0.0 --port 5001` from the project root.
- **iOS simulator:** run on macOS with Flutter and Xcode; the default development origin is `http://127.0.0.1:5001`.
- **Release and physical devices:** use a reachable HTTPS backend with `--dart-define=API_ORIGIN=https://your-backend.example`. Native sessions are held in memory and require sign-in after a full restart.

## Gmail SMTP

1. Enable Google 2-Step Verification on the sender account, then create a [Google App Password](https://myaccount.google.com/apppasswords).
2. In the server's ignored `.env` or private environment set:

```dotenv
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_EMAIL=sender@gmail.com
SMTP_APP_PASSWORD=your-generated-app-password
```

3. Restart Next.js. Register with a test email and enter the delivered six-digit code. A code lasts ten minutes, allows five attempts, and can be resent after sixty seconds. If SMTP is not set up, new registration reports the missing configuration and creates no account.

## Source

- [lib/main.dart](lib/main.dart): catalog, navigation and settings.
- [lib/brand.dart](lib/brand.dart), [lib/language.dart](lib/language.dart): wordmark, typography and UI translations.
- [lib/account.dart](lib/account.dart), [lib/movie_api.dart](lib/movie_api.dart): registration, verification, session and REST transport.
- [catalog.mjs](../server/catalog.mjs): TMDB and public Studio Ghibli catalog integration; no movie catalogue is persisted to the user database.

Run `flutter analyze` and `flutter test` in this directory.
