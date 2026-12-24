import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/idempotency_key.dart';
import '../../../core/format/money.dart';
import '../../../core/latest_load.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/money_field.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../room_search/data/room_search.dart';
import '../../room_search/ui/room_search_form.dart' show formatStayLength;
import '../data/booking_repository.dart';
import 'new_order_dialog.dart';
import 'order_form_fields.dart';

/// Mở chi tiết đơn từ màn tạo đơn. [created] thì thay luôn màn tạo đơn.
typedef OpenBookedOrder = void Function(
  BuildContext context,
  int code, {
  required bool created,
});

/// Không xem được tiền thì không xác nhận được giá, nên cần cả hai quyền.
bool canBook(Set<String> permissions) =>
    permissions.contains('booking.create') &&
    permissions.contains('money.view');

/// Mở màn tạo đơn cho [room], theo đúng điều kiện đã tìm ra phòng đó.
void openNewOrder(
  BuildContext context, {
  required SessionController session,
  required BookingRepository repository,
  required AvailableRoom room,
  required RoomSearchQuery query,
  required DateTime Function() now,
  required OpenBookedOrder onOpenOrder,
}) {
  // Chạm đúp chỉ mở một lần
  if (ModalRoute.of(context)?.isCurrent == false) return;
  unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NewOrderPage(
          session: session,
          repository: repository,
          room: room,
          query: query,
          now: now,
          onOpenOrder: onOpenOrder,
        ),
      ),
    ),
  );
}

/// Tạo đơn một phòng. Phòng, giờ, số khách lấy từ Tìm phòng, không sửa ở đây.
/// Không thu tiền.
class NewOrderPage extends StatelessWidget {
  const NewOrderPage({
    super.key,
    required this.session,
    required this.repository,
    required this.room,
    required this.query,
    this.now = DateTime.now,
    required this.onOpenOrder,
  });

  final SessionController session;
  final BookingRepository repository;
  final AvailableRoom room;
  final RoomSearchQuery query;
  final DateTime Function() now;
  final OpenBookedOrder onOpenOrder;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Đặt phòng ${room.roomCode}',
    body: (_, user) => _NewOrderPanel(
      // Người khác thì không còn gì của người trước
      key: ValueKey((user.id, session.epoch)),
      page: this,
      user: user,
    ),
  );
}

class _NewOrderPanel extends StatefulWidget {
  const _NewOrderPanel({super.key, required this.page, required this.user});

  final NewOrderPage page;
  final CurrentUser user;

  @override
  State<_NewOrderPanel> createState() => _NewOrderPanelState();
}

