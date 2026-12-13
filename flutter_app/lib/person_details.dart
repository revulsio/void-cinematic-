import 'package:flutter/material.dart';
import 'cinema_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account.dart';
import 'language.dart';
import 'movie_detail_widgets.dart';
import 'movie_details.dart' show MovieDetails;

String _label(String mn, String en) => cinemaLanguage == 'en' ? en : mn;
String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
List<Map> _rows(Object? value) =>
    value is List ? value.whereType<Map>().toList() : [];

class PersonCredits extends StatefulWidget {
  const PersonCredits({
    super.key,
    required this.name,
    this.personId,
    required this.account,
    required this.poster,
  });

  final String name;
  final int? personId;
  final Account account;
  final Widget Function(String?) poster;

  @override
  State<PersonCredits> createState() => _PersonCreditsState();
}

class _PersonCreditsState extends State<PersonCredits> {
  late var profile = _load();
  String? selectedRole;

  Future<Map<String, dynamic>> _load() => widget.account.api.request(
    '/api/person',
    query: {
      'name': widget.name,
      if (widget.personId case final id?) 'id': '$id',
    },
  );

  String _role(String key) => switch (key) {
    'ACTED_IN' || 'Acting' => _label('Жүжигчин', 'Acting'),
    'DIRECTED' || 'Directing' => _label('Найруулагч', 'Directing'),
    'WROTE' || 'Writing' => _label('Зохиолч', 'Writing'),
    'PRODUCED' || 'Production' => _label('Продюсер', 'Production'),
    _ => key,
  };

  int? _age(Map person) {
    final birth = DateTime.tryParse(_text(person['birthday']) ?? '');
    if (birth == null) return null;
    final end =
        DateTime.tryParse(_text(person['deathday']) ?? '') ?? DateTime.now();
    if (end.isBefore(birth)) return null;
    final beforeBirthday =
        end.month < birth.month ||
        (end.month == birth.month && end.day < birth.day);
    return end.year - birth.year - (beforeBirthday ? 1 : 0);
  }

  void _openFilm(Map film) => openCinemaRoute<void>(
    context, cinemaDetailUri('movie', film['id'] as int),
      (_) => MovieDetails(
        movieId: film['id'] as int,
        title: film['title'] as String,
        account: widget.account,
        poster: widget.poster,
      ),
  );

  List<Map> _films(Object? value) =>
      _rows(value)
          .where((film) => film['id'] is int && _text(film['title']) != null)
          .toList();

  Widget _movieCard(Map film) => DetailCard(
    image: widget.poster(_text(film['image'])),
    title: _text(film['title']),
    subtitle: _text(film['release_date']) ?? _text(film['year']),
    onTap: () => _openFilm(film),
  );

