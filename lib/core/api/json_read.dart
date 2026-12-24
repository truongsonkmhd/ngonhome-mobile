import 'api_error.dart';

/// Đọc JSON có kiểm kiểu. Sai kiểu thì ném BAD_RESPONSE, không đoán giá trị.
class JsonObject {
  JsonObject._(this._map);

  factory JsonObject.of(Object? value) {
    if (value is! Map<String, Object?>) throw const ApiException.badResponse();
    return JsonObject._(value);
  }

  final Map<String, Object?> _map;

  /// Trường bắt buộc.
  T required<T extends Object>(String key) =>
      optional<T>(key) ?? (throw const ApiException.badResponse());

  /// Trường tuỳ chọn: thiếu hoặc null đều là null.
  T? optional<T extends Object>(String key) {
    final value = _map[key];
    if (value == null) return null;
    if (value is! T) throw const ApiException.badResponse();
    return value;
  }

  /// Mảng chữ bắt buộc.
  List<String> requiredStrings(String key) {
    final list = required<List<Object?>>(key);
    return List.unmodifiable([
      for (final item in list)
        item is String ? item : throw const ApiException.badResponse(),
    ]);
  }

  DateTime requiredInstant(String key) =>
      optionalInstant(key) ?? (throw const ApiException.badResponse());

  /// Thời điểm phải kèm múi giờ; thiếu thì Dart hiểu theo giờ máy nên từ chối.
  DateTime? optionalInstant(String key) {
    final text = optional<String>(key);
    if (text == null) return null;
    final instant = DateTime.tryParse(text);
    if (instant == null || !instant.isUtc) {
      throw const ApiException.badResponse();
    }
    return instant;
  }
}

/// Đọc mảng đối tượng.
List<T> readJsonList<T>(Object? value, T Function(JsonObject item) read) {
  if (value is! List) throw const ApiException.badResponse();
  return List.unmodifiable([
    for (final item in value) read(JsonObject.of(item)),
  ]);
}
