@echo off
cd /d "%~dp0"
python installer\build.py || exit /b 1
start "" AHDB-Reforged.exe
