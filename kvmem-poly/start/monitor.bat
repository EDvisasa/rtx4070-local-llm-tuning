@echo off
setlocal EnableExtensions
title KVMem WebUI Monitor

if not defined TARGET_PORT set "TARGET_PORT=18200"
if not defined MONITOR_PORT set "MONITOR_PORT=18199"

set "TARGET_INPUT=%~1"
if not defined TARGET_INPUT set "TARGET_INPUT=%TARGET_PORT%"
if not "%~2"=="" set "MONITOR_PORT=%~2"

if not defined ATTACH_URL (
    echo %TARGET_INPUT%| findstr /r "^[0-9][0-9]*$" >nul
    if not errorlevel 1 (
        set "ATTACH_URL=http://127.0.0.1:%TARGET_INPUT%"
    ) else (
        set "ATTACH_URL=%TARGET_INPUT%"
    )
)

set "UI_ARGS="
if /i "%NO_BROWSER%"=="1" set "UI_ARGS=-NoBrowser"

echo ========================================================
echo   KVMem WebUI Monitor (Attach Mode)
echo   Target Engine : %ATTACH_URL%
echo   Monitor Port  : %MONITOR_PORT% (auto-fallback 18198..18190 if busy)
echo   Note          : Keep this window open while monitoring.
echo ========================================================

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\windows\start-ui.ps1" -Language zh-CN -Port %MONITOR_PORT% -AttachUrl "%ATTACH_URL%" -AutoFallbackPort %UI_ARGS%
set "kvmem_exit=%errorlevel%"
if not "%kvmem_exit%"=="0" (
    echo.
    echo KVMem monitor could not start. Read the message above for details.
    if not defined NO_PAUSE pause
)
exit /b %kvmem_exit%
