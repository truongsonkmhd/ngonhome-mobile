import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_config.dart';

void main() {
  Matcher rejects = throwsA(isA<ApiConfigException>());

  test('parseApiBaseUrl nhận https ở mọi bản', () {
    for (final release in [true, false]) {
      final uri = parseApiBaseUrl(
        ' https://api.example.test ',
        isRelease: release,
      );
      expect(uri.host, 'api.example.test');
    }
  });

  test('parseApiBaseUrl chỉ nhận http tới máy phát triển ở bản thử', () {
    for (final host in ['localhost', '127.0.0.1', '10.0.2.2']) {
      final raw = 'http://$host:8080';
      expect(parseApiBaseUrl(raw, isRelease: false).port, 8080);
      expect(() => parseApiBaseUrl(raw, isRelease: true), rejects);
    }
    for (final raw in [
      'http://api.example.test',
      'http://localhost.example.test',
      'http://192.168.1.2:8080',
    ]) {
      expect(() => parseApiBaseUrl(raw, isRelease: false), rejects);
    }
  });

  test('parseApiBaseUrl từ chối địa chỉ trống, sai, kèm phần thừa', () {
    for (final raw in [
      '',
      '  ',
      'api.example.test',
      'https://',
      'ftp://api.example.test',
      'https://a:b@api.example.test',
      'https://api.example.test?x=1',
      'https://api.example.test#x',
      'https://[sai',
    ]) {
      expect(
        () => parseApiBaseUrl(raw, isRelease: false),
        rejects,
        reason: raw,
      );
    }
  });
}
