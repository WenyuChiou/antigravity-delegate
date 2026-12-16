# run_agy.ps1 -- PowerShell wrapper for the antigravity-delegate lane.
# Mirrors scripts/run_agy.sh with support for BOTH run_agy.sh CLI syntax
# and PowerShell-style flags (-BriefPath, -Workspace, -TimeoutSec, ...).
#
# Usage (sh-style):
#   run_agy.ps1 <absolute-brief-path> <absolute-workspace-dir> [timeout-sec>30]
#               [--verify-file <path>]... [--verify-sentinel <string>]
#               [--model <id>] [--effort <level>]
#               [--scope-check] [--allowed <path>]... [--expected <path>]...
#
# Usage (PowerShell-style):
#   run_agy.ps1 -BriefPath <path> -Workspace <dir> [-TimeoutSec <int>]
#               [-VerifyFile <path> ...] [-VerifySentinel <string>]
#               [-Model <id>] [-Effort <level>]
#               [-ScopeCheck] [-Allowed <path> ...] [-Expected <path> ...]
#
# Exit codes:
#   0  success (and any verify/scope checks passed)
#   2  usage/environment error (bad args, missing brief/workspace/agy/research-hub,
#      duplicate --verify-sentinel, invalid --scope-check setup)
#   3  verify/scope failed (agy exited 0, but --verify-file missing/empty/stale,
#      --verify-sentinel absent, or --scope-check failed)
#   4  auth/quota failure (agy exited NONZERO and log matches credential/rate-limit patterns)
#   124 timeout (child process tree terminated after TimeoutSec)

$ErrorActionPreference = 'Continue'

function Write-Stderr([string]$Message) {
    [Console]::Error.WriteLine($Message)
}

function Show-UsageAndExit {
    Write-Stderr "usage: run_agy.ps1 <absolute-brief-path> <absolute-workspace-dir> [timeout-sec>30] [--verify-file <path>]... [--verify-sentinel <string>] [--model <id>] [--effort <level>] [--scope-check] [--allowed <path>]... [--expected <path>]..."
    exit 2
}

function Test-IsAbsolutePath([string]$PathValue) {
    if ([string]::IsNullOrEmpty($PathValue)) { return $false }
    return ($PathValue -match '^([A-Za-z]:[\\/]|/|\\\\)')
}

function Get-FileFingerprint([string]$FilePath) {
    $fi = [System.IO.FileInfo]::new($FilePath)
    $ticks = $fi.LastWriteTimeUtc.Ticks
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $hashBytes = $sha.ComputeHash($stream)
        } finally {
            $stream.Dispose()
        }
    } finally {
        $sha.Dispose()
    }
    $hex = [System.BitConverter]::ToString($hashBytes).Replace("-", "").ToLowerInvariant()
    return [PSCustomObject]@{
        Sha256 = $hex
        Ticks  = [long]$ticks
    }
}

function Add-ValueList([System.Collections.Generic.List[string]]$Target, $RawValue, [string]$FlagName, [bool]$RejectFlagShaped) {
    if ($null -eq $RawValue) {
        Write-Stderr "$FlagName needs a value"
        exit 2
    }
    $items = if ($RawValue -is [System.Array]) { $RawValue } else { @($RawValue) }
    if ($items.Count -eq 0) {
        Write-Stderr "$FlagName needs a value"
        exit 2
    }
    foreach ($item in $items) {
        $str = [string]$item
        if ([string]::IsNullOrEmpty($str) -or ($RejectFlagShaped -and $str.StartsWith('-'))) {
            Write-Stderr "$FlagName needs a non-empty non-flag value"
            exit 2
        }
        $Target.Add($str)
    }
}

$BriefPath = ""
$Workspace = ""
$TimeoutStr = "300"
$HasTimeoutPositional = $false
$VerifyFiles = New-Object 'System.Collections.Generic.List[string]'
$VerifySentinel = ""
$HasVerifySentinel = $false
$AgyModel = ""
$AgyEffort = ""
$ScopeCheck = $false
$AllowedPaths = New-Object 'System.Collections.Generic.List[string]'
$ExpectedPaths = New-Object 'System.Collections.Generic.List[string]'

