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
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog_host.dart';
import '../../auth/data/auth_repository.dart';
import '../../orders/data/order.dart';
import '../../orders/data/order_repository.dart';
import '../../orders/ui/order_form_fields.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/service_repository.dart';
import 'add_services_dialogs.dart';

/// Thêm, xoá dịch vụ. Thiếu quyền xem tiền thì không biết đang ghi bao nhiêu, và
/// máy chủ cũng không trả lại dòng đã ghi để kiểm.
bool canManageServices(OrderSummary order, Set<String> permissions) =>
    permissions.containsAll(const {
      'booking.view',
      'booking_service.manage',
      'money.view',
    }) &&
    (order.status == OrderStatus.isNew || order.status == OrderStatus.inStay);

/// Chọn dịch vụ khách dùng rồi ghi vào đơn bằng một lệnh. Trả true khi máy chủ
/// đã nhận.
class AddServicesPage extends StatelessWidget {
  const AddServicesPage({
    super.key,
    required this.session,
    required this.orders,
    required this.services,
    required this.detail,
    required this.permissions,
    required this.facilityName,
    required this.now,
    required this.onLateWrite,
  });

  final SessionController session;
  final OrderRepository orders;
  final ServiceRepository services;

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
    title: 'Dịch vụ đơn ${detail.summary.code}',
    body: (_, user) => _AddServicesPanel(
      // Người khác thì không còn gì của người trước
      key: ValueKey((user.id, session.epoch)),
      page: this,
      user: user,
    ),
  );
}

class _AddServicesPanel extends StatefulWidget {
  const _AddServicesPanel({super.key, required this.page, required this.user});

  final AddServicesPage page;
  final CurrentUser user;

  @override
  State<_AddServicesPanel> createState() => _AddServicesPanelState();
}

