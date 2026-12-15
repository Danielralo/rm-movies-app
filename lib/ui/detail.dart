import 'package:flutter/material.dart';

import '../api/models.dart';
import '../main.dart';
import 'cast.dart';
import 'delete.dart';
import 'downloads.dart';
import 'parental.dart';
import 'player.dart';
import 'widgets.dart';

class DetailPage extends StatefulWidget {
  final Item item;
  const DetailPage({super.key, required this.item});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late Item _it = widget.item;
  List<Item> _seasons = [], _episodes = [], _similar = [];
  Item? _next;
  int _season = 0;
  bool _loadingEps = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = apiOf(context);
    try {
      final it = await api.item(widget.item.id);
      if (!mounted) return;
      setState(() => _it = it);
      api.similar(it.id).then((s) {
        if (mounted) setState(() => _similar = s.where((x) => x.isMovie || x.isSeries).toList());
      }).catchError((_) {});
      if (it.isSeries) {
        final res = await Future.wait([api.seasons(it.id), api.nextUp(seriesId: it.id, limit: 1)]);
        if (!mounted) return;
        final seasons = res[0];
        final next = res[1].isNotEmpty ? res[1].first : null;
        var idx = 0;
        if (next != null) {
          final i = seasons.indexWhere((s) => s.id == next.seasonId);
          if (i >= 0) idx = i;
        }
        setState(() {
          _seasons = seasons;
          _next = next;
          _season = idx;
        });
        await _loadEpisodes();
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _loadEpisodes() async {
    if (_seasons.isEmpty) return;
    setState(() => _loadingEps = true);
    try {
      final eps = await apiOf(context).episodes(_it.id, seasonId: _seasons[_season].id);
      if (mounted) setState(() => _episodes = eps);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingEps = false);
    }
  }

  Future<void> _togglePlayed(Item it) async {
    final v = !it.played;
    try {
      await apiOf(context).setPlayed(it.id, v);
      setState(() {
        it.setUserData('Played', v);
        if (v) it.setUserData('PlaybackPositionTicks', 0);
      });
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _toggleFav() async {
    final v = !_it.favorite;
    try {
      await apiOf(context).setFavorite(_it.id, v);
      setState(() => _it.setUserData('IsFavorite', v));
      myListChanged.value++;
      if (mounted) toast(context, v ? 'Agregada a Mi lista' : 'Quitada de Mi lista');
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _reloadAfterPlay(Future<void> f) async {
    await f;
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final it = _it;
    final w = MediaQuery.sizeOf(context).width;
    final playTarget = it.isSeries ? _next ?? (_episodes.isNotEmpty ? _episodes.first : null) : it;
    final meta = [
      if (it.year != null) '${it.year}',
      if (it.officialRating != null) it.officialRating!,
      if (it.isMovie && it.runTimeTicks > 0) fmtDuration(it.runtime),
      if (it.isSeries && _seasons.isNotEmpty) '${_seasons.length} temporada${_seasons.length == 1 ? '' : 's'}',
    ];

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent, actions: [
        if (playTarget != null)
          IconButton(
            tooltip: 'Transmitir a la TV',
            icon: const Icon(Icons.cast_rounded),
            onPressed: () async {
              final t = playTarget;
              if (await showCastSheet(context, t, startTicks: t.positionTicks)) _load();
            },
          ),
        IconButton(
          tooltip: it.favorite ? 'Quitar de Mi lista' : 'Agregar a Mi lista',
          onPressed: _toggleFav,
          icon: Icon(it.favorite ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
              color: it.favorite ? RM.blue : null),
        ),
        if (it.isSeries || (canDeleteContent(context) && it.isMovie))
          PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'restrict' => toggleRestricted(context, it).then((_) => setState(() {})),
              'dlseason' => _downloadSeason(),
              'season' => _deleteSeason(),
              _ => _deleteThis(),
            },
            itemBuilder: (_) => [
              if (it.isSeries && _seasons.isNotEmpty)
                PopupMenuItem(
                  value: 'dlseason',
                  child: Row(children: [
                    const Icon(Icons.download_rounded),
                    const SizedBox(width: 12),
                    Text('Descargar ${_seasons[_season].name}'),
                  ]),
                ),
              if (canDeleteContent(context))
                PopupMenuItem(
                  value: 'restrict',
                  child: Row(children: [
                    Icon(isRestricted(it) ? Icons.lock_open_rounded : Icons.lock_rounded, color: RM.pink),
                    const SizedBox(width: 12),
                    Text(isRestricted(it) ? 'Quitar restricción' : 'Restringir (control parental)'),
                  ]),
                ),
              if (canDeleteContent(context) && it.isSeries && _seasons.isNotEmpty)
                PopupMenuItem(
                  value: 'season',
                  child: _menuRow(Icons.delete_sweep_rounded, 'Borrar ${_seasons[_season].name}'),
                ),
              if (canDeleteContent(context))
                PopupMenuItem(
                  value: 'all',
                  child: _menuRow(Icons.delete_forever_rounded, it.isSeries ? 'Borrar serie completa' : 'Borrar película'),
                ),
            ],
          ),
      ]),
      body: _error != null && it.raw.length < 5
          ? ErrorView(_error!, _load)
          : CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: (w * 0.75).clamp(280.0, 460.0),
                  child: Stack(fit: StackFit.expand, children: [
                    NetImg(backdropUrl(api, it), alignment: Alignment.topCenter),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x88000000), Colors.transparent, RM.bg],
                          stops: [0, 0.35, 1],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: 0,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(width: 100, height: 150, child: NetImg(posterUrl(api, it))),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(it.name,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, height: 1.05, letterSpacing: -0.6)),
                            const SizedBox(height: 6),
                            Text(meta.join('  ·  '), style: const TextStyle(color: Colors.white60, fontSize: 13)),
                            if (it.rating != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(children: [
                                  const Icon(Icons.star_rounded, color: RM.blue, size: 18),
                                  const SizedBox(width: 3),
                                  Text(it.rating!.toStringAsFixed(1), style: const TextStyle(fontWeight: FontWeight.w700)),
                                ]),
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(
                        child: GradientButton(
                          icon: Icons.play_arrow_rounded,
                          onPressed: playTarget == null
                              ? null
                              : () => _reloadAfterPlay(Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => _player(playTarget)))),
                          child: Text(_playLabel(playTarget), overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      if (playTarget != null) ...[
                        const SizedBox(width: 10),
                        IconButton.filledTonal(
                          tooltip: 'Transmitir a la TV',
                          style: IconButton.styleFrom(
                              fixedSize: const Size(50, 50),
                              backgroundColor: RM.pink.withValues(alpha: 0.25),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          onPressed: () async {
                            if (await showCastSheet(context, playTarget, startTicks: playTarget.positionTicks)) _load();
                          },
                          icon: const Icon(Icons.cast_rounded, color: RM.pink),
                        ),
                      ],
                      if (it.isMovie && it.progress > 0) ...[
                        const SizedBox(width: 10),
                        IconButton.filledTonal(
                          tooltip: 'Desde el inicio',
                          style: IconButton.styleFrom(
                              fixedSize: const Size(50, 50),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          onPressed: () => _reloadAfterPlay(Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => _player(it, fromStart: true)))),
                          icon: const Icon(Icons.replay_rounded),
                        ),
                      ],
                      if (it.isMovie) ...[
                        const SizedBox(width: 10),
                        DownloadButton(it),
                      ],
                    ]),
                    if (it.isMovie && it.progress > 0)
                      Padding(padding: const EdgeInsets.only(top: 10), child: ProgressLine(it.progress)),
                    if (canDeleteContent(context) && isRestricted(it))
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Row(children: [
                          const Icon(Icons.lock_rounded, size: 16, color: RM.pink),
                          const SizedBox(width: 6),
                          Text('Restringida: los perfiles con control parental no la ven',
                              style: TextStyle(color: RM.pink.withValues(alpha: 0.9), fontSize: 12.5)),
                        ]),
                      ),
                    if (it.isMovie && it.audioStreams.isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 14), child: _Languages(it)),
                    if (it.genres.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final g in it.genres)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                border: Border.all(color: RM.pink.withValues(alpha: 0.5)),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(g, style: const TextStyle(fontSize: 12, color: Color(0xFFFFD6EA))),
                            ),
                        ]),
                      ),
                    if ((it.overview ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: _Overview(it.overview!),
                      ),
                  ]),
                ),
              ),
              if (it.isSeries && _seasons.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 64,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                      itemCount: _seasons.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) => ChoiceChip(
                        label: Text(_seasons[i].name),
                        selected: _season == i,
                        showCheckmark: false,
                        onSelected: (_) {
                          setState(() => _season = i);
                          _loadEpisodes();
                        },
                      ),
                    ),
                  ),
                ),
                if (_loadingEps)
                  const SliverToBoxAdapter(
                      child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())))
                else
                  SliverList.builder(
                    itemCount: _episodes.length,
                    itemBuilder: (_, i) => _EpisodeTile(
                      ep: _episodes[i],
                      onPlay: () => _reloadAfterPlay(
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => _player(_episodes[i])))),
                      onToggle: () => _togglePlayed(_episodes[i]),
                      onLongPress: () => _episodeMenu(_episodes[i]),
                    ),
                  ),
              ],
              SliverToBoxAdapter(child: Shelf(title: 'Similares', items: _similar)),
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
            ]),
    );
  }

  Widget _menuRow(IconData icon, String text) => Row(children: [
        Icon(icon, color: const Color(0xFFFF8A8A)),
        const SizedBox(width: 12),
        Text(text),
      ]);

  Future<void> _deleteThis() async {
    if (await deleteItems(context, [_it]) > 0 && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _downloadSeason() async {
    if (_episodes.isEmpty) return;
    await startDownload(context, _episodes);
  }

  Future<void> _deleteSeason() async {
    final s = _seasons[_season];
    if (await deleteItems(context, [s]) > 0 && mounted) {
      if (_seasons.length == 1) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _seasons = [..._seasons]..removeAt(_season);
          _season = 0;
          _episodes = [];
        });
        _loadEpisodes();
      }
    }
  }

  Future<void> _episodeMenu(Item ep) async {
    final owner = canDeleteContent(context);
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('${ep.episodeLabel} · ${ep.name}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          ListTile(
            leading: Icon(ep.played ? Icons.remove_done_rounded : Icons.check_circle_outline_rounded),
            title: Text(ep.played ? 'Marcar como no visto' : 'Marcar como visto'),
            onTap: () => Navigator.pop(c, 'played'),
          ),
          ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Descargar para ver sin internet'),
            onTap: () => Navigator.pop(c, 'download'),
          ),
          if (owner)
            ListTile(
              leading: const Icon(Icons.delete_forever_rounded, color: Color(0xFFFF8A8A)),
              title: const Text('Borrar capítulo', style: TextStyle(color: Color(0xFFFF8A8A))),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
        ]),
      ),
    );
    if (!mounted) return;
    if (v == 'played') _togglePlayed(ep);
    if (v == 'download') startDownload(context, [ep]);
    if (v == 'delete' && await deleteItems(context, [ep]) > 0 && mounted) {
      setState(() => _episodes = _episodes.where((e) => e.id != ep.id).toList());
    }
  }

  Widget _player(Item it, {bool fromStart = false}) => PlayerPage(item: it, fromStart: fromStart);

  String _playLabel(Item? t) {
    if (t == null) return 'Ver';
    if (t.isEpisode) return '${t.progress > 0 ? 'Continuar' : 'Ver'} ${t.episodeLabel}';
    return t.progress > 0 ? 'Continuar' : 'Ver';
  }
}

