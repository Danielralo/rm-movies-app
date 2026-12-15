import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import '../platform.dart';
import '../state/orientation.dart';
import '../state/session.dart';
import 'browse.dart';
import 'photos.dart';
import 'downloads.dart';
import 'look.dart';
import 'parental.dart';
import 'search.dart';
import 'update.dart';
import 'widgets.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  // Cambia cada vez que se entra a Fotos, para que siempre pida contraseña.
  int _photosKey = 0;
  static const _photosTab = 4; // 3 = Descargas

  @override
  void initState() {
    super.initState();
    // ¿Hay versión nueva en el servidor? (una vez al abrir la app)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) offerUpdate(context);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final owner = context.select<Session, bool>((s) => s.isOwner);
    final pages = <Widget>[
      const HomePage(),
      const BrowsePage(),
      const SearchPage(),
      const DownloadsPage(),
      if (owner) PhotosGate(key: ValueKey(_photosKey)),
    ];
    final tab = _tab.clamp(0, pages.length - 1);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || librarySelecting) return; // Atrás en Biblioteca solo quita la selección
        if (tab != 0) {
          setState(() => _tab = 0); // primero regresa a Inicio
        } else if (!isDesktop) {
          _confirmExit(); // en la laptop la ventana se cierra con la X
        }
      },
      child: _scaffold(tab, pages, owner),
    );
  }

  Future<void> _confirmExit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.exit_to_app_rounded, size: 36),
        title: const Text('¿Salir de RM Movies?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salir')),
        ],
      ),
    );
    if (ok == true) SystemNavigator.pop();
  }

  void _select(int i) => setState(() {
        if (i == _photosTab && _tab != _photosTab) _photosKey++;
        _tab = i;
      });

  List<({IconData icon, IconData selected, String label})> _dests(bool owner) => [
        (icon: Icons.home_outlined, selected: Icons.home_rounded, label: 'Inicio'),
        (icon: Icons.video_library_outlined, selected: Icons.video_library_rounded, label: 'Biblioteca'),
        (icon: Icons.search_rounded, selected: Icons.search_rounded, label: 'Buscar'),
        (icon: Icons.download_for_offline_outlined, selected: Icons.download_for_offline_rounded, label: 'Descargas'),
        if (owner) (icon: Icons.lock_outline_rounded, selected: Icons.photo_library_rounded, label: 'Fotos'),
      ];

  Widget _scaffold(int tab, List<Widget> pages, bool owner) {
    final body = IndexedStack(
      index: tab,
      // Fotos solo existe mientras está abierta: al salir se descarta todo.
      children: [
        for (var i = 0; i < pages.length; i++)
          // solo la pestaña visible recibe el teclado
          ExcludeFocus(
            excluding: i != tab,
            child: i == _photosTab && tab != _photosTab ? const SizedBox() : pages[i],
          ),
      ],
    );
    final dests = _dests(owner);
    if (isDesktop) {
      // Laptop: menú a la izquierda con la tormenta de fondo.
      final wide = MediaQuery.sizeOf(context).width >= 1100;
      return Scaffold(
        body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SideBackground(
            child: NavigationRail(
              extended: wide,
              minExtendedWidth: 210,
              backgroundColor: Colors.transparent,
              indicatorColor: RM.blue.withValues(alpha: 0.28),
              selectedIconTheme: const IconThemeData(color: RM.blue),
              labelType: wide ? NavigationRailLabelType.none : NavigationRailLabelType.all,
              selectedIndex: tab,
              onDestinationSelected: _select,
              leading: Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 20),
                child: wide
                    ? Text('RM MOVIES',
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            fontStyle: FontStyle.italic,
                            letterSpacing: 1.5,
                            color: Colors.white,
                            shadows: neonGlow()))
                    : Icon(Icons.movie_filter_rounded, color: RM.blue, size: 30, shadows: neonGlow()),
              ),
              destinations: [
                for (final d in dests)
                  NavigationRailDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: Text(d.label)),
              ],
            ),
          ),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        const NeonLine(),
        NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: _select,
          destinations: [
            for (final d in dests)
              NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: d.label),
          ],
        ),
      ]),
    );
  }
}

