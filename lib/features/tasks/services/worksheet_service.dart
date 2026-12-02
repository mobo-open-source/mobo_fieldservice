import '../../../core/services/odoo_session_manager.dart';
import '../model/worksheet_field_model.dart';
import '../model/worksheet_form_controller.dart';

/// Fields we never render — system internals + the task back-link
/// (task is already known from navigation context).
const _kSkipFields = {
  'id',
  'create_uid',
  'create_date',
  'write_uid',
  'write_date',
  '__last_update',
  'display_name',
  'x_project_task_id',
  'project_task_id',
  'x_name',
};

/// Returns true for fields that should never be shown regardless of context.
bool _isJunkField(String name) {
  // Odoo auto-generates a companion *_filename char field for every binary field.
  // These are internal storage helpers, not user-facing.
  if (name.startsWith('x_studio_binary_')) return true;

  // Many-to-one field that Odoo adds as a task link — already excluded via skip
  // set but guard here too.
  if (name.endsWith('_id') && name.startsWith('x_') && name.contains('task')) {
    return true;
  }
  return false;
}

/// Result of the `action_fsm_worksheet` call on a task.
/// Carries the worksheet model name, its action context and the detected task link field.
class WorksheetActionResult {
  /// Technical name of the worksheet model (the action's `res_model`).
  final String resModel;
  /// Action context returned by Odoo (contains the `default_*` values).
  final Map<String, dynamic> context;
  /// View descriptors returned by the action (`[id, type]` pairs).
  final List<dynamic> views;

  /// The many2one field on the worksheet model that links back to project.task.
  /// Detected dynamically; defaults to 'x_project_task_id' as fallback.
  final String taskLinkField;

  const WorksheetActionResult({
    required this.resModel,
    required this.context,
    required this.views,
    this.taskLinkField = 'x_project_task_id',
  });
}

