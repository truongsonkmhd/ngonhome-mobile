import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';

import '../support/fake_server.dart';

const _expired = 'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.';
const _notSaved = 'Không lưu được phiên đăng nhập trên máy. Hãy đăng nhập lại.';
const _data = '/api/du-lieu';

Matcher _throwsCode(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

http.Response _unauthenticated() => errorResponse(401, 'UNAUTHENTICATED');

Never _offline() => throw const SocketException('mất mạng');

void main() {
  late FakeServer server;
  late SessionController session;

  void use(FakeServer value) {
    server = value;
    session = value.session;
  }

  void expectExpired() {
    expect(session.status, SessionStatus.signedOut);
    expect(session.endReason, SessionEndReason.expired);
    expect(session.notice, _expired);
    expect(session.user, isNull);
    expect(session.accessToken, isNull);
    expect(server.store.token, isNull);
  }

  /// [_data] chỉ nhận đúng access token này.
  void acceptOnly(String access) {
    server.routes[_data] = (r) => bearerOf(r) == access
        ? jsonResponse({'token': access})
        : _unauthenticated();
  }

  setUp(() => use(FakeServer()));

  group('Đăng nhập', () {
    test('A1: refresh token nằm trong TokenStore, access ở bộ nhớ', () async {
      await server.signIn();
      expect(session.status, SessionStatus.signedIn);
      expect(session.user?.id, 1);
      expect(session.can('checkout_schedule.view_short'), isTrue);
      expect(session.can('checkout_schedule.view_full'), isFalse);
      expect(server.store.token, 'refresh-1');
      expect(session.accessToken, 'access-1');
      expect(session.toString(), isNot(contains('access-1')));
    });

    test('A1: ghi kho xong mới dùng token mới', () async {
      final gate = server.store.writeGate = Completer<void>();
      final done = server.signIn();
      await settle();
      expect(session.accessToken, isNull);
      expect(server.to(FakeServer.me), isEmpty);
      gate.complete();
      await done;
      expect(session.accessToken, 'access-1');
      expect(bearerOf(server.to(FakeServer.me).single), 'access-1');
    });

    test('A3: 429 ném kèm số giây chờ, vẫn ở màn đăng nhập', () async {
      await session.start();
      server.routes[FakeServer.login] = (_) => jsonResponse(
        {'code': 'TOO_MANY_ATTEMPTS', 'message': 'Thử lại sau.'},
        status: 429,
        headers: {'retry-after': '60'},
      );
      await expectLater(
        server.signIn(),
        throwsA(
          isA<ApiException>().having((e) => e.retryAfterSeconds, 'giây', 60),
        ),
      );
      expect(session.status, SessionStatus.signedOut);
      expect(server.store.token, isNull);
    });

    test('Gọi login hai lần liền chỉ gửi một yêu cầu', () async {
      await Future.wait([server.signIn(), server.signIn()]);
      expect(server.to(FakeServer.login), hasLength(1));
      expect(server.to(FakeServer.me), hasLength(1));
    });

    test('Ghi kho lỗi: về đăng nhập, không giữ token', () async {
      server.store.writeError = Exception('kho hỏng');
      await server.signIn();
      expect(session.status, SessionStatus.signedOut);
      expect(session.notice, _notSaved);
      expect(session.accessToken, isNull);
      expect(server.store.log, ['clear']);
      expect(server.to(FakeServer.me), isEmpty);
    });

    test('me() mất mạng: startFailed, Thử lại không làm mới thừa', () async {
      server.routes[FakeServer.me] = (_) => _offline();
      await server.signIn();
      expect(session.status, SessionStatus.startFailed);
      expect(session.startError, networkErrorMessage);
      expect(server.store.token, 'refresh-1');
      server.routes[FakeServer.me] = (_) => jsonResponse(meJson());
      await session.start();
      expect(session.status, SessionStatus.signedIn);
      expect(session.startError, isNull);
      expect(server.to(FakeServer.refresh), isEmpty);
    });
  });

  group('Mở app', () {
    test('Không có token: vào đăng nhập, không gọi API, không báo', () async {
      expect(session.status, SessionStatus.starting);
      await session.start();
      expect(session.status, SessionStatus.signedOut);
      expect(session.notice, isNull);
      expect(session.endReason, isNull);
      expect(server.requests, isEmpty);
    });

    test('A5: có token thì vào thẳng, không qua đăng nhập', () async {
      use(FakeServer(storedToken: 'test-token-1'));
      await session.start();
      expect(server.statuses, [SessionStatus.signedIn]);
      expect(bodyOf(server.to(FakeServer.refresh).single), {
        'refreshToken': 'test-token-1',
      });
      expect(server.store.token, 'refresh-2');
      expect(session.accessToken, 'access-2');
    });

    test('A5: start hai lần liền chỉ làm mới một lần', () async {
      use(FakeServer(storedToken: 'test-token-1'));
      await Future.wait([session.start(), session.start()]);
      expect(server.to(FakeServer.refresh), hasLength(1));
    });

    test('A7: token đã chết thì xoá và báo hết phiên', () async {
      for (final status in [400, 401, 403]) {
        use(FakeServer(storedToken: 'test-token-1'));
        server.routes[FakeServer.refresh] = (_) => errorResponse(status, 'X');
        await session.start();
        expectExpired();
      }
    });

    test('A8: mất mạng, 5xx, thân hỏng giữ token; Thử lại vào được', () async {
      final failures = <Handler>[
        (_) => _offline(),
        (_) => errorResponse(503, 'X', 'Máy chủ bận.'),
        (_) => http.Response('<html>', 200),
      ];
      for (final failure in failures) {
        use(FakeServer(storedToken: 'test-token-1'));
        server.routes[FakeServer.refresh] = failure;
        await session.start();
        expect(session.status, SessionStatus.startFailed);
        expect(session.startError, isNotEmpty);
        expect(server.store.token, 'test-token-1');
        expect(server.store.log, isEmpty);

        server.routes[FakeServer.refresh] = (_) => jsonResponse(tokensJson(2));
        await session.start();
        expect(session.status, SessionStatus.signedIn);
        expect(server.to(FakeServer.login), isEmpty);
      }
    });

    test('Đọc kho lỗi: xoá, về đăng nhập', () async {
      server.store.readError = Exception('kho hỏng');
      await session.start();
      expect(session.status, SessionStatus.signedOut);
      expect(server.store.log, ['clear']);
      expect(server.requests, isEmpty);
    });

    test('me() vẫn 401 sau khi làm mới: về đăng nhập, không lặp', () async {
      use(FakeServer(storedToken: 'test-token-1'));
      server.routes[FakeServer.me] = (_) => _unauthenticated();
      await session.start();
      expectExpired();
      expect(server.to(FakeServer.me), hasLength(2));
      expect(server.to(FakeServer.refresh), hasLength(2));
    });
  });

  group('Làm mới', () {
    setUp(() => server.signIn());

    test('A6: ba yêu cầu cùng 401 chỉ làm mới một lần', () async {
      acceptOnly('access-2');
      final results = await Future.wait([
        for (var i = 0; i < 3; i++) server.api.get(_data),
      ]);
      expect(results, List.filled(3, {'token': 'access-2'}));
      expect(server.to(FakeServer.refresh), hasLength(1));
      final sent = server.to(_data).map(bearerOf).toList();
      expect(sent, hasLength(6));
      expect(sent.where((t) => t == 'access-1'), hasLength(3));
      expect(sent.where((t) => t == 'access-2'), hasLength(3));
      expect(server.store.token, 'refresh-2');
    });

    test('A6: 401 đến muộn dùng token đã có, không làm mới lần nữa', () async {
      final late = Completer<void>();
      server.routes[_data] = (r) async {
        if (bearerOf(r) == 'access-2') return jsonResponse('ok');
        if (r.url.query == 'muon=1') await late.future;
        return _unauthenticated();
      };
      final slow = server.api.get(_data, query: {'muon': '1'});
      expect(await server.api.get(_data), 'ok');
      late.complete();
      expect(await slow, 'ok');
      expect(server.to(FakeServer.refresh), hasLength(1));
    });

    test('A6: ghi token mới vào kho trước khi gửi lại', () async {
      acceptOnly('access-2');
      final gate = server.store.writeGate = Completer<void>();
      final result = server.api.get(_data);
      await settle();
      expect(server.to(FakeServer.refresh), hasLength(1));
      expect(server.to(_data), hasLength(1));
      expect(session.accessToken, 'access-1');
      gate.complete();
      await result;
      expect(server.store.token, 'refresh-2');
    });

    test('A7: làm mới 401 thì mọi yêu cầu dừng, xoá token, báo', () async {
      acceptOnly('access-2');
      server.routes[FakeServer.refresh] = (_) =>
          errorResponse(401, 'INVALID_REFRESH_TOKEN');
      await Future.wait([
        for (var i = 0; i < 3; i++)
          expectLater(server.api.get(_data), _throwsCode('SESSION_CHANGED')),
      ]);
      expectExpired();
      expect(server.to(_data), hasLength(3));
      expect(server.to(FakeServer.refresh), hasLength(1));

      server.routes[FakeServer.refresh] = (_) => jsonResponse(tokensJson(2));
      await server.signIn();
      expect(session.status, SessionStatus.signedIn);
      expect(session.notice, isNull);
      expect(session.endReason, isNull);
    });

    test('A8: làm mới 5xx, mất mạng thì ném, giữ phiên và token', () async {
      acceptOnly('access-2');
      server.routes[FakeServer.refresh] = (_) => errorResponse(500, 'LOI');
      await expectLater(server.api.get(_data), _throwsCode('LOI'));
      server.routes[FakeServer.refresh] = (_) => _offline();
      await expectLater(server.api.get(_data), _throwsCode('NETWORK_ERROR'));
      expect(session.status, SessionStatus.signedIn);
      expect(server.store.token, 'refresh-1');

      server.routes[FakeServer.refresh] = (_) => jsonResponse(tokensJson(2));
      expect(await server.api.get(_data), {'token': 'access-2'});
    });

    test('Ghi token mới lỗi: về đăng nhập, không dùng token mới', () async {
      acceptOnly('access-2');
      server.store.writeError = Exception('kho hỏng');
      await expectLater(server.api.get(_data), _throwsCode('SESSION_CHANGED'));
      expect(session.status, SessionStatus.signedOut);
      expect(session.notice, _notSaved);
      expect(server.store.token, isNull);
      expect(server.to(_data), hasLength(1));
    });
  });

  group('Đọc lại quyền', () {
    http.Response me(List<String> permissions, {bool mustChange = false}) =>
        jsonResponse({
          ...meJson(mustChange: mustChange),
          'permissions': permissions,
        });

    test('đổi thì báo, không đổi thì im', () async {
      await server.signIn();
      server.statuses.clear();
      await session.reloadPermissions();
      expect(server.statuses, isEmpty);
      server.routes[FakeServer.me] = (_) => me(['a']);
      expect(await session.reloadPermissions(), {'a'});
      expect(session.user?.permissions, {'a'});
      expect(server.statuses, [SessionStatus.signedIn]);
    });

    test('câu trả lời cũ về muộn không trả lại quyền đã rút', () async {
      await server.signIn();
      final gate = Completer<http.Response>();
      server.routes[FakeServer.me] = (_) => gate.future;
      final old = session.reloadPermissions();
      await settle();
      server.routes[FakeServer.me] = (_) => me(['a']);
      await session.reloadPermissions();
      gate.complete(me(['a', 'b']));
      expect(await old, {'a'});
      expect(session.user?.permissions, {'a'});
    });

    test(
      'câu đầu báo mất quyền, câu sau lỗi mạng: vẫn ghi mất quyền',
      () async {
        await server.signIn();
        final first = Completer<http.Response>();
        server.routes[FakeServer.me] = (_) => first.future;
        final a = session.reloadPermissions();
        await settle();
        final second = Completer<http.Response>();
        server.routes[FakeServer.me] = (_) => second.future;
        final b = expectLater(
          session.reloadPermissions(),
          _throwsCode('NETWORK_ERROR'),
        );
        await settle();
        first.complete(me([]));
        expect(await a, isEmpty);
        expect(session.user?.permissions, isEmpty);
        second.completeError(const SocketException('mất mạng'));
        await b;
        expect(session.user?.permissions, isEmpty);
      },
    );

    test('đăng xuất trong lúc chờ thì bỏ kết quả', () async {
      await server.signIn();
      final gate = Completer<http.Response>();
      server.routes[FakeServer.me] = (_) => gate.future;
      final old = expectLater(
        session.reloadPermissions(),
        _throwsCode('SESSION_CHANGED'),
      );
      await settle();
      await session.logout();
      gate.complete(me(['a']));
      await old;
      expect(session.user, isNull);
    });

    test('trả lời cũ không kéo người vừa đổi mật khẩu về đổi lại', () async {
      await server.signIn();
      final gate = Completer<http.Response>();
      server.routes[FakeServer.me] = (_) => gate.future;
      final old = session.reloadPermissions();
      await settle();
      server.routes[FakeServer.me] = (_) => me(['a']);
      await session.changePassword(currentPassword: 'cu', newPassword: 'moi');
      gate.complete(me(['a'], mustChange: true));
      await old;
      expect(session.status, SessionStatus.signedIn);
    });
  });

  group('A9: đổi mật khẩu', () {
    test('A9: mật khẩu tạm thì buộc đổi, xong dùng token mới', () async {
      var mustChange = true;
      server.routes[FakeServer.me] = (_) =>
          jsonResponse(meJson(mustChange: mustChange));
      server.routes[FakeServer.changePassword] = (_) {
        mustChange = false;
        return jsonResponse(tokensJson(3));
      };
      await server.signIn();
      expect(session.status, SessionStatus.mustChangePassword);
      await session.changePassword(currentPassword: 'tam', newPassword: 'moi');
      expect(session.status, SessionStatus.signedIn);
      expect(server.store.token, 'refresh-3');
      expect(session.accessToken, 'access-3');
      expect(bearerOf(server.to(FakeServer.me).last), 'access-3');
    });

    test('A9: sai mật khẩu tạm thì ném, giữ nguyên phiên', () async {
      server.routes[FakeServer.me] = (_) =>
          jsonResponse(meJson(mustChange: true));
      server.routes[FakeServer.changePassword] = (_) =>
          errorResponse(422, 'INVALID_CURRENT_PASSWORD');
      await server.signIn();
      await expectLater(
        session.changePassword(currentPassword: 'sai', newPassword: 'moi'),
        _throwsCode('INVALID_CURRENT_PASSWORD'),
      );
      expect(session.status, SessionStatus.mustChangePassword);
      expect(server.store.token, 'refresh-1');
    });

    test('A9: 403 giữa chừng chuyển sang đổi mật khẩu', () async {
      await server.signIn();
      server.routes[_data] = (_) =>
          errorResponse(403, 'PASSWORD_CHANGE_REQUIRED');
      await expectLater(
        server.api.get(_data),
        _throwsCode('PASSWORD_CHANGE_REQUIRED'),
      );
      expect(session.status, SessionStatus.mustChangePassword);
      expect(session.user?.mustChangePassword, isTrue);
    });

    test('A9: làm mới cũ hỏng sau khi đổi xong không giết phiên mới', () async {
      await server.signIn();
      acceptOnly('access-3');
      final reply = Completer<http.Response>();
      server.routes[FakeServer.refresh] = (_) => reply.future;
      final old = server.api.get(_data);
      await settle();
      await session.changePassword(currentPassword: 'cu', newPassword: 'moi');
      reply.complete(errorResponse(401, 'INVALID_REFRESH_TOKEN'));
      expect(await old, {'token': 'access-3'});
      expect(session.status, SessionStatus.signedIn);
      expect(server.store.token, 'refresh-3');
    });
  });

  group('Đăng xuất', () {
    setUp(() => server.signIn());

    void expectLoggedOut() {
      expect(session.status, SessionStatus.signedOut);
      expect(session.endReason, SessionEndReason.loggedOut);
      expect(session.notice, isNull);
      expect(session.user, isNull);
      expect(session.accessToken, isNull);
      expect(server.store.token, isNull);
    }

    test('Gửi refresh token rồi xoá mọi thứ', () async {
      final epoch = session.epoch;
      await session.logout();
      expectLoggedOut();
      expect(session.epoch, greaterThan(epoch));
      expect(bodyOf(server.to(FakeServer.logout).single), {
        'refreshToken': 'refresh-1',
      });
    });

    test('API lỗi vẫn đăng xuất trên máy', () async {
      server.routes[FakeServer.logout] = (_) => _offline();
      await session.logout();
      expectLoggedOut();
    });

    test('Access token hết hạn: tự làm mới rồi gửi lại', () async {
      server.routes[FakeServer.logout] = (r) => bearerOf(r) == 'access-2'
          ? http.Response('', 204)
          : _unauthenticated();
      await session.logout();
      expectLoggedOut();
      expect(server.to(FakeServer.logout), hasLength(2));
    });

    test(
      'Phiên đã chết sẵn: vẫn là tự đăng xuất, không báo hết phiên',
      () async {
        server.routes[FakeServer.logout] = (_) => _unauthenticated();
        server.routes[FakeServer.refresh] = (_) => _unauthenticated();
        await session.logout();
        expectLoggedOut();
      },
    );

    test('A10: response của người trước về sau đăng xuất bị bỏ', () async {
      final reply = Completer<http.Response>();
      server.routes[_data] = (_) => reply.future;
      final old = expectLater(
        server.api.get(_data),
        _throwsCode('SESSION_CHANGED'),
      );
      await session.logout();
      server.routes[FakeServer.login] = (_) => jsonResponse(tokensJson(7));
      server.routes[FakeServer.me] = (_) =>
          jsonResponse(meJson(id: 2, username: 'nguoi.khac'));
      await server.signIn(username: 'nguoi.khac');
      reply.complete(jsonResponse({'du_lieu': 'người trước'}));
      await old;
      expect(session.user?.id, 2);
    });

    test('Làm mới về sau đăng xuất không để token sót lại', () async {
      acceptOnly('access-2');
      final reply = Completer<http.Response>();
      server.routes[FakeServer.refresh] = (_) => reply.future;
      final old = expectLater(
        server.api.get(_data),
        _throwsCode('SESSION_CHANGED'),
      );
      await settle();
      await session.logout();
      reply.complete(jsonResponse(tokensJson(2)));
      await old;
      expectLoggedOut();
    });

    test('Đăng xuất khi đang ghi token mới: token đó bị xoá', () async {
      acceptOnly('access-2');
      final gate = server.store.writeGate = Completer<void>();
      final old = expectLater(
        server.api.get(_data),
        _throwsCode('SESSION_CHANGED'),
      );
      await settle();
      final loggedOut = session.logout();
      await settle();
      gate.complete();
      await loggedOut;
      await old;
      expectLoggedOut();
      expect(server.store.log.last, 'clear');
    });

    test('A10: làm mới cũ không ghi đè, không xoá token người mới', () async {
      final replies = [
        jsonResponse(tokensJson(2)),
        errorResponse(401, 'INVALID_REFRESH_TOKEN'),
      ];
      for (final late in replies) {
        use(FakeServer());
        await server.signIn();
        acceptOnly('access-2');
        final reply = Completer<http.Response>();
        server.routes[FakeServer.refresh] = (_) => reply.future;
        final old = expectLater(
          server.api.get(_data),
          _throwsCode('SESSION_CHANGED'),
        );
        await settle();
        await session.logout();
        server.routes[FakeServer.login] = (_) => jsonResponse(tokensJson(7));
        await server.signIn(username: 'nguoi.khac');
        reply.complete(late);
        await old;
        await settle();
        expect(session.status, SessionStatus.signedIn);
        expect(session.accessToken, 'access-7');
        expect(server.store.token, 'refresh-7');
      }
    });

    test('Sau dispose không báo nữa nhưng vẫn lưu token đã đổi', () async {
      acceptOnly('access-2');
      final result = server.api.get(_data);
      session.dispose();
      await result;
      expect(server.store.token, 'refresh-2');
    });
  });

  testWidgets('API đăng xuất treo: 5 giây sau vẫn đăng xuất', (tester) async {
    // Tạo trong vùng giờ giả của testWidgets, nếu không future sẽ không chạy
    use(FakeServer());
    await server.signIn();
    final hang = Completer<http.Response>();
    server.routes[FakeServer.logout] = (_) => hang.future;
    var done = false;
    unawaited(session.logout().then((_) => done = true));
    await tester.pump(const Duration(milliseconds: 4900));
    expect(done, isFalse);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(done, isTrue);
    expect(session.status, SessionStatus.signedOut);
    expect(session.endReason, SessionEndReason.loggedOut);
    expect(server.store.token, isNull);
    hang.complete(http.Response('', 204));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('Phiên kết thúc giữa lúc ghi kho: token ghi muộn bị xoá', (
    tester,
  ) async {
    use(FakeServer());
    await server.signIn();
    acceptOnly('access-2');
    final gate = server.store.writeGate = Completer<void>();
    final old = expectLater(
      server.api.get(_data),
      _throwsCode('SESSION_CHANGED'),
    );
    await tester.pump();
    expect(server.to(FakeServer.refresh), hasLength(1));
    final loggedOut = session.logout();
    // Kho bận nên bước gọi API hết 5 giây, phiên kết thúc khi lệnh ghi còn treo
    await tester.pump(const Duration(seconds: 6));
    expect(session.status, SessionStatus.signedOut);
    expect(server.store.token, 'refresh-1');
    gate.complete();
    await tester.pump();
    await loggedOut;
    await old;
    expect(server.store.log, ['write:refresh-1', 'write:refresh-2', 'clear']);
    expect(server.store.token, isNull);
    expect(session.accessToken, isNull);
    await tester.pump(const Duration(seconds: 20));
  });
}
