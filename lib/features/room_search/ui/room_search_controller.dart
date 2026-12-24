import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_error.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../housekeeping/data/housekeeping_room.dart';
import '../data/room_search.dart';
import '../data/room_search_repository.dart';
import 'room_search_form.dart';

/// Phòng trống của một cơ sở, phòng chưa dọn xếp sau.
typedef RoomGroup = ({int facilityId, String name, List<AvailableRoom> rooms});

/// Hai bước: nhập điều kiện, rồi xem kết quả. Đang xem kết quả thì không đổi
/// được điều kiện, nên kết quả luôn khớp với điều kiện đang hiện.
///
/// Mỗi lần tìm có số thứ tự: chỉ lần sau cùng được đổi trạng thái.
class RoomSearchController extends ChangeNotifier {
  RoomSearchController({
    required this._repository,
    required this._schedules,
    required this._user,
    required this._memory,
    this._now = DateTime.now,
  }) {
    final remembered = _memory.read(_user.id);
    _form = remembered.form;
    _showingResults = remembered.showingResults;
  }

  final RoomSearchRepository _repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository _schedules;
  final CurrentUser _user;
  final RoomSearchMemory _memory;
  final DateTime Function() _now;

  late RoomSearchForm _form;
  late bool _showingResults;

  /// Đã bấm Tìm khi còn thiếu giờ.
  bool _submitted = false;
  List<RoomGroup>? _groups;
  DateTime? _loadedAt;
  Object? _error;
  bool _refreshFailed = false;
  List<Facility>? _facilities;
  bool _facilitiesLoading = false;

  int _sequence = 0;

  /// Khác null khi lần tìm sau cùng chưa xong.
  Completer<void>? _pending;
  bool _disposed = false;

  bool get allowed => _user.permissions.contains('booking.view');
  bool get canSeeMoney => _user.permissions.contains('money.view');

  RoomSearchForm get form => _form;
  bool get showingResults => _showingResults;
  DateTime get today => vietnamToday(_now());

  String? get checkInError =>
      _submitted && _form.checkIn == null ? 'Hãy chọn giờ nhận' : null;
  String? get checkOutError => _submitted && _form.checkOut == null
      ? 'Hãy chọn giờ trả'
      : _form.rangeError;

  /// Null khi chưa có kết quả.
  List<RoomGroup>? get groups => _groups;

  /// Lúc tải của kết quả đang hiện.
  DateTime? get loadedAt => _loadedAt;

  /// Như [loadedAt], chỉ khác null khi lần tải lại sau đó bị lỗi.
  DateTime? get staleSince => _refreshFailed ? _loadedAt : null;

  /// Câu lỗi khi không có gì để hiện.
  String? get error {
    final error = _error;
    return error == null ? null : errorMessage(error);
  }

  List<Facility> get activeFacilities => [
    for (final f in _facilities ?? const <Facility>[])
      if (f.active) f,
  ];

  /// Chưa tải được cơ sở mà đang lọc theo cơ sở cũ thì vẫn hiện để bỏ lọc được.
  bool get showFacilityPicker => _facilities == null
      ? _form.facilityId != null
      : activeFacilities.length > 1;

  String facilityName(int id) {
    for (final f in _facilities ?? const <Facility>[]) {
      if (f.id == id) return f.name;
    }
    return 'Cơ sở $id';
  }

  /// Cơ sở nằm trong phạm vi tìm mà không còn phòng nào.
  List<String> get fullFacilities {
    final groups = _groups;
    if (groups == null) return const [];
    final selected = _form.facilityId;
    return [
      for (final f in activeFacilities)
        if ((selected == null || selected == f.id) &&
            !groups.any((g) => g.facilityId == f.id))
          f.name,
    ];
  }

  void setCheckIn(DateTime value) => _change(_form.copyWith(checkIn: value));
  void setCheckOut(DateTime value) => _change(_form.copyWith(checkOut: value));

  void setGuests(int value) {
    if (value < RoomSearchForm.minGuests || value > RoomSearchForm.maxGuests) {
      return;
    }
    _change(_form.copyWith(guests: value));
  }

  void setFacility(int? id) => _change(_form.copyWith(facilityId: () => id));

  void _change(RoomSearchForm form) {
    if (_showingResults || _disposed) return;
    _form = form;
    _save();
    notifyListeners();
  }

  void _save() =>
      _memory.save(_user.id, _form, showingResults: _showingResults);

