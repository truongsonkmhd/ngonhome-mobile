import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/ui/state_widgets.dart';
import '../data/bill_repository.dart';
import 'bill_tray.dart';

/// Ảnh bill đang chọn. [onCamera] và [onGallery] null là nội dung đã khoá: không
/// thêm, không bỏ, chỉ tải lại được.
class BillStrip extends StatelessWidget {
  const BillStrip({
    super.key,
    required this.tray,
    required this.orderCode,
    required this.username,
    required this.enabled,
    this.onCamera,
    this.onGallery,
  });

  final BillTray tray;
  final int orderCode;

  /// Người đang đăng nhập.
  final String username;
  final bool enabled;
  final VoidCallback? onCamera;
  final VoidCallback? onGallery;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tray,
    builder: (context, _) {
      final photos = tray.photos;
      final canAdd = enabled && tray.room > 0;
      final editable = onCamera != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (editable) ...[
            Text('Ảnh bill', style: Theme.of(context).textTheme.titleMedium),
            const MutedText(
              'Chọn ảnh trước khi ghi: ghi rồi thì app không gắn thêm ảnh được.',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: canAdd ? onCamera : null,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Chụp ảnh'),
                ),
                OutlinedButton.icon(
                  onPressed: canAdd ? onGallery : null,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Chọn ảnh'),
                ),
              ],
            ),
            if (tray.room == 0) const MutedText('Đã đủ $maxBills ảnh.'),
          ],
          for (final (i, photo) in photos.indexed)
            _PhotoRow(
              key: ObjectKey(photo),
              number: i + 1,
              photo: photo,
              usedText: _usedText(photo.usedBy),
              onRetry: enabled && photo.canRetry
                  ? () => tray.retry(photo)
                  : null,
              onRemove: enabled && editable ? () => tray.remove(photo) : null,
            ),
        ],
      );
    },
  );

  String? _usedText(BillUse? use) {
    if (use == null) return null;
    if (use.orderCode != orderCode) {
      return 'Ảnh này đã dùng cho đơn ${use.orderCode}. Khoản khác phải có ảnh '
          'khác.';
    }
    final mine = use.recordedBy == 'user:$username';
    return 'Ảnh này đã gắn vào một khoản của chính đơn này'
        '${mine ? ', có thể chính là lần bạn vừa gửi' : ''}. Xem mục Thanh toán '
        'trước khi thu lại.';
  }
}

class _PhotoRow extends StatelessWidget {
  const _PhotoRow({
    super.key,
    required this.number,
    required this.photo,
    required this.usedText,
    required this.onRetry,
    required this.onRemove,
  });

  final int number;
  final BillPhoto photo;
  final String? usedText;
  final VoidCallback? onRetry;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final problem = usedText ?? photo.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        SizedBox.square(
          dimension: 96,
          child: Image(
            image: photo.thumbnail,
            fit: BoxFit.contain,
            semanticLabel: 'Ảnh bill $number',
            errorBuilder: (_, _, _) => const Icon(
              Icons.broken_image_outlined,
              semanticLabel: 'Không xem trước được ảnh này',
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ảnh $number: ${switch (photo.state) {
                  _ when usedText != null => 'đã dùng',
                  BillState.waiting => 'chờ tải',
                  BillState.uploading => 'đang tải…',
                  BillState.done => 'đã tải xong',
                  BillState.failed => 'chưa tải được',
                }}',
              ),
              if (problem != null)
                Text(
                  problem,
                  style: const TextStyle(color: AppColors.errorText),
                ),
              Wrap(
                spacing: 8,
                children: [
                  if (onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      child: Text(
                        'Thử lại',
                        semanticsLabel: 'Thử lại ảnh $number',
                      ),
                    ),
                  if (onRemove != null)
                    TextButton(
                      onPressed: onRemove,
                      child: Text('Bỏ', semanticsLabel: 'Bỏ ảnh $number'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
