import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/idempotency_key.dart';
import '../../../core/format/money.dart';
import '../../../core/latest_load.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/money_field.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../orders/data/order.dart';
import '../../orders/data/order_repository.dart';
import '../../orders/ui/order_form_fields.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/bill_picker.dart';
import '../data/bill_repository.dart';
import '../data/payment_repository.dart';
import '../data/pending_payment_store.dart';
import 'bill_strip.dart';
import 'bill_tray.dart';
import 'take_payment_dialogs.dart';

/// Những gì màn thu tiền cần. Null ở mọi nơi khi công tắc tắt.
typedef PaymentTools = ({
  PaymentRepository repository,
  PendingPaymentStore pending,
  BillRepository bills,
  BillPicker picker,
});

/// Thiếu quyền xem tiền thì không biết đang thu bao nhiêu, và máy chủ cũng không
/// trả lại khoản đã ghi để kiểm.
bool _hasPermissions(Set<String> permissions) => permissions.containsAll(const {
  'booking.view',
  'payment.create',
  'money.view',
});

bool canTakePayment(OrderSummary order, Set<String> permissions) =>
    _hasPermissions(permissions) &&
    (order.status == OrderStatus.isNew || order.status == OrderStatus.inStay) &&
    (order.money?.balance ?? 0) > 0;

/// Ghi một khoản thu vào đơn. Trả true khi máy chủ đã nhận.
class TakePaymentPage extends StatelessWidget {
  const TakePaymentPage({
    super.key,
    required this.session,
    required this.orders,
    required this.tools,
    required this.detail,
    required this.permissions,
    required this.facilityName,
    required this.now,
    required this.openOrder,
    required this.onLateWrite,
  });

  final SessionController session;
  final OrderRepository orders;
  final PaymentTools tools;

  /// Bản đơn vừa tải, đọc bằng bộ quyền [permissions].
  final OrderDetail detail;
  final Set<String> permissions;
  final String? Function(int facilityId) facilityName;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) openOrder;

  /// Lệnh có kết quả sau khi màn này đã đóng.
  final VoidCallback onLateWrite;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Thu tiền đơn ${detail.summary.code}',
    body: (_, user) => _TakePaymentPanel(
      // Người khác thì không còn gì của người trước
      key: ValueKey((user.id, session.epoch)),
      page: this,
      user: user,
    ),
  );
}

/// Một khoá và mọi lần gửi của nó. Đã gửi mà chưa có câu trả lời rõ thì lần đó có
/// thể còn trên đường và được ghi sau, dù lần gửi lại vừa bị từ chối.
class _Attempt {
  _Attempt(this.payment, this.method, {this.replaces});

  final String key = newIdempotencyKey();
  final PaymentMethod method;

  /// Lần gửi máy chủ nghi trùng mà lần này ghi thêm: chính nó có thể còn lần chưa
  /// rõ kết quả.
  final _Attempt? replaces;

  /// Không đổi nữa sau lần gửi đầu.
  NewPayment payment;

  /// Số lần gửi chưa biết chắc là không ghi.
  int _open = 0;
  bool recorded = false;

  bool get uncertain => !recorded && _open > 0;

  Future<void> send(Future<void> Function() call) async {
    _open++;
    try {
      await call();
      recorded = true;
    } on ApiException catch (e) {
      if (_surelyNotRecorded(e)) _open--;
      rethrow;
    }
  }

  /// Chỉ các lỗi máy chủ trả sau khi đã xét khoá và huỷ cả giao dịch, hoặc từ
  /// chối vì thân sai. 401, 403, 429, lỗi mạng, 5xx, đang xử lý, khoá đã dùng và
  /// mọi mã lạ đều coi là chưa rõ.
  static bool _surelyNotRecorded(ApiException e) =>
      switch ((e.status, e.code)) {
        (
          409,
          'ORDER_CLOSED' ||
              'PAYMENT_EXCEEDS_BALANCE' ||
              'DUPLICATE' ||
              'BILL_ALREADY_ATTACHED' ||
              'SUSPECTED_DUPLICATE_PAYMENT',
        ) ||
        (404, 'NOT_FOUND') ||
        (422, 'INVALID') ||
        (400, 'VALIDATION_FAILED') => true,
        _ => false,
      };
}

