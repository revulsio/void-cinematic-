import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'brand.dart';
import 'cinema_hover.dart';
import 'cinema_layout.dart';

class DetailImage extends StatelessWidget {
  const DetailImage(this.url, {super.key, this.icon = LucideIcons.film,
    this.fit = BoxFit.cover, this.missingLabel});
  final String? url;
  final IconData icon;
  final BoxFit fit;
  final String? missingLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final loading = ColoredBox(
      color: colors.surfaceContainer,
        child: Center(child: Icon(icon, color: colors.onDetailCardMuted, size: 29)),
    );
    final fallback = missingLabel == null ? loading : ColoredBox(
      color: colors.surfaceContainer,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(missingLabel!, textAlign: TextAlign.center,
            style: TextStyle(color: colors.onDetailCardMuted)),
        ),
      ),
    );
    if (url == null || url!.isEmpty) return fallback;
    return Image.network(url!, width: double.infinity, height: double.infinity,
      fit: fit, frameBuilder: (context, child, frame, synchronous) =>
        synchronous ? child : Stack(fit: StackFit.expand, children: [
          loading,
          AnimatedOpacity(opacity: frame == null ? 0 : 1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero : const Duration(milliseconds: 220), child: child),
        ]),
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class DetailScore extends StatelessWidget {
  static const _rating = Color(0xFFFBBF24);
  const DetailScore({super.key, required this.score, required this.source});
  final num score;
  final String? source;

  @override
  Widget build(BuildContext context) => Semantics(
    label: [source, '${score.round()}%'].nonNulls.join(' '),
    excludeSemantics: true,
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: score.clamp(0, 100) / 100),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero : const Duration(milliseconds: 780),
      curve: Curves.easeOutCubic,
      builder: (_, value, _) => SizedBox.square(
        dimension: 58,
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(child: CircularProgressIndicator(value: value,
            strokeWidth: 3, strokeCap: StrokeCap.round,
            color: _rating, backgroundColor: Theme.of(context).colorScheme.outlineVariant)),
          Text('${(value * 100).round()}%', style: cinemaText(FontWeight.w700,
            const TextStyle(fontSize: 15, color: _rating))),
        ]),
      ),
    ),
  );
}

class DetailSection extends StatelessWidget {
  const DetailSection({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: cinemaText(FontWeight.w700,
        const TextStyle(fontSize: 24, letterSpacing: -.65))),
      const SizedBox(height: 16),
      child,
    ],
  );
}

class DetailRail extends StatefulWidget {
  static const scrollbarInset = 9.0;
  const DetailRail({super.key, required this.count, required this.height,
    required this.width, required this.itemBuilder});
  final int count;
  final double height, width;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<DetailRail> createState() => _DetailRailState();
}

class _DetailRailState extends State<DetailRail> {
  final controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void move(int direction, double viewport) {
    final position = controller.position;
    final next = (position.pixels + viewport * .8 * direction)
      .clamp(0.0, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(next);
    } else {
      controller.animateTo(next, duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final colors = Theme.of(context).colorScheme;
    final width = math.min(widget.width, box.maxWidth);
    final overflow = widget.count * (width + 14) - 14 > box.maxWidth;
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (overflow && box.maxWidth >= 600)
        Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: () => move(-1, box.maxWidth),
            color: colors.onSurfaceVariant,
            tooltip: MaterialLocalizations.of(context).previousPageTooltip,
            icon: const Icon(LucideIcons.chevronLeft)),
          IconButton(onPressed: () => move(1, box.maxWidth),
            color: colors.onSurfaceVariant,
            tooltip: MaterialLocalizations.of(context).nextPageTooltip,
            icon: const Icon(LucideIcons.chevronRight)),
        ]),
      SizedBox(height: widget.height, child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: {...ScrollConfiguration.of(context).dragDevices,
            PointerDeviceKind.mouse}),
        child: Scrollbar(controller: controller,
          child: ListView.separated(controller: controller,
            primary: false, scrollDirection: Axis.horizontal,
            itemCount: widget.count, padding: const EdgeInsets.only(bottom: DetailRail.scrollbarInset),
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) => SizedBox(width: width,
              child: widget.itemBuilder(context, index)))),
      )),
    ]);
  });
}

class DetailCard extends StatelessWidget {
  const DetailCard({super.key, required this.image, required this.onTap,
    this.title, this.subtitle, this.semanticLabel, this.movieTitle = false});
  final Widget image;
  final String? title, subtitle, semanticLabel;
  final bool movieTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CinemaHoverCard(
      onTap: onTap, label: semanticLabel,
      builder: (context, active) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (movieTitle)
          AspectRatio(aspectRatio: CinemaLayout.posterAspectRatio,
            child: CinemaHoverImage(active: active, child: image))
        else
          Expanded(child: CinemaHoverImage(active: active, child: image)),
        if (title != null) Padding(padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title!, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: cinemaText(movieTitle ? FontWeight.w900 : FontWeight.w700,
                TextStyle(color: active ? colors.primary : colors.onSurface))),
            if (subtitle != null) Text(subtitle!, maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.onDetailCardMuted)),
          ])),
      ]),
    );
  }
}

class DetailTabHeader extends SliverPersistentHeaderDelegate {
  DetailTabHeader({required this.child});
  final Widget child;

  @override
  double get minExtent => 53;
  @override
  double get maxExtent => 53;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;

  @override
  bool shouldRebuild(covariant DetailTabHeader oldDelegate) => oldDelegate.child != child;
}

class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key, required this.inset, required this.wide,
    required this.loadingLabel});
  final double inset;
  final bool wide;
  final String loadingLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget block(double width, double height) =>
    Container(width: width, height: height, decoration: BoxDecoration(
      color: colors.surfaceContainer, borderRadius: BorderRadius.circular(10)));

    return Semantics(label: loadingLabel,
    child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(inset, 10, inset, 40),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        BackButton(onPressed: () => Navigator.maybePop(context)),
        if (!MediaQuery.disableAnimationsOf(context))
          LinearProgressIndicator(minHeight: 2, color: colors.primary,
            backgroundColor: colors.surfaceContainer),
        SizedBox(height: wide ? 110 : 56),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          block(wide ? 222 : 104, wide ? 333 : 156),
          SizedBox(width: wide ? 38 : 15),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            block(145, 16), const SizedBox(height: 13),
            block(wide ? 490 : 220, wide ? 64 : 39),
            const SizedBox(height: 14), block(210, 23),
          ])),
        ]),
        const SizedBox(height: 27), block(245, 42),
        const SizedBox(height: 36), Divider(color: colors.outlineVariant),
        const SizedBox(height: 20), block(130, 25),
        const SizedBox(height: 16), block(520, 15),
        const SizedBox(height: 10), block(390, 15),
      ])));
  }
}

class DetailReveal extends StatelessWidget {
  const DetailReveal({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? child
    : TweenAnimationBuilder<double>(tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 350), curve: Curves.easeOut,
        child: child, builder: (_, value, child) => Opacity(opacity: value,
          child: Transform.translate(offset: Offset(0, (1 - value) * 10), child: child)));
}
