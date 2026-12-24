import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../../core/time/vietnam_time.dart';
import '../data/order.dart';

/// Chữ phụ, màu nhạt.
class OrderMutedText extends StatelessWidget {
  const OrderMutedText(this.data, {super.key});

  final String data;

  @override
  Widget build(BuildContext context) => Text(
    data,
    style: Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: AppColors.textMuted),
  );
}

/// Trạng thái đơn, khác nhau ở cả chữ lẫn biểu tượng. Loại lạ hiện nguyên mã.
class OrderStatusBadge extends StatelessWidget {
  const OrderStatusBadge({super.key, required this.statusCode});

  final String statusCode;

  @override
  Widget build(BuildContext context) {
    final status = OrderStatus.fromWire(statusCode);
    final (icon, color) = switch (status) {
      OrderStatus.isNew => (Icons.fiber_new_outlined, AppColors.infoText),
      OrderStatus.inStay => (Icons.bed_outlined, AppColors.okText),
      OrderStatus.completed => (
        Icons.check_circle_outline,
        AppColors.neutralText,
      ),
      OrderStatus.cancelled => (Icons.cancel_outlined, AppColors.errorText),
      OrderStatus.noShow => (Icons.person_off_outlined, AppColors.warningText),
      null => (Icons.help_outline, AppColors.neutralText),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 18, color: color),
        Flexible(
          child: Text(
            status?.label ?? statusCode,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// Phòng của đơn; đơn chưa xếp phòng thì nói rõ, không ghi như đang giữ phòng.
String orderRoomText(OrderSummary order) => order.unassigned
    ? 'Phòng chưa xếp (trước ở ${order.roomCode})'
    : 'Phòng ${order.roomCode}';

/// Số còn lại đúng như máy chủ trả; âm là phải hoàn khách.
({String label, String value}) orderBalanceText(int balance) => balance < 0
    ? (label: 'Phải hoàn khách', value: formatDong(-balance))
    : (label: 'Còn lại', value: formatDong(balance));

/// Thẻ đơn trong danh sách, bấm để xem chi tiết.
class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    this.facilityName,
    required this.onOpen,
  });

  final OrderSummary order;
  final String? facilityName;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final money = order.money;
    final balance = money == null ? null : orderBalanceText(money.balance);
    final facilityName = this.facilityName;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: Card(
            semanticContainer: false,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text('Đơn ${order.code}', style: text.titleMedium),
                        OrderStatusBadge(statusCode: order.statusCode),
                      ],
                    ),
                    if (order.guestName.isNotEmpty)
                      Text(order.guestName, style: text.bodyLarge),
                    Text(
                      [
                        orderRoomText(order),
                        ?facilityName,
                        if (order.groupSize > 1)
                          'lần đặt ${order.groupSize} phòng',
                      ].join(' · '),
                    ),
                    OrderMutedText(
                      'Nhận ${formatVietnamDateTime(order.checkInAt)}',
                    ),
                    OrderMutedText(
                      'Trả ${formatVietnamDateTime(order.checkOutAt)}',
                    ),
                    if (balance != null)
                      Text(
                        '${balance.label}: ${balance.value}',
                        style: text.titleSmall?.copyWith(
                          color: money!.balance > 0
                              ? AppColors.warningText
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
