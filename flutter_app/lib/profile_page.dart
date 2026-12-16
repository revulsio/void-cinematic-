import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'account.dart';
import 'cinema_hover.dart';
import 'cinema_router.dart';
import 'language.dart';
import 'membership.dart';
import 'movie_api.dart';
import 'movie_details.dart';
import 'movie_detail_widgets.dart';
import 'profile_controls.dart';
import 'profile_header.dart';

final _tabs = <String, (IconData, String, String)>{
  'overview': (LucideIcons.layoutGrid, 'Overview', 'Ерөнхий'),
  'favorites': (LucideIcons.heart, 'Favorite Movies', 'Дуртай кино'),
  'watchlist': (LucideIcons.bookmark, 'Watchlist', 'Үзэх жагсаалт'),
  'watched': (LucideIcons.circleCheck, 'Watched', 'Үзсэн кино'),
  'reviews': (LucideIcons.messageSquare, 'Reviews', 'Сэтгэгдэл'),
  'diary': (LucideIcons.bookOpen, 'Film Diary', 'Кино тэмдэглэл'),
};
final _privacy = <String, (String, String)>{
  'profile': ('Entire profile', 'Профайл бүхэлдээ'), 'photo': ('Profile photo', 'Профайл зураг'),
  'cover': ('Cover photo', 'Нүүр зураг'), 'biography': ('Biography and tastes', 'Танилцуулга ба сонирхол'),
  'genres': ('Favorite genres', 'Дуртай төрөл'), 'top': ('Top 3 movies', 'Шилдэг 3 кино'),
  'explanations': ('Movie explanations', 'Киноны тайлбар'), 'watchlist': ('Watchlist', 'Үзэх жагсаалт'),
  'favorites': ('Favorites', 'Дуртай кино'), 'watched': ('Watched movies', 'Үзсэн кино'),
  'reviews': ('Reviews', 'Сэтгэгдэл'), 'diary': ('Film diary', 'Кино тэмдэглэл'),
  'stats': ('Movie statistics', 'Киноны үзүүлэлт'), 'activity': ('Recent activity', 'Сүүлийн үйлдэл'),
};
const _genres = ['Action', 'Adventure', 'Animation', 'Comedy', 'Crime', 'Documentary',
  'Drama', 'Family', 'Fantasy', 'History', 'Horror', 'Music', 'Mystery', 'Romance',
  'Sci-Fi', 'Thriller', 'TV Movie', 'War', 'Western'];

