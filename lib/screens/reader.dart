import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/lesson.dart';
import '../providers/app_providers.dart';
import '../services/library_service.dart';
import '../widgets/diagram_view.dart';
import 'admin.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.lesson,
    required this.user,
    required this.admin,
    required this.onSync,
    this.initialPage = 0,
    this.localOnly = false,
    this.historical = false,
    this.showHistory = false,
  });
  final Lesson lesson;
  final String user;
  final bool admin;
  final bool localOnly;
  final bool historical;
  final bool showHistory;
  final int initialPage;
  final Future<void> Function() onSync;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin {
  late Lesson _lesson = widget.lesson;
  late final TabController _tabs = TabController(length: 2, vsync: this);
  StudentStore get _student => ref.read(studentProvider(widget.user).notifier);
  final _pdf = PdfViewerController();
  late Future<({LessonAsset? asset, List<Json> pins, bool local})> _content =
      _fetch();
  LanguageMode _language = LanguageMode.both;
  bool _focus = false;
  bool _working = false;
  late int _page = math.max(1, widget.initialPage);
  final _checked = <int>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.showHistory) {
        unawaited(_run(_history, indicateProgress: false));
      }
      if (_canTrack) unawaited(_recordOpen());
    });
  }

  bool get _canTrack => !widget.historical && _lesson.published;

  Future<void> _recordOpen() async {
    final library = ref.read(libraryProvider);
    try {
      final content = await _content;
      if (!mounted) return;
      await _student.advance(_lesson.id, ProgressStage.opened);
      if (!mounted) return;
      if (!widget.admin && !content.local) {
        unawaited(library.log(documentId: _lesson.id));
      }
      unawaited(widget.onSync());
    } catch (_) {
      // The reader displays load errors and allows retrying.
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<({LessonAsset? asset, List<Json> pins, bool local})> _fetch() async {
    final library = ref.read(libraryProvider);
    if (!widget.localOnly) {
      try {
        final parts = await Future.wait<Object?>([
          _lesson.path.isEmpty
              ? Future<LessonAsset?>.value()
              : library
                    .download(_lesson.path)
                    .then((bytes) => LessonAsset(bytes, _lesson.mime)),
          if (_lesson.kind == LessonKind.boardview)
            library.hotspots(_lesson.versionId),
        ]).timeout(const Duration(seconds: 15));
        return (
          asset: parts.first as LessonAsset?,
          pins: parts.length == 2
              ? parts[1] as List<Json>
              : rows(_lesson.content['notes']),
          local: false,
        );
      } catch (_) {
        if (!_canTrack || !mounted) rethrow;
      }
    }
    final student = _student;
    await student.ready;
    final local = student.localLesson(_lesson.id, _lesson.versionId);
    if (local == null) {
      throw StateError(
        'Connect to open this lesson. This version is not downloaded.',
      );
    }
    final asset = _lesson.path.isEmpty ? null : await student.localAsset(local);
    if (_lesson.path.isNotEmpty && asset == null) {
      throw StateError('Download this lesson again online.');
    }
    return (
      asset: asset,
      pins: rows(local.data['offline_hotspots']),
      local: true,
    );
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool indicateProgress = true,
  }) async {
    if (_working) return;
    if (indicateProgress) setState(() => _working = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted && indicateProgress) setState(() => _working = false);
    }
  }

  Future<void> _history() async {
    final cachedLesson = _student.localLesson(_lesson.id, _lesson.versionId);
    final cached = rows(
      cachedLesson?.data['offline_history'] ?? _lesson.data['offline_history'],
    ).map(Lesson.new).toList();
    final offlineHistory = cached.isEmpty ? [_lesson] : cached;
    final versions = widget.localOnly
        ? Future.value((lessons: offlineHistory, local: true))
        : ref
              .read(libraryProvider)
              .versions(_lesson.id)
              .timeout(const Duration(seconds: 8))
              .then((lessons) => (lessons: lessons, local: false))
              .onError((_, _) => (lessons: offlineHistory, local: true));
    final selection = await showDialog<Lesson>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Version History'),
        content: SizedBox(
          width: 520,
          height: math.min(420.0, MediaQuery.sizeOf(context).height * 0.48),
          child: FutureBuilder<({List<Lesson> lessons, bool local})>(
            future: versions,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text('Could not load history.\n${snapshot.error}');
              }
              if (!snapshot.hasData) {
                return const Center(
                  heightFactor: 2,
                  child: CircularProgressIndicator(),
                );
              }
              return ListView(
                children: [
                  for (final version in snapshot.data!.lessons)
                    ListTile(
                      title: Text(
                        '${version.version} · ${MaterialLocalizations.of(context).formatMediumDate(version.date)}',
                      ),
                      subtitle: Text(version.notes),
                      trailing: version.versionId == _lesson.versionId
                          ? const Icon(Icons.check)
                          : const Icon(Icons.chevron_right),
                      enabled:
                          !snapshot.data!.local &&
                          version.versionId != _lesson.versionId,
                      onTap: () => Navigator.pop(context, version),
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (selection == null || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          lesson: selection,
          user: widget.user,
          admin: widget.admin,
          historical: true,
          onSync: widget.onSync,
          localOnly: widget.localOnly,
        ),
      ),
    );
    if (widget.admin && mounted && !widget.historical) await _refreshLesson();
  }

  Future<void> _refreshLesson() async {
    final latest = await ref.read(libraryProvider).current(_lesson.id);
    if (!mounted ||
        latest == null ||
        (latest.versionId == _lesson.versionId &&
            latest.published == _lesson.published)) {
      return;
    }
    setState(() {
      _lesson = latest;
      _checked.clear();
      _page = 1;
      _content = _fetch();
    });
    if (_canTrack) unawaited(_recordOpen());
  }

  Future<void> _edit() => _run(() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AdminEditor(current: _lesson)),
    );
    if (saved == true && mounted) await _refreshLesson();
  });

  Future<void> _publish() => _run(() async {
    await ref.read(libraryProvider).setPublished(_lesson, true);
    if (mounted) await _refreshLesson();
  });

  Future<void> _restore() async {
    final current = await ref.read(libraryProvider).current(_lesson.id);
    if (current == null || !mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AdminEditor(current: current, fromVersion: _lesson),
      ),
    );
    if (saved == true && mounted) Navigator.of(context).pop();
  }

  Widget _languages(String english, String bangla) {
    final texts = [
      if (_language != LanguageMode.bangla) ('English', english),
      if (_language != LanguageMode.english) ('বাংলা', bangla),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = texts.length == 2 && constraints.maxWidth >= 440;
        final blocks = [
          for (final (label, value) in texts)
            Padding(
              padding: const EdgeInsets.only(bottom: 14, right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (texts.length == 2)
                    Text(label, style: Theme.of(context).textTheme.labelMedium),
                  SelectableText(value, style: const TextStyle(height: 1.55)),
                ],
              ),
            ),
        ];
        return sideBySide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: blocks
                    .map((block) => Expanded(child: block))
                    .toList(),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: blocks,
              );
      },
    );
  }

  Widget _explanation() {
    final steps = rows(_lesson.content['steps']);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(_lesson.title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text('${_lesson.device} · ${_lesson.category} · ${_lesson.version}'),
        const SizedBox(height: 18),
        _languages(_lesson.english, _lesson.bangla),
        if (_lesson.kind == LessonKind.guide)
          for (var i = 0; i < steps.length; i++)
            Card(
              child: Column(
                children: [
                  CheckboxListTile(
                    value: _checked.contains(i),
                    title: Text('Diagnosis step ${i + 1}'),
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _checked.add(i);
                      } else {
                        _checked.remove(i);
                      }
                    }),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (key, label) in const [
                          ('symptom', 'Symptom'),
                          ('cause', 'Cause'),
                          ('testing', 'Testing points'),
                          ('solution', 'Solution'),
                        ]) ...[
                          Text(
                            label,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          _languages(
                            str(steps[i], '${key}_en'),
                            str(steps[i], '${key}_bn'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Future<void> _advance(ProgressStage stage) => _run(() async {
    await _student.advance(_lesson.id, stage);
    unawaited(widget.onSync());
  });

  Future<void> _download(LessonAsset? asset, List<Json> pins) => _run(() async {
    final library = ref.read(libraryProvider);
    List<Lesson> history;
    try {
      history = await library
          .versions(_lesson.id)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      history = [_lesson];
    }
    if (!mounted) return;
    await _student.pin(_lesson, asset, pins, [
      for (final version in history)
        {
          'id': version.versionId,
          'revision': version.data['revision'],
          'created_at': version.data['created_at'],
          'change_notes': version.notes,
        },
    ]);
  });

  Future<void> _bookmark(int page) => _run(() async {
    await _student.mark(_lesson, page);
    unawaited(widget.onSync());
  });

  Widget _pdfViewer(LessonAsset asset) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.equal, control: true): () {
        if (_pdf.isReady) unawaited(_pdf.zoomUp());
      },
      const SingleActivator(LogicalKeyboardKey.minus, control: true): () {
        if (_pdf.isReady) unawaited(_pdf.zoomDown());
      },
    },
    child: Focus(
      autofocus: true,
      child: PdfViewer.data(
        asset.bytes,
        controller: _pdf,
        sourceName: _lesson.versionId,
        params: PdfViewerParams(
          onPageChanged: (page) {
            if (page != null && mounted) setState(() => _page = page);
          },
          onViewerReady: (document, controller) {
            final target = math.max(
              1,
              math.min(document.pages.length, widget.initialPage),
            );
            if (target > 1) unawaited(controller.goToPage(pageNumber: target));
          },
        ),
      ),
    ),
  );

  Widget _toolbar(
    StudentState student,
    ({LessonAsset? asset, List<Json> pins, bool local})? content,
  ) {
    final downloads = student.downloads;
    final isDownloaded = downloads.any(
      (item) => item.versionId == _lesson.versionId,
    );
    final hasDownload = downloads.any((item) => item.id == _lesson.id);
    final canAct = !_working && _canTrack && content != null;
    final canDownload = canAct && !isDownloaded && !content.local;
    final bookmarked = student.marked(_lesson.id, 0);
    final stage = student.progress(_lesson.id);
    final completed = stage == ProgressStage.completed;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: canAct ? () => _bookmark(0) : null,
                  icon: Icon(
                    bookmarked ? Icons.bookmark : Icons.bookmark_outline,
                  ),
                  label: Text(bookmarked ? 'Bookmarked' : 'Bookmark'),
                ),
                FilledButton.tonalIcon(
                  onPressed: canAct && !completed
                      ? () => _advance(ProgressStage.completed)
                      : null,
                  icon: const Icon(Icons.task_alt),
                  label: Text(completed ? 'Completed' : 'Mark Completed'),
                ),
                OutlinedButton.icon(
                  onPressed: canDownload
                      ? () => _download(content.asset, content.pins)
                      : null,
                  icon: Icon(
                    isDownloaded
                        ? Icons.download_done
                        : Icons.download_outlined,
                  ),
                  label: Text(
                    isDownloaded
                        ? 'Saved Offline'
                        : hasDownload
                        ? 'Update Offline Copy'
                        : 'Save for Offline',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _working
                      ? null
                      : () => _run(_history, indicateProgress: false),
                  icon: const Icon(Icons.history),
                  label: const Text('Version History'),
                ),
                if (widget.admin && !widget.localOnly) ...[
                  if (widget.historical)
                    OutlinedButton.icon(
                      onPressed: _working ? null : () => _run(_restore),
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore Version'),
                    )
                  else ...[
                    OutlinedButton.icon(
                      onPressed: _working ? null : _edit,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit Lesson'),
                    ),
                    FilledButton.icon(
                      onPressed: _working || _lesson.published
                          ? null
                          : _publish,
                      icon: const Icon(Icons.publish),
                      label: Text(_lesson.published ? 'Published' : 'Publish'),
                    ),
                  ],
                ],
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<LanguageMode>(
                  segments: const [
                    ButtonSegment(
                      value: LanguageMode.english,
                      label: Text('EN'),
                    ),
                    ButtonSegment(
                      value: LanguageMode.bangla,
                      label: Text('বাংলা'),
                    ),
                    ButtonSegment(
                      value: LanguageMode.both,
                      label: Text('Both'),
                    ),
                  ],
                  selected: {_language},
                  onSelectionChanged: (value) {
                    setState(() {
                      _language = value.first;
                      _focus = false;
                    });
                    if (MediaQuery.sizeOf(context).width < 850) {
                      _tabs.animateTo(1);
                    }
                  },
                ),
                if (_canTrack && _lesson.kind == LessonKind.pdf)
                  TextButton.icon(
                    onPressed: canAct ? () => _bookmark(_page) : null,
                    icon: Icon(
                      student.marked(_lesson.id, _page)
                          ? Icons.bookmark
                          : Icons.bookmark_add_outlined,
                    ),
                    label: Text(
                      student.marked(_lesson.id, _page)
                          ? 'Page $_page bookmarked'
                          : 'Bookmark page $_page',
                    ),
                  ),
                if (_canTrack &&
                    (stage?.index ?? -1) < ProgressStage.read.index)
                  TextButton(
                    onPressed: canAct
                        ? () => _advance(ProgressStage.read)
                        : null,
                    child: const Text('Mark as read'),
                  ),
                if (!widget.historical && hasDownload)
                  TextButton.icon(
                    onPressed: _working
                        ? null
                        : () => _run(() => _student.unpin(_lesson.id)),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove Offline Copy'),
                  ),
              ],
            ),
            if (isDownloaded)
              Text(
                kIsWeb ? 'Saved in this browser' : 'Saved on this device',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (widget.admin && !_lesson.published && !widget.historical)
              Text(
                'Publish this draft to enable bookmarks, progress, and offline downloads.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final student = ref.watch(studentProvider(widget.user));
    return FutureBuilder(
      future: _content,
      builder: (context, snapshot) {
        final content = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        final asset = content?.asset;
        final explanation = _explanation();
        Widget panel = explanation;
        if (snapshot.hasError) {
          panel = Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Could not open the lesson.\n${snapshot.error}'),
                  TextButton(
                    onPressed: () {
                      setState(() => _content = _fetch());
                      if (_canTrack) unawaited(_recordOpen());
                    },
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        } else if (content == null) {
          panel = const Center(child: CircularProgressIndicator());
        } else if (asset != null) {
          final visual = _lesson.kind == LessonKind.pdf
              ? _pdfViewer(asset)
              : DiagramView(
                  key: ValueKey(_lesson.versionId),
                  asset: asset,
                  points: content.pins,
                  aspectRatio: (_lesson.content['aspect_ratio'] as num?)
                      ?.toDouble(),
                );
          final wide = MediaQuery.sizeOf(context).width >= 850;
          panel = _focus
              ? visual
              : wide
              ? Row(
                  children: [
                    Expanded(flex: 3, child: visual),
                    const VerticalDivider(width: 1),
                    Expanded(flex: 2, child: explanation),
                  ],
                )
              : Column(
                  children: [
                    TabBar(
                      controller: _tabs,
                      tabs: const [
                        Tab(text: 'Viewer'),
                        Tab(text: 'Explanation'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabs,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [visual, explanation],
                      ),
                    ),
                  ],
                );
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(_lesson.title),
            actions: [
              if (asset != null)
                IconButton(
                  tooltip: _focus ? 'Exit reader mode' : 'Reader mode',
                  icon: Icon(_focus ? Icons.fullscreen_exit : Icons.fullscreen),
                  onPressed: () => setState(() => _focus = !_focus),
                ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(student, content),
              if (_working) const LinearProgressIndicator(),
              const Divider(height: 1),
              Expanded(child: panel),
            ],
          ),
        );
      },
    );
  }
}
