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
Invoke-ProgramTest "linked_list" "tests\linked_list.sk" "3`n60`n30`n2`n30`n2"
Invoke-ProgramTest "defassign" "tests\defassign.sk" "42`n7"
Invoke-ProgramTest "float" "tests\float.sk" "3.750000`n1`n1"
Invoke-ProgramTest "double" "tests\double.sk" "2.000000`n1`n-2.500000`n0.000000"
Invoke-ProgramTest "foreign_double" "tests\foreign_double.sk" "7.000000" $fastmathC
Invoke-ProgramTest "multilevel" "tests\multilevel.sk" "42`n43"
Invoke-ProgramTest "strings" "tests\strings.sk" "hello`n1`n11`n1`n0" $fastmathC
Invoke-ProgramTest "unsigned" "tests\unsigned.sk" "4000000000`n4000000001`n1`n2000000000`n5`n4`n4`n16`n2`n4294967291`n9000000000`n1099511627776`n-5"
Invoke-ProgramTest "casts" "tests\casts.sk" "42`n42.000000`n42.000000`n3`n4294967295`n100`n7`n2"
Invoke-ProgramTest "struct_cast" "tests\struct_cast.sk" "1"
Invoke-ProgramTest "shorts" "tests\shorts.sk" "7`n60000`n-5536`n60000`n-5`n65531"
Invoke-ProgramTest "ops" "tests\ops.sk" "1`n1`n0`n1"
Invoke-ProgramTest "short_circuit" "tests\short_circuit.sk" "1`n1`n1`n1`n1`n0`n1`n0`n1`n0`n1"
Invoke-ProgramTest "arrays" "tests\arrays.sk" "10`n30`n5`n99`n11`n145"
Invoke-ProgramTest "multidim" "tests\multidim.sk" "1`n3`n4`n6`n99`n2"
Invoke-ProgramTest "foreign_arrays" "tests\foreign_arrays.sk" "10`n20`n28" $fastmathC
Invoke-ProgramTest "enums" "tests\enums.sk" "2`n0`n5`n6`n-3`n5`n6"
Invoke-ProgramTest "null" "tests\null.sk" "0`n1`n42`n1`n0`n7`n1`n1"
Invoke-ProgramTest "loop_control" "tests\loop_control.sk" "12`n6`n6"
Invoke-ProgramTest "argc_argv" "tests\argc_argv.sk" "1"
Invoke-ProgramTest "for_loops" "tests\for_loops.sk" "15`n8`n3`n4"
Invoke-ProgramTest "block_scope" "tests\block_scope.sk" "1`n2`n1`n1`n2`n0`n1`n2`n99`n5"
Invoke-ProgramTest "raii" "tests\raii.sk" "closed`n0"
Invoke-ProgramTest "raii_move2" "tests\raii_move2.sk" "dropped`n0"
Invoke-ProgramTest "raii_move3" "tests\raii_move3.sk" "2`ndropped"
Invoke-ProgramTest "raii_copy" "tests\raii_copy.sk" "7`n7`ndropped`ndropped"
Invoke-ProgramTest "consts" "tests\consts.sk" "100`n3.140000`n105"
Invoke-ProgramTest "pointers" "tests\pointers.sk" "42`n43"
Invoke-ProgramTest "ptr_arith" "tests\ptr_arith.sk" "10`n30`n20`n40`n10`n40"
Invoke-ProgramTest "ptr_index" "tests\ptr_index.sk" "10`n30`n20`n99"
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
Test-Diagnostic "bad_block_scope" "tests\bad_block_scope.sk" "undefined variable"
Test-Diagnostic "bad_uninit" "tests\bad_uninit.sk" "use of uninitialized variable"
Test-Diagnostic "bad_bounds" "tests\bad_bounds.sk" "array index out of bounds"
Test-Diagnostic "bad_nullderef" "tests\bad_nullderef.sk" "dereference of possibly-null pointer"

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