class _TakePaymentPanel extends StatefulWidget {
  const _TakePaymentPanel({super.key, required this.page, required this.user});

  final TakePaymentPage page;
  final CurrentUser user;

  @override
  State<_TakePaymentPanel> createState() => _TakePaymentPanelState();
}

class _TakePaymentPanelState extends State<_TakePaymentPanel>
    with WidgetsBindingObserver, WriteDialogHost {
  late OrderDetail _order = widget.page.detail;
  late Set<String> _orderPermissions = widget.page.permissions;

  final _reload = LatestLoad<OrderDetail>();
  final _methodsLoad = LatestLoad<List<PaymentMethod>>();
  final _amount = TextEditingController();
  final _bankRef = TextEditingController();
  final _note = TextEditingController();
  late final _bills = BillTray(widget.page.tools.bills);

  /// Đang ở máy ảnh hoặc bộ chọn ảnh.
  bool _picking = false;

  /// Đơn có lúc không thu được nên ảnh đã bị bỏ, người dùng chưa chọn lại.
  bool _billsDropped = false;

  /// Phương thức đang hiện, null khi chưa tải được lần nào.
  List<PaymentMethod>? _methods;
  int? _methodId;

  /// Lần gửi chưa rõ kết quả. Chỉ gửi lại đúng nó, cùng khoá.
  _Attempt? _unclear;

  /// Lần gửi của hộp xem lại đang mở.
  _Attempt? _inDialog;

  /// Câu nhắc lần gửi trước của người này ở đơn này, đọc lúc mở màn.
  String? _pendingText;

  /// Hộp đang mở phải khớp với đơn và phương thức. Hộp gửi lại thì không.
  bool _dialogChecked = false;

  bool _busy = false;
  bool _showErrors = false;

  /// Không đưa số tiền vào đây: câu còn trên màn khi quyền vừa đổi.
  String? _notice;

  /// Lần gửi có hộp đã bị gỡ vừa được máy chủ ghi.
  bool _recordedLate = false;

  /// Máy chủ vừa không cho đọc đơn này nữa.
  bool _denied = false;
  bool _wasHidden = false;

  SessionController get _session => widget.page.session;
  PendingPaymentStore get _pending => widget.page.tools.pending;

  bool get _permitted =>
      !_denied &&
      _hasPermissions(widget.user.permissions) &&
      _hasPermissions(_orderPermissions);

  bool get _payable =>
      _permitted && canTakePayment(_order.summary, _orderPermissions);

  int get _balance => _order.summary.money?.balance ?? 0;

  PaymentMethod? get _method =>
      _methods?.where((m) => m.id == _methodId).firstOrNull;

  bool get _hasInput =>
      _amount.text.isNotEmpty ||
      _bankRef.text.trim().isNotEmpty ||
      _note.text.trim().isNotEmpty ||
      _methodId != null ||
      _picking ||
      !_bills.isEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadMethods());
    unawaited(_loadPending());
  }

  @override
  void didUpdateWidget(_TakePaymentPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (setEquals(oldWidget.user.permissions, widget.user.permissions)) return;
    closeWriteDialogAfterFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_permitted) _dropBills();
      unawaited(_loadOrder());
    });
  }

  /// Trở lại app thì đơn, phương thức và quyền có thể đã khác.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      unawaited(_loadOrder());
      unawaited(_loadMethods());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reload.dispose();
    _methodsLoad.dispose();
    _amount.dispose();
    _bankRef.dispose();
    _note.dispose();
    _bills.dispose();
    super.dispose();
  }

  @override
  void onLateWrite() => unawaited(_loadOrder());

  void _say(String text) => setState(() => _notice = text);

  // ---------------------------------------------------------------- tải

  Future<void> _loadPending() async {
    String? text;
    try {
      text = pendingPaymentText(
        await _pending.of(
          widget.user.id,
          _order.summary.code,
          now: widget.page.now(),
        ),
      );
    } catch (_) {
      text = pendingPaymentUnreadableText;
    }
    if (mounted) setState(() => _pendingText = text);
  }

  /// Đọc lại quyền rồi mới đọc đơn. Trả null khi không có bản mới.
  Future<OrderDetail?> _loadOrder() async {
    var permissions = const <String>{};
    var denied = false;
    final run = _reload.run(() async {
      permissions = await _session.reloadPermissions();
      try {
        return await widget.page.orders.detail(
          _order.summary.code,
          OrderAccess.of(permissions),
        );
      } on ApiException catch (e) {
        denied = e.status == 403 || e.status == 404;
        rethrow;
      }
    });
    final attempt = _reload.attempts;
    await run;
    // Lượt cũ về muộn thì không tính
    if (!mounted || attempt != _reload.attempts) return null;
    if (denied) {
      setState(() => _denied = true);
      _dropBills();
      closeWriteDialog();
      return null;
    }
    final fresh = _reload.value;
    // Quyền vừa đổi thì didUpdateWidget tải lại lần nữa
    if (fresh == null || !setEquals(permissions, widget.user.permissions)) {
      return null;
    }
    final close = _dialogWaiting && _differs(_order, fresh);
    setState(() {
      _denied = false;
      _order = fresh;
      _orderPermissions = permissions;
      if (close) _notice = _orderText;
    });
    if (close || !_permitted) closeWriteDialog();
    if (!_permitted || _unclear == null && !_payable) _dropBills();
    return fresh;
  }

  /// Hộp đang mở mà chưa gửi: nội dung của nó còn phải đúng với đơn và phương
  /// thức. Đã gửi thì giữ hộp để gửi lại cùng khoá.
  bool get _dialogWaiting => writeDialogOpen && !writeSent && _dialogChecked;

  static bool _differs(OrderDetail a, OrderDetail b) =>
      a.version != b.version ||
      a.summary.status != b.summary.status ||
      a.summary.money?.balance != b.summary.money?.balance ||
      // Một khoản vừa huỷ, một khoản vừa ghi thì Còn lại vẫn như cũ
      !setEquals(_paymentIds(a), _paymentIds(b));

  static Set<int> _paymentIds(OrderDetail order) => {
    for (final p in order.payments ?? const <OrderPayment>[]) p.id,
  };

  /// Trả false khi không có bản mới.
  Future<bool> _loadMethods() async {
    final run = _methodsLoad.run(widget.page.tools.repository.methods);
    final attempt = _methodsLoad.attempts;
    await run;
    if (!mounted || attempt != _methodsLoad.attempts) return false;
    final fresh = _methodsLoad.value;
    if (fresh == null) return false;
    final before = _method;
    final after = fresh.where((m) => m.id == _methodId).firstOrNull;
    // Đang chờ rõ kết quả thì không có ô chọn, câu đang hiện phải ở lại
    final changed = before != null && before != after && _unclear == null;
    setState(() {
      _methods = fresh;
      if (after == null) _methodId = null;
      if (changed) {
        _notice = after == null
            ? 'Phương thức ${before.name} vừa ngừng dùng. Chọn phương thức khác.'
            : 'Phương thức ${before.name} vừa được sửa. Xem lại rồi bấm lại.';
      }
    });
    // Hộp "Vẫn thu thêm" mở trong lúc lần đầu còn chưa rõ cũng phải theo đúng
    // phương thức mới
    final shown = _inDialog?.method;
    if (_dialogWaiting &&
        shown != null &&
        fresh.where((m) => m.id == shown.id).firstOrNull != shown) {
      closeWriteDialog();
    }
    return true;
  }

  // ---------------------------------------------------------------- ảnh

  void _dropBills() {
    if (_bills.isEmpty) return;
    _bills.clear();
    setState(() => _billsDropped = true);
  }

  Future<void> _pick(Future<PickedBills> Function() open) async {
    if (_picking || _busy || _unclear != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _picking = true;
      _notice = null;
    });
    String? notice;
    PickedBills? picked;
    try {
      picked = await open();
      // Quyền, đơn có thể đã đổi trong lúc chụp. Mất mạng thì vẫn giữ ảnh.
      if (mounted) await _loadOrder();
    } on BillPickException catch (e) {
      notice = e.message;
    }
    if (!mounted) return;
    setState(() => _picking = false);
    if (!_payable || !_hasPermissions(_session.user?.permissions ?? const {})) {
      return;
    }
    if (picked != null) notice = _bills.add(picked);
    if (!_bills.isEmpty) setState(() => _billsDropped = false);
    if (notice != null) _say(notice);
  }

  Widget _strip({required bool locked}) {
    final picker = widget.page.tools.picker;
    return BillStrip(
      tray: _bills,
      orderCode: _order.summary.code,
      username: widget.user.username,
      enabled: !_busy && !_picking,
      onCamera: locked ? null : () => unawaited(_pick(picker.camera)),
      onGallery: locked
          ? null
          : () => unawaited(_pick(() => picker.gallery(limit: _bills.room))),
    );
  }

  // ---------------------------------------------------------------- ghi

  Future<void> _submit() async {
    if (_busy || _picking || !_canOpenDialog) return;
    if (_unclear == null && _bills.blocker != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _notice = null;
      _recordedLate = false;
    });
    try {
      final unclear = _unclear;
      if (unclear != null) {
        // Không kiểm lại Còn lại: lần trước đã ghi thì số đó chắc chắn đã đổi
        await _send(unclear, resend: true);
      } else {
        await _review();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review() async {
    if (!_validate()) return;
    final before = _order;
    final method = _method!;
    final permissions = widget.user.permissions;
    bool samePermissions() =>
        setEquals(_session.user?.permissions, permissions);

    final order = await _loadOrder();
    if (!mounted) return;
    if (!samePermissions()) return _say(_permissionsText);
    if (order == null) {
      return _say('Chưa tải lại được đơn. ${_reload.error ?? ''}'.trimRight());
    }
    if (!_payable) return;
    if (order.summary.money?.balance != before.summary.money?.balance) {
      return _say(
        'Đơn vừa có thay đổi về tiền. Xem Còn lại ở trên rồi bấm lại.',
      );
    }
    final loaded = await _loadMethods();
    if (!mounted) return;
    if (!samePermissions()) return _say(_permissionsText);
    if (!loaded) {
      return _say(
        'Chưa tải lại được phương thức. ${_methodsLoad.error ?? ''}'
            .trimRight(),
      );
    }
    // [_loadMethods] đã nói cái gì đổi
    if (_method != method || !_validate() || !_canOpenDialog) return;
    await _send(
      _Attempt((
        amount: moneyOf(_amount)!,
        methodId: method.id,
        bankRef: method.bankTransfer ? textOrNull(_bankRef) : null,
        note: textOrNull(_note),
        duplicateReason: null,
        billFileIds: _bills.ids,
      ), method),
    );
  }

  /// Mở hộp xem lại của [attempt] rồi xử lý kết quả.
  Future<void> _send(
    _Attempt attempt, {
    bool resend = false,
    bool duplicate = false,
  }) async {
    final page = widget.page;
    final order = _order;
    final code = order.summary.code;
    final permissions = widget.user.permissions;
    var prepared = resend;
    _dialogChecked = !resend;
    _inDialog = attempt;
    final (:reply, :sent, uncertain: _) = await openWriteDialog<PaymentReply>(
      uncertain: resend,
      (write) => PaymentDialog(
        order: order,
        payment: attempt.payment,
        method: attempt.method,
        resend: resend,
        duplicate: duplicate,
        warning: _pendingText,
        facilityName: page.facilityName(order.summary.facilityId),
        idempotencyKey: attempt.key,
        uncertain: () =>
            attempt.uncertain || _stillUnclear(attempt.replaces) != null,
        openOrder: (code) {
          if (mounted) page.openOrder(context, code);
        },
        send: (reason, key) async {
          // Lần trước vừa bị từ chối rõ khi hộp này đang mở: nội dung phải qua
          // bước xem lại như mới
          if (resend && !attempt.uncertain && !attempt.recorded) {
            throw const ApiException(
              status: 409,
              code: 'NOT_SENT',
              message:
                  'Máy chủ không nhận lần gửi trước, chưa ghi khoản nào. Đóng '
                  'rồi bấm Xem lại.',
            );
          }
          if (!prepared) {
            if (reason != null) {
              attempt.payment = _withReason(attempt.payment, reason);
            }
            await _prepare(attempt, order);
            prepared = true;
          }
          return write(() async {
            try {
              await attempt.send(
                () => page.tools.repository.pay(
                  code,
                  attempt.payment,
                  idempotencyKey: key,
                ),
              );
            } on ApiException catch (e) {
              if (suspectedPayment(e) case final found?) {
                return (duplicate: found);
              }
              if (mounted) _bills.onPaymentRejected(e);
              rethrow;
            } finally {
              if (!attempt.uncertain) {
                await page.tools.pending.remove(attempt.key);
                _onLateResult(attempt);
              }
              if (!mounted) page.onLateWrite();
            }
            return (duplicate: null);
          });
        },
      ),
    );
    _inDialog = null;
    if (attempt.recorded ||
        !attempt.uncertain && attempt.replaces?.recorded == true) {
      orderWrites.changed();
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    if (!mounted) return;
    setState(() {
      if (attempt.uncertain) {
        _unclear = attempt;
      } else if (_unclear == attempt) {
        _unclear = _stillUnclear(attempt.replaces);
      }
    });
    if (sent) orderWrites.changed();
    if (!setEquals(_session.user?.permissions, permissions)) {
      return _say(
        attempt.uncertain
            ? '$_permissionsText $_unclearText'
            : _permissionsText,
      );
    }
    if (_unclear != null) _say(_unclearText);
    if (!sent) return;
    // Bị từ chối hoặc chưa rõ: đơn, phương thức có thể đã khác
    final fresh = await _loadOrder();
    if (!mounted) return;
    if (reply?.duplicate case final found?) {
      return _onDuplicate(attempt, found, fresh);
    }
    if (_unclear == null && (moneyOf(_amount) ?? 0) > _balance) {
      _amount.clear();
    }
    await _loadMethods();
  }

  static _Attempt? _stillUnclear(_Attempt? attempt) =>
      attempt != null && attempt.uncertain ? attempt : null;

  static NewPayment _withReason(NewPayment p, String reason) => (
    amount: p.amount,
    methodId: p.methodId,
    bankRef: p.bankRef,
    note: p.note,
    duplicateReason: reason,
    billFileIds: p.billFileIds,
  );

  /// Ngay trước lần gửi đầu: lưu dấu nhắc, rồi kiểm lại đơn. Đơn hay phương thức
  /// đổi thì hộp đã bị gỡ. Ném khi không được gửi.
  Future<void> _prepare(_Attempt attempt, OrderDetail shown) async {
    final pending = _pending;
    try {
      await pending.add((
        key: attempt.key,
        userId: widget.user.id,
        orderCode: shown.summary.code,
        sentAt: widget.page.now(),
      ));
    } catch (_) {
      // Kho chậm có thể vẫn lưu sau khi đã thôi chờ
      unawaited(pending.remove(attempt.key));
      throw const ApiException(
        status: 409,
        code: 'NOT_SENT',
        message:
            'Máy chưa lưu được dấu nhắc nên chưa gửi. Đóng rồi thử lại; vẫn '
            'lỗi thì ghi thu trên web.',
      );
    }
    // Trong lúc chờ, hộp này có thể đã bị gỡ và hộp khác đang mở
    bool open() => mounted && _inDialog == attempt;
    final fresh = open() ? await _loadOrder() : null;
    if (fresh != null &&
        open() &&
        _payable &&
        !_differs(fresh, shown) &&
        // Đơn đang xem có thể đã gồm khoản của lần đầu
        attempt.replaces?.recorded != true) {
      return;
    }
    unawaited(pending.remove(attempt.key));
    throw const ApiException(
      status: 409,
      code: 'NOT_SENT',
      message: 'Chưa tải lại được đơn nên chưa gửi. Đóng rồi thử lại.',
    );
  }

  /// Máy chủ nghi trùng nên chưa ghi khoản của [attempt].
  Future<void> _onDuplicate(
    _Attempt attempt,
    SuspectedPayment found,
    OrderDetail? fresh,
  ) async {
    if (attempt.recorded) {
      orderWrites.changed();
      return Navigator.of(context).pop(true);
    }
    if (fresh == null) {
      return _say(
        attempt.uncertain
            ? 'Đơn vừa có một khoản cùng số tiền nên lần gửi lại chưa được ghi, '
                  'lần đầu vẫn chưa rõ kết quả. Xem mục Thanh toán.'
            : 'Đơn vừa có một khoản cùng số tiền nên chưa ghi. Chưa tải lại được đơn, '
                  'xem mục Thanh toán trước khi thu lại.',
      );
    }
    if (!_payable || !_canOpenDialog) return;
    _dialogChecked = false;
    final (
      reply: choice,
      sent: _,
      uncertain: _,
    ) = await openWriteDialog<DuplicateChoice>(
      (_) => SuspectedPaymentDialog(
        amount: attempt.payment.amount,
        found: found,
        username: widget.user.username,
        uncertain: attempt.uncertain,
      ),
    );
    if (!mounted) return;
    if (attempt.recorded) {
      // Lần gửi đầu vừa về trong lúc hộp này mở
      orderWrites.changed();
      return Navigator.of(context).pop(true);
    }
    if (choice == null) return;
    if (choice == DuplicateChoice.viewOrder) {
      return Navigator.of(context).pop(false);
    }
    // Hộp ghi thêm phải hiện phương thức như máy chủ đang có
    final loaded = await _loadMethods();
    if (!mounted) return;
    if (attempt.recorded) {
      // Về đúng lúc đang tải phương thức
      orderWrites.changed();
      return Navigator.of(context).pop(true);
    }
    if (!_payable || !_canOpenDialog) return;
    final method = _methodsLoad.value
        ?.where((m) => m.id == attempt.method.id)
        .firstOrNull;
    if (!loaded || method == null) {
      return _say(
        loaded
            ? 'Phương thức ${attempt.method.name} vừa ngừng dùng nên chưa thu '
                  'thêm.'
            : 'Chưa tải lại được phương thức nên chưa thu thêm.',
      );
    }
    if (attempt.payment.amount > _balance) {
      return _say('Đơn chỉ còn thiếu ít hơn số vừa nhập.');
    }
    // Nội dung khác, có thêm lý do, nên là khoá mới
    await _send(
      _Attempt(attempt.payment, method, replaces: attempt),
      duplicate: true,
    );
  }

  bool get _canOpenDialog =>
      ModalRoute.of(context)?.isCurrent != false &&
      !AccountScaffold.isLoggingOut(context);

  /// Lần gửi có hộp đã bị gỡ vừa có kết quả rõ.
  void _onLateResult(_Attempt attempt) {
    if (attempt.recorded && _inDialog?.replaces == attempt && !writeSent) {
      // Lần đầu đã ghi thì không ghi thêm nữa
      return closeWriteDialog();
    }
    if (!mounted || writeDialogOpen || _unclear != attempt) return;
    // Lần đầu có thể vẫn còn dấu nhắc
    unawaited(_loadPending());
    setState(() {
      _unclear = attempt.recorded ? null : _stillUnclear(attempt.replaces);
      if (_unclear != null) {
        _notice = _unclearText;
      } else if (attempt.recorded) {
        _recordedLate = true;
        _amount.clear();
        _bankRef.clear();
        _note.clear();
        _bills.clear();
        _billsDropped = false;
        _methodId = null;
        _showErrors = false;
        _notice = 'Lần gửi trước đã được ghi vào đơn.';
      } else {
        _notice = 'Máy chủ không nhận lần gửi trước, chưa ghi khoản nào.';
      }
    });
  }

  static const _permissionsText =
      'Quyền của bạn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _orderText = 'Đơn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _unclearText =
      'Lần gửi vừa rồi chưa rõ kết quả, khoản thu có thể đã được ghi. Bấm Gửi '
      'lại, máy chủ không ghi hai lần.';

  Future<void> _confirmLeave() async {
    if (_busy || AccountScaffold.isLoggingOut(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final leave = await confirmDiscard(
      context,
      title: _unclear == null
          ? 'Bỏ khoản thu đang nhập?'
          : 'Rời màn khi chưa rõ kết quả?',
      text: _unclear == null
          ? 'Chưa ghi gì vào đơn.'
          : 'Khoản thu có thể đã được ghi. Xem mục Thanh toán của đơn trước khi '
                'thu lại.',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------- kiểm ô

  bool _validate() {
    setState(() => _showErrors = true);
    return _amountError == null &&
        _methodError == null &&
        _refError == null &&
        _noteError == null;
  }

  String? get _amountError => switch (moneyOf(_amount)) {
    null || 0 => 'Hãy nhập số tiền khách trả',
    final amount when amount > _balance => 'Nhiều hơn Còn lại của đơn',
    _ => null,
  };

  String? get _methodError => _method == null ? 'Hãy chọn phương thức' : null;

  String? get _refError =>
      _method?.bankTransfer == true && _bankRef.text.trim().length > 100
      ? 'Mã giao dịch tối đa 100 ký tự'
      : null;

  String? get _noteError =>
      _note.text.trim().length > 500 ? 'Ghi chú tối đa 500 ký tự' : null;

  // ---------------------------------------------------------------- màn

  @override
  Widget build(BuildContext context) {
    final unclear = _unclear;
    if (!_permitted || unclear == null && !_payable) {
      return Center(
        child: SingleChildScrollView(
          child: StateMessage(
            icon: Icons.lock_outline,
            title: 'Không thu tiền cho đơn này được nữa',
            detail: _recordedLate
                ? 'Lần gửi trước đã được ghi vào đơn. Quay lại để xem đơn.'
                : unclear != null
                ? 'Lần gửi trước chưa rõ kết quả, khoản thu có thể đã được ghi. '
                      'Quay lại để xem đơn.'
                : _permitted
                ? 'Đơn đã đóng, hoặc không còn khoản phải thu. '
                      'Quay lại để xem đơn.'
                : 'Quyền của bạn vừa thay đổi. Quay lại để xem đơn.',
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        _reload,
        _methodsLoad,
        _amount,
        _bankRef,
        _note,
        _bills,
      ]),
      builder: (context, _) => PopScope(
        canPop: !_hasInput && unclear == null && !_busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_confirmLeave());
        },
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, area) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: unclear == null
                        ? _form(context)
                        : [
                            Text(
                              'Đang chờ rõ kết quả',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 12),
                            PaymentText(unclear.payment, unclear.method),
                            const SizedBox(height: 12),
                            _strip(locked: true),
                          ],
                  ),
                ),
                // Bàn phím mở, chữ to: thanh dưới cuộn, nút luôn thấy trước
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: area.maxHeight / 2),
                  child: _bottom(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _form(BuildContext context) {
    final summary = _order.summary;
    final methods = _methods;
    final method = _method;
    final pending = _pendingText;
    void edited() => setState(() => _notice = null);
    return [
      Text(
        orderRoomText(summary),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (summary.guestName.isNotEmpty) Text('Khách ${summary.guestName}'),
      Text(
        'Còn lại: ${formatDong(_balance)}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (pending != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FormNotice(pending),
        ),
      const SizedBox(height: 16),
      MoneyField(
        controller: _amount,
        label: 'Số tiền khách trả',
        enabled: !_busy,
        error: _showErrors ? _amountError : null,
        onChanged: edited,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: _busy
              ? null
              : () {
                  _amount.text = groupThousands(_balance);
                  edited();
                },
          child: const Text('Thu hết phần còn lại'),
        ),
      ),
      const SizedBox(height: 8),
      if (methods == null)
        FieldLoad(
          _methodsLoad,
          loadingText: 'Đang tải phương thức…',
          onRetry: _loadMethods,
        )
      else if (methods.isEmpty)
        const MutedText('Chưa có phương thức nào đang dùng, thêm ở web.')
      else
        ChoiceField(
          label: 'Phương thức',
          options: [
            for (final m in methods) (id: m.id, name: paymentMethodText(m)),
          ],
          selected: _methodId,
          enabled: !_busy,
          error: _showErrors ? _methodError : null,
          onChanged: _choose,
        ),
      if (method != null && method.bankTransfer) ...[
        _shiftHint(methods!, method),
        const SizedBox(height: 16),
        OrderTextField(
          key: const ValueKey('bankRef'),
          _bankRef,
          'Mã giao dịch',
          enabled: !_busy,
          error: _showErrors ? _refError : null,
          capitalization: TextCapitalization.none,
        ),
        const MutedText('Nên điền: máy chủ dựa vào mã này để chặn thu trùng.'),
      ],
      const SizedBox(height: 16),
      OrderTextField(
        key: const ValueKey('note'),
        _note,
        'Ghi chú',
        enabled: !_busy,
        error: _showErrors ? _noteError : null,
        maxLines: 4,
      ),
      const MutedText('Không gõ số tài khoản, số điện thoại của khách.'),
      const SizedBox(height: 16),
      _strip(locked: false),
    ];
  }

  void _choose(int id) => setState(() {
    _notice = null;
    _methodId = id;
  });

  /// Tài khoản không phải của ca này thì nhắc, không tự đổi. Theo giờ của máy.
  Widget _shiftHint(List<PaymentMethod> methods, PaymentMethod chosen) {
    final shift = PaymentShift.at(widget.page.now());
    if (chosen.shift == shift) return const SizedBox.shrink();
    final right = methods
        .where((m) => m.bankTransfer && m.shift == shift)
        .firstOrNull;
    if (right == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: MutedText(
          'Chưa có tài khoản nào gắn với ${shift.label}. Kiểm lại tài khoản '
          'nhận tiền.',
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FormNotice(
            'Đang là ${shift.label}, tài khoản nhận là '
            '${paymentMethodText(right)}.',
          ),
          TextButton(
            onPressed: _busy ? null : () => _choose(right.id),
            child: const Text('Dùng tài khoản này'),
          ),
        ],
      ),
    );
  }

  Widget _bottom() {
    final notice = _notice;
    final blocker = _unclear == null ? _bills.blocker : null;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SingleChildScrollView(
        reverse: true,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (notice != null) FormNotice(notice),
            if (blocker != null) FormNotice(blocker),
            if (_billsDropped && _unclear == null)
              const FormNotice(
                'App đã bỏ ảnh bill vừa chọn. Cần ảnh thì chọn lại trước khi '
                'ghi.',
              ),
            FilledButton(
              onPressed:
                  _busy ||
                      _picking ||
                      blocker != null ||
                      _unclear == null && _methods == null
                  ? null
                  : _submit,
              child: Text(
                _busy
                    ? 'Đang kiểm lại đơn…'
                    : _unclear != null
                    ? 'Gửi lại'
                    : 'Xem lại',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
