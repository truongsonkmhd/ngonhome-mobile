import '../../../core/api/json_read.dart';

const foodNoteMaxLength = 300;

/// Một món trong danh mục dịch vụ. Không đọc giá: ghi chú không tính tiền.
class FoodItem {
  const FoodItem({
    required this.id,
    required this.name,
    required this.category,
    required this.active,
  });

  factory FoodItem.fromJson(JsonObject o) => FoodItem(
    id: o.required<int>('id'),
    name: o.required<String>('name'),
    category: o.required<String>('category'),
    active: o.required<bool>('active'),
  );

  final int id;
  final String name;
  final String category;
  final bool active;

  /// Danh mục còn các nhóm khác như phụ thu giờ; nhóm lạ cũng bỏ qua.
  bool get isFood => category == 'FOOD' || category == 'DRINK';
}

/// Kết quả báo hoặc xử lý đồ ăn. Gửi lại cùng khoá thì đây là kết quả của lần
/// ghi đầu.
class FoodResult {
  const FoodResult({
    required this.roomId,
    this.foodNote,
    required this.changed,
  });

  factory FoodResult.fromJson(Object? json) {
    final o = JsonObject.of(json);
    return FoodResult(
      roomId: o.required<int>('roomId'),
      foodNote: o.optional<String>('foodNote'),
      changed: o.required<bool>('changed'),
    );
  }

  final int roomId;
  final String? foodNote;

  /// false khi phòng đã đúng như vậy từ trước.
  final bool changed;
}

/// Ghép ghi chú như web: "Mì tôm × 2, Nước suối × 1; trên bàn".
String composeFoodNote(
  Iterable<({String name, int quantity})> items,
  String extra,
) => [
  items.map((item) => '${item.name} × ${item.quantity}').join(', '),
  extra,
].map(_collapse).where((part) => part.isNotEmpty).join('; ');

String _collapse(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
