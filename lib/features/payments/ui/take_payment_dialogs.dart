import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog.dart';
import '../../orders/data/order.dart';
import '../../orders/ui/order_form_fields.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/payment_repository.dart';

/// Khoản cùng đơn, cùng số tiền máy chủ vừa thấy trong 10 phút. Thiếu trường nào
/// thì không hiện trường đó.
typedef SuspectedPayment = ({
  int? id,
  String? recordedBy,
  DateTime? recordedAt,
});

/// [duplicate]: chưa ghi, máy chủ nghi trùng. Null là đã ghi.
typedef PaymentReply = ({SuspectedPayment? duplicate});

SuspectedPayment? suspectedPayment(ApiException error) {
  if (error.code != 'SUSPECTED_DUPLICATE_PAYMENT') return null;
  final details = error.details;
  final map = details is Map ? details : const <String, Object?>{};
  final id = map['paymentId'];
  final by = map['recordedBy'];
  final at = map['recordedAt'];
  return (
    id: id is int ? id : null,
    recordedBy: by is String ? by : null,
    recordedAt: at is String ? DateTime.tryParse(at) : null,
  );
}

/// Đơn đã dùng mã giao dịch, hoặc ảnh bill, vừa gửi.
int? usedByOrder(ApiException error) => switch (error) {
  ApiException(
    code: 'DUPLICATE' || 'BILL_ALREADY_ATTACHED',
    details: {'orderCode': final int code},
  ) =>
    code,
  _ => null,
};

/// Câu thay cho câu máy chủ: câu của máy chủ có số tiền, mà hộp có thể còn trên
/// màn lúc quyền xem tiền vừa mất. [uncertain]: một lần gửi trước cùng khoá vẫn
/// chưa rõ kết quả.
String? paymentRejection(ApiException error, {required bool uncertain}) {
  final text = switch (error) {
    ApiException(code: 'NOT_SENT') => null,
    ApiException(status: 403) => 'Bạn không còn quyền ghi thu.',
    ApiException(status: 429) => 'Máy chủ đang bận. Đợi một lát rồi gửi lại.',
    ApiException(code: 'ORDER_CLOSED') =>
      'Đơn đã đóng nên không ghi thu được nữa.',
    ApiException(code: 'PAYMENT_EXCEEDS_BALANCE') =>
      'Đơn chỉ còn thiếu ít hơn số vừa nhập, có thể vừa có người thu.',
    ApiException(code: 'IDEMPOTENCY_KEY_REUSED') =>
      'Máy chủ đã có một lệnh cùng khoá này, khoản thu có thể đã được ghi.',
    ApiException(code: 'DUPLICATE') => switch (usedByOrder(error)) {
      final code? => 'Mã giao dịch này đã ghi ở đơn $code.',
      null => 'Mã giao dịch này đã được ghi rồi.',
    },
    ApiException(code: 'BILL_ALREADY_ATTACHED') =>
      'Ảnh bill này đã gắn vào một khoản của '
          '${switch (usedByOrder(error)) {
            final code? => 'đơn $code',
            null => 'đơn khác',
          }}. Cùng một ảnh thường là cùng một lần chuyển tiền.',
    ApiException(status: 404) =>
      'Phương thức vừa ngừng dùng, ảnh bill hoặc đơn không còn.',
    ApiException(:final traceId) =>
      'Máy chủ không nhận lệnh này.'
          '${traceId == null ? '' : ' (Mã tra cứu: $traceId)'}',
  };
  if (text == null) return null;
  return uncertain
      ? '$text Lần gửi vẫn chưa rõ kết quả. Đóng, xem mục Thanh toán của đơn '
            'trước khi thu lại.'
      : '$text Chưa ghi khoản nào. Đóng để xem lại.';
}

String paymentMethodText(PaymentMethod method) => switch (method.account) {
  final account? => '${method.name} ($account)',
  null => method.name,
};

/// Bước xem lại trước khi ghi thu.
class PaymentDialog extends StatefulWidget {
  const PaymentDialog({
    super.key,
    required this.order,
    required this.payment,
    required this.method,
    required this.resend,
    required this.duplicate,
    required this.warning,
    required this.facilityName,
    required this.idempotencyKey,
    required this.uncertain,
    required this.openOrder,
    required this.send,
  });

  final OrderDetail order;
  final NewPayment payment;
  final PaymentMethod method;

  /// Gửi lại một lần trước chưa rõ kết quả: Còn lại của đơn có thể đã trừ khoản
  /// này.
  final bool resend;

  /// Đang ghi thêm dù máy chủ nghi trùng: phải có lý do.
  final bool duplicate;

  /// Câu nhắc lần gửi trước, null khi không có.
  final String? warning;
  final String? facilityName;
  final String idempotencyKey;

  /// Còn lần gửi nào của khoá này chưa rõ kết quả không.
  final bool Function() uncertain;
  final void Function(int code) openOrder;
  final Future<PaymentReply> Function(String? reason, String idempotencyKey)
  send;

