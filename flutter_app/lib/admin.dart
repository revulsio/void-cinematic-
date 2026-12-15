import 'language.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'movie_api.dart';
import 'membership.dart';
import 'profile_controls.dart';

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key, required this.api});
  final MovieApi api;

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  late var stats = widget.api.request('/admin/dashboard');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Удирдлагын самбар'))),
    body: FutureBuilder(
      future: stats,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(
                () => stats = widget.api.request('/admin/dashboard'),
              ),
              child: Text(errorMessage(snapshot.error!)),
            ),
          );
        }
        final counts = snapshot.requireData['counts'] as Map;
        return ListView(
          padding: EdgeInsets.all(20),
          children: [
            ListTile(
              leading: const Icon(LucideIcons.crown),
              title: Text(memberText('Demo subscriptions', 'Демо гишүүнчлэл')),
              onTap: () => Navigator.push<void>(context, MaterialPageRoute(
                builder: (_) => MembershipAdminPage(api: widget.api))),
            ),
            ListTile(
              leading: const Icon(LucideIcons.flag),
              title: Text(pt('Profile reports', 'Профайлын гомдол')),
              onTap: () => Navigator.push<void>(context,
                MaterialPageRoute(builder: (_) => _ProfileReports(api: widget.api))),
            ),
            for (final label in {
              'movies': tr('Кино'),
              'people': tr('Уран бүтээлч'),
              'users': tr('Хэрэглэгч'),
              'reviews': tr('Сэтгэгдэл'),
            }.entries)
              if (counts.containsKey(label.key))
                Card(
                  child: ListTile(
                    title: Text(label.value),
                    trailing: Text('${counts[label.key]}'),
                    onTap: label.key == 'users'
                        ? () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => AdminUsers(api: widget.api),
                            ),
                          )
                        : null,
                  ),
                ),
          ],
        );
      },
    ),
  );
}

class _ProfileReports extends StatefulWidget {
  const _ProfileReports({required this.api});
  final MovieApi api;
  @override
  State<_ProfileReports> createState() => _ProfileReportsState();
}

class _ProfileReportsState extends State<_ProfileReports> {
  late Future<Data> reports = widget.api.request('/api/admin/profile-reports');
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(pt('Profile reports', 'Профайлын гомдол'))),
    body: FutureBuilder(future: reports, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) {
        return Center(child: TextButton(
          onPressed: () => setState(() { reports = widget.api.request('/api/admin/profile-reports'); }),
          child: Text(profileError(snapshot.error!))));
      }
      final items = rows(snapshot.data?['items']);
      if (items.isEmpty) return Center(child: Text(pt('No reports.', 'Гомдол алга.')));
      return ListView.builder(itemCount: items.length, itemBuilder: (_, index) {
        final report = items[index];
        return ListTile(title: Text(report['reason'].toString()),
          subtitle: Text("${pt('Reporter → profile', 'Мэдээлэгч → профайл')}: "
            "${report['reporter_id']} → ${report['target_id']}"));
      });
    }),
  );
}

class AdminUsers extends StatefulWidget {
  const AdminUsers({super.key, required this.api});
  final MovieApi api;

  @override
  State<AdminUsers> createState() => _AdminUsersState();
}

class _AdminUsersState extends State<AdminUsers> {
  int page = 1;
  late var users = fetch();

  Future<Map<String, dynamic>> fetch() =>
      widget.api.request('/api/admin/users', query: {'page': '$page'});

  void changePage(int selected) => setState(() {
    page = selected;
    users = fetch();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Бүртгэлтэй хэрэглэгчид'))),
    body: FutureBuilder(
      future: users,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => changePage(page),
              child: Text(errorMessage(snapshot.error!)),
            ),
          );
        }
        final data = snapshot.requireData;
        return ListView(
          padding: EdgeInsets.all(20),
          children: [
            for (final user in data['items'] as List)
              ListTile(
                leading: Icon(
                  user['role'] == 'admin'
                      ? LucideIcons.shieldCheck
                      : LucideIcons.circleUserRound,
                ),
                title: Text(user['username'] as String),
                subtitle: Text(
                  user['role'] == 'admin' ? tr('Админ') : tr('Хэрэглэгч'),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: tr('Өмнөх'),
                  onPressed: page > 1 ? () => changePage(page - 1) : null,
                  icon: Icon(LucideIcons.chevronLeft),
                ),
                Text('$page'),
                IconButton(
                  tooltip: tr('Дараах'),
                  onPressed: data['has_more'] == true
                      ? () => changePage(page + 1)
                      : null,
                  icon: Icon(LucideIcons.chevronRight),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}
