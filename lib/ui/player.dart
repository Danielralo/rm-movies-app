import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import '../platform.dart';
import '../state/downloads.dart';
import '../state/orientation.dart';
import '../state/session.dart';
import 'cast.dart';
import 'widgets.dart';

/// Reproductor de películas, episodios y videos de la galería.
/// [token] permite reproducir con el token temporal de la sección de fotos.
class PlayerPage extends StatefulWidget {
  final Item item;
  final bool fromStart;
  final String? token;
  final bool reportProgress;
  /// Si viene, se reproduce el archivo descargado en el teléfono (sin internet).
  final Download? offline;
  const PlayerPage(
      {super.key, required this.item, this.fromStart = false, this.token, this.reportProgress = true, this.offline});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player = Player(configuration: const PlayerConfiguration(title: 'RM Movies'));
  late final VideoController _vc = VideoController(_player);
  late Jellyfin _api;
  MediaSource? _source;
  String _ps = '';
  Timer? _timer;
  String? _error;
  Item? _next;
  bool _ended = false;
  final _subs = <StreamSubscription>[];
  late final Session _session = context.read<Session>();
  late Downloads _downloads;
  /// Duración de la intro de esta serie (segundos), guardada en el servidor.
  int? _intro;
  /// Intro detectada sola por el servidor (segundos dentro de este capítulo).
  double? _introStart, _introEnd;
  static const _screen = MethodChannel('rm/screen');
  double? _bright0, _vol0; // brillo y volumen al abrir, para los gestos
  bool _screenRead = false; // los controles leen esos valores una sola vez
  bool get _autoIntro => _introStart != null && _introEnd != null;
  /// Segundo donde empiezan los créditos finales (para "Siguiente capítulo").
  double? _credits;
  bool _creditsDismissed = false;
  static const _nextCountdown = 10.0;

  /// Laptop: la ventana en pantalla completa (se pone sola al abrir un video).
  bool _fullscreen = false;
  double _volBeforeMute = 100;

  /// Candado de orientación: la pantalla se queda fija del lado en que está.
  bool _locked = false;
  int _lockTry = 0; // para no quedarse esperando si nunca gira

  /// Temporizador para dormir: a qué hora se apaga, o "al terminar este capítulo".
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  bool _sleepEndOfEp = false;
  bool get _sleepOn => _sleepAt != null || _sleepEndOfEp;

  /// Nombre del siguiente capítulo, si hay (en línea o descargado).
  String? get _nextName {
    final o = _off;
    if (o != null) return _downloads.nextEpisode(o.id)?.title;
    return _next?.name;
  }
  static const _introWindow = Duration(minutes: 12); // el botón solo aparece al inicio del capítulo

  Item get it => widget.item;
  Download? get _off => widget.offline;

  /// Subtítulos externos (.srt): del servidor o, sin internet, los guardados.
  List<({String uri, String? title, String? lang})> get _externalSubs {
    final o = _off;
    if (o != null) {
      return [for (final x in o.subs) (uri: Uri.file(x['path']!).toString(), title: x['title'], lang: x['lang'])];
    }
    final src = _source;
    if (src == null) return [];
    return [
      for (final x in src.streams.where((x) => x.type == 'Subtitle' && x.isExternal))
        (uri: _api.subtitleUrl(it.id, src.id, x.index, x.codec ?? 'srt'), title: x.title, lang: x.language),
    ];
  }

