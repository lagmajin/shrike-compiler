# Shrike Compiler

次世代システムプログラミング言語「Shrike」のコンパイラプロジェクト。
コンパイラ本体は **Zig** (0.14.1) で実装している。

Phase 1 として Lexer / Parser / AST / 型システム / セマンティック解析 /
LLVM IR テキスト生成を実装し、生成した IR を clang (`zig cc`) で
ネイティブ実行ファイルに変換できる状態を目指す。
あわせて、外部 C/C++ 依存を隔離してキャッシュする最小プロトタイプ
(`shrike import`) を実装している。

## 対応言語機能（Phase 1）

- 静的型付け（int, float, bool, char, void）
- リテラル（整数 / 浮動小数点 / bool / char）
- 変数（`let` による宣言と代入）
- 関数（パラメータと戻り値型 `->`）、外部 C 関数の `extern fn` 宣言
- 制御構文（`if` / `else` / `while` / `return`）
- 式（算術演算子、比較演算子、単項 `-` / `!`、関数呼び出し、`print`）
- セマンティック解析（未定義変数、再定義、型不一致、引数不一致、return 型不一致）

## 非対応（Phase 1 の明示的な打ち切り）

- ポインタ / 参照 / 配列（シグネチャ上のポインタ引数も未対応）
- 構造体 / 列挙型
- テンプレート / ジェネリクス
- モジュール / 名前空間
- 例外処理
- インクルード / マクロ
- char リテラルの値（現在は 0 として扱う）
- `&&` / `||` 短絡論理演算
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

`-o` を省略すると生成した LLVM IR を標準出力に出す。

## 外部 C/C++ 依存の隔離（プロトタイプ）

C ヘッダーから Shrike の `extern fn` バインディングを生成し、解析結果を
コンテンツアドレスでキャッシュする。

```
zig-out\bin\shrike.exe import tests\cpp_dep\fastmath.h -o build\fastmath_bindings.sk --cache build\shrike-cache
```

1回目は `cpp-import: cache miss (<sha256>)`、同じヘッダーの2回目は
`cpp-import: cache hit (<sha256>)` になり、再解析を省略する。
ヘッダー内容が変われば SHA-256 が変わるため自動的に cache miss になる。

呼び出し側の例:

```
type build\fastmath_bindings.sk tests\use_foreign.sk > build\foreign_combined.sk
zig-out\bin\shrike.exe build\foreign_combined.sk -o build\foreign.ll
zig cc build\foreign.ll tests\cpp_dep\fastmath.c -o build\foreign.exe
build\foreign.exe
```

（実行例では `fm_add(20,22)` と `fm_mul(6,7)` がそれぞれ `42` を出力する）

## テスト

- `tests/sample.sk`: 関数・while・if/else・print → 実行結果 `42,0,1,2,1`
- `tests/float.sk`: float 演算 → 実行結果 `3.750000,1,1`
- `tests/bad_types.sk`: 型不一致・未定義変数を診断
- `tests/cpp_dep/fastmath.h` + `tests/use_foreign.sk`: 外部 C 関数呼び出し
  → 実行結果 `42,42`、import の cache miss → cache hit・ヘッダー変更で miss

## ツールチェーンについて

- Zig 0.14.1 を `zig/` に展開して使用。
- LLVM IR のネイティブ化には Zig 同梱の clang (`zig cc`) を利用。
- 生成 IR のターゲットは `x86_64-unknown-windows-gnu`。
