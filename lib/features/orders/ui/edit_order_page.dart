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
import '../../../core/ui/guest_counter.dart';
import '../../../core/ui/money_field.dart';
import '../../../core/ui/stamp_field.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../housekeeping/data/housekeeping_room.dart';
import '../../room_search/data/room_search.dart';
import '../../room_search/data/room_search_repository.dart';
import '../../room_search/ui/room_search_form.dart';
import '../../payments/ui/take_payment_page.dart';
import '../../services/data/service_repository.dart';
import '../data/booking_repository.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'edit_order_dialog.dart';
import 'order_form_fields.dart';
import 'order_widgets.dart';

/// Những gì sửa đơn, thêm, xoá dịch vụ và thu tiền cần ngoài đơn đang mở.
typedef EditOrderTools = ({
  BookingRepository bookings,
  RoomSearchRepository rooms,
  ServiceRepository services,

  /// Null khi công tắc Thu tiền tắt: không có nút, không có đường nào khác vào.
  PaymentTools? payments,
  void Function(BuildContext context, int code) openOrder,
});

/// Đơn đã đóng chỉ sửa được ghi chú, làm trên web.
bool canEditOrder(OrderSummary order, Set<String> permissions) =>
    permissions.contains('booking.view') &&
    permissions.contains('booking.update') &&
    (order.status == OrderStatus.isNew || order.status == OrderStatus.inStay);

/// Sửa đơn, đổi phòng, gia hạn. Trả true khi máy chủ đã nhận.
class EditOrderPage extends StatelessWidget {
  const EditOrderPage({
    super.key,
    required this.session,
    required this.orders,
    required this.tools,
    required this.detail,
    required this.permissions,
    required this.facilityName,
    required this.now,
    required this.onLateWrite,
  });

  final SessionController session;
  final OrderRepository orders;
  final EditOrderTools tools;

  /// Bản đơn vừa tải, đọc bằng bộ quyền [permissions].
  final OrderDetail detail;
  final Set<String> permissions;
  final String? Function(int facilityId) facilityName;
  final DateTime Function() now;

  /// Lệnh có kết quả sau khi màn này đã đóng.
  final VoidCallback onLateWrite;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Sửa đơn ${detail.summary.code}',
    body: (_, user) => _EditOrderPanel(
      // Người khác thì không còn gì của người trước
      key: ValueKey((user.id, session.epoch)),
      page: this,
      user: user,
    ),
  );
}

/// Những thứ quyết định giá phòng.
typedef _Stay = ({
  int roomId,
  DateTime checkInAt,
  DateTime checkOutAt,
  int guestCount,
});

typedef _Hours = ({DateTime checkInAt, DateTime checkOutAt, int guestCount});

class _EditOrderPanel extends StatefulWidget {
  const _EditOrderPanel({super.key, required this.page, required this.user});

  final EditOrderPage page;
  final CurrentUser user;

  @override
  State<_EditOrderPanel> createState() => _EditOrderPanelState();
}

