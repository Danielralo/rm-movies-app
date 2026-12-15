import 'dart:math' as math;

import 'package:flutter/material.dart';

// =====================================================================
// LOOK DE RM MOVIES: noche azul eléctrico con neón rosa (tormenta con el
// carro, lowrider, mafia de los 90 y mansión de Miami). El mismo de RM Music.
// =====================================================================

const neonBlue = Color(0xFF3D8BFF);
const neonPink = Color(0xFFFF3D9A);
const neonCyan = Color(0xFF2EE6D6);

/// Sombra de neón para textos grandes.
List<Shadow> neonGlow([Color color = neonBlue]) => [
      Shadow(color: color.withValues(alpha: 0.9), blurRadius: 12),
      Shadow(color: color.withValues(alpha: 0.6), blurRadius: 28),
    ];

/// Una foto del encabezado y el punto (de 0 arriba a 1 abajo) que debe quedar a la vista.
class _Shot {
  final String asset;
  final double focus;
  const _Shot(this.asset, this.focus);
}

const _shots = [
  _Shot('assets/look/tormenta.jpg', 0.52), 
  _Shot('assets/look/lowrider.jpg', 0.46),
  _Shot('assets/look/mafia.jpg', 0.38),
  _Shot('assets/look/miami.jpg', 0.42),
];

/// Las fotos son verticales (9:16); en un panel más ancho se recortan arriba y
/// abajo. Esto acomoda el recorte para que el punto de interés (las caras, el
/// carro) quede centrado en lugar de cortar las caras a la mitad.
Alignment _focusAlignment(double focus, Size panel) {
  if (panel.width <= 0 || panel.height <= 0) return Alignment.center;
  const ratio = 16 / 9; // alto / ancho de las fotos
  final visible = panel.height / (panel.width * ratio); // parte del alto que se ve
  if (visible >= 1) return Alignment.center;
  final top = (focus - visible / 2).clamp(0.0, 1 - visible);
  return Alignment(0, 2 * top / (1 - visible) - 1);
}

/// Encabezado: las fotos en paneles verticales, con borde de neón y el nombre de
/// la app brillando. En el teléfono (o con la ventana angosta) se ven dos fotos
/// a la vez y van rotando.
class HeroBanner extends StatefulWidget {
  final double height;
  final String? subtitle;
  /// Botón arriba a la derecha (tu perfil).
  final Widget? action;
  const HeroBanner({super.key, this.height = 260, this.subtitle, this.action});

  @override
  State<HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<HeroBanner> with SingleTickerProviderStateMixin {
  // un respiro lento: las fotos se acercan y se alejan un poquito
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(seconds: 14))..repeat(reverse: true);
  int _offset = 0;
  bool _rotating = false;

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _scheduleRotation() {
    if (_rotating) return;
    _rotating = true;
    Future.delayed(const Duration(seconds: 7), () {
      if (!mounted) return;
      _rotating = false;
      setState(() => _offset = (_offset + 1) % _shots.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: neonBlue.withValues(alpha: 0.7), width: 1.5),
          boxShadow: [
            BoxShadow(color: neonBlue.withValues(alpha: 0.35), blurRadius: 28, spreadRadius: 1),
            BoxShadow(color: neonPink.withValues(alpha: 0.18), blurRadius: 48, offset: const Offset(0, 12)),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: LayoutBuilder(builder: (context, box) {
            final count = (box.maxWidth / 260).floor().clamp(2, _shots.length);
            final small = box.maxWidth < 500;
            if (count < _shots.length && !still) _scheduleRotation();
            const gap = 3.0;
            final panel = Size((box.maxWidth - gap * (count - 1)) / count, box.maxHeight);
            return Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: Colors.black),
              Row(children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 900),
                      child: _Panel(
                        key: ValueKey((_offset + i) % _shots.length),
                        shot: _shots[(_offset + i) % _shots.length],
                        size: panel,
                        pulse: still ? null : _pulse,
                      ),
                    ),
                  ),
                ],
              ]),
              // velo oscuro: de izquierda (para leer el nombre) y de abajo
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: [0, 0.45, 1],
                    colors: [Color(0xB303050C), Color(0x2603050C), Color(0x0003050C)],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.45, 1],
                    colors: [Colors.transparent, const Color(0xFF0A1A4A).withValues(alpha: 0.85)],
                  ),
                ),
              ),
              // línea de neón abajo, de azul a rosa
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [neonBlue, neonCyan, neonPink])),
                ),
              ),
              Positioned(
                left: small ? 16 : 24,
                right: small ? 16 : 24,
                bottom: small ? 14 : 22,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('RM MOVIES',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: small ? 32 : 44,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                        letterSpacing: 2,
                        height: 1,
                        shadows: neonGlow(),
                      )),
                  if (widget.subtitle != null) ...[
                    const SizedBox(height: 6),
                    Text(widget.subtitle!,
                        style: TextStyle(
                          color: const Color(0xFFFFD6EA),
                          fontSize: small ? 13 : 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                          shadows: neonGlow(neonPink),
                        )),
                  ],
                ]),
              ),
              if (widget.action != null) Positioned(top: 6, right: 6, child: widget.action!),
            ]);
          }),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final _Shot shot;
  final Size size;
  final Animation<double>? pulse;
  const _Panel({super.key, required this.shot, required this.size, this.pulse});

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final image = Image.asset(shot.asset, errorBuilder: (_, __, ___) => const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF14163A), Color(0xFF4A2A8A)]))), 
      fit: BoxFit.cover,
      alignment: _focusAlignment(shot.focus, size),
      cacheWidth: math.min(900, (size.width * dpr).ceil()),
      filterQuality: FilterQuality.medium,
    );
    final p = pulse;
    if (p == null) return SizedBox.expand(child: image);
    return ClipRect(
      child: AnimatedBuilder(
        animation: p,
        builder: (_, child) => Transform.scale(scale: 1.0 + 0.05 * p.value, child: child),
        child: SizedBox.expand(child: image),
      ),
    );
  }
}

/// Fondo del menú lateral en la laptop: la tormenta, oscurecida para que se
/// lean las opciones, con una orilla de neón.
class SideBackground extends StatelessWidget {
  final Widget child;
  const SideBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(
        child: Image.asset('assets/look/tormenta.jpg', errorBuilder: (_, __, ___) => const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF14163A), Color(0xFF4A2A8A)]))), 
            fit: BoxFit.cover, alignment: const Alignment(0, -0.6), cacheWidth: 600),
      ),
      const Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xB303050C), Color(0xE603050C), Color(0xF203050C)],
            ),
          ),
        ),
      ),
      // orilla de neón a la derecha
      const Positioned(
        top: 0,
        bottom: 0,
        right: 0,
        width: 1.5,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [neonBlue, neonPink],
            ),
          ),
        ),
      ),
      child,
    ]);
  }
}

/// Línea de neón delgada, de azul a rosa (arriba de la barra de pestañas).
class NeonLine extends StatelessWidget {
  final double height;
  const NeonLine({super.key, this.height = 1.5});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: const DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [neonBlue, neonCyan, neonPink])),
      ),
    );
  }
}
