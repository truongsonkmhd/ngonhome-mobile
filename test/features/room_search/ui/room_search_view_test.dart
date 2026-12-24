import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search.dart';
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
final _searchButton = find.widgetWithText(FilledButton, 'Tìm phòng trống');
final _pickButtons = find.text('Chọn ngày và giờ');

/// Mở màn với [form] đã nhập sẵn; [results] thì vào thẳng phần kết quả.
Future<FakeRoomSearchRepository> _open(
  WidgetTester tester, {
  Set<String> permissions = _all,
  RoomSearchForm? form,
  bool results = false,
  FutureOr<List<AvailableRoom>> Function(RoomSearchQuery query)? onSearch,
}) async {
  final repo = FakeRoomSearchRepository();
  if (onSearch != null) repo.onSearch = onSearch;
  final memory = RoomSearchMemory();
  if (form != null || results) {
    memory.save(1, form ?? filledForm, showingResults: results);
  }
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: RoomSearchPanel(
          repository: repo,
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1), facility(2)],
          user: userWith(permissions),
          memory: memory,
          now: () => morning,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('vừa có lệnh ghi thì kết quả đang xem tìm lại', (tester) async {
    final repo = await _open(tester, results: true);
    final before = repo.queries.length;
    orderWrites.changed();
    await tester.pumpAndSettle();
    expect(repo.queries, hasLength(before + 1));
  });

  testWidgets('đang nhập điều kiện thì lệnh ghi không làm app tìm', (
    tester,
  ) async {
    final repo = await _open(tester, form: filledForm);
    orderWrites.changed();
    await tester.pumpAndSettle();
    expect(repo.queries, isEmpty);
  });

  testWidgets('G14: chọn ngày rồi giờ, gợi ý 14:00 và 12:00 hôm sau', (
    tester,
  ) async {
    final repo = await _open(tester);
    await _tap(tester, _pickButtons.first);
    expect(find.text('Giờ nhận: chọn ngày'), findsOneWidget);
    await _tap(tester, find.text('OK'));
    expect(find.text('Giờ nhận: chọn giờ'), findsOneWidget);
    await _tap(tester, find.text('OK'));
    expect(find.text('23/12/2026 14:00'), findsOneWidget);
    expect(find.textContaining('Thời lượng'), findsNothing);

    await _tap(tester, _pickButtons);
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.text('OK'));
    expect(find.text('24/12/2026 12:00'), findsOneWidget);
    expect(find.text('Thời lượng: 22 giờ'), findsOneWidget);

    await _tap(tester, _searchButton);
    expect(repo.queries.single.checkInAt, checkIn);
    expect(repo.queries.single.checkOutAt, checkOut);
  });

  testWidgets('G14: gõ giờ dạng 24 giờ dù máy đặt 12 giờ', (tester) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = false;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await _open(tester);
    await _tap(tester, _pickButtons.first);
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.byIcon(Icons.keyboard_outlined));
    await tester.enterText(find.byType(TextField).first, '22');
    await tester.enterText(find.byType(TextField).last, '30');
    await _tap(tester, find.text('OK'));
    expect(find.text('23/12/2026 22:30'), findsOneWidget);
  });

  testWidgets('G14: bỏ dở ở bước ngày hay bước giờ thì giữ giá trị cũ', (
    tester,
  ) async {
    await _open(tester, form: filledForm);
    final field = find.text('23/12/2026 14:00');
    await _tap(tester, field);
    await _tap(tester, find.text('25'));
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.text('Huỷ').hitTestable());
    expect(field, findsOneWidget);
    await _tap(tester, field);
    await _tap(tester, find.text('Huỷ').hitTestable());
    expect(field, findsOneWidget);
  });

  testWidgets('G4: thiếu giờ thì báo tại ô, không gọi', (tester) async {
    final repo = await _open(tester);
    await _tap(tester, _searchButton);
    expect(find.text('Hãy chọn giờ nhận'), findsOneWidget);
    expect(find.text('Hãy chọn giờ trả'), findsOneWidget);
    expect(repo.queries, isEmpty);
  });

  testWidgets('số khách bấm được từ 1', (tester) async {
    final repo = await _open(tester, form: filledForm);
    await _tap(tester, find.byTooltip('Bớt khách'));
    final less = find.widgetWithIcon(IconButton, Icons.remove);
    expect(tester.widget<IconButton>(less).onPressed, isNull);
    await _tap(tester, find.byTooltip('Thêm khách'));
    await _tap(tester, find.byTooltip('Thêm khách'));
    await _tap(tester, _searchButton);
    expect(repo.queries.single.guestCount, 3);
  });

  testWidgets('G16: lọc cơ sở', (tester) async {
    final repo = await _open(tester, form: filledForm);
    await _tap(tester, find.text('Tất cả cơ sở'));
    await _tap(tester, find.text('Cơ sở Mẫu 2'));
    await _tap(tester, _searchButton);
    expect(repo.queries.single.facilityId, 2);
    expect(find.text('22 giờ · 2 khách · Cơ sở Mẫu 2'), findsOneWidget);
  });

  testWidgets('G5, G6: kết quả theo cơ sở, có giá', (tester) async {
    // Đủ cao để cả ba thẻ đều được dựng
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _open(
      tester,
      results: true,
      onSearch: (_) => [
        room('301', dirty: true, price: 550000),
        room('302', price: 1250000),
        room('303'),
      ],
    );
    expect(find.text('Nhận 23/12/2026 14:00'), findsOneWidget);
    expect(find.text('Trả 24/12/2026 12:00'), findsOneWidget);
    expect(find.text('22 giờ · 2 khách'), findsOneWidget);
    expect(
      find.text('3 phòng trống lúc 10:00, chưa giữ phòng'),
      findsOneWidget,
    );
    expect(find.text('Cơ sở Mẫu 1 · 3 phòng trống'), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Phòng 302'), lessThan(top('Phòng 303')));
    expect(top('Phòng 303'), lessThan(top('Phòng 301')));
    expect(find.text('Chưa dọn'), findsOneWidget);
    expect(find.text('Sạch'), findsNWidgets(2));
    expect(find.text('550.000 đ'), findsOneWidget);
    expect(find.text('1.250.000 đ'), findsOneWidget);
    expect(find.text('Chưa có giá'), findsOneWidget);
    expect(find.text('/ 22 giờ'), findsNWidgets(2));
    await tester.scrollUntilVisible(
      find.text('Cơ sở đã hết phòng: Cơ sở Mẫu 2'),
      200,
    );
  });

  testWidgets('G6: thiếu money.view thì không hiện giá, kể cả khi trả thừa', (
    tester,
  ) async {
    await _open(
      tester,
      permissions: {viewBooking},
      results: true,
      onSearch: (_) => [room('301', price: 550000), room('302')],
    );
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.textContaining('550'), findsNothing);
    expect(find.textContaining('/ 22 giờ'), findsNothing);
    expect(find.text('Chưa có giá'), findsNothing);
  });

  testWidgets('G9: hết phòng', (tester) async {
    await _open(tester, results: true, onSearch: (_) => []);
    expect(find.text('Hết phòng trong khung giờ này'), findsOneWidget);
  });

  testWidgets('G7: Đổi điều kiện về phần nhập, giữ giá trị', (tester) async {
    await _open(tester, results: true);
    await _tap(tester, find.text('Đổi điều kiện'));
    expect(find.text('Phòng 301'), findsNothing);
    expect(find.text('23/12/2026 14:00'), findsOneWidget);
    expect(_searchButton, findsOneWidget);
  });

  testWidgets('G8: lỗi có Thử lại; tải lại lỗi thì báo dữ liệu cũ', (
    tester,
  ) async {
    final repo = await _open(
      tester,
      results: true,
      onSearch: (_) => throw const ApiException.network(),
    );
    expect(find.text(networkErrorMessage), findsOneWidget);
    repo.onSearch = (_) => [room('301')];
    await _tap(tester, find.text('Thử lại'));
    expect(find.text('Phòng 301'), findsOneWidget);
    repo.onSearch = (_) => throw const ApiException.network();
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.text('Chưa cập nhật được, dữ liệu lúc 10:00'), findsOneWidget);
  });

  testWidgets('G12: app bị che rồi mở lại thì tìm lại', (tester) async {
    final repo = await _open(tester, results: true);
    sendToBackground(tester);
    bringToFront(tester);
    await tester.pumpAndSettle();
    expect(repo.queries, hasLength(2));
    // Không tự tải định kỳ
    await tester.pump(const Duration(minutes: 5));
    expect(repo.queries, hasLength(2));
  });

  testWidgets('G10: thiếu quyền thì báo', (tester) async {
    final repo = await _open(tester, permissions: {viewMoney}, results: true);
    expect(find.text('Tài khoản của bạn chưa được tìm phòng'), findsOneWidget);
    expect(repo.queries, isEmpty);
  });

  testWidgets('G13: trình đọc màn hình đọc đủ nhãn', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, form: filledForm);
    expect(find.bySemanticsLabel('Giờ nhận: 23/12/2026 14:00'), findsOneWidget);
    expect(find.bySemanticsLabel('2 khách'), findsOneWidget);
    await _tap(tester, _searchButton);
    final count = tester.getSemantics(
      find.text('1 phòng trống lúc 10:00, chưa giữ phòng'),
    );
    expect(count.flagsCollection.isLiveRegion, isTrue);
    expect(
      find.bySemanticsLabel(
        RegExp('Phòng 301[\\s\\S]*Sạch[\\s\\S]*Chưa có giá'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  group('G13: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    testWidgets('phần nhập và kết quả đủ chỗ', (tester) async {
      useSmallScreenLargeText(tester);
      await _open(
        tester,
        form: RoomSearchForm(checkIn: checkOut, checkOut: checkIn),
      );
      expectNoClippedText(tester);
      await tester.scrollUntilVisible(
        _searchButton,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expectNoClippedText(tester);

      await tester.pumpWidget(const SizedBox());
      await _open(
        tester,
        results: true,
        onSearch: (_) => [room('301', dirty: true, price: 12345678)],
      );
      expectNoClippedText(tester);
      await tester.scrollUntilVisible(find.text('12.345.678 đ'), 100);
      await tester.pumpAndSettle();
      expectNoClippedText(tester);
    });

    testWidgets('bảng chọn ngày, giờ không vỡ', (tester) async {
      useSmallScreenLargeText(tester);
      await _open(tester);
      await _tap(tester, _pickButtons.first);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('OK'));
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('OK'));
      expect(find.text('23/12/2026 14:00'), findsOneWidget);
    });
  });
}
