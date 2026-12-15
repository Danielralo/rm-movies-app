import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import '../state/backup.dart';
import '../state/session.dart';
import 'player.dart';
import 'widgets.dart';
import '../platform.dart';

const _secure = MethodChannel('rm/secure');

/// Evita capturas de pantalla y oculta la vista previa en "recientes"
/// mientras las fotos están abiertas.
Future<void> setSecure(bool on) async {
  try {
    await _secure.invokeMethod('set', on);
  } catch (_) {}
}

// =====================================================================
// CANDADO: pide la contraseña cada vez que se entra a Fotos
// =====================================================================
class PhotosGate extends StatefulWidget {
  const PhotosGate({super.key});
  @override
  State<PhotosGate> createState() => _PhotosGateState();
}

class _PhotosGateState extends State<PhotosGate> with WidgetsBindingObserver {
  final _pass = TextEditingController();
  final _auth = LocalAuthentication();
  String? _token;
  bool _viaBio = false; // desbloqueado con huella: usa la sesión principal (no se cierra al bloquear)
  bool _bioOn = false, _bioAvailable = false, _bioBusy = false;
  bool _prompting = false; // el diálogo de huella puede pausar la app: no bloquear por eso
  String? _error;
  bool _checking = false;
  late final Session _s = context.read<Session>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    setSecure(true);
    _initBio();
  }

  Future<void> _initBio() async {
    final p = await SharedPreferences.getInstance();
    bool avail = false;
    // en la laptop se entra con la contraseña (no hay lector de huella)
    if (!isDesktop) {
      try {
        avail = await _auth.isDeviceSupported() && await _auth.canCheckBiometrics;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _bioAvailable = avail;
      _bioOn = avail && (p.getBool('photosBio') ?? false);
    });
    if (_bioOn) _unlockBio();
  }

  Future<bool> _askFinger(String reason) async {
    _prompting = true;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
        authMessages: const [
          AndroidAuthMessages(signInTitle: 'RM Movies', signInHint: 'Toca el sensor de huella', cancelButton: 'Usar contraseña'),
        ],
      );
    } catch (_) {
      return false;
    } finally {
      Future.delayed(const Duration(milliseconds: 800), () => _prompting = false);
    }
  }

  Future<void> _unlockBio() async {
    if (_bioBusy) return;
    setState(() {
      _bioBusy = true;
      _error = null;
    });
    try {
      if (!await _askFinger('Desbloquear tus fotos')) return;
      // la sesión principal tiene que seguir siendo válida
      try {
        await _s.api!.me();
      } catch (_) {
        if (mounted) setState(() => _error = 'Tu sesión expiró: escribe tu contraseña.');
        return;
      }
      if (mounted) {
        setState(() {
          _viaBio = true;
          _token = _s.api!.token;
        });
      }
    } finally {
      if (mounted) setState(() => _bioBusy = false);
    }
  }

  Future<void> _setBio(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('photosBio', on);
    if (mounted) setState(() => _bioOn = on);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Si la app pasa a segundo plano, se vuelve a bloquear.
    if (_prompting) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _lock();
  }

  void _lock() {
    final t = _token;
    if (t == null) return;
    if (!_viaBio) _s.photosApi(t).logout(t);
    if (mounted) {
      setState(() {
        _token = null;
        _viaBio = false;
        _pass.clear();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final t = _token;
    if (t != null && !_viaBio) _s.photosApi(t).logout(t);
    setSecure(false);
    _pass.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_pass.text.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final tok = await _s.verifyPassword(_pass.text);
      _pass.clear();
      if (!mounted) return;
      setState(() {
        _viaBio = false;
        _token = tok;
      });
      if (_bioAvailable && !_bioOn) _offerBio();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.status == 401 ? 'Contraseña incorrecta.' : e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _offerBio() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('photosBioAsked') ?? false) return;
    await p.setBool('photosBioAsked', true);
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.fingerprint_rounded, size: 40, color: RM.blue),
        title: const Text('¿Usar tu huella?'),
        content: const Text('La próxima vez entras a Fotos con tu huella, sin escribir la contraseña.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Ahora no')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, usar huella')),
        ],
      ),
    );
    if (yes == true && await _askFinger('Confirma tu huella para activarla')) {
      await _setBio(true);
      if (mounted) toast(context, 'Listo: la próxima vez entra con tu huella');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Doble seguro: si no es el dueño no se muestra nada.
    if (!_s.isOwner) return const SizedBox();
    if (_token != null) {
      return PhotosPage(
        token: _token!,
        api: _viaBio ? _s.api : null,
        onLock: _lock,
        bioAvailable: _bioAvailable,
        bioOn: _bioOn,
        onBio: _setBio,
      );
    }
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              GestureDetector(
                onTap: _bioOn ? _unlockBio : null,
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(shape: BoxShape.circle, gradient: RM.gradient),
                  child: Icon(_bioOn ? Icons.fingerprint_rounded : Icons.lock_rounded,
                      size: _bioOn ? 48 : 38, color: const Color(0xFFFFFFFF)),
                ),
              ),
              const SizedBox(height: 20),
              const Text('Fotos privadas', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.4)),
              const SizedBox(height: 6),
              Text(_bioOn ? 'Usa tu huella o escribe tu contraseña' : 'Escribe tu contraseña de ${_s.user?.name ?? ''}',
                  style: const TextStyle(color: Colors.white54), textAlign: TextAlign.center),
              if (_bioOn) ...[
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: GradientButton(
                    icon: Icons.fingerprint_rounded,
                    onPressed: _bioBusy ? null : _unlockBio,
                    child: const Text('Entrar con huella'),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              TextField(
                controller: _pass,
                obscureText: true,
                autofocus: !_bioOn,
                onSubmitted: (_) => _unlock(),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.key_rounded), hintText: 'Contraseña'),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8A))),
                ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: _bioOn
                    ? OutlinedButton(
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 50),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                        onPressed: _checking ? null : _unlock,
                        child: const Text('Entrar con contraseña'),
                      )
                    : GradientButton(
                        onPressed: _checking ? null : _unlock,
                        child: _checking
                            ? const SizedBox(
                                width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                            : const Text('Desbloquear'),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// GALERÍA
// =====================================================================
class PhotosPage extends StatefulWidget {
  final String token;
  final Jellyfin? api; // sesión principal cuando se entró con huella
  final VoidCallback onLock;
  final bool bioAvailable, bioOn;
  final ValueChanged<bool>? onBio;
  const PhotosPage(
      {super.key,
      required this.token,
      required this.onLock,
      this.api,
      this.bioAvailable = false,
      this.bioOn = false,
      this.onBio});
  @override
  State<PhotosPage> createState() => _PhotosPageState();
}

class _PhotosPageState extends State<PhotosPage> {
  late final Session _s = context.read<Session>();
  late final Jellyfin _api = widget.api ?? _s.photosApi(widget.token);
  final _items = <Item>[];
  final _sel = <String>{};
  int _total = 0;
  bool _loading = false;
  String? _error;
  final _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 1200) _more();
    });
    _reload();
    // Respaldo automático de la cámara al entrar a Fotos (si ya se configuró).
    final b = context.read<Backup>();
    if (b.configured && !isDesktop) {
      b.run(auto: true).then((_) {
        if (mounted && b.done > 0) _reload();
      });
    }
  }

  Future<void> _backupSheet() async {
    final b = context.read<Backup>();
    if (!b.configured) {
      final ok = await showModalBottomSheet<bool>(context: context, builder: (_) => const _BackupSetup());
      if (ok != true || !mounted) return;
    }
    await showModalBottomSheet(context: context, isScrollControlled: true, builder: (_) => _BackupSheet(onDone: _reload));
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _items.clear();
    _total = 0;
    _sel.clear();
    await _more(force: true);
  }

  Future<void> _more({bool force = false}) async {
    final lib = _s.photos;
    if (lib == null || _loading || (!force && _items.length >= _total)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.items(
        parentId: lib.id,
        types: 'Photo,Video',
        sortBy: 'DateCreated,SortName',
        sortOrder: 'Descending',
        start: _items.length,
        limit: 120,
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(r.items);
        _total = r.total;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _thumb(Item it) => _api.photoUrl(it.id, tok: widget.token, tag: it.primaryTag, maxWidth: 360);

  // ------------------------------------------------------------- borrar
  Future<bool> _confirmDelete(int n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFFF8A8A), size: 36),
        title: Text(n == 1 ? '¿Eliminar esta foto?' : '¿Eliminar $n elementos?'),
        content: const Text('Se borrarán del servidor para siempre. No se pueden recuperar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE5484D), foregroundColor: Colors.white, minimumSize: const Size(0, 42)),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteIds(Set<String> ids) async {
    var fails = 0;
    for (final id in ids.toList()) {
      try {
        await _api.deleteItem(id);
        _items.removeWhere((i) => i.id == id);
        _total--;
      } catch (_) {
        fails++;
      }
    }
    if (!mounted) return;
    setState(() => _sel.clear());
    toast(context, fails == 0
        ? 'Eliminado para siempre'
        : 'No se pudieron eliminar $fails. Revisa que tu usuario pueda borrar contenido en Jellyfin.');
  }

  Future<void> _deleteSelected() async {
    if (_sel.isEmpty || !await _confirmDelete(_sel.length)) return;
    await _deleteIds(Set.of(_sel));
  }

  // -------------------------------------------------------------- subir
  Uri get _uploadBase {
    final u = Uri.parse(_s.lastUrl);
    return u.replace(port: 8097, path: '');
  }

  Future<void> _upload() async {
    final problem = await _s.checkTools();
    if (problem != null) {
      if (mounted) toast(context, problem);
      return;
    }
    final files = await ImagePicker().pickMultipleMedia(imageQuality: 100, requestFullMetadata: true);
    if (files.isEmpty || !mounted) return;
    final progress = ValueNotifier<(int, int)>((0, files.length));
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 8),
              LinearProgressIndicator(value: v.$2 == 0 ? null : v.$1 / v.$2, minHeight: 6, borderRadius: BorderRadius.circular(4)),
              const SizedBox(height: 16),
              Text('Subiendo ${v.$1 + 1 > v.$2 ? v.$2 : v.$1 + 1} de ${v.$2}…'),
            ]),
          ),
        ),
      ),
    );
    var ok = 0;
    String? err;
    for (var i = 0; i < files.length; i++) {
      progress.value = (i, files.length);
      final f = files[i];
      try {
        final file = File(f.path);
        final len = await file.length();
        final date = (await f.lastModified()).millisecondsSinceEpoch;
        final req = http.StreamedRequest('POST', _uploadBase.replace(path: '/upload', queryParameters: {'name': f.name, 'date': '$date'}))
          ..headers['X-Emby-Token'] = widget.token
          ..headers['Content-Type'] = 'application/octet-stream'
          ..contentLength = len;
        file.openRead().listen(req.sink.add, onDone: req.sink.close, onError: req.sink.addError);
        final res = await req.send().timeout(const Duration(minutes: 30));
        final body = await res.stream.bytesToString();
        if (res.statusCode == 200) {
          ok++;
        } else {
          err = res.statusCode == 403 ? 'El servidor dice que este usuario no puede subir fotos.' : body;
        }
      } on SocketException {
        err = 'No se encontró el servicio de subida (puerto 8097) en el servidor.';
        break;
      } catch (e) {
        err = '$e';
      }
    }
    progress.value = (files.length, files.length);
    if (!mounted) return;
    Navigator.of(context).pop();
    toast(context, err == null ? 'Se subieron $ok' : 'Se subieron $ok de ${files.length}. $err');
    if (ok > 0) {
      await Future.delayed(const Duration(seconds: 3));
      if (mounted) _reload();
    }
  }

  // --------------------------------------------------------------- vista
  void _open(int i) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _Viewer(
        items: _items,
        initial: i,
        api: _api,
        token: widget.token,
        onDelete: (it) async {
          if (!await _confirmDelete(1)) return false;
          await _deleteIds({it.id});
          return true;
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final cols = (w / 110).floor().clamp(3, 10);
    final selecting = _sel.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        leading: selecting ? IconButton(onPressed: () => setState(_sel.clear), icon: const Icon(Icons.close_rounded)) : null,
        title: Text(selecting ? '${_sel.length} seleccionadas' : 'Fotos'),
        actions: [
          if (selecting)
            IconButton(
              onPressed: _deleteSelected,
              icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFFF8A8A)),
            )
          else ...[
            // el respaldo de la cámara solo existe en el teléfono
            if (!isDesktop)
            Consumer<Backup>(
              builder: (_, b, _) => IconButton(
                tooltip: 'Respaldar cámara',
                onPressed: _backupSheet,
                icon: b.running
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2))
                    : Icon(b.configured ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined,
                        color: b.configured ? RM.blue : null),
              ),
            ),
            IconButton(tooltip: 'Bloquear', onPressed: widget.onLock, icon: const Icon(Icons.lock_outline_rounded)),
            if (widget.bioAvailable)
              PopupMenuButton<int>(
                onSelected: (_) => widget.onBio?.call(!widget.bioOn),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 0,
                    child: Row(children: [
                      Icon(widget.bioOn ? Icons.fingerprint_rounded : Icons.fingerprint_outlined,
                          color: widget.bioOn ? RM.blue : null),
                      const SizedBox(width: 12),
                      Text(widget.bioOn ? 'Desactivar huella' : 'Entrar con huella'),
                    ]),
                  ),
                ],
              ),
          ],
        ],
      ),
      floatingActionButton: selecting
          ? null
          : FloatingActionButton.extended(
              onPressed: _upload,
              backgroundColor: RM.pink,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_photo_alternate_rounded),
              label: const Text('Subir', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
      body: Column(children: [
        const _BackupBanner(),
        Expanded(child: _grid(cols, selecting)),
      ]),
    );
  }

  Widget _grid(int cols, bool selecting) {
    return _error != null && _items.isEmpty
          ? ErrorView(_error!, _reload)
          : RefreshIndicator(
              color: RM.blue,
              onRefresh: _reload,
              child: _items.isEmpty && !_loading
                  ? ListView(children: const [
                      SizedBox(height: 160),
                      Center(child: Text('Aún no hay fotos', style: TextStyle(color: Colors.white38))),
                    ])
                  : GridView.builder(
                      controller: _sc,
                      padding: const EdgeInsets.fromLTRB(3, 3, 3, 90),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols, crossAxisSpacing: 3, mainAxisSpacing: 3),
                      itemCount: _items.length,
                      itemBuilder: (_, i) {
                        final it = _items[i];
                        final sel = _sel.contains(it.id);
                        return GestureDetector(
                          onTap: () {
                            if (selecting) {
                              setState(() => sel ? _sel.remove(it.id) : _sel.add(it.id));
                            } else {
                              _open(i);
                            }
                          },
                          onLongPress: () => setState(() => sel ? _sel.remove(it.id) : _sel.add(it.id)),
                          child: Stack(fit: StackFit.expand, children: [
                            AnimatedPadding(
                              duration: const Duration(milliseconds: 150),
                              padding: EdgeInsets.all(sel ? 8 : 0),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(sel ? 12 : 4),
                                // Image.network: solo en memoria, no se guarda en el teléfono.
                                child: Image.network(_thumb(it),
                                    fit: BoxFit.cover,
                                    cacheWidth: 360,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) => Container(
                                        color: RM.card, child: const Icon(Icons.broken_image_outlined, color: Colors.white24))),
                              ),
                            ),
                            if (it.isVideo)
                              const Positioned(
                                  right: 6, bottom: 6, child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 22)),
                            if (selecting)
                              Positioned(
                                top: 6,
                                left: 6,
                                child: Icon(sel ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                    color: sel ? RM.blue : Colors.white70, size: 22),
                              ),
                          ]),
                        );
                      },
                    ),
            );
  }
}

