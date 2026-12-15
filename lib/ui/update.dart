import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../state/session.dart';
import 'widgets.dart';
import '../platform.dart';

const _install = MethodChannel('rm/install');

/// Versión publicada en el servidor (rm-fotos, /app/version).
class AppRelease {
  final String version;
  final int build;
  final int size;
  final String notes;
  AppRelease(this.version, this.build, this.size, this.notes);
}

/// Pregunta al servidor si hay una versión más nueva que la instalada.
/// Devuelve null si no hay (o si el servidor no responde).
Future<AppRelease?> checkUpdate(Session s) async {
  try {
    final info = await PackageInfo.fromPlatform();
    final mine = int.tryParse(info.buildNumber) ?? 0;
    final r = await http
        .get(s.toolsBase.replace(path: '/app/version'), headers: {'X-Emby-Token': s.api?.token ?? ''})
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final build = (j['build'] as num?)?.toInt() ?? 0;
    if (j['version'] == null || build <= mine) return null;
    return AppRelease('${j['version']}', build, (j['size'] as num?)?.toInt() ?? 0, '${j['notes'] ?? ''}');
  } catch (_) {
    return null;
  }
}

/// Muestra el aviso de versión nueva. [quiet]: si no hay nada, no dice nada.
Future<void> offerUpdate(BuildContext context, {bool quiet = true}) async {
  // En la laptop no hay APK: se actualiza corriendo otra vez instalar-pc.cmd.
  if (isDesktop) return;
  final s = context.read<Session>();
  final rel = await checkUpdate(s);
  final mine = await _mine();
  if (!context.mounted) return;
  if (rel == null) {
    if (!quiet) toast(context, 'Ya tienes la versión más nueva (v$mine)');
    return;
  }
  await showDialog(context: context, barrierDismissible: false, builder: (_) => _UpdateDialog(rel: rel));
}

Future<String> _mine() async => (await PackageInfo.fromPlatform()).version;

class _UpdateDialog extends StatefulWidget {
  final AppRelease rel;
  const _UpdateDialog({required this.rel});
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress; // null = sin empezar
  String? _msg;
  File? _file;
  http.Client? _client;

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  Future<void> _download() async {
    final s = context.read<Session>();
    setState(() {
      _progress = 0;
      _msg = null;
    });
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      await dir.create(recursive: true);
      final file = File('${dir.path}/RM-Movies-${widget.rel.build}.apk');
      _client = http.Client();
      final req = http.Request('GET', s.toolsBase.replace(path: '/app/apk'))
        ..headers['X-Emby-Token'] = s.api?.token ?? '';
      final res = await _client!.send(req);
      if (res.statusCode != 200) throw 'el servidor respondió ${res.statusCode}';
      final total = res.contentLength ?? widget.rel.size;
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (mounted && total > 0) setState(() => _progress = got / total);
      }
      await sink.close();
      if (total > 0 && got != total) throw 'la descarga quedó incompleta';
      _file = file;
      await _installNow();
    } catch (e) {
      if (mounted) {
        setState(() {
          _progress = null;
          _msg = 'No se pudo descargar: $e';
        });
      }
    }
  }

  Future<void> _installNow() async {
    final f = _file;
    if (f == null) return;
    final r = await _install.invokeMethod<String>('install', f.path);
    if (!mounted) return;
    setState(() {
      _progress = 1;
      _msg = r == 'permission'
          ? 'Activa "Permitir de esta fuente" para RM Movies, regresa y toca Instalar.'
          : 'Toca "Instalar" en la ventana de Android.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rel;
    final mb = r.size > 0 ? ' · ${(r.size / 1048576).toStringAsFixed(0)} MB' : '';
    final downloading = _progress != null && _progress! < 1;
    return AlertDialog(
      icon: const Icon(Icons.system_update_rounded, size: 40, color: RM.blue),
      title: Text('RM Movies ${r.version}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Hay una versión nueva$mb.', style: const TextStyle(color: Colors.white70)),
        if (r.notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(r.notes),
        ],
        if (_progress != null) ...[
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: _progress, minHeight: 6, color: RM.blue),
          ),
          const SizedBox(height: 6),
          Text(downloading ? 'Descargando ${(_progress! * 100).toStringAsFixed(0)} %' : 'Descargada',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ],
        if (_msg != null) ...[
          const SizedBox(height: 12),
          Text(_msg!, style: const TextStyle(color: Colors.white70)),
        ],
      ]),
      actions: [
        if (!downloading) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Después')),
        if (_file != null)
          FilledButton(onPressed: _installNow, child: const Text('Instalar'))
        else
          FilledButton(onPressed: downloading ? null : _download, child: const Text('Actualizar')),
      ],
    );
  }
}
