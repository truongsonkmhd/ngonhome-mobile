import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/app_tabs.dart';
import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format/money.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../housekeeping/ui/room_board_filter.dart';
import '../../payments/data/pending_payment_store.dart';
import '../../payments/ui/take_payment_page.dart';
import '../../services/data/service_repository.dart';
import '../../services/ui/add_services_page.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'edit_order_page.dart';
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
  ),
  cancel(
    'Huỷ đơn',
    Icons.cancel_outlined,
    'booking.cancel',
    OrderStatus.isNew,
    OrderStatus.cancelled,
  ),
  noShow(
    'Khách không đến',
    Icons.person_off_outlined,
    'booking.cancel',
    OrderStatus.isNew,
    OrderStatus.noShow,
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

  /// Các lệnh có nút ở trạng thái của [order].
  static List<StayAction> of(
    OrderSummary order,
    Set<String> permissions,
    DateTime now,
  ) => [
    for (final a in values)
      if (a.from == order.status &&
          permissions.contains(a.permission) &&
          (a != noShow || !_farFromCheckIn(order, now)))
        a,
  ];

  /// Chỉ để đơn của những ngày sau đỡ rối. Máy chủ mới quyết đã tới giờ nhận
  /// hay chưa; chừa một ngày để đồng hồ máy chạy chậm không giấu mất nút.
  static bool _farFromCheckIn(OrderSummary order, DateTime now) =>
      order.checkInAt.difference(now) > const Duration(days: 1);

  /// Đóng đơn, không lùi lại được.
  bool get _closesOrder => this == cancel || this == noShow;

  /// Vì sao nút đang khoá, null khi bấm được. Thiếu quyền xem tiền thì không
  /// biết còn lại, để máy chủ quyết.
  String? blockedReason(OrderSummary order) {
    final balance = order.money?.balance ?? 0;
    final held = order.money?.held ?? 0;
    return switch (this) {
      checkIn when order.unassigned =>
        'Đơn chưa xếp phòng. Xếp phòng trên web rồi mới nhận phòng.',
      checkOut when balance > 0 =>
        'Còn thiếu ${formatDong(balance)}, thu đủ rồi mới trả phòng được.',
      checkOut when balance < 0 =>
        'Còn phải hoàn ${formatDong(-balance)} cho khách '
            'rồi mới trả phòng được.',
      cancel when held != 0 => cancelBlockedText(held),
      _ => null,
    };
  }

  String doneText(OrderSummary order) => switch (this) {
    checkIn => 'Đã nhận phòng ${order.roomCode}',
    checkOut => 'Đã trả phòng ${order.roomCode}',
    undoCheckOut => 'Đã hoàn tác trả phòng ${order.roomCode}',
    cancel => 'Đã huỷ đơn ${order.code}',
    noShow => 'Đã ghi Khách không đến cho đơn ${order.code}',
  };
}

const _notReloadedText = 'Chưa tải lại được đơn, kéo xuống để tải lại.';
const _orderChangedText = 'Đơn vừa thay đổi. Xem lại đơn trước khi bấm.';
const _permissionsChangedText =
    'Quyền của bạn vừa thay đổi. Xem lại đơn rồi bấm lại.';

/// Nút sửa, thêm dịch vụ, thu tiền, nhận phòng, trả phòng, hoàn tác, huỷ, khách không đến
/// ở đáy chi tiết đơn. Nút xoá ở từng dòng dịch vụ gọi [StayActionsState.deleteService].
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
    required this.session,
    this.edit,
  });

  final SessionController session;

  /// Null thì không có nút Sửa đơn, Thêm dịch vụ, Thu tiền.
  final EditOrderTools? edit;
  final OrderDetailController controller;
  final OrderRepository repository;
  final CurrentUser user;
  final DateTime Function() now;

  /// Null khi người này không vào được Dọn phòng.
  final OpenRooms? onOpenRooms;

  @override
  State<StayActions> createState() => StayActionsState();
}

