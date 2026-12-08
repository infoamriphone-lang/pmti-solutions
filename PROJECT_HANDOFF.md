# PMTI Solutions project handoff

PMTI Solutions is a bilingual mobile-repair documentation and training library. The Flutter app targets Windows x64, Android, and Web. Supabase provides authentication, PostgreSQL, the published library, analytics, and private attachments in the `repair-library` Storage bucket. The app uses Riverpod for state and Hive with encrypted local storage for saved lessons and pending student activity.

## Repository and development setup

- Work on the `main` branch. The Git remote is `https://github.com/infoamriphone-lang/pmti-solutions.git`. [GitHub repository](https://github.com/infoamriphone-lang/pmti-solutions)
- Use Flutter `3.50.2` to match CI. Install Git and Node.js for the local web workflow. For native builds, install the Android SDK for Android or Visual Studio with Desktop development with C++ for Windows. Run `flutter doctor -v` to check the toolchain.
- On the new PC, clone the repository to get its Git history and remote configuration. Alternatively, open the extracted source folder in Codex to inspect or develop from the portable snapshot. The source root is the folder containing `pubspec.yaml`.
- The portable ZIP includes `config/release.json` with the public Supabase project URL and publishable client key. If using a fresh clone, copy that file from the backup or copy `config/release.example.json` to `config/release.json` and fill in those two public values. Keep the Supabase service-role key, Google OAuth client secret, and signing credentials in their respective secure stores.

```powershell
git clone --branch main https://github.com/infoamriphone-lang/pmti-solutions.git "PMTI Solutions"
Set-Location "PMTI Solutions"
```

## Local web preview

Run these commands from the source root with `config/release.json` in place.

```powershell
flutter pub get
flutter build web --release --no-pub --no-web-resources-cdn --dart-define-from-file=config/release.json
node tool/serve-web.cjs
```

Keep the Node process running and open [the local preview](http://127.0.0.1:43892/). When debugging in Chrome, stop the preview server first to free the port, then run the command below.

```powershell
flutter run -d chrome --web-hostname=127.0.0.1 --web-port=43892 --dart-define-from-file=config/release.json
```

For Google sign-in, allow the exact preview address in Supabase Authentication → URL Configuration. Keep the same browser and address throughout sign-in so the app can complete the PKCE exchange and clear the authorization code from the URL. The native redirect URLs are `com.pmtisolutions.app://login-callback/` for Android and `http://127.0.0.1:43891/pmti-auth` for Windows.

## Supabase and access control

- The administrator signs in with Google as `info.amriphone@gmail.com`. Supabase policy checks require the reserved address and a verified Google OAuth identity for administrative access.
- Students sign in with Google or email and password. Their rows in `public.user_profiles` start as `pending`. The administrator uses **Student Approvals** to approve, reject, or revoke access. Only `approved` students can access the library. Supabase row-level security also gates Storage requests. The app verifies approval online before opening the library or saved copies.
- For a fresh database, apply `supabase/migrations/20261207000100_pmti.sql` followed by `supabase/migrations/20261207000200_student_approvals.sql`. The standalone `supabase/student_approvals.sql` is the same approval setup for the SQL Editor on an existing base schema.
- The migrations define the schema and policies. Published files, student accounts, and approvals live in the Supabase project and are accessed using the configured project URL. This source package contains the migration and smoke-test scripts.

## UI and code map

- The student browser uses a JCID Diagram-style **Device Models** sidebar on desktop and a model drawer on narrow screens. Model counts come from current published versions. The selected model uses exact `device_model` matching and provides its own search and type filters for PDFs, jumper diagrams, boardviews, and fault guides.
- The student header provides **Global Search**, **Bookmarks**, **Lesson Progress**, and **Offline Saved**. The PDF and schematic reader retains zoom, version history, offline downloads, and the **EN / বাংলা / Both** control for bilingual explanations. Boardviews use an image with hotspot data.
- Administrators have a separate feature sidebar, **Student Approvals**, analytics, and an upload editor that accepts an existing or new device model.
- Main navigation and approval gating live in `lib/main.dart` and `lib/screens/`. Library queries and file access live in `lib/services/library_service.dart`. Auth, profile, and student state providers live in `lib/providers/`. The full poster-derived logo is `assets/images/logo.png`, and the compact emblem is `assets/images/logo_mark.png`. Shared branding widgets live in `lib/widgets/pmti_brand.dart`. Platform launcher icons are checked into `android/`, `windows/`, and `web/`.

## Release builds and portable apps

`.github/workflows/build.yml` builds Android and Windows on pushes to `main` and by manual dispatch. The Windows artifact includes the Visual C++ runtime DLLs. The Android artifact is signed with a temporary CI test key, so use a persistent release key for installs that must update in place. [GitHub Actions](https://github.com/infoamriphone-lang/pmti-solutions/actions)

```powershell
flutter build apk --release --dart-define-from-file=config/release.json
flutter build windows --release --dart-define-from-file=config/release.json
```

The local builds are written to `build/app/outputs/flutter-apk/app-release.apk` and `build/windows/x64/runner/Release/`. When using the portable ZIP, Android is at `ready_apps/PMTI-Solutions.apk` and Windows is at `ready_apps/PMTI-Solutions-Windows/pmti_solutions.exe`. Extract the entire Windows release folder together so the executable can load its DLLs and `data/` files. These bundled apps were built from branded app commit `74aabfa`. [Release build run](https://github.com/infoamriphone-lang/pmti-solutions/actions/runs/48081462360)
