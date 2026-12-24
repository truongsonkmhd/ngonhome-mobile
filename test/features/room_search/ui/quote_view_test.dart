import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/room_search/data/quote.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_form.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_view.dart';

import '../../auth/ui/ui_test_support.dart';
import '../../checkout_schedule/ui/schedule_test_support.dart'
    show
        FakeScheduleRepository,
        bringToFront,
        facility,
        morning,
        sendToBackground,
        userWith;
import 'room_search_test_support.dart';

const _all = {viewBooking, viewMoney};
final _suggest = find.text('Gợi ý 2 căn để gửi khách');
final _quote301 = find.text('Báo giá phòng 301');
final _copy = find.text('Sao chép tin');

/// Vào thẳng kết quả có phòng 301.
Future<FakeRoomSearchRepository> _open(
  WidgetTester tester, {
  Set<String> permissions = _all,
  void Function(FakeRoomSearchRepository repo)? setUp,
}) async {
  final repo = FakeRoomSearchRepository()
    ..onSearch = (_) => [room('301', price: 900000)];
  setUp?.call(repo);
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: RoomSearchPanel(
          repository: repo,
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1)],
          user: userWith(permissions),
          memory: RoomSearchMemory()..save(1, filledForm, showingResults: true),
          now: () => morning,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Ghi lại mọi thứ app chép ra bộ nhớ tạm.
List<String> _recordCopies(WidgetTester tester, {bool Function()? fails}) {
  final copies = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      if (fails?.call() ?? false) throw PlatformException(code: 'loi');
      copies.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copies;
}

