import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/lesson.dart';
import '../services/auth_service.dart';
import '../services/device_vault.dart';
import '../services/library_service.dart';

final vaultProvider = Provider<DeviceVault>(
  (ref) => throw UnimplementedError(),
);
final supabaseProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);
final authProvider = Provider<AuthService>(
  (ref) => AuthService(ref.watch(supabaseProvider)),
);
final libraryProvider = Provider<LibraryService>(
  (ref) => LibraryService(ref.watch(supabaseProvider)),
);

class StudentState {
  const StudentState([this.data = const {}]);
  final Json data;
  Map<String, Json> table(String name) =>
      Map<String, Json>.from(data[name] as Map? ?? {});
  List<Lesson> get downloads =>
      table('downloads').values.map(Lesson.new).toList();
  List<Json> get bookmarks =>
      table('marks').values.where((row) => row['removed'] != true).toList();
  ProgressStage? progress(String id) {
    final row = table('progress')[id];
    return row == null ? null : ProgressStage.values.byName(str(row, 'status'));
  }

  bool marked(String id, int page) =>
      table('marks')['$id/$page']?['removed'] == false;
}

final studentProvider = StateNotifierProvider.autoDispose
    .family<StudentStore, StudentState, String>(
      (ref, user) => StudentStore(
        user,
        ref.watch(vaultProvider),
        ref.watch(libraryProvider),
      ),
    );

class StudentStore extends StateNotifier<StudentState> {
  StudentStore(this.user, this.vault, this.library)
    : super(const StudentState()) {
    ready = _load();
    // Screen actions await ready or the serialized operation and surface failures.
    ready.ignore();
  }

  final String user;
  final DeviceVault vault;
  final LibraryService library;
  late final Future<void> ready;
  Future<void> _tail = Future<void>.value();

  bool get connected {
    final session = library.client.auth.currentSession;
    return session != null && session.user.id == user && !session.isExpired;
  }

  Future<void> _load() async {
    final data = await vault.getJson(user, 'state');
    if (mounted) state = StudentState(data);
  }

  Future<void> _serial(Future<void> Function() action) {
    final next = _tail.then((_) async {
      await ready;
      if (mounted) await action();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _commit(Json data) async {
    await vault.putJson(user, 'state', data);
    if (mounted) state = StudentState(data);
  }

  Future<void> mark(Lesson lesson, int page) => _serial(() async {
    final key = '${lesson.id}/$page';
    final marks = state.table('marks');
    final pending = state.table('pending_marks');
    final row = <String, dynamic>{
      'document_id': lesson.id,
      'page': page,
      'removed': state.marked(lesson.id, page),
      'title': lesson.title,
    };
    await _commit({
      ...state.data,
      'marks': marks..[key] = row,
      'pending_marks': pending..[key] = row,
    });
  });

  Future<void> advance(String id, ProgressStage stage) => _serial(() async {
    if ((state.progress(id)?.index ?? -1) >= stage.index) return;
    final row = <String, dynamic>{'document_id': id, 'status': stage.name};
    final progress = state.table('progress');
    final pending = state.table('pending_progress');
    await _commit({
      ...state.data,
      'progress': progress..[id] = row,
      'pending_progress': pending..[id] = row,
    });
  });

  Future<bool> _isPublished(String id) async {
    final lesson = await library.current(id);
    return lesson != null &&
        (lesson.published || lesson.data['has_live_version'] == true);
  }

  Future<void> sync() => _serial(() async {
    if (!connected) return;
    final pendingMarks = state.table('pending_marks');
    final pendingProgress = state.table('pending_progress');
    final marks = state.table('marks');
    final progress = state.table('progress');

    for (final entry in pendingMarks.entries.toList()) {
      if (!mounted || !connected) return;
      try {
        await library.syncMark(user, entry.value);
      } on PostgrestException catch (error) {
        if (error.code != '42501') rethrow;
        if (!connected || await _isPublished(str(entry.value, 'document_id'))) {
          rethrow;
        }
        marks.remove(entry.key);
      }
      pendingMarks.remove(entry.key);
      if (!mounted) return;
      await _commit({
        ...state.data,
        'marks': marks,
        'pending_marks': pendingMarks,
      });
    }
    for (final entry in pendingProgress.entries.toList()) {
      if (!mounted || !connected) return;
      try {
        await library.syncProgress(user, entry.value);
      } on PostgrestException catch (error) {
        if (error.code != '42501') rethrow;
        if (!connected || await _isPublished(entry.key)) rethrow;
        progress.remove(entry.key);
      }
      pendingProgress.remove(entry.key);
      if (!mounted) return;
      await _commit({
        ...state.data,
        'progress': progress,
        'pending_progress': pendingProgress,
      });
    }
    if (!mounted || !connected) return;
    final results = await Future.wait([
      library.marks(),
      library.progress(user),
    ]);
    if (!mounted) return;
    final remoteMarks = <String, Json>{};
    for (final row in results.first) {
      final key = '${row['document_id']}/${row['page']}';
      remoteMarks[key] = {
        ...row,
        if (row['title'] == null && marks[key]?['title'] != null)
          'title': marks[key]!['title'],
      };
    }
    await _commit({
      ...state.data,
      'marks': remoteMarks,
      'progress': {
        for (final row in results.last) str(row, 'document_id'): row,
      },
    });
  });

  Future<void> pin(
    Lesson lesson,
    LessonAsset? asset,
    List<Json> hotspots,
    List<Json> history,
  ) => _serial(() async {
    if (!lesson.published || (lesson.path.isNotEmpty && asset == null)) {
      throw StateError(
        'Open the published lesson online before downloading it.',
      );
    }
    final downloads = state.table('downloads');
    final previous = downloads[lesson.id];
    if (asset != null) {
      await vault.put(user, 'asset/${lesson.versionId}', asset.bytes);
    }
    await _commit({
      ...state.data,
      'downloads': downloads
        ..[lesson.id] = {
          ...lesson.data,
          'offline_hotspots': hotspots,
          'offline_history': history,
        },
    });
    final previousId = previous?['id'];
    if (previousId != null && previousId != lesson.versionId) {
      await vault.remove(user, 'asset/$previousId');
    }
  });

  Future<void> unpin(String id) => _serial(() async {
    final downloads = state.table('downloads');
    final old = downloads.remove(id);
    if (old == null) return;
    await _commit({...state.data, 'downloads': downloads});
    await vault.remove(user, "asset/${old['id']}");
  });

  Lesson? localLesson(String id, [String? version]) {
    final data = state.table('downloads')[id];
    if (data == null || (version != null && data['id'] != version)) return null;
    return Lesson(data);
  }

  Future<LessonAsset?> localAsset(Lesson lesson) async {
    final bytes = await vault.get(user, 'asset/${lesson.versionId}');
    return bytes == null ? null : LessonAsset(bytes, lesson.mime);
  }
}
