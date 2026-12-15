import 'dart:convert';
import 'dart:math';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin.dart';
import '../api/models.dart';

/// Servidor por defecto: el Jellyfin de la laptop por Tailscale.
const defaultServer = 'http://<servidor>:8096';

class Session extends ChangeNotifier {
  late SharedPreferences _p;
  late String deviceId;
  Jellyfin? api;
  JUser? user;
  List<Library> libraries = [];

  String lastUrl = defaultServer;
  String lastUser = '';

  /// Servicio del servidor para subir fotos y organizar (puerto 8097).
  Uri get toolsBase => Uri.parse(lastUrl).replace(port: 8097, path: '');

  /// Revisa que el servicio del servidor responda y te reconozca como dueño.
  /// Devuelve null si todo bien, o el motivo del problema.
  Future<String?> checkTools() async {
    try {
      final r = await http
          .get(toolsBase.replace(path: '/can-upload'), headers: {'X-Emby-Token': api?.token ?? ''})
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return 'El servicio del servidor respondió con error ${r.statusCode}.';
      if (!r.body.contains('true')) {
        // casi siempre: la sesión guardada ya no es válida
        refresh();
        return 'Tu sesión expiró. Cierra sesión y vuelve a entrar (perfil → Cerrar sesión).';
      }
      return null;
    } on SocketException {
      return 'No se pudo conectar con el servicio de fotos (puerto 8097). ¿Tailscale está activo?';
    } catch (e) {
      return 'No se pudo conectar con el servicio de fotos: $e';
    }
  }

  bool get loggedIn => api?.token != null && user != null;

  /// La biblioteca privada de fotos: tipo "Fotos", o una de videos caseros
  /// cuyo nombre empiece con "Fotos" (p. ej. "Fotos HDRL"). Así no se confunde
  /// con "Familia", que también es de videos caseros pero la ve todo el mundo.
  Library? get photos =>
      _first((l) => l.type == 'photos') ??
      _first((l) => l.isPhotos && l.name.trim().toLowerCase().startsWith('foto'));
  List<Library> get movieLibs => libraries.where((l) => l.isMovies).toList();
  List<Library> get showLibs => libraries.where((l) => l.isShows).toList();

  /// Videos caseros que ve todo el mundo (p. ej. "Familia"); nunca la de fotos privadas.
  List<Library> get familyLibs {
    final p = photos;
    return libraries.where((l) => l.type == 'homevideos' && l.id != p?.id).toList();
  }
  Library? _first(bool Function(Library) f) {
    for (final l in libraries) {
      if (f(l)) return l;
    }
    return null;
  }

  /// Solo el dueño ve la sección de fotos: tiene que ser administrador de
  /// Jellyfin y el servidor tiene que darle acceso a una biblioteca de fotos.
  /// Cualquier otro usuario (aunque instale esta misma app) no la ve, y el
  /// servidor tampoco le entrega esas fotos.
  bool get isOwner => user?.isAdmin == true && photos != null;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    deviceId = _p.getString('deviceId') ?? _newId();
    await _p.setString('deviceId', deviceId);
    lastUrl = _p.getString('url') ?? defaultServer;
    lastUser = _p.getString('user') ?? '';
    final token = _p.getString('token');
    final u = _p.getString('userJson');
    if (token != null && u != null) {
      user = JUser.fromJson(jsonDecode(u));
      api = Jellyfin(lastUrl, deviceId, token: token, userId: user!.id);
      final libs = _p.getString('libs');
      if (libs != null) {
        libraries = [for (final j in jsonDecode(libs) as List) Library.fromJson(j)];
      }
      // Refresca usuario y bibliotecas en segundo plano.
      refresh();
    }
  }

  String _newId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> refresh() async {
    final a = api;
    if (a == null) return;
    try {
      user = await a.me();
      libraries = (await a.views()).where((l) => l.type != 'livetv').toList();
      await _save();
      notifyListeners();
    } on ApiError catch (e) {
      if (e.status == 401) await logout(remote: false);
    } catch (_) {}
  }

  Future<void> login(String url, String username, String password) async {
    final a = Jellyfin(url, deviceId);
    final r = await a.authenticate(username.trim(), password);
    a
      ..token = r.token
      ..userId = r.user.id;
    api = a;
    user = r.user;
    lastUrl = a.baseUrl;
    lastUser = username.trim();
    libraries = (await a.views()).where((l) => l.type != 'livetv').toList();
    await _save();
    notifyListeners();
  }

  /// Comprueba la contraseña del usuario actual sin cambiar la sesión.
  /// Devuelve un token temporal (solo para la sección de fotos).
  /// Identidad aparte para el candado de Fotos. Jellyfin cancela la sesión
  /// anterior de un dispositivo cuando éste vuelve a iniciar sesión, así que
  /// si usáramos el mismo id se cerraría la sesión principal de la app.
  String get photosDeviceId => '$deviceId-fotos';

  /// Cliente para la sesión temporal de Fotos.
  Jellyfin photosApi(String token) => Jellyfin(lastUrl, photosDeviceId, token: token, userId: user!.id);

  Future<String> verifyPassword(String password) async {
    final a = Jellyfin(lastUrl, photosDeviceId);
    final r = await a.authenticate(user!.name, password);
    if (r.user.id != user!.id) throw ApiError('Usuario distinto.');
    return r.token;
  }

  Future<void> _save() async {
    await _p.setString('url', lastUrl);
    await _p.setString('user', lastUser);
    if (api?.token != null) await _p.setString('token', api!.token!);
    if (user != null) await _p.setString('userJson', jsonEncode(user!.toJson()));
    await _p.setString(
        'libs', jsonEncode([for (final l in libraries) {'Id': l.id, 'Name': l.name, 'CollectionType': l.type}]));
  }

  Future<void> logout({bool remote = true}) async {
    if (remote) await api?.logout();
    api = null;
    user = null;
    libraries = [];
    for (final k in ['token', 'userJson', 'libs']) {
      await _p.remove(k);
    }
    notifyListeners();
  }
}
