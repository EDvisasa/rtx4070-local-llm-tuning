# llama.cpp 历史归档与完整脚本快照

> 本文件保存已退役模型（`Ornith-1.5-9B`、`Qwen4-35B-A3B UD-Q4_K_XL`、`Inkling-2-Mini UD-Q4_K_XL`、`llama-kvmem`）、早期基线跑分与完整 `.bat`/`.json` 模版全文，以保持根目录 [AGENTS.md](../AGENTS.md) 精简且不被系统提示词截断。实时生效的启动参数请以各引擎 `start/*.bat` 与 `terminal/strata-*.json` 为准。

---

## 一、[已退役] Ornith-1.5-9B（Qwen 3.5 Attention-SSM 混合架构）解析

> 本地 `Ornith-1.5-9B` 模型权重与启动脚本已清理退役；保留架构机理与显存精算结论供同类混合架构参考。

### 1.1 为什么不能将 KV Cache 放进系统内存（RAM）
- RTX 4070 Laptop 显存带宽 **256 GB/s**，PCIe 4.0 x8/x16 实际带宽 **12~14 GB/s**；启用 `--no-kv-offload` 会使 Decode 从 **45.4 t/s** 跌至 **15~20 t/s**。

### 1.2 GGUF 元数据与显存精算（含 879MB `mmproj`）
- `general.architecture: qwen35`、`block_count: 32`、`full_attention_interval: 4`、`head_count_kv: 4`、`key_length: 256`、`value_length: 256`。
- 32 层中仅 **8 层**为自注意力层生成 KV Cache，其余 24 层为 SSM 循环层（全局状态仅 **24 MB** 恒定），KV 体积仅为同规模 Dense Transformer 的 **25%**。
- 权重 `5.23 GiB` + 视觉头 `0.86 GiB` + 运行时 `~0.50 GiB` = `~6.59 GiB`；128K `q4_0` KV 仅 **$131,072 \times 8 \times 2 \times 4 \times 256 \times 0.5625 \approx 1.17\text{ GiB}$**，合计 `~7.76 GiB <= 8.19 GiB`，必须显式保留 `-ngl 99 --fit-target 256` 避免第 0 层卸载 CPU 导致融合 Gated Delta Net 算子失效。

### 1.3 归档脚本模版（`Ornith-1.5-9B`）
```bat
llama-server.exe ^
  -m "D:\LMStudioModels\deepreinforce-ai\Ornith-1.5-9B-GGUF\Ornith-1.5-9B-Q4_K_M.gguf" ^
  --mmproj "D:\LMStudioModels\deepreinforce-ai\Ornith-1.5-9B-GGUF\mmproj-Ornith-1.5-9B-BF16.gguf" ^
  --image-min-tokens 1024 -ngl 99 -c 131072 -np 1 -fa on -ctk q4_0 -ctv q4_0 ^
  --load-mode none --kv-unified --fit-target 256 --cache-ram 8192 --poll 10 --no-perf ^
  --no-cache-idle-slots --sleep-idle-seconds -1 --keep -1 -dev CUDA0 --host 127.0.0.1 --port %PORT% ^
  -b 2048 --ubatch-size 2048 --threads 8 --threads-batch 16 ^
  --reasoning on --reasoning-format deepseek --reasoning-effort %REASONING_EFFORT% --reasoning-budget %REASONING_BUDGET% ^
  --temp 0.6 --top-p 0.95 --top-k 20 --min-p 0.05 --presence-penalty 0.0 --repeat-penalty 1.0 --jinja --metrics
```

---

## 二、早期基线与退役引擎测试归档

### 2.1 早期主表（`llama-main b12383` & `kvmem-poly` 32K 早期基线）
| 引擎 | 模型 | 权重大小 | 上下文 | KV精度 | Decode | Prefill | 显存 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **kvmem-poly (32K早期)** | **Cyber-Tiel-Coder-35B** (MTP=2) | 21.2 GB | 256K | `q8_0` | 76.90~79.80 t/s | 250.60 t/s（短输入旧录） | 6,927 MiB |
| **kvmem-poly (NInfer `ninfer-serve`)** | **Bonsai-2-27B-PTQ1** (MTP=4) | 5.94 GB | 256K | `rk4v4-e8` | 70.94 t/s | 87.45 t/s (文本) / **836.2 t/s (Overlay单图0.87s)** | 7,101 MiB |
| **llama-main (`b12383`)** | **Ornith-1.5-35B (`-ncmoe 33 dio`)** | 21.7 GB | 128K | `k8v8` | 47.50~47.92 t/s | 700.58~752.45 t/s | 7,426 MiB |
| **llama-main (`b12383`)** | **Hermes-3.6-35B (`moe-cache 2560`)** | 21.5 GB | 128K | `k8v8` | 40.54~41.64 t/s | 673.93~769.70 t/s | 7,220 MiB |
| **llama-main (`b12383`)** | **Cyber-Tiel-Coder-35B (`-ncmoe 34`)** | 22.7 GB | 128K | `k8v8` | 40.88~41.07 t/s | 594.08~601.99 t/s | 7,592 MiB |
| **llama-main** | **[归档] Ornith-1.5-9B (128K/64K)** | 5.23 GB | 128K / 64K | `k4v4` / `k8v8` | 45.44 / 38.45 t/s | 3,273.88 t/s | 7,420 / 7,710 MiB |

