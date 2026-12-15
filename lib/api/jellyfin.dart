import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiError implements Exception {
  final String message;
  final int? status;
  ApiError(this.message, [this.status]);
  @override
  String toString() => message;
}

/// Cliente mínimo de la API de Jellyfin: solo lo que usa RM Movies.
class Jellyfin {
  final String baseUrl;
  final String deviceId;
  String? token;
  String? userId;

  static const client = 'RM Movies';
  static const version = '1.10.0';

  Jellyfin(String url, this.deviceId, {this.token, this.userId})
      : baseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');

  String _authHeader([String? tok]) {
    final t = tok ?? token;
    return 'MediaBrowser Client="$client", Device="Android", DeviceId="$deviceId", '
        'Version="$version"${t != null ? ', Token="$t"' : ''}';
  }

  Map<String, String> headers([String? tok]) => {
        'Authorization': _authHeader(tok),
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };

  Uri _u(String path, [Map<String, dynamic>? q]) {
    final query = <String, String>{};
    q?.forEach((k, v) {
      if (v != null) query[k] = '$v';
    });
    return Uri.parse('$baseUrl$path').replace(queryParameters: query.isEmpty ? null : query);
  }

  Future<dynamic> _send(String method, String path,
      {Map<String, dynamic>? q, Object? body, String? tok}) async {
    final req = http.Request(method, _u(path, q))..headers.addAll(headers(tok));
    if (body != null) req.body = jsonEncode(body);
    http.StreamedResponse res;
    try {
      res = await req.send().timeout(const Duration(seconds: 20));
    } on SocketException {
      throw ApiError('No se pudo conectar con el servidor. ¿Tailscale está activo?');
    } on HttpException {
      throw ApiError('No se pudo conectar con el servidor.');
    } on Exception catch (e) {
      if ('$e'.contains('Timeout')) throw ApiError('El servidor tardó demasiado en responder.');
      rethrow;
    }
    final text = await res.stream.bytesToString();
    if (res.statusCode == 401) throw ApiError('Usuario o contraseña incorrectos.', 401);
    if (res.statusCode == 403) throw ApiError('No tienes permiso para esto.', 403);
    if (res.statusCode >= 400) throw ApiError('Error del servidor (${res.statusCode}).', res.statusCode);
    if (text.isEmpty) return null;
    return jsonDecode(text);
  }

  Future<dynamic> get(String path, [Map<String, dynamic>? q]) => _send('GET', path, q: q);

  // ------------------------------------------------------------- sesión
  Future<Map<String, dynamic>> publicInfo() async =>
      (await _send('GET', '/System/Info/Public')) as Map<String, dynamic>;

  /// Inicia sesión y devuelve {token, user}. No modifica este cliente.
  Future<({String token, JUser user})> authenticate(String username, String password) async {
    final r = await _send('POST', '/Users/AuthenticateByName',
        body: {'Username': username, 'Pw': password}) as Map<String, dynamic>;
    return (token: r['AccessToken'] as String, user: JUser.fromJson(r['User']));
  }

  Future<JUser> me() async => JUser.fromJson(await get('/Users/Me'));

  /// Cierra una sesión (token) en el servidor.
  Future<void> logout([String? tok]) async {
    try {
      await _send('POST', '/Sessions/Logout', tok: tok);
    } catch (_) {}
  }

  // ---------------------------------------------------------- biblioteca
  static const _fields = 'Overview,Genres,ProductionYear,CommunityRating,OfficialRating,'
      'RunTimeTicks,UserData,ChildCount,DateCreated,PremiereDate,ParentId,Path';

  Future<List<Library>> views() async {
    final r = await get('/UserViews', {'userId': userId});
    return [for (final j in (r['Items'] as List)) Library.fromJson(j)];
  }

  Future<List<Item>> _items(dynamic r) async =>
      [for (final j in ((r is List ? r : r['Items']) as List)) Item.fromJson(j)];

  Future<({List<Item> items, int total})> items({
    String? parentId,
    String? types,
    String sortBy = 'DateCreated,SortName',
    String sortOrder = 'Descending',
    int start = 0,
    int limit = 60,
    String? search,
    String? genres,
    bool? played,
    bool? favorite,
    String? extraFields,
  }) async {
    final r = await get('/Items', {
      'userId': userId,
      'parentId': parentId,
      'includeItemTypes': types,
      'recursive': true,
      'sortBy': sortBy,
      'sortOrder': sortOrder,
      'startIndex': start,
      'limit': limit,
      'searchTerm': search,
      'genres': genres,
      'isPlayed': played,
      'isFavorite': favorite,
      'fields': extraFields == null ? _fields : '$_fields,$extraFields',
      'enableImageTypes': 'Primary,Backdrop,Thumb',
      'imageTypeLimit': 1,
    });
    return (items: await _items(r), total: (r['TotalRecordCount'] as num?)?.toInt() ?? 0);
  }

