# Architecture

## コンポーネント構成 (Zig)

```
build.zig          -- ビルド定義 (artifact_compiler 実行可能ファイル)
src/
  ast.zig          -- AST ノード定義 (構造体 + ポインタで再帰を表現)
  lexer.zig        -- 字句解析 (TokKind, Token, tokenize)
  parser.zig       -- 構文解析 (Parser, 再帰下降)
  sema.zig         -- 型検査 / シンボル解決 (Analyzer, Checked)
  codegen.zig      -- AST -> LLVM IR テキスト (Gen, generate)
  main.zig         -- CLI 入口
tests/
  sample.ac        -- 正常系サンプル
  float.ac         -- float 演算サンプル
  bad_types.ac     -- 診断系サンプル
```

## データフロー

```
source.ac
  -> lexer.tokenize()      : std.ArrayList(Token)
  -> Parser.parseProgram() : std.ArrayList(Function)
  -> sema.analyze()        : Checked { sigs, fnVars, errors }
  -> codegen.generate()    : []u8 (LLVM IR テキスト)
  -> .ll ファイル出力
```

## フェーズ1の設計判断

- 独自言語「Artifact」を最小 C 風構文で定義する。
- AST は Zig が再帰的 union を直接許さないため、構造体ノード + ポインタ
  (`*Expr`, `*Stmt`) で表現する。ノードはアリーナアロケータ上に確保する。
- コード生成は LLVM IR テキストの直接出力とし、LLVM ライブラリへのリンクは
  行わない。ネイティブ化は既存の clang (`zig cc`) に委譲する。
- 型は `int`, `float`, `bool`, `char`, `void` の5種。
- 変数スコープは Phase 1 では関数単位のフラットスコープとし、宣言順に可視。
- 関数は `fn name(param: type, ...) -> retType { ... }` 形式。
- `print` は `printf` にマッピングする（float は ABI に合わせて double へ fpext）。

## 設計上のトレードオフ

- LLVM C++ API を使わず IR テキストを出力する。
  理由: ホスト環境に LLVM 開発ファイルを要求せず、ビルド環境を最小化できる。
  別バックエンド追加時は codegen を差し替え可能。
- 字句解析・構文解析はシングルスレッドのシンプルな実装。
  Phase 3 以降で永続モジュールや差分コンパイルと合わせて最適化する。
- メモリはアリーナアロケータで一括管理し、フェーズ1では解放を省略している。

## 既知の制限 (Phase 1)

- char リテラルの値は未解析（0 として扱う）。
- ブロックごとのスコープは未実装（関数単位スコープ）。
- `&&` / `||` は未実装。
- if/else で return が先行する場合の後続文は無視される簡易実装。
