import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../services/auth_service.dart';
import '../widgets/pmti_brand.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, required this.toggleTheme, this.signInError});
  final String? signInError;
  final VoidCallback toggleTheme;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _fullName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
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
          data: {
            if (_fullName.text.trim().isNotEmpty)
              'full_name': _fullName.text.trim(),
          },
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
    _fullName.dispose();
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
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: PmtiLogo(height: 124)),
                      const SizedBox(height: 12),
                      Text(
                        'Welcome to PMTI Solutions',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Repair documentation and training',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      if (widget.signInError != null) ...[
                        Text(widget.signInError!),
                        const SizedBox(height: 12),
                      ],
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
                      if (_signup) ...[
                        TextFormField(
                          controller: _fullName,
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          decoration: const InputDecoration(
                            labelText: 'Full name (optional)',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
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
                        decoration: const InputDecoration(
                          labelText: 'Password',
                        ),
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
                          _signup
                              ? 'Create student account'
                              : 'Sign in with email',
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
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
