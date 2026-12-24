import '../../orders/data/order.dart';

/// Nhóm khách lưu trú. Không nhóm nào có đơn huỷ hay Khách không đến.
enum GuestGroup {
  all('Tất cả', [OrderStatus.isNew, OrderStatus.inStay, OrderStatus.completed]),
  arriving('Chưa nhận phòng', [OrderStatus.isNew]),
  staying('Đang ở', [OrderStatus.inStay]),
  left('Đã trả phòng', [OrderStatus.completed]);

  const GuestGroup(this.label, this.statuses);

  final String label;
  final List<OrderStatus> statuses;
}

/// Ngày đang chọn áp vào đâu.
enum GuestDateKind {
  /// Nhận trước cuối ngày và trả từ đầu ngày trở đi.
  stay('Đang ở trong ngày'),
  checkIn('Ngày nhận phòng'),
  checkOut('Ngày trả phòng');

  const GuestDateKind(this.label);

  final String label;
}

/// Bộ lọc khách lưu trú. [keyword] có thể là tên hay số điện thoại khách.
class GuestFilter {
  const GuestFilter({
    this.keyword = '',
    this.group = GuestGroup.all,
    this.kind = GuestDateKind.stay,
    this.date,
    this.facilityId,
  });

  final String keyword;
  final GuestGroup group;
  final GuestDateKind kind;

  /// Ngày Việt Nam. Null là theo hôm nay.
  final DateTime? date;
  final int? facilityId;

  GuestFilter copyWith({
    String? keyword,
    GuestGroup? group,
    GuestDateKind? kind,
    DateTime? Function()? date,
    int? Function()? facilityId,
  }) => GuestFilter(
    keyword: keyword ?? this.keyword,
    group: group ?? this.group,
    kind: kind ?? this.kind,
    date: date == null ? this.date : date(),
    facilityId: facilityId == null ? this.facilityId : facilityId(),
  );

  Object get _key => (keyword, group, kind, date, facilityId);

  @override
  bool operator ==(Object other) => other is GuestFilter && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}
