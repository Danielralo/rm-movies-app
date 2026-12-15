import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../main.dart';
import '../state/downloads.dart';
import 'player.dart';
import 'widgets.dart';
import '../platform.dart';

/// Agrega a descargas. Si estás con datos móviles, pregunta antes.
Future<void> startDownload(BuildContext context, List<Item> list) async {
  final dl = context.read<Downloads>();
  final todo = list.where((i) => (i.isMovie || i.isEpisode) && !dl.has(i.id)).toList();
  if (todo.isEmpty) {
    toast(context, 'Ya está en Descargas');
    return;
  }
  final net = await Connectivity().checkConnectivity();
  final wifi = net.contains(ConnectivityResult.wifi) || net.contains(ConnectivityResult.ethernet);
  if (!wifi && context.mounted) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.signal_cellular_alt_rounded, size: 36),
        title: const Text('Estás con datos móviles'),
        content: Text(todo.length == 1
            ? 'Una película pesa entre 1 y 3 GB. ¿Descargar de todos modos?'
            : 'Son ${todo.length} videos y pueden pesar varios GB. ¿Descargar de todos modos?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Esperar al Wi-Fi')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Descargar')),
        ],
      ),
    );
    if (ok != true) return;
  }
  final n = await dl.add(todo);
  if (context.mounted) {
    toast(context, n == 1 ? 'Descargando… (míralo en Descargas)' : 'Descargando $n videos… (míralos en Descargas)');
  }
}

Future<void> playDownload(BuildContext context, Download d) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlayerPage(item: d.toItem(), offline: d)));

Future<void> confirmRemoveDownload(BuildContext context, Download d) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Quitar $delDevice'),
      content: Text('${d.title}\n\nSe borra solo $delDevice; en el servidor sigue igual.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Quitar')),
      ],
    ),
  );
  if (ok == true && context.mounted) await context.read<Downloads>().remove(d.id);
}

/// Botón de descarga para la ficha de una película (muestra el avance).
class DownloadButton extends StatelessWidget {
  final Item item;
  const DownloadButton(this.item, {super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.select<Downloads, (String?, double)>((s) {
      final x = s.byId(item.id);
      return (x?.status, x?.progress ?? 0);
    });
    final status = d.$1;
    final style = IconButton.styleFrom(
      fixedSize: const Size(50, 50),
      backgroundColor: status == 'done' ? RM.blue.withValues(alpha: 0.25) : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
    final Widget icon = switch (status) {
      null => const Icon(Icons.download_rounded),
      'done' => const Icon(Icons.download_done_rounded, color: RM.blue),
      'error' => const Icon(Icons.refresh_rounded, color: Color(0xFFFFB86B)),
      _ => SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(value: d.$2 > 0 ? d.$2 : null, strokeWidth: 2.6, color: RM.blue),
        ),
    };
    return IconButton.filledTonal(
      tooltip: status == null ? 'Descargar para ver sin internet' : 'Descargas',
      style: style,
      onPressed: () {
        final dl = context.read<Downloads>();
        if (status == null) {
          startDownload(context, [item]);
        } else if (status == 'error') {
          dl.resume();
        } else if (status == 'done') {
          final x = dl.byId(item.id);
          if (x != null) confirmRemoveDownload(context, x);
        } else {
          toast(context, 'Descargando ${(d.$2 * 100).toStringAsFixed(0)} %');
        }
      },
      icon: icon,
    );
  }
}

// =====================================================================
// PESTAÑA DESCARGAS
// =====================================================================
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dl = context.watch<Downloads>();
    final list = [...dl.items]..sort((a, b) {
        final ka = a.isEpisode ? '${a.seriesName}${(a.season ?? 0) * 1000 + (a.episode ?? 0)}'.padRight(60) : a.name;
        final kb = b.isEpisode ? '${b.seriesName}${(b.season ?? 0) * 1000 + (b.episode ?? 0)}'.padRight(60) : b.name;
        return ka.toLowerCase().compareTo(kb.toLowerCase());
      });
    final errors = list.where((d) => d.status == 'error' || d.status == 'paused').length;
    return SafeArea(
      bottom: false,
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
            child: Row(children: [
              const Text('Descargas', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: -0.8)),
              const Spacer(),
              if (errors > 0)
                TextButton.icon(
                  onPressed: dl.resume,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Reintentar'),
                ),
            ]),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              list.isEmpty
                  ? ''
                  : '${list.where((d) => d.done).length} listas para ver sin internet · ${fmtBytes(dl.doneBytes)} $enDevice',
              style: const TextStyle(color: Colors.white54),
            ),
          ),
        ),
        if (list.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.download_for_offline_outlined, size: 56, color: Colors.white30),
                SizedBox(height: 14),
                Text('Aquí aparece lo que descargues',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                SizedBox(height: 6),
                Text('En una película toca el botón ⬇, o en una serie mantén presionado un capítulo. '
                    'Después lo ves aunque no tengas internet.',
                    style: TextStyle(color: Colors.white54), textAlign: TextAlign.center),
              ]),
            ),
          )
        else
          SliverList.builder(itemCount: list.length, itemBuilder: (_, i) => _DownloadRow(list[i])),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ]),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  final Download d;
  const _DownloadRow(this.d);

  @override
  Widget build(BuildContext context) {
    final sub = switch (d.status) {
      'done' => '${fmtBytes(d.total)}${d.positionMs > 0 ? ' · a medias' : ''}',
      'downloading' => d.total > 0 ? '${(d.progress * 100).toStringAsFixed(0)} % · ${fmtBytes(d.got)} de ${fmtBytes(d.total)}' : 'Preparando…',
      'queued' => 'En espera',
      _ => 'No se terminó: ${d.error ?? 'pausada'}',
    };
    final poster = d.poster != null && File(d.poster!).existsSync() ? File(d.poster!) : null;
    return InkWell(
      onTap: d.done ? () => playDownload(context, d) : null,
      onLongPress: () => confirmRemoveDownload(context, d),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 56,
              height: 84,
              child: poster != null
                  ? Image.file(poster, fit: BoxFit.cover)
                  : Container(color: RM.card, child: const Icon(Icons.movie_rounded, color: Colors.white30)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.isEpisode ? (d.seriesName ?? '') : d.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (d.isEpisode)
                Text('${d.episodeLabel} · ${d.name}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 4),
              Text(sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: d.status == 'error' ? const Color(0xFFFFB86B) : Colors.white54, fontSize: 12.5)),
              if (d.status == 'downloading' || d.status == 'queued')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                        value: d.status == 'queued' || d.total == 0 ? null : d.progress, minHeight: 4, color: RM.blue),
                  ),
                ),
            ]),
          ),
          if (d.done)
            IconButton(onPressed: () => playDownload(context, d), icon: const Icon(Icons.play_circle_fill_rounded, color: RM.blue, size: 34))
          else
            IconButton(onPressed: () => confirmRemoveDownload(context, d), icon: const Icon(Icons.close_rounded, color: Colors.white38)),
        ]),
      ),
    );
  }
}
