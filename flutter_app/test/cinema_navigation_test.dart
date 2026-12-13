import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/cinema_navigation.dart';
import 'package:moviedb_flutter/movie_api.dart';

void main() {
  testWidgets('sidebar collapses, exposes tooltips, and preserves navigation callbacks', (tester) async {
    final bytes = await rootBundle.load('assets/void_mark.png');
    String? photo = base64Encode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    var handle = 'movie-viewer';
    final api = MovieApi(client: MockClient((request) async => http.Response(
      jsonEncode({'display_name': 'Movie Viewer', 'username': handle, 'photo': photo}), 200,
    )));
    final account = Account(api)..update({'user': {
      'username': 'viewer', 'full_name': 'Movie Viewer', 'role': 'member',
    }});
    addTearDown(account.dispose);
    addTearDown(api.close);
    var collapsed = false;
    var destination = 0;
    AccountMenuAction? action;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) => CinemaSidebar(language: 'en', account: account,
        selected: destination, collapsed: collapsed,
        onPick: (id) => setState(() => destination = id),
        onAccount: (value) => action = value,
        onLanguage: (_) {}, onTheme: () {},
        onCollapse: () => setState(() => collapsed = !collapsed)),
    ))));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CinemaSidebar)).width, 224);
    expect(find.text('Movie Viewer'), findsOneWidget);
    expect(find.text('@movie-viewer'), findsOneWidget);
    final avatar = find.byWidgetPredicate((widget) => widget is Image && widget.image is MemoryImage);
    expect(tester.getSize(avatar), const Size.square(42));
    expect(find.text('Account'), findsNothing);
    expect(tester.getTopLeft(find.text('Movie Viewer')).dy,
      lessThan(tester.getTopLeft(find.text('EXPLORE')).dy));
    expect(find.text('Admin'), findsNothing);
    await tester.tap(find.text('Void Cinema'));
    expect(destination, 0);
    await tester.tap(find.byTooltip('Profile menu'));
    await tester.pumpAndSettle();
    expect(find.text('My Profile'), findsOneWidget);
    expect(find.text('Account Settings'), findsOneWidget);
    expect(find.text('Privacy Settings'), findsOneWidget);
    expect(find.text('Sign Out'), findsOneWidget);
    await tester.tap(find.text('Edit Profile'));
    await tester.pumpAndSettle();
    expect(action, AccountMenuAction.edit);
    handle = 'updated-viewer';
    photo = null;
    account.invalidateSidebarProfile();
    await tester.pumpAndSettle();
    expect(find.text('@updated-viewer'), findsOneWidget);
    expect(avatar, findsNothing);

    await tester.tap(find.byTooltip('Collapse sidebar'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CinemaSidebar)).width, 72);
    expect(find.text('Void Cinema'), findsNothing);
    await tester.tap(find.byTooltip('Trending'));
    await tester.pumpAndSettle();
    expect(destination, 10);
    expect(tester.takeException(), isNull);
  });
}
