import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/cinema_layout.dart';
import 'package:moviedb_flutter/cinema_navigation.dart';
import 'package:moviedb_flutter/main.dart';
import 'package:moviedb_flutter/movie_api.dart';

void main() {
  testWidgets('saved and liked movies share one grid without duplicate cards', (
    tester,
  ) async {
    final opened = <int?>[];
    final api = MovieApi(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'WATCHLIST': [
              {'id': 1, 'title': 'Saved only'},
              {'id': 2, 'title': 'Saved and liked'},
            ],
            'LIKED': [
              {'id': 2, 'title': 'Saved and liked'},
              {'id': 3, 'title': 'Liked only'},
            ],
          }),
          200,
        ),
      ),
    );
    final account = Account(api);
    addTearDown(api.close);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SavedMovies(
          account: account,
          openMovie: (movie) async {
            opened.add(movie.id);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Saved only'), findsOneWidget);
    expect(find.text('Saved and liked'), findsOneWidget);
    await tester.tap(find.text('Liked only'));
    await tester.pumpAndSettle();
    expect(opened, [3]);
    await tester.tap(find.byType(ChoiceChip).last);
    await tester.pumpAndSettle();
    expect(find.text('Saved only'), findsNothing);
    expect(find.text('Saved and liked'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'LIKED ONLY');
    await tester.pumpAndSettle();
    expect(find.text('Saved and liked'), findsNothing);
    expect(find.text('Liked only'), findsOneWidget);
  });

  test('Catalog columns follow the available width beside either sidebar', () {
    for (final (viewport, min, max) in [
      (480.0, 2, 2),
      (768.0, 3, 4),
      (1024.0, 4, 5),
      (1366.0, 5, 7),
      (1440.0, 6, 7),
      (1920.0, 7, 9),
      (2560.0, 10, 13),
    ]) {
      final inset = CinemaLayout.gutter(viewport);
      final panelWidth = viewport - inset * 2;
      final isDesktop = viewport >= CinemaLayout.desktopBreakpoint;
      final expanded =
          panelWidth - (isDesktop ? CinemaSidebar.expandedWidth : 0);
      final collapsed =
          panelWidth - (isDesktop ? CinemaSidebar.collapsedWidth : 0);
      expect(
        CinemaLayout.columns(expanded),
        inInclusiveRange(min, max),
        reason: 'Expanded sidebar at $viewport',
      );
      expect(
        CinemaLayout.columns(collapsed),
        greaterThanOrEqualTo(CinemaLayout.columns(expanded)),
      );
      expect(CinemaLayout.cardWidth(expanded), inInclusiveRange(140, 240));
    }
  });

  for (final (width, height) in [
    (1366.0, 768.0),
    (1920.0, 1080.0),
    (2560.0, 1440.0),
  ]) {
    testWidgets(
      'Saved fills the ${width.round()}×${height.round()} viewport with 2:3 posters',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, height));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final films = [
          for (int index = 0; index < 20; index++)
            {
              'title': 'Saved movie number $index',
              'year': '2024',
              'id': index + 1,
            },
        ];
        final api = MovieApi(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({'WATCHLIST': films, 'LIKED': []}),
              200,
            ),
          ),
        );
        final account = Account(api);
        addTearDown(account.dispose);
        addTearDown(api.close);

        await tester.pumpWidget(
          MaterialApp(
            home: SavedMovies(account: account, openMovie: (_) async {}),
          ),
        );
        await tester.pumpAndSettle();

        final poster = find.byType(Poster);
        final first = tester.getRect(poster.first);
        final gutter = CinemaLayout.gutter(width);
        final columns = CinemaLayout.columns(width - gutter * 2);
        final last = tester.getRect(poster.at(columns - 1));
        expect(first.left, closeTo(gutter, .01));
        expect(last.right, closeTo(width - gutter, .01));
        expect(last.top, closeTo(first.top, .01));
        expect(first.width / first.height, closeTo(2 / 3, .001));
        expect(first.width, inInclusiveRange(140, 240));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
