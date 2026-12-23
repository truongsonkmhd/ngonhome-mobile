/// Địa chỉ máy chủ truyền lúc build bị thiếu hoặc sai.
class ApiConfigException implements Exception {
  const ApiConfigException(this.message);

  final String message;

  @override
  String toString() => 'ApiConfigException: $message';
}

const _localHosts = {'localhost', '127.0.0.1', '10.0.2.2'};

/// Đọc địa chỉ máy chủ. Bản phát hành chỉ nhận https; bản thử nhận thêm http
/// tới máy đang phát triển (10.0.2.2 là máy chủ nhà nhìn từ máy ảo Android).
Uri parseApiBaseUrl(String raw, {required bool isRelease}) {
  final text = raw.trim();
  if (text.isEmpty) {
    throw const ApiConfigException(
      'Chưa cấu hình địa chỉ máy chủ (API_BASE_URL).',
    );
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) {
    throw const ApiConfigException('Địa chỉ máy chủ không hợp lệ.');
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const ApiConfigException(
      'Địa chỉ máy chủ không được kèm tài khoản, tham số hay dấu #.',
    );
  }
  final localHttp =
      !isRelease && uri.scheme == 'http' && _localHosts.contains(uri.host);
  if (uri.scheme != 'https' && !localHttp) {
    throw const ApiConfigException('Địa chỉ máy chủ phải dùng https.');
  }
  return uri;
}
