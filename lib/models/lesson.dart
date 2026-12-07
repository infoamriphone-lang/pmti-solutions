import 'dart:convert';

typedef Json = Map<String, dynamic>;

enum LessonKind {
  pdf('PDF'),
  jumper('Jumper diagram'),
  boardview('Boardview'),
  guide('Fault diagnosis');

  const LessonKind(this.label);
  final String label;
}

enum LanguageMode { english, bangla, both }

String str(Json data, String key) => data[key]?.toString() ?? '';
List<Json> rows(Object? value) => (value as List? ?? [])
    .map((item) => Map<String, dynamic>.from(item as Map))
    .toList();

class Lesson {
  Lesson(this.data);
  final Json data;

  String get id => str(data, 'document_id');
  String get versionId => str(data, 'id');
  String get title => str(data, 'title');
  String get device => str(data, 'device_model');
  String get category => str(data, 'category');
  String get ic => str(data, 'ic_name');
  String get path => str(data, 'file_path');
  String get mime => str(data, 'mime_type');
  String get notes => str(data, 'change_notes');
  String get english => str(data, 'body_en');
  String get bangla => str(data, 'body_bn');
  bool get published => data['status'] == 'published';
  LessonKind get kind => LessonKind.values.byName(str(data, 'kind'));
  Json get content => Map<String, dynamic>.from(data['content'] as Map? ?? {});
  String get version {
    final revision = data['revision'] as int;
    return 'v${1 + revision ~/ 10}.${revision % 10}';
  }

  DateTime get date => DateTime.parse(str(data, 'created_at')).toLocal();

  bool matches(String query, String device, String category, String ic) {
    final index = [
      title,
      english,
      bangla,
      str(data, 'keywords'),
      this.ic,
      this.device,
      this.category,
      jsonEncode(content),
    ].join(' ').toLowerCase();
    return query
            .toLowerCase()
            .trim()
            .split(RegExp(r'\s+'))
            .every(index.contains) &&
        this.device.toLowerCase().contains(device.toLowerCase()) &&
        this.category.toLowerCase().contains(category.toLowerCase()) &&
        this.ic.toLowerCase().contains(ic.toLowerCase());
  }
}

enum ProgressStage { opened, read, completed }
