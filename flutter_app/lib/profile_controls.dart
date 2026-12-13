import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'account.dart';
import 'language.dart';
import 'movie_api.dart';
import 'movie_detail_widgets.dart';
import 'reset_otp.dart';

String pt(String en, String mn) => cinemaLanguage == 'en' ? en : mn;
typedef Data = Map<String, dynamic>;
Data obj(Object? value) => value is Data ? value : {};
List<Data> rows(Object? value) =>
    value is List ? value.whereType<Data>().toList() : [];
List<String> strings(Object? value) =>
    value is List ? value.whereType<String>().toList() : [];
String dateText(Object? value) {
  final text = value?.toString() ?? '';
  return text.length >= 10 ? text.substring(0, 10) : text;
}

String profileError(Object error) {
  final message = errorMessage(error);
  if (cinemaLanguage == 'en' || RegExp(r'[А-Яа-яӨҮөү]').hasMatch(message)) {
    return message;
  }
  if (message.contains('private or unavailable')) {
    return 'Энэ профайл хувийн эсвэл боломжгүй байна.';
  }
  if (message.contains('username')) {
    return 'Энэ хэрэглэгчийн нэрийг ашиглах боломжгүй.';
  }
  if (message.contains('image')) {
    return '5 МБ хүртэлх зөв JPEG, PNG эсвэл WebP зураг сонгоно уу.';
  }
  return 'Үйлдэл амжилтгүй боллоо. Мэдээллээ шалгаад дахин оролдоно уу.';
}

class ProfileForm extends StatefulWidget {
  const ProfileForm({
    super.key,
    required this.title,
    required this.fields,
    required this.save,
    this.fullscreen = false,
  });
  final String title;
  final Widget Function(VoidCallback changed) fields;
  final Future<void> Function() save;
  final bool fullscreen;
  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm> {
  final form = GlobalKey<FormState>();
  bool dirty = false, busy = false, confirming = false;
  String? error;
  void markDirty() {
    if (!dirty) setState(() => dirty = true);
  }

  Future<void> close() async {
    if (busy || confirming) return;
    confirming = true;
    final discard =
        !dirty ||
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(
                  pt(
                    'Discard unsaved changes?',
                    'Хадгалаагүй өөрчлөлтийг орхих уу?',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(pt('Keep editing', 'Үргэлжлүүлэн засах')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(pt('Discard', 'Орхих')),
                  ),
                ],
              ),
            ) ==
            true;
    confirming = false;
    if (mounted && discard) Navigator.pop(context);
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save();
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) setState(() => error = profileError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = Form(
      key: form,
      onChanged: markDirty,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IgnorePointer(
            ignoring: busy,
            child: widget.fields(markDirty),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
    final actions = [
      TextButton(
        onPressed: busy ? null : close,
        child: Text(pt('Cancel', 'Цуцлах')),
      ),
      FilledButton(
        onPressed: busy ? null : save,
        child: Text(
          busy ? pt('Saving…', 'Хадгалж байна…') : pt('Save', 'Хадгалах'),
        ),
      ),
    ];
    return PopScope(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) close();
      },
      child: widget.fullscreen
          ? Scaffold(
              appBar: AppBar(title: Text(widget.title)),
              body: ListView(
                padding: const EdgeInsets.all(20),
                children: [fields],
              ),
              bottomNavigationBar: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: actions,
                  ),
                ),
              ),
            )
          : AlertDialog(
              title: Text(widget.title),
              scrollable: true,
              content: SizedBox(width: 560, child: fields),
              actions: actions,
            ),
    );
  }
}

Widget pf(
  TextEditingController controller,
  String label, {
  bool needed = false,
  bool secret = false,
  int? limit,
  int lines = 1,
  String? Function(String?)? validator,
  TextInputType? keyboard,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextFormField(
    controller: controller,
    obscureText: secret,
    maxLength: limit,
    maxLines: lines,
    keyboardType: keyboard,
    enableSuggestions: !secret,
    autocorrect: !secret,
    decoration: InputDecoration(labelText: label),
    validator:
        validator ??
        (value) => needed && (value?.trim().isEmpty ?? true)
            ? pt('Required', 'Заавал бөглөнө')
            : null,
  ),
);

Future<bool> profileForm(
  BuildContext context,
  String title,
  Widget Function(VoidCallback) builder,
  Future<void> Function() save,
) async {
  final route = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ProfileForm(title: title, fields: builder, save: save),
  );
  final saved = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  return saved == true;
}

