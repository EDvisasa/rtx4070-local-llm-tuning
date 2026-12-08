@echo off
setlocal
set "PYTHONUTF8=1"
title PolyStrata [Cyber-Tiel-35B General - Diag and Stability Mode]
cd /d "%~dp0..\terminal"

if "%PORT%"=="" set "PORT=18200"
if "%AUTO_RECOVER%"=="" set "AUTO_RECOVER=1"
if not "%~1"=="" set "DIAG_I8M_MODE=%~1"
if "%DIAG_I8M_MODE%"=="" set "DIAG_I8M_MODE=noraw"

set "ARG_NORAW="
set "ARG_NOMMA="
set "ARG_SAFE="
if /I "%DIAG_I8M_MODE%"=="noraw" set "ARG_NORAW=-NoI8mRaw"
if /I "%DIAG_I8M_MODE%"=="nomma" set "ARG_NOMMA=-NoI8Mma"
if /I "%DIAG_I8M_MODE%"=="safe" set "ARG_SAFE=-SafeMode"

if "%DIAG_NO_I8M_RAW%"=="1" set "ARG_NORAW=-NoI8mRaw"
if "%DIAG_NO_I8MMA%"=="1" set "ARG_NOMMA=-NoI8Mma"
if "%DIAG_SAFE_PREFILL%"=="1" set "ARG_SAFE=-SafeMode"
set "ISOLATION_ARGS=%ARG_NORAW% %ARG_NOMMA% %ARG_SAFE%"

echo ============================================================================
echo   PolyStrata v0.2.20-poly.10 [Cyber-Tiel-Coder-35B-A3B General - TEST/DIAG]
echo   Stability Tunings:
echo     - cuBLAS 13.0.2 (6,14,11,1302 aligned in engine-poly\)
echo     - --vram-reserve-mib 768 (WDDM headroom) + --prompt-batch 1024 (-1.4GB VRAM)
echo   i8m_kernel Isolation Toggles (DIAG_I8M_MODE=%DIAG_I8M_MODE%):
echo     - noraw [default]: STRATA_I8M_RAW=0 (disable cp.async RAW=true path)
echo     - nomma          : STRATA_PF_I8MMA=0 (disable i8m_kernel int8 MMA)
echo     - safe           : --no-graphs + STRATA_PF_I8MMA=0 + STRATA_GDN_MMA=0
echo     - baseline / raw : stock i8m_kernel (repro baseline)
echo     - Active Args    :%ISOLATION_ARGS%
echo   Error Monitoring:
echo     - Live engine/server logs + 5s GPU clock/temp/power telemetry
echo     - Windows nvlddmkm (Id 13/153), Display (4101), WER (141) auto-capture
echo     - CUDA coredump on exception + dispatch report + poisoned-context auto-recover
echo   Logs: terminal\logs\diag\  (Port: %PORT%)
echo ============================================================================

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\tools\poly-diag-monitor.ps1" -Config "strata-cyber-tiel-35b-general-diag.json" -Port %PORT% -AutoRecover %AUTO_RECOVER% %ISOLATION_ARGS%
if errorlevel 1 pause
