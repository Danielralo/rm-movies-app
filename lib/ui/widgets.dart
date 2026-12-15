import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';
import '../main.dart';
import '../state/session.dart';
import 'detail.dart';
import 'player.dart';

Jellyfin apiOf(BuildContext c) => c.read<Session>().api!;

/// "RM Movies" con degradado verde → morado.
class RMLogo extends StatelessWidget {
  final double size;
  const RMLogo({super.key, this.size = 24});
  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (r) => RM.gradient.createShader(r),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: 'RM', style: TextStyle(fontWeight: FontWeight.w900, fontSize: size, letterSpacing: -1)),
          TextSpan(text: ' Movies', style: TextStyle(fontWeight: FontWeight.w500, fontSize: size, letterSpacing: -0.6)),
        ]),
        style: const TextStyle(color: Colors.white),
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final IconData? icon;
  const GradientButton({super.key, required this.onPressed, required this.child, this.icon});
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.6 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: RM.gradient, borderRadius: BorderRadius.circular(14)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onPressed,
            child: SizedBox(
              height: 50,
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: Color(0xFFFFFFFF), fontWeight: FontWeight.w800, fontSize: 15),
                child: IconTheme.merge(
                  data: const IconThemeData(color: Color(0xFFFFFFFF)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                      if (icon != null) ...[Icon(icon, size: 24), const SizedBox(width: 8)],
                      child,
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NetImg extends StatelessWidget {
  final String? url;
  final BoxFit fit;
  final IconData fallback;
  final Alignment alignment;
  const NetImg(this.url, {super.key, this.fit = BoxFit.cover, this.fallback = Icons.movie_outlined, this.alignment = Alignment.center});
  @override
  Widget build(BuildContext context) {
    final ph = Container(
      color: RM.card,
      alignment: Alignment.center,
      child: Icon(fallback, color: Colors.white24, size: 32),
    );
    if (url == null) return ph;
    return CachedNetworkImage(
      imageUrl: url!,
      fit: fit,
      alignment: alignment,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, _) => Container(color: RM.card),
      errorWidget: (_, _, _) => ph,
    );
  }
}

class ProgressLine extends StatelessWidget {
  final double value;
  const ProgressLine(this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 3.5,
        child: Stack(children: [
          Container(color: Colors.white24),
          FractionallySizedBox(
            widthFactor: value.clamp(0, 1),
            child: Container(decoration: const BoxDecoration(gradient: RM.gradient)),
          ),
        ]),
      ),
    );
  }
}

/// Abre el detalle (película/serie) o reproduce (episodio).
void openItem(BuildContext context, Item it) {
  if (it.isEpisode || it.type == 'Video') {
    playItem(context, it);
  } else if (it.type == 'Season' && it.seriesId != null) {
    // una temporada sola no tiene página propia: abrir la serie
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DetailPage(item: Item({'Id': it.seriesId, 'Type': 'Series', 'Name': it.seriesName}))));
  } else {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetailPage(item: it)));
  }
}

void playItem(BuildContext context, Item it, {bool fromStart = false}) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlayerPage(item: it, fromStart: fromStart)));
}

String? posterUrl(Jellyfin api, Item it, {int h = 420}) {
  if (it.isEpisode && it.seriesId != null && it.seriesPrimaryTag != null) {
    return api.image(it.seriesId!, tag: it.seriesPrimaryTag, maxHeight: h);
  }
  return api.image(it.id, tag: it.primaryTag, maxHeight: h);
}

String? backdropUrl(Jellyfin api, Item it, {int w = 1280}) {
  if (it.backdropTag != null) return api.image(it.id, type: 'Backdrop', tag: it.backdropTag, maxWidth: w);
  if (it.parentBackdropId != null && it.parentBackdropTag != null) {
    return api.image(it.parentBackdropId!, type: 'Backdrop', tag: it.parentBackdropTag, maxWidth: w);
  }
  return null;
}

/// Imagen horizontal: miniatura del episodio, o thumb/backdrop.
String? wideUrl(Jellyfin api, Item it, {int w = 640}) {
  if (it.isEpisode && it.primaryTag != null) return api.image(it.id, tag: it.primaryTag, maxWidth: w);
  if (it.thumbTag != null) return api.image(it.id, type: 'Thumb', tag: it.thumbTag, maxWidth: w);
  if (it.parentThumbId != null && it.parentThumbTag != null) {
    return api.image(it.parentThumbId!, type: 'Thumb', tag: it.parentThumbTag, maxWidth: w);
  }
  return backdropUrl(api, it, w: w);
}