$argList = @($args)
$i = 0
while ($i -lt $argList.Count) {
    $raw = $argList[$i]
    $tok = [string]$raw

    if ($tok -eq '--verify-file' -or $tok -ieq '-VerifyFile') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs a path"; exit 2 }
        Add-ValueList $VerifyFiles $argList[$i + 1] $tok $false
        $i += 2
        continue
    }
    if ($tok -eq '--verify-sentinel' -or $tok -ieq '-VerifySentinel') {
        if ($i + 1 -ge $argList.Count -or [string]::IsNullOrEmpty([string]$argList[$i + 1])) {
            Write-Stderr "$tok needs a string"
            exit 2
        }
        if ($HasVerifySentinel) {
            Write-Stderr "run_agy: duplicate --verify-sentinel is not allowed"
            exit 2
        }
        $VerifySentinel = [string]$argList[$i + 1]
        $HasVerifySentinel = $true
        $i += 2
        continue
    }
    if ($tok -eq '--model' -or $tok -ieq '-Model') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "--model needs a model id (see 'agy models')"; exit 2 }
        $val = [string]$argList[$i + 1]
        if ([string]::IsNullOrEmpty($val) -or $val.StartsWith('-')) {
            Write-Stderr "--model needs a model id (see 'agy models')"
            exit 2
        }
        $AgyModel = $val
        $i += 2
        continue
    }
    if ($tok -eq '--effort' -or $tok -ieq '-Effort') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "--effort needs a level (see 'agy --help')"; exit 2 }
        $val = [string]$argList[$i + 1]
        if ([string]::IsNullOrEmpty($val) -or $val.StartsWith('-')) {
            Write-Stderr "--effort needs a level (see 'agy --help')"
            exit 2
        }
        $AgyEffort = $val
        $i += 2
        continue
    }
    if ($tok -eq '--scope-check' -or $tok -ieq '-ScopeCheck') {
        $ScopeCheck = $true
        $i += 1
        continue
    }
    if ($tok -match '^-ScopeCheck:(true|\$true|false|\$false)$') {
        $ScopeCheck = ($Matches[1] -match 'true')
        $i += 1
        continue
    }
    if ($tok -eq '--allowed' -or $tok -ieq '-Allowed') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs a path"; exit 2 }
        Add-ValueList $AllowedPaths $argList[$i + 1] $tok $true
        $i += 2
        continue
    }
    if ($tok -eq '--expected' -or $tok -ieq '-Expected') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs a path"; exit 2 }
        Add-ValueList $ExpectedPaths $argList[$i + 1] $tok $true
        $i += 2
        continue
    }
    if ($tok -ieq '-BriefPath' -or $tok -ieq '-Brief') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs a path"; exit 2 }
        $val = [string]$argList[$i + 1]
        if ([string]::IsNullOrEmpty($val) -or $val.StartsWith('-')) { Write-Stderr "$tok needs a path"; exit 2 }
        $BriefPath = $val
        $i += 2
        continue
    }
    if ($tok -ieq '-Workspace' -or $tok -ieq '-WorkspaceDir' -or $tok -ieq '-Ws') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs a directory path"; exit 2 }
        $val = [string]$argList[$i + 1]
        if ([string]::IsNullOrEmpty($val) -or $val.StartsWith('-')) { Write-Stderr "$tok needs a directory path"; exit 2 }
        $Workspace = $val
        $i += 2
        continue
    }
    if ($tok -ieq '-TimeoutSec' -or $tok -ieq '-Timeout') {
        if ($i + 1 -ge $argList.Count) { Write-Stderr "$tok needs an integer > 30"; exit 2 }
        $TimeoutStr = [string]$argList[$i + 1]
        $HasTimeoutPositional = $true
        $i += 2
        continue
    }
    if ($tok.StartsWith('-')) {
        Write-Stderr "unknown argument: $tok"
        exit 2
    }

    if ([string]::IsNullOrEmpty($BriefPath)) {
        $BriefPath = $tok
    } elseif ([string]::IsNullOrEmpty($Workspace)) {
        $Workspace = $tok
    } elseif (-not $HasTimeoutPositional) {
        $TimeoutStr = $tok
        $HasTimeoutPositional = $true
    } else {
        Write-Stderr "unknown argument: $tok"
        exit 2
    }
    $i += 1
}

if ([string]::IsNullOrEmpty($BriefPath) -or [string]::IsNullOrEmpty($Workspace)) {
    Show-UsageAndExit
}

