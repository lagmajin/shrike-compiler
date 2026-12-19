$ErrorActionPreference = "Continue"
$root = "W:\Compiler"
$shrike = Join-Path $root "zig-out\bin\shrike.exe"
$zig = Join-Path $root "zig\zig-x86_64-windows-0.14.1\zig.exe"
if (-not (Test-Path $zig)) { $zig = "zig" }
$build = Join-Path $root "build\bench"
$cache = Join-Path $build "cache"
New-Item -ItemType Directory -Force -Path $build | Out-Null

$N = 50
$src = Join-Path $root "tests\sample.sk"
$csrc = Join-Path $root "tests\bench.c"

function Measure-Sep($iters) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($i = 0; $i -lt $iters; $i++) {
        & $shrike $src -o (Join-Path $build "sep.ll") --cache $cache 2>$null | Out-Null
    }
    $sw.Stop()
    return $sw.ElapsedMilliseconds
}

function Measure-Serve($iters) {
    $lines = @()
    for ($i = 0; $i -lt $iters; $i++) {
        $lines += "compile $src $(Join-Path $build 'srv.ll') $cache"
    }
    $lines += "quit"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lines | & $shrike serve 2>$null | Out-Null
    $sw.Stop()
    return $sw.ElapsedMilliseconds
}

function Measure-ZigCc($iters) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($i = 0; $i -lt $iters; $i++) {
        & $zig cc $csrc -o (Join-Path $build "bench.exe") 2>$null | Out-Null
    }
    $sw.Stop()
    return $sw.ElapsedMilliseconds
}

# Cold: clear cache, single compile, capture --time
if (Test-Path $cache) { Remove-Item -Recurse -Force $cache }
New-Item -ItemType Directory -Force -Path $cache | Out-Null
$coldOut = (& $shrike $src -o (Join-Path $build "cold.ll") --cache $cache --time 2>&1 | Out-String)
$coldMs = 0
# parse total from timing line
if ($coldOut -match "total=(\d+)us") { $coldMs = [double]$matches[1] / 1000.0 }

# Warm up caches
& $shrike $src -o (Join-Path $build "warm.ll") --cache $cache 2>$null | Out-Null
& $zig cc $csrc -o (Join-Path $build "bench.exe") 2>$null | Out-Null

$sepMs = Measure-Sep $N
$serveMs = Measure-Serve $N
$zigMs = Measure-ZigCc $N

# Incremental: change one function body, measure single compile (warm-ish cache of other funcs)
$incSrc = Join-Path $build "inc.sk"
$incCache = Join-Path $build "inccache"
if (Test-Path $incCache) { Remove-Item -Recurse -Force $incCache }
New-Item -ItemType Directory -Force -Path $incCache | Out-Null
# baseline version
$base = Get-Content -Raw $src
Set-Content -Path $incSrc -Value $base -Encoding ASCII
& $shrike $incSrc -o (Join-Path $build "inc0.ll") --cache $incCache 2>$null | Out-Null
# changed version: modify add body
$changed = $base -replace "return a \+ b;", "return a + b + 0;"
Set-Content -Path $incSrc -Value $changed -Encoding ASCII
$sw = [Diagnostics.Stopwatch]::StartNew()
& $shrike $incSrc -o (Join-Path $build "inc1.ll") --cache $incCache 2>$null | Out-Null
$sw.Stop()
$incMs = $sw.ElapsedMilliseconds
# capture fn-cache line
$incErr = (& $shrike $incSrc -o (Join-Path $build "inc2.ll") --cache $incCache 2>&1 | Out-String)
$incFnLine = ""
if ($incErr -match "fn-cache: .*") { $incFnLine = $matches[0] }

Write-Host "=== BENCHMARK RESULTS ==="
Write-Host "N=$N iterations"
Write-Host "cold_total_ms=$coldMs"
Write-Host "cold_timing_line=$($coldOut -replace '\r?\n',' ')"
Write-Host "sep_total_ms=$sepMs  sep_avg_ms=$([Math]::Round($sepMs/$N,3))"
Write-Host "serve_total_ms=$serveMs  serve_avg_ms=$([Math]::Round($serveMs/$N,3))"
Write-Host "zigcc_total_ms=$zigMs  zigcc_avg_ms=$([Math]::Round($zigMs/$N,3))"
Write-Host "incremental_ms=$incMs"
Write-Host "incremental_fn_line=$incFnLine"
Write-Host ""
Write-Host "Markdown table:"
Write-Host "| 方式 | $N 回合計 (ms) | 1 回平均 (ms) |"
Write-Host "|---|---:|---:|"
Write-Host "| 別プロセス起動 (shrike x $N) | $sepMs | $([Math]::Round($sepMs/$N,3)) |"
Write-Host "| 常駐 (shrike serve x $N) | $serveMs | $([Math]::Round($serveMs/$N,3)) |"
Write-Host "| zig cc (bench.c x $N) | $zigMs | $([Math]::Round($zigMs/$N,3)) |"