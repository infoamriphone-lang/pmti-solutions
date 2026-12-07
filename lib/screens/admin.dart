import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/lesson.dart';
import '../providers/app_providers.dart';
import '../services/library_service.dart';

class AdminEditor extends ConsumerStatefulWidget {
  const AdminEditor({super.key, this.current, this.fromVersion});
  final Lesson? current;
  final Lesson? fromVersion;
  @override
  ConsumerState<AdminEditor> createState() => _AdminEditorState();
}

class _AdminEditorState extends ConsumerState<AdminEditor> {
  static const _fields = <(String, String, int, int)>[
    ('title', 'Lesson title', 1, 200),
    ('device_model', 'Device model', 1, 120),
    ('category', 'Category', 1, 120),
    ('ic_name', 'IC name', 1, 120),
    ('keywords', 'English and Bangla keywords', 1, 2000),
    ('body_en', 'English explanation', 5, 50000),
    ('body_bn', 'বাংলা ব্যাখ্যা', 5, 50000),
    ('change_notes', 'Change notes', 2, 3000),
  ];
  static const _stepFields = [
    ('symptom', 'Symptom'),
    ('cause', 'Cause'),
    ('testing', 'Testing points'),
    ('solution', 'Solution'),
  ];
  final _form = GlobalKey<FormState>();
  final _allControllers = <TextEditingController>[];
  final _steps = <Map<String, TextEditingController>>[];
  late final _fieldsByKey = <String, TextEditingController>{
    for (final (key, _, _, _) in _fields)
      key: _control(
        key == 'change_notes'
            ? (widget.fromVersion == null
                  ? ''
                  : 'Restored from ${widget.fromVersion!.version}.')
            : str(_source?.data ?? {}, key),
      ),
  };
  Lesson? get _source => widget.fromVersion ?? widget.current;
  late LessonKind _kind = _source?.kind ?? LessonKind.guide;
  late final _ratio = _control(str(_source?.content ?? {}, 'aspect_ratio'));
  late final _points = _control(
    const JsonEncoder.withIndent('  ').convert(_source?.content['notes'] ?? []),
  );
  bool _loading = false;
  bool _busy = false;
  String? _fileName;
  String? _error;
  LessonAsset? _asset;
  List<String> _deviceModels = [];

  TextEditingController _control([String value = '']) {
    final controller = TextEditingController(text: value);
    _allControllers.add(controller);
    return controller;
  }

  Map<String, TextEditingController> _step([Json value = const {}]) => {
    for (final (key, _) in _stepFields)
      for (final language in ['en', 'bn'])
        '${key}_$language': _control(str(value, '${key}_$language')),
  };

