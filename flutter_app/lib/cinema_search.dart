import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'brand.dart';
import 'cinema_navigation.dart';
import 'language.dart';
import 'movie_api.dart';

enum SearchKind { movie, person, genre, query }

class SearchChoice {
  const SearchChoice(this.kind, this.title, [this.data = const {}]);
  final SearchKind kind;
  final String title;
  final Map<String, dynamic> data;
}

class CinemaSearchMemory extends ChangeNotifier {
  CinemaSearchMemory(this.api);

  final MovieApi api;
  late final prefs = SharedPreferencesAsync();
  final recent = <String>[];
  Future<Map<String, dynamic>>? _trending;
  String? _language;
  DateTime? _expires;
  bool _disposed = false;
  bool _edited = false;
  Future<void> _historyWrite = Future.value();

  Future<void> loadHistory() async {
    try {
      final saved = await prefs.getStringList('cinema_search_history');
      if (_disposed || _edited || saved == null) return;
      recent.addAll(saved.take(8));
      notifyListeners();
    } catch (_) {
      // Search still works if device storage is unavailable.
    }
  }

  void remember(String query) {
    final term = query.trim();
    if (term.isEmpty) return;
    _edited = true;
    recent.removeWhere((item) => item.toLowerCase() == term.toLowerCase());
    recent.insert(0, term);
    if (recent.length > 8) recent.removeLast();
    _persist();
  }

  void remove(String term) {
    _edited = true;
    recent.remove(term);
    _persist();
  }

  void clearHistory() {
    _edited = true;
    recent.clear();
    _persist();
  }

  void _persist() {
    notifyListeners();
    final snapshot = List<String>.of(recent);
    _historyWrite = _historyWrite.then((_) async {
      try {
        await prefs.setStringList('cinema_search_history', snapshot);
      } catch (_) {
        // Keep the in-memory history usable if persistence is unavailable.
      }
    });
  }

  Future<Map<String, dynamic>> search(String term) {
    if (term.isNotEmpty) return api.request('/api/search', query: {'q': term});
    final now = DateTime.now();
    if (_trending == null || _language != cinemaLanguage ||
        !now.isBefore(_expires!)) {
      _language = cinemaLanguage;
      _expires = now.add(const Duration(minutes: 5));
      _trending = api.request('/api/search');
    }
    final request = _trending!;
    return request.catchError((Object error) {
      if (identical(_trending, request)) _trending = null;
      throw error;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Future<SearchChoice?> showCinemaSearch({
  required BuildContext context,
  required CinemaSearchMemory memory,
  required String language,
  String initialQuery = '',
}) => showDialog<SearchChoice>(
  context: context, barrierColor: Colors.black54,
  builder: (context) => BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
    child: Dialog(alignment: const Alignment(0, -.48),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      backgroundColor: CinemaChrome(context).sidebar,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: CinemaChrome(context).border)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620),
        child: Padding(padding: const EdgeInsets.all(12),
          child: LayoutBuilder(builder: (context, constraints) => CinemaSearch(
            memory: memory, language: language, modal: true,
            maxResultsHeight: constraints.maxHeight - 58,
            initialQuery: initialQuery, onChoice: (choice) => Navigator.pop(context, choice))))),
    ),
  ),
);

class CinemaSearch extends StatefulWidget {
  const CinemaSearch({super.key, required this.memory, required this.language,
    required this.onChoice, this.onShortcut, this.onFilters, this.onClear, this.filtersOpen = false,
    this.modal = false, this.initialQuery = '', this.controller, this.maxResultsHeight});

  final CinemaSearchMemory memory;
  final String language, initialQuery;
  final ValueChanged<SearchChoice> onChoice;
  final VoidCallback? onShortcut, onFilters, onClear;
  final bool modal, filtersOpen;
  final TextEditingController? controller;
  final double? maxResultsHeight;

  @override
  State<CinemaSearch> createState() => _CinemaSearchState();
}

class _CinemaSearchState extends State<CinemaSearch> {
  bool fieldHovered = false;
  late final TextEditingController controller = widget.controller ??
      TextEditingController(text: widget.initialQuery);
  late final focus = FocusNode(onKeyEvent: handleKey);
  final resultsScroll = ScrollController();
  final fieldGroup = Object();
  Timer? timer;
  int request = 0, selected = -1;
  bool pending = false, expanded = false, suppressChange = false;
  Map<String, dynamic>? data;
  Object? error;

  String get term => controller.text.trim();
  String label(String en, String mn) => navText(widget.language, en, mn);

