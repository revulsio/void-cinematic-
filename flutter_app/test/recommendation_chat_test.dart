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
  testWidgets(
    'suggested prompt shows source and metadata, and opens the movie',
    (tester) async {
      cinemaLanguage = 'en';
      final api = MovieApi(
        client: MockClient((request) async {
          if (request.url.path == '/api/recommendations') {
            expect(request.method, 'POST');
            expect(jsonDecode(request.body)['messages'], [
              'Movies like Inception',
            ]);
            return http.Response(
              jsonEncode({
                'mode': 'catalog',
                'follow_up': 'Suggested from the TMDB catalog.',
                'items': [
                  {
                    'id': 157336,
                    'title': 'Interstellar',
                    'year': '2014',
                    'rating': 86,
                    'reason': 'Related to the requested title.',
                  },
                ],
              }),
              200,
            );
          }
          expect(request.url.path, '/api/movie');
          expect(request.url.queryParameters['id'], '157336');
          return http.Response('{"id":157336,"title":"Interstellar"}', 200);
        }),
      );
      final account = Account(api);
      addTearDown(() {
        cinemaLanguage = 'mn';
        api.close();
        account.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: RecommendationChat(
            account: account,
            poster: (_) => const SizedBox(),
          ),
        ),
      );
      await tester.tap(find.text('Movies like Inception'));
      await tester.pumpAndSettle();
      expect(find.text('Catalog · rule-based'), findsOneWidget);
      expect(find.textContaining('2014 · 86%'), findsOneWidget);
      await tester.tap(find.text('Interstellar'));
      await tester.pumpAndSettle();
      expect(find.byType(MovieDetails), findsOneWidget);
    },
  );
}
