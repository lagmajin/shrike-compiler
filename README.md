# Artifact Compiler

次世代システムプログラミング言語「Artifact」のコンパイラプロジェクト。
コンパイラ本体は **Zig** (0.14.1) で実装している。

Phase 1 として、Lexer / Parser / AST / 型システム / セマンティック解析 /
LLVM IR テキスト生成までを実装し、生成した IR を clang (zig cc など) で
ネイティブ実行ファイルに変換できる状態を目指す。

## 対応言語機能（Phase 1）

- 静的型付け（int, float, bool, char, void）
- リテラル（整数 / 浮動小数点 / bool / char）
- 変数（`let` による宣言と代入）
- 関数（パラメータと戻り値型 `->`）
- 制御構文（`if` / `else` / `while` / `return`）
- 式（算術演算子、比較演算子、単項 `-` / `!`、関数呼び出し、`print`）
- セマンティック解析（未定義変数、再定義、型不一致、引数不一致、return 型不一致）

## 非対応（Phase 1 の明示的な打ち切り）

- ポインタ / 参照 / 配列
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

成果物: `zig-out/bin/artifact_compiler.exe`

## 使い方

```
zig-out\bin\artifact_compiler.exe tests\sample.ac -o build\sample.ll
zig cc build\sample.ll -o build\sample.exe
build\sample.exe
```

`-o` を省略すると生成した LLVM IR を標準出力に出す。

## テスト

`tests/sample.ac`（関数・while・if/else・print）と `tests/float.ac`（float 演算）は
IR 生成 → zig cc → 実行まで確認済み。`tests/bad_types.ac` は型エラーと未定義変数を
診断することを確認済み。

## ツールチェーンについて

- Zig 0.14.1 を `zig/` に展開して使用。
- LLVM IR のネイティブ化には Zig 同梱の clang (`zig cc`) を利用。
- 生成 IR のターゲットは `x86_64-unknown-windows-gnu`。