# Clang-based C header import (AST JSON)
$clangCache = Join-Path $build "clangcache"
if (Test-Path $clangCache) { Remove-Item -Recurse -Force $clangCache }
$clangBind = Join-Path $build "clang_bind.sk"
$ci1 = (& $shrike import "tests\cpp_dep\fastmath.h" --clang $zig --cache $clangCache -o $clangBind 2>&1 | Out-String)
$ci2 = (& $shrike import "tests\cpp_dep\fastmath.h" --clang $zig --cache $clangCache -o $clangBind 2>&1 | Out-String)
$bindText = (Get-Content -Raw $clangBind)
if ($ci1 -match "cache miss" -and $ci2 -match "cache hit" -and
    $bindText -match [regex]::Escape("struct FmArr {") -and
    $bindText -match [regex]::Escape("v: [4]int;") -and
    $bindText -match [regex]::Escape("extern fn fm_vec_sum(v: *FmVec) -> int;") -and
    $bindText -match [regex]::Escape("extern fn fm_status(m: int) -> int;") -and
    $bindText -match [regex]::Escape("extern fn fm_scale(x: double, y: double) -> double;") -and
    $bindText -match [regex]::Escape("extern fn fm_set_ptr(out: **int, value: *int) -> void;") -and
    $bindText -match [regex]::Escape("extern fn fm_strlen(s: *char) -> int;")) {
  Pass "clang-import fastmath bindings + cache"
} else {
  Fail "clang-import fastmath bindings + cache" "first=$ci1 second=$ci2 bind=$bindText"
}

# Clang-generated bindings + Shrike body -> link -> run
$combined = Join-Path $build "clang_combined.sk"
(Get-Content $clangBind) + (Get-Content "tests\use_foreign.sk") | Set-Content -Path $combined -Encoding ASCII
$ll = Join-Path $build "clang_combined.ll"
$exe = Join-Path $build "clang_combined.exe"
& $shrike $combined -o $ll --cache $clangCache 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $ll $fastmathC -o $exe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $exe) -join "`n").Trim()
    if ($actual -eq "42`n42") { Pass "clang bindings link/run" } else { Fail "clang bindings link/run" "actual=[$actual]" }
  } else {
    Fail "clang bindings link/run" "link failed"
  }
} else {
  Fail "clang bindings link/run" "compile failed"
}

# Opaque handle (Vulkan-style typedef struct X* H) via clang import
$hbind = (& $shrike import "tests\cpp_dep\handles.h" --clang $zig --cache $clangCache 2>&1 | Out-String)
if ($hbind -match [regex]::Escape("extern fn vk_make_handle(id: int) -> *VkHandle_T;") -and
    $hbind -match [regex]::Escape("extern fn vk_create_handle(id: int, out: **VkHandle_T) -> int;")) {
  Pass "clang-import opaque handle binding"
} else {
  Fail "clang-import opaque handle binding" "out=$hbind"
}
$hll = Join-Path $build "foreign_handle.ll"
$hexe = Join-Path $build "foreign_handle.exe"
$handlesC = Join-Path $root "tests\cpp_dep\handles.c"
& $shrike "tests\foreign_handle.sk" -o $hll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $hll $handlesC -o $hexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $hexe) -join "`n").Trim()
    if ($actual -eq "7`n1") { Pass "opaque handle link/run" } else { Fail "opaque handle link/run" "actual=[$actual]" }
  } else {
    Fail "opaque handle link/run" "link failed"
  }
} else {
  Fail "opaque handle link/run" "compile failed"
}

# Multi-level pointers across C interop (handle output parameter)
$mll = Join-Path $build "foreign_multilevel.ll"
$mexe = Join-Path $build "foreign_multilevel.exe"
$handlesC = Join-Path $root "tests\cpp_dep\handles.c"
& $shrike "tests\foreign_multilevel.sk" -o $mll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $mll $fastmathC $handlesC -o $mexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $mexe) -join "`n").Trim()
    if ($actual -eq "77`n0`n9") { Pass "foreign multilevel pointer link/run" } else { Fail "foreign multilevel pointer link/run" "actual=[$actual]" }
  } else {
    Fail "foreign multilevel pointer link/run" "link failed"
  }
} else {
  Fail "foreign multilevel pointer link/run" "compile failed"
}

# Phase 4 isolated C ABI shim: COM/GPU-lite Create/Use/Release lifecycle
# behind an opaque handle (thin cached header, heavy SDK stays in the .c).
$gsll = Join-Path $build "gpu_shim.ll"
$gsexe = Join-Path $build "gpu_shim.exe"
$gpuShimC = Join-Path $root "tests\cpp_dep\gpu_shim.c"
& $shrike "tests\gpu_shim.sk" -o $gsll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $gsll $gpuShimC -o $gsexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $gsexe) -join "`n").Trim()
    if ($actual -eq "0`n108`n109`n0") { Pass "gpu shim com-lite link/run" } else { Fail "gpu shim com-lite link/run" "actual=[$actual]" }
  } else {
    Fail "gpu shim com-lite link/run" "link failed"
  }
} else {
  Fail "gpu shim com-lite link/run" "compile failed"
}

