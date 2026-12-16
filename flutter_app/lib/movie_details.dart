import 'dart:math' as math;

import 'language.dart';

import 'package:flutter/material.dart';
import 'cinema_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'brand.dart';
import 'cinema_layout.dart';
import 'cinema_hover.dart';
import 'movie_api.dart';
import 'person_details.dart';
import 'profile_page.dart';
import 'movie_detail_widgets.dart';
import 'movie_detail_media.dart';
import 'trailer_player.dart';

export 'person_details.dart';

const _heroBackground = Color(0xFF09090F);
const _heroSurface = Color(0xFF15151F);
const _heroPrimary = Color(0xFF8B5CF6);
const _heroSecondary = Color(0xFFC4B5FD);
const _heroText = Color(0xFFF5F5F7);
const _heroMuted = Color(0xFF9494A8);

// Keep backdrop controls on their original dark palette in both app modes.
final _heroTheme = cinemaTheme(Brightness.dark).copyWith(
  colorScheme: const ColorScheme.dark(
    primary: _heroSecondary,
    surface: _heroSurface,
    surfaceContainer: _heroSurface,
    onSurface: _heroText,
    onSurfaceVariant: _heroMuted,
    outlineVariant: Color(0xFF292936),
  ),
  textTheme: cinemaTextTheme(ThemeData.dark().textTheme)
      .apply(bodyColor: _heroText, displayColor: _heroText),
);

class MovieDetails extends StatefulWidget {
  const MovieDetails({
    super.key,
    required this.title,
    this.movieId,
    this.initialTab = 0,
    required this.account,
    required this.poster,
  });
  final String title;
  final int? movieId;
  final int initialTab;
  final Account account;
  final Widget Function(String?) poster;

  @override
  State<MovieDetails> createState() => _MovieDetailsState();
}

class _MovieDetailsState extends State<MovieDetails> {
  late Future<Map<String, dynamic>> details = fetch();
  bool busy = false;

  Future<Map<String, dynamic>> fetch() => widget.account.api.request(
    '/api/movie',
    query: {
      'title': widget.title,
      if (widget.movieId != null) 'id': '${widget.movieId}',
    },
  );

