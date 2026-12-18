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
