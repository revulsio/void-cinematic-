import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/brand.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/movie_api.dart';
import 'package:moviedb_flutter/profile_page.dart';

void main() {
  for (final (width, language, brightness) in [
    (320.0, 'mn', Brightness.dark),
    (1400.0, 'en', Brightness.light),
  ]) {
    testWidgets('profile renders, edits and previews at $width', (tester) async {
      cinemaLanguage = language;
      await tester.binding.setSurfaceSize(Size(width, 900));
      var displayName = 'Profile owner';
      final requests = <Uri>[];
      final api = MovieApi(client: MockClient((request) async {
        requests.add(request.url);
        if (request.method == 'POST') {
          displayName = (jsonDecode(request.body) as Map)['display_name'] as String;
          return http.Response('{"ok":true}', 200);
        }
        if (request.url.path.endsWith('/username')) {
          return http.Response('{"available":true}', 200);
        }
        final preview = request.url.queryParameters['preview'] == '1';
        final tab = request.url.queryParameters['tab'];
        return http.Response(jsonEncode({
          'id': 33, 'display_name': displayName, 'username': 'film-fan', 'owner': !preview,
          'member_since': '2020-01-01', if (tab == 'watchlist') 'items': [],
          if (!preview) 'biography': 'Private biography',
          if (!preview) 'top': [
            {'rank': 1, 'movie': {'id': 42, 'title': 'Film title', 'rating': 85, 'year': '2024'}},
          ],
          if (!preview) 'stats': {'watched': 3},
        }), 200);
      }));
      final account = Account(api);
      addTearDown(() async {
        account.dispose();
        api.close();
        cinemaLanguage = 'mn';
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(MaterialApp(theme: cinemaTheme(brightness), home: ProfilePage(account: account)));
      await tester.pumpAndSettle();
      expect(find.text('@film-fan'), findsOneWidget);
      await tester.tap(find.text(language == 'en' ? 'Edit profile' : 'Профайл засах'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Edited profile');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text(language == 'en' ? 'Keep editing' : 'Үргэлжлүүлэн засах'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(language == 'en' ? 'Save' : 'Хадгалах'));
      await tester.pumpAndSettle();
      expect(find.text('Edited profile'), findsOneWidget);
      final previewButton = find.text(language == 'en' ? 'View as visitor' : 'Зочны горимоор харах');
      await tester.ensureVisible(previewButton);
      await tester.tap(previewButton);
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['preview'], '1');
      expect(find.text('Private biography'), findsNothing);
      expect(find.text(language == 'en' ? 'Edit profile' : 'Профайл засах'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
