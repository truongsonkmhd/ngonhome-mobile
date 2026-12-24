import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/latest_load.dart';
import '../../../core/ui/state_widgets.dart';
import '../data/quote.dart';
import '../data/room_search.dart';
import '../data/room_search_repository.dart';
import 'room_widgets.dart';

/// Gợi ý 2 căn: bấm mới tải. Đã mở thì tải lại mỗi khi danh sách phòng trống
/// bên dưới được tải lại ([results] đổi), để hai phần khớp nhau.
class RoomSuggestions extends StatefulWidget {
  const RoomSuggestions({
    super.key,
    required this.repository,
    required this.query,
    required this.results,
    required this.showPrice,
    required this.stayLength,
    required this.onQuote,
  });

  final RoomSearchRepository repository;
  final RoomSearchQuery query;

  /// Kết quả tìm phòng đang hiện, chỉ để biết khi nào có bản mới.
  final Object results;

  /// False thì không hiện giá, kể cả khi máy chủ lỡ trả.
  final bool showPrice;
  final String stayLength;

  /// Null khi người xem không được lấy báo giá.
  final void Function(int roomId, String roomCode)? onQuote;

  @override
  State<RoomSuggestions> createState() => _RoomSuggestionsState();
}

class _RoomSuggestionsState extends State<RoomSuggestions> {
  final _load = LatestLoad<List<RoomSuggestion>>();
  bool _open = false;

  @override
  void didUpdateWidget(RoomSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_open && !identical(widget.results, oldWidget.results)) {
      // Đang dựng khung hình nên chưa được báo đổi trạng thái
      scheduleMicrotask(_fetch);
    }
  }

  void _fetch() =>
      unawaited(_load.run(() => widget.repository.suggest(widget.query)));

  @override
  void dispose() {
    _load.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) {
      return OutlinedButton.icon(
        onPressed: () {
          setState(() => _open = true);
          _fetch();
        },
        icon: const Icon(Icons.auto_awesome_outlined),
        label: const Text('Gợi ý 2 căn để gửi khách'),
      );
    }
    return ListenableBuilder(
      listenable: _load,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Gợi ý 2 căn',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ..._content(),
        ],
      ),
    );
  }

  List<Widget> _content() {
    final error = _load.error;
    if (error != null) {
      return [
        StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: _fetch,
            child: const Text('Tải lại gợi ý'),
          ),
        ),
      ];
    }
    final items = _load.value;
    if (items == null) {
      return const [ListSkeleton(label: 'Đang tìm căn gợi ý', count: 2)];
    }
    if (items.isEmpty) {
      return const [MutedText('Không còn căn trống trong khung giờ này.')];
    }
    return [
      for (final item in items)
        _SuggestionCard(
          key: ValueKey(item.roomId),
          item: item,
          showPrice: widget.showPrice,
          stayLength: widget.stayLength,
          onQuote: widget.onQuote,
          loadPhoto: widget.repository.photo,
          attempt: _load.attempts,
        ),
    ];
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    super.key,
    required this.item,
    required this.showPrice,
    required this.stayLength,
    required this.onQuote,
    required this.loadPhoto,
    required this.attempt,
  });

  final RoomSuggestion item;
  final bool showPrice;
  final String stayLength;
  final void Function(int roomId, String roomCode)? onQuote;
  final Future<Uint8List> Function(String photoId) loadPhoto;
  final int attempt;

  @override
  Widget build(BuildContext context) {
    final onQuote = this.onQuote;
    final photoIds = item.photoIds.take(3).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  RoomHeading(code: item.roomCode, status: item.status),
                  // Lý do có nói về giá; người thiếu quyền tiền thì máy chủ
                  // cũng không so giá nên câu này sai với họ
                  if (showPrice) Text(item.reason),
                  MutedText(
                    '${item.facilityName} · ${item.roomTypeName} · '
                    '${item.standardCapacity} người chuẩn',
                  ),
                  if (showPrice)
                    StayPrice(price: item.price, length: stayLength),
                ],
              ),
            ),
            if (photoIds.isEmpty)
              const MutedText('Phòng chưa có ảnh chuẩn.')
            else
              Row(
                spacing: 6,
                children: [
                  for (final (i, id) in photoIds.indexed)
                    Expanded(
                      child: _RoomPhoto(
                        key: ValueKey(id),
                        id: id,
                        label: 'Ảnh ${i + 1} phòng ${item.roomCode}',
                        load: loadPhoto,
                        attempt: attempt,
                      ),
                    ),
                ],
              ),
            if (onQuote != null)
              QuoteButton(
                roomCode: item.roomCode,
                onPressed: () => onQuote(item.roomId, item.roomCode),
              ),
          ],
        ),
      ),
    );
  }
}

/// Ảnh phòng, tải kèm token, chỉ giữ trong bộ nhớ. Tải lỗi thì thử lại khi
/// phần gợi ý được tải lại ([attempt] đổi).
class _RoomPhoto extends StatefulWidget {
  const _RoomPhoto({
    super.key,
    required this.id,
    required this.label,
    required this.load,
    required this.attempt,
  });

  final String id;
  final String label;
  final Future<Uint8List> Function(String photoId) load;
  final int attempt;

  @override
  State<_RoomPhoto> createState() => _RoomPhotoState();
}

class _RoomPhotoState extends State<_RoomPhoto> {
  /// Đủ nét cho ô ảnh trên điện thoại. Ảnh gốc có thể tới 10 MB.
  static const _decodeWidth = 480;

  ImageProvider? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(_RoomPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_failed && widget.attempt != oldWidget.attempt) {
      _failed = false;
      _drop();
      _fetch();
    }
  }

  Future<void> _fetch() async {
    Uint8List? bytes;
    try {
      bytes = await widget.load(widget.id);
    } catch (_) {
      // Bên dưới hiện ô "không tải được ảnh"
    }
    if (!mounted) return;
    setState(() {
      _image = bytes == null
          ? null
          : ResizeImage(MemoryImage(bytes), width: _decodeWidth);
      _failed = bytes == null;
    });
  }

  /// Bộ nhớ đệm ảnh của Flutter giữ cả byte gốc, nên phải tự gỡ.
  void _drop() {
    unawaited(_image?.evict());
    _image = null;
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: AspectRatio(
      aspectRatio: 4 / 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(color: AppColors.kim100, child: _content()),
      ),
    ),
  );

  Widget _content() {
    final image = _image;
    if (_failed) return _broken();
    if (image == null) return Semantics(label: '${widget.label}: đang tải');
    return Image(
      image: image,
      fit: BoxFit.cover,
      semanticLabel: widget.label,
      errorBuilder: (_, _, _) {
        // Để lần tải lại gợi ý kế tiếp lấy ảnh mới
        _failed = true;
        return _broken();
      },
    );
  }

  Widget _broken() => Icon(
    Icons.broken_image_outlined,
    color: AppColors.textMuted,
    semanticLabel: '${widget.label}: không tải được ảnh',
  );
}
