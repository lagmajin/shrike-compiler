# Shrike Compiler

次世代システムプログラミング言語「Shrike」のコンパイラプロジェクト。
コンパイラ本体は **Zig** (0.14.1) で実装している。

Phase 1 として Lexer / Parser / AST / 型システム / セマンティック解析 /
LLVM IR テキスト生成を実装し、生成した IR を clang (`zig cc`) で
ネイティブ実行ファイルに変換できる状態を目指す。
あわせて、外部 C/C++ 依存を隔離してキャッシュする最小プロトタイプ
(`import` 文 / `shrike import`) と、コンパイル結果のコンテンツアドレス
キャッシュを実装している。

## 対応言語機能（Phase 1）

- 静的型付け（int, uint, short, ushort, int64, uint64, float, double, bool, char, void）
- 整数リテラルは注釈・引数・比較相手などの整数型（uint/int64/uint64）へ暗黙に適合
- リテラル（整数 / 浮動小数点 / `d` 付き double リテラル `1.5d` / bool / char / 文字列 `"..."` → `*char`）
- 変数（`let` による宣言と代入）
- ブロックスコープ（`if` / `while` / `for` / `{ ... }` の内側で `let` 宣言でき、
  外側と同名でも shadowing 可。ブロック終了後は内側の束縛は見えなくなり診断エラー。
  `for (let i = ...)` の束縛はループに閉じる）
- 関数（パラメータと戻り値型 `->`）、外部 C 関数の `extern fn` 宣言
  （`fn main(argc: int, argv: **char) -> int` でコマンドライン引数を受け取れる）
- ポインタ型（`*int`〜`**int` などの複数レベル、最大 7 段）、`&x` / `*p`、`*p = e`・`**pp = e` 代入、`p[i]` 添字、`void**` やハンドル出力引数
- `null` リテラルと `let` の型注釈（`let p: *int = null;`、`p == null` / `p != null` 比較）
- `struct` 宣言、構造体リテラル `Point { x: 1, y: 2 }`、フィールド参照/代入（`p.x` / `p.x = e`）、
  構造体ポインタの自動デリファレンス（`q.x`）、値渡し・戻り値、ネストした構造体
- `enum` 宣言（`enum Color { Red, Green, Blue }`）と `Color.Red` 参照（値は int 型）
- 配列型 `[N]T`（例: `[4]int`）、多次元配列 `[2][3]int` と `a[i][j]`、配列リテラル `[1, 2, 3, 4]`、添字の読み書き `a[i]` / `a[i] = v`、`&a[i]`、
  構造体の配列フィールド（`s.v[i]`）
- `import "header.h";` による C ヘッダーの自動取り込み（バインディング生成、ポインタ引数/戻り値、
  `struct` 定義、`enum` 定義、`typedef`（基本型・ポインタ・構造体別名）、配列フィールド/配列引数対応）
- `import "lib.sk";` による Shrike モジュール取り込み: 依存モジュールの関数シグネチャを
  `extern` 宣言として取り込み、`shrike build` は依存 `.sk` を自動収集してコンパイル・リンクする
  （ライブラリ/モジュール分割の基礎）
- Clang 連携 Importer（`--clang <zig-or-clang>`）: Clang の JSON AST から
  `struct` / `enum` / `typedef` / 関数宣言を抽出（不透明ハンドル `typedef struct X* H;` 対応）。
  関数ポインタは opaque な `*void` コールバックとして扱い、Shrike 側は `&fn` で関数アドレスを
  C へ渡せる（C 側が実プロトタイプで呼び出す）
- C++ Importer（`--cpp`）: Clang を C++ モードで動かし、`class` 名と public メソッドを
  `struct ClassName {}` + `extern fn ClassName_method(self: *ClassName, ...) -> ret` として
  取り込める。private メンバ・テンプレートはスキップ（`tests/cppclass_demo.sk` → `7,12,42`）
- RAII: `drop_T(p: *T)` convention で scope-based auto-drop（ブロック終了時に非 escaped な
  ローカルを drop。move/copy 未対応、早期 return/break/continue は leak）
