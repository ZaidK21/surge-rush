@echo off
rem Convert a car and render its review sheets:   blender\run_car.bat <cars.json key> [paint hex] [--render-only]
rem Example:   blender\run_car.bat eco_starter_versa
cd /d "%~dp0\.."
venv\Scripts\python blender\run_car.py %*