class _Viewer extends StatefulWidget {
  final List<Item> items;
  final int initial;
  final Jellyfin api;
  final String token;
  final Future<bool> Function(Item) onDelete;
  const _Viewer({required this.items, required this.initial, required this.api, required this.token, required this.onDelete});
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late final _pc = PageController(initialPage: widget.initial);
  late int _i = widget.initial;
  bool _chrome = true;

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const Scaffold(backgroundColor: Colors.black);
    final it = widget.items[_i.clamp(0, widget.items.length - 1)];
    final d = it.dateCreated;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _chrome
          ? AppBar(
              backgroundColor: Colors.black38,
              title: Text(d == null ? '' : '${d.day}/${d.month}/${d.year}', style: const TextStyle(fontSize: 17)),
              actions: [
                IconButton(
                  icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFFF8A8A)),
                  onPressed: () async {
                    if (await widget.onDelete(it)) {
                      if (!mounted) return;
                      if (widget.items.isEmpty) {
                        Navigator.of(context).pop();
                      } else {
                        setState(() => _i = _i.clamp(0, widget.items.length - 1));
                      }
                    }
                  },
                ),
              ],
            )
          : null,
      body: PageView.builder(
        controller: _pc,
        itemCount: widget.items.length,
        onPageChanged: (i) => setState(() => _i = i),
        itemBuilder: (_, i) {
          final p = widget.items[i];
          final img = Image.network(
            widget.api.photoUrl(p.id, tok: widget.token, tag: p.primaryTag, maxWidth: 2400),
            fit: BoxFit.contain,
            loadingBuilder: (_, child, prog) => prog == null ? child : const Center(child: CircularProgressIndicator()),
            errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white38, size: 48)),
          );
          return GestureDetector(
            onTap: () => setState(() => _chrome = !_chrome),
            child: p.isVideo
                ? Stack(fit: StackFit.expand, children: [
                    img,
                    Center(
                      child: IconButton(
                        iconSize: 72,
                        icon: const Icon(Icons.play_circle_fill_rounded, color: Colors.white),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => PlayerPage(item: p, token: widget.token, reportProgress: false))),
                      ),
                    ),
                  ])
                : InteractiveViewer(maxScale: 5, child: Center(child: img)),
          );
        },
      ),
    );
  }
}

