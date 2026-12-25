# RTX 4070 Laptop (8 GB VRAM) 四引擎本地大模型端侧部署与 256K 调优配置集

> **硬件基准**：RTX 4070 Laptop（8 GB VRAM，128-bit，256 GB/s，PCIe 4.0 ~12.7 GB/s，`sm_89`）| Intel i7-14650HX（8 P-Core + 8 E-Core）| 32 GB DDR5-5600 | Windows 11 x64
> **覆盖引擎**：[`Niko1221/Strata`](https://github.com/Niko1221/Strata) · [`simplexai-labs/PolyStrata`](https://github.com/simplexai-labs/PolyStrata) · [`kvmem/kvmem`](https://github.com/kvmem/kvmem)（含 NInfer）· [`ggml-org/llama.cpp`](https://github.com/ggml-org/llama.cpp)

本仓库整理并公开在 **8 GB 显存笔记本 + 32 GB 内存** 上压榨 35B MoE / 27B 端侧大模型的完整调优参数、实测基准、避坑笔记、多仓上游巡检工具以及各引擎现役启动脚本。

---

## 核心实测成绩亮点（8 GB VRAM · 零精度损失）

| 引擎（版本） | 模型 / 量化 | 上下文 / KV 方案 | Prefill 实测 | Decode 实测 | 显存占用（余量） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`strata` (`v0.2.41 / q4_lite 0.1.93`)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` + **BF16 PLE** + DFlash2 `selq4`) | 256K (`k8v4 --kv-grow`, `K8V4_TC=1`, `2,000` 槽, `s7/c0.5`, `pf5120`, `pin 12G`, 32段 `2M` 大页) | **`2,172 t/s`** (`21.5K`)<br>**`2,049 t/s`** (`174.1K`)<br>**`1,946 t/s`** (`244.0K`) | **`101.9` 均 (`21.5K` `114.7 t/s`)**<br>**`95.6 t/s`** (`174.1K`, 4/4 针)<br>**`100.0 t/s`** (`244.0K`, 4/4 针, `962` 槽) | `7,622 → 7,696 MiB`<br>（稳留 `253–327 MiB`） |
| **`strata` (`v0.2.41 / q4_lite 0.1.93`)** | `SC117 Qwen4-35B-A3B-abliterated` (`UD-IQ4_XS` + 共享 **BF16 PLE** + Multi-Fix v3.2) | 256K（同上 + 独立 KV 持久化目录；冷启 `15s`） | **`2,428–2,713 t/s`** (`24.4K`) | **`140–144 t/s`** (`Code`) / **`80–94 t/s`** (`中文`)<br>**`81–89 t/s`** (`24.4K`, 4/4 针) | `7,635 MiB`<br>（稳留 `314 MiB`） |
| **`polystrata` (`v0.2.20-poly.16` DFlash2)** | `Qwen4-35B-A3B`（官方 / `SC117` 无审查, `UD-IQ4_XS` + **BF16 PLE** + DFlash2） | 256K (`BasinKV sphere+wht_int4`, `84.1 MiB` GPU KV, `mmap`) | 官方 **`993.4` / `16K 1,278.3 t/s`**<br>SC117 **`24.4K 1,852.6 t/s`** | 官方 **`76.5`** (`Code 90.1`, `16K 81.4`)<br>SC117 **`Code 102.2`** / `24.4K 66.0` (4/4 针) | `6,861–6,935 MiB`<br>(`1,014–1,088` free) |
| **`kvmem-poly` (`v0.20.poly2`)** | `Qwen4-35B-A3B` (`UD-IQ4_XS` + **BF16 PLE**) | 256K（32K 物理池 + 10K Sink, `q8_0`, `swaps=64`, `106K Q4`草稿头） | `poly.13` 底层 | **`74.4 t/s`** 均速<br>(`Code` 峰值 **`81.4 t/s`**, 命中 `68–78%`) | `6,941 MiB` (`1,008` free) |
| **`kvmem-poly` (`0.19.ninfer1`)** | `Bonsai-2.5-27B-PTQ1` | 256K (`rk4v4-e8`, `MTP=4`) | 超池命中 `96.8%–97.8%` | **`60.2–63.0 t/s`** | `7,150–7,410 MiB` |
| **`llama-main` (`b13548`)** | `Qwen4-35B-A3B` (`UD-IQ4_XS`) | 128K (`k8v8`, `--lazy-mode on` + `--moe-cache-fit`) | **`920.1 t/s`** (`16K`) | `37.6 t/s` (`16K`) | `6,206 MiB` (`1,743` free) |

---

## 仓库目录结构（按实际部署原位排布）

本仓库仅收录**纯文本配置、调优规范、启动脚本与公共工具**，不含任何模型权重（`.gguf`）、引擎二进制（`.exe`/`.dll`）或个人运行日志。

```text
.
├── README.md                  # 本说明文档
├── AGENTS.md                  # 四引擎完整部署规范、硬件调优铁律与全量基准表
├── docs/
│   └── archive.md             # 已退役模型与备用方案（含 Qwen4 MTP Q4 108.7 t/s 完整快照）
├── tools/
│   ├── check-upstream.bat     # 一键巡检 5 个本地仓与 GitHub 上游更新状态
│   ├── check-upstream.ps1     # 纯 7-bit ASCII 巡检核心脚本（支持 -Json / -Offline / -NoFetch）
│   ├── check-upstream.messages.json
│   ├── sync-public.ps1        # 跨五仓脱敏导出/同步公开仓工具
│   ├── warmup.ps1             # 预热辅助脚本
│   └── smart_proxy_openclaw.js
├── strata/                    # Niko1221/Strata (v0.2.41 / q4_lite 0.1.93) 自制配置
│   ├── start-qwen4-iq4xs-tuned.bat
│   ├── start-qwen4-abliterated-iq4xs-tuned.bat
│   └── configs/qwen4-35b-a3b-{,abliterated-}iq4xs-tuned-256k.json
├── polystrata/                # simplexai-labs/PolyStrata (v0.2.20-poly.16) 自制启动与配置
│   ├── start/*.bat
│   ├── terminal/strata-*.json
│   └── tools/poly-diag-monitor.ps1
├── kvmem-poly/                # kvmem/kvmem (v0.20.poly2 + ninfer) 自制启动脚本
│   └── start/*.bat
└── llama-main/                # ggml-org/llama.cpp (b13548) 自制启动脚本与版本清单
    ├── UPSTREAM.json
    └── start/*.bat
```

---

## 复用指南（如何在你的机器上套用）

1. **安装对应上游引擎**：各引擎目录（`strata/`、`polystrata/`、`kvmem-poly/`、`llama-main/`）请先从各自官方仓库获取程序本体，再将本仓库对应路径下的 `.bat` 与 `.json` 放入原位即可。
2. **替换路径占位符**：公开导出时已将本机用户名与硬件标识替换为占位符，使用前请按你本机实际路径全局替换：
   - `<YOUR_USER>` → 你的 Windows 用户名（用于 Python 路径与 `%LOCALAPPDATA%\Strata\components\...`）
   - `<YOUR_GPU_UUID>` → 可选，通过 `nvidia-smi -L` 获取（不指定也可省略）
   - `D:\LMStudioModels\...` → 你本地存放 GGUF 模型的根目录
   - `D:\Program Files\llama.cpp\...` → 你的部署根目录
3. **关键避坑速览**（完整原理与排雷记录见 [AGENTS.md](AGENTS.md)）：
   - **Strata `v0.2.29` 在 32 GB Windows 上**：务必在配置中显式写入 `"memory_guard": false`，否则 `#8413` 会默认注入 `STRATA_RAM_KEEP_GIB=7` 迫使 16 GiB 专家区退回 SSD 读盘（Prefill 暴跌 35%）。
   - **Strata `v0.2.34 / 0.1.84` 在 RTX 4070 (`sm_89`) 上**：**单开 `STRATA_QSA_K8V4_TC=1`**（IMMA Tensor-Core `k8v4` Prompt Attention）即可全长 Prefill 净提速 `+6.6% ~ +9.4%`（`21.5K` 破 `2,172 / 114.7 t/s`、`174K` 破 `2,049 t/s`、`244K` 破 `1,946 / 100.0 t/s`）且 4/4 针全召回；**严禁开 `STRATA_Q4_ARCH=1`**（拉入 `QFUSE=1` 与 `LSA_SCAN=1` 拖慢 Decode）与 **`STRATA_KQP_SPILL=1`**（单聊 `244K` 掉速 `-14.5 t/s`）。
   - **Strata `244K` 显存安全甜点**：8 GB 显存配 DFlash2 `2,000` 槽时，`--prefill 5120` 仅借 `946` 槽，`244K` 留存 `962` 槽（`101.2 t/s`）且稳留 `279 MiB` 空闲；`6144` / `auto:16384` 在超长上下文会触发显存不足。
   - **Strata 三层 KV 持久化 & Windows 大页技巧**：配置已启用 `VRAM 活跃层 + 1.5 GiB RAM 停放层（过滤 <2K 短请求，30 ms 毫秒级切回）+ 8 GiB NVMe SSD 跨重启持久层`；若 Windows 账户已授予 `SeLockMemoryPrivilege`（锁定内存页），建议开机后趁物理内存连续时尽早启动并常驻，可整块命中 `2 MiB` 大页（实测 `21.5K` Prefill 破 `2,000 t/s`）。
   - **PolyStrata 在 RTX 40 系 WDDM 下**：固定环境变量 `STRATA_I8M_RAW=0`，避免 64K–80K 长上下文触发 `nvlddmkm Id=13`。
   - **混合架构 CPU（如 i7-14650HX）**：`llama.cpp` / `polystrata` 固定 `--threads 8 --threads-batch 16`（仅用 P-Core），避免拉入 E-Core 屏障拖慢 Decode。

---

## 许可说明

本仓库中的自制脚本、配置与实测文档默认采用 MIT 许可；各上游推理引擎与模型权重均遵循其各自原始开源协议。
