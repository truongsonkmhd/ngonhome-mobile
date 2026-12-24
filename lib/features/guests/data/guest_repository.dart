import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import '../../orders/data/order.dart';
import 'customer.dart';
import 'guest_filter.dart';

abstract interface class GuestRepository {
  /// Khách lưu trú của ngày [date]. Trang tính từ 0, tối đa 100 dòng.
  Future<OrderPage> stays(
    GuestFilter filter,
    DateTime date, {
    required int page,
    required int size,
  });

  /// Danh bạ khách, [keyword] rỗng là mọi khách.
  Future<CustomerPage> customers(
    String keyword, {
    required int page,
    required int size,
  });

  /// Lịch sử đặt của khách [customerId]. [money] false thì bỏ mọi số tiền.
  Future<CustomerStays> history(int customerId, {required bool money});
}

class HttpGuestRepository implements GuestRepository {
  const HttpGuestRepository(this._api);

  final ApiClient _api;

  static Map<String, String> _dates(GuestDateKind kind, DateTime date) {
    final start = vietnamInstant(date, 0, 0).toIso8601String();
    final end = vietnamInstant(
      DateTime.utc(date.year, date.month, date.day + 1),
      0,
      0,
    ).toIso8601String();
    return switch (kind) {
      GuestDateKind.stay => {'checkInTo': end, 'checkOutFrom': start},
      GuestDateKind.checkIn => {'checkInFrom': start, 'checkInTo': end},
      GuestDateKind.checkOut => {'checkOutFrom': start, 'checkOutTo': end},
    };
  }

  @override
  Future<OrderPage> stays(
    GuestFilter filter,
    DateTime date, {
    required int page,
    required int size,
  }) async => OrderPage.fromJson(
    JsonObject.of(
      await _api.get(
        '/api/orders',
        query: {
          if (filter.keyword.isNotEmpty) 'q': filter.keyword,
          if (filter.facilityId case final id?) 'facilityId': '$id',
          'status': filter.group.statuses.map((s) => s.wire).join(','),
          ..._dates(filter.kind, date),
          'sort': 'checkInAt',
          'page': '$page',
          'size': '$size',
        },
      ),
    ),
    // Màn này trên web không có tiền, nên không đọc
    const OrderAccess(money: false, contact: false, bills: false),
  );

  @override
  Future<CustomerPage> customers(
    String keyword, {
    required int page,
    required int size,
  }) async => CustomerPage.fromJson(
    JsonObject.of(
      await _api.get(
        '/api/customers',
        query: {
          if (keyword.isNotEmpty) 'q': keyword,
          'page': '$page',
          'size': '$size',
        },
      ),
    ),
  );

  @override
  Future<CustomerStays> history(int customerId, {required bool money}) async =>
      CustomerStays.fromJson(
        JsonObject.of(await _api.get('/api/customers/$customerId/stays')),
        money: money,
      );
}
