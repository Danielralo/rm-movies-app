import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import 'session.dart';
import '../platform.dart';

/// Una película o capítulo guardado en el teléfono para verlo sin internet.
class Download {
  final String id; // id de Jellyfin
  final String type; // Movie | Episode
  final String name;
  final String? seriesId, seriesName, overview;
  final int? season, episode, year;
  final int runTimeTicks;
  String file = ''; // ruta del video
  String? poster; // ruta de la portada
  List<Map<String, String>> subs = []; // {path, title, lang}
  double? introStart, introEnd;
  /// Segundo donde empiezan los créditos finales (detectado por el servidor).
  double? credits;
  int total = 0, got = 0; // bytes
  String status = 'queued'; // queued | downloading | paused | done | error
  String? error;
  int positionMs = 0; // dónde te quedaste viéndolo sin internet

  Download({
    required this.id,
    required this.type,
    required this.name,
    this.seriesId,
    this.seriesName,
    this.overview,
    this.season,
    this.episode,
    this.year,
    this.runTimeTicks = 0,
  });

  bool get isEpisode => type == 'Episode';
  bool get done => status == 'done';
  double get progress => total > 0 ? (got / total).clamp(0, 1) : 0;
  String get episodeLabel => 'T${season ?? '?'} · E${episode ?? '?'}';
  String get title => isEpisode ? '${seriesName ?? ''} · $episodeLabel' : name;

  /// Para abrirlo en el reproductor como si viniera del servidor.
  Item toItem() => Item({
        'Id': id,
        'Type': type,
        'Name': name,
        'SeriesId': seriesId,
        'SeriesName': seriesName,
        'ParentIndexNumber': season,
        'IndexNumber': episode,
        'ProductionYear': year,
        'RunTimeTicks': runTimeTicks,
        'Overview': overview,
        'UserData': {'PlaybackPositionTicks': positionMs * 10000},
      });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'seriesId': seriesId,
        'seriesName': seriesName,
        'overview': overview,
        'season': season,
        'episode': episode,
        'year': year,
        'runTimeTicks': runTimeTicks,
        'file': file,
        'poster': poster,
        'subs': subs,
        'introStart': introStart,
        'introEnd': introEnd,
        'credits': credits,
        'total': total,
        'got': got,
        'status': status,
        'error': error,
        'positionMs': positionMs,
      };

  factory Download.fromJson(Map<String, dynamic> j) => Download(
        id: j['id'],
        type: j['type'],
        name: j['name'] ?? '',
        seriesId: j['seriesId'],
        seriesName: j['seriesName'],
        overview: j['overview'],
        season: j['season'],
        episode: j['episode'],
        year: j['year'],
        runTimeTicks: j['runTimeTicks'] ?? 0,
      )
        ..file = j['file'] ?? ''
        ..poster = j['poster']
        ..subs = [for (final s in (j['subs'] as List? ?? const [])) (s as Map).cast<String, String>()]
        ..introStart = (j['introStart'] as num?)?.toDouble()
        ..introEnd = (j['introEnd'] as num?)?.toDouble()
        ..credits = (j['credits'] as num?)?.toDouble()
        ..total = j['total'] ?? 0
        ..got = j['got'] ?? 0
        ..status = j['status'] ?? 'paused'
        ..error = j['error']
        ..positionMs = j['positionMs'] ?? 0;
}

/// Descargas para ver sin internet. Baja una cosa a la vez; si se corta
/// (sin señal, cierras la app) sigue donde se quedó la próxima vez.
class Downloads extends ChangeNotifier {
  final Session session;
  Downloads(this.session);

  final List<Download> items = [];
  Directory? _dir;
  bool _working = false;
  http.Client? _client;
  String? _current;
  DateTime _lastNotify = DateTime(0);

  Download? byId(String id) {
    for (final d in items) {
      if (d.id == id) return d;
    }
    return null;
  }