if (-not (Test-IsAbsolutePath $BriefPath)) {
    Write-Stderr "brief must be an ABSOLUTE path (agy only sees the granted workspace, not this shell's cwd)"
    exit 2
}
if (-not (Test-IsAbsolutePath $Workspace)) {
    Write-Stderr "workspace must be an ABSOLUTE path (agy --add-dir requirement)"
    exit 2
}
if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) {
    Write-Stderr "brief not found: $BriefPath"
    exit 2
}
if (-not (Test-Path -LiteralPath $Workspace -PathType Container)) {
    Write-Stderr "workspace not found: $Workspace"
    exit 2
}

$Secs = 0
if (-not [int]::TryParse($TimeoutStr, [ref]$Secs) -or $Secs -le 30) {
    Write-Stderr "timeout-sec must be an integer > 30 (margin needed for --print-timeout)"
    exit 2
}

$AgyBin = if (-not [string]::IsNullOrEmpty($env:AGY_BIN)) { $env:AGY_BIN } else { "agy" }
$AgyCmd = Get-Command -Name $AgyBin -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $AgyCmd) {
    Write-Stderr "run_agy: '$AgyBin' not found on PATH -- install Antigravity CLI:"
    Write-Stderr "  curl -fsSL https://antigravity.google/cli/install.sh | bash   (or winget: Google.AntigravityCLI)"
    exit 2
}

$ResearchHubBin = if (-not [string]::IsNullOrEmpty($env:RESEARCH_HUB_BIN)) { $env:RESEARCH_HUB_BIN } else { "research-hub" }
if ($ScopeCheck) {
    if ($AllowedPaths.Count -eq 0) {
        Write-Stderr "run_agy: --scope-check requires at least one --allowed <path>"
        exit 2
    }
    $RhCmd = Get-Command -Name $ResearchHubBin -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $RhCmd) {
        Write-Stderr "run_agy: '$ResearchHubBin' not found on PATH (--scope-check requires research-hub)"
        exit 2
    }
}

