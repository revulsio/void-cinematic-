import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account.dart';
import 'cinema_router.dart';
import 'language.dart';
import 'movie_api.dart';

String memberText(String en, String mn) => cinemaLanguage == 'en' ? en : mn;
String planName(Object? plan) => switch (plan) {
  'plus' => 'VOID PLUS',
  'infinity' => 'VOID INFINITY',
  _ => 'FREE',
};

const membershipAccents = {
  'violet': Color(0xff8b5cf6),
  'gold': Color(0xffb98532),
  'rose': Color(0xffd44883),
  'teal': Color(0xff198d85),
};

class MembershipBadge extends StatelessWidget {
  const MembershipBadge(this.plan, {super.key});
  final Object? plan;

  @override
  Widget build(BuildContext context) {
    if (plan != 'plus' && plan != 'infinity') return const SizedBox.shrink();
    return Tooltip(
      message: planName(plan),
      child: Icon(
        plan == 'infinity' ? LucideIcons.crown : LucideIcons.sparkles,
        size: 17,
        color: plan == 'infinity'
            ? membershipAccents['gold']
            : Theme.of(context).colorScheme.primary,
        semanticLabel: planName(plan),
      ),
    );
  }
}

String _date(Object? value) {
  if (value is! num) return '—';
  return DateTime.fromMillisecondsSinceEpoch(value.toInt())
      .toLocal()
      .toString()
      .substring(0, 16);
}

typedef _Data = Map<String, dynamic>;

Uint8List? _decodePaymentQr(Object? value) {
  const prefix = 'data:image/png;base64,';
  if (value is! String || value.length > 400000 || !value.startsWith(prefix)) {
    return null;
  }
  try {
    final encoded = value.substring(prefix.length);
    final bytes = base64Decode(encoded);
    if (bytes.length < 45 ||
        !encoded.startsWith('iVBORw0KGgo') ||
        base64Encode(bytes) != encoded) {
      return null;
    }
    final header = ByteData.sublistView(bytes);
    final width = header.getUint32(16);
    final height = header.getUint32(20);
    return width > 0 && width <= 2048 && height > 0 && height <= 2048
        ? bytes
        : null;
  } on FormatException {
    return null;
  }
}

class MembershipPage extends StatefulWidget {
  const MembershipPage({
    super.key,
    required this.account,
    this.reference,
    this.initialInvoice,
  });
  final Account account;
  final String? reference;
  final Map<String, dynamic>? initialInvoice;

  @override
  State<MembershipPage> createState() => _MembershipPageState();
}

class _MembershipPageState extends State<MembershipPage> {
  MovieApi get api => widget.account.api;
  _Data? data, invoice;
  String? error;
  bool busy = false;
  Timer? timer;
  int ticks = 0;
  Object? qrSource;
  Uint8List? qrBytes;
  String? notice;
  bool get demoEnabled => data?['demo_checkout_enabled'] == true;

