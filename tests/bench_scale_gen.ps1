# Generates a medium multi-module Shrike project under build/scale/src.
# M library modules (export fn) + one app (extern decls + main sum), mirroring
# the proven tests/multimod_{lib,app}.sk separate-compilation model.
param(
  [int]$M = 20,
  [string]$OutDir = "W:\Compiler\build\scale\src"
)

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

for ($i = 0; $i -lt $M; $i++) {
  $lib = @"
// generated scale module $i
export fn scl_${i}_work(x: int) -> int {
  return x + $i;
}
"@
  Set-Content -Path (Join-Path $OutDir "scl_$i.sk") -Value $lib -Encoding ASCII
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("// generated app: extern decls for $M modules + main sum")
for ($i = 0; $i -lt $M; $i++) {
  [void]$sb.AppendLine("extern fn scl_${i}_work(x: int) -> int;")
}
[void]$sb.AppendLine("")
[void]$sb.AppendLine("fn main() -> int {")
[void]$sb.AppendLine("  let total: int = 0;")
for ($i = 0; $i -lt $M; $i++) {
  [void]$sb.AppendLine("  total = total + scl_${i}_work(1);")
}
[void]$sb.AppendLine("  print(total);")
[void]$sb.AppendLine("  return 0;")
[void]$sb.AppendLine("}")

Set-Content -Path (Join-Path $OutDir "scl_app.sk") -Value $sb.ToString() -Encoding ASCII

$expected = $M + ($M * ($M - 1) / 2)
Write-Host "generated M=$M modules + app in $OutDir"
Write-Host "expected_sum=$expected  (each scl_i_work(1) = 1+i; sum i=0..$($M-1))"
