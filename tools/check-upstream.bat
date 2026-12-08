@echo off
chcp 65001 >nul
setlocal
set "HAS_JSON="
for %%A in (%*) do (
    if /i "%%~A"=="-Json" set "HAS_JSON=1"
)
if not defined HAS_JSON (
    echo [启动] 正在调用 PowerShell 检查工作区与三引擎上游状态，请稍候...
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check-upstream.ps1" %*
set "rc=%errorlevel%"
if not defined NO_PAUSE (
    if not "%rc%"=="0" (
        echo.
        echo [错误] 检查脚本异常退出，退出代码: %rc%
    )
    echo.
    pause
)
exit /b %rc%
