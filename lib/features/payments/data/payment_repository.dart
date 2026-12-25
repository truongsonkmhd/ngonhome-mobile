import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';

/// Ca của tài khoản nhận tiền, theo giờ Việt Nam.
enum PaymentShift {
  day('MORNING_AFTERNOON', 'ca sáng, chiều'),
  evening('EVENING', 'ca tối'),
  night('NIGHT', 'ca đêm');

  const PaymentShift(this.wire, this.label);

  final String wire;
  final String label;

  static PaymentShift at(DateTime instant) => switch (vietnamHourOf(instant)) {
    >= 6 && < 17 => day,
    >= 17 && < 23 => evening,
    _ => night,
  };
}

/// So sánh được, để biết phương thức vừa bị sửa. Không có số tài khoản: người
/// thu tiền không cần tới.
typedef PaymentMethod = ({
  int id,
  String name,
  bool bankTransfer,

  /// Tên gợi nhớ của tài khoản nhận.
  String? account,
  PaymentShift? shift,
});

/// Nội dung một khoản thu, giữ nguyên khi gửi lại.
typedef NewPayment = ({
  int amount,
  int methodId,
  String? bankRef,
  String? note,

  /// Vì sao vẫn ghi khi máy chủ nghi trùng.
  String? duplicateReason,

  /// Ảnh đã tải lên, theo thứ tự đã chọn.
  List<String> billFileIds,
});

abstract interface class PaymentRepository {
  /// Phương thức đang dùng, trừ nhóm Công nợ, theo thứ tự của máy chủ.
  Future<List<PaymentMethod>> methods();

  /// Giờ nhận là giờ máy chủ. Gửi lại cùng khoá thì máy chủ trả bản cũ, phải tải
  /// lại đơn.
  Future<void> pay(
    int code,
    NewPayment payment, {
    required String idempotencyKey,
  });
}

class HttpPaymentRepository implements PaymentRepository {
  const HttpPaymentRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<PaymentMethod>> methods() async {
    final body = JsonObject.of(await _api.get('/api/payment-methods'));
    final all = readJsonList(body.required<Object>('items'), (o) {
      final kind = o.required<String>('kind');
      final shift = o.optional<String>('shift');
      final account = o.optional<String>('receivingAccountName')?.trim();
      return (
        method: (
          id: o.required<int>('id'),
          name: o.required<String>('name'),
          bankTransfer: kind == 'BANK_TRANSFER',
          account: account == null || account.isEmpty ? null : account,
          shift: PaymentShift.values.where((s) => s.wire == shift).firstOrNull,
        ),
        // Công nợ là chưa nhận tiền
        usable: o.required<bool>('active') && kind != 'DEBT',
      );
    });
    return [
      for (final entry in all)
        if (entry.usable) entry.method,
    ];
  }

  @override
  Future<void> pay(
    int code,
    NewPayment payment, {
    required String idempotencyKey,
  }) => _api.post(
    '/api/orders/$code/payments',
    idempotencyKey: idempotencyKey,
    body: {
      'amount': payment.amount,
      'paymentMethodId': payment.methodId,
      'bankTransactionRef': ?payment.bankRef,
      'note': ?payment.note,
      'duplicateConfirmedReason': ?payment.duplicateReason,
      if (payment.billFileIds.isNotEmpty) 'billFileIds': payment.billFileIds,
    },
  );
}
