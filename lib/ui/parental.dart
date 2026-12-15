import 'package:flutter/material.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import 'widgets.dart';

/// Opciones de clasificación máxima (valores de Jellyfin; en México: B = 12, B-15 = 15, C = 18).
const _ratings = <(int?, String)>[
  (null, 'Sin límite de edad'),
  (0, 'Solo para todos (AA / A)'),
  (12, 'Hasta B (12 años)'),
  (15, 'Hasta B-15 (15 años)'),
];

bool isRestricted(Item it) => it.tags.any((t) => t.toLowerCase() == Jellyfin.restrictedTag);

/// Pone o quita "restringido" a una película o serie. Devuelve el nuevo estado.
Future<bool?> toggleRestricted(BuildContext context, Item it) async {
  final on = !isRestricted(it);
  try {
    await apiOf(context).setRestricted(it.id, on);
    final tags = it.tags..removeWhere((t) => t.toLowerCase() == Jellyfin.restrictedTag);
    if (on) tags.add(Jellyfin.restrictedTag);
    it.raw['Tags'] = tags;
    if (context.mounted) {
      toast(context, on ? 'Restringida: los perfiles con control ya no la ven' : 'Ya no está restringida');
    }
    return on;
  } catch (e) {
    if (context.mounted) toast(context, 'No se pudo cambiar: $e');
    return null;
  }
}

/// Página del dueño: a quién se le aplican las restricciones y qué está restringido.
class ParentalPage extends StatefulWidget {
  const ParentalPage({super.key});
  @override
  State<ParentalPage> createState() => _ParentalPageState();
}

class _ParentalPageState extends State<ParentalPage> {
  List<Map<String, dynamic>> _users = [];
  List<Item> _restricted = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = apiOf(context);
    try {
      final r = await Future.wait([api.users(), api.restrictedItems()]);
      if (!mounted) return;
      setState(() {
        _users = (r[0] as List<Map<String, dynamic>>)
            .where((u) => (u['Policy'] as Map?)?['IsAdministrator'] != true)
            .toList();
        _restricted = r[1] as List<Item>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Map<String, dynamic> _policy(Map<String, dynamic> u) => (u['Policy'] as Map).cast<String, dynamic>();

  bool _isControlled(Map<String, dynamic> u) =>
      ((_policy(u)['BlockedTags'] as List?) ?? const []).any((t) => '$t'.toLowerCase() == Jellyfin.restrictedTag);

  Future<void> _update(Map<String, dynamic> u, void Function(Map<String, dynamic> p) change) async {
    final p = Map<String, dynamic>.from(_policy(u));
    change(p);
    try {
      await apiOf(context).setPolicy(u['Id'] as String, p);
      setState(() => u['Policy'] = p);
    } catch (e) {
      if (mounted) toast(context, 'No se pudo guardar: $e');
    }
  }

  Future<void> _setControlled(Map<String, dynamic> u, bool on) => _update(u, (p) {
        final tags = [for (final t in (p['BlockedTags'] as List? ?? const [])) '$t']
          ..removeWhere((t) => t.toLowerCase() == Jellyfin.restrictedTag);
        if (on) tags.add(Jellyfin.restrictedTag);
        p['BlockedTags'] = tags;
      });

  Future<void> _setRating(Map<String, dynamic> u, int? v) => _update(u, (p) => p['MaxParentalRating'] = v);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Control parental')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorView(_error!, _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
                    const Text(
                      'Marca series o películas como "Restringida" (menú ⋮ en su ficha). '
                      'Los perfiles con control activado no las ven en ningún lado: ni en Inicio, ni en Biblioteca, ni en Buscar.',
                      style: TextStyle(color: Colors.white60, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    const _H('Perfiles'),
                    for (final u in _users) _userCard(u),
                    const SizedBox(height: 18),
                    _H('Títulos restringidos (${_restricted.length})'),
                    if (_restricted.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('Todavía no hay ninguno. Abre una serie o película → ⋮ → Restringir.',
                            style: TextStyle(color: Colors.white54)),
                      ),
                    for (final it in _restricted)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(width: 40, height: 60, child: NetImg(posterUrl(apiOf(context), it))),
                        ),
                        title: Text(it.name),
                        subtitle: Text(it.isSeries ? 'Serie' : 'Película', style: const TextStyle(color: Colors.white54)),
                        trailing: TextButton(
                          onPressed: () async {
                            if (await toggleRestricted(context, it) == false) {
                              setState(() => _restricted.remove(it));
                            }
                          },
                          child: const Text('Permitir'),
                        ),
                        onTap: () => openItem(context, it),
                      ),
                  ]),
                ),
    );
  }

  Widget _userCard(Map<String, dynamic> u) {
    final p = _policy(u);
    final controlled = _isControlled(u);
    final rating = (p['MaxParentalRating'] as num?)?.toInt();
    final known = _ratings.any((r) => r.$1 == rating);
    return Card(
      color: RM.card,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: controlled,
            onChanged: (v) => _setControlled(u, v),
            title: Text('${u['Name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            subtitle: Text(controlled ? 'No ve lo restringido' : 'Ve todo lo de sus bibliotecas',
                style: TextStyle(color: controlled ? RM.blue : Colors.white54)),
          ),
          Row(children: [
            const Icon(Icons.shield_outlined, size: 18, color: Colors.white54),
            const SizedBox(width: 8),
            const Text('Edad máxima:', style: TextStyle(color: Colors.white70)),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<int?>(
                isExpanded: true,
                value: known ? rating : null,
                underline: const SizedBox(),
                items: [
                  for (final r in _ratings) DropdownMenuItem(value: r.$1, child: Text(r.$2)),
                ],
                onChanged: (v) => _setRating(u, v),
              ),
            ),
          ]),
          if (rating != null)
            const Text('Ojo: lo que no tiene clasificación sigue apareciendo; para eso usa "Restringir".',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _H extends StatelessWidget {
  final String t;
  const _H(this.t);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t, style: const TextStyle(color: RM.pink, fontWeight: FontWeight.w800, letterSpacing: 0.3)),
      );
}
