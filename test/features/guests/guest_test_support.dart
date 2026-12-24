import 'dart:async';
import 'dart:convert';

import 'package:ngonhome_mobile/core/api/json_read.dart';
import 'package:ngonhome_mobile/features/guests/data/customer.dart';
import 'package:ngonhome_mobile/features/guests/data/guest_filter.dart';
import 'package:ngonhome_mobile/features/guests/data/guest_repository.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';

import '../orders/order_test_support.dart';

const samplePhone = '0900000000';

Map<String, Object?> customerJson(int id) => {
  'id': id,
  'name': 'Khách Mẫu $id',
  'phone': samplePhone,
  'contactChannel': 'Kênh mẫu',
  'note': 'Ghi chú khách $id',
  'existing': false,
  'version': 0,
};

Map<String, Object?> stayJson(int code, {String status = 'COMPLETED'}) => {
  'code': code,
  'facilityName': 'Cơ sở Mẫu 1',
  'roomCode': '301',
  'sourceName': 'Nguồn Mẫu',
  'checkInAt': '2026-12-20T07:00:00Z',
  'checkOutAt': '2026-12-21T05:00:00Z',
  'status': status,
  'orderTotal': 1250000,
  'paid': 1000000,
  'balance': 250000,
};

Map<String, Object?> historyJson({
  List<Map<String, Object?>>? items,
  int orderCount = 1,
}) => {
  'customerId': 5,
  'customerName': 'Khách Mẫu 5',
  'note': 'Ghi chú hồ sơ',
  'summary': {
    'orderCount': orderCount,
    'completedCount': 3,
    'cancelledCount': 2,
    'firstCheckInAt': '2026-01-01T07:00:00Z',
    'lastCheckInAt': '2026-12-20T18:00:00Z',
    'totalSpent': 7500000,
  },
  'items': items ?? [stayJson(11)],
};

/// Chia trang theo vị trí như máy chủ thật.
class FakeGuestRepository implements GuestRepository {
  List<int> codes = [1, 2];
  List<int> customerIds = [1, 2];
  final List<({GuestFilter filter, DateTime date, int page, int size})>
  stayCalls = [];
  final List<({String keyword, int page, int size})> customerCalls = [];
  final List<({int id, bool money})> historyCalls = [];

  /// Chạy trước mỗi lần trả: chờ hoặc ném lỗi.
  FutureOr<void> Function()? before;
  Map<String, Object?> Function() onHistory = historyJson;

  @override
  Future<OrderPage> stays(
    GuestFilter filter,
    DateTime date, {
    required int page,
    required int size,
  }) async {
    stayCalls.add((filter: filter, date: date, page: page, size: size));
    await before?.call();
    return OrderPage.fromJson(
      _wire({
        'items': [
          for (final code in codes.skip(page * size).take(size))
            summaryJson(code),
        ],
        'total': codes.length,
      }),
      const OrderAccess(money: false, contact: false, bills: false),
    );
  }

  @override
  Future<CustomerPage> customers(
    String keyword, {
    required int page,
    required int size,
  }) async {
    customerCalls.add((keyword: keyword, page: page, size: size));
    await before?.call();
    return CustomerPage.fromJson(
      _wire({
        'items': [
          for (final id in customerIds.skip(page * size).take(size))
            customerJson(id),
        ],
        'total': customerIds.length,
      }),
    );
  }

  @override
  Future<CustomerStays> history(int customerId, {required bool money}) async {
    historyCalls.add((id: customerId, money: money));
    await before?.call();
    return CustomerStays.fromJson(_wire(onHistory()), money: money);
  }
}

JsonObject _wire(Object json) => JsonObject.of(jsonDecode(jsonEncode(json)));
