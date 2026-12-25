import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/app/dependencies.dart';
import 'package:ngonhome_mobile/app/feature_switches.dart';
import 'package:ngonhome_mobile/features/payments/data/pending_payment_store.dart';

import '../core/support/fake_server.dart';
import '../core/support/in_memory_token_store.dart';
import '../features/payments/bill_test_support.dart';

/// Công tắc Thu tiền. Nút theo công tắc trên cả app nằm ở test/qa.
void main() {
  test('mặc định tắt, và chỉ có một công tắc', () {
    expect(takePaymentEnabled, isFalse);
    final off = AppDependencies(
      apiBaseUrl: Uri.parse('https://a.example.test'),
    );
    addTearDown(off.dispose);
    expect(off.payments, isNull);

    Set<String> filesWith(String text) => {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.readAsStringSync().contains(text))
          file.uri.pathSegments.last,
    };
    expect(filesWith('takePaymentEnabled'), {
      'feature_switches.dart',
      'dependencies.dart',
    });
    // main.dart không truyền gì, nên bản phát hành theo đúng công tắc
    expect(filesWith('takePayment:'), isEmpty);
    // Màn chỉ mở từ nút ở chi tiết đơn, nút chỉ có khi payments khác null
    expect(filesWith('TakePaymentPage('), {
      'take_payment_page.dart',
      'stay_actions.dart',
    });
  });

  for (final on in [true, false]) {
    test('công tắc ${on ? 'bật' : 'tắt'}: ${on ? 'dọn' : 'không đụng'} ảnh tạm '
        'lúc mở app và khi hết phiên', () async {
      final server = FakeServer();
      final picker = FakeBillPicker();
      final app = AppDependencies(
        apiBaseUrl: Uri.parse('https://a.example.test'),
        httpClient: MockClient(
          (r) async => await server.routes[r.url.path]!(r),
        ),
        tokenStore: InMemoryTokenStore(),
        takePayment: on,
        billPicker: picker,
        pendingPayments: PendingPaymentStore(
          read: () async => null,
          write: (_) async {},
        ),
      );
      addTearDown(app.dispose);
      await app.session.start();
      expect(picker.clears, on ? 1 : 0);
      await app.session.login(username: 'a', password: 'b', rememberMe: true);
      expect(picker.clears, on ? 1 : 0);
      await app.session.logout();
      expect(picker.clears, on ? 2 : 0);
      expect(picker.limits, isEmpty);
    });
  }

  test(
    'tự đăng xuất thì xoá dấu nhắc của người đó, giữ của người khác',
    () async {
      final server = FakeServer();
      String? saved;
      final store = PendingPaymentStore(
        read: () async => saved,
        write: (text) async => saved = text,
      );
      final app = AppDependencies(
        apiBaseUrl: Uri.parse('https://a.example.test'),
        httpClient: MockClient(
          (r) async => await server.routes[r.url.path]!(r),
        ),
        tokenStore: InMemoryTokenStore(),
        takePayment: true,
        pendingPayments: store,
      );
      addTearDown(app.dispose);
      await app.session.login(username: 'a', password: 'b', rememberMe: true);
      final now = DateTime.now();
      for (final user in [1, 2]) {
        await store.add((
          key: 'k$user',
          userId: user,
          orderCode: 1,
          sentAt: now,
        ));
      }
      await app.session.logout();
      expect(await store.of(1, 1, now: now), isEmpty);
      expect(await store.of(2, 1, now: now), hasLength(1));
    },
  );
}