class _EditOrderPanelState extends State<_EditOrderPanel>
    with WidgetsBindingObserver, WriteDialogHost {
  /// Lựa chọn "giữ nguyên phòng", hoặc "để chưa xếp".
  static const _keepRoom = 0;

  /// Bản đơn đang so với, và bộ quyền lúc đọc nó.
  late OrderDetail _base = widget.page.detail;
  late Set<String> _basePermissions = widget.page.permissions;

  final _reload = LatestLoad<OrderDetail>();
  final _sources = LatestLoad<List<BookingSource>>();
  final _rooms = LatestLoad<({_Hours at, List<AvailableRoom> rooms})>();
  final _quote = LatestLoad<({_Stay at, RoomPrice price})>();

  late final _guest = TextEditingController(text: _base.summary.guestName);
  late final _phone = TextEditingController(text: _base.phone);
  late final _note = TextEditingController(text: _base.note);
  final _charge = TextEditingController();
  final _reason = TextEditingController();

  // Các ô không phải ô chữ: null là giữ như đơn
  AvailableRoom? _room;
  DateTime? _checkIn;
  DateTime? _checkOut;
  int? _guests;
  BookingSource? _source;

  /// Giá app tự điền trong [_charge].
  int? _filledCharge;
  bool _wantsRooms = false;
  bool _submitted = false;

  /// Đang chuẩn bị hoặc đang mở bước xem lại: khoá mọi ô.
  bool _reviewing = false;
  String? _notice;

  /// Bản đơn và giá đang hiện trong bước xem lại.
  ({OrderDetail detail, int? price})? _reviewed;

  /// Các lần gửi chưa rõ kết quả, theo khoá. Gửi lại đúng nội dung đó thì dùng
  /// lại khoá.
  final Map<String, OrderChanges> _unclear = {};

  /// Đã có lần gửi chưa rõ kết quả, kể cả khi sau đó thấy bản mới.
  bool _maybeSaved = false;

  /// Bản mới vừa rồi làm mất giờ, số khách hoặc tiền đang nhập.
  bool _dropped = false;

  /// Máy chủ vừa không cho đọc đơn này nữa.
  bool _denied = false;

  bool _wasHidden = false;

  SessionController get _session => widget.page.session;
  int get _code => _base.summary.code;

  /// Có quyền, và bản đơn đang giữ được đọc bằng quyền đó.
  bool _can(String permission) =>
      widget.user.permissions.contains(permission) &&
      _basePermissions.contains(permission);

  OrderMoney? get _money => _can('money.view') ? _base.summary.money : null;
  bool get _canContact => _can('guest.contact_view');
  bool get _canOverride => _money != null && _can('booking.override_price');
  bool get _editable =>
      !_denied && canEditOrder(_base.summary, widget.user.permissions);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fillCharge(force: true);
    unawaited(_loadSources());
    if (_base.summary.unassigned && _money != null) {
      _wantsRooms = true;
      unawaited(_loadRooms());
    }
  }

  @override
  void didUpdateWidget(_EditOrderPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (setEquals(oldWidget.user.permissions, widget.user.permissions)) return;
    closeWriteDialogAfterFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dropForbidden();
      unawaited(_loadOrder());
    });
  }

  /// Trở lại app thì đơn, giá và quyền có thể đã khác.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      unawaited(_loadOrder());
      if (_stayChanged && _hoursError == null) unawaited(_loadQuote());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final ChangeNotifier c in [
      _reload,
      _sources,
      _rooms,
      _quote,
      _guest,
      _phone,
      _note,
      _charge,
      _reason,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void onLateWrite() => unawaited(_loadOrder());

  /// Vừa mất quyền xem thì xoá luôn thứ đang nhập.
  void _dropForbidden() {
    if (!_canContact) _phone.clear();
    if (_money == null) {
      _room = _checkIn = _checkOut = null;
      _guests = null;
      _reason.clear();
    }
    _fillCharge(force: !_canOverride);
    setState(() {});
  }

  // ---------------------------------------------------------------- tải

  Future<void> _loadSources() async {
    await _sources.run(widget.page.tools.bookings.sources);
    final picked = _source;
    final sources = _sources.value;
    if (!mounted || picked == null || sources == null) return;
    _source = sources.where((s) => s.id == picked.id).firstOrNull;
    if (_source != null) return;
    _say('Nguồn ${picked.name} đã ngừng dùng nên đã bỏ chọn.');
  }

  /// Đọc lại quyền rồi mới đọc đơn. Trả null khi không có bản mới.
  Future<OrderDetail?> _loadOrder() async {
    var permissions = const <String>{};
    var denied = false;
    final run = _reload.run(() async {
      permissions = await _session.reloadPermissions();
      try {
        return await widget.page.orders.detail(
          _code,
          OrderAccess.of(permissions),
        );
      } on ApiException catch (e) {
        denied = e.status == 403 || e.status == 404;
        rethrow;
      }
    });
    final attempt = _reload.attempts;
    await run;
    if (!mounted || _reload.loading) return null;
    // Lượt cũ về muộn thì không tính
    if (denied && attempt == _reload.attempts) {
      setState(() => _denied = true);
      closeWriteDialog();
      return null;
    }
    final fresh = _reload.value;
    // Quyền vừa đổi thì didUpdateWidget tải lại lần nữa
    if (fresh == null || !setEquals(permissions, widget.user.permissions)) {
      return null;
    }
    _adopt(fresh, permissions);
    return fresh;
  }

  /// Lấy bản đơn mới. Ô chưa đụng theo bản mới, ô đã đổi giữ nguyên.
  void _adopt(OrderDetail fresh, Set<String> permissions) {
    final old = _base;
    final oldStay = _stay, oldChanged = _stayChanged;
    final untouched = [
      if (!_guestChanged) (_guest, fresh.summary.guestName),
      if (!_phoneChanged) (_phone, fresh.phone ?? ''),
      if (!_noteChanged) (_note, fresh.note ?? ''),
    ];
    var dropped =
        fresh.summary.unassigned &&
        (_checkIn != null || _checkOut != null || _guests != null);
    _denied = false;
    _base = fresh;
    _basePermissions = permissions;
    for (final (controller, text) in untouched) {
      if (controller.text != text) controller.text = text;
    }
    final order = fresh.summary;
    if (_source?.id == fresh.sourceId) _source = null;
    if (_guests == fresh.guestCount || order.unassigned) _guests = null;
    if (_checkIn == order.checkInAt || order.unassigned) _checkIn = null;
    if (_checkOut == order.checkOutAt || order.unassigned) _checkOut = null;
    if (!order.unassigned && _room?.roomId == fresh.roomId) _room = null;
    if (order.unassigned && _money != null && !_wantsRooms) {
      _wantsRooms = true;
      unawaited(_loadRooms());
    }
    if (_stay != oldStay || _stayChanged != oldChanged) {
      if (_onStayChanged()) dropped = true;
    } else {
      _fillCharge();
    }
    if (fresh.version != old.version) {
      _dropped = dropped;
      final ours = _unclear.isNotEmpty || writeSent;
      _unclear.clear();
      _notice = ours
          ? _maybeSavedText
          : dropped
          ? _droppedText
          : _conflictText;
    }
    final reviewed = _reviewed;
    if (reviewed != null && !writeSent && _differs(fresh, reviewed.detail)) {
      closeWriteDialog();
    }
    setState(() {});
  }

  static bool _differs(OrderDetail a, OrderDetail b) =>
      a.version != b.version ||
      a.summary.money?.balance != b.summary.money?.balance;

  Future<void> _loadRooms() async {
    if (_hoursError != null) return;
    final at = _hours;
    await _rooms.run(
      () async => (
        at: at,
        rooms: await widget.page.tools.rooms.search(
          RoomSearchQuery(
            checkInAt: at.checkInAt,
            checkOutAt: at.checkOutAt,
            guestCount: at.guestCount,
          ),
        ),
      ),
    );
    if (!mounted) return;
    final rooms = _freeRooms;
    final picked = _room;
    if (rooms == null ||
        picked == null ||
        rooms.any((r) => r.roomId == picked.roomId)) {
      return;
    }
    _room = null;
    final dropped = _onStayChanged();
    _say(
      'Phòng ${picked.roomCode} không còn trống ở giờ này nên đã bỏ chọn'
      '${dropped ? ', cùng tiền phòng bạn nhập' : ''}.',
    );
  }

  /// Trả null khi không có giá mới cho đúng chỗ ở đang chọn.
  Future<RoomPrice?> _loadQuote() async {
    final at = _stay;
    await _quote.run(
      () async => (
        at: at,
        price: await widget.page.tools.bookings.price(
          roomId: at.roomId,
          checkInAt: at.checkInAt,
          checkOutAt: at.checkOutAt,
          guestCount: at.guestCount,
        ),
      ),
    );
    if (!mounted || _quote.loading) return null;
    final price = _newPrice;
    if (price == null) return null;
    _fillCharge();
    final reviewed = _reviewed;
    if (reviewed != null && !writeSent && reviewed.price != price.amount) {
      closeWriteDialog();
    }
    return price;
  }

  // ---------------------------------------------------------------- ô nhập

  _Hours get _hours => (
    checkInAt: _checkIn ?? _base.summary.checkInAt,
    checkOutAt: _checkOut ?? _base.summary.checkOutAt,
    guestCount: _guests ?? _base.guestCount,
  );

  _Stay get _stay {
    final (:checkInAt, :checkOutAt, :guestCount) = _hours;
    return (
      roomId: _room?.roomId ?? _base.roomId,
      checkInAt: checkInAt,
      checkOutAt: checkOutAt,
      guestCount: guestCount,
    );
  }

  /// Máy chủ tính lại giá khi phòng, giờ hoặc số khách khác bản của đơn.
  bool get _stayChanged =>
      _checkIn != null ||
      _checkOut != null ||
      _guests != null ||
      _room != null && _room?.roomId != _base.roomId;

  String? get _hoursError => _checkIn == null && _checkOut == null
      ? null
      : RoomSearchForm(
          checkIn: _hours.checkInAt,
          checkOut: _hours.checkOutAt,
        ).rangeError;

  /// Phòng trống ở đúng giờ đang chọn, trừ phòng đơn đang giữ.
  List<AvailableRoom>? get _freeRooms {
    final loaded = _rooms.value;
    if (loaded == null || loaded.at != _hours) return null;
    return [
      for (final r in loaded.rooms)
        if (_base.summary.unassigned || r.roomId != _base.roomId) r,
    ];
  }

  RoomPrice? get _newPrice {
    final loaded = _quote.value;
    return _stayChanged && loaded?.at == _stay ? loaded?.price : null;
  }

  /// Giá máy chủ sẽ so với tiền gửi lên, null khi chưa có bảng giá. Đơn đã lưu
  /// lúc chưa có bảng giá thì máy chủ ghi giá hệ thống là 0.
  int? get _systemPrice => _stayChanged
      ? _newPrice?.amount
      : _base.systemPrice == 0
      ? null
      : _base.systemPrice;

  /// Tiền khi người dùng không tự nhập, null khi chưa có. Xếp đơn vào phòng
  /// chưa có bảng giá thì máy chủ giữ tiền của đơn.
  int? get _defaultCharge {
    final money = _money;
    if (money == null || !_stayChanged) return money?.roomCharge;
    final price = _newPrice;
    if (price == null) return null;
    return price.amount ?? (_base.summary.unassigned ? money.roomCharge : null);
  }

  int? get _amount => _canOverride ? moneyOf(_charge) : _defaultCharge;

  bool get _sendsCharge {
    final money = _money;
    return money != null && (_stayChanged || _amount != money.roomCharge);
  }

  /// Giá tự chốt, phải đi kèm lý do.
  bool get _handPriced =>
      _sendsCharge &&
      _amount != _systemPrice &&
      !(_systemPrice == null && _amount == _defaultCharge);

  bool get _guestChanged =>
      _guest.text.trim() != _base.summary.guestName.trim();
  bool get _phoneChanged =>
      _canContact && phoneKey(_phone.text) != phoneKey(_base.phone ?? '');
  bool get _noteChanged => _note.text.trim() != (_base.note ?? '').trim();

  String? get _guestError => _guestChanged ? guestNameError(_guest.text) : null;
  String? get _phoneError => !_phoneChanged
      ? null
      : _phone.text.trim().isEmpty
      ? 'Ở đây chỉ đổi sang số khác, không bỏ trống được'
      : phoneError(_phone.text);
  String? get _noteError => _noteChanged ? noteError(_note.text) : null;
  String? get _chargeError => _sendsCharge ? chargeError(_amount) : null;
  String? get _reasonError => _handPriced
      ? priceReasonError(_reason.text, required: _systemPrice != null)
      : null;

  OrderChanges get _changes => (
    version: _base.version,
    roomId: _room?.roomId,
    checkInAt: _checkIn,
    checkOutAt: _checkOut,
    guestCount: _guests,
    sourceId: _source?.id,
    guestName: _guestChanged ? _guest.text.trim() : null,
    phone: _phoneChanged ? _phone.text.trim() : null,
    roomCharge: _sendsCharge ? _amount : null,
    priceReason: _handPriced ? textOrNull(_reason) : null,
    note: _noteChanged ? _note.text.trim() : null,
  );

  static OrderChanges _nothing(int version) => (
    version: version,
    roomId: null,
    checkInAt: null,
    checkOutAt: null,
    guestCount: null,
    sourceId: null,
    guestName: null,
    phone: null,
    roomCharge: null,
    priceReason: null,
    note: null,
  );

  bool get _dirty => _changes != _nothing(_base.version) || _unclear.isNotEmpty;

  /// Đang gõ dở thì chưa báo lỗi, bấm Xem lại rồi mới báo.
  String? _shown(String? error) => _submitted ? error : null;

  void _say(String text) => setState(() => _notice = text);

  /// Điền tiền mặc định, trừ khi người dùng đã tự nhập số khác.
  void _fillCharge({bool force = false}) {
    final typed = moneyOf(_charge);
    final amount = _defaultCharge;
    if (!force && typed != null && typed != _filledCharge && typed != amount) {
      return;
    }
    _filledCharge = amount;
    _charge.text = amount == null ? '' : groupThousands(amount);
    if (force) _reason.clear();
  }

  /// Chỗ ở vừa đổi: tiền đã nhập là của chỗ cũ nên không mang sang.
  /// Trả true khi vừa bỏ số người dùng tự nhập.
  bool _onStayChanged() {
    final dropped = _canOverride && moneyOf(_charge) != _filledCharge;
    _fillCharge(force: true);
    if (_stayChanged && _hoursError == null) unawaited(_loadQuote());
    // Lượt đang tải có thể là của giờ khác, để nó về là mất danh sách đang đúng
    if (_wantsRooms && (_rooms.loading || _rooms.value?.at != _hours)) {
      unawaited(_loadRooms());
    }
    setState(() {});
    return dropped;
  }

  void _pick(VoidCallback change) {
    if (_reviewing) return;
    _notice = null;
    change();
    if (_onStayChanged()) {
      _say('Chỗ ở đổi nên tiền phòng bạn nhập đã bỏ. Muốn giữ thì nhập lại.');
    }
  }

  // ---------------------------------------------------------------- lưu

  Future<void> _review() async {
    if (_reviewing || ModalRoute.of(context)?.isCurrent == false) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = true;
      _notice = null;
    });
    if ([
      _hoursError,
      _guestError,
      _phoneError,
      _noteError,
      _chargeError,
      _reasonError,
    ].any((e) => e != null)) {
      return _say('Còn ô chưa đúng, xem lại các ô báo đỏ.');
    }
    if (_changes == _nothing(_base.version)) {
      return _say('Chưa có gì thay đổi.');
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
    final seen = _changes;
    final seenPrice = _newPrice?.amount;
    final permissions = widget.user.permissions;
    bool samePermissions() =>
        setEquals(_session.user?.permissions, permissions);

    final before = await _loadOrder();
    if (!mounted) return;
    if (!samePermissions()) return _say(_permissionsText);
    if (before == null) {
      return _say('Chưa tải lại được đơn. ${_reload.error ?? ''}'.trimRight());
    }
    // Bản mới thì [_adopt] đã nói
    if (before.version != seen.version || !_editable) return;
    if (_stayChanged) {
      final price = await _loadQuote();
      if (!mounted) return;
      if (!samePermissions()) return _say(_permissionsText);
      if (price == null) return _say('Chưa lấy lại được giá. Thử lại sau.');
      if (price.amount != seenPrice) return _say(_priceText);
    }
    if (ModalRoute.of(context)?.isCurrent == false ||
        AccountScaffold.isLoggingOut(context)) {
      return;
    }
    if (_changes != seen) return _say('Đơn vừa thay đổi. Xem lại rồi bấm lại.');

    final page = widget.page;
    final unclearKey = _unclear.entries
        .where((e) => e.value == seen)
        .firstOrNull
        ?.key;
    final key = unclearKey ?? newIdempotencyKey();
    _reviewed = (detail: before, price: seenPrice);
    final (:reply, :sent, :uncertain) = await openWriteDialog<bool>(
      uncertain: unclearKey != null,
      (write) => EditOrderDialog(
        before: before,
        changes: seen,
        roomLabel: switch (_room) {
          final room? when seen.roomId != null =>
            '${room.roomCode}, ${room.facilityName}',
          _ => null,
        },
        sourceName: _source?.name,
        systemPrice: _systemPrice,
        facilityName: page.facilityName(before.summary.facilityId),
        now: page.now(),
        idempotencyKey: key,
        onOpenOrder: (code) => page.tools.openOrder(context, code),
        send: (key) => write(() async {
          await page.tools.bookings.update(_code, seen, idempotencyKey: key);
          if (!mounted) page.onLateWrite();
          return true;
        }),
      ),
    );
    if (reply != null) {
      orderWrites.changed();
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    if (!mounted) return;
    // Đơn có bản mới ngay lúc hộp còn mở
    final moved = _base.version != seen.version;
    if (uncertain) {
      _maybeSaved = true;
      if (!moved) _unclear[key] = seen;
    } else {
      _unclear.remove(key);
      // Lần gửi lại đã có câu trả lời rõ thì lần chưa rõ cũng không ghi
      if (unclearKey != null && _unclear.isEmpty) _maybeSaved = false;
    }
    if (sent) orderWrites.changed();
    if (!samePermissions()) {
      return _say(
        !uncertain
            ? _permissionsText
            : moved
            ? _maybeSavedText
            : '$_permissionsText $_unclearText',
      );
    }
    if (uncertain) {
      _say(moved ? _maybeSavedText : _unclearText);
    } else if (moved) {
      if (sent) _say(_dropped ? _droppedText : _conflictText);
    } else if (_differs(_base, before)) {
      _say('Tiền của đơn vừa thay đổi. Xem lại rồi bấm lại.');
    } else if (_stayChanged && _newPrice?.amount != seenPrice) {
      _say(_priceText);
    }
    if (!sent) return;
    // Bị từ chối hoặc chưa rõ: đơn, phòng, nguồn, giá có thể đã khác
    unawaited(_loadSources());
    if (_wantsRooms) unawaited(_loadRooms());
    await _loadOrder();
    if (mounted && _stayChanged) unawaited(_loadQuote());
  }

  static const _priceText =
      'Giá hệ thống vừa thay đổi. Xem lại tiền phòng rồi bấm lại.';
  static const _permissionsText =
      'Quyền của bạn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _conflictText =
      'Đơn vừa được sửa ở nơi khác. Ô bạn chưa đụng đã theo bản mới, ô bạn đã '
      'đổi vẫn giữ. Xem lại rồi bấm lại.';
  static const _droppedText =
      'Đơn vừa được sửa ở nơi khác. Giờ, số khách hoặc tiền phòng bạn nhập '
      'không còn hợp nên đã bỏ. Xem lại các ô rồi bấm lại.';
  static const _maybeSavedText =
      'Đơn vừa có bản mới sau lần gửi chưa rõ kết quả, có thể là thay đổi của '
      'bạn đã được lưu. Xem các ô bên trên trước khi gửi tiếp.';
  static const _unclearText =
      'Lần gửi vừa rồi chưa rõ kết quả, thay đổi có thể đã được lưu. Bấm Xem '
      'lại rồi gửi lại, để nguyên nội dung thì không bị ghi hai lần.';

  Future<void> _confirmLeave() async {
    if (AccountScaffold.isLoggingOut(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final leave = await confirmDiscard(
      context,
      title: 'Bỏ thay đổi đang nhập?',
      text: _unclear.isEmpty
          ? 'Nội dung đã đổi sẽ mất, đơn giữ như cũ.'
          : 'Lần gửi trước chưa rõ kết quả, thay đổi có thể đã được lưu. '
                'Xem lại đơn trước khi sửa tiếp.',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------- màn

  @override
  Widget build(BuildContext context) => _editable
      ? ListenableBuilder(
          listenable: Listenable.merge([
            _reload,
            _sources,
            _rooms,
            _quote,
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
                  children: _fields(),
                ),
              ),
            ),
          ),
        )
      : Center(
          child: SingleChildScrollView(
            child: StateMessage(
              icon: Icons.lock_outline,
              title: 'Không sửa được đơn này nữa',
              detail: !_maybeSaved
                  ? 'Đơn đã đóng, hoặc quyền của bạn vừa thay đổi. '
                        'Quay lại để xem đơn.'
                  : 'Lần gửi trước chưa rõ kết quả, thay đổi có thể đã được '
                        'lưu. Quay lại để xem đơn.',
            ),
          ),
        );

  List<Widget> _fields() => [
    ..._stayFields(),
    ..._priceFields(),
    _text(
      _guest,
      'Tên khách',
      error: _shown(_guestError),
      capitalization: TextCapitalization.words,
    ),
    if (_canContact)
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
      child: Text(_reviewing ? 'Đang kiểm lại đơn…' : 'Xem lại'),
    ),
  ];

  bool get _canReview {
    if (_reviewing || _reload.loading) return false;
    if (_stayChanged &&
        _hoursError == null &&
        (_newPrice == null ||
            _quote.loading ||
            !_canOverride && _defaultCharge == null)) {
      return false;
    }
    // Phòng đã chọn phải còn trong danh sách của giờ đang chọn
    return _room == null || _hoursError != null || _freeRooms != null;
  }

  List<Widget> _stayFields() {
    final order = _base.summary;
    final hours = _hours;
    final locked = _money == null || order.unassigned;
    final next = _base.nextOrder;
    return [
      Text(
        order.unassigned
            ? 'Chưa xếp phòng (trước ở ${order.roomCode})'
            : 'Phòng ${order.roomCode}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (_money != null) _roomField(),
      if (locked)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text('Giờ nhận ${formatVietnamDateTime(order.checkInAt)}'),
            Text('Giờ trả ${formatVietnamDateTime(order.checkOutAt)}'),
            Text('${_base.guestCount} khách'),
            MutedText(
              _money == null
                  ? 'Cần quyền xem tiền để đổi phòng, giờ, số khách.'
                  : 'Xếp phòng và lưu trước, rồi mới sửa giờ, số khách.',
            ),
          ],
        )
      else ...[
        _stamp(
          'Giờ nhận',
          hours.checkInAt,
          null,
          (at) => _checkIn = at == _base.summary.checkInAt ? null : at,
        ),
        _stamp(
          'Giờ trả',
          hours.checkOutAt,
          _hoursError,
          (at) => _checkOut = at == _base.summary.checkOutAt ? null : at,
        ),
        if (_hoursError == null)
          MutedText(
            'Thời lượng: '
            '${formatStayLength(hours.checkInAt, hours.checkOutAt)}',
          ),
        if (next != null &&
            _room == null &&
            hours.checkInAt.isBefore(next.checkInAt) &&
            hours.checkOutAt.isAfter(next.checkInAt))
          Text(
            'Giờ trả đè lên đơn ${next.code}, nhận lúc '
            '${formatVietnamDateTime(next.checkInAt)}. Đổi phòng hoặc giờ trả.',
            style: const TextStyle(color: AppColors.warningText),
          ),
        GuestCounter(
          guests: hours.guestCount,
          min: RoomSearchForm.minGuests,
          max: RoomSearchForm.maxGuests,
          enabled: !_reviewing,
          onChanged: (n) =>
              _pick(() => _guests = n == _base.guestCount ? null : n),
        ),
      ],
    ];
  }

  Widget _stamp(
    String label,
    DateTime value,
    String? error,
    ValueChanged<DateTime> set,
  ) => StampField(
    label: label,
    value: value,
    suggested: value,
    today: vietnamDateOf(widget.page.now()),
    error: error,
    enabled: !_reviewing,
    onPicked: (at) => _pick(() => set(at)),
  );

  Widget _roomField() {
    final order = _base.summary;
    if (!_wantsRooms) {
      return OutlinedButton.icon(
        onPressed: _reviewing
            ? null
            : () {
                setState(() => _wantsRooms = true);
                unawaited(_loadRooms());
              },
        icon: const Icon(Icons.swap_horiz),
        label: const Text('Đổi phòng'),
      );
    }
    if (_hoursError != null) {
      return const MutedText('Chọn lại giờ để tìm phòng trống.');
    }
    final rooms = _freeRooms;
    if (rooms == null) {
      return FieldLoad(
        _rooms,
        loadingText: 'Đang tìm phòng trống…',
        onRetry: _loadRooms,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        ChoiceField(
          label: order.unassigned ? 'Xếp vào phòng' : 'Phòng mới',
          options: [
            (
              id: _keepRoom,
              name: order.unassigned
                  ? 'Để chưa xếp'
                  : 'Giữ phòng ${order.roomCode}',
            ),
            for (final r in rooms) (id: r.roomId, name: _roomName(r)),
          ],
          selected: _room?.roomId ?? _keepRoom,
          enabled: !_reviewing,
          onChanged: (id) => _pick(
            () => _room = _freeRooms?.where((r) => r.roomId == id).firstOrNull,
          ),
        ),
        if (rooms.isEmpty)
          const MutedText('Không có phòng nào khác trống ở giờ này.'),
      ],
    );
  }

  static String _roomName(AvailableRoom r) => [
    r.roomCode,
    r.facilityName,
    r.roomTypeName,
    '${r.standardCapacity} người chuẩn',
    if (r.status == HousekeepingStatus.dirty) 'chưa dọn',
  ].join(' · ');

  List<Widget> _priceFields() {
    final money = _money;
    if (money == null) return const [];
    final old = formatDong(money.roomCharge);
    final oldReason = _base.priceOverrideReason;
    final handPrice = _base.priceOverridden;
    final amount = _amount;
    final price = _newPrice;
    final waiting = _stayChanged && price == null;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            _stayChanged ? 'Giá cũ của đơn $old' : 'Tiền phòng của đơn $old',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (handPrice)
            Text(
              oldReason == null
                  ? 'Giá chốt tay'
                  : 'Giá chốt tay, lý do: $oldReason',
            ),
          if (price != null) ...[
            Text(
              price.amount == null
                  ? 'Chỗ ở mới chưa có giá hệ thống'
                  : 'Giá mới của hệ thống ${formatDong(price.amount!)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final note in price.notes) MutedText(note),
            if (handPrice && _defaultCharge != money.roomCharge)
              Text(
                _canOverride
                    ? 'Giá đã chốt tay không tự mang sang. Muốn giữ thì nhập '
                          'lại giá cũ kèm lý do.'
                    : 'Lưu là mất giá đã chốt tay. Muốn giữ thì nhờ người '
                          'được chốt giá sửa đơn này.',
                style: const TextStyle(color: AppColors.warningText),
              ),
            if (_defaultCharge == null && !_canOverride)
              const Text(
                'Nhờ người được chốt giá sửa đơn này.',
                style: TextStyle(color: AppColors.warningText),
              ),
          ],
        ],
      ),
      if (waiting && _hoursError == null)
        FieldLoad(
          _quote,
          loadingText: 'Đang tính giá mới…',
          onRetry: _loadQuote,
        ),
      if (!waiting) ...[
        if (_canOverride)
          MoneyField(
            controller: _charge,
            label: 'Tiền phòng',
            enabled: !_reviewing,
            error: _shown(_chargeError),
          ),
        if (_canOverride && _handPriced)
          _text(
            _reason,
            'Lý do chốt giá',
            error: _shown(_reasonError),
            maxLines: 4,
          ),
        if (_sendsCharge && amount != null)
          BalanceAfter(money.balance + amount - money.roomCharge),
      ],
    ];
  }

  Widget _sourceField() {
    final sources = _sources.value;
    if (sources == null) {
      return FieldLoad(
        _sources,
        loadingText: 'Đang tải nguồn khách…',
        onRetry: _loadSources,
      );
    }
    final current = _base.sourceId;
    final options = [
      // Nguồn của đơn có thể đã ngừng dùng
      if (!sources.any((s) => s.id == current))
        (id: current, name: _base.summary.sourceName),
      ...sources,
    ];
    return ChoiceField(
      label: 'Nguồn khách',
      options: options,
      selected: _source?.id ?? current,
      enabled: !_reviewing,
      onChanged: (id) => setState(
        () => _source = id == current
            ? null
            : sources.where((s) => s.id == id).firstOrNull,
      ),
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
