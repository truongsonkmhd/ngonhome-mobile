import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/session/session_controller.dart';
import '../features/auth/ui/auth_widgets.dart';
import 'theme.dart';

/// Màn chờ lúc mở app; mở không được thì hiện câu lỗi và "Thử lại".
class StartupPage extends StatelessWidget {
  const StartupPage({super.key, required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final error = session.startError;
      return _BrandScaffold(
        children: error == null
            ? const [
                Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Đang mở ứng dụng',
                  ),
                ),
              ]
            : [
                FormMessage.error(error),
                FilledButton(
                  onPressed: session.start,
                  child: const Text('Thử lại'),
                ),
              ],
      );
    },
  );
}

/// Bản build thiếu hoặc sai địa chỉ máy chủ. Người dùng không tự sửa được.
class ConfigErrorPage extends StatelessWidget {
  const ConfigErrorPage({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => _BrandScaffold(
    children: [
      FormMessage.error(message),
      const Text(
        'Bản cài đặt này chưa dùng được. Hãy báo người quản lý ứng dụng.',
        textAlign: TextAlign.center,
      ),
    ],
  );
}

class _BrandScaffold extends StatelessWidget {
  const _BrandScaffold({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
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
                  Semantics(
                    header: true,
                    child: Text(
                      'NGON HOME',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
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