  @override
  void initState() {
    super.initState();
    if (widget.modal && widget.controller == null) {
      final saved = PageStorage.maybeOf(context)?.readState(context);
      if (saved is String) controller.text = saved;
    }
    previousText = controller.text;
    controller.addListener(onEdit);
    focus.addListener(onFocus);
    if (widget.modal) queue(immediate: true);
  }

  @override
  void didUpdateWidget(covariant CinemaSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language && expanded) queue(immediate: true);
  }

  @override
  void dispose() {
    timer?.cancel();
    focus.removeListener(onFocus);
    focus.dispose();
    resultsScroll.dispose();
    controller.removeListener(onEdit);
    if (widget.controller == null) controller.dispose();
    super.dispose();
  }

  void onFocus() {
    if (!mounted) return;
    if (focus.hasFocus && !expanded) {
      queue(immediate: term.isEmpty);
    } else if (!focus.hasFocus && !widget.modal) {
      hide();
    } else {
      setState(() {});
    }
  }

  String? previousText;
  void onEdit() {
    if (previousText == controller.text) return;
    previousText = controller.text;
    if (widget.modal && widget.controller == null) {
      PageStorage.maybeOf(context)?.writeState(context, controller.text);
    }
    if (suppressChange || (!focus.hasFocus && !widget.modal)) {
      setState(() {});
      return;
    }
    queue(immediate: term.isEmpty);
  }

  void hide() {
    timer?.cancel();
    request++;
    setState(() {
      expanded = false;
      pending = false;
      selected = -1;
    });
  }

  void queue({required bool immediate}) {
    timer?.cancel();
    final ticket = ++request;
    final query = term;
    setState(() {
      expanded = true;
      pending = true;
      error = null;
      data = null;
      selected = -1;
    });
    if (immediate) {
      unawaited(fetch(ticket, query));
    } else {
      timer = Timer(const Duration(milliseconds: 350), () => fetch(ticket, query));
    }
  }

  Future<void> fetch(int ticket, String query) async {
    try {
      final response = await widget.memory.search(query);
      if (!mounted || ticket != request) return;
      setState(() { pending = false; data = response; });
    } catch (failure) {
      if (!mounted || ticket != request) return;
      setState(() { pending = false; error = failure; });
    }
  }

  List<Map<String, dynamic>> records(String key) =>
      (data?[key] as List? ?? []).whereType<Map<String, dynamic>>().toList();

  List<(String, List<SearchChoice>)> get groups {
    final movies = [
      for (final item in records('movies'))
        if (item['title'] case final String title when title.isNotEmpty)
          SearchChoice(SearchKind.movie, title, item),
    ];
    if (term.isEmpty) {
      return [
      if (widget.memory.recent.isNotEmpty) (label('Recent searches', 'Сүүлийн хайлт'),
        [for (final item in widget.memory.recent) SearchChoice(SearchKind.query, item)]),
      if (movies.isNotEmpty) (label('Trending searches', 'Эрэлттэй хайлт'), movies),
      ];
    }
    final people = [
      for (final item in records('people'))
        if (item['name'] case final String name)
          SearchChoice(SearchKind.person, name, item),
    ];
    final needle = term.toLowerCase();
    final genres = [
      for (final genre in (data?['genres'] as List? ?? []).whereType<String>())
        if (genre.toLowerCase().contains(needle) || genreLabel(genre).toLowerCase().contains(needle))
          SearchChoice(SearchKind.genre, genreLabel(genre), {'genre': genre}),
    ];
    return [
      if (movies.isNotEmpty) (label('Movies', 'Кино'), movies),
      if (people.isNotEmpty) (label('People', 'Уран бүтээлчид'), people),
      if (genres.isNotEmpty) (label('Genres', 'Төрөл'), genres),
    ];
  }

  List<SearchChoice> get choices => groups.expand((group) => group.$2).toList();

  void choose(SearchChoice choice) {
    widget.memory.remember(term.isEmpty ? choice.title : term);
    if (!widget.modal) {
      suppressChange = true;
      focus.unfocus();
      if (expanded) hide();
      suppressChange = false;
    }
    widget.onChoice(choice);
  }

  void selectChoice(SearchChoice choice) {
    if (choice.kind == SearchKind.query && term.isEmpty) {
      controller.value = TextEditingValue(text: choice.title,
        selection: TextSelection.collapsed(offset: choice.title.length));
      focus.requestFocus();
      return;
    }
    choose(choice);
  }

  void submit() {
    final items = choices;
    if (selected >= 0 && selected < items.length) {
      selectChoice(items[selected]);
    } else if (term.isNotEmpty) {
      choose(SearchChoice(SearchKind.query, term));
    }
  }

  KeyEventResult handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && expanded) {
      if (widget.modal) {
        Navigator.pop(context);
      } else {
        focus.unfocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter && (term.isNotEmpty || selected >= 0)) {
      submit();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) && choices.isNotEmpty) {
      final count = choices.length;
      final next = key == LogicalKeyboardKey.arrowDown ? (selected + 1) % count
          : selected <= 0 ? count - 1 : selected - 1;
      setState(() => selected = next);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = resultKeys[next]?.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(target, alignmentPolicy:
            key == LogicalKeyboardKey.arrowDown ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  final resultKeys = <int, GlobalKey>{};

  @override
  Widget build(BuildContext context) {
    final colors = CinemaChrome(context);
    final screen = MediaQuery.sizeOf(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      TextFieldTapRegion(groupId: fieldGroup, child: Row(children: [
        Expanded(child: MouseRegion(
          onEnter: (_) => setState(() => fieldHovered = true),
          onExit: (_) => setState(() => fieldHovered = false),
          child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 170),
          decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(10),
            border: Border.all(color: focus.hasFocus ? colors.accent
                : fieldHovered ? colors.accent.withValues(alpha: .55) : colors.border)),
          child: TextField(
            groupId: fieldGroup, controller: controller, focusNode: focus, autofocus: widget.modal,
            maxLength: 100, maxLengthEnforcement: MaxLengthEnforcement.truncateAfterCompositionEnds,
            textInputAction: TextInputAction.search, onSubmitted: (_) => submit(),
            onTapOutside: (_) { if (!widget.modal) focus.unfocus(); },
            decoration: InputDecoration(
              isDense: true, filled: false, counterText: '',
              hintText: label('Search movies, people, genres', 'Кино, хүн, төрлөөр хайх'),
              hintStyle: TextStyle(color: colors.muted),
              border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 13),
              prefixIcon: Icon(LucideIcons.search, size: 21, color: colors.muted),
              suffixIcon: controller.text.isNotEmpty || (widget.onShortcut != null && screen.width >= 620)
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    if (controller.text.isNotEmpty)
                      IconButton(tooltip: label('Clear search', 'Хайлт цэвэрлэх'),
                        icon: const Icon(LucideIcons.x, size: 20), onPressed: () {
                          controller.clear();
                          widget.onClear?.call();
                        }),
                    if (widget.onShortcut != null && screen.width >= 620)
                      Padding(padding: const EdgeInsets.only(right: 8), child: InkWell(
                        onTap: widget.onShortcut, borderRadius: BorderRadius.circular(6),
                        child: Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(border: Border.all(color: colors.border),
                            borderRadius: BorderRadius.circular(6)),
                          child: Text('Ctrl + K', style: cinemaText(FontWeight.w500,
                            TextStyle(color: colors.muted, fontSize: 12)))))),
                  ]) : null,
            ),
          ),
        ))),
        if (widget.onFilters != null) ...[
          const SizedBox(width: 8),
          IconButton.outlined(isSelected: widget.filtersOpen, onPressed: widget.onFilters,
            tooltip: label('Filters', 'Шүүлтүүр'),
            style: IconButton.styleFrom(backgroundColor: colors.surface,
              minimumSize: const Size(45, 45), side: BorderSide(
                color: widget.filtersOpen ? colors.accent : colors.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
            icon: Icon(LucideIcons.slidersHorizontal, size: 21, color: colors.accent)),
        ],
        if (widget.modal)
          IconButton(onPressed: () => Navigator.pop(context), tooltip: label('Close', 'Хаах'),
            icon: const Icon(LucideIcons.x, size: 20)),
      ])),
      if (expanded)
        TextFieldTapRegion(groupId: fieldGroup, child: ListenableBuilder(
          listenable: widget.memory,
          builder: (context, _) => buildResults(colors, screen.height),
        )),
    ]);
  }

  Widget buildResults(CinemaChrome colors, double height) {
    final sections = groups;
    var index = 0;
    final children = <Widget>[];
    for (final (name, list) in sections) {
      children.add(Padding(padding: const EdgeInsets.fromLTRB(11, 10, 11, 5),
        child: Text(name.toUpperCase(), style: cinemaText(FontWeight.w700,
          TextStyle(color: colors.muted, fontSize: 11, letterSpacing: 1)))));
      for (final choice in list) {
        final position = index++;
        children.add(CinemaSearchResult(
          key: resultKeys.putIfAbsent(position, GlobalKey.new),
          choice: choice, selected: position == selected,
          onTap: () => selectChoice(choice),
          removeLabel: label('Remove recent search', 'Хайлтын түүхээс хасах'),
          onRemove: choice.kind == SearchKind.query ? () {
            setState(() => selected = -1);
            widget.memory.remove(choice.title);
          } : null,
        ));
      }
    }
    if (pending) {
      children.addAll([
      for (var i = 0; i < 3; i++)
        Padding(padding: const EdgeInsets.all(7), child: Row(children: [
          Container(width: 32, height: 40, decoration: BoxDecoration(
            color: colors.border, borderRadius: BorderRadius.circular(5))),
          const SizedBox(width: 12),
          Flexible(child: Container(width: 175 - i * 23, height: 9,
            decoration: BoxDecoration(color: colors.border, borderRadius: BorderRadius.circular(4)))),
        ])),
      ]);
    }
    if (error != null) {
      children.add(ListTile(
      leading: Icon(LucideIcons.circleAlert, size: 20, color: colors.muted),
      title: Text(label('Search is unavailable', 'Хайлт түр ажиллахгүй байна')),
      trailing: IconButton(onPressed: () => queue(immediate: true), tooltip: tr('Дахин оролдох'),
        icon: const Icon(LucideIcons.refreshCw, size: 20)),
      ));
    }
    if (!pending && error == null && children.isEmpty) {
      children.add(Padding(
      padding: const EdgeInsets.all(15),
      child: Text(term.isEmpty ? label('Type to find a movie, person, or genre', 'Кино, хүн эсвэл төрөл хайх')
          : label('No matching results', 'Тохирох үр дүн олдсонгүй'),
        style: TextStyle(color: colors.muted)),
      ));
    }
    final maxHeight = (height * (widget.modal ? .53 : .42)).clamp(100, 400).toDouble();
    return Container(margin: const EdgeInsets.only(top: 7),
      decoration: BoxDecoration(color: colors.sidebar, borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border)),
      constraints: BoxConstraints(maxHeight:
        (widget.maxResultsHeight ?? maxHeight).clamp(0, maxHeight).toDouble()),
      child: Scrollbar(controller: resultsScroll,
        child: ListView(controller: resultsScroll, primary: false, shrinkWrap: true,
          padding: const EdgeInsets.all(4), children: children)));
  }
}