### 2.2 `Bonsai-2` `ninfer-serve`（36K 物理池 + GPU Overlay 0.86s 识图）调优归档
- **关键参数**：`--no-cuda-graph --kv-dtype rk4v4-e8 --spec mtp --draft-tokens 4 --default-max-tokens 65536 --vision --vision-residency overlay --vision-max-merged 8192 --thinking-presence-penalty 1.5 --fast-prefill-kernel`（`NINFER_KV_WINDOW=34816`、`NINFER_KV_SINK=5120`、`NINFER_KV_RING=1`、`NINFER_HOST_PAGEABLE=1`、`NINFER_KV_REUSE_HOSTBACKED=1`、`NINFER_TERNARY_PTQ1_FAST=1`、`--max-context 262144 --kv-capacity 36000 --host-kv-mib 12288`）。
- 现该方案已独立至 `D:\Program Files\ninfer-fusion-kvmem`（端口 `8091`），`kvmem-poly` 主力使用 `ninfer-kvmem-server.exe`（`--kvmem` 超池主机分页复用）。

### 2.3 早期思考控制真机打通验证归档（含已退役 `llama-kvmem`）
| 引擎分类 | 测试模型 | 端口 | 就绪 | 开思考 | 关思考 | 结果 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **kvmem-poly (NInfer)** | Bonsai-2 27B PTQ1 | 18200 | 7.1s | 1.27s | 0.54s | [PASS] |
| **kvmem-poly (PolyStrata)** | Tiel-Coder-35B / Hermes-3.6 / Ornith-1.5 | 18200 | 7.5~10.0s | 8.97~11.08s | 0.33~0.73s | [PASS] |
| **llama-main** | Ornith-1.5-9B / Tiel-Coder-35B | 8080 | 11.6s / 26.2s | 0.88s / 2.36s | 0.15s / 1.38s | [PASS] |
| **[退役] llama-kvmem** | Ornith-1.5-9B / Tiel-Coder-35B | 8080 | 5.5s / 26.7s | 0.92s / 2.71s | 0.20s / 1.62s | [PASS] |

---

## 三、启动脚本完整参数快照（以各引擎 `start/*.bat` 为实时基准）

### 3.1 `llama-main` 35B Coding（`llama-main\start\cyber-tiel-35b-coding-128k.bat`）
```bat
llama-server.exe ^
  -m "D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\Cyber-Tiel-Coder-35B-A3B-MTP-UD-Q4_K_XL.gguf" ^
  --mmproj "D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\mmproj-BF16.gguf" ^
  --no-mmproj-offload --image-min-tokens 1024 -c 131072 -np 1 -fa on -ctk q8_0 -ctv q8_0 ^
  --load-mode dio --kv-unified -ngl 99 --n-cpu-moe 34 --fit off --cache-ram 16384 ^
  --poll 10 --no-perf --no-cache-idle-slots --sleep-idle-seconds -1 --keep -1 -dev CUDA0 ^
  --host 127.0.0.1 --port %PORT% -b 2048 --ubatch-size 2048 --threads 8 --threads-batch 16 --prio 2 --prio-batch 2 ^
  -a "Cyber-Tiel-Coder-35B-A3B,cyber-tiel-35b-coding,cyber-tiel-35b,cyber-tiel-coder-35b-a3b-128k" ^
  --reasoning on --reasoning-format deepseek --reasoning-effort %REASONING_EFFORT% --reasoning-budget %REASONING_BUDGET% --no-reasoning-preserve ^
  --temp 0.6 --top-p 0.95 --top-k 20 --min-p 0.0 --presence-penalty 0.0 --repeat-penalty 1.0 --jinja --metrics
```

