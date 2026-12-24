import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/latest_load.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/state_widgets.dart';

/// Mở ảnh bill, bấm mới tải. Đóng là gỡ khỏi bộ nhớ.
void openBill(
  BuildContext context, {
  required String label,
  required Future<Uint8List> Function() load,
}) {
  if (ModalRoute.isCurrentOf(context) == false) return;
  unawaited(
    // Cùng Navigator với màn sau đăng nhập, để hết phiên là bị gỡ
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _BillViewer(label: label, load: load),
      ),
    ),
  );
}

class _BillViewer extends StatefulWidget {
  const _BillViewer({required this.label, required this.load});

  final String label;
  final Future<Uint8List> Function() load;

  @override
  State<_BillViewer> createState() => _BillViewerState();
}

class _BillViewerState extends State<_BillViewer> {
  /// Đủ đọc chữ khi phóng to mà không giải mã nguyên ảnh gốc.
  static const _decodeSize = 2048;

  final _load = LatestLoad<Uint8List>();
  ImageProvider? _image;

  @override
  void initState() {
    super.initState();
    _load.addListener(_onLoaded);
    unawaited(_load.run(widget.load));
  }

  void _onLoaded() {
    final bytes = _load.value;
    _drop();
    if (bytes != null) {
      _image = ResizeImage(
        MemoryImage(bytes),
        width: _decodeSize,
        height: _decodeSize,
        policy: ResizeImagePolicy.fit,
      );
    }
  }

  /// Bộ nhớ đệm ảnh của Flutter giữ cả byte gốc, nên phải tự gỡ.
  void _drop() {
    unawaited(_image?.evict());
    _image = null;
  }

  @override
  void dispose() {
    _load.dispose();
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: CloseButton(onPressed: () => leaveRoute(context)),
      title: Text(widget.label),
    ),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _load,
        builder: (context, _) => Center(child: _content()),
      ),
    ),
  );

  Widget _content() {
    final image = _image;
    final error = _load.error;
    if (error != null) return _failed(error);
    if (image == null) {
      return const CircularProgressIndicator(
        semanticsLabel: 'Đang tải ảnh bill',
      );
    }
    return InteractiveViewer(
      maxScale: 5,
      child: Image(
        image: image,
        semanticLabel: widget.label,
        errorBuilder: (_, _, _) => _failed('Không mở được ảnh này'),
      ),
    );
  }

  Widget _failed(String message) => SingleChildScrollView(
    child: StateMessage(
      icon: Icons.broken_image_outlined,
      title: message,
      action: OutlinedButton(
        onPressed: () => unawaited(_load.run(widget.load)),
        child: const Text('Thử lại'),
      ),
    ),
  );
}
