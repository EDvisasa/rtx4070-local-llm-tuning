@echo off
setlocal
title Strata 0.2.30 / 0.1.79 - Qwen4-35B-A3B UD-IQ4_XS (256K DFlash2 + NHT CVec)
cd /d "%~dp0"
if "%PORT%"=="" set "PORT=18200"

echo ==============================================================================
echo   Strata 0.2.30 / q4_lite 0.1.79 - Qwen4-35B-A3B UD-IQ4_XS (256K DFlash2)
echo   Hardware : RTX 4070 Laptop (8GB VRAM) + i7-14650HX + 32GB RAM
echo   Tuning   : 256K k8v4 (IMMA TC) + 2000 Slots + DFlash2 selq4 + PF5120 + Pin 12G
echo   KV Cache : 3-Tier (VRAM 256K + 1.5G RAM Park + 8G NVMe Persist)
echo   CVec     : qwen4-35b-a3b-cvec-nht.gguf (314 KB) - project mode, layers 1-39
echo   Weights  : UNTOUCHED - refusal steering via control vector, no abliteration
echo   Perf     : baseline 21K 2162/108 ^| 174K 2048/104 ^| 244K 1942/101 t/s
echo   Sampling : Official Auto (Thinking 1.0/0.95/20 ^| Off 0.7/0.8/20/PP=1.5)
echo   Vision   : CPU Resident (0MB VRAM, 16T, max_tokens 512, mmproj BF16)
echo   Endpoint : http://127.0.0.1:%PORT%/v1 (OpenAI / Anthropic Compatible)
echo ==============================================================================
echo.

set "PY=C:\Users\<YOUR_USER>\AppData\Local\Python\pythoncore-3.13-64\python.exe"
set "SRV=%~dp0terminal\serve\server.py"
set "CFG=%~dp0configs\qwen4-35b-a3b-iq4xs-tuned-256k-cvec.json"

if not exist "%PY%" (
  echo [ERROR] Python not found: %PY%
  pause
  exit /b 1
)

echo [INFO] Starting Strata server (IQ4_XS 256K DFlash2 + NHT control vector)...
echo [INFO] Config: %CFG%
echo.

"%PY%" -u "%SRV%" --engine strata --config "%CFG%" --port %PORT%

echo.
echo [INFO] Strata server stopped.
if not defined NO_PAUSE pause