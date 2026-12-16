import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'account.dart';
import 'brand.dart';
import 'cinema_hover.dart';
import 'membership.dart';

String navText(String language, String english, String mongolian) =>
    language == 'en' ? english : mongolian;

class CinemaChrome {
  CinemaChrome(BuildContext context)
      : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get background => dark ? const Color(0xFF09090F) : const Color(0xFFF8FAFC);
  Color get sidebar => dark ? const Color(0xFF101016) : Colors.white;
  Color get surface => dark ? const Color(0xFF17171F) : const Color(0xFFF5F3FA);
  Color get border => dark ? const Color(0xFF272733) : const Color(0xFFE5E0EE);
  Color get text => dark ? const Color(0xFFF5F5F7) : const Color(0xFF20202B);
  Color get muted => dark ? const Color(0xFF9494A8) : const Color(0xFF625D73);
  Color get accent => dark ? const Color(0xFFA78BFA) : violet;
}

typedef CinemaDestination = (int id, IconData icon, String title);

class CinemaSidebar extends StatelessWidget {
  const CinemaSidebar({super.key, required this.language, required this.account,
    required this.selected, required this.collapsed, required this.onPick,
    required this.onLanguage, required this.onTheme, required this.onAccount, this.onCollapse, this.onUpgrade});

  static const expandedWidth = 224.0;
  static const collapsedWidth = 72.0;
  final String language;
  final Account account;
  final int selected;
  final bool collapsed;
  final ValueChanged<int> onPick;
  final ValueChanged<String> onLanguage;
  final VoidCallback onTheme;
  final VoidCallback? onCollapse;
  final VoidCallback? onUpgrade;
  final ValueChanged<AccountMenuAction> onAccount;

  String label(String en, String mn) => navText(language, en, mn);

  @override
  Widget build(BuildContext context) {
    final colors = CinemaChrome(context);
    final groups = <String, List<CinemaDestination>>{
      label('Explore', 'Судлах'): [
        (0, LucideIcons.house, label('Home', 'Нүүр')),
        (1, LucideIcons.compass, label('Discover', 'Хайлт')),
        (2, LucideIcons.layoutGrid, label('Genres', 'Төрөл')),
        (9, LucideIcons.clapperboard, label('Trailers', 'Трейлер')),
        (10, LucideIcons.trendingUp, label('Trending', 'Эрэлттэй')),
        (3, LucideIcons.flame, label('Thriller', 'Триллер')),
      ],
      label('Library', 'Сан'): [
        (4, LucideIcons.bookmark, label('Saved', 'Хадгалсан')),
        (12, LucideIcons.history, label('Search History', 'Хайлтын түүх')),
      ],
      label('Personal', 'Хувийн'): [
        (5, LucideIcons.sparkles, label('AI Guide', 'AI зөвлөх')),
        (7, LucideIcons.settings2, label('Settings', 'Тохиргоо')),
        if (account.admin) (8, LucideIcons.shieldCheck, label('Admin', 'Админ')),
      ],
    };
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return AnimatedContainer(
      duration: disableAnimations ? Duration.zero : const Duration(milliseconds: 190),
      curve: Curves.easeOutCubic,
      width: collapsed ? collapsedWidth : expandedWidth,
      decoration: BoxDecoration(color: colors.sidebar,
        border: Border(right: BorderSide(color: colors.border))),
      child: ClipRect(child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: disableAnimations ? Duration.zero : const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        builder: (context, progress, child) => Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(-16 * (1 - progress), 0),
            child: child,
          ),
        ),
        child: LayoutBuilder(builder: (context, box) {
        final compact = box.maxWidth < 208;
        final brand = Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => onPick(0), mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(10),
            overlayColor: cinemaOverlay(colors.accent),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: MovieBrand(size: 40, wordmark: !compact, sidebar: true),
            ),
          ),
        );
        final collapse = onCollapse == null ? null : IconButton(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          onPressed: onCollapse,
          tooltip: collapsed ? label('Expand sidebar', 'Цэс дэлгэх')
            : label('Collapse sidebar', 'Цэс хураах'),
          icon: Icon(compact ? LucideIcons.panelLeftOpen : LucideIcons.panelLeftClose, size: 19),
        );
        return Column(children: [
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(10, 12, 10, 0), children: [
            if (compact) Center(child: brand)
            else Row(children: [Expanded(child: brand), ?collapse]),
            const SizedBox(height: 12),
            _SidebarProfile(
              account: account, compact: compact, language: language,
              onSelected: onAccount,
            ),
            if (compact && collapse != null) ...[
              const SizedBox(height: 6),
              Center(child: collapse),
            ],
            if (onUpgrade case final upgrade?)
              CinemaNavItem(icon: LucideIcons.crown, compact: compact,
                title: label('Upgrade Membership', 'Гишүүнчлэл ахиулах'), onTap: upgrade),
            for (final group in groups.entries) ...[
              if (compact)
                Divider(height: 12, indent: 9, endIndent: 9, color: colors.border)
              else
                Padding(padding: const EdgeInsets.fromLTRB(10, 13, 0, 5),
                  child: Text(group.key.toUpperCase(), style: cinemaText(FontWeight.w700,
                    TextStyle(color: colors.muted, fontSize: 11, letterSpacing: 1.05)))),
              for (final (id, icon, title) in group.value)
                CinemaNavItem(icon: icon, title: title, compact: compact,
                  selected: id == selected, onTap: () => onPick(id)),
            ],
          ])),
          Padding(padding: const EdgeInsets.fromLTRB(10, 5, 10, 10), child: Column(children: [
            Divider(height: 8, color: colors.border),
            PopupMenuButton<String>(
              tooltip: label('Language', 'Хэл'), initialValue: language, onSelected: onLanguage,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'mn', child: Text('Монгол')),
                PopupMenuItem(value: 'en', child: Text('English')),
              ],
              child: SizedBox(height: 39, child: Row(
                mainAxisAlignment: compact ? MainAxisAlignment.center : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 11),
                  Icon(LucideIcons.globe, size: 20, color: colors.muted),
                  if (!compact) ...[const SizedBox(width: 12),
                    Flexible(child: Text('${label('Language', 'Хэл')} · ${language.toUpperCase()}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: cinemaText(FontWeight.w500)))],
                ]))),
            CinemaNavItem(icon: LucideIcons.sunMoon, title: label('Switch theme', 'Горим солих'),
              compact: compact, onTap: onTheme),
          ])),
        ]);
        }),
      )),
    );
  }
}

