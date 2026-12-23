import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_error.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../data/checkout_schedule.dart';
import '../data/checkout_schedule_repository.dart';
import 'checkout_schedule_filter.dart';

/// Tải và giữ lịch out. Mỗi lần gọi có số thứ tự: chỉ lần gọi sau cùng được
/// đổi trạng thái, kết quả lẫn lỗi về muộn đều bị bỏ.
class CheckoutScheduleController extends ChangeNotifier {
  CheckoutScheduleController({
    required this._repository,
    required this._user,
    required this._memory,
    this._now = DateTime.now,
  }) {
    _filter = _memory.read(_user.id) ?? CheckoutScheduleFilter();
    _query = _resolveQuery();
  }

  static const refreshInterval = Duration(seconds: 30);

  /// Giới hạn chọn ngày.
  static final firstDate = DateTime.utc(2020);
  static final lastDate = DateTime.utc(2100, 12, 31);

  final CheckoutScheduleRepository _repository;
  final CurrentUser _user;
  final CheckoutScheduleFilterMemory _memory;
  final DateTime Function() _now;

  late CheckoutScheduleFilter _filter;
  late CheckoutScheduleQuery _query;
  CheckoutSchedule? _schedule;
  DateTime? _loadedAt;
  Object? _error;
  bool _refreshFailed = false;
  List<Facility>? _facilities;
  bool _facilitiesLoading = false;

  int _sequence = 0;

  /// Khác null khi lần gọi sau cùng chưa xong.
  Completer<void>? _pending;
  Timer? _timer;
  bool _autoRefresh = false;
  bool _disposed = false;

  bool get allowed =>
      _user.permissions.contains('checkout_schedule.view_short');

  bool get canViewFull =>
      allowed && _user.permissions.contains('checkout_schedule.view_full');

  /// Ngày đang hiện, đã tính ra từ "hôm nay".
  DateTime get date => _query.date;
  DateTime get today => vietnamToday(_now());
  CheckoutFrame get frame => _filter.frame;

  /// Đang tự theo ca đêm bắt đầu từ hôm qua. Ngày này người dùng tự chọn thì
  /// không tính, vì sẽ không tự sang đêm mới.
  bool get isOngoingNight =>
      _filter.date == null &&
      date != today &&
      date == _filter.frame.currentDate(_now());

  CheckoutScheduleView get view => _query.view;
  int? get facilityId => _filter.facilityId;

  CheckoutSchedule? get schedule => _schedule;

  /// Câu lỗi khi không có gì để hiện.
  String? get error {
    final error = _error;
    return error == null ? null : errorMessage(error);
  }

  /// Lúc tải của dữ liệu đang hiện, khi lần tải lại sau đó bị lỗi.
  DateTime? get staleSince => _refreshFailed ? _loadedAt : null;

  List<Facility> get activeFacilities => [
    for (final f in _facilities ?? const <Facility>[])
      if (f.active) f,
  ];

  /// Chưa tải được cơ sở mà đang lọc theo cơ sở cũ thì vẫn hiện để bỏ lọc được.
  bool get showFacilityPicker => _facilities == null
      ? _filter.facilityId != null
      : activeFacilities.length > 1;

  String facilityName(int id) => knownFacilityName(id) ?? 'Cơ sở $id';

  /// Null khi chưa có tên.
  String? knownFacilityName(int id) {
    for (final f in _facilities ?? const <Facility>[]) {
      if (f.id == id) return f.name;
    }
    return null;
  }

  void setDate(DateTime date) {
    if (date.isBefore(firstDate) || date.isAfter(lastDate)) return;
    // Sau 0 giờ, "hôm nay" của khung đêm còn là hôm qua: chọn ngày nào cũng
    // phải ghi nhớ, không thì ngày vừa chọn bị đổi
    final followsToday =
        date == today && date == _filter.frame.currentDate(_now());
    final chosen = followsToday ? null : date;
    // Vừa qua nửa đêm mà chọn đúng ngày cũ đang hiện thì vẫn phải ghi nhớ
    if (chosen == _filter.date && date == _query.date) return;
    _apply(date: () => chosen);
  }

