import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../main.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Temporada y capítulo a partir del nombre del archivo:
/// "American_Horror_Story_S02E03_720p.mkv", "Show.s2e3", "Show 2x03"…
({int? season, int? episode, String show}) parseEpisode(String text) {
  final name = text.split(RegExp(r'[\\/]')).last;
  final m = RegExp(r'[Ss](\d{1,2})[ ._-]*[Ee](\d{1,3})').firstMatch(name) ??
      RegExp(r'(?<![\dA-Za-z])(\d{1,2})[xX](\d{2,3})(?!\d)').firstMatch(name);
  if (m == null) {
    // "Capítulo 01 - …", "Cap. 5", "Episodio 3", "Ep 12": sin temporada -> temporada 1
    final c = RegExp(r'(?<![A-Za-z])(?:cap[ií]tulo|cap|episodio|ep|e)[ ._-]*(\d{1,3})(?!\d)', caseSensitive: false)
        .firstMatch(name);
    if (c != null) {
      final before = _clean(name.substring(0, c.start));
      return (season: 1, episode: int.parse(c.group(1)!), show: before);
    }
    return (season: null, episode: null, show: _clean(name.replaceAll(RegExp(r'\.[^.]+$'), '')));
  }
  return (
    season: int.parse(m.group(1)!),
    episode: int.parse(m.group(2)!),
    show: _clean(name.substring(0, m.start)),
  );
}

String _clean(String s) => s
    .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ')
    .replaceAll(RegExp(r'[._]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^[\s-]+|[\s-]+$'), '')
    .trim();

class _Row {
  final Item item;
  final TextEditingController season, episode;
  _Row(this.item, int? s, int? e)
      : season = TextEditingController(text: s?.toString() ?? ''),
        episode = TextEditingController(text: e?.toString() ?? '');
  int? get s => int.tryParse(season.text);
  int? get e => int.tryParse(episode.text);
}

/// Pantalla para mandar varias "películas" (que en realidad son capítulos)
/// a la carpeta de su serie. Devuelve true si se movió algo.
class MoveToSeriesPage extends StatefulWidget {
  final List<Item> items;
  const MoveToSeriesPage({super.key, required this.items});
  @override
  State<MoveToSeriesPage> createState() => _MoveToSeriesPageState();
}

class _MoveToSeriesPageState extends State<MoveToSeriesPage> {
  final _show = TextEditingController();
  late final List<_Row> _rows;
  List<String> _existing = [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final guesses = <String, int>{};
    _rows = [];
    for (final it in widget.items) {
      final p = parseEpisode(it.path ?? it.name);
      _rows.add(_Row(it, p.season, p.episode));
      if (p.show.isNotEmpty) guesses[p.show] = (guesses[p.show] ?? 0) + 1;
    }
    _rows.sort((a, b) => ((a.s ?? 99) * 1000 + (a.e ?? 999)).compareTo((b.s ?? 99) * 1000 + (b.e ?? 999)));
    if (guesses.isNotEmpty) {
      _show.text = (guesses.entries.toList()..sort((a, b) => b.value - a.value)).first.key;
    }
    _loadSeries();
  }

  Future<void> _loadSeries() async {
    try {
      final r = await apiOf(context).items(types: 'Series', sortBy: 'SortName', sortOrder: 'Ascending', limit: 500);
      if (!mounted) return;
      _existing = [for (final i in r.items) i.name];
      // si la serie ya existe, usa su nombre exacto para que caiga en la misma carpeta
      final g = _show.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      for (final n in _existing) {
        if (n.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == g) _show.text = n;
      }
      setState(() {});
    } catch (_) {}
  }

  bool get _valid =>
      _show.text.trim().isNotEmpty && _rows.every((r) => r.s != null && r.e != null && r.item.path != null);

  Future<void> _move() async {
    if (!_valid) {
      setState(() => _error = 'Falta el nombre de la serie o la temporada/capítulo de algún archivo.');
      return;
    }
    final s = context.read<Session>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await http
          .post(
            s.toolsBase.replace(path: '/to-series'),
            headers: {'X-Emby-Token': s.api!.token!, 'Content-Type': 'application/json'},
            body: jsonEncode({
              'show': _show.text.trim(),
              'items': [
                for (final r in _rows) {'path': r.item.path, 'season': r.s, 'episode': r.e}
              ],
            }),
          )
          .timeout(const Duration(minutes: 2));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) throw body['error'] ?? 'Error ${res.statusCode}';
      final moved = (body['moved'] as List).length;
      final errors = (body['errors'] as List);
      if (!mounted) return;
      toast(
          context,
          errors.isEmpty
              ? 'Listo: $moved movido${moved == 1 ? '' : 's'} a "${_show.text.trim()}"'
              : 'Se movieron $moved. ${errors.length} no se pudieron: ${errors.first['error']}');
      Navigator.of(context).pop(moved > 0);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().contains('SocketException') || e.toString().contains('Connection')
            ? 'No se encontró el servicio del servidor (puerto 8097). ¿Ya lo actualizaste?'
            : '$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Mover a Series')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 120), children: [
        const Text('Serie', style: TextStyle(color: RM.pink, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        TextField(
          controller: _show,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: 'Nombre de la serie', prefixIcon: Icon(Icons.tv_rounded)),
        ),
        if (_existing.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final n in _existing
                .where((n) => n != _show.text.trim() &&
                    (_show.text.trim().isEmpty || n.toLowerCase().contains(_show.text.trim().toLowerCase().split(' ').first)))
                .take(6))
              ActionChip(
                avatar: const Icon(Icons.tv_rounded, size: 16),
                label: Text(n),
                onPressed: () => setState(() => _show.text = n),
              ),
          ]),
        ],
        const SizedBox(height: 6),
        Text(
          _existing.any((n) => n == _show.text.trim())
              ? 'Se agregan a la serie que ya tienes.'
              : 'Se creará una serie nueva con este nombre.',
          style: const TextStyle(color: Colors.white54, fontSize: 12.5),
        ),
        const SizedBox(height: 22),
        Row(children: [
          Text('${_rows.length} archivo${_rows.length == 1 ? '' : 's'}',
              style: const TextStyle(color: RM.pink, fontWeight: FontWeight.w800)),
          const Spacer(),
          const Text('Temp.   Cap.', style: TextStyle(color: Colors.white54, fontSize: 12.5)),
          const SizedBox(width: 6),
        ]),
        const SizedBox(height: 6),
        for (final r in _rows)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: RM.card,
              borderRadius: BorderRadius.circular(14),
              border: (r.s == null || r.e == null) ? Border.all(color: const Color(0xFFFF8A8A)) : null,
            ),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(width: 36, height: 54, child: NetImg(posterUrl(api, r.item, h: 160))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text((r.item.path ?? r.item.name).split('/').last,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(width: 8),
              _Num(r.season, () => setState(() {})),
              const SizedBox(width: 6),
              _Num(r.episode, () => setState(() {})),
            ]),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8A))),
          ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: GradientButton(
            icon: Icons.drive_file_move_rounded,
            onPressed: _busy || !_valid ? null : _move,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Text('Mover ${_rows.length} a Series'),
          ),
        ),
      ),
    );
  }
}

class _Num extends StatelessWidget {
  final TextEditingController c;
  final VoidCallback onChanged;
  const _Num(this.c, this.onChanged);
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 48,
        child: TextField(
          controller: c,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          onChanged: (_) => onChanged(),
          style: const TextStyle(fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
            fillColor: const Color(0xFF16223F),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          ),
        ),
      );
}
