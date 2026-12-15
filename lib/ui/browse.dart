import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/models.dart';
import '../main.dart';
import '../state/session.dart';
import 'delete.dart';
import 'organize.dart';
import 'widgets.dart';

/// Qué se muestra en la Biblioteca.
enum BrowseKind { all, movies, shows }

extension on BrowseKind {
  String get types => switch (this) { BrowseKind.all => 'Movie,Series', BrowseKind.movies => 'Movie', BrowseKind.shows => 'Series' };
  String get label => switch (this) { BrowseKind.all => 'Todo', BrowseKind.movies => 'Películas', BrowseKind.shows => 'Series' };
}

class _Sort {
  final String label, by, order;
  const _Sort(this.label, this.by, this.order);
}

const _sorts = [
  _Sort('Recientes', 'DateCreated,SortName', 'Descending'),
  _Sort('A – Z', 'SortName', 'Ascending'),
  _Sort('Año', 'ProductionYear,SortName', 'Descending'),
  _Sort('Calificación', 'CommunityRating,SortName', 'Descending'),
  _Sort('Al azar', 'Random', 'Ascending'),
];

/// Ventana con TODAS tus películas y series: filtro Todo / Películas / Series,
/// orden, "Sin ver" y vista de cuadrícula o de lista.
/// true mientras hay selección en Biblioteca (Atrás la quita en vez de salir).
bool librarySelecting = false;