### 3.2 `kvmem-poly` PolyStrata 35B Coding（`kvmem-poly\start\cyber-tiel-35b-coding.bat`）
```bat
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "& '%~dp0..\scripts\windows\start-backend.ps1'" ^
  -Backend polystrata -Model "'D:\LMStudioModels\peculiar-ragdoll\Cyber-Tiel-Coder-35B-A3B-GGUF-MTP\Cyber-Tiel-Coder-35B-A3B-MTP-UD-Q4_K_XL.gguf'" ^
  -ModelAlias "'Cyber-Tiel-Coder-35B-A3B'" -Vision -VisionResidency cpu -Mmproj "'...\mmproj-BF16.gguf'" ^
  -Gpu "'%CUDA_VISIBLE_DEVICES%'" -Port %PORT% -Context 262144 -Budget 36864 -Reserve 4096 -Prefill 1024 ^
  -MaxTokens 65536 -QueryMaxTokens 8192 -ReplayMaxTokens 65536 -KvType q8_0 -SpeculativeMode mtp -DraftTokens 2 ^
  -ReasoningEffort %REASONING_EFFORT% -ThinkingBudget %THINKING_BUDGET% -PreserveThinking:$false ^
  -WorkerArgs --threads 8 --expert-swaps 0 --tail-skip 6 --elastic-experts-headroom --elastic-headroom-mib 128 --elastic-physical-reserve-mib 512 --temperature 0.6 --top-p 0.95 --top-k 20 --min-p 0.0
```

### 3.3 `kvmem-poly` NInfer Bonsai-2.5 Coding（`kvmem-poly\start\bonsai-2.5-27b-coding.bat`）
```bat
"%WORKER_DIR%\ninfer-kvmem-server.exe" "%MODEL_PATH%" --model-id "Bonsai-2.5-27B-PTQ1" ^
  --host 127.0.0.1 --port %PORT% --max-context 262144 --kvmem --kvmem-budget %KVMEM_BUDGET% --kvmem-gen-reserve 2048 ^
  --kvmem-host-mib 12288 --kvmem-sink-tokens 8192 --kvmem-recent-tokens 2048 --kvmem-sessions 4 ^
  --prefill-chunk 512 --fast-prefill-kernel --kv-dtype rk4v4-e8 --gdn-state-fp16 --no-cuda-graph ^
  --spec mtp --draft-tokens 4 --ngram-draft-tokens 0 --default-max-tokens 65536 ^
  --default-reasoning-effort %REASONING_EFFORT% --default-thinking-budget %THINKING_BUDGET% --max-concurrency 1 ^
  --vision --vision-residency cpu --vision-max-merged %VISION_TOKENS% --presence-penalty 0.0 --min-p 0.0 ^
  --temperature 1.0 --top-p 0.95 --top-k 20 --post-thinking-sampler temp=0.2,top_p=0.95,top_k=20,min_p=0.0,presence=0.0 ^
  --reasoning-loop conclude --device-profile off
```

### 3.4 `polystrata` 独立原版（`polystrata\start\cyber-tiel-35b-coding.bat` & `strata-*.json`）
- `.bat` 入口：`".venv\Scripts\python.exe" serve\server.py --engine strata --config "strata-cyber-tiel-35b-coding.json" --port %PORT%`
- `strata-*.json` 核心 `args`：`--model <GGUF> --max-context 262144 --kv q8_0 --expert-profile <pack>\expert-profile.txt --threads 8 --tail-skip 6 --vram-reserve-mib 384 --conversation-cache-mib auto --ram-experts-mib -1 --prompt-batch 2048`（含 `sampling`、`reasoning_effort`、`reasoning_budget_tokens`、`preserve_thinking`、`vision`、`lib_dirs`）。

---

## 四、[已退役] `Qwen4-35B-A3B UD-Q4_K_XL` 三引擎最佳调优配置与实测归档（2026-12-08）

> 退役原因：在 RTX 4070 Laptop (`8 GB` VRAM) + `32 GB` DDR5 硬件上，同源 `UD-IQ4_XS`（全 40 层 `IQ4_XS` Gate/Up + 原生 `Q4_K` Down，Top-1 `97.05%` / KL `0.0207` vs `Q4_K_XL` `97.69%` / `0.0153`）节省 `~3.67–4.2 GB` 内存与 `270 MiB` 稠密显存，在全上下文深度反超且根治 `polystrata` 32 GB 内存撞红线泄洪问题，故 `UD-Q4_K_XL` 权重与启动文件已清理，完整配置与实测数据归档于此。

