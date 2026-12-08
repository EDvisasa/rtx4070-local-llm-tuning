@echo off
setlocal
set "PYTHONUTF8=1"
title PolyStrata Standalone [Cyber-Tiel-Coder-35B-A3B CTF / Security]
cd /d "%~dp0..\terminal"

if "%PORT%"=="" set "PORT=18200"

echo ========================================================
echo   PolyStrata Standalone v0.2.20-poly.10 [Cyber-Tiel-Coder-35B-A3B CTF / Security]
echo   Engine: strata-poly v0.1.66 (CUDA 13.0, Dynamic Adaptive Swap)
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core)
echo   Context: 262144 (KV q8_0), MTP 3 Drafts (window 8), Tail-Skip 6
echo   Memory: VRAM-Reserve 384 MiB, RAM-Experts All (-1), Conv-Cache auto, Prompt-Batch 2048
echo   Vision: strata-vision.exe (CPU 16T / 0MB VRAM, max_tokens 512, mmproj BF16)
echo   Profile: Cybench CTF Mode (Temp=0.6, Top-P=0.95, Top-K=40, Min-P=0.05)
echo   Thinking: Effort=high, Budget=32768, PreserveHistory=true
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

".venv\Scripts\python.exe" serve\server.py --engine strata --config "strata-cyber-tiel-35b-ctf.json" --port %PORT%
if errorlevel 1 pause
