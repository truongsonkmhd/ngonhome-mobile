import '../../../core/api/json_read.dart';

/// Người có ít nhất một trong các quyền này thì máy chủ mới có thông báo để trả.
bool canViewNotifications(Set<String> permissions) => const [
  'booking.view',
  'housekeeping.mark_clean',
  'price.manage',
].any(permissions.contains);

/// Một dòng trong phần chi tiết. Có [change] thì là đổi từ cũ sang mới.
class NotificationRow {
  const NotificationRow({
    required this.label,
    this.value,
    this.change,
    this.danger = false,
    this.divider = false,
  });

  factory NotificationRow.fromJson(JsonObject o) {
    final from = o.optional<String>('oldValue');
    final to = o.optional<String>('newValue');
    return NotificationRow(
      label: o.optional<String>('label') ?? '',
      value: o.optional<String>('value'),
      change: from != null && to != null ? (from: from, to: to) : null,
      danger: o.optional<bool>('danger') ?? false,
      divider: o.optional<bool>('divider') ?? false,
    );
  }

  final String label;
  final String? value;
  final ({String from, String to})? change;
  final bool danger;
  final bool divider;
}

/// Một thông báo. Chữ do máy chủ soạn sẵn theo quyền người xem. Máy chủ còn trả
/// riêng tên, số điện thoại khách và số tiền; app không dùng nên không đọc.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.occurredAt,
    required this.read,
    this.facilityId,
    this.orderCode,
    this.owes = false,
    this.rows = const [],
  });

  factory AppNotification.fromJson(JsonObject o) {
    final detail = o.optional<Map<String, Object?>>('detail');
    return AppNotification(
      id: o.required<int>('id'),
      type: o.required<String>('type'),
      title: o.required<String>('title'),
      message: o.optional<String>('message') ?? '',
      occurredAt: o.requiredInstant('occurredAt'),
      read: o.required<bool>('read'),
      facilityId: o.optional<int>('facilityId'),
      orderCode: o.optional<int>('orderCode'),
      owes: detail?['alertKind'] == 'OVERDUE_WITH_BALANCE',
      rows: [
        for (final rows in readJsonList(
          o.optional<List<Object?>>('sections') ?? const [],
          (section) => readJsonList(
            section.optional<List<Object?>>('rows') ?? const [],
            NotificationRow.fromJson,
          ),
        ))
          ...rows,
      ],
    );
  }

  final int id;

  /// Mã của máy chủ, có thể là loại app chưa biết.
  final String type;
  final String title;
  final String message;
  final DateTime occurredAt;
  final bool read;
  final int? facilityId;
  final int? orderCode;

  /// Đơn quá giờ còn nợ.
  final bool owes;
  final List<NotificationRow> rows;

  /// Hai đuôi câu của đơn quá giờ: còn nợ và đã đủ tiền.
  static final _overdueReason = RegExp(', (khách còn nợ|chưa bấm trả phòng)\$');

  /// Máy chủ vẫn nói đơn quá giờ còn nợ hay đã đủ tiền với người không được xem
  /// tiền. App bỏ cả hai đuôi, bỏ một thì vẫn đoán ra được.
  String messageFor(Set<String> permissions) =>
      permissions.contains('money.view')
      ? message
      : message.replaceFirst(_overdueReason, '');

  bool isSevereFor(Set<String> permissions) =>
      type == 'ORDER_OVERLAP' ||
      type == 'ORDER_OVERDUE' && owes && permissions.contains('money.view');
}

class NotificationPage {
  const NotificationPage({required this.items, required this.nextBeforeId});

  factory NotificationPage.fromJson(Object? json) {
    final o = JsonObject.of(json);
    return NotificationPage(
      items: readJsonList(
        o.required<List<Object?>>('items'),
        AppNotification.fromJson,
      ),
      nextBeforeId: o.optional<int>('nextBeforeId'),
    );
  }

  /// Mới nhất trước.
  final List<AppNotification> items;

  /// Null khi đã hết.
  final int? nextBeforeId;
}

/// Số chưa đọc. Máy chủ chỉ đếm tới một mức; [capped] là đã chạm mức đó.
class UnreadCount {
  const UnreadCount(this.count, {this.capped = false});

  factory UnreadCount.fromJson(JsonObject o) => UnreadCount(
    o.required<int>('count'),
    capped: o.optional<bool>('capped') ?? false,
  );

  final int count;
  final bool capped;

  String get label => capped || count > 99 ? '99+' : '$count';
}

class NotificationSummary {
  const NotificationSummary({
    required this.total,
    required this.unread,
    required this.action,
  });

  factory NotificationSummary.fromJson(Object? json) {
    final o = JsonObject.of(json);
    UnreadCount count(String key) =>
        UnreadCount.fromJson(JsonObject.of(o.required<Object>(key)));
    return NotificationSummary(
      total: o.required<int>('total'),
      unread: count('unread'),
      action: count('action'),
    );
  }

  final int total;
  final UnreadCount unread;
  final UnreadCount action;
}