### 4.1 实测基准汇总（RTX 4070 Laptop 8 GB + 32 GB DDR5）
| 引擎 | 上下文 / KV / 槽位 | 实测 Prefill | 实测 Decode | 内存 / 显存 |
| :--- | :--- | :--- | :--- | :--- |
| **`strata` (`0.1.74`)** | 256K (`k8v4 --kv-grow`, `1,360` 槽, `pf3072`) | `1,635–1,649 t/s` (`21.5K`) / `1,605 t/s` (`162K`) / `1,483 t/s` (`243K`) | `83.7 → 86.1 t/s` (`20–42K`: `69.5–78.8`, `162K`: `41.5–41.7`, `192K` 458 槽: `26.6–34.6`) | RAM 19.92 GiB (`10G` 锁页覆盖 `57.9%`) / `7,396 → 7,808 MiB` |
| **`polystrata` (`v0.2.20-poly.12`)** | 256K (`BasinKV sphere+wht_int4`, `1,623` 槽) | `721.5 t/s` (`4.6K`) / `1,094.0 t/s` (`16.4K`) / `864.6 t/s` (`70.3K`) | `54.8 → 57.3 t/s` (`70.5K`: `47.6 t/s`, 4/4 双针召回) | 自动 RAM 15.4G / `6,970 → 7,034 MiB` (`915–979` free) |
| **`kvmem-poly` (`v0.20.poly1`)** | 256K (`32K` 物理 + `10K` Sink, `q8_0`, `1,352` 槽) | `897.2 t/s` (`16K`) / `826.1 t/s` (`52K` 超池) | `43.9 t/s` (`4.8K`) / `41.7 t/s` (`16.5K`) / `37.2 t/s` (`52.4K` 超池, 4/4 召回) | Host 4GB / `6,780 → 6,902 MiB` (`1,047` free) |

### 4.2 `strata` 配置快照（原 `strata\configs\qwen4-35b-a3b-q4-tuned-256k.json` & `start-qwen4-q4-tuned.bat`）
```json
{
  "arch": "qwen4exp_q4_lite",
  "exe": "C:\\Users\\<YOUR_USER>\\AppData\\Local\\Strata\\components\\shapes\\q4_lite\\engine\\0.1.74-windows-x86_64-cuda-cuda13\\strata.exe",
  "args": [
    "--pack", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-q4\\pack-trunk40",
    "--native", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-q4\\qwen4-35b-a3b-ud-q4_k_xl-trunk40.gguf",
    "--native-dense-gguf", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-q4\\qwen4-35b-a3b-ud-q4_k_xl-trunk40.gguf",
    "--ple-gguf", "D:\\LMStudioModels\\unsloth\\Qwen4-35B-A3B-UD-Q4_K_XL\\Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf",
    "--expert-profile", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-q4\\expert-profile-learned.bin",
    "--expert-cache", "1320", "--expert-cache-per-layer", "--prefill", "3072",
    "--max-context", "262144", "--kv", "k8v4", "--kv-grow", "--vram-reserve-mib", "128",
    "--pool-affinity", "p-cores", "--host-core", "last",
    "--mtp", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-q4\\mtp-rt-iq4nl",
    "--spec", "3", "--spec-min-p", "0.5",
    "--adapt-every", "12", "--adapt-swaps", "64", "--adapt-decay", "0.90",
    "--prompt-cache-tail", "--vision"
  ],
  "reasoning_effort": "high",
  "reasoning_budget_tokens": 32768,
  "vision": { "gpu": false, "max_tokens": 512, "threads": 16 },
  "env": {
    "STRATA_GRAPH_PRIO": "1", "STRATA_EXPDEC": "1", "STRATA_PREFILL_WARM": "0",
    "STRATA_ROUTE_TAIL_SKIP": "0", "STRATA_KV_GROW_FLOOR": "16",
    "STRATA_ARENA_PIN_GIB": "10", "STRATA_PIN_BY_NEED": "1",
    "STRATA_PF_HC_REGION": "1", "STRATA_MTP_ROOM_MIN": "2048"
  }
}
```

