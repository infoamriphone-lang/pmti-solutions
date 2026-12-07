import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/user_profile.dart';
import '../providers/approval_providers.dart';

class StudentApprovals extends ConsumerStatefulWidget {
  const StudentApprovals({super.key});

  @override
  ConsumerState<StudentApprovals> createState() => _StudentApprovalsState();
}

class _StudentApprovalsState extends ConsumerState<StudentApprovals> {
  ApprovalStatus? _filter = ApprovalStatus.pending;
  final _updating = <String>{};

  Future<void> _update(UserProfile profile, ApprovalStatus status) async {
    if (_updating.contains(profile.id)) return;
    setState(() => _updating.add(profile.id));
    try {
      await ref
          .read(studentApprovalsProvider.notifier)
          .update(profile.id, status);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update approval. Refresh and try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating.remove(profile.id));
    }
  }

  Widget _profileCard(UserProfile profile) {
    final theme = Theme.of(context);
    final busy = _updating.contains(profile.id);
    final rejected = profile.status == ApprovalStatus.rejected;
    final approved = profile.status == ApprovalStatus.approved;
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(profile.createdAt);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (profile.status) {
      ApprovalStatus.approved => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      ApprovalStatus.rejected => (
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      ApprovalStatus.pending => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.person_outline),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.fullName.isEmpty
                            ? 'Name unavailable'
                            : profile.fullName,
                        style: theme.textTheme.titleMedium,
                      ),
                      SelectableText(profile.email),
                      Text('Signed up $date', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Text(
                      profile.status.label,
                      style: TextStyle(color: foreground),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (!approved)
                  FilledButton.tonalIcon(
                    onPressed: busy
                        ? null
                        : () => _update(profile, ApprovalStatus.approved),
                    icon: const Icon(Icons.check),
                    label: const Text('Approve'),
                  ),
                if (!rejected)
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => _update(profile, ApprovalStatus.rejected),
                    icon: const Icon(Icons.block),
                    label: Text(approved ? 'Revoke' : 'Reject'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final approvals = ref.watch(studentApprovalsProvider);
    final profiles = approvals.valueOrNull ?? [];
    final visible = profiles
        .where((profile) => _filter == null || _filter == profile.status)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 8,
            runSpacing: 3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final filter in <ApprovalStatus?>[
                ...ApprovalStatus.values,
                null,
              ])
                ChoiceChip(
                  label: Text(filter?.label ?? 'All'),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
              IconButton(
                tooltip: 'Refresh student approvals',
                icon: const Icon(Icons.refresh),
                onPressed: ref.read(studentApprovalsProvider.notifier).refresh,
              ),
            ],
          ),
        ),
        if (approvals.hasError)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              'Could not load the latest student approvals. Try refreshing.',
            ),
          ),
        Expanded(
          child: approvals.isLoading && profiles.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : visible.isEmpty
              ? Center(
                  child: Text(
                    _filter == null
                        ? 'No students yet.'
                        : 'No ${_filter!.name} students.',
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) => _profileCard(visible[index]),
                ),
        ),
      ],
    );
  }
}