- 共有ライブラリ: `export fn` で関数を DLL エクスポートし、`shrike build --shared` で
  `.dll` を生成、利用側は `extern fn` + `-l` でリンク可能
- 制御構文（`if` / `else` / `while` / `for` / `return` / `break` / `continue`）
- 式（算術演算子、比較演算子、論理 `&&` / `||`（短絡評価）、ビット演算 `&` `|` `^` `<<` `>>` `~`、単項 `-` / `!`、
  明示的キャスト `(uint)x` / `(*void)p` など、関数呼び出し、`print`）
- セマンティック解析（未定義変数、再定義、型不一致、引数不一致、return 型不一致）

## 非対応（Phase 1 の明示的な打ち切り）

- 配列へのポインタ（`*[4]int`）、配列の値渡し/戻り値（要素ポインタは可）
- 参照 / RAII（auto-drop は convention-based、move/copy 未対応）
- C ヘッダーの未対応構文（`union`・可変長引数など）
- 自己参照構造体の値メンバ（再帰的な構造体はポインタ経由のみ未実装）
- テンプレート / ジェネリクス
- モジュール / 名前空間
- 例外処理
- インクルード / マクロ
- 複数ファイルにまたがるコンパイル

## ビルド

Zig 0.14.1 が必要。リポジトリ内に展開済みのツールチェーンがある場合はそれを使う。

```
zig build
```

成果物: `zig-out/bin/shrike.exe`

## 使い方

```
zig-out\bin\shrike.exe tests\sample.sk -o build\sample.ll
zig cc build\sample.ll -o build\sample.exe
build\sample.exe
```

オプション:

- `-o <file>`: 出力先（省略時は IR を標準出力）
- `--cache <dir>`: キャッシュディレクトリ（既定 `.shrike-cache`）
- `--time`: フェーズ別の所要時間を stderr に出力
- `--clang <zig-or-clang>`: `import` 文の C ヘッダー解決に Clang Importer を使う
  （Zig の実行ファイルを渡すと自動で `zig cc` として呼び出す）
- `-I <dir>` / `--include <dir>`（複数可）: `import "header.h";` をソースディレクトリで
  見つけられない場合の検索ディレクトリ。Clang Importer にも `-I` として渡す

### ビルド + リンク (`shrike build`)

IR 生成からネイティブ実行ファイルのリンクまでまとめて行う:

```
zig-out\bin\shrike.exe build <input.sk> [-o out.exe] [--cache dir]
  [--clang <zig-or-clang>] [--cc <driver>]
  [-I dir]... [-L dir]... [-l lib]...
```

- `--clang` は `import` 文のヘッダー解析に使い、`--cc` を省略すると
  リンクドライバにも同じ実行ファイルを使う（`zig` 系は自動で `cc` サブコマンドを付与）。
- `-L <dir>` / `--lib-dir <dir>` と `-l <lib>` / `--lib <lib>` はリンクドライバへ
  そのまま渡す。`-L` は追加先、`-l` は `lib<name>.a` / `<name>.lib` を探索する。

### vcpkg で導入した C/C++ ライブラリの扱い

vcpkg のインストールツリー（`installed/x64-windows/include` と `lib`）を
そのまま `-I` / `-L` で指定できる:

```
shrike build app.sk -o app.exe --clang zig.exe ^
  -I <vcpkg>/installed/x64-windows/include ^
  -L <vcpkg>/installed/x64-windows/lib ^
  -l zlib
```

- **C ABI のみ公開しているライブラリ**（zlib, sqlite3, libpng, OpenSSL の C API など）は
  この形で直接 `import` + リンクできる。
- **C++ API のみのライブラリ**（Qt6, OpenCV, OpenUSD, oneTBB など）は
  Shrike から C++ クラスを直接参照しない。C++ 側に薄い `extern "C"` ブリッジを置き、
  Shrike はその C ヘッダーだけを `import` する:

