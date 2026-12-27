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

## 実測 (2026-12-27, v0.47.0, Debug ビルド)

対象・環境は前回と同一 (`tests/sample.sk`, 関数 2 個・約 20 行、Windows x86-64,
Zig 0.14.1, `tests/bench.ps1`, N=50)。前回からの機能追加: transitive `.sk`
モジュール import とモジュール hash v2、`--msvc`/lld-link 経路の
コンテンツアドレス `.obj` キャッシュ（リザデント共有 cache）、メモリ安全性
診断（未初期化・配列境界・null 追跡）。小規模サンプルではこれらによる
常駐/ウォーム経路の顕著な速度変化はなし。

| 項目 | 値 |
|---|---:|
| Cold Build（キャッシュなし、`--time` total） | 1.380 ms |
| 　lex / parse / imports / sema / codegen / cache | 21 / 68 / 2 / 49 / 687 / 97 us |
| 　関数キャッシュ / モジュールキャッシュ | 0 hit, 2 miss / miss |
| Warm Build（別プロセス起動 × 50） | 298 ms 合計 / 5.96 ms 平均 |
| Warm Build（常駐 `shrike serve` × 50） | 68 ms 合計 / 1.36 ms 平均 |
| `zig cc`（`tests/bench.c` → exe、キャッシュなし × 50） | 5403 ms 合計 / 108.06 ms 平均 |
| Incremental（関数 1 個変更・別プロセス、新規 cache dir） | 52 ms（壁時計・ノイズ大、下記注意） |

比率:

- serve 常駐は別プロセス方式より約 **4.4 倍**高速（5.96 / 1.36 ms）。
- ウォーム状態の Shrike（IR 生成まで）は、外部 `zig cc` のフル C コンパイル＋
  リンク平均 108 ms に対し、別プロセスで約 18 分の 1、常駐で約 79 分の 1。

注意点（前回からの補足）:

- Shrike 側の数値は IR 出力とキャッシュ参照まで。実 exe 化には外部ツール
  （`zig cc` または `--msvc` の clang `-c` + lld-link）が必要で、ネイティブ
  コード生成・CRT/SDK リンクのコストは別途（`zig cc` 単発 ~108 ms と同程度）。
  obj キャッシュは `--msvc` 経路で 2 回目以降の clang アセンブルを省略する
  （機能検証: 新規 cache で `0 hit, 2 miss` → 再ビルドで `2 hit, 0 miss`、
  exe 実行は `42 0 1 2 1`）。ただしこの harness は msvc/lld 経路の時間は未計測。
- Incremental の 52 ms は cache dir を毎回新規にした最初の変更ビルドで、
  プロセス起動・初回 codegen・キャッシュ書込・OS/Defender ノイズを含む。
  前回報告のウォーム状態 5〜8 ms とは測定条件が異なり、フルビルドが C++ の
  それより遥かに重いという主張をするための値ではない。構造的な増分利益は
  fn-cache（変更関数のみ miss、他は hit）と transitive モジュール hash にある。
- 相変わらず Debug ビルド・単一/小規模プログラム・単一マシンの予備計測。
  Release ビルドと大規模・他モジュール構成、MSVC/Clang-cl 実ヘッダ import 込み
  の比較は引き続き未実施（Phase 4 実ヘッダ接続後の再計測課題）。

計測コマンド（再現用）: `tests/bench.ps1`。

### 中規模マルチモジュール増分実験 (2026-12-27, v0.47.0, Debug)

`tests/bench_scale_gen.ps1` で生成した 20 ライブラリモジュール (`export fn`) +
app (`extern fn` 20 本 + main 合計) の計 21 入力を、`shrike build <21 files>
--clang zig --cache build/scale/cache` で別々コンパイル＋ zig cc リンク
（`tests/multimod_*` と同じ複数 TU モデル）。app は全 `scl_i_work(1)` を加算、
期待値 210。同一マシン・Debug・キャッシュは共有 cache dir。

| フェーズ | 壁時計 | cache ファイル数 / 容量 | fn-*.ir | cc-*.ll | build-*.ll | 備考 |
|---|---:|---:|---:|---:|---:|---|
| Cold（cache 新規） | 771 ms | 83 / 29,533 B | 41 | 21 | 21 | fn 0 hit / 41 miss（lib 20 + app 21 = main 1 + extern declare 20）、exe=210 |
| Warm（無変更再ビルド） | 120 ms | 83 / 29,533 B（新規 0） | 41 | 21 | 21 | 全モジュール compile-cache hit。壁時計は外部 zig cc 再リンクが支配的 |
| 増分（scl_7 の定数だけ +1000） | 162 ms | 85 / 30,086 B（**新規 +2**） | 42 | 22 | 21 | fn `0 hit, 1 miss`、compile-cache miss 1 個のみ。exe=1210 で変更が伝播 |

