import 'dart:async';

import 'language.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import 'auth_layout.dart';
import 'movie_api.dart';
import 'reset_otp.dart';

String? visibleProfileHandle(String? name) {
  if (name == null || name.isEmpty || RegExp(r'^member-[0-9]+ { signIn, profile, edit, settings, privacy, signOut }

class Account extends ChangeNotifier {
  Account(this.api);

  final MovieApi api;
  bool _disposed = false;
  Future<Map<String, dynamic>>? _sidebarProfile;
  Map<String, dynamic>? user;
  String? pendingEmail;
  DateTime? verificationResendAt;
  String? get username => user?['username'] as String?;
  bool get admin => user?['role'] == 'admin';

  Future<Map<String, dynamic>>? get sidebarProfile => username == null
      ? null
      : _sidebarProfile ??= api.request('/api/profile');

  void invalidateSidebarProfile() {
    if (_disposed) return;
    _sidebarProfile = null;
    notifyListeners();
  }

  void update(Map<String, dynamic> result) {
    if (_disposed) return;
    final previous = username;
    user = result['user'] as Map<String, dynamic>?;
    if (previous != username) _sidebarProfile = null;
    pendingEmail =
        (result['pending_email'] ??
                (result['verification_required'] == true
                    ? result['email']
                    : null))
            as String?;
    final seconds = result['resend_after'];
    verificationResendAt = pendingEmail != null && seconds is int && seconds > 0
        ? DateTime.now().add(Duration(seconds: seconds)) : null;
    notifyListeners();
  }

  Future<void> refresh() async => update(await api.request('/api/session'));

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> signIn(
    String username,
    String password, {
    bool register = false,
  }) async {
    update(
      await api.request(
        '/login',
        method: 'POST',
        data: {'username': username, 'password': password},
      ),
    );
  }

  Future<String?> registerAccount(Map<String, Object> fields) async {
    final result = await api.request('/register', method: 'POST', data: fields);
    update(result);
    return result['message'] as String?;
  }

  Future<void> verify(String code) async => update(
    await api.request('/api/auth/verify', method: 'POST', data: {'code': code}),
  );

  Future<String?> resend() async {
    final result = await api.request(
      '/api/auth/resend',
      method: 'POST',
      data: {},
    );
    update(result);
    return result['message'] as String?;
  }

  Future<void> signOut() async =>
      update(await api.request('/logout', method: 'POST', data: {}));
}

Future<void> openAccount(BuildContext context, Account account) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => AccountPage(account: account)),
  );
}

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.account, this.closeOnSuccess = true});
  final Account account;
  final bool closeOnSuccess;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), identity = TextEditingController();
  final password = TextEditingController(), confirm = TextEditingController();
  final code = TextEditingController();
  int resetStep = 0;
  Timer? resendTimer;
  DateTime? resendAt;
  int get resendSeconds {
    final deadline = account.pendingEmail == null ? resendAt : account.verificationResendAt;
    final remaining = deadline?.difference(DateTime.now()).inMilliseconds ?? 0;
    return remaining <= 0 ? 0 : (remaining + 999) ~/ 1000;
  }
  bool registration = false,
      busy = false,
      hide = true,
      hideConfirm = true,
      accepted = false;
  String? message, error;
  bool resending = false;
  Account get account => widget.account;
  String label(String mn, String en) => cinemaLanguage == 'en' ? en : mn;

  @override
  void initState() {
    super.initState();
    code.addListener(codeChanged);
    startCountdown();
  }

  void codeChanged() => setState(() {});

  void startCountdown() {
    resendTimer?.cancel();
    if (resendSeconds == 0) return;
    resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (resendSeconds == 0) timer.cancel();
      setState(() {});
    });
  }

  Future<void> resendVerification() async {
    if (busy || resendSeconds > 0) return;
    setState(() => resending = true);
    try {
      await perform(() async {
        try {
          final result = await account.resend();
          if (mounted) {
            code.clear();
            setState(() => message = result);
          }
        } catch (_) {
          // A concurrent send or a provider failure can still start a cooldown.
          try { await account.refresh(); } catch (_) {}
          rethrow;
        }
      });
    } finally {
      if (mounted) {
        startCountdown();
        setState(() => resending = false);
      }
    }
  }

  String maskEmail(String email) {
    final separator = email.lastIndexOf('@');
    return separator > 0 ? '${email.characters.first}•••${email.substring(separator)}' : '•••';
  }

  void changeResetStep(int step) {
    resendTimer?.cancel();
    resendAt = null;
    password.clear();
    confirm.clear();
    code.clear();
    setState(() {
      resetStep = step;
      hide = hideConfirm = true;
      error = message = null;
    });
  }

  @override
  void dispose() {
    resendTimer?.cancel();
    for (final controller in [name, identity, password, confirm, code]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await action();
    } catch (failure) {
      if (mounted) setState(() => error = errorMessage(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (account.pendingEmail != null && code.text.length != 6) return;
    if (busy || !form.currentState!.validate()) return;
    await perform(() async {
      if (resetStep == 1) {
        await sendResetCode();
      } else if (resetStep == 2) {
        final result = await account.api.request(
          '/api/auth/password-reset/confirm',
          method: 'POST',
          data: {
            'email': identity.text.trim(),
            'code': code.text.trim(),
            'password': password.text,
            'confirm_password': confirm.text,
          },
        );
        if (mounted) {
          changeResetStep(0);
          setState(() => message = result['message'] as String?);
        }
      } else if (account.pendingEmail != null) {
        await account.verify(code.text);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr('Имэйл баталгаажлаа.'))));
          if (widget.closeOnSuccess) Navigator.pop(context);
        }
      } else if (registration) {
        if (!accepted) {
          setState(() => error = tr('Үйлчилгээний нөхцөлийг зөвшөөрнө үү.'));
          return;
        }
        final result = await account.registerAccount({
          'full_name': name.text.trim(),
          'email': identity.text.trim(),
          'password': password.text,
          'confirm_password': confirm.text,
          'accept_terms': accepted,
        });
        if (mounted) {
          password.clear();
          confirm.clear();
          startCountdown();
          setState(() => message = result);
        }
      } else {
        await account.signIn(identity.text.trim(), password.text);
        if (mounted) {
          startCountdown();
          if (account.pendingEmail == null && widget.closeOnSuccess) Navigator.pop(context);
        }
      }
    });
  }

  Future<void> sendResetCode() async {
    final result = await account.api.request(
      '/api/auth/password-reset/request',
      method: 'POST',
      data: {'email': identity.text.trim()},
    );
    if (!mounted) return;
    if (resetStep != 2) changeResetStep(2);
    code.clear();
    final seconds = result['resend_after'] as int? ?? 60;
    resendTimer?.cancel();
    setState(() {
      resendAt = DateTime.now().add(Duration(seconds: seconds));
      message = result['message'] as String?;
    });
    startCountdown();
  }

  Widget passwordField({required bool repeat}) => TextFormField(
    controller: repeat ? confirm : password,
    obscureText: repeat ? hideConfirm : hide,
    autocorrect: false,
    enableSuggestions: false,
    inputFormatters: [LengthLimitingTextInputFormatter(128)],
    textInputAction: !repeat && (registration || resetStep == 2)
        ? TextInputAction.next
        : TextInputAction.done,
    autofillHints: [
      registration || resetStep == 2
          ? AutofillHints.newPassword
          : AutofillHints.password,
    ],
    onChanged: (_) => setState(() => error = null),
    // Submitting should not take focus away from a password that needs editing.
    onEditingComplete: repeat || (!registration && resetStep == 0)
        ? () {}
        : null,
    onFieldSubmitted: repeat || (!registration && resetStep == 0)
        ? (_) => submit()
        : null,
    validator: (value) {
      if (value == null || value.isEmpty) return tr('Нууц үгээ оруулна уу.');
      if (repeat && value != password.text) {
        return tr('Нууц үг таарахгүй байна.');
      }
      if ((registration || resetStep == 2) && value.length < 8) {
        return tr('Дор хаяж 8 тэмдэгт оруулна уу.');
      }
      return null;
    },
    decoration: InputDecoration(
      labelText: repeat ? tr('Нууц үг давтах') : tr('Нууц үг'),
      prefixIcon: Icon(LucideIcons.lockKeyhole),
      suffixIcon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if ((repeat ? confirm : password).text.isNotEmpty)
            IconButton(
              tooltip: label('Нууц үг арилгах', 'Clear password'),
              icon: const Icon(LucideIcons.x),
              onPressed: () {
                (repeat ? confirm : password).clear();
                setState(() => error = null);
              },
            ),
          IconButton(
            tooltip: (repeat ? hideConfirm : hide)
                ? tr('Нууц үг харуулах')
                : tr('Нууц үг нуух'),
            icon: Icon(
              (repeat ? hideConfirm : hide)
                  ? LucideIcons.eye
                  : LucideIcons.eyeOff,
            ),
            onPressed: () => setState(() {
              if (repeat) {
                hideConfirm = !hideConfirm;
              } else {
                hide = !hide;
              }
            }),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pending = account.pendingEmail;
    final user = account.user;
    final heading = user != null
        ? tr('Миний бүртгэл')
        : pending != null
        ? tr('Имэйл баталгаажуулах')
        : resetStep != 0
        ? label('Нууц үг сэргээх', 'Reset password')
        : registration
        ? tr('Бүртгэл үүсгэх')
        : tr('Тавтай морил');
    final score = [
      password.text.length >= 8,
      password.text.length >= 14,
      RegExp(r'[0-9]').hasMatch(password.text),
      RegExp(r'[^\w\s]').hasMatch(password.text),
    ].where((value) => value).length;
    return AuthLayout(
      heading: heading,
      icon: pending != null ? LucideIcons.shieldCheck : null,
                    child: AutofillGroup(
                      child: Form(
                        key: form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (user != null) ...[
                              Text(
                                user['full_name']?.toString() ??
                                    account.username ??
                                    '',
                              ),
                              if (user['email'] case final String email)
                                Text(email),
                              Text(account.admin ? tr('Админ') : tr('Гишүүн')),
                            ] else if (pending != null) ...[
                              Text(
                                label('Имэйлээр ирсэн зургаан оронтой кодыг оруулна уу.',
                                  'Enter the six-digit code from your email.'),
                              ),
                              const SizedBox(height: 5),
                              Text(maskEmail(pending), style: TextStyle(color: colors.primary)),
                              const SizedBox(height: 16),
                              ResetOtp(
                                controller: code,
                                enabled: !busy,
                                label: label('Баталгаажуулах код', 'Verification code'),
                                invalid: label('Зургаан оронтой код оруулна уу.', 'Enter six digits.'),
                                onSubmitted: submit,
                              ),
                            ] else ...[
                              if (registration) ...[
                                TextFormField(
                                  controller: name,
                                  maxLength: 100,
                                  autofillHints: [AutofillHints.name],
                                  decoration: InputDecoration(
                                    labelText: tr('Бүтэн нэр'),
                                    prefixIcon: Icon(
                                      LucideIcons.circleUserRound,
                                    ),
                                  ),
                                  validator: (value) =>
                                      (value?.trim().length ?? 0) < 2
                                      ? tr('Бүтэн нэрээ оруулна уу.')
                                      : null,
                                ),
                                SizedBox(height: 8),
                              ],
                              TextFormField(
                                controller: identity,
                                readOnly: resetStep == 2 || busy,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: [
                                  registration || resetStep != 0
                                      ? AutofillHints.email
                                      : AutofillHints.username,
                                ],
                                decoration: InputDecoration(
                                  labelText: registration || resetStep != 0
                                      ? tr('Имэйл')
                                      : tr('Имэйл эсвэл хэрэглэгчийн нэр'),
                                  prefixIcon: Icon(LucideIcons.atSign),
                                ),
                                validator: (value) {
                                  final text = value?.trim() ?? '';
                                  if (text.isEmpty) {
                                    return tr('Хаягаа оруулна уу.');
                                  }
                                  if ((registration || resetStep != 0) &&
                                      !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                          .hasMatch(text)) {
                                    return tr('Имэйл хаягаа шалгана уу.');
                                  }
                                  return null;
                                },
                              ),
                              if (resetStep == 2) ...[
                                const SizedBox(height: 12),
                                ResetOtp(
                                  controller: code,
                                  enabled: !busy,
                                  label: label('Сэргээх код', 'Reset code'),
                                  invalid: label('Имэйлээр ирсэн 6 оронтой кодыг оруулна уу.',
                                    'Enter the six-digit code from your email.'),
                                ),
                              ],
                              if (resetStep != 1) ...[
                                const SizedBox(height: 12),
                                passwordField(repeat: false),
                              ],
                              if (resetStep == 2) ...[
                                const SizedBox(height: 12),
                                passwordField(repeat: true),
                              ],
                              if (registration) ...[
                                SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: score / 4,
                                  semanticsLabel: tr('Нууц үгийн чанар'),
                                ),
                                Text(
                                  score >= 3
                                      ? tr('Сайн')
                                      : tr(
                                          'Дор хаяж 8 тэмдэгт оруулж, тоо болон тусгай тэмдэгт ашиглаарай.',
                                        ),
                                ),
                                SizedBox(height: 12),
                                passwordField(repeat: true),
                                CheckboxListTile(
                                  value: accepted,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    tr(
                                      'Зөвхөн өөрийн бүртгэлийг ашиглаж, хүндэтгэлтэй сэтгэгдэл бичихийг зөвшөөрнө.',
                                    ),
                                  ),
                                  onChanged: busy
                                      ? null
                                      : (value) => setState(
                                          () => accepted = value == true,
                                        ),
                                ),
                              ],
                            ],
                            if (message != null)
                              Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Semantics(liveRegion: true, child: Text(message!)),
                              ),
                            if (error != null)
                              Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Semantics(liveRegion: true, child: Text(
                                  error!,
                                  style: TextStyle(color: colors.error),
                                )),
                              ),
                            SizedBox(height: 20),
                            FilledButton(
                              onPressed: busy || (pending != null && code.text.length != 6)
                                  ? null
                                  : user == null
                                  ? submit
                                  : () => perform(account.signOut),
                              child: busy && !resending
                                  ? SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Text(
                                      user != null
                                          ? tr('Гарах')
                                          : pending != null
                                          ? tr('Баталгаажуулах')
                                          : resetStep == 1
                                          ? label(
                                              'Сэргээх код авах',
                                              'Send reset code',
                                            )
                                          : resetStep == 2
                                          ? label(
                                              'Нууц үг шинэчлэх',
                                              'Update password',
                                            )
                                          : registration
                                          ? tr('Бүртгүүлэх')
                                          : tr('Нэвтрэх'),
                                    ),
                            ),
                            if (pending != null) ...[
                              TextButton.icon(
                                onPressed: busy || resendSeconds > 0 ? null : resendVerification,
                                icon: resending
                                    ? const SizedBox.square(dimension: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(LucideIcons.refreshCw, size: 17),
                                label: Text(resendSeconds > 0
                                    ? label('$resendSeconds сек дараа дахин илгээх', 'Resend in ${resendSeconds}s')
                                    : label('Код дахин илгээх', 'Resend code')),
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => perform(() async {
                                        await account.signOut();
                                        if (mounted) {
                                          code.clear();
                                          password.clear();
                                          confirm.clear();
                                          setState(() {
                                            registration = true;
                                            identity.text = pending;
                                            accepted = false;
                                            hide = hideConfirm = true;
                                          });
                                        }
                                      }),
                                child: Text(label('Имэйл хаяг засах', 'Change email address')),
                              ),
                            ] else if (user == null && resetStep != 0) ...[
                              if (resetStep == 2)
                                TextButton(
                                  onPressed: busy || resendSeconds > 0
                                      ? null
                                      : () => perform(sendResetCode),
                                  child: Text(
                                    resendSeconds > 0 ? label(
                                      '$resendSeconds сек дараа дахин хүсэх',
                                      'Resend in ${resendSeconds}s',
                                    ) : label(
                                      'Код дахин хүсэх',
                                      'Request another code',
                                    ),
                                  ),
                                ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => changeResetStep(0),
                                child: Text(
                                  label(
                                    'Нэвтрэх хэсэг рүү буцах',
                                    'Back to sign in',
                                  ),
                                ),
                              ),
                            ] else if (user == null) ...[
                              if (!registration)
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => changeResetStep(1),
                                  child: Text(
                                    label(
                                      'Нууц үг мартсан уу?',
                                      'Forgot password?',
                                    ),
                                  ),
                                ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        registration = !registration;
                                        error = null;
                                        message = null;
                                        password.clear();
                                        confirm.clear();
                                        hide = hideConfirm = true;
                                        form.currentState?.reset();
                                      }),
                                child: Text(
                                  registration
                                      ? tr('Бүртгэлтэй юу? Нэвтрэх')
                                      : tr('Шинээр бүртгүүлэх'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
    );
  }
}
).hasMatch(name)) {
    return null;
  }
  return name;
}

