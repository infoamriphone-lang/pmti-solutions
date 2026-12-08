import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/lesson.dart';
import '../models/user_profile.dart';
import '../providers/app_providers.dart';
import '../providers/approval_providers.dart';
import '../widgets/pmti_brand.dart';
import 'admin.dart';
import 'reader.dart';
import 'student_approvals.dart';

enum _Feature {
  models('Device Models', Icons.devices),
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

  bool get usesLibrary =>
      kind != null || this == models || this == search || this == history;
}

const _modelFilters = <LessonKind?, String>{
  null: 'All',
  LessonKind.pdf: 'PDF Schematic',
  LessonKind.jumper: 'Jumper Diagram',
  LessonKind.boardview: 'Boardview',
  LessonKind.guide: 'Fault Guide',
};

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
  final _modelQuery = TextEditingController();
  final _quickModelSearch = TextEditingController();
  final _searchFocus = FocusNode();
  String _device = '';
  String _category = '';
  String _ic = '';
  Timer? _debounce;
  Timer? _telemetry;
  Timer? _syncTimer;
  Timer? _modelTimer;
  List<Lesson> _lessons = [];
  List<Json> _filterOptions = [];
  int _request = 0;
  int _nextOffset = 0;
  int _progressRefresh = 0;
  _Feature _feature = _Feature.search;
  Map<String, int> _modelCounts = {};
  String? _selectedModel;
  LessonKind? _modelKind;
  bool _loadingModels = false;
  bool _modelsFailed = false;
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
    if (!widget.admin) {
      _feature = _Feature.models;
      _modelTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_loadModels()),
      );
    }
    if (widget.offlineOnly) _feature = _Feature.offline;
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) => _sync());
    unawaited(_sync());
    if (widget.admin) {
      unawaited(_load());
      unawaited(_loadFilters());
    } else {
      unawaited(_loadModels());
    }
  }

  @override
  void didUpdateWidget(Dashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offlineOnly != widget.offlineOnly) {
      unawaited(_load());
      unawaited(_sync());
      unawaited(widget.admin ? _loadFilters() : _loadModels());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_sync());
      if (!widget.admin) unawaited(_loadModels());
    }
  }

  Future<void> _loadModels({bool refresh = false}) async {
    if (_loadingModels) return;
    if (_modelCounts.isEmpty) {
      setState(() => _loadingModels = true);
    } else {
      _loadingModels = true;
    }
    try {
      final counts = widget.offlineOnly
          ? <String, int>{}
          : await ref
                .read(libraryProvider)
                .publishedModelCounts()
                .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      await _applyModelCounts(counts, refresh: refresh);
    } catch (_) {
      if (!mounted) return;
      setState(() => _modelsFailed = true);
      if (_modelCounts.isEmpty) {
        try {
          await _student.ready;
        } catch (_) {
          return;
        }
        if (!mounted) return;
        final counts = <String, int>{};
        for (final lesson in ref.read(studentProvider(widget.user)).downloads) {
          if (lesson.published) {
            counts.update(
              lesson.device,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
        }
        await _applyModelCounts(counts, refresh: refresh, failed: true);
      }
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  Future<void> _applyModelCounts(
    Map<String, int> counts, {
    required bool refresh,
    bool failed = false,
  }) async {
    final names = counts.keys.toList()
      ..sort((a, b) {
        final byName = a.toLowerCase().compareTo(b.toLowerCase());
        return byName == 0 ? a.compareTo(b) : byName;
      });
    final previous = _selectedModel;
    final next = counts.containsKey(previous) ? previous : names.firstOrNull;
    final reload =
        refresh ||
        previous != next ||
        counts[next] != _modelCounts[next] ||
        _modelsFailed != failed;
    setState(() {
      _modelCounts = {for (final name in names) name: counts[name]!};
      _selectedModel = next;
      _modelsFailed = failed;
      if (previous != next) {
        _modelQuery.clear();
        _modelKind = null;
      }
    });
    if (reload && _feature == _Feature.models) await _load();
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
    final modelView = _feature == _Feature.models;
    final query = (modelView ? _modelQuery : _query).text.trim();
    final device = modelView ? _selectedModel : _device;
    final category = modelView ? '' : _category;
    final ic = modelView ? '' : _ic;
    final kind = modelView ? _modelKind : _feature.kind;
    if (device == null) {
      setState(() {
        _lessons = [];
        _more = false;
        _loading = false;
        _error = null;
      });
      return;
    }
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
        (modelView
            ? lesson.published && lesson.device == device
            : device.isEmpty || lesson.device == device) &&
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
            final page =
                await (modelView
                        ? library.modelLessons(
                            device: device,
                            kind: kind,
                            offset: offset,
                            limit: _pageSize,
                          )
                        : library.search(
                            query: query,
                            device: device,
                            category: category,
                            ic: ic,
                            offset: offset,
                            limit: _pageSize,
                          ))
                    .timeout(const Duration(seconds: 8));
            if (!mounted || request != _request) return;
            offset += page.length;
            hasMore = page.length == _pageSize;
            found = page
                .where(
                  (lesson) =>
                      matchesFilters(lesson) &&
                      (!modelView || lesson.matches(query, '', '', '')),
                )
                .toList();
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
    if (!widget.admin && feature == _Feature.search) unawaited(_loadFilters());
    if (feature.usesLibrary) unawaited(_load());
  }

  void _selectModel(String model) {
    if (_selectedModel == model && _feature == _Feature.models) return;
    _debounce?.cancel();
    setState(() {
      if (_selectedModel != model) {
        _modelQuery.clear();
        _modelKind = null;
      }
      _selectedModel = model;
      _feature = _Feature.models;
    });
    unawaited(_load());
  }

  Future<void> _refresh() async {
    if (widget.offlineOnly) await _guard(widget.reconnect);
    if (!mounted) return;
    await Future.wait([
      _sync(),
      if (!widget.admin) _loadModels(refresh: true),
      if (_feature != _Feature.models) _load(),
      if (widget.admin || _feature == _Feature.search) _loadFilters(),
    ]);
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

  void _showAbout() => showAboutDialog(
    context: context,
    applicationName: 'PMTI Solutions',
    applicationIcon: const SizedBox(
      width: 64,
      child: PmtiLogo(height: 64, compact: true),
    ),
    children: const [Text('Professional Mobile Training Institute')],
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    _modelTimer?.cancel();
    _debounce?.cancel();
    _telemetry?.cancel();
    _searchFocus.dispose();
    _query.dispose();
    _modelQuery.dispose();
    _quickModelSearch.dispose();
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
        Expanded(
          child: Center(
            child: Text(
              _feature == _Feature.models
                  ? 'No matching items for this model.'
                  : 'No lessons match your search.',
            ),
          ),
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

  Widget _adminSidebar(int? pending) => SafeArea(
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
          if (feature != _Feature.models)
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

  Widget _modelSidebar({required bool inDrawer}) {
    final term = _quickModelSearch.text.trim().toLowerCase();
    final models = _modelCounts.entries
        .where((entry) => entry.key.toLowerCase().contains(term))
        .toList();
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (inDrawer)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: PmtiTitle(),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Text(
              'Device Models',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: _quickModelSearch,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Find a model',
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: term.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear model search',
                        onPressed: () => setState(_quickModelSearch.clear),
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
          ),
          if (_modelsFailed)
            TextButton.icon(
              onPressed: _loadingModels
                  ? null
                  : () => _loadModels(refresh: true),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry model list'),
            ),
          if (_loadingModels && _modelCounts.isEmpty)
            const LinearProgressIndicator(),
          if (models.isEmpty && !_loadingModels && !_modelsFailed)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                term.isEmpty ? 'No published models yet.' : 'No models match.',
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: models.length,
              itemBuilder: (context, index) {
                final model = models[index];
                return ListTile(
                  dense: true,
                  selected:
                      _feature == _Feature.models &&
                      _selectedModel == model.key,
                  selectedTileColor: Theme.of(context)
                      .colorScheme
                      .secondaryContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  leading: const Icon(Icons.devices_other, size: 20),
                  title: Text(model.key),
                  trailing: Badge(
                    label: Text(
                      model.value.toString(),
                      semanticsLabel: '${model.value} published items',
                    ),
                  ),
                  onTap: () {
                    if (inDrawer) Navigator.of(context).pop();
                    _selectModel(model.key);
                  },
                );
              },
            ),
          ),
          if (inDrawer)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('About PMTI Solutions'),
              onTap: _showAbout,
            ),
        ],
      ),
    );
  }

  Widget _modelBrowser(StudentState student, {required bool wide}) {
    final model = _selectedModel;
    if (model == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _loadingModels
                ? 'Loading device models…'
                : _modelsFailed
                ? 'Could not load device models. Refresh to try again.'
                : 'Published repair content will appear here when available.',
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      model,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  if (!wide)
                    Builder(
                      builder: (context) => TextButton.icon(
                        onPressed: () => Scaffold.of(context).openDrawer(),
                        icon: const Icon(Icons.devices),
                        label: const Text('Models'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _modelQuery,
                onChanged: (_) => _searchChanged(),
                decoration: InputDecoration(
                  labelText: 'Search in $model',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  for (final entry in _modelFilters.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _modelKind == entry.key,
                      onSelected: (_) {
                        if (_modelKind == entry.key) return;
                        _debounce?.cancel();
                        setState(() => _modelKind = entry.key);
                        unawaited(_load());
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        Expanded(child: _library(student)),
      ],
    );
  }

  PreferredSizeWidget _studentHeader({required bool wide}) {
    return PreferredSize(
      preferredSize: const Size.fromHeight(51),
      child: SizedBox(
        height: 51,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          children: [
            for (final (feature, label) in [
              (_Feature.search, 'Global Search'),
              (_Feature.bookmarks, 'Bookmarks'),
              (_Feature.progress, 'Lesson Progress'),
              (_Feature.offline, 'Offline Saved'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: wide
                    ? FilterChip(
                        avatar: Icon(feature.icon, size: 18),
                        label: Text(label),
                        showCheckmark: false,
                        selected: _feature == feature,
                        onSelected: (_) => _select(feature),
                      )
                    : IconButton(
                        tooltip: label,
                        icon: Icon(feature.icon),
                        isSelected: _feature == feature,
                        onPressed: () => _select(feature),
                      ),
              ),
          ],
        ),
      ),
    );
  }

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
      _Feature.models => _modelBrowser(student, wide: wide),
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
          drawer: !wide && !widget.admin
              ? Drawer(child: _modelSidebar(inDrawer: true))
              : null,
          appBar: AppBar(
            leading: !wide && !widget.admin
                ? Builder(
                    builder: (context) => IconButton(
                      tooltip: 'Device Models',
                      icon: const Icon(Icons.devices),
                      onPressed: () => Scaffold.of(context).openDrawer(),
                    ),
                  )
                : null,
            bottom: widget.admin ? null : _studentHeader(wide: wide),
            title: const PmtiTitle(),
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
              if (widget.admin || wide)
                IconButton(
                  tooltip: 'About PMTI Solutions',
                  onPressed: _showAbout,
                  icon: const Icon(Icons.info_outline),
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
              if (wide)
                SizedBox(
                  width: 250,
                  child: widget.admin
                      ? _adminSidebar(pending)
                      : _modelSidebar(inDrawer: false),
                ),
              if (wide) const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.admin || _feature == _Feature.search)
                      _searchBar(student),
                    if (!wide && widget.admin)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Wrap(
                          spacing: 5,
                          children: [
                            for (final feature in _Feature.values)
                              if (feature != _Feature.models)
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
                    if (_feature != _Feature.models)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(switch ((widget.admin, _feature)) {
                                (false, _Feature.search) => 'Global Search',
                                (false, _Feature.offline) => 'Offline Saved',
                                _ => _feature.label,
                              }, style: Theme.of(context).textTheme.titleLarge),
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
