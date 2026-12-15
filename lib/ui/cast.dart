import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api/dlna.dart';
import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import 'widgets.dart';
import '../platform.dart';

/// Canal oficial de Jellyfin en la tienda de Roku.
const _rokuJellyfinChannel = '592369';

bool _isRoku(Map<String, dynamic> s) =>
    '${s['Client']} ${s['DeviceName']}'.toLowerCase().contains('roku');

IconData _icon(Map<String, dynamic> s) {
  final c = '${s['Client']} ${s['DeviceName']}'.toLowerCase();
  if (c.contains('roku') || c.contains('tv') || c.contains('android tv')) return Icons.tv_rounded;
  if (c.contains('web') || c.contains('chrome') || c.contains('firefox')) return Icons.laptop_rounded;
  return Icons.devices_rounded;
}

/// Hoja para escoger a qué pantalla mandar [item]. Devuelve true si se mandó.
Future<bool> showCastSheet(BuildContext context, Item item, {int startTicks = 0}) async {
  final api = apiOf(context);
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CastSheet(api: api, item: item, startTicks: startTicks),
  );
  return r == true;
}

class _CastSheet extends StatefulWidget {
  final Jellyfin api;
  final Item item;
  final int startTicks;
  const _CastSheet({required this.api, required this.item, required this.startTicks});
  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  List<Map<String, dynamic>> _targets = [];
  bool _loading = true;
  String? _msg;
  Timer? _poll;
  List<String> _rokus = []; // IPs de Rokus encontradas en la red Wi-Fi
  List<DlnaTv> _tvs = []; // teles que aceptan video directo (Samsung, etc.)
  bool _searchingTvs = true;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh(quiet: true));
    _discoverRokus();
    _discoverTvs();
  }

  Future<void> _discoverTvs() async {
    final tvs = await discoverDlna();
    if (mounted) {
      setState(() {
        _tvs = tvs;
        _searchingTvs = false;
      });
    }
  }

  Future<void> _sendTv(DlnaTv tv) async {
    setState(() => _msg = 'Mandando a ${tv.name}…');
    try {
      final target = DlnaTarget(widget.api, DlnaControl(tv), widget.item);
      await target.start(widget.startTicks);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop(true);
      nav.push(MaterialPageRoute(builder: (_) => RemotePage(remote: target, item: widget.item)));
    } catch (e) {
      if (mounted) setState(() => _msg = 'No se pudo mandar: $e');
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool quiet = false}) async {
    try {
      final t = await widget.api.castTargets();
      t.sort((a, b) => (_isRoku(b) ? 1 : 0) - (_isRoku(a) ? 1 : 0));
      if (mounted) setState(() {
        _targets = t;
        _loading = false;
      });
    } catch (e) {
      if (mounted && !quiet) setState(() {
        _loading = false;
        _msg = '$e';
      });
    }
  }

  /// Busca Rokus en la misma red Wi-Fi (protocolo SSDP de Roku).
  Future<void> _discoverRokus() async {
    try {
      final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final found = <String>{};
      sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = sock.receive();
        if (d == null) return;
        final txt = String.fromCharCodes(d.data).toLowerCase();
        if (txt.contains('roku')) {
          found.add(d.address.address);
          if (mounted) setState(() => _rokus = found.toList());
        }
      });
      const msg = 'M-SEARCH * HTTP/1.1\r\nHost: 239.255.255.250:1900\r\nMan: "ssdp:discover"\r\nST: roku:ecp\r\nMX: 2\r\n\r\n';
      for (var i = 0; i < 3; i++) {
        sock.send(msg.codeUnits, InternetAddress('239.255.255.250'), 1900);
        await Future.delayed(const Duration(milliseconds: 600));
      }
      Future.delayed(const Duration(seconds: 4), sock.close);
    } catch (_) {}
  }

  /// Abre la app de Jellyfin en la Roku (por la red Wi-Fi de la casa).
  Future<void> _openOnRoku(String ip) async {
    setState(() => _msg = 'Abriendo Jellyfin en la Roku…');
    try {
      await http.post(Uri.parse('http://$ip:8060/launch/$_rokuJellyfinChannel')).timeout(const Duration(seconds: 5));
      if (mounted) setState(() => _msg = 'Listo. En cuanto Jellyfin abra en la Roku aparecerá aquí arriba.');
    } catch (_) {
      if (mounted) setState(() => _msg = 'No se pudo abrir. Ábrelo a mano con el control de la Roku.');
    }
  }

  Future<void> _send(Map<String, dynamic> s) async {
    try {
      await widget.api.playOn(s['Id'] as String, widget.item.id, startTicks: widget.startTicks);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop(true);
      nav.push(MaterialPageRoute(
          builder: (_) => RemotePage(remote: JellyfinTarget(widget.api, s), item: widget.item)));
    } catch (e) {
      if (mounted) setState(() => _msg = 'No se pudo mandar: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Transmitir a', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(widget.item.isEpisode ? '${widget.item.seriesName} · ${widget.item.episodeLabel}' : widget.item.name,
              style: const TextStyle(color: Colors.white54)),
          const SizedBox(height: 14),
          for (final tv in _tvs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                tileColor: RM.card,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                leading: const Icon(Icons.tv_rounded, color: RM.pink),
                title: Text(tv.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Directo a la tele · no necesita Jellyfin abierto',
                    style: TextStyle(color: Colors.white54)),
                trailing: const Icon(Icons.cast_rounded),
                onTap: () => _sendTv(tv),
              ),
            ),
          if (_searchingTvs)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Row(children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 10),
                Text('Buscando teles en el Wi-Fi…', style: TextStyle(color: Colors.white54)),
              ]),
            ),
          if (_loading)
            const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
          else if (_targets.isEmpty && _tvs.isEmpty && !_searchingTvs)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: RM.card, borderRadius: BorderRadius.circular(16)),
              child: Text(
                'No hay pantallas disponibles.\n\nRevisa que ${isDesktop ? 'la laptop' : 'el teléfono'} esté en el Wi-Fi de la casa y que la tele esté prendida. '
                'En la Roku, abre la app Jellyfin.',
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
            )
          else
            for (final s in _targets)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  tileColor: RM.card,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Icon(_icon(s), color: _isRoku(s) ? RM.pink : RM.blue),
                  title: Text('${s['DeviceName'] ?? 'Dispositivo'}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text([
                    '${s['Client'] ?? ''}',
                    if (s['UserName'] != null) '${s['UserName']}',
                    if (s['NowPlayingItem'] != null) 'reproduciendo',
                  ].join(' · '), style: const TextStyle(color: Colors.white54)),
                  trailing: const Icon(Icons.cast_rounded),
                  onTap: () => _send(s),
                ),
              ),
          if (_rokus.isNotEmpty && !_targets.any(_isRoku)) ...[
            const SizedBox(height: 10),
            for (final ip in _rokus)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide(color: RM.pink.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: () => _openOnRoku(ip),
                icon: const Icon(Icons.tv_rounded, color: RM.pink),
                label: Text('Abrir Jellyfin en la Roku ($ip)', style: const TextStyle(color: RM.pink)),
              ),
          ],
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_msg!, style: const TextStyle(color: Colors.white60), textAlign: TextAlign.center),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// A QUÉ SE MANDA: una app de Jellyfin (Roku) o una tele DLNA (Samsung)
// =====================================================================
typedef RemoteState = ({Map<String, dynamic>? now, int pos, int len, bool paused, bool ended});

