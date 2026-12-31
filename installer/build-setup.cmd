@echo off
rem ============================================================
rem  YunX Windows setup.exe builder (maintainer helper).
rem  Double-click this file: it builds the app and compiles the
rem  Inno Setup installer, then opens the output folder.
rem  End users only ever need installer\Output\*.exe.
rem ============================================================
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-setup.ps1"
endlocal
