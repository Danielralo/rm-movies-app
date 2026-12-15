# RM Movies

App (Flutter) para ver las películas y series de tu Jellyfin ("Mi Cine") por Tailscale,
en el teléfono (Android) y en la laptop (Windows). Oscura, azul eléctrico con neón rosa y fotos propias
(no incluidas en este repo), igual que RM Music. Sin TV en vivo.

## Pestañas
- **Inicio**: portada que va cambiando, Seguir viendo, Siguiente episodio, Películas y Series nuevas.
- **Películas / Series**: cuadrícula con orden (Recientes, A–Z, Año, Calificación, Al azar) y filtro "Sin ver".
- **Buscar**: películas, series y episodios.
- **Fotos** (solo tu usuario): pide contraseña cada vez, se bloquea al salir. Subir fotos/videos del teléfono,
  ver, deslizar, zoom, y **eliminar para siempre** (una o varias: mantén presionada para seleccionar).
  Mientras está abierta no se pueden tomar capturas y no se guardan las fotos en el teléfono.

## Reproductor
Continúa donde te quedaste (se sincroniza con Jellyfin), doble toque ±10 s, brillo/volumen deslizando,
audio, subtítulos (incluye .srt externos) y velocidad, y pasa solo al siguiente episodio.
Candado de orientación (arriba, junto a la luna): deja la pantalla fija del lado en que está;
se recuerda para los siguientes videos. En tu perfil, "Bloquear en vertical" deja fijo el resto de la app.

## Bot de Telegram
No se toca: sigue descargando al servidor y lo nuevo aparece en la app como siempre.

## Servidor
Ver `servidor/INSTALAR.md` (permisos de usuarios y servicio para subir fotos).

## En la laptop (Windows)
Menú a la izquierda con la tormenta de fondo y fotos arriba en Inicio. El reproductor se pone
en pantalla completa solo. Las descargas quedan en `Descargas\RM Movies`. En Fotos se entra con la
contraseña y la ventana no sale en capturas mientras está abierta. No hay respaldo de la cámara,
candado de giro ni actualización por APK (para actualizar se corre otra vez el instalador).

Atajos del reproductor: **Espacio** o **K** pausa · **← →** 10 s atrás/adelante · **J / L** −10 / +30 s ·
**↑ ↓** volumen · **M** silencio · **F** o **F11** pantalla completa · **S** audio y subtítulos ·
**N** siguiente capítulo · **Esc** sale de pantalla completa (otra vez: regresa). Clic en el video pausa;
clic derecho en "Saltar intro" cambia cuánto dura. En el resto de la app, **Esc** regresa una pantalla.

Instalar o actualizar (desde la carpeta `rm_movies`, la real, no `N:`):
```powershell
.\instalar-pc.cmd
```
Necesita el modo de desarrollador de Windows y Visual Studio 2022 con "Desarrollo para el escritorio con C++".

## Compilar el APK
```powershell
subst N: (Get-Location).Path; Set-Location N:\rm_movies
flutter build apk --release --split-per-abi --target-platform android-arm64
```
