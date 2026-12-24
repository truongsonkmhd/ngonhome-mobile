import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/state_widgets.dart';
import '../../orders/data/order.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/room_calendar.dart';
import 'day_plan.dart';

/// Null khi người xem không được mở chi tiết đơn.
typedef OpenOrder = void Function(int code)?;

/// Một phòng trong ngày: thanh 24 giờ để nhìn nhanh, dưới là từng khoảng bằng
/// chữ. Thanh co theo bề ngang màn nên không phải kéo ngang.
class RoomDayCard extends StatelessWidget {
  const RoomDayCard({
    super.key,
    required this.day,
    required this.from,
    required this.to,
    required this.onOpen,
    this.onLock,
    this.onUnlock,
    this.busy = false,
  });

  final RoomDay day;
  final DateTime from;
  final DateTime to;
  final OpenOrder onOpen;

  /// Null khi không khoá được phòng này.
  final VoidCallback? onLock;

  /// Trả null khi không mở được khoá đó.
  final VoidCallback? Function(RoomLock lock)? onUnlock;

  /// Đang tải lại để mở hộp: nút còn đó nhưng chưa bấm được.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final room = day.room;
    final issue = day.issue;
    final typeName = room.typeName;
    final onLock = this.onLock;
    final onUnlock = this.onUnlock;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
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
                        Text('Phòng ${room.code}', style: text.titleMedium),
                        _Housekeeping(status: room.housekeepingStatus),
                      ],
                    ),
                    if (typeName != null) MutedText(typeName),
                    if (room.salesSuspended)
                      const _Line(
                        icon: Icons.block,
                        text: 'Đang ngừng bán',
                        color: AppColors.neutralText,
                      ),
                    if (issue != null)
                      _Line(
                        icon: Icons.error_outline,
                        text: issue,
                        color: AppColors.errorText,
                      ),
                    const SizedBox(height: 4),
                    ExcludeSemantics(
                      child: _DayBar(slots: day.slots, from: from, to: to),
                    ),
                  ],
                ),
              ),
              for (final order in day.previous)
                _OrderRow(
                  order: order,
                  title: 'Hết giờ trước ngày này, giờ dọn lấn sang',
                  onOpen: onOpen,
                ),
              for (final slot in day.slots)
                switch (slot) {
                  OrderSlot(:final order) => _OrderRow(
                    order: order,
                    title: _stayText(order, from, to),
                    onOpen: onOpen,
                  ),
                  OverrunSlot(:final order) => _TextRow(
                    icon: Icons.timer_off_outlined,
                    color: AppColors.errorText,
                    text:
                        '${_slotText(slot, to)}: đơn ${order.code} chưa trả '
                        'phòng',
                  ),
                  LockSlot(:final lock) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _LockRow(lock: lock, title: _slotText(slot, to)),
                      if (onUnlock?.call(lock) case final open?)
                        _CardButton(
                          icon: Icons.lock_open,
                          label: 'Mở khoá',
                          semanticsLabel:
                              'Mở khoá phòng ${room.code}, ${lock.kindLabel}, '
                              'từ ${formatVietnamDateTime(lock.startsAt)}',
                          onPressed: busy ? null : open,
                        ),
                    ],
                  ),
                  FreeSlot(:final guestStillIn) => _TextRow(
                    icon: Icons.meeting_room_outlined,
                    color: guestStillIn
                        ? AppColors.warningText
                        : AppColors.okText,
                    text: day.freeAllDay
                        ? 'Trống cả ngày'
                        : '${_slotText(slot, to)}: '
                              '${guestStillIn ? 'chỉ trống khi khách trả '
                                        'phòng' : 'trống'}',
                  ),
                },
              for (final order in day.noShows)
                _OrderRow(
                  order: order,
                  title: 'Khách không đến, không giữ phòng',
                  onOpen: onOpen,
                ),
              if (onLock != null)
                _CardButton(
                  icon: Icons.lock_outline,
                  label: 'Khoá phòng',
                  semanticsLabel: 'Khoá phòng ${room.code}',
                  onPressed: busy ? null : onLock,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label, semanticsLabel: semanticsLabel),
    ),
  );
}

/// Các đơn không gắn với phòng nào trên lịch.
class LooseOrdersCard extends StatelessWidget {
  const LooseOrdersCard({
    super.key,
    required this.title,
    required this.orders,
    required this.from,
    required this.to,
    this.lastRoomOf,
    required this.onOpen,
  });

  final String title;
  final List<CalendarOrder> orders;
  final DateTime from;
  final DateTime to;

  /// Mã phòng cuối cùng của đơn, null khi không biết.
  final String? Function(CalendarOrder order)? lastRoomOf;
  final OpenOrder onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '$title (${orders.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final order in orders)
              _OrderRow(
                order: order,
                title: _stayText(order, from, to),
                lastRoom: lastRoomOf?.call(order),
                onOpen: onOpen,
              ),
          ],
        ),
      ),
    ),
  );
}

/// 0 giờ hôm sau ghi là 24:00 để không lẫn với đầu ngày.
String _slotText(DaySlot slot, DateTime to) =>
    '${formatVietnamTime(slot.start)} đến '
    '${slot.end == to ? '24:00' : formatVietnamTime(slot.end)}';

