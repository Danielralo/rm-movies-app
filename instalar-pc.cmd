@echo off
rem Compila e instala RM Movies en esta laptop (doble clic o desde la terminal).
rem Permite ejecutar instalar-pc.ps1 solo esta vez, sin cambiar la configuración de Windows.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0instalar-pc.ps1" %*
pause
