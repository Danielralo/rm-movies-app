import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'jellyfin.dart';
import 'models.dart';

/// Dirección del servidor dentro de la casa (la tele no ve la de Tailscale).
const homeServer = 'http://IP-DEL-SERVIDOR-EN-CASA:8096';

/// Una pantalla de la casa que acepta videos por DLNA (p. ej. la Samsung).
class DlnaTv {
  final String name, ip, avControl;
  DlnaTv(this.name, this.ip, this.avControl);
}

/// Busca teles DLNA en el Wi-Fi de la casa (tarda unos 3 s).
Future<List<DlnaTv>> discoverDlna({Duration wait = const Duration(seconds: 3)}) async {
  final found = <String, DlnaTv>{};
  final locations = <String>{};
  final pending = <Future>[];
  RawDatagramSocket? sock;
  try {
    sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    sock.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = sock!.receive();
      if (d == null) return;
      final m = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true)
          .firstMatch(String.fromCharCodes(d.data));
      if (m == null || !locations.add(m.group(1)!)) return;
      pending.add(_describe(m.group(1)!).then((tv) {
        if (tv != null) found[tv.ip] = tv;
      }).catchError((_) {}));
    });
    const msg = 'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\n'
        'ST: urn:schemas-upnp-org:service:AVTransport:1\r\n\r\n';
    for (var i = 0; i < 3; i++) {
      sock.send(msg.codeUnits, InternetAddress('239.255.255.250'), 1900);
      await Future.delayed(const Duration(milliseconds: 500));
    }
    await Future.delayed(wait);
    await Future.wait(pending).timeout(const Duration(seconds: 4), onTimeout: () => []);
  } catch (_) {
  } finally {
    sock?.close();
  }
  return found.values.toList();
}

Future<DlnaTv?> _describe(String location) async {
  final loc = Uri.parse(location);
  final x = (await http.get(loc).timeout(const Duration(seconds: 4))).body;
  final name = RegExp(r'<friendlyName>(.*?)</friendlyName>', dotAll: true).firstMatch(x)?.group(1)?.trim() ?? 'TV';
  for (final m in RegExp(r'<service>(.*?)</service>', dotAll: true).allMatches(x)) {
    final s = m.group(1)!;
    if (!s.contains('AVTransport')) continue;
    final ctl = RegExp(r'<controlURL>(.*?)</controlURL>', dotAll: true).firstMatch(s)?.group(1)?.trim();
    if (ctl == null) continue;
    return DlnaTv(_unescape(name), loc.host, loc.resolve(ctl).toString());
  }
  return null;
}

String _unescape(String s) =>
    s.replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"');

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Control de lo que se ve en una tele DLNA.
class DlnaControl {
  final DlnaTv tv;
  DlnaControl(this.tv);

  Future<String> _soap(String action, [String args = '']) async {
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:$action xmlns:u="urn:schemas-upnp-org:service:AVTransport:1"><InstanceID>0</InstanceID>$args</u:$action>'
        '</s:Body></s:Envelope>';
    final r = await http
        .post(Uri.parse(tv.avControl),
            headers: {
              'Content-Type': 'text/xml; charset="utf-8"',
              'SOAPACTION': '"urn:schemas-upnp-org:service:AVTransport:1#$action"',
            },
            body: body)
        .timeout(const Duration(seconds: 8));
    if (r.statusCode >= 400) {
      final code = RegExp(r'<errorDescription>(.*?)</errorDescription>').firstMatch(r.body)?.group(1);
      throw ApiError('La tele no aceptó la orden${code != null ? ' ($code)' : ''}.');
    }
    return r.body;
  }

  Future<void> load(String url, String mime, String title, {String? subsUrl}) async {
    final caption = subsUrl == null
        ? ''
        : '<sec:CaptionInfoEx sec:type="srt">${_esc(subsUrl)}</sec:CaptionInfoEx>'
            '<sec:CaptionInfo sec:type="srt">${_esc(subsUrl)}</sec:CaptionInfo>';
    final didl = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
        'xmlns:sec="http://www.sec.co.kr/"><item id="0" parentID="-1" restricted="1">'
        '<dc:title>${_esc(title)}</dc:title><upnp:class>object.item.videoItem</upnp:class>$caption'
        '<res protocolInfo="http-get:*:$mime:DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000">'
        '${_esc(url)}</res></item></DIDL-Lite>';
    try {
      await _soap('Stop');
    } catch (_) {}
    await _soap('SetAVTransportURI', '<CurrentURI>${_esc(url)}</CurrentURI><CurrentURIMetaData>${_esc(didl)}</CurrentURIMetaData>');
    await play();
  }