class PosterCard extends StatelessWidget {
  final Item item;
  final double width;
  final bool showTitle;
  /// Modo selección: null = normal; true/false = marcado o no.
  final bool? selected;
  final VoidCallback? onTap, onLongPress;
  const PosterCard(this.item,
      {super.key, this.width = 120, this.showTitle = true, this.selected, this.onTap, this.onLongPress});
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final unplayed = item.unplayedCount ?? 0;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Material(
              color: RM.card,
              child: InkWell(
                onTap: onTap ?? () => openItem(context, item),
                onLongPress: onLongPress,
                child: Stack(fit: StackFit.expand, children: [
                  NetImg(posterUrl(api, item)),
                  if (selected == true)
                    Container(
                      decoration: BoxDecoration(
                        color: RM.blue.withValues(alpha: 0.28),
                        border: Border.all(color: RM.blue, width: 3),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  if (selected != null)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Icon(selected! ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          color: selected! ? RM.blue : Colors.white, size: 24,
                          shadows: const [Shadow(blurRadius: 6, color: Colors.black)]),
                    ),
                  if (item.played)
                    const Positioned(top: 6, right: 6, child: _Badge(child: Icon(Icons.check, size: 13, color: Color(0xFFFFFFFF)))),
                  if (!item.played && item.isSeries && unplayed > 0)
                    Positioned(top: 6, right: 6, child: _Badge(child: Text('$unplayed',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFFFFFFF))))),
                  if (item.progress > 0)
                    Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(item.progress)),
                ]),
              ),
            ),
          ),
        ),
        if (showTitle) ...[
          const SizedBox(height: 7),
          Text(item.isEpisode ? (item.seriesName ?? item.name) : item.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Text(item.isEpisode ? item.episodeLabel : '${item.year ?? ''}',
              maxLines: 1, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.5))),
        ],
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  final Widget child;
  const _Badge({required this.child});
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(gradient: RM.gradient, borderRadius: BorderRadius.circular(11)),
        child: child,
      );
}

class WideCard extends StatelessWidget {
  final Item item;
  final double width;
  const WideCard(this.item, {super.key, this.width = 250});
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final title = item.isEpisode ? (item.seriesName ?? '') : item.name;
    final sub = item.isEpisode ? '${item.episodeLabel}  ·  ${item.name}' : (item.year?.toString() ?? '');
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Material(
              color: RM.card,
              child: InkWell(
                onTap: () => playItem(context, item),
                onLongPress: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => DetailPage(item: item.isEpisode && item.seriesId != null
                        ? Item({'Id': item.seriesId, 'Type': 'Series', 'Name': item.seriesName})
                        : item))),
                child: Stack(fit: StackFit.expand, children: [
                  NetImg(wideUrl(api, item)),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xAA000000)]),
                    ),
                  ),
                  const Center(child: _PlayDot()),
                  if (item.progress > 0) Positioned(left: 10, right: 10, bottom: 10, child: ProgressLine(item.progress)),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.5))),
      ]),
    );
  }
}

class _PlayDot extends StatelessWidget {
  const _PlayDot();
  @override
  Widget build(BuildContext context) => Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.45),
          border: Border.all(color: Colors.white54, width: 1.2),
        ),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
      );
}

class Shelf extends StatelessWidget {
  final String title;
  final List<Item> items;
  final bool wide;
  final VoidCallback? onMore;
  const Shelf({super.key, required this.title, required this.items, this.wide = false, this.onMore});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 10),
          child: Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2))),
            if (onMore != null)
              IconButton(onPressed: onMore, icon: const Icon(Icons.chevron_right_rounded), color: Colors.white54),
          ]),
        ),
        SizedBox(
          height: wide ? 196 : 228,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => wide ? WideCard(items[i]) : PosterCard(items[i]),
          ),
        ),
      ]),
    );
  }
}

class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorView(this.message, this.onRetry, {super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.white38),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Reintentar')),
          ]),
        ),
      );
}

String fmtDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h > 0) return '${h}h ${m}min';
  return '${m}min';
}

void toast(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));


/// Avisa cuando cambia "Mi lista" (favoritos) para refrescar Inicio.
final myListChanged = ValueNotifier<int>(0);