class _SidebarProfile extends StatefulWidget {
  const _SidebarProfile({required this.account, required this.compact,
    required this.language, required this.onSelected});
  final Account account;
  final bool compact;
  final String language;
  final ValueChanged<AccountMenuAction> onSelected;

  @override
  State<_SidebarProfile> createState() => _SidebarProfileState();
}

class _SidebarProfileState extends State<_SidebarProfile> {
  bool hovered = false;

  String label(String en, String mn) => navText(widget.language, en, mn);

  Widget avatar(String? encoded, String displayName, CinemaChrome colors) {
    Widget result = Center(child: displayName.isEmpty
      ? Icon(LucideIcons.userRound, color: colors.accent, size: 21)
      : Text(displayName.characters.first.toUpperCase(),
          style: cinemaText(FontWeight.w700, TextStyle(color: colors.accent, fontSize: 16))));
    if (encoded != null && encoded.isNotEmpty) {
      try {
        final fallback = result;
        result = Image.memory(base64Decode(encoded), fit: BoxFit.cover,
          excludeFromSemantics: true, errorBuilder: (_, _, _) => fallback);
      } on FormatException {
        // Keep the initials if a stale image cannot be decoded.
      }
    }
    return ClipOval(child: SizedBox.square(dimension: 42,
      child: ColoredBox(color: colors.accent.withValues(alpha: .15), child: result)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.account,
    builder: (context, _) {
      final account = widget.account;
      final signedIn = account.username != null;
      final colors = CinemaChrome(context);
      final radius = BorderRadius.circular(11);
      return FutureBuilder(
        key: ValueKey(account.username),
        future: account.sidebarProfile,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final name = signedIn
            ? (profile?['display_name'] as String? ?? account.user?['full_name'] as String? ?? '')
            : label('Sign in', 'Нэвтрэх');
          final handle = profile?['username'] as String? ?? account.user?['profile_username'] as String?;
          final content = Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 3 : 8, vertical: 6),
            child: Row(mainAxisAlignment: widget.compact ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
              avatar(profile?['photo'] as String?, signedIn ? name : '', colors),
              if (!widget.compact) ...[
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: cinemaText(FontWeight.w700, TextStyle(color: colors.text, fontSize: 15))),
                    if (signedIn)
                      Row(children: [
                        if (visibleProfileHandle(handle) != null) Flexible(child: Text('@$handle', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: cinemaText(FontWeight.w500, TextStyle(color: colors.muted, fontSize: 13)))),
                        MembershipBadge((profile?['membership'] as Map?)?['plan']),
                      ]),
                  ])),
                Icon(LucideIcons.chevronDown, size: 16, color: colors.muted),
              ],
            ]),
          );

          return MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => hovered = true),
            onExit: (_) => setState(() => hovered = false),
            child: AnimatedContainer(
              duration: cinemaMotion(context),
              decoration: BoxDecoration(borderRadius: radius,
                color: hovered ? Color.alphaBlend(colors.accent.withValues(alpha: .10), colors.surface) : colors.surface,
                border: Border.all(color: hovered ? colors.accent.withValues(alpha: .44) : colors.border)),
              child: signedIn
                ? PopupMenuButton<AccountMenuAction>(
                    tooltip: label('Profile menu', 'Профайлын цэс'), borderRadius: radius,
                    position: PopupMenuPosition.under, offset: const Offset(0, 6),
                    onSelected: widget.onSelected, child: content,
                    itemBuilder: (_) => [
                      menu(AccountMenuAction.profile, LucideIcons.userRound, label('My Profile', 'Миний профайл')),
                      menu(AccountMenuAction.edit, LucideIcons.pencil, label('Edit Profile', 'Профайл засах')),
                      menu(AccountMenuAction.settings, LucideIcons.settings, label('Account Settings', 'Бүртгэлийн тохиргоо')),
                      menu(AccountMenuAction.privacy, LucideIcons.shield, label('Privacy Settings', 'Нууцлалын тохиргоо')),
                      const PopupMenuDivider(),
                      menu(AccountMenuAction.signOut, LucideIcons.logOut, label('Sign Out', 'Гарах')),
                    ],
                  )
                : Tooltip(message: label('Sign in', 'Нэвтрэх'), child: InkWell(
                    borderRadius: radius, mouseCursor: SystemMouseCursors.click,
                    onTap: () => widget.onSelected(AccountMenuAction.signIn), child: content,
                  )),
            ),
          );
        },
      );
    },
  );

  PopupMenuItem<AccountMenuAction> menu(AccountMenuAction value, IconData icon, String title) =>
    PopupMenuItem(value: value, mouseCursor: SystemMouseCursors.click,
      child: Row(children: [Icon(icon, size: 17), const SizedBox(width: 10), Text(title)]));
}

