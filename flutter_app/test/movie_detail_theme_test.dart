import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/brand.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';
import 'package:moviedb_flutter/movie_detail_media.dart';
import 'package:moviedb_flutter/movie_detail_widgets.dart';
import 'package:moviedb_flutter/movie_details.dart';

void main() {
  testWidgets(
    'Movie Detail and its dialogs follow app theme changes without changing the hero',
    (tester) async {
      final mode = ValueNotifier(ThemeMode.light);
      final language = cinemaLanguage;
      cinemaLanguage = 'en';
      await tester.binding.setSurfaceSize(const Size(1440, 960));
      var requests = 0;
      final api = MovieApi(
        client: MockClient((_) async {
          requests++;
          return http.Response(
            jsonEncode({
              'id': 42,
              'title': 'Example feature',
              'rating': 84,
              'description': 'Example storyline',
              'release_date': '2024-01-01',
              'crew': {
                'ACTED_IN': [
                  {
                    'name': 'Example Cast',
                    'roles': ['Example role'],
                  },
                ],
                'DIRECTED': [
                  {'name': 'Example Director'},
                ],
              },
              'trailer_link': 'https://www.youtube.com/watch?v=abcdefghijk',
              'images': [
                {'backdrop': false},
                {'backdrop': false},
              ],
              'similar': [
                {'id': 100, 'title': 'Related feature', 'year': '2024'},
              ],
              'reviews': [
                {'who': 'Reviewer', 'rating': 90, 'summary': 'Example review'},
              ],
            }),
            200,
          );
        }),
      );
      final account = Account(api)
        ..update({
          'user': {'username': 'viewer', 'role': 'member'},
        });
      addTearDown(() async {
        mode.dispose();
        account.dispose();
        api.close();
        cinemaLanguage = language;
        await tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(
        ValueListenableBuilder<ThemeMode>(
          valueListenable: mode,
          builder: (context, value, home) => MaterialApp(
            theme: cinemaTheme(Brightness.light),
            darkTheme: cinemaTheme(Brightness.dark),
            themeMode: value,
            home: home,
          ),
          child: MovieDetails(
            title: 'Example feature',
            movieId: 42,
            account: account,
            poster: (_) => const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      ColorScheme colorsOf(Finder finder) =>
          Theme.of(tester.element(finder.first)).colorScheme;

      Future<void> reveal(Finder finder) async {
        await tester.scrollUntilVisible(
          finder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }

      Future<void> tab(String name) async {
        final finder = find.text(name).first;
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      for (final dark in [false, true]) {
        mode.value = dark ? ThemeMode.dark : ThemeMode.light;
        await tester.pumpAndSettle();
        final bg = dark ? const Color(0xFF09090F) : Colors.white;
        final card = dark ? const Color(0xFF15151F) : const Color(0xFFF5F6F8);
        final ink = dark ? const Color(0xFFF5F5F7) : const Color(0xFF18181B);
        final muted = dark ? const Color(0xFF9494A8) : const Color(0xFF71717A);
        final line = dark ? const Color(0xFF272733) : const Color(0xFFE4E4E7);
        final accent = dark ? const Color(0xFF8B5CF6) : const Color(0xFF7C3AED);
        final header = colorsOf(find.text('Overview'));
        expect(header.surface, bg);
        expect(header.surfaceContainer, card);
        expect(header.onSurface, ink);
        expect(header.onSurfaceVariant, muted);
        expect(header.outlineVariant, line);
        expect(header.primary, accent);
        expect(
          colorsOf(find.text('Example feature')).brightness,
          Brightness.dark,
        );
        expect(
          colorsOf(find.text('Example feature')).onSurface,
          const Color(0xFFF5F5F7),
        );
        final heroTitle = tester.widget<RichText>(
          find.descendant(
            of: find.text('Example feature'),
            matching: find.byType(RichText),
          ),
        );
        expect(heroTitle.text.style?.color, const Color(0xFFF5F5F7));
        expect(find.byType(ShaderMask), dark ? findsNothing : findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          isNull,
        );
        expect(
          Theme.of(tester.element(find.byType(Scaffold)))
              .scaffoldBackgroundColor,
          bg,
        );

        expect(colorsOf(find.text('Example storyline')).onSurface, ink);
        expect(find.text('Film Details'), findsOneWidget);
        expect(find.text('Filmmakers'), findsOneWidget);
        expect(colorsOf(find.text('Example Director')).surfaceContainer, card);

        await tab('Cast');
        await reveal(find.text('Example Cast'));
        expect(colorsOf(find.text('Example role')).onSurfaceVariant, muted);

        await tab('Trailers');
        await reveal(find.text('Movie trailer'));
        expect(colorsOf(find.text('Movie trailer')).surfaceContainer, card);
        await tester.tap(
          find.ancestor(
            of: find.text('Movie trailer'),
            matching: find.byType(DetailCard),
          ),
        );
        await tester.pumpAndSettle();
        expect(colorsOf(find.byType(DetailVideoDialog)).surfaceContainer, card);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();

        await tab('Reviews');
        await reveal(find.text('Example review'));
        expect(colorsOf(find.text('Example review')).surfaceContainer, card);
        final review = find.text('Write a review');
        await reveal(review);
        await tester.tap(review);
        await tester.pumpAndSettle();
        expect(colorsOf(find.byType(AlertDialog)).primary, accent);
        expect(
          Theme.of(tester.element(find.byType(AlertDialog)))
              .dialogTheme
              .backgroundColor,
          card,
        );
        mode.value = dark ? ThemeMode.light : ThemeMode.dark;
        await tester.pumpAndSettle();
        expect(
          colorsOf(find.byType(AlertDialog)).brightness,
          dark ? Brightness.light : Brightness.dark,
        );
        mode.value = dark ? ThemeMode.dark : ThemeMode.light;
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        await tab('Overview');
        final gallery = find.byWidgetPredicate(
          (widget) =>
              widget is DetailCard && widget.semanticLabel == 'View image 1',
        );
        await reveal(gallery);
        expect(colorsOf(gallery).surfaceContainer, card);
        await tester.tap(gallery);
        await tester.pumpAndSettle();
        final viewer = find.text('1 / 2');
        expect(colorsOf(viewer).surface, bg);
        await tester.tap(find.byTooltip('Next page'));
        await tester.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();

        await reveal(find.text('Related feature'));
        expect(colorsOf(find.text('Related feature')).surfaceContainer, card);
        await tester.scrollUntilVisible(
          find.text('Back'),
          -420,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(requests, 1);
    },
  );
}
