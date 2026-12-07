# PMTI Solutions

Flutter repair-documentation and training app for Windows and Android. Supabase supplies authentication, the lesson catalogue, access policies, private attachments, and analytics. The Flutter app uses Riverpod, and Hive stores locally encrypted downloads and pending student activity.

## 1. Set up Supabase

1. For a fresh Supabase database, run [the migration](supabase/migrations/20261207000100_pmti.sql) in the SQL editor, or apply it with your Supabase CLI migration workflow. It creates the seven application tables, authentication profile trigger, security policies, analytics and publishing RPCs, and the private `repair-library` bucket.
2. The migration already sets the administrator Gmail for this deployment. If this PMTI schema is already installed, run [the configured admin SQL](supabase/admin.configure.sql) as the SQL editor owner. If the project has tables from an earlier setup, run [the read-only schema check](supabase/check-existing-schema.sql) first so the migration can be matched to the existing database. The admin signs in with Google. The database checks the allowlist, the verified Google identity, and the OAuth authentication method on each privileged request. The matching Gmail account in an email/password session has student access.
3. In Authentication, enable email/password with email confirmation and configure SMTP appropriate for production. Enable Google as the only external identity provider for this project and keep manual identity linking disabled. Configure a Google OAuth **Web application** client, add the Supabase callback URL shown in the Google provider settings to its authorized redirect URIs, and enter the credentials in Supabase. The provider secret belongs in Supabase.
4. Set the Supabase Site URL to your public email confirmation landing page. Add these exact URLs under Authentication → URL Configuration → Redirect URLs:
   - Android: `com.pmtisolutions.app://login-callback/`
   - Windows: `http://127.0.0.1:43891/pmti-auth`
   - Local web preview: `http://127.0.0.1:43892/`

   Android opens the app from the browser through a registered callback. Windows listens on IPv4 loopback during browser sign-in, then exchanges the authorization code using PKCE. Keep the app open while signing in on Windows. Email/password students confirm from the email and return to the app to sign in.
5. The supplied Supabase project URL and publishable key are already set in `config/release.json`. Supabase service-role keys belong on the server.

