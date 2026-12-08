import 'package:material_ui/material_ui.dart';

import '../models/user_profile.dart';
import '../widgets/pmti_brand.dart';

class ApprovalGate extends StatelessWidget {
  const ApprovalGate({
    super.key,
    required this.email,
    required this.profile,
    required this.error,
    required this.refreshing,
    required this.refresh,
    required this.signOut,
  });

  final String email;
  final UserProfile? profile;
  final String? error;
  final bool refreshing;
  final VoidCallback refresh;
  final VoidCallback signOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = profile?.status;
    final useGoogle = profile?.reservedAdmin == true;
    final rejected = status == ApprovalStatus.rejected;
    final title = useGoogle
        ? 'Administrator Google sign-in required'
        : error != null
        ? 'Could not verify account approval'
        : rejected
        ? 'Account access rejected'
        : profile == null
        ? 'Checking account approval'
        : 'Account Pending Admin Approval';
    final text = useGoogle
        ? 'Sign out and choose Continue with Google using your administrator account.'
        : error ??
              (rejected
                  ? 'An administrator declined or revoked access. Contact the administrator if you need access.'
                  : 'An administrator must approve your account before you can open the library.');

    return Scaffold(
      appBar: AppBar(title: const PmtiTitle()),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      rejected
                          ? Icons.lock_outline
                          : Icons.verified_user_outlined,
                      size: 32,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(title, style: theme.textTheme.headlineSmall),
                    if (!useGoogle &&
                        error == null &&
                        status == ApprovalStatus.pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'আপনার অ্যাকাউন্ট অ্যাডমিন অ্যাপ্রুভালের অপেক্ষায় আছে',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    const SizedBox(height: 14),
                    if (email.isNotEmpty)
                      SelectableText(email, style: theme.textTheme.titleMedium),
                    if (status != null) Text('Status: ${status.label}'),
                    const SizedBox(height: 8),
                    Text(text),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: refreshing ? null : refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh Status'),
                        ),
                        OutlinedButton.icon(
                          onPressed: signOut,
                          icon: const Icon(Icons.logout),
                          label: const Text('Sign Out'),
                        ),
                      ],
                    ),
                    if (refreshing)
                      const Padding(
                        padding: EdgeInsets.only(top: 14),
                        child: LinearProgressIndicator(),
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
}
