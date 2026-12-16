import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'cinema_hover.dart';
import 'membership.dart';

class ProfileHeader extends StatefulWidget {
  const ProfileHeader({
    super.key,
    required this.cover,
    required this.photo,
    required this.name,
    required this.handle,
    required this.memberSince,
    required this.biography,
    required this.actions,
    required this.changePhotoLabel,
    this.onChangePhoto,
    this.membershipPlan,
    this.membershipAccent,
    this.membershipDesign,
  });

  final String? cover, photo, memberSince, biography;
  final String name, changePhotoLabel;
  final String? handle;
  final Widget actions;
  final VoidCallback? onChangePhoto;
  final Object? membershipPlan;
  final Color? membershipAccent;
  final String? membershipDesign;

  @override
  State<ProfileHeader> createState() => _ProfileHeaderState();
}

class _ProfileHeaderState extends State<ProfileHeader> {
  MemoryImage? cover, photo;
  Future<Color?>? coverColor;
  bool avatarHovered = false, avatarFocused = false;

  MemoryImage? decode(String? encoded) {
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return MemoryImage(base64Decode(encoded));
    } on FormatException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    updateCover();
    photo = decode(widget.photo);
  }

  @override
  void didUpdateWidget(covariant ProfileHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cover != widget.cover) updateCover();
    if (oldWidget.photo != widget.photo) photo = decode(widget.photo);
  }

  void updateCover() {
    cover = decode(widget.cover);
    final bytes = cover?.bytes;
    coverColor = bytes == null ? null : dominantColor(bytes);
  }

  Future<Color?> dominantColor(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 32,
        allowUpscaling: false,
      );
      image = (await codec.getNextFrame()).image;
      final pixels = await image.toByteData();
      if (pixels == null) return null;
      // Group similar colors and weight chromatic samples without letting one
      // brightly colored pixel dominate the entire cover.
      final colors = <int, (double, int, int, int, int)>{};
      for (var index = 0; index + 3 < pixels.lengthInBytes; index += 4) {
        if (pixels.getUint8(index + 3) < 220) continue;
        final r = pixels.getUint8(index);
        final g = pixels.getUint8(index + 1);
        final b = pixels.getUint8(index + 2);
        final high = [r, g, b].reduce((a, b) => a > b ? a : b);
        final low = [r, g, b].reduce((a, b) => a < b ? a : b);
        final key = (r ~/ 48) * 36 + (g ~/ 48) * 6 + b ~/ 48;
        final bucket = colors[key] ?? (0.0, 0, 0, 0, 0);
        colors[key] = (
          bucket.$1 + .4 + (high - low) / 255,
          bucket.$2 + r,
          bucket.$3 + g,
          bucket.$4 + b,
          bucket.$5 + 1,
        );
      }
      if (colors.isEmpty) return null;
      final best = colors.values.reduce((a, b) => a.$1 >= b.$1 ? a : b);
      return Color.fromARGB(
        255,
        best.$2 ~/ best.$5,
        best.$3 ~/ best.$5,
        best.$4 ~/ best.$5,
      );
    } on Exception {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  Widget photograph(ImageProvider provider, {BoxFit fit = BoxFit.cover}) =>
      Image(
        image: provider,
        fit: fit,
        alignment: Alignment.center,
        excludeFromSemantics: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );

  Widget backdrop(BuildContext context, Color accent, double height) {
    final theme = Theme.of(context);
    final background = theme.scaffoldBackgroundColor;
    final dark = theme.brightness == Brightness.dark;
    final tint = Color.lerp(background, accent, dark ? .34 : .20)!;
    final image = cover;
    return SizedBox(
      height: height,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: tint),
            if (image != null)
              Positioned.fill(
                top: -20,
                bottom: -20,
                left: -26,
                right: -26,
                child: RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: 24,
                      sigmaY: 24,
                      tileMode: TileMode.clamp,
                    ),
                    child: photograph(ResizeImage(image, width: 240)),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    tint.withValues(alpha: dark ? .67 : .83),
                    background,
                  ],
                  stops: const [0, .96],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget avatar(BuildContext context, double diameter, Color accent) {
    final theme = Theme.of(context);
    final border = theme.scaffoldBackgroundColor;
    final image = photo;
    final changePhoto = widget.onChangePhoto;
    final content = Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xff161220),
                Color.lerp(accent, const Color(0xff14101e), .45)!,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        if (image == null)
          Center(
            child: Icon(
              LucideIcons.user,
              size: diameter * .36,
              color: Colors.white70,
            ),
          ),
        if (image != null) photograph(image),
        if (changePhoto != null)
          AnimatedOpacity(
            duration: cinemaMotion(context),
            opacity: avatarHovered || avatarFocused ? 1 : 0,
            child: const ColoredBox(
              color: Color(0x7309090f),
              child: Center(
                child: Icon(LucideIcons.camera, color: Colors.white, size: 28),
              ),
            ),
          ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: border,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .22),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: SizedBox.square(
          key: const ValueKey('profile-avatar'),
          dimension: diameter,
          child: ClipOval(
            child: changePhoto == null
                ? content
                : Tooltip(
                    message: widget.changePhotoLabel,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        mouseCursor: SystemMouseCursors.click,
                        onHover: (value) =>
                            setState(() => avatarHovered = value),
                        onFocusChange: (value) =>
                            setState(() => avatarFocused = value),
                        onTap: changePhoto,
                        child: content,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget identity(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.name,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            height: 1.08,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 14,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.handle case final handle?) Text(
              '@$handle',
              style: theme.textTheme.titleMedium?.copyWith(
                color: widget.membershipAccent ?? colors.primary,
              ),
            ),
            MembershipBadge(widget.membershipPlan),
            if (widget.memberSince case final member?)
              Text(
                member,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
        if (widget.biography case final bio? when bio.isNotEmpty) ...[
          const SizedBox(height: 12),
          SelectableText(
            bio,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final desktop = box.maxWidth >= 950;
      final tablet = box.maxWidth >= 620;
      final panorama = widget.membershipDesign == 'panorama';
      final animated = panorama || widget.membershipDesign == 'marquee';
      final coverHeight = (desktop
          ? (box.maxWidth * .32).clamp(420.0, 500.0)
          : tablet
          ? 330.0
          : 248.0) + (panorama ? 62 : 0);
      final diameter = desktop
          ? 152.0
          : tablet
          ? 132.0
          : 112.0;
      final overlap = (diameter + 8) / 2;
      final inset = desktop ? 24.0 : 14.0;
      final theme = Theme.of(context);
      final background = theme.scaffoldBackgroundColor;
      return FutureBuilder<Color?>(
        future: coverColor,
        builder: (context, snapshot) {
          final accent = widget.membershipAccent ?? snapshot.data ?? theme.colorScheme.primary;
          final image = cover;
          final avatarWidget = avatar(context, diameter, accent);
          return Stack(
            children: [
              Positioned(
                top: coverHeight - 8,
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: double.infinity,
                      child: backdrop(context, accent, desktop ? 188 : 156),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: coverHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: Stack(
                    key: const ValueKey('profile-cover'),
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              const Color(0xff12101b),
                              Color.lerp(accent, const Color(0xff151222), .64)!,
                              const Color(0xff111019),
                            ],
                          ),
                        ),
                      ),
                      if (image != null)
                        if (animated && !MediaQuery.disableAnimationsOf(context))
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 1.08, end: 1.0),
                            duration: const Duration(milliseconds: 1500),
                            curve: Curves.easeOutCubic,
                            builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                            child: photograph(image),
                          )
                        else photograph(image),
                      if (animated)
                        DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(
                          center: panorama ? Alignment.topCenter : Alignment.topLeft,
                          radius: 1.1, colors: [accent.withValues(alpha: .30), Colors.transparent],
                        ))),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              const Color(0x1809090f),
                              background.withValues(alpha: .63),
                            ],
                            stops: const [0, .64, 1],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  coverHeight - overlap,
                  inset,
                  18,
                ),
                child: desktop && !panorama
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          avatarWidget,
                          const SizedBox(width: 22),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(top: overlap + 13),
                              child: identity(context),
                            ),
                          ),
                          const SizedBox(width: 18),
                          Flexible(
                            child: Padding(
                              padding: EdgeInsets.only(top: overlap + 15),
                              child: Align(
                                alignment: Alignment.topRight,
                                child: widget.actions,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          avatarWidget,
                          const SizedBox(height: 12),
                          identity(context),
                          const SizedBox(height: 12),
                          widget.actions,
                        ],
                      ),
              ),
            ],
          );
        },
      );
    },
  );
}
