@echo off
setlocal
cd /d "%~dp0.."

if "%CUDA_VISIBLE_DEVICES%"=="" set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
if "%PORT%"=="" set "PORT=18200"
if "%REASONING_EFFORT%"=="" set "REASONING_EFFORT=high"
if "%THINKING_BUDGET%"=="" set "THINKING_BUDGET=32768"
if "%PRESERVE_THINKING%"=="" set "PRESERVE_THINKING=true"
if "%KVMEM_BUDGET%"=="" set "KVMEM_BUDGET=32768"
if "%KVMEM_RESERVE%"=="" set "KVMEM_RESERVE=4096"
if "%KVMEM_SINK%"=="" set "KVMEM_SINK=10240"
if "%KVMEM_HOST_MIB%"=="" set "KVMEM_HOST_MIB=4096"
if "%VISION_RESIDENCY%"=="" set "VISION_RESIDENCY=cpu"
if "%STRATA_I8M_RAW%"=="" set "STRATA_I8M_RAW=0"
if "%STRATA_FREEZE_EXPERTS%"=="" set "STRATA_FREEZE_EXPERTS=1"

echo ========================================================
echo   KVMem PolyStrata v0.20.poly2 [Qwen4-35B-A3B UD-IQ4_XS + BF16 PLE]
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core) + 32GB RAM
echo   Model: Qwen4-35B-A3B-UD-IQ4_XS + BF16 PLE (256K Context, GDN+QSA, Built-in MTP=3)
echo   KVMem: %KVMEM_BUDGET% Resident / %KVMEM_RESERVE% Reserve / Sink %KVMEM_SINK% / %KVMEM_HOST_MIB%MiB Host / KV=q8_0
echo   Opt: Freeze-Experts=1, Defer-Rank 4, Stage-Ring 1, Swaps 0, Ram=-1, 106K Q4 Draft Head, Exact Routing
echo   Vision: strata-vision.exe (%VISION_RESIDENCY% / 0MB VRAM idle, max_tokens=512, mmproj BF16)
echo   Sampling: Official Model-Card Auto (Thinking 1.0/0.95/20 ^| Off 0.7/0.80/20/PP=1.5)
echo   Thinking: Effort=%REASONING_EFFORT%, Budget=%THINKING_BUDGET%, PreserveHistory=%PRESERVE_THINKING%
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "& '%~dp0..\scripts\windows\start-backend.ps1'" ^
  -Backend polystrata ^
  -Model "'D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf'" ^
  -ModelAlias "'Qwen4-35B-A3B'" ^
  -Vision ^
  -VisionResidency %VISION_RESIDENCY% ^
  -VisionTokens 512 ^
  -Mmproj "'D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-IQ4_XS\mmproj-BF16.gguf'" ^
  -Gpu "'%CUDA_VISIBLE_DEVICES%'" ^
  -Port %PORT% ^
  -Context 262144 ^
  -Budget %KVMEM_BUDGET% ^
  -Reserve %KVMEM_RESERVE% ^
  -SinkTokens %KVMEM_SINK% ^
  -HostMiB %KVMEM_HOST_MIB% ^
  -Prefill 1024 ^
  -MaxTokens 65536 ^
  -QueryMaxTokens 2048 ^
  -ReplayMaxTokens 8192 ^
  -KvType q8_0 ^
  -SpeculativeMode mtp ^
  -DraftTokens 3 ^
  -VramReserveMiB 256 ^
  -RetainedSessions 2 ^
  -ReasoningEffort %REASONING_EFFORT% ^
  -ThinkingBudget %THINKING_BUDGET% ^
  -PreserveThinking:$%PRESERVE_THINKING% ^
  -WorkerArgs --threads 8 --ram-experts-mib -1 --expert-swaps 0 --defer-rank 4 --stage-ring 1 --expert-profile "'%~dp0..\packs\qwen4-35b\expert-profile.txt'" --ple-gguf "'D:\LMStudioModels\unsloth\Qwen4-35B-A3B-PLE-BF16\Qwen4-35B-A3B-BF16-00003-of-00003.gguf'" --draft-vocab-file "'D:\Program Files\llama.cpp\polystrata\terminal\data\draft_vocab.bin'" --draft-head-q4

if not defined NO_PAUSE pause
