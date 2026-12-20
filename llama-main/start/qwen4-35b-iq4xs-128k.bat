@echo off
chcp 65001 >nul
cd /d "%~dp0.."

if not exist logs mkdir logs

if "%CUDA_VISIBLE_DEVICES%"=="" set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
if "%PORT%"=="" set "PORT=8080"
if "%REASONING_EFFORT%"=="" set "REASONING_EFFORT=high"
if "%REASONING_BUDGET%"=="" set "REASONING_BUDGET=32768"

echo ========================================================
echo   llama-main b13548 [Qwen4-35B-A3B UD-IQ4_XS 128K]
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core)
echo   Context: 128K (131,072) ^| KV: q8_0 ^| FlashAttn: ON
echo   Opt: --lazy-mode on (PLE mmap) + --moe-cache-fit (cpu-share 1.0)
echo   Perf: 16K Prefill 920.1 t/s ^| Decode 37.6 t/s (6.21 GB VRAM, 1.74 GB free)
echo   Thinking: Effort=%REASONING_EFFORT%, Budget=%REASONING_BUDGET%
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

llama-server.exe ^
  -m "D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf" ^
  --mmproj "D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-IQ4_XS\mmproj-BF16.gguf" ^
  --no-mmproj-offload ^
  --image-min-tokens 1024 ^
  -c 131072 ^
  -np 1 ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  --load-mode mmap ^
  --lazy-mode on ^
  --kv-unified ^
  -ngl 99 ^
  --fit off ^
  --moe-cache-fit ^
  --moe-cache-cpu-share 1.0 ^
  --poll 10 ^
  --no-perf ^
  --no-cache-idle-slots ^
  --sleep-idle-seconds -1 ^
  --keep -1 ^
  -dev CUDA0 ^
  --host 127.0.0.1 ^
  --port %PORT% ^
  --threads 8 ^
  --threads-batch 16 ^
  --prio 2 ^
  --prio-batch 2 ^
  -a "Qwen4-35B-A3B,Qwen4-35B-A3B-UD-IQ4_XS,qwen4-35b-iq4xs" ^
  --reasoning on ^
  --reasoning-effort %REASONING_EFFORT% ^
  --reasoning-budget %REASONING_BUDGET% ^
  --temp 1.0 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --min-p 0.0 ^
  --presence-penalty 0.0 ^
  --repeat-penalty 1.0 ^
  --log-file "logs\llama_server_qwen4_iq4xs_128k.log" ^
  --jinja ^
  --metrics
if not defined NO_PAUSE pause
