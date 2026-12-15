import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'account.dart';
import 'brand.dart';
import 'cinema_router.dart';
import 'language.dart';
import 'movie_api.dart';
import 'movie_details.dart';

typedef _Data = Map<String, dynamic>;
typedef _Turn = ({String question, _Data? answer, String? error});

class RecommendationChat extends StatefulWidget {
  const RecommendationChat({
    super.key,
    required this.account,
    required this.poster,
  });
  final Account account;
  final Widget Function(String?) poster;

  @override
  State<RecommendationChat> createState() => _RecommendationChatState();
}

class _RecommendationChatState extends State<RecommendationChat> {
  final input = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  final messages = <_Turn>[];
  final saved = <int>{};
  final saving = <int>{};
  bool busy = false;
  int generation = 0;
  String label(String en, String mn) => cinemaLanguage == 'en' ? en : mn;

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void reset() {
    input.clear();
    setState(() {
      generation++;
      messages.clear();
      busy = false;
    });
  }

  void scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final target = scroll.position.maxScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(target);
        return;
      }
      scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    });
  }

  Iterable<_Data> films(_Data? answer) =>
      (answer?['items'] as List? ?? const []).whereType<_Data>();

  Future<void> send(String value, {bool retry = false}) async {
    final question = value.trim();
    if (busy || question.isEmpty || question.length > 500) return;
    final revision = generation;
    if (!retry) input.clear();
    setState(() {
      busy = true;
      if (retry) messages.removeLast();
      messages.add((question: question, answer: null, error: null));
    });
    final earlier = messages
        .take(messages.length - 1)
        .where((turn) => turn.answer != null)
        .toList();
    final history = [...earlier.map((turn) => turn.question), question];
    final lists = earlier
        .map(
          (turn) =>
              films(turn.answer)
                  .map((item) => item['id'])
                  .whereType<int>()
                  .toList(),
        )
        .where((ids) => ids.isNotEmpty)
        .toList();
    scrollToLatest();
    try {
      final answer = await widget.account.api.request(
        '/api/recommendations',
        method: 'POST',
        timeout: const Duration(seconds: 40),
        data: {
          'messages': history
              .skip(history.length > 30 ? history.length - 30 : 0)
              .toList(),
          'memory': {
            'seenIds': lists.expand((ids) => ids).toList(),
            'lastIds': lists.lastOrNull ?? const [],
          },
        },
      );
      if (mounted && generation == revision) {
        setState(
          () => messages[messages.length - 1] = (
            question: question,
            answer: answer,
            error: null,
          ),
        );
      }
    } catch (failure) {
      if (mounted && generation == revision) {
        setState(
          () => messages[messages.length - 1] = (
            question: question,
            answer: null,
            error: errorMessage(failure),
          ),
        );
      }
    } finally {
      if (mounted && generation == revision) {
        setState(() => busy = false);
        scrollToLatest();
      }
    }
  }

  Future<void> save(int id) async {
    setState(() => saving.add(id));
    try {
      await widget.account.api.request(
        '/movies/collection',
        method: 'POST',
        data: {'movie_id': id, 'action': 'watchlist', 'active': true},
      );
      if (mounted) {
        setState(() => saved.add(id));
        widget.account.invalidateSidebarProfile();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    } finally {
      if (mounted) setState(() => saving.remove(id));
    }
  }

  void details(_Data movie) {
    openCinemaRoute<bool>(
      context,
      cinemaDetailUri(
        'movie',
        movie['id'] as int?,
        name: movie['title'] as String,
      ),
      (_) => MovieDetails(
        movieId: movie['id'] as int?,
        title: movie['title'] as String,
        account: widget.account,
        poster: widget.poster,
      ),
    );
  }

  Widget posterCard(_Data movie) {
    final theme = Theme.of(context);
    final id = movie['id'] as int;
    final metadata = [
      if (movie['year'] case final String year when year.isNotEmpty) year,
      if (movie['rating'] case final num rating) '${rating.round()}%',
      if (movie['duration'] case final Object duration
          when (num.tryParse('$duration') ?? 0) > 0)
        '$duration ${label('min', 'мин')}',
    ];
    return SizedBox(
      width: 235,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => details(movie),
              child: SizedBox(
                height: 180,
                child: Semantics(
                  label: movie['title'] as String,
                  child: widget.poster(movie['image'] as String?),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      movie['title'] as String,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.merge(
                        cinemaText(FontWeight.w900),
                      ),
                    ),
                    Text(
                      metadata.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if ((movie['genres'] as List?)?.isNotEmpty ?? false)
                      Text(
                        (movie['genres'] as List).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 4),
                    Text(
                      movie['description'] as String? ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: Text(
                        movie['reason'] as String? ?? '',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => details(movie),
                      child: Text(
                        label('View details', 'Дэлгэрэнгүй'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: saved.contains(id)
                        ? label('In watchlist', 'Үзэх жагсаалтад')
                        : label('Add to watchlist', 'Үзэх жагсаалтад нэмэх'),
                    onPressed: saved.contains(id) || saving.contains(id)
                        ? null
                        : () => save(id),
                    icon: Icon(
                      saved.contains(id)
                          ? LucideIcons.bookmarkCheck
                          : LucideIcons.bookmarkPlus,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget welcome(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final starters = [
      (
        LucideIcons.film,
        label('Recommend me a movie', 'Надад кино санал болго'),
      ),
      (
        LucideIcons.clapperboard,
        label('Classic movies from the 1990s', '1990-ээд оны сонгодог кино'),
      ),
      (
        LucideIcons.orbit,
        label('Movies like Interstellar', 'Interstellar шиг кино'),
      ),
      (
        LucideIcons.gem,
        label('Underrated masterpieces', 'Дутуу үнэлэгдсэн шилдэг кино'),
      ),
      (LucideIcons.smile, label('Something funny', 'Инээдмийн кино')),
      (
        LucideIcons.timer,
        label('Movies under 90 minutes', '90 минутаас богино кино'),
      ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          colors: [colors.primaryContainer, colors.surfaceContainerLow],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(LucideIcons.sparkles, size: 32, color: colors.primary),
            const SizedBox(height: 14),
            Text(
              label(
                'VOID AI — Your Personal Film Guide',
                'VOID AI — Таны хувийн кино зөвлөх',
              ),
              style: theme.textTheme.headlineSmall?.merge(
                cinemaText(FontWeight.w900),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label(
                'What are you in the mood for?',
                'Өнөөдөр ямар кино үзмээр байна?',
              ),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (icon, prompt) in starters)
                  ActionChip(
                    avatar: Icon(icon, size: 17),
                    label: Text(prompt),
                    onPressed: () => send(prompt),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget response(_Turn turn, int index) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final answer = turn.answer;
    final items = films(answer).toList();
    final text = answer?['follow_up'] as String? ?? turn.error;
    final mode = answer?['mode'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 630),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    turn.question,
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ),
              ),
            ),
          ),
          if (text != null) ...[
            const SizedBox(height: 10),
            TweenAnimationBuilder<double>(
              key: ValueKey((index, mode, text)),
              tween: Tween(
                begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0,
                end: 1,
              ),
              duration: const Duration(milliseconds: 210),
              builder: (_, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            mode == 'ollama' || mode == 'conversation'
                                ? LucideIcons.sparkles
                                : LucideIcons.film,
                            color: colors.primary,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(switch (mode) {
                              'ollama' => label(
                                'Ollama · Local AI ranking',
                                'Ollama · Локал AI эрэмбэ',
                              ),
                              'catalog' => label(
                                'Catalog · Filtered results',
                                'Каталог · Шүүлтүүрийн үр дүн',
                              ),
                              _ => 'Void AI',
                            }, style: theme.textTheme.labelLarge),
                          ),
                          if (answer != null)
                            IconButton(
                              tooltip: label('Copy response', 'Хариу хуулах'),
                              onPressed: () => Clipboard.setData(
                                ClipboardData(
                                  text: [
                                    text,
                                    ...items.map(
                                      (item) =>
                                          '${item['title']} (${item['year']})\n${item['reason']}',
                                    ),
                                  ].join('\n\n'),
                                ),
                              ),
                              icon: const Icon(LucideIcons.copy, size: 18),
                            ),
                          if (index == messages.length - 1)
                            IconButton(
                              tooltip: label(
                                'Retry response',
                                'Хариуг дахин авах',
                              ),
                              onPressed: busy
                                  ? null
                                  : () => send(turn.question, retry: true),
                              icon: const Icon(LucideIcons.refreshCw, size: 18),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: SelectableText(text),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (items.isNotEmpty)
            SizedBox(
              height: 420,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    ...ScrollConfiguration.of(context).dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: ListView.separated(
                  key: PageStorageKey(('recommendation-carousel', index)),
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(top: 8),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) => posterCard(items[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget composer(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Focus(
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent &&
                        [
                          LogicalKeyboardKey.enter,
                          LogicalKeyboardKey.numpadEnter,
                        ].contains(event.logicalKey) &&
                        !HardwareKeyboard.instance.isShiftPressed) {
                      send(input.text);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    focusNode: focus,
                    controller: input,
                    minLines: 2,
                    maxLines: 5,
                    maxLength: 500,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      filled: false,
                      hintText: label(
                        'Ask about a movie…',
                        'Киноны талаар асуугаарай…',
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: IconButton.filled(
                  tooltip: label('Send', 'Илгээх'),
                  onPressed: busy ? null : () => send(input.text),
                  icon: const Icon(LucideIcons.send),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const MovieBrand(size: 30, wordmark: false),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label('Film Guide', 'Кино зөвлөх'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: label('New chat', 'Шинэ чат'),
            onPressed: reset,
            icon: const Icon(LucideIcons.squarePen),
          ),
          IconButton(
            tooltip: label('Clear conversation', 'Яриа цэвэрлэх'),
            onPressed: messages.isEmpty ? null : reset,
            icon: const Icon(LucideIcons.trash2),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                    children: [
                      if (messages.isEmpty) welcome(context),
                      for (final (index, turn) in messages.indexed)
                        response(turn, index),
                      if (busy)
                        Semantics(
                          liveRegion: true,
                          label: label(
                            'Preparing a response',
                            'Хариу бэлдэж байна',
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label(
                                    'Preparing a response…',
                                    'Хариу бэлдэж байна…',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                for (final width in [220.0, 150.0])
                                  Container(
                                    width: width,
                                    height: 9,
                                    margin: const EdgeInsets.only(bottom: 8),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                const LinearProgressIndicator(),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                composer(context),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
