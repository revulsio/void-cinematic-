import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';
import 'package:moviedb_flutter/movie_details.dart';
import 'package:moviedb_flutter/recommendation_chat.dart';

void main() {
  testWidgets('a recommendation can be saved and opened', (tester) async {
    final language = cinemaLanguage;
    cinemaLanguage = 'en';
    addTearDown(() => cinemaLanguage = language);
    final api = MovieApi(client: MockClient((request) async {
      return switch (request.url.path) {
        '/api/recommendations' => http.Response(jsonEncode({
          'mode': 'catalog', 'follow_up': 'Suggested from TMDB.',
          'items': [{'id': 157336, 'title': 'Interstellar', 'year': '2014', 'rating': 86}],
        }), 200),
        '/movies/collection' => (() {
          expect(jsonDecode(request.body), {'movie_id': 157336, 'action': 'watchlist', 'active': true});
          return http.Response('{"active":true}', 200);
        })(),
        '/api/movie' => (() {
          expect(request.url.queryParameters['id'], '157336');
          return http.Response('{"id":157336,"title":"Interstellar"}', 200);
        })(),
        _ => throw StateError(request.url.path),
      };
    }));
    final account = Account(api);
    addTearDown(account.dispose);
    addTearDown(api.close);
    await tester.pumpWidget(MaterialApp(home: RecommendationChat(account: account, poster: (_) => const SizedBox())));
    await tester.tap(find.text('Movies like Interstellar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to watchlist'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('In watchlist'), findsOneWidget);
    await tester.tap(find.text('View details'));
    await tester.pumpAndSettle();
    expect(find.byType(MovieDetails), findsOneWidget);
  });
  for (final (width, brightness) in [
    (360.0, Brightness.dark),
    (1024.0, Brightness.light),
  ]) {
    testWidgets(
      'chat renders, keeps context, and clears history at $width ($brightness)',
      (tester) async {
        final language = cinemaLanguage;
        cinemaLanguage = 'en';
        addTearDown(() => cinemaLanguage = language);
        tester.view.physicalSize = Size(width, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final sent = <Map<String, dynamic>>[];
        final api = MovieApi(
          client: MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            sent.add(body);
            final question = (body['messages'] as List).last;
            return http.Response(
              jsonEncode(
                question == 'Hello'
                    ? {
                        'mode': 'conversation',
                        'follow_up': 'Hi there!',
                        'items': [],
                      }
                    : {
                        'mode': 'catalog',
                        'follow_up': 'Matched your filters.',
                        'items': [
                          {
                            'id': 31,
                            'title': 'A Classic',
                            'year': '1995',
                            'rating': 85,
                            'genres': ['Comedy'],
                            'duration': 95,
                            'description': 'Catalog synopsis.',
                            'reason': 'Fits your requested release period.',
                          },
                        ],
                      },
              ),
              200,
            );
          }),
        );
        final account = Account(api);
        addTearDown(account.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: RecommendationChat(
              account: account,
              poster: (_) => const ColoredBox(color: Colors.purple),
            ),
          ),
        );
        expect(find.text('What are you in the mood for?'), findsOneWidget);
        await tester.tap(find.text('Classic movies from the 1990s'));
        await tester.pumpAndSettle();
        expect(find.text('A Classic'), findsOneWidget);
        expect(find.text('Catalog · Filtered results'), findsOneWidget);
        expect(find.text('1995 · 85% · 95 min'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'uur kino');
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        expect(sent.last['messages'], [
          'Classic movies from the 1990s',
          'uur kino',
        ]);
        expect(sent.last['memory']['seenIds'], [31]);
        await tester.tap(find.byTooltip('Clear conversation'));
        await tester.pumpAndSettle();
        expect(find.text('What are you in the mood for?'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Hello');
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        expect(sent.last['messages'], ['Hello']);
        expect(sent.last['memory']['seenIds'], isEmpty);
        expect(find.text('Hi there!'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
