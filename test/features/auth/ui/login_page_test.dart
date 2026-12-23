import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/features/auth/ui/login_page.dart';
import 'package:ngonhome_mobile/features/auth/ui/retry_lock.dart';

import '../../../core/support/fake_server.dart';
import 'ui_test_support.dart';

const _wrong = 'Sai tên đăng nhập hoặc mật khẩu.';
final _fields = find.byType(TextField);
final _submit = find.byType(FilledButton);

Future<void> _open(
  WidgetTester tester,
  FakeServer server, [
  DateTime Function() now = DateTime.now,
]) => tester.pumpWidget(testApp(LoginPage(session: server.session, now: now)));

Future<void> _fill(
  WidgetTester tester, {
  String username = 'nhanvien.mau',
  String password = 'mat-khau-mau',
}) async {
  await tester.enterText(_fields.at(0), username);
  await tester.enterText(_fields.at(1), password);
}

String _textAt(WidgetTester tester, int i) =>
    tester.widget<TextField>(_fields.at(i)).controller!.text;

bool _enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_submit).onPressed != null;

void main() {
  testWidgets('A1: gửi tên đã bỏ khoảng trắng, mật khẩu giữ nguyên, '
      'mặc định không ghi nhớ', (tester) async {
    final server = FakeServer();
    final commits = recordAutofillCommits(tester);
    await _open(tester, server);
    await _fill(tester, username: '  nhanvien.mau ', password: ' mk mẫu ');
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(bodyOf(server.to(FakeServer.login).single), {
      'username': 'nhanvien.mau',
      'password': ' mk mẫu ',
      'rememberMe': false,
    });
    expect(server.session.status, SessionStatus.signedIn);
    expect(commits, [true]);
  });

  testWidgets('A1: tích Ghi nhớ đăng nhập thì gửi rememberMe', (tester) async {
    final server = FakeServer();
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(find.text('Ghi nhớ đăng nhập'));
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(bodyOf(server.to(FakeServer.login).single)['rememberMe'], isTrue);
  });

  testWidgets('A1: lưu token lỗi thì không coi là đã vào', (tester) async {
    final server = FakeServer()..store.writeError = Exception('kho hỏng');
    final commits = recordAutofillCommits(tester);
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text(sessionNotSavedNotice), findsOneWidget);
    expect(commits, isEmpty);
    expect(_enabled(tester), isTrue);
  });

  testWidgets('A2: sai mật khẩu hiện câu máy chủ, giữ nội dung đã nhập', (
    tester,
  ) async {
    final server = FakeServer();
    server.routes[FakeServer.login] = (_) =>
        errorResponse(401, 'INVALID_CREDENTIALS', _wrong);
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text(_wrong), findsOneWidget);
    expect(_textAt(tester, 0), 'nhanvien.mau');
    expect(_textAt(tester, 1), 'mat-khau-mau');
    expect(_enabled(tester), isTrue);
  });

  testWidgets('A2: mất mạng hiện câu lỗi, bấm lại được', (tester) async {
    final server = FakeServer();
    server.routes[FakeServer.login] = (_) =>
        throw const SocketException('mất mạng');
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text(networkErrorMessage), findsOneWidget);
    server.routes[FakeServer.login] = (_) => jsonResponse(tokensJson(1));
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text(networkErrorMessage), findsNothing);
    expect(server.session.status, SessionStatus.signedIn);
  });

  testWidgets('A3: 429 khoá nút, đếm theo mốc giờ, hết giờ bấm lại được', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 23, 3);
    final server = FakeServer();
    server.routes[FakeServer.login] = (_) => jsonResponse(
      {'code': 'TOO_MANY_ATTEMPTS', 'message': 'Thử sai quá nhiều lần.'},
      status: 429,
      headers: {'retry-after': '65'},
    );
    await _open(tester, server, () => now);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pump();
    await tester.pump();
    expect(find.text('Thử sai quá nhiều lần.'), findsOneWidget);
    expect(find.text('Thử lại sau 1 phút 05 giây'), findsOneWidget);
    expect(_enabled(tester), isFalse);

    // Phím Xong trên bàn phím cũng không gửi được
    await tester.showKeyboard(_fields.at(1));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(server.to(FakeServer.login), hasLength(1));

    // App ngủ 50 giây, đồng hồ đếm chỉ chạy một nhịp
    now = now.add(const Duration(seconds: 50));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Thử lại sau 15 giây'), findsOneWidget);

    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 1));
    expect(_enabled(tester), isTrue);
    expect(find.text('Thử sai quá nhiều lần.'), findsNothing);
    server.routes[FakeServer.login] = (_) => jsonResponse(tokensJson(1));
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(server.session.status, SessionStatus.signedIn);
  });

  testWidgets('A3: 429 không kèm số giây thì chờ 15 phút', (tester) async {
    final now = DateTime.utc(2026, 12, 23, 3);
    final server = FakeServer();
    server.routes[FakeServer.login] = (_) => errorResponse(429, 'TOO_MANY');
    await _open(tester, server, () => now);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pump();
    await tester.pump();
    expect(find.text('Thử lại sau 15 phút'), findsOneWidget);
  });

  testWidgets('A4: chạm hai lần liền chỉ gửi một yêu cầu', (tester) async {
    final server = FakeServer();
    final gate = Completer<http.Response>();
    server.routes[FakeServer.login] = (_) => gate.future;
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.tap(_submit);
    await tester.pump();
    expect(find.text('Đang đăng nhập…'), findsOneWidget);
    expect(_enabled(tester), isFalse);
    await tester.tap(_submit, warnIfMissed: false);
    gate.complete(jsonResponse(tokensJson(1)));
    await tester.pumpAndSettle();
    expect(server.to(FakeServer.login), hasLength(1));
  });

  testWidgets('A7: hiện câu hết phiên trên đầu', (tester) async {
    final server = FakeServer(storedToken: 'refresh-0');
    server.routes[FakeServer.refresh] = (_) =>
        errorResponse(401, 'UNAUTHENTICATED');
    final started = server.session.start();
    await tester.pump();
    await started;
    await _open(tester, server);
    expect(find.text(sessionExpiredNotice), findsOneWidget);
    server.routes[FakeServer.login] = (_) =>
        errorResponse(401, 'INVALID_CREDENTIALS', _wrong);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text(sessionExpiredNotice), findsNothing);
    expect(find.text(_wrong), findsOneWidget);
  });

  testWidgets('Phiên đổi giữa chừng thì không hiện lỗi SESSION_CHANGED', (
    tester,
  ) async {
    final server = FakeServer();
    final gate = Completer<http.Response>();
    server.routes[FakeServer.login] = (_) => gate.future;
    await _open(tester, server);
    await _fill(tester);
    await tester.tap(_submit);
    await tester.pump();
    final loggedOut = server.session.logout();
    await tester.pump();
    await loggedOut;
    gate.complete(jsonResponse(tokensJson(1)));
    await tester.pumpAndSettle();
    expect(server.session.status, SessionStatus.signedOut);
    expect(find.textContaining('Phiên đăng nhập đã thay đổi'), findsNothing);
    expect(_enabled(tester), isTrue);
  });

  testWidgets('Kiểm ô trước khi gửi, câu giống web', (tester) async {
    final server = FakeServer();
    await _open(tester, server);
    await _fill(tester, username: '   ', password: '');
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text('Hãy nhập tên đăng nhập'), findsOneWidget);
    expect(find.text('Hãy nhập mật khẩu'), findsOneWidget);
    await _fill(tester, username: 'a' * 101, password: 'b' * 201);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(find.text('Tên đăng nhập tối đa 100 ký tự'), findsOneWidget);
    expect(find.text('Mật khẩu tối đa 200 ký tự'), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('Ô nhập: tắt sửa chữ, gợi ý; nút hiện mật khẩu; có nhãn đọc', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, FakeServer());
    for (final field in tester.widgetList<TextField>(_fields)) {
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.textCapitalization, TextCapitalization.none);
    }
    bool obscured() => tester.widget<TextField>(_fields.at(1)).obscureText;
    expect(obscured(), isTrue);
    await tester.tap(find.byTooltip('Hiện mật khẩu'));
    await tester.pump();
    expect(obscured(), isFalse);
    expect(find.byTooltip('Ẩn mật khẩu'), findsOneWidget);
    for (final (i, label) in ['Tên đăng nhập', 'Mật khẩu'].indexed) {
      expect(
        tester.getSemantics(_fields.at(i)),
        isSemantics(label: label, isTextField: true),
      );
    }
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });

  testWidgets('B13: chữ 200% trên 360 dp không tràn, không cắt chữ', (
    tester,
  ) async {
    await tester.runAsync(loadRealFonts);
    useSmallScreenLargeText(tester);
    final server = FakeServer();
    server.routes[FakeServer.login] = (_) => jsonResponse(
      {
        'code': 'TOO_MANY_ATTEMPTS',
        'message': 'Bạn đã thử sai quá nhiều lần. ' * 3,
        'traceId': '0123456789abcdef0123456789abcdef',
      },
      status: 429,
      headers: {'retry-after': '899'},
    );
    await _open(tester, server);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expectNoClippedText(tester);
    await _fill(tester);
    await tester.ensureVisible(_submit);
    await tester.tap(_submit);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Thử lại sau 14 phút'), findsOneWidget);
    expectNoClippedText(tester);
  });

  test('formatWait giống web', () {
    expect(formatWait(9), '9 giây');
    expect(formatWait(120), '2 phút');
    expect(formatWait(65), '1 phút 05 giây');
  });
}
