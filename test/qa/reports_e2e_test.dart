// QA F009: Báo cáo, chỉ xem. Máy chủ giả tính số từ đơn, sổ thu và dòng dịch vụ
// như ReportOverviewService, ReportService, ReportLedgerService và xét quyền như
// ReportController. Mã đơn, tên khách, số tiền đều là giả.
//
// App lấy giờ máy thật, nên dữ liệu của phần chạy cả app tính theo hôm nay. Ca
// nào cần giờ chính xác thì dựng riêng màn Báo cáo với đồng hồ đặt được, vẫn
// dùng phiên và tầng gọi mạng thật.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/reports/data/report.dart';
import 'package:ngonhome_mobile/features/reports/ui/reports_controller.dart';
import 'package:ngonhome_mobile/features/reports/ui/reports_page.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts, testApp;
import 'qa_app.dart';
import 'qa_server.dart';

const _create = 'booking.create';
const _base = {permShort, permFull, permBooking, _create, permClean, permDirty};

/// Chủ, thu ngân.
const _full = {..._base, permMoney, permReport};
const _noReport = {..._base, permMoney};
const _noMoney = {..._base, permReport};

/// Xem báo cáo và tiền nhưng không được xem đơn.
const _noOrders = {permShort, permMoney, permReport};

/// Quản lý nhóm dọn: xem việc của mọi người, không tạo đơn.
const _cleaningLead = {
  ...{permShort, permClean, permDirty, permAllTasks},
  ...{permBooking, permMoney, permReport},
};

const _overview = '/api/reports/overview';
const _collections = '/api/reports/collections';
const _occupancy = '/api/reports/occupancy';
const _debts = '/api/reports/debts';
const _me = '/api/auth/me';

const _paths = {
  'Tổng quan': _overview,
  'Doanh thu': _collections,
  'Công suất': _occupancy,
  'Công nợ': _debts,
};
const _periods = [
  ...['Hôm nay', 'Hôm qua', '7 ngày qua'],
  ...['30 ngày qua', 'Tháng này', 'Tháng trước'],
];
const _groups = {
  'Ngày': 'DAY',
  'Cơ sở': 'FACILITY',
  'Nguồn khách': 'SOURCE',
  'Phương thức': 'METHOD',
};

final _bar = find.widgetWithText(AppBar, 'Báo cáo');
final _moreBar = find.widgetWithText(AppBar, 'Thêm');
final _stale = find.textContaining('Chưa cập nhật được');
final _loading = find.bySemanticsLabel('Đang tải báo cáo');
final _retry = find.widgetWithText(OutlinedButton, 'Thử lại');
final _moreDebts = find.widgetWithText(OutlinedButton, 'Xem thêm đơn');
const _forbiddenText = 'Bạn không có quyền thực hiện thao tác này.';
const _badText = 'Máy chủ trả dữ liệu không đọc được. Vui lòng thử lại.';
const _onlyTotals = 'Tài khoản của bạn chưa được xem từng đơn.';

/// Giờ Việt Nam tháng 12/2026, `ddTHH:mm`.
DateTime _at(String stamp) => DateTime.parse('2026-12-$stamp:00+07:00');

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'thungan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Thu Ngân $id',
  permissions: {...permissions},
);

const _sources = [(1, 'Kênh Mẫu A'), (2, 'Kênh Mẫu B'), (3, 'Kênh Mẫu C')];
const _methods = [(1, 'Thẻ mẫu'), (2, 'Tiền mẫu'), (3, 'Ví mẫu')];

/// Dữ liệu tháng 12/2026 để tính tay. Lúc này là 10:00 ngày 23/12/2026.
QaServer _december({
  Set<String> permissions = _full,
}) => QaServer(users: [_user(1, permissions)])
  ..wallClock = (() => _at('23T10:00'))
  ..sources = _sources
  ..methods = _methods
  ..rooms = [
    QaRoom(1, '301', 'CLEAN'),
    QaRoom(2, '302', 'CLEAN'),
    QaRoom(3, '501', 'CLEAN', facilityId: 2),
  ]
  ..bookings = [
    // Ba đêm 20, 21, 22; tiền phòng không chia hết
    QaBooking(
      701,
      1,
      checkIn: _at('20T14:00'),
      checkOut: _at('23T12:00'),
      status: 'COMPLETED',
      roomCharge: 1000001,
      guestName: 'Khách Mẫu 701',
      lines: const [
        QaLine(1, 'Nước mẫu', 2, 100000, serviceDate: '2026-12-21'),
        QaLine(
          2,
          'Món đã xoá',
          1,
          99000,
          serviceDate: '2026-12-21',
          deleted: true,
        ),
      ],
      payments: [
        QaPayment(1, 500000, receivedAt: _at('19T10:00')),
        // Đúng 0 giờ Việt Nam ngày 23, UTC vẫn là ngày 22
        QaPayment(2, 700001, method: 2, receivedAt: _at('23T00:00')),
        QaPayment(3, 200000, method: 2, receivedAt: _at('22T23:59')),
        QaPayment(
          4,
          -200000,
          kind: 'REVERSAL',
          method: 2,
          reversesId: 3,
          receivedAt: _at('23T08:00'),
        ),
      ],
    ),
    // Đơn giờ vắt nửa đêm: trọn tiền vào ngày nhận
    QaBooking(
      702,
      2,
      checkIn: _at('22T22:00'),
      checkOut: _at('23T03:00'),
      status: 'COMPLETED',
      roomCharge: 300000,
      sourceId: 2,
      guestName: 'Khách Mẫu 702',
      lines: const [QaLine(3, 'Món mẫu', 1, 50000)],
      payments: [
        QaPayment(5, 400000, receivedAt: _at('22T22:00')),
        QaPayment(6, -50000, kind: 'REFUND', receivedAt: _at('23T03:00')),
      ],
    ),
    // Đã huỷ: không có tiền phòng, vẫn có tiền dịch vụ
    QaBooking(
      703,
      3,
      checkIn: _at('22T14:00'),
      checkOut: _at('23T12:00'),
      status: 'CANCELLED',
      roomCharge: 800000,
      sourceId: 2,
      balance: 870000,
      guestName: 'Khách Mẫu 703',
      lines: const [QaLine(4, 'Món mẫu', 1, 70000, serviceDate: '2026-12-22')],
      payments: [
        QaPayment(7, 100000, receivedAt: _at('22T10:00')),
        QaPayment(8, -100000, kind: 'REFUND', receivedAt: _at('22T11:00')),
      ],
    ),
    // Chưa xếp phòng: có doanh thu, không có giờ bán
    QaBooking(
      704,
      3,
      checkIn: _at('22T15:00'),
      checkOut: _at('24T11:20'),
      unassigned: true,
      roomCharge: 900000,
      sourceId: 3,
      balance: 800000,
      guestName: 'Khách Mẫu 704',
      payments: [QaPayment(9, 100000, method: 3, receivedAt: _at('22T09:00'))],
    ),
    QaBooking(
      705,
      3,
      checkIn: _at('22T16:00'),
      checkOut: _at('23T12:00'),
      status: 'NO_SHOW',
      roomCharge: 500000,
      balance: 500000,
      guestName: 'Khách Mẫu 705',
    ),
    // Cùng thứ tuần trước
    QaBooking(
      706,
      3,
      checkIn: _at('15T14:00'),
      checkOut: _at('16T12:00'),
      status: 'COMPLETED',
      roomCharge: 600000,
      guestName: 'Khách Mẫu 706',
    ),
    QaBooking(
      707,
      2,
      checkIn: _at('23T04:00'),
      checkOut: _at('23T09:00'),
      status: 'IN_STAY',
      roomCharge: 120000,
      balance: 120000,
      guestName: 'Khách Mẫu 707',
    ),
    // Thu thừa thì không phải nợ
    QaBooking(
      708,
      1,
      checkIn: _at('23T13:00'),
      checkOut: _at('23T15:00'),
      roomCharge: 100000,
      balance: -10000,
      guestName: 'Khách Mẫu 708',
    ),
  ];

