import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Solo el dueño (administrador) puede borrar. El servidor también lo exige:
/// a los demás usuarios Jellyfin les niega el borrado aunque lo intenten.
bool canDeleteContent(BuildContext context) => context.read<Session>().user?.isAdmin == true;

String _what(Item it) => switch (it.type) {
      'Movie' => 'la película',
      'Series' => 'la serie completa (todas sus temporadas)',
      'Season' => 'la temporada',
      'Episode' => 'el capítulo',
      _ => '',
    };

/// Pregunta y borra para siempre del servidor. Devuelve cuántos se borraron.
Future<int> deleteItems(BuildContext context, List<Item> items) async {
  if (items.isEmpty || !canDeleteContent(context)) return 0;
  final one = items.length == 1 ? items.first : null;
  final title = one != null ? 'Borrar ${_what(one)}' : 'Borrar ${items.length} elementos';
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.delete_forever_rounded, size: 40, color: Color(0xFFFF8A8A)),
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (one != null)
          Text(one.isEpisode ? '${one.seriesName ?? ''} · ${one.episodeLabel} · ${one.name}' : one.name,
              style: const TextStyle(fontWeight: FontWeight.w700))
        else
          ...items.take(6).map((i) => Text('• ${i.name}', maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (items.length > 6) Text('… y ${items.length - 6} más'),
        const SizedBox(height: 12),
        const Text('Se borra del servidor para siempre (archivos incluidos). No se puede deshacer.',
            style: TextStyle(color: Colors.white70)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE5534B), foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Borrar'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return 0;
  final api = apiOf(context);
  var done = 0;
  final errors = <String>[];
  for (final it in items) {
    try {
      await api.deleteItem(it.id);
      done++;
    } catch (e) {
      errors.add('${it.name}: $e');
    }
  }
  if (context.mounted) {
    toast(context, errors.isEmpty ? 'Borrado${done == 1 ? '' : 's'} $done' : 'Borrados $done · fallaron ${errors.length}');
  }
  return done;
}
