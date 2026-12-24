import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/write_dialog.dart';
import '../data/order.dart';
import 'order_widgets.dart';

/// Kết quả một hộp: máy chủ đã ghi, hoặc còn đòi xác nhận.
class StayReply {
  const StayReply.needsConfirm(String text) : confirmText = text;
  const StayReply._() : confirmText = null;

  static const done = StayReply._();

  /// Câu cảnh báo của máy chủ; chưa ghi gì.
  final String? confirmText;
}

const _reasonMaxLength = 500;

/// Dòng nhắc khi lúc nhận phòng lệch giờ trên đơn, null khi không cần. Máy chủ
/// không chặn việc này.
String? checkInReminder(OrderSummary order, DateTime now) {
  if (!now.isBefore(order.checkOutAt)) {
    return 'Đã qua giờ trả trên đơn. Kiểm tra lại có đúng đơn này không.';
  }
  if (vietnamDateOf(now) != vietnamDateOf(order.checkInAt)) {
    return 'Hôm nay ${formatDateDisplay(vietnamToday(now))}, '
        'khác ngày nhận trên đơn.';
  }
  if (order.checkInAt.difference(now) > const Duration(hours: 1)) {
    return 'Bây giờ ${formatVietnamTime(now)}, khách tới sớm hơn giờ nhận '
        'trên đơn.';
  }
  return null;
}

class CheckInDialog extends StatelessWidget {
  const CheckInDialog({
    super.key,
    required this.order,
    required this.facilityName,
    required this.now,
    required this.onOpenRooms,
    required this.send,
  });

  final OrderSummary order;
  final String? facilityName;
  final DateTime now;
  final VoidCallback? onOpenRooms;
  final Future<StayReply> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final openRooms = onOpenRooms;
    return WriteDialog(
      title: 'Nhận phòng đơn ${order.code}',
      facilityName: facilityName,
      submitLabel: 'Nhận phòng',
      rejectionAction: (error) =>
          error.code == 'ROOM_NOT_CLEAN' && openRooms != null
          ? (label: 'Mở Dọn phòng', run: openRooms)
          : null,
      send: send,
      content: (_) => _Lines([
        ..._orderLines(order),
        Text('Giờ nhận ${formatVietnamDateTime(order.checkInAt)}'),
        Text('Giờ trả ${formatVietnamDateTime(order.checkOutAt)}'),
        if (checkInReminder(order, now) case final reminder?)
          _Warning(reminder),
        const Text(
          'Kiểm tra đúng đơn, đúng phòng: nhận rồi không hoàn tác được.',
        ),
      ]),
    );
  }
}

class CheckOutDialog extends StatelessWidget {
  const CheckOutDialog({
    super.key,
    required this.order,
    required this.facilityName,
    required this.send,
  });

  final OrderSummary order;
  final String? facilityName;
  final Future<StayReply> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final money = order.money;
    return WriteDialog(
      title: 'Trả phòng đơn ${order.code}',
      facilityName: facilityName,
      submitLabel: 'Trả phòng',
      // Câu của máy chủ có số tiền. Không dùng cho ai cả: quyền xem tiền có thể
      // vừa bị rút, còn người được xem thì đóng hộp là thấy số mới
      rejectionText: (error) => error.code == 'BALANCE_NOT_ZERO'
          ? 'Đơn chưa cân tiền nên chưa trả phòng được. '
                '${money == null ? 'Nhờ người thu tiền kiểm tra.' : 'Đóng để xem số còn lại.'}'
          : null,
      send: send,
      content: (_) => _Lines([
        ..._orderLines(order),
        if (money != null) ...[
          Text('Tổng đơn: ${formatDong(money.orderTotal)}'),
          Text('Đã thu: ${formatDong(money.paid)}'),
          if (money.refunded != 0)
            Text('Đã hoàn: ${formatDong(money.refunded)}'),
          Text(
            'Còn lại: ${formatDong(money.balance)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
        const Text('Đơn chuyển sang Hoàn thành, phòng thường chuyển sang Bẩn.'),
      ]),
    );
  }
}

class UndoCheckOutDialog extends StatelessWidget {
  const UndoCheckOutDialog({
    super.key,
    required this.detail,
    required this.facilityName,
    required this.now,
    required this.send,
  });

