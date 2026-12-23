import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/main.dart';

void main() {
  testWidgets('App khởi động và hiện tên NGON HOME', (tester) async {
    await tester.pumpWidget(const NgonHomeApp());

    expect(find.text('NGON HOME'), findsOneWidget);
  });
}