/// 00:00 giờ Việt Nam của ngày cách hôm nay [days] ngày.
DateTime _dayStart(int days) => qaDayStart(todayInVietnam(days));

/// Khoảng 150 đơn ngẫu nhiên từ 70 ngày trước tới 5 ngày sau hôm nay.
QaServer _random({
  int seed = 1,
  Set<String> permissions = _full,
  List<QaUser> others = const [],
}) {
  final random = Random(seed);
  final server = QaServer(users: [_user(1, permissions), ...others])
    ..sources = _sources
    ..methods = _methods
    ..facilities = [
      QaServer.facility(1, 'Cơ sở Mẫu Một'),
      QaServer.facility(2, 'Cơ sở Mẫu Hai'),
      QaServer.facility(3, 'Cơ sở Mẫu Ba', active: false),
    ]
    ..rooms = [
      for (var i = 1; i <= 7; i++)
        QaRoom(
          i,
          '${i}01',
          'CLEAN',
          facilityId: i <= 4
              ? 1
              : i <= 6
              ? 2
              : 3,
          salesSuspended: i == 2,
        ),
    ];
  var payment = 0;
  for (var i = 0; i < 150; i++) {
    // Dồn về gần đây để kỳ ngắn cũng có số
    final day = i.isEven ? random.nextInt(9) - 6 : random.nextInt(76) - 70;
    final from = _dayStart(day).add(Duration(minutes: random.nextInt(24 * 60)));
    final to = from.add(Duration(minutes: 60 + random.nextInt(5 * 24 * 60)));
    final charge = 100000 + random.nextInt(3000000);
    final lines = [
      for (var l = 0; l < random.nextInt(3); l++)
        QaLine(
          i * 10 + l,
          'Món mẫu',
          1 + random.nextInt(3),
          10000 + random.nextInt(90000),
          serviceDate: qaDay(from.add(Duration(days: random.nextInt(3)))),
          deleted: random.nextInt(5) == 0,
        ),
    ];
    final service = lines
        .where((l) => !l.deleted)
        .fold(0, (sum, l) => sum + l.quantity * l.unitPrice);
    var paid = 0;
    final payments = <QaPayment>[];
    for (var p = 0; p < random.nextInt(4); p++) {
      final amount = 50000 + random.nextInt(900000);
      final at = from.add(Duration(minutes: random.nextInt(4000) - 2000));
      final method = 1 + random.nextInt(3);
      final id = ++payment;
      payments.add(QaPayment(id, amount, method: method, receivedAt: at));
      if (random.nextInt(5) == 0) {
        payments.add(
          QaPayment(
            ++payment,
            -amount,
            kind: 'REVERSAL',
            reversesId: id,
            method: method,
            receivedAt: at.add(Duration(minutes: random.nextInt(3000))),
          ),
        );
      } else if (random.nextInt(5) == 0) {
        payments.add(
          QaPayment(
            ++payment,
            -30000,
            kind: 'REFUND',
            method: method,
            receivedAt: at.add(Duration(minutes: random.nextInt(3000))),
          ),
        );
        paid += amount - 30000;
      } else {
        paid += amount;
      }
    }
    server.bookings.add(
      QaBooking(
        2000 + i,
        1 + random.nextInt(7),
        checkIn: from,
        checkOut: to,
        status: const [
          ...['NEW', 'IN_STAY', 'COMPLETED', 'COMPLETED'],
          ...['CANCELLED', 'NO_SHOW'],
        ][random.nextInt(6)],
        sourceId: 1 + random.nextInt(3),
        unassigned: random.nextInt(12) == 0,
        roomCharge: charge,
        lines: lines,
        payments: payments,
        // Sổ trống thì máy chủ giả tự hiểu đã thu phần chênh
        balance: charge + service - paid,
        guestName: 'Khách Mẫu ${2000 + i}',
      ),
    );
  }
  return server;
}

// ------------------------------------------------------- Chữ phải hiện
// Viết riêng theo web, không dùng hàm định dạng của app.

String _thousands(int n) {
  final digits = '${n.abs()}';
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return '$out';
}

String _dong(Object? n) => '${_thousands(n! as int)} đ';

/// Số nhân 10, giữ hoặc bỏ phần lẻ bằng 0.
String _tenth(int n, {bool keep = false}) => n % 10 == 0 && !keep
    ? _thousands(n ~/ 10)
    : '${_thousands(n ~/ 10)},${n % 10}';
int _times10(Object? n) => ((n! as num) * 10).round();
String _percent(Object? n) => '${_tenth(_times10(n), keep: true)}%';
String _hours(Object? n) => _tenth(_times10(n));

int _floorDiv(int a, int b) => (a - a % b) ~/ b;

/// `delta` của web, Math.round là nửa thì lên.
String _change(Object? current, Object? previous, {bool points = false}) {
  final int tenth;
  if (points) {
    tenth = _times10(current) - _times10(previous);
  } else {
    final (now, before) = (current! as int, previous! as int);
    if (before == 0) return 'Kỳ trước chưa có số';
    tenth = _floorDiv(2000 * (now - before) + before, 2 * before);
  }
  if (tenth == 0) return 'Không đổi so với kỳ trước';
  return '${tenth > 0 ? 'Tăng' : 'Giảm'} ${_tenth(tenth.abs())}'
      '${points ? ' điểm %' : '%'} so với kỳ trước';
}

String _dmy(Object? iso) => (iso! as String).split('-').reversed.join('/');
String _dates(Object? from, Object? to) =>
    from == to ? _dmy(from) : '${_dmy(from)} đến ${_dmy(to)}';
String _stamp(Object? instant) {
  final v = DateTime.parse(instant! as String)
      .add(const Duration(hours: 7))
      .toIso8601String();
  return '${v.substring(11, 16)} ${_dmy(v.substring(0, 10))}';
}

typedef _Json = Map<String, Object?>;
List<_Json> _list(Object? value) => (value! as List).cast<_Json>();

