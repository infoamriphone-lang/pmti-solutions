import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/lesson.dart';

class LessonAsset {
  const LessonAsset(this.bytes, this.mime);
  final Uint8List bytes;
  final String mime;
}

class LibraryService {
  LibraryService(this.client);
  final SupabaseClient client;
  static const maxAssetBytes = 25 * 1024 * 1024;
  static const _uuid = Uuid();
  StorageFileApi get bucket => client.storage.from('repair-library');

  Future<List<Lesson>> search({
    String query = '',
    String device = '',
    String category = '',
    String ic = '',
    int offset = 0,
    int limit = 60,
    String? documentId,
  }) async {
    final result = await client.rpc(
      'pmti_library',
      params: {
        'p_query': query,
        'p_device': device,
        'p_category': category,
        'p_ic': ic,
        'p_offset': offset,
        'p_limit': limit,
        'p_document': documentId,
      },
    );
    return rows(result).map(Lesson.new).toList();
  }

  Future<Lesson?> current(String id) async {
    final found = await search(documentId: id, limit: 1);
    return found.isEmpty ? null : found.first;
  }

  Future<List<Json>> _paged(
    Future<List<dynamic>> Function(int, int) fetch,
  ) async {
    const size = 200;
    final result = <Json>[];
    for (var start = 0; ; start += size) {
      final batch = rows(await fetch(start, start + size - 1));
      result.addAll(batch);
      if (batch.length < size) return result;
    }
  }

  Future<List<Json>> filterOptions() => _paged(
    (start, end) async => client
        .from('document_versions')
        .select('device_model,category,ic_name')
        .order('id', ascending: true)
        .range(start, end),
  );

  static const _liveVersion =
      'version:document_versions!documents_current_version_fk!inner';

  Future<Map<String, int>> publishedModelCounts() async {
    final counts = <String, int>{};
    for (final row in await _paged(
      (start, end) async => client
          .from('documents')
          .select('$_liveVersion(device_model)')
          .eq('status', 'published')
          .order('id', ascending: true)
          .range(start, end),
    )) {
      final model = str(
        Map<String, dynamic>.from(row['version'] as Map),
        'device_model',
      );
      counts.update(model, (count) => count + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  Future<List<Lesson>> modelLessons({
    required String device,
    required LessonKind? kind,
    required int offset,
    required int limit,
  }) async {
    var request = client
        .from('documents')
        .select(
          '$_liveVersion(id,document_id,revision,title,kind,device_model,category,'
          'ic_name,keywords,body_en,body_bn,change_notes,file_path,mime_type,'
          'content,created_at,published_at)',
        )
        .eq('status', 'published')
        .eq('version.device_model', device);
    if (kind != null) request = request.eq('version.kind', kind.name);
    final result = await request
        .order('updated_at')
        .order('id', ascending: true)
        .range(offset, offset + limit - 1);
    return [
      for (final row in result)
        Lesson({
          ...row['version'] as Map<String, dynamic>,
          'status': 'published',
        }),
    ];
  }

  Future<List<Lesson>> versions(String id) async => (await _paged(
    (start, end) async => client
        .from('document_versions')
        .select()
        .eq('document_id', id)
        .order('revision', ascending: false)
        .range(start, end),
  )).map(Lesson.new).toList();

  Future<List<Json>> hotspots(String versionId) => _paged(
    (start, end) async => client
        .from('boardview_hotspots')
        .select()
        .eq('version_id', versionId)
        .order('ordinal', ascending: true)
        .range(start, end),
  );

  Future<Uint8List> download(String path) => bucket.download(path);

  Future<List<Json>> marks() => _paged(
    (start, end) async =>
        rows(await client.rpc('pmti_saved').range(start, end)),
  );

  Future<List<Json>> progress(String user) => _paged(
    (start, end) async => client
        .from('lesson_progress')
        .select()
        .eq('user_id', user)
        .order('document_id', ascending: true)
        .range(start, end),
  );

  Future<void> syncMark(String user, Json row) async {
    await client.from('bookmarks').upsert({
      'user_id': user,
      'document_id': row['document_id'],
      'page': row['page'],
      'removed': row['removed'],
    }, onConflict: 'user_id,document_id,page');
  }

  Future<void> syncProgress(String user, Json row) async {
    await client.from('lesson_progress').upsert({
      'user_id': user,
      'document_id': row['document_id'],
      'status': row['status'],
    }, onConflict: 'user_id,document_id');
  }

  Future<void> log({String? documentId, String? query}) async {
    final term = query?.trim();
    if (documentId == null && (term == null || term.runes.length < 2)) return;
    try {
      await client
          .from('analytics_logs')
          .insert(
            documentId != null
                ? {'event_type': 'view', 'document_id': documentId}
                : {
                    'event_type': 'search',
                    'search_term': String.fromCharCodes(term!.runes.take(120)),
                  },
          );
    } catch (_) {
      // Analytics are best effort and must not interrupt the library.
    }
  }

  Future<Json> progressSummary() async => Map<String, dynamic>.from(
    await client.rpc('pmti_progress_summary') as Map,
  );

  Future<Json> analytics() async =>
      Map<String, dynamic>.from(await client.rpc('pmti_analytics') as Map);

  Future<void> setPublished(Lesson lesson, bool publish) async {
    await client.rpc(
      'set_pmti_published',
      params: {
        'p_document': lesson.id,
        'p_expected': lesson.versionId,
        'p_publish': publish,
      },
    );
  }

  Future<void> save({
    required Json data,
    required bool publish,
    Lesson? current,
    LessonAsset? asset,
  }) async {
    final id = current?.id ?? _uuid.v4();
    final version = _uuid.v4();
    final path = '$id/$version/asset';
    if (asset != null) {
      if (asset.bytes.length > maxAssetBytes) {
        throw StateError('Attachments must be 25 MB or smaller.');
      }
      await bucket.uploadBinary(
        path,
        asset.bytes,
        fileOptions: FileOptions(contentType: asset.mime),
      );
    }
    final params = {
      'p_document': id,
      'p_version': version,
      'p_expected': current?.versionId,
      'p_publish': publish,
      'p_data': data,
    };
    try {
      await client.rpc('save_pmti_version', params: params);
    } on PostgrestException {
      if (asset != null) {
        try {
          await bucket.remove([path]);
        } catch (_) {
          // Storage RLS also prevents removal if a committed version references the upload.
        }
      }
      rethrow;
    } catch (_) {
      // A connection failure can happen after the server commits. Retry with the same UUIDs.
      await client.rpc('save_pmti_version', params: params);
    }
  }
}