abstract class RemoteTarget {
  String get deviceName;
  bool get canNext;
  Future<RemoteState?> state();
  /// Pause, Unpause, Seek, Stop, NextTrack
  Future<void> cmd(String c, {int? seek});
  void close() {}
}

class JellyfinTarget extends RemoteTarget {
  final Jellyfin api;
  final Map<String, dynamic> session;
  JellyfinTarget(this.api, this.session);
  @override
  String get deviceName => '${session['DeviceName'] ?? 'TV'}';
  @override
  bool get canNext => true;
  @override
  Future<RemoteState?> state() async {
    final s = await api.session(session['Id'] as String);
    if (s == null) return null;
    final now = s['NowPlayingItem'] as Map<String, dynamic>?;
    final ps = (s['PlayState'] as Map<String, dynamic>?) ?? const {};
    return (
      now: now,
      pos: (ps['PositionTicks'] as num?)?.toInt() ?? 0,
      len: (now?['RunTimeTicks'] as num?)?.toInt() ?? 0,
      paused: ps['IsPaused'] == true,
      ended: now == null,
    );
  }

  @override
  Future<void> cmd(String c, {int? seek}) => api.remote(session['Id'] as String, c, seekTicks: seek);
}

/// Tele DLNA: la app le manda el video y le va avisando a Jellyfin el avance
/// (así "Continuar viendo" queda al día).
class DlnaTarget extends RemoteTarget {
  final Jellyfin api;
  final DlnaControl tv;
  final Item item;
  DlnaMedia? _media;
  bool _started = false, _stopped = false;
  int _lastPos = 0, _reportTick = 0;
  DlnaTarget(this.api, this.tv, this.item);