class BrowsePage extends StatefulWidget {
  final BrowseKind initial;
  const BrowsePage({super.key, this.initial = BrowseKind.all});
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> with AutomaticKeepAliveClientMixin {
  final _items = <Item>[];
  int _total = 0;
  int? _nMovies, _nShows;
  bool _loading = false;
  String? _error;
  int _sort = 0;
  bool _unwatched = false;
  bool _noDub = false; // solo películas sin audio en español
  bool _myList = false; // solo lo de Mi lista
  bool _list = false;
  late BrowseKind _kind = widget.initial;
  int _seq = 0;
  final _sc = ScrollController();
  final _sel = <String>{};

  @override
  bool get wantKeepAlive => true;

  /// Solo tu usuario (administrador) puede reorganizar archivos.
  bool get _canOrganize => context.read<Session>().user?.isAdmin == true;
  bool get _selecting => _sel.isNotEmpty;

  void _toggle(Item it) {
    setState(() => _sel.contains(it.id) ? _sel.remove(it.id) : _sel.add(it.id));
  }

  VoidCallback? _tapFor(Item it) => _selecting ? () => _toggle(it) : null;
  VoidCallback? _longFor(Item it) => _canOrganize ? () => _toggle(it) : null;
  bool? _selFor(Item it) => _selecting ? _sel.contains(it.id) : null;

  List<Item> get _selItems => _items.where((i) => _sel.contains(i.id)).toList();
  bool get _onlyMovies => _selItems.every((i) => i.isMovie);

  Future<void> _deleteSelected() async {
    final n = await deleteItems(context, _selItems);
    if (n > 0 && mounted) {
      setState(() => _sel.clear());
      await Future.delayed(const Duration(milliseconds: 800));
      if (mounted) {
        _counts();
        _reload();
      }
    }
  }

  Future<void> _moveSelected() async {
    final items = _selItems;
    if (items.isEmpty) return;
    if (!_onlyMovies) {
      toast(context, 'Solo se pueden mover películas a Series.');
      return;
    }
    final moved = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => MoveToSeriesPage(items: items)));
    if (moved == true && mounted) {
      setState(() => _sel.clear());
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) {
        _counts();
        _reload();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 800) _more();
    });
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _list = p.getBool('libList') ?? false);
    });
    _counts();
    _reload();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _counts() async {
    final api = apiOf(context);
    try {
      final r = await Future.wait([api.items(types: 'Movie', limit: 0), api.items(types: 'Series', limit: 0)]);
      if (mounted) setState(() {
        _nMovies = r[0].total;
        _nShows = r[1].total;
      });
    } catch (_) {}
  }

  Future<void> _reload() async {
    _seq++;
    setState(() {
      _items.clear();
      _total = 0;
      _loading = false;
      _sel.clear();
    });
    if (_sc.hasClients) _sc.jumpTo(0);
    await _more(force: true);
  }

  Future<void> _more({bool force = false}) async {
    if (_loading || (!force && _items.length >= _total)) return;
    final seq = _seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = _sorts[_sort];
      if (_noDub) {
        // se revisan las pistas de audio de todas las películas de una vez
        final r = await apiOf(context).items(
          types: 'Movie',
          sortBy: s.by,
          sortOrder: s.order,
          limit: 2000,
          played: _unwatched ? false : null,
          favorite: _myList ? true : null,
          extraFields: 'MediaStreams',
        );
        if (!mounted || seq != _seq) return;
        final list = r.items.where((i) => i.hasSpanishAudio != true).toList();
        setState(() {
          _items
            ..clear()
            ..addAll(list);
          _total = list.length;
        });
        return;
      }
      final r = await apiOf(context).items(
        types: _kind.types,
        sortBy: s.by,
        sortOrder: s.order,
        start: _items.length,
        limit: 80,
        played: _unwatched ? false : null,
        favorite: _myList ? true : null,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        _items.addAll(r.items);
        _total = r.total;
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = '$e');
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  void _setList(bool v) {
    setState(() => _list = v);
    SharedPreferences.getInstance().then((p) => p.setBool('libList', v));
  }

  String _count(BrowseKind k) {
    final n = switch (k) {
      BrowseKind.all => (_nMovies == null || _nShows == null) ? null : _nMovies! + _nShows!,
      BrowseKind.movies => _nMovies,
      BrowseKind.shows => _nShows,
    };
    return n == null ? k.label : '${k.label}  $n';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final w = MediaQuery.sizeOf(context).width;
    final cols = (w / 130).floor().clamp(3, 8);
    final body = SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: RM.blue,
        onRefresh: () async {
          _counts();
          await _reload();
        },
        child: CustomScrollView(controller: _sc, slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
              child: _selecting
                  ? Row(children: [
                      IconButton(onPressed: () => setState(_sel.clear), icon: const Icon(Icons.close_rounded)),
                      Text('${_sel.length} seleccionada${_sel.length == 1 ? '' : 's'}',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() => _sel.addAll(_items.map((i) => i.id))),
                        child: const Text('Todas'),
                      ),
                    ])
                  : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                const Text('Biblioteca', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: -0.8)),
                const SizedBox(width: 10),
                if (_total > 0)
                  Text('$_total', style: const TextStyle(color: RM.pink, fontWeight: FontWeight.w700)),
                const Spacer(),
                IconButton(
                  tooltip: _list ? 'Ver como cuadrícula' : 'Ver como lista',
                  onPressed: () => _setList(!_list),
                  icon: Icon(_list ? Icons.grid_view_rounded : Icons.view_list_rounded),
                ),
              ]),
            ),
          ),
          // Todo / Películas / Series
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 2),
              child: SegmentedButton<BrowseKind>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: RM.blue.withValues(alpha: 0.22),
                  selectedForegroundColor: RM.blue,
                  side: const BorderSide(color: Colors.white12),
                ),
                segments: [
                  for (final k in BrowseKind.values)
                    ButtonSegment(value: k, label: Text(_count(k), maxLines: 1, overflow: TextOverflow.fade, softWrap: false)),
                ],
                selected: {_kind},
                onSelectionChanged: (v) {
                  setState(() {
                    _kind = v.first;
                    if (_kind == BrowseKind.shows) _noDub = false;
                  });
                  _reload();
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                children: [
                  FilterChip(
                    label: const Text('Mi lista'),
                    selected: _myList,
                    showCheckmark: false,
                    avatar: Icon(_myList ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 18),
                    onSelected: (v) {
                      setState(() => _myList = v);
                      _reload();
                    },
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Sin ver'),
                    selected: _unwatched,
                    showCheckmark: false,
                    avatar: Icon(_unwatched ? Icons.visibility_off_rounded : Icons.visibility_outlined, size: 18),
                    onSelected: (v) {
                      setState(() => _unwatched = v);
                      _reload();
                    },
                  ),
                  const SizedBox(width: 8),
                  if (_kind != BrowseKind.shows) ...[
                    FilterChip(
                      label: const Text('Sin doblaje'),
                      selected: _noDub,
                      showCheckmark: false,
                      avatar: Icon(_noDub ? Icons.voice_over_off_rounded : Icons.record_voice_over_outlined, size: 18),
                      onSelected: (v) {
                        setState(() => _noDub = v);
                        _reload();
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  for (var i = 0; i < _sorts.length; i++) ...[
                    ChoiceChip(
                      label: Text(_sorts[i].label),
                      selected: _sort == i,
                      showCheckmark: false,
                      onSelected: (_) {
                        setState(() => _sort = i);
                        _reload();
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
          if (_error != null && _items.isEmpty)
            SliverFillRemaining(child: ErrorView(_error!, _reload))
          else if (_list)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
              sliver: SliverList.builder(
                  itemCount: _items.length,
                  itemBuilder: (_, i) => _Row(_items[i],
                      selected: _selFor(_items[i]), onTap: _tapFor(_items[i]), onLongPress: _longFor(_items[i]))),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  childAspectRatio: 0.52,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 6,
                ),
                itemCount: _items.length,
                itemBuilder: (_, i) => PosterCard(_items[i],
                    width: double.infinity,
                    selected: _selFor(_items[i]),
                    onTap: _tapFor(_items[i]),
                    onLongPress: _longFor(_items[i])),
              ),
            ),
          if (_selecting) const SliverToBoxAdapter(child: SizedBox(height: 90)),
          if (_loading)
            const SliverToBoxAdapter(
                child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))),
        ]),
      ),
    );
    librarySelecting = _selecting;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_sel.clear);
      },
      child: Stack(children: [
        body,
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          left: 20,
          right: 20,
          bottom: _selecting ? 16 : -90,
          child: Row(children: [
            Expanded(
              child: GradientButton(
                icon: Icons.drive_file_move_rounded,
                onPressed: _selecting && _onlyMovies ? _moveSelected : null,
                child: Text('Mover ${_sel.length} a Series', overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 10),
            IconButton.filled(
              tooltip: 'Borrar',
              style: IconButton.styleFrom(
                fixedSize: const Size(54, 54),
                backgroundColor: const Color(0xFFE5534B),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _selecting ? _deleteSelected : null,
              icon: const Icon(Icons.delete_rounded),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Renglón de la vista de lista.
class _Row extends StatelessWidget {
  final Item it;
  final bool? selected;
  final VoidCallback? onTap, onLongPress;
  const _Row(this.it, {this.selected, this.onTap, this.onLongPress});
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final info = [
      it.isSeries ? 'Serie' : 'Película',
      if (it.year != null) '${it.year}',
      if (it.isMovie && it.runTimeTicks > 0) fmtDuration(it.runtime),
      if (it.isSeries && (it.childCount ?? 0) > 0) '${it.childCount} temp.',
    ].join('  ·  ');
    final unplayed = it.unplayedCount ?? 0;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onTap: onTap ?? () => openItem(context, it),
      onLongPress: onLongPress,
      selected: selected == true,
      selectedTileColor: RM.blue.withValues(alpha: 0.15),
      leading: selected != null
          ? Icon(selected! ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: selected! ? RM.blue : Colors.white54)
          : ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: 44, height: 66, child: NetImg(posterUrl(api, it, h: 200))),
      ),
      title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(info, style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
        if (it.progress > 0) Padding(padding: const EdgeInsets.only(top: 6, right: 40), child: ProgressLine(it.progress)),
      ]),
      trailing: it.played
          ? const Icon(Icons.check_circle_rounded, color: RM.blue)
          : (it.isSeries && unplayed > 0)
              ? Text('$unplayed sin ver', style: const TextStyle(color: RM.pink, fontSize: 12, fontWeight: FontWeight.w700))
              : (it.rating != null
                  ? Text('★ ${it.rating!.toStringAsFixed(1)}', style: const TextStyle(color: Colors.white60, fontSize: 12.5))
                  : null),
    );
  }
}

/// Todos los videos de una biblioteca de videos caseros (p. ej. "Familia").
class LibraryPage extends StatefulWidget {
  final Library library;
  const LibraryPage({super.key, required this.library});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _items = <Item>[];
  int _total = 0;
  bool _loading = false, _oldest = false;
  String? _error;
  final _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 800) _more();
    });
    _reload();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _items.clear();
    _total = 0;
    await _more(force: true);
  }

  Future<void> _more({bool force = false}) async {
    if (_loading || (!force && _items.length >= _total)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await apiOf(context).items(
        parentId: widget.library.id,
        types: 'Video',
        sortBy: 'PremiereDate,DateCreated,SortName',
        sortOrder: _oldest ? 'Ascending' : 'Descending',
        start: _items.length,
        limit: 60,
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

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final cols = (w / 260).floor().clamp(1, 5);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.library.name),
        actions: [
          IconButton(
            tooltip: _oldest ? 'Más recientes primero' : 'Más antiguos primero',
            icon: Icon(_oldest ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded),
            onPressed: () {
              setState(() => _oldest = !_oldest);
              _reload();
            },
          ),
        ],
      ),
      body: _error != null && _items.isEmpty
          ? ErrorView(_error!, _reload)
          : RefreshIndicator(
              color: RM.blue,
              onRefresh: _reload,
              child: _items.isEmpty && !_loading
                  ? ListView(children: const [
                      SizedBox(height: 160),
                      Center(child: Text('Aún no hay videos', style: TextStyle(color: Colors.white38))),
                    ])
                  : GridView.builder(
                      controller: _sc,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols, childAspectRatio: 1.25, crossAxisSpacing: 12, mainAxisSpacing: 8),
                      itemCount: _items.length + (_loading ? 1 : 0),
                      itemBuilder: (_, i) => i >= _items.length
                          ? const Center(child: CircularProgressIndicator())
                          : WideCard(_items[i], width: double.infinity),
                    ),
            ),
    );
  }
}
