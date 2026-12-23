import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';

import 'dependencies.dart';
import 'router.dart';
import 'startup_page.dart';
import 'theme.dart';

const _title = 'NGON HOME';
const _locale = Locale('vi');

/// App thật. Nơi tạo [dependencies] tự dispose chúng.
class NgonHomeApp extends StatefulWidget {
  const NgonHomeApp({super.key, required this.dependencies});

  final AppDependencies dependencies;

  @override
  State<NgonHomeApp> createState() => _NgonHomeAppState();
}

class _NgonHomeAppState extends State<NgonHomeApp> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = createAppRouter(widget.dependencies);
    widget.dependencies.session.start();
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: _title,
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(),
    locale: _locale,
    supportedLocales: const [_locale],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    routerConfig: _router,
  );
}

/// Chạy thay [NgonHomeApp] khi địa chỉ máy chủ thiếu hoặc sai.
class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: _title,
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(),
    locale: _locale,
    supportedLocales: const [_locale],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: ConfigErrorPage(message: message),
  );
}
