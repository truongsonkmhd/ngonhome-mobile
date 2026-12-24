import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../housekeeping/ui/room_board_filter.dart';
import '../data/app_notification.dart';
import 'notifications_controller.dart';

/// Các loại dẫn tới Dọn phòng, và chip mở sẵn. Như web, trừ phòng bẩn sắp có
/// khách: app chưa có lọc khách sắp đến nên mở phòng bẩn.
const _roomChips = {
  'ROOM_STATUS_CHANGED': RoomChip.all,
  'ROOM_DIRTY_GUEST_SOON': RoomChip.dirty,
  'ROOM_SOON_DIRTY': RoomChip.soon,
  'ROOM_DIRTY_WAITING': RoomChip.dirty,
};

/// Loại về đơn, nhưng người dọn không xem đơn thì sang Dọn phòng.
const _orderOrRooms = {'GUEST_CHECKED_OUT', 'CHECKOUT_SOON'};

/// Mở chi tiết đè lên danh sách và đánh dấu đã đọc.
void openNotificationDetail(
  BuildContext context, {
  required SessionController session,
  required NotificationsController controller,
  required AppNotification item,
  required CurrentUser user,
  required void Function(BuildContext context, int code)? onOpenOrder,
  required void Function(RoomChip chip, int? facilityId)? onOpenRooms,
}) {
  // Chạm đúp chỉ mở một lần
  if (ModalRoute.isCurrentOf(context) == false) return;
  // Quyền đổi rồi trả lại như cũ thì controller cũng đã bị thay
  var changed = false;
  unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AccountScaffold(
          session: session,
          title: 'Chi tiết',
          // Chữ đang hiện soạn theo quyền lúc mở nên quyền đổi là phải bỏ
          body: (_, current) {
            changed =
                changed ||
                current.id != user.id ||
                !setEquals(current.permissions, user.permissions);
            return changed
                ? const NotAllowedMessage(
                    'Quyền của bạn vừa thay đổi. '
                    'Quay lại để xem danh sách mới.',
                  )
                : _Detail(
                    controller: controller,
                    item: item,
                    permissions: user.permissions,
                    onOpenOrder: onOpenOrder,
                    onOpenRooms: onOpenRooms,
                  );
          },
        ),
      ),
    ),
  );
}

class _Detail extends StatefulWidget {
  const _Detail({
    required this.controller,
    required this.item,
    required this.permissions,
    required this.onOpenOrder,
    required this.onOpenRooms,
  });

  final NotificationsController controller;
  final AppNotification item;
  final Set<String> permissions;
  final void Function(BuildContext context, int code)? onOpenOrder;
  final void Function(RoomChip chip, int? facilityId)? onOpenRooms;

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Đánh dấu làm danh sách bên dưới vẽ lại, không được gọi giữa lúc dựng
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _markRead();
    });
  }

  Future<void> _markRead() async {
    if (_sending) return;
    setState(() => _sending = true);
    final error = await widget.controller.markRead(widget.item);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
    });
  }

  void _openRooms(RoomChip chip, int? facilityId) {
    final onOpenRooms = widget.onOpenRooms;
    if (onOpenRooms == null || ModalRoute.isCurrentOf(context) == false) return;
    Navigator.of(context).pop();
    onOpenRooms(chip, facilityId);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final item = widget.controller.latest(widget.item);
      if (widget.controller.isGone(item)) {
        return const NotAllowedMessage('Bạn không còn xem được thông báo này');
      }
      final text = Theme.of(context).textTheme;
      final severe = item.isSevereFor(widget.permissions);
      final facilityId = item.facilityId;
      return SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Semantics(
              header: true,
              child: Text(
                item.title,
                style: text.titleLarge?.copyWith(
                  color: severe ? AppColors.errorText : null,
                ),
              ),
            ),
            const SizedBox(height: 4),
            MutedText(
              [
                formatVietnamDateTime(item.occurredAt),
                if (facilityId != null)
                  ?widget.controller.knownFacilityName(facilityId),
              ].join(', '),
            ),
            const SizedBox(height: 12),
            Text(item.messageFor(widget.permissions)),
            if (item.rows.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      for (final row in item.rows) ...[
                        if (row.divider) const Divider(height: 1),
                        _Row(row),
                      ],
                    ],
                  ),
                ),
              ),
            ],
            ?_action(item),
            if (_error case final error?) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Chưa đánh dấu đã đọc được. $error',
                  style: const TextStyle(color: AppColors.errorText),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _sending ? null : _markRead,
                child: Text(_sending ? 'Đang gửi…' : 'Đánh dấu lại'),
              ),
            ],
          ],
        ),
      );
    },
  );

  /// Nút sang màn liên quan. Null khi app chưa có màn đó hoặc người này không
  /// có quyền.
  Widget? _action(AppNotification item) {
    final onOpenOrder = widget.onOpenOrder;
    final canOpenRooms = widget.onOpenRooms != null;
    final code = item.orderCode;
    var chip = canOpenRooms ? _roomChips[item.type] : null;
    final VoidCallback open;
    final String label;
    if (chip == null && code != null && onOpenOrder != null) {
      open = () => onOpenOrder(context, code);
      label = 'Mở đơn';
    } else {
      if (canOpenRooms && _orderOrRooms.contains(item.type)) {
        chip = RoomChip.all;
      }
      final target = chip;
      if (target == null) return null;
      open = () => _openRooms(target, item.facilityId);
      label = 'Mở Dọn phòng';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: FilledButton(onPressed: open, child: Text(label)),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.row);

  final NotificationRow row;

  @override
  Widget build(BuildContext context) {
    final change = row.change;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MutedText(row.label),
          Text(
            change == null
                ? row.value ?? ''
                : '${change.from} đổi thành ${change.to}',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: row.danger ? AppColors.errorText : null,
            ),
          ),
        ],
      ),
    );
  }
}
