import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/latest_load.dart';

void main() {
  test('Tải lại giữ bản cũ tới khi xong, lỗi thì bỏ bản cũ', () async {
    final load = LatestLoad<int>();
    addTearDown(load.dispose);
    await load.run(() async => 1);
    expect((load.value, load.loading, load.error), (1, false, null));

    final gate = Completer<int>();
    final second = load.run(() => gate.future);
    expect((load.value, load.loading), (1, true));
    gate.completeError(const ApiException.network());
    await second;
    expect((load.value, load.loading), (null, false));
    expect(load.error, networkErrorMessage);
  });

  test('Kết quả hay lỗi về muộn của lần trước bị bỏ', () async {
    final load = LatestLoad<int>();
    addTearDown(load.dispose);
    final slow = Completer<int>();
    final slowError = Completer<int>();
    final first = load.run(() => slow.future);
    final second = load.run(() => slowError.future);
    await load.run(() async => 3);
    slow.complete(1);
    slowError.completeError(const ApiException.network());
    await Future.wait([first, second]);
    expect((load.value, load.loading, load.error), (3, false, null));
    expect(load.attempts, 3);
  });

  test('Đã huỷ thì không báo đổi trạng thái', () async {
    final load = LatestLoad<int>();
    final gate = Completer<int>();
    final run = load.run(() => gate.future);
    load.dispose();
    gate.complete(1);
    await run;
    await load.run(() async => 2);
    expect(load.value, isNull);
  });
}