  @override
  String get deviceName => tv.tv.name;
  @override
  bool get canNext => false;

  Future<void> start(int startTicks) async {
    final m = await dlnaMediaFor(api, item);
    _media = m;
    await tv.load(m.url, m.mime, item.isEpisode ? '${item.seriesName} · ${item.episodeLabel}' : item.name,
        subsUrl: m.subsUrl);
    api.reportStart(item.id, m.msId, startTicks, m.playSessionId).catchError((_) {});
    if (startTicks > 0) {
      // la tele tarda en arrancar: se espera a que esté reproduciendo para adelantar
      unawaited(() async {
        for (var i = 0; i < 20; i++) {
          await Future.delayed(const Duration(milliseconds: 800));
          try {
            final (_, _, st) = await tv.status();
            if (st == 'PLAYING') {
              await tv.seek(Duration(microseconds: startTicks ~/ 10));
              return;
            }
          } catch (_) {}
        }
      }());
    }
  }

  @override
  Future<RemoteState?> state() async {
    final (pos, dur, st) = await tv.status();
    if (st == 'PLAYING' || st == 'PAUSED_PLAYBACK') _started = true;
    final ended = _started && (st == 'STOPPED' || st == 'NO_MEDIA_PRESENT');
    final p = pos.inMicroseconds * 10;
    if (p > 0) _lastPos = p;
    final m = _media;
    if (m != null && !_stopped) {
      if (ended) {
        _stopped = true;
        api.reportStop(item.id, m.msId, _lastPos, m.playSessionId).catchError((_) {});
      } else if (++_reportTick % 10 == 0 && _started) {
        api.reportProgress(item.id, m.msId, p, m.playSessionId, st == 'PAUSED_PLAYBACK').catchError((_) {});
      }
    }
    return (
      now: ended ? null : item.raw,
      pos: p,
      len: dur > Duration.zero ? dur.inMicroseconds * 10 : item.runTimeTicks,
      paused: st == 'PAUSED_PLAYBACK',
      ended: ended || (!_started && st == 'NO_MEDIA_PRESENT'),
    );
  }

  @override
  Future<void> cmd(String c, {int? seek}) async {
    switch (c) {
      case 'Pause':
        await tv.pause();
      case 'Unpause':
        await tv.play();
      case 'Seek':
        await tv.seek(Duration(microseconds: (seek ?? 0) ~/ 10));
      case 'Stop':
        await tv.stop();
        final m = _media;
        if (m != null && !_stopped) {
          _stopped = true;
          api.reportStop(item.id, m.msId, _lastPos, m.playSessionId).catchError((_) {});
        }
    }
  }
}

