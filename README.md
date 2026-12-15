# RM Movies

App propia en **Flutter** para ver las películas, series y fotos de mi servidor casero con **Jellyfin**, en Android y Windows, conectada de forma privada por **Tailscale**.

> Proyecto personal desarrollado con **IA como compañera de programación** (Claude Code). Yo definí qué necesitaba, probé cada versión en el teléfono, la laptop y la tele, revisé los cambios y los publiqué; la IA me ayudó a diseñar, escribir y depurar el código.

## Lo que hace
- Inicio con Seguir viendo y Siguiente episodio, catálogo de películas y series con filtros, búsqueda.
- Reproductor con progreso sincronizado con Jellyfin, gestos de brillo/volumen, audio y subtítulos (incluye `.srt` externos), candado de orientación.
- Mandar el video a la tele por **DLNA**.
- Descargas para ver sin conexión.
- Sección de **fotos privadas** solo para el dueño: pide contraseña o huella, se bloquea al salir, no permite capturas; respaldo de la cámara al servidor.
- Control parental y acomodo automático de capítulos en series.
- Versión de escritorio para Windows con atajos de teclado.

Detalle de cada función en [LEEME.md](LEEME.md).

## Tecnología
| Parte | Herramientas |
|---|---|
| App | Flutter / Dart, `media_kit` (video), `provider`, `local_auth`, `photo_manager`, `connectivity_plus` |
| Servidor | Jellyfin (API REST) en Docker, servicio propio en Python para subir fotos y acomodar series, con permisos verificados por token |
| Scripts | PowerShell para compilar y publicar el APK en el servidor |
| Red | Tailscale y red local, con detección automática |

## Estructura
```
lib/        app Flutter (api de Jellyfin y DLNA, estado, pantallas)
android/    proyecto Android
windows/    proyecto de escritorio
servidor/   servicio Python + docker-compose e instrucciones de instalación
```

## Compilar
```bash
flutter pub get
flutter build apk --release      # Android
flutter build windows --release  # Windows
```
La dirección del servidor se escribe al entrar a la app (`http://<servidor>:8096`).

## Notas
- Este repositorio es una copia pública y limpia: no trae contraseñas, direcciones de mi red, nombres de usuario, videos ni fotos. Los íconos son genéricos.