enum AccountMenuAction { signIn, profile, edit, settings, privacy, signOut }

class Account extends ChangeNotifier {
  Account(this.api);

  final MovieApi api;
  bool _disposed = false;
  Future<Map<String, dynamic>>? _sidebarProfile;
  Map<String, dynamic>? user;
  String? pendingEmail;
  DateTime? verificationResendAt;
  String? get username => user?['username'] as String?;
  bool get admin => user?['role'] == 'admin';

  Future<Map<String, dynamic>>? get sidebarProfile => username == null
      ? null
      : _sidebarProfile ??= api.request('/api/profile');

  void invalidateSidebarProfile() {
    if (_disposed) return;
    _sidebarProfile = null;
    notifyListeners();
  }

  void update(Map<String, dynamic> result) {
    if (_disposed) return;
    final previous = username;
    user = result['user'] as Map<String, dynamic>?;
    if (previous != username) _sidebarProfile = null;
    pendingEmail =
        (result['pending_email'] ??
                (result['verification_required'] == true
                    ? result['email']
                    : null))
            as String?;
    final seconds = result['resend_after'];
    verificationResendAt = pendingEmail != null && seconds is int && seconds > 0
        ? DateTime.now().add(Duration(seconds: seconds)) : null;
    notifyListeners();
  }

