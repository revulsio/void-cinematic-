import 'language.dart';

import 'package:flutter/material.dart';
import 'cinema_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'account.dart';
import 'brand.dart';
import 'movie_api.dart';
import 'movie_details.dart';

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
  final scroll = ScrollController();
  final messages =
      <({String question, Map<String, dynamic>? answer, String? error})>[];
  bool busy = false;
  String label(String en, String mn) => cinemaLanguage == 'en' ? en : mn;

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
        return;
      }
      scroll.animateTo(
        scroll.position.maxScrollExtent,
        duration: Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> send(String value) async {
    final question = value.trim();
    if (busy || question.isEmpty || question.length > 500) return;
    input.clear();
    setState(() {
      busy = true;
      messages.add((question: question, answer: null, error: null));
    });
    scrollToLatest();
    final context = messages
        .where(
          (message) =>
              message.answer != null ||
              message.question == question && message.error == null,
        )
        .map((message) => message.question)
        .toList();
    try {
      final answer = await widget.account.api.request(
        '/api/recommendations',
        method: 'POST',
        data: {'messages': context.reversed.take(5).toList().reversed.toList()},
      );
      if (mounted) {
        setState(() {
          messages[messages.length - 1] = (
            question: question,
            answer: answer,
            error: null,
          );
        });
      }
    } catch (failure) {
      if (mounted) {
        setState(() {
          messages[messages.length - 1] = (
            question: question,
            answer: null,
            error: errorMessage(failure),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        scrollToLatest();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            MovieBrand(size: 30, wordmark: false),
            SizedBox(width: 12),
            Text(tr('Кино зөвлөх')),
          ],
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.all(16),
                    children: [
                      ListTile(
                        leading: Icon(LucideIcons.sparkles),
                        title: Text(tr('Өнөөдөр ямар кино үзмээр байна?')),
                        subtitle: Text(
                          tr('Төрөл, сэтгэл санаа эсвэл дуртай киноныхоо нэрийг бичээрэй.'),
                        ),
                      ),
                      if (messages.isEmpty)
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final prompt in [
                              tr('Сэтгэл зүйн триллер'),
                              label('Family comedy under 100 minutes', '100 минутаас богино гэр бүлийн инээдэм'),
                              label('Movies starring Tom Hanks', 'Tom Hanks тоглосон кино'),
                              label('Movies like Inception', 'Inception шиг кино'),
                            ])
                              ActionChip(
                                label: Text(prompt),
                                onPressed: () => send(prompt),
                              ),
                          ],
                        ),
                      for (final message in messages) ...[
                        Align(
                          alignment: Alignment.centerRight,
                          child: Card(
                            color: colors.primaryContainer,
                            child: Padding(
                              padding: EdgeInsets.all(12),
                              child: Text(message.question),
                            ),
                          ),
                        ),
                        if (message.error case final String error)
                          ListTile(
                            title: Text(error),
                            trailing: IconButton(
                              tooltip: tr('Дахин оролдох'),
                              onPressed: busy
                                  ? null
                                  : () => send(message.question),
                              icon: Icon(LucideIcons.refreshCw),
                            ),
                          ),
                        if (message.answer
                            case final Map<String, dynamic> answer) ...[
                          ListTile(
                            leading: Icon(answer['mode'] == 'ollama'
                                ? LucideIcons.sparkles : LucideIcons.film),
                            title: Text(answer['mode'] == 'ollama'
                                ? label('Ollama · local AI', 'Ollama · локал AI')
                                : label('Catalog · rule-based', 'Каталог · шүүлтүүрээр сонгосон')),
                            subtitle: Text(answer['follow_up'] as String),
                          ),
                          for (final movie in answer['items'] as List)
                            Card(
                              child: ListTile(
                                leading: SizedBox(
                                  width: 40,
                                  height: 56,
                                  child: widget.poster(
                                    movie['image'] as String?,
                                  ),
                                ),
                                title: Text(movie['title'] as String,
                                  style: cinemaText(FontWeight.w900)),
                                subtitle: Text([
                                  if (movie['year'] case final String year when year.isNotEmpty) year,
                                  if (movie['rating'] case final num rating) '${rating.round()}%',
                                  movie['reason'] as String,
                                ].join(' · ')),
                                trailing: Icon(LucideIcons.chevronRight),
                                onTap: () => openCinemaRoute<bool>(context,
                                  cinemaDetailUri('movie', movie['id'] as int?, name: movie['title'] as String),
                                    (_) => MovieDetails(
                                      movieId: movie['id'] as int?,
                                      title: movie['title'] as String,
                                      account: widget.account,
                                      poster: widget.poster,
                                    ),
                                ),
                              ),
                            ),
                        ],
                      ],
                      if (busy)
                        Padding(
                          padding: EdgeInsets.all(16),
                          child: LinearProgressIndicator(
                            semanticsLabel: label('Finding movies', 'Кино хайж байна'),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: TextField(
                    controller: input,
                    maxLength: 500,
                    onSubmitted: send,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(
                      labelText: tr('Киноны талаар асуух'),
                      suffixIcon: IconButton(
                        tooltip: tr('Илгээх'),
                        onPressed: busy ? null : () => send(input.text),
                        icon: Icon(LucideIcons.send),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