  @override
  void initState() {
    super.initState();
    final source = _source;
    final steps = rows(source?.content['steps']);
    _steps.addAll(steps.isEmpty ? [_step()] : steps.map(_step));
    _loadDeviceModels();
    if (source?.kind == LessonKind.boardview) {
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadHotspots());
    }
  }

  Future<void> _loadDeviceModels() async {
    try {
      final options = await ref
          .read(libraryProvider)
          .filterOptions()
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      final models = {
        for (final row in options) str(row, 'device_model'),
        if (_source != null) _source!.device,
      }..remove('');
      setState(
        () =>
            _deviceModels = models.toList()
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())),
      );
    } catch (_) {
      // The device model field also accepts typed names when suggestions are unavailable.
    }
  }

  Future<void> _loadHotspots() async {
    try {
      final data = await ref.read(libraryProvider).hotspots(_source!.versionId);
      if (!mounted) return;
      _points.text = const JsonEncoder.withIndent('  ').convert([
        for (final point in data)
          {
            for (final key in ['x', 'y', 'label', 'details', 'diode', 'net'])
              key: point[key],
          },
      ]);
      setState(() => _loading = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load hotspots. $error';
          _hotspotsFailed = true;
        });
      }
    }
  }

  bool _hotspotsFailed = false;

  @override
  void dispose() {
    for (final controller in _allControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _run(() async {
    final extensions = _kind == LessonKind.pdf
        ? ['pdf']
        : ['png', 'jpg', 'jpeg', 'svg'];
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: _kind == LessonKind.pdf ? 'PDF document' : 'Diagram image',
          extensions: extensions,
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > LibraryService.maxAssetBytes) {
      throw const FormatException('Attachments must be 25 MB or smaller.');
    }
    final bytes = await file.readAsBytes();
    final mime = _checkAttachment(file.name, bytes);
    if (mounted) {
      setState(() {
        _asset = LessonAsset(bytes, mime);
        _fileName = file.name;
      });
    }
  });

  Future<void> _importPoints() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Hotspot data', extensions: ['json']),
      ],
    );
    if (file == null) return;
    if (await file.length() > 1024 * 1024) {
      throw const FormatException('Choose a hotspot JSON file under 1 MB.');
    }
    final raw = jsonDecode(await file.readAsString());
    final data = raw is Map ? raw['points'] : raw;
    final points = _parsePoints(
      const JsonEncoder.withIndent('  ').convert(data),
    );
    if (!mounted) return;
    _points.text = const JsonEncoder.withIndent('  ').convert(points);
    if (raw is Map && raw['aspect_ratio'] is num) {
      _ratio.text = raw['aspect_ratio'].toString();
    }
  });

  String _checkAttachment(String filename, Uint8List bytes) {
    bool begins(List<int> signature) =>
        bytes.length >= signature.length &&
        List.generate(
          signature.length,
          (index) => bytes[index] == signature[index],
        ).every((match) => match);
    final extension = filename.split('.').last.toLowerCase();
    final mime = switch (extension) {
      'pdf' when begins(ascii.encode('%PDF-')) => 'application/pdf',
      'png' when begins([137, 80, 78, 71, 13, 10, 26, 10]) => 'image/png',
      'jpg' || 'jpeg' when begins([255, 216, 255]) => 'image/jpeg',
      'svg'
          when RegExp(r'<svg(?:\s|>)', caseSensitive: false).hasMatch(
            utf8.decode(bytes.take(4096).toList(), allowMalformed: true),
          ) =>
        'image/svg+xml',
      _ => null,
    };
    if (mime == null ||
        (mime == 'application/pdf') != (_kind == LessonKind.pdf)) {
      throw const FormatException(
        'Choose a valid attachment for this lesson type.',
      );
    }
    return mime;
  }

  List<Json> _parsePoints([String? input]) {
    final raw = (input ?? _points.text).trim();
    final decoded = jsonDecode(raw.isEmpty ? '[]' : raw);
    if (decoded is! List || decoded.length > 1000) {
      throw const FormatException(
        'Pin notes must be a JSON array of up to 1,000 entries.',
      );
    }
    final result = <Json>[];
    for (final entry in decoded) {
      if (entry is! Map ||
          entry['x'] is! num ||
          entry['y'] is! num ||
          entry['label'] is! String) {
        throw const FormatException(
          'Each point needs numeric x and y values and a text label.',
        );
      }
      final x = entry['x'] as num;
      final y = entry['y'] as num;
      final label = (entry['label'] as String).trim();
      if (x < 0 || x > 1 || y < 0 || y > 1 || label.isEmpty) {
        throw const FormatException(
          'Coordinates must be between 0 and 1 and labels must have text.',
        );
      }
      result.add({
        'x': x,
        'y': y,
        'label': label,
        for (final key in ['details', 'layer', 'diode', 'net'])
          if (entry[key] != null) key: entry[key].toString(),
      });
    }
    return result;
  }

  Future<void> _save(bool publish) async {
    if (!_form.currentState!.validate()) return;
    await _run(() async {
      final source = _source;
      final asset = _asset;
      final kind = _kind;
      final content = <String, dynamic>{};
      final fields = {
        for (final entry in _fieldsByKey.entries)
          entry.key: entry.value.text.trim(),
      };
      final canReuse =
          source != null && source.kind == kind && source.path.isNotEmpty;
      if (kind != LessonKind.guide && asset == null && !canReuse) {
        throw const FormatException('Attach the lesson file before saving.');
      }
      List<Json> points = [];
      if (kind == LessonKind.guide) {
        content['steps'] = [
          for (final step in _steps)
            {
              for (final entry in step.entries)
                entry.key: entry.value.text.trim(),
            },
        ];
      }
      if (kind == LessonKind.boardview || kind == LessonKind.jumper) {
        points = _parsePoints();
        final ratio = double.tryParse(_ratio.text.trim());
        if (kind == LessonKind.boardview ||
            points.isNotEmpty ||
            _ratio.text.trim().isNotEmpty) {
          if (ratio == null || !ratio.isFinite || ratio < 0.01 || ratio > 100) {
            throw const FormatException(
              'Enter the image width divided by its height.',
            );
          }
          content['aspect_ratio'] = ratio;
        }
        if (kind == LessonKind.jumper) content['notes'] = points;
      }
      await ref
          .read(libraryProvider)
          .save(
            current: widget.current,
            asset: asset,
            publish: publish,
            data: {
              ...fields,
              'kind': kind.name,
              'content': content,
              if (kind == LessonKind.boardview) 'hotspots': points,
              if (canReuse && asset == null) 'reuse_version': source.versionId,
            },
          );
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  Future<void> _togglePublished(bool publish) => _run(() async {
    final current = widget.current!;
    await ref.read(libraryProvider).setPublished(current, publish);
    if (mounted) Navigator.of(context).pop(true);
  });

  Widget _field(
    TextEditingController controller,
    String label, {
    int lines = 1,
    int? limit,
    bool required = true,
    String? helperText,
    Widget? suffixIcon,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      readOnly: _busy,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 5,
      maxLength: limit,
      decoration: InputDecoration(
        labelText: label,
        alignLabelWithHint: true,
        counterText: '',
        helperText: helperText,
        suffixIcon: suffixIcon,
      ),
      validator: (value) =>
          required && (value ?? '').trim().isEmpty ? 'Enter $label.' : null,
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.fromVersion != null
            ? 'Restore lesson version'
            : widget.current == null
            ? 'New lesson'
            : 'Edit lesson',
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              DropdownButtonFormField<LessonKind>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'Lesson type'),
                items: [
                  for (final kind in LessonKind.values)
                    DropdownMenuItem(value: kind, child: Text(kind.label)),
                ],
                onChanged: _busy || _loading
                    ? null
                    : (value) {
                        if (value == null || value == _kind) return;
                        setState(() {
                          _kind = value;
                          _asset = null;
                          _fileName = null;
                        });
                      },
              ),
              const SizedBox(height: 14),
              for (final (key, label, lines, length) in _fields)
                _field(
                  _fieldsByKey[key]!,
                  label,
                  lines: lines,
                  limit: length,
                  required: key != 'ic_name' && key != 'keywords',
                  helperText: key == 'device_model'
                      ? 'Type a new name or choose an existing model.'
                      : null,
                  suffixIcon: key != 'device_model'
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: 'Choose existing device model',
                          icon: const Icon(Icons.arrow_drop_down),
                          enabled: !_busy,
                          onSelected: (model) =>
                              _fieldsByKey[key]!.text = model,
                          itemBuilder: (context) => [
                            if (_deviceModels.isEmpty)
                              const PopupMenuItem(
                                enabled: false,
                                child: Text('No existing models available'),
                              ),
                            for (final model in _deviceModels)
                              PopupMenuItem(value: model, child: Text(model)),
                          ],
                        ),
                ),
              if (_kind != LessonKind.guide)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.attach_file),
                  title: Text(
                    _fileName ??
                        (_source?.kind == _kind && _source!.path.isNotEmpty
                            ? 'Using the existing attachment'
                            : 'No attachment selected'),
                  ),
                  trailing: OutlinedButton(
                    onPressed: _busy ? null : _pick,
                    child: const Text('Choose file'),
                  ),
                ),
              if (_kind == LessonKind.boardview ||
                  _kind == LessonKind.jumper) ...[
                const SizedBox(height: 10),
                _field(
                  _ratio,
                  'Image width ÷ height',
                  required: _kind == LessonKind.boardview,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _busy || _loading ? null : _importPoints,
                    icon: const Icon(Icons.file_open),
                    label: const Text('Import pin data (.json)'),
                  ),
                ),
                _field(
                  _points,
                  _kind == LessonKind.boardview
                      ? 'Boardview hotspots (JSON)'
                      : 'Jumper pin notes (JSON)',
                  lines: 5,
                  required: false,
                ),
                const Text(
                  'Example  [{"x":0.5,"y":0.25,"label":"U1000","details":"Charging IC","diode":"0.45 V","net":"VBUS"}]',
                ),
              ],
              if (_kind == LessonKind.guide) ...[
                Text(
                  'Diagnosis steps',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                for (var index = 0; index < _steps.length; index++)
                  Card(
                    child: ExpansionTile(
                      key: ObjectKey(_steps[index]),
                      initiallyExpanded: index == 0,
                      maintainState: true,
                      title: Text('Step ${index + 1}'),
                      trailing: IconButton(
                        tooltip: 'Remove step',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: _busy || _steps.length == 1
                            ? null
                            : () => setState(() => _steps.removeAt(index)),
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              for (final (key, label) in _stepFields) ...[
                                _field(
                                  _steps[index]['${key}_en']!,
                                  '$label (EN)',
                                  lines: 2,
                                ),
                                _field(
                                  _steps[index]['${key}_bn']!,
                                  '$label (বাংলা)',
                                  lines: 2,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _steps.add(_step())),
                  icon: const Icon(Icons.add),
                  label: const Text('Add diagnosis step'),
                ),
              ],
              if (_busy || _loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SelectableText(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_hotspotsFailed)
                TextButton(
                  onPressed: _loading
                      ? null
                      : () async {
                          setState(() {
                            _loading = true;
                            _hotspotsFailed = false;
                            _error = null;
                          });
                          await _loadHotspots();
                        },
                  child: const Text('Retry loading hotspots'),
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy || _loading || _hotspotsFailed
                        ? null
                        : () => _save(false),
                    child: const Text('Save as draft'),
                  ),
                  FilledButton(
                    onPressed: _busy || _loading || _hotspotsFailed
                        ? null
                        : () => _save(true),
                    child: const Text('Save and publish'),
                  ),
                  if (widget.current != null && widget.fromVersion == null) ...[
                    if (!widget.current!.published)
                      TextButton(
                        onPressed: _busy || _loading
                            ? null
                            : () => _togglePublished(true),
                        child: const Text('Publish saved draft'),
                      ),
                    if (widget.current!.data['has_live_version'] == true)
                      TextButton(
                        onPressed: _busy || _loading
                            ? null
                            : () => _togglePublished(false),
                        child: const Text('Unpublish live version'),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class AdminAnalytics extends ConsumerStatefulWidget {
  const AdminAnalytics({super.key});
  @override
  ConsumerState<AdminAnalytics> createState() => _AdminAnalyticsState();
}

class _AdminAnalyticsState extends ConsumerState<AdminAnalytics> {
  late Future<Json> _report = ref.read(libraryProvider).analytics();

  Widget _ranked(String title, List<Json> data) {
    final maximum = data.isEmpty ? 1 : data.first['total'] as num;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            if (data.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('No activity recorded.'),
              ),
            for (final row in data)
              ListTile(
                title: Text(str(row, 'label')),
                subtitle: LinearProgressIndicator(
                  value: (row['total'] as num) / maximum,
                ),
                trailing: Text(str(row, 'total')),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(
    future: _report,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.data;
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Student activity',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              IconButton(
                tooltip: 'Refresh analytics',
                icon: const Icon(Icons.refresh),
                onPressed: () => setState(
                  () => _report = ref.read(libraryProvider).analytics(),
                ),
              ),
            ],
          ),
          if (data == null)
            Text('Could not load analytics.\n${snapshot.error}')
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (label, value) in [
                  ('Total students', str(data, 'students')),
                  ('Active students · 30 days', str(data, 'active')),
                  ('Completion of started lessons', '${data['completion']}%'),
                ])
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            value,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          Text(label),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _ranked('Most viewed · 30 days', rows(data['views'])),
            const SizedBox(height: 12),
            _ranked('Search trends · 30 days', rows(data['searches'])),
          ],
        ],
      );
    },
  );
}