class CinemaNavItem extends StatefulWidget {
  const CinemaNavItem({super.key, required this.icon, required this.title, required this.compact,
    required this.onTap, this.selected = false, this.subtitle, this.avatar});

  final IconData icon;
  final String title;
  final bool compact, selected;
  final String? subtitle, avatar;
  final VoidCallback onTap;

  @override
  State<CinemaNavItem> createState() => _CinemaNavItemState();
}

class _CinemaNavItemState extends State<CinemaNavItem> {
  bool hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = CinemaChrome(context);
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 170);
    final child = Semantics(selected: widget.selected, button: true,
      label: widget.compact ? widget.title : null,
      child: InkWell(borderRadius: BorderRadius.circular(9), onTap: widget.onTap,
        mouseCursor: SystemMouseCursors.click,
        focusColor: colors.accent.withValues(alpha: .23),
        onHover: (active) => setState(() => hover = active),
        child: AnimatedContainer(duration: duration, height: widget.subtitle == null ? 40 : 49,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(9),
            color: widget.selected ? colors.accent.withValues(alpha: hover ? .20 : .12)
              : hover ? colors.accent.withValues(alpha: .08) : Colors.transparent),
          child: Stack(alignment: Alignment.centerLeft, children: [
            AnimatedContainer(duration: duration, width: 2,
              height: widget.selected ? 22 : 0, decoration: BoxDecoration(
                color: colors.accent, borderRadius: BorderRadius.circular(2))),
            Row(mainAxisAlignment: widget.compact ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (!widget.compact) const SizedBox(width: 11),
                AnimatedScale(duration: duration, scale: hover || widget.selected ? 1.08 : 1,
                  child: widget.avatar == null
                    ? Icon(widget.icon, size: 21, color: widget.selected ? colors.accent : colors.muted)
                    : CircleAvatar(radius: 13, backgroundColor: colors.accent.withValues(alpha: .15),
                        child: Text(widget.avatar!, style: cinemaText(FontWeight.w700,
                          TextStyle(color: colors.accent, fontSize: 13))))),
                if (!widget.compact) ...[
                  const SizedBox(width: 12),
                  Expanded(child: Column(mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: cinemaText(FontWeight.w500, TextStyle(
                          color: widget.selected || hover ? colors.text : colors.muted, fontSize: 15))),
                      if (widget.subtitle case final subtitle?)
                        Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: colors.muted)),
                    ])),
                  const SizedBox(width: 6),
                ],
              ]),
          ]))));
    return widget.compact ? Tooltip(message: widget.title, child: child) : child;
  }
}
