import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import 'report.dart';

/// Khoảng ngày Việt Nam, tính cả hai đầu. [facilityId] null là mọi cơ sở.
typedef ReportRange = ({DateTime from, DateTime to, int? facilityId});

abstract interface class ReportRepository {
  /// [sameWeekday] thì so với cùng thứ tuần trước, không thì so với khoảng liền
  /// trước cùng độ dài.
  Future<OverviewReport> overview(
    ReportRange range, {
    required bool sameWeekday,
  });
  Future<CollectionReport> collections(
    ReportRange range,
    CollectionGroup group,
  );
  Future<OccupancyReport> occupancy(ReportRange range);

  /// Theo ngày trả phòng.
  Future<DebtReport> debts(ReportRange range, ReportAccess access);
}

class HttpReportRepository implements ReportRepository {
  const HttpReportRepository(this._api);

  final ApiClient _api;

  @override
  Future<OverviewReport> overview(
    ReportRange range, {
    required bool sameWeekday,
  }) async => OverviewReport.fromJson(
    await _get('overview', range, {
      'compare': sameWeekday ? 'WEEK' : 'PREVIOUS',
    }),
  );

  @override
  Future<CollectionReport> collections(
    ReportRange range,
    CollectionGroup group,
  ) async => CollectionReport.fromJson(
    await _get('collections', range, {'groupBy': group.wire}),
  );

  @override
  Future<OccupancyReport> occupancy(ReportRange range) async =>
      OccupancyReport.fromJson(await _get('occupancy', range, const {}));

  @override
  Future<DebtReport> debts(ReportRange range, ReportAccess access) async =>
      DebtReport.fromJson(
        await _get('debts', range, const {'dateType': 'CHECK_OUT'}),
        access,
      );

  Future<JsonObject> _get(
    String name,
    ReportRange range,
    Map<String, String> query,
  ) async => JsonObject.of(
    await _api.get(
      '/api/reports/$name',
      query: {
        'from': isoDate(range.from),
        'to': isoDate(range.to),
        if (range.facilityId != null) 'facilityId': '${range.facilityId}',
        ...query,
      },
    ),
  );
}
