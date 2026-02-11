import 'package:flutter_test/flutter_test.dart';

import 'package:gen_calculator/main.dart';

void main() {
  testWidgets('Generator screen renders', (WidgetTester tester) async {
    await tester.pumpWidget(const GeneratorApp());

    expect(find.text('Облік роботи генератора'), findsOneWidget);
    expect(find.text('Історія подій'), findsOneWidget);
  });
}