/// Odoo access layer for task worksheets.
/// Supports the linked-model worksheet of Odoo 17-19 (custom `x_*` model) and the
/// `worksheet_properties` field on `planning.slot` used by Odoo 20.
class WorksheetService {
  /// Step 1 — call action_fsm_worksheet to get res_model + context.
  /// Also detects the task-link field name from the action context
  /// (Odoo puts it as a `default_x_*` key in the context).
  Future<WorksheetActionResult?> fetchWorksheetAction(int taskId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'action_fsm_worksheet',
        'args': [
          [taskId],
        ],
        'kwargs': {},
      });
      if (result is! Map) return null;
      final m = Map<String, dynamic>.from(result);
      final resModel = m['res_model']?.toString() ?? '';
      if (resModel.isEmpty) return null;
      final ctx = m['context'] is Map
          ? Map<String, dynamic>.from(m['context'] as Map)
          : <String, dynamic>{};
      final views = m['views'] is List ? m['views'] as List : [];

      // Detect task link field from context: Odoo sets default_<field> = taskId
      // e.g. {'default_x_project_task_id': 12}
      String taskLinkField = 'x_project_task_id';
      for (final key in ctx.keys) {
        if (key.startsWith('default_') && ctx[key] == taskId) {
          taskLinkField = key.replaceFirst('default_', '');
          break;
        }
      }

      return WorksheetActionResult(
        resModel: resModel,
        context: ctx,
        views: views,
        taskLinkField: taskLinkField,
      );
    } catch (e) {
      return null;
    }
  }

  /// Step 2a — get the ordered list of field names from the Odoo form view.
  /// Uses get_views() (Odoo 16+) with fallback to fields_view_get() (Odoo 14/15).
  /// Returns field names in the order they appear in the form, or empty set
  /// if neither call succeeds (caller falls back to all fields_get fields).
  Future<List<String>> fetchFormViewFieldOrder(String model) async {
    // Try get_views first (Odoo 16+)
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'get_views',
        'args': [
          [
            [false, 'form'],
          ],
        ],
        'kwargs': {},
      });
      if (result is Map) {
        final views = result['views'];
        if (views is Map) {
          final formView = views['form'];
          if (formView is Map) {
            final arch = formView['arch']?.toString() ?? '';
            return _parseFieldsFromArch(arch);
          }
        }
      }
    } catch (_) {}

    // Fallback: fields_view_get (Odoo 14/15)
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'fields_view_get',
        'args': [],
        'kwargs': {'view_type': 'form'},
      });
      if (result is Map) {
        final arch = result['arch']?.toString() ?? '';
        return _parseFieldsFromArch(arch);
      }
    } catch (_) {}

    return [];
  }

  /// Parse field names in order from an XML arch string.
  List<String> _parseFieldsFromArch(String arch) {
    final names = <String>[];

    // Match <field name="xxx" ...> — order-preserving
    final re = RegExp(r'<field[^>]+name="([^"]+)"', unicode: true);
    for (final m in re.allMatches(arch)) {
      final name = m.group(1)!;
      if (!_kSkipFields.contains(name) &&
          !_isJunkField(name) &&
          !names.contains(name)) {
        names.add(name);
      }
    }
    return names;
  }

  /// Step 2b — get field metadata, filtered and ordered by the form view.
  Future<List<WorksheetFieldMeta>> fetchFieldsMeta(String model) async {
    // Get form-view field order first
    final viewOrder = await fetchFormViewFieldOrder(model);

    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'fields_get',
        'args': [],
        'kwargs': {
          'attributes': [
            'string',
            'type',
            'required',
            'readonly',
            'selection',
            'relation',
            'size',
          ],
        },
      });
      if (result is! Map) return [];

      final allMeta = <String, WorksheetFieldMeta>{};
      result.forEach((key, value) {
        final name = key.toString();
        if (_kSkipFields.contains(name)) return;
        if (_isJunkField(name)) return;
        if (value is Map) {
          allMeta[name] = WorksheetFieldMeta.fromMap(
            name,
            Map<String, dynamic>.from(value),
          );
        }
      });

      if (viewOrder.isNotEmpty) {
        // Return only fields present in the form view, in view order
        return viewOrder
            .where((name) => allMeta.containsKey(name))
            .map((name) => allMeta[name]!)
            .toList();
      }

      /// Fallback: return all non-system fields
      return allMeta.values.toList();
    } catch (e) {
      return [];
    }
  }

  /// Step 3 — search_read the worksheet record for this task.
  /// Returns the raw map (null if not yet created).
  Future<Map<String, dynamic>?> fetchRecord(
    String model,
    int taskId,
    List<WorksheetFieldMeta> fields,
    String taskLinkField,
  ) async {
    final fieldNames = ['id', ...fields.map((f) => f.name)];

    // Try with the detected task-link field first, then common fallbacks.
    final candidates = <String>{
      taskLinkField,
      'x_project_task_id',
      'project_task_id',
    };

    for (final linkField in candidates) {
      try {
        final result = await OdooSessionManager.callKwWithCompany({
          'model': model,
          'method': 'search_read',
          'args': [
            [
              [linkField, '=', taskId],
            ],
          ],
          'kwargs': {'fields': fieldNames, 'limit': 1},
        });
        if (result is List && result.isNotEmpty) {
          return Map<String, dynamic>.from(result.first as Map);
        }

        // search succeeded but returned empty — record not created yet
        if (result is List) return null;
      } catch (_) {
        // field doesn't exist on this model — try next candidate
      }
    }
    return null;
  }

  /// Fetch relation options (name_search / search_read) for many2one / many2many.
  Future<List<RelationOption>> fetchRelationOptions(
    String model, {
    String query = '',
    int limit = 80,
  }) async {
    try {
      final domain = query.trim().isEmpty
          ? []
          : [
              ['name', 'ilike', query.trim()],
            ];
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['id', 'name'],
          'limit': limit,
          'order': 'name asc',
        },
      });
      if (result is! List) return [];
      return result
          .whereType<Map>()
          .map(
            (r) => RelationOption(
              id: (r['id'] as num).toInt(),
              name: r['name']?.toString() ?? '',
            ),
          )
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Write (update) an existing worksheet record.
  Future<String?> writeRecord(
    String model,
    int recordId,
    Map<String, dynamic> vals,
  ) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'write',
        'args': [
          [recordId],
          vals,
        ],
        'kwargs': {},
      });
      return result == true ? null : 'Failed to save worksheet.';
    } catch (e) {
      return e.toString();
    }
  }

  /// Create a new worksheet record.
  Future<({String? error, int? id})> createRecord(
    String model,
    Map<String, dynamic> vals,
  ) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'create',
        'args': [vals],
        'kwargs': {},
      });
      if (result is int) return (error: null, id: result);
      if (result is num) return (error: null, id: result.toInt());
      return (error: 'Unexpected create response.', id: null);
    } catch (e) {
      return (error: e.toString(), id: null);
    }
  }

  // ---------------------------------------------------- Odoo 20 Planning
  //
  // Odoo 20's worksheet is not a separate linked model like 17-19's (a
  // custom `x_*` model + an `x_project_task_id`-style back-link) — it's a
  // single `fields.Properties` field (`worksheet_properties`) directly on
  // `planning.slot`, schema-defined by `worksheet_template_id`. A normal
  // `read()` already returns it as a self-describing list of property
  // dicts (`name`/`string`/`type`/`value`/...); `write()` takes the same
  // shape back with updated `value`s. See
  // `/home/cybrosys/odoo20/odoo/orm/fields_properties.py` for the exact
  // read/write contract this mirrors.

  /// Fetches the visit's worksheet properties, pre-shaped into the same
  /// [WorksheetFieldMeta]/values form the rest of this screen already
  /// knows how to render.
  Future<SlotWorksheetResult?> fetchSlotWorksheet(int slotId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', slotId],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'worksheet_template_id', 'worksheet_properties'],
          'limit': 1,
        },
      });
      if (result is! List || result.isEmpty) return null;
      final row = Map<String, dynamic>.from(result.first as Map);
      final templateRaw = row['worksheet_template_id'];
      final hasTemplate = templateRaw is List && templateRaw.isNotEmpty;

      final rawProperties =
          (row['worksheet_properties'] as List?)
              ?.whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          <Map<String, dynamic>>[];

      final fields = <WorksheetFieldMeta>[];
      final values = <String, dynamic>{};
      for (final prop in rawProperties) {
        final rawType = prop['type']?.toString() ?? 'char';

        // A separator is a section header, not a field — nothing to show.
        if (rawType == 'separator') continue;

        final meta = WorksheetFieldMeta.fromProperty(prop);
        if (meta.name.isEmpty) continue;
        fields.add(meta);

        if (rawType == 'tags') {
          // `value` on a tags property is the list of selected tag keys;
          // their labels live separately in the property's own `tags`
          // catalog (`[key, label, color]` triples) — resolve to a plain
          // comma-joined string for the read-only row.
          final catalog = (prop['tags'] as List?)?.whereType<List>() ?? [];
          final selected =
              (prop['value'] as List?)?.map((e) => e.toString()).toSet() ??
              <String>{};
          values[meta.name] = catalog
              .where((t) => t.isNotEmpty && selected.contains(t[0].toString()))
              .map((t) => t.length >= 2 ? t[1].toString() : t[0].toString())
              .join(', ');
        } else {
          values[meta.name] = prop['value'];
        }
      }

      return SlotWorksheetResult(
        fields: fields,
        values: values,
        rawProperties: rawProperties,
        hasTemplate: hasTemplate,
      );
    } catch (e) {
      return null;
    }
  }

  /// Writes the edited form values back onto the visit's
  /// `worksheet_properties`. Odoo expects the *entire* property list back,
  /// so this copies [rawProperties] (keeping every other key — `string`,
  /// `type`, `comodel`, `selection`, `tags`, ...) and only overwrites each
  /// property's own `value`, converted to the shape the Properties field
  /// write path actually wants (notably: a bare int id for many2one, not
  /// the `[id, name]` tuple a normal read/this form keeps in memory; a flat
  /// list of ids for many2many, not the `[[6, 0, ids]]` command format a
  /// real relational field write would use).
  Future<String?> writeSlotWorksheet(
    int slotId,
    List<Map<String, dynamic>> rawProperties,
    WorksheetFormController formCtrl,
  ) async {
    try {
      final merged = rawProperties.map((prop) {
        final copy = Map<String, dynamic>.from(prop);
        final name = copy['name']?.toString();
        final type = copy['type']?.toString();

        // Tags are read-only in this form (see [WorksheetFieldMeta.
        // fromProperty]) and separators were never turned into fields —
        // leave both exactly as read.
        if (name == null || type == 'tags' || type == 'separator') {
          return copy;
        }
        copy['value'] = _propertyWriteValue(type, formCtrl.values[name]);
        return copy;
      }).toList();

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'write',
        'args': [
          [slotId],
          {'worksheet_properties': merged},
        ],
        'kwargs': {},
      });
      return result == true ? null : 'Failed to save worksheet.';
    } catch (e) {
      return e.toString();
    }
  }

  /// Converts the in-memory form value [v] of a property of [type] into the shape
  /// the Odoo Properties field expects on write.
  /// Empty text/html/binary values become `false` (Odoo's way of clearing a value),
  /// html is wrapped in a paragraph, and numeric types fall back to zero when unparsable.
  dynamic _propertyWriteValue(String? type, dynamic v) {
    switch (type) {
      case 'many2one':
        return (v is List && v.isNotEmpty) ? (v[0] as num).toInt() : false;
      case 'many2many':
        final ids = (v is List)
            ? v
                  .map((e) => (e is List && e.isNotEmpty) ? e[0] : e)
                  .whereType<num>()
                  .map((e) => e.toInt())
                  .toList()
            : <int>[];
        return ids;
      case 'boolean':
        return v == true;
      case 'integer':
        return v is int ? v : (int.tryParse(v?.toString() ?? '') ?? 0);
      case 'float':
      case 'monetary':
        return v is double ? v : (double.tryParse(v?.toString() ?? '') ?? 0.0);
      case 'html':
        final text = v?.toString().trim() ?? '';
        return text.isEmpty ? false : '<p>$text</p>';
      case 'binary':
      case 'signature':
        return (v != null && v.toString().isNotEmpty) ? v : false;
      default:
        final text = v?.toString() ?? '';
        return text.isEmpty ? false : text;
    }
  }
}

/// Odoo 20 Planning — a visit's worksheet, pre-shaped from its
/// `worksheet_properties` Properties field into the form the generic
/// field renderer in `WorksheetScreen` already knows how to draw.
class SlotWorksheetResult {
  /// Renderable field definitions, in property order (separators excluded).
  final List<WorksheetFieldMeta> fields;
  /// Current value of each field keyed by property name (tags resolved to labels).
  final Map<String, dynamic> values;
  /// Untouched property dictionaries as read, needed to write the full list back.
  final List<Map<String, dynamic>> rawProperties;
  /// Whether the visit has a worksheet template assigned (otherwise there is no schema).
  final bool hasTemplate;

  const SlotWorksheetResult({
    required this.fields,
    required this.values,
    required this.rawProperties,
    required this.hasTemplate,
  });
}
