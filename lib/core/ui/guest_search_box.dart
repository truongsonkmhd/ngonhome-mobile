import 'package:flutter/material.dart';

/// Ô tìm theo tên hay số điện thoại khách. Chỉ gửi khi bấm tìm, và tắt mọi chỗ
/// bàn phím có thể nhớ chữ đã gõ.
class GuestSearchBox extends StatelessWidget {
  const GuestSearchBox({
    super.key,
    required this.text,
    required this.label,
    required this.helper,
    required this.onCleared,
    required this.onSearch,
  });

  final TextEditingController text;
  final String label;

  /// Tìm được theo những gì.
  final String helper;

  /// Ô vừa bị xoá trắng: phải bỏ từ khoá ngay, không để danh sách còn lọc theo
  /// chữ không còn trên màn.
  final VoidCallback onCleared;
  final VoidCallback onSearch;

  void _submit() {
    // Bỏ hẳn khỏi ô tìm; chỉ bỏ ở phạm vi thì Back từ màn sau lại bật bàn phím
    FocusManager.instance.primaryFocus?.unfocus();
    onSearch();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    maxLength: 100,
    textInputAction: TextInputAction.search,
    onChanged: (value) {
      if (value.isEmpty) onCleared();
    },
    onSubmitted: (_) => _submit(),
    autocorrect: false,
    // Không tắt enableSuggestions: Android sẽ coi như ô mật khẩu, bàn phím có thể
    // không ghép dấu Telex, VNI
    enableIMEPersonalizedLearning: false,
    // Danh sách rỗng vẫn để dịch vụ tự điền đọc ô này, chỉ null mới tắt
    autofillHints: null,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 3,
      counterText: '',
      suffixIcon: IconButton(
        tooltip: 'Tìm',
        onPressed: _submit,
        icon: const Icon(Icons.search),
      ),
    ),
  );
}
