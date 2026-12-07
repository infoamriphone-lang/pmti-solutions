import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../services/auth_service.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({
    super.key,
    required this.findOfflineUser,
    required this.openOffline,
    required this.retrySession,
    required this.toggleTheme,
  });
  final Future<String?> Function() findOfflineUser;
  final ValueChanged<String> openOffline;
  final Future<void> Function() retrySession;
  final VoidCallback toggleTheme;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final Future<String?> _offlineUser = widget.findOfflineUser();
  bool _signup = false;
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await _run(() async {
      final auth = ref.read(supabaseProvider).auth;
      if (_signup) {
        final result = await auth.signUp(
          emailRedirectTo: AuthService.browserRedirect,
          email: _email.text.trim(),
          password: _password.text,
        );
        if (mounted && result.session == null) {
          setState(() {
            _signup = false;
            _message =
                'Open the confirmation email, then return here to sign in.';
          });
        }
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: [
        IconButton(
          tooltip: 'Switch theme',
          onPressed: widget.toggleTheme,
          icon: const Icon(Icons.contrast),
        ),
      ],
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 410),
          child: AutofillGroup(
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Icon(
                      Icons.memory,
                      size: 48,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'PMTI Solutions',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  const Text('Repair documentation and training'),
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() => ref.read(authProvider).google()),
                    icon: const Icon(Icons.account_circle_outlined),
                    label: const Text('Continue with Google'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Administrators use Google. Students can use Google or email.',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Email'),
                    validator: (value) => (value ?? '').trim().contains('@')
                        ? null
                        : 'Enter your email address.',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    autofillHints: [
                      _signup
                          ? AutofillHints.newPassword
                          : AutofillHints.password,
                    ],
                    decoration: const InputDecoration(labelText: 'Password'),
                    onFieldSubmitted: (_) => _submit(),
                    validator: (value) =>
                        (value ?? '').length >= (_signup ? 8 : 1)
                        ? null
                        : (_signup
                              ? 'Use at least 8 characters.'
                              : 'Enter your password.'),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _signup ? 'Create student account' : 'Sign in with email',
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _signup = !_signup;
                            _message = null;
                          }),
                    child: Text(
                      _signup
                          ? 'Already have an account? Sign in'
                          : 'Create a student account',
                    ),
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_message!, semanticsLabel: _message),
                    ),
                  FutureBuilder(
                    future: _offlineUser,
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) return const SizedBox.shrink();
                      return TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => widget.openOffline(snapshot.data!),
                        icon: const Icon(Icons.offline_pin),
                        label: const Text('Open downloaded lessons'),
                      );
                    },
                  ),
                  if (ref.read(supabaseProvider).auth.currentSession != null)
                    TextButton(
                      onPressed: _busy ? null : () => _run(widget.retrySession),
                      child: const Text('Retry session check'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
