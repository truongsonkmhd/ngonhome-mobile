import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/session/token_store.dart';

void main() {
  test('A1: SecureTokenStore ghi, đọc, xoá qua kho bảo mật', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const store = SecureTokenStore();
    expect(await store.readRefreshToken(), isNull);
    await store.writeRefreshToken('test-token-1');
    expect(await store.readRefreshToken(), 'test-token-1');
    await store.clear();
    expect(await store.readRefreshToken(), isNull);
  });

  test('A1: Keychain chỉ mở trên máy này', () {
    expect(
      SecureTokenStore.deviceStorage.iOptions.toMap()['accessibility'],
      'first_unlock_this_device',
    );
  });
}