# Phase 4 COM-lite isolated C ABI shim: AddRef / QueryInterface / Release
# lifecycle (HRESULT + out interface + opaque self), thin cached header.
$cll = Join-Path $build "com_lite.ll"
$cexe = Join-Path $build "com_lite.exe"
$comLiteC = Join-Path $root "tests\cpp_dep\com_lite.c"
& $shrike "tests\com_lite.sk" -o $cll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $cll $comLiteC -o $cexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $cexe) -join "`n").Trim()
    if ($actual -eq "0`n2`n0`n111`n2`n1`n0") { Pass "com lite AddRef/QI/Release link/run" } else { Fail "com lite AddRef/QI/Release link/run" "actual=[$actual]" }
  } else {
    Fail "com lite AddRef/QI/Release link/run" "link failed"
  }
} else {
  Fail "com lite AddRef/QI/Release link/run" "compile failed"
}

# Phase 4 real system-API isolated shim: COM init (CoInitializeEx) behind a
# flat C ABI in sys_com.c (<objbase.h> stays in the boundary .c), linked to the
# real Windows ole32 system library. Heavy SDK is not parsed by Shrike.
$sll = Join-Path $build "sys_com.ll"
$sexe = Join-Path $build "sys_com.exe"
$sysComC = Join-Path $root "tests\cpp_dep\sys_com.c"
& $shrike "tests\sys_com.sk" -o $sll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $sll $sysComC -lole32 -o $sexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $sexe) -join "`n").Trim()
    if ($actual -eq "0") { Pass "sys com ole32 shim link/run" } else { Fail "sys com ole32 shim link/run" "actual=[$actual]" }
  } else {
    Fail "sys com ole32 shim link/run" "link failed"
  }
} else {
  Fail "sys com ole32 shim link/run" "compile failed"
}

# Phase 4 GPU/COM-style enumeration ABI shim: count-then-fill caller array
# (EnumAdapters / vkEnumerate* shape), thin cached header, no real SDK parse.
$enll = Join-Path $build "enum_shim.ll"
$enexe = Join-Path $build "enum_shim.exe"
$enumShimC = Join-Path $root "tests\cpp_dep\enum_shim.c"
& $shrike "tests\enum_shim.sk" -o $enll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $enll $enumShimC -o $enexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $enexe) -join "`n").Trim()
    if ($actual -eq "3`n3`n100`n102") { Pass "enum shim count-fill link/run" } else { Fail "enum shim count-fill link/run" "actual=[$actual]" }
  } else {
    Fail "enum shim count-fill link/run" "link failed"
  }
} else {
  Fail "enum shim count-fill link/run" "compile failed"
}

# `shrike build --c` companion-source path (runBuild zig/gnu link): covers the
# build-subcommand argv wiring that the manual two-step zig cc above bypasses.
$bcExe = Join-Path $build "syscom_build.exe"
$bcCache = Join-Path $build "csrc_cache"
& $shrike build "tests\sys_com.sk" --c $sysComC -l ole32 --clang $zig --cache $bcCache -o $bcExe 2>$null | Out-Null
if ($LASTEXITCODE -eq 0 -and (Test-Path $bcExe)) {
  $actual = (@(& $bcExe) -join "`n").Trim()
  if ($actual -eq "0") { Pass "build --c companion source link/run" } else { Fail "build --c companion source link/run" "actual=[$actual]" }
} else {
  Fail "build --c companion source link/run" "shrike build failed"
}

# Phase 5 isolated concurrency shim: real OS thread (Win32 CreateThread hidden
# behind a flat C ABI), Shrike callback on the worker, atomic shared counter,
# join/close. Heavy windows.h stays only in the boundary .c.
$thll = Join-Path $build "thread_shim.ll"
$thexe = Join-Path $build "thread_shim.exe"
$threadShimC = Join-Path $root "tests\cpp_dep\thread_shim.c"
& $shrike "tests\thread_shim.sk" -o $thll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $thll $threadShimC -o $thexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $thexe) -join "`n").Trim()
    if ($actual -eq "0`n17`n10") { Pass "thread shim spawn/atomic/join link/run" } else { Fail "thread shim spawn/atomic/join link/run" "actual=[$actual]" }
  } else {
    Fail "thread shim spawn/atomic/join link/run" "link failed"
  }
} else {
  Fail "thread shim spawn/atomic/join link/run" "compile failed"
}

