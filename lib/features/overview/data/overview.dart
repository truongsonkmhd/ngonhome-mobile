import '../../../core/api/json_read.dart';

/// Các ô số của Tổng quan. Mọi số do máy chủ đếm, app không tự cộng.
class Dashboard {
  const Dashboard({
    required this.occupiedRooms,
    required this.arrivalsToday,
    required this.departuresToday,
    required this.dirtyRooms,
    required this.openAlerts,
    this.outstandingTotal,
  });

  factory Dashboard.fromJson(JsonObject o) => Dashboard(
    occupiedRooms: o.required<int>('occupiedRooms'),
    arrivalsToday: o.required<int>('arrivalsToday'),
    departuresToday: o.required<int>('departuresToday'),
    dirtyRooms: o.required<int>('dirtyRooms'),
    openAlerts: o.required<int>('openAlerts'),
    outstandingTotal: o.optional<int>('outstandingTotal'),
  );

  final int occupiedRooms;
  final int arrivalsToday;
  final int departuresToday;
  final int dirtyRooms;
  final int openAlerts;

  /// Đồng. Null khi người xem thiếu quyền xem tiền.
  final int? outstandingTotal;
}

/// Loại cảnh báo app biết, việc gấp trước.
enum AlertKind {
  overlap('OVERLAP', 'Chồng giờ', severe: true),
  overdueWithBalance('OVERDUE_WITH_BALANCE', 'Quá giờ còn tiền', severe: true),
  overdueNotCheckedOut('OVERDUE_NOT_CHECKED_OUT', 'Quá giờ chưa trả phòng'),
  unassignedSoon('UNASSIGNED_SOON', 'Đơn chưa xếp phòng sắp tới giờ nhận'),
  orderOnSuspendedRoom('ORDER_ON_SUSPENDED_ROOM', 'Đơn vào phòng ngừng bán'),
  noShow('NO_SHOW', 'Quá giờ nhận, khách chưa đến');

  const AlertKind(this.wire, this.label, {this.severe = false});

  final String wire;
  final String label;

  /// Dính tới tiền hoặc trùng phòng.
  final bool severe;

  static AlertKind? fromWire(String wire) {
    for (final kind in values) {
      if (kind.wire == wire) return kind;
    }
    return null;
  }
}

/// Một cảnh báo đang mở. Máy chủ tự mở và tự đóng, app chỉ hiện.
class OpenAlert {
  const OpenAlert({
    required this.id,
    required this.kindCode,
    required this.message,
    required this.openedAt,
  });

  factory OpenAlert.fromJson(JsonObject o) => OpenAlert(
    id: o.required<int>('id'),
    kindCode: o.required<String>('kind'),
    message: o.required<String>('message'),
    openedAt: o.requiredInstant('openedAt'),
  );

  final int id;

  /// Mã của máy chủ, có thể là loại mới app chưa biết.
  final String kindCode;

  /// Câu của máy chủ, hiện nguyên văn. Người thiếu quyền xem tiền thì máy chủ
  /// đã bỏ số tiền.
  final String message;
  final DateTime openedAt;

  AlertKind? get kind => AlertKind.fromWire(kindCode);
}

class OpenAlerts {
  const OpenAlerts({required this.items, required this.count});

  /// Xếp lại theo mức gấp của [AlertKind], loại lạ lên đầu; cùng loại thì giữ
  /// thứ tự máy chủ (mở trước đứng trước).
  factory OpenAlerts.fromJson(JsonObject o) {
    final items = readJsonList(o.required<Object>('items'), OpenAlert.fromJson);
    return OpenAlerts(
      items: List.unmodifiable([
        for (final kind in [null, ...AlertKind.values])
          ...items.where((a) => a.kind == kind),
      ]),
      count: o.required<int>('count'),
    );
  }

  /// Máy chủ trả tối đa 100 cảnh báo mở sớm nhất.
  final List<OpenAlert> items;

  /// Tổng số đang mở, có thể lớn hơn số dòng trong [items].
  final int count;
}