  Future<void> _startOffline(Download o) async {
    final start = widget.fromStart ? 0 : (o.positionMs - 3000).clamp(0, 1 << 31);
    await _player.open(Media(Uri.file(o.file).toString(), start: Duration(milliseconds: start)));
    _subs.add(_player.stream.tracks.listen((_) => _pickDefaultSubtitle()));
    _subs.add(_player.stream.completed.listen((done) {
      if (done) _onEnded();
    }));
    // guarda dónde vas cada 10 s
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      _downloads.savePosition(o.id, _player.state.position.inMilliseconds);
    });
    if (o.introStart != null && o.introEnd != null && mounted) {
      setState(() {
        _introStart = o.introStart;
        _introEnd = o.introEnd;
      });
    }
    if (o.credits != null && mounted) setState(() => _credits = o.credits);
  }
  int get _ticks => _player.state.position.inMicroseconds * 10;

  @override
  void initState() {
    super.initState();
    if (isDesktop) {
      _setFullscreen(true); // en la laptop: como en el cine, a toda la pantalla
    } else {
      SystemChrome.setPreferredOrientations(Orient.landscape);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      Orient.playerLocked().then((v) {
        if (v && mounted) _lockOrientation(quiet: true);
      });
    }
    WakelockPlus.enable().catchError((_) {});
    _api = apiOf(context);
    _downloads = context.read<Downloads>(); // en dispose ya no hay context
    _start();
    _loadScreen();
  }

  Future<void> _start() async {
    if (_off != null) {
      try {
        await _startOffline(_off!);
      } catch (e) {
        if (mounted) setState(() => _error = '$e');
      }
      return;
    }
    try {
      final info = await _api.playbackInfo(it.id);
      if (info.sources.isEmpty) throw ApiError('Este archivo no se puede reproducir.');
      _source = info.sources.first;
      _ps = info.playSessionId;
      final startAt = widget.fromStart || it.positionTicks <= 0
          ? Duration.zero
          : Duration(microseconds: it.positionTicks ~/ 10) - const Duration(seconds: 3);
      await _player.open(Media(
        _api.streamUrl(it.id, _source!.id, tok: widget.token),
        start: startAt.isNegative ? Duration.zero : startAt,
      ));
      _subs.add(_player.stream.tracks.listen((_) => _pickDefaultSubtitle()));
      _subs.add(_player.stream.completed.listen((done) {
        if (done) _onEnded();
      }));
      if (widget.reportProgress) {
        _api.reportStart(it.id, _source!.id, startAt.inMicroseconds * 10, _ps);
        _timer = Timer.periodic(const Duration(seconds: 10), (_) {
          _api.reportProgress(it.id, _source!.id, _ticks, _ps, !_player.state.playing);
        });
      }
      if (it.isEpisode && it.seriesId != null) {
        _loadIntro();
        _api.episodes(it.seriesId!, startItemId: it.id, limit: 2).then((eps) {
          if (eps.length > 1 && eps.first.id == it.id && mounted) _next = eps[1];
        }).catchError((_) {});
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Uri get _introUrl => _session.toolsBase.replace(path: '/intro');
  Map<String, String> get _hdr => {'X-Emby-Token': _api.token ?? '', 'Content-Type': 'application/json'};

  Future<void> _loadIntro() async {
    try {
      final path = it.path ?? (await _api.item(it.id)).path ?? '';
      final r = await http
          .get(_introUrl.replace(queryParameters: {'series': it.seriesId!, 'path': path}), headers: _hdr)
          .timeout(const Duration(seconds: 6));
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        final v = j['seconds'];
        if (v is num) _intro = v.toInt();
        final a = j['start'], b = j['end'];
        if (a is num && b is num && b > a) {
          _introStart = a.toDouble();
          _introEnd = b.toDouble();
        }
        final cr = j['credits'];
        if (cr is num) _credits = cr.toDouble();
      });
    } catch (_) {}
  }

  /// Salta la intro. Si todavía no se sabe cuánto dura, lo pregunta una vez
  /// (queda guardado en el servidor para todos los capítulos y usuarios).
  Future<void> _skipIntro({bool ask = false}) async {
    if (_autoIntro && !ask) {
      _player.seek(Duration(milliseconds: (_introEnd! * 1000).round()));
      return;
    }
    var secs = _intro;
    if (secs == null || ask) {
      secs = await _askIntro();
      if (secs == null) return;
      setState(() => _intro = secs == 0 ? null : secs);
      http.post(_introUrl, headers: _hdr, body: jsonEncode({'series': it.seriesId, 'seconds': secs})).catchError(
          (_) => http.Response('', 500));
      if (secs == 0) return;
    }
    _player.seek(_player.state.position + Duration(seconds: secs));
  }

  Future<int?> _askIntro() async {
    String fmt(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
    return showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('¿Cuánto dura la intro de ${it.seriesName ?? 'esta serie'}?',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text('Se guarda para todos los capítulos. Toca "Saltar intro" cuando empiece.',
                style: TextStyle(color: Colors.white54)),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final v in [30, 45, 60, 75, 90, 105, 120, 150])
                ChoiceChip(
                  label: Text(fmt(v)),
                  selected: _intro == v,
                  showCheckmark: false,
                  onSelected: (_) => Navigator.pop(c, v),
                ),
              if (_intro != null)
                ActionChip(label: const Text('Quitar'), onPressed: () => Navigator.pop(c, 0)),
            ]),
          ]),
        ),
      ),
    );
  }

  Future<void> _loadScreen() async {
    // en la laptop no hay brillo por gesto; el volumen es el del reproductor
    if (isDesktop) {
      _screenRead = true;
      return;
    }
    try {
      final b = await _screen.invokeMethod<double>('getBrightness');
      final v = await _screen.invokeMethod<double>('getVolume');
      _bright0 = b;
      _vol0 = v;
    } catch (_) {}
    if (mounted) setState(() => _screenRead = true);
  }

  bool _langPicked = false;

  /// Español primero: si hay audio en español lo usa; si no, pone subtítulos
  /// en español (del video o un .srt externo). Se hace una sola vez al abrir.
  void _pickDefaultSubtitle() {
    if (_langPicked || (_source == null && _off == null)) return;
    final t = _player.state.tracks;
    final audio = t.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
    if (audio.isEmpty && t.video.where((v) => v.id != 'auto' && v.id != 'no').isEmpty) return; // aún no carga
    _langPicked = true;

    // videos de familia (o caseros): nunca subtítulos
    if (it.isHomeVideo) {
      _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }

    // 1) audio en español
    final esAudio = audio.where((a) => isSpanish(a.language, a.title)).toList();
    final spanishAudio = esAudio.isNotEmpty;
    if (spanishAudio && !isSpanish(_player.state.track.audio.language, _player.state.track.audio.title)) {
      _player.setAudioTrack(esAudio.first);
    }

    final subs = t.subtitle.where((x) => x.id != 'auto' && x.id != 'no').toList();
    bool forced(SubtitleTrack x) => (x.title ?? '').toLowerCase().contains('forz') || (x.title ?? '').toLowerCase().contains('forced');
    if (spanishAudio) {
      // con doblaje: solo subtítulos "forzados" en español (letreros), si existen
      final f = subs.where((x) => isSpanish(x.language, x.title) && forced(x)).toList();
      // si no, ninguno (aunque el video traiga uno en español marcado por defecto)
      _player.setSubtitleTrack(f.isNotEmpty ? f.first : SubtitleTrack.no());
      return;
    }

    // 2) sin doblaje: subtítulos completos en español
    final esSubs = subs.where((x) => isSpanish(x.language, x.title)).toList()
      ..sort((a, b) => (forced(a) ? 1 : 0) - (forced(b) ? 1 : 0));
    if (esSubs.isNotEmpty) {
      _player.setSubtitleTrack(esSubs.first);
      return;
    }
    final ext = _externalSubs.where((x) => isSpanish(x.lang, x.title)).toList();
    if (ext.isNotEmpty) {
      final e = ext.first;
      _player.setSubtitleTrack(SubtitleTrack.uri(e.uri, title: e.title ?? 'Español', language: e.lang ?? 'spa'));
    }
  }

  void _onEnded() {
    if (_ended) return;
    if (_sleepEndOfEp) {
      _sleepNow();
      return;
    }
    _ended = true;
    final o = _off;
    if (o != null) {
      final dl = _downloads;
      dl.savePosition(o.id, 0);
      final n = dl.nextEpisode(o.id);
      if (n != null && mounted) {
        Navigator.of(context).pushReplacement(PageRouteBuilder(
          pageBuilder: (_, _, _) => PlayerPage(item: n.toItem(), offline: n, fromStart: true),
          transitionDuration: Duration.zero,
        ));
      } else if (mounted) {
        Navigator.of(context).maybePop();
      }
      return;
    }
    if (widget.reportProgress && _source != null) {
      _api.reportStop(it.id, _source!.id, it.runTimeTicks > 0 ? it.runTimeTicks : _ticks, _ps);
    }
    if (_next != null && mounted) {
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (_, _, _) => PlayerPage(item: _next!),
        transitionDuration: Duration.zero,
      ));
    } else if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sleepTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (!_ended && widget.reportProgress && _source != null) {
      _api.reportStop(it.id, _source!.id, _ticks, _ps);
    }
    if (!_ended && _off != null) {
      _downloads.savePosition(_off!.id, _player.state.position.inMilliseconds);
    }
    _player.dispose();
    WakelockPlus.disable().catchError((_) {});
    if (isDesktop) {
      if (_fullscreen) defaultExitNativeFullscreen(); // la ventana regresa a su tamaño
    } else {
      _screen.invokeMethod('setBrightness', -1.0).catchError((_) => null); // regresa el brillo normal
      Orient.applyApp(); // el resto de la app: libre o en vertical, según el ajuste
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  /// Laptop: pone o quita la ventana en pantalla completa.
  Future<void> _setFullscreen(bool on) async {
    if (on) {
      await defaultEnterNativeFullscreen();
    } else {
      await defaultExitNativeFullscreen();
    }
    if (mounted) setState(() => _fullscreen = on);
  }

  void _seekBy(int seconds) {
    final d = _player.state.duration;
    var to = _player.state.position + Duration(seconds: seconds);
    if (to.isNegative) to = Duration.zero;
    if (d > Duration.zero && to > d) to = d;
    _player.seek(to);
  }

  void _setVolume(double v) => _player.setVolume(v.clamp(0.0, 100.0));

  void _toggleMute() {
    final v = _player.state.volume;
    if (v > 0) {
      _volBeforeMute = v;
      _setVolume(0);
    } else {
      _setVolume(_volBeforeMute <= 0 ? 100 : _volBeforeMute);
    }
  }

  /// Pasa al siguiente capítulo (botón o tecla N).
  void _goNext() {
    if (_off != null) {
      if (_nextName != null) _onEnded();
      return;
    }
    if (_next == null) return;
    _ended = true;
    if (_source != null) _api.reportStop(it.id, _source!.id, _ticks, _ps);
    Navigator.of(context).pushReplacement(
        PageRouteBuilder(pageBuilder: (_, _, _) => PlayerPage(item: _next!), transitionDuration: Duration.zero));
  }

  /// Atajos de teclado del reproductor en la laptop.
  Map<ShortcutActivator, VoidCallback> get _keys => {
        const SingleActivator(LogicalKeyboardKey.space): _player.playOrPause,
        const SingleActivator(LogicalKeyboardKey.keyK): _player.playOrPause,
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause): _player.playOrPause,
        const SingleActivator(LogicalKeyboardKey.mediaPlay): _player.play,
        const SingleActivator(LogicalKeyboardKey.mediaPause): _player.pause,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-10),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(10),
        const SingleActivator(LogicalKeyboardKey.keyJ): () => _seekBy(-10),
        const SingleActivator(LogicalKeyboardKey.keyL): () => _seekBy(30),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _setVolume(_player.state.volume + 5),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _setVolume(_player.state.volume - 5),
        const SingleActivator(LogicalKeyboardKey.keyM): _toggleMute,
        const SingleActivator(LogicalKeyboardKey.keyF): () => _setFullscreen(!_fullscreen),
        const SingleActivator(LogicalKeyboardKey.f11): () => _setFullscreen(!_fullscreen),
        const SingleActivator(LogicalKeyboardKey.keyS): _tracks,
        const SingleActivator(LogicalKeyboardKey.keyN): _goNext,
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext): _goNext,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_fullscreen) {
            _setFullscreen(false);
          } else {
            Navigator.of(context).maybePop();
          }
        },
      };

  /// Deja la pantalla fija del lado horizontal en que está el teléfono ahora.
  /// Si todavía no termina de girar (al abrir el reproductor desde vertical),
  /// vuelve a intentar un momento después.
  Future<void> _lockOrientation({bool quiet = false}) async {
    final side = await Orient.currentLandscape();
    if (!mounted) return;
    if (side == null) {
      if (_lockTry++ < 6) {
        setState(() => _locked = true); // el candado ya se ve puesto
        Future.delayed(const Duration(milliseconds: 500), () {
          if (mounted && _locked) _lockOrientation(quiet: quiet);
        });
      } else {
        setState(() => _locked = false); // nunca giró a horizontal: lo dejamos libre
      }
      return;
    }
    _lockTry = 0;
    await SystemChrome.setPreferredOrientations([side]);
    if (!mounted) return;
    setState(() => _locked = true);
    if (!quiet) toast(context, 'Pantalla bloqueada: ya no gira');
  }

  Future<void> _toggleLock() async {
    if (_locked) {
      _lockTry = 0;
      setState(() => _locked = false);
      await SystemChrome.setPreferredOrientations(Orient.landscape);
      Orient.setPlayerLocked(false);
      if (mounted) toast(context, 'Pantalla libre: gira con el teléfono');
    } else {
      _lockTry = 0;
      Orient.setPlayerLocked(true);
      await _lockOrientation();
    }
  }

  Future<void> _tracks() async {
    final t = _player.state.tracks;
    final cur = _player.state.track;
    final audio = t.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
    final subs = t.subtitle.where((s) => s.id != 'auto').toList();
    final ext = _externalSubs;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (_, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
          const _H('Audio'),
          for (final a in audio)
            _Opt(_label(a.title, a.language, a.id), cur.audio == a, () {
              _player.setAudioTrack(a);
              Navigator.pop(c);
            }),
          const _H('Subtítulos'),
          for (final s in subs)
            _Opt(s.id == 'no' ? 'Sin subtítulos' : _label(s.title, s.language, s.id), cur.subtitle == s, () {
              _player.setSubtitleTrack(s);
              Navigator.pop(c);
            }),
          for (final (i, s) in ext.indexed)
            _Opt('${_label(s.title, s.lang, '${i + 1}')} (externo)', cur.subtitle.title == s.title && s.title != null, () {
              _player.setSubtitleTrack(SubtitleTrack.uri(s.uri, title: s.title, language: s.lang));
              Navigator.pop(c);
            }),
          if (_off == null && widget.token == null && _session.isOwner && !it.isHomeVideo)
            ListTile(
              dense: true,
              leading: const Icon(Icons.travel_explore_rounded, color: RM.blue),
              title: const Text('Buscar subtítulos en español', style: TextStyle(color: RM.blue)),
              onTap: () {
                Navigator.pop(c);
                _searchSubs();
              },
            ),
          const _H('Velocidad'),
          Wrap(spacing: 8, children: [
            for (final r in [0.75, 1.0, 1.25, 1.5, 2.0])
              ChoiceChip(
                label: Text('${r}x'),
                selected: _player.state.rate == r,
                showCheckmark: false,
                onSelected: (_) {
                  _player.setRate(r);
                  Navigator.pop(c);
                },
              ),
          ]),
        ]),
      ),
    );
  }

  /// Busca subtítulos en español en internet, el dueño elige uno y el servidor
  /// lo guarda junto al video (después ya aparece para todos y en descargas).
  Future<void> _searchSubs() async {
    final wasPlaying = _player.state.playing;
    final chosen = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (_, sc) => FutureBuilder(
          future: _api.searchSubtitles(it.id),
          builder: (_, snap) {
            if (snap.hasError) {
              return Center(child: Text('No se pudo buscar: ${snap.error}', textAlign: TextAlign.center));
            }
            if (!snap.hasData) {
              return const Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text('Buscando en Open Subtitles…', style: TextStyle(color: Colors.white60)),
                ]),
              );
            }
            final list = snap.data!;
            return ListView(controller: sc, padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
              _H(list.isEmpty ? 'No se encontraron subtítulos en español' : 'Subtítulos en español (${list.length})'),
              if (list.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('✓ verde = hecho para este mismo archivo (queda sincronizado).',
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                ),
              for (final x in list.take(30))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(x['IsHashMatch'] == true ? Icons.verified_rounded : Icons.subtitles_outlined,
                      color: x['IsHashMatch'] == true ? RM.blue : Colors.white54),
                  title: Text('${x['Name'] ?? 'Subtítulo'}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${x['DownloadCount'] ?? 0} descargas · ${x['Format'] ?? 'srt'}',
                      style: const TextStyle(color: Colors.white54)),
                  onTap: () => Navigator.pop(c, x),
                ),
            ]);
          },
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    toast(context, 'Bajando subtítulo…');
    try {
      final before = _externalSubs.map((e) => e.uri).toSet();
      await _api.downloadSubtitle(it.id, '${chosen['Id']}');
      // el servidor tarda un momento en registrar el archivo nuevo
      for (var i = 0; i < 8 && mounted; i++) {
        await Future.delayed(const Duration(seconds: 2));
        final info = await _api.playbackInfo(it.id);
        if (info.sources.isEmpty) continue;
        final src = info.sources.firstWhere((s) => s.id == _source?.id, orElse: () => info.sources.first);
        final fresh = [
          for (final x in src.streams.where((x) => x.type == 'Subtitle' && x.isExternal))
            (uri: _api.subtitleUrl(it.id, src.id, x.index, x.codec ?? 'srt'), x: x),
        ].where((e) => !before.contains(e.uri)).toList();
        if (fresh.isEmpty) continue;
        _source = src;
        final n = fresh.firstWhere((e) => isSpanish(e.x.language, e.x.title), orElse: () => fresh.first);
        await _player.setSubtitleTrack(
            SubtitleTrack.uri(n.uri, title: n.x.title ?? 'Español', language: n.x.language ?? 'spa'));
        if (mounted) toast(context, 'Listo: subtítulos en español puestos');
        if (wasPlaying) _player.play();
        return;
      }
      if (mounted) toast(context, 'Se bajó, pero tarda en aparecer. Ábrelo de nuevo en un momento.');
    } catch (e) {
      if (mounted) toast(context, 'No se pudo bajar: $e');
    }
  }

  /// Pausa, guarda dónde ibas y cierra el reproductor.
  void _sleepNow() {
    _sleepTimer?.cancel();
    _sleepAt = null;
    _sleepEndOfEp = false;
    _player.pause();
    if (mounted) Navigator.of(context).maybePop();
  }

  void _setSleep(Duration? d, {bool endOfEp = false}) {
    _sleepTimer?.cancel();
    setState(() {
      _sleepAt = d == null ? null : DateTime.now().add(d);
      _sleepEndOfEp = endOfEp;
    });
    if (d != null) _sleepTimer = Timer(d, _sleepNow);
  }

  Future<void> _sleepMenu() async {
    String left() {
      final m = _sleepAt!.difference(DateTime.now()).inMinutes + 1;
      return 'Se apaga en $m min';
    }

    await showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const _H('Temporizador para dormir'),
            if (_sleepOn)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: Text(_sleepEndOfEp ? 'Se apaga al terminar este capítulo' : left(),
                    style: const TextStyle(color: RM.blue)),
              ),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in [15, 30, 45, 60, 90])
                ActionChip(
                  label: Text('$m min'),
                  onPressed: () {
                    _setSleep(Duration(minutes: m));
                    Navigator.pop(c);
                  },
                ),
              if (it.isEpisode || it.isMovie)
                ActionChip(
                  avatar: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(it.isEpisode ? 'Al terminar este capítulo' : 'Al terminar la película'),
                  onPressed: () {
                    _setSleep(null, endOfEp: true);
                    Navigator.pop(c);
                  },
                ),
              if (_sleepOn)
                ActionChip(
                  avatar: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('Quitar'),
                  onPressed: () {
                    _setSleep(null);
                    Navigator.pop(c);
                  },
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  /// Manda lo que se está viendo a la TV, desde el mismo minuto.
  Future<void> _castNow() async {
    if (widget.token != null) return; // las fotos privadas no se mandan a otras pantallas
    await _player.pause();
    if (!mounted) return;
    final nav = Navigator.of(context);
    final sent = await showCastSheet(context, it, startTicks: _ticks);
    if (sent && mounted) {
      // cierra este reproductor y deja el control remoto encima
      _ended = true;
      if (_source != null) _api.reportStop(it.id, _source!.id, _ticks, _ps);
      final me = ModalRoute.of(context);
      if (me != null) nav.removeRoute(me);
    } else if (mounted) {
      _player.play();
    }
  }

  /// Botón de la barra del reproductor, con el estilo del teléfono o de la laptop.
  Widget _btn(Widget icon, VoidCallback onPressed) => isDesktop
      ? MaterialDesktopCustomButton(icon: icon, onPressed: onPressed)
      : MaterialCustomButton(icon: icon, onPressed: onPressed);

  String _label(String? title, String? lang, String id) {
    final name = (title == null || title.isEmpty) && (lang == null || lang.isEmpty) ? null : langName(lang, title);
    final parts = [
      if (name != null && name != 'Sin etiqueta') name,
      if (title != null && title.isNotEmpty && title != name) title,
    ];
    return parts.isEmpty ? 'Pista $id' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final title = it.isEpisode ? '${it.seriesName ?? ''} · ${it.episodeLabel}' : it.name;
    final sub = it.isEpisode ? it.name : (it.year?.toString() ?? '');
    // Botones de arriba (iguales en el teléfono y en la laptop).
    final topBar = <Widget>[
      _btn(const Icon(Icons.arrow_back_rounded), () => Navigator.of(context).maybePop()),
      const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
          if (sub.isNotEmpty)
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
        ]),
      ),
      if (widget.token == null && _off == null) _btn(const Icon(Icons.cast_rounded), _castNow),
      // el candado de giro solo tiene sentido en el teléfono
      if (!isDesktop)
        _btn(
          Icon(_locked ? Icons.screen_lock_rotation_rounded : Icons.screen_rotation_rounded,
              color: _locked ? RM.blue : null),
          _toggleLock,
        ),
      _btn(Icon(_sleepOn ? Icons.bedtime_rounded : Icons.bedtime_outlined, color: _sleepOn ? RM.blue : null),
          _sleepMenu),
      _btn(const Icon(Icons.subtitles_outlined), _tracks),
    ];
    // "Saltar intro" a mano (mantén presionado para cambiar cuánto dura)
    final introButton = it.isEpisode && it.seriesId != null
        ? StreamBuilder<Duration>(
            stream: _player.stream.position,
            builder: (_, snap) {
              final pos = snap.data ?? Duration.zero;
              if (_autoIntro || pos > _introWindow) return const SizedBox();
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onLongPress: () => _skipIntro(ask: true),
                  onSecondaryTap: () => _skipIntro(ask: true), // clic derecho en la laptop
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _skipIntro,
                    icon: const Icon(Icons.fast_forward_rounded, size: 20),
                    label: const Text('Saltar intro', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              );
            },
          )
        : null;

    final Widget video;
    if (isDesktop) {
      final desk = MaterialDesktopVideoControlsThemeData(
        seekBarPositionColor: RM.blue,
        seekBarThumbColor: RM.pink,
        seekBarBufferColor: Colors.white30,
        seekBarColor: Colors.white12,
        seekBarHoverColor: Colors.white24,
        seekBarThumbSize: 14,
        volumeBarActiveColor: RM.blue,
        volumeBarThumbColor: RM.pink,
        playAndPauseOnTap: true, // clic en el video = pausa
        toggleFullscreenOnDoublePress: false, // la pantalla completa la maneja la ventana (F)
        hideMouseOnControlsRemoval: true,
        keyboardShortcuts: _keys,
        seekBarMargin: const EdgeInsets.fromLTRB(24, 0, 24, 6),
        topButtonBarMargin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        topButtonBar: topBar,
        bottomButtonBar: [
          const MaterialDesktopPlayOrPauseButton(),
          MaterialDesktopCustomButton(icon: const Icon(Icons.replay_10_rounded), onPressed: () => _seekBy(-10)),
          MaterialDesktopCustomButton(icon: const Icon(Icons.forward_30_rounded), onPressed: () => _seekBy(30)),
          if (it.isEpisode) MaterialDesktopCustomButton(icon: const Icon(Icons.skip_next_rounded), onPressed: _goNext),
          const MaterialDesktopVolumeButton(),
          const MaterialDesktopPositionIndicator(),
          const Spacer(),
          ?introButton,
          MaterialDesktopCustomButton(
            icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
            onPressed: () => _setFullscreen(!_fullscreen),
          ),
        ],
      );
      video = MaterialDesktopVideoControlsTheme(
        normal: desk,
        fullscreen: desk,
        child: Video(controller: _vc, controls: MaterialDesktopVideoControls, fill: Colors.black),
      );
    } else {
      final theme = MaterialVideoControlsThemeData(
        seekBarPositionColor: RM.blue,
        seekBarThumbColor: RM.pink,
        seekBarBufferColor: Colors.white30,
        seekBarColor: Colors.white12,
        seekBarThumbSize: 14,
        seekOnDoubleTap: true,
        // desliza arriba/abajo: lado izquierdo = brillo, lado derecho = volumen
        volumeGesture: _vol0 != null,
        brightnessGesture: _bright0 != null,
        initialBrightness: _bright0,
        initialVolume: _vol0,
        verticalGestureSensitivity: 260,
        onBrightnessChanged: (v) => _screen.invokeMethod('setBrightness', v),
        onVolumeChanged: (v) => _screen.invokeMethod('setVolume', v),
        speedUpOnLongPress: true,
        seekBarMargin: const EdgeInsets.fromLTRB(24, 0, 24, 18),
        bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 26),
        topButtonBarMargin: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        topButtonBar: topBar,
        primaryButtonBar: [
          MaterialCustomButton(
            iconSize: 36,
            icon: const Icon(Icons.replay_10_rounded),
            onPressed: () => _player.seek(_player.state.position - const Duration(seconds: 10)),
          ),
          const SizedBox(width: 40),
          const MaterialPlayOrPauseButton(iconSize: 56),
          const SizedBox(width: 40),
          MaterialCustomButton(
            iconSize: 36,
            icon: const Icon(Icons.forward_30_rounded),
            onPressed: () => _player.seek(_player.state.position + const Duration(seconds: 30)),
          ),
        ],
        bottomButtonBar: [
          const MaterialPositionIndicator(),
          const Spacer(),
          ?introButton,
          if (it.isEpisode) MaterialCustomButton(icon: const Icon(Icons.skip_next_rounded), onPressed: _goNext),
        ],
      );
      video = MaterialVideoControlsTheme(
        normal: theme,
        fullscreen: theme,
        child: Video(controller: _vc, controls: MaterialVideoControls, fill: Colors.black),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: !_screenRead
          ? const SizedBox.expand()
          : _error != null
          ? Stack(children: [
              Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.error_outline_rounded, color: Colors.white54, size: 48),
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.white70)),
                ]),
              ),
              SafeArea(child: BackButton(onPressed: () => Navigator.of(context).maybePop())),
            ])
          : Stack(children: [
              video,
              // Botón que aparece solo mientras suena la intro (detectada por el servidor).
              if (_autoIntro)
                Positioned(
                  right: 28,
                  bottom: 96,
                  child: StreamBuilder<Duration>(
                    stream: _player.stream.position,
                    builder: (_, snap) {
                      final t = (snap.data ?? Duration.zero).inMilliseconds / 1000;
                      final show = t >= _introStart! - 0.5 && t < _introEnd! - 1.5;
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: !show
                            ? const SizedBox.shrink()
                            : FilledButton.icon(
                                key: const ValueKey('skip'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Colors.black,
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: _skipIntro,
                                icon: const Icon(Icons.fast_forward_rounded),
                                label: const Text('Saltar intro',
                                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                              ),
                      );
                    },
                  ),
                ),
              // Al empezar los créditos: "Siguiente capítulo" con cuenta regresiva.
              if (_credits != null)
                Positioned(
                  right: 28,
                  bottom: 96,
                  child: StreamBuilder<Duration>(
                    stream: _player.stream.position,
                    builder: (_, snap) {
                      final t = (snap.data ?? Duration.zero).inMilliseconds / 1000;
                      final name = _nextName;
                      final show = !_creditsDismissed && !_ended && !_sleepEndOfEp && name != null && t >= _credits!;
                      final left = _nextCountdown - (t - (_credits ?? 0));
                      if (show && left <= 0) {
                        WidgetsBinding.instance.addPostFrameCallback((_) => _onEnded());
                      }
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: !show
                            ? const SizedBox.shrink()
                            : _NextCard(
                                key: const ValueKey('next'),
                                name: name,
                                left: left.clamp(0, _nextCountdown),
                                total: _nextCountdown,
                                onNext: _onEnded,
                                onStay: () => setState(() => _creditsDismissed = true),
                              ),
                      );
                    },
                  ),
                ),
            ]),
    );
  }
}

