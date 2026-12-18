$ErrorActionPreference = "Continue"

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$shrike = Join-Path $root "zig-out\bin\shrike.exe"
$zig = Join-Path $root "zig\zig-x86_64-windows-0.14.1\zig.exe"
if (-not (Test-Path $zig)) { $zig = "zig" }
$build = Join-Path $root "build\tests"
$cache = Join-Path $build "cache"
New-Item -ItemType Directory -Force -Path $build | Out-Null
New-Item -ItemType Directory -Force -Path $cache | Out-Null

$script:failed = 0
$script:passed = 0

function Pass([string]$name) {
  Write-Host "PASS $name"
  $script:passed++
}

function Fail([string]$name, [string]$detail) {
  Write-Host "FAIL $name : $detail"
  $script:failed++
}

function Invoke-ProgramTest {
  param([string]$Name, [string]$Source, [string]$Expected, [string]$ExtraObj = "")
  $ll = Join-Path $build "$Name.ll"
  $exe = Join-Path $build "$Name.exe"
  & $shrike $Source -o $ll --cache $cache 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail $Name "compile failed"; return }
  if ($ExtraObj -ne "") {
    & $zig cc $ll $ExtraObj -o $exe 2>$null | Out-Null
  } else {
    & $zig cc $ll -o $exe 2>$null | Out-Null
  }
  if ($LASTEXITCODE -ne 0) { Fail $Name "link failed"; return }
  $out = & $exe
  $actual = (@($out) -join "`n").Trim()
  if ($actual -eq $Expected) { Pass $Name } else { Fail $Name "expected=[$Expected] actual=[$actual]" }
}

function Test-Diagnostic {
  param([string]$Name, [string]$Source, [string]$Needle)
  $ll = Join-Path $build "$Name.ll"
  $err = (& $shrike $Source -o $ll --cache $cache 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0 -and $err -match [regex]::Escape($Needle)) {
    Pass "$Name (diagnostic)"
  } else {
    Fail "$Name (diagnostic)" "exit=$LASTEXITCODE out=$err"
  }
}

$fastmathC = Join-Path $root "tests\cpp_dep\fastmath.c"

Invoke-ProgramTest "sample" "tests\sample.sk" "42`n0`n1`n2`n1"
Invoke-ProgramTest "float" "tests\float.sk" "3.750000`n1`n1"
Invoke-ProgramTest "ops" "tests\ops.sk" "1`n1`n0`n1"
Invoke-ProgramTest "arrays" "tests\arrays.sk" "10`n30`n5`n99`n11`n145"
Invoke-ProgramTest "foreign_arrays" "tests\foreign_arrays.sk" "10`n20`n28" $fastmathC
Invoke-ProgramTest "enums" "tests\enums.sk" "2`n0`n5`n6`n-3`n5`n6"
Invoke-ProgramTest "null" "tests\null.sk" "0`n1`n42`n1`n0`n7`n1`n1"
Invoke-ProgramTest "loop_control" "tests\loop_control.sk" "12`n6`n6"
Invoke-ProgramTest "pointers" "tests\pointers.sk" "42`n43"
Invoke-ProgramTest "structs" "tests\structs.sk" "10`n32`n20`n20`n8`n28`n20`n3`n7`n15`n3"
Invoke-ProgramTest "use_foreign_import" "tests\use_foreign_import.sk" "42`n42" $fastmathC
Invoke-ProgramTest "foreign_ptr" "tests\foreign_ptr.sk" "42`n42" $fastmathC
Invoke-ProgramTest "foreign_struct" "tests\foreign_struct.sk" "30`n7`n10`n9" $fastmathC
Invoke-ProgramTest "foreign_enum" "tests\foreign_enum.sk" "5`n-1`n5`n0`n-1" $fastmathC

Test-Diagnostic "bad_types" "tests\bad_types.sk" "assignment type mismatch"
Test-Diagnostic "bad_pointer" "tests\bad_pointer.sk" "cannot dereference non-pointer type"
Test-Diagnostic "bad_struct" "tests\bad_struct.sk" "unknown struct field"
Test-Diagnostic "bad_enum" "tests\bad_enum.sk" "unknown enumerator"
Test-Diagnostic "bad_null" "tests\bad_null.sk" "let type mismatch"
Test-Diagnostic "bad_break" "tests\bad_break.sk" "break/continue outside loop"

# Incremental function cache behavior
$incCache = Join-Path $build "inccache"
if (Test-Path $incCache) { Remove-Item -Recurse -Force $incCache }
$incCases = @(
  @{ src = "tests\incremental\a.sk"; expect = "0 hit, 2 miss" },
  @{ src = "tests\incremental\b.sk"; expect = "1 hit, 1 miss" },
  @{ src = "tests\incremental\c.sk"; expect = "1 hit, 1 miss" },
  @{ src = "tests\incremental\d_sigchange.sk"; expect = "0 hit, 2 miss" }
)
foreach ($c in $incCases) {
  $ll = Join-Path $build "inc.ll"
  $err = (& $shrike $c.src -o $ll --cache $incCache 2>&1 | Out-String)
  if ($err -match [regex]::Escape($c.expect)) {
    Pass "incremental $($c.src)"
  } else {
    Fail "incremental $($c.src)" "expected='$($c.expect)' out=$err"
  }
}

# C header import cache
$impCache = Join-Path $build "impcache"
if (Test-Path $impCache) { Remove-Item -Recurse -Force $impCache }
$first = (& $shrike import "tests\cpp_dep\fastmath.h" --cache $impCache 2>&1 | Out-String)
$second = (& $shrike import "tests\cpp_dep\fastmath.h" --cache $impCache 2>&1 | Out-String)
if ($first -match "cache miss" -and $second -match "cache hit") {
  Pass "cpp-import cache miss/hit"
} else {
  Fail "cpp-import cache miss/hit" "first=$first second=$second"
}

# Persistent serve mode
$serveCache = Join-Path $build "servecache"
$serveOut = Join-Path $build "serve_out.ll"
$reqFile = Join-Path $build "req.txt"
Set-Content -Path $reqFile -Encoding ASCII -Value @(
  "compile tests\sample.sk $serveOut $serveCache",
  "quit"
)
$serveStdout = (cmd /c "type `"$reqFile`" | `"$shrike`" serve 2>nul")
$serveText = (@($serveStdout) -join "`n")
if ($serveText -match "ready" -and $serveText -match "ok" -and $serveText -match "bye" -and (Test-Path $serveOut)) {
  Pass "serve mode"
} else {
  Fail "serve mode" "out=$serveText"
}

Write-Host ""
Write-Host "passed=$($script:passed) failed=$($script:failed)"
if ($script:failed -gt 0) { exit 1 }