  Future<List<Item>> latest(String parentId, {int limit = 20}) async => _items(await get('/Items/Latest', {
        'userId': userId,
        'parentId': parentId,
        'limit': limit,
        'fields': _fields,
        'groupItems': true,
      }));

  Future<List<Item>> resume({int limit = 20}) async => _items(await get('/UserItems/Resume', {
        'userId': userId,
        'limit': limit,
        'mediaTypes': 'Video',
        'includeItemTypes': 'Movie,Episode',
        'fields': _fields,
      }));

  Future<List<Item>> nextUp({int limit = 20, String? seriesId}) async => _items(await get('/Shows/NextUp', {
        'userId': userId,
        'limit': limit,
        'seriesId': seriesId,
        'fields': _fields,
        'enableResumable': false,
      }));

  Future<Item> item(String id) async =>
      Item.fromJson(await get('/Items/$id', {'userId': userId}));

  Future<List<Item>> seasons(String seriesId) async =>
      _items(await get('/Shows/$seriesId/Seasons', {'userId': userId, 'fields': _fields}));

  Future<List<Item>> episodes(String seriesId, {String? seasonId, String? startItemId, int? limit}) async =>
      _items(await get('/Shows/$seriesId/Episodes', {
        'userId': userId,
        'seasonId': seasonId,
        'startItemId': startItemId,
        'limit': limit,
        'fields': '$_fields,MediaStreams',
      }));

  Future<List<Item>> similar(String id) async =>
      _items(await get('/Items/$id/Similar', {'userId': userId, 'limit': 12, 'fields': _fields}));

  Future<void> setPlayed(String id, bool played) =>
      _send(played ? 'POST' : 'DELETE', '/UserPlayedItems/$id', q: {'userId': userId});

  Future<void> setFavorite(String id, bool fav) =>
      _send(fav ? 'POST' : 'DELETE', '/UserFavoriteItems/$id', q: {'userId': userId});

  /// Borra el elemento del servidor (Jellyfin elimina también el archivo del disco).
  Future<void> deleteItem(String id, {String? tok}) => _send('DELETE', '/Items/$id', tok: tok);

  // ------------------------------------------------------ subtítulos de internet
  /// Busca subtítulos (Open Subtitles, por el complemento del servidor).
  /// Los que coinciden exacto con el archivo van primero.
  Future<List<Map<String, dynamic>>> searchSubtitles(String id, [String lang = 'spa']) async {
    final r = [for (final x in (await get('/Items/$id/RemoteSearch/Subtitles/$lang') as List)) (x as Map).cast<String, dynamic>()];
    int score(Map<String, dynamic> x) => (x['IsHashMatch'] == true ? 1 << 30 : 0) + ((x['DownloadCount'] as num?)?.toInt() ?? 0);
    r.sort((a, b) => score(b) - score(a));
    return r;
  }

  /// El servidor baja el subtítulo y lo guarda junto al video (queda para todos).
  Future<void> downloadSubtitle(String id, String subtitleId) =>
      _send('POST', '/Items/$id/RemoteSearch/Subtitles/${Uri.encodeComponent(subtitleId)}');

  // ------------------------------------------------------ control parental
  /// Etiqueta que marca un título como "restringido".
  static const restrictedTag = 'rm-restringido';

  Future<List<Map<String, dynamic>>> users() async =>
      [for (final u in (await get('/Users') as List)) (u as Map).cast<String, dynamic>()];

  Future<void> setPolicy(String userId, Map<String, dynamic> policy) =>
      _send('POST', '/Users/$userId/Policy', body: policy);

  /// Pone o quita la etiqueta de restringido a una película o serie
  /// (en una serie la heredan sus temporadas y capítulos).
  Future<void> setRestricted(String id, bool on) async {
    final full = (await get('/Items/$id', {'userId': userId}) as Map).cast<String, dynamic>();
    final tags = [for (final t in (full['Tags'] as List? ?? const [])) '$t']
      ..removeWhere((t) => t.toLowerCase() == restrictedTag);
    if (on) tags.add(restrictedTag);
    full['Tags'] = tags;
    await _send('POST', '/Items/$id', body: full);
  }

