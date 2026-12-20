@echo off
setlocal
set "PYTHONUTF8=1"
title PolyStrata Standalone [SC117 Qwen4-35B-A3B-abliterated UD-IQ4_XS]
cd /d "%~dp0..\terminal"

if "%PORT%"=="" set "PORT=18200"

echo ========================================================
echo   PolyStrata Standalone v0.2.20-poly.16 [SC117 Qwen4-35B-A3B-abliterated + BF16 PLE + DFlash2]
echo   Quant: SC117 P3 Abliterated UD-IQ4_XS + Shared BF16 PLE (mmap) + DFlash2 (Q4_0)
echo   Engine: strata-poly v0.1.66 poly.16 (CUDA 13.0, qwen4exp + BasinKV + DFlash2 + 106K Q4 Draft Head)
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core) + 32GB DDR5
echo   Context: 262144 (BasinKV sphere + wht_int4, 84.1 MiB GPU KV), Defer-Rank 4, Stage-Ring 1 + Next 1, Swaps 64
echo   Memory: VRAM-Reserve 256 MiB (~1056-1088 MiB free), RAM-Experts All (-1), Conv-Cache 1024 MiB, Prompt-Batch 1024
echo   Vision: strata-vision.exe (CPU 16T / 0MB VRAM, max_tokens 512, SHM, mmproj BF16)
echo   Profile: Official Unified Mode (Temp=1.0, Top-P=0.95, Top-K=20, Min-P=0.0, PP=0.0)
echo   Thinking: Effort=high (xhigh/high/low/off), Budget=32768, ServerRestoreThinking=false
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

".venv\Scripts\python.exe" serve\server.py --engine strata --config "strata-qwen4-35b-abliterated-iq4xs.json" --port %PORT%
if errorlevel 1 if not defined NO_PAUSE pause