class _NewOrderPanelState extends State<_NewOrderPanel>
    with WidgetsBindingObserver, WriteDialogHost {
  final _price = LatestLoad<RoomPrice>();
  final _sources = LatestLoad<List<BookingSource>>();

  final _guest = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  final _charge = TextEditingController();
  final _reason = TextEditingController();
  int? _sourceId;

  /// Giá hệ thống đang nằm trong [_charge], null khi người dùng đã tự nhập.
  int? _filledPrice;

  /// Đã bấm Xem lại khi còn thiếu.
  bool _submitted = false;

  /// Đang chuẩn bị hoặc đang mở bước xem lại: khoá mọi ô.
  bool _reviewing = false;
  String? _notice;

  /// Giá đang hiện trong bước xem lại.
  RoomPrice? _reviewed;

  /// Các lần gửi chưa rõ kết quả. Tạo lại đúng nội dung đó thì dùng lại khoá,
  /// máy chủ trả đơn đã ghi thay vì tạo đơn thứ hai.
  final Map<String, NewOrder> _unclear = {};

  /// Đơn đã tạo xong khi hộp không còn mở.
  int? _lateCode;

  bool _wasHidden = false;

  SessionController get _session => widget.page.session;
  Set<String> get _permissions => widget.user.permissions;
  bool get _canOverride => _permissions.contains('booking.override_price');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (canBook(_permissions)) _load();
  }

  @override
  void didUpdateWidget(_NewOrderPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.user.permissions;
    if (setEquals(old, _permissions)) return;
    closeWriteDialogAfterFrame();
    final allowed = canBook(_permissions);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (allowed) {
        _fillPrice(force: !_canOverride);
        if (!canBook(old)) _load();
      } else {
        _clear();
      }
    });
  }

  /// Trở lại app thì giá và quyền có thể đã khác.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      unawaited(canBook(_permissions) ? _loadPrice() : _reloadPermissions());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _price.dispose();
    _sources.dispose();
    for (final c in [_guest, _phone, _note, _charge, _reason]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void onLateWrite() => setState(() {});

  void _clear() {
    for (final c in [_guest, _phone, _note, _charge, _reason]) {
      c.clear();
    }
    setState(() {
      _sourceId = null;
      _filledPrice = null;
      _submitted = false;
      _notice = null;
    });
  }

  void _load() {
    unawaited(_loadPrice());
    unawaited(_sources.run(widget.page.repository.sources));
  }

  /// Có thể vừa được cấp lại quyền.
  Future<void> _reloadPermissions() async {
    try {
      await _session.reloadPermissions();
    } catch (_) {
      // Giữ nguyên màn, lần trở lại app sau đọc tiếp
    }
  }

  /// Đọc lại quyền rồi mới lấy giá. Trả null khi không có bản mới.
  Future<RoomPrice?> _loadPrice() async {
    final query = widget.page.query;
    await _price.run(() async {
      if (!canBook(await _session.reloadPermissions())) {
        throw const ApiException.sessionChanged();
      }
      return widget.page.repository.price(
        roomId: widget.page.room.roomId,
        checkInAt: query.checkInAt,
        checkOutAt: query.checkOutAt,
        guestCount: query.guestCount,
      );
    });
    if (!mounted || _price.loading) return null;
    final price = _price.value;
    if (price == null) return null;
    _fillPrice();
    final reviewed = _reviewed;
    if (reviewed != null && !writeSent && reviewed.amount != price.amount) {
      closeWriteDialog();
    }
    return price;
  }

  /// Điền giá hệ thống vào ô tiền, trừ khi người dùng đã tự nhập giá khác.
  void _fillPrice({bool force = false}) {
    final price = _price.value;
    if (price == null) return;
    final typed = moneyOf(_charge);
    if (!force && typed != null && typed != _filledPrice) return;
    final amount = price.amount;
    _filledPrice = amount;
    _charge.text = amount == null ? '' : groupThousands(amount);
    if (force) _reason.clear();
    setState(() {});
  }

  /// Tiền phòng sẽ gửi, null khi chưa có.
  int? get _amount => _canOverride ? moneyOf(_charge) : _price.value?.amount;

  bool get _overridden {
    final system = _price.value?.amount;
    return system != null && _amount != system;
  }

  String? get _guestError => guestNameError(_guest.text);
  String? get _phoneError => phoneError(_phone.text);
  String? get _noteError => noteError(_note.text);
  String? get _sourceError => _source == null ? 'Hãy chọn nguồn khách' : null;
  String? get _chargeError => chargeError(_amount);
  String? get _reasonError =>
      priceReasonError(_reason.text, required: _overridden);

  BookingSource? get _source =>
      _sources.value?.where((s) => s.id == _sourceId).firstOrNull;

  /// Đang gõ dở thì chưa báo lỗi, bấm Xem lại rồi mới báo.
  String? _shown(String? error) => _submitted ? error : null;

  bool get _dirty =>
      _sourceId != null ||
      [_guest, _phone, _note, _reason].any((c) => c.text.isNotEmpty) ||
      _canOverride && moneyOf(_charge) != _filledPrice ||
      _unclear.isNotEmpty;

  void _say(String text) => setState(() => _notice = text);

  Future<void> _review() async {
    if (_reviewing || ModalRoute.of(context)?.isCurrent == false) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = true;
      _notice = null;
    });
    if ([
      _guestError,
      _phoneError,
      _noteError,
      _sourceError,
      _chargeError,
      _reasonError,
    ].any((e) => e != null)) {
      return _say('Còn ô chưa đúng, xem lại các ô báo đỏ.');
    }
    setState(() => _reviewing = true);
    try {
      await _reviewAndSend();
    } finally {
      _reviewed = null;
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _reviewAndSend() async {
    final seen = _price.value;
    final source = _source;
    final amount = _amount;
    final permissions = _permissions;
    if (seen == null || source == null || amount == null) return;
    final fresh = await _loadPrice();
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent == false ||
        AccountScaffold.isLoggingOut(context)) {
      return;
    }
    bool samePermissions() =>
        setEquals(_session.user?.permissions, permissions);
    if (!samePermissions()) return _say(_permissionsText);
    if (fresh == null) return _say('Chưa lấy lại được giá. Thử lại sau.');
    if (fresh.amount != seen.amount) return _say(_priceText);

    final page = widget.page;
    final NewOrder order = (
      roomId: page.room.roomId,
      checkInAt: page.query.checkInAt,
      checkOutAt: page.query.checkOutAt,
      guestCount: page.query.guestCount,
      sourceId: source.id,
      guestName: _guest.text.trim(),
      phone: textOrNull(_phone),
      roomCharge: amount,
      priceReason: amount == seen.amount ? null : textOrNull(_reason),
      note: textOrNull(_note),
    );
    final unclearKey = _unclear.entries
        .where((e) => e.value == order)
        .firstOrNull
        ?.key;
    final key = unclearKey ?? newIdempotencyKey();
    _reviewed = fresh;
    final (reply: code, :sent, :uncertain) = await openWriteDialog<int>(
      uncertain: unclearKey != null,
      (write) => NewOrderDialog(
        order: order,
        roomCode: page.room.roomCode,
        facilityName: page.room.facilityName,
        sourceName: source.name,
        systemPrice: fresh.amount,
        now: page.now(),
        idempotencyKey: key,
        maybeOurs: _unclear.keys.any((k) => k != key),
        onOpenOrder: (code) => _openOrder(code, created: false),
        send: (key) => write(
          () async => _lateCode = await page.repository.create(
            order,
            idempotencyKey: key,
          ),
        ),
      ),
    );
    if (code != null) {
      orderWrites.changed();
      if (mounted) _openOrder(code, created: true);
      return;
    }
    if (!mounted) return;
    if (uncertain) {
      _unclear[key] = order;
    } else {
      _unclear.remove(key);
    }
    if (sent) orderWrites.changed();
    if (!samePermissions()) {
      // Form đã bị xoá, màn báo thiếu quyền tự nói phần chưa rõ
      if (!canBook(_session.user?.permissions ?? const {})) return;
      return _say(
        uncertain ? '$_permissionsText $_unclearText' : _permissionsText,
      );
    }
    void explain() {
      final now = _price.value;
      final changed = now != null && now.amount != fresh.amount;
      if (changed || uncertain) {
        _say([if (changed) _priceText, if (uncertain) _unclearText].join(' '));
      }
    }

    explain();
    if (!sent) return;
    // Bị từ chối: giá, nguồn, quyền có thể đã khác
    unawaited(_sources.run(page.repository.sources));
    unawaited(
      _loadPrice().then((price) {
        if (mounted && price != null && !_reviewing) explain();
      }),
    );
  }

  static const _priceText =
      'Giá hệ thống vừa thay đổi. Xem lại tiền phòng rồi bấm lại.';
  static const _permissionsText =
      'Quyền của bạn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _unclearText =
      'Lần gửi vừa rồi chưa rõ kết quả, đơn có thể đã được tạo. Bấm Xem lại '
      'rồi gửi lại, để nguyên nội dung thì không bị tạo hai đơn.';

  void _openOrder(int code, {required bool created}) =>
      widget.page.onOpenOrder(context, code, created: created);

  /// Rời màn khi đã nhập.
  Future<void> _confirmLeave() async {
    if (AccountScaffold.isLoggingOut(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final leave = await confirmDiscard(
      context,
      title: 'Bỏ đơn đang nhập?',
      text: _unclear.isEmpty
          ? 'Nội dung đã nhập sẽ mất.'
          : 'Lần gửi trước chưa rõ kết quả, đơn có thể đã được tạo. '
                'Xem ở Đặt phòng trước khi tạo lại.',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final lateCode = _lateCode;
    if (lateCode != null && !_reviewing) {
      return Center(
        child: SingleChildScrollView(
          child: StateMessage(
            icon: Icons.check_circle_outline,
            title: 'Đã tạo đơn $lateCode',
            action: OutlinedButton(
              onPressed: () => _openOrder(lateCode, created: true),
              child: const Text('Mở đơn'),
            ),
          ),
        ),
      );
    }
    if (!canBook(_permissions)) {
      return Center(
        child: SingleChildScrollView(
          child: StateMessage(
            icon: Icons.lock_outline,
            title: 'Tài khoản của bạn chưa được tạo đơn',
            detail: _unclear.isEmpty
                ? null
                : 'Lần gửi trước chưa rõ kết quả, đơn có thể đã được tạo. '
                      'Xem ở Đặt phòng.',
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        _price,
        _sources,
        _guest,
        _phone,
        _note,
        _charge,
        _reason,
      ]),
      builder: (context, _) => PopScope(
        canPop: !_dirty && !_reviewing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_confirmLeave());
        },
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                _stay(),
                ..._priceFields(),
                _text(
                  _guest,
                  'Tên khách',
                  error: _shown(_guestError),
                  capitalization: TextCapitalization.words,
                ),
                _text(
                  _phone,
                  'Số điện thoại',
                  error: _shown(_phoneError),
                  keyboard: TextInputType.phone,
                ),
                _sourceField(),
                _text(_note, 'Ghi chú', error: _shown(_noteError), maxLines: 4),
                if (_notice case final notice?) FormNotice(notice),
                FilledButton(
                  onPressed: _canReview ? _review : null,
                  child: Text(_reviewing ? 'Đang kiểm lại giá…' : 'Xem lại'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _canReview {
    final price = _price.value;
    return !_reviewing &&
        !_price.loading &&
        price != null &&
        (price.amount != null || _canOverride) &&
        _sources.value != null;
  }

  Widget _stay() {
    final page = widget.page;
    final RoomSearchQuery(:checkInAt, :checkOutAt, :guestCount) = page.query;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(
              'Phòng ${page.room.roomCode} · ${page.room.facilityName}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Giờ nhận ${formatVietnamDateTime(checkInAt)}'),
            Text('Giờ trả ${formatVietnamDateTime(checkOutAt)}'),
            Text(
              '${formatStayLength(checkInAt, checkOutAt)}, $guestCount khách',
            ),
            const MutedText('Muốn đổi phòng, giờ thì quay lại Tìm phòng.'),
          ],
        ),
      ),
    );
  }

  List<Widget> _priceFields() {
    final price = _price.value;
    if (price == null) {
      return [
        FieldLoad(_price, loadingText: 'Đang tính giá…', onRetry: _loadPrice),
      ];
    }
    final system = price.amount;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            system == null
                ? 'Chưa có giá hệ thống'
                : 'Giá hệ thống ${formatDong(system)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final note in price.notes) MutedText(note),
          if (system == null && !_canOverride)
            const Text(
              'Nhờ người được chốt giá tạo đơn này.',
              style: TextStyle(color: AppColors.warningText),
            ),
        ],
      ),
      if (_canOverride) ...[
        MoneyField(
          controller: _charge,
          label: 'Tiền phòng',
          enabled: !_reviewing,
          error: _shown(_chargeError),
        ),
        if (_overridden || system == null)
          _text(
            _reason,
            'Lý do chốt giá',
            error: _shown(_reasonError),
            maxLines: 4,
          ),
      ],
    ];
  }

  Widget _sourceField() {
    final sources = _sources.value;
    if (sources == null) {
      return FieldLoad(
        _sources,
        loadingText: 'Đang tải nguồn khách…',
        onRetry: () => _sources.run(widget.page.repository.sources),
      );
    }
    return ChoiceField(
      label: 'Nguồn khách',
      options: sources,
      selected: _source?.id,
      enabled: !_reviewing,
      error: _shown(_sourceError),
      onChanged: (id) => setState(() => _sourceId = id),
    );
  }

  Widget _text(
    TextEditingController controller,
    String label, {
    String? error,
    TextInputType? keyboard,
    TextCapitalization capitalization = TextCapitalization.sentences,
    int maxLines = 1,
  }) => OrderTextField(
    controller,
    label,
    enabled: !_reviewing,
    error: error,
    keyboard: keyboard,
    capitalization: capitalization,
    maxLines: maxLines,
  );
}
