import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/lesson.dart';
import '../models/user_profile.dart';
import '../providers/app_providers.dart';
import '../providers/approval_providers.dart';
import 'admin.dart';
import 'reader.dart';
import 'student_approvals.dart';

enum _Feature {
  search('Advanced Search', Icons.search),
  pdf('PDF Documents', Icons.picture_as_pdf_outlined, LessonKind.pdf),
  diagnosis('Fault Diagnosis Guide', Icons.rule, LessonKind.guide),
  jumper('Jumper Diagram Viewer', Icons.electrical_services, LessonKind.jumper),
  boardview('Interactive Boardview', Icons.memory, LessonKind.boardview),
  bookmarks('Bookmarks', Icons.bookmark_outline),
  progress('Lesson Progress', Icons.task_alt),
  offline('Offline Access', Icons.download_outlined),
  history('Version History', Icons.history),
  analytics('Admin Analytics', Icons.bar_chart),
  approvals('Student Approvals', Icons.how_to_reg_outlined);

  const _Feature(this.label, this.icon, [this.kind]);
  final String label;
  final IconData icon;
  final LessonKind? kind;

  bool get adminOnly => this == analytics || this == approvals;

  bool get usesLibrary => kind != null || this == search || this == history;
}

class Dashboard extends ConsumerStatefulWidget {
  const Dashboard({
    super.key,
    required this.user,
    required this.admin,
    required this.offlineOnly,
    required this.toggleTheme,
    required this.reconnect,
    required this.onSignOut,
  });
  final String user;
  final bool admin;
  final bool offlineOnly;
  final VoidCallback toggleTheme;
  final Future<void> Function() reconnect;
  final Future<void> Function() onSignOut;