  final OrderDetail detail;
  final String? facilityName;
  final DateTime now;
  final Future<StayReply> Function(String reason, String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final order = detail.summary;
    final out = detail.actualCheckOutAt;
    return _ReasonDialog(
      title: 'Hoàn tác trả phòng đơn ${order.code}',
      facilityName: facilityName,
      submitLabel: 'Hoàn tác',
      emptyText: 'Hãy ghi lý do hoàn tác',
      send: send,
      lines: [
        ..._orderLines(order),
        if (out != null) Text('Đã trả phòng ${formatVietnamDateTime(out)}'),
        if (out != null && vietnamDateOf(out) != vietnamToday(now))
          const _Warning(
            'Đơn đã trả từ ngày khác. Báo cáo đã xem trước đó có thể đổi.',
          ),
        const Text(
          'Đơn về Đang lưu trú để sửa tiếp. Trạng thái dọn của phòng giữ '
          'nguyên. Sửa xong phải bấm Trả phòng lại.',
        ),
      ],
    );
  }
}

/// Câu thay cho câu máy chủ khi huỷ, báo khách không đến bị từ chối. Câu
/// `REFUND_MISMATCH` của máy chủ có số tiền, không dùng cho ai cả: quyền xem
/// tiền có thể vừa bị rút.
String? _closeOrderRejection(
  ApiException error, {
  required bool seesMoney,
}) => switch (error.code) {
  'VERSION_CONFLICT' =>
    'Đơn vừa được người khác sửa nên lệnh chưa được ghi. '
        'Đóng để xem đơn mới.',
  'REFUND_MISMATCH' =>
    'Đơn đang giữ tiền của khách nên chưa huỷ được trên app. '
        '${seesMoney ? _cancelOnWebText : 'Nhờ người được xem tiền huỷ trên web.'}',
  _ => null,
};

const _cancelOnWebText =
    'Huỷ trên web để chọn hoàn lại hay giữ lại: huỷ rồi thì không hoàn '
    'được nữa.';

/// Vì sao app không huỷ đơn đang giữ [held] đồng của khách.
String cancelBlockedText(int held) => held > 0
    ? 'Đơn đang giữ ${formatDong(held)} của khách. $_cancelOnWebText'
    : 'Đơn đã hoàn nhiều hơn đã thu ${formatDong(-held)}. '
          'Kiểm tra sổ thanh toán trên web trước khi huỷ.';

class CancelOrderDialog extends StatelessWidget {
  const CancelOrderDialog({
    super.key,
    required this.detail,
    required this.facilityName,
    required this.send,
  });

  final OrderDetail detail;
  final String? facilityName;
  final Future<StayReply> Function(String reason, String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final order = detail.summary;
    return _ReasonDialog(
      title: 'Huỷ đơn ${order.code}',
      facilityName: facilityName,
      submitLabel: 'Huỷ đơn',
      closeLabel: 'Không huỷ',
      emptyText: 'Hãy ghi lý do huỷ',
      rejectionText: (e) =>
          _closeOrderRejection(e, seesMoney: order.money != null),
      send: send,
      lines: [
        ..._closeOrderLines(detail),
        Text(
          order.money == null
              ? 'Đơn đang giữ tiền của khách thì máy chủ sẽ không cho huỷ '
                    'trên app.'
              : 'Đơn không giữ tiền của khách.',
        ),
        _Warning('Huỷ rồi không lùi lại được.${_roomFreedText(order)}'),
      ],
    );
  }
}

class NoShowDialog extends StatelessWidget {
  const NoShowDialog({
    super.key,
    required this.detail,
    required this.facilityName,
    required this.now,
    required this.send,
  });

  final OrderDetail detail;
  final String? facilityName;
  final DateTime now;
  final Future<StayReply> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final order = detail.summary;
    final held = order.money?.held;
    return WriteDialog(
      title: 'Khách không đến, đơn ${order.code}',
      facilityName: facilityName,
      submitLabel: 'Khách không đến',
      rejectionText: (e) => _closeOrderRejection(e, seesMoney: held != null),
      send: send,
      content: (_) => _Lines([
        ..._closeOrderLines(detail),
        Text(
          held == null
              ? 'Tiền khách đã trả (nếu có) được giữ lại hết, không hoàn.'
              : held > 0
              ? 'Giữ lại hết ${formatDong(held)} khách đã trả, không hoàn.'
              : 'Đơn không giữ tiền của khách.',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (now.isBefore(order.checkInAt))
          const _Warning(
            'Theo giờ trên máy này thì chưa tới giờ nhận phòng. Máy chủ chỉ '
            'nhận lệnh khi đã qua giờ nhận.',
          ),
        _Warning(
          'Không lùi lại được, cũng không hoàn tiền được nữa.'
          '${_roomFreedText(order)}',
        ),
      ]),
    );
  }
}

/// Đơn chưa xếp phòng thì không chiếm phòng nào.
String _roomFreedText(OrderSummary order) =>
    order.unassigned ? '' : ' Phòng được mở bán lại.';

List<Widget> _closeOrderLines(OrderDetail detail) => [
  ..._orderLines(detail.summary),
  Text('Giờ nhận ${formatVietnamDateTime(detail.summary.checkInAt)}'),
  Text('Giờ trả ${formatVietnamDateTime(detail.summary.checkOutAt)}'),
  if (detail.sameBooking.isNotEmpty)
    const Text('Các đơn khác cùng lần đặt giữ nguyên.'),
];

class DeleteServiceDialog extends StatelessWidget {
  const DeleteServiceDialog({
    super.key,
    required this.order,
    required this.line,
    required this.facilityName,
    required this.send,
  });