  /// Mở màn: lấy danh sách cơ sở, trước đó đang xem kết quả thì tìm lại.
  void open() {
    if (!allowed || _disposed) return;
    if (_showingResults) {
      _load();
    } else {
      unawaited(_loadFacilities());
    }
  }

  void search() {
    if (_showingResults || !allowed) return;
    _submitted = true;
    if (_form.query == null) {
      notifyListeners();
      return;
    }
    _showingResults = true;
    _save();
    _load();
  }

  /// Quay lại phần nhập, bỏ kết quả và lần tìm đang chạy.
  void edit() {
    if (!_showingResults) return;
    _showingResults = false;
    _submitted = false;
    _sequence++;
    _finishPending();
    _clearData();
    _save();
    notifyListeners();
  }

  /// "Thử lại" ở trạng thái lỗi: hiện lại khung chờ.
  void retry() {
    _error = null;
    _load();
  }

  /// Kéo xuống hoặc app trở lại. Đang tìm thì chờ chung, không gọi chồng.
  Future<void> refresh() => _pending?.future ?? _load();

  /// Tìm lại ngay, bỏ lần gọi còn treo từ trước khi app bị che.
  void loadNow() => _load();

  Future<void> _load() {
    final query = _form.query;
    if (!allowed || _disposed || !_showingResults || query == null) {
      return Future.value();
    }
    final sequence = ++_sequence;
    _finishPending();
    final done = _pending = Completer<void>();
    notifyListeners();
    unawaited(_fetch(query, sequence));
    unawaited(_loadFacilities());
    return done.future;
  }

  Future<void> _fetch(RoomSearchQuery query, int sequence) async {
    List<AvailableRoom>? result;
    Object? failure;
    try {
      result = await _repository.search(query);
    } catch (e) {
      failure = e;
    }
    if (_disposed || sequence != _sequence) return;

    if (result != null) {
      _groups = _groupByFacility(result);
      _loadedAt = _now();
      _error = null;
      _refreshFailed = false;
    } else if (failure is ApiException && failure.code == 'SESSION_CHANGED') {
      // Phiên đã đổi, router sẽ chuyển màn
    } else if (_groups != null &&
        !(failure is ApiException && failure.status == 403)) {
      _refreshFailed = true;
    } else {
      // 403 khi tải lại: quyền vừa bị rút, không giữ dữ liệu trên màn
      _clearData();
      _error = failure;
    }
    _finishPending();
    notifyListeners();
  }

  static List<RoomGroup> _groupByFacility(List<AvailableRoom> rooms) {
    final byFacility = <int, List<AvailableRoom>>{};
    for (final room in rooms) {
      byFacility.putIfAbsent(room.facilityId, () => []).add(room);
    }
    return [
      for (final MapEntry(key: id, value: list) in byFacility.entries)
        (
          facilityId: id,
          name: list.first.facilityName,
          rooms: [
            for (final status in const [
              HousekeepingStatus.clean,
              HousekeepingStatus.dirty,
            ])
              ...list.where((r) => r.status == status),
          ],
        ),
    ];
  }

  void _finishPending() {
    _pending?.complete();
    _pending = null;
  }

  void _clearData() {
    _groups = null;
    _loadedAt = null;
    _refreshFailed = false;
    _error = null;
  }

  /// Lỗi thì bỏ qua, lần tìm kế tiếp sẽ thử lại.
  Future<void> _loadFacilities() async {
    if (_facilities != null || _facilitiesLoading) return;
    _facilitiesLoading = true;
    try {
      final facilities = await _schedules.facilities();
      if (_disposed) return;
      _facilities = facilities;
      _dropUnusableFacility();
      notifyListeners();
    } catch (_) {
      // Chưa lọc được theo cơ sở; tên cơ sở trong kết quả đã có sẵn
    } finally {
      _facilitiesLoading = false;
    }
  }

  /// Cơ sở nhớ từ trước đã ngừng dùng, hoặc chỉ còn một cơ sở nên nút lọc
  /// không hiện: bỏ lọc, đang xem kết quả thì tìm lại.
  void _dropUnusableFacility() {
    final selected = _form.facilityId;
    if (selected == null) return;
    final active = activeFacilities;
    if (active.length > 1 && active.any((f) => f.id == selected)) return;
    _form = _form.copyWith(facilityId: () => null);
    _save();
    if (_showingResults) {
      _clearData();
      _load();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _finishPending();
    super.dispose();
  }
}
