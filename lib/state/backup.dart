import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session.dart';
import '../platform.dart';

/// Respaldo de la cámara del teléfono a la biblioteca privada de fotos
/// (servicio rm-fotos del servidor). Sube solo lo nuevo y se puede reanudar:
/// guarda la fecha de la última foto subida.
class Backup extends ChangeNotifier {
  final Session session;
  Backup(this.session);

  late SharedPreferences _p;
  DateTime? since; // fotos tomadas DESPUÉS de esta fecha se respaldan
  List<String> _lastIds = []; // ids ya subidos con fecha == since
  bool wifiOnly = true;
  DateTime? lastRun;

  bool running = false;
  int done = 0, total = 0, failed = 0;
  String? message;
  bool _cancel = false;

  bool get configured => since != null;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final s = _p.getInt('backupSince');
    since = s == null ? null : DateTime.fromMillisecondsSinceEpoch(s);
    _lastIds = _p.getStringList('backupLastIds') ?? [];
    wifiOnly = _p.getBool('backupWifi') ?? true;
    final l = _p.getInt('backupLastRun');
    lastRun = l == null ? null : DateTime.fromMillisecondsSinceEpoch(l);
  }

  Future<void> setSince(DateTime d) async {
    since = d;
    _lastIds = [];
    await _p.setInt('backupSince', d.millisecondsSinceEpoch);
    await _p.setStringList('backupLastIds', _lastIds);
    notifyListeners();
  }

  Future<void> setWifiOnly(bool v) async {
    wifiOnly = v;
    await _p.setBool('backupWifi', v);
    notifyListeners();
  }

  Future<bool> askPermission() async {
    final ps = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(type: RequestType.common, mediaLocation: true),
      ),
    );
    return ps.hasAccess;
  }

  /// Álbum de la cámara (o todo, si no se encuentra).
  Future<AssetPathEntity?> _camera() async {
    final filter = FilterOptionGroup(
      createTimeCond: DateTimeCond(min: since ?? DateTime.now(), max: DateTime.now().add(const Duration(days: 1))),
      orders: const [OrderOption(type: OrderOptionType.createDate, asc: true)],
    );
    final paths = await PhotoManager.getAssetPathList(type: RequestType.common, filterOption: filter);
    for (final p in paths) {
      final n = p.name.toLowerCase();
      if (n == 'camera' || n == 'cámara' || n == 'camara' || n.contains('camera')) return p;
    }
    for (final p in paths) {
      if (p.isAll) return p;
    }
    return paths.isEmpty ? null : paths.first;
  }

  Future<List<AssetEntity>> _pendingAssets() async {
    final path = await _camera();
    if (path == null) return [];
    final n = await path.assetCountAsync;
    final out = <AssetEntity>[];
    for (var i = 0; i < n; i += 200) {
      out.addAll(await path.getAssetListRange(start: i, end: (i + 200).clamp(0, n)));
    }
    return out
        .where((a) =>
            a.createDateTime.isAfter(since!) ||
            (a.createDateTime.isAtSameMomentAs(since!) && !_lastIds.contains(a.id)))
        .toList();
  }

  /// Cuántas fotos/videos nuevos hay por respaldar.
  Future<int> pendingCount() async {
    if (!configured) return 0;
    try {
      final ps = await PhotoManager.getPermissionState(
        requestOption: const PermissionRequestOption(
          androidPermission: AndroidPermission(type: RequestType.common, mediaLocation: true),
        ),
      );
      if (!ps.hasAccess) return 0;
      return (await _pendingAssets()).length;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> _onWifi() async {
    final r = await Connectivity().checkConnectivity();
    return r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);
  }

  void cancel() => _cancel = true;

  /// Sube todo lo nuevo. [auto]: si es automático, respeta "solo Wi-Fi" sin molestar.
  Future<void> run({bool auto = false}) async {
    if (isDesktop || running || !configured || session.api?.token == null) return;
    if (wifiOnly && !await _onWifi()) {
      if (!auto) {
        message = 'Conéctate a Wi-Fi para respaldar (o desactiva "Solo con Wi-Fi").';
        notifyListeners();
      }
      return;
    }
    if (!await askPermission()) {
      message = 'Sin permiso para ver tus fotos. Dáselo en Ajustes → Apps → RM Movies → Permisos.';
      notifyListeners();
      return;
    }
    running = true;
    _cancel = false;
    done = failed = total = 0;
    message = null;
    notifyListeners();
    try {
      final problem = await session.checkTools();
      if (problem != null) {
        message = problem;
        return;
      }
      final list = await _pendingAssets();
      total = list.length;
      notifyListeners();
      for (final a in list) {
        if (_cancel) break;
        final ok = await _upload(a);
        if (ok) {
          done++;
          // avanza la marca para poder reanudar si se corta
          if (a.createDateTime.isAtSameMomentAs(since!)) {
            _lastIds.add(a.id);
          } else {
            since = a.createDateTime;
            _lastIds = [a.id];
          }
          await _p.setInt('backupSince', since!.millisecondsSinceEpoch);
          await _p.setStringList('backupLastIds', _lastIds);
        } else {
          failed++;
          if (message != null) break; // error del servidor: no tiene caso seguir
        }
        notifyListeners();
      }
      lastRun = DateTime.now();
      await _p.setInt('backupLastRun', lastRun!.millisecondsSinceEpoch);
      if (message == null) {
        message = total == 0
            ? 'Todo está respaldado.'
            : (failed == 0 ? 'Listo: se respaldaron $done.' : 'Se respaldaron $done; $failed fallaron (se reintentan la próxima vez).');
      }
    } catch (e) {
      message = 'Error: $e';
    } finally {
      running = false;
      notifyListeners();
    }
  }

  Future<bool> _upload(AssetEntity a) async {
    try {
      final file = await a.originFile;
      if (file == null) return false;
      final name = (await a.titleAsync).isNotEmpty ? await a.titleAsync : file.uri.pathSegments.last;
      final len = await file.length();
      final uri = session.toolsBase.replace(path: '/upload', queryParameters: {
        'name': name,
        'date': '${a.createDateTime.millisecondsSinceEpoch}',
      });
      final req = http.StreamedRequest('POST', uri)
        ..headers['X-Emby-Token'] = session.api!.token!
        ..headers['Content-Type'] = 'application/octet-stream'
        ..contentLength = len;
      file.openRead().listen(req.sink.add, onDone: req.sink.close, onError: req.sink.addError);
      final res = await req.send().timeout(const Duration(minutes: 30));
      final body = await res.stream.bytesToString();
      if (res.statusCode == 200) return true;
      if (res.statusCode == 403) {
        message = 'Tu sesión ya no es válida. Cierra sesión y vuelve a entrar.';
      } else if (res.statusCode == 413) {
        return false; // archivo enorme: se salta
      } else {
        try {
          message = 'Servidor: ${jsonDecode(body)['error']}';
        } catch (_) {
          message = 'Servidor: error ${res.statusCode}';
        }
      }
      return false;
    } on SocketException {
      message = 'No se encontró el servidor. ¿Tailscale está activo?';
      return false;
    } catch (_) {
      return false;
    }
  }
}
