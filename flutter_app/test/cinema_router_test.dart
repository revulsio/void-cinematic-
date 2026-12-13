import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moviedb_flutter/cinema_router.dart';

class TestHistory extends RouteInformationProvider with ChangeNotifier {
  final entries = [RouteInformation(uri: Uri(path: '/'))];
  int index = 0;

  @override
  RouteInformation get value => entries[index];

  @override
  void routerReportsNewRouteInformation(RouteInformation information, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    if (type == RouteInformationReportingType.neglect || information.uri == value.uri) {
      entries[index] = information;
      return;
    }
    entries.removeRange(index + 1, entries.length);
    entries.add(information);
    index++;
  }

  void move(int amount) {
    index += amount;
    notifyListeners();
  }
}

void main() {
  testWidgets('browser history restores the route stack without duplicate entries', (tester) async {
    final history = TestHistory();
    final parser = CinemaRouteParser();
    final paths = ['/', '/discover?q=void&y1=2001', '/movie/42?tab=2', '/actor/7'];
    final router = CinemaRouter((uri, context) {
      final index = paths.indexOf(uri.toString());
      return Scaffold(body: Column(children: [
        Text(uri.toString()),
        if (index >= 0 && index < paths.length - 1)
          TextButton(
            onPressed: () => openCinemaRoute<void>(context,
              Uri.parse(paths[index + 1]), (_) => const SizedBox.shrink()),
            child: const Text('Next'),
          ),
      ]));
    });
    addTearDown(history.dispose);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routeInformationProvider: history,
      routeInformationParser: parser, routerDelegate: router));
    await tester.pumpAndSettle();
    for (final path in paths.skip(1)) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(history.value.uri.toString(), path);
    }
    for (final path in paths.reversed.skip(1)) {
      history.move(-1);
      await tester.pumpAndSettle();
      expect(find.text(path), findsOneWidget);
      expect(history.value.uri.toString(), path);
    }
    for (final path in paths.skip(1)) {
      history.move(1);
      await tester.pumpAndSettle();
      expect(find.text(path), findsOneWidget);
      expect(history.value.uri.toString(), path);
    }
    expect(history.entries.map((entry) => entry.uri.toString()), paths);
  });

  test('fresh detail and profile URLs reconstruct a fallback catalog', () async {
    final parser = CinemaRouteParser();
    for (final location in ['/movie/42?tab=2', '/actor/7', '/profile/9', '/settings', '/search?q=void']) {
      final uri = Uri.parse(location);
      final result = await parser.parseRouteInformation(RouteInformation(uri: uri));
      expect(result.routes, [Uri(path: '/'), uri]);
      expect(result.browserParent, isFalse);
    }
  });
}
