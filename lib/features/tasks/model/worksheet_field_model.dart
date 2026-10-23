/// Represents a single Odoo field from fields_get() response.
class WorksheetFieldMeta {
  final String name;
  final String label;
  final String type;
  final bool required;
  final bool readonly;
  final List<List<dynamic>> selection;

  /// [['value', 'Label'], ...]
  final String? relation;

  /// for many2one / many2many
  final int? size;

  /// for char

  const WorksheetFieldMeta({
    required this.name,
    required this.label,
    required this.type,
    this.required = false,
    this.readonly = false,
    this.selection = const [],
    this.relation,
    this.size,
  });

  factory WorksheetFieldMeta.fromMap(String fieldName, Map<String, dynamic> m) {
    final sel =
        (m['selection'] as List?)?.map((e) => e as List<dynamic>).toList() ??
        [];
    return WorksheetFieldMeta(
      name: fieldName,
      label: m['string']?.toString() ?? fieldName,
      type: m['type']?.toString() ?? 'char',
      required: m['required'] == true,
      readonly: m['readonly'] == true,
      selection: sel,
      relation: m['relation']?.toString(),
      size: m['size'] is int ? m['size'] as int : null,
    );
  }

  /// Odoo 20 Planning only — one entry from a `fields.Properties` value
  /// (e.g. `planning.slot.worksheet_properties`), as a normal `read()`
  /// returns it: `{name, string, type, value, selection?, comodel?,
  /// tags?, ...}`. Unlike [fromMap] this already carries its *value*
  /// alongside its metadata — the caller seeds `WorksheetFormController`
  /// with it directly rather than through a separate record read.
  ///
  /// Two Properties-only types have no dedicated widget in this form
  /// renderer: `tags` (a freeform multi-tag type with no model behind it)
  /// and `separator` (a UI-only section header, not a field at all --
  /// filtered out by the caller before this is even reached). `tags` is
  /// rendered read-only rather than risking a broken editor for it.
  factory WorksheetFieldMeta.fromProperty(Map<String, dynamic> prop) {
    final rawType = prop['type']?.toString() ?? 'char';
    final type = switch (rawType) {
      'monetary' => 'float',
      'signature' => 'binary',
      'tags' => 'char',
      _ => rawType,
    };
    final sel =
        (prop['selection'] as List?)?.map((e) => e as List<dynamic>).toList() ??
        [];
    return WorksheetFieldMeta(
      name: prop['name']?.toString() ?? '',
      label: prop['string']?.toString() ?? prop['name']?.toString() ?? '',
      type: type,
      readonly: rawType == 'tags',
      selection: sel,
      relation: prop['comodel']?.toString(),
    );
  }
}

/// Represents one option in a many2one / many2many relation list.
class RelationOption {
  final int id;
  final String name;
  const RelationOption({required this.id, required this.name});
}
