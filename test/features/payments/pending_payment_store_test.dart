import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/payments/data/pending_payment_store.dart';

final _at = DateTime.utc(2026, 12, 23, 3);

PendingPayment _entry(
  String key, {
  int userId = 1,
  int order = 1,
  DateTime? at,
}) => (key: key, userId: userId, orderCode: order, sentAt: at ?? _at);

void main() {
  String? saved;
  late PendingPaymentStore store;
  setUp(() {
    saved = null;
    store = PendingPaymentStore(
      read: () async => saved,
      write: (text) async => saved = text,
    );
  });

  Future<List<String>> keys(int user, int order, {DateTime? now}) async => [
    for (final e in await store.of(user, order, now: now ?? _at)) e.key,
  ];

  test('chỉ lưu khoá, người, mã đơn, giờ gửi', () async {
    await store.add(_entry('k1'));
    expect(
      saved,
      '[{"key":"k1","user":1,"order":1,"at":"2026-12-23T03:00:00.000Z"}]',
    );
  });

  test('chỉ thấy của đúng người, đúng đơn; xoá theo khoá', () async {
    await Future.wait([
      store.add(_entry('k1')),
      store.add(_entry('k2', userId: 2)),
      store.add(_entry('k3', order: 9)),
      store.add(_entry('k4')),
    ]);
    expect(await keys(1, 1), ['k1', 'k4']);
    expect(await keys(2, 1), ['k2']);
    await store.remove('k1');
    expect(await keys(1, 1), ['k4']);
    await store.clear(1);
    expect(await keys(1, 1), isEmpty);
    expect(await keys(1, 9), isEmpty);
    expect(await keys(2, 1), ['k2']);
    await store.clear(null);
    expect(saved, isNull);
  });

  test('hết 24 giờ thì thôi nhắc, lần ghi sau dọn luôn', () async {
    await store.add(_entry('k1'));
    final almost = _at.add(const Duration(hours: 23, minutes: 59));
    final later = _at.add(const Duration(hours: 24));
    expect(await keys(1, 1, now: almost), ['k1']);
    expect(await keys(1, 1, now: later), isEmpty);
    await pumpEventQueue();
    expect(saved, isNull);
    await store.add(_entry('k2', at: later));
    expect(saved, isNot(contains('k1')));
  });

  test('kho lỗi: thêm, đọc thì ném; xoá, đăng xuất thì không', () async {
    final broken = PendingPaymentStore(
      read: () async => throw StateError('kho hỏng'),
      write: (_) async => throw StateError('kho hỏng'),
    );
    await expectLater(broken.add(_entry('k')), throwsStateError);
    await expectLater(broken.of(1, 1, now: _at), throwsStateError);
    await broken.remove('k');
    await broken.clear(1);
  });

  test('dữ liệu hỏng: đọc thì ném, thêm thì thay phần hỏng', () async {
    for (final bad in ['khong phai json', '{}', '[1]', '[{"key":"x"}]']) {
      saved = bad;
      await expectLater(keys(1, 1), throwsFormatException);
      await store.add(_entry('k1'));
      expect(await keys(1, 1), ['k1']);
      saved = bad;
      await store.clear(1);
      expect(saved, isNull);
    }
  });

  testWidgets('kho treo: quá 5 giây thì coi là lỗi, lệnh sau vẫn chạy', (
    tester,
  ) async {
    var hang = true;
    final store = PendingPaymentStore(
      read: () => hang ? Completer<String?>().future : Future.value(),
      write: (_) async {},
    );
    Object? error;
    unawaited(store.add(_entry('k')).catchError((Object e) => error = e));
    await tester.pump(const Duration(seconds: 6));
    expect(error, isA<TimeoutException>());
    hang = false;
    await store.add(_entry('k'));
  });

  testWidgets('đọc treo rồi mới xong: lượt đã thôi chờ không ghi nữa', (
    tester,
  ) async {
    final gate = Completer<String?>();
    var first = true;
    final store = PendingPaymentStore(
      read: () {
        if (!first) return Future.value(saved);
        first = false;
        return gate.future;
      },
      write: (text) async => saved = text,
    );
    unawaited(store.add(_entry('k')).catchError((Object _) {}));
    await tester.pump(const Duration(seconds: 6));
    await store.remove('k');
    gate.complete(null);
    await tester.pump();
    expect(saved, isNull);
  });

  test('bản thật ghi vào kho bảo mật', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = PendingPaymentStore.secure();
    await store.add(_entry('k1'));
    expect(await store.of(1, 1, now: _at), hasLength(1));
    expect(
      await const FlutterSecureStorage().read(key: 'ngonhome.pending_payments'),
      contains('k1'),
    );
    await store.remove('k1');
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });
}