# Phase 5 multi-thread shared-state: 4 OS threads atomic-add one counter via the
# C fan-out helper (handle array + create/join-all stay in thread_shim.c).
$tmtll = Join-Path $build "thread_mt.ll"
$tmtexe = Join-Path $build "thread_mt.exe"
& $shrike "tests\thread_mt.sk" -o $tmtll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $tmtll $threadShimC -o $tmtexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $tmtexe) -join "`n").Trim()
    if ($actual -eq "40") { Pass "thread multi atomic counter link/run" } else { Fail "thread multi atomic counter link/run" "actual=[$actual]" }
  } else {
    Fail "thread multi atomic counter link/run" "link failed"
  }
} else {
  Fail "thread multi atomic counter link/run" "compile failed"
}

# Phase 5 lock-protected shared-state monitor (CRITICAL_SECTION in sync_shim.c)
# exercised across the same fan-out worker threads.
$smtll = Join-Path $build "sync_mt.ll"
$smtexe = Join-Path $build "sync_mt.exe"
$syncShimC = Join-Path $root "tests\cpp_dep\sync_shim.c"
& $shrike "tests\sync_mt.sk" -o $smtll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $smtll $threadShimC $syncShimC -o $smtexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $smtexe) -join "`n").Trim()
    if ($actual -eq "0`n40") { Pass "sync monitor multi-thread link/run" } else { Fail "sync monitor multi-thread link/run" "actual=[$actual]" }
  } else {
    Fail "sync monitor multi-thread link/run" "link failed"
  }
} else {
  Fail "sync monitor multi-thread link/run" "compile failed"
}

# Phase 5 async/completion shim: worker thread signals a completion event; the
# caller awaits it and reads the result (future-lite), isolated behind flat C ABI.
$asll = Join-Path $build "async_shim.ll"
$aseexe = Join-Path $build "async_shim.exe"
$asyncShimC = Join-Path $root "tests\cpp_dep\async_shim.c"
& $shrike "tests\async_shim.sk" -o $asll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $asll $asyncShimC -o $aseexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $aseexe) -join "`n").Trim()
    if ($actual -eq "0`n42") { Pass "async completion event link/run" } else { Fail "async completion event link/run" "actual=[$actual]" }
  } else {
    Fail "async completion event link/run" "link failed"
  }
} else {
  Fail "async completion event link/run" "compile failed"
}

# Phase 5 cooperative fiber/coroutine boundary (Win32 fibers isolated in .c).
$fbll = Join-Path $build "fiber_shim.ll"
$fbexe = Join-Path $build "fiber_shim.exe"
$fiberShimC = Join-Path $root "tests\cpp_dep\fiber_shim.c"
& $shrike "tests\fiber_shim.sk" -o $fbll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $fbll $fiberShimC -o $fbexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $fbexe) -join "`n").Trim()
    if ($actual -eq "0`n0`n107") { Pass "fiber coroutine shim link/run" } else { Fail "fiber coroutine shim link/run" "actual=[$actual]" }
  } else {
    Fail "fiber coroutine shim link/run" "link failed"
  }
} else {
  Fail "fiber coroutine shim link/run" "compile failed"
}

# Unsigned C types via Clang importer (uint32_t / size_t style typedefs)
$btxt = (& $shrike import "tests\cpp_dep\bits.h" --clang $zig --cache $clangCache 2>&1 | Out-String)
if ($btxt -match [regex]::Escape("extern fn fm_flags_or(a: uint, b: uint) -> uint;") -and
    $btxt -match [regex]::Escape("extern fn fm_size_add(a: uint64, b: uint64) -> uint64;")) {
  Pass "clang-import unsigned typedefs"
} else {
  Fail "clang-import unsigned typedefs" "out=$btxt"
}
$ull = Join-Path $build "foreign_unsigned.ll"
$uexe = Join-Path $build "foreign_unsigned.exe"
$bitsC = Join-Path $root "tests\cpp_dep\bits.c"
& $shrike "tests\foreign_unsigned.sk" -o $ull --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $ull $bitsC -o $uexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $uexe) -join "`n").Trim()
    if ($actual -eq "5`n11`n9000000001") { Pass "foreign unsigned link/run" } else { Fail "foreign unsigned link/run" "actual=[$actual]" }
  } else {
    Fail "foreign unsigned link/run" "link failed"
  }
} else {
  Fail "foreign unsigned link/run" "compile failed"
}