/// Mọi thẻ phải hiện của báo cáo [path], từ trên xuống, theo câu trả lời [json].
List<List<String>> _expected(
  String path,
  _Json json, {
  int shown = 20,
  bool orders = true,
}) {
  switch (path) {
    case _overview:
      final now = json['current']! as _Json;
      final before = json['previous']! as _Json;
      List<String> money(String label, String key) => [
        label,
        _dong(now[key]),
        _change(now[key], before[key]),
      ];
      List<List<String>> shares(Object? value) {
        final rows = _list(value);
        final total = rows.fold(0, (sum, r) => sum + (r['revenue']! as int));
        return [
          for (final r in rows)
            if (r['revenue']! as int case final revenue)
              [
                r['name']! as String,
                _dong(revenue),
                '${_tenth((2000 * revenue + total) ~/ (2 * total), keep: true)}'
                    '%, ${_thousands(r['orderCount']! as int)} đơn',
              ],
        ];
      }

      return [
        money('Tổng doanh thu', 'revenue'),
        money('Doanh thu phòng', 'roomRevenue'),
        money('Doanh thu dịch vụ', 'serviceRevenue'),
        [
          'Tỷ lệ lấp đầy',
          _percent(now['occupancyRate']),
          _change(now['occupancyRate'], before['occupancyRate'], points: true),
        ],
        [
          'Số lượng đặt phòng',
          _thousands(now['orderCount']! as int),
          _change(now['orderCount'], before['orderCount']),
        ],
        money('Giá trung bình/đêm', 'avgPerNight'),
        money('Doanh thu/phòng/ngày', 'revenuePerRoomDay'),
        ...shares(json['bySource']),
        ...shares(json['byFacility']),
      ];
    case _collections:
      final total = json['total']! as _Json;
      return [
        ['Thực thu', _dong(total['net'])],
        ['Đã thu', _dong(total['received'])],
        ['Đã hoàn cọc', _dong(total['refunded'])],
        ['Đã đảo', _dong(total['reversed'])],
        ['Số lần thu', _thousands(total['paymentCount']! as int)],
        for (final r in _list(json['rows']))
          [
            r['label']! as String,
            _dong(r['net']),
            '${r['paymentCount']} lần thu',
            if (r['refunded'] != 0 || r['reversed'] != 0) ...[
              'Đã thu ${_dong(r['received'])}',
              if (r['refunded'] != 0) 'Đã hoàn cọc ${_dong(r['refunded'])}',
              if (r['reversed'] != 0) 'Đã đảo ${_dong(r['reversed'])}',
            ],
          ],
      ];
    case _occupancy:
      final total = json['total']! as _Json;
      return [
        ['Công suất chung', _percent(total['rate'])],
        ['Giờ đã bán', _hours(total['soldHours'])],
        ['Giờ có thể bán', _thousands(total['availableHours']! as int)],
        ['Số phòng', '${total['roomCount']}'],
        for (final f in _list(json['facilities']))
          [
            f['facilityName']! as String,
            _percent(f['rate']),
            '${f['roomCount']} phòng, bán ${_hours(f['soldHours'])} trên '
                '${_thousands(f['availableHours']! as int)} giờ',
          ],
        for (final r in _list(json['rooms']))
          [
            'Phòng ${r['roomCode']}',
            _percent(r['rate']),
            '${r['orderCount']} đơn, bán ${_hours(r['soldHours'])} giờ',
          ],
      ];
    default:
      final totals = json['totals']! as _Json;
      return [
        ['Dư nợ', _dong(totals['balance'])],
        ['Số đơn còn nợ', _thousands(totals['count']! as int)],
        ['Tổng phải thu', _dong(totals['orderTotal'])],
        ['Đã thanh toán', _dong(totals['paid'])],
        if (orders)
          for (final r in _list(json['rows']).take(shown))
            [
              'Đơn ${r['orderCode']}',
              const {
                'NEW': 'Mới',
                'IN_STAY': 'Đang lưu trú',
                'COMPLETED': 'Hoàn thành',
              }[r['status']]!,
              r['guestName']! as String,
              'Phòng ${r['roomCode']} · ${r['facilityName']}',
              'Nhận ${_stamp(r['checkInAt'])}',
              'Trả ${_stamp(r['checkOutAt'])}',
              'Phải thu ${_dong(r['orderTotal'])}',
              'Đã thanh toán ${_dong(r['paid'])}',
              'Dư nợ: ${_dong(r['balance'])}',
            ],
      ];
  }
}

/// Khoảng ngày của một kỳ khi hôm nay là [today], tính trên chữ.
(String, String) _range(String period, String today) {
  String ago(int days) =>
      qaDay(qaDayStart(today).subtract(Duration(days: days)));
  final first = '${today.substring(0, 8)}01';
  final lastBefore = qaDay(qaDayStart(first).subtract(const Duration(days: 1)));
  return switch (period) {
    'Hôm nay' => (today, today),
    'Hôm qua' => (ago(1), ago(1)),
    '7 ngày qua' => (ago(6), today),
    '30 ngày qua' => (ago(29), today),
    'Tháng này' => (first, today),
    _ => ('${lastBefore.substring(0, 8)}01', lastBefore),
  };
}

// ------------------------------------------------------------ Thao tác

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

/// Vào Báo cáo từ thanh dưới hoặc từ Thêm.
Future<void> _go(QaApp app) async {
  if (_bar.evaluate().isEmpty) {
    if (_tab('Báo cáo').evaluate().isNotEmpty) {
      await app.tap(_tab('Báo cáo'));
    } else {
      await app.tap(_tab('Thêm'));
      await app.tap(find.widgetWithText(ListTile, 'Báo cáo'));
    }
  }
  expect(_bar, findsOneWidget);
}

/// Cả app thật, giờ máy thật. Màn đủ cao để mọi thẻ đều được dựng.
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, {
  Finder? landing,
  Size size = const Size(800, 9000),
}) async {
  _screen(tester, size);
  final app = await QaApp.signedIn(tester, server, landing: landing);
  await _go(app);
  return app;
}

/// Riêng màn Báo cáo với đồng hồ [now].
Future<QaApp> _openAt(
  WidgetTester tester,
  QaServer server,
  DateTime Function() now,
) async {
  _screen(tester, const Size(800, 9000));
  final app = await QaApp.signedIn(tester, server);
  final d = app.dependencies;
  await tester.pumpWidget(
    testApp(
      ReportsPage(
        session: d.session,
        repository: d.reports,
        schedules: d.checkoutSchedules,
        memory: d.reportFilterMemory,
        now: now,
        onOpenOrder: (_, _) {},
      ),
    ),
  );
  await app.settle();
  return app;
}

Finder _chip(String label) => find.widgetWithText(ChoiceChip, label);

bool _selected(WidgetTester tester, String label) =>
    tester.widget<ChoiceChip>(_chip(label)).selected;

/// Chạm mà không chờ.
Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _choose(QaApp app, String label) async {
  await _press(app.tester, _chip(label));
  await app.settle();
}

Future<void> _pickFacility(QaApp app, String from, String to) async {
  await _press(app.tester, find.widgetWithText(OutlinedButton, from));
  await app.settle();
  await app.tap(find.widgetWithText(ListTile, to));
}

/// Chữ trong từng thẻ đang hiện, từ trên xuống.
List<List<String>> _cards(WidgetTester tester) => [
  for (final card in find.byType(Card).evaluate())
    [
      for (final t in tester.widgetList<Text>(
        find.descendant(
          of: find.byElementPredicate((e) => e == card),
          matching: find.byType(Text),
        ),
      ))
        t.data!,
    ],
];

List<String> _card(WidgetTester tester, String title) =>
    _cards(tester).singleWhere((c) => c.first == title);

/// Trả lời của máy chủ cho đúng câu hỏi [call], tính lại lúc này.
_Json _answer(QaServer server, QaCall call, [Set<String> permissions = _full]) {
  final (status, json) = server.act(
    _user(99, permissions),
    call.method,
    call.path,
    query: call.query,
  );
  expect(status, 200);
  return json! as _Json;
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

Future<void> _resume(QaApp app) async {
  _reopen(app);
  await app.settle();
}

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

Future<void> _link(QaApp app, String path) async {
  await app.tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': path}),
    ),
    (_) {},
  );
  await app.settle();
}

/// Giữ câu trả lời kế tiếp của [path], các lần sau vẫn về ngay.
Completer<void> _holdNext(QaServer server, String path) {
  final gate = Completer<void>();
  var held = false;
  final others = server.holdReply;
  server.holdReply = (c) {
    if (held || c.path != path) return others?.call(c);
    held = true;
    return gate;
  };
  return gate;
}

final List<Pattern> _guestSigns = [
  RegExp(r'Khách Mẫu \d'),
  RegExp(r'Đơn \d'),
  RegExp(r'Phòng \d'),
];
final List<Pattern> _moneySigns = [
  RegExp(r'\d\s*(đ|đồng)(?!\p{L})', unicode: true),
  RegExp('Tổng doanh thu|Thực thu|Dư nợ|Doanh thu|Công nợ'),
];

/// Trên màn và với trình đọc màn hình đều không có [secrets].
void _expectHidden(QaApp app, List<Pattern> secrets) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final secret in secrets) {
      expect(text, isNot(contains(secret)));
    }
  }
}