  bool has(String id) => byId(id) != null;
  int get doneBytes => items.where((d) => d.done).fold(0, (a, d) => a + d.total);
  bool get busy => items.any((d) => d.status == 'queued' || d.status == 'downloading');

  Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    if (isDesktop) {
      // En la laptop: en Descargas\RM Movies, a la vista y fuera de AppData (son archivos grandes).
      final base = await getDownloadsDirectory() ?? await getApplicationSupportDirectory();
      _dir = Directory('${base.path}${Platform.pathSeparator}RM Movies');
    } else {
      final base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      _dir = Directory('${base.path}/descargas');
    }
    await _dir!.create(recursive: true);
    return _dir!;
  }

  File _meta(Directory d) => File('${d.path}/descargas.json');

  Future<void> load() async {
    try {
      final d = await _folder();
      final f = _meta(d);
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        items
          ..clear()
          ..addAll(list.map((e) => Download.fromJson((e as Map).cast<String, dynamic>())));
        for (final x in items) {
          if (x.status == 'downloading') x.status = 'queued'; // se cortó: seguir
          if (x.done && !File(x.file).existsSync()) {
            x.status = 'error';
            x.error = 'el archivo ya no está $enDevice';
          }
        }
      }
    } catch (_) {}
    notifyListeners();
    _pump();
  }

  Future<void> _save() async {
    final d = await _folder();
    final f = _meta(d);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final x in items) x.toJson()]));
    await tmp.rename(f.path);
  }

  void _changed({bool force = false}) {
    final now = DateTime.now();
    if (force || now.difference(_lastNotify) > const Duration(milliseconds: 400)) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  /// Agrega películas o capítulos a la cola.
  Future<int> add(List<Item> list) async {
    var n = 0;
    for (final it in list) {
      if (!(it.isMovie || it.isEpisode) || has(it.id)) continue;
      items.add(Download(
        id: it.id,
        type: it.type,
        name: it.name,
        seriesId: it.seriesId,
        seriesName: it.seriesName,
        overview: it.overview,
        season: it.parentIndexNumber,
        episode: it.indexNumber,
        year: it.year,
        runTimeTicks: it.runTimeTicks,
      ));
      n++;
    }
    if (n > 0) {
      await _save();
      notifyListeners();
      _pump();
    }
    return n;
  }

  /// Vuelve a intentar las que fallaron o quedaron en pausa.
  void resume() {
    for (final d in items) {
      if (d.status == 'error' || d.status == 'paused') d.status = 'queued';
    }
    notifyListeners();
    _pump();
  }

  Future<void> remove(String id) async {
    final d = byId(id);
    if (d == null) return;
    if (_current == id) {
      _client?.close();
      _current = null;
    }
    items.remove(d);
    for (final p in [d.file, d.poster, ...d.subs.map((s) => s['path'])]) {
      if (p == null || p.isEmpty) continue;
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
        final part = File('$p.part');
        if (await part.exists()) await part.delete();
      } catch (_) {}
    }
    await _save();
    notifyListeners();
  }

  /// Guarda en qué minuto te quedaste (viéndolo sin internet).
  Future<void> savePosition(String id, int ms) async {
    final d = byId(id);
    if (d == null) return;
    d.positionMs = ms;
    await _save();
  }

  /// Siguiente capítulo descargado de la misma serie.
  Download? nextEpisode(String id) {
    final d = byId(id);
    if (d == null || !d.isEpisode) return null;
    final eps = items.where((x) => x.done && x.seriesId == d.seriesId).toList()
      ..sort((a, b) => ((a.season ?? 0) * 1000 + (a.episode ?? 0)).compareTo((b.season ?? 0) * 1000 + (b.episode ?? 0)));
    final i = eps.indexWhere((x) => x.id == id);
    return i >= 0 && i + 1 < eps.length ? eps[i + 1] : null;
  }

  Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (true) {
        final next = items.where((d) => d.status == 'queued').firstOrNull;
        if (next == null || session.api?.token == null) break;
        await _download(next);
      }
    } finally {
      _working = false;
    }
  }

  Future<void> _download(Download d) async {
    final api = session.api!;
    final dir = await _folder();
    d.status = 'downloading';
    d.error = null;
    _current = d.id;
    _changed(force: true);
    try {
      final info = await api.playbackInfo(d.id);
      if (info.sources.isEmpty) throw 'no se encontró el archivo';
      final src = info.sources.first;
      final ext = (src.container ?? 'mkv').split(',').first;
      d.file = '${dir.path}/${d.id}.$ext';

      // portada (para verla sin internet)
      if (d.poster == null) {
        try {
          final full = await api.item(d.id);
          final url = full.isEpisode && full.seriesId != null
              ? api.image(full.seriesId!, tag: full.seriesPrimaryTag, maxHeight: 420)
              : api.image(full.id, tag: full.primaryTag, maxHeight: 420);
          if (url != null) {
            final r = await http.get(Uri.parse(url));
            if (r.statusCode == 200) {
              final p = '${dir.path}/${d.id}.jpg';
              await File(p).writeAsBytes(r.bodyBytes);
              d.poster = p;
            }
          }
        } catch (_) {}
      }

      // subtítulos externos (.srt junto al archivo en el servidor)
      if (d.subs.isEmpty) {
        for (final s in src.streams.where((s) => s.type == 'Subtitle' && s.isExternal)) {
          try {
            final codec = s.codec == 'subrip' ? 'srt' : (s.codec ?? 'srt');
            final r = await http.get(Uri.parse(api.subtitleUrl(d.id, src.id, s.index, s.codec ?? 'srt')));
            if (r.statusCode != 200) continue;
            final p = '${dir.path}/${d.id}.${s.index}.$codec';
            await File(p).writeAsBytes(r.bodyBytes);
            d.subs.add({'path': p, 'title': s.title ?? '', 'lang': s.language ?? ''});
          } catch (_) {}
        }
      }

      // intro (para el botón Saltar intro)
      if (d.isEpisode && d.introEnd == null) {
        try {
          final full = await api.item(d.id);
          final r = await http.get(
              session.toolsBase.replace(path: '/intro', queryParameters: {'series': d.seriesId ?? '', 'path': full.path ?? ''}),
              headers: {'X-Emby-Token': api.token ?? ''}).timeout(const Duration(seconds: 6));
          final j = jsonDecode(r.body) as Map<String, dynamic>;
          if (j['start'] is num && j['end'] is num) {
            d.introStart = (j['start'] as num).toDouble();
            d.introEnd = (j['end'] as num).toDouble();
          }
          if (j['credits'] is num) d.credits = (j['credits'] as num).toDouble();
        } catch (_) {}
      }
      await _save();

      // el video, retomando si ya había una parte
      final part = File('${d.file}.part');
      var have = await part.exists() ? await part.length() : 0;
      _client = http.Client();
      final req = http.Request('GET', Uri.parse(api.streamUrl(d.id, src.id)));
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final res = await _client!.send(req);
      if (res.statusCode == 200) {
        have = 0; // el servidor mandó todo desde el inicio
      } else if (res.statusCode != 206) {
        throw 'el servidor respondió ${res.statusCode}';
      }
      d.total = have + (res.contentLength ?? 0);
      d.got = have;
      final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      try {
        await for (final chunk in res.stream) {
          sink.add(chunk);
          d.got += chunk.length;
          _changed();
        }
      } finally {
        await sink.close();
      }
      if (d.total > 0 && d.got < d.total) throw 'se cortó la descarga';
      await part.rename(d.file);
      d.status = 'done';
    } catch (e) {
      if (byId(d.id) == null) return; // la borraron mientras bajaba
      d.status = 'error';
      d.error = '$e'.replaceAll('ClientException: ', '');
    } finally {
      _client?.close();
      _client = null;
      _current = null;
      if (byId(d.id) != null) await _save();
      _changed(force: true);
    }
  }
}

String fmtBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(0)} MB';
  return '${(b / 1024).toStringAsFixed(0)} KB';
}
