import 'package:flutter/material.dart';

import '../services/app_store.dart';
import '../widgets/property_card.dart';

class PasswordPage extends StatefulWidget {
  final bool forgot;
  const PasswordPage({super.key, this.forgot = false});
  @override
  State<PasswordPage> createState() => _PasswordPageState();
}

class _PasswordPageState extends State<PasswordPage> {
  final form = GlobalKey<FormState>();
  final oldPassword = TextEditingController();
  final password = TextEditingController();
  final confirmation = TextEditingController();
  final email = TextEditingController();
  final code = TextEditingController();
  String? resetToken;
  bool busy = false;

  @override
  void dispose() {
    oldPassword.dispose();
    password.dispose();
    confirmation.dispose();
    email.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    final store = AppScope.read(context);
    setState(() => busy = true);
    try {
      await store.changePassword(
        oldPassword.text,
        password.text,
        confirmation.text,
      );
      if (mounted) {
        showMessage(context, 'Нууц үг шинэчлэгдлээ.');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> sendResetCode() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final result = await AppScope.read(context).api.request(
        'POST',
        'password/forgot/',
        body: {'email': email.text.trim()},
      ) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => resetToken = result['reset_token'] as String?);
      showMessage(context, result['message'] ?? 'Код имэйлээр илгээгдлээ.');
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reset() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await AppScope.read(context).api.request(
        'POST',
        'password/reset/',
        body: {
          'reset_token': resetToken,
          'code': code.text.trim(),
          'new_password': password.text,
          'password_confirm': confirmation.text,
        },
      );
      if (!mounted) return;
      showMessage(
        context,
        'Нууц үг шинэчлэгдлээ. Шинэ нууц үгээрээ нэвтэрнэ үү.',
      );
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(
    TextEditingController controller,
    String label,
    String? Function(String?) validator, {
    TextInputType? keyboardType,
    bool obscure = false,
    bool enabled = true,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      enabled: enabled && !busy,
      keyboardType: keyboardType,
      obscureText: obscure,
      decoration: InputDecoration(labelText: label),
      validator: validator,
    ),
  );

  String? passwordValidator(String? value) =>
      value == null || value.length < 6 || value.length > 128
      ? 'Нууц үг 6–128 тэмдэгттэй байна.'
      : null;

  @override
  Widget build(BuildContext context) {
    final title = widget.forgot ? 'Нууц үг сэргээх' : 'Нууц үг солих';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.forgot) ...[
                const Text(
                  'Бүртгэлтэй имэйл хаягаа оруулж, ирсэн 6 оронтой кодоор нууц үгээ сэргээнэ үү.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                field(
                  email,
                  'Имэйл хаяг',
                  (v) =>
                      v == null ||
                          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                              .hasMatch(v.trim())
                      ? 'Зөв имэйл хаяг оруулна уу.'
                      : null,
                  keyboardType: TextInputType.emailAddress,
                  enabled: resetToken == null,
                ),
                if (resetToken == null)
                  FilledButton(
                    onPressed: busy ? null : sendResetCode,
                    child: Text(busy ? 'Илгээж байна...' : 'Код илгээх'),
                  )
                else ...[
                  field(
                    code,
                    'Имэйлээр ирсэн 6 оронтой код',
                    (v) => v == null || !RegExp(r'^\d{6}$').hasMatch(v.trim())
                        ? '6 оронтой код оруулна уу.'
                        : null,
                    keyboardType: TextInputType.number,
                  ),
                  field(
                    password,
                    'Шинэ нууц үг',
                    passwordValidator,
                    obscure: true,
                  ),
                  field(
                    confirmation,
                    'Шинэ нууц үг давтах',
                    (v) =>
                        v != password.text ? 'Нууц үг таарахгүй байна.' : null,
                    obscure: true,
                  ),
                  FilledButton(
                    onPressed: busy ? null : reset,
                    child: Text(busy ? 'Шинэчилж байна...' : 'Нууц үг сэргээх'),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            resetToken = null;
                            code.clear();
                          }),
                    child: const Text('Өөр имэйл хаяг ашиглах'),
                  ),
                ],
              ] else ...[
                field(
                  oldPassword,
                  'Хуучин нууц үг',
                  (v) => v == null || v.isEmpty
                      ? 'Хуучин нууц үгээ оруулна уу.'
                      : null,
                  obscure: true,
                ),
                field(
                  password,
                  'Шинэ нууц үг',
                  passwordValidator,
                  obscure: true,
                ),
                field(
                  confirmation,
                  'Шинэ нууц үг давтах',
                  (v) => v != password.text ? 'Нууц үг таарахгүй байна.' : null,
                  obscure: true,
                ),
                FilledButton(
                  onPressed: busy ? null : save,
                  child: Text(busy ? 'Хадгалж байна...' : 'Нууц үг хадгалах'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
