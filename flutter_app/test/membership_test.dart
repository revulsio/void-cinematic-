import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moviedb_flutter/account.dart';
import 'package:moviedb_flutter/cinema_router.dart';
import 'package:moviedb_flutter/language.dart';
import 'package:moviedb_flutter/membership.dart';
import 'package:moviedb_flutter/movie_api.dart';

void main() {
  test(
    'membership and checkout deep links restore browser route state',
    () async {
      final parser = CinemaRouteParser();
      final membership = Uri.parse('/membership');
      final checkout = Uri.parse('/membership/checkout?reference=VOID-SUB-1');
      final direct = await parser.parseRouteInformation(
        RouteInformation(uri: checkout),
      );
      expect(direct.routes, [Uri.parse('/'), membership, checkout]);
      expect(direct.browserParent, isFalse);
      final back = await parser.parseRouteInformation(
        RouteInformation(uri: membership),
      );
      expect(back.routes.last, membership);
      final forward = await parser.parseRouteInformation(
        parser.restoreRouteInformation((
          routes: direct.routes,
          browserParent: true,
        )),
      );
      expect(forward.routes, direct.routes);
      expect(forward.browserParent, isTrue);
    },
  );

  testWidgets(
    'demo checkout decodes provider QR and polls before verified activation',
    (tester) async {
      final original = cinemaLanguage;
      cinemaLanguage = 'en';
      addTearDown(() => cinemaLanguage = original);
      var paid = false;
      var creates = 0;
      var checks = 0;
      final invoice = {
        'reference': 'VOID-SUB-1',
        'amount': 4900,
        'plan': 'plus',
        'expires_at': DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
        'payment_url': 'https://mdpay-web.vercel.app/pay/demo',
        'qr_code': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAADElEQVQImWNgYGAAAAAEAAGjChXjAAAAAElFTkSuQmCC',
      };
      final api = MovieApi(
        client: MockClient((request) async {
          if (request.url.path == '/api/membership/checkout') {
            creates++;
            expect(jsonDecode(request.body)['provider'], 'mdpay');
          }
          if (request.url.path == '/api/membership/invoice' &&
              request.method == 'POST') {
            paid = ++checks == 2;
          }
          final Object response = switch (request.url.path) {
            '/api/membership' => {
              'membership': {'plan': paid ? 'plus' : 'free'},
              'plans': [
                {'id': 'free', 'amount': 0},
                {'id': 'plus', 'amount': 4900},
              ],
              'history': [],
              'demo_checkout_enabled': true,
              'qpay_checkout_enabled': true,
            },
            '/api/membership/checkout' => {
              'invoice': {...invoice, 'status': 'PENDING'},
            },
            '/api/membership/invoice' => {
              'invoice': {...invoice, 'status': paid ? 'PAID' : 'PENDING'},
            },
            _ => throw StateError('Unexpected request: ${request.url.path}'),
          };
          return http.Response(jsonEncode(response), 200);
        }),
      );
      final account = Account(api);
      addTearDown(account.dispose);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(home: MembershipPage(account: account)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start demo checkout'));
      await tester.pumpAndSettle();
      expect(creates, 1);
      expect(
        tester.widget<Image>(find.byType(Image)).image,
        isA<MemoryImage>(),
      );
      expect(find.text('Reference: VOID-SUB-1'), findsOneWidget);
      expect(find.text('Cancel checkout'), findsOneWidget);
      expect(find.text('Demo payment verified'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(checks, 1);
      await tester.tap(find.text('Check payment'));
      await tester.pumpAndSettle();
      expect(find.text('Demo payment verified'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(checks, 2);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Renew manually'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
