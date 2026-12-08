@echo off
chcp 65001 >nul
setlocal EnableExtensions

:: ============================================================================
:: KVMem NInfer Engine - Bonsai-2.5-27B PTQ1 [Coding / High-Cache KVMem]
:: Engine  : ninfer-kvmem-server.exe (0.19.ninfer1 --kvmem Host RAM Paging)
:: Hardware: RTX 4070 Laptop (8GB VRAM, sm89) + i7-14650HX + 32GB DDR5
:: Context : 256K Logical Context | 32K Active VRAM (30720+2048) + 12GB Host KVMem
:: Quant   : PTQ1_0 lossless Weights + rk4v4-e8 KV + MTP (4 Drafts, q8_g32)
:: Vision  : CPU Vision (--vision-residency cpu --vision-max-merged 256, 0 VRAM; set VISION_TOKENS=1024 for HD)
:: Sampling: Think uses Bonsai-2.5 Official Spec (temp=1.0, top_p=0.95, top_k=20, min_p=0.0)
::           Post-Think code output switches to low-variance (temp=0.2, top_p=0.95, top_k=20, min_p=0.0)
:: ============================================================================

if not defined PORT             set "PORT=18200"
if not defined REASONING_EFFORT set "REASONING_EFFORT=medium"
if not defined THINKING_BUDGET  set "THINKING_BUDGET=16384"
if not defined KVMEM_BUDGET     set "KVMEM_BUDGET=30720"
if not defined VISION_TOKENS    set "VISION_TOKENS=256"
if not defined CUDA_VISIBLE_DEVICES set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
set "CUDA_DEVICE_ORDER=PCI_BUS_ID"

set "MODEL_PATH=D:\LMStudioModels\Bonsai-AI\Bonsai-2.5-27B-PTQ1\bonsai2.5_27b_ternary_ptq1_vision_mtp.ninfer"
set "WORKER_DIR=%~dp0..\workers\ninfer"
set "WORKER_EXE=%WORKER_DIR%\ninfer-kvmem-server.exe"

set "CUDA_BIN="
for %%V in (v13.4 v13.3 v13.2 v13.1 v13.0 v12.9 v12.8 v12.6 v12.4 v12.1) do (
    if not defined CUDA_BIN if exist "%ProgramFiles%\NVIDIA GPU Computing Toolkit\CUDA\%%V\bin\cudart64_*.dll" set "CUDA_BIN=%ProgramFiles%\NVIDIA GPU Computing Toolkit\CUDA\%%V\bin"
)
if exist "d:\CUDA\v13.4\bin\cudart64_*.dll" (
    set "CUDA_BIN=d:\CUDA\v13.4\bin"
)
if defined CUDA_BIN (
    set "PATH=%WORKER_DIR%;%CUDA_BIN%;%CUDA_BIN%\x64;%PATH%"
) else (
    set "PATH=%WORKER_DIR%;%PATH%"
)

if not exist "%WORKER_EXE%" (
    echo [ERROR] Engine binary not found: "%WORKER_EXE%"
    if not defined NO_PAUSE pause
    exit /b 1
)
if not exist "%MODEL_PATH%" (
    echo [ERROR] Model file not found: "%MODEL_PATH%"
    if not defined NO_PAUSE pause
    exit /b 1
)

for %%P in (ninfer-kvmem-server.exe ninfer-serve.exe) do (
    tasklist /fi "imagename eq %%P" 2>nul | findstr /i "%%P" >nul
    if not errorlevel 1 (
        echo [WARNING] Lingering %%P process detected. Terminating...
        taskkill /f /im %%P >nul 2>nul
        timeout /t 1 /nobreak >nul
    )
)

netstat -ano -p tcp | findstr ":%PORT% " | findstr "LISTENING" >nul
if not errorlevel 1 (
    echo [WARNING] Port %PORT% is already in use. Waiting for release...
    timeout /t 2 /nobreak >nul
)

set "NINFER_TERNARY_PTQ1_FAST=1"

echo ========================================================
echo   KVMem NInfer Engine [Bonsai-2.5-27B PTQ1 Coding]
echo   Engine  : ninfer-kvmem-server.exe (0.19.ninfer1 --kvmem)
echo   Hardware: RTX 4070 Laptop (8GB sm89) + 32GB RAM
echo   Context : 256K Logical ^| VRAM Budget=%KVMEM_BUDGET%+2048 ^| Host=12288 MiB
echo   Cache   : Sink=8192 ^| Recent=2048 ^| Sessions=4 ^| FastPrefill=512
echo   Vision  : CPU Vision (0MB VRAM, MaxMerged=%VISION_TOKENS%)
echo   Think   : Official Spec (Temp=1.0, Top-P=0.95, Top-K=20, Min-P=0.0)
echo   Answer  : Post-Think Coding (Temp=0.2, Top-P=0.95, Top-K=20, Min-P=0.0)
echo   Safety  : --reasoning-loop conclude ^| Effort=%REASONING_EFFORT% ^| Budget=%THINKING_BUDGET%
echo   Endpoint: http://127.0.0.1:%PORT%/v1
echo ========================================================

"%WORKER_EXE%" "%MODEL_PATH%" ^
    --model-id "Bonsai-2.5-27B-PTQ1" ^
    --host 127.0.0.1 ^
    --port %PORT% ^
    --max-context 262144 ^
    --kvmem ^
    --kvmem-budget %KVMEM_BUDGET% ^
    --kvmem-gen-reserve 2048 ^
    --kvmem-host-mib 12288 ^
    --kvmem-sink-tokens 8192 ^
    --kvmem-recent-tokens 2048 ^
    --kvmem-sessions 4 ^
    --prefill-chunk 512 ^
    --fast-prefill-kernel ^
    --kv-dtype rk4v4-e8 ^
    --gdn-state-fp16 ^
    --no-cuda-graph ^
    --spec mtp ^
    --draft-tokens 4 ^
    --ngram-draft-tokens 0 ^
    --default-max-tokens 65536 ^
    --default-reasoning-effort %REASONING_EFFORT% ^
    --default-thinking-budget %THINKING_BUDGET% ^
    --max-concurrency 1 ^
    --vision ^
    --vision-residency cpu ^
    --vision-max-merged %VISION_TOKENS% ^
    --presence-penalty 0.0 ^
    --min-p 0.0 ^
    --temperature 1.0 ^
    --top-p 0.95 ^
    --top-k 20 ^
    --post-thinking-sampler temp=0.2,top_p=0.95,top_k=20,min_p=0.0,presence=0.0 ^
    --reasoning-loop conclude ^
    --device-profile off

set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo [ERROR] ninfer-kvmem-server exited with code %EXIT_CODE%
    if not defined NO_PAUSE pause
)
exit /b %EXIT_CODE%
