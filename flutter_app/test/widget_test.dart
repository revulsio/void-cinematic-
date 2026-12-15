import 'dart:convert';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/brand.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';

void main() {
  for (final (language, brightness) in [('en', Brightness.dark), ('mn', Brightness.light)]) {
    testWidgets('verification supports OTP and resend in $language / $brightness', (tester) async {
      cinemaLanguage = language;
      addTearDown(() => cinemaLanguage = 'mn');
      await tester.binding.setSurfaceSize(const Size(320, 650));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final requests = <String>[];
      final api = MovieApi(client: MockClient((request) async {
        requests.add(request.url.path);
        if (request.url.path.endsWith('/resend')) {
          return http.Response('{"pending_email":"member@example.test","resend_after":60,"message":"Code sent"}', 200);
        }
        expect(jsonDecode(request.body)['code'], '001243');
        return http.Response('{"error":"Incorrect or expired code."}', 400);
      }));
      final account = Account(api)..update({'pending_email': 'member@example.test'});
      addTearDown(api.close);
      addTearDown(account.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: cinemaTheme(brightness),
        home: AccountPage(account: account),
      ));
      expect(find.text(language == 'en' ? 'Verify your email' : 'Имэйл баталгаажуулах'), findsOneWidget);
      expect(find.text('m•••@example.test'), findsOneWidget);
      expect(find.textContaining('member@example.test'), findsNothing);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      await tester.enterText(find.byType(TextFormField), '001243');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Incorrect or expired code.'), findsOneWidget);
      await tester.tap(find.text(language == 'en' ? 'Resend code' : 'Код дахин илгээх'));
      await tester.pumpAndSettle();
      expect(find.text('Code sent'), findsOneWidget);
      final countdown = find.textContaining(language == 'en' ? 'Resend in' : 'сек дараа');
      expect(countdown, findsOneWidget);
      await tester.tap(countdown, warnIfMissed: false);
      expect(requests, ['/api/auth/verify', '/api/auth/resend']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('login can clear a password and open the recovery form', (
    tester,
  ) async {
    cinemaLanguage = 'en';
    addTearDown(() => cinemaLanguage = 'mn');
    final api = MovieApi(
      client: MockClient((request) async {
        expect(request.url.path, '/api/auth/password-reset/request');
        expect(jsonDecode(request.body)['email'], 'member@example.test');
        return http.Response('{"message":"Check your email"}', 200);
      }),
    );
    final account = Account(api);
    addTearDown(api.close);
    addTearDown(account.dispose);
    await tester.pumpWidget(MaterialApp(home: AccountPage(account: account)));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'member@example.test');
    await tester.enterText(fields.at(1), 'mistaken password');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear password'));
    await tester.pump();
    expect(
      tester.widget<TextFormField>(fields.at(1)).controller!.text,
      isEmpty,
    );
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send reset code'));
    await tester.pumpAndSettle();
    expect(find.text('Reset code'), findsOneWidget);
    expect(find.text('Update password'), findsOneWidget);
    final newPassword = fields.at(2);
    await tester.enterText(newPassword, '1234567');
    await tester.tap(find.text('Update password'));
    await tester.pump();
    expect(find.text('Enter at least 8 characters.'), findsOneWidget);
    await tester.enterText(newPassword, 'Test!234');
    await tester.pump();
    expect(tester.widget<TextFormField>(newPassword).validator!('Test!234'), isNull);
    await tester.tap(find.byTooltip('Clear password'));
    await tester.pump();
    expect(tester.widget<TextFormField>(newPassword).controller!.text, isEmpty);
    expect(find.text('Check your email'), findsOneWidget);
  });

  test('a late session response does not update a disposed account', () async {
    final response = Completer<http.Response>();
    final api = MovieApi(client: MockClient((_) => response.future));
    addTearDown(api.close);
    final account = Account(api);
    final refresh = account.refresh();
    account.dispose();
    response.complete(http.Response('{"user":{"username":"viewer"}}', 200));
    await refresh;
    expect(account.username, isNull);
  });

  test('English and Mongolian labels use the selected language', () {
    addTearDown(() => cinemaLanguage = 'mn');
    cinemaLanguage = 'en';
    expect(tr('Хадгалсан'), 'Saved');
    cinemaLanguage = 'mn';
    expect(tr('Хадгалсан'), 'Хадгалсан');
  });
  final registrationScenarios = [
    (320.0, 750.0, Brightness.dark),
    (1280.0, 750.0, Brightness.light),
    for (final (width, height) in [
      (360.0, 800.0),
      (390.0, 844.0),
      (768.0, 1024.0),
      (1366.0, 768.0),
      (1920.0, 1080.0),
      (2560.0, 1440.0),
    ])
      for (final brightness in Brightness.values) (width, height, brightness),
  ];
  for (final scenario in registrationScenarios) {
    testWidgets(
      'registration fits ${scenario.$1}×${scenario.$2} in ${scenario.$3}',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(scenario.$1, scenario.$2));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = MovieApi();
        final account = Account(api);
        addTearDown(api.close);
        addTearDown(account.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: cinemaTheme(scenario.$3),
            home: AccountPage(account: account),
          ),
        );
        await tester.tap(find.text('Шинээр бүртгүүлэх'));
        await tester.pumpAndSettle();
        expect(find.text('Бүтэн нэр'), findsOneWidget);
        expect(find.text('Нууц үг давтах'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('login cookie is used for collections and cleared on logout', () async {
    final paths = <String>[];
    final api = MovieApi(
      client: MockClient((request) async {
        final path = request.url.path;
        paths.add(path);
        return switch (path) {
          '/login' => http.Response(
            jsonEncode({
              'user': {'username': 'viewer', 'role': 'user'},
            }),
            200,
            headers: {'set-cookie': 'session=abc; HttpOnly; Path=/'},
          ),
          '/api/collection' => () {
            expect(request.headers['cookie'], 'session=abc');
            return http.Response('{"WATCHLIST":[],"LIKED":[]}', 200);
          }(),
          '/logout' => http.Response(
            '{"ok":true}',
            200,
            headers: {'set-cookie': 'session=; Max-Age=0; Path=/'},
          ),
          '/api/session' => () {
            expect(request.headers['cookie'], isNull);
            return http.Response('{"user":null}', 200);
          }(),
          _ => throw StateError('Unexpected path: $path'),
        };
      }),
    );
    final account = Account(api);
    addTearDown(account.dispose);
    addTearDown(api.close);

    await account.signIn('viewer', 'password', register: false);
    expect(account.username, 'viewer');
    expect(account.admin, isFalse);
    await api.request('/api/collection');
    await account.signOut();
    expect(account.username, isNull);
    await account.refresh();
    expect(paths, ['/login', '/api/collection', '/logout', '/api/session']);
  });
}
