import '../../../core/api/json_read.dart';
import '../../../core/paged_controller.dart';

/// Danh bạ khách cần cả hai quyền như menu web, dù máy chủ chỉ đòi
/// `booking.view`.
bool canViewCustomers(Set<String> permissions) =>
    permissions.contains('booking.view') &&
    permissions.contains('guest.contact_view');

/// Một hồ sơ khách.
class Customer {
  const Customer({
    required this.id,
    required this.name,
    this.phone,
    this.contactChannel,
    this.note,
  });

  factory Customer.fromJson(JsonObject o) => Customer(
    id: o.required<int>('id'),
    name: o.required<String>('name'),
    phone: o.optional<String>('phone'),
    contactChannel: o.optional<String>('contactChannel'),
    note: o.optional<String>('note'),
  );

  final int id;
  final String name;
  final String? phone;

  /// Chữ tự do.
  final String? contactChannel;
  final String? note;
}

class CustomerPage extends PagedList<Customer> {
  const CustomerPage({required super.items, required super.total});

  factory CustomerPage.fromJson(JsonObject o) => CustomerPage(
    items: readJsonList(o.required<Object>('items'), Customer.fromJson),
    total: o.required<int>('total'),
  );
}

/// Một lần đặt trong lịch sử của khách.
class CustomerStay {
  const CustomerStay({
    required this.code,
    required this.facilityName,
    required this.roomCode,
    required this.checkInAt,
    required this.checkOutAt,
    required this.statusCode,
    this.orderTotal,
  });

  factory CustomerStay.fromJson(JsonObject o, {required bool money}) =>
      CustomerStay(
        code: o.required<int>('code'),
        facilityName: o.required<String>('facilityName'),
        roomCode: o.required<String>('roomCode'),
        checkInAt: o.requiredInstant('checkInAt'),
        checkOutAt: o.requiredInstant('checkOutAt'),
        statusCode: o.required<String>('status'),
        orderTotal: money ? o.optional<int>('orderTotal') : null,
      );

  final int code;
  final String facilityName;
  final String roomCode;
  final DateTime checkInAt;
  final DateTime checkOutAt;
  final String statusCode;

  /// Null khi thiếu quyền xem tiền.
  final int? orderTotal;
}

/// Lịch sử đặt của một khách, mới nhất trước. Máy chủ trả tối đa 100 lần.
class CustomerStays {
  const CustomerStays({
    required this.customerName,
    this.note,
    required this.orderCount,
    required this.completedCount,
    required this.cancelledCount,
    this.lastCheckInAt,
    this.totalSpent,
    required this.items,
  });

  factory CustomerStays.fromJson(JsonObject o, {required bool money}) {
    final summary = JsonObject.of(o.required<Object>('summary'));
    return CustomerStays(
      customerName: o.required<String>('customerName'),
      note: o.optional<String>('note'),
      orderCount: summary.required<int>('orderCount'),
      completedCount: summary.required<int>('completedCount'),
      cancelledCount: summary.required<int>('cancelledCount'),
      lastCheckInAt: summary.optionalInstant('lastCheckInAt'),
      totalSpent: money ? summary.optional<int>('totalSpent') : null,
      items: readJsonList(
        o.required<Object>('items'),
        (item) => CustomerStay.fromJson(item, money: money),
      ),
    );
  }

  final String customerName;
  final String? note;

  /// Mọi lần đặt, có thể nhiều hơn [items].
  final int orderCount;
  final int completedCount;

  /// Gồm cả đơn Khách không đến.
  final int cancelledCount;
  final DateTime? lastCheckInAt;

  /// Null khi thiếu quyền xem tiền.
  final int? totalSpent;
  final List<CustomerStay> items;
}