```
// counter_bridge.cpp (C++ 側でビルドし静的ライブラリ化)
extern "C" {
  CounterHandle counter_create(int start);
  int counter_add(CounterHandle h, int v);
  ...
}
```

  ブリッジは C++ ランタイム（operator new/delete・例外展開）を要求しないよう、
  `malloc` + placement new / 明示デストラクタ + `-fno-exceptions -fno-rtti` で
  ビルドすると、Shrike 側の C リンクだけで完結する。実際の手順とテストは
  `tests/cpp_bridge/` と `tests/foreign_cpp_bridge.sk` を参照。
  C++ の実体は静的ライブラリ内に隔離され、毎回のビルドで C++ ヘッダーが
  再解析されることはない。

### 共有ライブラリ (DLL)

定義側の関数に `export` を付けると、Windows では `dllexport` として出力される。
`main` の無いライブラリでも `--shared` で DLL をビルドできる:

```
# ライブラリ側 (shlib.sk):  export fn shlib_add(...) -> int { ... }
shrike build tests\shlib\shlib.sk --shared -o build\shlib.dll --clang zig.exe

# 利用側 (shlib_user.sk): extern fn shlib_add(...); して main から呼ぶ
shrike build tests\shlib_user.sk -o build\shlib_user.exe --clang zig.exe -L build -l shlib
build\shlib_user.exe
```

- リンク時は `-L <dir>` と `-l <name>` を使う（`-l shlib` は `shlib.dll` を直接リンクする）。
- 実行時は DLL を exe と同じディレクトリ、または `PATH` 上に置く。
- 実例: `tests/shlib/shlib.sk`（DLL）と `tests/shlib_user.sk`（利用側）→ 実行結果 `42,42`。

### 常駐コンパイラ (`shrike serve`)

標準入出力でリクエストを処理し続ける常駐モード。プロセス起動を繰り返さずに
複数のコンパイル要求を処理する。

```
shrike serve
# 起動時に "ready" を stdout へ出力。以降 1 行 1 リクエスト:
compile <input.sk> <output.ll> [cache_dir]   -> "ok" または "err compile-failed"
quit / exit                                  -> "bye" で終了
```

PowerShell 例:

```
@(
  'compile tests\sample.sk build\daemon1.ll build\dcache',
  'compile tests\float.sk build\daemon2.ll build\dcache',
  'quit'
) | .\zig-out\bin\shrike.exe serve
```

ウォームキャッシュでの 15 回コンパイル比較（詳細は BENCHMARKS.md）:
別プロセス 100ms / 常駐 60ms。

## 外部 C/C++ 依存の隔離

ソースに `import "cpp_dep/fastmath.h";` と書くと、コンパイラがヘッダーを
隔離解析して `extern fn` バインディングを生成し、プログラムに取り込む。

```
zig-out\bin\shrike.exe tests\use_foreign_import.sk -o build\fi.ll
zig cc build\fi.ll tests\cpp_dep\fastmath.c -o build\fi.exe
build\fi.exe
```

（`fm_add(20,22)` と `fm_mul(6,7)` がそれぞれ `42` を出力する）

バインディングだけを生成する場合:

```
zig-out\bin\shrike.exe import tests\cpp_dep\fastmath.h -o build\fastmath_bindings.sk
```

### Clang Importer（プロトタイプ）

`--clang` を付けると、同梱の Clang（Zig の `zig cc` など）に
`-Xclang -ast-dump=json` を実行させ、その JSON AST からバインディングを生成する。

```
zig-out\bin\shrike.exe import tests\cpp_dep\fastmath.h --clang W:\Compiler\zig\zig-x86_64-windows-0.14.1\zig.exe -o build\clang_bind.sk
zig-out\bin\shrike.exe tests\foreign_handle.sk -o build\fh.ll --clang W:\Compiler\zig\zig-x86_64-windows-0.14.1\zig.exe
```

- 対応: 基本型（int/float/double/char/void）、単一レベルポインタ、`struct`、`enum`（明示値含む）、
  `typedef`（基本型・ポインタ・構造体・enum）、配列フィールド、不透明ハンドル
  （`typedef struct X_T *X;` → `struct X_T {}` と `*X_T`）、関数宣言、
  `#include` されたヘッダーの型定義（quoted include から収集）。
