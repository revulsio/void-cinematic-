import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'cinema_hover.dart';

const violet = Color(0xff7c3aed);
const indigo = Color(0xff6366f1);
const lavender = Color(0xffa78bfa);
const midnight = Color(0xff0b0b12);

final cinemaActionIcons = ActionIconThemeData(
  backButtonIconBuilder: (_) => const Icon(LucideIcons.arrowLeft, size: 21),
  closeButtonIconBuilder: (_) => const Icon(LucideIcons.x, size: 21),
  drawerButtonIconBuilder: (_) => const Icon(LucideIcons.menu, size: 22),
  endDrawerButtonIconBuilder: (_) => const Icon(LucideIcons.menu, size: 22),
);

TextStyle cinemaText(FontWeight weight, [TextStyle? base]) {
  final style = base ?? const TextStyle();
  if (weight == FontWeight.w500 || weight == FontWeight.w900) {
    return style.copyWith(fontFamily: 'RobotoCondensed', fontWeight: weight);
  }
  return GoogleFonts.robotoCondensed(textStyle: style, fontWeight: weight);
}

TextTheme cinemaTextTheme(TextTheme base) => base.copyWith(
  displayLarge: cinemaText(FontWeight.w900, base.displayLarge),
  displayMedium: cinemaText(FontWeight.w900, base.displayMedium),
  displaySmall: cinemaText(FontWeight.w900, base.displaySmall),
  headlineLarge: cinemaText(FontWeight.w700, base.headlineLarge),
  headlineMedium: cinemaText(FontWeight.w700, base.headlineMedium),
  headlineSmall: cinemaText(FontWeight.w700, base.headlineSmall),
  titleLarge: cinemaText(FontWeight.w700, base.titleLarge),
  titleMedium: cinemaText(FontWeight.w700, base.titleMedium),
  titleSmall: cinemaText(FontWeight.w700, base.titleSmall),
  bodyLarge: cinemaText(FontWeight.w400, base.bodyLarge),
  bodyMedium: cinemaText(FontWeight.w400, base.bodyMedium),
  bodySmall: cinemaText(FontWeight.w400, base.bodySmall),
  labelLarge: cinemaText(FontWeight.w500, base.labelLarge),
  labelMedium: cinemaText(FontWeight.w500, base.labelMedium),
  labelSmall: cinemaText(FontWeight.w500, base.labelSmall),
);

ThemeData cinemaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: violet, brightness: brightness)
      .copyWith(
        primary: dark ? lavender : violet,
        onPrimary: dark ? midnight : Colors.white,
        secondary: dark ? const Color(0xffa5b4fc) : const Color(0xff5145cd),
        surface: dark ? const Color(0xff171722) : Colors.white,
      );
  final theme = ThemeData(
    actionIconTheme: cinemaActionIcons,
    colorScheme: scheme,
    brightness: brightness,
    hoverColor: scheme.primary.withValues(alpha: .10),
    focusColor: scheme.primary.withValues(alpha: .17),
    highlightColor: scheme.primary.withValues(alpha: .20),
    textButtonTheme: TextButtonThemeData(style: ButtonStyle(overlayColor: cinemaOverlay(scheme.primary))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: ButtonStyle(overlayColor: cinemaOverlay(scheme.primary))),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ButtonStyle(overlayColor: cinemaOverlay(scheme.primary))),
    iconButtonTheme: IconButtonThemeData(style: ButtonStyle(overlayColor: cinemaOverlay(scheme.primary))),
    scaffoldBackgroundColor: dark ? midnight : const Color(0xfff8fafc),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? midnight : const Color(0xfff8fafc),
      elevation: 0,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ).copyWith(overlayColor: cinemaOverlay(scheme.onPrimary)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.secondaryContainer,
    ),
  );
  return theme.copyWith(
    textTheme: cinemaTextTheme(theme.textTheme),
    primaryTextTheme: cinemaTextTheme(theme.primaryTextTheme),
  );
}

class MovieBrand extends StatelessWidget {
  const MovieBrand({super.key, this.size = 36, this.wordmark = true, this.sidebar = false});
  final double size;
  final bool wordmark;
  final bool sidebar;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: sidebar ? 22 : size * .52, letterSpacing: -.35,
      color: sidebar ? Theme.of(context).colorScheme.onSurface : null,
    );
    final title = Text.rich(
      TextSpan(children: [
        const TextSpan(text: 'Void '),
        TextSpan(text: 'Cinema', style: TextStyle(color: Theme.of(context).colorScheme.primary)),
      ]),
      style: sidebar ? style.copyWith(fontFamily: 'RobotoCondensed', fontWeight: FontWeight.w800)
        : cinemaText(FontWeight.w900, style),
      maxLines: 1, overflow: TextOverflow.ellipsis,
    );
    return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(size * .26),
        child: Image.asset(
          'assets/void_mark.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          excludeFromSemantics: wordmark,
          semanticLabel: wordmark ? null : 'Void Cinema',
        ),
      ),
      if (wordmark) ...[
        const SizedBox(width: 10),
        Flexible(
          child: sidebar ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: title) : title,
        ),
      ],
    ],
    );
  }
}

extension MovieDetailContrast on ColorScheme {
  // The standard muted light color clears 4.5:1 on white, but not on cards.
  Color get onDetailCardMuted => brightness == Brightness.light
      ? const Color(0xFF707079)
      : onSurfaceVariant;
}

/// A route-level palette derived from the live application theme.
class MovieDetailTheme extends StatelessWidget {
  const MovieDetailTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final colors = base.colorScheme.copyWith(
      surface: dark ? const Color(0xFF09090F) : Colors.white,
      surfaceContainer: dark ? const Color(0xFF15151F) : const Color(0xFFF5F6F8),
      onSurface: dark ? const Color(0xFFF5F5F7) : const Color(0xFF18181B),
      onSurfaceVariant: dark ? const Color(0xFF9494A8) : const Color(0xFF71717A),
      outlineVariant: dark ? const Color(0xFF272733) : const Color(0xFFE4E4E7),
      primary: dark ? const Color(0xFF8B5CF6) : violet,
      onPrimary: dark ? Colors.black : Colors.white,
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.outlineVariant),
    );
    return Theme(
      data: base.copyWith(
        colorScheme: colors,
        scaffoldBackgroundColor: colors.surface,
        textTheme: base.textTheme.apply(
          bodyColor: colors.onSurface,
          displayColor: colors.onSurface,
        ),
        appBarTheme: base.appBarTheme.copyWith(
          backgroundColor: colors.surface,
          foregroundColor: colors.onSurface,
        ),
        cardTheme: base.cardTheme.copyWith(color: colors.surfaceContainer),
        dialogTheme: base.dialogTheme.copyWith(
          backgroundColor: colors.surfaceContainer,
          surfaceTintColor: Colors.transparent,
          contentTextStyle: base.textTheme.bodyMedium?.copyWith(
            color: colors.onDetailCardMuted,
          ),
        ),
        inputDecorationTheme: base.inputDecorationTheme.copyWith(
          fillColor: colors.surface,
          border: fieldBorder,
          enabledBorder: fieldBorder,
          focusedBorder: fieldBorder.copyWith(
            borderSide: BorderSide(color: colors.primary, width: 2),
          ),
        ),
      ),
      child: child,
    );
  }
}
