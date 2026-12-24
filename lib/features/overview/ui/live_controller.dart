import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_error.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';

/// Nhớ cơ sở đang lọc của một người trong lúc app còn chạy. Tổng quan và Cảnh
/// báo dùng chung, như web.
class OverviewFacilityMemory {
  int? _userId;
  int? _facilityId;

  /// Người khác hỏi thì xoá luôn lựa chọn của người trước.
  int? read(int userId) {
    if (_userId != userId) clear();
    return _facilityId;
  }

  void save(int userId, int? facilityId) {
    _userId = userId;
    _facilityId = facilityId;
  }

  void clear() {
    _userId = null;
    _facilityId = null;
  }
}

/// Dữ liệu chỉ đọc lọc theo cơ sở, tự tải lại mỗi 30 giây. Chỉ lần tải sau cùng
/// được đổi trạng thái.
class LiveController<T extends Object> extends ChangeNotifier {
  LiveController({
    required this._fetchData,
    required this._fetchFacilities,
    required this._userId,
    required this._memory,
    this._now = DateTime.now,
  }) : _facilityId = _memory.read(_userId);

  static const refreshInterval = Duration(seconds: 30);

  final Future<T> Function(int? facilityId) _fetchData;
  final Future<List<Facility>> Function() _fetchFacilities;
  final int _userId;
  final OverviewFacilityMemory _memory;
  final DateTime Function() _now;

  int? _facilityId;
  T? _data;
  DateTime? _loadedAt;
  Object? _error;
  bool _refreshFailed = false;
  List<Facility>? _facilities;
  bool _facilitiesLoading = false;

  int _sequence = 0;

  /// Khác null khi lần tải sau cùng chưa xong.
  Completer<void>? _pending;
  Timer? _timer;
  bool _autoRefresh = false;
  bool _disposed = false;

  int? get facilityId => _facilityId;
  T? get data => _data;

  /// Lúc tải của [data].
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
  bool get showFacilityPicker =>
      _facilities == null ? _facilityId != null : activeFacilities.length > 1;

  String facilityName(int id) {
    for (final f in _facilities ?? const <Facility>[]) {
      if (f.id == id) return f.name;
    }
    return 'Cơ sở $id';
  }

  void setFacility(int? id) {
    if (id == _facilityId || _disposed) return;
    _facilityId = id;
    _memory.save(_userId, id);
    _clearData();
    _error = null;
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

  /// Kéo xuống hoặc tới kỳ. Đang tải thì chờ chung, không gọi chồng.
  Future<void> refresh() => _pending?.future ?? _load();

  void _restartTimer() {
    _timer?.cancel();
    _timer = _autoRefresh
        ? Timer.periodic(refreshInterval, (_) => refresh())
        : null;
  }

  Future<void> _load() {
    if (_disposed) return Future.value();
    final sequence = ++_sequence;
    _finishPending();
    final done = _pending = Completer<void>();
    _restartTimer();
    notifyListeners();
    unawaited(_fetch(sequence));
    unawaited(_loadFacilities());
    return done.future;
  }

  Future<void> _fetch(int sequence) async {
    T? result;
    Object? failure;
    try {
      result = await _fetchData(_facilityId);
    } catch (e) {
      failure = e;
    }
    if (_disposed || sequence != _sequence) return;

    if (result != null) {
      _data = result;
      _loadedAt = _now();
      _error = null;
      _refreshFailed = false;
    } else if (failure is ApiException && failure.code == 'SESSION_CHANGED') {
      // Phiên đã đổi, router sẽ chuyển màn
    } else if (_data != null &&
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

  void _clearData() {
    _data = null;
    _loadedAt = null;
    _refreshFailed = false;
  }

  void _finishPending() {
    _pending?.complete();
    _pending = null;
  }

  /// Lỗi thì bỏ qua, lần tải kế tiếp sẽ thử lại.
  Future<void> _loadFacilities() async {
    if (_facilities != null || _facilitiesLoading) return;
    _facilitiesLoading = true;
    try {
      final facilities = await _fetchFacilities();
      if (_disposed) return;
      _facilities = facilities;
      final selected = _facilityId;
      final active = activeFacilities;
      if (selected != null &&
          (active.length <= 1 || !active.any((f) => f.id == selected))) {
        setFacility(null);
      } else {
        notifyListeners();
      }
    } catch (_) {
      // Chưa lọc được theo cơ sở
    } finally {
      _facilitiesLoading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _finishPending();
    super.dispose();
  }
}