// =====================================================================
// INICIO
// =====================================================================
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Item> _hero = [], _resume = [], _next = [], _movies = [], _shows = [], _myList = [];
  List<(Library, List<Item>)> _family = [];
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    myListChanged.addListener(_loadMyList);
  }

  @override
  void dispose() {
    myListChanged.removeListener(_loadMyList);
    super.dispose();
  }

  Future<List<Item>> _fetchMyList(Jellyfin api) async => (await api.items(
          types: 'Movie,Series', favorite: true, sortBy: 'DateCreated,SortName', sortOrder: 'Descending', limit: 40))
      .items;

  Future<void> _loadMyList() async {
    try {
      final l = await _fetchMyList(context.read<Session>().api!);
      if (mounted) setState(() => _myList = l);
    } catch (_) {}
  }

  /// Jellyfin agrupa lo nuevo por temporada ("Temporada 2"); aquí se
  /// cambia cada temporada o capítulo por su serie, sin repetir.
  Future<List<Item>> _asSeries(Jellyfin api, List<Item> list) async {
    final seen = <String>{};
    final out = <Future<Item?>>[];
    for (final it in list) {
      final id = it.type == 'Series' ? it.id : it.seriesId;
      if (id == null || !seen.add(id)) continue;
      out.add(it.type == 'Series' ? Future.value(it) : api.item(id).then<Item?>((v) => v).catchError((_) => null));
    }
    return (await Future.wait(out)).whereType<Item>().toList();
  }

  Future<void> _load() async {
    final s = context.read<Session>();
    final api = s.api!;
    setState(() => _error = null);
    try {
      final results = await Future.wait([
        api.resume(),
        api.nextUp(),
        for (final l in s.movieLibs) api.latest(l.id, limit: 20),
        for (final l in s.showLibs) api.latest(l.id, limit: 20),
        for (final l in s.familyLibs) api.latest(l.id, limit: 20).catchError((_) => <Item>[]),
        _fetchMyList(api).catchError((_) => <Item>[]),
      ]);
      final nm = s.movieLibs.length;
      final movies = [for (final r in results.sublist(2, 2 + nm)) ...r];
      final ns = s.showLibs.length;
      final shows = await _asSeries(api, [for (final r in results.sublist(2 + nm, 2 + nm + ns)) ...r]);
      final fam = s.familyLibs;
      final family = [for (var i = 0; i < fam.length; i++) (fam[i], results[2 + nm + ns + i])];
      final hero = [...movies.take(4), ...shows.take(3)].where((i) => i.backdropTag != null).toList()..shuffle();
      if (!mounted) return;
      setState(() {
        _resume = results[0];
        _next = results[1];
        _movies = movies;
        _shows = shows;
        _family = family;
        _myList = results.last;
        _hero = hero.take(6).toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _movies.isEmpty) {
      return ErrorView(
        'No hay conexión con el servidor. '
        'Lo que descargaste lo puedes ver en la pestaña Descargas.',
        _load,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: RM.blue,
      child: CustomScrollView(slivers: [
        // tus fotos con el nombre en neón; tu perfil arriba a la derecha
        SliverToBoxAdapter(
          child: SafeArea(
            bottom: false,
            child: HeroBanner(
              height: isDesktop ? 300 : 210,
              subtitle: 'Mi Cine',
              action: IconButton(
                tooltip: 'Tu perfil',
                onPressed: () => _profile(context),
                icon: const Icon(Icons.account_circle_outlined, size: 28, color: Colors.white),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(child: _Hero(items: _hero)),
        SliverToBoxAdapter(child: Shelf(title: 'Seguir viendo', items: _resume, wide: true)),
        SliverToBoxAdapter(child: Shelf(title: 'Siguiente episodio', items: _next, wide: true)),
        SliverToBoxAdapter(child: Shelf(title: 'Mi lista', items: _myList)),
        SliverToBoxAdapter(child: Shelf(title: 'Películas nuevas', items: _movies)),
        SliverToBoxAdapter(child: Shelf(title: 'Series nuevas', items: _shows)),
        for (final (lib, items) in _family)
          SliverToBoxAdapter(
            child: Shelf(
              title: lib.name,
              items: items,
              wide: true,
              onMore: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LibraryPage(library: lib))),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ]),
    );
  }

  Future<void> _profile(BuildContext context) async {
    final s = context.read<Session>();
    var portrait = await Orient.appLocked();
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: CircleAvatar(
                backgroundColor: RM.pink.withValues(alpha: 0.3),
                child: Text(s.user!.name.isEmpty ? '?' : s.user!.name[0].toUpperCase()),
              ),
              title: Text(s.user!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${s.lastUrl}  ·  RM Movies v${Jellyfin.version}',
                  style: const TextStyle(color: Colors.white54)),
            ),
            const Divider(height: 24),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Actualizar bibliotecas'),
              onTap: () {
                Navigator.pop(c);
                s.refresh().then((_) => _load());
              },
            ),
            if (s.user!.isAdmin)
              ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Control parental'),
                onTap: () {
                  Navigator.pop(c);
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ParentalPage()));
                },
              ),
            if (!isDesktop)
            SwitchListTile(
              secondary: const Icon(Icons.screen_lock_portrait_rounded),
              title: const Text('Bloquear en vertical'),
              subtitle: const Text('La app no gira (el reproductor sigue en horizontal)',
                  style: TextStyle(color: Colors.white54)),
              value: portrait,
              onChanged: (v) {
                setSheet(() => portrait = v);
                Orient.setAppLocked(v);
              },
            ),
            if (!isDesktop)
            ListTile(
              leading: const Icon(Icons.system_update_rounded),
              title: const Text('Buscar actualización'),
              onTap: () {
                Navigator.pop(c);
                offerUpdate(context, quiet: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: Color(0xFFFF8A8A)),
              title: const Text('Cerrar sesión'),
              onTap: () {
                Navigator.pop(c);
                s.logout();
              },
            ),
          ]),
        ),
      )),
    );
  }
}

