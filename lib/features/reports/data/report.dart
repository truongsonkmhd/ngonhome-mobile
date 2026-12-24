import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

/// Quyền của người xem ở màn Báo cáo.
class ReportAccess {
  const ReportAccess({
    required this.view,
    required this.money,
    required this.orders,
  });

  ReportAccess.of(Set<String> permissions)
    : this(
        view: permissions.contains('report.view'),
        money: permissions.contains('money.view'),
        orders: permissions.contains('booking.view'),
      );

  final bool view;
  final bool money;

  /// Máy chủ trả danh sách đơn còn nợ kèm tên khách mà không xét
  /// `booking.view`: thiếu quyền này thì app chỉ đọc số tổng.
  final bool orders;
}

/// Kết quả của một báo cáo. Mọi con số là của máy chủ, app không cộng lại.
sealed class ReportData {
  const ReportData();
}

/// Phần trăm và số giờ, máy chủ làm tròn sẵn một chữ số lẻ.
double _decimal(JsonObject o, String key) => o.required<num>(key).toDouble();

DateTime _date(JsonObject o, String key) =>
    DateTime.tryParse('${o.required<String>(key)}T00:00:00Z') ??
    (throw const ApiException.badResponse());

/// Tổng quan một kỳ: doanh thu tính theo giá trị đơn, không theo tiền đã nhận.
class ReportTotals {
  const ReportTotals({
    required this.revenue,
    required this.roomRevenue,
    required this.serviceRevenue,
    required this.orderCount,
    required this.occupancyRate,
    required this.averagePerNight,
    required this.revenuePerRoomDay,
  });

  factory ReportTotals.fromJson(JsonObject o) => ReportTotals(
    revenue: o.required<int>('revenue'),
    roomRevenue: o.required<int>('roomRevenue'),
    serviceRevenue: o.required<int>('serviceRevenue'),
    orderCount: o.required<int>('orderCount'),
    occupancyRate: _decimal(o, 'occupancyRate'),
    averagePerNight: o.required<int>('avgPerNight'),
    revenuePerRoomDay: o.required<int>('revenuePerRoomDay'),
  );

  final int revenue;
  final int roomRevenue;
  final int serviceRevenue;
  final int orderCount;
  final double occupancyRate;
  final int averagePerNight;
  final int revenuePerRoomDay;
}

/// Phần doanh thu của một nguồn hoặc một cơ sở.
class RevenueShare {
  const RevenueShare({
    required this.name,
    required this.revenue,
    required this.orderCount,
  });

  factory RevenueShare.fromJson(JsonObject o) => RevenueShare(
    name: o.required<String>('name'),
    revenue: o.required<int>('revenue'),
    orderCount: o.required<int>('orderCount'),
  );

  final String name;
  final int revenue;
  final int orderCount;
}

class OverviewReport extends ReportData {
  const OverviewReport({
    required this.previousFrom,
    required this.previousTo,
    required this.current,
    required this.previous,
    required this.bySource,
    required this.byFacility,
  });

  factory OverviewReport.fromJson(JsonObject o) => OverviewReport(
    previousFrom: _date(o, 'previousFrom'),
    previousTo: _date(o, 'previousTo'),
    current: ReportTotals.fromJson(JsonObject.of(o.required('current'))),
    previous: ReportTotals.fromJson(JsonObject.of(o.required('previous'))),
    bySource: readJsonList(o.required('bySource'), RevenueShare.fromJson),
    byFacility: readJsonList(o.required('byFacility'), RevenueShare.fromJson),
  );

  final DateTime previousFrom;
  final DateTime previousTo;
  final ReportTotals current;
  final ReportTotals previous;
  final List<RevenueShare> bySource;
  final List<RevenueShare> byFacility;
}

enum CollectionGroup {
  day('DAY', 'Ngày'),
  facility('FACILITY', 'Cơ sở'),
  source('SOURCE', 'Nguồn khách'),
  method('METHOD', 'Phương thức');

  const CollectionGroup(this.wire, this.label);

  final String wire;
  final String label;
}

/// Một dòng thu tiền. Hoàn, đảo là số dương; thực thu đã trừ cả hai.
class CollectionRow {
  const CollectionRow({
    required this.label,
    required this.received,
    required this.refunded,
    required this.reversed,
    required this.net,
    required this.paymentCount,
  });

  factory CollectionRow.fromJson(JsonObject o) => CollectionRow(
    label: o.required<String>('label'),
    received: o.required<int>('received'),
    refunded: o.required<int>('refunded'),
    reversed: o.required<int>('reversed'),
    net: o.required<int>('net'),
    paymentCount: o.required<int>('paymentCount'),
  );

  final String label;
  final int received;
  final int refunded;
  final int reversed;
  final int net;
  final int paymentCount;
}