void main() {
  group('Báo giá,', () {
    testWidgets('H3: hiện nguyên văn, bấm mới sao chép', (tester) async {
      final copies = _recordCopies(tester);
      final repo = await _open(tester);
      expect(repo.quoteCalls, isEmpty);
      await _tap(tester, _quote301);
      expect(repo.quoteCalls, [(roomId: '301'.hashCode, payFull: false)]);
      expect(find.text(quoteOf().text), findsOneWidget);
      expect(find.text('300.000 đ'), findsOneWidget);
      expect(
        find.text('Tài khoản nhận: Tài khoản giả ca tối (đang là ca tối)'),
        findsOneWidget,
      );
      expect(copies, isEmpty);
      await _tap(tester, _copy);
      expect(copies, [quoteOf().text]);
      expect(find.text('Đã sao chép tin'), findsOneWidget);
      await _tap(tester, find.text('Sao chép chuỗi VietQR'));
      expect(copies.last, 'QR-GIA-300000');
      expect(find.text('Đã sao chép chuỗi VietQR'), findsOneWidget);
      expect(_copy, findsOneWidget);
    });

    testWidgets('H4: đổi sang cả tiền phòng thì khoá sao chép tới khi có tin '
        'mới', (tester) async {
      final copies = _recordCopies(tester);
      final gate = Completer<QuoteMessage>();
      final repo = await _open(
        tester,
        setUp: (repo) =>
            repo.onQuote = (full) => full ? gate.future : quoteOf(),
      );
      await _tap(tester, _quote301);
      await _tap(tester, _copy);
      copies.clear();
      await _tap(tester, find.byType(Switch));
      expect(repo.quoteCalls.last.payFull, isTrue);
      final updating = find.text('Đang cập nhật');
      expect(updating, findsOneWidget);
      await tester.tap(updating);
      await tester.tap(find.text('Sao chép chuỗi VietQR'));
      await tester.pumpAndSettle();
      expect(copies, isEmpty);

      gate.complete(quoteOf(payFull: true));
      await tester.pumpAndSettle();
      expect(find.text(quoteOf().text), findsNothing);
      await _tap(tester, _copy);
      expect(copies, [quoteOf(payFull: true).text]);
    });

    testWidgets('H4: đổi mà lỗi thì bỏ tin cũ, Thử lại giữ lựa chọn', (
      tester,
    ) async {
      var broken = true;
      final repo = await _open(
        tester,
        setUp: (repo) => repo.onQuote = (full) => full && broken
            ? throw const ApiException.network()
            : quoteOf(payFull: full),
      );
      await _tap(tester, _quote301);
      await _tap(tester, find.byType(Switch));
      expect(find.text(networkErrorMessage), findsOneWidget);
      expect(find.textContaining('Ngân Hàng Giả'), findsNothing);
      expect(_copy, findsNothing);
      broken = false;
      await _tap(tester, find.text('Thử lại'));
      expect(repo.quoteCalls.last.payFull, isTrue);
      expect(find.text(quoteOf(payFull: true).text), findsOneWidget);
    });

    testWidgets('H5: trở lại app thì lấy tin mới, vì tài khoản đổi theo ca', (
      tester,
    ) async {
      final repo = await _open(tester);
      await _tap(tester, _quote301);
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(repo.quoteCalls, hasLength(2));
    });

    for (final changed in [false, true]) {
      testWidgets('H5: tin hiện quá 1 phút thì lấy lại trước khi chép, '
          '${changed ? 'đổi thì chưa chép' : 'không đổi thì chép luôn'}', (
        tester,
      ) async {
        final copies = _recordCopies(tester);
        final repo = await _open(tester);
        await _tap(tester, _quote301);
        await tester.pump(const Duration(seconds: 61));
        expect(repo.quoteCalls, hasLength(1));
        if (changed) repo.onQuote = (_) => quoteOf(payFull: true);
        await _tap(tester, _copy);
        expect(repo.quoteCalls, hasLength(2));
        final notice = find.text('Báo giá vừa đổi, hãy xem lại rồi sao chép.');
        if (changed) {
          expect(copies, isEmpty);
          expect(notice, findsOneWidget);
          await _tap(tester, _copy);
          expect(copies, [quoteOf(payFull: true).text]);
          expect(notice, findsNothing);
        } else {
          expect(copies, [quoteOf().text]);
          expect(find.text('Đã sao chép tin'), findsOneWidget);
        }
        expect(repo.quoteCalls, hasLength(2));
      });
    }

    testWidgets('H6: chưa có QR thì hiện cảnh báo, không có nút đổi số tiền', (
      tester,
    ) async {
      await _open(
        tester,
        setUp: (repo) =>
            repo.onQuote = (_) =>
                quoteOf(withQr: false, warnings: ['Chưa tạo được QR']),
      );
      await _tap(tester, _quote301);
      expect(find.text('Chưa tạo được QR'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('VietQR'), findsNothing);
      expect(_copy, findsOneWidget);
    });

    testWidgets('H6: máy chủ không báo giá được thì hiện câu của máy chủ', (
      tester,
    ) async {
      await _open(
        tester,
        setUp: (repo) => repo.onQuote = (_) => throw const ApiException(
          status: 422,
          code: 'INVALID',
          message: 'Loại phòng chưa có bảng giá; cần chốt tay.',
        ),
      );
      await _tap(tester, _quote301);
      expect(
        find.text('Loại phòng chưa có bảng giá; cần chốt tay.'),
        findsOneWidget,
      );
      expect(_copy, findsNothing);
    });

    testWidgets('H3: máy không cho sao chép thì báo', (tester) async {
      _recordCopies(tester, fails: () => true);
      await _open(tester);
      await _tap(tester, _quote301);
      await _tap(tester, _copy);
      expect(
        find.text('Không sao chép được. Vui lòng thử lại.'),
        findsOneWidget,
      );
      expect(find.text('Đã sao chép tin'), findsNothing);
    });
  });

  group('Gợi ý,', () {
    testWidgets('H7: bấm mới tải; hai căn có lý do, giá, ảnh, báo giá', (
      tester,
    ) async {
      final repo = await _open(
        tester,
        setUp: (repo) => repo.onSuggest = () => [
          suggestion('401', price: 700000, photoIds: ['a', 'b', 'c', 'd']),
          suggestion('402', dirty: true),
        ],
      );
      expect(repo.suggestQueries, isEmpty);
      await _tap(tester, _suggest);
      expect(repo.suggestQueries.single.checkInAt, checkIn);
      expect(find.text('Lý do chọn 401'), findsOneWidget);
      expect(find.text('700.000 đ'), findsOneWidget);
      expect(find.text('Chưa có giá'), findsOneWidget);
      expect(find.text('Phòng chưa có ảnh chuẩn.'), findsOneWidget);
      expect(repo.photoCalls, ['a', 'b', 'c']);
      expect(find.byType(Image), findsNWidgets(3));
      await _tap(tester, find.text('Báo giá phòng 401'));
      expect(repo.quoteCalls.single.roomId, '401'.hashCode);
    });

    testWidgets('H8: thiếu money.view: không giá, không lý do, không báo giá', (
      tester,
    ) async {
      final repo = await _open(
        tester,
        permissions: {viewBooking},
        setUp: (repo) =>
            repo.onSuggest = () => [suggestion('401', price: 700000)],
      );
      await _tap(tester, _suggest);
      expect(find.text('Phòng 401'), findsOneWidget);
      expect(find.textContaining('700'), findsNothing);
      expect(find.textContaining('Lý do'), findsNothing);
      expect(find.textContaining('Báo giá'), findsNothing);
      expect(repo.quoteCalls, isEmpty);
    });

    testWidgets('H9: tìm lại thì gợi ý tải lại, chỉ ảnh lỗi được tải lại', (
      tester,
    ) async {
      var broken = true;
      final repo = await _open(
        tester,
        setUp: (repo) => repo
          ..onSuggest = (() => [
            suggestion('401', photoIds: ['a', 'b']),
          ])
          ..onPhoto = (id) => id == 'b' && broken
              ? throw const ApiException.network()
              : tinyPng,
      );
      await _tap(tester, _suggest);
      final failed = find.bySemanticsLabel(
        'Ảnh 2 phòng 401: không tải được ảnh',
      );
      expect(failed, findsOneWidget);
      broken = false;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(repo.suggestQueries, hasLength(2));
      expect(repo.photoCalls, ['a', 'b', 'b']);
      expect(failed, findsNothing);
    });

    testWidgets('H9: byte không phải ảnh thì hiện ô lỗi, tải lại được; gỡ '
        'màn thì không giữ ảnh', (tester) async {
      imageCache.clear();
      final repo = await _open(
        tester,
        setUp: (repo) => repo
          ..onSuggest = (() => [
            suggestion('401', photoIds: ['a']),
          ])
          ..onPhoto = (_) => Uint8List.fromList([1, 2, 3]),
      );
      await _tap(tester, _suggest);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Ảnh 1 phòng 401: không tải được ảnh'),
        findsOneWidget,
      );
      repo.onPhoto = (_) => tinyPng;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(repo.photoCalls, ['a', 'a']);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Ảnh 1 phòng 401'), findsOneWidget);
      expect(imageCache.currentSize, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(imageCache.currentSize, 0);
      expect(imageCache.liveImageCount, 0);
    });

    testWidgets('H10: hết căn, lỗi rồi tải lại', (tester) async {
      final repo = await _open(
        tester,
        setUp: (repo) =>
            repo.onSuggest = () => throw const ApiException.network(),
      );
      await _tap(tester, _suggest);
      expect(find.text(networkErrorMessage), findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      repo.onSuggest = () => [];
      await _tap(tester, find.text('Tải lại gợi ý'));
      expect(
        find.text('Không còn căn trống trong khung giờ này.'),
        findsOneWidget,
      );
    });
  });

  group('H11: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    testWidgets('gợi ý và báo giá đủ chỗ', (tester) async {
      useSmallScreenLargeText(tester);
      await _open(
        tester,
        setUp: (repo) => repo
          ..onSuggest = (() => [
            suggestion(
              '401',
              dirty: true,
              price: 12345678,
              photoIds: ['a', 'b', 'c'],
            ),
          ])
          ..onQuote = (full) =>
              quoteOf(payFull: full, warnings: ['Một câu cảnh báo khá dài']),
      );
      await _tap(tester, _suggest);
      expectNoClippedText(tester);
      await _tap(tester, find.text('Báo giá phòng 401'));
      expectNoClippedText(tester);
      await tester.ensureVisible(find.text('Sao chép chuỗi VietQR'));
      await tester.pumpAndSettle();
      expectNoClippedText(tester);
    });
  });
}