Future<Data?> pickProfileMovie(BuildContext context, Account account) =>
    showDialog<Data>(
      context: context,
      builder: (_) => _MoviePicker(account: account),
    );

class _MoviePicker extends StatefulWidget {
  const _MoviePicker({required this.account});
  final Account account;
  @override
  State<_MoviePicker> createState() => _MoviePickerState();
}

class _MoviePickerState extends State<_MoviePicker> {
  final controller = TextEditingController();
  Future<Data>? results;
  void search() {
    final term = controller.text.trim();
    if (term.isNotEmpty) {
      setState(
        () => results = widget.account.api.request(
          '/api/search',
          query: {'q': term},
        ),
      );
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(pt('Find a movie', 'Кино хайх')),
    content: SizedBox(
      width: 480,
      height: 350,
      child: Column(
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            maxLength: 100,
            onSubmitted: (_) => search(),
            decoration: InputDecoration(
              hintText: pt('Movie title', 'Киноны нэр'),
              counterText: '',
              suffixIcon: IconButton(
                onPressed: search,
                icon: const Icon(LucideIcons.search),
                tooltip: pt('Search', 'Хайх'),
              ),
            ),
          ),
          if (results != null)
            Expanded(
              child: FutureBuilder(
                future: results,
                builder: (_, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: search,
                        child: Text(profileError(snapshot.error!)),
                      ),
                    );
                  }
                  final films = rows(
                    snapshot.data?['movies'] ?? snapshot.data?['items'],
                  );
                  if (films.isEmpty) {
                    return Center(
                      child: Text(pt('No movies found.', 'Кино олдсонгүй.')),
                    );
                  }
                  return ListView.builder(
                    itemCount: films.length,
                    itemBuilder: (context, index) {
                      final film = films[index];
                      return ListTile(
                        leading: SizedBox(
                          width: 30,
                          height: 42,
                          child: DetailImage(film['image'] as String?),
                        ),
                        title: Text(film['title'].toString()),
                        subtitle: Text(film['year']?.toString() ?? ''),
                        onTap: () => Navigator.pop(context, film),
                      );
                    },
                  );
                },
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(pt('Cancel', 'Цуцлах')),
      ),
    ],
  );
}

Future<bool> editProfileImage(
  BuildContext context,
  Account account,
  String kind,
  bool present,
) async {
  final label = kind == 'cover'
      ? pt('Cover photo', 'Нүүр зураг')
      : pt('Profile photo', 'Профайл зураг');
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(label),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'pick'),
          child: Text(pt('Choose an image…', 'Зураг сонгох…')),
        ),
        if (present)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'remove'),
            child: Text(
              pt(
                'Remove and restore default',
                'Устгаад үндсэн зургийг сэргээх',
              ),
            ),
          ),
      ],
    ),
  );
  if (!context.mounted || choice == null) return false;
  Future<void> upload(Map<String, Object?> data) async {
    await account.api.request(
      '/api/profile/image',
      method: 'POST',
      query: {'kind': kind},
      data: data,
    );
  }

  if (choice == 'remove') {
    await upload({'remove': true});
    return true;
  }
  final file = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (!context.mounted || file == null) return false;
  if (await file.length() > 5 * 1024 * 1024) {
    throw MovieApiError(
      pt('Choose an image under 5 MB.', '5 МБ-аас бага зураг сонгоно уу.'),
    );
  }
  final bytes = await file.readAsBytes();
  final type = imageType(bytes);
  if (type == null) {
    throw MovieApiError(
      pt('Use JPEG, PNG or WebP.', 'JPEG, PNG эсвэл WebP ашиглана уу.'),
    );
  }
  if (!context.mounted) return false;
  var x = .5, y = .5;
  return profileForm(
    context,
    label,
    (changed) => StatefulBuilder(
      builder: (context, update) => Column(
        children: [
          AspectRatio(
            aspectRatio: kind == 'cover' ? 3 : 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                bytes,
                fit: BoxFit.cover,
                alignment: Alignment(x * 2 - 1, y * 2 - 1),
                errorBuilder: (_, _, _) =>
                    const Center(child: Icon(LucideIcons.imageOff)),
              ),
            ),
          ),
          Text(pt('Horizontal crop', 'Хэвтээ байрлал')),
          Slider(
            value: x,
            onChanged: (value) {
              changed();
              update(() => x = value);
            },
          ),
          Text(pt('Vertical crop', 'Босоо байрлал')),
          Slider(
            value: y,
            onChanged: (value) {
              changed();
              update(() => y = value);
            },
          ),
        ],
      ),
    ),
    () =>
        upload({'type': type, 'content': base64Encode(bytes), 'x': x, 'y': y}),
  );
}