class CinemaSearchResult extends StatelessWidget {
  const CinemaSearchResult({super.key, required this.choice, required this.selected,
    required this.onTap, required this.removeLabel, this.onRemove});
  final SearchChoice choice;
  final bool selected;
  final VoidCallback onTap;
  final String removeLabel;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = CinemaChrome(context);
    final image = choice.data['image'] as String?;
    final rating = choice.data['rating'] as num?;
    final year = choice.data['year'] as String?;
    final genres = (choice.data['genres'] as List? ?? []).whereType<String>().take(2).map(genreLabel);
    final department = switch (choice.data['department']) {
      'Acting' => navText(cinemaLanguage, 'Acting', 'Жүжигчин'),
      'Directing' => navText(cinemaLanguage, 'Directing', 'Найруулагч'),
      'Writing' => navText(cinemaLanguage, 'Writing', 'Зохиолч'),
      'Production' => navText(cinemaLanguage, 'Production', 'Продюсер'),
      _ => null,
    };
    final info = [if (year != null && year.isNotEmpty) year, ...genres,
      ?department].join(' · ');
    final icon = switch (choice.kind) {
      SearchKind.movie => LucideIcons.film,
      SearchKind.person => LucideIcons.circleUserRound,
      SearchKind.genre => LucideIcons.layoutGrid,
      SearchKind.query => LucideIcons.history,
    };
    final fallback = ColoredBox(color: colors.surface, child: Icon(icon, size: 20, color: colors.muted));
    return Material(color: selected ? colors.accent.withValues(alpha: .13) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: ListTile(
        dense: true, selected: selected, selectedColor: colors.text,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: colors.accent.withValues(alpha: .12),
        focusColor: colors.accent.withValues(alpha: .19),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        leading: ClipRRect(borderRadius: BorderRadius.circular(5),
          child: SizedBox(width: 32, height: 40, child: image == null ? fallback : Image.network(
            image.replaceFirst('/w500/', '/w92/'), fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback))),
        title: Text(choice.title, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: cinemaText(choice.kind == SearchKind.movie ? FontWeight.w900 : FontWeight.w500)),
        subtitle: info.isEmpty ? null : Text(info, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.muted)),
        trailing: onRemove != null
          ? IconButton(onPressed: onRemove, icon: const Icon(LucideIcons.x, size: 20), tooltip: removeLabel)
          : rating != null ? Text('${rating.round()}%', style: cinemaText(FontWeight.w700,
              TextStyle(color: colors.accent))) : null,
        onTap: onTap,
      ));
  }
}
