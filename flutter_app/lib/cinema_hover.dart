import 'package:flutter/material.dart';

Duration cinemaMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 170);

WidgetStateProperty<Color?> cinemaOverlay(Color accent) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return null;
      if (states.contains(WidgetState.pressed)) {
        return accent.withValues(alpha: .22);
      }
      if (states.contains(WidgetState.focused)) {
        return accent.withValues(alpha: .18);
      }
      if (states.contains(WidgetState.hovered)) {
        return accent.withValues(alpha: .11);
      }
      return null;
    });

class CinemaHoverCard extends StatefulWidget {
  const CinemaHoverCard({
    super.key,
    required this.onTap,
    required this.builder,
    this.label,
    this.quickAction,
  });
  final VoidCallback onTap;
  final Widget Function(BuildContext, bool) builder;
  final String? label;
  final Widget? quickAction;

  @override
  State<CinemaHoverCard> createState() => _CinemaHoverCardState();
}

class _CinemaHoverCardState extends State<CinemaHoverCard> {
  bool hovered = false;
  bool focused = false;
  bool pressed = false;

  @override
  Widget build(BuildContext context) {
    final active = hovered || focused;
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: AnimatedScale(
        duration: cinemaMotion(context),
        scale: pressed
            ? .985
            : hovered
            ? 1.025
            : 1,
        child: Material(
          color: colors.surfaceContainer,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
            Semantics(
                    label: widget.label,
                    button: true,
                    child: InkWell(
                      mouseCursor: SystemMouseCursors.click,
                      borderRadius: radius,
                      onTap: widget.onTap,
                      onFocusChange: (value) => setState(() => focused = value),
                      onHighlightChanged: (value) =>
                          setState(() => pressed = value),
                      overlayColor: cinemaOverlay(colors.primary),
                    child: widget.builder(context, active),
                    ),
                  ),
              if (hovered && widget.quickAction != null)
                Positioned(top: 6, right: 6, child: widget.quickAction!),
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: cinemaMotion(context),
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color: active ? colors.primary : colors.outlineVariant,
                        width: focused ? 2 : 1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CinemaHoverImage extends StatelessWidget {
  const CinemaHoverImage({
    super.key,
    required this.active,
    required this.child,
  });
  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Stack(
      fit: StackFit.expand,
      children: [
        AnimatedScale(
          duration: cinemaMotion(context),
          scale: active ? 1.035 : 1,
          child: child,
        ),
        IgnorePointer(
          child: AnimatedContainer(
            duration: cinemaMotion(context),
            color: Colors.white.withValues(alpha: active ? .065 : 0),
          ),
        ),
      ],
    ),
  );
}