// =====================================================================
// RESPALDO DE LA CÁMARA
// =====================================================================
String _fmtDate(DateTime d) {
  const m = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  final h = d.hour.toString().padLeft(2, '0'), mi = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${m[d.month - 1]} ${d.year}, $h:$mi';
}

/// Barra de progreso arriba de la galería mientras se respalda.
class _BackupBanner extends StatelessWidget {
  const _BackupBanner();
  @override
  Widget build(BuildContext context) {
    final b = context.watch<Backup>();
    if (!b.running) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: RM.card, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        const Icon(Icons.cloud_upload_rounded, color: RM.blue, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b.total == 0 ? 'Buscando fotos nuevas…' : 'Respaldando ${b.done + b.failed + 1 > b.total ? b.total : b.done + b.failed + 1} de ${b.total}',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: b.total == 0 ? null : (b.done + b.failed) / b.total,
              minHeight: 4,
              borderRadius: BorderRadius.circular(4),
            ),
          ]),
        ),
        IconButton(onPressed: b.cancel, icon: const Icon(Icons.close_rounded, size: 20), tooltip: 'Detener'),
      ]),
    );
  }
}

/// Primera vez: desde cuándo respaldar.
class _BackupSetup extends StatelessWidget {
  const _BackupSetup();
  @override
  Widget build(BuildContext context) {
    final b = context.read<Backup>();
    Future<void> pick(DateTime d) async {
      if (!await b.askPermission()) {
        if (context.mounted) toast(context, 'RM Movies necesita permiso para ver tus fotos.');
        return;
      }
      await b.setSince(d);
      if (context.mounted) Navigator.pop(context, true);
    }

    final now = DateTime.now();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Respaldar cámara', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          const Text(
            'Las fotos y videos de tu cámara se suben a tu servidor, a "Desde el telefono". '
            'Cada vez que entres a Fotos se suben solas las nuevas.\n\n¿Desde cuándo?',
            style: TextStyle(color: Colors.white70, height: 1.4),
          ),
          const SizedBox(height: 16),
          GradientButton(
            icon: Icons.today_rounded,
            onPressed: () => pick(DateTime(now.year, now.month, now.day)),
            child: const Text('Desde hoy'),
          ),
          const SizedBox(height: 6),
          const Text('Recomendado: lo anterior ya está en tu servidor (carpeta "camara").',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: now.subtract(const Duration(days: 7)),
                firstDate: DateTime(2000),
                lastDate: now,
                helpText: 'Respaldar fotos tomadas desde',
              );
              if (d != null) await pick(d);
            },
            icon: const Icon(Icons.event_rounded),
            label: const Text('Escoger una fecha'),
          ),
        ]),
      ),
    );
  }
}