// =====================================================================
// CONTROL REMOTO mientras se ve en la tele
// =====================================================================
class RemotePage extends StatefulWidget {
  final RemoteTarget remote;
  final Item item;
  const RemotePage({super.key, required this.remote, required this.item});
  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  Timer? _poll;
  Map<String, dynamic>? _now;
  int _pos = 0, _len = 0;
  bool _paused = false;
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _len = widget.item.runTimeTicks;
    _tick();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    try {
      final s = await widget.remote.state();
      if (!mounted || s == null) return;
      setState(() {
        _now = s.now;
        _pos = s.pos;
        _paused = s.paused;
        if (s.len > 0) _len = s.len;
      });
    } catch (_) {}
  }

  Future<void> _cmd(String c, {int? seek}) async {
    try {
      await widget.remote.cmd(c, seek: seek);
      Future.delayed(const Duration(milliseconds: 400), _tick);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  String _t(int ticks) {
    final d = Duration(microseconds: ticks ~/ 10);
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final it = _now != null ? Item(Map<String, dynamic>.from(_now!)) : widget.item;
    final title = it.isEpisode ? (it.seriesName ?? it.name) : it.name;
    final sub = it.isEpisode ? '${it.episodeLabel} · ${it.name}' : (it.year?.toString() ?? '');
    final value = _len > 0 ? (_dragging ?? (_pos / _len)).clamp(0.0, 1.0) : 0.0;
    final ended = _now == null;
    return Scaffold(
      body: Stack(fit: StackFit.expand, children: [
        Opacity(opacity: 0.35, child: NetImg(backdropUrl(api, it) ?? posterUrl(api, it))),
        const DecoratedBox(
          decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66060914), RM.bg], stops: [0, 0.75]))),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
            child: Column(children: [
              Row(children: [
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: RM.pink.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(20)),
                  child: Row(children: [
                    const Icon(Icons.cast_connected_rounded, size: 16, color: RM.pink),
                    const SizedBox(width: 6),
                    Text(widget.remote.deviceName,
                        style: const TextStyle(color: RM.pink, fontWeight: FontWeight.w700)),
                  ]),
                ),
                const Spacer(),
                const SizedBox(width: 48),
              ]),
              const Spacer(),
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(width: 180, height: 270, child: NetImg(posterUrl(api, it, h: 600))),
              ),
              const SizedBox(height: 24),
              Text(title, textAlign: TextAlign.center, maxLines: 2,
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
              if (sub.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(sub, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
                ),
              const Spacer(),
              if (ended)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: Text('Esperando a la pantalla…', style: TextStyle(color: Colors.white54)),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: RM.blue,
                  thumbColor: RM.pink,
                  inactiveTrackColor: Colors.white12,
                  trackHeight: 4,
                ),
                child: Slider(
                  value: value,
                  onChanged: _len > 0 ? (v) => setState(() => _dragging = v) : null,
                  onChangeEnd: (v) {
                    setState(() => _dragging = null);
                    _cmd('Seek', seek: (v * _len).round());
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  Text(_t(_dragging != null ? (_dragging! * _len).round() : _pos),
                      style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
                  const Spacer(),
                  Text(_t(_len), style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
                ]),
              ),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                IconButton(
                  iconSize: 34,
                  onPressed: () => _cmd('Seek', seek: (_pos - 100000000).clamp(0, _len)),
                  icon: const Icon(Icons.replay_10_rounded),
                ),
                Container(
                  width: 76,
                  height: 76,
                  decoration: const BoxDecoration(shape: BoxShape.circle, gradient: RM.gradient),
                  child: IconButton(
                    iconSize: 42,
                    color: const Color(0xFFFFFFFF),
                    onPressed: () => _cmd(_paused ? 'Unpause' : 'Pause'),
                    icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                  ),
                ),
                IconButton(
                  iconSize: 34,
                  onPressed: () => _cmd('Seek', seek: _pos + 300000000),
                  icon: const Icon(Icons.forward_30_rounded),
                ),
              ]),
              const SizedBox(height: 20),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (it.isEpisode && widget.remote.canNext)
                  TextButton.icon(
                    onPressed: () => _cmd('NextTrack'),
                    icon: const Icon(Icons.skip_next_rounded),
                    label: const Text('Siguiente'),
                  ),
                TextButton.icon(
                  onPressed: () async {
                    await _cmd('Stop');
                    if (context.mounted) Navigator.pop(context);
                  },
                  icon: const Icon(Icons.stop_rounded, color: Color(0xFFFF8A8A)),
                  label: const Text('Detener', style: TextStyle(color: Color(0xFFFF8A8A))),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}
