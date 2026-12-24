import '../../../core/auto_refresh_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../../orders/data/order.dart';
import '../data/room_calendar.dart';
import '../data/room_calendar_repository.dart';
import 'day_plan.dart';

enum RoomDayFilter {
  all('Tất cả'),
  attention('Cần xử lý'),
  occupied('Có khách'),
  freeAllDay('Trống cả ngày');

  const RoomDayFilter(this.label);

  final String label;

  bool matches(RoomDay day) => switch (this) {
    all => true,
    attention => day.issue != null,
    occupied => day.occupied,
    freeAllDay => day.freeAllDay,
  };
}

/// [date] null là tự theo hôm nay.
typedef RoomCalendarFilter = ({
  DateTime? date,
  int? facilityId,
  RoomDayFilter show,
});

/// Nhớ bộ lọc của một người trong lúc app còn chạy.
class RoomCalendarMemory {
  int? _userId;
  RoomCalendarFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  RoomCalendarFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, RoomCalendarFilter filter) {
    _userId = userId;
    _filter = filter;
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}

typedef RoomCalendarQuery = ({DateTime date, int? facilityId});

/// Tải và giữ lịch phòng một ngày.
class RoomCalendarController
    extends AutoRefreshController<RoomCalendarQuery, RoomCalendar> {
  RoomCalendarController({
    required this._repository,
    required this._fetchFacilities,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) : _access = OrderAccess.of(_user.permissions),
       _filter =
           _memory.read(_user.id) ??
           (date: null, facilityId: null, show: RoomDayFilter.all);

  static final firstDate = DateTime.utc(2020);
  static final lastDate = DateTime.utc(2100, 12, 31);

  final RoomCalendarRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final CurrentUser _user;
  final RoomCalendarMemory _memory;
  final OrderAccess _access;

  RoomCalendarFilter _filter;
  RoomCalendar? _calendar;

  /// Lịch đang hiện, null khi chưa có.
  RoomCalendar? get calendar => _calendar;

  @override
  bool get allowed => _user.permissions.contains('booking.view');

  DateTime get today => vietnamToday(now());

  /// Ngày đang hiện.
  DateTime get date => (query ?? resolveQuery()).date;
  RoomDayFilter get show => _filter.show;

  @override
  int? get facilityId => _filter.facilityId;

  /// Mép ngày của dữ liệu đang hiện.
  ({DateTime from, DateTime to})? get period {
    final calendar = _calendar;
    return calendar == null ? null : (from: calendar.from, to: calendar.to);
  }

  /// Tính lại theo giờ hiện tại mỗi lần dựng. Null khi chưa có dữ liệu.
  List<FacilityDay>? get plan {
    final calendar = _calendar;
    return calendar == null ? null : buildDayPlan(calendar, now());
  }

  void setDate(DateTime date) {
    if (date.isBefore(firstDate) || date.isAfter(lastDate)) return;
    final chosen = date == today ? null : date;
    // Vừa qua nửa đêm mà chọn đúng ngày cũ đang hiện thì vẫn phải ghi nhớ
    if (chosen == _filter.date && date == this.date) return;
    _apply((date: chosen, facilityId: _filter.facilityId, show: _filter.show));
    load();
  }

  @override
  void setFacility(int? id) {
    if (id == _filter.facilityId || disposed) return;
    _apply((date: _filter.date, facilityId: id, show: _filter.show));
    load();
  }

  void setShow(RoomDayFilter show) {
    if (show == _filter.show) return;
    _apply((date: _filter.date, facilityId: _filter.facilityId, show: show));
    notifyListeners();
  }

  void _apply(RoomCalendarFilter filter) {
    _filter = filter;
    _memory.save(_user.id, filter);
  }

  @override
  RoomCalendarQuery resolveQuery() =>
      (date: _filter.date ?? today, facilityId: _filter.facilityId);

  @override
  void onQueryChanged() => reset();

  /// Lần tải trước còn treo thì việc cần xử lý vẫn phải theo giờ.
  @override
  void onTick() => notifyListeners();

  @override
  Future<RoomCalendar> fetch(RoomCalendarQuery query) =>
      _repository.day(query.date, _access, facilityId: query.facilityId);

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _calendar != null;

  @override
  void setData(RoomCalendarQuery query, RoomCalendar result) =>
      _calendar = result;

  @override
  void clearData() => _calendar = null;
}