Future<void> openProfile(BuildContext context, Account account, {int? id,
    VoidCallback? onTheme, ValueChanged<String>? onLanguage, AccountMenuAction? initialAction}) =>
  openCinemaRoute<void>(context, Uri(path: id == null ? '/profile' : '/profile/$id',
    queryParameters: switch (initialAction) {
      AccountMenuAction.edit || AccountMenuAction.settings || AccountMenuAction.privacy =>
        {'action': initialAction!.name},
      _ => null,
    }), (_) =>
    ProfilePage(account: account, id: id, onTheme: onTheme, onLanguage: onLanguage,
      initialAction: initialAction));

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.account, this.id, this.onTheme, this.onLanguage,
    this.initialAction});
  final Account account;
  final int? id;
  final VoidCallback? onTheme;
  final ValueChanged<String>? onLanguage;
  final AccountMenuAction? initialAction;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late Future<Data> profile = fetch();
  late Future<Data> panel = profile;
  bool preview = false;
  bool initialActionHandled = false;
  String tab = 'overview', sort = 'recent';
  Account get account => widget.account;

  @override
  void initState() {
    super.initState();
    final saved = PageStorage.maybeOf(context)?.readState(context);
    if (saved is String && _tabs.containsKey(saved) && saved != 'overview') {
      tab = saved;
      panel = fetch(tab);
    }
  }

  Future<Data> fetch([String section = 'overview']) => account.api.request('/api/profile', query: {
    if (widget.id != null) 'id': widget.id.toString(),
    if (preview) 'preview': '1', 'tab': section,
  });

  void reload() => setState(() {
    profile = fetch();
    panel = tab == 'overview' ? profile : fetch(tab);
  });

  Future<void> mutate(Future<bool> Function() action, {bool refreshSidebar = false}) async {
    try {
      if (await action() && mounted) {
        if (refreshSidebar) account.invalidateSidebarProfile();
        reload();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pt('Saved', 'Хадгаллаа'))));
      }
    } catch (failure) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(profileError(failure))));
    }
  }

  Future<void> post(String path, Data data, {Map<String, String>? query, String method = 'POST'}) async {
    await account.api.request(path, method: method, data: data, query: query);
  }

  void openMovie(Data film, {int tab = 0}) {
    final id = film['id'];
    if (id is! int || film['unavailable'] == true || film['title'] is! String) return;
    openCinemaRoute<bool>(context, cinemaDetailUri('movie', id, tab: tab), (_) => MovieDetails(
      title: film['title'] as String, movieId: id, initialTab: tab, account: account,
      poster: (url) => DetailImage(url),
    )).then((changed) { if (changed == true && mounted) reload(); });
  }

  Future<bool> editAbout(Data data) async {
    final name = TextEditingController(text: data['display_name'] as String?);
    final username = TextEditingController(text: visibleProfileHandle(data['username'] as String?));
    final bio = TextEditingController(text: data['biography'] as String?);
    final actors = TextEditingController(text: strings(data['actors']).join(', '));
    final directors = TextEditingController(text: strings(data['directors']).join(', '));
    final tags = strings(data['genres']).toSet();
    List<String> parse(TextEditingController field) => field.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    try {
      return await profileForm(context, pt('Edit profile', 'Профайл засах'), (changed) => Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          pf(name, pt('Display name', 'Харагдах нэр'), limit: 80, needed: true),
          pf(username, pt('Username', 'Хэрэглэгчийн нэр'), limit: 24,
            validator: (value) => (value == '' && visibleProfileHandle(data['username'] as String?) == null) || value == data['username'] || RegExp(r'^(?!member-)[a-zA-Z0-9][a-zA-Z0-9_-]{2,23}$').hasMatch(value ?? '')
              ? null : pt('Use 3–24 letters, digits, underscores or hyphens.', '3–24 латин үсэг, тоо, доогуур зураас эсвэл зураас ашиглана уу.')),
          pf(bio, pt('Biography', 'Миний тухай'), lines: 4, limit: 1000),
          pf(actors, pt('Favorite actors (comma-separated)', 'Дуртай жүжигчид (таслалаар)'), limit: 1000),
          pf(directors, pt('Favorite directors (comma-separated)', 'Дуртай найруулагчид (таслалаар)'), limit: 1000),
          Text(pt('Favorite genres', 'Дуртай төрлүүд')),
          StatefulBuilder(builder: (context, update) => Wrap(spacing: 6, children: [
            for (final genre in _genres) FilterChip(label: Text(genreLabel(genre)), selected: tags.contains(genre),
              onSelected: (add) {
                if (add && tags.length >= 10) return;
                changed();
                update(() { if (add) { tags.add(genre); } else { tags.remove(genre); } });
              }),
          ])),
        ],
      ), () async {
        final check = username.text.isEmpty ? null : await account.api.request('/api/profile/username', query: {'username': username.text});
        if (check != null && check['available'] != true && username.text != data['username']) {
          throw MovieApiError(pt('That profile username is unavailable.', 'Энэ хэрэглэгчийн нэрийг ашиглах боломжгүй.'));
        }
        await post('/api/profile', {'display_name': name.text, 'username': username.text.isEmpty ? data['username'] : username.text, 'biography': bio.text,
          'actors': parse(actors), 'directors': parse(directors), 'genres': tags.toList()}, query: {'section': 'about'});
        await account.refresh().catchError((Object _) {});
      });
    } finally {
      for (final controller in [name, username, bio, actors, directors]) { controller.dispose(); }
    }
  }

  Future<bool> editTop(Data data) async {
    final entries = [
      for (final item in rows(data['top']))
        (film: obj(item['movie']), reason: TextEditingController(text: item['explanation'] as String?)),
    ];
    final controllers = {for (final entry in entries) entry.reason};
    try {
      return await profileForm(context, pt('Edit Top 3 movies', 'Шилдэг 3 киногоо засах'), (changed) =>
        StatefulBuilder(builder: (context, update) {
          Future<void> choose(int? index) async {
            final film = await pickProfileMovie(context, account);
            if (!context.mounted || film == null) return;
            if (entries.indexWhere((entry) => entry.film['id'] == film['id']) >= 0) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pt('This movie is already selected.', 'Энэ кино сонгогдсон байна.'))));
              return;
            }
            changed();
            update(() {
              final reason = TextEditingController();
              controllers.add(reason);
              final entry = (film: film, reason: reason);
              if (index == null) { entries.add(entry); } else { entries[index] = entry; }
            });
          }
          return Column(children: [
            for (var index = 0; index < entries.length; index++)
              KeyedSubtree(key: ObjectKey(entries[index].reason), child: Column(children: [
                ListTile(title: Text(entries[index].film['title']?.toString() ?? pt('Unavailable movie', 'Кино боломжгүй')),
                  leading: Text('0${index + 1}'),
                  trailing: PopupMenuButton<String>(onSelected: (action) {
                    if (action == 'change') { choose(index); return; }
                    changed();
                    update(() {
                      final entry = entries.removeAt(index);
                      if (action != 'remove') entries.insert(action == 'up' ? index - 1 : index + 1, entry);
                    });
                  }, itemBuilder: (_) => [
                    PopupMenuItem(value: 'change', child: Text(pt('Change movie', 'Кино солих'))),
                    if (index > 0) PopupMenuItem(value: 'up', child: Text(pt('Move up', 'Дээш зөөх'))),
                    if (index < entries.length - 1) PopupMenuItem(value: 'down', child: Text(pt('Move down', 'Доош зөөх'))),
                    PopupMenuItem(value: 'remove', child: Text(pt('Remove', 'Хасах'))),
                  ])),
                pf(entries[index].reason, pt('Why I love this movie', 'Би яагаад энэ кинонд дуртай вэ?'), lines: 2, limit: 1000),
              ])),
            if (entries.length < 3) OutlinedButton.icon(onPressed: () => choose(null),
              icon: const Icon(LucideIcons.plus), label: Text(pt('Add a movie', 'Кино нэмэх'))),
          ]);
        }), () => post('/api/profile', {'movies': [
          for (final entry in entries) {'movie_id': entry.film['id'], 'explanation': entry.reason.text},
        ]}, query: {'section': 'top'}));
    } finally {
      for (final controller in controllers) { controller.dispose(); }
    }
  }

  Widget header(Data data, bool owner) => ProfileHeader(
    cover: data['cover'] as String?,
    photo: data['photo'] as String?,
    name: data['display_name']?.toString() ?? '',
    handle: visibleProfileHandle(data['username'] as String?),
    membershipPlan: obj(data['membership'])['plan'],
    membershipAccent: membershipAccents[obj(data['membership'])['accent']],
    membershipDesign: obj(data['membership'])['design'] as String?,
    memberSince: data['member_since'] == null ? null
      : pt('Member since ', 'Элссэн огноо: ') + dateText(data['member_since']),
    biography: data['biography'] as String?,
    changePhotoLabel: pt('Change profile photo', 'Профайл зураг солих'),
    onChangePhoto: owner ? () => options('photo', data, true) : null,
    actions: Wrap(spacing: 8, runSpacing: 8,
      alignment: MediaQuery.sizeOf(context).width >= 998 ? WrapAlignment.end : WrapAlignment.start,
      children: [
        if (owner) ...[
          FilledButton.icon(onPressed: () => mutate(() => editAbout(data), refreshSidebar: true),
            icon: const Icon(LucideIcons.pencil), label: Text(pt('Edit profile', 'Профайл засах'))),
          OutlinedButton.icon(onPressed: () => settings(data), icon: const Icon(LucideIcons.settings),
            label: Text(pt('Profile settings', 'Профайл тохиргоо'))),
          TextButton.icon(onPressed: () { preview = true; tab = 'overview'; reload(); },
            icon: const Icon(LucideIcons.eye), label: Text(pt('View as visitor', 'Зочны горимоор харах'))),
        ],
        if (!preview) PopupMenuButton<String>(
          tooltip: pt('More options', 'Бусад үйлдэл'), icon: const Icon(LucideIcons.ellipsis),
          onSelected: (action) => options(action, data, owner), itemBuilder: (_) => [
            PopupMenuItem(value: 'share', child: Text(pt('Copy profile link', 'Профайлын холбоос хуулах'))),
            if (owner) ...[
              PopupMenuItem(value: 'photo', child: Text(pt('Profile photo', 'Профайл зураг'))),
              PopupMenuItem(value: 'cover', child: Text(pt('Cover photo', 'Нүүр зураг'))),
              PopupMenuItem(value: 'access', child: Text(pt('Manage allowed viewers', 'Зөвшөөрсөн үзэгчид'))),
            ] else ...[
              PopupMenuItem(value: 'report', child: Text(pt('Report profile', 'Профайл мэдээлэх'))),
              PopupMenuItem(value: 'block', child: Text(pt('Block user', 'Хэрэглэгч хаах'))),
            ],
          ],
        ),
      ]),
  );

  Future<void> options(String action, Data data, bool owner) async {
    if (action == 'photo' || action == 'cover') {
      await mutate(() => editProfileImage(context, account, action, data[action] != null),
        refreshSidebar: action == 'photo');
    } else if (action == 'share') {
      await Clipboard.setData(ClipboardData(text: origin.resolve('/profile/${data['id']}').toString()));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pt('Profile link copied.', 'Профайлын холбоос хуулагдлаа.'))));
    } else if (owner && action == 'access') {
      await mutate(() => editAccess(data));
    } else if (action == 'report') {
      final reason = TextEditingController();
      try {
        await mutate(() => profileForm(context, pt('Report profile', 'Профайл мэдээлэх'),
          (_) => pf(reason, pt('Reason', 'Шалтгаан'), needed: true, lines: 3, limit: 500),
          () => post('/api/profile/access', {'id': data['id'], 'action': 'report', 'reason': reason.text})));
      } finally { reason.dispose(); }
    } else if (action == 'block' && await confirm(pt('Block this user?', 'Энэ хэрэглэгчийг хаах уу?'))) {
      if (!mounted) return;
      await mutate(() async {
        await post('/api/profile/access', {'id': data['id'], 'action': 'block'});
        return true;
      });
    }
  }

  Future<bool> confirm(String title) async => await showDialog<bool>(context: context,
    builder: (context) => AlertDialog(title: Text(title), actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(pt('Cancel', 'Цуцлах'))),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(pt('Confirm', 'Батлах'))),
    ])) == true;

  Future<bool> editAccess(Data data) async {
    final viewer = TextEditingController();
    var action = 'allow';
    int? selected;
    try {
      return await profileForm(context, pt('Allowed viewers and blocked users', 'Зөвшөөрсөн болон хаасан хэрэглэгчид'),
        (changed) => StatefulBuilder(builder: (context, update) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(pt('Only people you explicitly allow can see what you share. Ask the viewer for the numeric ID in their profile link.',
            'Зөвхөн таны зөвшөөрсөн хүмүүс хуваалцсан мэдээллийг харна. Үзэгчийн профайлын холбоос дахь тоон ID-г оруулна уу.')),
          const SizedBox(height: 8),
          pf(viewer, pt('Profile ID', 'Профайл ID'), limit: 16, keyboard: TextInputType.number,
            validator: (value) => (int.tryParse(value ?? '') ?? 0) > 0 ? null : pt('Enter a numeric profile ID.', 'Тоон профайл ID оруулна уу.')),
          SegmentedButton<String>(segments: [
            ButtonSegment(value: 'allow', label: Text(pt('Allow', 'Зөвшөөрөх'))),
            ButtonSegment(value: 'block', label: Text(pt('Block', 'Хаах'))),
            if (selected != null) ButtonSegment(value: 'remove', label: Text(pt('Remove', 'Хасах'))),
          ], selected: {action}, onSelectionChanged: (value) { changed(); update(() => action = value.first); }),
          for (final row in rows(data['access']))
            ListTile(title: Text(row['username']?.toString() ?? row['id'].toString()),
              subtitle: Text(row['blocked'] == true || row['blocked'] == 1 ? pt('Blocked', 'Хаасан') : pt('Allowed', 'Зөвшөөрсөн')),
              onTap: () {
                changed();
                update(() { selected = int.tryParse(row['id'].toString()); viewer.text = row['id'].toString(); action = 'remove'; });
              }),
        ])), () {
          final id = int.tryParse(viewer.text.trim());
          return post('/api/profile/access', {'action': action, 'id': id});
        });
    } finally { viewer.dispose(); }
  }

  Future<bool> editPrivacy(Data data) {
    final visibility = {...obj(data['visibility'])};
    return Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => ProfileForm(
      title: pt('Privacy settings', 'Нууцлалын тохиргоо'), fullscreen: true,
      fields: (changed) => StatefulBuilder(builder: (_, update) => Column(children: [
        Text(pt('Off: only me. On: people I explicitly allow. The profile switch overrides all sections.',
          'Унтраалттай: зөвхөн би. Асаалттай: миний зөвшөөрсөн хүмүүс. Профайлын үндсэн тохиргоо бүх хэсэгт үйлчилнэ.')),
        for (final entry in _privacy.entries) SwitchListTile(
          value: visibility[entry.key] == true, title: Text(pt(entry.value.$1, entry.value.$2)),
          onChanged: (value) { changed(); update(() => visibility[entry.key] = value); },
        ),
      ])), save: () => post('/api/profile', visibility, query: {'section': 'visibility'}),
    ))).then((saved) => saved == true);
  }

  Future<void> settings(Data data) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (context) => Scaffold(
      appBar: AppBar(title: Text(pt('Account settings', 'Бүртгэлийн тохиргоо'))),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        ListTile(leading: MembershipBadge((data['membership'] as Map?)?['plan']),
          title: Text(memberText('Manage membership', 'Гишүүнчлэл удирдах')),
          subtitle: Text(planName((data['membership'] as Map?)?['plan'])),
          onTap: () async {
            await Navigator.push<void>(context, MaterialPageRoute(
              builder: (_) => MembershipPage(account: account)));
            if (mounted) reload();
          }),
        ListTile(leading: const Icon(LucideIcons.user), title: Text(pt('Personal information', 'Хувийн мэдээлэл')),
          onTap: () => mutate(() async { final latest = await fetch(); return mounted && await editAbout(latest); },
            refreshSidebar: true)),
        ListTile(leading: const Icon(LucideIcons.listOrdered), title: Text(pt('Top 3 favorite movies', 'Хамгийн дуртай 3 кино')),
          onTap: () => mutate(() async { final latest = await fetch(); return mounted && await editTop(latest); })),
        ListTile(leading: const Icon(LucideIcons.image), title: Text(pt('Profile photo', 'Профайл зураг')),
          onTap: () => mutate(() async {
            final latest = await fetch();
            return mounted && await editProfileImage(this.context, account, 'photo', latest['photo'] != null);
          }, refreshSidebar: true)),
        ListTile(leading: const Icon(LucideIcons.image), title: Text(pt('Cover photo', 'Нүүр зураг')),
          onTap: () => mutate(() async {
            final latest = await fetch();
            return mounted && await editProfileImage(this.context, account, 'cover', latest['cover'] != null);
          })),
        ListTile(leading: const Icon(LucideIcons.shield), title: Text(pt('Privacy settings', 'Нууцлалын тохиргоо')),
          onTap: () => mutate(() async { final latest = await fetch(); return mounted && await editPrivacy(latest); })),
        ListTile(leading: const Icon(LucideIcons.users), title: Text(pt('Allowed viewers and blocked users', 'Зөвшөөрсөн болон хаасан хэрэглэгчид')),
          onTap: () => mutate(() async { final latest = await fetch(); return mounted && await editAccess(latest); })),
        ListTile(leading: const Icon(LucideIcons.mail), title: Text(pt('Email address', 'Имэйл хаяг')),
          subtitle: ListenableBuilder(listenable: account, builder: (_, _) => Text(account.user?['email']?.toString() ?? '')),
          onTap: () => mutate(() => changeProfileEmail(this.context, account))),
        ListTile(leading: const Icon(LucideIcons.lock), title: Text(pt('Password and security', 'Нууц үг, аюулгүй байдал')),
          onTap: () => mutate(() => changeProfilePassword(this.context, account))),
        if (widget.onTheme != null) ListTile(leading: const Icon(LucideIcons.sunMoon),
          title: Text(pt('Switch appearance', 'Харагдах горим солих')), onTap: widget.onTheme),
        if (widget.onLanguage != null) ListTile(leading: const Icon(LucideIcons.globe),
          title: Text(pt('Switch language', 'Хэл солих')), onTap: () {
            widget.onLanguage!(cinemaLanguage == 'en' ? 'mn' : 'en');
            Navigator.pop(context);
            reload();
          }),
        ListTile(leading: const Icon(LucideIcons.logOut), title: Text(pt('Sign out', 'Гарах')), onTap: () async {
          if (!await confirm(pt('Sign out?', 'Гарах уу?')) || !context.mounted) return;
          try {
            await account.signOut();
            if (context.mounted) Navigator.pop(context);
            if (mounted) Navigator.pop(this.context);
          } catch (failure) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(profileError(failure))));
          }
        }),
      ]),
    )));
  }

  Widget top(Data data, bool owner, double width) {
    final entries = rows(data['top']);
    final columns = width >= 1040 ? 3 : width >= 660 ? 2 : 1;
    final cardWidth = (width - 12 * (columns - 1)) / columns;
    if (data['top'] == null) return const SizedBox.shrink();
    return DetailSection(title: pt('Top 3 favorite movies', 'Хамгийн дуртай 3 кино'), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (entries.isEmpty) Text(pt('No favorite movies selected yet.', 'Дуртай кино хараахан сонгоогүй байна.')),
        if (entries.isNotEmpty) Wrap(spacing: 12, runSpacing: 12, children: [
          for (final entry in entries)
            SizedBox(width: cardWidth, child: topCard(entry, cardWidth >= 390)),
        ]),
        if (owner) Padding(padding: const EdgeInsets.only(top: 10), child: OutlinedButton.icon(
          onPressed: () => mutate(() => editTop(data)), icon: const Icon(LucideIcons.listOrdered),
          label: Text(pt('Edit Top 3', 'Шилдэг 3-ыг засах')))),
      ],
    ));
  }

  Widget topCard(Data entry, bool wide) {
    final film = obj(entry['movie']);
    final explanation = entry['explanation']?.toString() ?? '';
    Widget content(BuildContext context, bool active) {
      final theme = Theme.of(context);
      final poster = AspectRatio(aspectRatio: 2 / 3,
        child: CinemaHoverImage(active: active, child: DetailImage(film['image'] as String?)));
      final caption = Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('0${entry['rank']}', style: theme.textTheme.headlineSmall?.copyWith(color: theme.colorScheme.primary)),
          Text(film['title']?.toString() ?? pt('Unavailable movie', 'Кино боломжгүй'), style: theme.textTheme.titleMedium),
          Text([film['year'], if (film['rating'] != null) 'TMDB ${film['rating']}%']
            .where((value) => value != null && value.toString().isNotEmpty).join(' · ')),
          if (explanation.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(explanation)),
        ],
      ));
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: wide ? 120 : 90, child: poster), Expanded(child: caption),
      ]);
    }
    if (film['unavailable'] == true) {
      return Card(clipBehavior: Clip.antiAlias, margin: EdgeInsets.zero, child: content(context, false));
    }
    return CinemaHoverCard(onTap: () => openMovie(film), builder: content);
  }

  Widget headerStatistics(Data data, double width) {
    final stats = obj(data['stats']);
    final labels = <String, (String, String)>{
      'watched': ('Movies watched', 'Үзсэн кино'), 'watchlist': ('Movies saved', 'Хадгалсан кино'),
      'reviews': ('Reviews written', 'Бичсэн сэтгэгдэл'), 'rated': ('Movies rated', 'Үнэлсэн кино'),
      'favorites': ('Favorites', 'Дуртай кино'), 'average': ('Average rating', 'Дундаж үнэлгээ'),
      'genre': ('Most watched genre', 'Хамгийн их үзсэн төрөл'), 'duration': ('Viewing time', 'Үзсэн хугацаа'),
    };
    if (stats.isEmpty) return const SizedBox.shrink();
    return DetailSection(
        title: pt('Cinema statistics', 'Киноны үзүүлэлт'), child: Wrap(spacing: 10, runSpacing: 10, children: [
          for (final entry in labels.entries) if (stats[entry.key] != null) SizedBox(
            width: width < 390 ? (width - 10) / 2 : 160,
            child: Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entry.key == 'genre' ? genreLabel(stats['genre'].toString()) :
                  stats[entry.key].toString() + (entry.key == 'average' ? '%' : entry.key == 'duration' ? pt(' min', ' мин') : ''),
                  style: Theme.of(context).textTheme.titleLarge),
                Text(pt(entry.value.$1, entry.value.$2)),
              ],
            ))),
          ),
        ]),
      );
  }

  Widget overview(Data data, bool owner, double width) {
    final genres = strings(data['genres']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      top(data, owner, width),
      if (genres.isNotEmpty || strings(data['actors']).isNotEmpty || strings(data['directors']).isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 24), child: DetailSection(title: pt('About me', 'Миний тухай'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (genres.isNotEmpty) Wrap(spacing: 8, children: [
              for (final genre in genres) Chip(avatar: const Icon(LucideIcons.film, size: 15), label: Text(genreLabel(genre))),
            ]),
            if (strings(data['actors']).isNotEmpty) Text(pt('Favorite actors: ', 'Дуртай жүжигчид: ') + strings(data['actors']).join(', ')),
            if (strings(data['directors']).isNotEmpty) Text(pt('Favorite directors: ', 'Дуртай найруулагчид: ') + strings(data['directors']).join(', ')),
          ]))),
      if (data['activity'] != null) Padding(padding: const EdgeInsets.only(top: 20),
        child: Text(pt('Last watched: ', 'Сүүлд үзсэн: ') + dateText(data['activity']))),
    ]);
  }

  Future<bool> editDiary([Data? existing]) async {
    var movie = obj(existing?['movie']);
    if (existing == null) {
      movie = await pickProfileMovie(context, account) ?? {};
      if (movie.isEmpty || !mounted) return false;
    }
    final date = TextEditingController(text: dateText(existing?['watched_on'] ?? DateTime.now().toIso8601String()));
    final notes = TextEditingController(text: existing?['notes'] as String?);
    final rating = TextEditingController(text: existing?['rating']?.toString() ?? '');
    var rewatched = existing?['rewatched'] == true || existing?['rewatched'] == 1;
    try {
      return await profileForm(context, pt('Film diary entry', 'Кино тэмдэглэл'), (changed) => Column(children: [
        ListTile(contentPadding: EdgeInsets.zero, title: Text(movie['title']?.toString() ?? pt('Unavailable movie', 'Кино боломжгүй'))),
        pf(date, pt('Watched on (YYYY-MM-DD)', 'Үзсэн огноо (YYYY-MM-DD)'), needed: true,
          validator: (value) => !RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(value ?? '')
            ? pt('Enter a valid date.', 'Зөв огноо оруулна уу.') : null),
        pf(notes, pt('Personal notes', 'Хувийн тэмдэглэл'), limit: 1000, lines: 3),
        pf(rating, pt('Rating % (optional)', 'Үнэлгээ % (заавал биш)'), keyboard: TextInputType.number,
          validator: (value) {
            final score = int.tryParse(value ?? '');
            return (value?.isEmpty ?? true) || (score != null && score >= 0 && score <= 100)
              ? null : pt('Use 0 to 100.', '0–100 утга оруулна уу.');
          }),
        StatefulBuilder(builder: (_, update) => SwitchListTile(title: Text(pt('Rewatched', 'Дахин үзсэн')),
          value: rewatched, onChanged: (value) { changed(); update(() => rewatched = value); })),
      ]), () => post('/api/profile/diary', {
        if (existing != null) 'id': existing['id'], 'movie_id': movie['id'], 'watched_on': date.text,
        'notes': notes.text, 'rating': int.tryParse(rating.text), 'rewatched': rewatched,
      }));
    } finally { date.dispose(); notes.dispose(); rating.dispose(); }
  }

  Future<bool> editReview(Data item) async {
    final rating = TextEditingController(text: item['rating'].toString());
    final summary = TextEditingController(text: item['summary']?.toString());
    var spoiler = item['spoiler'] == true || item['spoiler'] == 1;
    try {
      return await profileForm(context, pt('Edit review', 'Сэтгэгдэл засах'), (changed) => Column(children: [
        pf(rating, pt('Rating %', 'Үнэлгээ %'), keyboard: TextInputType.number,
          validator: (value) {
            final score = int.tryParse(value ?? '');
            return score != null && score >= 0 && score <= 100 ? null : pt('Use 0 to 100.', '0–100 утга оруулна уу.');
          }),
        pf(summary, pt('Review', 'Сэтгэгдэл'), lines: 4, limit: 1000, needed: true),
        StatefulBuilder(builder: (_, update) => SwitchListTile(title: Text(pt('Contains spoilers', 'Үйл явдлыг задруулна')),
          value: spoiler, onChanged: (value) { changed(); update(() => spoiler = value); })),
      ]), () => post('/movies/review', {'movie_id': item['movie_id'],
        'rating': int.parse(rating.text), 'summary': summary.text, 'spoiler': spoiler}));
    } finally { rating.dispose(); summary.dispose(); }
  }

  Widget tabItems(Data data, bool owner) {
    final items = rows(data['items']);
    switch (sort) {
      case 'title':
        items.sort((a, b) => (obj(a['movie'])['title']?.toString() ?? '').compareTo(obj(b['movie'])['title']?.toString() ?? ''));
      case 'year':
        items.sort((a, b) => (obj(b['movie'])['year']?.toString() ?? '').compareTo(obj(a['movie'])['year']?.toString() ?? ''));
      case 'rating':
        items.sort((a, b) => ((obj(b['movie'])['rating'] as num?) ?? -1).compareTo((obj(a['movie'])['rating'] as num?) ?? -1));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (owner && tab == 'diary') Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: () => mutate(() => editDiary()), icon: const Icon(LucideIcons.plus),
        label: Text(pt('Log a movie', 'Кино тэмдэглэх')))),
      if (items.isNotEmpty && ['watchlist', 'favorites'].contains(tab))
        Align(alignment: Alignment.centerLeft, child: DropdownButton<String>(
          value: sort, onChanged: (value) => setState(() => sort = value ?? 'recent'), items: [
            DropdownMenuItem(value: 'recent', child: Text(pt('Recently added', 'Сүүлд нэмсэн'))),
            DropdownMenuItem(value: 'title', child: Text(pt('Movie title', 'Киноны нэр'))),
            DropdownMenuItem(value: 'year', child: Text(pt('Release year', 'Гарсан он'))),
            DropdownMenuItem(value: 'rating', child: Text(pt('Rating', 'Үнэлгээ'))),
          ],
        )),
      if (items.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(data.containsKey('items')
        ? pt('Nothing here yet.', 'Одоогоор мэдээлэл алга.') : pt('This section is private.', 'Энэ хэсэг хувийн.'))),
      for (final item in items) itemTile(item, owner),
    ]);
  }

  Widget itemTile(Data item, bool owner) {
    final film = obj(item['movie']);
    final spoiler = item['spoiler'] == true || item['spoiler'] == 1;
    final body = (item['summary'] ?? item['notes'])?.toString() ?? '';
    final canEdit = owner && ['diary', 'reviews', 'watchlist', 'favorites'].contains(tab);
    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        leading: SizedBox(width: 34, height: 48, child: DetailImage(film['image'] as String?)),
        title: Text(film['title']?.toString() ?? pt('Unavailable movie', 'Кино боломжгүй')),
        subtitle: Text([
          film['year'], if (item['rating'] != null || film['rating'] != null) '${item['rating'] ?? film['rating']}%',
          dateText(item['created_at'] ?? item['updated'] ?? item['watched_on']),
          if (item['edited'] == true || item['edited'] == 1) pt('Edited', 'Зассан'),
          if (item['rewatched'] == true || item['rewatched'] == 1) pt('Rewatched', 'Дахин үзсэн'),
        ].where((value) => value != null && value.toString().isNotEmpty).join(' · ')),
        onTap: film['unavailable'] == true ? null : () => openMovie(film, tab: tab == 'reviews' ? 3 : 0),
        trailing: canEdit ? PopupMenuButton<String>(onSelected: (action) => itemAction(item, action),
          itemBuilder: (_) => [
            if (tab == 'reviews' || tab == 'diary') PopupMenuItem(value: 'edit', child: Text(pt('Edit', 'Засах'))),
            PopupMenuItem(value: 'remove', child: Text(pt('Remove', 'Устгах'))),
          ]) : null,
      ),
      if (body.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: spoiler ? ExpansionTile(dense: true, title: Text(pt('Show spoiler review', 'Үйл явдал задруулсан сэтгэгдэл')),
          children: [SelectableText(body)]) : SelectableText(body)),
    ]));
  }

  Future<void> itemAction(Data item, String action) async {
    if (action == 'edit') {
      await mutate(() => tab == 'diary' ? editDiary(item) : editReview(item));
      return;
    }
    if (!await confirm(pt('Remove this entry?', 'Энэ бичлэгийг устгах уу?')) || !mounted) return;
    await mutate(() async {
      if (tab == 'diary') {
        await post('/api/profile/diary', {'id': item['id'], 'remove': true});
      } else if (tab == 'reviews') {
        await post('/movies/review', {'movie_id': item['movie_id']}, method: 'DELETE');
      } else {
        await post('/movies/collection', {'movie_id': item['movie_id'], 'active': false,
          'action': tab == 'watchlist' ? 'watchlist' : 'like'});
      }
      return true;
    });
  }

  Widget retry(Object error, VoidCallback action) => Center(child: Padding(padding: const EdgeInsets.all(24),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(profileError(error), textAlign: TextAlign.center),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: action, icon: const Icon(LucideIcons.refreshCw), label: Text(pt('Retry', 'Дахин оролдох'))),
    ]),
  ));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(preview ? pt('Visitor view', 'Зочны горим') : widget.id == null
      ? pt('My profile', 'Миний профайл') : pt('Film profile', 'Кино профайл')),
      actions: [
        if (preview) TextButton(onPressed: () { preview = false; tab = 'overview'; reload(); },
          child: Text(pt('Exit preview', 'Горимоос гарах'))),
      ]),
    body: FutureBuilder<Data>(future: profile, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return retry(snapshot.error!, reload);
      final data = snapshot.requireData;
      final owner = data['owner'] == true;
      if (owner && !initialActionHandled && widget.initialAction != null) {
        initialActionHandled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          switch (widget.initialAction) {
            case AccountMenuAction.edit:
              mutate(() => editAbout(data), refreshSidebar: true);
            case AccountMenuAction.settings:
              settings(data);
            case AccountMenuAction.privacy:
              mutate(() => editPrivacy(data));
            default:
              break;
          }
        });
      }
      return LayoutBuilder(builder: (context, constraints) {
        final inset = constraints.maxWidth < 640 ? 14.0 : 24.0;
        final colors = Theme.of(context).colorScheme;
        return ListView(key: const PageStorageKey('profile-scroll'),
          padding: EdgeInsets.fromLTRB(inset, 10, inset, 30), children: [
          header(data, owner),
          if (obj(data['stats']).isNotEmpty)
            Padding(padding: const EdgeInsets.only(bottom: 22),
              child: headerStatistics(data, constraints.maxWidth - inset * 2)),
          Container(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: DefaultTabController(
              length: _tabs.length, initialIndex: _tabs.keys.toList().indexOf(tab),
              key: ValueKey(preview),
              animationDuration: cinemaMotion(context),
              child: TabBar(
                isScrollable: true, tabAlignment: TabAlignment.start,
                labelPadding: const EdgeInsets.symmetric(horizontal: 19),
                mouseCursor: SystemMouseCursors.click,
                overlayColor: cinemaOverlay(colors.primary),
                labelColor: colors.primary, unselectedLabelColor: colors.onSurfaceVariant,
                indicatorColor: colors.primary, indicatorWeight: 3,
                dividerHeight: 0,
                onTap: (index) {
                  final next = _tabs.keys.elementAt(index);
                  if (next != tab) {
                    PageStorage.maybeOf(this.context)?.writeState(this.context, next);
                    setState(() { tab = next; sort = 'recent'; panel = fetch(tab); });
                  }
                },
                tabs: [for (final spec in _tabs.values)
                  Tab(height: 51, child: Row(children: [
                    Icon(spec.$1, size: 18), const SizedBox(width: 9), Text(pt(spec.$2, spec.$3)),
                  ]))],
              ),
            ),
          ),
          const SizedBox(height: 25),
          if (tab == 'overview') overview(data, owner, constraints.maxWidth - inset * 2)
          else FutureBuilder<Data>(future: panel, builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snapshot.hasError) return retry(snapshot.error!, () => setState(() { panel = fetch(tab); }));
            return tabItems(snapshot.requireData, owner);
          }),
        ]);
      });
    }),
  );
}