- 未対応（診断エラー）: `short`/`unsigned short`、`union`、関数ポインタ、
  可変長引数（`...`）。
- C の型対応（Clang Importer）: `unsigned int`/`unsigned long` → `uint`、
  `unsigned long long`/`unsigned __int64` → `uint64`、`long long`/`__int64` → `int64`、
  `long` → `int`（Windows LLP64 前提）、`unsigned char`/`signed char` → `char`。
- バインディングでは typedef 名は解決済みの型に展開される（Shrike に typedef は無い）。
  不透明ハンドルは `struct X_T {}` + `*X_T` として使う。
- 解析結果は `shrike-clangimport-v4` + ヘッダー内容 + `-I` ディレクトリ列の SHA-256 で
  `.shrike-cache/clang-<hash>.bind` にキャッシュする。キャッシュには対象ヘッダーと
  `#include` された全ファイルの SHA-256 を依存情報として記録し、読み込み時に
  再検証する。依存ヘッダーが変更されれば自動的に cache miss になる。
- 型の出力は「対象ヘッダー由来の型 + そこから到達可能な型」に限定する
  （`#include <stdint.h>` が引き込む CRT 内部構造体を出力しない）。
- 注意: `zig cc` に `-Xclang -ast-dump=json` を渡すと JSON は正しく出力されるが
  オブジェクト未生成のため終了コードが非 0 になることがある。実装では stdout が
  JSON として解釈できれば成功として扱う。

キャッシュ:

- ヘッダー解析結果: `sha256("shrike-cppimport-v1" + ヘッダー内容)` → `.shrike-cache/<hash>.bind`
  1回目 `cache miss`、2回目 `cache hit`、ヘッダー変更で自動的に `miss`
- コンパイル結果 (IR): `sha256(コンパイラバージョン + ソース + 取り込みヘッダーのハッシュ)`
  → `.shrike-cache/cc-<hash>.ll`
- 関数単位の IR キャッシュ: `sha256(コンパイラバージョン + 関数の正規化シリアライズ
  + 呼び出し先関数のシグネチャ + 取り込みヘッダーのハッシュ)` → `.shrike-cache/fn-<hash>.ir`
  変更のない関数は IR 生成を省略し、呼び出し先のシグネチャが変わった場合は
  依存する呼び出し側のキーが変わるため安全に無効化される。

差分コンパイルの確認例（`tests/incremental/`）:

```
# a.sk: 初回 → fn-cache: 0 hit, 2 miss（helper と main）
# b.sk: main だけ変更 → fn-cache: 1 hit, 1 miss（helper の IR を再利用）
# c.sk: helper の本体だけ変更 → fn-cache: 1 hit, 1 miss（main の IR を再利用）
# d_sigchange.sk: helper の戻り値型を変更 → fn-cache: 0 hit, 2 miss（依存側も無効化）
```

## テスト

一括テストランナー:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1
```

実行・リンク・出力比較（27プログラム）、診断（7件）、関数単位差分コンパイル（4ケース）、
C ヘッダー import キャッシュ、Clang Importer（キャッシュ・依存無効化・stdint 到達性）、
`shrike build` による vcpkg 風 C API ライブラリ・C++ ブリッジ・共有 DLL のビルド/実行、
常駐モードまでを自動で検証する（計 66 チェック）。

個別テスト:

- `tests/sample.sk`: 関数・while・if/else・print → 実行結果 `42,0,1,2,1`
- `tests/double.sk`: double 演算・比較・print → 実行結果 `2.000000,1,-2.500000,0.000000`
- `tests/foreign_double.sk`: C の `double` 関数呼び出し (`fm_scale`) → 実行結果 `7.000000`
- `tests/foreign_include.sk`: `#include` を含む C ヘッダーを `--clang` で取り込み → 実行結果 `42,2,2`
- `tests/float.sk`: float 演算 → 実行結果 `3.750000,1,1`
- `tests/ops.sk`: `&&` / `||` / char リテラル → 実行結果 `1,1,0,1`
- `tests/short_circuit.sk`: `&&` / `||` の短絡評価。`p != null && *p == ...` の
  null チェックで右辺のデリファレンスがスキップされること、両辺の真偽経路を確認
  → 実行結果 `1,1,1,1,1,0,1,0,1,0,1`
