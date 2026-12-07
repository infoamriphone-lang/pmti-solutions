import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/user_profile.dart';
import '../services/approval_service.dart';
import 'app_providers.dart';

final approvalServiceProvider = Provider<ApprovalService>(
  (ref) => ApprovalService(ref.watch(supabaseProvider)),
);

final studentApprovalsProvider =
    StateNotifierProvider.autoDispose<
      StudentApprovalsController,
      AsyncValue<List<UserProfile>>
    >((ref) => StudentApprovalsController(ref.watch(approvalServiceProvider)));

class StudentApprovalsController
    extends StateNotifier<AsyncValue<List<UserProfile>>> {
  StudentApprovalsController(this._service) : super(const AsyncLoading()) {
    _channel = _service.watch(_scheduleRefresh);
    _poll = Timer.periodic(const Duration(seconds: 25), (_) => refresh());
    unawaited(refresh());
  }

  final ApprovalService _service;
  late final RealtimeChannel _channel;
  late final Timer _poll;
  Timer? _debounce;
  int _request = 0;

  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), refresh);
  }

  Future<void> refresh() async {
    if (!mounted) return;
    final request = ++_request;
    try {
      final profiles = await _service.students().timeout(
        const Duration(seconds: 12),
      );
      if (mounted && request == _request) state = AsyncData(profiles);
    } catch (error, stack) {
      if (mounted && request == _request) {
        state = AsyncError<List<UserProfile>>(
          error,
          stack,
        ).copyWithPrevious(state);
      }
    }
  }

  Future<void> update(String id, ApprovalStatus status) async {
    final updated = await _service
        .update(id, status)
        .timeout(const Duration(seconds: 12));
    if (!mounted) return;
    final previous = state.valueOrNull ?? [];
    _request++;
    state = AsyncData([
      for (final profile in previous)
        profile.id == updated.id ? updated : profile,
    ]);
    unawaited(refresh());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _poll.cancel();
    unawaited(_service.unwatch(_channel));
    super.dispose();
  }
}
