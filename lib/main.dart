import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';

import 'state/backup.dart';
import 'state/downloads.dart';
import 'state/orientation.dart';
import 'state/session.dart';
import 'ui/home.dart';
import 'ui/look.dart';
import 'ui/login.dart';
import 'platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (!isDesktop) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Orient.applyApp(); // "Bloquear en vertical" (en tu perfil)
  final session = Session();
  await session.load();
  final backup = Backup(session);
  await backup.load();
  final downloads = Downloads(session);
  downloads.load(); // sigue las descargas que se hayan quedado a medias
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: session),
      ChangeNotifierProvider.value(value: backup),
      ChangeNotifierProvider.value(value: downloads),
    ],
    child: const RMMoviesApp(),
  ));
}

/// Paleta de RM Movies: azul eléctrico con neón rosa (igual que RM Music),
/// sobre una noche azul casi negra para que las portadas resalten.
class RM {
  static const blue = neonBlue;
  static const pink = neonPink;
  static const cyan = neonCyan;
  static const bg = Color(0xFF060914);
  static const surface = Color(0xFF0C1427);
  static const card = Color(0xFF101A33);
  static const gradient = LinearGradient(colors: [blue, pink]);
}

/// Navegador principal (en la laptop, Esc regresa una pantalla).
final rootNav = GlobalKey<NavigatorState>();

class RMMoviesApp extends StatelessWidget {
  const RMMoviesApp({super.key});

  ThemeData _theme() {
    final seed = ColorScheme.fromSeed(
        seedColor: const Color(0xFF1E6BFF), brightness: Brightness.dark, dynamicSchemeVariant: DynamicSchemeVariant.vibrant);
    final scheme = seed.copyWith(
      primary: RM.blue,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFF0F2D66),
      onPrimaryContainer: const Color(0xFFD6E4FF),
      secondary: RM.cyan,
      onSecondary: const Color(0xFF00201D),
      secondaryContainer: const Color(0xFF13306E),
      onSecondaryContainer: const Color(0xFFD6E4FF),
      tertiary: RM.pink,
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFF5A0F3A),
      onTertiaryContainer: const Color(0xFFFFD6EA),
      surface: RM.bg,
      onSurface: const Color(0xFFE6ECFF),
      onSurfaceVariant: const Color(0xFFA9B6D9),
      surfaceContainerLowest: const Color(0xFF04060D),
      surfaceContainerLow: const Color(0xFF090F1F),
      surfaceContainer: RM.surface,
      surfaceContainerHigh: RM.card,
      surfaceContainerHighest: const Color(0xFF16223F),
      outline: const Color(0xFF3A4A75),
      outlineVariant: const Color(0xFF1C2A4D),
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
    return base.copyWith(
      scaffoldBackgroundColor: RM.bg,
      textTheme: base.textTheme.apply(bodyColor: const Color(0xFFE6ECFF), displayColor: Colors.white),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: RM.surface.withValues(alpha: 0.96),
        indicatorColor: RM.blue.withValues(alpha: 0.28),
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        iconTheme: WidgetStateProperty.resolveWith((s) =>
            IconThemeData(color: s.contains(WidgetState.selected) ? RM.blue : const Color(0xFF8C9AC0))),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: RM.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: RM.card,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: RM.blue, width: 1.4)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide.none,
        backgroundColor: RM.card,
        selectedColor: RM.pink.withValues(alpha: 0.35),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: RM.surface,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: RM.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: RM.card,
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: RM.blue, linearTrackColor: Color(0x33FFFFFF)),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.select<Session, bool>((s) => s.loggedIn);
    return MaterialApp(
      title: 'RM Movies',
      navigatorKey: rootNav,
      debugShowCheckedModeBanner: false,
      builder: isDesktop
          ? (context, child) => CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () => rootNav.currentState?.maybePop(),
                },
                child: child ?? const SizedBox(),
              )
          : null,
      themeMode: ThemeMode.dark,
      darkTheme: _theme(),
      theme: _theme(),
      home: loggedIn ? const Shell() : const LoginPage(),
    );
  }
}
