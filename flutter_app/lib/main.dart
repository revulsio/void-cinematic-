import 'language.dart';

import 'dart:async';
import 'dart:math' as math;

import 'account.dart';
import 'brand.dart';
import 'cinema_layout.dart';
import 'cinema_hover.dart';
import 'cinema_navigation.dart';
import 'cinema_router.dart';
import 'cinema_search.dart';
import 'movie_api.dart';
import 'membership.dart';
import 'movie_details.dart';
import 'recommendation_chat.dart';
import 'profile_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  LucideIcons.forceCompileTimeTreeShaking();
  GoogleFonts.config.allowRuntimeFetching = false;
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString(
      'assets/fonts/roboto_condensed/OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(['Roboto Condensed'], license);
  });
  await GoogleFonts.pendingFonts([
    cinemaText(FontWeight.w400),
    cinemaText(FontWeight.w700),
  ]);
  final prefs = SharedPreferencesAsync();
  final dark = await prefs.getBool('dark_theme') ?? true;
  cinemaLanguage = await prefs.getString('language') == 'en' ? 'en' : 'mn';
  runApp(MovieDb(prefs: prefs, initialDark: dark));
}

class MovieDb extends StatefulWidget {
  const MovieDb({super.key, required this.prefs, required this.initialDark});
  final SharedPreferencesAsync prefs;
  final bool initialDark;

  @override
  State<MovieDb> createState() => _MovieDbState();
}

class _MovieDbState extends State<MovieDb> {
  late bool dark = widget.initialDark;
  final account = Account(MovieApi());
  late final searchMemory = CinemaSearchMemory(account.api)..loadHistory();
  late final session = account.refresh().catchError((Object _) {});
  late final router = CinemaRouter(screen);
  final parser = CinemaRouteParser();

  void toggleTheme() {
    setState(() => dark = !dark);
    widget.prefs.setBool('dark_theme', dark);
  }

  void changeLanguage(String language) {
    if (language == cinemaLanguage) return;
    setState(() => cinemaLanguage = language);
    widget.prefs.setString('language', language);
  }

  Widget screen(Uri uri, BuildContext context) {
    if (isCatalogRoute(uri)) {
      return Catalog(route: uri, account: account, language: cinemaLanguage,
        searchMemory: searchMemory,
        onLanguageChanged: changeLanguage, onToggleTheme: toggleTheme);
    }
    final parts = uri.pathSegments;
    final id = parts.length == 2 ? int.tryParse(parts.last) : null;
    final name = uri.queryParameters['name'];
    final tab = (int.tryParse(uri.queryParameters['tab'] ?? '') ?? 0).clamp(0, 3);
    Widget poster(String? path) => Poster(path: path);
    Future<void> openMovie(Movie movie) async {
      await router.push<void>(context, cinemaDetailUri('movie', movie.id, name: movie.title));
    }
    return switch (parts.firstOrNull) {
      'movie' when id != null || name != null => MovieDetails(
        title: name ?? tr('Дэлгэрэнгүй'), movieId: id, initialTab: tab,
        account: account, poster: poster),
      'actor' when id != null || name != null => PersonCredits(
        name: name ?? '', personId: id, account: account, poster: poster),
      'profile' || 'saved' || 'recommendations' || 'admin' || 'membership' => FutureBuilder<void>(future: session, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        return ListenableBuilder(listenable: account, builder: (context, _) {
          if (account.username == null) return AccountPage(account: account, closeOnSuccess: false);
          return switch (parts.first) {
            'membership' => MembershipPage(
              account: account,
              reference: parts.length == 2 && parts[1] == 'checkout'
                  ? uri.queryParameters['reference'] ?? ''
                  : null,
            ),
            'saved' => SavedMovies(account: account, openMovie: openMovie),
            'recommendations' => RecommendationChat(account: account, poster: poster),
            'admin' => account.admin ? AdminDashboard(api: account.api) : Scaffold(
              appBar: AppBar(), body: Center(child: Text(navText(cinemaLanguage,
                'Administrator access required', 'Админы эрх шаардлагатай')))),
            _ => ProfilePage(account: account, id: id, onTheme: toggleTheme,
                onLanguage: changeLanguage, initialAction: switch (uri.queryParameters['action']) {
                  'edit' => AccountMenuAction.edit,
                  'settings' => AccountMenuAction.settings,
                  'privacy' => AccountMenuAction.privacy,
                  _ => null,
                }),
          };
        });
      }),
      'search' => Scaffold(
        appBar: AppBar(title: Text(navText(cinemaLanguage, 'Search', 'Хайлт'))),
        body: SafeArea(child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Padding(padding: const EdgeInsets.all(12), child: LayoutBuilder(
            builder: (context, constraints) => CinemaSearch(
              memory: searchMemory, language: cinemaLanguage, modal: true,
              initialQuery: uri.queryParameters['q'] ?? '',
              maxResultsHeight: (constraints.maxHeight - 64).clamp(0.0, double.infinity),
              onChoice: (choice) {
                final target = switch (choice.kind) {
                  SearchKind.movie => cinemaDetailUri('movie', choice.data['id'] as int?, name: choice.title),
                  SearchKind.person => cinemaDetailUri('actor', choice.data['id'] as int?, name: choice.title),
                  SearchKind.genre => Uri(path: '/genres', queryParameters: {'genre': choice.data['genre'] as String}),
                  SearchKind.query => Uri(path: '/discover', queryParameters: {'q': choice.title}),
                };
                unawaited(router.push<void>(context, target));
              },
            ),
          )),
        ))),
      ),
      'settings' => Scaffold(
        appBar: AppBar(title: Text(tr('Тохиргоо'))),
        body: ListTile(leading: const Icon(LucideIcons.sunMoon),
          title: Text(tr('Харагдах горим солих')), onTap: toggleTheme)),
      _ => Scaffold(appBar: AppBar(), body: Center(
        child: Text(navText(cinemaLanguage, 'Page not found', 'Хуудас олдсонгүй')))),
    };
  }

  @override
  void initState() {
    super.initState();
    unawaited(session);
  }

  @override
  void dispose() {
    router.dispose();
    searchMemory.dispose();
    account.api.close();
    account.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    title: 'Void Cinema',
    theme: cinemaTheme(Brightness.light),
    darkTheme: cinemaTheme(Brightness.dark),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    routeInformationParser: parser,
    routerDelegate: router,
  );
}