### 4.3 `polystrata` 配置快照（原 `polystrata\terminal\strata-qwen4-35b-q4.json` & `start\qwen4-35b-q4.bat`）
```json
{
  "exe": "d:\\Program Files\\llama.cpp\\polystrata\\terminal\\engine-poly\\strata-poly.exe",
  "args": [
    "--model", "D:\\LMStudioModels\\unsloth\\Qwen4-35B-A3B-UD-Q4_K_XL\\Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf",
    "--max-context", "262144", "--basinkv", "--basinkv-index", "sphere", "--basinkv-kv-quant", "wht_int4",
    "--draft-vocab-file", "d:\\Program Files\\llama.cpp\\polystrata\\terminal\\data\\draft_vocab.bin",
    "--draft-head-q4",
    "--expert-profile", "d:\\Program Files\\llama.cpp\\polystrata\\terminal\\packs\\qwen4-35b\\expert-profile.txt",
    "--threads", "8", "--defer-rank", "4", "--stage-ring", "1", "--stage-next", "1",
    "--expert-swaps", "64", "--vram-reserve-mib", "256",
    "--conversation-cache-mib", "auto", "--prompt-batch", "1024"
  ],
  "arch": "qwen4exp",
  "reasoning_effort": "high", "reasoning_budget_tokens": 32768, "preserve_thinking": false,
  "sampling": { "temperature": 1.0, "top_p": 0.95, "top_k": 20, "min_p": 0.0 },
  "vision": { "gpu": false, "max_tokens": 512, "threads": 16 },
  "env": { "STRATA_I8M_RAW": "0" }
}
```

### 4.4 `kvmem-poly` 启动快照（原 `kvmem-poly\start\qwen4-35b-q4.bat`）
```bat
set "STRATA_I8M_RAW=0" & set "STRATA_FREEZE_EXPERTS=1"
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "& '%~dp0..\scripts\windows\start-backend.ps1'" ^
  -Backend polystrata -Model "'D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-Q4_K_XL\Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf'" ^
  -ModelAlias "'Qwen4-35B-A3B'" -Vision -VisionResidency cpu -VisionTokens 512 ^
  -Mmproj "'D:\LMStudioModels\unsloth\Qwen4-35B-A3B-UD-Q4_K_XL\mmproj-BF16.gguf'" ^
  -Gpu "'%CUDA_VISIBLE_DEVICES%'" -Port %PORT% -Context 262144 ^
  -Budget 32768 -Reserve 4096 -SinkTokens 10240 -HostMiB 4096 -Prefill 1024 ^
  -MaxTokens 65536 -QueryMaxTokens 2048 -ReplayMaxTokens 8192 -KvType q8_0 ^
  -SpeculativeMode mtp -DraftTokens 3 -VramReserveMiB 256 -RetainedSessions 2 ^
  -ReasoningEffort high -ThinkingBudget 32768 -PreserveThinking:$true ^
  -WorkerArgs --threads 8 --ram-experts-mib -1 --expert-swaps 0 --defer-rank 4 --stage-ring 1 --expert-profile "'%~dp0..\packs\qwen4-35b\expert-profile.txt'"
```

---

## 五、[已退役] `Inkling-2-Mini UD-Q4_K_XL` 配置与实测归档（2026-12-08）

> 退役原因：Unsloth `inkling2`（24×3=48L 循环 MoE，17.63 GB）在 8 GB 卡上 256K FP8 KV 占 `4.0 GiB`，长上下文速度与能力均已被 `Qwen4-35B-A3B UD-IQ4_XS` 全面覆盖，故释放 `18.3 GB` 权重及各引擎启动文件，仅保留最佳参数记录于此。

### 5.1 实测基准汇总
| 引擎 | 上下文 / KV | 实测 Prefill | 实测 Decode | 内存 / 显存 |
| :--- | :--- | :--- | :--- | :--- |
| **`polystrata` (`0.1.66 / poly.12`)** | 256K (`fp8`, 无 `tail-skip`) | `775.9 t/s` (`4K`) / `999.9 t/s` (`16K`) | `42.1 → 50.8 t/s` (`effort 0.7: 46.0`, 官方采样 `1.0/1.0/0`) | RAM ~21 GB / `7,127 MiB` |
| **`kvmem-poly` (`v0.20.poly1`)** | 256K (`32K` 物理, `fp8`, `Host 12GB`) | `676.8 t/s` (`4K`, 16K 池 `692.9–710.1`) / `862.0 t/s` (`37.9K` 超池) | `39.0 t/s` (`4K`, 16K 池 `40.3`) / `33.9 t/s` (`37.9K` 超池 100% 召回) | Host 12GB / `6,152~6,798 MiB` |

