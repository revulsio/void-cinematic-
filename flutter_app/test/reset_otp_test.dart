import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moviedb_flutter/reset_otp.dart';

void main() {
  testWidgets('reset OTP preserves leading zeros, supports bulk entry and backspace', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final form = GlobalKey<FormState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 280, child: Form(key: form, child: ResetOtp(
        controller: controller, label: 'Reset code', invalid: 'Six digits required', enabled: true,
      ))),
    ))));
    final field = find.byType(TextFormField);
    await tester.enterText(field, '001243');
    await tester.pumpAndSettle();
    expect(controller.text, '001243');
    expect(find.text('0'), findsNWidgets(2));
    expect(form.currentState!.validate(), isTrue);
    expect(tester.widget<EditableText>(find.byType(EditableText)).autofillHints,
      contains(AutofillHints.oneTimeCode));
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(controller.text, '00124');
    expect(form.currentState!.validate(), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Six digits required'), findsOneWidget);
  });
}
