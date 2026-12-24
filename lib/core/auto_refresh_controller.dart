import 'dart:async';

import 'package:flutter/foundation.dart';

import '../features/checkout_schedule/data/checkout_schedule.dart';
import 'api/api_error.dart';

/// Khuôn chung của màn chỉ đọc có lọc theo cơ sở, tự tải lại mỗi 30 giây.
///
/// Mỗi lần tải có số thứ tự: chỉ lần sau cùng được đổi trạng thái, kết quả lẫn
/// lỗi về muộn đều bị bỏ. Lớp con giữ dữ liệu và bộ lọc.
abstract class AutoRefreshController<Q, T extends Object>
    extends ChangeNotifier {
  AutoRefreshController({required this._now});

  static const refreshInterval = Duration(seconds: 30);

  final DateTime Function() _now;

  Q? _query;
  DateTime? _loadedAt;
  Object? _error;

  /// Lỗi của lần tải lại sau cùng khi vẫn còn dữ liệu cũ.
  Object? _refreshError;
  List<Facility>? _facilities;
  bool _facilitiesLoading = false;

  int _sequence = 0;

  /// Số lần tải thành công.
  int _loads = 0;

  /// Khác null khi lần tải sau cùng chưa xong.
  Completer<void>? _pending;
  Timer? _timer;
  bool _autoRefresh = false;
  bool _disposed = false;

  // Lớp con cung cấp

  /// False thì không gọi máy chủ.
  bool get allowed => true;

  /// False thì chỉ tải khi mở màn, trở lại app hoặc kéo xuống.
  @protected
  bool get polls => true;

  @protected
  Q resolveQuery();

  @protected
  Future<T> fetch(Q query);

  @protected
  Future<List<Facility>> fetchFacilities();

  @protected
  bool get hasData;

  @protected
  void setData(Q query, T result);

  @protected
  void clearData();

  int? get facilityId;
  void setFacility(int? id);

  /// Sắp tải bằng câu hỏi khác lần trước.
  @protected
  void onQueryChanged() {}

  /// Tới kỳ tự tải, trước khi tải.
  @protected
  void onTick() {}

  // Dùng chung

  /// Câu hỏi của lần tải sau cùng.
  @protected
  Q? get query => _query;

  @protected
  DateTime now() => _now();

  @protected
  bool get disposed => _disposed;

  /// Đổi mỗi khi có lần tải mới.
  @protected
  int get sequence => _sequence;

  bool get loading => _pending != null;

  /// Lúc tải của dữ liệu đang hiện.
  DateTime? get loadedAt => _loadedAt;

  /// Như [loadedAt], chỉ khác null khi lần tải lại sau đó bị lỗi.
  DateTime? get staleSince => _refreshError == null ? null : _loadedAt;

  /// Câu lỗi khi không có gì để hiện.
  String? get error => _textOf(_error);

  /// Câu lỗi của lần tải sau cùng, dù còn dữ liệu cũ hay không.
  String? get lastError => _textOf(_error ?? _refreshError);

  static String? _textOf(Object? error) =>
      error == null ? null : errorMessage(error);

  List<Facility> get activeFacilities => [
    for (final f in _facilities ?? const <Facility>[])
      if (f.active) f,
  ];

  /// Chưa tải được cơ sở mà đang lọc theo cơ sở cũ thì vẫn hiện để bỏ lọc được.
  bool get showFacilityPicker =>
      _facilities == null ? facilityId != null : activeFacilities.length > 1;

  String facilityName(int id) => knownFacilityName(id) ?? 'Cơ sở $id';

  /// Null khi chưa có tên.
  String? knownFacilityName(int id) {
    for (final f in _facilities ?? const <Facility>[]) {
      if (f.id == id) return f.name;
    }
    return null;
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

  /// Mở màn hoặc app trở lại: tải ngay, bỏ lần tải còn treo từ trước.
  void loadNow() => load();

  /// Bỏ lần đang chạy, tải mới và chờ xong. False khi không lấy được bản mới.
  Future<bool> loadFresh() async {
    final before = _loads;
    await load();
    while (loading && !_disposed) {
      await refresh();
    }
    return !_disposed &&
        _loads != before &&
        _error == null &&
        _refreshError == null;
  }

  /// "Thử lại" ở trạng thái lỗi: hiện lại khung chờ.
  void retry() {
    _error = null;
    load();
  }

  /// Kéo xuống hoặc tới kỳ. Đang có lần tải cùng câu hỏi thì chờ chung, không
  /// gọi chồng.
  Future<void> refresh() {
    final pending = _pending;
    if (pending != null && resolveQuery() == _query) return pending.future;
    return load();
  }

  /// Bỏ dữ liệu và lỗi đang hiện.
  @protected
  void reset() {
    _forget();
    _error = null;
  }

  void _forget() {
    clearData();
    _loadedAt = null;
    _refreshError = null;
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = _autoRefresh && allowed && polls
        ? Timer.periodic(refreshInterval, (_) {
            onTick();
            refresh();
          })
        : null;
  }

  @protected
  Future<void> load() {
    if (!allowed || _disposed) return Future.value();
    final query = resolveQuery();
    if (query != _query) {
      _query = query;
      onQueryChanged();
    }
    final sequence = ++_sequence;
    _finishPending();
    final done = _pending = Completer<void>();
    _restartTimer();
    notifyListeners();
    unawaited(_fetch(query, sequence));
    unawaited(_loadFacilities());
    return done.future;
  }

  Future<void> _fetch(Q query, int sequence) async {
    T? result;
    Object? failure;
    try {
      result = await fetch(query);
    } catch (e) {
      failure = e;
    }
    if (_disposed || sequence != _sequence) return;

    if (result != null) {
      setData(query, result);
      _loadedAt = _now();
      _loads++;
      _error = null;
      _refreshError = null;
    } else if (failure is ApiException && failure.code == 'SESSION_CHANGED') {
      // Phiên đã đổi, router sẽ chuyển màn
    } else if (hasData && !(failure is ApiException && failure.status == 403)) {
      _refreshError = failure;
    } else {
      // 403 khi tải lại: quyền vừa bị rút, không giữ dữ liệu trên màn
      _forget();
      _error = failure;
    }
    _finishPending();
    notifyListeners();
  }

  void _finishPending() {
    _pending?.complete();
    _pending = null;
  }

  /// Lỗi thì bỏ qua, tên cơ sở tạm hiện theo số; lần tải kế tiếp sẽ thử lại.
  Future<void> _loadFacilities() async {
    if (_facilities != null || _facilitiesLoading) return;
    _facilitiesLoading = true;
    try {
      final facilities = await fetchFacilities();
      if (_disposed) return;
      _facilities = facilities;
      final selected = facilityId;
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