- `tests/arrays.sk`: 配列リテラル・添字読み書き・`&a[i]`・ループ集計 → 実行結果 `10,30,5,99,11,145`
- `tests/foreign_arrays.sk`: C ヘッダーの配列フィールド構造体と `fm_arr_sum` → `10,20,28`
- `tests/enums.sk`: enum 宣言・明示値・負値・`Color.Red` 参照 → 実行結果 `2,0,5,6,-3,5,6`
- `tests/null.sk`: `null` 代入・`p == null` 比較・再帰構造体のポインタメンバ・`let` 型注釈
  → 実行結果 `0,1,42,1,0,7,1,1`
- `tests/loop_control.sk`: `break` / `continue`・ネストループ → 実行結果 `12,6,6`
- `tests/argc_argv.sk`: `fn main(argc: int, argv: **char)` でコマンドライン引数を受け取る
  → 引数なし実行で `1`
- `tests/for_loops.sk`: C 風 `for (init; cond; step)`、`continue` が step へ、`break`、`for(;;)` → 実行結果 `15,8,3,4`
- `tests/block_scope.sk`: if/for/while/`{}` のレキシカルスコープ、shadowing、ブロック外参照診断
  → 実行結果 `1,2,1,1,2,0,1,2,99,5`
- `tests/raii.sk`: `drop_T` convention による scope-based auto-drop → 実行結果 `closed,0`
- `tests/cppclass_demo.sk` + `tests/cpp_dep/cppclass*.cpp`: Clang C++ Importer でクラスと
  public メソッドを抽出し、`extern "C"` ブリッジ経由で呼び出し → 実行結果 `7,12,42`
- `tests/bad_break.sk`: ループ外の `break` を診断
- `tests/foreign_handle.sk`: Clang Importer で Vulkan 風の不透明ハンドル
  （`typedef struct VkHandle_T *VkHandle;`）を取り込み、生成・ハンドルID取得 → 実行結果 `7,1`
- `tests/multilevel.sk`: `**int`・`&p` の受け渡し・`**pp = **pp + 1` → 実行結果 `42,43`
- `tests/strings.sk`: 文字列リテラル・`print(*char)`・C の `const char*` 引数渡し
  → 実行結果 `hello,1,11,1,0`
- `tests/casts.sk`: 明示的キャスト（int↔uint↔double↔float、`(uint)(-1)`、`(*void)` 経由のポインタ往復）
  → 実行結果 `42,42.000000,42.000000,3,4294967295,100,7,2`
- `tests/struct_cast.sk`: `(*Point)p` のようにポインタキャスト先に構造体名を書ける
  → 実行結果 `1`
- `tests/multimod_lib.sk` + `tests/multimod_app.sk`: 複数 `.sk` を `shrike build` で
  まとめてコンパイル・リンク → 実行結果 `42`
- `tests/mod_lib.sk` + `tests/mod_main.sk`: `import "mod_lib.sk"` でシグネチャを取り込み、
  `shrike build` が依存モジュールを自動収集 → 実行結果 `42`
- `tests/shorts.sk`: `short`/`ushort`（i16）の演算・print・符号反転キャストと wrap
  → 実行結果 `7,60000,-5536,60000,-5,65531`
- `tests/foreign_short.sk`: C ヘッダーの `short`/`unsigned short` フィールド・引数・戻り値を
  Clang Importer で取り込み、`tests/cpp_dep/short_types.c` とリンク → 実行結果 `7,60000,30`
- `tests/callbacks.sk` + `tests/cpp_dep/callback.c`: C の関数ポインタ引数へ Shrike 関数を
  `&my_cb` で渡し、C 側からコールバック → 実行結果 `60`
- `tests/unsigned.sk`: `uint`/`uint64`/`int64`・符号なし除算/比較・ビット演算
  → 実行結果 `4000000000,4000000001,1,2000000000,5,4,4,16,2,4294967291,9000000000,1099511627776,-5`
