@echo off
chcp 65001 >nul
cd /d "%~dp0.."

if not exist logs mkdir logs

if "%CUDA_VISIBLE_DEVICES%"=="" set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
if "%PORT%"=="" set "PORT=8080"
if "%REASONING_EFFORT%"=="" set "REASONING_EFFORT=medium"
if "%REASONING_BUDGET%"=="" set "REASONING_BUDGET=16384"

echo ========================================================
echo   llama-main Engine [Hermes-3.6-35B-A3B Coding]
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core)
echo   Context: 128K (131,072) ^| KV: q8_0 ^| FlashAttn: ON
echo   Profile: Coding / Precise (Temp=0.6, Top-P=0.95, Min-P=0.0, Rep-Pen=1.0)
echo   Thinking: Effort=%REASONING_EFFORT%, Budget=%REASONING_BUDGET%
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

llama-server.exe ^
  -m "D:\LMStudioModels\LuffyTheFox\Qwen3.6-35B-A3B-Uncensored-Genesis-Hermes-V9-GGUF\Hermes3.6-35B-A3B-Uncensored-Genesis-MTP-MXFP4.gguf" ^
  --mmproj "D:\LMStudioModels\LuffyTheFox\Qwen3.6-35B-A3B-Uncensored-Genesis-Hermes-V9-GGUF\mmproj-Hermes3.6-35B-A3B-Uncensored-Genesis-F16.gguf" ^
  --no-mmproj-offload ^
  --image-min-tokens 1024 ^
  -c 131072 ^
  -np 1 ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  --load-mode dio ^
  --kv-unified ^
  -ngl 99 ^
  --n-cpu-moe 40 ^
  --moe-cache-mib 2560 ^
  --moe-cache-cpu-share 1.0 ^
  --fit off ^
  --cache-ram 16384 ^
  --poll 10 ^
  --no-perf ^
  --no-cache-idle-slots ^
  --sleep-idle-seconds -1 ^
  --keep -1 ^
  -dev CUDA0 ^
  --host 127.0.0.1 ^
  --port %PORT% ^
  -b 2048 ^
  --ubatch-size 2048 ^
  --threads 8 ^
  --threads-batch 16 ^
  --prio 2 ^
  --prio-batch 2 ^
  -a "hermes-35b,Hermes-3.6-35B-A3B" ^
  --reasoning on ^
  --reasoning-format deepseek ^
  --reasoning-effort %REASONING_EFFORT% ^
  --reasoning-budget %REASONING_BUDGET% ^
  --no-reasoning-preserve ^
  --temp 0.6 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --min-p 0.0 ^
  --presence-penalty 0.0 ^
  --repeat-penalty 1.0 ^
  --log-file "logs\llama_server_hermes-35b_coding_128k.log" ^
  --chat-template-file "D:\LMStudioModels\LuffyTheFox\Qwen3.6-35B-A3B-Uncensored-Genesis-Hermes-V9-GGUF\chat_template.jinja" ^
  --jinja ^
  --metrics
pause