# short / unsigned short (i16) C types via Clang importer
$sll = Join-Path $build "foreign_short.ll"
$sexe = Join-Path $build "foreign_short.exe"
$shortC = Join-Path $root "tests\cpp_dep\short_types.c"
& $shrike "tests\foreign_short.sk" -o $sll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $sll $shortC -o $sexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $sexe) -join "`n").Trim()
    if ($actual -eq "7`n60000`n30") { Pass "foreign short link/run" } else { Fail "foreign short link/run" "actual=[$actual]" }
  } else {
    Fail "foreign short link/run" "link failed"
  }
} else {
  Fail "foreign short link/run" "compile failed"
}

# C function-pointer callback: pass a Shrike function address (&cb) to a C API
$cbll = Join-Path $build "callbacks.ll"
$cbexe = Join-Path $build "callbacks.exe"
$callbackC = Join-Path $root "tests\cpp_dep\callback.c"
& $shrike "tests\callbacks.sk" -o $cbll --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $cbll $callbackC -o $cbexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $cbexe) -join "`n").Trim()
    if ($actual -eq "60") { Pass "C callback function pointer" } else { Fail "C callback function pointer" "actual=[$actual]" }
  } else {
    Fail "C callback function pointer" "link failed"
  }
} else {
  Fail "foreign short link/run" "compile failed"
}

# Multi-module build: compile several .sk files into one exe
$mmExe = Join-Path $build "multimod.exe"
$mmCache = Join-Path $build "mmcache"
if (Test-Path $mmCache) { Remove-Item -Recurse -Force $mmCache }
$mmErr = (& $shrike build "tests\multimod_lib.sk" "tests\multimod_app.sk" -o $mmExe --clang $zig --cache $mmCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $mmExe)) {
  Fail "multi-module build" "build failed: $mmErr"
} else {
  $actual = (@(& $mmExe) -join "`n").Trim()
  if ($actual -eq "42") { Pass "multi-module build" } else { Fail "multi-module build" "actual=[$actual]" }
}

# Shrike module import: import "lib.sk" surfaces extern bindings and auto-includes the module
$modExe = Join-Path $build "mod_import.exe"
$modCache = Join-Path $build "modimportcache"
if (Test-Path $modCache) { Remove-Item -Recurse -Force $modCache }
$modErr = (& $shrike build "tests\mod_main.sk" -o $modExe --clang $zig --cache $modCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $modExe)) {
  Fail "shrike module import" "build failed: $modErr"
} else {
  $actual = (@(& $modExe) -join "`n").Trim()
  if ($actual -eq "42") { Pass "shrike module import" } else { Fail "shrike module import" "actual=[$actual]" }
}

# Real third-party C++ library (nicemath, header-only, templates) behind an extern "C" bridge
$nmLib = Join-Path $build "nm_lib.a"
$nmBridgeO = Join-Path $build "nm_bridge.o"
& $zig c++ -std=c++17 -fno-exceptions -fno-rtti -c (Join-Path $root "tests\cpp_dep\nm_bridge.cpp") -I (Join-Path $root "tests\cpp_dep") -o $nmBridgeO 2>$null | Out-Null
$nmOk = $LASTEXITCODE -eq 0
if ($nmOk) {
  & $zig ar rcs $nmLib $nmBridgeO 2>$null | Out-Null
  $nmOk = $LASTEXITCODE -eq 0
}
if (-not $nmOk) {
  Fail "nicemath C++ bridge" "bridge build failed"
} else {
  $nmll = Join-Path $build "nicemath_demo.ll"
  $nmexe = Join-Path $build "nicemath_demo.exe"
  & $shrike "tests\nicemath_demo.sk" -o $nmll --cache $clangCache --clang $zig 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    & $zig cc $nmll $nmLib -o $nmexe 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
      $actual = (@(& $nmexe) -join "`n").Trim()
      $expected = "0.000000`n5.000000`n0.000000`n0.000000`n1.000000`n1.000000`n1.000000"
      if ($actual -eq $expected) { Pass "nicemath C++ bridge" } else { Fail "nicemath C++ bridge" "actual=[$actual]" }
    } else {
      Fail "nicemath C++ bridge" "link failed"
    }
  } else {
    Fail "nicemath C++ bridge" "compile failed"
  }
}