  @override
  void initState() {
    super.initState();
    invoice = widget.initialInvoice;
    if (widget.reference == null) widget.account.addListener(refreshOverview);
    unawaited(run(initialize));
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (invoice?['status'] != 'PENDING') return;
      setState(() {});
      if (++ticks % 5 == 0 &&
          (invoice?['provider'] == 'qpay' || remaining > 0)) {
        unawaited(check(automatic: true));
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    if (widget.reference == null) {
      widget.account.removeListener(refreshOverview);
    }
    super.dispose();
  }

  void refreshOverview() => unawaited(run(load, quiet: true));

  int get remaining {
    final expires = invoice?['expires_at'] as num? ?? 0;
    return ((expires - DateTime.now().millisecondsSinceEpoch) / 1000)
        .ceil()
        .clamp(0, 864000);
  }

  Future<void> run(Future<void> Function() action, {bool quiet = false}) async {
    if (busy || !mounted) return;
    setState(() {
      busy = true;
      if (!quiet) error = null;
    });
    try {
      await action();
    } catch (failure) {
      if (mounted && !quiet) setState(() => error = errorMessage(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final result = await api.request('/api/membership');
    if (mounted) setState(() => data = result);
  }

  Future<void> initialize() async {
    final reference = widget.reference;
    if (reference == null) return load();
    if (invoice == null) await readInvoice(reference);
  }

  Future<void> readInvoice(String reference) async {
    final result = await api.request(
      '/api/membership/invoice',
      query: {'reference': reference},
    );
    if (mounted) {
      setState(() {
        invoice = result['invoice'] as _Data;
        ticks = 0;
      });
    }
  }

  Future<void> openInvoice(String reference, {_Data? known}) async {
    await openCinemaRoute<void>(
      context,
      Uri(
        path: '/membership/checkout',
        queryParameters: {'reference': reference},
      ),
      (_) => MembershipPage(
        account: widget.account,
        reference: reference,
        initialInvoice: known,
      ),
    );
    if (mounted) await run(load);
  }

  Future<void> checkout(String plan) async {
    _Data? created;
    await run(() async {
      try {
        final result = await api.request(
          '/api/membership/checkout',
          method: 'POST',
          data: {'plan': plan, 'provider': 'mdpay'},
        );
        created = result['invoice'] as _Data;
      } catch (_) {
        try {
          await load();
        } catch (_) {
          /* Keep the checkout error. */
        }
        rethrow;
      }
    });
    if (!mounted || created == null) return;
    final current = created!;
    if (current['plan'] != plan) {
      setState(
        () => notice = memberText(
          'Your existing pending invoice was resumed for ${planName(current['plan'])}.',
          '${planName(current['plan'])} багцын төлөгдөөгүй нэхэмжлэлийг дахин нээлээ.',
        ),
      );
    }
    await openInvoice(current['reference'] as String, known: current);
  }

  Future<void> check({bool automatic = false}) => run(() async {
    final current = invoice;
    if (current == null) return;
    final result = await api.request(
      '/api/membership/invoice',
      method: 'POST',
      data: {'reference': current['reference']},
    );
    if (!mounted) return;
    setState(() {
      invoice = result['invoice'] as _Data;
      error = null;
    });
    if (invoice?['status'] == 'PAID') {
      widget.account.invalidateSidebarProfile();
      if (widget.reference == null) await load();
    }
  }, quiet: automatic);

  Widget pricing(_Data item, String active) {
    final id = item['id'] as String;
    final isFree = id == 'free';
    final color = membershipAccents[id == 'infinity' ? 'gold' : 'violet']!;
    return SizedBox(
      width: 300,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: isFree || busy || !demoEnabled ? null : () => checkout(id),
          hoverColor: color.withValues(alpha: .10),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isFree) MembershipBadge(id),
                Text(
                  planName(id),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  '${item['amount']} MNT${isFree ? '' : memberText(' / 30 days', ' / 30 хоног')}',
                ),
                const SizedBox(height: 12),
                Text(
                  isFree
                      ? memberText(
                          'All existing cinema features',
                          'Одоо байгаа бүх киноны боломж',
                        )
                      : memberText(
                          'Membership badge and profile accent',
                          'Гишүүнчлэлийн тэмдэг, профайлын өнгө',
                        ),
                ),
                if (!isFree) ...[
                  Text(
                    memberText(
                      'Cinema DNA, Cinema Wrapped, private collections and diary-based picks',
                      'Cinema DNA, Cinema Wrapped, хувийн цуглуулга, тэмдэглэлд суурилсан санал',
                    ),
                  ),
                  if (id == 'infinity')
                    Text(
                      memberText(
                        'All Plus features, animated covers and cinematic profile layouts',
                        'Plus-ийн бүх боломж, хөдөлгөөнт нүүр зураг, киноны хэв маягтай профайл',
                      ),
                    ),
                  if (demoEnabled) ...[
                    const SizedBox(height: 12),
                    Text(
                      id == active
                          ? memberText('Renew manually', 'Гараар сунгах')
                          : memberText(
                              'Start demo checkout',
                              'Демо төлбөр эхлүүлэх',
                            ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget checkoutPanel(_Data current) {
    final paid = current['status'] == 'PAID';
    final review = current['status'] == 'PAID_REVIEW';
    final qpay = current['provider'] == 'qpay';
    final pending = current['status'] == 'PENDING' && (qpay || remaining > 0);
    final expired =
        current['status'] == 'EXPIRED' ||
        (current['status'] == 'PENDING' && !pending);
    final qr = current['qr_code'];
    if (qrSource != qr) {
      qrSource = qr;
      qrBytes = _decodePaymentQr(qr);
    }
    final url = Uri.tryParse(current['payment_url']?.toString() ?? '');
    final invoiceUrl =
        !qpay &&
            url != null &&
            url.scheme == 'https' &&
            url.host == 'mdpay-web.vercel.app' &&
            url.port == 443 &&
            url.userInfo.isEmpty
        ? url
        : null;
    final colors = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.primary.withValues(alpha: .13),
              colors.surfaceContainerLow,
            ],
          ),
        ),
        child: Column(
          children: [
            if (paid)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 480),
                curve: Curves.easeOutBack,
                builder: (_, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: Icon(
                  LucideIcons.circleCheck,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
              )
            else
              const Icon(LucideIcons.qrCode),
            if (!qpay)
              Text(
                memberText(
                  'MDPay demo · No real money',
                  'MDPay демо · Бодит мөнгө ашиглахгүй',
                ),
              ),
            Text(
              paid
                  ? qpay
                        ? memberText(
                            'QPay payment verified',
                            'QPay төлбөр баталгаажлаа',
                          )
                        : memberText(
                            'Demo payment verified',
                            'Демо төлбөр баталгаажлаа',
                          )
                  : '${planName(current['plan'])} · ${current['amount']} MNT · ${memberText('30 days', '30 хоног')}',
            ),
            SelectableText(
              '${memberText('Reference', 'Нэхэмжлэлийн дугаар')}: ${current['reference']}',
            ),
            if (paid)
              Text(
                memberText(
                  'Your membership is ready.',
                  'Гишүүнчлэл идэвхжлээ.',
                ),
              ),
            if (!paid)
              Text(paymentStatus(expired ? 'EXPIRED' : current['status'])),
            if (review)
              Text(
                memberText(
                  'MDPay reports this demo invoice as paid. Membership has not been activated; payment requires review.',
                  'MDPay демо нэхэмжлэлийг төлсөн гэж мэдээллээ. Хяналт шаардлагатай тул гишүүнчлэл идэвхжээгүй.',
                ),
              ),
            if (pending && invoiceUrl != null) ...[
              Text(
                memberText(
                  'Scan with your phone camera to open the demo invoice.',
                  'Демо нэхэмжлэлийг нээхийн тулд утасныхаа камераар уншуулна уу.',
                ),
              ),
              const SizedBox(height: 12),
              if (qrBytes case final bytes?)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(16),
                  child: Image.memory(
                    bytes,
                    width: 196,
                    height: 196,
                    filterQuality: FilterQuality.none,
                    semanticLabel: memberText(
                      'MDPay invoice QR',
                      'MDPay нэхэмжлэлийн QR',
                    ),
                    errorBuilder: (_, _, _) => _invoiceLinkQr(invoiceUrl),
                  ),
                )
              else
                _invoiceLinkQr(invoiceUrl),
            ],
            if (pending && qpay && qrBytes != null)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: Image.memory(
                  qrBytes!,
                  width: 190,
                  semanticLabel: 'QPay QR',
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            if (pending && !qpay)
              Text(
                '${memberText('Time remaining', 'Үлдсэн хугацаа')}: ${remaining ~/ 60}:${(remaining % 60).toString().padLeft(2, '0')}',
              ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                if (pending && invoiceUrl != null)
                  FilledButton.icon(
                    onPressed: () => run(() async {
                      if (!await launchUrl(
                        invoiceUrl,
                        webOnlyWindowName: '_blank',
                      )) {
                        throw MovieApiError(
                          memberText(
                            'Could not open checkout.',
                            'Төлбөрийн хуудас нээгдсэнгүй.',
                          ),
                        );
                      }
                    }),
                    icon: const Icon(LucideIcons.externalLink),
                    label: Text(
                      memberText('Open MDPay demo', 'MDPay демо нээх'),
                    ),
                  ),
                if (pending || expired || review)
                  OutlinedButton(
                    onPressed: busy ? null : check,
                    child: Text(memberText('Check payment', 'Төлбөр шалгах')),
                  ),
                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: Text(
                    pending
                        ? memberText('Cancel checkout', 'Төлбөрийн цонх хаах')
                        : memberText('Close', 'Хаах'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _invoiceLinkQr(Uri url) => QrImageView(
    data: url.toString(),
    size: 228,
    padding: const EdgeInsets.all(20),
    backgroundColor: Colors.white,
    semanticsLabel: memberText(
      'MDPay invoice link QR',
      'MDPay нэхэмжлэлийн холбоосын QR',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final membership = data?['membership'] as _Data?;
    final active = membership?['plan'] as String? ?? 'free';
    final current = invoice;
    if (widget.reference != null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            current?['provider'] == 'qpay' ? 'QPay' : 'MDPay · DEMO PAYMENT',
          ),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  if (busy) const LinearProgressIndicator(),
                  if (error case final message?)
                    Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (current != null) checkoutPanel(current),
                  if (current == null && !busy)
                    TextButton(
                      onPressed: () => run(initialize),
                      child: Text(memberText('Retry', 'Дахин оролдох')),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(memberText('Membership', 'Гишүүнчлэл'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                memberText(
                  'MDPay demo · No real money',
                  'MDPay демо · Бодит мөнгө ашиглахгүй',
                ),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                memberText('No automatic charges', 'Автомат төлбөр байхгүй'),
              ),
              if (busy) const LinearProgressIndicator(),
              if (notice case final message?) Text(message),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (data == null && !busy)
                TextButton(
                  onPressed: () => run(load),
                  child: Text(memberText('Retry', 'Дахин оролдох')),
                ),
              if (data != null) ...[
                ListTile(
                  leading: MembershipBadge(active),
                  title: Text(planName(active)),
                  subtitle: membership?['expires_at'] == null
                      ? null
                      : Text(_date(membership?['expires_at'])),
                ),
                if (!demoEnabled)
                  Text(
                    memberText(
                      'MDPay demo checkout is unavailable',
                      'MDPay демо төлбөр одоогоор боломжгүй',
                    ),
                  ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final item in data!['plans'] as List)
                      pricing(item as _Data, active),
                  ],
                ),
                if (active != 'free') ...[
                  ListTile(
                    leading: const Icon(LucideIcons.sparkles),
                    title: Text(
                      memberText(
                        'Cinema DNA, Wrapped & collections',
                        'Cinema DNA, Wrapped ба цуглуулга',
                      ),
                    ),
                    onTap: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _PremiumCinema(api: api),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(memberText('Profile accent', 'Профайлын өнгө')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in membershipAccents.entries)
                        ChoiceChip(
                          avatar: CircleAvatar(backgroundColor: entry.value),
                          label: Text(switch (entry.key) {
                            'gold' => memberText('Gold', 'Алтан'),
                            'rose' => memberText('Rose', 'Ягаан'),
                            'teal' => memberText('Teal', 'Ногоон'),
                            _ => memberText('Violet', 'Нил ягаан'),
                          }),
                          selected: membership?['accent'] == entry.key,
                          onSelected: busy
                              ? null
                              : (_) => run(() async {
                                  await api.request(
                                    '/api/membership/accent',
                                    method: 'POST',
                                    data: {'accent': entry.key},
                                  );
                                  widget.account.invalidateSidebarProfile();
                                  await load();
                                }),
                        ),
                    ],
                  ),
                ],
                if (active == 'infinity')
                  ListTile(
                    leading: const Icon(LucideIcons.crown),
                    title: Text(
                      memberText(
                        'Profile design & animated cover',
                        'Профайлын загвар ба хөдөлгөөнт нүүр зураг',
                      ),
                    ),
                    trailing: DropdownButton<String>(
                      value: membership?['design'] as String? ?? 'classic',
                      items: [
                        DropdownMenuItem(
                          value: 'classic',
                          child: Text(memberText('Classic', 'Сонгодог')),
                        ),
                        DropdownMenuItem(
                          value: 'marquee',
                          child: Text(memberText('Marquee', 'Тайз')),
                        ),
                        DropdownMenuItem(
                          value: 'panorama',
                          child: Text(memberText('Panorama', 'Панорама')),
                        ),
                      ],
                      onChanged: busy
                          ? null
                          : (value) => run(() async {
                              await api.request(
                                '/api/membership/design',
                                method: 'POST',
                                data: {'design': value},
                              );
                              widget.account.invalidateSidebarProfile();
                              await load();
                            }),
                    ),
                  ),
                const SizedBox(height: 18),
                Text(
                  memberText('Payment history', 'Төлбөрийн түүх'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final row in data!['history'] as List)
                  ListTile(
                    title: Text(
                      '${planName(row['plan'])} · ${row['amount']} MNT',
                    ),
                    subtitle: Text(_date(row['created_at'])),
                    trailing: Text(paymentStatus(row['status'])),
                    onTap:
                        busy ||
                            ![
                              'PENDING',
                              'EXPIRED',
                              'PAID',
                              'PAID_REVIEW',
                            ].contains(row['status'])
                        ? null
                        : () => openInvoice(row['reference'] as String),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String paymentStatus(Object? status) => switch (status) {
  'PAID_REVIEW' => memberText(
    'Paid · Review required',
    'Төлсөн · Хяналт шаардлагатай',
  ),
  'FAILED' => memberText('Failed', 'Амжилтгүй'),
  'PAID' => memberText('Paid', 'Төлсөн'),
  'EXPIRED' => memberText('Expired', 'Хугацаа дууссан'),
  'UNCONFIRMED' => memberText('Unconfirmed', 'Баталгаажаагүй'),
  _ => memberText('Pending', 'Хүлээгдэж буй'),
};

class _PremiumCinema extends StatefulWidget {
  const _PremiumCinema({required this.api});
  final MovieApi api;

  @override
  State<_PremiumCinema> createState() => _PremiumCinemaState();
}

class _PremiumCinemaState extends State<_PremiumCinema> {
  MovieApi get api => widget.api;
  late Future<_Data> insights = api.request('/api/membership/insights');
  late Future<_Data> collections = api.request('/api/membership/collections');
  Future<_Data>? picks;

  Future<void> update(Map<String, Object?> action) async {
    try {
      final result = await api.request(
        '/api/membership/collections',
        method: 'POST',
        data: action,
      );
      if (mounted) setState(() => collections = Future.value(result));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    }
  }

  Future<void> create() async {
    var title = '', term = '';
    final selected = <int, String>{};
    Future<_Data>? results;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(memberText('New collection', 'Шинэ цуглуулга')),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    maxLength: 80,
                    onChanged: (value) => title = value,
                    decoration: InputDecoration(
                      labelText: memberText(
                        'Collection name',
                        'Цуглуулгын нэр',
                      ),
                    ),
                  ),
                  TextField(
                    onChanged: (value) => term = value,
                    onSubmitted: (_) => refresh(
                      () => results = api.request(
                        '/api/search',
                        query: {'q': term},
                      ),
                    ),
                    decoration: InputDecoration(
                      labelText: memberText('Find a movie', 'Кино хайх'),
                      suffixIcon: IconButton(
                        icon: const Icon(LucideIcons.search),
                        onPressed: () => refresh(
                          () => results = api.request(
                            '/api/search',
                            query: {'q': term},
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (results != null)
                    FutureBuilder(
                      future: results,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        if (snapshot.hasError) {
                          return Text(errorMessage(snapshot.error!));
                        }
                        return Column(
                          children: [
                            for (final movie
                                in (snapshot.data?['movies'] as List? ?? [])
                                    .take(8))
                              if (movie['id'] case final int id)
                                CheckboxListTile(
                                  value: selected.containsKey(id),
                                  title: Text('${movie['title']}'),
                                  onChanged: (value) => refresh(() {
                                    if (value == true && selected.length < 30) {
                                      selected[id] = '${movie['title']}';
                                    } else {
                                      selected.remove(id);
                                    }
                                  }),
                                ),
                          ],
                        );
                      },
                    ),
                  if (selected.isNotEmpty) Text(selected.values.join(' · ')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(memberText('Cancel', 'Болих')),
            ),
            FilledButton(
              onPressed: () {
                if (title.trim().isNotEmpty) Navigator.pop(context, true);
              },
              child: Text(memberText('Save', 'Хадгалах')),
            ),
          ],
        ),
      ),
    );
    if (accepted == true) {
      await update({
        'action': 'create',
        'title': title,
        'movie_ids': selected.keys.toList(),
      });
    }
  }

  Widget section(Future<_Data> future, Widget Function(_Data) content) =>
      FutureBuilder(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          if (snapshot.hasError) return Text(errorMessage(snapshot.error!));
          return content(snapshot.requireData);
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cinema DNA & Wrapped')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        section(insights, (data) {
          final dna = data['dna'] as _Data;
          final months = data['months'] as List;
          final activity = data['experimental_activity'] as List?;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cinema DNA', style: Theme.of(context).textTheme.titleLarge),
              Text(
                '${memberText('Diary entries', 'Тэмдэглэл')}: ${dna['views']} · ${memberText('Unique films', 'Давхардаагүй кино')}: ${dna['unique_films']}',
              ),
              Text(
                '${memberText('Rewatches', 'Давтан үзсэн')}: ${dna['rewatches'] ?? 0} · ${memberText('Average rating', 'Дундаж үнэлгээ')}: ${(dna['rating'] as num?)?.toStringAsFixed(1) ?? '—'}',
              ),
              const SizedBox(height: 14),
              Text(
                'Cinema Wrapped · ${data['year']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final month in months)
                ListTile(
                  dense: true,
                  title: Text(
                    '${data['year']}-${month['month'].toString().padLeft(2, '0')}',
                  ),
                  trailing: Text(
                    '${month['views']} ${memberText('views', 'үзэлт')}',
                  ),
                ),
              if (activity != null) ...[
                const SizedBox(height: 14),
                Text(
                  memberText(
                    '30-day viewing rhythm · experimental',
                    '30 хоногийн үзэлтийн хэмнэл · туршилтын',
                  ),
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final day in activity)
                      Tooltip(
                        message:
                            '${day['date']} · ${day['watched'] == true ? memberText('Watched', 'Үзсэн') : memberText('No entry', 'Тэмдэглэлгүй')}',
                        child: Icon(
                          day['watched'] == true
                              ? LucideIcons.circleCheck
                              : LucideIcons.circle,
                          size: 16,
                        ),
                      ),
                  ],
                ),
              ],
              if (months.isEmpty)
                Text(
                  memberText(
                    'No diary entries this year.',
                    'Энэ жил тэмдэглэл байхгүй.',
                  ),
                ),
            ],
          );
        }),
        const Divider(),
        ListTile(
          title: Text(memberText('Custom collections', 'Өөрийн цуглуулгууд')),
          trailing: IconButton(
            onPressed: create,
            tooltip: memberText('New collection', 'Шинэ цуглуулга'),
            icon: const Icon(LucideIcons.plus),
          ),
        ),
        section(
          collections,
          (data) => Column(
            children: [
              for (final list in data['collections'] as List)
                ExpansionTile(
                  title: Text('${list['title']}'),
                  subtitle: Text(
                    '${(list['movie_ids'] as List).length} ${memberText('films', 'кино')}',
                  ),
                  children: [
                    for (final id in list['movie_ids'] as List)
                      ListTile(
                        title: Text('TMDB #$id'),
                        onTap: () => openCinemaRoute<void>(
                          context,
                          Uri(path: '/movie/$id'),
                          (_) => const SizedBox.shrink(),
                        ),
                      ),
                    TextButton(
                      onPressed: () =>
                          update({'action': 'delete', 'id': list['id']}),
                      child: Text(
                        memberText('Remove collection', 'Цуглуулга устгах'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const Divider(),
        OutlinedButton(
          onPressed: () =>
              setState(() => picks = api.request('/api/membership/picks')),
          child: Text(
            memberText(
              'Find films I haven’t logged',
              'Тэмдэглээгүй кино санал болгох',
            ),
          ),
        ),
        if (picks case final result?)
          section(
            result,
            (data) => Column(
              children: [
                for (final movie in data['items'] as List)
                  ListTile(
                    title: Text('${movie['title']}'),
                    onTap: () => openCinemaRoute<void>(
                      context,
                      Uri(path: "/movie/${movie['id']}"),
                      (_) => const SizedBox.shrink(),
                    ),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}

class MembershipAdminPage extends StatefulWidget {
  const MembershipAdminPage({super.key, required this.api});
  final MovieApi api;

  @override
  State<MembershipAdminPage> createState() => _MembershipAdminPageState();
}

class _MembershipAdminPageState extends State<MembershipAdminPage> {
  final search = TextEditingController();
  String status = '', plan = '';
  late Future<_Data> results = fetch();
  bool updating = false;

  Future<_Data> fetch() => widget.api.request(
    '/api/admin/membership',
    query: {'q': search.text.trim(), 'status': status, 'plan': plan},
  );

  void reload() => setState(() => results = fetch());

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> change(_Data user, String action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          action == 'revoke'
              ? memberText(
                  'Revoke demo membership?',
                  'Демо гишүүнчлэл цуцлах уу?',
                )
              : memberText(
                  'Grant 30 demo days?',
                  'Демо гишүүнчлэл 30 хоногоор олгох уу?',
                ),
        ),
        content: Text('${user['username']} · ${planName(action)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(memberText('Cancel', 'Болих')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(memberText('Confirm', 'Батлах')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || updating) return;
    setState(() => updating = true);
    try {
      await widget.api.request(
        '/api/admin/membership',
        method: 'POST',
        data: {'user_id': user['id'], 'action': action},
      );
      if (mounted) reload();
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(failure))));
      }
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(memberText('Memberships', 'Гишүүнчлэл'))),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        TextField(
          controller: search,
          onSubmitted: (_) => reload(),
          decoration: InputDecoration(
            labelText: memberText('Search username', 'Хэрэглэгчийн нэр хайх'),
            suffixIcon: IconButton(
              onPressed: reload,
              icon: const Icon(LucideIcons.search),
            ),
          ),
        ),
        Wrap(
          spacing: 18,
          children: [
            DropdownButton<String>(
              value: status,
              onChanged: (value) {
                status = value ?? '';
                reload();
              },
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text(memberText('All invoices', 'Бүх нэхэмжлэл')),
                ),
                for (final value in [
                  'PENDING',
                  'PAID',
                  'PAID_REVIEW',
                  'EXPIRED',
                  'UNCONFIRMED',
                ])
                  DropdownMenuItem(
                    value: value,
                    child: Text(paymentStatus(value)),
                  ),
              ],
            ),
            DropdownButton<String>(
              value: plan,
              onChanged: (value) {
                plan = value ?? '';
                reload();
              },
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text(memberText('All plans', 'Бүх багц')),
                ),
                for (final value in ['plus', 'infinity', 'free'])
                  DropdownMenuItem(value: value, child: Text(planName(value))),
                DropdownMenuItem(
                  value: 'expired',
                  child: Text(
                    memberText('Expired memberships', 'Дууссан гишүүнчлэл'),
                  ),
                ),
              ],
            ),
          ],
        ),
        if (updating) const LinearProgressIndicator(),
        FutureBuilder(
          future: results,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return TextButton(
                onPressed: reload,
                child: Text(errorMessage(snapshot.error!)),
              );
            }
            final data = snapshot.requireData;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${memberText('Active', 'Идэвхтэй')}: ${data['active']} · ${memberText('Expired', 'Дууссан')}: ${data['expired']}',
                ),
                Text(
                  '${memberText('Simulated payment volume', 'Демо төлбөрийн дүн')}: ${data['volume']} MNT',
                ),
                Text(
                  'VOID PLUS: ${data['plus']} · VOID INFINITY: ${data['infinity']}',
                ),
                for (final user in (data['users'] as List).cast<_Data>())
                  ListTile(
                    title: Text(user['username'] as String),
                    subtitle: Text(planName(user['plan'])),
                    trailing: PopupMenuButton<String>(
                      enabled: !updating,
                      onSelected: (action) => change(user, action),
                      itemBuilder: (_) => [
                        for (final value in ['plus', 'infinity'])
                          PopupMenuItem(
                            value: value,
                            child: Text(planName(value)),
                          ),
                        PopupMenuItem(
                          value: 'revoke',
                          child: Text(memberText('Revoke', 'Цуцлах')),
                        ),
                      ],
                    ),
                  ),
                Text(
                  memberText('Payment history', 'Төлбөрийн түүх'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final invoice in data['invoices'] as List)
                  ListTile(
                    title: Text(
                      '${invoice['username']} · ${planName(invoice['plan'])}',
                    ),
                    subtitle: Text(
                      '${invoice['amount']} MNT · ${_date(invoice['created_at'])}',
                    ),
                    trailing: Text(paymentStatus(invoice['status'])),
                  ),
                Text(
                  memberText(
                    'Manual membership audit',
                    'Гараар өөрчилсөн гишүүнчлэлийн бүртгэл',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final entry in data['audit'] as List)
                  ListTile(
                    title: Text(
                      '${entry['username'] ?? entry['user_id']} · ${entry['action'] == 'revoke' ? memberText('Revoked', 'Цуцалсан') : planName(entry['action'])}',
                    ),
                    subtitle: Text(
                      '#${entry['actor_id']} · ${_date(entry['created_at'])}',
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
