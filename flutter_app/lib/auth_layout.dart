import 'package:flutter/material.dart';

import 'brand.dart';

class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.heading, required this.child, this.icon});

  final String heading;
  final Widget child;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    const accent = Color(0xFF8B5CF6);
    return Scaffold(
      appBar: AppBar(),
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF211239), Color(0xFF09090F)]
              : const [Color(0xFFEEE6FF), Color(0xFFF8FAFC)],
        )),
        child: SafeArea(child: Center(child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 454),
            child: Card(
              color: dark ? const Color(0xFF15151F) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: theme.colorScheme.outlineVariant)),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      const Flexible(child: MovieBrand(size: 42)),
                      if (icon != null)
                        DecoratedBox(
                          decoration: BoxDecoration(color: accent.withValues(alpha: .13),
                            borderRadius: BorderRadius.circular(11)),
                          child: Padding(padding: const EdgeInsets.all(10),
                            child: Icon(icon, color: theme.colorScheme.primary, size: 21)),
                        ),
                    ]),
                    const SizedBox(height: 18),
                    Text(heading, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 12),
                    child,
                  ],
                ),
              ),
            ),
          ),
        ))),
      ),
    );
  }
}
