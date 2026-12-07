import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/lesson.dart';
import '../models/user_profile.dart';

class ApprovalService {
  ApprovalService(this._client);

  final SupabaseClient _client;
  int _channelNumber = 0;

  Future<UserProfile> myProfile() async =>
      UserProfile.fromJson((await _client.rpc('pmti_my_profile')) as Json);

  Future<List<UserProfile>> students() async {
    const pageSize = 200;
    final result = <UserProfile>[];
    for (var start = 0; ; start += pageSize) {
      final page = await _client
          .from('user_profiles')
          .select('id,email,full_name,role,status,created_at')
          .eq('role', 'student')
          .order('created_at', ascending: false)
          .order('id')
          .range(start, start + pageSize - 1);
      result.addAll(page.map(UserProfile.fromJson));
      if (page.length < pageSize) return result;
    }
  }

  Future<UserProfile> update(String id, ApprovalStatus status) async {
    final result = await _client.rpc(
      'pmti_set_student_approval',
      params: {'p_id': id, 'p_status': status.name},
    );
    return UserProfile.fromJson(result as Json);
  }

  RealtimeChannel watch(VoidCallback onChange, {String? userId}) {
    final filter = userId == null
        ? null
        : PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: userId,
          );
    return _client
        .channel('pmti-profiles-${_channelNumber++}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'user_profiles',
          filter: filter,
          callback: (_) => onChange(),
        )
        .subscribe();
  }

  Future<void> unwatch(RealtimeChannel channel) async {
    await _client.removeChannel(channel);
  }
}

typedef VoidCallback = void Function();
