import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';

import '../../features/payments/bill_test_support.dart';
import '../support/fake_server.dart';

class _FakeSession implements SessionTokens {
  @override
  String? accessToken = 'cu';
  @override
  int epoch = 0;
  int refreshCalls = 0;
  int passwordChangeCalls = 0;
  FutureOr<String?> Function()? onRefresh;

  @override
  Future<String?> refreshAccessToken({required String? rejected}) async {
    refreshCalls++;
    final next = await (onRefresh?.call() ?? 'moi');
    accessToken = next;
    return next;
  }

  @override
  void onPasswordChangeRequired() => passwordChangeCalls++;
}

Matcher throwsCode(String code, [int? status]) => throwsA(
  isA<ApiException>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.status, 'status', status ?? anything),
);

void main() {
  late _FakeSession session;
  late List<http.Request> requests;

  setUp(() {
    session = _FakeSession();
    requests = [];
  });

  ApiClient client(
    Handler handler, {
    String base = 'https://api.example.test',
    Duration timeout = const Duration(seconds: 20),
  }) => ApiClient(
    baseUrl: Uri.parse(base),
    timeout: timeout,
    httpClient: MockClient((request) async {
      requests.add(request);
      return handler(request);
    }),
  )..attachSession(session);

  test('Gửi token, JSON UTF-8, không theo chuyển hướng', () async {
    final api = client(
      (_) => jsonResponse({'ten': 'Hạ Long'}),
      base: 'https://api.example.test/goc/',
    );
    expect(await api.post('/api/x', body: {'a': 'ữ'}), {'ten': 'Hạ Long'});
    final request = requests.single;
    expect(request.url.toString(), 'https://api.example.test/goc/api/x');
    expect(bearerOf(request), 'cu');
    expect(request.headers['Content-Type'], startsWith('application/json'));
    expect(bodyOf(request), {'a': 'ữ'});
    expect(request.followRedirects, isFalse);
  });

  group('Tải file lên', () {
    test('một phần file, nguyên byte, tên đặt sẵn, có token', () async {
      final api = client((_) => jsonResponse({'id': 'b1'}, status: 201));
      final bytes = Uint8List.fromList([for (var i = 0; i < 256; i++) i]);
      expect(
        await api.postFile('/api/f', bytes: bytes, contentType: 'image/png'),
        {'id': 'b1'},
      );
      final request = requests.single;
      expect(request.method, 'POST');
      expect(bearerOf(request), 'cu');
      final sent = readUpload(request);
      expect(sent.bytes, bytes);
      expect(sent.type, 'image/png');
      expect(request.followRedirects, isFalse);
    });

    test('401 thì làm mới rồi gửi lại đúng thân đó một lần', () async {
      final api = client(
        (r) => bearerOf(r) == 'moi'
            ? jsonResponse({'id': 'b1'})
            : errorResponse(401, 'UNAUTHENTICATED'),
      );
      await api.postFile('/api/f', bytes: jpeg(1), contentType: 'image/jpeg');
      expect(requests, hasLength(2));
      expect(requests.first.bodyBytes, requests.last.bodyBytes);
      expect(
        requests.first.headers['Content-Type'],
        requests.last.headers['Content-Type'],
      );
    });

    test('đổi phiên khi đang tải thì bỏ câu trả lời', () async {
      final api = client((_) {
        session.epoch++;
        return jsonResponse({'id': 'b1'});
      });
      await expectLater(
        api.postFile('/api/f', bytes: jpeg(1), contentType: 'image/jpeg'),
        throwsA(isA<ApiException>()),
      );
    });

    test('413 của Nginx không có mã vẫn giữ mã trạng thái', () async {
      final api = client((_) => http.Response('<html>', 413));
      await expectLater(
        api.postFile('/api/f', bytes: jpeg(1), contentType: 'image/jpeg'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 413)),
      );
    });
  });

  test('Chuyển hướng là lỗi, không đi theo', () async {
    final api = client(
      (_) => http.Response(
        '',
        302,
        headers: {'location': 'https://khac.example.test'},
      ),
    );
    await expectLater(api.get('/api/x'), throwsCode('UNKNOWN', 302));
    expect(requests, hasLength(1));
  });

  test('204 trả null', () async {
    final api = client((_) => http.Response('', 204));
    expect(await api.post('/api/x'), isNull);
  });

  test('authenticated=false: không gửi token, 401 không làm mới', () async {
    final api = client((_) => errorResponse(401, 'INVALID_CREDENTIALS'));
    await expectLater(
      api.post('/api/x', authenticated: false),
      throwsCode('INVALID_CREDENTIALS', 401),
    );
    expect(bearerOf(requests.single), isNull);
    expect(session.refreshCalls, 0);
  });

  test('401 lần hai không lặp', () async {
    final api = client((_) => errorResponse(401, 'UNAUTHENTICATED'));
    await expectLater(api.get('/api/x'), throwsCode('UNAUTHENTICATED', 401));
    expect(requests.map(bearerOf), ['cu', 'moi']);
    expect(session.refreshCalls, 1);
  });

  test('Phiên chết khi làm mới: SESSION_CHANGED, không gửi lại', () async {
    session.onRefresh = () {
      session.epoch++;
      return null;
    };
    final api = client((_) => errorResponse(401, 'UNAUTHENTICATED'));
    await expectLater(api.get('/api/x'), throwsCode('SESSION_CHANGED'));
    expect(requests, hasLength(1));
  });

  test('Phiên đổi trước khi gửi lại thì không gửi bằng token mới', () async {
    session.onRefresh = () {
      session.epoch++;
      return 'token-nguoi-khac';
    };
    final api = client((_) => errorResponse(401, 'UNAUTHENTICATED'));
    await expectLater(api.get('/api/x'), throwsCode('SESSION_CHANGED'));
    expect(requests, hasLength(1));
  });

  test('Response và lỗi về sau khi phiên đổi đều bị bỏ', () async {
    final replies = <Handler>[
      (_) => jsonResponse({'du_lieu': 'cũ'}),
      (_) => errorResponse(403, 'PASSWORD_CHANGE_REQUIRED'),
      (_) => throw const SocketException('mất mạng'),
    ];
    for (final reply in replies) {
      final gate = Completer<void>();
      final api = client((r) async {
        await gate.future;
        return reply(r);
      });
      final check = expectLater(
        api.get('/api/x'),
        throwsCode('SESSION_CHANGED'),
      );
      session.epoch++;
      gate.complete();
      await check;
    }
    expect(session.passwordChangeCalls, 0);
  });

  test('A9: 403 PASSWORD_CHANGE_REQUIRED báo cho phiên rồi ném', () async {
    final api = client((_) => errorResponse(403, 'PASSWORD_CHANGE_REQUIRED'));
    await expectLater(
      api.get('/api/x'),
      throwsCode('PASSWORD_CHANGE_REQUIRED', 403),
    );
    expect(session.passwordChangeCalls, 1);
  });

  test('A9: 403 cũ về sau khi đã có token mới thì không báo', () async {
    final api = client((_) {
      session.accessToken = 'sau-doi-mat-khau';
      return errorResponse(403, 'PASSWORD_CHANGE_REQUIRED');
    });
    await expectLater(api.get('/api/x'), throwsA(isA<ApiException>()));
    expect(session.passwordChangeCalls, 0);
  });

  test('403 khác không báo đổi mật khẩu', () async {
    final api = client((_) => errorResponse(403, 'FORBIDDEN'));
    await expectLater(api.get('/api/x'), throwsCode('FORBIDDEN', 403));
    expect(session.passwordChangeCalls, 0);
    expect(session.refreshCalls, 0);
  });

  test('A3: 429 mang số giây ở Retry-After', () async {
    final api = client(
      (_) => jsonResponse(
        {'code': 'TOO_MANY_ATTEMPTS', 'message': 'Thử lại sau.'},
        status: 429,
        headers: {'retry-after': '60'},
      ),
    );
    await expectLater(
      api.post('/api/x', authenticated: false),
      throwsA(
        isA<ApiException>().having((e) => e.retryAfterSeconds, 'giây', 60),
      ),
    );
  });

  test('Thân hỏng: 200 là BAD_RESPONSE, 502 HTML là UNKNOWN', () async {
    for (final bytes in [
      '{"a":'.codeUnits,
      [0xff, 0xfe],
    ]) {
      final api = client((_) => http.Response.bytes(bytes, 200));
      await expectLater(api.get('/api/x'), throwsCode('BAD_RESPONSE', 200));
    }
    final api = client((_) => http.Response('<html>', 502));
    await expectLater(api.get('/api/x'), throwsCode('UNKNOWN', 502));
  });

  test('Mất mạng: NETWORK_ERROR, không tự gửi lại', () async {
    for (final error in [
      const SocketException('x'),
      http.ClientException('x'),
      const HandshakeException('x'),
    ]) {
      requests.clear();
      final api = client((_) => throw error);
      await expectLater(api.get('/api/x'), throwsCode('NETWORK_ERROR', 0));
      expect(requests, hasLength(1));
    }
  });

  test('Quá giờ: NETWORK_ERROR và huỷ yêu cầu', () async {
    http.AbortableRequest? sent;
    final api = ApiClient(
      baseUrl: Uri.parse('https://api.example.test'),
      timeout: const Duration(milliseconds: 20),
      httpClient: MockClient.streaming((request, _) {
        sent = request as http.AbortableRequest;
        return Completer<http.StreamedResponse>().future;
      }),
    );
    await expectLater(api.get('/api/x'), throwsCode('NETWORK_ERROR', 0));
    await expectLater(sent!.abortTrigger, completes);
  });

  test('Quá giờ khi đang nhận thân cũng là NETWORK_ERROR', () async {
    final body = StreamController<List<int>>();
    addTearDown(body.close);
    final api = ApiClient(
      baseUrl: Uri.parse('https://api.example.test'),
      timeout: const Duration(milliseconds: 20),
      httpClient: MockClient.streaming(
        (_, _) async => http.StreamedResponse(body.stream, 200),
      ),
    );
    await expectLater(api.get('/api/x'), throwsCode('NETWORK_ERROR', 0));
  });

  group('put', () {
    const key = 'khoa-mau-0001';
    const body = {'status': 'CLEAN'};

    Future<Object?> put(ApiClient api) =>
        api.put('/api/x', body: body, idempotencyKey: key);

    void expectSent(http.Request request) {
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/x');
      expect(request.headers['Idempotency-Key'], key);
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(request.body, '{"status":"CLEAN"}');
    }

    test('Gửi token, thân và Idempotency-Key', () async {
      final api = client((_) => jsonResponse({'ok': true}));
      expect(await put(api), {'ok': true});
      expect(bearerOf(requests.single), 'cu');
      expectSent(requests.single);
    });

    test('get và post không có Idempotency-Key', () async {
      final api = client((_) => jsonResponse({}));
      await api.get('/api/x');
      await api.post('/api/x', body: body);
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.headers.containsKey('Idempotency-Key'), isFalse);
      }
    });

    test('C20: 401 thì làm mới, gửi lại một lần cùng khoá, thân', () async {
      final api = client(
        (r) => bearerOf(r) == 'cu'
            ? errorResponse(401, 'UNAUTHENTICATED')
            : jsonResponse({'ok': true}),
      );
      expect(await put(api), {'ok': true});
      expect(requests.map(bearerOf), ['cu', 'moi']);
      requests.forEach(expectSent);
      expect(session.refreshCalls, 1);
    });

    test('C20: 401 lần hai không lặp', () async {
      final api = client((_) => errorResponse(401, 'UNAUTHENTICATED'));
      await expectLater(put(api), throwsCode('UNAUTHENTICATED', 401));
      expect(requests, hasLength(2));
      expect(session.refreshCalls, 1);
    });

    test('C20: lần gửi lại sau 401 mất mạng thì không gửi thêm', () async {
      final api = client(
        (r) => bearerOf(r) == 'cu'
            ? errorResponse(401, 'UNAUTHENTICATED')
            : throw const SocketException('x'),
      );
      await expectLater(put(api), throwsCode('NETWORK_ERROR', 0));
      expect(requests, hasLength(2));
    });

    test('Phiên đổi người khi làm mới: không gửi lại lệnh ghi', () async {
      session.onRefresh = () {
        session.epoch++;
        return 'token-nguoi-khac';
      };
      final api = client((_) => errorResponse(401, 'UNAUTHENTICATED'));
      await expectLater(put(api), throwsCode('SESSION_CHANGED'));
      expect(requests, hasLength(1));
    });

    test('C18: mất mạng, quá giờ không tự gửi lại', () async {
      final offline = client((_) => throw const SocketException('x'));
      await expectLater(put(offline), throwsCode('NETWORK_ERROR', 0));
      expect(requests, hasLength(1));

      requests.clear();
      final slow = client(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(put(slow), throwsCode('NETWORK_ERROR', 0));
      expect(requests, hasLength(1));
    });

    test('C23, C24: lỗi máy chủ không tự gửi lại', () async {
      for (final (status, code) in [
        (503, 'BUSY'),
        (500, 'INTERNAL_ERROR'),
        (409, 'IN_PROGRESS'),
        (422, 'IDEMPOTENCY_KEY_REUSED'),
        (403, 'FORBIDDEN'),
        (404, 'NOT_FOUND'),
      ]) {
        requests.clear();
        final api = client((_) => errorResponse(status, code));
        await expectLater(put(api), throwsCode(code, status));
        expect(requests, hasLength(1), reason: code);
      }
      expect(session.refreshCalls, 0);
    });

    test(
      'D20: có tham số thì lần gửi lại sau 401 giữ nguyên địa chỉ',
      () async {
        final api = client(
          (r) => bearerOf(r) == 'cu'
              ? errorResponse(401, 'UNAUTHENTICATED')
              : jsonResponse({}),
        );
        await api.put(
          '/api/x',
          query: {'type': 'STAYOVER', 'date': '2026-12-23'},
          body: body,
          idempotencyKey: key,
        );
        expect(requests.map((r) => r.url.query), [
          'type=STAYOVER&date=2026-12-23',
          'type=STAYOVER&date=2026-12-23',
        ]);
        requests.forEach(expectSent);
      },
    );
  });

  group('getImage', () {
    test('F004 H2: gửi token, 401 thì làm mới rồi tải lại một lần', () async {
      final api = client(
        (r) => bearerOf(r) == 'cu'
            ? errorResponse(401, 'UNAUTHENTICATED')
            : http.Response.bytes([0, 255], 200),
      );
      expect(await api.getImage('/api/anh'), [0, 255]);
      expect(requests.map(bearerOf), ['cu', 'moi']);
      expect(requests.last.headers['Accept'], 'image/*');
    });

    test('F004 H2: đổi phiên trong lúc tải thì bỏ ảnh', () async {
      final api = client((_) {
        session.epoch++;
        return http.Response.bytes([1], 200);
      });
      await expectLater(
        api.getImage('/api/anh'),
        throwsCode('SESSION_CHANGED', 0),
      );
    });
  });

  group('delete', () {
    const key = 'khoa-mau-0001';

    Future<Object?> delete(ApiClient api) =>
        api.delete('/api/x', idempotencyKey: key);

    test(
      'D20: có khoá, không thân; 401 thì gửi lại một lần cùng khoá',
      () async {
        final api = client(
          (r) => bearerOf(r) == 'cu'
              ? errorResponse(401, 'UNAUTHENTICATED')
              : jsonResponse({'ok': true}),
        );
        expect(await delete(api), {'ok': true});
        expect(requests.map(bearerOf), ['cu', 'moi']);
        for (final request in requests) {
          expect(request.method, 'DELETE');
          expect(request.url.toString(), 'https://api.example.test/api/x');
          expect(request.headers['Idempotency-Key'], key);
          expect(request.body, isEmpty);
        }
      },
    );

    test('tham số trên đường dẫn được mã hoá đủ', () async {
      const reason = 'Nhầm & thừa 50% #2 a+b=c?/đ';
      final api = client((_) => jsonResponse({'ok': true}));
      await api.delete(
        '/api/x',
        query: {'reason': reason},
        idempotencyKey: key,
      );
      final url = requests.single.url;
      expect(url.path, '/api/x');
      expect(url.queryParameters, {'reason': reason});
      expect(url.hasFragment, isFalse);
    });

    test('D18: mất mạng, lỗi máy chủ không tự gửi lại', () async {
      final offline = client((_) => throw const SocketException('x'));
      await expectLater(delete(offline), throwsCode('NETWORK_ERROR', 0));
      final busy = client((_) => errorResponse(503, 'BUSY'));
      await expectLater(delete(busy), throwsCode('BUSY', 503));
      expect(requests, hasLength(2));
    });
  });
}
