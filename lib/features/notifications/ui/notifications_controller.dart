import 'dart:async';
import 'dart:math' as math;

import '../../../core/api/api_error.dart';
import '../../../core/api/idempotency_key.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../data/app_notification.dart';
import '../data/notification_repository.dart';

/// Kết quả một lần tải: phần đang xem và số đếm.
typedef LoadedNotifications = ({
  List<AppNotification> items,
  int? next,
  NotificationSummary? summary,
});

/// Nhớ bộ lọc của một người trong lúc app còn chạy, như RoomBoardFilterMemory.
class NotificationFilterMemory {
  int? _userId;
  NotificationFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  NotificationFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, NotificationFilter filter) {
    _userId = userId;
    _filter = filter;
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}

/// Danh sách thông báo tải theo mã giảm dần, tự tải lại mỗi 30 giây.
///
/// Không đổi trạng thái đã đọc trước khi máy chủ nhận.
class NotificationsController
    extends AutoRefreshController<NotificationFilter, LoadedNotifications> {
  NotificationsController({
    required this._repository,
    required this._facilitiesOf,
    required this._reloadPermissions,
    required this._user,
    required this._memory,
    required super.now,
  }) : _filter = _filterFor(_user, _memory);

  static NotificationFilter _filterFor(
    CurrentUser user,
    NotificationFilterMemory memory,
  ) {
    final filter = memory.read(user.id) ?? NotificationFilter.all;
    return filter.visibleTo(user.permissions) ? filter : NotificationFilter.all;
  }

  static const step = 20;

  /// Mỗi lần tự tải là tải lại hết phần đang xem nên phải có chặn trên.
  static const max = 300;

  /// Máy chủ không nhận trang lớn hơn.
  static const _pageMax = 100;

  static const _summaryTimeout = Duration(seconds: 5);

  final NotificationRepository _repository;
  final Future<List<Facility>> Function() _facilitiesOf;
  final Future<Set<String>> Function() _reloadPermissions;
  final CurrentUser _user;
  final NotificationFilterMemory _memory;

  NotificationFilter _filter;
  List<AppNotification>? _items;
  int? _next;
  NotificationSummary? _summary;
  bool _loadingMore = false;

  /// Lần tải lại cắt ngang "Xem thêm" thì tải luôn phần đó.
  bool _extend = false;
  String? _moreError;

  /// Các mã máy chủ đã nhận là đã đọc: lần tải bắt đầu trước đó về sau không
  /// làm chúng thành chưa đọc.
  final _confirmed = <int>{};

  /// Máy chủ báo người này không còn được xem.
  final _gone = <int>{};

  /// Khoá giữ tới khi thành công để gửi lại không thành lệnh mới.
  final _keys = <int, String>{};
  final _marking = <int, Future<String?>>{};

  NotificationFilter get filter => _filter;

  /// Null khi chưa tải được.
  List<AppNotification>? get items => _items;
  NotificationSummary? get summary => _summary;
  bool get hasMore => _next != null && _shown < max;

  /// Còn thông báo cũ hơn nhưng app không tải tiếp.
  bool get reachedMax => _next != null && _shown >= max;
  bool get loadingMore => _loadingMore;
  String? get moreError => _moreError;
  int get _shown => _items?.length ?? 0;

  bool isRead(AppNotification item) =>
      item.read || _confirmed.contains(item.id);

  bool isGone(AppNotification item) => _gone.contains(item.id);

  /// Bản mới tải của [item], không có thì chính nó.
  AppNotification latest(AppNotification item) =>
      _items?.where((n) => n.id == item.id).firstOrNull ?? item;

  /// Mốc của "đánh dấu tất cả": thông báo mới nhất đang hiện. Null khi không có
  /// gì để đánh dấu.
  int? get readAllUpTo {
    final items = _items;
    if (items == null || items.isEmpty) return null;
    final unread = (_summary?.unread.count ?? 0) > 0 || !items.every(isRead);
    return unread ? items.map((n) => n.id).reduce(math.max) : null;
  }

  void setFilter(NotificationFilter filter) {
    if (filter == _filter || disposed) return;
    _filter = filter;
    _memory.save(_user.id, filter);
    load();
  }

  /// Đánh dấu một thông báo. Trả câu lỗi, null khi xong hoặc không cần báo.
  /// Đang gửi thì chờ chung.
  Future<String?> markRead(AppNotification item) {
    if (disposed || isRead(item)) return Future.value();
    final id = item.id;
    return _marking[id] ??= _markRead(id).whenComplete(() {
      _marking.remove(id);
    });
  }

  Future<String?> _markRead(int id) async {
    try {
      await _repository.markRead(
        id,
        idempotencyKey: _keys.putIfAbsent(id, newIdempotencyKey),
      );
    } catch (e) {
      if (disposed) return null;
      if (e is ApiException && e.code == 'SESSION_CHANGED') return null;
      if (e is ApiException && e.status == 404) {
        _gone.add(id);
        _items = _items?.where((n) => n.id != id).toList();
        unawaited(load());
        return null;
      }
      return errorMessage(e);
    }
    _keys.remove(id);
    _confirmed.add(id);
    if (!disposed) unawaited(load());
    return null;
  }

  /// Gửi "đánh dấu tất cả". Mỗi hộp xác nhận một [idempotencyKey].
  Future<UnreadCount> markAllRead(int upToId, String idempotencyKey) async {
    final left = await _repository.markAllRead(
      upToId: upToId,
      idempotencyKey: idempotencyKey,
    );
    _confirmed.addAll([
      for (final n in _items ?? const <AppNotification>[])
        if (n.id <= upToId) n.id,
    ]);
    return left;
  }

  Future<void> loadMore() async {
    final items = _items;
    final query = this.query;
    if (items == null || query == null || disposed) return;
    if (!hasMore || _loadingMore || loading) return;
    _loadingMore = true;
    _moreError = null;
    notifyListeners();
    final started = sequence;
    NotificationPage? page;
    Object? failure;
    try {
      await _reloadPermissions();
      if (disposed || started != sequence) return;
      page = await _repository.list(query, limit: step, beforeId: _next);
    } catch (e) {
      failure = e;
    }
    // Đã có lần tải mới thì phần này thuộc danh sách cũ
    if (disposed || started != sequence) return;
    _loadingMore = false;
    if (page != null) {
      _extend = false;
      _items = [...items, ...page.items];
      _next = page.nextBeforeId;
    } else if (failure is ApiException && failure.status == 403) {
      reset();
      await load();
      return;
    } else {
      _moreError = errorMessage(failure!);
    }
    notifyListeners();
  }

  @override
  Future<void> load() {
    if (_loadingMore) _extend = true;
    _loadingMore = false;
    _moreError = null;
    return super.load();
  }

  @override
  NotificationFilter resolveQuery() => _filter;

  @override
  void onQueryChanged() => reset();

  /// Tải lại đủ phần đang xem. Một trang lỗi là cả lần lỗi, không ghép với dòng
  /// cũ: dòng cũ có thể còn chữ mà quyền vừa bị rút.
  @override
  Future<LoadedNotifications> fetch(NotificationFilter query) async {
    final started = sequence;
    final wanted = math.min(math.max(_shown + (_extend ? step : 0), step), max);
    // Máy chủ không báo khi quyền của vai trò bị đổi. Đổi thật thì màn thay
    // controller này và chi tiết đang mở bỏ nội dung cũ
    await _reloadPermissions();
    if (disposed || started != sequence) {
      throw const ApiException.sessionChanged();
    }
    final summary = _summaryOrNull();
    final items = <AppNotification>[];
    int? next;
    do {
      final page = await _repository.list(
        query,
        limit: math.min(wanted - items.length, _pageMax),
        beforeId: next,
      );
      items.addAll(page.items);
      next = page.nextBeforeId;
    } while (next != null &&
        items.length < wanted &&
        !disposed &&
        started == sequence);
    return (items: items, next: next, summary: await summary);
  }

  /// Số đếm chỉ để tham khảo, lỗi hay chậm thì vẫn hiện danh sách.
  Future<NotificationSummary?> _summaryOrNull() async {
    try {
      return await _repository.summary().timeout(_summaryTimeout);
    } catch (_) {
      return null;
    }
  }

  @override
  bool get hasData => _items != null;

  @override
  void setData(NotificationFilter query, LoadedNotifications result) {
    _extend = false;
    _items = result.items;
    _next = result.next;
    _summary = result.summary;
  }

  @override
  void clearData() {
    _extend = false;
    _items = null;
    _next = null;
  }

  @override
  Future<List<Facility>> fetchFacilities() => _facilitiesOf();

  /// Như chuông của web, luôn gồm mọi cơ sở.
  @override
  int? get facilityId => null;

  @override
  void setFacility(int? id) {}
}