References: [Flutter OAuth](https://supabase.com/docs/reference/dart/auth-signinwithoauth) · [Supabase Google provider settings](https://supabase.com/docs/guides/auth/social-login/auth-google) · [Authentication redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls).

## 2. Set up and run Flutter

Use Flutter 3.50 or newer with Android Studio and the Android SDK for Android. For Windows, install Visual Studio with Desktop development with C++, CMake tools, a Windows SDK, and C++ ATL for the secure storage plugin. Confirm the setup with `flutter doctor -v`.

From the project directory in PowerShell:

```powershell
.\tool\setup-platforms.ps1
flutter pub get
flutter analyze

flutter run -d windows --dart-define-from-file=config/release.json
flutter devices
flutter run -d <ANDROID_DEVICE_ID> --dart-define-from-file=config/release.json
```

Replace the Android device placeholder with the ID reported by `flutter devices`. The platform setup script can also regenerate the Flutter runners if their folders are missing. If script execution is restricted, use your organization's approved PowerShell execution policy.

Build the Android APK and Windows release with the configured client file:

```powershell
flutter build apk --release --dart-define-from-file=config/release.json
flutter build windows --release --dart-define-from-file=config/release.json
```

For a signed Android release, copy `android/key.properties.example` to `android/key.properties` and fill in the keystore path, alias, and passwords. Keep the keystore and populated file out of source control. Without that file, a release build is unsigned. The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. The Windows x64 runner is written to `build/windows/x64/runner/Release/pmti_solutions.exe`. Keep the Windows executable with the rest of its release directory and include the supported Visual C++ runtime when distributing to other computers.

## Student approvals

On an existing PMTI Supabase project, run [the student approvals SQL](supabase/student_approvals.sql) in the SQL Editor before using this app version. On a fresh project, run the base migration first. With Supabase CLI migrations, apply both migrations in order. Existing non-admin accounts start pending.

Sign in as `info.amriphone@gmail.com` with Google and open **Student Approvals**. Approve a student to unlock the library. Reject or revoke to block access. Students can refresh approval status from the account screen. The app verifies approvals online before unlocking previously downloaded lessons, so the old offline sign-in shortcut is no longer available.

## Browser preview

The same Flutter app can run in a browser. Build it from the project directory with your configured client file, then start the preview with Node.js.

```powershell
flutter pub get
flutter build web --release --no-web-resources-cdn --dart-define-from-file=config/release.json
node tool/serve-web.cjs
```

Open [PMTI Solutions on localhost](http://127.0.0.1:43892/). Add that same URL to Supabase's authentication redirect allowlist before testing Google sign-in or following a confirmation email. Use the same browser and the same address throughout the sign-in so the app can read its PKCE verifier. Browser downloads and session storage belong to that browser and origin.

## Build on GitHub without local native tools

1. Extract the source ZIP. Create a GitHub repository and upload the **contents** of the project folder, including its hidden `.github` directory. The repository root should contain `pubspec.yaml`.
2. A push to `main` starts the build automatically. To build again manually, open **Actions → Build PMTI Solutions → Run workflow**. The workflow defaults to this project's public client settings. You can override them with repository variables named `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`.
3. Open the completed run and download **PMTI-Solutions-Android-APK** and **PMTI-Solutions-Windows-x64** under **Artifacts**. Extract the downloads before installing the APK or opening the Windows executable. Keep the Windows `.exe` beside the other extracted files.

The workflow signs each APK with a temporary test key. A later test build uses a different key, so save any important app data before replacing an installed test build. Use a persistent release keystore for updatable distribution. GitHub's standard hosted runners are free in public repositories. Usage in private repositories counts against your plan's allowance.

## 3. Publish a lesson

Sign in with the configured Google account. In **Library**, use the add button to create a lesson. Enter both explanations and change notes, then attach a PDF or a PNG, JPEG, or SVG diagram. For diagnosis guides, enter bilingual symptom, cause, testing points, and solution fields for each step. The attachment limit is 25 MiB.

**Save as draft** records a new revision while keeping the previously published version visible to students. **Save and publish** commits a new revision and makes it live. **Publish saved draft** publishes the stored revision as-is. **Unpublish live version** hides the lesson and its history from students online. Published revisions stay available in version history while the lesson is published. To revert, open an older revision and choose **Restore as a new version**, then save or publish it.

For an interactive Boardview, attach an image export and import the accompanying hotspot JSON or paste its points in the editor. Each entry has a label and normalized image coordinates measured from the top-left. Optional fields include `details`, `diode`, and `net`. The dimension ratio is image width divided by image height. A [sample JSON file](examples/boardview-pins.json) shows the format. Jumper diagrams accept the same coordinate format with an optional `layer` note. Native proprietary boardview formats such as BRD, BV, and BVR require an external export to the image-plus-JSON format.

## 4. Use the library

- The main screen always shows **Advanced Search** and the **Device**, **Category**, and **IC Name** dropdowns. The sidebar links to PDFs, diagnosis guides, jumper diagrams, boardviews, bookmarks, progress, offline copies, and version history. Narrow screens show the same features as labeled controls above the content.
- Every lesson shows **Bookmark**, **Mark Completed**, **Save for Offline**, **Version History**, and **EN / বাংলা / Both** at the top. PDFs also offer page bookmarks. On Windows, Ctrl+= and Ctrl+- zoom in the viewer. Ctrl+K or Ctrl+F focuses search.
- **Bookmarks** lists saved lessons and PDF pages. **Lesson Progress** shows overall and per-category completion counts. Opening a lesson again preserves completion.
- **Offline Access** shows saved lessons and their storage status. On web, downloads belong to the current browser and site address. Bookmark and progress changes can sync after reconnecting. The app uses encrypted storage for offline copies, and already downloaded copies remain available while the device is offline.
- Administrators use Google with the configured address. They can upload lessons, use **Edit Lesson** and **Publish**, see **Admin Analytics**, and try bookmarks, progress, and offline downloads with a published lesson. Students can use Google or email and see the published library.

Analytics reports student accounts, distinct students with recorded activity in the past 30 days, view counts, search trends, and completion as a share of started lessons. Online views and search terms are recorded for aggregate analytics.

## Project structure

| Path | Purpose |
| --- | --- |
| `lib/models/` | Lesson, language, and progress types |
| `lib/services/` | Supabase authentication, library I/O, upload, and encrypted local storage |
| `lib/providers/` | Riverpod dependency and per-account synchronization state |
| `lib/screens/` | Sign-in, library, reader, editor, and analytics |
| `lib/widgets/` | Interactive diagram viewer |
| `supabase/` | Migration, admin bootstrap, and policy smoke checks |
| `tool/` | Windows and Android project setup |

## Release verification

Run [the SQL smoke checks](supabase/tests/pmti_smoke.sql) on a disposable Supabase project after the migration. The script creates temporary fixtures and rolls them back. On both platforms, verify Google browser return, student confirmation and login, each attachment type, protected drafts, draft edits over a live lesson, history and restore, offline restart, and bookmark/progress sync after reconnecting. Use separate student and administrator accounts for the device checks.
