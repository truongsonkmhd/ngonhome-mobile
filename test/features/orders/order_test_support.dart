import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ngonhome_mobile/core/api/json_read.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';

Map<String, Object?> moneyJson({int balance = 300000, int refunded = 0}) => {
  'roomCharge': 900000,
  'serviceTotal': 100000,
  'orderTotal': 1000000,
  'paid': 700000,
  'refunded': refunded,
  'balance': balance,
};

Map<String, Object?> summaryJson(int code) => {
  'code': code,
  'status': 'IN_STAY',
  'facilityId': 1,
  'roomId': 10,
  'roomCode': '301',
  'guestName': 'Khách Mẫu $code',
  'bookingSourceName': 'Nguồn Mẫu',
  'checkInAt': '2026-12-22T07:00:00Z',
  'checkOutAt': '2026-12-23T05:00:00Z',
  'money': null,
  'version': 1,
  'groupKey': null,
  'groupSize': 1,
  'unassigned': false,
};

/// Chi tiết có đủ mọi trường, kể cả thứ người thiếu quyền không được nhận.
Map<String, Object?> detailJson(int code) => {
  ...summaryJson(code),
  'money': moneyJson(),
  'customerId': 5,
  'bookingSourceId': 2,
  'customerPhone': '0900000000',
  'guestCount': 2,
  'systemPrice': 950000,
  'priceOverridden': true,
  'priceOverrideReason': 'Lý do giá mẫu',
  'note': 'Ghi chú mẫu',
  'nextOrder': {'code': 77, 'checkInAt': '2026-12-23T08:00:00Z'},
  'roomTypeName': 'Loại Mẫu',
  'sameBooking': [
    {'code': 78, 'roomCode': '302', 'status': 'NEW'},
  ],
  'payments': [
    {
      'id': 9,
      'kind': 'PAYMENT',
      'amount': 700000,
      'paymentMethodId': 1,
      'paymentMethodName': 'Chuyển khoản mẫu',
      'receivedAt': '2026-12-22T07:00:00Z',
      'recordedAt': '2026-12-22T07:05:00Z',
      'recordedBy': 'user:nhanvien.mau',
      'reversed': false,
      'billFileIds': ['bill-mau-1'],
      'missingBill': false,
    },
  ],
  'serviceLines': [
    {
      'id': 4,
      'serviceItemId': 2,
      'serviceName': 'Dịch vụ mẫu',
      'quantity': 2,
      'unitPrice': 50000,
      'lineTotal': 100000,
      'serviceDate': '2026-12-23',
      'deleted': false,
      'createdBy': 'user:nhanvien.mau',
    },
  ],
};

typedef StayCall = ({
  String command,
  String key,
  int? version,
  String? reason,
  bool confirm,
});

/// Danh sách đơn ở máy chủ giả: chia trang theo vị trí như máy chủ thật.
class FakeOrderRepository implements OrderRepository {
  FakeOrderRepository([int count = 0])
    : codes = [for (var i = 1; i <= count; i++) i];

  /// Mã đơn theo thứ tự máy chủ đang xếp.
  List<int> codes;
  final List<({OrderQuery query, int page, int size})> lists = [];
  final List<int> details = [];
  final List<int?> overdueCalls = [];
  final List<String> bills = [];

  /// Chạy trước khi trả danh sách: chờ, ném lỗi hoặc đổi dữ liệu.
  FutureOr<void> Function(OrderQuery query)? beforeList;
  Map<String, Object?> Function(int code) onDetail = detailJson;
  Map<String, Object?> Function() onOverdue = () => {
    'withBalance': <Object>[],
    'paidAwaitingCheckout': <Object>[],
    'notCheckedIn': <Object>[],
  };
  FutureOr<Uint8List> Function(String fileId) onBill = (_) => samplePng;

  @override
  Future<OrderPage> list(
    OrderQuery query,
    OrderAccess access, {
    required int page,
    required int size,
  }) async {
    lists.add((query: query, page: page, size: size));
    await beforeList?.call(query);
    return OrderPage.fromJson(
      _wire({
        'items': [
          for (final code in codes.skip(page * size).take(size))
            {...summaryJson(code), 'money': moneyJson()},
        ],
        'total': codes.length,
      }),
      access,
    );
  }

  @override
  Future<OrderDetail> detail(int code, OrderAccess access) async {
    details.add(code);
    return OrderDetail.fromJson(_wire(onDetail(code)), access);
  }

  @override
  Future<OverdueOrders> overdue(OrderAccess access, {int? facilityId}) async {
    overdueCalls.add(facilityId);
    return OverdueOrders.fromJson(_wire(onOverdue()), access);
  }

  @override
  Future<Uint8List> bill(String fileId) async {
    bills.add(fileId);
    return onBill(fileId);
  }

  /// Lệnh ghi đã nhận, và việc máy chủ làm với nó.
  final List<StayCall> stays = [];
  FutureOr<void> Function(StayCall call)? onStay;

  Future<void> _stay(StayCall call) async {
    stays.add(call);
    await onStay?.call(call);
  }

  @override
  Future<void> checkIn(int code, {required String idempotencyKey}) => _stay((
    command: 'check-in',
    key: idempotencyKey,
    version: null,
    reason: null,
    confirm: false,
  ));

  @override
  Future<void> checkOut(int code, {required String idempotencyKey}) => _stay((
    command: 'check-out',
    key: idempotencyKey,
    version: null,
    reason: null,
    confirm: false,
  ));

  @override
  Future<void> undoCheckOut(
    int code, {
    required int version,
    required String reason,
    required bool confirm,
    required String idempotencyKey,
  }) => _stay((
    command: 'undo-check-out',
    key: idempotencyKey,
    version: version,
    reason: reason,
    confirm: confirm,
  ));

  @override
  Future<void> cancel(
    int code, {
    required int version,
    required String reason,
    required String idempotencyKey,
  }) => _stay((
    command: 'cancel',
    key: idempotencyKey,
    version: version,
    reason: reason,
    confirm: false,
  ));

  @override
  Future<void> noShow(
    int code, {
    required int version,
    required String idempotencyKey,
  }) => _stay((
    command: 'no-show',
    key: idempotencyKey,
    version: version,
    reason: null,
    confirm: false,
  ));
}

JsonObject _wire(Object json) => JsonObject.of(jsonDecode(jsonEncode(json)));

/// Ảnh PNG 1x1.
final samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);