中間ファイルの性質と解釈:

- Shrike の中間生成物は小さなコンテンツアドレス・キャッシュ（fn-*.ir /
  cc-*.ll / build-*.ll）で、21 モジュール cold 合計でも約 29 KB・83 個。
  ネイティブ経路（zig cc）ではプロジェクト内に永続 `.obj` を 1 モジュール毎に
  残さない（zig ドライバが一時管理）。`--msvc`/lld-link 経路では入力モジュール
  単位の `obj-<hash>.obj` を共有 cache に置き、未変更は clang `-c` を省略する。
- 無変更再ビルドでは新規ファイル 0。1 モジュール変更でも再生成されるのは
  その関数/モジュールのハッシュ付きエントリ各 1 個（+2、約 0.5 KB）で、
  他 20 モジュールの fn/cc は hit。build-*.ll は出力パス固定で上書き（21 個の
  まま増殖しない）。
- 注意: キャッシュは append-only のコンテンツアドレス方式で、旧ハッシュの
  fn-ir/cc-ll は GC されず残存する。長期運用では `shrike cache gc` 相当の
  刈り込みが将来課題（未実装）。再ビルド毎に増えるのはモジュール数ではなく
  「変更された版の数」。
- C++ との厳密な比較は未計測（C++ 側は実コンパイルしていない）。定性的には
  同規模の 20 TU C++ プロジェクトが毎回 20 個の `.obj` と PCH/PDB/ILK 等を
  生成し、各 TU がヘッダを再パースするのに対し、Shrike は未変更 TU の
  codegen/obj を再実行しない。MSVC/Clang-cl 実ヘッダ込みの対応する C++
  ベースライン計測は Phase 4 実ヘッダ接続後の課題。
- 再現: `tests/bench_scale_gen.ps1` で `build/scale/src` に 20+1 ファイルを
  生成後、`shrike build build/scale/src/scl_*.sk scl_app.sk -o scale.exe
  --clang <zig> --cache build/scale/cache`。scl_7.sk の定数を変えて再実行で
  増分を観測。

#### スケーリング M=100 (2026-12-27, v0.47.0, Debug)

同じジェネレータを `-M 100 -OutDir build/scale100/src` で使用（100 lib +
app = 101 入力、app は 100 extern + main、期待値 5050）。

| フェーズ | 壁時計 | files / bytes | fn-ir | cc-ll | build-ll |
|---|---:|---:|---:|---:|---:|
| Cold（cache 新規） | 3337 ms | 403 / 144,339 B（~141 KB） | 201 | 101 | 101 |
| Warm（無変更再ビルド） | 149 ms | 403 / 144,339 B（新規 0） | 201 | 101 | 101 |
| 増分（scl_7 定数 +1000） | 182 ms | 403 → 405（**新規 +2**） | 201 → 202 | 101 → 102 | 101 |

exe 出力: cold/warm 5050、増分後 6050。fn-cache: cold は lib 100 が `1 miss`、
app が `101 miss`（extern declare 100 + main）。増分は `0 hit, 1 miss` と
compile-cache miss 1 個のみ。

傾向:

- Cold のファイル数・容量・時間はモジュール数にほぼ線形（M=20: 83 個 /
  29 KB / 771 ms、M=100: 403 個 / 141 KB / 3337 ms）。101 個の小さな
  モジュールでも Debug ビルドは 4 秒弱。
- 無変更 warm は M=20 (120 ms) → M=100 (149 ms) とほぼ横ばい。全モジュール
  compile-cache hit で codegen は再実行されず、壁時計は外部 zig cc による
  全 .ll 再リンクが支配的。warm では中間ファイル新規 0。
- 1 モジュール変更時の再処理量は総モジュール数に依存しない: 常に fn miss 1 +
  cc miss 1 + コンテンツアドレス新規 2 個（~0.5 KB）。壁時計も 162 ms
  (M=20) / 182 ms (M=100) とほぼ一定。外部のフル再リンクだけは入力規模に
  多少依存するが、関数が小さい本実験では大きくは増えなかった。
