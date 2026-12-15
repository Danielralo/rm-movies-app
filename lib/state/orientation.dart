import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../platform.dart';

/// Bloqueo de orientación de la pantalla.
///
/// - En el reproductor: el candado deja la pantalla fija del lado horizontal
///   en que está el teléfono (ya no se voltea al acostarte). Se recuerda
///   para los siguientes videos hasta que lo quites.
/// - En el resto de la app: opción "Bloquear en vertical" en tu perfil.
class Orient {
  static const _screen = MethodChannel('rm/screen');
  static const _kApp = 'lockAppPortrait';
  static const _kPlayer = 'lockPlayer';

  static Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  /// ¿El resto de la app se queda en vertical?
  static Future<bool> appLocked() async => (await _p).getBool(_kApp) ?? false;

  static Future<void> setAppLocked(bool v) async {
    await (await _p).setBool(_kApp, v);
    await applyApp();
  }

  /// Orientación para todo lo que no es el reproductor.
  static Future<void> applyApp() async {
    if (isDesktop) return; // en la laptop la ventana no gira
    final locked = await appLocked();
    await SystemChrome.setPreferredOrientations(locked ? [DeviceOrientation.portraitUp] : []);
  }

  /// ¿El candado del reproductor quedó puesto la última vez?
  static Future<bool> playerLocked() async => (await _p).getBool(_kPlayer) ?? false;

  static Future<void> setPlayerLocked(bool v) async => (await _p).setBool(_kPlayer, v);

  /// Los dos lados horizontales (el reproductor gira solo entre ellos).
  static const landscape = [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];

  /// Lado horizontal en que está la pantalla ahora, o null si todavía está en
  /// vertical (por ejemplo, justo al abrir el reproductor).
  static Future<DeviceOrientation?> currentLandscape() async {
    if (isDesktop) return null;
    try {
      // Rotación de Android: 0 = vertical, 1 = 90°, 2 = 180°, 3 = 270°.
      final r = await _screen.invokeMethod<int>('getRotation');
      return switch (r) {
        1 => DeviceOrientation.landscapeLeft,
        3 => DeviceOrientation.landscapeRight,
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }
}