# Real C++ class via Clang C++ importer (--cpp): extract class + public methods, bridge with malloc/placement-new
$ccLib = Join-Path $build "cppclass_bridge.a"
$ccO1 = Join-Path $build "cppclass.o"
$ccO2 = Join-Path $build "cppclass_bridge.o"
& $zig c++ -std=c++17 -fno-exceptions -fno-rtti -c (Join-Path $root "tests\cpp_dep\cppclass.cpp") -I (Join-Path $root "tests\cpp_dep") -o $ccO1 2>$null | Out-Null
$ccOk = $LASTEXITCODE -eq 0
if ($ccOk) {
  & $zig c++ -std=c++17 -fno-exceptions -fno-rtti -c (Join-Path $root "tests\cpp_dep\cppclass_bridge.cpp") -I (Join-Path $root "tests\cpp_dep") -o $ccO2 2>$null | Out-Null
  $ccOk = $LASTEXITCODE -eq 0
}
if ($ccOk) {
  & $zig ar rcs $ccLib $ccO1 $ccO2 2>$null | Out-Null
  $ccOk = $LASTEXITCODE -eq 0
}
if (-not $ccOk) {
  Fail "C++ class (clang --cpp)" "bridge build failed"
} else {
  $ccll = Join-Path $build "cppclass_demo.ll"
  $ccexe = Join-Path $build "cppclass_demo.exe"
  & $shrike "tests\cppclass_demo.sk" -o $ccll --cache $clangCache --clang $zig --cpp 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    & $zig cc $ccll $ccLib -o $ccexe 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
      $actual = (@(& $ccexe) -join "`n").Trim()
      if ($actual -eq "7`n12`n42") { Pass "C++ class (clang --cpp)" } else { Fail "C++ class (clang --cpp)" "actual=[$actual]" }
    } else {
      Fail "C++ class (clang --cpp)" "link failed"
    }
  } else {
    Fail "C++ class (clang --cpp)" "compile failed"
  }
}

# Auto-generated C++ bridge (--bridge): generate bridge.h/.cpp from a C++ header, build, link, run
$abGenDir = Join-Path $build "ab_autogen"
$abLib = Join-Path $build "autogen_bridge.a"
$abO = Join-Path $build "autogen_bridge.o"
if (Test-Path $abGenDir) { Remove-Item -Recurse -Force $abGenDir }
New-Item -ItemType Directory -Force -Path $abGenDir | Out-Null
$abCache = Join-Path $build "autogen_cache"
if (Test-Path $abCache) { Remove-Item -Recurse -Force $abCache }
$abErr = (& $shrike import "tests\cpp_dep\autogen.h" --clang $zig --cpp --bridge $abGenDir --cache $abCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $abGenDir "bridge.h"))) {
  Fail "auto-generated C++ bridge" "generation failed: $abErr"
} else {
  & $zig c++ -std=c++17 -fno-exceptions -fno-rtti -c (Join-Path $abGenDir "bridge.cpp") -I (Join-Path $root "tests\cpp_dep") -I $abGenDir -o $abO 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Fail "auto-generated C++ bridge" "bridge compile failed"
  } else {
    & $zig ar rcs $abLib $abO 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
      Fail "auto-generated C++ bridge" "ar failed"
    } else {
      $abll = Join-Path $build "autogen_demo.ll"
      $abexe = Join-Path $build "autogen_demo.exe"
      & $shrike "tests\autogen_demo.sk" -o $abll --cache $clangCache --clang $zig -I $abGenDir 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        & $zig cc $abll $abLib -o $abexe 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
          $actual = (@(& $abexe) -join "`n").Trim()
          if ($actual -eq "7`n12") { Pass "auto-generated C++ bridge" } else { Fail "auto-generated C++ bridge" "actual=[$actual]" }
        } else {
          Fail "auto-generated C++ bridge" "link failed"
        }
      } else {
        Fail "auto-generated C++ bridge" "compile failed"
      }
    }
  }
}

# stdlib demo: cp (file copy) using malloc/free/fopen/fread/fwrite via a Shrike module
$cpExe = Join-Path $build "cp_demo.exe"
$cpCache = Join-Path $build "cp_demo_cache"
if (Test-Path $cpCache) { Remove-Item -Recurse -Force $cpCache }
$cpErr = (& $shrike build "tests\cp.sk" -o $cpExe --clang $zig --cache $cpCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $cpExe)) {
  Fail "stdlib cp demo" "build failed: $cpErr"
} else {
  $src = Join-Path $root "tests\testdata\hello.txt"
  $dst = Join-Path $build "copied.txt"
  if (Test-Path $dst) { Remove-Item -Force $dst }
  $actual = (@(& $cpExe $src $dst) -join "`n").Trim()
  if ($actual -eq "copied" -and (Test-Path $dst)) { Pass "stdlib cp demo" } else { Fail "stdlib cp demo" "actual=[$actual]" }
}

