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
  bool busy = false;

  @override
  void dispose() {
    oldPassword.dispose();
    password.dispose();
    confirmation.dispose();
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

  Widget passwordField(
    TextEditingController controller,
    String label,
    String? Function(String?) validator,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      enabled: !busy,
      obscureText: true,
      decoration: InputDecoration(labelText: label),
      validator: validator,
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.forgot ? 'Нууц үг сэргээх' : 'Нууц үг солих'),
    ),
    body: widget.forgot
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.mail_outline, size: 44),
                      const SizedBox(height: 16),
                      const Text(
                        'Имэйлээр нууц үг сэргээх түр унтраалттай байна. '
                        'Нэвтэрч чадвал профайлын “Нууц үг солих” хэсгээс '
                        'хуучин нууц үгээрээ солино уу.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Буцах'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        : SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  passwordField(
                    oldPassword,
                    'Хуучин нууц үг',
                    (v) => v == null || v.isEmpty
                        ? 'Хуучин нууц үгээ оруулна уу.'
                        : null,
                  ),
                  passwordField(
                    password,
                    'Шинэ нууц үг',
                    (v) => v == null || v.length < 6 || v.length > 128
                        ? 'Нууц үг 6–128 тэмдэгттэй байна.'
                        : null,
                  ),
                  passwordField(
                    confirmation,
                    'Шинэ нууц үг давтах',
                    (v) => v == null || v.isEmpty || v != password.text
                        ? 'Нууц үг таарахгүй байна.'
                        : null,
                  ),
                  FilledButton(
                    onPressed: busy ? null : save,
                    child: Text(busy ? 'Хадгалж байна...' : 'Нууц үг хадгалах'),
                  ),
                ],
              ),
            ),
          ),
  );
}
