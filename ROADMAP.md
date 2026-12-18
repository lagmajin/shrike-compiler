# ROADMAP

## Phase 1: 最小コンパイラ

対象: Lexer / Parser / AST / 型システム / 関数 / 制御構文 / LLVM コード生成（IR テキスト）

完了条件:

- リテラル、変数、関数呼び出し、算術/比較演算、if/else, while, return, print を
  含むプログラムがエラーなく LLVM IR へ出力される。
- 代表的な不正プログラム（未定義変数、型不一致、引数数不一致、
   void 関数への値返しなど）が診断される。

## Phase 2: システム言語化

対象: 構造体、ポインタ、参照、配列、RAII、C ABI。

## Phase 3: 高速コンパイル基盤

対象: 永続モジュール、依存グラフ、差分コンパイル、キャッシュ、
コンパイラ常駐化。

## Phase 4: C++ 相互運用

対象: Clang Importer、MSVC ABI、ラッパー生成、COM、Vulkan、DX12。

プロトタイプ実装済み: `shrike import` による C ヘッダー隔離解析、
`extern fn` バインディング生成、コンテンツアドレスキャッシュ、
診断エラー（未対応型/ポインタ引数）。本格 Clang Importer はこれから。

## Phase 5以降: 言語拡張、GPU、実用化

対象: Generics、コンパイル時評価、モジュール、標準ライブラリ、
SIMD、GPU 出力（HLSL / DXIL / SPIR-V）、LSP、デバッガ、プロファイラ。
