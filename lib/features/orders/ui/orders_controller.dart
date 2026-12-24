import 'dart:math' as math;

import '../../../core/api/api_error.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../data/order.dart';
import '../data/order_repository.dart';

/// Nhớ bộ lọc của một người trong lúc app còn chạy. Không nhớ từ khoá, vì đó có
/// thể là tên hay số điện thoại khách.
class OrderFilterMemory {
  int? _userId;
  OrderQuery? _query;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  OrderQuery? read(int userId) {
    if (_userId != userId) clear();
    return _query;
  }

  void save(int userId, OrderQuery query) {
    _userId = userId;
    _query = query.copyWith(keyword: '');
  }

  void clear() {
    _userId = null;
    _query = null;
  }
}

/// Trang nhỏ nhất gồm cả dòng cuối đang có lẫn ít nhất [OrdersController.step]
/// dòng sau nó.
({int page, int size}) nextOrderPage(int loaded) {
  final last = loaded - 1;
  for (var size = OrdersController.step; size < OrdersController.max; size++) {
    if (last % size < size - OrdersController.step) {
      return (page: last ~/ size, size: size);
    }
  }
  return (page: last ~/ OrdersController.max, size: OrdersController.max);
}

/// Danh sách đơn, tải từng phần. Không tự tải định kỳ, như web.
class OrdersController extends AutoRefreshController<OrderQuery, OrderPage> {
  OrdersController({
    required this._repository,
    required this._fetchFacilities,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) : access = OrderAccess.of(_user.permissions),
       _filter = _memory.read(_user.id) ?? const OrderQuery();

  static const step = 20;

  /// Máy chủ không nhận trang lớn hơn.
  static const max = 100;

  final OrderRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final CurrentUser _user;
  final OrderFilterMemory _memory;
  final OrderAccess access;

  OrderQuery _filter;
  List<OrderSummary>? _items;
  int _total = 0;
  bool _loadingMore = false;
  String? _moreError;
  bool _changedWhilePaging = false;

  /// Hôm nay ở Việt Nam.
  DateTime get today => vietnamToday(now());

  OrderQuery get filter => _filter;
  List<OrderSummary>? get items => _items;

  /// Số đơn khớp bộ lọc.
  int get total => _total;
  bool get hasMore => (_items?.length ?? 0) < _total;
  bool get loadingMore => _loadingMore;
  String? get moreError => _moreError;

  /// Lần "Xem thêm" vừa rồi thấy danh sách đã đổi nên đã tải lại từ đầu.
  bool get changedWhilePaging => _changedWhilePaging;

  @override
  bool get polls => false;

  @override
  int? get facilityId => _filter.facilityId;

  @override
  void setFacility(int? id) =>
      setFilter(_filter.copyWith(facilityId: () => id));

  void setFilter(OrderQuery filter) {
    if (filter == _filter || disposed) return;
    _filter = filter;
    _memory.save(_user.id, filter);
    load();
  }

  @override
  OrderQuery resolveQuery() => _filter;

  @override
  void onQueryChanged() => reset();

  @override
  Future<void> load() {
    // Phần đang tải thêm thuộc danh sách cũ
    _loadingMore = false;
    _moreError = null;
    _changedWhilePaging = false;
    return super.load();
  }

  /// Tải lại đủ số dòng đang xem (tới [max]) trong một lần gọi, để trở lại app
  /// không bị đưa về đầu danh sách.
  @override
  Future<OrderPage> fetch(OrderQuery query) => _repository.list(
    query,
    access,
    page: 0,
    size: math.min(math.max(_items?.length ?? 0, step), max),
  );

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _items != null;

  @override
  void setData(OrderQuery query, OrderPage result) {
    _items = result.items;
    _total = result.total;
  }

  @override
  void clearData() {
    _items = null;
    _total = 0;
  }

  /// Máy chủ chia trang theo vị trí, nên có đơn thêm, bớt hay đổi chỗ giữa hai
  /// lần tải thì trang sau trùng hoặc sót. Vì vậy mỗi lần tải thêm đều lấy lại
  /// cả dòng cuối đang có: dòng đó không còn đúng chỗ thì tải lại từ đầu.
  Future<void> loadMore() async {
    final items = _items;
    if (items == null || !hasMore || _loadingMore || loading || disposed) {
      return;
    }
    _loadingMore = true;
    _moreError = null;
    _changedWhilePaging = false;
    notifyListeners();
    final started = sequence;
    final (:page, :size) = nextOrderPage(items.length);
    OrderPage? result;
    Object? failure;
    try {
      result = await _repository.list(_filter, access, page: page, size: size);
    } catch (e) {
      failure = e;
    }
    if (disposed || started != sequence) return;
    _loadingMore = false;
    if (result == null) {
      if (failure is ApiException && failure.status == 403) {
        // Quyền vừa bị rút: tải lại để bỏ dữ liệu theo luật chung
        await load();
        return;
      }
      _moreError = errorMessage(failure!);
      notifyListeners();
      return;
    }
    final merged = _append(items, result.items, page * size);
    if (merged == null) {
      final done = load();
      final reloading = sequence;
      await done;
      if (disposed || reloading != sequence) return;
      // Tải lại mà lỗi thì màn đã có câu báo riêng
      if (_items == null || staleSince != null) return;
      _changedWhilePaging = true;
      notifyListeners();
      return;
    }
    _items = merged;
    _total = result.total;
    notifyListeners();
  }

  /// Null khi [next], bắt đầu từ vị trí [offset], không khớp phần đã có.
  static List<OrderSummary>? _append(
    List<OrderSummary> items,
    List<OrderSummary> next,
    int offset,
  ) {
    final overlap = items.length - offset;
    if (next.length < overlap) return null;
    for (var i = 0; i < overlap; i++) {
      if (items[offset + i].code != next[i].code) return null;
    }
    final merged = [...items.take(offset), ...next];
    return {for (final o in merged) o.code}.length == merged.length
        ? List.unmodifiable(merged)
        : null;
  }
}

/// Chi tiết một đơn.
class OrderDetailController extends AutoRefreshController<int, OrderDetail> {
  OrderDetailController({
    required this._repository,
    required this._fetchFacilities,
    required this._code,
    required this._access,
    super.now = DateTime.now,
  });

  final OrderRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final int _code;
  final OrderAccess _access;

  OrderDetail? _detail;
  OrderDetail? get detail => _detail;

  @override
  bool get polls => false;

  // Màn này không lọc theo cơ sở, chỉ cần tên
  @override
  int? get facilityId => null;
  @override
  void setFacility(int? id) {}

  @override
  int resolveQuery() => _code;

  @override
  Future<OrderDetail> fetch(int query) => _repository.detail(query, _access);

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _detail != null;

  @override
  void setData(int query, OrderDetail result) => _detail = result;

  @override
  void clearData() => _detail = null;
}