if (-not ([System.Management.Automation.PSTypeName]'AntigravityDelegate.ProcessRunner').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace AntigravityDelegate {
    public static class ProcessRunner {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateJobObject(IntPtr lpJobAttributes, string lpName);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateJobObject(IntPtr hJob, uint uExitCode);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        private static readonly char[] NeedsQuotes = new[] {
            ' ', '\t', '\n', '\v', '"', ';', '&', '|', '<', '>', '(', ')', '^'
        };

        public static string QuoteArg(string arg) {
            if (arg.Length > 0 && arg.IndexOfAny(NeedsQuotes) == -1) {
                return arg;
            }
            var sb = new StringBuilder();
            sb.Append('"');
            int bs = 0;
            foreach (char c in arg) {
                if (c == '\\') {
                    bs++;
                } else if (c == '"') {
                    sb.Append('\\', bs * 2 + 1).Append('"');
                    bs = 0;
                } else {
                    sb.Append('\\', bs).Append(c);
                    bs = 0;
                }
            }
            sb.Append('\\', bs * 2).Append('"');
            return sb.ToString();
        }

        private static void KillProcessTree(int pid) {
            try {
                if (Environment.OSVersion.Platform == PlatformID.Win32NT) {
                    var psi = new ProcessStartInfo("taskkill.exe", "/T /F /PID " + pid);
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = true;
                    using (var tk = Process.Start(psi)) {
                        if (tk != null) {
                            tk.WaitForExit(5000);
                        }
                    }
                }
            } catch {
            }
        }

        public static int RunCapped(string fileName, string[] args, string logPath, int timeoutSeconds, long maxBytes, bool wrapCmd) {
            var quoted = new List<string>(args.Length);
            foreach (string a in args) {
                quoted.Add(QuoteArg(a));
            }
            var psi = new ProcessStartInfo();
            if (wrapCmd) {
                string innerCmd = QuoteArg(fileName);
                if (quoted.Count > 0) {
                    innerCmd += " " + string.Join(" ", quoted.ToArray());
                }
                psi.FileName = "cmd.exe";
                psi.Arguments = "/d /c \"" + innerCmd + "\"";
            } else {
                psi.FileName = fileName;
                psi.Arguments = string.Join(" ", quoted.ToArray());
            }
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardInput = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;

            IntPtr hJob = IntPtr.Zero;
            if (Environment.OSVersion.Platform == PlatformID.Win32NT) {
                hJob = CreateJobObject(IntPtr.Zero, null);
            }
            try {
                using (var logStream = new FileStream(logPath, FileMode.Create, FileAccess.Write, FileShare.Read))
                using (var proc = new Process()) {
                    proc.StartInfo = psi;
                    Encoding savedInputEncoding = null;
                    try {
                        savedInputEncoding = Console.InputEncoding;
                        Console.InputEncoding = new UTF8Encoding(false);
                    } catch {
                    }
                    try {
                        proc.Start();
                    } finally {
                        if (savedInputEncoding != null) {
                            try {
                                Console.InputEncoding = savedInputEncoding;
                            } catch {
                            }
                        }
                    }
                    if (hJob != IntPtr.Zero) {
                        try {
                            AssignProcessToJobObject(hJob, proc.Handle);
                        } catch {
                        }
                    }
                    try {
                        proc.StandardInput.Close();
                    } catch {
                    }

                    long remaining = maxBytes;
                    object writeLock = new object();

                    ThreadStart pumpOut = delegate {
                        byte[] buf = new byte[8192];
                        Stream s = proc.StandardOutput.BaseStream;
                        int n;
                        try {
                            while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                                lock (writeLock) {
                                    if (remaining > 0) {
                                        int toWrite = (int)Math.Min(remaining, (long)n);
                                        logStream.Write(buf, 0, toWrite);
                                        remaining -= toWrite;
                                    }
                                }
                            }
                        } catch {
                        }
                    };

                    ThreadStart pumpErr = delegate {
                        byte[] buf = new byte[8192];
                        Stream s = proc.StandardError.BaseStream;
                        int n;
                        try {
                            while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                                lock (writeLock) {
                                    if (remaining > 0) {
                                        int toWrite = (int)Math.Min(remaining, (long)n);
                                        logStream.Write(buf, 0, toWrite);
                                        remaining -= toWrite;
                                    }
                                }
                            }
                        } catch {
                        }
                    };

                    var tOut = new Thread(pumpOut);
                    var tErr = new Thread(pumpErr);
                    tOut.IsBackground = true;
                    tErr.IsBackground = true;
                    tOut.Start();
                    tErr.Start();

                    var sw = Stopwatch.StartNew();
                    long timeoutMs = (long)timeoutSeconds * 1000L;
                    int remWait = (int)Math.Max(0L, timeoutMs - sw.ElapsedMilliseconds);
                    bool exited = proc.WaitForExit(remWait);
                    if (!exited) {
                        if (hJob != IntPtr.Zero) {
                            try { TerminateJobObject(hJob, 124); } catch { }
                        }
                        KillProcessTree(proc.Id);
                        try { proc.Kill(); } catch { }
                        tOut.Join(2000);
                        tErr.Join(2000);
                        logStream.Flush();
                        return 124;
                    }

                    proc.WaitForExit();
                    int remOut = (int)Math.Max(0L, timeoutMs - sw.ElapsedMilliseconds);
                    bool outDone = tOut.Join(remOut);
                    int remErr = (int)Math.Max(0L, timeoutMs - sw.ElapsedMilliseconds);
                    bool errDone = tErr.Join(remErr);
                    if (!outDone || !errDone) {
                        if (hJob != IntPtr.Zero) {
                            try { TerminateJobObject(hJob, 124); } catch { }
                        }
                        KillProcessTree(proc.Id);
                        try { proc.Kill(); } catch { }
                        tOut.Join(2000);
                        tErr.Join(2000);
                        logStream.Flush();
                        return 124;
                    }

                    logStream.Flush();
                    return proc.ExitCode;
                }
            } finally {
                if (hJob != IntPtr.Zero) {
                    try { CloseHandle(hJob); } catch { }
                }
            }
        }
    }
}
"@
}

$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$LogPath = ($BriefPath -replace '\.md$', '') + '_log.txt'
$PrintTimeout = "$($Secs - 30)s"
$ModelLabel = if (-not [string]::IsNullOrEmpty($AgyModel)) { $AgyModel } else { "default" }
$EffortLabel = if (-not [string]::IsNullOrEmpty($AgyEffort)) { $AgyEffort } else { "default" }

$ScopeTmpDir = ""
$BeforeSnap = ""
$BaselineCommit = ""