### 5.2 `polystrata` 配置快照（原 `polystrata\terminal\strata-inkling-2-mini.json`）
```json
{
  "exe": "d:\\Program Files\\llama.cpp\\polystrata\\terminal\\engine-poly\\strata-poly.exe",
  "args": [
    "--model", "D:\\LMStudioModels\\unsloth\\Inkling-2-Mini-UD-Q4_K_XL\\Inkling-2-Mini-UD-Q4_K_XL.gguf",
    "--max-context", "262144", "--kv", "fp8",
    "--expert-profile", "d:\\Program Files\\llama.cpp\\polystrata\\terminal\\packs\\inkling-2-mini\\expert-profile.txt",
    "--threads", "8", "--attn-requant", "q5_k", "--loop-bf16",
    "--vram-reserve-mib", "384", "--conversation-cache-mib", "auto",
    "--ram-experts-mib", "-1", "--prompt-batch", "1024"
  ],
  "reasoning_effort": 0.7, "reasoning_budget_tokens": 16384, "preserve_thinking": false,
  "sampling": { "temperature": 1.0, "top_p": 1.0, "top_k": 0, "min_p": 0.0 },
  "vision": { "gpu": false, "max_tokens": 512, "threads": 16 },
  "env": { "STRATA_I8M_RAW": "0" }
}
```

### 5.3 `kvmem-poly` 启动快照（原 `kvmem-poly\start\inkling-2-mini.bat`）
```bat
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "& '%~dp0..\scripts\windows\start-backend.ps1'" ^
  -Backend polystrata -Model "'D:\LMStudioModels\unsloth\Inkling-2-Mini-UD-Q4_K_XL\Inkling-2-Mini-UD-Q4_K_XL.gguf'" ^
  -ModelAlias "'Inkling-2-Mini'" -Vision -VisionResidency cpu -VisionTokens 512 ^
  -Mmproj "'D:\LMStudioModels\unsloth\Inkling-2-Mini-UD-Q4_K_XL\mmproj-BF16.gguf'" ^
  -Gpu "'%CUDA_VISIBLE_DEVICES%'" -Port %PORT% -Context 262144 ^
  -Budget 32768 -Reserve 4096 -HostMiB 12288 -Prefill 1024 -MaxTokens 65536 ^
  -QueryMaxTokens 2048 -ReplayMaxTokens 8192 -KvType fp8 -SpeculativeMode none ^
  -VramReserveMiB 256 -RetainedSessions 2 -ReasoningEffort high -ThinkingBudget 16384 -PreserveThinking:$false ^
  -WorkerArgs --threads 8 --attn-requant q5_k --loop-bf16 --expert-swaps 128 --expert-profile "'%~dp0..\packs\inkling-2-mini\expert-profile.txt'" --temperature 1.0 --top-p 1.0 --top-k 0 --min-p 0.0
```


---

## 六、[备用保留] `strata` `Qwen4-35B-A3B UD-IQ4_XS` MTP Q4 短程极速配置（2026-12-09）

> 归档原因：日常保持单一入口 [start-qwen4-iq4xs-tuned.bat](../strata/start-qwen4-iq4xs-tuned.bat)（DFlash2 `selq4`，`2,000` 槽，`244K 80.0 t/s`，显存恒定 `7,613 MiB` 留 `336 MiB`），故移除第二个 `.bat` 与 `.json` 启动文件；**本地已打包校验的 `2026-12-07` `IQ4_NL` MTP 资源包 `strata\terminal\models\qwen4-35b-a3b-iq4xs\mtp-rt-iq4nl`（`experts.bin` `452,984,832` B + `dense.bin` `69,106,688` B，31/31 张量 SHA-256 `e45bb952` 校验通过）完整保留在磁盘**，需要复现或 A/B 对照时按以下快照还原即可零重新打包。

### 6.1 实测基准（RTX 4070 8 GB · `q4_lite 0.1.77` · `1,840` 槽）
| 上下文深度 | Prefill | Decode（非思考 / Thinking） | 槽位 / 命中 / 精度 | 显存 |
| :--- | :---: | :---: | :---: | :---: |
| **`4.6K` (3 轮)** | `1,285–1,418 t/s` | **`108.3 / 112.1 / 114.3 t/s`** / `95.3–96.2 t/s` | `1,840` 槽 / `64.8–78.5%` | `7,625 MiB`（余 `324`） |
| **`21.5K`** | **`1,756.0 t/s`** | **`100.2 t/s`**（4 轮均 **`108.7`**） / **`102.6–112.9 t/s`**（均 **`101.8`**） | `1,797` 槽 / `72.8%` | `7,625–7,629 MiB` |
| **`174.1K`** | **`1,527.4 t/s`** | **`70.2 t/s`** | `963` 槽 / MTP `75.0%` / **4/4 针全召回** | `7,629 MiB`（余 `320`） |
| **`244.0K`** | **`1,412.7 t/s`** | **`71.2 t/s`** | `641` 槽 / MTP `81.9%` / **4/4 针全召回** | `7,669 MiB`（余 `280`） |