/// Tiền thật vào ra theo sổ thu, theo ngày nhận tiền.
class CollectionReport extends ReportData {
  const CollectionReport({required this.rows, required this.total});

  factory CollectionReport.fromJson(JsonObject o) => CollectionReport(
    rows: readJsonList(o.required('rows'), CollectionRow.fromJson),
    total: CollectionRow.fromJson(JsonObject.of(o.required('total'))),
  );

  final List<CollectionRow> rows;
  final CollectionRow total;
}

/// Công suất của một cơ sở, hoặc của cả báo cáo.
class FacilityOccupancy {
  const FacilityOccupancy({
    required this.facilityId,
    required this.name,
    required this.roomCount,
    required this.soldHours,
    required this.availableHours,
    required this.rate,
  });

  factory FacilityOccupancy.fromJson(JsonObject o) => FacilityOccupancy(
    facilityId: o.required<int>('facilityId'),
    name: o.required<String>('facilityName'),
    roomCount: o.required<int>('roomCount'),
    soldHours: _decimal(o, 'soldHours'),
    availableHours: o.required<int>('availableHours'),
    rate: _decimal(o, 'rate'),
  );

  final int facilityId;
  final String name;
  final int roomCount;
  final double soldHours;
  final int availableHours;
  final double rate;
}

class RoomOccupancy {
  const RoomOccupancy({
    required this.roomCode,
    required this.facilityId,
    required this.soldHours,
    required this.rate,
    required this.orderCount,
  });

  factory RoomOccupancy.fromJson(JsonObject o) => RoomOccupancy(
    roomCode: o.required<String>('roomCode'),
    facilityId: o.required<int>('facilityId'),
    soldHours: _decimal(o, 'soldHours'),
    rate: _decimal(o, 'rate'),
    orderCount: o.required<int>('orderCount'),
  );

  final String roomCode;
  final int facilityId;
  final double soldHours;
  final double rate;
  final int orderCount;
}

class OccupancyReport extends ReportData {
  const OccupancyReport({
    required this.periodHours,
    required this.facilities,
    required this.rooms,
    required this.total,
  });

  factory OccupancyReport.fromJson(JsonObject o) => OccupancyReport(
    periodHours: o.required<int>('periodHours'),
    facilities: readJsonList(
      o.required('facilities'),
      FacilityOccupancy.fromJson,
    ),
    rooms: readJsonList(o.required('rooms'), RoomOccupancy.fromJson),
    total: FacilityOccupancy.fromJson(JsonObject.of(o.required('total'))),
  );

  final int periodHours;
  final List<FacilityOccupancy> facilities;
  final List<RoomOccupancy> rooms;
  final FacilityOccupancy total;
}

/// Một đơn chưa thu đủ.
class DebtOrder {
  const DebtOrder({
    required this.code,
    required this.guestName,
    required this.facilityName,
    required this.roomCode,
    required this.statusCode,
    required this.checkInAt,
    required this.checkOutAt,
    required this.orderTotal,
    required this.paid,
    required this.balance,
  });

  factory DebtOrder.fromJson(JsonObject o) => DebtOrder(
    code:
        int.tryParse(o.required<String>('orderCode')) ??
        (throw const ApiException.badResponse()),
    guestName: o.optional<String>('guestName') ?? '',
    facilityName: o.required<String>('facilityName'),
    roomCode: o.required<String>('roomCode'),
    statusCode: o.required<String>('status'),
    checkInAt: o.requiredInstant('checkInAt'),
    checkOutAt: o.requiredInstant('checkOutAt'),
    orderTotal: o.required<int>('orderTotal'),
    paid: o.required<int>('paid'),
    balance: o.required<int>('balance'),
  );

  final int code;
  final String guestName;
  final String facilityName;
  final String roomCode;
  final String statusCode;
  final DateTime checkInAt;
  final DateTime checkOutAt;
  final int orderTotal;
  final int paid;
  final int balance;
}

class DebtReport extends ReportData {
  const DebtReport({
    required this.count,
    required this.orderTotal,
    required this.paid,
    required this.balance,
    required this.truncated,
    required this.orders,
  });

  factory DebtReport.fromJson(JsonObject o, ReportAccess access) {
    final totals = JsonObject.of(o.required('totals'));
    return DebtReport(
      count: totals.required<int>('count'),
      orderTotal: totals.required<int>('orderTotal'),
      paid: totals.required<int>('paid'),
      balance: totals.required<int>('balance'),
      truncated: o.required<bool>('truncated'),
      orders: access.orders
          ? readJsonList(o.required('rows'), DebtOrder.fromJson)
          : null,
    );
  }

  final int count;
  final int orderTotal;
  final int paid;
  final int balance;

  /// Còn đơn ngoài [orders]; các số tổng vẫn tính trên mọi đơn.
  final bool truncated;

  /// Null khi người xem không được xem đơn.
  final List<DebtOrder>? orders;
}