  @override
  ConsumerState<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<Dashboard>
    with WidgetsBindingObserver {
  static const _pageSize = 60;
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  String _device = '';
  String _category = '';
  String _ic = '';
  Timer? _debounce;
  Timer? _telemetry;
  Timer? _syncTimer;
  List<Lesson> _lessons = [];
  List<Json> _filterOptions = [];
  int _request = 0;
  int _nextOffset = 0;
  int _progressRefresh = 0;
  _Feature _feature = _Feature.search;
  bool _loading = true;
  bool _more = false;
  bool _local = false;
  bool _syncing = false;
  String? _error;
  String? _syncIssue;
  StudentStore get _student => ref.read(studentProvider(widget.user).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.offlineOnly) _feature = _Feature.offline;
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) => _sync());
    unawaited(_sync());
    unawaited(_load());
    unawaited(_loadFilters());
  }

  @override
  void didUpdateWidget(Dashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offlineOnly != widget.offlineOnly) {
      unawaited(_load());
      unawaited(_sync());
      unawaited(_loadFilters());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_sync());
  }

  Future<void> _sync() async {
    if (!mounted || widget.offlineOnly || _syncing) return;
    _syncing = true;
    try {
      await _student.sync();
      if (mounted && _syncIssue != null) setState(() => _syncIssue = null);
    } catch (_) {
      if (mounted && _syncIssue == null) {
        setState(
          () => _syncIssue = 'Sync paused. Changes are saved on this device.',
        );
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _loadFilters() async {
    if (widget.offlineOnly) return;
    try {
      final options = await ref
          .read(libraryProvider)
          .filterOptions()
          .timeout(const Duration(seconds: 12));
      if (mounted && !widget.offlineOnly) {
        setState(() => _filterOptions = options);
      }
    } catch (_) {
      // Current results and locally saved lessons can also populate the filters.
    }
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted) return;
    final request = ++_request;
    final query = _query.text.trim();
    final device = _device;
    final category = _category;
    final ic = _ic;
    final kind = _feature.kind;
    var offset = more ? _nextOffset : 0;
    if (!more) _telemetry?.cancel();
    setState(() {
      _loading = true;
      _error = null;
      if (!more) {
        _lessons = [];
        _more = false;
      }
    });

    bool matchesFilters(Lesson lesson) =>
        (kind == null || lesson.kind == kind) &&
        (device.isEmpty || lesson.device == device) &&
        (category.isEmpty || lesson.category == category) &&
        (ic.isEmpty || lesson.ic == ic);

    Future<List<Lesson>> local() async {
      try {
        await _student.ready;
      } catch (_) {
        return [];
      }
      if (!mounted || request != _request) return [];
      return ref
          .read(studentProvider(widget.user))
          .downloads
          .where(
            (lesson) =>
                matchesFilters(lesson) && lesson.matches(query, '', '', ''),
          )
          .toList();
    }

    try {
      final library = ref.read(libraryProvider);
      var localOnly = widget.offlineOnly;
      var hasMore = false;
      var found = <Lesson>[];
      if (!localOnly) {
        try {
          do {
            final page = await library
                .search(
                  query: query,
                  device: device,
                  category: category,
                  ic: ic,
                  offset: offset,
                  limit: _pageSize,
                )
                .timeout(const Duration(seconds: 8));
            if (!mounted || request != _request) return;
            offset += page.length;
            hasMore = page.length == _pageSize;
            found = page.where(matchesFilters).toList();
          } while (hasMore && found.isEmpty);
        } catch (error) {
          if (!mounted || request != _request) return;
          found = await local();
          if (found.isEmpty) rethrow;
          localOnly = true;
          hasMore = false;
        }
      } else {
        found = await local();
      }
      if (!mounted || request != _request) return;
      final previousIds = more
          ? _lessons.map((lesson) => lesson.id).toSet()
          : <String>{};
      setState(() {
        _local = localOnly;
        _more = hasMore;
        _nextOffset = offset;
        _lessons = more && !localOnly
            ? [
                ..._lessons,
                ...found.where((lesson) => !previousIds.contains(lesson.id)),
              ]
            : found;
        _loading = false;
      });
      if (!more && !localOnly && !widget.admin && query.runes.length >= 2) {
        _telemetry = Timer(
          const Duration(seconds: 1),
          () => library.log(query: query),
        );
      }
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _searchChanged() {
    _request++;
    _telemetry?.cancel();
    _debounce?.cancel();
    setState(() {
      if (!_feature.usesLibrary) _feature = _Feature.search;
      _more = false;
    });
    _debounce = Timer(const Duration(milliseconds: 280), _load);
  }

  void _select(_Feature feature) {
    if (_feature == feature) return;
    _debounce?.cancel();
    setState(() => _feature = feature);
    if (feature.usesLibrary) unawaited(_load());
  }

  Future<void> _refresh() async {
    if (widget.offlineOnly) await _guard(widget.reconnect);
    if (!mounted) return;
    await Future.wait([_load(), _sync(), _loadFilters()]);
    if (mounted) setState(() => _progressRefresh++);
  }

  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _open(
    Lesson lesson, {
    int page = 0,
    bool local = false,
    bool history = false,
  }) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          lesson: lesson,
          user: widget.user,
          admin: widget.admin,
          initialPage: page,
          localOnly: local || widget.offlineOnly,
          showHistory: history,
          onSync: _sync,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _progressRefresh++);
    if (widget.admin) await Future.wait([_load(), _loadFilters()]);
  }

  Future<void> _openMark(Json mark) => _guard(() async {
    final id = str(mark, 'document_id');
    final student = _student;
    Lesson? lesson;
    var local = widget.offlineOnly;
    if (!local) {
      try {
        lesson = await ref
            .read(libraryProvider)
            .current(id)
            .timeout(const Duration(seconds: 8));
        if (lesson == null) {
          throw const FormatException('This lesson is no longer published.');
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        local = true;
      }
    }
    lesson ??= student.localLesson(id);
    if (!mounted) return;
    if (lesson == null) {
      throw StateError('Connect to open this bookmarked lesson.');
    }
    await _open(lesson, page: mark['page'] as int, local: local);
  });

  Future<void> _edit([Lesson? lesson]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AdminEditor(current: lesson)),
    );
    if (mounted && saved == true) await Future.wait([_load(), _loadFilters()]);
  }

  void _focusSearch() {
    _select(_Feature.search);
    _searchFocus.requestFocus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    _debounce?.cancel();
    _telemetry?.cancel();
    _searchFocus.dispose();
    _query.dispose();
    super.dispose();
  }

  Widget _filter(
    String label,
    String emptyLabel,
    String field,
    String value,
    StudentState student,
    ValueChanged<String> change,
  ) {
    final options = {
      if (value.isNotEmpty) value,
      for (final row in _filterOptions) str(row, field),
      for (final lesson in _lessons) str(lesson.data, field),
      for (final lesson in student.downloads) str(lesson.data, field),
    }..remove('');
    final sorted = options.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Expanded(
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, isDense: true),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            isDense: true,
            menuMaxHeight: 340,
            value: value,
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(emptyLabel, overflow: TextOverflow.ellipsis),
              ),
              for (final item in sorted)
                DropdownMenuItem(
                  value: item,
                  child: Text(item, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (choice) {
              if (choice == null) return;
              change(choice);
              _searchChanged();
            },
          ),
        ),
      ),
    );
  }

  Widget _searchBar(StudentState student) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 13, 20, 10),
    child: Column(
      children: [
        TextField(
          controller: _query,
          focusNode: _searchFocus,
          onChanged: (_) => _searchChanged(),
          decoration: const InputDecoration(
            labelText: 'Advanced Search',
            hintText: 'Search lessons in English or বাংলা',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _filter(
              'Device',
              'All devices',
              'device_model',
              _device,
              student,
              (value) => _device = value,
            ),
            const SizedBox(width: 8),
            _filter(
              'Category',
              'All categories',
              'category',
              _category,
              student,
              (value) => _category = value,
            ),
            const SizedBox(width: 8),
            _filter(
              'IC Name',
              'All IC names',
              'ic_name',
              _ic,
              student,
              (value) => _ic = value,
            ),
          ],
        ),
      ],
    ),
  );

  Widget _library(StudentState student) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_local)
        const ListTile(
          dense: true,
          leading: Icon(Icons.offline_bolt),
          title: Text('Showing saved offline lessons'),
        ),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null)
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Could not load the library.\n$_error'),
            ),
          ),
        )
      else if (_lessons.isEmpty && !_loading)
        const Expanded(
          child: Center(child: Text('No lessons match your search.')),
        )
      else
        Expanded(
          child: _lessonList(
            _lessons,
            student,
            local: _local,
            more: _more,
            history: _feature == _Feature.history,
          ),
        ),
    ],
  );

  IconData _lessonIcon(LessonKind kind) => switch (kind) {
    LessonKind.pdf => Icons.picture_as_pdf_outlined,
    LessonKind.jumper => Icons.electrical_services,
    LessonKind.boardview => Icons.memory,
    LessonKind.guide => Icons.rule,
  };

  Widget _lessonList(
    List<Lesson> lessons,
    StudentState student, {
    bool local = false,
    bool more = false,
    bool history = false,
  }) => ListView.separated(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
    itemCount: lessons.length + (more ? 1 : 0),
    separatorBuilder: (_, _) => const SizedBox(height: 8),
    itemBuilder: (context, index) {
      if (index == lessons.length) {
        return OutlinedButton(
          onPressed: _loading ? null : () => _load(more: true),
          child: const Text('Load more lessons'),
        );
      }
      final lesson = lessons[index];
      final stage = student.progress(lesson.id);
      final downloaded = student.downloads.any(
        (item) => item.versionId == lesson.versionId,
      );
      return Card(
        child: ListTile(
          onTap: () => _open(lesson, local: local, history: history),
          leading: Icon(history ? Icons.history : _lessonIcon(lesson.kind)),
          title: Text(lesson.title),
          subtitle: Text(
            [
              lesson.device,
              lesson.category,
              lesson.kind.label,
              lesson.version,
              if (widget.admin) lesson.published ? 'Published' : 'Draft',
              if (stage != null)
                switch (stage) {
                  ProgressStage.opened => 'Opened',
                  ProgressStage.read => 'Read',
                  ProgressStage.completed => 'Completed',
                },
              if (downloaded) 'Saved offline',
            ].join(' · '),
          ),
          trailing: history
              ? const Icon(Icons.chevron_right)
              : widget.admin && !local
              ? IconButton(
                  tooltip: 'Edit lesson',
                  onPressed: () => _edit(lesson),
                  icon: const Icon(Icons.edit_outlined),
                )
              : const Icon(Icons.chevron_right),
        ),
      );
    },
  );

  Widget _saved(StudentState student) {
    if (student.bookmarks.isEmpty) {
      return const Center(
        child: Text('Use Bookmark in a lesson to save it here.'),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final mark in student.bookmarks)
          ListTile(
            leading: const Icon(Icons.bookmark),
            title: Text(
              mark['title'] as String? ??
                  student.downloads
                      .where((lesson) => lesson.id == mark['document_id'])
                      .firstOrNull
                      ?.title ??
                  'Bookmarked lesson',
            ),
            subtitle: Text(
              mark['page'] == 0 ? 'Whole lesson' : "Page ${mark['page']}",
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openMark(mark),
          ),
      ],
    );
  }

  Widget _offline(StudentState student) {
    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: const Icon(Icons.download_done),
          title: Text(kIsWeb ? 'Browser cache' : 'Device downloads'),
          subtitle: Text(
            '${student.downloads.length} saved offline · '
            '${widget.offlineOnly || _local || _syncIssue != null ? 'Using local storage' : 'Ready to save lessons'}',
          ),
        ),
        Expanded(
          child: student.downloads.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      'No offline downloads yet. Open a published lesson and select Save for Offline.',
                    ),
                  ),
                )
              : _lessonList(student.downloads, student, local: true),
        ),
      ],
    );
  }

  Widget _featureLabel(_Feature feature, int? pending) {
    if (feature != _Feature.approvals) return Text(feature.label);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(feature.label, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 8),
        Badge(
          label: Text(
            pending?.toString() ?? '…',
            semanticsLabel: pending == null
                ? 'Loading pending count'
                : '$pending pending students',
          ),
        ),
      ],
    );
  }

  Widget _sidebar(int? pending) => SafeArea(
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Text(
            'Features',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        for (final feature in _Feature.values)
          if (!feature.adminOnly || widget.admin)
            ListTile(
              dense: true,
              selected: _feature == feature,
              selectedTileColor: Theme.of(context)
                  .colorScheme
                  .secondaryContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              leading: Icon(feature.icon, size: 21),
              title: _featureLabel(feature, pending),
              onTap: () => _select(feature),
            ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final student = ref.watch(studentProvider(widget.user));
    final pending = widget.admin
        ? ref
              .watch(studentApprovalsProvider)
              .valueOrNull
              ?.where((profile) => profile.status == ApprovalStatus.pending)
              .length
        : null;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final body = switch (_feature) {
      _Feature.bookmarks => _saved(student),
      _Feature.progress => ProgressOverview(
        key: ValueKey(_progressRefresh),
        student: student,
        offline: widget.offlineOnly || _local,
      ),
      _Feature.offline => _offline(student),
      _Feature.analytics => AdminAnalytics(key: ValueKey(_progressRefresh)),
      _Feature.approvals => const StudentApprovals(),
      _ => _library(student),
    };
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: const Text(
              'PMTI Solutions',
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (widget.admin && wide)
                TextButton.icon(
                  onPressed: _edit,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Upload lesson'),
                ),
              IconButton(
                tooltip: widget.offlineOnly ? 'Reconnect' : 'Refresh',
                icon: const Icon(Icons.refresh),
                onPressed: () => _guard(_refresh),
              ),
              IconButton(
                tooltip: 'Switch theme',
                onPressed: widget.toggleTheme,
                icon: const Icon(Icons.contrast),
              ),
              IconButton(
                tooltip: 'Sign out',
                onPressed: () => _guard(widget.onSignOut),
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          body: Row(
            children: [
              if (wide) SizedBox(width: 242, child: _sidebar(pending)),
              if (wide) const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _searchBar(student),
                    if (!wide)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Wrap(
                          spacing: 5,
                          children: [
                            for (final feature in _Feature.values)
                              if (!feature.adminOnly || widget.admin)
                                ChoiceChip(
                                  label: _featureLabel(feature, pending),
                                  selected: _feature == feature,
                                  onSelected: (_) => _select(feature),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _feature.label,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          if (widget.admin && !wide)
                            TextButton.icon(
                              onPressed: _edit,
                              icon: const Icon(Icons.upload_file),
                              label: const Text('Upload'),
                            ),
                        ],
                      ),
                    ),
                    if (_syncIssue != null && !widget.offlineOnly)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.sync_problem),
                        title: Text(_syncIssue!),
                      ),
                    Expanded(child: body),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProgressOverview extends ConsumerStatefulWidget {
  const ProgressOverview({
    super.key,
    required this.student,
    required this.offline,
  });
  final StudentState student;
  final bool offline;

  @override
  ConsumerState<ProgressOverview> createState() => _ProgressOverviewState();
}

class _ProgressOverviewState extends ConsumerState<ProgressOverview> {
  late final Future<Json> _remote = _fetch();

  Future<Json> _fetch() => ref
      .read(libraryProvider)
      .progressSummary()
      .timeout(const Duration(seconds: 8));

  Widget _progressTile(String title, int total, int completed) => ListTile(
    title: Text(title),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LinearProgressIndicator(
        value: total == 0 ? 0 : completed / total,
        semanticsLabel: '$title, $completed of $total completed',
      ),
    ),
    trailing: Text('$completed / $total completed'),
  );

  @override
  Widget build(BuildContext context) {
    final local = <String, List<int>>{};
    for (final lesson in widget.student.downloads) {
      final count = local.putIfAbsent(lesson.category, () => [0, 0]);
      count[0]++;
      if (widget.student.progress(lesson.id) == ProgressStage.completed) {
        count[1]++;
      }
    }
    return FutureBuilder<Json>(
      future: widget.offline ? null : _remote,
      builder: (context, snapshot) {
        final cached = widget.offline || snapshot.hasError;
        final counts = cached || snapshot.data == null
            ? local
            : snapshot.data!.map(
                (key, value) => MapEntry(key, List<int>.from(value as List)),
              );
        var total = 0;
        var completed = 0;
        for (final count in counts.values) {
          total += count[0];
          completed += count[1];
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            if (!cached && snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
            Card(child: _progressTile('Overall progress', total, completed)),
            if (cached)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Showing progress for saved offline lessons.'),
              ),
            for (final entry in counts.entries)
              _progressTile(entry.key, entry.value[0], entry.value[1]),
          ],
        );
      },
    );
  }
}
