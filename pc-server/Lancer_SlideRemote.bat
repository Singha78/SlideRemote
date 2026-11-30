@echo off
title SlideRemote - serveur PowerPoint
cd /d "%~dp0"

set "PY="
where py >nul 2>nul && set "PY=py -3"
if not defined PY (
    where python >nul 2>nul && set "PY=python"
)
if not defined PY (
    echo Python est introuvable. Installez-le depuis https://www.python.org/downloads/
    echo en cochant "Add python.exe to PATH".
    pause
    exit /b 1
)

%PY% -c "import win32com.client" >nul 2>nul
if errorlevel 1 (
    echo Installation de pywin32...
    %PY% -m pip install --user pywin32
)

%PY% slideremote_server.py
pause
