/// Chip lọc phòng, theo thứ tự hiện trên màn.
enum RoomChip {
  all('Tất cả', 'Không có phòng'),
  dirty('Bẩn', 'Không có phòng bẩn'),
  soon('Sắp bẩn', 'Không có phòng sắp bẩn'),
  cleaning('Đang dọn', 'Không có phòng đang dọn'),
  clean('Sạch', 'Không có phòng sạch trống'),
  food('Có đồ ăn', 'Không có phòng có đồ ăn');

  const RoomChip(this.label, this.emptyText);

  final String label;
  final String emptyText;
}

class RoomBoardFilter {
  const RoomBoardFilter({this.chip = RoomChip.all, this.facilityId});

  final RoomChip chip;

  /// Null là tất cả cơ sở.
  final int? facilityId;
}

/// Nhớ bộ lọc của một người trong lúc app còn chạy, như
/// CheckoutScheduleFilterMemory.
class RoomBoardFilterMemory {
  int? _userId;
  RoomBoardFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  RoomBoardFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, RoomBoardFilter filter) {
    _userId = userId;
    _filter = filter;
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}
