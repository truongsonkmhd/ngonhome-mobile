import '../../../core/api/api_error.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../../core/paged_controller.dart';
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

/// Danh sách đơn, tải từng phần. Không tự tải định kỳ, như web.
class OrdersController extends PagedController<OrderQuery, OrderSummary> {
  OrdersController({
    required this._repository,
    required this._fetchFacilities,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) : access = OrderAccess.of(_user.permissions),
       super(filter: _memory.read(_user.id) ?? const OrderQuery());

  final OrderRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final CurrentUser _user;
  final OrderFilterMemory _memory;
  final OrderAccess access;

  /// Hôm nay ở Việt Nam.
  DateTime get today => vietnamToday(now());

  @override
  int? get facilityId => filter.facilityId;

  @override
  void setFacility(int? id) => setFilter(filter.copyWith(facilityId: () => id));

  @override
  void onFilterChanged(OrderQuery filter) => _memory.save(_user.id, filter);

  @override
  Future<OrderPage> fetchPage(
    OrderQuery query, {
    required int page,
    required int size,
  }) => _repository.list(query, access, page: page, size: size);

  @override
  Object idOf(OrderSummary item) => item.code;

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();
}

/// Chi tiết một đơn.
class OrderDetailController extends AutoRefreshController<int, OrderDetail> {
  OrderDetailController({
    required this._repository,
    required this._fetchFacilities,
    required this._code,
    required this._reloadPermissions,
    super.now = DateTime.now,
  });

  final OrderRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final int _code;
  final Future<Set<String>> Function() _reloadPermissions;

  OrderDetail? _detail;
  OrderDetail? get detail => _detail;

  /// Quyền đọc được ở lần tải sau cùng.
  Set<String> _permissions = const {};
  Set<String> get permissions => _permissions;

  /// Tải mới, bỏ lần đang chạy. Null khi không lấy được bản mới.
  Future<OrderDetail?> reload() async {
    final before = _detail;
    await load();
    while (loading && !disposed) {
      await refresh();
    }
    final detail = _detail;
    return disposed || staleSince != null || identical(detail, before)
        ? null
        : detail;
  }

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
  Future<OrderDetail> fetch(int query) async {
    final started = sequence;
    // Quyền bị rút thì màn thay controller này và đóng hộp đang mở
    final permissions = await _reloadPermissions();
    if (disposed || started != sequence) {
      throw const ApiException.sessionChanged();
    }
    _permissions = permissions;
    return _repository.detail(query, OrderAccess.of(permissions));
  }

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _detail != null;

  @override
  void setData(int query, OrderDetail result) => _detail = result;

  @override
  void clearData() => _detail = null;
}
