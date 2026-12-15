import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// true en la laptop (la app de escritorio, hecha para Windows).
/// En la PC no hay giro de pantalla, brillo por gesto, respaldo de la galería
/// del teléfono ni actualizaciones por APK.
final bool isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// "en el teléfono" o "en la laptop", para los textos de lo descargado.
String get enDevice => isDesktop ? 'en la laptop' : 'en el teléfono';

/// "del teléfono" o "de la laptop".
String get delDevice => isDesktop ? 'de la laptop' : 'del teléfono';