  @override
  State<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<PaymentDialog> {
  final _reason = TextEditingController();
  String? _reasonError;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool _validate() {
    final reason = _reason.text.trim();
    setState(() {
      _reasonError = reason.isEmpty
          ? 'Hãy ghi vì sao đây là khoản khác'
          : reason.length > 500
          ? 'Lý do tối đa 500 ký tự'
          : null;
    });
    return _reasonError == null;
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.order.summary;
    final balance = summary.money?.balance;
    final warning = widget.warning;
    return WriteDialog<PaymentReply>(
      title: 'Thu tiền, đơn ${summary.code}',
      facilityName: widget.facilityName,
      submitLabel: widget.resend
          ? 'Gửi lại'
          : widget.duplicate
          ? 'Vẫn ghi thu'
          : 'Ghi đã thu',
      closeLabel: widget.resend ? 'Đóng' : 'Sửa lại',
      idempotencyKey: widget.idempotencyKey,
      validate: widget.duplicate ? _validate : null,
      rejectionText: (e) => paymentRejection(e, uncertain: widget.uncertain()),
      rejectionAction: (e) => switch (usedByOrder(e)) {
        final code? when code != summary.code => (
          label: 'Mở đơn $code',
          run: () => widget.openOrder(code),
        ),
        _ => null,
      },
      send: (key) =>
          widget.send(widget.duplicate ? _reason.text.trim() : null, key),
      content: (locked) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            orderRoomText(summary),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (summary.guestName.isNotEmpty) Text('Khách ${summary.guestName}'),
          PaymentText(widget.payment, widget.method),
          if (widget.resend)
            const Text(
              'Đây là lần gửi trước, giữ nguyên nội dung. Nếu máy chủ đã ghi rồi '
              'thì không ghi thêm.',
            )
          else ...[
            if (balance != null) ...[
              Text('Còn lại đang là ${formatDong(balance)}'),
              BalanceAfter(balance - widget.payment.amount),
            ],
            if (widget.method.bankTransfer &&
                widget.payment.billFileIds.isEmpty)
              const Text(
                'Chưa có ảnh bill, chỉ thu ngân hoặc chủ bổ sung được trên web.',
                style: TextStyle(color: AppColors.warningText),
              ),
            if (warning != null)
              Text(
                warning,
                style: const TextStyle(color: AppColors.warningText),
              ),
          ],
          if (widget.duplicate) ...[
            const Text('Vì sao đây là khoản khác?'),
            OrderTextField(
              _reason,
              'Lý do',
              enabled: !locked,
              error: _reasonError,
              maxLines: 4,
            ),
            const MutedText(
              'Không gõ tên, số điện thoại hay số tài khoản của khách.',
            ),
          ],
        ],
      ),
    );
  }
}

/// Nội dung khoản thu, ở hộp xem lại và khi đang chờ rõ kết quả.
class PaymentText extends StatelessWidget {
  const PaymentText(this.payment, this.method, {super.key});

  final NewPayment payment;
  final PaymentMethod method;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(
        'Thu ${formatDong(payment.amount)}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      Text(paymentMethodText(method)),
      if (payment.bankRef case final ref?) Text('Mã giao dịch: $ref'),
      if (payment.note case final note?) Text('Ghi chú: $note'),
      if (payment.duplicateReason case final reason?)
        Text('Lý do ghi thêm: $reason'),
      if (payment.billFileIds.isNotEmpty)
        Text('Kèm ${payment.billFileIds.length} ảnh bill'),
    ],
  );
}

enum DuplicateChoice { viewOrder, addAnyway }

/// Máy chủ nghi trùng. Đóng kèm việc chọn làm, null là thôi.
class SuspectedPaymentDialog extends StatelessWidget {
  const SuspectedPaymentDialog({
    super.key,
    required this.amount,
    required this.found,
    required this.username,
    required this.uncertain,
  });

  final int amount;
  final SuspectedPayment found;

  /// Người đang đăng nhập.
  final String username;

  /// Một lần gửi trước của chính khoản đang thu vẫn chưa rõ kết quả.
  final bool uncertain;

  @override
  Widget build(BuildContext context) {
    final (:id, :recordedBy, :recordedAt) = found;
    final mine = recordedBy == 'user:$username';
    void close(DuplicateChoice choice) => Navigator.of(context).pop(choice);
    return AlertDialog(
      scrollable: true,
      title: const Text('Đơn vừa ghi đúng số tiền này'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            [
              if (id != null) 'Khoản $id:' else 'Khoản đã có:',
              formatDong(amount),
              if (recordedBy != null)
                'ghi bởi ${mine ? 'bạn' : actorName(recordedBy)}',
              if (recordedAt != null)
                'lúc ${formatVietnamDateTime(recordedAt)}',
            ].join(' '),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            mine
                ? 'Có thể chính là lần bạn vừa gửi.'
                : 'Có thể người khác vừa ghi hộ.',
            style: const TextStyle(color: AppColors.warningText),
          ),
          Text(
            uncertain
                ? 'Lần gửi lại chưa được ghi, lần đầu vẫn chưa rõ kết quả.'
                : 'Khoản mới chưa được ghi.',
          ),
          const Text('Chỉ thu thêm khi khách trả hai lần cùng số tiền.'),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () => close(DuplicateChoice.addAnyway),
          child: const Text('Vẫn thu thêm'),
        ),
        FilledButton(
          onPressed: () => close(DuplicateChoice.viewOrder),
          child: const Text('Xem lại đơn'),
        ),
      ],
    );
  }
}