### 6.2 完整可复现配置快照（原 `strata\configs\qwen4-35b-a3b-iq4xs-mtp-256k.json`）
```json
{
  "arch": "qwen4exp_q4_lite",
  "exe": "C:\\Users\\<YOUR_USER>\\AppData\\Local\\Strata\\components\\shapes\\q4_lite\\engine\\0.1.77-windows-x86_64-cuda-cuda13\\strata.exe",
  "args": [
    "--pack", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\pack-trunk40",
    "--native", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\qwen4-35b-a3b-ud-iq4_xs-trunk40.gguf",
    "--native-dense-gguf", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\qwen4-35b-a3b-ud-iq4_xs-trunk40.gguf",
    "--ple-gguf", "D:\\LMStudioModels\\unsloth\\Qwen4-35B-A3B-UD-IQ4_XS\\Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf",
    "--expert-profile", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\expert-profile-learned.bin",
    "--expert-cache", "1840",
    "--expert-cache-per-layer",
    "--prefill", "3072",
    "--max-context", "262144",
    "--kv", "k8v4",
    "--kv-grow",
    "--vram-reserve-mib", "128",
    "--pool-affinity", "p-cores",
    "--host-core", "last",
    "--mtp", "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\mtp-rt-iq4nl",
    "--mtp-draft-vocab", "D:\\Program Files\\llama.cpp\\strata\\terminal\\data\\draft_vocab.bin",
    "--mtp-q4", "all",
    "--spec", "4",
    "--spec-min-p", "0.5",
    "--lookup-chain", "3",
    "--adapt-every", "12",
    "--adapt-swaps", "64",
    "--adapt-decay", "0.90",
    "--prompt-cache-tail",
    "--vision"
  ],
  "cwd": "D:\\Program Files\\llama.cpp\\strata",
  "tokenizer": "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\pack-trunk40\\tokenizer",
  "expert_profile_save": "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\expert-profile-learned.bin",
  "model_name": "Qwen4-35B-A3B-UD-IQ4_XS",
  "aliases": [
    "Qwen4-35B-A3B",
    "Qwen4-35B-A3B-strata-iq4xs",
    "Qwen4-35B-A3B-strata-q4-lite",
    "qwen4-35b-a3b",
    "qwen4-35b-iq4xs"
  ],
  "reasoning_effort": "high",
  "reasoning_budget_tokens": 32768,
  "memory_guard": false,
  "api_monitor": true,
  "log": "D:\\Program Files\\llama.cpp\\strata\\logs\\qwen4-35b-a3b-iq4xs-mtp.log",
  "port": 18200,
  "gpu": 0,
  "host": "127.0.0.1",
  "open_browser": false,
  "vision": {
    "exe": "C:\\Users\\<YOUR_USER>\\AppData\\Local\\Strata\\components\\shapes\\q4_lite\\engine\\0.1.77-windows-x86_64-cuda-cuda13\\strata-vision.exe",
    "mmproj": "D:\\LMStudioModels\\unsloth\\Qwen4-35B-A3B-UD-IQ4_XS\\mmproj-BF16.gguf",
    "model": "D:\\Program Files\\llama.cpp\\strata\\terminal\\models\\qwen4-35b-a3b-iq4xs\\qwen4-35b-a3b-ud-iq4_xs-trunk40.gguf",
    "gpu": false,
    "max_tokens": 512,
    "threads": 16
  },
  "env": {
    "STRATA_GRAPH_PRIO": "1",
    "STRATA_EXPDEC": "1",
    "STRATA_PREFILL_WARM": "0",
    "STRATA_ROUTE_TAIL_SKIP": "0",
    "STRATA_KV_GROW_FLOOR": "16",
    "STRATA_ARENA_PIN_GIB": "12",
    "STRATA_PIN_BY_NEED": "1",
    "STRATA_PF_HC_REGION": "1",
    "STRATA_MTP_ROOM_MIN": "2048",
    "STRATA_SPEC_COST": "1"
  }
}
```

---

## 七、已退役 35B MoE：`Cyber-Tiel-Coder-35B-A3B` 与 `Hermes-3.6-35B-A3B`（2026-12-21 归档）

> **退役原因**：已全面升级至 `Qwen4-35B-A3B`（官方 `UD-IQ4_XS` + `SC117` P3 无审查版 + 共享无损 `BF16 PLE` + `DFlash2`，全长 256K 吞吐与精度全面超越）；删除原始 GGUF 权重共释放 **`42.93 GB`**（`Cyber-Tiel` `22.03 GB` + `Hermes-3.6` `20.90 GB`）及三引擎共 19 个启动脚本与 7 个 JSON 配置，仅于此保留完整调优参数与基准快照以便随时复现。