  void stepDay(int days) => setDate(
    DateTime.utc(_query.date.year, _query.date.month, _query.date.day + days),
  );

  void setFrame(CheckoutFrame frame) {
    if (frame != _filter.frame) _apply(frame: frame);
  }

  void setView(CheckoutScheduleView view) {
    if (canViewFull && view != _query.view) _apply(view: view);
  }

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
    _load();
  }

  /// Bật khi app đang mở trước mặt, tắt khi không.
  void setAutoRefresh(bool enabled) {
    if (enabled == _autoRefresh || _disposed) return;
    _autoRefresh = enabled;
    _restartTimer();
  }

  /// Dữ liệu đã quá một chu kỳ tự tải.
  bool get isDue {
    final loadedAt = _loadedAt;
    return loadedAt == null || _now().difference(loadedAt) >= refreshInterval;
  }

  /// Mở màn hoặc app trở lại: tải ngay, bỏ lần gọi còn treo từ trước.
  void loadNow() => _load();

  /// "Thử lại" ở trạng thái lỗi: hiện lại khung chờ.
  void retry() {
    _error = null;
    _load();
  }

  /// Kéo xuống. Đang có lần gọi cùng bộ lọc thì chờ chung, không gọi chồng.
  Future<void> refresh() {
    final pending = _pending;
    if (pending != null && _resolveQuery() == _query) return pending.future;
    return _load();
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = _autoRefresh && allowed
        ? Timer.periodic(refreshInterval, (_) => refresh())
        : null;
  }

  CheckoutScheduleQuery _resolveQuery() => CheckoutScheduleQuery(
    date: _filter.date ?? _filter.frame.currentDate(_now()),
    fromTime: _filter.frame.from,
    toTime: _filter.frame.to,
    view: canViewFull
        ? _filter.view ?? CheckoutScheduleView.full
        : CheckoutScheduleView.short,
    facilityId: _filter.facilityId,
  );

  Future<void> _load() {
    if (!allowed || _disposed) return Future.value();
    final query = _resolveQuery();
    if (query != _query) {
      _query = query;
      _clearData();
      _error = null;
    }
    final sequence = ++_sequence;
    _pending?.complete();
    final done = _pending = Completer<void>();
    _restartTimer();
    notifyListeners();
    unawaited(_fetch(query, sequence));
    unawaited(_loadFacilities());
    return done.future;
  }

  Future<void> _fetch(CheckoutScheduleQuery query, int sequence) async {
    CheckoutSchedule? result;
    Object? failure;
    try {
      result = await _repository.get(query);
    } catch (e) {
      failure = e;
    }
    if (_disposed || sequence != _sequence) return;

    if (result != null) {
      _schedule = result;
      _loadedAt = _now();
      _error = null;
      _refreshFailed = false;
    } else if (failure is ApiException && failure.code == 'SESSION_CHANGED') {
      // Phiên đã đổi, router sẽ chuyển màn
    } else if (_schedule != null &&
        !(failure is ApiException && failure.status == 403)) {
      _refreshFailed = true;
    } else {
      // 403 khi tải lại: quyền vừa bị rút, không giữ dữ liệu trên màn
      _clearData();
      _error = failure;
    }
    _pending?.complete();
    _pending = null;
    notifyListeners();
  }

  void _clearData() {
    _schedule = null;
    _loadedAt = null;
    _refreshFailed = false;
  }

  /// Lỗi thì bỏ qua, lần tải lịch kế tiếp sẽ thử lại.
  Future<void> _loadFacilities() async {
    if (_facilities != null || _facilitiesLoading) return;
    _facilitiesLoading = true;
    try {
      final facilities = await _repository.facilities();
      if (_disposed) return;
      _facilities = facilities;
      final selected = _filter.facilityId;
      final active = activeFacilities;
      if (selected != null &&
          (active.length <= 1 || !active.any((f) => f.id == selected))) {
        setFacility(null);
      } else {
        notifyListeners();
      }
    } catch (_) {
      // Tên cơ sở tạm hiện theo số
    } finally {
      _facilitiesLoading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _pending?.complete();
    _pending = null;
    super.dispose();
  }
}
