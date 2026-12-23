import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/api_error.dart';
import '../../../core/session/session_controller.dart';
import 'auth_widgets.dart';
import 'retry_lock.dart';

/// Ô của biểu mẫu; tên trùng tên trường máy chủ trả trong lỗi 400.
enum _Field { currentPassword, newPassword, confirmPassword }

/// Bắt buộc đổi mật khẩu tạm. Chuyển màn là việc của router theo
/// [SessionController.status].
class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({
    super.key,
    required this.session,
    this.now = DateTime.now,
  });

  final SessionController session;
  final DateTime Function() now;

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _texts = {for (final f in _Field.values) f: TextEditingController()};
  final _focuses = {for (final f in _Field.values) f: FocusNode()};
  late final _lock = RetryLock(now: widget.now)..addListener(_onLockTick);

  Map<_Field, String> _errors = {};
  String? _formError;
  bool _submitting = false;
  bool _loggingOut = false;

  @override
  void dispose() {
    _lock.dispose();
    for (final text in _texts.values) {
      text.dispose();
    }
    for (final focus in _focuses.values) {
      focus.dispose();
    }
    super.dispose();
  }

  void _onLockTick() => setState(() {
    if (!_lock.locked) _formError = null;
  });

  Map<_Field, String> _validate() {
    final current = _texts[_Field.currentPassword]!.text;
    final next = _texts[_Field.newPassword]!.text;
    final confirm = _texts[_Field.confirmPassword]!.text;
    return {
      if (current.isEmpty)
        _Field.currentPassword: 'Hãy nhập mật khẩu hiện tại'
      else if (current.length > 200)
        _Field.currentPassword: 'Mật khẩu tối đa 200 ký tự',
      if (next.length < 10)
        _Field.newPassword: 'Mật khẩu mới cần từ 10 ký tự trở lên'
      else if (next.length > 64)
        _Field.newPassword: 'Mật khẩu mới tối đa 64 ký tự'
      else if (next == current)
        _Field.newPassword: 'Mật khẩu mới phải khác mật khẩu hiện tại',
      if (confirm != next)
        _Field.confirmPassword: 'Hai lần nhập mật khẩu mới chưa khớp',
    };
  }

  void _showErrors(Map<_Field, String> errors, [String? formError]) {
    setState(() {
      _errors = errors;
      _formError = formError;
    });
    for (final field in _Field.values) {
      if (errors.containsKey(field)) {
        _focuses[field]!.requestFocus();
        break;
      }
    }
  }

  Future<void> _submit() async {
    if (_submitting || _loggingOut || _lock.locked) return;
    final errors = _validate();
    if (errors.isNotEmpty) return _showErrors(errors);
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _errors = {};
      _formError = null;
    });
    try {
      await widget.session.changePassword(
        currentPassword: _texts[_Field.currentPassword]!.text,
        newPassword: _texts[_Field.newPassword]!.text,
      );
      switch (widget.session.status) {
        case SessionStatus.signedIn || SessionStatus.startFailed:
          TextInput.finishAutofillContext();
        case SessionStatus.mustChangePassword:
          // Máy chủ vẫn đòi đổi: báo để người dùng không tưởng nút bị hỏng
          if (mounted) setState(() => _formError = defaultErrorMessage);
        case SessionStatus.starting || SessionStatus.signedOut:
      }
    } catch (e) {
      if (mounted) _onError(e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _onError(Object error) {
    if (error is! ApiException) return _showErrors({}, errorMessage(error));
    if (error.code == 'SESSION_CHANGED') return;
    final errors = <_Field, String>{
      if (error.code == 'INVALID_CURRENT_PASSWORD')
        _Field.currentPassword: error.displayMessage
      else if (error.code == 'WEAK_PASSWORD')
        _Field.newPassword: error.displayMessage,
    };
    final fields = _Field.values.asNameMap();
    var allShown = errors.isNotEmpty || error.fieldIssues.isNotEmpty;
    for (final issue in error.fieldIssues) {
      final field = fields[issue.field];
      if (field == null) {
        allShown = false;
      } else {
        errors.putIfAbsent(field, () => issue.message);
      }
    }
    _showErrors(errors, allShown ? null : error.displayMessage);
    _lock.lockFor(error);
  }

  Future<void> _logout() async {
    if (_submitting || _loggingOut) return;
    FocusScope.of(context).unfocus();
    setState(() => _loggingOut = true);
    await widget.session.logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  Widget _field(
    _Field field,
    String label,
    String autofillHint, {
    VoidCallback? onDone,
  }) => AuthField(
    label: label,
    controller: _texts[field]!,
    focusNode: _focuses[field]!,
    autofillHint: autofillHint,
    error: _errors[field],
    isPassword: true,
    onDone: onDone,
    onChanged: () {
      if (_errors.containsKey(field)) setState(() => _errors.remove(field));
    },
  );

  @override
  Widget build(BuildContext context) {
    final locked = _lock.locked;
    final busy = _submitting || _loggingOut;
    return PopScope(
      // Có màn nằm dưới thì chặn; không có thì để hệ thống đưa app xuống nền
      canPop: ModalRoute.of(context)?.isFirst ?? true,
      child: AuthScaffold(
        title: 'Đổi mật khẩu',
        description:
            'Bạn đang dùng mật khẩu tạm. '
            'Hãy đặt mật khẩu mới trước khi tiếp tục.',
        children: [
          if (_formError case final error?) FormMessage.error(error),
          AutofillGroup(
            // Đăng xuất giữa chừng thì không lưu mật khẩu chưa đổi
            onDisposeAction: AutofillContextAction.cancel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _field(
                  _Field.currentPassword,
                  'Mật khẩu tạm',
                  AutofillHints.password,
                ),
                _field(
                  _Field.newPassword,
                  'Mật khẩu mới (10 đến 64 ký tự)',
                  AutofillHints.newPassword,
                ),
                _field(
                  _Field.confirmPassword,
                  'Nhập lại mật khẩu mới',
                  AutofillHints.newPassword,
                  onDone: _submit,
                ),
              ],
            ),
          ),
          FilledButton(
            onPressed: busy || locked ? null : _submit,
            child: Text(
              _submitting
                  ? 'Đang lưu…'
                  : locked
                  ? 'Thử lại sau ${formatWait(_lock.secondsLeft)}'
                  : 'Đổi mật khẩu',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: busy ? null : _logout,
            child: Text(_loggingOut ? 'Đang đăng xuất…' : 'Đăng xuất'),
          ),
        ],
      ),
    );
  }
}