  Future<void> play() => _soap('Play', '<Speed>1</Speed>');
  Future<void> pause() => _soap('Pause');
  Future<void> stop() => _soap('Stop');
  Future<void> seek(Duration d) => _soap('Seek', '<Unit>REL_TIME</Unit><Target>${_hms(d)}</Target>');

  /// (posición, duración, estado: PLAYING / PAUSED_PLAYBACK / STOPPED / TRANSITIONING / NO_MEDIA_PRESENT)
  Future<(Duration, Duration, String)> status() async {
    final p = await _soap('GetPositionInfo');
    final t = await _soap('GetTransportInfo');
    String tag(String x, String n) => RegExp('<$n>(.*?)</$n>').firstMatch(x)?.group(1) ?? '';
    return (_parse(tag(p, 'RelTime')), _parse(tag(p, 'TrackDuration')), tag(t, 'CurrentTransportState'));
  }

  static String _hms(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  static Duration _parse(String s) {
    final p = s.split(':');
    if (p.length != 3) return Duration.zero;
    final sec = double.tryParse(p[2]) ?? 0;
    return Duration(
        hours: int.tryParse(p[0]) ?? 0, minutes: int.tryParse(p[1]) ?? 0, milliseconds: (sec * 1000).round());
  }
}

/// Lo que hace falta para mandar un video de Jellyfin a la tele.
class DlnaMedia {
  final String url, mime, msId, playSessionId;
  final String? subsUrl;
  DlnaMedia(this.url, this.mime, this.msId, this.playSessionId, this.subsUrl);
}

/// Arma la dirección del video con la IP de la casa (la que sí ve la tele).
/// Con doblaje no pone subtítulos; sin doblaje pone los de español si hay.
Future<DlnaMedia> dlnaMediaFor(Jellyfin api, Item item) async {
  final host = Uri.parse(api.baseUrl).host;
  final private = RegExp(r'^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)').hasMatch(host);
  final base = private ? api.baseUrl : homeServer;
  try {
    await http.get(Uri.parse('$base/System/Info/Public')).timeout(const Duration(seconds: 4));
  } catch (_) {
    throw ApiError('Para mandar a la tele tienes que estar en el Wi-Fi de la casa.');
  }
  final info = await api.playbackInfo(item.id);
  if (info.sources.isEmpty) throw ApiError('Este archivo no se puede reproducir.');
  final src = info.sources.first;
  final cont = (src.container ?? 'mp4').split(',').first.toLowerCase();
  final mime = switch (cont) {
    'mkv' || 'matroska' => 'video/x-mkv',
    'mov' => 'video/quicktime',
    'avi' => 'video/x-msvideo',
    'webm' => 'video/webm',
    _ => 'video/mp4',
  };
  final tok = api.token ?? '';
  final url = '$base/Videos/${item.id}/stream.$cont?static=true&mediaSourceId=${src.id}&api_key=$tok';
  String? subs;
  final spanishAudio = src.streams.any((s) => s.type == 'Audio' && isSpanish(s.language, s.title));
  if (!spanishAudio && !item.isHomeVideo) {
    final es = src.streams.where((s) => s.type == 'Subtitle' && isSpanish(s.language, s.title)).toList()
      ..sort((a, b) => (_forced(a) ? 1 : 0) - (_forced(b) ? 1 : 0));
    final textual = es.where((s) => !['pgssub', 'dvdsub', 'dvbsub', 'pgs'].contains((s.codec ?? '').toLowerCase()));
    if (textual.isNotEmpty) {
      subs = '$base/Videos/${item.id}/${src.id}/Subtitles/${textual.first.index}/0/Stream.srt?api_key=$tok';
    }
  }
  return DlnaMedia(url, mime, src.id, info.playSessionId, subs);
}

bool _forced(MediaStream s) {
  final t = (s.title ?? '').toLowerCase();
  return t.contains('forz') || t.contains('forced');
}
