import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../state/session.dart';
import 'look.dart';
import 'widgets.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _url = TextEditingController(text: context.read<Session>().lastUrl);
  late final _user = TextEditingController(text: context.read<Session>().lastUser);
  final _pass = TextEditingController();
  bool _loading = false, _hide = true, _showServer = false;
  String? _error;

  Future<void> _go() async {
    if (_user.text.trim().isEmpty) {
      setState(() => _error = 'Escribe tu usuario.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await context.read<Session>().login(_url.text, _user.text, _pass.text);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
            child: Column(children: [
              // tus fotos con el nombre en neón
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: HeroBanner(height: (h * 0.38).clamp(200.0, 360.0), subtitle: 'Tus películas y series'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const SizedBox(height: 20),
                  TextField(
                    controller: _user,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.person_outline), hintText: 'Usuario'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    onSubmitted: (_) => _go(),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.lock_outline),
                      hintText: 'Contraseña',
                      suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: _showServer
                        ? Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: TextField(
                              controller: _url,
                              keyboardType: TextInputType.url,
                              autocorrect: false,
                              decoration: const InputDecoration(prefixIcon: Icon(Icons.dns_outlined), hintText: defaultServer),
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF8A8A))),
                    ),
                  const SizedBox(height: 22),
                  GradientButton(
                    onPressed: _loading ? null : _go,
                    child: _loading
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                        : const Text('Entrar'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => setState(() => _showServer = !_showServer),
                    child: Text(_showServer ? 'Ocultar servidor' : 'Cambiar servidor',
                        style: TextStyle(color: RM.pink.withValues(alpha: 0.9))),
                  ),
                ]),
              ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
