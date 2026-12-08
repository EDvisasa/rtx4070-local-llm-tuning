@echo off
chcp 65001 >nul
cd /d "%~dp0.."

if not exist logs mkdir logs

if "%CUDA_VISIBLE_DEVICES%"=="" set "CUDA_VISIBLE_DEVICES=<YOUR_GPU_UUID>"
if "%PORT%"=="" set "PORT=8080"
if "%REASONING_EFFORT%"=="" set "REASONING_EFFORT=high"
if "%REASONING_BUDGET%"=="" set "REASONING_BUDGET=32768"

echo ========================================================
echo   llama-main Engine [Cyber-Tiel-Coder-35B-A3B CTF / Security]
echo   Hardware: RTX 4070 Laptop (8GB) + i7-14650HX (8 P-Core)
echo   Context: 128K (131,072) ^| KV: q8_0 ^| FlashAttn: ON
echo   Profile: Cybench CTF Mode (Temp=0.6, Top-P=0.95, Top-K=40, Min-P=0.05)
echo   Thinking: Effort=%REASONING_EFFORT%, Budget=%REASONING_BUDGET%
echo   Port: %PORT% (OpenAI: /v1/chat/completions)
echo ========================================================

llama-server.exe ^
  -m "D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\Cyber-Tiel-Coder-35B-A3B-MTP-UD-Q4_K_XL.gguf" ^
  --mmproj "D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\mmproj-BF16.gguf" ^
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
  --n-cpu-moe 34 ^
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
  -a "Cyber-Tiel-Coder-35B-A3B,cyber-tiel-35b-ctf,cyber-tiel-35b,cyber-tiel-coder-35b-a3b-128k" ^
  --reasoning on ^
  --reasoning-format deepseek ^
  --reasoning-effort %REASONING_EFFORT% ^
  --reasoning-budget %REASONING_BUDGET% ^
  --temp 0.6 ^
  --top-p 0.95 ^
  --top-k 40 ^
  --min-p 0.05 ^
  --presence-penalty 0.0 ^
  --repeat-penalty 1.05 ^
  --log-file "logs\llama_server_cybertiel_ctf_128k.log" ^
  --jinja ^
  --metrics
pause
