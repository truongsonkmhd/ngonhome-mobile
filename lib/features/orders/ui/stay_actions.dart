import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/app_tabs.dart';
import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../housekeeping/ui/room_board_filter.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'orders_controller.dart';
import 'stay_dialogs.dart';

/// Mở Dọn phòng với bộ lọc cho sẵn.
typedef OpenRooms = void Function(RoomChip chip, int? facilityId);

enum StayAction {
  checkIn(
    'Nhận phòng',
    Icons.login,
    'stay.check_in',
    OrderStatus.isNew,
    OrderStatus.inStay,
  ),
  checkOut(
    'Trả phòng',
    Icons.logout,
    'stay.check_out',
    OrderStatus.inStay,
    OrderStatus.completed,
  ),
  undoCheckOut(
    'Hoàn tác trả phòng',
    Icons.undo,
    'stay.undo_check_out',
    OrderStatus.completed,
    OrderStatus.inStay,
  );

  const StayAction(
    this.label,
    this.icon,
    this.permission,
    this.from,
    this.target,
  );

  final String label;
  final IconData icon;
  final String permission;
  final OrderStatus from;
  final OrderStatus target;

  /// Lệnh bấm được ở trạng thái của [order], null khi không có. Mỗi trạng thái
  /// có nhiều nhất một lệnh.
  static StayAction? of(OrderSummary order, Set<String> permissions) => values
      .where(
        (a) => a.from == order.status && permissions.contains(a.permission),
      )
      .firstOrNull;

  /// Vì sao nút đang khoá, null khi bấm được. Thiếu quyền xem tiền thì không
  /// biết còn lại, để máy chủ quyết.
  String? blockedReason(OrderSummary order) {
    final balance = order.money?.balance ?? 0;
    return switch (this) {
      checkIn when order.unassigned =>
        'Đơn chưa xếp phòng. Xếp phòng trên web rồi mới nhận phòng.',
      checkOut when balance > 0 =>
        'Còn thiếu ${formatDong(balance)}, thu đủ rồi mới trả phòng được.',
      checkOut when balance < 0 =>
        'Còn phải hoàn ${formatDong(-balance)} cho khách '
            'rồi mới trả phòng được.',
      _ => null,
    };
  }

  String doneText(String roomCode) => switch (this) {
    checkIn => 'Đã nhận phòng $roomCode',
    checkOut => 'Đã trả phòng $roomCode',
    undoCheckOut => 'Đã hoàn tác trả phòng $roomCode',
  };
}

const _orderChangedText = 'Đơn vừa thay đổi. Xem lại đơn trước khi bấm.';
const _permissionsChangedText =
    'Quyền của bạn vừa thay đổi. Xem lại đơn rồi bấm lại.';

/// Nút nhận phòng, trả phòng, hoàn tác ở đáy chi tiết đơn.
///
/// Bấm là tải lại đơn và quyền, còn hợp lệ mới mở hộp: hai lệnh nhận, trả không
/// kèm phiên bản nên máy chủ không tự biết người bấm đang nhìn đơn cũ.
class StayActions extends StatefulWidget {
  const StayActions({
    super.key,
    required this.controller,
    required this.repository,
    required this.user,
    required this.now,
    required this.onOpenRooms,
  });

  final OrderDetailController controller;
  final OrderRepository repository;
  final CurrentUser user;
  final DateTime Function() now;

  /// Null khi người này không vào được Dọn phòng.
  final OpenRooms? onOpenRooms;

  @override
  State<StayActions> createState() => _StayActionsState();
}

class _StayActionsState extends State<StayActions> with WriteDialogHost {
  bool _busy = false;

  /// Kết quả lần bấm trước. Nằm ngay trên nút, không dùng thanh báo nổi vì nó
  /// che mất nút. Có bản đơn mới hơn thì bỏ.
  String? _notice;

  /// Bản đơn mới nhất đã thấy ở controller hiện tại.
  OrderDetail? _seen;

