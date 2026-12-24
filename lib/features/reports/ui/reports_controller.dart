import '../../../core/api/api_error.dart';
import '../../../core/auto_refresh_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule.dart';
import '../data/report.dart';
import '../data/report_repository.dart';

/// Các báo cáo của app. Tên và kỳ mặc định như web.
enum ReportSection {
  overview('Tổng quan', ReportPeriod.last30Days),
  collections('Doanh thu', ReportPeriod.thisMonth),
  occupancy('Công suất', ReportPeriod.thisMonth),
  debts('Công nợ', ReportPeriod.thisMonth);

  const ReportSection(this.label, this.defaultPeriod);

  final String label;
  final ReportPeriod defaultPeriod;

  /// Công suất không có tiền nên chỉ cần `report.view`.
  bool visibleTo(ReportAccess access) =>
      access.view && (access.money || this == occupancy);
}

/// Sáu khoảng chọn nhanh của web.
enum ReportPeriod {
  today('Hôm nay'),
  yesterday('Hôm qua'),
  last7Days('7 ngày qua'),
  last30Days('30 ngày qua'),
  thisMonth('Tháng này'),
  lastMonth('Tháng trước');

  const ReportPeriod(this.label);

  final String label;

  bool get oneDay => this == today || this == yesterday;

  ({DateTime from, DateTime to}) rangeOn(DateTime today) {
    final DateTime(:year, :month, :day) = today;
    DateTime ago(int days) => DateTime.utc(year, month, day - days);
    return switch (this) {
      ReportPeriod.today => (from: today, to: today),
      yesterday => (from: ago(1), to: ago(1)),
      last7Days => (from: ago(6), to: today),
      last30Days => (from: ago(29), to: today),
      thisMonth => (from: DateTime.utc(year, month), to: today),
      lastMonth => (
        from: DateTime.utc(year, month - 1),
        to: DateTime.utc(year, month, 0),
      ),
    };
  }
}

/// [period] null là theo mặc định của từng báo cáo.
typedef ReportFilter = ({
  ReportSection section,
  ReportPeriod? period,
  CollectionGroup group,
  int? facilityId,
});

/// Nhớ bộ lọc báo cáo của một người trong lúc app còn chạy, không nhớ số liệu.
class ReportFilterMemory {
  int? _userId;
  ReportFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  ReportFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, ReportFilter filter) {
    _userId = userId;
    _filter = filter;
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}

typedef ReportQuery = ({
  ReportSection section,
  ReportRange range,
  bool sameWeekday,

  /// Null ở báo cáo không nhóm.
  CollectionGroup? group,
});

/// Tải báo cáo đang mở, mỗi lần một báo cáo. Không tự tải định kỳ, như web.
class ReportsController extends AutoRefreshController<ReportQuery, ReportData> {
  ReportsController({
    required this._repository,
    required this._fetchFacilities,
    required this._user,
    required this._memory,
    required this._reloadPermissions,
    super.now = DateTime.now,
  }) : _access = ReportAccess.of(_user.permissions),
       _filter =
           _memory.read(_user.id) ??
           (
             section: ReportSection.overview,
             period: null,
             group: CollectionGroup.day,
             facilityId: null,
           ) {
    final sections = this.sections;
    if (sections.isNotEmpty && !sections.contains(_filter.section)) {
      _filter = _with(section: sections.first);
    }
  }

  final ReportRepository _repository;
  final Future<List<Facility>> Function() _fetchFacilities;
  final CurrentUser _user;
  final ReportFilterMemory _memory;
  final Future<Set<String>> Function() _reloadPermissions;
  final ReportAccess _access;

  ReportFilter _filter;
  ReportData? _data;

  /// Các báo cáo người này được xem.
  List<ReportSection> get sections => [
    for (final s in ReportSection.values)
      if (s.visibleTo(_access)) s,
  ];

  @override
  bool get allowed => _access.view;

  @override
  bool get polls => false;

  ReportSection get section => _filter.section;
  ReportPeriod get period => _filter.period ?? section.defaultPeriod;
  CollectionGroup get group => _filter.group;
  ReportData? get data => _data;

  /// Khoảng ngày của số liệu đang hiện.
  ReportRange get range => (query ?? resolveQuery()).range;

  @override
  int? get facilityId => _filter.facilityId;

  void setSection(ReportSection section) => _apply(_with(section: section));

  void setPeriod(ReportPeriod period) => _apply((
    section: section,
    period: period,
    group: group,
    facilityId: facilityId,
  ));

  void setGroup(CollectionGroup group) => _apply((
    section: section,
    period: _filter.period,
    group: group,
    facilityId: facilityId,
  ));

  @override
  void setFacility(int? id) => _apply((
    section: section,
    period: _filter.period,
    group: group,
    facilityId: id,
  ));

  ReportFilter _with({required ReportSection section}) => (
    section: section,
    period: _filter.period,
    group: _filter.group,
    facilityId: _filter.facilityId,
  );

  void _apply(ReportFilter filter) {
    if (disposed) return;
    _filter = filter;
    _memory.save(_user.id, filter);
    // Như cũ thì thôi, trừ khi đã sang ngày mới
    if (resolveQuery() == query) {
      notifyListeners();
    } else {
      load();
    }
  }

  @override
  ReportQuery resolveQuery() {
    final (:from, :to) = period.rangeOn(vietnamToday(now()));
    return (
      section: section,
      range: (from: from, to: to, facilityId: facilityId),
      sameWeekday: section == ReportSection.overview && period.oneDay,
      group: section == ReportSection.collections ? group : null,
    );
  }

  @override
  void onQueryChanged() => reset();

  @override
  Future<ReportData> fetch(ReportQuery query) => switch (query.section) {
    ReportSection.overview => _repository.overview(
      query.range,
      sameWeekday: query.sameWeekday,
    ),
    ReportSection.collections => _repository.collections(
      query.range,
      query.group!,
    ),
    ReportSection.occupancy => _repository.occupancy(query.range),
    ReportSection.debts => _debts(query.range),
  };

  /// Máy chủ không trả 403 khi `booking.view` bị rút giữa phiên, nên đọc lại
  /// quyền trước khi lấy từng đơn. Không đọc được thì cũng không lấy.
  Future<DebtReport> _debts(ReportRange range) async {
    if (!_access.orders) return _repository.debts(range, _access);
    final started = sequence;
    final access = ReportAccess.of(await _reloadPermissions());
    if (disposed || started != sequence) {
      throw const ApiException.sessionChanged();
    }
    return _repository.debts(range, access);
  }

  @override
  Future<List<Facility>> fetchFacilities() => _fetchFacilities();

  @override
  bool get hasData => _data != null;

  @override
  void setData(ReportQuery query, ReportData result) => _data = result;

  @override
  void clearData() => _data = null;
}