  Future<void> change(
    String path,
    Map<String, Object?> data, {
    String method = 'POST',
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.account.api.request(
        path,
        method: method,
        data: {'title': widget.title, 'movie_id': widget.movieId, ...data},
      );
      if (!mounted) return;
      setState(() => details = fetch());
      await details;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> signIn() async {
    await openAccount(context, widget.account);
    if (mounted && widget.account.username != null) {
      setState(() => details = fetch());
    }
  }

  Future<void> editReview(Map? mine) async {
    final review = await showDetailDialog<Map<String, Object?>>(
      (_) => _ReviewDialog(review: mine),
    );
    if (review != null && mounted) await change('/movies/review', review);
  }

  Future<void> deleteReview(String author) async {
    final confirm = await showDetailDialog<bool>(
      (context) => AlertDialog(
        title: Text(tr('Сэтгэгдлийг устгах уу?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Цуцлах')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Устгах')),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await change('/movies/review', {'author': author}, method: 'DELETE');
    }
  }

  Future<void> showPerson(Map person) async {
    await openCinemaRoute<void>(
      context, cinemaDetailUri('actor', person['id'] is int ? person['id'] as int : null,
        name: value(person['name'])),
        (_) => PersonCredits(
          name: value(person['name']) ?? '',
          personId: person['id'] is int ? person['id'] as int : null,
          account: widget.account,
          poster: widget.poster,
        ),
    );
  }

  int? selectedTab;
  String? selectedBackdrop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    selectedTab ??= PageStorage.maybeOf(context)?.readState(context) as int?;
  }

  String label(String mn, String en) => cinemaLanguage == 'en' ? en : mn;

  Iterable<Map> records(Object? value) =>
      (value as List? ?? []).whereType<Map>();

  String? value(Object? raw) {
    final text = raw?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  String? art(Object? raw) =>
      value(raw) == null ? null : origin.resolve(value(raw)!).toString();

  void openRelated(Map movie) async {
    final title = value(movie['title']);
    if (title == null) return;
    final changed = await openCinemaRoute<bool>(
      context, cinemaDetailUri('movie', movie['id'] as int?, name: title),
        (_) => MovieDetails(
          title: title,
          movieId: movie['id'] as int?,
          account: widget.account,
          poster: widget.poster,
        ),
    );
    if (changed == true && mounted) setState(() => details = fetch());
  }

  Future<void> shareMovie(Map data) async {
    final id = data['id'] ?? widget.movieId;
    if (id == null) return;
    final link = origin
        .resolve('/flutter/movie/$id');
    await Clipboard.setData(ClipboardData(text: link.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(label('Киноны холбоос хууллаа', 'Movie link copied')),
        ),
      );
    }
  }

  Future<T?> showDetailDialog<T>(WidgetBuilder builder) => showDialog<T>(
    context: context,
    builder: (_) => MovieDetailTheme(child: Builder(builder: builder)),
  );

  bool hasTrailer(Map data, List<Map> videos) => videos.isNotEmpty ||
      value(data['trailer_url']) != null ||
      value(data['trailer_link']) != null;

  Future<void> openTrailer(Map data, [Map? video]) async {
    final key = value(video?['key']);
    final direct = art(data['trailer_url']);
    final link = key == null
        ? value(data['trailer_link'])
        : 'https://www.youtube.com/watch?v=$key';
    final uri = link == null ? null : Uri.tryParse(link);
    if (key == null && direct != null) {
      await showDetailDialog<void>(
        (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: SizedBox(
              height: 550,
              child: TrailerPlayer(
                title: value(data['title']) ?? widget.title,
                url: direct,
              ),
            ),
          ),
        ),
      );
    } else {
      final missing = uri == null;
      final search = Uri.https('www.youtube.com', '/results', {
        'search_query': [value(data['title']) ?? widget.title,
          value(data['year']), 'official trailer'].nonNulls.join(' '),
      });
      await showDetailDialog<void>(
        (_) => DetailVideoDialog(
          videoId: key,
          uri: uri ?? search,
          title: missing
              ? label('Трейлерийн холбоос байхгүй', 'No trailer link available')
              : value(video?['name']) ?? label('Трейлер', 'Trailer'),
          openLabel: missing
              ? label('YouTube дээр хайх', 'Search on YouTube')
              : label('YouTube дээр нээх', 'Open on YouTube'),
          closeLabel: label('Хаах', 'Close'),
          errorLabel: label(
            'Бичлэгийг тоглуулж чадсангүй.',
            'Could not play this video.',
          ),
        ),
      );
    }
  }

  Widget hero(
    Map data,
    List<Map> videos,
    double width,
    double inset,
    Color pageBackground,
  ) {
    final desktop = width >= 900;
    final tablet = width >= 600;
    final title = value(data['title']) ?? widget.title;
    final genres = (data['genres'] as List? ?? []).whereType<String>();
    final collection = data['collection'] as List? ?? [];
    final saved = collection.contains('WATCHLIST');
    final liked = collection.contains('LIKED');
    final score = data['rating'] as num?;
    final runtime = int.tryParse('${data['duration']}');
    final duration = runtime != null && runtime > 0
        ? [
            if (runtime >= 60) '${runtime ~/ 60}${label('ц', 'h')}',
            if (runtime % 60 != 0) '${runtime % 60}${label('м', 'm')}',
          ].join(' ')
        : null;
    final metadata = [
      value(data['year']),
      duration,
      value(data['certification']),
    ].nonNulls.join('  ·  ');
    final back = selectedBackdrop ?? art(data['backdrop']);
    final poster = SizedBox(
      width: desktop
          ? 222
          : tablet
          ? 156
          : 104,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white24),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 38,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: DetailImage(
              art(data['image']),
              missingLabel: label('Киноны зураг байхгүй', 'No movie image'),
            ),
          ),
        ),
      ),
    );
    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (metadata.isNotEmpty)
          Text(
            metadata,
            style: cinemaText(
              FontWeight.w500,
              const TextStyle(color: _heroSecondary, letterSpacing: .6),
            ),
          ),
        const SizedBox(height: 9),
        Text(
          title,
          style: cinemaText(
            FontWeight.w900,
            TextStyle(
              fontSize: desktop
                  ? 64
                  : tablet
                  ? 46
                  : 34,
              height: 1.02,
              letterSpacing: desktop ? -3 : -1.2,
            ),
          ),
        ),
        if (genres.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final genre in genres)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white30),
                    borderRadius: BorderRadius.circular(6),
                    color: Colors.black26,
                  ),
                  child: Text(
                    genreLabel(genre),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _heroPrimary,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
            ),
            onPressed: () => openTrailer(data, videos.firstOrNull),
            icon: Icon(hasTrailer(data, videos) ? LucideIcons.play : LucideIcons.search),
            label: Text(hasTrailer(data, videos) ? label('Трейлер үзэх', 'Watch Trailer')
                : label('Трейлер хайх', 'Find Trailer')),
          ),
        OutlinedButton.icon(
          onPressed: busy
              ? null
              : () async {
                  if (widget.account.username == null) await signIn();
                  if (mounted && widget.account.username != null) {
                    await change('/movies/collection', {
                      'action': 'watchlist',
                      'active': !saved,
                    });
                  }
                },
          icon: Icon(
            saved ? LucideIcons.bookmarkCheck : LucideIcons.bookmarkPlus,
          ),
          label: Text(
            saved
                ? label('Жагсаалтад нэмсэн', 'In Watchlist')
                : label('Үзэх жагсаалтад нэмэх', 'Add to Watchlist'),
          ),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : () => rate(data),
          icon: const Icon(LucideIcons.star),
          label: Text(label('Киног үнэлэх', 'Rate Movie')),
        ),
        if (data['id'] != null || widget.movieId != null)
          IconButton.outlined(
            onPressed: () => shareMovie(data),
            tooltip: label('Хуваалцах', 'Share'),
            icon: const Icon(LucideIcons.share),
          ),
        if (widget.account.username != null)
          IconButton.outlined(
            onPressed: busy
                ? null
                : () => change('/movies/collection', {
                    'action': 'like',
                    'active': !liked,
                  }),
            tooltip: liked
                ? label('Таалагдсанаас хасах', 'Unlike')
                : label('Таалагдсан', 'Like'),
            icon: Icon(LucideIcons.heart, color: liked ? _heroSecondary : null),
          ),
      ],
    );
    final underneath = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (score != null) ...[
          Row(
            children: [
              DetailScore(
                score: score,
                source: value(data['rating_source'] ?? data['source']),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  value(data['rating_source'] ?? data['source']) ??
                      label('Үнэлгээ', 'Rating'),
                  style: const TextStyle(color: _heroMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
        ],
        actions,
      ],
    );
    final backdrop = Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              child: SizedBox.expand(
                key: ValueKey(back),
                child: back == null
                    ? const ColoredBox(color: _heroSurface)
                    : DetailImage(back),
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xF509090F),
                  Color(0x8509090F),
                  Color(0x1609090F),
                ],
                stops: [0, .54, 1],
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x9909090F),
                  Color(0x0009090F),
                  Color(0xB809090F),
                  _heroBackground,
                ],
                stops: [0, .32, .77, 1],
              ),
            ),
          ),
        ),
      ],
    );
    return Theme(
      data: _heroTheme,
      child: DefaultTextStyle(
        style: _heroTheme.textTheme.bodyMedium!,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: pageBackground,
                child: pageBackground == _heroBackground
                    ? backdrop
                    // Fade the dark artwork's alpha, not its colors.
                    : ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: const [
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                          stops: [
                            0,
                            (1 - 28 / bounds.height).clamp(0.0, 1.0),
                            1,
                          ],
                        ).createShader(bounds),
                        child: backdrop,
                      ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: desktop ? 660 : 470),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  desktop ? 214 : 152,
                  inset,
                  30,
                ),
                child: desktop
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          poster,
                          const SizedBox(width: 38),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                headline,
                                const SizedBox(height: 22),
                                underneath,
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              poster,
                              const SizedBox(width: 15),
                              Expanded(child: headline),
                            ],
                          ),
                          const SizedBox(height: 22),
                          underneath,
                        ],
                      ),
              ),
            ),
            Positioned(
              top: 12,
              left: inset,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xBB09090F),
                ),
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(LucideIcons.arrowLeft, size: 18),
                label: Text(label('Буцах', 'Back')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> rate(Map data) async {
    if (widget.account.username == null) {
      await signIn();
      if (!mounted || widget.account.username == null) return;
      try {
        final refreshed = await details;
        if (mounted) await editReview(refreshed['mine'] as Map?);
      } catch (_) {
        // Refresh errors are handled by the page's retry state.
      }
    } else {
      await editReview(data['mine'] as Map?);
    }
  }

  String? money(Object? amount) => amount is num && amount > 0
      ? '\$${amount.toInt().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}'
      : null;

  Widget overview(
    ColorScheme colors,
    Map data,
    double width,
    List<Map> directors,
    List<Map> writers,
  ) {
    final description = value(data['description']);
    final facts = <String, String?>{
      label('Нээлтийн огноо', 'Release date'): value(data['release_date']),
      label('Эх хэл', 'Original language'): value(data['original_language']),
      label('Төсөв', 'Budget'): money(data['budget']),
      label('Орлого', 'Revenue'): money(data['revenue']),
      label('Үйлдвэрлэсэн компаниуд', 'Production companies'): value(
        (data['production_companies'] as List? ?? []).join(', '),
      ),
    }.entries.where((entry) => entry.value != null).toList();
    final story = [
      if (description != null)
        DetailSection(
          title: label('Үйл явдал', 'Storyline'),
          child: Text(
            description,
            style: TextStyle(
              fontSize: 16,
              height: 1.65,
              color: colors.onSurface,
            ),
          ),
        ),
      if (directors.isNotEmpty || writers.isNotEmpty) ...[
        if (description != null) const SizedBox(height: 24),
        DetailSection(
          title: label('Уран бүтээлчид', 'Filmmakers'),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final person in directors)
                filmmaker(colors, person, label('Найруулагч', 'Director')),
              for (final person in writers)
                filmmaker(colors, person, label('Зохиолч', 'Writer')),
            ],
          ),
        ),
      ],
    ];
    final info = DetailSection(
      title: label('Киноны мэдээлэл', 'Film Details'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          child: Column(
            children: [
              for (final (index, fact) in facts.indexed) ...[
                if (index > 0) Divider(height: 1, color: colors.outlineVariant),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          fact.key,
                          style: TextStyle(color: colors.onDetailCardMuted),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Text(fact.value!, textAlign: TextAlign.end),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (story.isEmpty && facts.isEmpty) return const SizedBox.shrink();
    if (width >= 900 && story.isNotEmpty && facts.isNotEmpty) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: story,
            ),
          ),
          const SizedBox(width: 32),
          Expanded(flex: 3, child: info),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...story,
        if (story.isNotEmpty && facts.isNotEmpty) const SizedBox(height: 24),
        if (facts.isNotEmpty) info,
      ],
    );
  }

  Widget filmmaker(ColorScheme colors, Map person, String role) => SizedBox(
    width: 210,
    child: CinemaHoverCard(
      onTap: () => showPerson(person),
      builder: (context, active) => ListTile(
        leading: SizedBox(
          width: 40,
          height: 49,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: CinemaHoverImage(active: active, child: DetailImage(
              art(person['image']),
              icon: LucideIcons.circleUserRound,
            )),
          ),
        ),
        title: Text(
          value(person['name']) ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: active ? colors.primary : colors.onSurface),
        ),
        subtitle: Text(role, style: TextStyle(color: colors.onDetailCardMuted)),
      ),
    ),
  );

  Widget castSection(List<Map> cast, {required bool full}) => DetailSection(
    title: label('Жүжигчид', 'Cast'),
    child: full
        ? LayoutBuilder(
            builder: (context, box) {
              final columns = math.max(1, ((box.maxWidth + 14) / 145).floor());
              final cardWidth = (box.maxWidth - (columns - 1) * 14) / columns;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final person in cast)
                    SizedBox(
                      width: cardWidth,
                      height: cardWidth * 1.3 + 55,
                      child: castCard(person),
                    ),
                ],
              );
            },
          )
        : DetailRail(
            count: cast.length,
            height: 228,
            width: 132,
            itemBuilder: (_, index) => castCard(cast[index]),
          ),
  );

  Widget castCard(Map person) => DetailCard(
    image: DetailImage(art(person['image']), icon: LucideIcons.circleUserRound),
    title: value(person['name']),
    subtitle: value((person['roles'] as List? ?? []).join(', ')),
    onTap: () => showPerson(person),
  );

  Widget videoSection(Map data, List<Map> videos) => DetailSection(
    title: label('Трейлерүүд', 'Trailers'),
    child: DetailRail(
      count: videos.isEmpty ? 1 : videos.length,
      width: 280,
      height: 213,
      itemBuilder: (_, index) {
        final video = videos.elementAtOrNull(index);
        final key = value(video?['key']);
        return DetailCard(
          title:
              value(video?['name']) ?? label('Киноны трейлер', 'Movie trailer'),
          subtitle: video?['official'] == true
              ? label('Албан ёсны', 'Official')
              : null,
          onTap: () => openTrailer(data, video),
          image: Stack(
            fit: StackFit.expand,
            children: [
              DetailImage(
                key == null
                    ? art(data['backdrop'])
                    : 'https://i.ytimg.com/vi/$key/hqdefault.jpg',
              ),
              const Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xCB09090F),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(
                      LucideIcons.play,
                      size: 30,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget gallerySection(List<Map> images) => DetailSection(
    title: label('Киноны зургууд', 'Gallery'),
    child: DetailRail(
      count: images.length,
      width: 226,
      height: 141,
      itemBuilder: (_, index) => DetailCard(
        title: null,
        semanticLabel: label(
          'Зураг ${index + 1} нээх',
          'View image ${index + 1}',
        ),
        image: DetailImage(art(images[index]['preview'])),
        onTap: () => viewGallery(images, index),
      ),
    ),
  );

  Future<void> viewGallery(List<Map> images, int start) async {
    final backdrop = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MovieDetailTheme(
          child: DetailGallery(
            images: images,
            start: start,
            imageUrl: art,
            closeLabel: label('Хаах', 'Close'),
            backdropLabel: label('Баннер болгох', 'Set as Backdrop'),
          ),
        ),
      ),
    );
    if (mounted && backdrop != null) {
      setState(() => selectedBackdrop = backdrop);
      if (pageScroll.hasClients) pageScroll.jumpTo(0);
    }
  }

  Widget relatedSection(List<Map> films) => DetailSection(
    title: label('Ижил төстэй кино', 'More Like This'),
    child: DetailRail(
      count: films.length,
      width: 152,
      height:
          152 / CinemaLayout.posterAspectRatio +
          CinemaLayout.captionHeight(
            MediaQuery.textScalerOf(context).scale(14) / 14,
          ) +
          DetailRail.scrollbarInset,
      itemBuilder: (_, index) {
        final film = films[index];
        return DetailCard(
          image: DetailImage(art(film['image'])),
          title: value(film['title']),
          movieTitle: true,
          subtitle: value(film['year']),
          onTap: () => openRelated(film),
        );
      },
    ),
  );

  Widget reviewsSection(ColorScheme colors, Map data) {
    final reviews = records(data['reviews']).toList();
    return DetailSection(
      title: label('Үнэлгээ ба сэтгэгдэл', 'Reviews'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            onPressed: busy ? null : () => rate(data),
            icon: const Icon(LucideIcons.pencil),
            label: Text(
              data['mine'] == null ? tr('Үнэлгээ бичих') : tr('Үнэлгээ засах'),
            ),
          ),
          const SizedBox(height: 12),
          if (reviews.isEmpty)
            Text(
              tr('Одоогоор сэтгэгдэл алга.'),
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          for (final review in reviews)
            Card(
              color: colors.surfaceContainer,
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (review['profile_id'] case final int id)
                    TextButton.icon(
                      onPressed: () => openProfile(context, widget.account, id: id),
                      icon: const Icon(LucideIcons.circleUserRound, size: 17),
                      label: Text([value(review['who']), if (visibleProfileHandle(value(review['profile_username'])) case final handle?) '@$handle']
                        .nonNulls.join(' · ')),
                    )
                  else
                    Text(value(review['who']) ?? tr('Шүүмжлэгч')),
                  if (review['rating'] != null) Text('${review['rating']} / 100'),
                ]),
                subtitle: review['spoiler'] == true
                    ? ExpansionTile(
                        dense: true,
                        title: Text(label('Үйл явдал задруулсан сэтгэгдэл', 'Show spoiler review')),
                        children: [Text(value(review['summary']) ?? '')],
                      )
                    : Text(
                        value(review['summary']) ?? '',
                        style: TextStyle(color: colors.onDetailCardMuted),
                      ),
                trailing:
                    review['who'] is String &&
                        (widget.account.admin ||
                            review['owner'] == true ||
                            (review['isuser'] == true &&
                                review['who'] == widget.account.username))
                    ? IconButton(
                        tooltip: tr('Устгах'),
                        icon: const Icon(LucideIcons.trash2),
                        onPressed: busy
                            ? null
                            : () => deleteReview(
                                (review['author'] ?? review['who']).toString(),
                              ),
                      )
                    : null,
              ),
            ),
        ],
      ),
    );
  }

  final pageScroll = ScrollController();

  @override
  void dispose() {
    pageScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MovieDetailTheme(child: Builder(builder: buildDetail));

  Widget buildDetail(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            final inset = CinemaLayout.gutter(width);
            return FutureBuilder(
              future: details,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Scaffold(
                    appBar: AppBar(
                      title: Text(
                        widget.title,
                        style: cinemaText(
                          FontWeight.w900,
                          theme.textTheme.titleLarge,
                        ),
                      ),
                    ),
                    body: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.cloudOff,
                              size: 42,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              errorMessage(snapshot.error!),
                              textAlign: TextAlign.center,
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => details = fetch()),
                              child: Text(tr('Дахин оролдох')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return DetailSkeleton(
                    inset: inset,
                    wide: width >= 900,
                    loadingLabel: label('Ачаалж байна', 'Loading'),
                  );
                }
                final data = snapshot.requireData;
                final crew = data['crew'] as Map? ?? {};
                final cast = records(crew['ACTED_IN']).toList();
                final directors = records(crew['DIRECTED']).toList();
                final writers = records(crew['WROTE']).toList();
                final producers = records(crew['PRODUCED']).toList();
                final images = records(data['images']).toList();
                final videos = records(data['videos']).toList();
                final related = records(data['similar'])
                    .where((movie) => value(movie['title']) != null)
                    .toList();
                final hasVideo = hasTrailer(data, videos);
                final tab = selectedTab ?? widget.initialTab;
                final sections = switch (tab) {
                  1 => <Widget>[
                    if (cast.isNotEmpty) castSection(cast, full: true),
                    if (directors.isNotEmpty ||
                        writers.isNotEmpty ||
                        producers.isNotEmpty)
                      DetailSection(
                        title: label('Бүтээлч баг', 'Crew'),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (final person in directors)
                              filmmaker(
                                colors,
                                person,
                                label('Найруулагч', 'Director'),
                              ),
                            for (final person in writers)
                              filmmaker(
                                colors,
                                person,
                                label('Зохиолч', 'Writer'),
                              ),
                            for (final person in producers)
                              filmmaker(
                                colors,
                                person,
                                label('Продюсер', 'Producer'),
                              ),
                          ],
                        ),
                      ),
                  ],
                  2 => <Widget>[
                    if (hasVideo) videoSection(data, videos)
                    else DetailSection(
                      title: label('Трейлерүүд', 'Trailers'),
                      child: OutlinedButton.icon(
                        onPressed: () => openTrailer(data),
                        icon: const Icon(LucideIcons.search),
                        label: Text(label('Трейлер хайх', 'Find Trailer')),
                      ),
                    ),
                  ],
                  3 => <Widget>[reviewsSection(colors, data)],
                  _ => <Widget>[
                    overview(colors, data, width, directors, writers),
                    if (cast.isNotEmpty)
                      castSection(cast.take(10).toList(), full: false),
                    if (hasVideo) videoSection(data, videos),
                    if (images.isNotEmpty) gallerySection(images),
                    if (related.isNotEmpty) relatedSection(related),
                  ],
                };
                return CustomScrollView(
                  key: const PageStorageKey('movie-scroll'),
                  controller: pageScroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: hero(data, videos, width, inset, colors.surface),
                    ),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: DetailTabHeader(
                        child: Container(
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            border: Border(
                              bottom: BorderSide(color: colors.outlineVariant),
                            ),
                          ),
                          alignment: Alignment.centerLeft,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                detailTab(
                                  colors,
                                  tab,
                                  0,
                                  label('Тойм', 'Overview'),
                                ),
                                if (cast.isNotEmpty ||
                                    directors.isNotEmpty ||
                                    writers.isNotEmpty ||
                                    producers.isNotEmpty)
                                  detailTab(
                                    colors,
                                    tab,
                                    1,
                                    label('Жүжигчид', 'Cast'),
                                  ),
                                  detailTab(
                                    colors,
                                    tab,
                                    2,
                                    label('Трейлерүүд', 'Trailers'),
                                  ),
                                detailTab(
                                  colors,
                                  tab,
                                  3,
                                  label('Сэтгэгдэл', 'Reviews'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(inset, 26, inset, 55),
                      sliver: SliverList.builder(
                        key: ValueKey(tab),
                        itemCount: sections.length,
                        itemBuilder: (_, index) => Padding(
                          padding: EdgeInsets.only(top: index == 0 ? 0 : 30),
                          child: DetailReveal(child: sections[index]),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget detailTab(ColorScheme colors, int tab, int index, String title) =>
      Semantics(
        selected: tab == index,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: () {
            if (index != tab) {
              PageStorage.maybeOf(context)?.writeState(context, index);
              setState(() => selectedTab = index);
            }
          },
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: tab == index ? colors.primary : Colors.transparent,
                ),
              ),
            ),
            child: Text(
              title,
              style: cinemaText(
                FontWeight.w500,
                TextStyle(
                  color: tab == index
                      ? colors.onSurface
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({this.review});
  final Map? review;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  final form = GlobalKey<FormState>();
  late bool spoiler = widget.review?['spoiler'] == true;
  late final rating = TextEditingController(
    text: widget.review?['rating']?.toString(),
  );
  late final summary = TextEditingController(
    text: widget.review?['summary']?.toString(),
  );

  @override
  void dispose() {
    rating.dispose();
    summary.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Киноны үнэлгээ')),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: rating,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Үнэлгээ (0–100)')),
            validator: (value) {
              final score = int.tryParse(value?.trim() ?? '');
              return score == null || score < 0 || score > 100
                  ? tr('0–100 хооронд бүхэл тоо оруулна уу.')
                  : null;
            },
          ),
          TextFormField(
            controller: summary,
            maxLength: 1000,
            maxLines: 3,
            decoration: InputDecoration(labelText: tr('Сэтгэгдэл')),
            validator: (value) => value == null || value.trim().isEmpty
                ? tr('Сэтгэгдэл бичнэ үү.')
                : null,
          ),
          SwitchListTile(
            title: Text(cinemaLanguage == 'en' ? 'Contains spoilers' : 'Үйл явдлыг задруулна'),
            value: spoiler, onChanged: (value) => setState(() => spoiler = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Цуцлах')),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, {
              'rating': int.parse(rating.text.trim()),
              'summary': summary.text.trim(),
              'spoiler': spoiler,
            });
          }
        },
        child: Text(tr('Хадгалах')),
      ),
    ],
  );
}
