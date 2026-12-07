import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'device_vault.dart';
import 'windows_oauth_stub.dart' if (dart.library.io) 'windows_oauth_io.dart';

class SecureSessionStorage extends LocalStorage {
  const SecureSessionStorage();
  static const _key = 'pmti.supabase.session';

  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;
  @override
  Future<String?> accessToken() => DeviceVault.secure.read(key: _key);
  @override
  Future<void> persistSession(String persistSessionString) =>
      DeviceVault.secure.write(key: _key, value: persistSessionString);
  @override
  Future<void> removePersistedSession() => DeviceVault.secure.delete(key: _key);
}

class SecurePkceStorage extends GotrueAsyncStorage {
  const SecurePkceStorage();

  @override
  Future<String?> getItem({required String key}) =>
      DeviceVault.secure.read(key: 'pmti.pkce.$key');

  @override
  Future<void> setItem({required String key, required String value}) =>
      DeviceVault.secure.write(key: 'pmti.pkce.$key', value: value);

  @override
  Future<void> removeItem({required String key}) =>
      DeviceVault.secure.delete(key: 'pmti.pkce.$key');
}

class AuthService {
  AuthService(this.client);
  final SupabaseClient client;
  static const androidRedirect = 'com.pmtisolutions.app://login-callback/';
  static String? get browserRedirect => kIsWeb ? '${Uri.base.origin}/' : null;

  static bool isAuthCallback(Uri uri) => kIsWeb
      ? uri.origin == Uri.base.origin && (uri.path == '/' || uri.path.isEmpty)
      : uri.scheme == 'com.pmtisolutions.app' &&
            uri.host == 'login-callback' &&
            (uri.path == '/' || uri.path.isEmpty);

  Future<bool> isAdmin() async => await client.rpc('is_pmti_admin') == true;

  Future<void> google() async {
    if (!usesWindowsOAuth) {
      final launched = await client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: browserRedirect ?? androidRedirect,
        authScreenLaunchMode: LaunchMode.externalApplication,
        queryParams: {'prompt': 'select_account'},
      );
      if (!launched) throw StateError('Could not launch the sign-in browser.');
      return;
    }

    await signInOnWindows(client);
  }

  Future<void> rememberForOffline(String id) =>
      DeviceVault.secure.write(key: DeviceVault.offlineAccountKey, value: id);

  Future<String?> offlineAccount() =>
      DeviceVault.secure.read(key: DeviceVault.offlineAccountKey);

  Future<void> signOut() async {
    await DeviceVault.secure.delete(key: DeviceVault.offlineAccountKey);
    await client.auth.signOut(scope: SignOutScope.local);
  }
}