class _NextCard extends StatelessWidget {
  final String name;
  final double left, total;
  final VoidCallback onNext, onStay;
  const _NextCard(
      {super.key, required this.name, required this.left, required this.total, required this.onNext, required this.onStay});
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 300,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.82), borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Text('Siguiente capítulo', style: TextStyle(color: Colors.white60, fontSize: 12.5)),
        const SizedBox(height: 2),
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
        const SizedBox(height: 12),
        Row(children: [
          TextButton(onPressed: onStay, child: const Text('Ver créditos')),
          const Spacer(),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(children: [
              Positioned.fill(
                child: LinearProgressIndicator(
                  value: 1 - left / total,
                  backgroundColor: Colors.white,
                  color: RM.blue,
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onNext,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.play_arrow_rounded, color: Colors.black),
                      const SizedBox(width: 4),
                      Text('Siguiente (${left.ceil()})',
                          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ]),
    );
  }
}

class _H extends StatelessWidget {
  final String t;
  const _H(this.t);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
        child: Text(t, style: const TextStyle(color: RM.pink, fontWeight: FontWeight.w800, letterSpacing: 0.4)),
      );
}

class _Opt extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Opt(this.label, this.selected, this.onTap);
  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(label),
        trailing: selected ? const Icon(Icons.check_rounded, color: RM.blue) : null,
        selected: selected,
        selectedTileColor: RM.blue.withValues(alpha: 0.1),
        onTap: onTap,
      );
}