/// Ngoài đăng nhập, app chỉ được đọc.
void _expectReadOnly(QaServer server) {
  final business = server.calls.where(
    (c) => !c.path.startsWith('/api/auth/app/'),
  );
  expect(business.map((c) => c.method).toSet(), {'GET'});
  expect(business.map((c) => c.key), everyElement(isNull));
  expect(business.map((c) => c.raw), everyElement(isEmpty));
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật, số tính tay:', () {
    late QaServer server;
    setUp(() => server = _december());

    (int, _Json) ask(
      String path,
      String from,
      String to, [
      Map<String, String> more = const {},
    ]) {
      final (status, json) = server.act(
        server.users.first,
        'GET',
        path,
        query: {'from': '2026-12-$from', 'to': '2026-12-$to', ...more},
      );
      return (status, json! as _Json);
    }

    test('tổng quan một ngày, so cùng thứ tuần trước', () {
      final (_, r) = ask(_overview, '22', '22', {'compare': 'WEEK'});
      expect(
        (r['previousFrom'], r['previousTo']),
        ('2026-12-15', '2026-12-15'),
      );
      // 333.333 + 300.000 + 450.000, dịch vụ 70.000 của đơn đã huỷ
      expect(r['current'], {
        'revenue': 1153333,
        'roomRevenue': 1083333,
        'serviceRevenue': 70000,
        'orderCount': 2,
        'cancelledCount': 2,
        'cancelRate': 50.0,
        'soldHours': 26.0,
        'availableHours': 72,
        'occupancyRate': 36.1,
        'avgPerOrder': 541667,
        'revenuePerRoomDay': 361111,
        'nightsSold': 3,
        'avgPerNight': 361111,
      });
      expect((r['previous']! as Map)['revenue'], 600000);
      expect((r['previous']! as Map)['occupancyRate'], 13.9);
      expect(
        [for (final s in _list(r['bySource'])) s.values.toList()],
        [
          [3, 'Kênh Mẫu C', 450000, 1],
          [2, 'Kênh Mẫu B', 370000, 1],
          [1, 'Kênh Mẫu A', 333333, 0],
        ],
      );
      expect(
        [for (final s in _list(r['byFacility'])) s.values.toList()],
        [
          [1, 'Cơ sở Mẫu Một', 633333, 1],
          [2, 'Cơ sở Mẫu Hai', 520000, 1],
        ],
      );
    });

    test('tổng quan nhiều ngày: phần lẻ dồn vào đêm đầu, cộng đủ tiền', () {
      final (_, r) = ask(_overview, '20', '23');
      expect(
        (r['previousFrom'], r['previousTo']),
        ('2026-12-16', '2026-12-19'),
      );
      final now = r['current']! as Map;
      expect(now['roomRevenue'], 2420001);
      expect(now['serviceRevenue'], 320000);
      expect((now['soldHours'], now['occupancyRate']), (82.0, 28.5));
      expect(_list(r['days']).first['revenue'], 333335);
      expect(
        _list(r['days']).fold(0, (sum, d) => sum + (d['revenue']! as int)),
        now['revenue'],
      );
      final (_, one) = ask(_overview, '20', '23', {'facilityId': '2'});
      expect((one['current']! as Map)['revenue'], 970000);
    });

    test('doanh thu theo ngày nhận tiền; hoàn, đảo tách riêng', () {
      List<Object?> row(_Json r) => r.values.skip(1).toList();
      final (_, days) = ask(_collections, '22', '23');
      expect(
        [for (final r in _list(days['rows'])) row(r)],
        [
          ['22/12/2026', 800000, 100000, 0, 700000, 4],
          ['23/12/2026', 700001, 50000, 200000, 450001, 1],
        ],
      );
      expect(row(days['total']! as _Json), [
        ...['Tổng', 1500001, 150000, 200000, 1150001, 5],
      ]);
      final (_, methods) = ask(_collections, '22', '23', {'groupBy': 'METHOD'});
      expect(
        [for (final r in _list(methods['rows'])) row(r)],
        [
          ['Thẻ mẫu', 500000, 150000, 0, 350000, 2],
          ['Tiền mẫu', 900001, 0, 200000, 700001, 2],
          ['Ví mẫu', 100000, 0, 0, 100000, 1],
        ],
      );
    });

    test('công suất: làm tròn từng phòng rồi cộng, lệch với tổng quan', () {
      final (_, r) = ask(_occupancy, '22', '22');
      expect(
        [
          for (final room in _list(r['rooms']))
            [
              room['roomCode'],
              room['soldHours'],
              room['rate'],
              room['orderCount'],
            ],
        ],
        [
          ['301', 24.0, 100.0, 1],
          ['302', 2.0, 8.3, 1],
          ['501', 0.0, 0.0, 0],
        ],
      );
      expect((r['total']! as Map)['rate'], 36.1);
      server.bookings = [
        for (var i = 1; i <= 3; i++)
          QaBooking(i, i, checkIn: _at('22T10:00'), checkOut: _at('22T10:20')),
      ];
      final (_, rooms) = ask(_occupancy, '22', '22');
      expect((rooms['total']! as Map)['soldHours'], 0.9);
      final (_, all) = ask(_overview, '22', '22');
      expect((all['current']! as Map)['soldHours'], 1.0);
    });

    test('công nợ theo ngày trả, bỏ đơn huỷ, thu thừa; trần danh sách', () {
      List<Object?> codes(_Json r) => [
        for (final o in _list(r['rows'])) o['orderCode'],
      ];
      final (_, r) = ask(_debts, '23', '24', {'dateType': 'CHECK_OUT'});
      expect(codes(r), ['707', '704']);
      expect(r['totals'], {
        'count': 2,
        'orderTotal': 1020000,
        'paid': 100000,
        'balance': 920000,
      });
      final (_, arrivals) = ask(_debts, '22', '22', {'dateType': 'CHECK_IN'});
      expect(codes(arrivals), ['704']);
      server.debtLimit = 1;
      final (_, cut) = ask(_debts, '23', '24');
      expect(codes(cut), ['707']);
      expect(cut['truncated'], isTrue);
      expect((cut['totals']! as Map)['count'], 2);
    });

    test('quyền như ReportController; khoảng ngày sai là 400', () {
      void expectStatus(Set<String> permissions, List<int> expected) {
        server.users.first.permissions = {...permissions};
        expect(
          [for (final path in _paths.values) ask(path, '22', '22').$1],
          expected,
          reason: '$permissions',
        );
      }

      expectStatus(_full, [200, 200, 200, 200]);
      expectStatus(_noReport, [403, 403, 403, 403]);
      expectStatus(_noMoney, [403, 403, 200, 403]);
      // Gọi thẳng thì quản lý nhóm dọn vẫn qua, đơn nợ có cả tên khách
      expectStatus(_cleaningLead, [200, 200, 200, 200]);
      expectStatus(_noOrders, [200, 200, 200, 200]);
      expect('${ask(_debts, '23', '24')}', contains('Khách Mẫu 707'));
      expect(ask(_overview, '23', '22').$1, 400);
      expect(ask(_overview, '31', '32').$1, 400);
      expect(ask(_overview, '22', '22', {'facilityId': '0'}).$1, 400);
    });
  });

  group('Số trên màn:', () {
    qaTest('mọi báo cáo, kỳ, cơ sở, nhóm: đúng tham số, đúng từng thẻ, mỗi '
        'lần chọn một lần gọi, chỉ GET', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      final today = todayInVietnam();
      var facility = 'Tất cả cơ sở';
      final groups = _groups.keys.toList();
      var turn = 0, cards = 0;
      for (final (name, id) in [
        ('Tất cả cơ sở', null),
        ('Cơ sở Mẫu Một', '1'),
        ('Cơ sở Mẫu Hai', '2'),
      ]) {
        if (name != facility) await _pickFacility(app, facility, name);
        facility = name;
        for (final period in _periods) {
          await _choose(app, period);
          final (from, to) = _range(period, today);
          for (final MapEntry(key: section, value: path) in _paths.entries) {
            final reason = '$section, $period, $name';
            await _choose(app, section);
            final group = groups[turn++ % 4];
            if (path == _collections) {
              await _choose(app, groups[(turn + 1) % 4]);
              final before = server.reports.length;
              await _choose(app, group);
              expect(server.reports, hasLength(before + 1), reason: reason);
            }
            final call = server.reports.last;
            expect(call.path, path, reason: reason);
            expect(call.query, {
              'from': from,
              'to': to,
              'facilityId': ?id,
              if (path == _overview)
                'compare': from == to && period.startsWith('Hôm')
                    ? 'WEEK'
                    : 'PREVIOUS',
              if (path == _collections) 'groupBy': _groups[group],
              if (path == _debts) 'dateType': 'CHECK_OUT',
            }, reason: reason);
            final json = _answer(server, call);
            final shown = _cards(tester);
            expect(shown, _expected(path, json), reason: reason);
            cards += shown.length;
            expect(find.text(_dates(from, to)), findsOneWidget, reason: reason);
            if (path == _overview) {
              expect(
                find.text(
                  'Kỳ so sánh: '
                  '${_dates(json['previousFrom'], json['previousTo'])}',
                ),
                findsOneWidget,
                reason: reason,
              );
            }
            // Chọn lại đúng mục đang mở thì không gọi thêm
            final count = server.reports.length;
            await _choose(app, section);
            expect(server.reports, hasLength(count), reason: reason);
          }
        }
      }
      expect(cards, greaterThan(500));
      _expectReadOnly(server);
      app.expectNoReuse();
    });

    qaTest('hôm qua 22/12/2026, số tính tay', (tester) async {
      final app = await _openAt(tester, _december(), () => _at('23T10:00'));
      await _choose(app, 'Hôm qua');
      expect(_cards(tester), [
        ['Tổng doanh thu', '1.153.333 đ', 'Tăng 92,2% so với kỳ trước'],
        ['Doanh thu phòng', '1.083.333 đ', 'Tăng 80,6% so với kỳ trước'],
        ['Doanh thu dịch vụ', '70.000 đ', 'Kỳ trước chưa có số'],
        ['Tỷ lệ lấp đầy', '36,1%', 'Tăng 22,2 điểm % so với kỳ trước'],
        ['Số lượng đặt phòng', '2', 'Tăng 100% so với kỳ trước'],
        ['Giá trung bình/đêm', '361.111 đ', 'Giảm 39,8% so với kỳ trước'],
        ['Doanh thu/phòng/ngày', '361.111 đ', 'Tăng 80,6% so với kỳ trước'],
        ['Kênh Mẫu C', '450.000 đ', '39,0%, 1 đơn'],
        ['Kênh Mẫu B', '370.000 đ', '32,1%, 1 đơn'],
        ['Kênh Mẫu A', '333.333 đ', '28,9%, 0 đơn'],
        ['Cơ sở Mẫu Một', '633.333 đ', '54,9%, 1 đơn'],
        ['Cơ sở Mẫu Hai', '520.000 đ', '45,1%, 1 đơn'],
      ]);
      expect(find.text('Kỳ so sánh: 15/12/2026'), findsOneWidget);
      await _choose(app, 'Hôm nay');
      await _choose(app, 'Doanh thu');
      expect(_cards(tester), [
        ['Thực thu', '450.001 đ'],
        ['Đã thu', '700.001 đ'],
        ['Đã hoàn cọc', '50.000 đ'],
        ['Đã đảo', '200.000 đ'],
        ['Số lần thu', '1'],
        [
          ...['23/12/2026', '450.001 đ', '1 lần thu', 'Đã thu 700.001 đ'],
          ...['Đã hoàn cọc 50.000 đ', 'Đã đảo 200.000 đ'],
        ],
      ]);
      await _choose(app, 'Công nợ');
      expect(_card(tester, 'Đơn 707'), [
        ...['Đơn 707', 'Đang lưu trú', 'Khách Mẫu 707'],
        ...['Phòng 302 · Cơ sở Mẫu Một', 'Nhận 04:00 23/12/2026'],
        ...['Trả 09:00 23/12/2026', 'Phải thu 120.000 đ'],
        ...['Đã thanh toán 0 đ', 'Dư nợ: 120.000 đ'],
      ]);
      expect(find.textContaining('Khách Mẫu'), findsOneWidget);
    });

    qaTest('thực thu âm, ngày chỉ có đảo: hiện dấu trừ', (tester) async {
      final server = _december();
      server.bookings = [
        QaBooking(
          1,
          1,
          checkIn: _at('20T14:00'),
          checkOut: _at('21T12:00'),
          status: 'COMPLETED',
          balance: 1000000,
          payments: [
            QaPayment(1, 1500000, receivedAt: _at('20T10:00')),
            QaPayment(
              2,
              -1500000,
              kind: 'REVERSAL',
              reversesId: 1,
              receivedAt: _at('23T09:00'),
            ),
          ],
        ),
      ];
      final app = await _openAt(tester, server, () => _at('23T10:00'));
      await _choose(app, 'Hôm nay');
      await _choose(app, 'Doanh thu');
      expect(_card(tester, 'Thực thu'), ['Thực thu', '-1.500.000 đ']);
      expect(_card(tester, '23/12/2026'), [
        ...['23/12/2026', '-1.500.000 đ', '0 lần thu'],
        ...['Đã thu 0 đ', 'Đã đảo 1.500.000 đ'],
      ]);
    });

    qaTest('chưa có gì: nói rõ, không để trống hay NaN', (tester) async {
      final server = _december()..bookings = [];
      final app = await _openAt(tester, server, () => _at('23T10:00'));
      expect(_card(tester, 'Tỷ lệ lấp đầy'), [
        ...['Tỷ lệ lấp đầy', '0,0%', 'Không đổi so với kỳ trước'],
      ]);
      expect(
        find.text('Chưa có doanh thu trong khoảng này.'),
        findsNWidgets(2),
      );
      await _choose(app, 'Doanh thu');
      expect(find.text('Không có khoản thu nào'), findsOneWidget);
      await _choose(app, 'Công nợ');
      expect(find.text('Không có đơn nào còn nợ'), findsOneWidget);
      expect(_moreDebts, findsNothing);
      server.rooms = [];
      await _choose(app, 'Công suất');
      expect(find.text('Chưa có phòng nào'), findsOneWidget);
      expect(app.allText, isNot(contains(RegExp('NaN|Infinity|null'))));
    });

    qaTest('công nợ hơn 20 đơn và quá trần: hiện dần, tổng vẫn đủ, bấm mở đúng '
        'đơn, Back về đúng chỗ', (tester) async {
      final server = _random()..debtLimit = 45;
      server.bookings = [
        for (var i = 0; i < 50; i++)
          QaBooking(
            3000 + i,
            1 + i % 6,
            checkIn: _dayStart(-1).add(Duration(minutes: i)),
            checkOut: _dayStart(-1).add(Duration(minutes: 90 + i)),
            status: 'COMPLETED',
            balance: 1000 + i,
            guestName: 'Khách Mẫu ${3000 + i}',
          ),
      ];
      final app = await _open(tester, server, size: const Size(800, 20000));
      await _choose(app, '7 ngày qua');
      await _choose(app, 'Công nợ');
      final json = _answer(server, server.reports.last);
      expect(_card(tester, 'Dư nợ'), ['Dư nợ', '51.225 đ']);
      expect(_card(tester, 'Số đơn còn nợ'), ['Số đơn còn nợ', '50']);
      for (final shown in [20, 40, 45]) {
        expect(_cards(tester), _expected(_debts, json, shown: shown));
        if (shown < 45) await app.tap(_moreDebts);
      }
      expect(_moreDebts, findsNothing);
      expect(find.textContaining('chỉ có 45 đơn đầu'), findsOneWidget);
      // Xem thêm không gọi máy chủ
      expect(server.reports.where((c) => c.path == _debts), hasLength(1));

      await app.tap(find.text('Đơn 3044'));
      expect(find.widgetWithText(AppBar, 'Đơn 3044'), findsOneWidget);
      expect(server.orderDetails.single.path, '/api/orders/3044');
      await _back(app);
      expect(_bar, findsOneWidget);
      expect(find.text('Đơn 3044'), findsOneWidget);
      _expectReadOnly(server);
    });
  });

  group('Ngày giờ:', () {
    for (final (name, now, today) in [
      ('một giây trước năm mới', '2026-12-31T16:59:59Z', '2026-12-31'),
      ('đúng 0 giờ năm mới', '2026-12-31T17:00:00Z', '2027-01-01'),
      ('mồng 1 tháng 3 năm nhuận', '2028-02-29T17:00:00Z', '2028-03-01'),
      ('29 tháng 2', '2028-02-29T10:00:00Z', '2028-02-29'),
      ('31 tháng 10', '2027-10-31T10:00:00Z', '2027-10-31'),
    ]) {
      qaTest('$name: sáu kỳ', (tester) async {
        final server = _december();
        final clock = DateTime.parse(now);
        final app = await _openAt(tester, server, () => clock);
        final (from, to) = _range('30 ngày qua', today);
        expect(server.reports.single.query, {
          'from': from,
          'to': to,
          'compare': 'PREVIOUS',
        });
        for (final period in _periods) {
          await _choose(app, period);
          final (from, to) = _range(period, today);
          final query = server.reports.last.query;
          expect((query['from'], query['to']), (from, to), reason: period);
          expect(find.text(_dates(from, to)), findsOneWidget);
        }
      });
    }

    qaTest('mặc định: Tổng quan 30 ngày, ba báo cáo kia Tháng này; đã chọn '
        'thì giữ', (tester) async {
      final server = _december();
      final app = await _openAt(tester, server, () => _at('23T10:00'));
      expect(_selected(tester, '30 ngày qua'), isTrue);
      for (final section in ['Doanh thu', 'Công suất', 'Công nợ']) {
        await _choose(app, section);
        expect(_selected(tester, 'Tháng này'), isTrue);
        expect(server.reports.last.query['from'], '2026-12-01');
      }
      await _choose(app, 'Tổng quan');
      expect(server.reports.last.query['from'], '2026-11-24');
      await _choose(app, 'Tháng trước');
      await _choose(app, 'Công nợ');
      expect(_selected(tester, 'Tháng trước'), isTrue);
      expect(server.reports.last.query['to'], '2026-11-30');
    });

    qaTest('mở qua nửa đêm cuối tháng: không tự tải; trở lại thì sang tháng '
        'mới, kết quả muộn của ngày cũ bị bỏ', (tester) async {
      var now = _at('31T23:59');
      final server = _december();
      final app = await _openAt(tester, server, () => now);
      await _choose(app, 'Doanh thu');
      expect(find.text('01/12/2026 đến 31/12/2026'), findsOneWidget);
      final loaded = server.reports.length;
      await tester.pump(const Duration(minutes: 10));
      expect(server.reports, hasLength(loaded));

      final gate = _holdNext(server, _collections);
      await _resume(app);
      now = now.add(const Duration(minutes: 1));
      await _resume(app);
      expect(server.reports.last.query['from'], '2027-01-01');
      gate.complete();
      await app.settle();
      expect(find.text('01/01/2027'), findsOneWidget);
      expect(_card(tester, 'Thực thu'), ['Thực thu', '0 đ']);
      expect(find.text('Không có khoản thu nào'), findsOneWidget);
    });

    qaTest('sang ngày mới mà chưa tải lại: ngày ghi trên màn vẫn là ngày của '
        'số; bấm lại kỳ thì sang ngày', (tester) async {
      var now = _at('23T23:59');
      final server = _december();
      final app = await _openAt(tester, server, () => now);
      await _choose(app, 'Hôm nay');
      now = _at('24T00:00');
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('23/12/2026'), findsOneWidget);
      await _choose(app, 'Hôm nay');
      expect(find.text('24/12/2026'), findsOneWidget);
      expect(server.reports.last.query['from'], '2026-12-24');
    });
  });

  group('Quyền:', () {
    qaTest('thiếu report.view, hoặc quản lý nhóm dọn: không thấy, không vào '
        'được, không gọi', (tester) async {
      for (final permissions in [_noReport, _cleaningLead]) {
        final server = _random(permissions: permissions);
        final app = await QaApp.signedIn(
          tester,
          server,
          landing: find.byType(AppBar),
        );
        if (_tab('Thêm').evaluate().isNotEmpty) {
          await app.tap(_tab('Thêm'));
          expect(_moreBar, findsOneWidget);
        }
        expect(find.text('Báo cáo'), findsNothing);
        await _link(app, '/bao-cao');
        expect(_bar, findsNothing);
        expect(server.reports, isEmpty);
        await tester.pumpWidget(const SizedBox());
      }
    });

    qaTest('chỉ có report.view: mở thẳng Báo cáo, chỉ Công suất, không có '
        'tiền', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final permissions in [
        {permReport},
        _noMoney,
      ]) {
        final server = _random(permissions: permissions);
        final app = await _open(
          tester,
          server,
          landing: permissions.length == 1 ? _bar : null,
        );
        expect(server.reports.map((c) => c.path).toSet(), {_occupancy});
        expect(
          _cards(tester),
          _expected(_occupancy, _answer(server, server.reports.last)),
        );
        for (final section in ['Tổng quan', 'Doanh thu', 'Công nợ']) {
          expect(_chip(section), findsNothing);
        }
        _expectHidden(app, _moneySigns);
        await _choose(app, 'Tháng trước');
        expect(server.reports.last.path, _occupancy);
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    });

    qaTest('thiếu booking.view: máy chủ vẫn trả tên khách, app chỉ hiện số '
        'tổng', (tester) async {
      final semantics = tester.ensureSemantics();
      final server = _random(permissions: _noOrders);
      final app = await _open(tester, server);
      await _choose(app, 'Tháng trước');
      await _choose(app, 'Công nợ');
      final json = _answer(server, server.reports.last, _noOrders);
      expect(_list(json['rows']), isNotEmpty);
      expect(_cards(tester), _expected(_debts, json, orders: false));
      expect(find.text(_onlyTotals), findsOneWidget);
      _expectHidden(app, _guestSigns);
      semantics.dispose();
    });

    qaTest('rút booking.view giữa phiên, đang ở Công nợ: tải lại là mất tên '
        'khách, kể cả khi đang mở nhiều đơn', (tester) async {
      final semantics = tester.ensureSemantics();
      final server = _random();
      final app = await _open(tester, server);
      await _choose(app, 'Tháng trước');
      await _choose(app, 'Công nợ');
      expect(find.textContaining('Khách Mẫu'), findsWidgets);
      server.users.first.permissions = {..._noOrders};
      await _resume(app);
      expect(_bar, findsOneWidget);
      expect(_selected(tester, 'Tháng trước'), isTrue);
      expect(
        _cards(tester),
        _expected(_debts, _answer(server, server.reports.last), orders: false),
      );
      _expectHidden(app, _guestSigns);
      // Cả danh sách màn cũng theo quyền mới
      expect(_tab('Đặt phòng'), findsNothing);
      semantics.dispose();
    });

    qaTest('rút booking.view khi đang ở báo cáo khác: mở Công nợ là đã theo '
        'quyền mới', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      server.users.first.permissions = {..._noOrders};
      await _choose(app, 'Công nợ');
      expect(find.text(_onlyTotals), findsOneWidget);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
    });

    qaTest('từng khung hình sau khi rút booking.view: không lúc nào hiện lại '
        'tên khách', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      await _choose(app, 'Tháng trước');
      server.users.first.permissions = {..._noOrders};
      await _press(tester, _chip('Công nợ'));
      for (var i = 0; i < 60; i++) {
        expect(find.textContaining('Khách Mẫu'), findsNothing);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text(_onlyTotals), findsOneWidget);
      expect(app.allText, contains('Dư nợ'));
    });

    qaTest('quyền vừa đọc được dùng ngay cho lần tải đó, không trông vào việc '
        'màn được dựng lại', (tester) async {
      final server = _random();
      final d = (await _open(tester, server)).dependencies;
      final memory = ReportFilterMemory()
        ..save(1, (
          section: ReportSection.debts,
          period: ReportPeriod.lastMonth,
          group: CollectionGroup.day,
          facilityId: null,
        ));
      for (final (read, sees) in [(_full, true), (_noOrders, false)]) {
        final controller = ReportsController(
          repository: d.reports,
          fetchFacilities: d.checkoutSchedules.facilities,
          user: d.session.user!,
          memory: memory,
          reloadPermissions: () async => {...read},
        )..loadNow();
        await tester.pump(const Duration(seconds: 1));
        final data = controller.data! as DebtReport;
        expect(data.count, greaterThan(0));
        expect(data.orders, sees ? isNotEmpty : isNull);
        controller.dispose();
      }
    });

    qaTest('không đọc được quyền thì không xin từng đơn', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      server.down.add(_me);
      await _choose(app, 'Công nợ');
      expect(server.to(_debts), isEmpty);
      expect(_retry, findsOneWidget);
      server.down.clear();
      await app.tap(_retry);
      expect(server.to(_debts), hasLength(1));
      // Đang có số mà hỏi quyền lỗi: giữ số cũ, báo chưa cập nhật
      server.down.add(_me);
      await _resume(app);
      expect(server.to(_debts), hasLength(1));
      expect(_stale, findsOneWidget);
      expect(find.text('Dư nợ'), findsOneWidget);
    });

    qaTest('rút money.view: tải lại ở Tổng quan là mất số; ở Công nợ thì '
        'chuyển sang Công suất', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final section in ['Tổng quan', 'Doanh thu', 'Công nợ']) {
        final server = _random();
        final app = await _open(tester, server);
        await _choose(app, section);
        final before = _cards(tester);
        expect(before.length, greaterThan(4));
        server.users.first.permissions = {..._noMoney};
        await _resume(app);
        if (section == 'Công nợ') {
          expect(find.text('Công suất chung'), findsOneWidget);
          _expectHidden(app, _moneySigns);
        } else {
          expect(find.text(_forbiddenText), findsOneWidget);
          expect(_cards(tester), isEmpty);
          expect(app.allText, isNot(contains(_moneySigns.first)));
        }
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    });

    qaTest('rút report.view: ở Công suất thì mất số, ở Công nợ thì rời màn', (
      tester,
    ) async {
      for (final section in ['Công suất', 'Công nợ']) {
        final server = _random();
        final app = await _open(tester, server);
        await _choose(app, section);
        server.users.first.permissions = {..._noReport};
        await _resume(app);
        expect(_cards(tester).where((c) => c.first == 'Dư nợ'), isEmpty);
        if (section == 'Công nợ') {
          expect(_bar, findsNothing);
          expect(find.byType(NavigationBar), findsOneWidget);
        } else {
          expect(find.text(_forbiddenText), findsOneWidget);
          expect(_cards(tester), isEmpty);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    qaTest('thành quản lý nhóm dọn giữa phiên: Công nợ tải lại là rời màn', (
      tester,
    ) async {
      final server = _random();
      final app = await _open(tester, server);
      await _choose(app, 'Công nợ');
      server.users.first.permissions = {..._cleaningLead};
      await _resume(app);
      expect(_bar, findsNothing);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
    });

    qaTest('quyền không liên quan đổi giữa phiên: tải lại rồi thôi, không '
        'lặp', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      await _choose(app, 'Công nợ');
      server.users.first.permissions = {..._full, permContact};
      final before = server.reports.length;
      await _resume(app);
      await tester.pump(const Duration(minutes: 2));
      expect(server.reports.length - before, inInclusiveRange(1, 2));
      expect(find.textContaining('Khách Mẫu'), findsWidgets);
    });
  });

  group('Mạng:', () {
    qaTest('đổi báo cáo, kỳ khi còn đang tải: không có số cũ dưới tên mới, kết '
        'quả muộn bị bỏ', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      for (final (first, second) in [
        ('Doanh thu', 'Công suất'),
        ('Công nợ', 'Tổng quan'),
        ('Hôm qua', 'Tháng trước'),
      ]) {
        final path = _paths[first] ?? _overview;
        final gate = _holdNext(server, path);
        await _press(tester, _chip(first));
        expect(_cards(tester).where((c) => c.isNotEmpty), isEmpty);
        await app.settle();
        expect(_loading, findsOneWidget);
        await _choose(app, second);
        final call = server.reports.last;
        final expected = _expected(call.path, _answer(server, call));
        expect(_cards(tester), expected);
        gate.complete();
        await app.settle();
        expect(_cards(tester), expected);
      }
    });

    qaTest('đổi kỳ khi còn đang hỏi quyền: không xin đơn của kỳ cũ', (
      tester,
    ) async {
      final server = _random();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _me);
      await _choose(app, 'Công nợ');
      expect(server.to(_debts), isEmpty);
      await _choose(app, 'Tháng trước');
      expect(server.to(_debts), hasLength(1));
      gate.complete();
      await app.settle();
      expect(server.to(_debts), hasLength(1));
      expect(
        _cards(tester),
        _expected(_debts, _answer(server, server.to(_debts).single)),
      );
    });

    qaTest('câu hỏi quyền cũ về muộn sau khi đã bị rút: không cấp lại', (
      tester,
    ) async {
      final server = _random();
      final app = await _open(tester, server);
      // Câu trả lời đã tính xong lúc còn quyền, về sau
      final gate = _holdNext(server, _me);
      await _choose(app, 'Công nợ');
      server.users.first.permissions = {..._noOrders};
      await _resume(app);
      expect(find.text(_onlyTotals), findsOneWidget);
      gate.complete();
      // Xem từng khung hình: ghi nhầm rồi tự sửa ở lần tải sau vẫn là lộ
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(app.dependencies.session.can(permBooking), isFalse);
        expect(find.textContaining('Khách Mẫu'), findsNothing);
      }
      expect(find.text(_onlyTotals), findsOneWidget);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      expect(_tab('Đặt phòng'), findsNothing);
      expect(app.dependencies.session.can(permBooking), isFalse);
    });

    qaTest('hỏi quyền treo quá 20 giây: báo lỗi, thử lại được', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _me);
      await _choose(app, 'Công nợ');
      expect(_loading, findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      await app.settle();
      expect(find.text(networkText), findsOneWidget);
      expect(server.to(_debts), isEmpty);
      gate.complete();
      await app.tap(_retry);
      expect(find.text('Dư nợ'), findsOneWidget);
    });

    qaTest(
      'mất mạng, 503, 500, 403 ở từng báo cáo: báo đúng câu, thử lại được; '
      'đang có số thì giữ, riêng 403 thì xoá',
      (tester) async {
        final server = _random();
        final app = await _open(tester, server);
        for (final MapEntry(key: section, value: path) in _paths.entries) {
          for (final (text, breakIt, keeps) in [
            (networkText, () => server.offline = true, true),
            (
              'Máy chủ đang bận. (Mã tra cứu: vet-mau-1)',
              () => server.down.add(path),
              true,
            ),
            (
              'Có lỗi mẫu',
              () =>
                  server.failWith[path] = (500, 'INTERNAL_ERROR', 'Có lỗi mẫu'),
              true,
            ),
            (
              _forbiddenText,
              () => server.failWith[path] = (403, 'FORBIDDEN', _forbiddenText),
              false,
            ),
          ]) {
            final reason = '$section, $text';
            void repair() {
              server
                ..offline = false
                ..down.clear()
                ..failWith.clear();
            }

            final other = section == 'Công suất' ? 'Doanh thu' : 'Công suất';
            await _choose(app, other);
            breakIt();
            await _choose(app, section);
            expect(find.text(text), findsOneWidget, reason: reason);
            expect(_cards(tester), isEmpty, reason: reason);
            repair();
            await app.tap(_retry);
            final shown = _cards(tester);
            expect(
              shown,
              _expected(path, _answer(server, server.reports.last)),
            );

            breakIt();
            await _resume(app);
            expect(_cards(tester), keeps ? shown : isEmpty, reason: reason);
            expect(
              _stale,
              keeps ? findsOneWidget : findsNothing,
              reason: reason,
            );
            repair();
            await _resume(app);
            expect(_cards(tester), shown, reason: reason);
            expect(_stale, findsNothing, reason: reason);
          }
        }
        _expectReadOnly(server);
      },
    );

    qaTest('dữ liệu hỏng: báo lỗi, không hiện số 0 hay nửa báo cáo', (
      tester,
    ) async {
      final server = _random();
      final app = await _open(tester, server);
      for (final MapEntry(key: section, value: path) in _paths.entries) {
        final other = section == 'Công suất' ? 'Doanh thu' : 'Công suất';
        await _choose(app, section);
        final good = _answer(server, server.reports.last);
        _Json without(String key) => {...good}..remove(key);
        _Json inside(String key, String field, Object? value) => {
          ...good,
          key: {...good[key]! as _Json, field: value},
        };
        final (whole, field, rows) = switch (path) {
          _overview => ('current', 'revenue', 'bySource'),
          _collections => ('total', 'net', 'rows'),
          _occupancy => ('total', 'rate', 'rooms'),
          _ => ('totals', 'balance', 'rows'),
        };
        final row = _list(good[rows]).first;
        for (final bad in <Object?>[
          null,
          'chữ',
          const <Object?>[],
          const <String, Object?>{},
          without(whole),
          without(rows),
          inside(whole, field, null),
          inside(whole, field, '1000'),
          {...good, rows: null},
          {
            ...good,
            rows: [null],
          },
          for (final key in row.keys)
            // Trường app không dùng, hoặc được phép trống, thì thôi
            if (!const {
                  ...{'id', 'key', 'sourceName', 'guestName', 'roomId'},
                }.contains(key) &&
                !(path == _occupancy &&
                    const {'facilityName', 'availableHours'}.contains(key)))
              {
                ...good,
                rows: [
                  row,
                  {...row}..remove(key),
                ],
              },
        ]) {
          await _choose(app, other);
          server.replyInstead[path] = bad;
          await _choose(app, section);
          expect(find.text(_badText), findsOneWidget, reason: '$section: $bad');
          expect(_cards(tester), isEmpty);
          server.replyInstead.clear();
        }
        // Câu trả lời tốt trở lại thì bấm Thử lại là có số
        await app.tap(_retry);
        expect(_cards(tester), _expected(path, good));
      }
    });
  });

  group('Phiên và người dùng:', () {
    qaTest('access token hết hạn: làm mới một lần rồi hiện số', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      for (final section in ['Công nợ', 'Doanh thu']) {
        server.expireAccessTokens();
        final before = server.refreshes.length;
        await _choose(app, section);
        expect(server.refreshes, hasLength(before + 1));
        final call = server.reports.last;
        expect(call.status, 200);
        expect(_cards(tester), _expected(call.path, _answer(server, call)));
      }
      app.expectNoReuse();
    });

    qaTest('phiên bị khoá: về đăng nhập, không sót số; cùng người vào lại thì '
        'còn bộ lọc, người khác thì không', (tester) async {
      final server = _random(others: [_user(2, _full)]);
      final app = await _open(tester, server);
      await _choose(app, 'Công nợ');
      await _choose(app, 'Tháng trước');
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      final filter = server.reports.last.query;
      server.revokeAllSessions();
      await _resume(app);
      expect(loginButton, findsOneWidget);
      expect(find.text(expiredText), findsOneWidget);
      expect(app.allText, isNot(contains(RegExp('Khách Mẫu|Dư nợ| đ\$'))));

      await app.logIn(server.users.first);
      await _go(app);
      expect(server.reports.last.path, _debts);
      expect(server.reports.last.query, filter);

      server.revokeAllSessions();
      await _resume(app);
      await app.logIn(server.users.last);
      await _go(app);
      expect(server.reports.last.path, _overview);
      expect(server.reports.last.query, isNot(contains('facilityId')));
      expect(_selected(tester, '30 ngày qua'), isTrue);
    });

    qaTest('đăng xuất khi đang tải: kết quả của người trước không hiện cho '
        'người sau; tự đăng xuất thì quên bộ lọc', (tester) async {
      final server = _random(others: [_user(2, _noMoney)]);
      final app = await _open(tester, server);
      await _choose(app, 'Tháng trước');
      final gate = _holdNext(server, _debts);
      await _choose(app, 'Công nợ');
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      await app.logIn(server.users.last);
      await _go(app);
      gate.complete();
      await app.settle();
      expect(find.text('Công suất chung'), findsOneWidget);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      expect(_selected(tester, 'Tháng này'), isTrue);

      await app.tapLogout();
      await app.settle();
      await app.logIn(server.users.first);
      await _go(app);
      expect(_selected(tester, 'Tổng quan'), isTrue);
      expect(_selected(tester, '30 ngày qua'), isTrue);
    });

    qaTest('nhớ bộ lọc khi rời màn; cơ sở đang lọc ngừng hoạt động thì về tất '
        'cả', (tester) async {
      final server = _random();
      final app = await _open(tester, server);
      await _choose(app, 'Doanh thu');
      await _choose(app, 'Phương thức');
      await _choose(app, '7 ngày qua');
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      final query = server.reports.last.query;
      await _back(app);
      expect(_moreBar, findsOneWidget);
      await _go(app);
      expect(server.reports.last.query, query);

      await _back(app);
      server.facilities = [
        QaServer.facility(1, 'Cơ sở Mẫu Một'),
        QaServer.facility(2, 'Cơ sở Mẫu Hai', active: false),
        QaServer.facility(3, 'Cơ sở Mẫu Ba'),
      ];
      await _go(app);
      expect(server.reports.last.query, {...query}..remove('facilityId'));
      expect(
        _cards(tester),
        _expected(_collections, _answer(server, server.reports.last)),
      );
    });
  });

  group('Màn nhỏ và trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    qaTest('360 dp, chữ 200%: đủ chữ ở cả bốn báo cáo, cuộn và chạm được', (
      tester,
    ) async {
      final server = _random();
      server
        ..facilities.first['name'] = 'Cơ sở Mẫu Tên Rất Dài Bên Bờ Vịnh'
        ..sources = [
          (1, 'Kênh Mẫu Có Tên Dài Hơn Một Dòng Màn Hình'),
          ..._sources.skip(1),
        ];
      server.bookings.addAll([
        QaBooking(
          9001,
          1,
          checkIn: _dayStart(-2),
          checkOut: _dayStart(-1),
          status: 'COMPLETED',
          roomCharge: 12345678901,
          balance: 12345678901,
          guestName: 'Khách Mẫu 9001 Có Họ Tên Dài Hơn Bề Ngang Màn Hình',
        ),
      ]);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _open(tester, server, size: const Size(360, 640));
      await _choose(app, '7 ngày qua');
      for (final section in _paths.keys) {
        tester
            .state<ScrollableState>(find.byType(Scrollable).last)
            .position
            .jumpTo(0);
        await tester.pump();
        await _choose(app, section);
        expectNoClippedText(tester);
        final seen = <String>{};
        final scroll = tester.state<ScrollableState>(
          find.byType(Scrollable).last,
        );
        // Cuộn hết màn, chỗ nào cũng không cắt chữ
        for (var i = 0; i < 200; i++) {
          seen.addAll(_cards(tester).expand((c) => c));
          expectNoClippedText(tester);
          if (scroll.position.extentAfter == 0) break;
          scroll.position.jumpTo(
            min(scroll.position.pixels + 300, scroll.position.maxScrollExtent),
          );
          await tester.pump();
        }
        expect(scroll.position.extentAfter, 0);
        final expected = _expected(
          _paths[section]!,
          _answer(server, server.reports.last),
        );
        expect(
          seen,
          containsAll(expected.expand((c) => c).toSet()),
          reason: section,
        );
      }
      await _press(tester, _moreDebts);
      expectNoClippedText(tester);
    });

    qaTest('mỗi số đọc liền tên, số, câu phụ; kỳ đang chọn đọc được; thẻ nợ là '
        'nút, thẻ số thì không', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await _openAt(tester, _december(), () => _at('23T10:00'));
      await _choose(app, 'Hôm qua');
      expect(
        app.allSemantics,
        contains('Tổng doanh thu\n1.153.333 đ\nTăng 92,2% so với kỳ trước'),
      );
      expect(
        tester.getSemantics(_chip('Hôm qua')),
        isSemantics(isSelected: true, isButton: true),
      );
      expect(
        tester.getSemantics(find.text('Tổng doanh thu')),
        isSemantics(isButton: false, hasTapAction: false),
      );
      await _choose(app, 'Hôm nay');
      await _choose(app, 'Công nợ');
      expect(
        tester.getSemantics(find.text('Đơn 707')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    });
  });
}