- `tests/foreign_unsigned.sk`: C の `unsigned int` / `unsigned long long` typedef 取り込みと呼び出し
  → 実行結果 `5,11,9000000001`
- `tests/foreign_multilevel.sk`: C の `int **out` 出力引数と `VkHandle *out` 相当の
  ハンドル出力引数呼び出し → 実行結果 `77,0,9`
- `tests/foreign_enum.sk`: C ヘッダーの enum を取り込み、定数参照と enum 引数/戻り値
  → 実行結果 `5,-1,5,0,-1`
- `tests/bad_enum.sk`: 未知の enumerator を診断
- `tests/pointers.sk`: `&x` / `*p` / `*p = e` / ポインタ引数 → 実行結果 `42,43`
- `tests/ptr_arith.sk`: `p + n` / `p - n` / `n + p` のポインタ演算（GEP、要素型でスケール）
  → 実行結果 `10,30,20,40,10,40`
- `tests/ptr_index.sk`: `*int` / `*char` への添字アクセス `p[i]`（GEP、読み書き・`&p[i]`）
  → 実行結果 `10,30,20,99`
- `tests/foreign_ptr.sk`: `import` 経由で C 関数に `*int` を渡す → `42,42`
- `tests/structs.sk`: 構造体リテラル・フィールド操作・構造体ポインタ・ネスト・値渡し/戻り
  → 実行結果 `10,32,20,20,8,28,20,3,7,15,3`
- `tests/foreign_struct.sk`: C ヘッダーの `struct` / `typedef` を取り込み、
  構造体ポインタを C 関数へ渡す → 実行結果 `30,7,10,9`
- `tests/bad_struct.sk`: フィールド不足・未知フィールドを診断
- `tests/bad_pointer.sk`: 非ポインタのデリファレンスを診断
- `tests/bad_types.sk`: 型不一致・未定義変数を診断
- `tests/vcpkg_c_app.sk` + `tests/vcpkg_sim/`: vcpkg 風レイアウト
  (`installed/x64-windows/include`, `lib`) の C API ライブラリを `-I`/`-L`/`-l` で
  `shrike build` して実行 → 実行結果 `4000000001,7.250000`
- `tests/foreign_cpp_bridge.sk` + `tests/cpp_bridge/`: C++ クラスを `extern "C"` ブリッジで
  包んだ静的ライブラリをリンクして実行 → 実行結果 `15,22,22`
- `tests/nicemath_demo.sk` + `tests/cpp_dep/nm_bridge.{h,cpp}` + nicemath.h: 実在の
  C++ ライブラリ（nicemath、header-only、テンプレート）を `extern "C"` ブリッジで隔離し
  Shrike から呼び出し → 実行結果 `0.000000,5.000000,0.000000,0.000000,1.000000,1.000000,1.000000`
- `tests/shlib/shlib.sk` + `tests/shlib_user.sk`: `export fn` を `--shared` で DLL にし、
  `extern fn` 側から `-l shlib` でリンク・実行 → 実行結果 `42,42`
- `tests/cpp_dep/fastmath.h` + `tests/use_foreign_import.sk`: `import` 文経由の
  外部 C 関数呼び出し → 実行結果 `42,42`、キャッシュ hit も確認済み
- `tests/cp.sk`: stdlib.sk 経由で malloc/free/fopen/fread/fwrite を使い、ファイルをコピー
  → 実行結果 `copied`
- `tests/wc.sk`: stdlib.sk 経由で malloc/free/fopen/fread を使い、ファイルの行数を数える
  → 実行結果 `1`
- `tests/incremental/*.sk`: 関数単位の差分コンパイル（ヒット/ミスと
  シグネチャ変更時の依存無効化）を確認済み

## ツールチェーンについて

- Zig 0.14.1 を `zig/` に展開して使用。
- LLVM IR のネイティブ化には Zig 同梱の clang (`zig cc`) を利用。
- 生成 IR のターゲットは `x86_64-unknown-windows-gnu`。
