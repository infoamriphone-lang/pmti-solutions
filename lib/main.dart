import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'providers/app_providers.dart';
import 'screens/dashboard.dart';
import 'screens/login.dart';
import 'services/auth_service.dart';
import 'services/device_vault.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  try {
    if (url.isEmpty || key.isEmpty) {
      throw StateError(
        'Set SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY when building the app.',
      );
    }
    final vault = await DeviceVault.open();
    final preferences = SharedPreferencesAsync();
    final light = await preferences.getBool('light_theme') ?? false;
    await Supabase.initialize(
      url: url,
      publishableKey: key,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
        localStorage: SecureSessionStorage(),
        pkceAsyncStorage: SecurePkceStorage(),
        detectSessionInUriPredicate: AuthService.isAuthCallback,
      ),
    );
    runApp(
      ProviderScope(
        overrides: [vaultProvider.overrideWithValue(vault)],
        child: PmtiApp(initialLight: light, preferences: preferences),
      ),
    );
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('PMTI Solutions could not start.\n$error'),
            ),
          ),
        ),
      ),
    );
  }
}

class PmtiApp extends ConsumerStatefulWidget {
  const PmtiApp({
    super.key,
    required this.initialLight,
    required this.preferences,
  });
  final bool initialLight;
  final SharedPreferencesAsync preferences;

  @override
  ConsumerState<PmtiApp> createState() => _PmtiAppState();
}

class _PmtiAppState extends ConsumerState<PmtiApp> {
  late bool _light = widget.initialLight;
  late final StreamSubscription<AuthState> _events;
  String? _user;
  bool _admin = false;
  bool _offline = false;
  bool _loading = true;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    final client = ref.read(supabaseProvider);
    _events = client.auth.onAuthStateChange.listen(
      (event) {
        if (event.event == AuthChangeEvent.signedOut) {
          _attempt++;
          setState(() {
            _user = null;
            _admin = false;
            _offline = false;
            _loading = false;
          });
        } else if (event.session != null) {
          unawaited(_resolve(event.session));
        }
      },
      onError: (Object _) {
        // Temporary refresh failures can leave an already-open offline library usable.
      },
    );
    unawaited(_resolve(client.auth.currentSession));
  }

  Future<void> _resolve(Session? session) async {
    final attempt = ++_attempt;
    final auth = ref.read(authProvider);
    String? user;
    var admin = false;
    var offline = false;
    try {
      if (session != null && !session.isExpired) {
        user = session.user.id;
        admin = await auth.isAdmin().timeout(const Duration(seconds: 8));
        if (!mounted || attempt != _attempt) return;
        await auth.rememberForOffline(user);
      }
    } catch (_) {
      final previous = await auth.offlineAccount();
      admin = false;
      offline = user != null && user == previous;
      if (!offline) user = null;
    }
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _user = user;
      _admin = admin;
      _offline = offline;
      _loading = false;
    });
  }

  Future<String?> _offlineUser() => ref.read(authProvider).offlineAccount();

  void _enterOffline(String user) {
    _attempt++;
    setState(() {
      _user = user;
      _admin = false;
      _offline = true;
    });
  }

  void _toggleTheme() {
    setState(() => _light = !_light);
    unawaited(widget.preferences.setBool('light_theme', _light));
  }

  @override
  void dispose() {
    unawaited(_events.cancel());
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff00abd6),
          brightness: brightness,
        ).copyWith(
          surface: dark ? const Color(0xff101a2b) : const Color(0xfff8fbff),
        );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamilyFallback: const ['NotoSansBengali'],
      visualDensity: VisualDensity.standard,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
      cardTheme: const CardThemeData(margin: EdgeInsets.zero),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    key: ValueKey(_user == null ? 'sign-in' : '$_user/$_admin'),
    title: 'PMTI Solutions',
    themeMode: _light ? ThemeMode.light : ThemeMode.dark,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: _loading
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : _user == null
        ? LoginScreen(
            findOfflineUser: _offlineUser,
            openOffline: _enterOffline,
            retrySession: () =>
                _resolve(ref.read(supabaseProvider).auth.currentSession),
            toggleTheme: _toggleTheme,
          )
        : Dashboard(
            key: ValueKey('$_user/$_admin'),
            user: _user!,
            admin: _admin,
            offlineOnly: _offline,
            toggleTheme: _toggleTheme,
            reconnect: () async {
              final client = ref.read(supabaseProvider);
              final session = client.auth.currentSession;
              if (session == null) {
                setState(() => _user = null);
                return;
              }
              await _resolve(
                session.isExpired
                    ? (await client.auth.refreshSession()).session
                    : session,
              );
            },
            onSignOut: () async {
              await ref.read(authProvider).signOut();
              if (!mounted) return;
              _attempt++;
              setState(() {
                _user = null;
                _admin = false;
                _offline = false;
              });
            },
          ),
  );
}