  final OrderSummary order;
  final OrderServiceLine line;
  final String? facilityName;
  final Future<StayReply> Function(String reason, String idempotencyKey) send;

  @override
  Widget build(BuildContext context) => _ReasonDialog(
    title: 'Xoá ${line.name}',
    facilityName: facilityName,
    submitLabel: 'Xoá dòng',
    closeLabel: 'Không xoá',
    emptyText: 'Hãy ghi lý do xoá',
    helperText: 'Không gõ tên hay số điện thoại khách.',
    rejectionText: (e) => switch (e.status) {
      403 => 'Quyền của bạn vừa thay đổi. Đóng để xem lại đơn.',
      404 => 'Không còn dòng dịch vụ này. Đóng để xem lại.',
      422 => 'Máy chủ không nhận lý do này. Đóng rồi thử lại.',
      _ => null,
    },
    send: send,
    lines: [
      ..._orderLines(order),
      Text(
        '${line.name}: ${line.quantity} × ${formatDong(line.unitPrice)} = '
        '${formatDong(line.lineTotal)}',
      ),
      if (order.money case final money?)
        BalanceAfter(money.balance - line.lineTotal),
      const Text('Dòng vẫn hiện trong đơn, ghi là đã xoá.'),
    ],
  );
}

/// Hộp ghi có ô lý do bắt buộc.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.facilityName,
    required this.submitLabel,
    this.closeLabel = 'Huỷ',
    required this.emptyText,
    this.helperText,
    this.rejectionText,
    required this.lines,
    required this.send,
  });

  final String title;
  final String? facilityName;
  final String submitLabel;
  final String closeLabel;

  /// Câu báo khi chưa có lý do.
  final String emptyText;
  final String? helperText;
  final String? Function(ApiException error)? rejectionText;

  /// Nội dung phía trên ô lý do.
  final List<Widget> lines;
  final Future<StayReply> Function(String reason, String idempotencyKey) send;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason = TextEditingController();
  final _focus = FocusNode();

  /// Đã bấm gửi khi chưa có lý do.
  bool _emptyRejected = false;

  String get _text => _reason.text.trim();

  String? get _error => _text.length > _reasonMaxLength
      ? 'Lý do dài ${_text.length} ký tự, tối đa $_reasonMaxLength.'
      : _text.isEmpty && _emptyRejected
      ? widget.emptyText
      : null;

  bool _validate() {
    setState(() => _emptyRejected = true);
    if (_error == null) return true;
    _focus.requestFocus();
    return false;
  }

  @override
  void dispose() {
    _reason.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WriteDialog(
    title: widget.title,
    facilityName: widget.facilityName,
    submitLabel: widget.submitLabel,
    closeLabel: widget.closeLabel,
    validate: _validate,
    rejectionText: widget.rejectionText,
    send: (key) => widget.send(_text, key),
    content: (locked) => _Lines([
      ...widget.lines,
      TextField(
        controller: _reason,
        focusNode: _focus,
        enabled: !locked,
        minLines: 1,
        maxLines: 4,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: 'Lý do',
          helperText: widget.helperText,
          helperMaxLines: 3,
          errorText: _error,
        ),
        onChanged: (_) => setState(() {}),
      ),
    ]),
  );
}

/// Phòng đang có khách sau, máy chủ đòi xác nhận lần nữa.
class ConfirmUndoDialog extends StatelessWidget {
  const ConfirmUndoDialog({
    super.key,
    required this.order,
    required this.facilityName,
    required this.text,
    required this.reason,
    required this.send,
  });

  final OrderSummary order;
  final String? facilityName;

  /// Câu của máy chủ, có mã đơn đang ở.
  final String text;
  final String reason;
  final Future<StayReply> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) => WriteDialog(
    title: 'Phòng ${order.roomCode} đang có khách khác',
    facilityName: facilityName,
    submitLabel: 'Vẫn hoàn tác',
    send: send,
    content: (_) => _Lines([
      _Warning(text),
      const Text(
        'Khi trả phòng lại đơn này, phòng của khách đang ở không bị đổi '
        'sang Bẩn.',
      ),
      Text('Lý do: $reason'),
    ]),
  );
}

List<Widget> _orderLines(OrderSummary order) => [
  Text(
    orderRoomText(order),
    style: const TextStyle(fontWeight: FontWeight.w600),
  ),
  if (order.guestName.isNotEmpty) Text('Khách ${order.guestName}'),
];

class _Lines extends StatelessWidget {
  const _Lines(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: children,
  );
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: AppColors.warningText));
}
