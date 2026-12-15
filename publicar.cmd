@echo off
rem Publica RM-Movies.apk en el servidor (doble clic o desde la terminal).
rem Permite ejecutar publicar.ps1 solo esta vez, sin cambiar la configuración de Windows.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0publicar.ps1" %*
pause