class _Hero extends StatefulWidget {
  final List<Item> items;
  const _Hero({required this.items});
  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  final _pc = PageController();
  Timer? _t;
  int _i = 0;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 7), (_) {
      if (widget.items.length < 2 || !_pc.hasClients) return;
      _pc.animateToPage((_i + 1) % widget.items.length,
          duration: const Duration(milliseconds: 700), curve: Curves.easeInOutCubic);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final size = MediaQuery.sizeOf(context);
    final h = isDesktop ? (size.height * 0.56).clamp(340.0, 520.0) : (size.width * 0.95).clamp(320.0, 520.0);
    // tarjeta con orilla de neón, igual que el encabezado
    return Container(
      height: h,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: RM.pink.withValues(alpha: 0.45), width: 1.2),
        boxShadow: [BoxShadow(color: RM.pink.withValues(alpha: 0.16), blurRadius: 26)],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        if (widget.items.isEmpty)
          Positioned.fill(child: Image.asset('assets/look/tormenta.jpg', errorBuilder: (_, __, ___) => const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF14163A), Color(0xFF4A2A8A)]))),  fit: BoxFit.cover, alignment: const Alignment(0, 0.05), color: Colors.black45, colorBlendMode: BlendMode.darken))
        else
          PageView.builder(
            controller: _pc,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _i = i),
            itemBuilder: (_, i) {
              final it = widget.items[i];
              return GestureDetector(
                onTap: () => openItem(context, it),
                child: Stack(fit: StackFit.expand, children: [
                  NetImg(backdropUrl(api, it), alignment: Alignment.topCenter),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Colors.transparent, Color(0xCC060914), RM.bg],
                        stops: [0, 0.3, 0.78, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 26,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                            color: RM.pink.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(8)),
                        child: Text(it.isSeries ? 'SERIE' : 'PELÍCULA',
                            style: const TextStyle(fontSize: 10.5, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: RM.pink)),
                      ),
                      const SizedBox(height: 8),
                      Text(it.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, height: 1.05, letterSpacing: -0.8)),
                      const SizedBox(height: 6),
                      Text(
                        [if (it.year != null) '${it.year}', ...it.genres.take(2), if (it.rating != null) '★ ${it.rating!.toStringAsFixed(1)}']
                            .join('  ·  '),
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 13),
                      ),
                      const SizedBox(height: 14),
                      Row(children: [
                        GradientButton(
                          icon: Icons.play_arrow_rounded,
                          onPressed: () => it.isSeries ? openItem(context, it) : playItem(context, it),
                          child: Text(it.progress > 0 ? 'Continuar' : 'Ver'),
                        ),
                        const SizedBox(width: 10),
                        IconButton.filledTonal(
                          style: IconButton.styleFrom(
                              backgroundColor: Colors.white12, fixedSize: const Size(50, 50),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          onPressed: () => openItem(context, it),
                          icon: const Icon(Icons.info_outline_rounded),
                        ),
                      ]),
                    ]),
                  ),
                ]),
              );
            },
          ),
        if (widget.items.length > 1)
          Positioned(
            right: 20,
            bottom: 40,
            child: Row(children: [
              for (var i = 0; i < widget.items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.only(left: 4),
                  width: i == _i ? 16 : 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: i == _i ? RM.blue : Colors.white30,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}
