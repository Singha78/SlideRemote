@echo off
chcp 65001 >nul
title SlideRemote - serveur PowerPoint
cd /d "%~dp0"

where python >nul 2>nul
if errorlevel 1 (
    echo Python n'est pas installé. Installez-le depuis https://www.python.org/downloads/
    pause
    exit /b 1
)

python -c "import win32com.client" >nul 2>nul
if errorlevel 1 (
    echo Installation de pywin32...
    python -m pip install --user pywin32
)

python slideremote_server.py
pause