  Future<void> refresh() async => update(await api.request('/api/session'));

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> signIn(
    String username,
    String password, {
    bool register = false,
  }) async {
    update(
      await api.request(
        '/login',
        method: 'POST',
        data: {'username': username, 'password': password},
      ),
    );
  }

  Future<String?> registerAccount(Map<String, Object> fields) async {
    final result = await api.request('/register', method: 'POST', data: fields);
    update(result);
    return result['message'] as String?;
  }

  Future<void> verify(String code) async => update(
    await api.request('/api/auth/verify', method: 'POST', data: {'code': code}),
  );

  Future<String?> resend() async {
    final result = await api.request(
      '/api/auth/resend',
      method: 'POST',
      data: {},
    );
    update(result);
    return result['message'] as String?;
  }

  Future<void> signOut() async =>
      update(await api.request('/logout', method: 'POST', data: {}));
}

Future<void> openAccount(BuildContext context, Account account) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => AccountPage(account: account)),
  );
}

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.account, this.closeOnSuccess = true});
  final Account account;
  final bool closeOnSuccess;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), identity = TextEditingController();
  final password = TextEditingController(), confirm = TextEditingController();
  final code = TextEditingController();
  int resetStep = 0;
  Timer? resendTimer;
  DateTime? resendAt;
  int get resendSeconds {
    final deadline = account.pendingEmail == null ? resendAt : account.verificationResendAt;
    final remaining = deadline?.difference(DateTime.now()).inMilliseconds ?? 0;
    return remaining <= 0 ? 0 : (remaining + 999) ~/ 1000;
  }
  bool registration = false,
      busy = false,
      hide = true,
      hideConfirm = true,
      accepted = false;
  String? message, error;
  bool resending = false;
  Account get account => widget.account;
  String label(String mn, String en) => cinemaLanguage == 'en' ? en : mn;

  @override
  void initState() {
    super.initState();
    code.addListener(codeChanged);
    startCountdown();
  }

  void codeChanged() => setState(() {});

  void startCountdown() {
    resendTimer?.cancel();
    if (resendSeconds == 0) return;
    resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (resendSeconds == 0) timer.cancel();
      setState(() {});
    });
  }

  Future<void> resendVerification() async {
    if (busy || resendSeconds > 0) return;
    setState(() => resending = true);
    try {
      await perform(() async {
        try {
          final result = await account.resend();
          if (mounted) {
            code.clear();
            setState(() => message = result);
          }
        } catch (_) {
          // A concurrent send or a provider failure can still start a cooldown.
          try { await account.refresh(); } catch (_) {}
          rethrow;
        }
      });
    } finally {
      if (mounted) {
        startCountdown();
        setState(() => resending = false);
      }
    }
  }

  String maskEmail(String email) {
    final separator = email.lastIndexOf('@');
    return separator > 0 ? '${email.characters.first}•••${email.substring(separator)}' : '•••';
  }

  void changeResetStep(int step) {
    resendTimer?.cancel();
    resendAt = null;
    password.clear();
    confirm.clear();
    code.clear();
    setState(() {
      resetStep = step;
      hide = hideConfirm = true;
      error = message = null;
    });
  }

  @override
  void dispose() {
    resendTimer?.cancel();
    for (final controller in [name, identity, password, confirm, code]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await action();
    } catch (failure) {
      if (mounted) setState(() => error = errorMessage(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (account.pendingEmail != null && code.text.length != 6) return;
    if (busy || !form.currentState!.validate()) return;
    await perform(() async {
      if (resetStep == 1) {
        await sendResetCode();
      } else if (resetStep == 2) {
        final result = await account.api.request(
          '/api/auth/password-reset/confirm',
          method: 'POST',
          data: {
            'email': identity.text.trim(),
            'code': code.text.trim(),
            'password': password.text,
            'confirm_password': confirm.text,
          },
        );
        if (mounted) {
          changeResetStep(0);
          setState(() => message = result['message'] as String?);
        }
      } else if (account.pendingEmail != null) {
        await account.verify(code.text);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr('Имэйл баталгаажлаа.'))));
          if (widget.closeOnSuccess) Navigator.pop(context);
        }
      } else if (registration) {
        if (!accepted) {
          setState(() => error = tr('Үйлчилгээний нөхцөлийг зөвшөөрнө үү.'));
          return;
        }
        final result = await account.registerAccount({
          'full_name': name.text.trim(),
          'email': identity.text.trim(),
          'password': password.text,
          'confirm_password': confirm.text,
          'accept_terms': accepted,
        });
        if (mounted) {
          password.clear();
          confirm.clear();
          startCountdown();
          setState(() => message = result);
        }
      } else {
        await account.signIn(identity.text.trim(), password.text);
        if (mounted) {
          startCountdown();
          if (account.pendingEmail == null && widget.closeOnSuccess) Navigator.pop(context);
        }
      }
    });
  }

  Future<void> sendResetCode() async {
    final result = await account.api.request(
      '/api/auth/password-reset/request',
      method: 'POST',
      data: {'email': identity.text.trim()},
    );
    if (!mounted) return;
    if (resetStep != 2) changeResetStep(2);
    code.clear();
    final seconds = result['resend_after'] as int? ?? 60;
    resendTimer?.cancel();
    setState(() {
      resendAt = DateTime.now().add(Duration(seconds: seconds));
      message = result['message'] as String?;
    });
    startCountdown();
  }

  Widget passwordField({required bool repeat}) => TextFormField(
    controller: repeat ? confirm : password,
    obscureText: repeat ? hideConfirm : hide,
    autocorrect: false,
    enableSuggestions: false,
    inputFormatters: [LengthLimitingTextInputFormatter(128)],
    textInputAction: !repeat && (registration || resetStep == 2)
        ? TextInputAction.next
        : TextInputAction.done,
    autofillHints: [
      registration || resetStep == 2
          ? AutofillHints.newPassword
          : AutofillHints.password,
    ],
    onChanged: (_) => setState(() => error = null),
    // Submitting should not take focus away from a password that needs editing.
    onEditingComplete: repeat || (!registration && resetStep == 0)
        ? () {}
        : null,
    onFieldSubmitted: repeat || (!registration && resetStep == 0)
        ? (_) => submit()
        : null,
    validator: (value) {
      if (value == null || value.isEmpty) return tr('Нууц үгээ оруулна уу.');
      if (repeat && value != password.text) {
        return tr('Нууц үг таарахгүй байна.');
      }
      if ((registration || resetStep == 2) && value.length < 8) {
        return tr('Дор хаяж 8 тэмдэгт оруулна уу.');
      }
      return null;
    },
    decoration: InputDecoration(
      labelText: repeat ? tr('Нууц үг давтах') : tr('Нууц үг'),
      prefixIcon: Icon(LucideIcons.lockKeyhole),
      suffixIcon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if ((repeat ? confirm : password).text.isNotEmpty)
            IconButton(
              tooltip: label('Нууц үг арилгах', 'Clear password'),
              icon: const Icon(LucideIcons.x),
              onPressed: () {
                (repeat ? confirm : password).clear();
                setState(() => error = null);
              },
            ),
          IconButton(
            tooltip: (repeat ? hideConfirm : hide)
                ? tr('Нууц үг харуулах')
                : tr('Нууц үг нуух'),
            icon: Icon(
              (repeat ? hideConfirm : hide)
                  ? LucideIcons.eye
                  : LucideIcons.eyeOff,
            ),
            onPressed: () => setState(() {
              if (repeat) {
                hideConfirm = !hideConfirm;
              } else {
                hide = !hide;
              }
            }),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pending = account.pendingEmail;
    final user = account.user;
    final heading = user != null
        ? tr('Миний бүртгэл')
        : pending != null
        ? tr('Имэйл баталгаажуулах')
        : resetStep != 0
        ? label('Нууц үг сэргээх', 'Reset password')
        : registration
        ? tr('Бүртгэл үүсгэх')
        : tr('Тавтай морил');
    final score = [
      password.text.length >= 8,
      password.text.length >= 14,
      RegExp(r'[0-9]').hasMatch(password.text),
      RegExp(r'[^\w\s]').hasMatch(password.text),
    ].where((value) => value).length;
    return AuthLayout(
      heading: heading,
      icon: pending != null ? LucideIcons.shieldCheck : null,
                    child: AutofillGroup(
                      child: Form(
                        key: form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (user != null) ...[
                              Text(
                                user['full_name']?.toString() ??
                                    account.username ??
                                    '',
                              ),
                              if (user['email'] case final String email)
                                Text(email),
                              Text(account.admin ? tr('Админ') : tr('Гишүүн')),
                            ] else if (pending != null) ...[
                              Text(
                                label('Имэйлээр ирсэн зургаан оронтой кодыг оруулна уу.',
                                  'Enter the six-digit code from your email.'),
                              ),
                              const SizedBox(height: 5),
                              Text(maskEmail(pending), style: TextStyle(color: colors.primary)),
                              const SizedBox(height: 16),
                              ResetOtp(
                                controller: code,
                                enabled: !busy,
                                label: label('Баталгаажуулах код', 'Verification code'),
                                invalid: label('Зургаан оронтой код оруулна уу.', 'Enter six digits.'),
                                onSubmitted: submit,
                              ),
                            ] else ...[
                              if (registration) ...[
                                TextFormField(
                                  controller: name,
                                  maxLength: 100,
                                  autofillHints: [AutofillHints.name],
                                  decoration: InputDecoration(
                                    labelText: tr('Бүтэн нэр'),
                                    prefixIcon: Icon(
                                      LucideIcons.circleUserRound,
                                    ),
                                  ),
                                  validator: (value) =>
                                      (value?.trim().length ?? 0) < 2
                                      ? tr('Бүтэн нэрээ оруулна уу.')
                                      : null,
                                ),
                                SizedBox(height: 8),
                              ],
                              TextFormField(
                                controller: identity,
                                readOnly: resetStep == 2 || busy,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: [
                                  registration || resetStep != 0
                                      ? AutofillHints.email
                                      : AutofillHints.username,
                                ],
                                decoration: InputDecoration(
                                  labelText: registration || resetStep != 0
                                      ? tr('Имэйл')
                                      : tr('Имэйл эсвэл хэрэглэгчийн нэр'),
                                  prefixIcon: Icon(LucideIcons.atSign),
                                ),
                                validator: (value) {
                                  final text = value?.trim() ?? '';
                                  if (text.isEmpty) {
                                    return tr('Хаягаа оруулна уу.');
                                  }
                                  if ((registration || resetStep != 0) &&
                                      !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                          .hasMatch(text)) {
                                    return tr('Имэйл хаягаа шалгана уу.');
                                  }
                                  return null;
                                },
                              ),
                              if (resetStep == 2) ...[
                                const SizedBox(height: 12),
                                ResetOtp(
                                  controller: code,
                                  enabled: !busy,
                                  label: label('Сэргээх код', 'Reset code'),
                                  invalid: label('Имэйлээр ирсэн 6 оронтой кодыг оруулна уу.',
                                    'Enter the six-digit code from your email.'),
                                ),
                              ],
                              if (resetStep != 1) ...[
                                const SizedBox(height: 12),
                                passwordField(repeat: false),
                              ],
                              if (resetStep == 2) ...[
                                const SizedBox(height: 12),
                                passwordField(repeat: true),
                              ],
                              if (registration) ...[
                                SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: score / 4,
                                  semanticsLabel: tr('Нууц үгийн чанар'),
                                ),
                                Text(
                                  score >= 3
                                      ? tr('Сайн')
                                      : tr(
                                          'Дор хаяж 8 тэмдэгт оруулж, тоо болон тусгай тэмдэгт ашиглаарай.',
                                        ),
                                ),
                                SizedBox(height: 12),
                                passwordField(repeat: true),
                                CheckboxListTile(
                                  value: accepted,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    tr(
                                      'Зөвхөн өөрийн бүртгэлийг ашиглаж, хүндэтгэлтэй сэтгэгдэл бичихийг зөвшөөрнө.',
                                    ),
                                  ),
                                  onChanged: busy
                                      ? null
                                      : (value) => setState(
                                          () => accepted = value == true,
                                        ),
                                ),
                              ],
                            ],
                            if (message != null)
                              Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Semantics(liveRegion: true, child: Text(message!)),
                              ),
                            if (error != null)
                              Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Semantics(liveRegion: true, child: Text(
                                  error!,
                                  style: TextStyle(color: colors.error),
                                )),
                              ),
                            SizedBox(height: 20),
                            FilledButton(
                              onPressed: busy || (pending != null && code.text.length != 6)
                                  ? null
                                  : user == null
                                  ? submit
                                  : () => perform(account.signOut),
                              child: busy && !resending
                                  ? SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Text(
                                      user != null
                                          ? tr('Гарах')
                                          : pending != null
                                          ? tr('Баталгаажуулах')
                                          : resetStep == 1
                                          ? label(
                                              'Сэргээх код авах',
                                              'Send reset code',
                                            )
                                          : resetStep == 2
                                          ? label(
                                              'Нууц үг шинэчлэх',
                                              'Update password',
                                            )
                                          : registration
                                          ? tr('Бүртгүүлэх')
                                          : tr('Нэвтрэх'),
                                    ),
                            ),
                            if (pending != null) ...[
                              TextButton.icon(
                                onPressed: busy || resendSeconds > 0 ? null : resendVerification,
                                icon: resending
                                    ? const SizedBox.square(dimension: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(LucideIcons.refreshCw, size: 17),
                                label: Text(resendSeconds > 0
                                    ? label('$resendSeconds сек дараа дахин илгээх', 'Resend in ${resendSeconds}s')
                                    : label('Код дахин илгээх', 'Resend code')),
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => perform(() async {
                                        await account.signOut();
                                        if (mounted) {
                                          code.clear();
                                          password.clear();
                                          confirm.clear();
                                          setState(() {
                                            registration = true;
                                            identity.text = pending;
                                            accepted = false;
                                            hide = hideConfirm = true;
                                          });
                                        }
                                      }),
                                child: Text(label('Имэйл хаяг засах', 'Change email address')),
                              ),
                            ] else if (user == null && resetStep != 0) ...[
                              if (resetStep == 2)
                                TextButton(
                                  onPressed: busy || resendSeconds > 0
                                      ? null
                                      : () => perform(sendResetCode),
                                  child: Text(
                                    resendSeconds > 0 ? label(
                                      '$resendSeconds сек дараа дахин хүсэх',
                                      'Resend in ${resendSeconds}s',
                                    ) : label(
                                      'Код дахин хүсэх',
                                      'Request another code',
                                    ),
                                  ),
                                ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => changeResetStep(0),
                                child: Text(
                                  label(
                                    'Нэвтрэх хэсэг рүү буцах',
                                    'Back to sign in',
                                  ),
                                ),
                              ),
                            ] else if (user == null) ...[
                              if (!registration)
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => changeResetStep(1),
                                  child: Text(
                                    label(
                                      'Нууц үг мартсан уу?',
                                      'Forgot password?',
                                    ),
                                  ),
                                ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        registration = !registration;
                                        error = null;
                                        message = null;
                                        password.clear();
                                        confirm.clear();
                                        hide = hideConfirm = true;
                                        form.currentState?.reset();
                                      }),
                                child: Text(
                                  registration
                                      ? tr('Бүртгэлтэй юу? Нэвтрэх')
                                      : tr('Шинээр бүртгүүлэх'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
    );
  }
}
