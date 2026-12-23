import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'app/dependencies.dart';
import 'core/api/api_config.dart';

void main() {
  runApp(buildApp(const String.fromEnvironment('API_BASE_URL')));
}

/// Địa chỉ máy chủ truyền lúc build bằng `--dart-define=API_BASE_URL=...`.
/// Bản profile cũng theo luật của bản phát hành.
Widget buildApp(String apiBaseUrl, {bool isRelease = !kDebugMode}) {
  final Uri uri;
  try {
    uri = parseApiBaseUrl(apiBaseUrl, isRelease: isRelease);
  } on ApiConfigException catch (e) {
    return ConfigErrorApp(message: e.message);
  }
  return NgonHomeApp(dependencies: AppDependencies(apiBaseUrl: uri));
}
