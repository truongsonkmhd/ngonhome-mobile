import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../../core/latest_load.dart';
import '../../../core/ui/state_widgets.dart';
import '../data/quote.dart';
import '../data/room_search.dart';
import '../data/room_search_repository.dart';
import 'room_widgets.dart';

/// Mở bảng báo giá của một phòng. Chỉ gọi khi người xem có `money.view`.
Future<void> showQuoteSheet(
  BuildContext context, {
  required RoomSearchRepository repository,
  required RoomSearchQuery query,
  required int roomId,
  required String roomCode,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => QuoteSheet(
    repository: repository,
    query: query,
    roomId: roomId,
    roomCode: roomCode,
  ),
);

enum _Copied { message, qr }

/// Tin báo giá để sao chép. Số tiền và tài khoản đều là của máy chủ; app không
/// ghép, không tự gửi, không lưu. Đang tải lại thì khoá nút sao chép, để không
/// ai chép nhầm tin với số tiền hay tài khoản cũ.
class QuoteSheet extends StatefulWidget {
  const QuoteSheet({
    super.key,
    required this.repository,
    required this.query,
    required this.roomId,
    required this.roomCode,
  });

  final RoomSearchRepository repository;
  final RoomSearchQuery query;
  final int roomId;
  final String roomCode;

  @override
  State<QuoteSheet> createState() => _QuoteSheetState();
}

class _QuoteSheetState extends State<QuoteSheet> with WidgetsBindingObserver {
  final _load = LatestLoad<QuoteMessage>();
  bool _payFull = false;
  bool _wasHidden = false;
  _Copied? _copied;

  /// Câu nhắc về lần sao chép vừa rồi.
  String? _notice;

  /// Bật khi tin đã hiện quá [_freshFor].
  bool _stale = false;
  Timer? _staleTimer;

  static const _freshFor = Duration(minutes: 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetch();
  }

  /// Tài khoản nhận đổi theo ca, nên trở lại app là lấy tin mới.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      _fetch();
    }
  }

  Future<void> _fetch() async {
    _copied = null;
    _notice = null;
    _staleTimer?.cancel();
    final payFull = _payFull;
    await _load.run(
      () => widget.repository.quote(
        widget.query,
        roomId: widget.roomId,
        payFull: payFull,
      ),
    );
    if (!mounted || _load.loading) return;
    _stale = false;
    _staleTimer?.cancel();
    _staleTimer = Timer(_freshFor, () => _stale = true);
  }

  /// Bảng để mở lâu có thể đã qua ca, nên tin cũ thì hỏi lại máy chủ trước;
  /// tin đổi thì để người dùng xem lại, không chép ngay.
  Future<void> _copy(
    _Copied what,
    String Function(QuoteMessage quote) read,
  ) async {
    var quote = _load.value;
    if (quote == null || _load.loading) return;
    if (_stale) {
      final before = quote;
      await _fetch();
      quote = _load.value;
      if (!mounted || quote == null || _load.loading) return;
      if (quote.text != before.text ||
          quote.transfer?.qrPayload != before.transfer?.qrPayload) {
        setState(() => _notice = 'Báo giá vừa đổi, hãy xem lại rồi sao chép.');
        return;
      }
    }
    var ok = true;
    try {
      await Clipboard.setData(ClipboardData(text: read(quote)));
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _copied = null;
      if (!ok) {
        _notice = 'Không sao chép được. Vui lòng thử lại.';
      } else if (_load.loading || !identical(_load.value, quote)) {
        // Tin đổi đúng lúc máy đang chép
        _notice = 'Bản vừa chép là tin cũ, hãy sao chép lại.';
      } else {
        _notice = null;
        _copied = what;
      }
    });
  }

  @override
  void dispose() {
    _staleTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _load.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: ListenableBuilder(
      listenable: _load,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Báo giá phòng ${widget.roomCode}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const MutedText(
            'Giá và tài khoản nhận do máy chủ tính theo giờ hiện tại. '
            'Phòng chưa được giữ.',
          ),
          ..._content(context),
        ],
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    final error = _load.error;
    if (error != null) {
      return [
        StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: _fetch,
            child: const Text('Thử lại'),
          ),
        ),
      ];
    }
    final quote = _load.value;
    if (quote == null) {
      return const [ListSkeleton(label: 'Đang lấy báo giá', count: 2)];
    }
    final loading = _load.loading;
    final notice = _notice;
    final QuoteMessage(:methodName, :transfer) = quote;
    return [
      _Amount(label: 'Giá', value: quote.price),
      _Amount(label: 'Cọc', value: quote.deposit),
      for (final warning in quote.warnings) _Warning(warning),
      if (transfer != null)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Thu cả tiền phòng'),
          subtitle: const Text('Tắt là thu cọc'),
          value: _payFull,
          onChanged: loading
              ? null
              : (value) {
                  _payFull = value;
                  _fetch();
                },
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          // Không cho bôi đen: menu của máy chép được cả khi đang tải lại
          child: Text(quote.text),
        ),
      ),
      if (methodName != null)
        MutedText(
          'Tài khoản nhận: $methodName (đang là ${_shiftLabel(quote.shift)})',
        ),
      FilledButton.icon(
        onPressed: loading ? null : () => _copy(_Copied.message, (q) => q.text),
        icon: Icon(_copied == _Copied.message ? Icons.check : Icons.copy),
        label: Semantics(
          liveRegion: _copied == _Copied.message,
          child: Text(
            loading
                ? 'Đang cập nhật'
                : _copied == _Copied.message
                ? 'Đã sao chép tin'
                : 'Sao chép tin',
          ),
        ),
      ),
      if (transfer != null) ...[
        MutedText(
          'Số tiền trong QR: ${formatDong(transfer.amount)}, '
          'nội dung ${transfer.note}',
        ),
        OutlinedButton.icon(
          onPressed: loading
              ? null
              : () => _copy(_Copied.qr, (q) => q.transfer?.qrPayload ?? ''),
          icon: Icon(_copied == _Copied.qr ? Icons.check : Icons.qr_code),
          label: Semantics(
            liveRegion: _copied == _Copied.qr,
            child: Text(
              _copied == _Copied.qr
                  ? 'Đã sao chép chuỗi VietQR'
                  : 'Sao chép chuỗi VietQR',
            ),
          ),
        ),
      ],
      if (notice != null)
        Semantics(
          liveRegion: true,
          child: Text(notice, style: const TextStyle(color: AppColors.error)),
        ),
    ];
  }

  static String _shiftLabel(String shift) => switch (shift) {
    'MORNING_AFTERNOON' => 'ca sáng chiều',
    'EVENING' => 'ca tối',
    'NIGHT' => 'ca đêm',
    _ => shift,
  };
}

class _Amount extends StatelessWidget {
  const _Amount({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      children: [
        Text(label),
        Text(
          formatDong(value),
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.warningBackground,
      border: Border.all(color: AppColors.warningBorder),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(text, style: const TextStyle(color: AppColors.warningText)),
    ),
  );
}