  /// Bản đơn hộp đang mở hiện.
  OrderDetail? _shown;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onLoaded);
  }

  @override
  void didUpdateWidget(StayActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    oldWidget.controller.removeListener(_onLoaded);
    widget.controller.addListener(_onLoaded);
    _seen = null;
    // Quyền vừa đổi: hộp đang mở có thể còn số tiền
    closeWriteDialogAfterFrame();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onLoaded);
    super.dispose();
  }

  @override
  void onLateWrite() => widget.controller.loadNow();

  void _onLoaded() {
    final detail = widget.controller.detail;
    if (detail == null || identical(detail, _seen)) return;
    if (_seen != null) _notice = null;
    _seen = detail;
    // Hộp chưa gửi mà đơn đã khác: nhận, trả không kèm phiên bản nên máy chủ
    // không chặn được. Đã gửi thì giữ hộp để gửi lại cùng khoá
    final shown = _shown;
    if (shown != null && !writeSent && _differs(detail, shown)) {
      closeWriteDialog();
    }
  }

  static bool _differs(OrderDetail a, OrderDetail b) =>
      a.version != b.version ||
      a.summary.money?.balance != b.summary.money?.balance;

  void _say(String text) => setState(() => _notice = text);

  Future<void> _start(StayAction action) async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await _run(action);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Vẫn là lần mở màn và bộ quyền lúc [controller] tải đơn.
  bool _unchanged(OrderDetailController controller) =>
      controller == widget.controller &&
      setEquals(controller.permissions, widget.user.permissions);

  Future<void> _run(StayAction action) async {
    final c = widget.controller;
    final detail = await c.reload();
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (!_unchanged(c)) return _say(_permissionsChangedText);
    if (detail == null) {
      return _say('Chưa tải lại được đơn. ${c.lastError ?? ''}'.trimRight());
    }
    final order = detail.summary;
    if (StayAction.of(order, c.permissions) != action ||
        action.blockedReason(order) != null) {
      return _say(_orderChangedText);
    }

    final code = order.code;
    final repository = widget.repository;
    final facilityName = c.facilityName(order.facilityId);
    var reason = '';
    var sessionChanged = false;
    Future<StayReply> reply(WriteCall write, Future<void> Function() call) =>
        write(() async {
          try {
            await call();
            return StayReply.done;
          } on ApiException catch (e) {
            sessionChanged = e.code == 'SESSION_CHANGED';
            if (e.code != 'CONFIRMATION_REQUIRED' ||
                action != StayAction.undoCheckOut) {
              rethrow;
            }
            return StayReply.needsConfirm(e.message);
          }
        });

    _shown = detail;
    var outcome = await openWriteDialog<StayReply>(
      (write) => switch (action) {
        StayAction.checkIn => CheckInDialog(
          order: order,
          facilityName: facilityName,
          now: widget.now(),
          // Quyền lúc này, không phải lúc mở đơn
          onOpenRooms: switch (widget.onOpenRooms) {
            final open? when canOpenRooms(c.permissions) => () => _leaveTo(
              open,
              order.facilityId,
            ),
            _ => null,
          },
          send: (key) =>
              reply(write, () => repository.checkIn(code, idempotencyKey: key)),
        ),
        StayAction.checkOut => CheckOutDialog(
          order: order,
          facilityName: facilityName,
          send: (key) => reply(
            write,
            () => repository.checkOut(code, idempotencyKey: key),
          ),
        ),
        StayAction.undoCheckOut => UndoCheckOutDialog(
          detail: detail,
          facilityName: facilityName,
          now: widget.now(),
          send: (text, key) => reply(write, () {
            reason = text;
            return repository.undoCheckOut(
              code,
              version: detail.version,
              reason: text,
              confirm: false,
              idempotencyKey: key,
            );
          }),
        ),
      },
    );
    if (outcome.reply?.confirmText case final text?
        when mounted && _unchanged(c)) {
      final confirmed = await openWriteDialog<StayReply>(
        (write) => ConfirmUndoDialog(
          order: order,
          facilityName: facilityName,
          text: text,
          reason: reason,
          send: (key) => reply(
            write,
            () => repository.undoCheckOut(
              code,
              version: detail.version,
              reason: reason,
              confirm: true,
              idempotencyKey: key,
            ),
          ),
        ),
      );
      // Hộp đầu đã gửi, dù hộp này bị huỷ
      outcome = (
        reply: confirmed.reply,
        sent: !sessionChanged,
        uncertain: confirmed.uncertain,
      );
    }
    _shown = null;
    if (!mounted) return;
    final (reply: answer, :sent, :uncertain) = outcome;
    if (!_unchanged(c)) {
      return _say(
        uncertain || answer?.confirmText == null && answer != null
            ? 'Quyền của bạn vừa thay đổi. Lệnh vừa gửi có thể đã được ghi, '
                  'xem lại trạng thái đơn.'
            : _permissionsChangedText,
      );
    }
    if (!sent) {
      // Đơn đổi khi hộp đang mở nên hộp bị gỡ
      final latest = c.detail;
      if (answer == null && latest != null && _differs(latest, detail)) {
        _say(_orderChangedText);
      }
      return;
    }
    orderWrites.changed();
    final after = await c.reload();
    if (!mounted) return;
    if (answer == null || answer.confirmText != null) {
      if (after == null && uncertain) {
        _say(
          'Lệnh ${action.label} có thể đã được ghi. Chưa tải lại được đơn, '
          'kéo xuống để tải lại.',
        );
      }
      return;
    }
    _say(
      after == null
          ? 'Máy chủ đã nhận lệnh ${action.label}. Chưa tải lại được đơn, '
                'kéo xuống để tải lại.'
          : after.summary.status == action.target
          ? after.summary.roomCode == order.roomCode
                ? action.doneText(order.roomCode)
                // Đơn đổi phòng giữa lúc xem và lúc bấm
                : '${action.doneText(after.summary.roomCode)}. '
                      'Phòng đã đổi, lúc bấm là ${order.roomCode}.'
          // Gửi lại cùng khoá thì máy chủ trả kết quả cũ, trong lúc đó người
          // khác có thể đã đổi đơn
          : 'Máy chủ đã nhận lệnh ${action.label}, nhưng đơn vừa đổi tiếp. '
                'Xem lại trạng thái đơn.',
    );
  }

  /// Không lọc Bẩn: phòng đang có người dọn cũng bị từ chối mà không nằm ở đó.
  void _leaveTo(OpenRooms open, int facilityId) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    open(RoomChip.all, facilityId);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final order = widget.controller.detail?.summary;
      final action = order == null
          ? null
          : StayAction.of(order, widget.user.permissions);
      final notice = _notice;
      if (action == null && notice == null) return const SizedBox.shrink();
      final blocked = order == null ? null : action?.blockedReason(order);
      return DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        // Màn ngang chữ to: câu dài thì cuộn, nút ở cuối luôn thấy trước
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height / 2,
          ),
          child: SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (notice != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                if (blocked != null)
                  Text(
                    blocked,
                    style: const TextStyle(color: AppColors.warningText),
                  ),
                if (action != null) _button(action, blocked: blocked != null),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _button(StayAction action, {required bool blocked}) {
    final onPressed = _busy || blocked ? null : () => _start(action);
    final icon = Icon(action.icon);
    final label = Text(_busy ? 'Đang tải lại đơn…' : action.label);
    return action == StayAction.undoCheckOut
        ? OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label)
        : FilledButton.icon(onPressed: onPressed, icon: icon, label: label);
  }
}
