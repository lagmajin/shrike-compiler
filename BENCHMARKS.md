# Benchmarks

## 計測環境

- Windows x86-64, Zig 0.14.1 (`zig/` に展開済み), デバッグビルド (`zig build`, Debug)
- 比較は同一マシン・同一キャッシュ内容で実施

## 実測 (2026-12-18)

対象: `tests/sample.sk` をウォームキャッシュ状態で 15 回コンパイル
(IR 出力まで。zig cc によるネイティブ化・リンクは含まない)

| 方式 | 15 回合計 | 1 回あたり平均 |
|---|---|---|
| 別プロセス起動 (`shrike <in> -o <out> --cache dir` × 15) | 100 ms | 約 6.7 ms |
| 常駐プロセス (`shrike serve` に 15 リクエスト) | 60 ms | 約 4.0 ms |

計測コマンド例:

```
# 別プロセス
powershell -NoProfile -Command "$sw=[Diagnostics.Stopwatch]::StartNew(); 1..15 | ForEach-Object { & 'W:\Compiler\zig-out\bin\shrike.exe' 'W:\Compiler\tests\sample.sk' -o 'W:\Compiler\build\b_sep.ll' --cache 'W:\Compiler\build\bcache' 2>$null | Out-Null }; Write-Output ('separate_ms=' + $sw.ElapsedMilliseconds)"
# 常駐 (serve)
powershell -NoProfile -Command "$lines = @(); 1..15 | ForEach-Object { $lines += 'compile W:\Compiler\tests\sample.sk W:\Compiler\build\b_dmn.ll W:\Compiler\build\bcache' }; $lines += 'quit'; $sw=[Diagnostics.Stopwatch]::StartNew(); $lines | & 'W:\Compiler\zig-out\bin\shrike.exe' serve 2>$null | Out-Null; Write-Output ('daemon_ms=' + $sw.ElapsedMilliseconds)"
```

注意: 上記はコンパイラのプロセス起動時間とキャッシュ参照の差を見るための
予備計測であり、C++ コンパイラ (MSVC / Clang-cl 等) との比較ではない。
Debug ビルドかつ単一ファイルの小規模プログラムなので絶対値は大きくない。

## 実測 (2026-12-19, v0.26.0, Debug ビルド)

対象: `tests/sample.sk`（関数 2 つ + while + if + print、約 20 行）。
計測は `tests/bench.ps1`（PowerShell, Stopwatch）で実施。キャッシュは
`.shrike-cache`（IR キャッシュ + 関数単位 IR キャッシュ）を使用。
`--time` の内訳はキャッシュなし初回のもの。

| 項目 | 値 |
|---|---:|
| Cold Build（キャッシュなし、単一プロセス） | 1.084 ms（total） |
| 　lex / parse / imports / sema / codegen / cache | 19 / 67 / 2 / 46 / 461 / 95 us |
| 　関数キャッシュ | 0 hit, 2 miss |
| Warm Build（別プロセス起動 × 50） | 271 ms 合計 / 5.42 ms 平均 |
| Warm Build（常駐 `shrike serve` × 50 リクエスト） | 64 ms 合計 / 1.28 ms 平均 |
| Incremental（関数本体変更、別プロセス） | 5〜8 ms（初回キャッシュウォーム後） |
| Incremental（関数本体変更時の fn-cache） | 1 hit, 1 miss |

比較対象（同一マシン、Debug）:

| コンパイラ | 対象 | 50 回合計 | 1 回平均 |
|---|---|---:|---:|
| Shrike（別プロセス、ウォームキャッシュ） | `tests/sample.sk` → IR | 271 ms | 5.42 ms |
| Shrike（常駐 serve、ウォームキャッシュ） | `tests/sample.sk` → IR | 64 ms | 1.28 ms |
| `zig cc`（キャッシュなし） | `tests/bench.c` → exe | 4970 ms | 99.4 ms |

注意点:
- Shrike の数値は IR 生成まで（`zig cc` によるネイティブ化・リンクは含まない）。
  実行ファイル化には別途 `zig cc <out.ll> -o <exe>` が必要で、その時間は上記 `zig cc`
  の単発実行（~99 ms）と同程度。Shrike の価値は関数単位の増分（fn-cache）と
  常駐化によるプロセス起動回避にある。
- `zig cc` はインクリメンタルキャッシュなしのフルコンパイルなので、単発の冷たい
  コンパイルとの比較になる。Shrike の増分コンパイルは 1 関数変更で 5〜8 ms に収まる。
- serve モードは別プロセス方式より約 4.2 倍高速（5.42 / 1.28）。
- Debug ビルドかつ小規模プログラムなので絶対値は大きくない。Release ビルド・
  大規模プログラムでの再計測が Phase 3 の残課題。

計測コマンド（再現用）: `tests/bench.ps1` を参照。

## コンパイル内訳 (`--time` 出力例)

`tests/sample.sk` 初回 (キャッシュなし、Debug ビルド):

```
timing: lex=17us parse=52us imports=0us sema=39us codegen=333us cache=119us fn=0h/2m total=955us
```

`tests/foreign_struct.sk` 初回 (C ヘッダー取り込み + 構造体/typedef 解決込み):

```
timing: lex=22us parse=58us imports=195us sema=47us codegen=1331us cache=76us fn=0h/7m total=2127us
```

## 予定 (Phase 3 以降)

以下を継続的に測定し、比較条件を統一して記録する:

- Cold Build / Warm Build / Incremental Build
- Single Function Modification
- Header / Module Modification
- Template-heavy Compilation
- Peak RAM Usage
- Compiler Startup Time
- Linking Time
- Generated Binary Size
- Runtime Performance

比較対象: MSVC, Clang-cl, Clang, GCC（対応環境において）。