String? imageType(Uint8List bytes) {
  if (bytes.length < 12) return null;
  if (bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255) {
    return 'image/jpeg';
  }
  if (bytes[0] == 137 &&
      ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG') {
    return 'image/png';
  }
  if (ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

Future<bool> changeProfilePassword(
  BuildContext context,
  Account account,
) async {
  final current = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController();
  try {
    return await profileForm(
      context,
      pt('Change password', 'Нууц үг солих'),
      (_) => Column(
        children: [
          pf(
            current,
            pt('Current password', 'Одоогийн нууц үг'),
            secret: true,
            needed: true,
          ),
          pf(
            password,
            pt('New password', 'Шинэ нууц үг'),
            secret: true,
            limit: 128,
            validator: (value) =>
                (value?.trim().length ?? 0) < 12 ||
                    value == current.text ||
                    RegExp(r'^(.)\1+$', unicode: true, dotAll: true).hasMatch(value?.trim() ?? '')
                ? pt(
                    'Choose a different passphrase of at least 12 characters, not a repeated character.',
                    'Өмнөхөөс өөр, 12-оос доошгүй тэмдэгттэй нууц үг сонгоно уу.',
                  )
                : null,
          ),
          pf(
            confirm,
            pt('Confirm password', 'Нууц үг давтах'),
            secret: true,
            validator: (value) => value != password.text
                ? pt('Passwords do not match.', 'Нууц үг таарахгүй байна.')
                : null,
          ),
        ],
      ),
      () async {
        account.update(
          await account.api.request(
            '/api/account/password',
            method: 'POST',
            data: {
              'current_password': current.text,
              'password': password.text,
              'confirm_password': confirm.text,
            },
          ),
        );
      },
    );
  } finally {
    for (final controller in [current, password, confirm]) {
      controller.dispose();
    }
  }
}

Future<bool> changeProfileEmail(BuildContext context, Account account) async {
  final current = TextEditingController(),
      email = TextEditingController(),
      code = TextEditingController();
  try {
    final sent = await profileForm(
      context,
      pt('Change email address', 'Имэйл хаяг солих'),
      (_) => Column(
        children: [
          pf(
            current,
            pt('Current password', 'Одоогийн нууц үг'),
            secret: true,
            needed: true,
          ),
          pf(
            email,
            pt('New email address', 'Шинэ имэйл хаяг'),
            keyboard: TextInputType.emailAddress,
            validator: (value) =>
                !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                    .hasMatch(value?.trim() ?? '')
                ? pt(
                    'Enter a valid email address.',
                    'Зөв имэйл хаяг оруулна уу.',
                  )
                : null,
          ),
        ],
      ),
      () async {
        await account.api.request(
          '/api/account/email/request',
          method: 'POST',
          data: {'current_password': current.text, 'email': email.text.trim()},
        );
      },
    );
    if (!context.mounted || !sent) return false;
    return await profileForm(
      context,
      pt('Verify new email', 'Шинэ имэйл баталгаажуулах'),
      (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(email.text.trim()),
          const SizedBox(height: 12),
          ResetOtp(
            controller: code,
            label: pt('Verification code', 'Баталгаажуулах код'),
            invalid: pt('Enter six digits.', 'Зургаан оронтой код оруулна уу.'),
            enabled: true,
          ),
          const SizedBox(height: 8),
          Text(
            pt(
              'The code expires in 10 minutes. To resend, start again after 60 seconds.',
              'Код 10 минут хүчинтэй. 60 секундын дараа дахин код хүсэж болно.',
            ),
          ),
        ],
      ),
      () async {
        account.update(
          await account.api.request(
            '/api/account/email/verify',
            method: 'POST',
            data: {'code': code.text},
          ),
        );
      },
    );
  } finally {
    for (final controller in [current, email, code]) {
      controller.dispose();
    }
  }
}
