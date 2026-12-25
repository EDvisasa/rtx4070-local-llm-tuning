@echo off
setlocal
title Strata 0.2.41 / 0.1.93 - Qwen4-35B-A3B-abliterated UD-IQ4_XS (256K DFlash2 Tuned)
cd /d "%~dp0"
if "%PORT%"=="" set "PORT=18200"

echo ==============================================================================
echo   Strata 0.2.41 / q4_lite 0.1.93 - SC117 Qwen4-35B-A3B-abliterated UD-IQ4_XS
echo   Hardware : RTX 4070 Laptop (8GB VRAM) + i7-14650HX + 32GB RAM
echo   Weights  : SC117 P3 Abliterated UD-IQ4_XS + Shared Lossless BF16 PLE + Multi-Fix v3.2
echo   Tuning   : 256K k8v4 (IMMA TC) + 2000 Slots + DFlash2 selq4 + PF5120 + Pin 12G (2M LP)
echo   KV Cache : 3-Tier (VRAM 256K + 1.5G RAM Park + 8G NVMe Persist)
echo   Perf     : Code 140-144 ^| Prose 80-94 ^| 24K 2428-2713/81-89 t/s (Load ~15s)
echo   Sampling : Official Auto (Thinking 1.0/0.95/20 ^| Off 0.7/0.8/20/PP=1.5)
echo   Vision   : CPU Resident (0MB VRAM, 16T, max_tokens 512, mmproj BF16)
echo   Endpoint : http://127.0.0.1:%PORT%/v1 (OpenAI / Anthropic Compatible)
echo ==============================================================================
echo.

set "PY=C:\Users\<YOUR_USER>\AppData\Local\Python\pythoncore-3.13-64\python.exe"
set "SRV=%~dp0terminal\serve\server.py"
set "CFG=%~dp0configs\qwen4-35b-a3b-abliterated-iq4xs-tuned-256k.json"

if not exist "%PY%" (
  echo [ERROR] Python not found: %PY%
  pause
  exit /b 1
)

echo [INFO] Starting Strata server (SC117 Abliterated IQ4_XS 256K DFlash2)...
echo [INFO] Config: %CFG%
echo.

"%PY%" -u "%SRV%" --engine strata --config "%CFG%" --port %PORT%

echo.
echo [INFO] Strata server stopped.
if not defined NO_PAUSE pause
