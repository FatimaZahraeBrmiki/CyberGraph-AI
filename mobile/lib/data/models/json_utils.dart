/// Small defensive JSON helpers. The backend is trusted, but responses can
/// evolve and missing fields must never crash the UI.
Map<String, dynamic> asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return const <String, dynamic>{};
}

List<Map<String, dynamic>> asMapList(dynamic value) {
  if (value is Iterable) {
    return value.map(asMap).where((item) => item.isNotEmpty).toList();
  }
  return const <Map<String, dynamic>>[];
}

List<String> asStringList(dynamic value) {
  if (value is Iterable) {
    return value.map((item) => item?.toString() ?? '').where((item) => item.isNotEmpty).toList();
  }
  return const <String>[];
}

String? asString(dynamic value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

double? asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int asInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

Map<String, int> asIntMap(dynamic value) {
  final map = asMap(value);
  return map.map((key, item) => MapEntry(key, asInt(item)));
}

Map<String, String> asStringMap(dynamic value) {
  final map = asMap(value);
  return map.map((key, item) => MapEntry(key, item?.toString() ?? ''));
}