class _Overview extends StatefulWidget {
  final String text;
  const _Overview(this.text);
  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => setState(() => _open = !_open),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Text(widget.text,
              maxLines: _open ? null : 4,
              overflow: _open ? null : TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.78), height: 1.45)),
        ),
      );
}

class _EpisodeTile extends StatelessWidget {
  final Item ep;
  final VoidCallback onPlay, onToggle, onLongPress;
  const _EpisodeTile({required this.ep, required this.onPlay, required this.onToggle, required this.onLongPress});
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return InkWell(
      onTap: onPlay,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 136,
              height: 76,
              child: Stack(fit: StackFit.expand, children: [
                NetImg(api.image(ep.id, tag: ep.primaryTag, maxWidth: 400), fallback: Icons.tv_rounded),
                if (ep.progress > 0) Positioned(left: 6, right: 6, bottom: 6, child: ProgressLine(ep.progress)),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${ep.indexNumber ?? ''}. ${ep.name}',
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(ep.runTimeTicks > 0 ? fmtDuration(ep.runtime) : '',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
              if ((ep.overview ?? '').isNotEmpty)
                Text(ep.overview!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 12, height: 1.3)),
            ]),
          ),
          IconButton(
            onPressed: onToggle,
            icon: Icon(ep.played ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
                color: ep.played ? RM.blue : Colors.white30),
          ),
        ]),
      ),
    );
  }
}


/// Idiomas de audio y subtítulos, con aviso de si está doblada al español.
class _Languages extends StatelessWidget {
  final Item it;
  const _Languages(this.it);

  @override
  Widget build(BuildContext context) {
    final dub = it.hasSpanishAudio == true;
    String names(List<MediaStream> l) {
      final n = <String>{for (final s in l) langName(s.language, s.title)}.toList();
      return n.isEmpty ? 'Ninguno' : n.join(', ');
    }

    final color = dub ? RM.blue : const Color(0xFFFFB86B);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(dub ? Icons.record_voice_over_rounded : Icons.voice_over_off_rounded, size: 16, color: color),
          const SizedBox(width: 6),
          Text(dub ? 'Doblada al español' : (it.hasSpanishSubs ? 'Sin doblaje · con subtítulos' : 'Sin doblaje'),
              style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ]),
      ),
      const SizedBox(height: 8),
      Text('Audio: ${names(it.audioStreams)}', style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
      if (it.subtitleStreams.isNotEmpty)
        Text('Subtítulos: ${names(it.subtitleStreams)}', style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
    ]);
  }
}
