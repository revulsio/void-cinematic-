import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/brand.dart';
import 'package:moviedb_flutter/cinema_hover.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';
import 'package:moviedb_flutter/movie_details.dart';

void main() {
  for (final (width, language, brightness) in [
    (320.0, 'mn', Brightness.dark),
    (1200.0, 'en', Brightness.light),
  ]) {
    testWidgets(
      'person profiles retry, filter and open movies at ${width.round()}px',
      (tester) async {
        cinemaLanguage = language;
        await tester.binding.setSurfaceSize(Size(width, 900));
        final requests = <Uri>[];
        var attempts = 0;
        final account = Account(
          MovieApi(
            client: MockClient((request) async {
              requests.add(request.url);
              if (request.url.path == '/api/movie') {
                return http.Response(
                  '{"id":82,"title":"Film from profile"}',
                  200,
                );
              }
              if (attempts++ == 0) {
                return http.Response('{"error":"TMDB unavailable"}', 503);
              }
              return http.Response(
                jsonEncode({
                  'name': 'Profile name',
                  'filmography': {
                    'ACTED_IN': [
                      {'id': 81, 'title': 'Acting credit'},
                    ],
                    'DIRECTED': [
                      {'id': 82, 'title': 'Film from profile'},
                    ],
                    'WROTE': [
                      {'id': 83, 'title': 'Writing credit'},
                    ],
                    'PRODUCED': [
                      {'id': 84, 'title': 'Production credit'},
                    ],
                  },
                }),
                200,
              );
            }),
          ),
        );
        addTearDown(() async {
          account.dispose();
          account.api.close();
          cinemaLanguage = 'mn';
          await tester.binding.setSurfaceSize(null);
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: cinemaTheme(brightness),
            home: PersonCredits(
              name: 'Original name',
              personId: 123,
              account: account,
              poster: (_) => const ColoredBox(color: Colors.black),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(language == 'en' ? 'Retry' : 'Дахин оролдох'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Profile name'), findsOneWidget);
        expect(find.text('null'), findsNothing);
        expect(requests.first.queryParameters['id'], '123');
        for (final role
            in language == 'en'
                ? ['Acting', 'Writing', 'Production', 'Directing']
                : ['Жүжигчин', 'Зохиолч', 'Продюсер', 'Найруулагч']) {
          await tester.ensureVisible(find.text(role));
          await tester.tap(find.text(role));
          await tester.pumpAndSettle();
        }
        expect(find.text('Acting credit'), findsNothing);
        await tester.ensureVisible(find.text('Film from profile'));
        await tester.tap(find.text('Film from profile'));
        await tester.pumpAndSettle();
        expect(find.byType(MovieDetails), findsOneWidget);
        expect(requests.last.queryParameters['id'], '82');
        await tester.tap(find.text(language == 'en' ? 'Back' : 'Буцах'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonCredits), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('hover card animates only its visual size and preserves touch', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              height: 100,
              child: CinemaHoverCard(
                label: 'Open card',
                onTap: () => opens++,
                builder: (_, active) => Text(active ? 'active' : 'idle'),
              ),
            ),
          ),
        ),
      ),
    );
    final card = find.byType(CinemaHoverCard);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(card));
    await tester.pumpAndSettle();
    expect(find.text('active'), findsOneWidget);
    expect(tester.getSize(card), const Size(120, 100));
    expect(
      tester.widget<InkWell>(find.byType(InkWell)).mouseCursor,
      SystemMouseCursors.click,
    );
    await mouse.removePointer();
    await tester.pumpAndSettle();
    await tester.tap(card);
    expect(opens, 1);
  });
}
