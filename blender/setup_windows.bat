@echo off
rem One-time setup of the car pipeline on Windows. Needs Python 3.13 (python.org, tick "Add python.exe to PATH").
rem Run from the project folder:   blender\setup_windows.bat
cd /d "%~dp0\.."
py -3.13 -m venv venv || python -m venv venv
venv\Scripts\python -m pip install --upgrade pip
venv\Scripts\python -m pip install -r blender\scripts\requirements.txt
echo.
echo Done. Convert a car with:   blender\run_car.bat eco_starter_versa