  Future<List<Item>> restrictedItems() async => _items(await get('/Items', {
        'userId': userId,
        'recursive': true,
        'includeItemTypes': 'Movie,Series',
        'tags': restrictedTag,
        'sortBy': 'SortName',
        'fields': _fields,
      }));

  // ---------------------------------------------------------- reproducción
  Future<PlaybackInfo> playbackInfo(String id) async {
    final r = await _send('POST', '/Items/$id/PlaybackInfo', q: {'userId': userId}, body: {
      'EnableDirectPlay': true,
      'EnableDirectStream': true,
      'EnableTranscoding': false,
    });
    return PlaybackInfo.fromJson(r);
  }

  String streamUrl(String id, String mediaSourceId, {String? tok}) =>
      _u('/Videos/$id/stream', {
        'static': true,
        'mediaSourceId': mediaSourceId,
        'api_key': tok ?? token,
      }).toString();

  String subtitleUrl(String id, String mediaSourceId, int index, String codec) =>
      _u('/Videos/$id/$mediaSourceId/Subtitles/$index/Stream.${codec == 'subrip' ? 'srt' : codec}',
          {'api_key': token}).toString();

  Future<void> reportStart(String id, String msId, int ticks, String playSessionId) =>
      _report('/Sessions/Playing', id, msId, ticks, playSessionId, false);
  Future<void> reportProgress(String id, String msId, int ticks, String playSessionId, bool paused) =>
      _report('/Sessions/Playing/Progress', id, msId, ticks, playSessionId, paused);
  Future<void> reportStop(String id, String msId, int ticks, String playSessionId) =>
      _report('/Sessions/Playing/Stopped', id, msId, ticks, playSessionId, false);

  Future<void> _report(String path, String id, String msId, int ticks, String ps, bool paused) async {
    try {
      await _send('POST', path, body: {
        'ItemId': id,
        'MediaSourceId': msId,
        'PositionTicks': ticks,
        'PlaySessionId': ps,
        'IsPaused': paused,
        'PlayMethod': 'DirectPlay',
        'CanSeek': true,
      });
    } catch (_) {}
  }

  // ------------------------------------------------- transmitir (Roku, TV…)
  /// Otros dispositivos con Jellyfin abierto que se pueden controlar.
  Future<List<Map<String, dynamic>>> castTargets() async {
    final r = await get('/Sessions', {'controllableByUserId': userId, 'activeWithinSeconds': 960});
    return [
      for (final s in (r as List).cast<Map<String, dynamic>>())
        if (s['SupportsRemoteControl'] == true && s['DeviceId'] != deviceId) s
    ];
  }

  Future<Map<String, dynamic>?> session(String sessionId) async {
    final r = await get('/Sessions', {'controllableByUserId': userId});
    for (final s in (r as List).cast<Map<String, dynamic>>()) {
      if (s['Id'] == sessionId) return s;
    }
    return null;
  }

  Future<void> playOn(String sessionId, String itemId, {int startTicks = 0}) =>
      _send('POST', '/Sessions/$sessionId/Playing',
          q: {'playCommand': 'PlayNow', 'itemIds': itemId, 'startPositionTicks': startTicks});

  /// Stop, Pause, Unpause, PlayPause, Seek, NextTrack, PreviousTrack…
  Future<void> remote(String sessionId, String command, {int? seekTicks}) =>
      _send('POST', '/Sessions/$sessionId/Playing/$command', q: {'seekPositionTicks': seekTicks});

  // --------------------------------------------------------------- imágenes
  String? image(String id, {String type = 'Primary', String? tag, int? maxWidth, int? maxHeight, int index = 0}) {
    if (tag == null) return null;
    return _u('/Items/$id/Images/$type${type == 'Backdrop' ? '/$index' : ''}', {
      'tag': tag,
      'maxWidth': maxWidth,
      'maxHeight': maxHeight,
      'quality': 90,
    }).toString();
  }

  /// Imagen con token (para fotos privadas: la biblioteca de fotos exige sesión).
  String photoUrl(String id, {required String tok, String? tag, int? maxWidth}) =>
      _u('/Items/$id/Images/Primary', {
        'tag': tag,
        'maxWidth': maxWidth,
        'quality': 92,
        'api_key': tok,
      }).toString();
}
