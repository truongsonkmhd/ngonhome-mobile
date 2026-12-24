import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

/// Giá máy chủ tính cho cả khung giờ. [amount] null khi chưa có bảng giá, phải
/// tự nhập; lúc đó [notes] là lý do của máy chủ.
typedef RoomPrice = ({int? amount, List<String> notes});

typedef BookingSource = ({int id, String name});

/// Nội dung một đơn mới, so sánh được: gửi lại cùng khoá chỉ khi giống hệt.
typedef NewOrder = ({
  int roomId,
  DateTime checkInAt,
  DateTime checkOutAt,
  int guestCount,
  int sourceId,
  String guestName,
  String? phone,
  int roomCharge,

  /// Chỉ có khi [roomCharge] khác giá máy chủ tính.
  String? priceReason,
  String? note,
});

/// Các trường đã đổi của một đơn, null là giữ nguyên. So sánh được: gửi lại cùng
/// khoá chỉ khi giống hệt.
typedef OrderChanges = ({
  /// Bản đơn người sửa đang nhìn.
  int version,
  int? roomId,
  DateTime? checkInAt,
  DateTime? checkOutAt,
  int? guestCount,
  int? sourceId,
  String? guestName,

  /// Gửi là gắn đơn sang hồ sơ khách của số này.
  String? phone,

  /// Bắt buộc khi đổi phòng, giờ hay số khách: thiếu thì máy chủ tự lấy giá lúc
  /// ghi.
  int? roomCharge,

  /// Chỉ có khi [roomCharge] khác giá máy chủ tính.
  String? priceReason,

  /// Chuỗi rỗng là xoá ghi chú.
  String? note,
});

abstract interface class BookingRepository {
  Future<RoomPrice> price({
    required int roomId,
    required DateTime checkInAt,
    required DateTime checkOutAt,
    required int guestCount,
  });

  /// Nguồn khách đang dùng, theo thứ tự của máy chủ.
  Future<List<BookingSource>> sources();

  /// Trả mã đơn. Gửi lại cùng khoá thì trả đơn đã tạo lần trước.
  Future<int> create(NewOrder order, {required String idempotencyKey});

  /// Không trả đơn: gửi lại cùng khoá thì máy chủ trả bản cũ, phải tải lại.
  Future<void> update(
    int code,
    OrderChanges changes, {
    required String idempotencyKey,
  });
}

class HttpBookingRepository implements BookingRepository {
  const HttpBookingRepository(this._api);

  final ApiClient _api;

  static String _wire(DateTime at) => at.toUtc().toIso8601String();

  @override
  Future<RoomPrice> price({
    required int roomId,
    required DateTime checkInAt,
    required DateTime checkOutAt,
    required int guestCount,
  }) async {
    final Object? reply;
    try {
      reply = await _api.get(
        '/api/price-quote',
        query: {
          'roomId': '$roomId',
          'checkInAt': _wire(checkInAt),
          'checkOutAt': _wire(checkOutAt),
          'guestCount': '$guestCount',
        },
      );
    } on ApiException catch (e) {
      // Loại phòng chưa có bảng giá, hoặc bảng giá thiếu mức
      if (e.status != 422) rethrow;
      return (amount: null, notes: [e.message]);
    }
    final body = JsonObject.of(reply);
    if (body.required<int>('roomId') != roomId) {
      throw const ApiException.badResponse();
    }
    return (
      amount: body.required<int>('price'),
      notes: body.requiredStrings('warnings'),
    );
  }

  @override
  Future<List<BookingSource>> sources() async {
    final body = JsonObject.of(await _api.get('/api/booking-sources'));
    final all = readJsonList(
      body.required<Object>('items'),
      (o) => (
        source: (id: o.required<int>('id'), name: o.required<String>('name')),
        active: o.required<bool>('active'),
      ),
    );
    return [
      for (final item in all)
        if (item.active) item.source,
    ];
  }

  @override
  Future<int> create(NewOrder order, {required String idempotencyKey}) async {
    final reply = JsonObject.of(
      await _api.post(
        '/api/orders',
        idempotencyKey: idempotencyKey,
        body: {
          'roomId': order.roomId,
          'checkInAt': _wire(order.checkInAt),
          'checkOutAt': _wire(order.checkOutAt),
          'guestCount': order.guestCount,
          'bookingSourceId': order.sourceId,
          'guestName': order.guestName,
          'phone': order.phone,
          'roomCharge': order.roomCharge,
          'priceOverrideReason': order.priceReason,
          'note': order.note,
          'initialPayment': null,
        },
      ),
    );
    return reply.required<int>('code');
  }

  @override
  Future<void> update(
    int code,
    OrderChanges changes, {
    required String idempotencyKey,
  }) => _api.patch(
    '/api/orders/$code',
    idempotencyKey: idempotencyKey,
    body: {
      'version': changes.version,
      'roomId': ?changes.roomId,
      if (changes.checkInAt case final at?) 'checkInAt': _wire(at),
      if (changes.checkOutAt case final at?) 'checkOutAt': _wire(at),
      'guestCount': ?changes.guestCount,
      'bookingSourceId': ?changes.sourceId,
      'guestName': ?changes.guestName,
      'phone': ?changes.phone,
      'roomCharge': ?changes.roomCharge,
      'priceOverrideReason': ?changes.priceReason,
      'note': ?changes.note,
    },
  );
}
