@echo off
setlocal
cd /d "%~dp0"
set "MHGU_HOME=%CD%\DiffuseGI-Preview"
set "MHGU_DATA_DIR=%CD%\data"
set "MHGU_GAME_DIR="
set "MHGU_SAVE_DIR=%MHGU_HOME%\save"
set "MHGU_RUNTIME_MODS_DIR=%MHGU_HOME%\runtime_mods"
set "MHGU_MODS_DIR=%MHGU_HOME%\mods"
set "MHGU_ENGINE_MODULES_DIR=%MHGU_HOME%\engine_modules"
set "MHGU_MSAA=1"
set "MHGU_LDN_SERVER=Off"
if not exist "%MHGU_HOME%\mhguxx-relink.exe" goto missing
if not exist "%MHGU_DATA_DIR%\exefs\main" goto missing
if not exist "%MHGU_DATA_DIR%\romfs\" goto missing
for %%F in (mhgugame.dll libshaderc_shared.dll SDL3.dll libusb-1.0.dll mhgu_cloud.dll mhguxx-relink-cjk.otf JetBrainsMapleMono-Regular.ttf NotoEmoji-Regular.ttf pipelines.list) do (
    if not exist "%MHGU_HOME%\%%F" (
        copy /b "%%F" "%MHGU_HOME%\%%F" >nul || goto missing
    )
)
start "" /d "%MHGU_HOME%" "%MHGU_HOME%\mhguxx-relink.exe"
exit /b 0
:missing
echo Diffuse GI requires a complete Windows MHGUXX-Relink 1.1-preview installation and game data.
echo Place Play-DiffuseGI.cmd next to the original mhguxx-relink.exe.
pause
exit /b 1