# stdlib demo: wc (line counter) using malloc/free/fopen/fread via a Shrike module
$wcExe = Join-Path $build "wc_demo.exe"
$wcCache = Join-Path $build "wc_demo_cache"
if (Test-Path $wcCache) { Remove-Item -Recurse -Force $wcCache }
$wcErr = (& $shrike build "tests\wc.sk" -o $wcExe --clang $zig --cache $wcCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $wcExe)) {
  Fail "stdlib wc demo" "build failed: $wcErr"
} else {
  $actual = (@(& $wcExe (Join-Path $root "tests\testdata\hello.txt")) -join "`n").Trim()
  if ($actual -eq "1") { Pass "stdlib wc demo" } else { Fail "stdlib wc demo" "actual=[$actual]" }
}

# Unsupported C type must be diagnosed, not miscompiled
$badErr = (& $shrike import "tests\cpp_dep\bad_union.h" --clang $zig --cache $clangCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -and $badErr -match "union") {
  Pass "clang-import unsupported type diagnostic"
} else {
  Fail "clang-import unsupported type diagnostic" "exit=$LASTEXITCODE out=$badErr"
}

# Clang importer: #include handling and dependency-aware cache invalidation
$incDir = Join-Path $build "include_test"
if (Test-Path $incDir) { Remove-Item -Recurse -Force $incDir }
New-Item -ItemType Directory -Force -Path $incDir | Out-Null
$typesH = Join-Path $incDir "types.h"
$apiH = Join-Path $incDir "api.h"
Set-Content -Path $typesH -Encoding ASCII -Value @(
  'struct IncPt { int x; int y; };',
  'enum IncKind { INC_A = 1, INC_B = 2 };'
)
Set-Content -Path $apiH -Encoding ASCII -Value @(
  '#include "types.h"',
  'int inc_sum(const struct IncPt *p);',
  'enum IncKind inc_kind(void);'
)
$incCache2 = Join-Path $build "inccache2"
if (Test-Path $incCache2) { Remove-Item -Recurse -Force $incCache2 }
$i1 = (& $shrike import $apiH --clang $zig --cache $incCache2 2>&1 | Out-String)
$i2 = (& $shrike import $apiH --clang $zig --cache $incCache2 2>&1 | Out-String)
Set-Content -Path $typesH -Encoding ASCII -Value @(
  'struct IncPt { int x; int y; int z; };',
  'enum IncKind { INC_A = 1, INC_B = 2 };'
)
$i3 = (& $shrike import $apiH --clang $zig --cache $incCache2 2>&1 | Out-String)
if ($i1 -match "cache miss" -and $i2 -match "cache hit" -and $i3 -match "cache miss" -and $i3 -match "z: int") {
  Pass "clang-import include + dependency cache invalidation"
} else {
  Fail "clang-import include + dependency cache invalidation" "i1=$i1 i2=$i2 i3=$i3"
}

# Header with include used in a program via --clang
$ill = Join-Path $build "foreign_include.ll"
$iexe = Join-Path $build "foreign_include.exe"
$geomC = Join-Path $root "tests\cpp_dep\geom.c"
& $shrike "tests\foreign_include.sk" -o $ill --cache $clangCache --clang $zig 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  & $zig cc $ill $geomC -o $iexe 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    $actual = (@(& $iexe) -join "`n").Trim()
    if ($actual -eq "42`n2`n2") { Pass "include header link/run" } else { Fail "include header link/run" "actual=[$actual]" }
  } else {
    Fail "include header link/run" "link failed"
  }
} else {
  Fail "include header link/run" "compile failed"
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

# vcpkg-style C API library: -I/--include, -L/-l, shrike build
$vcpkgLib = Join-Path $build "vcpkg_lib"
New-Item -ItemType Directory -Force -Path $vcpkgLib | Out-Null
$mathObj = Join-Path $build "mathlib.o"
$mathLib = Join-Path $vcpkgLib "libmathlib.a"
& $zig cc -c (Join-Path $root "tests\vcpkg_sim\src\mathlib.c") -o $mathObj 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
  Fail "vcpkg C API build/run" "cc failed"
} else {
  & $zig ar rcs $mathLib $mathObj 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Fail "vcpkg C API build/run" "ar failed"
  } else {
    $vCache = Join-Path $build "vcpkgcache"
    if (Test-Path $vCache) { Remove-Item -Recurse -Force $vCache }
    $vExe = Join-Path $build "vcpkg_c_app.exe"
    $vErr = (& $shrike build "tests\vcpkg_c_app.sk" -o $vExe --clang $zig -I "tests\vcpkg_sim\installed\x64-windows\include" -L $vcpkgLib -l mathlib --cache $vCache 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
      Fail "vcpkg C API build/run" "build failed: $vErr"
    } else {
      $actual = (@(& $vExe) -join "`n").Trim()
      if ($actual -eq "4000000001`n7.250000") { Pass "vcpkg C API build/run" } else { Fail "vcpkg C API build/run" "actual=[$actual]" }
    }
  }
}

