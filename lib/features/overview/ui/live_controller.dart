import '../../../core/auto_refresh_controller.dart';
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

/// Dữ liệu chỉ đọc lọc theo cơ sở, tự tải lại mỗi 30 giây.
class LiveController<T extends Object> extends AutoRefreshController<int?, T> {
  LiveController({
    required this._fetchData,
    required this._fetchFacilities,
    required this._userId,
    required this._memory,
    super.now = DateTime.now,
  }) : _facilityId = _memory.read(_userId);

  static const refreshInterval = AutoRefreshController.refreshInterval;

  final Future<T> Function(int? facilityId) _fetchData;
  final Future<List<Facility>> Function() _fetchFacilities;
  final int _userId;
  final OverviewFacilityMemory _memory;

  int? _facilityId;
  T? _data;

  @override
  int? get facilityId => _facilityId;
  T? get data => _data;

  @override
  void setFacility(int? id) {
    if (id == _facilityId || disposed) return;
    _facilityId = id;
    _memory.save(_userId, id);
    reset();
    load();
  }

  @override
  int? resolveQuery() => _facilityId;

  @override
  Future<T> fetch(int? query) => _fetchData(query);

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _data != null;

  @override
  void setData(int? query, T result) => _data = result;

  @override
  void clearData() => _data = null;
}
