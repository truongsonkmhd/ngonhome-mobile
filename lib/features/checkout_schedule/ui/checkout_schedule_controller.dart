import '../../../core/auto_refresh_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../data/checkout_schedule.dart';
import '../data/checkout_schedule_repository.dart';
import 'checkout_schedule_filter.dart';

/// Tải và giữ lịch out.
class CheckoutScheduleController
    extends AutoRefreshController<CheckoutScheduleQuery, CheckoutSchedule> {
  CheckoutScheduleController({
    required this._repository,
    required this._user,
    required this._memory,
    super.now = DateTime.now,
  }) {
    _filter = _memory.read(_user.id) ?? CheckoutScheduleFilter();
    _initial = resolveQuery();
  }

  static const refreshInterval = AutoRefreshController.refreshInterval;

  /// Giới hạn chọn ngày.
  static final firstDate = DateTime.utc(2020);
  static final lastDate = DateTime.utc(2100, 12, 31);

  final CheckoutScheduleRepository _repository;
  final CurrentUser _user;
  final CheckoutScheduleFilterMemory _memory;

  late CheckoutScheduleFilter _filter;

  /// Trước lần tải đầu, hoặc khi không có quyền.
  late final CheckoutScheduleQuery _initial;
  CheckoutSchedule? _schedule;

  CheckoutScheduleQuery get _shown => query ?? _initial;

  @override
  bool get allowed =>
      _user.permissions.contains('checkout_schedule.view_short');

  bool get canViewFull =>
      allowed && _user.permissions.contains('checkout_schedule.view_full');

  /// Ngày đang hiện, đã tính ra từ "hôm nay".
  DateTime get date => _shown.date;
  DateTime get today => vietnamToday(now());
  CheckoutFrame get frame => _filter.frame;

  /// Đang tự theo ca đêm bắt đầu từ hôm qua. Ngày này người dùng tự chọn thì
  /// không tính, vì sẽ không tự sang đêm mới.
  bool get isOngoingNight =>
      _filter.date == null &&
      date != today &&
      date == _filter.frame.currentDate(now());

  CheckoutScheduleView get view => _shown.view;
  @override
  int? get facilityId => _filter.facilityId;

  CheckoutSchedule? get schedule => _schedule;

  void setDate(DateTime date) {
    if (date.isBefore(firstDate) || date.isAfter(lastDate)) return;
    // Sau 0 giờ, "hôm nay" của khung đêm còn là hôm qua: chọn ngày nào cũng
    // phải ghi nhớ, không thì ngày vừa chọn bị đổi
    final followsToday =
        date == today && date == _filter.frame.currentDate(now());
    final chosen = followsToday ? null : date;
    // Vừa qua nửa đêm mà chọn đúng ngày cũ đang hiện thì vẫn phải ghi nhớ
    if (chosen == _filter.date && date == _shown.date) return;
    _apply(date: () => chosen);
  }

  void stepDay(int days) => setDate(
    DateTime.utc(_shown.date.year, _shown.date.month, _shown.date.day + days),
  );

  void setFrame(CheckoutFrame frame) {
    if (frame != _filter.frame) _apply(frame: frame);
  }

  void setView(CheckoutScheduleView view) {
    if (canViewFull && view != _shown.view) _apply(view: view);
  }

  @override
  void setFacility(int? id) {
    if (id != _filter.facilityId) _apply(facilityId: () => id);
  }

  void _apply({
    DateTime? Function()? date,
    CheckoutFrame? frame,
    CheckoutScheduleView? view,
    int? Function()? facilityId,
  }) {
    _filter = CheckoutScheduleFilter(
      date: date == null ? _filter.date : date(),
      frame: frame ?? _filter.frame,
      view: view ?? _filter.view,
      facilityId: facilityId == null ? _filter.facilityId : facilityId(),
    );
    _memory.save(_user.id, _filter);
    load();
  }

  @override
  CheckoutScheduleQuery resolveQuery() => CheckoutScheduleQuery(
    date: _filter.date ?? _filter.frame.currentDate(now()),
    fromTime: _filter.frame.from,
    toTime: _filter.frame.to,
    view: canViewFull
        ? _filter.view ?? CheckoutScheduleView.full
        : CheckoutScheduleView.short,
    facilityId: _filter.facilityId,
  );

  @override
  void onQueryChanged() => reset();

  @override
  Future<CheckoutSchedule> fetch(CheckoutScheduleQuery query) =>
      _repository.get(query);

  @override
  Future<List<Facility>> fetchFacilities() => _repository.facilities();

  @override
  bool get hasData => _schedule != null;

  @override
  void setData(CheckoutScheduleQuery query, CheckoutSchedule result) =>
      _schedule = result;

  @override
  void clearData() => _schedule = null;
}
