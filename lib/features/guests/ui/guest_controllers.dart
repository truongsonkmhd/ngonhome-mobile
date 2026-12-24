import '../../../core/api/api_error.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../../core/paged_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../../orders/data/order.dart';
import '../data/customer.dart';
import '../data/guest_filter.dart';
import '../data/guest_repository.dart';

/// Nhớ bộ lọc khách lưu trú của một người trong lúc app còn chạy, không nhớ từ
/// khoá. Danh bạ khách không nhớ gì.
class GuestFilterMemory {
  int? _userId;
  GuestFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  GuestFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, GuestFilter filter) {
    _userId = userId;
    _filter = filter.copyWith(keyword: '');
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}

/// Khách lưu trú theo ngày.
class GuestsController extends PagedController<GuestFilter, OrderSummary> {
  GuestsController({
    required this._repository,
    required this._fetchFacilities,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) : super(filter: _memory.read(_user.id) ?? const GuestFilter());

  static final firstDate = DateTime.utc(2020);
  static final lastDate = DateTime.utc(2100, 12, 31);

  final GuestRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final CurrentUser _user;
  final GuestFilterMemory _memory;

  @override
  bool get allowed => _user.permissions.contains('booking.view');

  /// Máy chủ cũng chỉ tìm theo số cho người có quyền này.
  bool get canSearchPhone => _user.permissions.contains('guest.contact_view');

  DateTime get today => vietnamToday(now());

  /// Ngày đang hiện.
  DateTime get date => (query ?? resolveQuery()).date!;

  void setDate(DateTime date, {required String keyword}) {
    if (date.isBefore(firstDate) || date.isAfter(lastDate)) return;
    // Vừa qua nửa đêm mà chọn hôm nay thì bộ lọc không đổi nhưng vẫn phải tải
    search(
      filter.copyWith(
        date: () => date == today ? null : date,
        keyword: keyword,
      ),
    );
  }

  @override
  int? get facilityId => filter.facilityId;

  @override
  void setFacility(int? id) => setFilter(filter.copyWith(facilityId: () => id));

  @override
  void onFilterChanged(GuestFilter filter) => _memory.save(_user.id, filter);

  @override
  GuestFilter resolveQuery() =>
      filter.copyWith(date: () => filter.date ?? today);

  @override
  Future<OrderPage> fetchPage(
    GuestFilter query, {
    required int page,
    required int size,
  }) => _repository.stays(query, query.date!, page: page, size: size);

  @override
  Object idOf(OrderSummary item) => item.code;

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();
}

/// Đọc lại quyền của người đang dùng từ máy chủ.
typedef ReloadPermissions = Future<Set<String>> Function();

/// Máy chủ bản cũ chỉ đòi `booking.view` nên không trả 403 khi
/// `guest.contact_view` bị rút: app phải hỏi lại quyền trước mỗi lần đọc danh bạ. Không hỏi được thì
/// cũng không đọc.
Future<Set<String>> _requireCustomerAccess(ReloadPermissions reload) async {
  final permissions = await reload();
  if (!canViewCustomers(permissions)) {
    throw const ApiException(
      status: 403,
      code: 'FORBIDDEN',
      message: 'Bạn không có quyền xem danh bạ khách.',
    );
  }
  return permissions;
}

/// Danh bạ khách, lọc bằng từ khoá.
class CustomersController extends PagedController<String, Customer> {
  CustomersController({
    required this._repository,
    required this._user,
    required this._reloadPermissions,
    super.now = DateTime.now,
  }) : super(filter: '');

  final GuestRepository _repository;
  final CurrentUser _user;
  final ReloadPermissions _reloadPermissions;

  @override
  bool get allowed => canViewCustomers(_user.permissions);

  @override
  Future<CustomerPage> fetchPage(
    String query, {
    required int page,
    required int size,
  }) async {
    final started = sequence;
    await _requireCustomerAccess(_reloadPermissions);
    // Đã rời màn hay đổi từ khoá thì đừng gửi từ khoá cũ đi nữa
    if (disposed || started != sequence) {
      throw const ApiException.sessionChanged();
    }
    return _repository.customers(query, page: page, size: size);
  }

  @override
  Object idOf(Customer item) => item.id;

  // Khách không thuộc cơ sở nào
  @override
  int? get facilityId => null;
  @override
  void setFacility(int? id) {}
  @override
  Future<List<Facility>> fetchFacilities() async => const [];
}

/// Lịch sử đặt của một khách.
class CustomerHistoryController
    extends AutoRefreshController<int, CustomerStays> {
  CustomerHistoryController({
    required this._repository,
    required this._user,
    required this._customerId,
    required this._reloadPermissions,
    super.now = DateTime.now,
  });

  final GuestRepository _repository;
  final CurrentUser _user;
  final int _customerId;
  final ReloadPermissions _reloadPermissions;

  CustomerStays? _history;
  CustomerStays? get history => _history;

  @override
  bool get allowed => canViewCustomers(_user.permissions);

  @override
  bool get polls => false;

  @override
  int resolveQuery() => _customerId;

  @override
  Future<CustomerStays> fetch(int query) async {
    final started = sequence;
    final permissions = await _requireCustomerAccess(_reloadPermissions);
    if (disposed || started != sequence) {
      throw const ApiException.sessionChanged();
    }
    return _repository.history(query, money: OrderAccess.of(permissions).money);
  }

  @override
  bool get hasData => _history != null;

  @override
  void setData(int query, CustomerStays result) => _history = result;

  @override
  void clearData() => _history = null;

  // Máy chủ đã trả tên cơ sở
  @override
  int? get facilityId => null;
  @override
  void setFacility(int? id) {}
  @override
  Future<List<Facility>> fetchFacilities() async => const [];
}
