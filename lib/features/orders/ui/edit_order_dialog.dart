import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/write_dialog.dart';
import '../../room_search/ui/room_search_form.dart' show formatStayLength;
import '../data/booking_repository.dart';
import '../data/order.dart';
import 'new_order_dialog.dart' show overlappingOrder;
import 'order_widgets.dart';

/// Câu thay cho câu máy chủ khi không sửa được đơn, null thì giữ câu máy chủ.
/// 403 và 422 của máy chủ có thể nêu giá hệ thống, nên không dùng.
String? editOrderRejection(ApiException error) => switch (error) {
  ApiException(status: 403) =>
    'Giá hoặc quyền của bạn vừa thay đổi nên chưa lưu được. Đóng để xem lại.',
  ApiException(status: 422) =>
    'Máy chủ không nhận thay đổi này, có thể vì giá vừa thay đổi. '
        'Đóng để xem lại.',
  ApiException(code: 'VERSION_CONFLICT') =>
    'Đơn vừa được sửa ở nơi khác nên chưa lưu. Đóng để xem bản mới.',
  _ => null,
};

/// Còn lại của đơn sau khi lưu. Khách trả thừa thì nói rõ phải làm gì.
class BalanceAfter extends StatelessWidget {
  const BalanceAfter(this.balance, {super.key});

  final int balance;

  @override
  Widget build(BuildContext context) => balance < 0
      ? Text(
          'Khách trả thừa ${formatDong(-balance)}, phải hoàn cho khách '
          'rồi mới trả phòng được.',
          style: const TextStyle(color: AppColors.warningText),
        )
      : Text('Còn lại sau khi lưu ${orderBalanceText(balance).value}');
}

/// Bước xem lại của màn sửa đơn. Chỉ liệt kê cái [changes] gửi đi.
class EditOrderDialog extends StatelessWidget {
  const EditOrderDialog({
    super.key,
    required this.before,
    required this.changes,
    required this.roomLabel,
    required this.sourceName,
    required this.systemPrice,
    required this.facilityName,
    required this.now,
    required this.idempotencyKey,
    required this.onOpenOrder,
    required this.send,
  });

  final OrderDetail before;
  final OrderChanges changes;

  /// Tên phòng mới, nguồn mới; null khi không đổi.
  final String? roomLabel;
  final String? sourceName;

  /// Giá máy chủ tính cho chỗ ở sau khi sửa, null khi chưa có bảng giá.
  final int? systemPrice;
  final String? facilityName;
  final DateTime now;
  final String idempotencyKey;
  final void Function(int code) onOpenOrder;
  final Future<bool> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) => WriteDialog<bool>(
    title: 'Sửa đơn ${before.summary.code}',
    facilityName: facilityName,
    submitLabel: 'Lưu thay đổi',
    closeLabel: 'Sửa lại',
    idempotencyKey: idempotencyKey,
    rejectionText: editOrderRejection,
    rejectionAction: (e) => switch (overlappingOrder(e)) {
      final code? => (label: 'Mở đơn $code', run: () => onOpenOrder(code)),
      null => null,
    },
    send: send,
    content: (_) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [..._stay(), ..._guest(), ..._money()],
    ),
  );

  static Widget _warning(String text) =>
      Text(text, style: const TextStyle(color: AppColors.warningText));

  List<Widget> _stay() {
    final order = before.summary;
    final newIn = changes.checkInAt, newOut = changes.checkOutAt;
    final checkIn = newIn ?? order.checkInAt;
    final checkOut = newOut ?? order.checkOutAt;
    return [
      if (roomLabel case final room?) ...[
        Text(
          order.unassigned
              ? 'Xếp vào phòng $room'
              : 'Phòng ${order.roomCode} → $room',
        ),
        if (order.status == OrderStatus.inStay)
          _warning('Khách đang ở, phải chuyển khách sang phòng mới.'),
      ],
      if (newIn != null)
        Text(
          'Giờ nhận ${formatVietnamDateTime(order.checkInAt)} → '
          '${formatVietnamDateTime(newIn)}',
        ),
      if (newOut != null)
        Text(
          'Giờ trả ${formatVietnamDateTime(order.checkOutAt)} → '
          '${formatVietnamDateTime(newOut)}',
        ),
      if (newIn != null || newOut != null)
        Text('Thời lượng mới ${formatStayLength(checkIn, checkOut)}'),
      if (newIn != null &&
          order.status == OrderStatus.isNew &&
          newIn.isBefore(now))
        _warning('Giờ nhận đã qua. Kiểm tra lại ngày giờ.'),
      if (newOut != null && newOut.isBefore(now))
        _warning('Giờ trả đã qua. Kiểm tra lại ngày giờ.'),
      if (changes.guestCount case final guests?)
        Text('Số khách ${before.guestCount} → $guests'),
    ];
  }

  List<Widget> _guest() {
    String orNone(String? text) =>
        text == null || text.trim().isEmpty ? 'không có' : text;
    return [
      if (changes.guestName case final name?)
        Text('Tên khách ${orNone(before.summary.guestName)} → $name'),
      if (changes.phone case final phone?) ...[
        Text('Điện thoại ${orNone(before.phone)} → $phone'),
        const Text('Đơn sẽ chuyển sang hồ sơ khách của số mới.'),
      ],
      if (sourceName case final source?)
        Text('Nguồn ${orNone(before.summary.sourceName)} → $source'),
      if (changes.note case final note?) ...[
        Text('Ghi chú cũ: ${orNone(before.note)}'),
        Text(note.isEmpty ? 'Ghi chú sẽ bị xoá' : 'Ghi chú mới: $note'),
      ],
    ];
  }

  List<Widget> _money() {
    final money = before.summary.money;
    if (money == null) return const [];
    const strong = TextStyle(fontWeight: FontWeight.w600);
    final old = formatDong(money.roomCharge);
    final charge = changes.roomCharge;
    final reason = changes.priceReason;
    final system = systemPrice;
    final oldReason = before.priceOverrideReason;
    return [
      if (charge == null || charge == money.roomCharge)
        Text('Tiền phòng giữ nguyên $old', style: strong)
      else
        Text('Tiền phòng $old → ${formatDong(charge)}', style: strong),
      if (charge != null && before.priceOverridden && charge == systemPrice)
        _warning(
          'Giá cũ là giá chốt tay${oldReason == null ? '' : ' ($oldReason)'}, '
          'sẽ thay bằng giá hệ thống.',
        ),
      if (charge != null && charge != systemPrice)
        _warning(
          system == null
              ? 'Phòng chưa có giá hệ thống.'
              : 'Giá chốt tay, giá hệ thống ${formatDong(system)}.',
        ),
      if (reason != null) Text('Lý do chốt giá: $reason'),
      BalanceAfter(
        money.balance + (charge ?? money.roomCharge) - money.roomCharge,
      ),
    ];
  }
}
