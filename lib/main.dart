import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models/user_profile.dart';
import 'providers/app_providers.dart';
import 'providers/approval_providers.dart';
import 'screens/approval_gate.dart';
import 'screens/dashboard.dart';
import 'screens/login.dart';
import 'services/approval_service.dart';
import 'services/auth_service.dart';
import 'services/device_vault.dart';
import 'services/web_auth_callback_stub.dart'
    if (dart.library.js_interop) 'services/web_auth_callback_web.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  try {
    final callback = takeWebAuthCallback();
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
        detectSessionInUri: !kIsWeb,
        detectSessionInUriPredicate: AuthService.isAuthCallback,
      ),
    );
    runApp(
      ProviderScope(
        overrides: [vaultProvider.overrideWithValue(vault)],
        child: PmtiApp(
          initialLight: light,
          preferences: preferences,
          callback: callback,
        ),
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
    this.callback,
  });

  final bool initialLight;
  final SharedPreferencesAsync preferences;
  final ({String? code, bool failed})? callback;

  @override
  ConsumerState<PmtiApp> createState() => _PmtiAppState();
}

class _PmtiAppState extends ConsumerState<PmtiApp> with WidgetsBindingObserver {
  late bool _light = widget.initialLight;
  late bool _exchanging = widget.callback != null;
  late final SupabaseClient _client;
  late final ApprovalService _approvals;
  late final StreamSubscription<AuthState> _events;
  late final Timer _approvalPoll;
  RealtimeChannel? _profileChannel;
  User? _user;
  UserProfile? _profile;
  String? _approvalError;
  String? _signInError;
  bool _checking = false;
  int _checkId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client = ref.read(supabaseProvider);
    _approvals = ref.read(approvalServiceProvider);
    _events = _client.auth.onAuthStateChange.listen(
      (event) => _acceptSession(event.session),
      onError: (Object _) {
        if (!mounted) return;
        if (_user == null) {
          setState(
            () => _signInError =
                'Could not complete sign-in. Try signing in again.',
          );
        } else {
          unawaited(_checkApproval());
        }
      },
    );
    _approvalPoll = Timer.periodic(
      const Duration(seconds: 25),
      (_) => _checkApproval(),
    );
    _acceptSession(_client.auth.currentSession);
    if (widget.callback != null) unawaited(_finishWebCallback());
  }

  Future<void> _finishWebCallback() async {
    final callback = widget.callback!;
    try {
      if (callback.failed || callback.code?.isNotEmpty != true) {
        throw const AuthException(
          'The sign-in callback did not include an authorization code.',
        );
      }
      // The auth stream is subscribed before the exchange emits signedIn.
      await _client.auth
          .exchangeCodeForSession(callback.code!)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      if (mounted) {
        setState(
          () => _signInError = 'Could not complete sign-in. Start sign-in again from this browser.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _exchanging = false);
        _acceptSession(_client.auth.currentSession);
      }
    }
  }

  void _acceptSession(Session? session) {
    if (!mounted) return;
    final user = session?.user;
    final changed = _user?.id != user?.id || _user?.email != user?.email;
    if (changed) {
      _checkId++;
      final previousChannel = _profileChannel;
      if (previousChannel != null) {
        unawaited(_approvals.unwatch(previousChannel));
      }
      _profileChannel = user == null
          ? null
          : _approvals.watch(
              () => unawaited(_checkApproval()),
              userId: user.id,
            );
      setState(() {
        _user = user;
        _profile = null;
        _approvalError = null;
        _checking = false;
        if (user != null) _signInError = null;
      });
    }
    if (user != null) unawaited(_checkApproval());
  }

  Future<void> _checkApproval() async {
    final user = _user;
    if (!mounted || user == null || _exchanging) return;
    final check = ++_checkId;
    setState(() => _checking = true);
    try {
      final profile = await _approvals.myProfile().timeout(
        const Duration(seconds: 10),
      );
      if (!mounted || check != _checkId || profile.id != _user?.id) return;
      setState(() {
        _profile = profile;
        _approvalError = null;
        _checking = false;
      });
    } catch (error) {
      if (!mounted || check != _checkId) return;
      setState(() {
        _profile = null;
        _approvalError = error is PostgrestException && error.code == 'PGRST202'
            ? 'Student approval is not set up in Supabase yet. Ask the administrator to apply the approval migration.'
            : 'Connect to verify your approval status, then select Refresh Status.';
        _checking = false;
      });
    }
  }

  Future<void> _signOut() async {
    try {
      await ref.read(authProvider).signOut();
    } catch (_) {
      if (mounted && _client.auth.currentSession != null) {
        setState(
          () => _approvalError = 'Could not sign out. Connect and try again.',
        );
      }
    } finally {
      if (mounted) _acceptSession(_client.auth.currentSession);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkApproval());
  }

  void _toggleTheme() {
    setState(() => _light = !_light);
    unawaited(widget.preferences.setBool('light_theme', _light));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _approvalPoll.cancel();
    final channel = _profileChannel;
    if (channel != null) unawaited(_approvals.unwatch(channel));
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
  Widget build(BuildContext context) {
    final user = _user;
    final profile = _profile;
    final allowed = profile?.canAccess == true;
    return MaterialApp(
      // Reset the navigator when approval is lost, including an open lesson route.
      key: ValueKey((user?.id, allowed, profile?.isAdmin)),
      title: 'PMTI Solutions',
      themeMode: _light ? ThemeMode.light : ThemeMode.dark,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: _exchanging
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : user == null
          ? LoginScreen(toggleTheme: _toggleTheme, signInError: _signInError)
          : allowed
          ? Dashboard(
              user: user.id,
              admin: profile!.isAdmin,
              offlineOnly: false,
              toggleTheme: _toggleTheme,
              reconnect: _checkApproval,
              onSignOut: _signOut,
            )
          : ApprovalGate(
              email: profile?.email ?? user.email ?? '',
              profile: profile,
              error: _approvalError,
              refreshing: _checking,
              refresh: _checkApproval,
              signOut: _signOut,
            ),
    );
  }
}
