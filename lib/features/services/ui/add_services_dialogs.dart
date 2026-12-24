import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/write_dialog.dart';
import '../../orders/data/order.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/service_repository.dart';

const maxServiceQuantity = 1000;

/// Một dòng sắp gửi, kèm tên và dòng cũ để hiện. So sánh được.
typedef ServiceDraft = ({
  String name,
  NewServiceLine line,

  /// Số lượng của dòng cũ cùng ngày, null khi không có.
  int? existingQuantity,
});

/// [existingLineId]: chưa ghi dòng nào vì đơn vừa có dòng này. Null là đã ghi.
typedef AddServicesReply = ({int? existingLineId});

/// Câu thay cho câu máy chủ, null thì giữ. Câu 422 và câu báo trùng của máy chủ có
/// giá. Lệnh gửi lại bị 403 thì lần trước vẫn có thể đã ghi, nên không nói chưa ghi.
String? serviceRejection(ApiException error) => switch (error) {
  ApiException(status: 403) =>
    'Quyền của bạn vừa thay đổi. Đóng để xem lại đơn.',
  ApiException(status: 422) =>
    'Máy chủ không nhận lệnh này, có thể vì dịch vụ vừa ngừng bán hoặc dòng '
        'cũ vừa đổi. Đóng để xem lại.',
  ApiException(code: 'SERVICE_LINE_EXISTS') =>
    'Đơn vừa có dịch vụ này cùng ngày. Đóng để xem lại.',
  ApiException(status: 404) =>
    'Dịch vụ hoặc đơn này không còn. Đóng để xem lại.',
  _ => null,
};

/// Bước xem lại trước khi ghi dịch vụ.
class AddServicesDialog extends StatelessWidget {
  const AddServicesDialog({
    super.key,
    required this.order,
    required this.drafts,
    required this.resend,
    required this.facilityName,
    required this.idempotencyKey,
    required this.send,
  });

  final OrderDetail order;
  final List<ServiceDraft> drafts;

  /// Gửi lại một lần trước chưa rõ kết quả: Còn lại của đơn có thể đã tính cả
  /// các dòng này.
  final bool resend;
  final String? facilityName;
  final String idempotencyKey;
  final Future<AddServicesReply> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final summary = order.summary;
    final money = summary.money;
    final total = draftsTotal(drafts);
    return WriteDialog<AddServicesReply>(
      title: 'Thêm dịch vụ, đơn ${summary.code}',
      facilityName: facilityName,
      submitLabel: resend ? 'Gửi lại' : 'Ghi dịch vụ',
      closeLabel: resend ? 'Đóng' : 'Sửa lại',
      idempotencyKey: idempotencyKey,
      rejectionText: serviceRejection,
      send: send,
      content: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            orderRoomText(summary),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (summary.guestName.isNotEmpty) Text('Khách ${summary.guestName}'),
          for (final draft in drafts) ServiceDraftText(draft),
          Text(
            'Tổng thêm ${formatDong(total)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (resend)
            const Text(
              'Đây là lần gửi trước, giữ nguyên nội dung và giá. Nếu máy chủ đã '
              'ghi rồi thì không ghi thêm.',
            )
          else if (money != null)
            BalanceAfter(money.balance + total),
        ],
      ),
    );
  }
}

int draftsTotal(List<ServiceDraft> drafts) =>
    drafts.fold(0, (sum, d) => sum + d.line.quantity * d.line.unitPrice);

class ServiceDraftText extends StatelessWidget {
  const ServiceDraftText(this.draft, {super.key});

  final ServiceDraft draft;

  @override
  Widget build(BuildContext context) {
    final line = draft.line;
    final old = draft.existingQuantity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${draft.name}: ${line.quantity} × ${formatDong(line.unitPrice)} = '
          '${formatDong(line.quantity * line.unitPrice)}',
        ),
        if (old != null)
          Text(switch (line.onExisting) {
            OnExisting.merge =>
              'Cộng vào dòng cũ, từ $old thành ${old + line.quantity}',
            _ => 'Thêm dòng mới, dòng cũ $old giữ nguyên',
          }, style: const TextStyle(color: AppColors.warningText)),
      ],
    );
  }
}

/// Đơn đã có dịch vụ đó cùng ngày. Đóng kèm cách ghi, null là thôi. Không gợi ý
/// sẵn cách nào: đây cũng là dấu hiệu dịch vụ đã được ghi rồi.
class ExistingLineDialog extends StatelessWidget {
  const ExistingLineDialog({
    super.key,
    required this.name,
    required this.adding,
    required this.unitPrice,
    required this.existing,
    required this.username,
  });

  final String name;
  final int adding;
  final int unitPrice;
  final OrderServiceLine existing;

  /// Người đang đăng nhập.
  final String username;

  /// Vì sao không cộng được, null khi cộng được.
  String? get _mergeBlocked => existing.unitPrice != unitPrice
      ? 'Dòng cũ khác đơn giá nên không cộng vào được.'
      : existing.quantity + adding > maxServiceQuantity
      ? 'Cộng vào thì quá $maxServiceQuantity nên không cộng được.'
      : null;

  @override
  Widget build(BuildContext context) {
    final mine = existing.createdBy == 'user:$username';
    final at = existing.createdAt;
    final note = existing.note;
    final blocked = _mergeBlocked;
    void close(OnExisting? choice) => Navigator.of(context).pop(choice);
    return AlertDialog(
      scrollable: true,
      title: Text('Đơn đã có $name'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            'Dòng đang có: ${existing.quantity} × '
            '${formatDong(existing.unitPrice)}, ngày '
            '${formatDateDisplay(existing.serviceDate)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            [
              'Ghi bởi ${mine ? 'bạn' : actorName(existing.createdBy)}',
              if (at != null) 'lúc ${formatVietnamDateTime(at)}',
            ].join(' '),
          ),
          if (note != null) Text('Ghi chú: $note'),
          Text(
            mine
                ? 'Nếu bạn vừa gửi mà chưa thấy kết quả thì dòng này có thể '
                      'chính là lần đó. Khi đó bấm Thôi.'
                : 'Có thể người khác vừa ghi hộ. Hỏi lại trước khi thêm.',
            style: const TextStyle(color: AppColors.warningText),
          ),
          Text('Bạn đang thêm $adding × ${formatDong(unitPrice)}.'),
          if (blocked != null) Text(blocked),
        ],
      ),
      actions: [
        TextButton(onPressed: () => close(null), child: const Text('Thôi')),
        OutlinedButton(
          onPressed: () => close(OnExisting.newLine),
          child: const Text('Thêm dòng mới'),
        ),
        if (blocked == null)
          OutlinedButton(
            onPressed: () => close(OnExisting.merge),
            child: const Text('Cộng vào dòng cũ'),
          ),
      ],
    );
  }
}
