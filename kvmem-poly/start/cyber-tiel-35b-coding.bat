@echo off
setlocal
cd /d "%~dp0.."

if "%CUDA_VISIBLE_DEVICES%"=="" set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
if "%PORT%"=="" set "PORT=18200"
if "%REASONING_EFFORT%"=="" set "REASONING_EFFORT=medium"
if "%THINKING_BUDGET%"=="" set "THINKING_BUDGET=16384"

echo ========================================================
echo   KVMem PolyStrata Engine [Cyber-Tiel-Coder-35B-A3B Coding]
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core)
echo   Model: Cyber-Tiel-Coder-35B-A3B (256K Context, MTP 2 Drafts)
echo   Vision: strata-vision.exe (CPU / 0MB VRAM, mmproj BF16)
echo   Profile: SWE-bench Coding Mode (Temp=0.6, Top-P=0.95, Min-P=0.0)
echo   Thinking: Effort=%REASONING_EFFORT%, Budget=%THINKING_BUDGET%
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "& '%~dp0..\scripts\windows\start-backend.ps1'" ^
  -Backend polystrata ^
  -Model "'D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\Cyber-Tiel-Coder-35B-A3B-MTP-UD-Q4_K_XL.gguf'" ^
  -ModelAlias "'Cyber-Tiel-Coder-35B-A3B'" ^
  -Vision ^
  -VisionResidency cpu ^
  -Mmproj "'D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\mmproj-BF16.gguf'" ^
  -Gpu "'%CUDA_VISIBLE_DEVICES%'" ^
  -Port %PORT% ^
  -Context 262144 ^
  -Budget 36864 ^
  -Reserve 4096 ^
  -Prefill 1024 ^
  -MaxTokens 65536 ^
  -QueryMaxTokens 8192 ^
  -ReplayMaxTokens 65536 ^
  -KvType q8_0 ^
  -SpeculativeMode mtp ^
  -DraftTokens 2 ^
  -ReasoningEffort %REASONING_EFFORT% ^
  -ThinkingBudget %THINKING_BUDGET% ^
  -PreserveThinking:$false ^
  -WorkerArgs --threads 8 --expert-swaps 0 --tail-skip 6 --elastic-experts-headroom --elastic-headroom-mib 128 --elastic-physical-reserve-mib 512 --temperature 0.6 --top-p 0.95 --top-k 20 --min-p 0.0

pause

