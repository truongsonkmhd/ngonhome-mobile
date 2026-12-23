import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/api_error.dart';
import '../../../core/session/session_controller.dart';
import 'auth_widgets.dart';
import 'retry_lock.dart';

/// Đăng nhập bằng tên và mật khẩu. Chuyển màn là việc của router theo
/// [SessionController.status].
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.session, this.now = DateTime.now});

  final SessionController session;
  final DateTime Function() now;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _usernameFocus = FocusNode();
  final _passwordFocus = FocusNode();
  late final _lock = RetryLock(now: widget.now)..addListener(_onLockTick);

  bool _rememberMe = false;
  bool _submitting = false;
  String? _usernameError;
  String? _passwordError;
  String? _formError;

  @override
  void dispose() {
    _lock.dispose();
    _username.dispose();
    _password.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _onLockTick() => setState(() {
    // Hết khoá thì câu "thử quá nhiều lần" không còn đúng
    if (!_lock.locked) _formError = null;
  });

  bool _validate() {
    final username = _username.text.trim();
    final password = _password.text;
    setState(() {
      _usernameError = username.isEmpty
          ? 'Hãy nhập tên đăng nhập'
          : username.length > 100
          ? 'Tên đăng nhập tối đa 100 ký tự'
          : null;
      _passwordError = password.isEmpty
          ? 'Hãy nhập mật khẩu'
          : password.length > 200
          ? 'Mật khẩu tối đa 200 ký tự'
          : null;
    });
    if (_usernameError != null) {
      _usernameFocus.requestFocus();
    } else if (_passwordError != null) {
      _passwordFocus.requestFocus();
    }
    return _usernameError == null && _passwordError == null;
  }

  Future<void> _submit() async {
    if (_submitting || _lock.locked || !_validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      await widget.session.login(
        username: _username.text.trim(),
        password: _password.text,
        rememberMe: _rememberMe,
      );
      // Không ném chưa chắc đã vào: lưu token lỗi thì phiên vẫn signedOut
      if (widget.session.status != SessionStatus.signedOut) {
        TextInput.finishAutofillContext();
      }
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.code == 'SESSION_CHANGED') return;
      setState(() => _formError = errorMessage(e));
      if (e is ApiException) _lock.lockFor(e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = _lock.locked;
    return AuthScaffold(
      title: 'Đăng nhập',
      children: [
        ListenableBuilder(
          listenable: widget.session,
          builder: (context, _) {
            final notice = widget.session.notice;
            return notice == null
                ? const SizedBox.shrink()
                : FormMessage.info(notice);
          },
        ),
        if (_formError case final error?) FormMessage.error(error),
        AutofillGroup(
          // Chỉ lưu mật khẩu khi đã vào được, xem _submit
          onDisposeAction: AutofillContextAction.cancel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                label: 'Tên đăng nhập',
                controller: _username,
                focusNode: _usernameFocus,
                autofillHint: AutofillHints.username,
                error: _usernameError,
                onChanged: () {
                  if (_usernameError != null) {
                    setState(() => _usernameError = null);
                  }
                },
              ),
              AuthField(
                label: 'Mật khẩu',
                controller: _password,
                focusNode: _passwordFocus,
                autofillHint: AutofillHints.password,
                error: _passwordError,
                isPassword: true,
                onChanged: () {
                  if (_passwordError != null) {
                    setState(() => _passwordError = null);
                  }
                },
                onDone: _submit,
              ),
            ],
          ),
        ),
        CheckboxListTile(
          value: _rememberMe,
          onChanged: (value) => setState(() => _rememberMe = value ?? false),
          title: const Text('Ghi nhớ đăng nhập'),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _submitting || locked ? null : _submit,
          child: Text(
            _submitting
                ? 'Đang đăng nhập…'
                : locked
                ? 'Thử lại sau ${formatWait(_lock.secondsLeft)}'
                : 'Đăng nhập',
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
