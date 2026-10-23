/// Flattens Odoo 20's binary-field read format back to a base64 string.
///
/// Up to Odoo 19 a `read`/`search_read` of an `Image`/`Binary` field (e.g.
/// `image_128`, `avatar_128`, `image_1920`) returned the base64 string
/// directly. Odoo 20 returns an object instead:
///
///     {"content": "<base64>", "size": 1234, "filename": "x.png"}
///
/// (`filename` only when set — see `Binary.convert_to_read` in
/// `odoo/orm/fields_binary.py`). Every parser in this app does
/// `base64Decode(json['image_128'])` / `.toString()` on the value, so on
/// Odoo 20 they all received a `Map` and no picture ever showed.
///
/// Rewriting the shape once, at the RPC boundary, keeps every model parser
/// and widget working unchanged on every Odoo version.
class OdooBinaryNormalizer {
  const OdooBinaryNormalizer._();

  /// Normalises [data] **in place** and returns it. Safe on any JSON-like
  /// value; anything that isn't an Odoo binary object is left untouched.
  static dynamic normalize(dynamic data) {
    if (data is List) {
      for (var i = 0; i < data.length; i++) {
        final item = data[i];
        final flat = _flatten(item);
        if (flat != null) {
          data[i] = flat;
        } else {
          normalize(item);
        }
      }
    } else if (data is Map) {
      for (final key in data.keys.toList()) {
        final value = data[key];
        final flat = _flatten(value);
        if (flat != null) {
          try {
            data[key] = flat;
          } on TypeError {
            /// A strictly-typed map that can't hold a String — not RPC JSON.
          }
        } else {
          normalize(value);
        }
      }
    }
    return data;
  }

  /// The base64 string if [value] is exactly an Odoo 20 binary object.
  static String? _flatten(dynamic value) {
    if (value is! Map) return null;
    final content = value['content'];
    if (content is! String) return null;
    if (!value.keys.every(
      (k) => k == 'content' || k == 'size' || k == 'filename',
    )) {
      return null;
    }
    if (!value.containsKey('size')) return null;
    return content;
  }
}
