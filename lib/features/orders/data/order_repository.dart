import 'dart:typed_data';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import 'order.dart';

/// Bộ lọc danh sách đơn. [keyword] có thể là tên hay số điện thoại khách.
class OrderQuery {
  const OrderQuery({
    this.keyword = '',
    this.status,
    this.facilityId,
    this.checkInDate,
    this.checkOutDate,
    this.unsettledOnly = false,
  });

  final String keyword;

  /// Null là mọi trạng thái.
  final OrderStatus? status;
  final int? facilityId;

  /// Ngày Việt Nam, xem vietnam_time.dart.
  final DateTime? checkInDate;
  final DateTime? checkOutDate;

  /// Chỉ đơn có Còn lại khác 0, kể cả đơn phải hoàn khách.
  final bool unsettledOnly;

  OrderQuery copyWith({
    String? keyword,
    OrderStatus? Function()? status,
    int? Function()? facilityId,
    DateTime? Function()? checkInDate,
    DateTime? Function()? checkOutDate,
    bool? unsettledOnly,
  }) => OrderQuery(
    keyword: keyword ?? this.keyword,
    status: status == null ? this.status : status(),
    facilityId: facilityId == null ? this.facilityId : facilityId(),
    checkInDate: checkInDate == null ? this.checkInDate : checkInDate(),
    checkOutDate: checkOutDate == null ? this.checkOutDate : checkOutDate(),
    unsettledOnly: unsettledOnly ?? this.unsettledOnly,
  );

  bool get isEmpty => this == const OrderQuery();

  Object get _key =>
      (keyword, status, facilityId, checkInDate, checkOutDate, unsettledOnly);

  @override
  bool operator ==(Object other) => other is OrderQuery && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}

abstract interface class OrderRepository {
  /// Trang [page] tính từ 0, mỗi trang [size] đơn, tối đa 100.
  Future<OrderPage> list(
    OrderQuery query,
    OrderAccess access, {
    required int page,
    required int size,
  });

  Future<OrderDetail> detail(int code, OrderAccess access);

  Future<OverdueOrders> overdue(OrderAccess access, {int? facilityId});

  /// Nội dung một ảnh bill.
  Future<Uint8List> bill(String fileId);

  // Các lệnh ghi. Không trả đơn: gửi lại cùng khoá thì máy chủ trả bản cũ, nên
  // luôn phải tải lại chi tiết.

  Future<void> checkIn(int code, {required String idempotencyKey});

  Future<void> checkOut(int code, {required String idempotencyKey});

  /// [confirm] chỉ gửi sau khi máy chủ đòi xác nhận: máy chủ cũ không có trường
  /// này.
  Future<void> undoCheckOut(
    int code, {
    required int version,
    required String reason,
    required bool confirm,
    required String idempotencyKey,
  });

  /// Huỷ đơn không giữ tiền của khách. Đơn đang giữ tiền thì máy chủ từ chối
  /// `REFUND_MISMATCH`: app không quyết hoàn hay giữ lại thay người bấm.
  Future<void> cancel(
    int code, {
    required int version,
    required String reason,
    required String idempotencyKey,
  });

  /// Khách không đến. Tiền đang giữ thì máy chủ giữ lại hết.
  Future<void> noShow(
    int code, {
    required int version,
    required String idempotencyKey,
  });
}

class HttpOrderRepository implements OrderRepository {
  const HttpOrderRepository(this._api);

  final ApiClient _api;

  static String _startOf(DateTime date) =>
      vietnamInstant(date, 0, 0).toIso8601String();

  /// Từ 0 giờ ngày [date] tới trước 0 giờ hôm sau.
  static Map<String, String> _day(String name, DateTime? date) => date == null
      ? const {}
      : {
          '${name}From': _startOf(date),
          '${name}To': _startOf(
            DateTime.utc(date.year, date.month, date.day + 1),
          ),
        };

  @override
  Future<OrderPage> list(
    OrderQuery query,
    OrderAccess access, {
    required int page,
    required int size,
  }) async => OrderPage.fromJson(
    JsonObject.of(
      await _api.get(
        '/api/orders',
        query: {
          if (query.keyword.isNotEmpty) 'q': query.keyword,
          if (query.facilityId case final id?) 'facilityId': '$id',
          if (query.status case final status?) 'status': status.wire,
          ..._day('checkIn', query.checkInDate),
          ..._day('checkOut', query.checkOutDate),
          // Lọc này cho biết đơn nào còn nợ
          if (query.unsettledOnly && access.money) 'balance': 'OUTSTANDING',
          'sort': 'upcoming',
          'page': '$page',
          'size': '$size',
        },
      ),
    ),
    access,
  );

  @override
  Future<OrderDetail> detail(int code, OrderAccess access) async =>
      OrderDetail.fromJson(
        JsonObject.of(await _api.get('/api/orders/$code')),
        access,
      );

  @override
  Future<OverdueOrders> overdue(OrderAccess access, {int? facilityId}) async =>
      OverdueOrders.fromJson(
        JsonObject.of(
          await _api.get(
            '/api/orders/overdue',
            query: facilityId == null ? null : {'facilityId': '$facilityId'},
          ),
        ),
        access,
      );

  @override
  Future<Uint8List> bill(String fileId) =>
      _api.getImage('/api/bill-files/${Uri.encodeComponent(fileId)}');

  @override
  Future<void> checkIn(int code, {required String idempotencyKey}) =>
      _stay(code, 'check-in', idempotencyKey);

  @override
  Future<void> checkOut(int code, {required String idempotencyKey}) =>
      _stay(code, 'check-out', idempotencyKey);

  @override
  Future<void> undoCheckOut(
    int code, {
    required int version,
    required String reason,
    required bool confirm,
    required String idempotencyKey,
  }) => _stay(code, 'undo-check-out', idempotencyKey, {
    'version': version,
    'reason': reason,
    if (confirm) 'confirm': true,
  });

  @override
  Future<void> cancel(
    int code, {
    required int version,
    required String reason,
    required String idempotencyKey,
  }) => _stay(code, 'cancel', idempotencyKey, {
    'version': version,
    'reason': reason,
    'refundAmount': 0,
    'retainedAmount': 0,
  });

  @override
  Future<void> noShow(
    int code, {
    required int version,
    required String idempotencyKey,
  }) => _stay(code, 'no-show', idempotencyKey, {'version': version});

  Future<void> _stay(
    int code,
    String command,
    String idempotencyKey, [
    Map<String, Object>? body,
  ]) async {
    final reply = JsonObject.of(
      await _api.post(
        '/api/orders/$code/$command',
        body: body,
        idempotencyKey: idempotencyKey,
      ),
    );
    // Không phải đơn này thì coi như chưa rõ kết quả
    if (reply.required<int>('code') != code) {
      throw const ApiException.badResponse();
    }
  }
}
