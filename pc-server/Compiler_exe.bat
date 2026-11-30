@echo off
title SlideRemote - compilation de SlideRemote.exe
cd /d "%~dp0"
set "PY=python"
where py >nul 2>nul && set "PY=py -3"
%PY% -m pip install --user --upgrade pywin32 customtkinter "qrcode[pil]" pyinstaller
%PY% -m PyInstaller --noconfirm --onefile --windowed --name SlideRemote --icon "%~dp0slideremote.ico" --add-data "%~dp0slideremote.ico;." --add-data "%~dp0slideremote_logo.png;." --collect-data customtkinter --workpath "%TEMP%\sr_build" --specpath "%TEMP%\sr_build" --distpath dist slideremote_app.py
if errorlevel 1 ( pause & exit /b 1 )
copy /y dist\SlideRemote.exe ..\SlideRemote.exe >nul
echo.
echo SlideRemote.exe est pret dans le dossier SlideRemote.
pause
