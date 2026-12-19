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

プロトタイプ実装済み: 単一レベルポインタ型 (`*int` 等)、`&x` / `*p` / `*p = e`、
C ヘッダーのポインタ引数・戻り値取り込み（`const` 修飾子対応）、
`struct` 宣言・構造体リテラル・フィールド参照/代入・構造体ポインタの
自動デリファレンス・値渡し/戻り値・ネスト構造体、
`enum` 宣言と `Name.Member` 参照（C ヘッダーの `enum` / `typedef enum` 取り込み含む）、
固定長配列 `[N]T`・配列リテラル・添字読み書き・`&a[i]`・配列フィールド（C ヘッダー含む）、
`null` リテラル・`let` 型注釈・ポインタと `null` の比較、`break` / `continue`（ネスト while 対応）、
`double` 型（`1.5d` リテラル、C の double 相互運用）、複数段ポインタ（`**T`、`int**` 出力引数、
ハンドル出力引数 `VkHandle*`）、文字列リテラル（`*char`、`print(*char)`、C `const char*` 相互運用）、
符号なし整数型 `uint`/`uint64`・`int64` とビット演算（`&` `|` `^` `<<` `>>` `~`）、
整数リテラルの型適合、C の `unsigned int`/`unsigned long long`/`long long` 取り込み、
明示的キャスト（`(uint)x`、`(*void)p`、数値/ポインタ相互変換）、
`export fn` による共有ライブラリ（DLL）出力と `shrike build --shared`、
DLL の `-l` リンク/実行も実証済み。
レキシカルなブロックスコープ（shadowing 可、ブロック外参照を診断、
for init はループに閉じる）も実証済み。
多次元配列・ポインタ演算・RAII はこれから。

## Phase 3: 高速コンパイル基盤

対象: 永続モジュール、依存グラフ、差分コンパイル、キャッシュ、
コンパイラ常駐化。

プロトタイプ実装済み: コンテンツアドレス型のコンパイルキャッシュ
(ソース + import ヘッダーハッシュ + コンパイラバージョン)、
関数単位の IR キャッシュ (関数シリアライズ + 呼び出し先シグネチャ依存の
キーで変更のない関数をスキップ)、コンパイル時間のフェーズ別計測 (`--time`)、
常駐コンパイラ (`shrike serve`: stdin 経由で複数コンパイル要求を処理)、
`shrike build` による IR 生成 + リンクドライバ連携 (`-I`/`-L`/`-l`)、
Shrike モジュール import (`import "lib.sk"`) と依存 .sk の自動収集・コンパイル・リンク、
vcpkg 風レイアウトの C API ライブラリと C++ `extern "C"` ブリッジの
隔離パターンをテストで実証済み。
永続モジュール (ディスク上の AST/型情報のメモリマップ読み込み)・
複数ファイルの依存グラフはこれから。

## Phase 4: C++ 相互運用

対象: Clang Importer、MSVC ABI、ラッパー生成、COM、Vulkan、DX12。

プロトタイプ実装済み: `shrike import` による C ヘッダー隔離解析（軽量スキャナ）、
`extern fn` バインディング生成、コンテンツアドレスキャッシュ、
診断エラー（未対応型/ポインタ引数）。さらに `--clang` で Clang の JSON AST を
使う Importer を追加（struct/enum/typedef/配列/不透明ハンドル/関数宣言/double、
quoted #include の型収集、依存ヘッダーのハッシュ検証付きキャッシュ、
`zig cc -Xclang -ast-dump=json` を利用、`-I` include パス対応、到達可能性フィルタで
stdint 等の CRT 内部型を除外、vcpkg の include/lib を `shrike build` で直接指定可能）、
C++ 側 `extern "C"` ブリッジ + 静的ライブラリによる隔離パターンを実装・実証済み。
C++ クラス・MSVC ABI・COM・自動ラッパー生成・Vulkan/DX12 実ヘッダーの完全対応はこれから。

## Phase 5以降: 言語拡張、GPU、実用化

対象: Generics、コンパイル時評価、モジュール、標準ライブラリ、
SIMD、GPU 出力（HLSL / DXIL / SPIR-V）、LSP、デバッガ、プロファイラ。