/// Estado del respaldo: cuántas faltan, respaldar ahora, solo Wi-Fi.
class _BackupSheet extends StatefulWidget {
  final VoidCallback onDone;
  const _BackupSheet({required this.onDone});
  @override
  State<_BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends State<_BackupSheet> {
  int? _pending;

  @override
  void initState() {
    super.initState();
    _count();
  }

  Future<void> _count() async {
    final n = await context.read<Backup>().pendingCount();
    if (mounted) setState(() => _pending = n);
  }

  @override
  Widget build(BuildContext context) {
    final b = context.watch<Backup>();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Respaldar cámara', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: RM.card, borderRadius: BorderRadius.circular(16)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                b.running
                    ? 'Respaldando… ${b.done} de ${b.total}'
                    : _pending == null
                        ? 'Buscando fotos nuevas…'
                        : _pending == 0
                            ? 'Todo está respaldado ✓'
                            : '$_pending foto${_pending == 1 ? '' : 's'}/video${_pending == 1 ? '' : 's'} por respaldar',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text('Respaldado hasta: ${b.since == null ? '-' : _fmtDate(b.since!)}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
              if (b.lastRun != null)
                Text('Última vez: ${_fmtDate(b.lastRun!)}', style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
              if (b.message != null && !b.running)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(b.message!, style: const TextStyle(color: RM.pink, fontSize: 13)),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Solo con Wi-Fi'),
            subtitle: const Text('Para no gastar datos con videos', style: TextStyle(color: Colors.white54)),
            value: b.wifiOnly,
            onChanged: b.setWifiOnly,
          ),
          const SizedBox(height: 8),
          if (b.running)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              onPressed: b.cancel,
              icon: const Icon(Icons.stop_rounded),
              label: const Text('Detener'),
            )
          else
            GradientButton(
              icon: Icons.cloud_upload_rounded,
              onPressed: () async {
                await b.run();
                widget.onDone();
                _count();
              },
              child: const Text('Respaldar ahora'),
            ),
          TextButton(
            onPressed: () async {
              await showModalBottomSheet<bool>(context: context, builder: (_) => const _BackupSetup());
              _count();
            },
            child: const Text('Cambiar desde cuándo'),
          ),
        ]),
      ),
    );
  }
}
