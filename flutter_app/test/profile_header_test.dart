import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moviedb_flutter/brand.dart';
import 'package:moviedb_flutter/profile_header.dart';

void main() {
  for (final (width, coverHeight, diameter, brightness) in [
    (1200.0, 360.0, 152.0, Brightness.dark),
    (760.0, 278.0, 132.0, Brightness.light),
    (320.0, 210.0, 112.0, Brightness.dark),
  ]) {
    testWidgets('profile cover and avatar geometry at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final bytes = await rootBundle.load('assets/void_mark.png');
      final image = base64Encode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      var edits = 0;
      await tester.pumpWidget(MaterialApp(
        theme: cinemaTheme(brightness),
        home: Scaffold(body: SingleChildScrollView(child: ProfileHeader(
          cover: image, photo: image, name: 'Profile owner', handle: '@movie-fan',
          biography: 'A biography beside the avatar.', memberSince: 'Member since 2020',
          changePhotoLabel: 'Change profile photo', onChangePhoto: () => edits++,
          actions: const Text('Profile actions'),
        ))),
      ));
      await tester.pump();
      final cover = find.byKey(const ValueKey('profile-cover'));
      final avatar = find.byKey(const ValueKey('profile-avatar'));
      expect(tester.getSize(cover).height, coverHeight);
      expect(tester.getSize(avatar), Size.square(diameter));
      expect(tester.getCenter(avatar).dy, tester.getBottomLeft(cover).dy);
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(find.ancestor(of: avatar, matching: find.byType(ImageFiltered)), findsNothing);
      if (width == 1200) {
        expect(tester.getTopLeft(find.text('Profile owner')).dx,
          greaterThan(tester.getTopRight(avatar).dx));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(avatar));
        await tester.pump();
        final overlay = find.descendant(of: avatar, matching: find.byType(AnimatedOpacity));
        expect(tester.widget<AnimatedOpacity>(overlay).opacity, 1);
        await mouse.removePointer();
      }
      await tester.tap(avatar);
      expect(edits, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
