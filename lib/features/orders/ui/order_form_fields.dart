import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/latest_load.dart';
import '../../../core/ui/state_widgets.dart';

/// Phần chung của màn tạo đơn và màn sửa đơn: luật kiểm ô như máy chủ, các ô
/// nhập, hộp hỏi trước khi bỏ nội dung.

final _phonePattern = RegExp(r'^[0-9+ .()-]*$');
const _maxCharge = 10000000000;

String? guestNameError(String text) => switch (text.trim().length) {
  0 => 'Hãy nhập tên khách',
  > 150 => 'Tên khách tối đa 150 ký tự',
  _ => null,
};

String? phoneError(String text) {
  final phone = text.trim();
  if (phone.length > 30) return 'Số điện thoại tối đa 30 ký tự';
  if (!_phonePattern.hasMatch(phone)) {
    return 'Số điện thoại chỉ gồm chữ số, dấu cách, dấu chấm, dấu +';
  }
  // Máy chủ không nhận số ngắn hay dài hơn và trả 500, nhìn như chưa rõ kết quả
  return phone.isEmpty || RegExp(r'^\d{8,15}$').hasMatch(phoneKey(phone))
      ? null
      : 'Số điện thoại phải có 8 đến 15 chữ số, dấu + chỉ dùng cho +84';
}

/// Như normalize_phone của máy chủ: viết khác mà cùng số thì là một hồ sơ.
String phoneKey(String text) => text
    .replaceAll(RegExp(r'[\s.()-]'), '')
    .replaceFirst(RegExp(r'^\+84'), '0')
    .replaceFirstMapped(RegExp(r'^84(\d{9})$'), (m) => '0${m[1]}');

String? noteError(String text) =>
    text.trim().length > 2000 ? 'Ghi chú tối đa 2000 ký tự' : null;

String? chargeError(int? amount) => switch (amount) {
  null => 'Hãy nhập tiền phòng',
  > _maxCharge => 'Tiền phòng quá lớn',
  _ => null,
};

/// [required]: giá khác giá hệ thống.
String? priceReasonError(String text, {required bool required}) {
  final reason = text.trim();
  if (reason.length > 500) return 'Lý do tối đa 500 ký tự';
  return required && reason.isEmpty
      ? 'Giá khác giá hệ thống: hãy ghi lý do'
      : null;
}

String? textOrNull(TextEditingController controller) {
  final text = controller.text.trim();
  return text.isEmpty ? null : text;
}

/// Hỏi trước khi rời màn đang nhập dở. Trả true khi người dùng bỏ.
Future<bool> confirmDiscard(
  BuildContext context, {
  required String title,
  required String text,
}) async =>
    await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Bỏ'),
          ),
        ],
      ),
    ) ??
    false;

/// Ô nhập thông tin khách: bàn phím không học, không gợi ý lại.
class OrderTextField extends StatelessWidget {
  const OrderTextField(
    this.controller,
    this.label, {
    super.key,
    required this.enabled,
    this.error,
    this.keyboard,
    this.capitalization = TextCapitalization.sentences,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final String? error;
  final TextInputType? keyboard;
  final TextCapitalization capitalization;
  final int maxLines;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    keyboardType: keyboard,
    textCapitalization: capitalization,
    minLines: 1,
    maxLines: maxLines,
    enableIMEPersonalizedLearning: false,
    decoration: InputDecoration(
      labelText: label,
      errorText: error,
      errorMaxLines: 3,
    ),
  );
}

/// Ô chọn một trong [options], theo mã.
class ChoiceField extends StatelessWidget {
  const ChoiceField({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.enabled,
    this.error,
    required this.onChanged,
  });

  final String label;
  final List<({int id, String name})> options;
  final int? selected;
  final bool enabled;
  final String? error;
  final ValueChanged<int> onChanged;

  // Gộp để nút chọn được đọc kèm nhãn và câu lỗi
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InputDecorator(
      isEmpty: selected == null,
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        errorText: error,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: selected,
          isExpanded: true,
          // Tên dài thì xuống dòng trong bảng chọn, cắt bớt ở ô
          itemHeight: null,
          selectedItemBuilder: (_) => [
            for (final o in options)
              Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  o.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          items: [
            for (final o in options)
              DropdownMenuItem(value: o.id, child: Text(o.name)),
          ],
          onChanged: enabled ? (id) => onChanged(id!) : null,
        ),
      ),
    ),
  );
}

/// Đang tải, hoặc câu lỗi kèm nút thử lại, của dữ liệu ô cần tới.
class FieldLoad extends StatelessWidget {
  const FieldLoad(
    this.load, {
    super.key,
    required this.loadingText,
    required this.onRetry,
  });

  final LatestLoad<Object> load;
  final String loadingText;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final error = load.error;
    if (error == null) return MutedText(loadingText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            error,
            style: const TextStyle(color: AppColors.errorText),
          ),
        ),
        OutlinedButton(
          onPressed: load.loading ? null : onRetry,
          child: const Text('Thử lại'),
        ),
      ],
    );
  }
}

/// Câu báo ngay trên nút Xem lại.
class FormNotice extends StatelessWidget {
  const FormNotice(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(text, style: const TextStyle(color: AppColors.warningText)),
  );
}
