import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/app/app.dart';
import 'package:ngonhome_mobile/app/dependencies.dart';
import 'package:ngonhome_mobile/app/feature_switches.dart';
import 'package:ngonhome_mobile/core/session/token_store.dart';
import 'package:ngonhome_mobile/features/payments/data/pending_payment_store.dart';

import '../features/payments/bill_test_support.dart' show FakeBillPicker;
import 'qa_server.dart';

/// Kho bảo mật giả: có độ trễ như kho thật, sống qua các lần mở app.
class QaTokenStore implements TokenStore {
  QaTokenStore([this.token]);

  String? token;
  final List<String> written = [];

  Future<void> _delay() =>
      Future<void>.delayed(const Duration(milliseconds: 3));

  @override
  Future<String?> readRefreshToken() async {
    await _delay();
    return token;
  }

  @override
  Future<void> writeRefreshToken(String value) async {
    await _delay();
    token = value;
    written.add(value);
  }

  @override
  Future<void> clear() async {
    await _delay();
    token = null;
  }
}

/// Kho dấu nhắc thu tiền giả, sống qua các lần mở app như [QaTokenStore].
class QaPendingPayments {
  /// Đúng chữ đang nằm trong máy.
  String? text;

  /// 'đọc', 'ghi', 'xoá', theo thứ tự app gọi.
  final List<String> ops = [];

  /// Tên việc ở [ops] đang lỗi, đang treo mãi.
  final Set<String> broken = {};
  final Set<String> stuck = {};

  Future<void> _do(String op) async {
    ops.add(op);
    await Future<void>.delayed(const Duration(milliseconds: 3));
    if (stuck.contains(op)) await Completer<void>().future;
    if (broken.contains(op)) throw StateError('kho lỗi');
  }

  /// Mỗi lần mở app một bản mới, chung chữ đã lưu.
  PendingPaymentStore open() => PendingPaymentStore(
    read: () async {
      await _do('đọc');
      return text;
    },
    write: (value) async {
      await _do(value == null ? 'xoá' : 'ghi');
      text = value;
    },
  );
}

/// Một lần chạy app thật nối vào [QaServer]. Tạo trong thân testWidgets.
class QaApp {
  /// Không truyền [takePayment] thì theo công tắc của bản phát hành.
  QaApp(
    this.tester,
    this.server, [
    QaTokenStore? store,
    bool takePayment = takePaymentEnabled,
    QaPendingPayments? pending,
    FakeBillPicker? picker,
  ]) : store = store ?? QaTokenStore(),
       picker = picker ?? FakeBillPicker() {
    dependencies = AppDependencies(
      apiBaseUrl: Uri.parse('https://qa.example.test'),
      httpClient: server,
      tokenStore: this.store,
      takePayment: takePayment,
      pendingPayments: pending?.open(),
      billPicker: this.picker,
    );
    addTearDown(dependencies.dispose);
  }

  /// Mở app khi [user] đã đăng nhập từ trước, chờ vào màn có thanh trên là
  /// [landing], mặc định là Lịch out.
  static Future<QaApp> signedIn(
    WidgetTester tester,
    QaServer server, {
    QaUser? user,
    Finder? landing,
    bool takePayment = takePaymentEnabled,
    QaPendingPayments? pending,
    FakeBillPicker? picker,
  }) async {
    final token = server.issueRefreshFor(user ?? server.users.first);
    final app = QaApp(
      tester,
      server,
      QaTokenStore(token),
      takePayment,
      pending,
      picker,
    );
    await app.open();
    expect(landing ?? scheduleBar, findsOneWidget);
    return app;
  }

  final WidgetTester tester;
  final QaServer server;
  final QaTokenStore store;

  /// Không truyền thì là bộ chọn giả không có ảnh nào.
  final FakeBillPicker picker;
  late final AppDependencies dependencies;

  Future<void> open() async {
    await tester.pumpWidget(
      NgonHomeApp(key: ObjectKey(dependencies), dependencies: dependencies),
    );
    await settle();
  }

  /// Đủ cho 401, làm mới, gửi lại và dựng màn; ngắn hơn hẳn chu kỳ 30 giây.
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> fillLogin(QaUser user) async {
    await tester.enterText(find.byType(TextField).at(0), user.username);
    await tester.enterText(find.byType(TextField).at(1), user.password);
  }

  Future<void> logIn(QaUser user) async {
    await fillLogin(user);
    await tester.tap(loginButton);
    await settle();
  }

  Future<void> tapLogout() async {
    await tester.tap(find.byTooltip('Tài khoản'));
    await settle();
    await tester.tap(find.text('Đăng xuất'));
    await tester.pump();
  }

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await settle();
  }

  void background() {
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void foreground() {
    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  /// Mọi chữ đang có trong cây widget, kể cả phần khuất.
  String get allText => [
    for (final w in tester.widgetList<RichText>(
      find.byType(RichText, skipOffstage: false),
    ))
      w.text.toPlainText(),
    for (final w in tester.widgetList<EditableText>(
      find.byType(EditableText, skipOffstage: false),
    ))
      w.controller.text,
  ].join('\n');

  /// Mọi chữ trình đọc màn hình đọc được. Cần ensureSemantics.
  String get allSemantics {
    final out = <String>[];
    bool visit(SemanticsNode node) {
      final d = node.getSemanticsData();
      out.addAll([d.label, d.value, d.hint, d.tooltip, d.identifier]);
      node.visitChildren(visit);
      return true;
    }

    visit(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return out.where((s) => s.isNotEmpty).join('\n');
  }

  /// Bất biến quan trọng nhất: không refresh token nào được gửi hai lần.
  void expectNoReuse() {
    expect(server.reusedRefreshTokens, 0, reason: 'gửi lại refresh token cũ');
    final sent = [
      for (final c in server.refreshes)
        if (c.status != null) c.body['refreshToken'],
    ];
    expect(sent.toSet(), hasLength(sent.length));
  }
}

final loginButton = find.widgetWithText(FilledButton, 'Đăng nhập');
final changeButton = find.widgetWithText(FilledButton, 'Đổi mật khẩu');
final scheduleBar = find.widgetWithText(AppBar, 'Lịch out');
final roomsBar = find.widgetWithText(AppBar, 'Dọn phòng');
const expiredText = 'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.';
const networkText =
    'Không kết nối được máy chủ. Hãy kiểm tra mạng rồi thử lại.';

/// Hôm nay theo giờ Việt Nam, tính riêng để không dựa vào mã app.
String todayInVietnam([int addDays = 0]) => DateTime.now()
    .toUtc()
    .add(Duration(hours: 7, days: addDays))
    .toIso8601String()
    .substring(0, 10);

/// testWidgets rồi gỡ app và cho mọi hẹn giờ của máy chủ giả chạy hết.
void qaTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
