import 'dart:async';
import 'dart:convert';

import 'package:ngonhome_mobile/core/api/json_read.dart';
import 'package:ngonhome_mobile/features/reports/data/report.dart';
import 'package:ngonhome_mobile/features/reports/data/report_repository.dart';

Map<String, Object?> totalsJson({
  int revenue = 12000000,
  int orderCount = 20,
  Object occupancyRate = 45.5,
}) => {
  'revenue': revenue,
  'roomRevenue': 11000000,
  'serviceRevenue': 1000000,
  'orderCount': orderCount,
  'cancelledCount': 2,
  'cancelRate': 9.1,
  'soldHours': 100.5,
  'availableHours': 720,
  'occupancyRate': occupancyRate,
  'avgPerOrder': 550000,
  'revenuePerRoomDay': 366667,
  'nightsSold': 22,
  'avgPerNight': 500000,
};

Map<String, Object?> overviewJson() => {
  'from': '2026-11-24',
  'to': '2026-12-23',
  'previousFrom': '2026-10-25',
  'previousTo': '2026-11-23',
  'current': totalsJson(),
  // Số nguyên như JSON của máy chủ có thể trả
  'previous': totalsJson(revenue: 10000000, orderCount: 0, occupancyRate: 50),
  'days': <Object>[],
  'bySource': [
    {'id': 1, 'name': 'Nguồn A', 'revenue': 9000000, 'orderCount': 15},
    {'id': 2, 'name': 'Nguồn B', 'revenue': 3000000, 'orderCount': 5},
  ],
  'byFacility': [
    {'id': 1, 'name': 'Cơ sở Mẫu 1', 'revenue': 12000000, 'orderCount': 20},
  ],
  'byFacilitySource': <Object>[],
};

Map<String, Object?> collectionRowJson(
  String label, {
  int received = 3000000,
  int refunded = 200000,
  int reversed = 100000,
  int net = 2700000,
}) => {
  'key': label,
  'label': label,
  'received': received,
  'refunded': refunded,
  'reversed': reversed,
  'net': net,
  'paymentCount': 6,
};

Map<String, Object?> collectionsJson({bool empty = false}) => {
  'rows': [
    if (!empty) ...[
      collectionRowJson('22/12/2026'),
      collectionRowJson(
        '23/12/2026',
        received: 400000,
        refunded: 0,
        reversed: 0,
        net: 400000,
      ),
    ],
  ],
  // Cố ý lệch tổng các dòng: app phải hiện số máy chủ trả
  'total': collectionRowJson('Tổng', received: 9000000, net: 8700000),
};

Map<String, Object?> _facilityJson(int id, String name, Object rate) => {
  'facilityId': id,
  'facilityName': name,
  'roomCount': 2,
  'soldHours': 1080.5,
  'availableHours': 1440,
  'rate': rate,
};

Map<String, Object?> occupancyJson({bool empty = false}) => {
  'periodHours': 720,
  'facilities': [if (!empty) _facilityJson(1, 'Cơ sở Mẫu 1', 75)],
  'rooms': [
    if (!empty)
      for (final (code, rate) in [('301', 100), ('302', 50.1)])
        {
          'roomId': int.parse(code),
          'roomCode': code,
          'facilityId': 1,
          'facilityName': 'Cơ sở Mẫu 1',
          'soldHours': 720,
          'availableHours': 720,
          'rate': rate,
          'orderCount': 4,
        },
  ],
  'total': _facilityJson(0, 'Tổng', 75),
};

Map<String, Object?> debtRowJson(int code) => {
  'orderCode': '$code',
  'guestName': 'Khách Mẫu $code',
  'facilityName': 'Cơ sở Mẫu 1',
  'roomCode': '301',
  'status': 'COMPLETED',
  'sourceName': 'Nguồn A',
  'checkInAt': '2026-12-20T07:00:00Z',
  'checkOutAt': '2026-12-21T05:00:00Z',
  'orderTotal': 1000000,
  'paid': 700000,
  'balance': 300000,
};

Map<String, Object?> debtsJson({
  int rows = 2,
  int? count,
  bool truncated = false,
}) => {
  'rows': [for (var code = 1; code <= rows; code++) debtRowJson(code)],
  'totals': {
    'count': count ?? rows,
    'orderTotal': 50000000,
    'paid': 42000000,
    'balance': 8000000,
  },
  'truncated': truncated,
};

JsonObject wire(Object json) => JsonObject.of(jsonDecode(jsonEncode(json)));

class FakeReportRepository implements ReportRepository {
  /// Mỗi lần gọi một dòng: tên, từ ngày, đến ngày, cơ sở, phần riêng.
  final List<String> calls = [];

  /// Chạy trước mỗi lần trả: chờ hoặc ném lỗi.
  FutureOr<void> Function(String call)? before;
  Map<String, Object?> Function() onCollections = collectionsJson;
  Map<String, Object?> Function() onOccupancy = occupancyJson;
  Map<String, Object?> Function() onDebts = debtsJson;

  Future<void> _call(String name, ReportRange r, [String extra = '']) async {
    String day(DateTime d) => '${d.day}/${d.month}';
    final call = '$name ${day(r.from)}-${day(r.to)} ${r.facilityId} $extra'
        .trim();
    calls.add(call);
    await before?.call(call);
  }

  @override
  Future<OverviewReport> overview(
    ReportRange range, {
    required bool sameWeekday,
  }) async {
    await _call('overview', range, sameWeekday ? 'WEEK' : 'PREVIOUS');
    return OverviewReport.fromJson(wire(overviewJson()));
  }

  @override
  Future<CollectionReport> collections(
    ReportRange range,
    CollectionGroup group,
  ) async {
    await _call('collections', range, group.wire);
    return CollectionReport.fromJson(wire(onCollections()));
  }

  @override
  Future<OccupancyReport> occupancy(ReportRange range) async {
    await _call('occupancy', range);
    return OccupancyReport.fromJson(wire(onOccupancy()));
  }

  @override
  Future<DebtReport> debts(ReportRange range, ReportAccess access) async {
    await _call('debts', range);
    return DebtReport.fromJson(wire(onDebts()), access);
  }
}