- 注意点は M=20 実験と同じ（append-only cache の GC 未実装、C++ 実ヘッダ
  ベースライン未測定、zig cc/lld のネイティブ生成・リンクは外部コスト）。

### C++ マルチ TU 比較ベースライン（合成・参考, 2026-12-27, clang-cl 18）

Shrike M=20 実験と同じ 20 lib + 1 main の 21 TU を、素の clang-cl
（VS18 同梱 LLVM, `vcvars64` 環境）でビルド。共通ヘッダ `scl_heavy.h`
（STL/SDK を含まない合成ヘッダ: 120 個の inline 関数 + テンプレート、
pure C++17）を全 lib TU が `#include`。PCH・ccache・msbuild/ninja の
up-to-date スキップは**使わない**、生のコンパイラ/ドライバ呼び出し。
`/c /EHsc /std:c++17 /Zi /FS` で TU 毎にコンパイルし、`*.obj` を
clang-cl `/DEBUG` でリンク。生成スクリプトは外部ツールチェーン/絶対
VS パスを含むため git 管理外 `build/cppscale/`（再現方法のみここに記録）。

| フェーズ | 壁時計 | 中間ファイル | obj | 備考 |
|---|---:|---:|---:|---|
| Cold フル（21 TU compile + link） | 2408 ms | 23 / 7,082,973 B（~6.75 MiB） | 21 | 共通ヘッダを 20 回再パース、/Zi デバッグ情報、exe=210 |
| Warm 再実行（無変更・同じコマンド） | 2104 ms | 23 / 7,082,973 B（変化なし） | 21 | 生 clang-cl にはコンテンツ/up-to-date キャッシュがなく再コンパイル・再リンク |
| 増分（scl_7.cpp だけ変更、1 TU 再コンパイル + 全 obj 再リンク） | 1331 ms | 23（obj 21→21 上書き、新規なし） | 21 | exe=1210。ビルドシステムの増分と同じく変更 TU のみ再コンパイル＋リンク |

Shrike M=20（zig cc リンク込み）との参考対比:

| 経路 | Cold | Warm 無変更 | 1 モジュール/TU 増分 | 中間生成物 |
|---|---:|---:|---:|---|
| Shrike 21 入力 | 771 ms | 120 ms（新規ファイル 0） | 162 ms（+2 cache ファイル） | 83 個 / ~29 KB、content-addressed、未変更は codegen/obj 再実行なし |
| C++ 21 TU（素 clang-cl） | 2408 ms | 2104 ms（フル再実行） | 1331 ms（1 TU + 再リンク） | 23 個 / ~6.75 MB、`.obj`/PDB/exe を上書き、コンパイラ結果キャッシュなし |

重要な公平注意（過大/不正確な一般化を避けるため）:

- これは**小さな合成ヘッダ**による予備計測で、実 STL/Windows SDK/COM/
  Vulkan ヘッダのような重い include 負荷は再現していない。実ヘッダでは
  TU 毎の再パースと PCH 未使用時のコストが遥かに大きくなり得るが、
  その実測（実 d3d12/vulkan または STL + PCH あり/なし、ccache、
  msbuild/ninja の up-to-date）はまだ行っていない。
- Warm の ~2.1s は「生の clang-cl ドライバをキャッシュなしで再び全実行」
  した値。msbuild/ninja/make は無変更 TU をタイムスタンプ/dep でスキップし、
  ccache/PCH も warm/増分を変える。したがって「C++ ビルドシステムが毎回
  全 TU を再コンパイルする」と主張するものではない。対比できる構造的差異は、
  Shrike のキャッシュがコンパイラ/ツール内蔵でコンテンツアドレス・
  （未変更なら中間ファイル新規 0・増分 +2）なのに対し、C++ の素の
  コンパイラは結果キャッシュを持たず、永続 `.obj`/PDB を TU 毎に
  プロジェクトへ置く点。ビルドシステム/PCH/ccache がそのギャップを
  埋める層であり、ユーザーの不満（大量の中間ファイル・ヘッダ地獄・
  フルビルド待ち）はまさにその外部層と実ヘッダ負荷に由来する。
- 絶対時間は単一マシン・Debug 系フラグ・Defender 等のノイズを含む。
  異なるドライバ/リンカ（zig cc vs clang-cl/lld-link）を含むため、
  厳密な A/B ベンチマークではなく、同規模・同一マシンでの参考値。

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