### 7.1 原始权重与三引擎最优实测汇总

| 模型 | 原始权重文件 | `polystrata` (`0.1.65`, 256K `q8_0`) | `kvmem-poly` (`v0.20`, 36K 物理池 `q8_0`) | `llama-main` (`b13548`, 128K `k8v8`, `dio`) |
| :--- | :--- | :--- | :--- | :--- |
| **`Cyber-Tiel-Coder-35B-A3B`** | `peculiar-ragdoll/Cyber-Tiel-Coder-35B-A3B-GGUF-MTP/Cyber-Tiel-Coder-35B-A3B-MTP-UD-Q4_K_XL.gguf` (`21.19 GB`) + `mmproj-BF16.gguf` | Prefill `1,350.8 → 1,474.8 t/s` (`13.5K: 2,112` / `32K: 1,878`)<br>Decode **`83.9 → 85.7 t/s`** (`11K: 88.8` / `32K: 65.1`)<br>VRAM `6,784 MiB` / WS `16.9 GB` | Prefill `1,071–1,205 t/s` (4.4K)<br>Decode `68.8–74.2 t/s` (思考峰值 `81.6`)<br>VRAM `6.05–6.81 GB` | Prefill `762.2 t/s` (`b13548`) / `828–853 t/s`<br>Decode `40.9–42.2 t/s`<br>VRAM `7,592–7,626 MiB` |
| **`Hermes-3.6-35B-A3B`** | `LuffyTheFox/Qwen3.6-35B-A3B-Uncensored-Genesis-Hermes-V9-GGUF/Hermes3.6-35B-A3B-Uncensored-Genesis-MTP-MXFP4.gguf` (`20.06 GB`) + `mmproj-...-F16.gguf` | Prefill `809.9 → 1,073.2 t/s` (`11K: 1,419.8`)<br>Decode **`86.6 → 89.6 t/s`** (`t=0 4K: 97.1`)<br>VRAM `7,104 MiB` / WS `16.0 GB` | 同上 36K 物理池方案 | Prefill `828–853 t/s`<br>Decode `42.2 t/s`<br>VRAM `7,220 MiB` |

### 7.2 三引擎核心参数快照（`qwen35moe`）

- **`polystrata`（独立原版）**：
  - 核心参数：`--max-context 262144 --kv q8_0 --expert-profile packs/<model>/expert-profile.txt --threads 8 --tail-skip 6 --expert-swaps 64 --vram-reserve-mib 384 --conversation-cache-mib auto --ram-experts-mib -1 --prompt-batch 2048` + `env: {"STRATA_I8M_RAW": "0"}`（防 sm_89 WDDM 64K–80K `nvlddmkm Id=13`）；
  - Hermes 3.6 需使用外置 `chat_template.jinja`（16,289 chars）；视觉 `strata-vision.exe`（`gpu: false, max_tokens: 512, threads: 16`）。
- **`kvmem-poly`（PolyStrata 后端）**：
  - 必须传 `--expert-swaps 0 --tail-skip 6 --elastic-experts-headroom --elastic-headroom-mib 128 --elastic-physical-reserve-mib 512`（默认 `64` 在 `qwen35moe` 下会引发 PCIe 气泡掉速）；
  - 启动参数：`-Budget 36864 -Reserve 4096 -Prefill 1024 -MaxTokens 65536 -QueryMaxTokens 8192 -ReplayMaxTokens 65536 -KvType q8_0 -SpeculativeMode mtp -DraftTokens 2 -Vision -VisionResidency cpu`。
- **`llama-main`（官方原版，128K `k8v8`）**：
  - 通用：`-ngl 99 --fit off --no-mmproj-offload --load-mode dio --cache-ram 16384 -fa on --kv-unified -b 2048 --ubatch-size 2048 --threads 8 --threads-batch 16 --prio 2 --prio-batch 2`（禁 MTP，防 +2.2 GiB Draft KV OOM）；
  - `Cyber-Tiel-35B (UD-Q4_K_XL)`：`--n-cpu-moe 34`（7,592 MiB，禁用 `--moe-cache-mib`）；
  - `Hermes-3.6-35B (MXFP4)`：`--n-cpu-moe 40 --moe-cache-mib 2560 --moe-cache-cpu-share 1.0`（7,220 MiB）。
- **预设分工**：`coding` 隔离前轮思考（`preserve_thinking: false` / `--no-reasoning-preserve` / `-PreserveThinking:$false`），`ctf` / `general` 保留历史思考，`creative` 默认关闭思考。
