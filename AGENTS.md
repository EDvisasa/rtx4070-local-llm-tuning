# llama.cpp 四引擎端侧部署与优化规范（polystrata / kvmem-poly / llama-main / strata）

> **硬件基准**：RTX 4070 Laptop (`8,188 MiB` VRAM, 128-bit, 256 GB/s, PCIe 4.0 ~12-14 GB/s, UUID `<YOUR_GPU_UUID>`, sm89) | i7-14650HX (`8 P-Core + 8 E-Core`) | 32 GB DDR5-5600 (~75 GB/s) | Windows 11 x64
> **优化优先级**：1 Decode 吞吐 > 2 KV 精度（`q8_0` / `int8` / `rk4v4-e8` / Strata Hadamard `k8v4` 优先）> 3 上下文容量（`polystrata`/`kvmem-poly`/`strata` 256K、`llama-main` 128K）> 4 显存安全余量（保留 `256~750+ MiB` 防 DWM 崩溃）
> **归档文档**：已退役模型（`Ornith-1.5-9B`、`Ornith-1.5-35B`、`Qwen4-35B-A3B Q3/UD-Q4_K_XL`、`Inkling-2-Mini`、`llama-kvmem`）、早期基线与完整 `.bat`/`.json` 快照已迁至 [docs/archive.md](docs/archive.md)。所有原始通用模型权重统一存放于 `D:\LMStudioModels` 管理（`strata` 专用派生运行包保留在 `strata\terminal\models\` 内）。

---

## 一、SOP：五仓独立 Git、上游巡检与升级提交规范

工作区根目录 `D:\Program Files\llama.cpp` 仅管理全局规范（`AGENTS.md`、`docs/`）与公共工具（`tools/`）；**四大引擎目录已拆分为各自独立的 `.git` 仓库**（根目录 `.gitignore` 已忽略它们，严禁跨仓 `git add`）。

### 1.1 上游巡检工具调用方式（每次调优/基准前必做）
- **人工双击 / 终端直视**：运行 `.\tools\check-upstream.bat`（实时中文进度、耗时与状态汇总，结束会 `pause`）。
- **Agent / 自动化脚本调用（禁止触发 `pause` 卡死）**：必须设置 `NO_PAUSE=1`，推荐配合 `-Json` 输出：
  - 在线完整检查（含 `polystrata` `fetch`）：`NO_PAUSE=1 .\tools\check-upstream.bat -Json`
  - 仅读远端/本地（不执行 `fetch`）：加 `-NoFetch`；离线秒查：加 `-Offline`；同时 fetch `kvmem-poly`：加 `-FetchKvmem`
  - 或直接调用：`powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\check-upstream.ps1 -Json`
- **职责边界**：`check-upstream` **仅做状态巡检**（不会自动下载安装包，也不会修改或 `git commit` 任何文件）。若上游有重大构建更新，Agent 须在对话首部主动提示用户。
- **脚本维护红线**：[check-upstream.ps1](tools/check-upstream.ps1) 故意保持**纯 7-bit ASCII（`0` 非 ASCII 字节）**，中文提示统一放在 [check-upstream.messages.json](tools/check-upstream.messages.json)——修改文案只改 `.json`，勿向 `.ps1` 写入中文（防编辑器去 BOM 后 Windows PowerShell 5.1 解析报错）。

### 1.2 五仓分支结构与升级 / commit 规范

| 本地仓库 | 上游仓库 (`remote`) | 当前基线 / 引擎版本 | 分支规则与升级 / commit 流程 |
| :--- | :--- | :--- | :--- |
| **`.`（根目录）** | 无 | — | 仅提交 `AGENTS.md`、`docs/`、`tools/`、`.gitignore` 到 **`main`**。 |
| **`polystrata/`** | [`simplexai-labs/PolyStrata`](https://github.com/simplexai-labs/PolyStrata) (`origin`) | `v0.2.20-poly.16` (`bb3381bda`) / `strata-poly v0.1.66` (`src 9116f14677184588`, CUDA 13.0，独立 `.venv` 含 `nvidia-cublas 13.0.2`) | `main` 对齐官方稳定 tag，`start/*.bat` 与 `tools/poly-diag-monitor.ps1` **只提交到 `local` 分支**。升级：切 `main` 对齐有预编译包的 tag → 切回 `local` `git rebase main` → 替换 `engine-poly\`（保留 `cublas 13.0.2`）→ 验证后在 `local` commit。 |
| **`kvmem-poly/`** | [`kvmem/kvmem`](https://github.com/kvmem/kvmem) (`upstream`)，子源码 `iamwavecut/ninfer-all` + `simplexai-labs/PolyStrata` | `v0.20.poly2` (`nvidia-gtx10-16-rtx20-30-40-p100-v100`, PolyStrata `v0.2.20-poly.13` CUDA 12 + 保留 `ninfer 0.19.ninfer1` CUDA 13.2) | `upstream-release` 存官方干净基线（`SHA256SUMS` 校验），`start/*.bat`、`start-ninfer.ps1` 与 WebUI 改动**提交到 `main`**。升级新包先更新 `upstream-release` 再 `rebase`/`merge` `main`（保留 `workers/ninfer/`）；勿把已忽略的 `workers/`、`runtime/`、`ui/dist/`、`packs/` 纳入 Git。 |
| **`llama-main/`** | [`ggml-org/llama.cpp`](https://github.com/ggml-org/llama.cpp) (`upstream`) | `1.2.0-dev / b13548-18e1bd7e5` (CUDA 13.5) | 仅跟踪 `start/*.bat`、`LICENSE-LLVM-OpenMP`、`UPSTREAM.json`（忽略 `*.exe`/`*.dll`/`logs/`）。已配置 `remote.upstream.tagOpt = --no-tags` 且 `upstream/master` 为 `--depth=1` 浅边界（**禁止无参数 `unshallow` 或拉取 `8,850+` 个 tags**）。更换 Release zip 后需同步修改 `UPSTREAM.json` 并在 `llama-main` 的 `main` 提交；看最新源码用 `git -C llama-main fetch upstream` + `ls-tree`/`show`。 |
| **`strata/`** | [`Niko1221/Strata`](https://github.com/Niko1221/Strata) (`origin`) | `v0.2.34` / `q4_lite 0.1.84` (CUDA 13，组件位于 `%LOCALAPPDATA%\Strata\components\`) | 本地启动脚本 `start-qwen4-iq4xs-tuned.bat`（主力 DFlash2）与 `start-qwen4-iq4xs-tuned-cvec.bat`（NHT 控制向量）及 `configs/qwen4-35b-a3b-iq4xs-tuned-256k*.json` 提交到 **`main`**（`terminal/models/`、`logs/`、`dflash2/` 等大文件已忽略；`mtp-rt-iq4nl` 备用资源包保留在本地磁盘）。升级：在 `strata/` 拉取官方新 tag 后同步引擎组件并验证 `configs/*.json` 路径与参数。 |

> [!WARNING]
> **Windows 部署权限注记**：根目录若继承 `Mandatory Label\Low Mandatory Level:(OI)(CI)(NW)`，新建子目录内 `.exe`/`.venv\Scripts\python.exe` 会以 Low Integrity (`0x1000`) 启动，导致 `nvcuda.dll`、`gdi32.dll` 或 Python `_ssl`/`_ctypes` 加载被拒。部署/升级至新目录需脱离父目录 Low 继承并设为 `Medium Mandatory Level`，或解压覆写至已有 Medium ACL 目录。提交前确认对应仓 `git status -s` 状态清晰。

---

## 二、核心硬件与三引擎调优铁律

### 2.1 通用 CPU 与显存原则
- **CPU 线程（i7-14650HX）**：固定 `--threads 8 --threads-batch 16 --prio 2 --prio-batch 2`（拒绝开满 24 线程拉入 E-Core 屏障导致 Decode 跌至 `27.75 t/s`；禁用手工 `--cpu-mask 0x5555 --cpu-strict 1`；禁用 `--prio 3`）。
- **KV / 批处理**：`llama-main` / `polystrata` 统一成对精度（`q8_0` 或 NInfer `rk4v4-e8`），拒绝非旋转 `k8v4`；`llama-main` 使用 `-fa on --kv-unified -b 2048 --ubatch-size 2048`（`strata` 256K 场景允许采用自带 Hadamard 旋转的 `k8v4`/`q4_0`）。

### 2.2 `polystrata`（独立上游原版 · 35B MoE 极速主力，端口 `18200`）
- **核心引擎参数**：`--max-context 262144 --kv q8_0 --expert-profile packs/<model>/expert-profile.txt --threads 8 --tail-skip 6 --vram-reserve-mib 384 --conversation-cache-mib auto --ram-experts-mib -1 --prompt-batch 2048`
  - **保留默认 `--expert-swaps 64`（禁止传 `--expert-swaps 0`）**：`v0.1.65` 异步重叠拷贝使命中率从 ~`37%` 升至 `61.7%–68.3%`；
  - **`--ram-experts-mib -1`**：突破默认扣除 `4 GiB` 限制后冷专家零换出抖动，4K–11K Decode 净提速 `+10 ~ +20 t/s`；
  - **`STRATA_I8M_RAW=0`（WDDM 稳定铁律）**：RTX 4070 (`sm_89`) + WDDM 驱动 `610.47` 下，`i8m_kernel<8,8,64,true>`（`RAW=true` `cp.async` + `LDSM.16.M88.4`）在 64K–80K 长上下文 prefill 会偶发全 GPC `nvlddmkm Id=13: Illegal Instruction Encoding`；所有常规 `terminal\strata-*.json` 已固定 `"env": {"STRATA_I8M_RAW": "0"}`（实测 160K 稳定 0 异常），[cyber-tiel-35b-general-diag.bat](polystrata/start/cyber-tiel-35b-general-diag.bat) 默认 `DIAG_I8M_MODE=noraw`（支持 `noraw`/`nomma`/`safe`/`baseline`）；`engine-poly\` 保持 `cublas64_13.dll` / `cublasLt64_13.dll` 对齐 `6,14,11,1302`。
  - 禁用 `--vram-pool`（8GB+256K 报 `HTTP 400`）与 `STRATA_B6_*` 强制环境变量；可选 `--cache-bias 0.25` 极速偏置默认关闭保路由保真。
- **视觉 / 模板 / 采样**：`strata-vision.exe`（`gpu: false, max_tokens: 512, threads: 16` 闲置卸载，支持 `shm=1` 零拷贝 IPC；16 线程批处理编码较 `8T/1024` 提速 ~3× 且不与解码互斥）；`serve\server.py` 不读 `MODEL_CARD_SAMPLING`，需在各 `terminal\strata-*.json` 显式写全 `sampling` / `reasoning_*` / `preserve_thinking`；**Hermes 3.6** 外置 `chat_template.jinja`（16,289 chars）已覆盖至 `packs\hermes-35b\tokenizer\chat_template.jinja`；**Qwen4-35B-A3B**（`qwen4exp`，`UD-IQ4_XS` + 外挂满精 `38.15 GiB` `--ple-gguf` BF16 `mmap`）在 8 GB / 32 GB 机器上采用 **`--basinkv --basinkv-index sphere --basinkv-kv-quant wht_int4`**（禁用 `--basinkv-qsa`：ABBA 实测吞掉 `139` 槽致 Decode 跌 `-12.0 t/s`；禁用 `--basinkv-hot-quant q8_0` 与 `--ple-direct`）+ **`--draft-vocab-file terminal/data/draft_vocab.bin --draft-head-q4 --dflash2 D:\LMStudioModels\RadixArk\Qwen4-35B-A3B-Dflash2`**（ABBA 实测 DFlash2 卸载 MTP 层使 BasinKV 缩至 10 层 `84.1 MiB` GPU KV，总墙钟骤降 **`-20.5%`** `45.87s → 36.49s`、Prefill 暴涨 **`+35.7%`** 至 `993.4 t/s` / `16K` **`1,278.3 t/s`**、Decode 升至 **`76.5 t/s` 均 / `Code 90.1 t/s` / `16K 81.4 t/s`**，显存仅 `6,861–6,893 MiB` 稳留 `1,056–1,088 MiB`）+ **`--ram-experts-mib -1 --conversation-cache-mib 1024 --expert-swaps 64 --defer-rank 4 --stage-ring 1 --stage-next 1 --vram-reserve-mib 256 --prompt-batch 1024`**（彻底关闭 `--tail-skip` 实现精准全路由）；配置显式声明 `"arch": "qwen4exp"` 并对齐官方采样（Thinking `1.0/0.95/20`，Non-thinking `0.7/0.80/20/PP=1.5`）。

### 2.3 `kvmem-poly`（`v0.20.poly2` + `0.19.ninfer1` 双后端 · `Bonsai-2.5 27B` / `Qwen4` KVMem，端口 `18200`）
- **PolyStrata (`v0.20.poly2` / 基于 `v0.2.20-poly.13` CUDA 12，支持 `qwen4exp` / `qwen35moe` / `gemma4`)**：
  - **`Qwen4-35B-A3B`（`qwen4exp`，`UD-IQ4_XS` + 外挂满精 `--ple-gguf` BF16 `mmap` + 内置 MTP `blk.40`）**：采用 **`-KvType q8_0 -Budget 32768 -Reserve 4096 -SinkTokens 10240 -HostMiB 4096 -Prefill 1024 -MaxTokens 65536 -QueryMaxTokens 2048 -ReplayMaxTokens 8192 -SpeculativeMode mtp -DraftTokens 3 -VramReserveMiB 256 -RetainedSessions 2 -Vision -VisionResidency cpu -VisionTokens 512 -ReasoningEffort high -ThinkingBudget 32768 -PreserveThinking:$true`** + **`--ple-gguf <BF16> --draft-vocab-file ... --draft-head-q4 --threads 8 --ram-experts-mib -1 --expert-swaps 64 --defer-rank 4 --stage-ring 1 --expert-profile packs/qwen4-35b/expert-profile.txt`** + **`STRATA_I8M_RAW=0`**（**已取消 `STRATA_FREEZE_EXPERTS=1`**：`poly.13` 底层下 ABBA 实测动态 `--expert-swaps 64` 让缓存命中率从 `30–40%` 翻倍至 **`68.4–77.6%`**，Decode 均速从 `67.2` 跃升至 **`74.4 t/s` (`+10.7%`，`Code` 峰值 `81.4 t/s`)**，且仍稳留 **`1,008 MiB`** 空闲显存；`48K` 池仍掉速禁用）；
  - **`qwen35moe`（35B MoE）**：必须传 `--expert-swaps 0 --tail-skip 6 --elastic-experts-headroom --elastic-headroom-mib 128 --elastic-physical-reserve-mib 512`（默认 `64` 会引发 PCIe 气泡掉速）；启动参数 `-Budget 36864 -Reserve 4096 -Prefill 1024 -MaxTokens 65536 -QueryMaxTokens 8192 -ReplayMaxTokens 65536 -KvType q8_0 -SpeculativeMode mtp -DraftTokens 2 -Vision -VisionResidency cpu`；
  - `tools/polystrata/server.py` 默认注入 `STRATA_I8M_RAW=0` 保 sm_89 WDDM 长上下文稳定并保留 `config["arch"] = "qwen4exp"` 与可选 `sampling` 覆盖；`workers\polystrata\` 自带 CUDA 12 运行库（`cublas64_12.dll`/`cublasLt64_12.dll`/`cudart64_12.dll`），与 `workers\ninfer\` 的 CUDA 13.2 运行库隔离共存；该后端 `server.py` 初次启动直读缓存 `chat_template.jinja`（`-ChatTemplateFile` 仅在线切模生效）。
- **NInfer（`Bonsai-2.5-27B-PTQ1` 主力：`ninfer-kvmem-server.exe 0.19.ninfer1 --kvmem`）**：
  - 核心参数：`--max-context 262144 --kvmem --kvmem-budget 30720 --kvmem-gen-reserve 2048 --kvmem-host-mib 12288 --kvmem-sink-tokens 8192 --kvmem-recent-tokens 2048 --kvmem-sessions 4 --prefill-chunk 512 --fast-prefill-kernel --kv-dtype rk4v4-e8 --gdn-state-fp16 --no-cuda-graph --spec mtp --draft-tokens 4 --default-max-tokens 65536 --vision --vision-residency cpu --reasoning-loop conclude` + `NINFER_TERNARY_PTQ1_FAST=1`（56K–82.7K 超池命中 `96.8%–97.8%`）。
  - 若需 `<1s` GPU Overlay 识图且上下文在 36K 物理池内，改用独立目录 `D:\Program Files\ninfer-fusion-kvmem`（端口 `8091`，`ninfer-serve.exe`；若经 `start-backend.ps1` 需传 `--no-cuda-graph`、`-MaxTokens 65536`、`-FastPrefill`、`--thinking-presence-penalty 1.5`）。

### 2.4 `llama-main`（官方原版对齐基准，端口 `8080`）
- **显存精准分层**：`-ngl 99 --fit off --no-mmproj-offload`（视觉留 RAM，文本 0 显存占用）+ `--load-mode dio --cache-ram 16384`（较 `mmap` 冷启动提速 8~22 倍，禁用 `--load-mode mlock` 锁页 OOM）：
  - `Cyber-Tiel-35B (UD-Q4_K_XL)`：`--n-cpu-moe 34`（7,592 MiB，禁用 `--moe-cache-mib`）
  - `Hermes-3.6-35B (MXFP4)`：`--n-cpu-moe 40 --moe-cache-mib 2560 --moe-cache-cpu-share 1.0`（7,220 MiB，`cpu-share 1.0` 避免 miss 跨 PCIe 卡死）
- **禁止开启 MTP / Speculative**：长上下文会额外分配 ~2.2 GiB Draft KV 导致 OOM。

### 2.5 `strata`（官方原版 `v0.2.34 / q4_lite 0.1.84` · `Qwen4-35B-A3B` 256K 极速主力，端口 `18200`）

> **2026-12-19 引擎升级与实测调优 `q4_lite 0.1.79` → `0.1.84`**（产品 `v0.2.34`，commit `debef41f5c88`，CUDA 13 / sm_89 单体引擎；tarball 与 `strata.exe` SHA-256 均校验通过，驱动 610.47 ≥ 最低 580.65；旧 `0.1.79` 目录已清理）。**实测结论**：保留单开 **`STRATA_QSA_K8V4_TC=1`**（全长 Prefill 净提速 `+6.6% ~ +9.4%`、4/4 针全召回）；**严禁开 `STRATA_Q4_ARCH=1`**（`STRATA_QFUSE=1` 掉速 `-5~-7 t/s`、`STRATA_QSA_LSA_SCAN=1` 在 `244K` 拖慢 Decode `-6~-9 t/s`），亦**不开 `STRATA_KQP_CUDA` / `STRATA_KQP_SPILL`**（单聊 8 GB 4070 下 `KQP_SPILL=1` 在 `244K` 将 Decode 拖低 `-14.5 t/s` 至 `85.5 t/s`）。
- **核心优势与参数**：`38.15 GiB` 原版满精 **BF16 PLE 表**（`D:\LMStudioModels\unsloth\Qwen4-35B-A3B-PLE-BF16\Qwen4-35B-A3B-BF16-00003-of-00003.gguf`）直读 NVMe（`120K rows/s` + `STRATA_SSD_KEEPALIVE`；ABBA 实测与 `10.73 GiB` `IQ4_NL` PLE 速度持平 `0` 损失、仅多占 `+8 MiB` 显存，且零占 RAM），**`UD-IQ4_XS`** 路由专家 `16.25 GiB`（全 40 层 `IQ4_XS` Gate/Up + 原生 `Q4_K` Down；配置必设 **`"memory_guard": false`** 避开 `v0.2.29` `#8413` 在 32 GB Windows 下注入 `STRATA_RAM_KEEP_GIB=7` 导致退回读盘 `FileExpertSource`，并设 **`"engine_silence_s": 600`** 防长上下文超时误杀；固定 **`STRATA_ARENA_PIN_GIB=12` + `STRATA_PIN_BY_NEED=1`** 锁页覆盖 **`91.3–93.5%`** 非驻留冷专家并自动激活 `CPU prefill share`，禁用 `--kv-resident` 防回退 mmap）+ **`--max-context 262144 --kv k8v4 --kv-grow --expert-cache-per-layer --vram-reserve-mib 128 --prefill 5120 --adapt-every 12 --adapt-swaps 64 --adapt-decay 0.90 --prompt-cache-tail --conversation-cache-mib 1536 --conversation-cache-min-free-mib 1024 --conversation-cache-min-tokens 2048 --conversation-cache-park-gain 2048 --conversation-spill-dir logs/conversation-spill --conversation-spill-mib 8192 --conversation-spill-persist`** + `--pool-affinity p-cores --host-core last` + `STRATA_GRAPH_PRIO=1` + `STRATA_PREFILL_WARM=0` + **`STRATA_ROUTE_TAIL_SKIP=0`** + **`STRATA_QSA_K8V4_TC=1`**（**严禁开 `STRATA_ROUTE_TAIL_SKIP=7`、`STRATA_Q4_ARCH=1`、`STRATA_QFUSE=1`、`STRATA_QSA_LSA_SCAN=1`、`STRATA_KQP_SPILL=1`**；`--adapt-async 1` 会关掉 Ada 默认 `STRATA_ADAPT_FETCH=2` 顺路换入，`--host-core sibling` / `--pool-workers 6`、`STRATA_DEQUANT_WIDE=1`、`STRATA_NV8211=1`、`STRATA_PREFILL_LAYER_MAJOR=1`、`STRATA_PROMPT_ATTN_IMMA=1`、`STRATA_PREFILL_DENSE_I8_TC=1`、`STRATA_PREFILL_CPU_SHARE_NT=24/48` 均实测无效或负优化；`--prefill 6144` / `auto:16384` 在 `174K–244K` 触发 `HTTP 400` 显存不足、`--prefill auto` (`8192`) 在 `244K` 仅剩 `35 MiB` 显存余量危险，而 **`--prefill 5120`** 仅借 `946` 槽是 `244K` 显存安全与高吞吐黄金甜点；Windows 不支持 `--aux-cpus auto`；已退役 `UD-Q4_K_XL` 配置见 [docs/archive.md](docs/archive.md)）：
  - **256K 主力（DFlash2 · [start-qwen4-iq4xs-tuned.bat](strata/start-qwen4-iq4xs-tuned.bat) / NHT CVec 变体 [start-qwen4-iq4xs-tuned-cvec.bat](strata/start-qwen4-iq4xs-tuned-cvec.bat)）**：采用官方 `RadixArk/Qwen4-35B-A3B-Dflash2` 打包产物 `qwen4-35b-a3b-dflash2.q4_0-selq4.pack`（`222.7 MB`，SHA-256 `5998c272...` 精确校验，运行时总计 `399 MiB` 含 106K `draft_vocab.bin`）+ **`--draft dflash2 --draft-tap block-input --draft-fallback none --mtp-draft-vocab terminal/data/draft_vocab.bin --spec 7 --draft-conf 0.5 --expert-cache 2000 --prefill 5120`**（不可设 `STRATA_MTP_ROOM_MIN`；ABBA 实测 `--spec 7` 填满已分配的 `8-token` CUDA 图，0 额外显存且较 `--spec 6` 均速 `+8.6%`、`conf=0.6` 落入噪声带内故保留 `0.5`）。因无 MTP 自身 KV 层，起手 **`2,000` 槽**（每层 50 槽），`244K` 仍保留 **`962` 槽**（`54.8%` 命中），`4K–174K` 显存恒定 `7,614 MiB`（留 `335 MiB`）、`244K` 仅 `7,688 MiB`（留 `261 MiB`），`0.1.84` + `STRATA_QSA_K8V4_TC=1` + `2 MiB` 大页实测 **`21.5K: 2,172 / 114.7 t/s`（`4.6K–21.5K` 均速 `101.9 t/s`）、`174.1K: 2,049 / 95.6 t/s`、`244.0K: 1,946 / 100.0 t/s` 且双双 4/4 针全召回**。
  - **备用 MTP 资源留存（无独立脚本）**：`2026-12-07` `IQ4_NL` MTP 运行包（`strata\terminal\models\qwen4-35b-a3b-iq4xs\mtp-rt-iq4nl`，`e45bb952` 31/31 张量 SHA-256 校验，`564 MiB`）保留在本地磁盘以备随时复现对照；最佳参数为 `--mtp ...\mtp-rt-iq4nl --mtp-draft-vocab ...\draft_vocab.bin --mtp-q4 all --spec 4 --spec-min-p 0.5 --lookup-chain 3 --expert-cache 1840` + `STRATA_SPEC_COST=1` + `STRATA_MTP_ROOM_MIN=2048`（`4–21K` 均速 `108.7 t/s` / 峰值 `114.3 t/s`、`174K: 70.2 t/s`、`244K: 71.2 t/s`，完整 JSON 快照见 [docs/archive.md](docs/archive.md) 第六节）。
- **采样 / 思考 / 视觉**：配置保留不写死 `sampling`，由 `serve/server.py` 内置 `MODEL_CARD_SAMPLING` 随 `reasoning_effort` 自动切换官方两套参数（Thinking `1.0/0.95/20`、Off `0.7/0.8/20/PP=1.5`）；别名包含 `Qwen4-35B-A3B`、`Qwen4-35B-A3B-strata-iq4xs`、`Qwen4-35B-A3B-strata-q4-lite`（零破坏兼容 DSHDesktop）；CPU 视觉 `16T / max_tokens 512 / 0 VRAM`（实测 OCR `1.63s`）。

---

## 三、四引擎脚本布局、选型分工与现役实测基准

```
d:\Program Files\llama.cpp\
├── tools\           # check-upstream.bat / .ps1 / .messages.json, warmup.ps1
├── docs\            # archive.md
├── polystrata\      # 独立原版 v0.2.20-poly.16 (:18200) -> terminal\strata-*.json + tools\poly-diag-monitor.ps1 + start\{cyber-tiel,hermes}-35b-*.bat + qwen4-35b-iq4xs.bat (8个)
├── kvmem-poly\      # KVMem v0.20.poly2 + 0.19.ninfer1 (:18200) -> workers\{polystrata,ninfer}\ + start\{cyber-tiel,hermes}-35b-*.bat + qwen4-35b-iq4xs.bat + bonsai-2.5-27b-{coding,general}.bat + monitor.bat (10个)
├── strata\          # 官方 Strata v0.2.34 / q4_lite 0.1.84 (:18200) -> configs\qwen4-35b-a3b-iq4xs-tuned-256k*.json + start-qwen4-iq4xs-tuned*.bat (DFlash2 主力 + CVec 变体；mtp-rt-iq4nl 留存本地)
└── llama-main\      # 官方构建 b13548 (:8080) -> start\{cyber-tiel,hermes}-35b-*-128k.bat + qwen4-35b-iq4xs-128k.bat (7个)
```

| 引擎（现役版本） | 模型 / 预设 | 上下文 (KV) | 实测 Prefill (冷 → 热 / 长) | 实测 Decode | 内存 / 显存 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`strata` (`0.1.84` DFlash2)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` 256K 主力) | 256K (`k8v4 --kv-grow`, `K8V4_TC=1`, **`2,000`槽**, `DFlash2 selq4 s7/c0.5`, `pf5120`, `pin 12G`) | **`2,172 t/s` (`21.5K`)** / **`2,049 t/s` (`174.1K`)** / **`1,946 t/s` (`244.0K`)** | **`101.9` 均 (`21.5K` 峰值 `114.7 t/s`)** / **`95.6 t/s` (`174.1K`, 4/4针)** / **`100.0 t/s` (`244.0K`, 4/4针, `962`槽)** | RAM 16.25 GiB (91.3%锁页) / **`7,614→7,688 MiB` (余 `335→261`)** |
| **`strata` (`0.1.77` MTP 归档)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` 备用参考) | 256K (`k8v4 --kv-grow`, **`1,840`槽**, `12-07 MTP Q4/106K s4/ch3`, `pin 12G`) | `1,756 t/s` (`21.5K`) / `1,527 t/s` (`174.1K`) / `1,413 t/s` (`244.0K`) | `100.2–114.3 t/s` (`4–21K` 均 `108.7`, 思考 `101.8`) / `70.2 t/s` (`174.1K`) / `71.2 t/s` (`244.0K`, 4/4针) | RAM 16.25 GiB (93.5%锁页) / `7,625→7,669 MiB` (余 280–324) |
| **`polystrata` (`0.1.65`)** | `Cyber-Tiel-35B` (`coding`) | 256K (`q8_0`) | `1,350.8 → 1,474.8 t/s` (`13.5K: 2,112` / `32K: 1,878`) | **`83.9 → 85.7 t/s`** (`11K: 88.8` / `32K: 65.1`) | WS 16.9 GB / 6,784 MiB |
| **`polystrata` (`0.1.65`)** | `Hermes-3.6-35B` (`coding`) | 256K (`q8_0`) | `809.9 → 1,073.2 t/s` (`11K: 1,419.8`) | **`86.6 → 89.6 t/s`** (`t=0 4K: 97.1`) | WS 16.0 GB / 7,104 MiB |
| **`polystrata` (`poly.16` DFlash2)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` + **BF16 PLE** 256K) | 256K (`BasinKV sphere+wht_int4`, `84.1 MiB` GPU KV, **`--dflash2`**, `--ple-gguf BF16` `mmap`) | **`993.4 t/s` 均** (`Prose 1,105` / **`16K 1,278.3 t/s`**) | **`76.5 t/s` 均 (`Code 90.1 t/s`, `16K 81.4 t/s`)**（总墙钟 `-20.5%`；禁用 `--basinkv-qsa` / `--ple-direct`） | 全映射 / **`6,861–6,893 MiB` (`1,056–1,088` free)** |
| **`kvmem-poly` (`v0.20.poly2`)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` + **BF16 PLE** 256K) | 256K (32K 物理+10K Sink,`q8_0`, `106K Q4`草稿头, `swaps=64`, `--ple-gguf BF16`) | `poly.13` 底层 + 8-row AVX2 | **`74.4 t/s` 均 (`Code` 峰值 `81.4 t/s`, 命中 `68–78%`)**（动态 `swaps=64` 较冻结 `+10.7%`） | Host 4GB / **`6,941 MiB` (`1,008` free)** |
| **`kvmem-poly` (`v0.20.poly2`)** | `Cyber-Tiel / Hermes` (`PolyStrata`) | 256K (36K 物理,`q8_0`) | `1,071 ~ 1,205 t/s` (4.4K 热, `v0.19.1` 基线) | `68.8 ~ 74.2 t/s`（思考峰值 `81.6`） | WS 20.4~22.2 GB / 6.05~6.81 GB |
| **`kvmem-poly` (`0.19.ninfer1`)** | `Bonsai-2.5-27B-PTQ1` (`--kvmem`) | 256K (`rk4v4-e8`) | 56K–82.7K 超池命中 `96.8%–97.8%` (TTFT `4.5–5.1s`)；Bonsai-2 36K池 `836–901 t/s` | `60.2 ~ 63.0 t/s` (36K池 `MTP=4`) | Host 12GB / 7,150~7,410 MiB |
| **`llama-main` (`b13548`)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` 128K) | 128K (`k8v8`, `--lazy-mode on`, `--moe-cache-fit`) | **`920.1 t/s`** (`16K`) / `521.2 t/s` (`Code`) | **`37.6 t/s`** (`16K`; 不支持外挂 BF16 PLE，读内置 `IQ4_NL`) | mmap / **`6,206 MiB` (`1,743` free)** |
| **`llama-main` (`b13548`)** | `Cyber-Tiel / Hermes` (`dio`) | 128K (`k8v8`) | `762.2` (`b13548` Cyber-Tiel) / `828–853 t/s` | **`40.9`** (`b13548` Cyber-Tiel) / `42.2 t/s` | WS 17.0~19.2 GB / 7.22~7.63 GB |

- **选型建议**：**`0–256K` 全域 `Qwen4-35B-A3B` 极速主力**首选 **`strata` (`v0.2.34 / 0.1.84`, `UD-IQ4_XS` + DFlash2 `selq4` + `STRATA_QSA_K8V4_TC=1`, `2,000` 槽, `pf5120`, `pin 12G`)**（主入口 `start-qwen4-iq4xs-tuned.bat` + cvec 变体，`21.5K: 2,172/114.7 t/s`、`174.1K: 2,049/95.6 t/s`、`244.0K: 1,946/100.0 t/s` 全 4/4 针召回、显存 `7,614→7,688 MiB` 留 `261–335 MiB`；备用 `mtp-rt-iq4nl` 留存本地磁盘、配置归档于 `docs/archive.md`）；需要直读原始 GGUF 多模型切换（`Cyber-Tiel`/`Hermes`/`Qwen4 UD-IQ4_XS + BF16 PLE + DFlash2` `76.5–90.1 t/s`、`16K 1,278/81.4 t/s` + ~`1.05 GB` 空显存）优先 **`polystrata` (`v0.2.20-poly.16`)**；需要 `Q8_0` 满精 KV 超池召回（`Qwen4` `74.4–81.4 t/s`）与 `Bonsai-2.5 27B` 长对话用 **`kvmem-poly` (`v0.20.poly2`)**；官方算子对比与原生视觉验证用 **`llama-main` (`b13548`)**。

---

## 四、思考强度全链路控制与 DSHDesktop 对接

1. **三级控制**：
   - **启动层**：`llama-main` / `kvmem-poly` 用环境变量 `REASONING_EFFORT` (`none`/`minimal`/`low`/`medium`/`high`/`xhigh`，默认 `medium`) 与 `REASONING_BUDGET` / `THINKING_BUDGET`（默认 `16384`）；`polystrata` 在 `strata-*.json` 设置，`.bat` 通过 `PORT`（默认 `18200`）切端口。
   - **API 运行时**：`/v1/chat/completions` 传 `reasoning_effort` 或 `chat_template_kwargs: {"enable_thinking": false}`（注意 `llama-main` 下的 Hermes/Ornith 需用后者才能直接关思考；`polystrata` 下三者对 `reasoning_effort: "none"` 均可直接零思考输出）。
   - **DSHDesktop**：对齐 `C:\Users\<YOUR_USER>\.dsh\profiles\desktop\cordis.patch.yml` 的 `reasoningEfforts` 与 `thinkingBudgets`。
2. **多轮思考历史隔离（三引擎对齐）**：
   - **`coding` 预设隔离前轮 `<think>`**：`polystrata` `"preserve_thinking": false`；`llama-main` `--no-reasoning-preserve`；`kvmem-poly` PolyStrata 用 `powershell -Command` + **`-PreserveThinking:$false`**（不可用 `-File`；注意 Ornith 旧模板及 `ninfer-serve` 在客户端显式回传 `reasoning_content` 时仍会拼回）。
   - **`ctf` / `general`**：保留历史思考；**`creative`**：默认关闭思考（`reasoning_effort: none` / `--reasoning off` / `-ThinkingMode off`）。

| DSH 提供商 | 端口 | 底层引擎 | 模型 ID |
| :--- | :--- | :--- | :--- |
| **PolyStrata (Standalone)** | `:18200/v1` | `polystrata` (`v0.2.20-poly.16`) | `Cyber-Tiel-Coder-35B-A3B`, `Hermes-3.6-35B-A3B`, `Qwen4-35B-A3B` (`UD-IQ4_XS + BF16 PLE + DFlash2`, `76.5–90.1 t/s`) |
| **KVMem-Poly / NInfer** | `:18200/v1` | `kvmem-poly` (`v0.20.poly2`) | `Bonsai-2.5-27B-PTQ1`, `Cyber-Tiel-Coder-35B-A3B`, `Hermes-3.6-35B-A3B`, `Qwen4-35B-A3B` (`UD-IQ4_XS + BF16 PLE + swaps64`, `74.4–81.4 t/s`) |
| **Strata 0.2.34 (`q4_lite`)** | `:18200/v1` | `strata` (`0.1.84`) | `Qwen4-35B-A3B-UD-IQ4_XS` / `Qwen4-35B-A3B-strata-q4-lite` (DFlash2 `2,000`槽 `pf5120` `K8V4_TC=1`: `21K 2172/115`, `174K 2049/96`, `244K 1946/100 t/s`) |
| **NInfer Fusion KVMem 256K** | `:8091/v1` | `D:\Program Files\ninfer-fusion-kvmem` | `Bonsai-2.5-27B-PTQ1` (36K 池 + GPU Overlay `<1s` 识图) |
| **llama.cpp** | `:8080/v1` | `llama-main` (`b13548`) | `cyber-tiel-35b-coding`, `hermes-35b`, `qwen4-35b-iq4xs` |

---

## 五、端侧基准测试与调优纪律（防热漂移与伪结论）

1. **ABBA 交错 A/B 与噪声底**：笔记本 GPU 连续满载会从 `50°C` 升至 `84°C`，严禁仅靠单向 `A → B → C` 顺序下结论；多臂对比须将基线首尾包夹（`A → B → ... → A`）或 ABBA 交错，并用同配置重复测出的波动区间作**噪声底**（噪声带内只记“未证明差异”，不宣称提速）。
2. **严格口径与双门验收**：
   - 文档结论区分 **`实测`**（同机同口径可复现）、**`推算`**（注明锚点与公式）、**`设计`**（未实测）；
   - **配置是否生效只认引擎启动日志**（例如 `large pages`、`pin by need`、`sm_89` 开关表），不认配置文件写了什么；
   - 投机/量化优化须过双门：**质量门**（无损看输出 SHA / 4/4 针召回，有损项默认关闭并显式标注）+ **墙钟门**（同看 `tok/s` 与端到端 `wall` 耗时，防答案变短制造假加速）。
3. **先算账再调参**：接入新模型或新引擎前，先列**显存预算表**（常驻权重 + 专家缓存 + KV + prefill workspace + `>= 256 MiB` WDDM 余量）与**投机盈亏公式** `S ≈ A / (1/TE + d)`（`A` 平均接受长度、`TE = T_AR / T_verify`、`d = T_draft / T_AR`），先测基线接受率与草稿成本再定 `K` 和阈值。