class _AddServicesPanelState extends State<_AddServicesPanel>
    with WidgetsBindingObserver, WriteDialogHost {
  /// Máy chủ nhận tối đa ngần này dòng một lệnh.
  static const _maxLines = 50;

  late OrderDetail _order = widget.page.detail;
  late Set<String> _orderPermissions = widget.page.permissions;

  final _reload = LatestLoad<OrderDetail>();
  final _catalog = LatestLoad<List<ServiceItem>>();
  final _search = TextEditingController();

  /// Danh mục đang hiện, null khi chưa tải được lần nào.
  List<ServiceItem>? _items;

  /// Số lượng đang chọn theo mã dịch vụ, chỉ có số dương.
  final Map<int, int> _quantities = {};

  /// Lần gửi chưa rõ kết quả. Chỉ gửi lại đúng nó, cùng khoá, tới khi máy chủ
  /// trả lời rõ: gửi nội dung khác lúc này thì có thể thành ghi hai lần.
  ({String key, List<ServiceDraft> drafts})? _unclear;

  /// Dòng máy chủ báo trùng, có thể khác ngày theo đồng hồ máy này.
  final Set<int> _reported = {};

  /// Đang chuẩn bị hoặc đang mở bước xem lại.
  bool _reviewing = false;
  String? _notice;

  /// Lần gửi có hộp đã bị gỡ vừa được máy chủ ghi.
  bool _recordedLate = false;

  /// Máy chủ vừa không cho đọc đơn này nữa.
  bool _denied = false;
  bool _wasHidden = false;

  SessionController get _session => widget.page.session;

  bool get _allowed =>
      !_denied &&
      canManageServices(_order.summary, widget.user.permissions) &&
      canManageServices(_order.summary, _orderPermissions);

  /// Các dòng đang chọn, theo thứ tự danh mục.
  List<ServiceDraft> get _picked => [
    for (final item in _items ?? const <ServiceItem>[])
      if (_quantities[item.id] case final quantity?)
        (
          name: item.name,
          line: (
            itemId: item.id,
            quantity: quantity,
            unitPrice: item.unitPrice,
            note: null,
            onExisting: null,
          ),
          existingQuantity: null,
        ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadItems());
  }

  @override
  void didUpdateWidget(_AddServicesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (setEquals(oldWidget.user.permissions, widget.user.permissions)) return;
    closeWriteDialogAfterFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadOrder());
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
      unawaited(_loadItems());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reload.dispose();
    _catalog.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void onLateWrite() => unawaited(_loadOrder());

  void _say(String text) => setState(() => _notice = text);

  // ---------------------------------------------------------------- tải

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
      closeWriteDialog();
      return null;
    }
    final fresh = _reload.value;
    // Quyền vừa đổi thì didUpdateWidget tải lại lần nữa
    if (fresh == null || !setEquals(permissions, widget.user.permissions)) {
      return null;
    }
    final changed = _differs(_order, fresh);
    setState(() {
      _denied = false;
      _order = fresh;
      _orderPermissions = permissions;
      if (changed && _dialogWaiting) _notice = _orderText;
    });
    if (changed && _dialogWaiting || !_allowed) closeWriteDialog();
    return fresh;
  }

  /// Hộp đang mở mà chưa gửi: nội dung của nó còn phải đúng với đơn và danh mục.
  /// Đã gửi thì giữ hộp để gửi lại cùng khoá.
  bool get _dialogWaiting => writeDialogOpen && !writeSent;

  static bool _differs(OrderDetail a, OrderDetail b) {
    List<int> live(OrderDetail d) => [
      for (final line in d.serviceLines ?? const <OrderServiceLine>[])
        if (!line.deleted) line.id,
    ];
    return a.version != b.version ||
        a.summary.money?.balance != b.summary.money?.balance ||
        !listEquals(live(a), live(b));
  }

  /// Trả false khi không có bản mới.
  Future<bool> _loadItems() async {
    // Nội dung đang khoá theo lần gửi cũ, có câu trả lời rồi mới tải
    if (_unclear != null) return true;
    final run = _catalog.run(widget.page.services.items);
    final attempt = _catalog.attempts;
    await run;
    if (!mounted || attempt != _catalog.attempts) return false;
    if (_unclear != null) return true;
    final fresh = _catalog.value;
    if (fresh == null) return false;
    final before = _picked;
    final now = {for (final item in fresh) item.id: item};
    final news = [
      for (final d in before)
        if (now[d.line.itemId]?.unitPrice case final price?) ...[
          if (price != d.line.unitPrice)
            'Giá ${d.name} vừa đổi từ ${formatDong(d.line.unitPrice)} thành '
                '${formatDong(price)}.',
        ] else
          '${d.name} đã ngừng bán nên đã bỏ chọn.',
    ];
    setState(() {
      _items = fresh;
      _quantities.removeWhere((id, _) => !now.containsKey(id));
      if (news.isNotEmpty) {
        _notice = '${news.join(' ')} Xem lại rồi bấm lại.';
      }
    });
    if (news.isNotEmpty && _dialogWaiting) closeWriteDialog();
    return true;
  }

  // ---------------------------------------------------------------- ghi

  Future<void> _review() async {
    if (_reviewing || ModalRoute.of(context)?.isCurrent == false) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _reviewing = true;
      _notice = null;
      _recordedLate = false;
    });
    try {
      await _reviewAndSend();
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _reviewAndSend() async {
    final unclear = _unclear;
    final seen = _picked;
    final permissions = widget.user.permissions;
    bool samePermissions() =>
        setEquals(_session.user?.permissions, permissions);

    final order = await _loadOrder();
    if (!mounted) return;
    // Lần gửi cũ vừa có kết quả, [_onLateSuccess] đã nói
    if (unclear != null && _unclear == null) return;
    if (!samePermissions()) return _say(_permissionsText);
    if (order == null) {
      return _say('Chưa tải lại được đơn. ${_reload.error ?? ''}'.trimRight());
    }
    if (!_allowed) return;
    if (unclear == null) {
      final loaded = await _loadItems();
      if (!mounted) return;
      if (!samePermissions()) return _say(_permissionsText);
      if (!loaded) {
        return _say(
          'Chưa tải lại được danh mục. ${_catalog.error ?? ''}'.trimRight(),
        );
      }
      // [_loadItems] đã nói cái gì đổi. Đổi tên, thứ tự thì cứ đi tiếp
      if (!setEquals(_lineSet(_picked), _lineSet(seen))) return;
    }
    if (!_canOpenDialog) return;

    final List<ServiceDraft> drafts;
    if (unclear != null) {
      drafts = unclear.drafts;
    } else {
      final asked = await _askExisting(order, _picked);
      if (!mounted || asked == null) return;
      drafts = asked;
      if (!samePermissions()) return _say(_permissionsText);
      if (!_canOpenDialog) return;
    }

    final key = unclear?.key ?? newIdempotencyKey();
    final page = widget.page;
    final code = order.summary.code;
    final (:reply, :sent, :uncertain) = await openWriteDialog<AddServicesReply>(
      uncertain: unclear != null,
      (write) => AddServicesDialog(
        order: order,
        drafts: drafts,
        resend: unclear != null,
        facilityName: page.facilityName(order.summary.facilityId),
        idempotencyKey: key,
        send: (key) async {
          if (unclear == null && !writeSent) await _checkExisting(drafts);
          return write(() async {
            try {
              await page.services.add(code, [
                for (final d in drafts) d.line,
              ], idempotencyKey: key);
            } on ApiException catch (e) {
              final id = _existingLineId(e);
              if (id == null) rethrow;
              return (existingLineId: id);
            } finally {
              if (!mounted) page.onLateWrite();
            }
            _onLateSuccess(key);
            return (existingLineId: null);
          });
        },
      ),
    );
    if (reply != null && reply.existingLineId == null) {
      orderWrites.changed();
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _unclear = uncertain ? (key: key, drafts: drafts) : null;
    });
    if (sent) orderWrites.changed();
    if (reply?.existingLineId case final id?) {
      // Cả lệnh đã bị huỷ, chưa dòng nào được ghi. Hỏi lại trên bản đơn mới
      _reported.add(id);
      return _reviewAndSend();
    }
    if (!samePermissions()) {
      return _say(
        uncertain ? '$_permissionsText $_unclearText' : _permissionsText,
      );
    }
    if (uncertain) _say(_unclearText);
    if (!sent) return;
    // Bị từ chối hoặc chưa rõ: đơn, giá, danh mục có thể đã khác
    await _loadOrder();
    if (mounted) await _loadItems();
  }

  static Set<NewServiceLine> _lineSet(List<ServiceDraft> drafts) => {
    for (final d in drafts) d.line,
  };

  /// Đã chọn cộng hay thêm dòng mới thì máy chủ không báo trùng nữa: dòng cũ phải
  /// còn đúng như lúc hỏi. Đơn đổi thì [_loadOrder] gỡ hộp.
  Future<void> _checkExisting(List<ServiceDraft> drafts) async {
    final asked = drafts.where((d) => d.line.onExisting != null);
    if (asked.isEmpty) return;
    final shown = _order;
    final fresh = await _loadOrder();
    var text = 'Chưa tải lại được đơn nên chưa gửi. Đóng rồi thử lại.';
    if (fresh != null &&
        mounted &&
        _allowed &&
        // Giá đổi trong lúc đọc đơn cũng gỡ hộp
        writeDialogOpen &&
        !_differs(fresh, shown)) {
      if (asked.every((d) => _existingLine(fresh, d.line.itemId) != null)) {
        return;
      }
      text = 'Vừa sang ngày mới nên chưa gửi. Đóng rồi bấm Xem lại.';
    }
    throw ApiException(status: 409, code: 'NOT_SENT', message: text);
  }

  bool get _canOpenDialog =>
      ModalRoute.of(context)?.isCurrent != false &&
      !AccountScaffold.isLoggingOut(context);

  /// Lệnh của hộp đã bị gỡ vừa thành công.
  void _onLateSuccess(String key) {
    if (!mounted || writeDialogOpen || _unclear?.key != key) return;
    setState(() {
      _unclear = null;
      _recordedLate = true;
      _quantities.clear();
      _notice =
          'Lần gửi trước đã được ghi vào đơn. Chỉ chọn tiếp phần còn thiếu.';
    });
  }

  static int? _existingLineId(ApiException error) =>
      error.code != 'SERVICE_LINE_EXISTS'
      ? null
      : switch (error.details) {
          {'lineId': final int id} => id,
          _ => null,
        };

  /// Hỏi từng dịch vụ đơn đã có cùng ngày. Trả null khi người bấm thôi.
  Future<List<ServiceDraft>?> _askExisting(
    OrderDetail order,
    List<ServiceDraft> drafts,
  ) async {
    final result = <ServiceDraft>[];
    for (final draft in drafts) {
      final line = draft.line;
      final existing = _existingLine(order, line.itemId);
      if (existing == null) {
        result.add(draft);
        continue;
      }
      final (
        reply: choice,
        sent: _,
        uncertain: _,
      ) = await openWriteDialog<OnExisting>(
        (_) => ExistingLineDialog(
          name: draft.name,
          adding: line.quantity,
          unitPrice: line.unitPrice,
          existing: existing,
          username: widget.user.username,
        ),
      );
      if (choice == null || !mounted) return null;
      result.add((
        name: draft.name,
        line: (
          itemId: line.itemId,
          quantity: line.quantity,
          unitPrice: line.unitPrice,
          // Máy chủ thay dòng cũ bằng dòng mới, không gửi thì mất ghi chú cũ
          note: choice == OnExisting.merge ? existing.note : null,
          onExisting: choice,
        ),
        existingQuantity: existing.quantity,
      ));
    }
    return result;
  }

  /// Dòng máy chủ sẽ coi là trùng.
  OrderServiceLine? _existingLine(OrderDetail order, int itemId) {
    final today = vietnamToday(widget.page.now());
    OrderServiceLine? found;
    for (final line in order.serviceLines ?? const <OrderServiceLine>[]) {
      if (line.itemId == itemId &&
          !line.deleted &&
          !line.isExtraHour &&
          (line.serviceDate == today || _reported.contains(line.id)) &&
          (found == null || line.id > found.id)) {
        found = line;
      }
    }
    return found;
  }

  static const _permissionsText =
      'Quyền của bạn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _orderText = 'Đơn vừa thay đổi. Xem lại rồi bấm lại.';
  static const _unclearText =
      'Lần gửi vừa rồi chưa rõ kết quả, dịch vụ có thể đã được ghi. Bấm Gửi '
      'lại, máy chủ không ghi hai lần.';

  Future<void> _confirmLeave() async {
    if (AccountScaffold.isLoggingOut(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final leave = await confirmDiscard(
      context,
      title: _unclear == null
          ? 'Bỏ các dịch vụ đang chọn?'
          : 'Rời màn khi chưa rõ kết quả?',
      text: _unclear == null
          ? 'Chưa ghi gì vào đơn.'
          : 'Lần gửi trước có thể đã được ghi. Xem mục Dịch vụ của đơn trước '
                'khi thêm lại.',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------- màn

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return Center(
        child: SingleChildScrollView(
          child: StateMessage(
            icon: Icons.lock_outline,
            title: 'Không thêm dịch vụ vào đơn này được nữa',
            detail: _recordedLate
                ? 'Lần gửi trước đã được ghi vào đơn. Quay lại để xem đơn.'
                : _unclear == null
                ? 'Đơn đã đóng, hoặc quyền của bạn vừa thay đổi. '
                      'Quay lại để xem đơn.'
                : 'Lần gửi trước chưa rõ kết quả, dịch vụ có thể đã được ghi. '
                      'Quay lại để xem đơn.',
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([_reload, _catalog, _search]),
      builder: (context, _) => PopScope(
        canPop: _quantities.isEmpty && _unclear == null && !_reviewing,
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
                    children: _unclear == null ? _list() : _frozen(),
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

  /// Nội dung lần gửi chưa rõ kết quả, không đổi được.
  List<Widget> _frozen() => [
    Text('Đang chờ rõ kết quả', style: Theme.of(context).textTheme.titleMedium),
    for (final draft in _unclear!.drafts)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ServiceDraftText(draft),
      ),
  ];

  List<Widget> _list() {
    final items = _items;
    if (items == null) {
      return [
        FieldLoad(
          _catalog,
          loadingText: 'Đang tải danh mục dịch vụ…',
          onRetry: _loadItems,
        ),
      ];
    }
    final query = _plain(_search.text.trim());
    final shown = [
      for (final item in items)
        if (_plain(item.name).contains(query)) item,
    ];
    return [
      Text(
        orderRoomText(_order.summary),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _search,
        enabled: !_reviewing,
        decoration: InputDecoration(
          labelText: 'Tìm dịch vụ',
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Xoá ô tìm',
                  onPressed: _search.clear,
                  icon: const Icon(Icons.close),
                ),
        ),
      ),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: MutedText(
            items.isEmpty
                ? 'Danh mục chưa có dịch vụ nào đang bán'
                : 'Không có dịch vụ nào khớp',
          ),
        ),
      for (final group in ServiceGroup.values)
        if (shown.any((item) => item.group == group)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
              header: true,
              child: Text(
                group.label,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          for (final item in shown)
            if (item.group == group) _itemRow(item),
        ],
    ];
  }

  Widget _itemRow(ServiceItem item) {
    final quantity = _quantities[item.id] ?? 0;
    final full = quantity == 0
        ? _quantities.length >= _maxLines
        : quantity >= maxServiceQuantity;
    void set(int next) => setState(() {
      _notice = null;
      if (next == 0) {
        _quantities.remove(item.id);
      } else {
        _quantities[item.id] = next;
      }
    });
    return Row(
      key: ValueKey(item.id),
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(item.name), MutedText(formatDong(item.unitPrice))],
          ),
        ),
        IconButton(
          tooltip: 'Bớt ${item.name}',
          onPressed: _reviewing || quantity == 0
              ? null
              : () => set(quantity - 1),
          icon: const Icon(Icons.remove),
        ),
        Semantics(
          liveRegion: quantity > 0,
          child: Text(
            '$quantity',
            semanticsLabel: '${item.name}: $quantity',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          tooltip: 'Thêm ${item.name}',
          onPressed: _reviewing || full ? null : () => set(quantity + 1),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }

  Widget _bottom() {
    final unclear = _unclear;
    final drafts = unclear?.drafts ?? _picked;
    final notice = _notice;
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
            Text(
              drafts.isEmpty
                  ? 'Chưa chọn dịch vụ nào'
                  : '${drafts.length} dịch vụ, tổng '
                        '${formatDong(draftsTotal(drafts))}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            FilledButton(
              onPressed: _reviewing || drafts.isEmpty ? null : _review,
              child: Text(
                _reviewing
                    ? 'Đang kiểm lại đơn…'
                    : unclear != null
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

const _accents = {
  'a': 'àáảãạăằắẳẵặâầấẩẫậ',
  'd': 'đ',
  'e': 'èéẻẽẹêềếểễệ',
  'i': 'ìíỉĩị',
  'o': 'òóỏõọôồốổỗộơờớởỡợ',
  'u': 'ùúủũụưừứửữự',
  'y': 'ỳýỷỹỵ',
};

final _plainLetters = {
  for (final MapEntry(:key, :value) in _accents.entries)
    for (final letter in value.split('')) letter: key,
};

/// Bỏ dấu và chữ hoa, để gõ `nuoc` cũng ra Nước suối.
String _plain(String text) => [
  for (final letter in text.toLowerCase().split(''))
    _plainLetters[letter] ?? letter,
].join();
