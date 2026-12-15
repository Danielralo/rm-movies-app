# RM Movies en el servidor

La app usa tu **Jellyfin** ("Mi Cine", puerto 8096). Para ver películas y series
no hay que instalar nada. Solo hace falta configurar las **fotos privadas**.

El **bot de Telegram no cambia**: sigue descargando a las mismas carpetas y Jellyfin las
muestra igual que antes. RM Movies solo lee lo que Jellyfin ya tiene.

---

## 1. Que nadie más vea las fotos (lo más importante)
En Jellyfin web → **Panel de control → Usuarios**:
- **Tu usuario**: Administrador ✔ · Acceso a la biblioteca de fotos ✔ · **Permitir eliminar contenido** ✔ (de esa biblioteca).
- **Cada otro usuario** → pestaña *Acceso*: quita **Habilitar acceso a todas las bibliotecas** y marca solo Películas y Series. **No** marques la de fotos. Que **no** sean administradores.

Así, aunque alguien instale RM Movies, el servidor nunca le manda tus fotos y la app ni muestra la pestaña.

## 2. Quitar TV en vivo
La app ya no la muestra. Si además quieres quitarla del servidor:
Panel de control → **TV en vivo** → borra los sintonizadores/guías.

## 3. Borrar fotos para siempre
Jellyfin necesita poder escribir en la carpeta de fotos. Revisa que en el
docker-compose de Jellyfin la carpeta de fotos **no** termine en `:ro`.

```bash
docker inspect jellyfin --format '{{range .Mounts}}{{.Source}} -> {{.Destination}} (rw={{.RW}}){{"\n"}}{{end}}'
```
La línea de las fotos debe decir `rw=true`. (Si tu contenedor se llama distinto, cámbialo.)

## 4. Subir fotos desde la app (servicio `rm-fotos`)
1. Con el comando del paso 3 anota, de la carpeta de fotos:
   - la ruta de la laptop (izquierda), p. ej. `/srv/datos/fotos`
   - la ruta dentro de Jellyfin (derecha), p. ej. `/data/fotos`
2. Copia los archivos a la carpeta del compose de Jellyfin (desde tu PC):
   ```powershell
   scp servidor\fotos.py servidor\fotos.yml usuario@servidor:/srv/docker/jellyfin/
   ```
3. En la laptop edita `fotos.yml` (las 3 líneas con `<<<`) y arranca:
   ```bash
   cd /srv/docker/jellyfin
   docker compose -f fotos.yml up -d
   docker logs rm-fotos
   ```
   Debe decir `Subida de fotos lista en el puerto 8097 ... (dueño: tu-usuario)`.
4. Si usas `ufw`: `sudo ufw allow in on tailscale0 to any port 8097`

Lo que subas queda en `<fotos>/Desde el telefono/<año-mes>/` y aparece en la app al momento.

## Seguridad, en resumen
| Quién | Qué ve |
|---|---|
| Tú | Películas, series y la pestaña **Fotos** (pide tu contraseña cada vez que entras, se bloquea sola si sales de la app o cambias de pestaña) |
| Cualquier otro usuario | Solo películas y series. Ni la pestaña ni las fotos: el servidor se las niega |
| Subir fotos | Solo tu usuario (lo comprueba `rm-fotos` con Jellyfin) |
