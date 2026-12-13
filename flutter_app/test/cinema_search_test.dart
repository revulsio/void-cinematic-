import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/cinema_search.dart';
import 'package:moviedb_flutter/movie_api.dart';

http.Response searchResponse(String title) => http.Response(
  jsonEncode({
    'movies': [
      {'id': 42, 'title': title, 'year': '2024', 'rating': 82},
    ],
  }),
  200,
);

void main() {
  testWidgets(
    'search debounces, ignores stale replies, and opens the selected movie',
    (tester) async {
      final old = Completer<http.Response>();
      final calls = <String>[];
      SearchChoice? choice;
      final api = MovieApi(
        client: MockClient((request) async {
          final query = request.url.queryParameters['q'] ?? '';
          calls.add(query);
          if (query == 'old') return old.future;
          return searchResponse(query == 'new' ? 'New film' : 'Trending film');
        }),
      );
      final memory = CinemaSearchMemory(api);
      addTearDown(memory.dispose);
      addTearDown(api.close);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CinemaSearch(
              memory: memory,
              language: 'en',
              onChoice: (value) => choice = value,
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'old');
      await tester.pump(const Duration(milliseconds: 349));
      expect(calls, ['']);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, ['', 'old']);

      await tester.enterText(find.byType(TextField), 'new');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      old.complete(searchResponse('Old film'));
      await tester.pumpAndSettle();
      expect(find.text('Old film'), findsNothing);
      expect(find.text('New film'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(choice?.kind, SearchKind.movie);
      expect(choice?.title, 'New film');
      expect(memory.recent, ['new']);
    },
  );

  testWidgets('spotlight shows removable history and closes with Escape', (
    tester,
  ) async {
    final api = MovieApi(
      client: MockClient((_) async => searchResponse('Trending film')),
    );
    final memory = CinemaSearchMemory(api)..recent.add('A recent search');
    addTearDown(memory.dispose);
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showCinemaSearch(
                context: context,
                memory: memory,
                language: 'en',
              ),
              child: const Text('Open Spotlight'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Spotlight'));
    await tester.pumpAndSettle();
    expect(find.text('A recent search'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove recent search'));
    await tester.pumpAndSettle();
    expect(memory.recent, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });
}