/// Giờ ở trong ngày đang xem, nói rõ khi vắt sang ngày khác.
String _stayText(CalendarOrder order, DateTime from, DateTime to) {
  final startsBefore = order.checkInAt.isBefore(from);
  final endsAfter = order.checkOutAt.isAfter(to);
  final start = formatVietnamTime(order.checkInAt);
  final end = order.checkOutAt == to
      ? '24:00'
      : formatVietnamTime(order.checkOutAt);
  return switch ((startsBefore, endsAfter)) {
    _ when !order.checkOutAt.isAfter(from) => 'Hết giờ trước ngày này',
    (true, true) => 'Cả ngày',
    (true, false) => 'Từ hôm trước đến $end',
    (false, true) => 'Từ $start đến hôm sau',
    (false, false) => '$start đến $end',
  };
}

class _Housekeeping extends StatelessWidget {
  const _Housekeeping({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) => switch (status) {
    'CLEAN' => const _Line(
      icon: Icons.check_circle_outline,
      text: 'Sạch',
      color: AppColors.okText,
      shrink: true,
    ),
    'DIRTY' => const _Line(
      icon: Icons.cleaning_services_outlined,
      text: 'Chưa dọn',
      color: AppColors.warningText,
      shrink: true,
    ),
    final other => _Line(
      icon: Icons.help_outline,
      text: other,
      color: AppColors.neutralText,
      shrink: true,
    ),
  };
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.text,
    required this.color,
    this.shrink = false,
  });

  final IconData icon;
  final String text;
  final Color color;
  final bool shrink;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: shrink ? MainAxisSize.min : MainAxisSize.max,
    spacing: 8,
    children: [
      Icon(icon, size: 18, color: color),
      Flexible(
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
        ),
      ),
    ],
  );
}

class _TextRow extends StatelessWidget {
  const _TextRow({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: _Line(icon: icon, text: text, color: color),
  );
}

class _LockRow extends StatelessWidget {
  const _LockRow({required this.lock, required this.title});

  final RoomLock lock;
  final String title;

  @override
  Widget build(BuildContext context) {
    final note = lock.note;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TextRow(
            icon: Icons.lock_outline,
            color: AppColors.warningText,
            text: '$title: khoá, ${lock.kindLabel}',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (note != null && note.isNotEmpty) Text(note),
                MutedText(
                  'Khoá từ ${formatVietnamDateTime(lock.startsAt)} đến '
                  '${formatVietnamDateTime(lock.endsAt)}',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Một đơn, bấm để xem chi tiết.
class _OrderRow extends StatelessWidget {
  const _OrderRow({
    required this.order,
    required this.title,
    this.lastRoom,
    required this.onOpen,
  });

  final CalendarOrder order;
  final String title;
  final String? lastRoom;
  final OpenOrder onOpen;

  @override
  Widget build(BuildContext context) {
    final onOpen = this.onOpen;
    final balance = order.balance;
    final money = balance == null || balance == 0
        ? null
        : orderBalanceText(balance);
    final lastRoom = this.lastRoom;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Text(
            [
              if (order.guestName.isNotEmpty) order.guestName,
              'đơn ${order.code}',
            ].join(', '),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: OrderStatusBadge(statusCode: order.statusCode),
          ),
          if (lastRoom != null) MutedText('Trước ở phòng $lastRoom'),
          MutedText('Nhận ${formatVietnamDateTime(order.checkInAt)}'),
          MutedText('Trả ${formatVietnamDateTime(order.checkOutAt)}'),
          if (money != null) Text('${money.label}: ${money.value}'),
        ],
      ),
    );
    return MergeSemantics(
      child: onOpen == null
          ? content
          : Semantics(
              button: true,
              child: InkWell(onTap: () => onOpen(order.code), child: content),
            ),
    );
  }
}

/// Thanh 24 giờ. Chỉ để nhìn nhanh, mọi thông tin đều có bằng chữ ở dưới.
class _DayBar extends StatelessWidget {
  const _DayBar({required this.slots, required this.from, required this.to});

  final List<DaySlot> slots;
  final DateTime from;
  final DateTime to;

  static Color _colorOf(DaySlot slot) => switch (slot) {
    OrderSlot(:final order) => switch (order.status) {
      OrderStatus.inStay => AppColors.thuy700,
      OrderStatus.completed => AppColors.kim400,
      _ => AppColors.thuy500,
    },
    OverrunSlot() => AppColors.error,
    LockSlot() => AppColors.anhKim,
    FreeSlot() => Colors.transparent,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        height: 14,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.kim100,
          border: Border.all(color: AppColors.kim400),
          borderRadius: BorderRadius.circular(4),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            double x(DateTime t) =>
                constraints.maxWidth *
                t.difference(from).inSeconds /
                to.difference(from).inSeconds;
            return Stack(
              children: [
                for (final slot in slots)
                  Positioned(
                    left: x(slot.start),
                    width: x(slot.end) - x(slot.start),
                    top: 0,
                    bottom: 0,
                    child: ColoredBox(color: _colorOf(slot)),
                  ),
              ],
            );
          },
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final hour in const [0, 6, 12, 18, 24]) MutedText('$hour'),
        ],
      ),
    ],
  );
}
