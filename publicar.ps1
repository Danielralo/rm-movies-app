# Publica RM-Movies.apk en el servidor para que todos los teléfonos se actualicen solos.
#
# Uso (en PowerShell, desde esta carpeta):
#   .\publicar.ps1
#   .\publicar.ps1 -Notas "Botón Saltar intro"
#
# Usa tu acceso SSH "lab" (el mismo con el que entras al servidor).
# Si estás fuera de casa:  .\publicar.ps1 -Servidor usuario@IP-DE-TAILSCALE
param(
    [string]$Notas = "",
    [string]$Servidor = "lab"
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$apk = Join-Path $PSScriptRoot "RM-Movies.apk"
if (-not (Test-Path $apk)) { throw "No encuentro RM-Movies.apk" }

# versión y número de build salen de pubspec.yaml (version: 1.4.0+7)
$line = Select-String -Path pubspec.yaml -Pattern '^version:\s*([\d.]+)\+(\d+)' | Select-Object -First 1
if (-not $line) { throw "No encuentro la versión en pubspec.yaml" }
$version = $line.Matches[0].Groups[1].Value
$build = [int]$line.Matches[0].Groups[2].Value
# El APK se compila solo para arm64 (--split-per-abi): Android le suma 2000 al
# número de build (1.4.1+8 -> 2008), y eso es lo que la app compara.
$build = 2000 + $build

$json = @{ version = $version; build = $build; notes = $Notas } | ConvertTo-Json -Compress
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))

$dest = "/srv/docker/jellyfin/rmapp"

# Fuera de casa la IP de la red local no responde: usar la de Tailscale
# con la misma configuración de "lab" (usuario y llave).
$sshOpts = ""
if ($Servidor -eq "lab") {
    $t = New-Object Net.Sockets.TcpClient
    $enCasa = $false
    try { $enCasa = $t.ConnectAsync("IP-DEL-SERVIDOR-EN-CASA", 22).Wait(2000) } catch {}
    $t.Close()
    if (-not $enCasa) {
        Write-Host "No estás en la red de casa: subiendo por Tailscale (IP-DE-TAILSCALE)" -ForegroundColor Yellow
        $sshOpts = "-o HostName=IP-DE-TAILSCALE "
    }
}
Write-Host "Subiendo RM Movies $version (build $build) a $Servidor ..." -ForegroundColor Green
Write-Host "(te pide la contraseña de tu llave SSH una sola vez)"
# Una sola conexión: el APK va por la entrada estándar (cmd lo pasa sin alterarlo),
# se guarda con nombre temporal y al final se activa, para que nadie baje un archivo a medias.
$remote = "cat > $dest/RM-Movies.apk.tmp && echo $b64 | base64 -d > $dest/version.json.tmp && " +
          "mv $dest/RM-Movies.apk.tmp $dest/RM-Movies.apk && mv $dest/version.json.tmp $dest/version.json && " +
          "ls -l $dest/RM-Movies.apk && cat $dest/version.json"
cmd /c "ssh $sshOpts$Servidor ""$remote"" < ""$apk"""
if ($LASTEXITCODE -ne 0) { throw "Falló la subida (código $LASTEXITCODE)" }
Write-Host "`nListo: los teléfonos verán la actualización al abrir RM Movies." -ForegroundColor Green
