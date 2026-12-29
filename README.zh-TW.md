# antigravity-delegate

[![Test](https://github.com/WenyuChiou/antigravity-delegate/actions/workflows/test.yml/badge.svg)](https://github.com/WenyuChiou/antigravity-delegate/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> [English](README.md) · [相容性說明](COMPATIBILITY.md)

透過精簡任務書（brief file）將**有明確邊界、非誠實關鍵（non-honesty-critical）的機械性編碼子任務**委派給 **Google Antigravity CLI (`agy`)** 執行，同時把規劃、審查與最終驗收留在主控 agent 手上。

屬於 [ai-research-skills](https://github.com/WenyuChiou/ai-research-skills) 生態（目前版本：`0.1.8`）。

---

## 適用場景（與不適用場景）

| 適合交給 `antigravity-delegate` | 必須留在主控 agent 親自處理 |
|---|---|
| 跨檔案樣板生成、固定規則改寫 | 架構設計與技術決策 |
| 排版重整、測試骨架撰寫、小範圍機械編輯 | 程式碼審查、資安檢查、完成度判定 |
| 邊界明確且有自動化測試可驗證的任務 | 需求模糊或需要人工／專家判斷的工作 |

> **核心原則：** Wrapper 回傳 `exit 0` 絕不等於驗收通過 — 主控 agent 仍須親自檢視 diff 並執行測試。

---

## 快速安裝

```bash
claude plugin marketplace add WenyuChiou/ai-research-skills
claude plugin install antigravity-delegate@ai-research-skills --scope user
```

**前置需求：** 本機已安裝並登入 `agy` CLI（可用 `agy --version` 確認）。

| 客戶端 | 載入方式 |
|---|---|
| **Claude Code** | 使用上方 `ai-research-skills` marketplace 指令安裝 |
| **Google Antigravity** | 執行 `agy plugin install <path-to-clone>`（或放入 `.agents/plugins/`），或將 `skills/antigravity-delegate/` 複製到 `~/.agents/skills/`（App/CLI）／`~/.gemini/config/skills/`（IDE） |
| **Codex CLI / Gemini CLI / Cursor** | 將 `skills/antigravity-delegate/`（保留 `SKILL.md`、`scripts/` 與 `references/`）複製到工作區 `.agents/skills/` 或目標工具的 skills 目錄 |

<details>
<summary>其他安裝方式：可攜式 skill 目錄或 Google 原生標記</summary>

- **可攜式 skill：** 直接複製 `skills/antigravity-delegate/`（保留內部的 `SKILL.md`、`scripts/` 與 `references/`）到目標工具的 skills 目錄。
- **Google 原生 plugin 標記：** 根目錄 `plugin.json` 與 `skills/*/SKILL.md` 採最小化宣告設計（不含額外 hooks、MCP 伺服器或系統權限）。

</details>

---

## 運作流程與用法

1. 先寫好任務書，明確列出允許修改的路徑、限制與期待產出檔名。
2. 透過同步 wrapper 呼叫 `agy`（Bash 使用 `scripts/run_agy.sh`，Windows PowerShell 使用 `scripts/run_agy.ps1`）。
3. 執行結束後，由主控 agent 檢視 diff、跑驗證測試再決定是否採納。

```bash
# Bash (macOS / Linux / Git Bash)
sh scripts/run_agy.sh /abs/path/task.md /abs/path/workspace 300 \
  --verify-file result.md --scope-check --allowed src/target.py
```

```powershell
# Windows PowerShell 5.1+ (powershell 或 pwsh)
powershell -File scripts/run_agy.ps1 -BriefPath C:\abs\path\task.md -Workspace C:\abs\path\workspace -Timeout 300 `
  -VerifyFile result.md -ScopeCheck -Allowed src/target.py
```

在 Windows PowerShell 5.1 執行時，請確認執行原則允許執行本機 `.ps1` 指令碼（詳見 Microsoft [`about_scripts`](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_scripts?view=powershell-5.1) 說明）。

可選的單次執行參數覆寫（未指定時維持 `agy` 既有預設）：

```bash
sh scripts/run_agy.sh /abs/path/task.md /abs/path/workspace 300 --model <id> --effort <level>
```

可用 `agy models` 與 `agy --help` 查看本機支援的模型與推理深度等級。

---

## 與相鄰委派通道的定位比較

| 通道 | 底層工具 | 適用定位 |
|---|---|---|
| **`antigravity-delegate`** | Google Antigravity (`agy`) | 經由 Antigravity CLI 執行具備產出檢查與範圍防護的機械性子任務 |
| [`codex-delegate`](https://github.com/WenyuChiou/codex-delegate) | OpenAI Codex (`codex`) | 經由同步 Bash/PowerShell wrapper 與 `result.json` 執行機械編碼與重構 |
| 主環境原生 subagent（`/swarm`、`Agent`） | 同一個宿主環境 | 需共享對話脈絡或在隔離 worktree 平行開發與查錯 |

---

## 安全防護與離線測試

- **強制逾時與程序清理：** 依 `TIMEOUT` 限制執行時間，逾時時徹底結束子程序樹（Unix `SIGKILL`／Windows Job Object），並將 log 上限控制於 10 MiB。
- **產出合約驗證（`--verify-file` / `--verify-sentinel`）：** 若 `agy` 自稱成功，但指定產出缺漏、空白、沿用執行前舊檔未更新，或缺少指定標記，回傳結束碼 `3`。
- **可選範圍檢查（`--scope-check`）：** 呼叫 `research-hub context check-scope` 確認改動沒有超出 `--allowed` / `--expected` 範圍。
- **驗證／配額分類：** 若 CLI 失敗訊息符合登入過期或配額不足特徵，轉碼為 `4` 並提示重新登入（成功回傳不會被誤判覆寫）。

執行離線測試套件：

```bash
python -m pytest -q
sh tests/test_run_agy.sh
```

<details>
<summary>驗證背景、結束碼與 2026-07 實測相容性紀錄（v0.1.8）</summary>

- **歷史基準測試（`mc11` / `mc12`）：** 早期未強化前版本於 2026-07 通過預先註冊的 `k=5` 可靠度測試（`5/5 PASS`，含範圍內編輯、誘餌檔未碰觸與明確問題回報，零 git 操作），紀錄於 [`fable-method-harness`](https://github.com/WenyuChiou/fable-method-harness)。
- **保留旗標原因：** 當時實測顯示 `--print` 若未搭配 `--mode accept-edits` 與 `--dangerously-skip-permissions`，會在非互動環境靜默結束而不寫檔，因此 wrapper 仍保留此明確模式並僅建議用於授權明確的工作目錄。
- **結束碼判讀：** `agy` 本身也可能回傳 `2`/`3`/`4`，請以 stderr 輸出的 wrapper 前綴判斷是否為包裝器攔截。
- `--model` / `--effort` 傳遞與 `0.1.4`–`0.1.8` 變更細節請見[相容性說明](COMPATIBILITY.md)。

</details>

## 授權

MIT
