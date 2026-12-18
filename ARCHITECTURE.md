# Architecture

## コンポーネント構成 (Zig)

```
build.zig          -- ビルド定義 (shrike 実行可能ファイル)
src/
  ast.zig          -- AST ノード定義 (構造体 + ポインタで再帰を表現)
  lexer.zig        -- 字句解析 (TokKind, Token, tokenize)
  parser.zig       -- 構文解析 (Parser, 再帰下降)
  sema.zig         -- 型検査 / シンボル解決 (Analyzer, Checked)
  codegen.zig      -- AST -> LLVM IR テキスト (Gen, generate)
  cppimport.zig    -- C ヘッダー隔離解析 + バインディング生成 + キャッシュ
  main.zig         -- CLI 入口
tests/
  sample.sk        -- 正常系サンプル
  float.sk         -- float 演算サンプル
  bad_types.sk     -- 診断系サンプル
  use_foreign.sk   -- 外部 C 関数呼び出しサンプル
  cpp_dep/
    fastmath.h     -- 隔離対象の C ヘッダー
    fastmath.c     -- 隔離対象の C 実装
```

## データフロー

```
source.sk
  -> lexer.tokenize()      : std.ArrayList(Token)
  -> Parser.parseProgram() : std.ArrayList(Function)
  -> sema.analyze()        : Checked { sigs, fnVars, errors }
  -> codegen.generate()    : []u8 (LLVM IR テキスト)
  -> .ll ファイル出力
```

C/C++ 依存の隔離:

```
header.h
  -> cppimport.importHeader()
       key = sha256("shrike-cppimport-v1" + header 内容)
       hit : .shrike-cache/<key>.bind をそのまま返す
       miss: コメント/ディレクティブ除去 -> 宣言抽出 -> バインディング生成
             -> .shrike-cache/<key>.bind へ保存
  -> bindings.sk (extern fn ...;)
  -> Shrike コードが extern 関数として呼び出し、IR では declare を出力
  -> 実体は隔離された C/C++ 側を clang でビルドしたオブジェクトとリンク
```

## フェーズ1の設計判断

- 独自言語「Shrike」を最小 C 風構文で定義する。
- AST は Zig が再帰的 union を直接許さないため、構造体ノード + ポインタ
  (`*Expr`, `*Stmt`) で表現する。ノードはアリーナアロケータ上に確保する。
- コード生成は LLVM IR テキストの直接出力とし、LLVM ライブラリへのリンクは
  行わない。ネイティブ化は既存の clang (`zig cc`) に委譲する。
- 型は `int`, `float`, `bool`, `char`, `void` の5種。
- 変数スコープは Phase 1 では関数単位のフラットスコープとし、宣言順に可視。
- 関数は `fn name(param: type, ...) -> retType { ... }` 形式。
- `print` は `printf` にマッピングする（float は ABI に合わせて double へ fpext）。
- 外部 C 依存は「ヘッダーを解析して軽量バインディングへ変換し、コンテンツ
  アドレスキャッシュに載せる」方式で隔離する。未対応型・ポインタ引数などは
  黙って通さず診断エラーにする。

## 設計上のトレードオフ

- LLVM C++ API を使わず IR テキストを出力する。
  理由: ホスト環境に LLVM 開発ファイルを要求せず、ビルド環境を最小化できる。
  別バックエンド追加時は codegen を差し替え可能。
- C ヘッダー解析は Phase 1 プロトタイプとして独自の軽量スキャナで行う
  （`extern "C"`, コメント, `#` ディレクティブ, 基本型 C ABI 宣言のみ対応）。
  Phase 4 で Clang AST ベースの本格 Importer に置き換える。
- 字句解析・構文解析はシングルスレッドのシンプルな実装。
  Phase 3 以降で永続モジュールや差分コンパイルと合わせて最適化する。
- メモリはアリーナアロケータで一括管理し、フェーズ1では解放を省略している。

## 既知の制限 (Phase 1)

- char リテラルの値は未解析（0 として扱う）。
- ブロックごとのスコープは未実装（関数単位スコープ）。
- `&&` / `||` は未実装。
- if/else で return が先行する場合の後続文は無視される簡易実装。
- C++ インポートは C ABI の基本型宣言のみ。クラス・テンプレート・COM・
  ポインタ引数・double は未対応。
- バインディングの取り込みは手動連結（将来は `import` 文で自動化）。