  Widget _filmRail(String title, List<Map> films) => DetailSection(
    title: title,
    child: DetailRail(
      count: films.length,
      height: 236,
      width: 128,
      itemBuilder: (_, index) => _movieCard(films[index]),
    ),
  );

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        !uri.hasAuthority) {
      return;
    }
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).onError((_, _) => false);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _label('Холбоосыг нээж чадсангүй.', 'Could not open the link.'),
          ),
        ),
      );
    }
  }

  Widget _header(Map person, bool wide) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final department = _text(person['department']);
    final biography = _text(person['biography']);
    final birth = _text(person['birthday']) ?? _text(person['born']);
    final birthplace = _text(person['birthplace']);
    final age = _age(person);
    final popularity = person['popularity'];
    final links = person['links'];
    final facts = <(String, String)>[
      if (department != null)
        (_label('Танигдсан салбар', 'Known for department'), _role(department)),
      if (birth != null) (_label('Төрсөн огноо', 'Birthday'), birth),
      if (age != null)
        (
          _text(person['deathday']) == null
              ? _label('Нас', 'Age')
              : _label('Нас барсан нас', 'Age at death'),
          '$age',
        ),
      if (birthplace != null)
        (_label('Төрсөн газар', 'Birthplace'), birthplace),
      if (popularity is num && popularity.isFinite)
        (
          _label('Алдаршлын индекс', 'TMDB popularity'),
          popularity.toStringAsFixed(1),
        ),
    ];
    final portrait = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: wide ? 224 : 150,
        height: wide ? 320 : 212,
        child: DetailImage(
          _text(person['image']),
          icon: LucideIcons.circleUserRound,
        ),
      ),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (department != null)
          Text(
            _role(department),
            style: text.labelLarge?.copyWith(color: colors.primary),
          ),
        SelectableText(
          _text(person['name']) ?? widget.name,
          style: text.displaySmall,
        ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              for (final (label, value) in facts)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: text.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Text(value, style: text.bodyMedium),
                  ],
                ),
            ],
          ),
        ],
        if (biography != null) ...[
          const SizedBox(height: 22),
          DetailSection(
            title: _label('Намтар', 'Biography'),
            child: SelectableText(biography, style: text.bodyLarge),
          ),
        ],
        if (links is Map && links.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in links.entries)
                if (entry.value case final String url)
                  OutlinedButton.icon(
                    onPressed: () => _openLink(url),
                    icon: const Icon(LucideIcons.externalLink, size: 15),
                    label: Text(
                      entry.key == 'Website'
                          ? _label('Албан ёсны сайт', 'Official website')
                          : entry.key.toString(),
                    ),
                  ),
            ],
          ),
        ],
      ],
    );
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              portrait,
              const SizedBox(width: 30),
              Expanded(child: content),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [portrait, const SizedBox(height: 16), content],
          );
  }

  Widget _profile(Map person, double width) {
    final filmography = person['filmography'];
    final roles = <String, List<Map>>{
      if (filmography is Map)
        for (final key in ['ACTED_IN', 'DIRECTED', 'WROTE', 'PRODUCED'])
          key: _films(filmography[key]),
    }..removeWhere((_, films) => films.isEmpty);
    final selected = selectedRole;
    final filmsById = <int, Map>{
      for (final section in roles.entries)
        if (selected == null || selected == section.key)
          for (final film in section.value) film['id'] as int: film,
    };
    final allFilms = _films(person['films']);
    final films = (selected == null && allFilms.isNotEmpty
      ? allFilms : filmsById.values.toList())
      ..sort(
        (a, b) => (_text(b['release_date']) ?? _text(b['year']) ?? '')
            .compareTo(_text(a['release_date']) ?? _text(a['year']) ?? ''),
      );
    final portraits = _rows(person['images'])
        .where(
          (photo) =>
              _text(photo['preview']) != null && _text(photo['full']) != null,
        )
        .toList();
    final known = _films(person['known_for']);
    final upcoming = _films(person['upcoming']);
    final inset = width < 640 ? 18.0 : 36.0;

    return CustomScrollView(
      key: const PageStorageKey('actor-scroll'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 26, inset, 16),
          sliver: SliverList.list(
            children: [
              _header(person, width >= 700),
              if (known.isNotEmpty) ...[
                const SizedBox(height: 30),
                _filmRail(_label('Танигдсан бүтээлүүд', 'Known for'), known),
              ],
              if (upcoming.isNotEmpty) ...[
                const SizedBox(height: 24),
                _filmRail(
                  _label('Удахгүй гарах кино', 'Upcoming movies'),
                  upcoming,
                ),
              ],
              if (portraits.isNotEmpty) ...[
                const SizedBox(height: 24),
                DetailSection(
                  title: _label('Гэрэл зургууд', 'Profile gallery'),
                  child: DetailRail(
                    count: portraits.length,
                    height: 172,
                    width: 110,
                    itemBuilder: (_, index) => DetailCard(
                      semanticLabel: _label(
                        'Зураг томруулах',
                        'Enlarge profile photo',
                      ),
                      image: DetailImage(_text(portraits[index]['preview'])),
                      onTap: () =>
                          _openLink(portraits[index]['full'] as String),
                    ),
                  ),
                ),
              ],
          if (films.isNotEmpty) ...[
                const SizedBox(height: 24),
                DetailSection(
                  title: _label('Кино бүтээлүүд', 'Filmography'),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final key in <String?>[null, ...roles.keys])
                        ChoiceChip(
                          label: Text(
                            key == null ? _label('Бүгд', 'All') : _role(key),
                          ),
                          selected: key == selected,
                          onSelected: (_) => setState(() => selectedRole = key),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (films.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 32),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 176,
                mainAxisExtent: 228,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: films.length,
              itemBuilder: (_, index) => _movieCard(films[index]),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.name)),
    body: LayoutBuilder(
      builder: (context, box) => FutureBuilder(
        future: profile,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return DetailSkeleton(
              inset: 18,
              wide: box.maxWidth >= 700,
              loadingLabel: _label(
                'Хүний мэдээлэл уншиж байна',
                'Loading profile',
              ),
            );
          }
          final person = snapshot.data;
          if (person != null) return _profile(person, box.maxWidth);
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(LucideIcons.circleAlert, size: 30),
                  const SizedBox(height: 12),
                  Text(
                    _label(
                      'Хүний мэдээллийг ачаалж чадсангүй.',
                      'Could not load this profile.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () {
                      final retry = _load();
                      setState(() {
                        profile = retry;
                      });
                    },
                    icon: const Icon(LucideIcons.refreshCw),
                    label: Text(_label('Дахин оролдох', 'Retry')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
