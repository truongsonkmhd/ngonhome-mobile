import 'package:flutter/material.dart';

import '../../app/app_tabs.dart';
import '../../app/theme.dart';
import '../../core/session/session_controller.dart';
import '../../core/ui/account_menu.dart';

/// Màn Thêm: các màn không đủ chỗ trên thanh dưới, và tài khoản.
class MorePage extends StatelessWidget {
  const MorePage({
    super.key,
    required this.session,
    required this.screens,
    required this.onOpen,
    this.bottomBar,
  });

  final SessionController session;
  final List<AppTab> screens;
  final ValueChanged<AppTab> onOpen;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: AppTab.more.label,
    bottomBar: bottomBar,
    body: (context, user) => SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final screen in screens)
                  ListTile(
                    leading: Icon(screen.icon),
                    title: Text(screen.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => onOpen(screen),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: Text(user.displayName),
                  subtitle: Text(user.username),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.logout, color: AppColors.error),
                  title: const Text('Đăng xuất'),
                  textColor: AppColors.error,
                  onTap: () => AccountScaffold.logout(context),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