class Movie {
  Movie(Map<String, dynamic> json)
    : id = json['id'] as int?,
      title = json['title'] as String,
      year = json['year']?.toString() ?? '',
      description = json['description']?.toString() ?? '',
      rating = json['rating'] as num?,
      image = json['image'] as String?,
      backdrop = json['backdrop'] as String?,
      genres = (json['genres'] as List? ?? []).whereType<String>().toList();

  final String title, year, description;
  final int? id;
  final num? rating;
  final String? image, backdrop;
  final List<String> genres;
}

class Catalog extends StatefulWidget {
  const Catalog({
    super.key,
    required this.onToggleTheme,
    required this.language,
    required this.onLanguageChanged,
    required this.route,
    required this.account,
    required this.searchMemory,
  });
  final VoidCallback onToggleTheme;
  final String language;
  final ValueChanged<String> onLanguageChanged;
  final Uri route;
  final Account account;
  final CinemaSearchMemory searchMemory;

  @override
  State<Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<Catalog> {
  final search = TextEditingController();
  final catalogKey = GlobalKey();
  final scroll = ScrollController();
  final fromYear = TextEditingController();
  final toYear = TextEditingController();
  Account get account => widget.account;
  CinemaSearchMemory get searchMemory => widget.searchMemory;
  bool collapsed = false, filtersOpen = false;
  List<Movie> movies = [];
  List<Movie> heroMovies = [];
  String query = '';
  String appliedFromYear = '', appliedToYear = '';
  String sort = 'newest';
  String genre = '';
  String? catalogSource;
  List<String> genres = [];
  int destination = 0;
  String? loadError;
  int page = 1;
  bool loading = false, failed = false, more = false;
  bool retryNextPage = false;
  int requestNumber = 0;
  final scrollOffsets = <Uri, double>{};
  static const catalogPaths = {
    0: '/', 1: '/discover', 2: '/genres', 3: '/thriller',
    9: '/trailers', 10: '/trending',
  };

  void readRoute() {
    final uri = widget.route;
    destination = catalogPaths.entries
        .where((entry) => entry.value == uri.path).firstOrNull?.key ?? 0;
    final params = uri.queryParameters;
    search.text = query = params['q'] ?? '';
    fromYear.text = appliedFromYear = params['y1'] ?? '';
    toYear.text = appliedToYear = params['y2'] ?? '';
    genre = params['genre'] ?? (destination == 3 ? 'Thriller' : '');
    final defaultSort = destination == 9 || destination == 10 ? 'trending' : 'newest';
    sort = switch (params['sort']) {
      'newest' || 'oldest' || 'title' || 'rating' || 'popular' || 'trending' => params['sort']!,
      _ => defaultSort,
    };
  }

  @override
  void didUpdateWidget(covariant Catalog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route != widget.route) {
      scrollOffsets[oldWidget.route] = scroll.hasClients ? scroll.offset : 0;
      readRoute();
      load();
    }
    if (oldWidget.language != widget.language) {
      heroMovies = [];
      load();
    }
  }

