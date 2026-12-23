import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/features/auth/ui/change_password_page.dart';

import '../../../core/support/fake_server.dart';
import 'ui_test_support.dart';

const _temp = 'mat-khau-tam';
const _new = 'mat-khau-moi-1';
final _fields = find.byType(TextField);
final _submit = find.byType(FilledButton);

Future<FakeServer> _open(WidgetTester tester) async {
  final server = FakeServer();
  server.routes[FakeServer.me] = (_) => jsonResponse(meJson(mustChange: true));
  final done = server.signIn();
  await tester.pump();
  await done;
  expect(server.session.status, SessionStatus.mustChangePassword);
  await tester.pumpWidget(testApp(ChangePasswordPage(session: server.session)));
  return server;
}

Future<void> _send(
  WidgetTester tester, {
  String current = _temp,
  String next = _new,
  String? confirm,
}) async {
  await tester.enterText(_fields.at(0), current);
  await tester.enterText(_fields.at(1), next);
  await tester.enterText(_fields.at(2), confirm ?? next);
  await tester.ensureVisible(_submit);
  await tester.tap(_submit);
  await tester.pumpAndSettle();
}

/// Câu lỗi nằm dưới ô thứ [i].
String? _errorAt(WidgetTester tester, int i) =>
    tester.widget<TextField>(_fields.at(i)).decoration!.errorText;

void main() {
  testWidgets('A9: đổi xong thì vào được bằng token mới', (tester) async {
    final server = await _open(tester);
    final commits = recordAutofillCommits(tester);
    server.routes[FakeServer.me] = (_) => jsonResponse(meJson());
    await _send(tester);
    expect(bodyOf(server.to(FakeServer.changePassword).single), {
      'currentPassword': _temp,
      'newPassword': _new,
    });
    expect(server.session.status, SessionStatus.signedIn);
    expect(server.session.accessToken, 'access-3');
    expect(commits, [true]);
  });

  testWidgets('A9: kiểm ô như web', (tester) async {
    final server = await _open(tester);
    await _send(tester, current: '', next: 'ngan', confirm: 'khac');
    expect(_errorAt(tester, 0), 'Hãy nhập mật khẩu hiện tại');
    expect(_errorAt(tester, 1), 'Mật khẩu mới cần từ 10 ký tự trở lên');
    expect(_errorAt(tester, 2), 'Hai lần nhập mật khẩu mới chưa khớp');
    await _send(tester, current: 'a' * 201, next: 'b' * 65);
    expect(_errorAt(tester, 0), 'Mật khẩu tối đa 200 ký tự');
    expect(_errorAt(tester, 1), 'Mật khẩu mới tối đa 64 ký tự');
    expect(_errorAt(tester, 2), isNull);
    await _send(tester, next: _temp);
    expect(_errorAt(tester, 1), 'Mật khẩu mới phải khác mật khẩu hiện tại');
    expect(server.to(FakeServer.changePassword), isEmpty);
  });

  testWidgets('A9: lỗi máy chủ hiện đúng ô, còn lại hiện trên đầu', (
    tester,
  ) async {
    final server = await _open(tester);
    void answer(http.Response response) =>
        server.routes[FakeServer.changePassword] = (_) => response;

    answer(errorResponse(422, 'INVALID_CURRENT_PASSWORD', 'Sai mật khẩu.'));
    await _send(tester);
    expect(_errorAt(tester, 0), 'Sai mật khẩu.');
    expect(find.text('Sai mật khẩu.'), findsOneWidget);

    answer(errorResponse(422, 'WEAK_PASSWORD', 'Trùng tên đăng nhập.'));
    await _send(tester);
    expect(_errorAt(tester, 0), isNull);
    expect(_errorAt(tester, 1), 'Trùng tên đăng nhập.');

    answer(
      jsonResponse({
        'code': 'VALIDATION',
        'message': 'Dữ liệu chưa đúng.',
        'details': [
          {'field': 'newPassword', 'message': 'Mật khẩu chưa đạt.'},
        ],
      }, status: 400),
    );
    await _send(tester);
    expect(_errorAt(tester, 1), 'Mật khẩu chưa đạt.');
    expect(find.text('Dữ liệu chưa đúng.'), findsNothing);

    answer(errorResponse(422, 'INVALID', 'Không đổi được.'));
    await _send(tester);
    expect(_errorAt(tester, 1), isNull);
    expect(find.text('Không đổi được.'), findsOneWidget);
    expect(
      tester.widget<TextField>(_fields.at(1)).controller!.text,
      _new,
      reason: 'giữ nội dung đã nhập',
    );
  });

  testWidgets('A9: 429 khoá nút và đếm ngược', (tester) async {
    final server = await _open(tester);
    server.routes[FakeServer.changePassword] = (_) => jsonResponse({
      'code': 'TOO_MANY_ATTEMPTS',
      'message': 'Thử sai quá nhiều lần.',
      'details': {'retryAfterSeconds': 600},
    }, status: 429);
    await _send(tester);
    expect(find.textContaining('Thử lại sau'), findsOneWidget);
    expect(find.text('Thử sai quá nhiều lần.'), findsOneWidget);
    expect(tester.widget<FilledButton>(_submit).onPressed, isNull);
  });

  testWidgets('A9: chạm hai lần liền chỉ gửi một yêu cầu', (tester) async {
    final server = await _open(tester);
    final gate = Completer<http.Response>();
    server.routes[FakeServer.changePassword] = (_) => gate.future;
    await tester.enterText(_fields.at(0), _temp);
    await tester.enterText(_fields.at(1), _new);
    await tester.enterText(_fields.at(2), _new);
    await tester.ensureVisible(_submit);
    await tester.tap(_submit);
    await tester.tap(_submit);
    await tester.pump();
    expect(find.text('Đang lưu…'), findsOneWidget);
    gate.complete(jsonResponse(tokensJson(3)));
    await tester.pumpAndSettle();
    expect(server.to(FakeServer.changePassword), hasLength(1));
  });

  testWidgets('A9: Đăng xuất được, không lưu mật khẩu đang gõ dở', (
    tester,
  ) async {
    final server = await _open(tester);
    final commits = recordAutofillCommits(tester);
    await tester.enterText(_fields.at(1), _new);
    await tester.ensureVisible(find.text('Đăng xuất'));
    await tester.tap(find.text('Đăng xuất'));
    await tester.pumpAndSettle();
    expect(server.session.status, SessionStatus.signedOut);
    await tester.pumpWidget(const SizedBox());
    expect(commits, isNot(contains(true)));
  });

  testWidgets('A9: nút back không lọt vào màn nằm dưới', (tester) async {
    final server = await _open(tester);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      testApp(const Text('màn dưới'), navigatorKey: navigator),
    );
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ChangePasswordPage(session: server.session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChangePasswordPage), findsOneWidget);
  });

  testWidgets('B13: chữ 200% trên 360 dp không tràn, không cắt chữ', (
    tester,
  ) async {
    await tester.runAsync(loadRealFonts);
    useSmallScreenLargeText(tester);
    final semantics = tester.ensureSemantics();
    final server = await _open(tester);
    server.routes[FakeServer.changePassword] = (_) =>
        errorResponse(422, 'INVALID', 'Không đổi được mật khẩu. ' * 4);
    await _send(tester, current: '', next: 'ngan', confirm: 'khac');
    expectNoClippedText(tester);
    await _send(tester);
    expectNoClippedText(tester);
    await tester.ensureVisible(find.text('Đăng xuất'));
    await tester.pumpAndSettle();
    expectNoClippedText(tester);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });
}
