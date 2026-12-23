import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';

/// Khung chung của màn đăng nhập và đổi mật khẩu.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.title,
    this.description,
    required this.children,
  });

  final String title;
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final description = this.description;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'NGON HOME',
                      style: text.titleSmall?.copyWith(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: text.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        description,
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    ...children,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hộp báo trên đầu biểu mẫu, trình đọc màn hình đọc ngay khi hiện.
class FormMessage extends StatelessWidget {
  const FormMessage.error(this.message, {super.key}) : _isError = true;
  const FormMessage.info(this.message, {super.key}) : _isError = false;

  final String message;
  final bool _isError;

  @override
  Widget build(BuildContext context) {
    final color = _isError ? AppColors.errorText : AppColors.infoText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _isError
                ? AppColors.errorBackground
                : AppColors.infoBackground,
            border: Border.all(
              color: _isError ? AppColors.errorBorder : AppColors.infoBorder,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _isError ? Icons.error_outline : Icons.info_outline,
                  size: 20,
                  color: color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(message, style: TextStyle(color: color)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ô nhập của biểu mẫu tài khoản. Nhãn nằm trên ô (không nằm trong khung) để
/// chữ phóng to vẫn xuống dòng được. Tắt sửa chữ, gợi ý và tự viết hoa.
class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.autofillHint,
    required this.onChanged,
    this.error,
    this.isPassword = false,
    this.onDone,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String autofillHint;
  final VoidCallback onChanged;
  final String? error;
  final bool isPassword;

  /// Có thì đây là ô cuối, phím Xong gửi biểu mẫu.
  final VoidCallback? onDone;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final onDone = widget.onDone;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Text(
              widget.label,
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: widget.label,
            child: TextField(
              controller: widget.controller,
              focusNode: widget.focusNode,
              autofillHints: [widget.autofillHint],
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.none,
              obscureText: widget.isPassword && !_visible,
              textInputAction: onDone == null
                  ? TextInputAction.next
                  : TextInputAction.done,
              onChanged: (_) => widget.onChanged(),
              onSubmitted: onDone == null ? null : (_) => onDone(),
              decoration: InputDecoration(
                errorText: widget.error,
                suffixIcon: widget.isPassword
                    ? IconButton(
                        tooltip: _visible ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
                        onPressed: () => setState(() => _visible = !_visible),
                        icon: Icon(
                          _visible
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      )
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