  @override
  void initState() {
    super.initState();
    readRoute();
    load();
  }

  @override
  void dispose() {
    scroll.dispose();
    fromYear.dispose();
    toYear.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool next = false}) async {
    final request = ++requestNumber;
    final target = next ? page + 1 : 1;
    final term = query;
    setState(() {
      loading = true;
      failed = false;
      loadError = null;
      if (!next) {
        movies = [];
        more = false;
      }
    });
    try {
      final data = await account.api.request(
        '/api/catalog',
        query: {
          'q': term,
          'page': '$target',
          'y1': appliedFromYear,
          'y2': appliedToYear,
          'sort': sort,
          'genre': genre,
        },
      );
      final items = (data['items'] as List)
          .map((item) => Movie(item as Map<String, dynamic>))
          .toList();
      if (!mounted || request != requestNumber) return;
      setState(() {
        movies = [...movies, ...items];
        genres = (data['genres'] as List? ?? []).whereType<String>().toList();
        catalogSource = data['source'] as String?;
        if (term.isEmpty &&
            target == 1 &&
            appliedFromYear.isEmpty &&
            appliedToYear.isEmpty &&
            genre.isEmpty &&
            sort == 'newest') {
          heroMovies = items;
        }
        page = target;
        more = data['has_more'] == true;
        loading = false;
      });
      if (!next) {
        final uri = widget.route;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.route != uri || !scroll.hasClients) return;
          if (scrollOffsets[uri] case final offset?) {
            scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
          } else if (destination != 0 || uri.hasQuery) {
            browse();
          } else {
            scroll.jumpTo(0);
          }
        });
      }
    } catch (error) {
      if (!mounted || request != requestNumber) return;
      setState(() {
        loading = false;
        failed = true;
        retryNextPage = next;
        loadError = errorMessage(error);
      });
    }
  }

  void browse() {
    final target = catalogKey.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Duration(milliseconds: 320),
      );
    }
  }

  void submit(String value) {
    final parameters = {
      if (value.trim().isNotEmpty) 'q': value.trim(),
      if (fromYear.text.trim().isNotEmpty) 'y1': fromYear.text.trim(),
      if (toYear.text.trim().isNotEmpty) 'y2': toYear.text.trim(),
      if (sort != 'newest') 'sort': sort,
      if (genre.isNotEmpty) 'genre': genre,
    };
    final uri = Uri(path: catalogPaths[destination],
      queryParameters: parameters.isEmpty ? null : parameters);
    unawaited(openCinemaRoute<void>(context, uri, (_) => const SizedBox.shrink()));
  }

  Future<void> showMovie(Movie movie, {bool trailers = false}) async {
    final changed = await openCinemaRoute<bool>(
      context, cinemaDetailUri('movie', movie.id, name: movie.title, tab: trailers ? 2 : 0),
        (_) => MovieDetails(
          title: movie.title,
          movieId: movie.id,
          initialTab: trailers ? 2 : 0,
          account: account,
          poster: (path) => Poster(path: path),
        ),
    );
    if (changed == true && mounted) load();
  }

  Future<void> showCollection() async {
    if (account.username == null) await openAccount(context, account);
    if (!mounted || account.username == null) return;
    await openCinemaRoute<void>(context, Uri(path: '/saved'),
      (_) => SavedMovies(account: account, openMovie: showMovie),
    );
  }

  Future<void> showRecommendations() async {
    if (account.username == null) await openAccount(context, account);
    if (!mounted || account.username == null) return;
    await openCinemaRoute<void>(context, Uri(path: '/recommendations'),
        (_) => RecommendationChat(
          account: account,
          poster: (path) => Poster(path: path),
        ),
    );
  }

  Future<void> openAdmin() async {
    if (!account.admin) return;
    await openCinemaRoute<void>(context, Uri(path: '/admin'),
      (_) => AdminDashboard(api: account.api),
    );
  }

  Future<void> selectDestination(int index) async {
    if (index == 0) {
      if (widget.route == Uri(path: '/')) {
        if (scroll.hasClients) scroll.jumpTo(0);
      } else {
        await openCinemaRoute<void>(context, Uri(path: '/'), (_) => const SizedBox.shrink());
      }
      return;
    }
    if (index == 12) {
      await openSearch(history: true);
      return;
    }
    if (index == 1) {
      await openCinemaRoute<void>(context, Uri(path: catalogPaths[index]),
        (_) => const SizedBox.shrink());
      return;
    }
    if (index == 2 || index == 3 || index == 9 || index == 10) {
      if (index >= 9) search.clear();
      setState(() {
        destination = index;
        genre = index == 3 ? 'Thriller' : '';
        sort = index >= 9 ? 'trending' : 'newest';
      });
      submit(search.text);
      return;
    }
    switch (index) {
      case 4:
        await showCollection();
      case 5:
        await showRecommendations();
      case 7:
        await openCinemaRoute<void>(context, Uri(path: '/settings'),
          (context) => AlertDialog(
            title: Text(tr('Тохиргоо')),
            content: ListTile(
              leading: const Icon(LucideIcons.sunMoon, size: 21),
              title: Text(tr('Харагдах горим солих')),
              onTap: widget.onToggleTheme,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('Хаах')),
              ),
            ],
          ),
        );
      case 8:
        await openAdmin();
    }
  }

  String label(String en, String mn) => navText(widget.language, en, mn);

  Future<void> sidebarAccount(AccountMenuAction action) async {
    if (action == AccountMenuAction.signOut) {
      try {
        await account.signOut();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
      return;
    }
    if (account.username == null) await openAccount(context, account);
    if (!mounted || account.username == null) return;
    await openProfile(context, account, onTheme: widget.onToggleTheme,
      onLanguage: widget.onLanguageChanged, initialAction: action);
  }

  Widget sidebar({required bool drawer}) => ListenableBuilder(
    listenable: account,
    builder: (context, _) => CinemaSidebar(
      language: widget.language, account: account, selected: destination,
      collapsed: !drawer && collapsed,
      onPick: (id) {
        if (drawer) Navigator.pop(context);
        selectDestination(id);
      },
      onAccount: (action) {
        if (drawer) Navigator.pop(context);
        sidebarAccount(action);
      },
      onLanguage: widget.onLanguageChanged, onTheme: widget.onToggleTheme,
      onUpgrade: () {
        if (drawer) Navigator.pop(context);
        unawaited(openCinemaRoute<void>(this.context, Uri(path: '/membership'),
          (_) => MembershipPage(account: account)));
      },
      onCollapse: drawer ? null : () => setState(() => collapsed = !collapsed),
    ),
  );

  Future<void> openSearch({bool history = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await openCinemaRoute<void>(context, Uri(path: '/search', queryParameters:
      history ? {'view': 'history'} : search.text.isEmpty ? null : {'q': search.text}),
      (_) => const SizedBox.shrink(),
    );
  }

  void handleSearch(SearchChoice choice) {
    switch (choice.kind) {
      case SearchKind.movie:
        showMovie(Movie(choice.data));
      case SearchKind.person:
        openCinemaRoute<void>(context,
          cinemaDetailUri('actor', choice.data['id'] as int?, name: choice.title),
          (_) => PersonCredits(name: choice.title, personId: choice.data['id'] as int?,
            account: account, poster: (path) => Poster(path: path)),
        );
      case SearchKind.genre:
        search.clear();
        setState(() { destination = 2; genre = choice.data['genre'] as String; });
        submit('');
      case SearchKind.query:
        search.text = choice.title;
        setState(() => destination = 1);
        submit(choice.title);
    }
  }

  Widget searchFilters() {
    final colors = CinemaChrome(context);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.surface,
        border: Border.all(color: colors.border), borderRadius: BorderRadius.circular(10)),
      child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final field in [(tr('Эхлэх он'), fromYear), (tr('Дуусах он'), toYear)])
          SizedBox(width: 116, child: TextField(controller: field.$2,
            keyboardType: TextInputType.number, onSubmitted: (_) => applyFilters(),
            decoration: InputDecoration(isDense: true, labelText: field.$1))),
        DropdownButton<String>(value: sort, items: [
          for (final item in {
            'newest': tr('Шинэ'), 'oldest': tr('Хуучин'), 'title': tr('Нэр'),
            'rating': tr('Үнэлгээ'), 'popular': tr('Олны сонголт'),
            if (sort == 'trending') 'trending': label('Trending', 'Эрэлттэй'),
          }.entries) DropdownMenuItem(value: item.key, child: Text(item.value)),
        ], onChanged: (value) { if (value != null) setState(() => sort = value); }),
        FilledButton(onPressed: applyFilters, child: Text(tr('Шүүлтүүр хэрэглэх'))),
      ]),
    );
  }

  void applyFilters() {
    setState(() => filtersOpen = false);
    submit(search.text);
  }


  Widget catalogHeading(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        switch (destination) {
          9 => label('Browse Trailers', 'Трейлер үзэх'),
          10 => label('Trending Movies', 'Эрэлттэй кино'),
          _ => genre.isEmpty ? tr('Киноны каталог') : genreLabel(genre),
        },
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      if (catalogSource case final String source)
        Text(source, style: Theme.of(context).textTheme.labelMedium),
      if (genres.isNotEmpty) ...[
        const SizedBox(height: 16),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final option in ['', ...genres])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(option.isEmpty ? tr('Бүгд') : genreLabel(option)),
                    selected: genre == option,
                    onSelected: (_) {
                      setState(() {
                        genre = option;
                        destination = option == 'Thriller' ? 3 : 2;
                      });
                      submit(search.text);
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    ],
  );

  Widget catalogStatus() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      children: [
        if (loading) const CircularProgressIndicator(),
        if (failed)
          TextButton(
            onPressed: () => load(next: retryNextPage),
            child: Text('${loadError ?? tr('Каталог ачаалсангүй.')}  ↻'),
          ),
        if (!loading && !failed && !more && movies.isEmpty)
          Text(tr('Кино олдсонгүй.')),
        if (more && !loading && !failed)
          TextButton(
            onPressed: () => load(next: true),
            child: Text(tr('Илүү олон кино')),
          ),
      ],
    ),
  );


  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= CinemaLayout.desktopBreakpoint;
    final gutter = CinemaLayout.gutter(width);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): openSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): openSearch,
      },
      child: Focus(autofocus: true, child: Scaffold(
        backgroundColor: CinemaChrome(context).background,
        drawer: desktop ? null : Drawer(width: CinemaSidebar.expandedWidth,
          child: SafeArea(child: sidebar(drawer: true))),
        appBar: desktop ? null : AppBar(
          title: const MovieBrand(),
          leading: Builder(builder: (context) => IconButton(
            icon: const Icon(LucideIcons.menu, size: 22),
            tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
            onPressed: () => Scaffold.of(context).openDrawer(),
          )),
          actions: [
            IconButton(onPressed: openSearch, icon: const Icon(LucideIcons.search, size: 21),
              tooltip: label('Open search', 'Хайлт нээх')),
          ],
        ),
        body: SafeArea(
          child: Row(
            children: [
              if (desktop) sidebar(drawer: false),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final gridWidth = math.max(0.0, constraints.maxWidth - 2 * gutter);
                    final narrow = constraints.maxWidth < 600;
                    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
                    final railCardWidth = (CinemaLayout.cardWidth(gridWidth) * .8)
                        .clamp(116.0, 174.0);
                    return CustomScrollView(
                      controller: scroll,
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: gutter),
                          sliver: SliverMainAxisGroup(
                            slivers: [
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      CinemaSearch(
                                        controller: search,
                                        memory: searchMemory,
                                        language: widget.language,
                                        onChoice: handleSearch,
                                        onShortcut: openSearch,
                                        onClear: () {
                                          if (query.isNotEmpty) submit('');
                                        },
                                        onFilters: () => setState(() => filtersOpen = !filtersOpen),
                                        filtersOpen: filtersOpen,
                                      ),
                                      if (filtersOpen) searchFilters(),
                                    ],
                                  ),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: HeroBanner(
                                  movies: heroMovies,
                                  narrow: narrow,
                                  onBrowse: browse,
                                  onMovie: showMovie,
                                ),
                              ),
                              if (heroMovies.isNotEmpty)
                                SliverToBoxAdapter(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const SizedBox(height: 16),
                                      Text(
                                        tr('Сүүлийн үеийн кино'),
                                        style: Theme.of(context).textTheme.titleLarge,
                                      ),
                                      const SizedBox(height: 12),
                                      SizedBox(
                                        height: railCardWidth / CinemaLayout.posterAspectRatio +
                                            CinemaLayout.captionHeight(textScale),
                                        child: ListView.separated(
                                          scrollDirection: Axis.horizontal,
                                          itemCount: math.min(heroMovies.length, 10),
                                          separatorBuilder: (_, _) => const SizedBox(width: CinemaLayout.gridSpacing),
                                          itemBuilder: (context, index) {
                                            final movie = heroMovies[index];
                                            return SizedBox(
                                              width: railCardWidth,
                                              child: MovieTile(movie: movie, onTap: () => showMovie(movie),
                                                onTrailer: () => showMovie(movie, trailers: true)),
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  key: catalogKey,
                                  padding: const EdgeInsets.only(top: 32, bottom: 16),
                                  child: catalogHeading(context),
                                ),
                              ),
                              SliverGrid.builder(
                                itemCount: movies.length,
                                gridDelegate: CinemaLayout.grid(gridWidth, textScale: textScale),
                                itemBuilder: (context, index) {
                                  final movie = movies[index];
                                  return MovieTile(
                                    movie: movie,
                                    onTap: () => showMovie(movie, trailers: destination == 9),
                                    onTrailer: destination == 9 ? null : () => showMovie(movie, trailers: true),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        SliverToBoxAdapter(child: catalogStatus()),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),

    )));
  }
}

class HeroBanner extends StatelessWidget {
  const HeroBanner({
    super.key,
    required this.movies,
    required this.narrow,
    required this.onBrowse,
    required this.onMovie,
  });

  final List<Movie> movies;
  final bool narrow;
  final VoidCallback onBrowse;
  final ValueChanged<Movie> onMovie;

  @override
  Widget build(BuildContext context) {
    final featured = movies
        .where((movie) => movie.backdrop != null)
        .firstOrNull;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: narrow ? 12 : 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          height: narrow ? 360 : 440,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Poster(
                path:
                    featured?.backdrop ??
                    '/static/images/cinematic-background.jpg',
                decorative: true,
                imageWidth: narrow ? 780 : 1280,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomLeft,
                    end: Alignment.topRight,
                    colors: [
                      Color(0xff0b0b12),
                      Color(0xdc21153a),
                      Color(0x33272856),
                    ],
                    stops: [0, .45, 1],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: EdgeInsets.all(narrow ? 24 : 44),
                  child: FractionallySizedBox(
                    widthFactor: narrow ? 1 : .62,
                    alignment: Alignment.bottomLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (featured == null)
                          Text(
                            'Void Cinema',
                            style: cinemaText(
                              FontWeight.w900,
                              TextStyle(color: lavender),
                            ),
                          ),
                        Text(
                          featured?.title ?? tr('Дараагийн киногоо олоорой'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: cinemaText(
                            FontWeight.w900,
                            TextStyle(
                              color: Colors.white,
                              fontSize: narrow ? 34 : 56,
                              height: 1.05,
                            ),
                          ),
                        ),
                        if (featured != null) ...[
                          SizedBox(height: 10),
                          Text(
                            [
                              featured.year,
                              ...featured.genres.map(genreLabel),
                            ].where((item) => item.isNotEmpty).join('  •  '),
                            style: TextStyle(color: Color(0xffe9ddff)),
                          ),
                        ],
                        SizedBox(height: 20),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: violet,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: featured == null
                              ? onBrowse
                              : () => onMovie(featured),
                          icon: Icon(
                            featured == null
                                ? LucideIcons.arrowDown
                                : LucideIcons.arrowRight,
                          ),
                          label: Text(
                            featured == null
                                ? tr('Каталог үзэх')
                                : tr('Дэлгэрэнгүй'),
                          ),
                        ),
                      ],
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

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    this.path,
    this.decorative = false,
    this.imageWidth = 342,
  });

  final String? path;
  final bool decorative;
  final int imageWidth;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: Color(0xff232737),
      child: decorative ? null : Center(child: Icon(LucideIcons.film)),
    );
    final file = path;
    if (file == null) return fallback;
    var url = origin.resolve(file);
    if (url.host == 'image.tmdb.org' && url.path.startsWith('/t/p/')) {
      url = url.replace(
        path: url.path.replaceFirst(
          RegExp(r'^/t/p/w\d+/'),
          '/t/p/w$imageWidth/',
        ),
      );
    }
    return Image.network(
      url.toString(),
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      frameBuilder: (_, child, frame, synchronous) =>
          synchronous || frame != null ? child : fallback,
      webHtmlElementStrategy: url.origin == origin.origin
          ? WebHtmlElementStrategy.never
          : WebHtmlElementStrategy.fallback,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class MovieTile extends StatelessWidget {
  const MovieTile({super.key, required this.movie, required this.onTap, this.onTrailer});

  final Movie movie;
  final VoidCallback onTap;
  final VoidCallback? onTrailer;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return CinemaHoverCard(
        onTap: onTap,
        quickAction: onTrailer == null ? null : IconButton.filledTonal(
          tooltip: cinemaLanguage == 'en' ? 'Trailers' : 'Трейлерүүд',
          onPressed: onTrailer, icon: const Icon(LucideIcons.play, size: 18),
          style: IconButton.styleFrom(backgroundColor: const Color(0xff211738),
            foregroundColor: Colors.white),
        ),
        builder: (context, active) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: CinemaLayout.posterAspectRatio,
              child: Stack(fit: StackFit.expand, children: [
                CinemaHoverImage(active: active, child: Poster(path: movie.image)),
                Positioned(right: 8, bottom: 8, child: AnimatedOpacity(
                  opacity: active ? 1 : 0, duration: cinemaMotion(context),
                  child: const DecoratedBox(
                    decoration: BoxDecoration(color: Color(0xff211738), shape: BoxShape.circle),
                    child: Padding(padding: EdgeInsets.all(8),
                      child: Icon(LucideIcons.arrowUpRight, color: Colors.white, size: 19)),
                  ),
                )),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      movie.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: cinemaText(FontWeight.w900, text.titleSmall),
                    ),
                    Text(
                      [
                        if (movie.year.isNotEmpty) movie.year,
                        if (movie.genres.isNotEmpty) genreLabel(movie.genres.first),
                        if (movie.rating != null) '${movie.rating!.round()}/100',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
    );
  }
}

class SavedMovies extends StatefulWidget {
  const SavedMovies({
    super.key,
    required this.account,
    required this.openMovie,
  });
  final Account account;
  final Future<void> Function(Movie) openMovie;

  @override
  State<SavedMovies> createState() => _SavedMoviesState();
}

class _SavedMoviesState extends State<SavedMovies> {
  late var results = widget.account.api.request('/api/collection');

  void reload() {
    final request = widget.account.api.request('/api/collection');
    setState(() {
      results = request;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Хадгалсан кино'))),
    body: FutureBuilder(
      future: results,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: reload,
              child: Text(errorMessage(snapshot.error!)),
            ),
          );
        }
        final data = snapshot.requireData;
        final movies = <int, Movie>{};
        for (final kind in ['WATCHLIST', 'LIKED']) {
          for (final row in (data[kind] as List).whereType<Map<String, dynamic>>()) {
            final movie = Movie(row);
            if (movie.id case final int id) {
              movies.putIfAbsent(id, () => movie);
            }
          }
        }
        return buildList(movies.values.toList());
      },
    ),
  );

  Widget buildList(List<Movie> items) => items.isEmpty
      ? Center(child: Text(tr('Энэ жагсаалт одоогоор хоосон байна.')))
      : LayoutBuilder(
          builder: (context, constraints) {
            final gutter = CinemaLayout.gutter(constraints.maxWidth);
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            return GridView.builder(
              padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 24),
              gridDelegate: CinemaLayout.grid(
                constraints.maxWidth - 2 * gutter,
                textScale: textScale,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final movie = items[index];
                return MovieTile(
                  movie: movie,
                  onTap: () async {
                    await widget.openMovie(movie);
                    if (mounted) reload();
                  },
                );
              },
            );
          },
        );
}
