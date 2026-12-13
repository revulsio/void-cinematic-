import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/cinema_layout.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';
import 'package:moviedb_flutter/movie_details.dart';
import 'package:moviedb_flutter/movie_detail_media.dart';

void main() {
  testWidgets('missing artwork and trailers have explicit fallbacks', (
    tester,
  ) async {
    cinemaLanguage = 'en';
    final api = MovieApi(
      client: MockClient(
        (_) async => http.Response(
          '{"id":42,"title":"Rob Me & A Boss","year":"2024"}',
          200,
        ),
      ),
    );
    final account = Account(api);
    addTearDown(() {
      cinemaLanguage = 'mn';
      api.close();
      account.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MovieDetails(
          movieId: 42,
          title: 'Test film',
          account: account,
          poster: (_) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No movie image'), findsOneWidget);
    await tester.tap(find.text('Trailers'));
    await tester.pumpAndSettle();
    final findTrailer = find.text('Find Trailer').first;
    await tester.ensureVisible(findTrailer);
    await tester.tap(findTrailer);
    await tester.pumpAndSettle();
    final dialog = tester.widget<DetailVideoDialog>(
      find.byType(DetailVideoDialog),
    );
    expect(dialog.videoId, isNull);
    expect(dialog.uri.host, 'www.youtube.com');
    expect(
      dialog.uri.queryParameters['search_query'],
      'Rob Me & A Boss 2024 official trailer',
    );
    expect(find.text('No trailer link available'), findsOneWidget);
  });

  for (final (width, height, language) in [
    (320.0, 800.0, 'mn'),
    (768.0, 800.0, 'en'),
    (1440.0, 800.0, 'en'),
    (1366.0, 768.0, 'en'),
    (1920.0, 1080.0, 'en'),
    (2560.0, 1440.0, 'en'),
  ]) {
    testWidgets('movie detail navigation at ${width.round()}px in $language', (
      tester,
    ) async {
      final requests = <Uri>[];
      final api = MovieApi(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            jsonEncode({
              'id': 42,
              'title': 'Test Film',
              'year': '2024',
              'duration': 120,
              'rating': 86,
              'source': 'TMDB',
              'description': 'Film synopsis',
              'crew': {
                'ACTED_IN': [
                  {
                    'name': 'Test Actor',
                    'roles': ['Test Role'],
                  },
                ],
              },
              'reviews': [],
              'videos': [],
              'trailer_link': 'https://www.youtube.com/watch?v=abcdefghijk',
            }),
            200,
          );
        }),
      );
      final account = Account(api);
      cinemaLanguage = language;
      await tester.binding.setSurfaceSize(Size(width, height));
      addTearDown(() async {
        cinemaLanguage = 'mn';
        api.close();
        account.dispose();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MovieDetails(
                      title: 'Test Film',
                      movieId: 42,
                      account: account,
                      poster: (_) => const SizedBox(),
                    ),
                  ),
                ),
                child: const Text('Open film'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open film'));
      await tester.pumpAndSettle();
      expect(requests.single.queryParameters['lang'], language);
      expect(find.text('86%'), findsOneWidget);
      final back = find.text(language == 'en' ? 'Back' : 'Буцах');
      expect(
        tester.getTopLeft(back).dx,
        inInclusiveRange(
          CinemaLayout.gutter(width),
          CinemaLayout.gutter(width) + 72,
        ),
      );
      final watch = find.text(
        language == 'en' ? 'Watch Trailer' : 'Трейлер үзэх',
      );
      await tester.ensureVisible(watch);
      await tester.tap(watch);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.text(language == 'en' ? 'Open on YouTube' : 'YouTube дээр нээх'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip(language == 'en' ? 'Close' : 'Хаах'));
      await tester.pumpAndSettle();
      final cast = find.text(language == 'en' ? 'Cast' : 'Жүжигчид').first;
      await tester.ensureVisible(cast);
      await tester.tap(cast);
      await tester.pumpAndSettle();
      final actor = find.text('Test Actor');
      await tester.ensureVisible(actor);
      expect(find.text('Test Role'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        back,
        -350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.text('Open film'), findsOneWidget);
    });
  }
}
