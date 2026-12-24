import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../format/money.dart';

/// Ô nhập số tiền đồng, tự chấm ngăn nghìn. Đọc bằng [moneyOf].
class MoneyField extends StatelessWidget {
  const MoneyField({
    super.key,
    required this.controller,
    required this.label,
    this.focusNode,
    this.error,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final FocusNode? focusNode;
  final String? error;
  final bool enabled;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    enabled: enabled,
    keyboardType: TextInputType.number,
    inputFormatters: const [_GroupedDigits()],
    decoration: InputDecoration(
      labelText: label,
      suffixText: 'đ',
      errorText: error,
      errorMaxLines: 3,
    ),
    onChanged: (_) => onChanged?.call(),
  );
}

/// Null khi trống.
int? moneyOf(TextEditingController controller) =>
    int.tryParse(controller.text.replaceAll('.', ''));

class _GroupedDigits extends TextInputFormatter {
  const _GroupedDigits();

  static final _notDigit = RegExp(r'\D');

  /// Đủ cho 10 tỉ, giới hạn của máy chủ.
  static const _maxDigits = 11;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldText = oldValue.text;
    final cursor = newValue.selection.end;
    // Xoá lùi trúng dấu chấm thì xoá chữ số đứng trước nó
    if (cursor > 0 &&
        cursor == oldValue.selection.start - 1 &&
        oldValue.selection.isCollapsed &&
        oldText[cursor] == '.' &&
        newValue.text == oldText.replaceRange(cursor, cursor + 1, '')) {
      return formatEditUpdate(
        oldValue,
        TextEditingValue(
          text: newValue.text.replaceRange(cursor - 1, cursor, ''),
          selection: TextSelection.collapsed(offset: cursor - 1),
        ),
      );
    }
    final digits = newValue.text.replaceAll(_notDigit, '');
    if (digits.length > _maxDigits) return oldValue;
    final text = digits.isEmpty ? '' : groupThousands(int.parse(digits));
    // Giữ con trỏ theo số chữ số nằm bên phải nó
    var right = cursor < 0
        ? 0
        : newValue.text.substring(cursor).replaceAll(_notDigit, '').length;
    var offset = text.length;
    while (offset > 0 && right > 0) {
      if (text[--offset] != '.') right--;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}
