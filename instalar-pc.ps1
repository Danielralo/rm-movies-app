# RM Movies para la laptop (Windows)
#
# Revisa el código, compila la app de escritorio y la instala para tu usuario
# en "%LOCALAPPDATA%\Programs\RM Movies", con acceso en el menú Inicio.
#
# Uso, desde la carpeta del proyecto (rm_movies):
#   .\instalar-pc.ps1                 (o doble clic en instalar-pc.cmd)
#   .\instalar-pc.ps1 -SinRevisar     (se salta flutter analyze y flutter test)
#
# Para actualizarla después, se corre otra vez (cierra RM Movies antes).

param(
  [string]$Destino = "$env:LOCALAPPDATA\Programs\RM Movies",
  [switch]$SinRevisar
)
$ErrorActionPreference = 'Stop'

if (Get-Process -Name 'RMMovies' -ErrorAction SilentlyContinue) {
  Write-Host 'RM Movies está abierta en la laptop. Ciérrala y vuelve a correr este script.' -ForegroundColor Yellow
  exit 1
}

# Se compila en la carpeta real del proyecto. Desde una unidad hecha con subst
# (como N:\, la que se usa para el APK) las herramientas de Flutter para Windows
# truenan con el código 255, así que si el script se abrió desde ahí se busca
# la carpeta de verdad.
$proyecto = $PSScriptRoot
$unidad = Split-Path -Qualifier $proyecto
foreach ($linea in (subst)) {
  if ($linea -match ('^' + [regex]::Escape($unidad) + '\\: => (.+)$')) {
    $proyecto = Join-Path $Matches[1] ($proyecto.Substring($unidad.Length).TrimStart('\'))
    Write-Host "Compilando desde la carpeta real: $proyecto"
  }
}

Push-Location -LiteralPath $proyecto
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falló' }
  if (-not $SinRevisar) {
    flutter analyze --no-fatal-infos --no-fatal-warnings
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze encontró errores' }
    flutter test
    if ($LASTEXITCODE -ne 0) { throw 'Alguna prueba falló' }
  }
  # Si quedó una compilación hecha desde otra ruta (como N:\), CMake no la acepta: se borra.
  $cache = Join-Path $proyecto 'build\windows\x64\CMakeCache.txt'
  if ((Test-Path -LiteralPath $cache) -and -not (Select-String -LiteralPath $cache -SimpleMatch ($proyecto -replace '\\','/') -Quiet)) {
    Remove-Item -Recurse -Force -LiteralPath (Join-Path $proyecto 'build\windows')
  }
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'La compilación falló' }

  $salida = Join-Path $proyecto 'build\windows\x64\runner\Release'
  if (-not (Test-Path -LiteralPath (Join-Path $salida 'RMMovies.exe'))) { throw "No encontré RMMovies.exe en $salida" }

  New-Item -ItemType Directory -Force -Path $Destino | Out-Null
  Copy-Item -Path (Join-Path ([WildcardPattern]::Escape($salida)) '*') -Destination $Destino -Recurse -Force

  # acceso directo en el menú Inicio
  $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'RM Movies.lnk'
  $ws = New-Object -ComObject WScript.Shell
  $acceso = $ws.CreateShortcut($menu)
  $acceso.TargetPath = Join-Path $Destino 'RMMovies.exe'
  $acceso.WorkingDirectory = $Destino
  $acceso.Description = 'RM Movies'
  $acceso.Save()

  Write-Host ''
  Write-Host "Listo: RM Movies quedó en $Destino y en el menú Inicio." -ForegroundColor Green
  Write-Host 'En el reproductor: Espacio pausa, flechas adelantan o regresan, F pantalla completa, S subtítulos.'
}
finally {
  Pop-Location
}