# C++ bridge isolation: extern "C" wrapper + static lib
$bridgeDir = Join-Path $root "tests\cpp_bridge"
$counterO = Join-Path $build "counter.o"
$bridgeO = Join-Path $build "counter_bridge.o"
$counterLib = Join-Path $vcpkgLib "libcounter.a"
& $zig c++ -fno-exceptions -fno-rtti -c (Join-Path $bridgeDir "counter.cpp") -o $counterO 2>$null | Out-Null
$ccOk = $LASTEXITCODE -eq 0
if ($ccOk) {
  & $zig c++ -fno-exceptions -fno-rtti -c (Join-Path $bridgeDir "counter_bridge.cpp") -o $bridgeO 2>$null | Out-Null
  $ccOk = $LASTEXITCODE -eq 0
}
if (-not $ccOk) {
  Fail "C++ bridge build/run" "c++ compile failed"
} else {
  & $zig ar rcs $counterLib $counterO $bridgeO 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Fail "C++ bridge build/run" "ar failed"
  } else {
    $brCache = Join-Path $build "bridgecache"
    if (Test-Path $brCache) { Remove-Item -Recurse -Force $brCache }
    $brExe = Join-Path $build "cpp_bridge_app.exe"
    $brErr = (& $shrike build "tests\foreign_cpp_bridge.sk" -o $brExe --clang $zig -I "tests\cpp_bridge" -L $vcpkgLib -l counter --cache $brCache 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
      Fail "C++ bridge build/run" "build failed: $brErr"
    } else {
      $actual = (@(& $brExe) -join "`n").Trim()
      if ($actual -eq "15`n22`n22") { Pass "C++ bridge build/run" } else { Fail "C++ bridge build/run" "actual=[$actual]" }
    }
  }
}

# Clang importer reachability filtering (header with <stdint.h> must not pull CRT structs)
$mathBind = Join-Path $build "mathlib_bind.sk"
$mi = (& $shrike import "tests\vcpkg_sim\installed\x64-windows\include\mathlib.h" --clang $zig --cache $clangCache -I "tests\vcpkg_sim\installed\x64-windows\include" -o $mathBind 2>&1 | Out-String)
$mathText = if (Test-Path $mathBind) { Get-Content -Raw $mathBind } else { "" }
if ($mi -match "cache (hit|miss)" -and
    $mathText -match [regex]::Escape("extern fn math_add_u32(a: uint, b: uint) -> uint;") -and
    $mathText -match [regex]::Escape("extern fn math_weighted(a: double, b: double) -> double;") -and
    $mathText -notmatch "threadlocale") {
  Pass "clang-import stdint reachability filtering"
} else {
  Fail "clang-import stdint reachability filtering" "out=$mi bind=$mathText"
}

# Shared library: export fn -> DLL, then a Shrike exe links against it via -l
$shlibDll = Join-Path $build "shlib.dll"
$shlibCache = Join-Path $build "shlibcache"
if (Test-Path $shlibCache) { Remove-Item -Recurse -Force $shlibCache }
if (Test-Path $shlibDll) { Remove-Item -Force $shlibDll }
$dllErr = (& $shrike build "tests\shlib\shlib.sk" --shared -o $shlibDll --clang $zig --cache $shlibCache 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $shlibDll)) {
  Fail "shared library build/run" "dll build failed: $dllErr"
} else {
  $userExe = Join-Path $build "shlib_user.exe"
  $userCache = Join-Path $build "shlibusercache"
  if (Test-Path $userCache) { Remove-Item -Recurse -Force $userCache }
  if (Test-Path $userExe) { Remove-Item -Force $userExe }
  $uErr = (& $shrike build "tests\shlib_user.sk" -o $userExe --clang $zig -L $build -l shlib --cache $userCache 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $userExe)) {
    Fail "shared library build/run" "user build failed: $uErr"
  } else {
    $actual = (@(& $userExe) -join "`n").Trim()
    if ($actual -eq "42`n42") { Pass "shared library build/run" } else { Fail "shared library build/run" "actual=[$actual]" }
  }
}

Write-Host ""
Write-Host "passed=$($script:passed) failed=$($script:failed)"
if ($script:failed -gt 0) { exit 1 }