enum _Task { edit, addServices, deleteService, takePayment }

class StayActionsState extends State<StayActions> with WriteDialogHost {
  /// Lệnh đang chạy, từ lúc tải lại đơn tới khi có kết quả.
  StayAction? _running;

  /// Tải lại đơn để mở màn khác hoặc hộp xoá dịch vụ, tới khi xong việc đó.
  _Task? _task;

  /// Kết quả lần bấm trước. Nằm ngay trên nút, không dùng thanh báo nổi vì nó
  /// che mất nút. Có bản đơn mới hơn thì bỏ. Không đưa số tiền vào đây: câu còn
  /// trên màn khi người xem vừa mất quyền xem tiền.
  String? _notice;

  /// Câu nhắc lần ghi thu chưa rõ kết quả. Luôn null khi công tắc Thu tiền tắt.
  String? _pendingPayment;

  /// Bản đơn mới nhất đã thấy ở controller hiện tại.
  OrderDetail? _seen;

  /// Bản đơn hộp đang mở hiện.
  OrderDetail? _shown;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onLoaded);
    unawaited(_loadPendingPayment());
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
  void onLateWrite() {
    widget.controller.loadNow();
    unawaited(_loadPendingPayment());
  }

  Future<void> _loadPendingPayment() async {
    final store = widget.edit?.payments?.pending;
    if (store == null) return;
    String? text;
    try {
      text = pendingPaymentText(
        await store.of(
          widget.user.id,
          widget.controller.code,
          now: widget.now(),
        ),
      );
    } catch (_) {
      text = pendingPaymentUnreadableText;
    }
    if (mounted) setState(() => _pendingPayment = text);
  }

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
      a.summary.money?.balance != b.summary.money?.balance ||
      a.summary.money?.held != b.summary.money?.held;

  void _say(String text) => setState(() => _notice = text);

  Future<void> _start(StayAction action) async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    setState(() {
      _running = action;
      _notice = null;
    });
    try {
      await _run(action);
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  bool get _busy => _running != null || _task != null;

  Future<void> _startTask(_Task task, Future<void> Function() run) async {
    if (_busy || ModalRoute.isCurrentOf(context) == false) return;
    setState(() {
      _task = task;
      _notice = null;
    });
    try {
      await run();
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  Future<void> _edit(EditOrderTools tools) async {
    final c = widget.controller;
    final detail = await _reloaded(c);
    if (detail == null || !mounted) return;
    if (!canEditOrder(detail.summary, c.permissions)) {
      return _say(_orderChangedText);
    }
    await _openPage(
      EditOrderPage(
        session: widget.session,
        orders: widget.repository,
        tools: tools,
        detail: detail,
        permissions: c.permissions,
        facilityName: c.facilityName,
        now: widget.now,
        onLateWrite: _onPageLateWrite,
      ),
      done: 'Đã lưu thay đổi của đơn ${detail.summary.code}',
      accepted: 'Máy chủ đã nhận thay đổi',
    );
  }

  Future<void> _addServices(ServiceRepository services) async {
    final c = widget.controller;
    final detail = await _reloaded(c);
    if (detail == null || !mounted) return;
    if (!canManageServices(detail.summary, c.permissions)) {
      return _say(_orderChangedText);
    }
    await _openPage(
      AddServicesPage(
        session: widget.session,
        orders: widget.repository,
        services: services,
        detail: detail,
        permissions: c.permissions,
        facilityName: c.facilityName,
        now: widget.now,
        onLateWrite: _onPageLateWrite,
      ),
      done: 'Đã thêm dịch vụ vào đơn ${detail.summary.code}',
      accepted: 'Máy chủ đã ghi dịch vụ',
    );
  }

  Future<void> _takePayment(PaymentTools payments) async {
    final c = widget.controller;
    final openOrder = widget.edit!.openOrder;
    final detail = await _reloaded(c);
    if (detail == null || !mounted) return;
    if (!canTakePayment(detail.summary, c.permissions)) {
      return _say(_orderChangedText);
    }
    await _openPage(
      TakePaymentPage(
        session: widget.session,
        orders: widget.repository,
        tools: payments,
        detail: detail,
        permissions: c.permissions,
        facilityName: c.facilityName,
        now: widget.now,
        openOrder: openOrder,
        onLateWrite: _onPageLateWrite,
      ),
      done: 'Đã ghi khoản thu vào đơn ${detail.summary.code}',
      accepted: 'Máy chủ đã ghi khoản thu',
    );
  }

  void _onPageLateWrite() {
    if (mounted) onLateWrite();
  }

  /// Mở màn ghi đè lên chi tiết đơn, về thì tải lại đơn.
  Future<void> _openPage(
    Widget page, {
    required String done,
    required String accepted,
  }) async {
    final saved = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    // Trước khi tải đơn: mất mạng thì tải lâu, mà câu nhắc phải thấy ngay
    unawaited(_loadPendingPayment());
    // Dù không lưu: màn đó có thể đã thấy bản mới hơn
    final after = await widget.controller.reload();
    if (!mounted || saved != true) return;
    _say(after == null ? '$accepted. $_notReloadedText' : done);
  }

  /// Xoá dòng dịch vụ [lineId] của đơn đang xem.
  void deleteService(int lineId) {
    final services = widget.edit?.services;
    if (services == null) return;
    unawaited(
      _startTask(_Task.deleteService, () => _deleteService(services, lineId)),
    );
  }

  static OrderServiceLine? _serviceLine(OrderDetail? detail, int id) =>
      detail?.serviceLines?.where((line) => line.id == id).firstOrNull;

  Future<void> _deleteService(ServiceRepository services, int lineId) async {
    final c = widget.controller;
    final detail = await _reloaded(c);
    if (detail == null || !mounted) return;
    final order = detail.summary;
    final line = _serviceLine(detail, lineId);
    if (!canManageServices(order, c.permissions) ||
        line == null ||
        line.deleted ||
        line.isExtraHour) {
      return _say(_orderChangedText);
    }
    _shown = detail;
    final (:reply, :sent, :uncertain) = await openWriteDialog<StayReply>(
      (write) => DeleteServiceDialog(
        order: order,
        line: line,
        facilityName: c.facilityName(order.facilityId),
        send: (text, key) async {
          if (!writeSent) await _checkBeforeSend(c, detail);
          return write(() async {
            await services.delete(
              order.code,
              lineId,
              reason: text,
              idempotencyKey: key,
            );
            return StayReply.done;
          });
        },
      ),
    );
    _shown = null;
    if (!mounted) return;
    if (!_unchanged(c)) {
      return _say(
        uncertain || reply != null
            ? 'Quyền của bạn vừa thay đổi. Dòng dịch vụ có thể đã được xoá, '
                  'xem lại đơn.'
            : _permissionsChangedText,
      );
    }
    if (!sent) {
      final latest = c.detail;
      if (latest != null && _differs(latest, detail)) _say(_orderChangedText);
      return;
    }
    orderWrites.changed();
    final after = await c.reload();
    if (!mounted) return;
    if (reply == null && !uncertain) return;
    // Người khác vừa cộng vào dòng này: máy chủ đã thay nó bằng dòng mới, lệnh
    // xoá không bỏ được đồng nào
    final before = {for (final l in detail.serviceLines ?? const []) l.id};
    final deleted = _serviceLine(after, lineId)?.deleted == true;
    final replaced = !deleted
        ? null
        : after?.serviceLines
              ?.where(
                (l) =>
                    !l.deleted &&
                    l.itemId == line.itemId &&
                    l.serviceDate == line.serviceDate &&
                    !before.contains(l.id),
              )
              .lastOrNull;
    _say(
      after == null
          ? reply == null
                ? 'Dòng ${line.name} có thể đã được xoá. $_notReloadedText'
                : 'Máy chủ đã nhận lệnh xoá. $_notReloadedText'
          : replaced != null
          ? 'Dòng ${line.name} bạn chọn không còn, nhưng đơn vừa có dòng mới '
                '${replaced.name} × ${replaced.quantity} đang tính tiền. '
                'Xem lại mục Dịch vụ.'
          // Có thể do người khác xoá trước: máy chủ không trả ai xoá
          : deleted
          ? 'Dòng ${line.name} đã được xoá'
          : 'Chưa thấy dòng ${line.name} được xoá. Xem lại rồi bấm lại.',
    );
  }

  /// Tải lại đơn và quyền trước khi mở hộp hay màn. Null thì đã nói vì sao.
  Future<OrderDetail?> _reloaded(OrderDetailController c) async {
    final detail = await c.reload();
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return null;
    if (!_unchanged(c)) {
      _say(_permissionsChangedText);
      return null;
    }
    if (detail == null) {
      _say('Chưa tải lại được đơn. ${c.lastError ?? ''}'.trimRight());
    }
    return detail;
  }

  /// Vẫn là lần mở màn và bộ quyền lúc [controller] tải đơn.
  bool _unchanged(OrderDetailController controller) =>
      controller == widget.controller &&
      setEquals(controller.permissions, widget.user.permissions);

  Future<void> _run(StayAction action) async {
    final c = widget.controller;
    final detail = await _reloaded(c);
    if (detail == null || !mounted) return;
    final order = detail.summary;
    if (!StayAction.of(order, c.permissions, widget.now()).contains(action) ||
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
        StayAction.cancel => CancelOrderDialog(
          detail: detail,
          facilityName: facilityName,
          send: (text, key) => reply(write, () {
            reason = text;
            return repository.cancel(
              code,
              version: detail.version,
              reason: text,
              idempotencyKey: key,
            );
          }),
        ),
        StayAction.noShow => NoShowDialog(
          detail: detail,
          facilityName: facilityName,
          now: widget.now(),
          send: (key) async {
            if (!writeSent) await _checkBeforeSend(c, detail);
            return reply(
              write,
              () => repository.noShow(
                code,
                version: detail.version,
                idempotencyKey: key,
              ),
            );
          },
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
          // Đơn đã huỷ sẵn thì máy chủ vẫn nhận lệnh mà không ghi gì
          : action == StayAction.cancel &&
                after.summary.status == OrderStatus.cancelled &&
                after.cancelReason?.trim() != reason
          ? 'Đơn đã được huỷ trước đó. Lý do bạn vừa ghi không được lưu.'
          : action == StayAction.noShow &&
                after.summary.status == OrderStatus.noShow &&
                after.summary.money?.held != order.money?.held
          ? '${action.doneText(after.summary)}. Vừa có thay đổi tiền ngay lúc '
                'bấm: xem lại mục Tiền và Thanh toán.'
          : after.summary.status == action.target
          ? after.summary.roomCode == order.roomCode
                ? action.doneText(order)
                // Đơn đổi phòng giữa lúc xem và lúc bấm
                : '${action.doneText(after.summary)}. '
                      'Phòng đã đổi, lúc bấm là ${order.roomCode}.'
          // Gửi lại cùng khoá thì máy chủ trả kết quả cũ, trong lúc đó người
          // khác có thể đã đổi đơn
          : 'Máy chủ đã nhận lệnh ${action.label}, nhưng đơn vừa đổi tiếp. '
                'Xem lại trạng thái đơn.',
    );
  }

  /// Thu tiền, dịch vụ không đổi phiên bản đơn, nên máy chủ không biết số tiền đã
  /// khác số vừa nêu trong hộp. Đơn đổi thì [_onLoaded] gỡ hộp.
  Future<void> _checkBeforeSend(
    OrderDetailController c,
    OrderDetail shown,
  ) async {
    final fresh = await c.reload();
    if (fresh != null && mounted && _unchanged(c) && !_differs(fresh, shown)) {
      return;
    }
    throw const ApiException(
      status: 409,
      code: 'NOT_SENT',
      message: 'Chưa tải lại được đơn nên chưa gửi lệnh. Đóng rồi thử lại.',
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
      final actions = order == null
          ? const <StayAction>[]
          : StayAction.of(order, widget.user.permissions, widget.now());
      final notice = _task == _Task.deleteService && _shown == null
          ? 'Đang tải lại đơn…'
          : _notice;
      final tools =
          order != null && canEditOrder(order, widget.user.permissions)
          ? widget.edit
          : null;
      final services =
          order != null && canManageServices(order, widget.user.permissions)
          ? widget.edit?.services
          : null;
      final payments =
          order != null && canTakePayment(order, widget.user.permissions)
          ? widget.edit?.payments
          : null;
      // Thiếu quyền xem tiền thì cũng không có mục Thanh toán để xem
      final pending = widget.user.permissions.contains('money.view')
          ? _pendingPayment
          : null;
      if (actions.isEmpty &&
          tools == null &&
          services == null &&
          payments == null &&
          pending == null &&
          notice == null) {
        return const SizedBox.shrink();
      }
      final blocked = {for (final a in actions) a: ?a.blockedReason(order!)};
      if (blocked.containsKey(StayAction.checkIn) &&
          tools != null &&
          widget.user.permissions.contains('money.view')) {
        blocked[StayAction.checkIn] =
            'Đơn chưa xếp phòng. Bấm Sửa đơn để xếp phòng rồi mới nhận phòng.';
      }
      final small = [
        if (tools != null)
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _startTask(_Task.edit, () => _edit(tools)),
            icon: const Icon(Icons.edit_outlined),
            label: Text(_task == _Task.edit ? 'Đang tải lại đơn…' : 'Sửa đơn'),
          ),
        if (services != null)
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _startTask(
                    _Task.addServices,
                    () => _addServices(services),
                  ),
            icon: const Icon(Icons.add_shopping_cart_outlined),
            label: Text(
              _task == _Task.addServices ? 'Đang tải lại đơn…' : 'Thêm dịch vụ',
            ),
          ),
        if (payments != null)
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _startTask(
                    _Task.takePayment,
                    () => _takePayment(payments),
                  ),
            icon: const Icon(Icons.payments_outlined),
            label: Text(
              _task == _Task.takePayment ? 'Đang tải lại đơn…' : 'Thu tiền',
            ),
          ),
        for (final a in actions)
          if (a._closesOrder) _button(a, blocked: blocked.containsKey(a)),
      ];
      return DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        // Màn ngang chữ to: câu dài thì cuộn, nút ở cuối luôn thấy trước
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
              if (pending != null)
                Text(
                  pending,
                  style: const TextStyle(color: AppColors.warningText),
                ),
              for (final text in blocked.values)
                Text(
                  text,
                  style: const TextStyle(color: AppColors.warningText),
                ),
              if (small.isNotEmpty)
                Wrap(spacing: 8, runSpacing: 8, children: small),
              for (final a in actions)
                if (!a._closesOrder)
                  _button(a, blocked: blocked.containsKey(a)),
            ],
          ),
        ),
      );
    },
  );

  Widget _button(StayAction action, {required bool blocked}) {
    final onPressed = _busy || blocked ? null : () => _start(action);
    final icon = Icon(action.icon);
    final label = Text(_running == action ? 'Đang tải lại đơn…' : action.label);
    return action._closesOrder
        ? OutlinedButton.icon(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.errorText,
            ),
            icon: icon,
            label: label,
          )
        : action == StayAction.undoCheckOut
        ? OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label)
        : FilledButton.icon(onPressed: onPressed, icon: icon, label: label);
  }
}
