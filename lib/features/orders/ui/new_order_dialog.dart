import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/write_dialog.dart';
import '../../room_search/ui/room_search_form.dart' show formatStayLength;
import '../data/booking_repository.dart';

/// Câu thay cho câu máy chủ khi không tạo được đơn, null thì giữ câu máy chủ.
/// 403 và 422 của máy chủ có thể nêu giá hệ thống: không dùng cho ai cả, vì
/// quyền xem tiền có thể vừa bị rút.
String? newOrderRejection(ApiException error, {required bool maybeOurs}) =>
    switch (error) {
      ApiException(status: 403) =>
        'Giá hoặc quyền của bạn vừa thay đổi nên chưa tạo được đơn. '
            'Đóng để xem lại.',
      ApiException(status: 422) =>
        'Máy chủ không nhận đơn này, có thể vì giá vừa thay đổi. '
            'Đóng để xem lại.',
      ApiException(code: 'ORDER_OVERLAP') when maybeOurs =>
        '${error.displayMessage} Lần gửi trước chưa rõ kết quả, nên đây có thể '
            'là đơn bạn vừa tạo, cũng có thể là đơn của người khác. Mở đơn để '
            'xem.',
      _ => null,
    };

/// Mã đơn đang chiếm phòng, null khi máy chủ không nêu.
int? overlappingOrder(ApiException error) {
  final details = error.details;
  if (error.code != 'ORDER_OVERLAP' || details is! Map) return null;
  final code = details['orderCode'];
  return code is int ? code : null;
}

/// Bước xem lại. Hiện đúng những gì [order] gửi đi.
class NewOrderDialog extends StatelessWidget {
  const NewOrderDialog({
    super.key,
    required this.order,
    required this.roomCode,
    required this.facilityName,
    required this.sourceName,
    required this.systemPrice,
    required this.now,
    required this.idempotencyKey,
    required this.maybeOurs,
    required this.onOpenOrder,
    required this.send,
  });

  final NewOrder order;
  final String roomCode;
  final String facilityName;
  final String sourceName;

  /// Null khi chưa có bảng giá.
  final int? systemPrice;
  final DateTime now;
  final String idempotencyKey;

  /// Đã có lần gửi khác chưa rõ kết quả.
  final bool maybeOurs;
  final void Function(int code) onOpenOrder;
  final Future<int> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final system = systemPrice;
    return WriteDialog<int>(
      title: 'Tạo đơn phòng $roomCode',
      facilityName: facilityName,
      submitLabel: 'Tạo đơn',
      closeLabel: 'Sửa lại',
      idempotencyKey: idempotencyKey,
      rejectionText: (e) => newOrderRejection(e, maybeOurs: maybeOurs),
      rejectionAction: (e) => switch (overlappingOrder(e)) {
        final code? => (label: 'Mở đơn $code', run: () => onOpenOrder(code)),
        null => null,
      },
      send: send,
      content: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text('Giờ nhận ${formatVietnamDateTime(order.checkInAt)}'),
          Text('Giờ trả ${formatVietnamDateTime(order.checkOutAt)}'),
          Text(
            '${formatStayLength(order.checkInAt, order.checkOutAt)}, '
            '${order.guestCount} khách',
          ),
          if (order.checkInAt.isBefore(now))
            const Text(
              'Giờ nhận đã qua. Kiểm tra lại ngày giờ.',
              style: TextStyle(color: AppColors.warningText),
            ),
          Text('Khách ${order.guestName}'),
          if (order.phone case final phone?) Text('Điện thoại $phone'),
          Text('Nguồn $sourceName'),
          Text(
            'Tiền phòng ${formatDong(order.roomCharge)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (system != order.roomCharge)
            Text(
              system == null
                  ? 'Giá tự nhập, phòng chưa có giá hệ thống.'
                  : 'Giá chốt tay, giá hệ thống ${formatDong(system)}.',
              style: const TextStyle(color: AppColors.warningText),
            ),
          if (order.priceReason case final reason?)
            Text('Lý do chốt giá: $reason'),
          if (order.note case final note?) Text('Ghi chú: $note'),
          const Text('Đơn tạo ra chưa thu tiền.'),
        ],
      ),
    );
  }
}
