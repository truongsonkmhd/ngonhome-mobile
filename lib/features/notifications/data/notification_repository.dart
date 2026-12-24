import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import 'app_notification.dart';

enum NotificationFilter {
  all('Tất cả'),

  /// Việc phải làm ngay và chưa đọc.
  action('Cần xử lý'),
  unread('Chưa đọc');

  const NotificationFilter(this.label);

  final String label;

  /// Các loại cần xử lý chủ yếu dành cho người xem đơn, như web.
  bool visibleTo(Set<String> permissions) =>
      this != action || permissions.contains('booking.view');
}

abstract interface class NotificationRepository {
  /// [beforeId] null là từ mới nhất.
  Future<NotificationPage> list(
    NotificationFilter filter, {
    required int limit,
    int? beforeId,
  });

  Future<NotificationSummary> summary();

  /// Đánh dấu lại cái đã đọc không gây hại.
  Future<void> markRead(int id, {required String idempotencyKey});

  /// Đánh dấu mọi thông báo tới [upToId], ở mọi cơ sở và mọi loại người gọi
  /// thấy. Trả số còn chưa đọc.
  Future<UnreadCount> markAllRead({
    required int upToId,
    required String idempotencyKey,
  });
}

class HttpNotificationRepository implements NotificationRepository {
  const HttpNotificationRepository(this._api);

  /// Các loại máy chủ đếm vào "Cần xử lý".
  static const _actionTypes = [
    'ORDER_OVERDUE',
    'ORDER_OVERLAP',
    'ROOM_DIRTY_GUEST_SOON',
  ];

  final ApiClient _api;

  @override
  Future<NotificationPage> list(
    NotificationFilter filter, {
    required int limit,
    int? beforeId,
  }) async => NotificationPage.fromJson(
    await _api.get(
      '/api/notifications',
      query: {
        'limit': '$limit',
        if (beforeId != null) 'beforeId': '$beforeId',
        if (filter != NotificationFilter.all) 'unreadOnly': 'true',
        if (filter == NotificationFilter.action) 'type': _actionTypes,
      },
    ),
  );

  @override
  Future<NotificationSummary> summary() async => NotificationSummary.fromJson(
    await _api.get('/api/notifications/summary'),
  );

  @override
  Future<void> markRead(int id, {required String idempotencyKey}) =>
      _api.post('/api/notifications/$id/read', idempotencyKey: idempotencyKey);

  @override
  Future<UnreadCount> markAllRead({
    required int upToId,
    required String idempotencyKey,
  }) async {
    final json = JsonObject.of(
      await _api.post(
        '/api/notifications/read-all',
        body: {'upToId': upToId},
        idempotencyKey: idempotencyKey,
      ),
    );
    return UnreadCount.fromJson(JsonObject.of(json.required<Object>('unread')));
  }
}