try {
    if ($ScopeCheck) {
        $ScopeTmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy_scope_" + [System.Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $ScopeTmpDir | Out-Null
        $BeforeSnap = Join-Path $ScopeTmpDir "before_snapshot.json"
        $null = & $ResearchHubBin context check-scope --vault $Workspace --write-snapshot $BeforeSnap
        if ($LASTEXITCODE -ne 0) {
            Write-Stderr "run_agy: failed to write pre-run scope snapshot"
            exit 2
        }
        $GitCmd = Get-Command -Name git -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $GitCmd) {
            $gitOut = & git -C $Workspace rev-parse --verify HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($gitOut -join ""))) {
                $BaselineCommit = ($gitOut | Select-Object -First 1).Trim()
            }
        }
    }

    $PreVerifySnapshots = New-Object 'System.Collections.Generic.List[object]'
    foreach ($vf in $VerifyFiles) {
        $vfPath = if (Test-IsAbsolutePath $vf) { $vf } else { Join-Path $Workspace $vf }
        if ([System.IO.File]::Exists($vfPath)) {
            try {
                $fp = Get-FileFingerprint $vfPath
            } catch {
                Write-Stderr "run_agy: failed to fingerprint pre-existing --verify-file: $vfPath"
                exit 2
            }
            $PreVerifySnapshots.Add([PSCustomObject]@{
                Existed = $true
                Sha256  = $fp.Sha256
                Ticks   = $fp.Ticks
            })
        } else {
            $PreVerifySnapshots.Add([PSCustomObject]@{
                Existed = $false
                Sha256  = ""
                Ticks   = [long]0
            })
        }
    }

    $PromptText = "Read $BriefPath in this workspace and execute it verbatim. Follow its scope confirmation, acceptance checks, and result-file instructions exactly. Do not run any git commands. Reply with the one-line status the brief requests."
    $AgyArgs = New-Object 'System.Collections.Generic.List[string]'
    $AgyArgs.Add("--print")
    $AgyArgs.Add($PromptText)
    $AgyArgs.Add("--add-dir")
    $AgyArgs.Add($Workspace)
    $AgyArgs.Add("--mode")
    $AgyArgs.Add("accept-edits")
    $AgyArgs.Add("--dangerously-skip-permissions")
    $AgyArgs.Add("--print-timeout")
    $AgyArgs.Add($PrintTimeout)
    if (-not [string]::IsNullOrEmpty($AgyModel)) {
        $AgyArgs.Add("--model")
        $AgyArgs.Add($AgyModel)
    }
    if (-not [string]::IsNullOrEmpty($AgyEffort)) {
        $AgyArgs.Add("--effort")
        $AgyArgs.Add($AgyEffort)
    }

    $TargetExe = $AgyCmd.Source
    $LaunchArgs = $AgyArgs.ToArray()
    $WrapCmd = $false
    if ($TargetExe -match '\.ps1$') {
        $PsExe = (Get-Process -Id $PID).Path
        $LaunchArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $TargetExe) + $LaunchArgs
        $TargetExe = $PsExe
    } elseif ($TargetExe -match '\.(cmd|bat)$') {
        $WrapCmd = $true
    }

    $RC = [AntigravityDelegate.ProcessRunner]::RunCapped($TargetExe, $LaunchArgs, $LogPath, $Secs, 10485760, $WrapCmd)

    $LogText = ""
    if (Test-Path -LiteralPath $LogPath -PathType Leaf) {
        $LogText = [System.IO.File]::ReadAllText($LogPath, $Utf8NoBom)
        if (-not [string]::IsNullOrEmpty($LogText)) {
            $lines = $LogText -split "\r?\n"
            if ($lines.Length -gt 0 -and $lines[$lines.Length - 1] -eq "") {
                $lines = if ($lines.Length -gt 1) { $lines[0..($lines.Length - 2)] } else { @() }
            }
            if ($lines.Length -gt 0) {
                $startIdx = [Math]::Max(0, $lines.Length - 3)
                for ($li = $startIdx; $li -lt $lines.Length; $li++) {
                    Write-Output $lines[$li]
                }
            }
        }
    }

    if ($RC -ne 0) {
        $AuthPattern = '(?i)(IneligibleTierError|UNSUPPORTED_CLIENT|invalid_grant|authentication required|credentials? (rejected|invalid|expired|missing)|unauthorized|quota exceeded|rate.?limit|RESOURCE_EXHAUSTED|too many requests|error 429)'
        if ($LogText -match $AuthPattern) {
            Write-Stderr "run_agy: exit=$RC reclassified as AUTH/QUOTA failure (exit 4) -- likely missing/expired credentials or a rate limit. Re-auth: run 'agy' interactively once. model=$ModelLabel effort=$EffortLabel log=$LogPath"
            if (-not [string]::IsNullOrEmpty($AgyModel)) {
                Write-Stderr "run_agy: --model $AgyModel was given; an id this account cannot use can fail the same way -- retry without --model before re-authenticating."
            }
            exit 4
        }
        $LogLen = if (Test-Path -LiteralPath $LogPath -PathType Leaf) { ([System.IO.FileInfo]::new($LogPath)).Length } else { 0 }
        if ($RC -eq 124 -and $LogLen -eq 0) {
            Write-Stderr "run_agy: timeout with an empty log -- either the task outgrew ${Secs}s or agy is hanging on expired auth; check by running 'agy' interactively once."
        }
        Write-Output "run_agy: exit=$RC model=$ModelLabel effort=$EffortLabel log=$LogPath (review the diff + run acceptance checks yourself before staging)"
        exit $RC
    }

    for ($vfi = 0; $vfi -lt $VerifyFiles.Count; $vfi++) {
        $vf = $VerifyFiles[$vfi]
        $vfPath = if (Test-IsAbsolutePath $vf) { $vf } else { Join-Path $Workspace $vf }
        $vfExists = [System.IO.File]::Exists($vfPath)
        $vfLen = if ($vfExists) { ([System.IO.FileInfo]::new($vfPath)).Length } else { 0 }
        if (-not $vfExists -or $vfLen -eq 0) {
            Write-Stderr "run_agy: VERIFY FAILED (exit 3) -- agy exited 0 but expected output is missing or empty: $vfPath (model=$ModelLabel effort=$EffortLabel)"
            exit 3
        }
        $preSnap = $PreVerifySnapshots[$vfi]
        if ($preSnap.Existed) {
            $postFp = $null
            try {
                $postFp = Get-FileFingerprint $vfPath
            } catch {
                $postFp = $null
            }
            if ($null -eq $postFp -or ($postFp.Sha256 -eq $preSnap.Sha256 -and $postFp.Ticks -le $preSnap.Ticks)) {
                Write-Stderr "run_agy: VERIFY FAILED (exit 3) -- expected output was not updated by this run (stale pre-existing file): $vfPath (model=$ModelLabel effort=$EffortLabel)"
                exit 3
            }
        }
        if ($HasVerifySentinel) {
            $vfContent = [System.IO.File]::ReadAllText($vfPath, $Utf8NoBom)
            if ($vfContent.IndexOf($VerifySentinel, [System.StringComparison]::Ordinal) -lt 0) {
                Write-Stderr "run_agy: VERIFY FAILED (exit 3) -- sentinel '$VerifySentinel' not found in: $vfPath (model=$ModelLabel effort=$EffortLabel)"
                exit 3
            }
        }
    }

    if ($ScopeCheck) {
        $scopeArgs = New-Object 'System.Collections.Generic.List[string]'
        $scopeArgs.Add("context")
        $scopeArgs.Add("check-scope")
        $scopeArgs.Add("--vault")
        $scopeArgs.Add($Workspace)
        $scopeArgs.Add("--before-snapshot")
        $scopeArgs.Add($BeforeSnap)
        if (-not [string]::IsNullOrEmpty($BaselineCommit)) {
            $scopeArgs.Add("--baseline-commit")
            $scopeArgs.Add($BaselineCommit)
        }
        $scopeArgs.Add("--allowed")
        foreach ($ap in $AllowedPaths) { $scopeArgs.Add($ap) }
        if ($ExpectedPaths.Count -gt 0) {
            $scopeArgs.Add("--expected")
            foreach ($ep in $ExpectedPaths) { $scopeArgs.Add($ep) }
        }
        $scopeArgs.Add("--no-compile")
        $scopeArgArr = $scopeArgs.ToArray()
        & $ResearchHubBin @scopeArgArr
        if ($LASTEXITCODE -ne 0) {
            Write-Stderr "run_agy: SCOPE CHECK FAILED (exit 3) -- workspace changes violated allowed/expected scope (model=$ModelLabel effort=$EffortLabel)"
            exit 3
        }
    }

    Write-Output "run_agy: exit=$RC model=$ModelLabel effort=$EffortLabel log=$LogPath (review the diff + run acceptance checks yourself before staging)"
    exit $RC
} finally {
    if (-not [string]::IsNullOrEmpty($ScopeTmpDir) -and (Test-Path -LiteralPath $ScopeTmpDir)) {
        Remove-Item -LiteralPath $ScopeTmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
