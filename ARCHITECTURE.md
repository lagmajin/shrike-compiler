# Architecture

## コンポーネント構成 (Zig)

```
build.zig          -- ビルド定義 (shrike 実行可能ファイル)
src/
  ast.zig          -- AST ノード定義 (構造体 + ポインタで再帰を表現)
  lexer.zig        -- 字句解析 (TokKind, Token, tokenize)
  parser.zig       -- 構文解析 (Parser, 再帰下降。import 文を収集)
  sema.zig         -- 型検査 / シンボル解決 (Analyzer, Checked)
  codegen.zig      -- AST -> LLVM IR テキスト (Gen, compileFunction)
  cppimport.zig    -- C ヘッダー隔離解析 + バインディング生成 + キャッシュ（軽量スキャナ）
  clangimport.zig  -- Clang JSON AST ベースの C ヘッダー取り込み (--clang)
  fnkey.zig        -- 関数 AST の正規化シリアライズ + 呼び出し先収集
  main.zig         -- CLI 入口 (import 解決、関数/モジュールキャッシュ、--time)
tests/
  sample.sk        -- 正常系サンプル
  float.sk         -- float 演算サンプル
  double.sk        -- double 演算・比較・print サンプル
  unsigned.sk      -- uint/uint64/int64・ビット演算サンプル
  casts.sk         -- 明示的キャストサンプル
  foreign_unsigned.sk -- C の unsigned typedef 取り込みサンプル
  strings.sk       -- 文字列リテラル・print(*char)・C const char* 引数サンプル
  foreign_double.sk -- C の double 関数呼び出しサンプル
  foreign_include.sk -- #include 付き C ヘッダーの取り込みサンプル
  ops.sk           -- 論理演算・char リテラルサンプル
  arrays.sk        -- 配列リテラル・添字・&a[i] サンプル
  foreign_arrays.sk -- C 構造体の配列フィールド取り込みサンプル
  null.sk          -- null・let 型注釈・再帰構造体ポインタサンプル
  bad_null.sk      -- 型注釈ミスの診断サンプル
  foreign_handle.sk -- 不透明ハンドルの取り込みサンプル (--clang)
  loop_control.sk  -- break / continue（ネスト含む）サンプル
  bad_break.sk     -- ループ外 break の診断サンプル
  enums.sk         -- enum 宣言と Name.Member 参照サンプル
  bad_enum.sk      -- 未知 enumerator の診断サンプル
  foreign_enum.sk  -- C ヘッダー enum の取り込みサンプル
  structs.sk       -- 構造体宣言・リテラル・フィールド・構造体ポインタ・ネスト
  bad_struct.sk    -- 構造体の診断系サンプル
  pointers.sk      -- ポインタ演算サンプル (&x / *p / *p = e)
  multilevel.sk    -- 複数段ポインタ (**int) サンプル
  foreign_multilevel.sk -- C の int** 出力引数・ハンドル出力引数サンプル
  foreign_ptr.sk   -- import 経由で C 関数に *int を渡すサンプル
  bad_types.sk     -- 診断系サンプル
  bad_pointer.sk   -- ポインタ誤用の診断サンプル
  use_foreign.sk   -- 外部 C 関数呼び出し（手動バインディング）
  use_foreign_import.sk -- import 文による外部 C 関数呼び出し
  incremental/     -- 関数単位差分コンパイル確認用サンプル (a/b/c/d_sigchange)
  vcpkg_sim/       -- vcpkg 風レイアウト (installed/x64-windows/{include,src}) の C ライブラリ
  vcpkg_c_app.sk   -- vcpkg 風 C API ライブラリを取り込むアプリ (-I/-L/-l)
  cpp_bridge/      -- C++ クラス + extern "C" ブリッジ + C ヘッダー (隔離パターン)
  foreign_cpp_bridge.sk -- C++ ブリッジ経由で C++ ライブラリを呼ぶアプリ
  cpp_dep/
    fastmath.h     -- 隔離対象の C ヘッダー
    fastmath.c     -- 隔離対象の C 実装
    handles.h/.c   -- 不透明ハンドル（Vulkan 風 typedef struct X* H）のテスト用
    geom_types.h / geom.h / geom.c -- quoted #include のテスト用
    bits.h / bits.c -- unsigned int / unsigned long long typedef のテスト用
    bad_union.h    -- 未対応型 (union) の診断テスト用
```

## データフロー

```
source.sk
  -> lexer.tokenize()      : std.ArrayList(Token)
  -> Parser.parseProgram() : std.ArrayList(Function) + imports[]
  -> import 解決 (main)    : 各 "import \"h\";" を cppimport でバインディング化し
                             トークン化・パースして extern 関数を funcs に追加
                             ".sk" で終わる import は Shrike モジュールとして扱い、
                             その関数シグネチャを extern 宣言として取り込む
  -> compile cache 確認    : sha256(compiler ver + source + import hashes)
       hit : キャッシュ済み IR を出力して終了
       miss: 次のフェーズへ
  -> sema.analyze()        : Checked { sigs, fnVars, errors }
  -> 関数単位キャッシュ (main)
       各関数を正規化シリアライズし、呼び出し先シグネチャ + import ハッシュ +
       コンパイラバージョンを含むキーで .shrike-cache/fn-<hash>.ir を確認
       hit : 関数 IR を再利用 / miss: codegen.compileFunction で生成し保存
  -> モジュールヘッダ + 関数 IR を連結して .ll 出力、cc キャッシュへ保存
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

Clang Importer (`--clang <zig-or-clang>`):

```
header.h
  -> <cc> [-cc] -fsyntax-only -Xclang -ast-dump=json -x c [-I dir]... header.h
  -> std.json で AST を走査（loc.file の継承を追跡し対象ヘッダー判定）
       - TypedefDecl  -> typedef 解決表 (全ファイルから収集、__ 始まりは除外)
       - RecordDecl   -> struct 定義/不透明前方宣言 (union は診断、in_header を記録)
       - EnumDecl     -> enum 値（ConstantExpr.value、暗黙値は自動採番、in_header を記録）
       - FunctionDecl -> 戻り値型・ParmVarDecl（対象ヘッダーのみ、static/可変長は除外・診断）
       - 出現した loc.file を依存ファイルとして記録
  -> 到達可能性フィルタ (markReachable):
       対象ヘッダー由来の型と関数シグネチャから参照される型だけをマークし、
       フィールド型を変換してキャッシュ（include 先の無関係な CRT 構造体を出力しない）
  -> C の qualType 文字列を Shrike 型へ変換（const/volatile 除去、配列、*、struct/enum/typedef、
     double/unsigned/short 未対応診断）
  -> bindings.sk を生成し .shrike-cache/clang-<hash>.bind へ保存
       形式: "#shrike-clang-cache-v2" + "dep <sha256> <path>" 行 + "#bindings" + 本文
       キー: sha256("shrike-clangimport-v4" + header 内容 + -I ディレクトリ列)
       読み込み時に全依存ファイルの SHA-256 を再検証し、変わっていれば cache miss
```

## フェーズ1の設計判断

- 独自言語「Shrike」を最小 C 風構文で定義する。
- AST は Zig が再帰的 union を直接許さないため、構造体ノード + ポインタ
  (`*Expr`, `*Stmt`) で表現する。ノードはアリーナアロケータ上に確保する。
- コード生成は LLVM IR テキストの直接出力とし、LLVM ライブラリへのリンクは
  行わない。ネイティブ化は既存の clang (`zig cc`) に委譲する。
- 型は `struct { kind, name, ptr_depth, array_len, elem_kind, elem_name, elem_ptr_depth }`
  で表現する（`Ty`）。プリミティブ (`Int`/`UInt`/`Int64`/`UInt64`/`Float`/`Double`/`Bool`/`Char`/`Void`)・
  任意段ポインタ (`ptr_depth > 0`、最大 7)・構造体 (`Struct`、名前付き)・
  固定長配列 (`Array`、要素は1段のみ、要素側の `elem_ptr_depth` で `*T` 要素も保持) を表す。
  符号なし型は codegen で `udiv`/`urem`・unsigned `icmp` (`ult` 等)・`lshr` を使う。
  double リテラルは `1.5d` のように `d`/`D` 接尾辞で表し、codegen では
  LLVM が受け付ける指数表記 (`1.5e+00`) に整形する。
  LLVM IR ではポインタは opaque `ptr`、構造体はフィールド型を並べたリテラル
  struct 型 (`{ i32, i32 }`)、配列は `[N x T]` として展開する。
- 整数リテラルの型適合: sema の `checkExprExpected` / バイナリ検査で、int リテラル
  （`-5` のような単項マイナス付き含む）を期待される整数型へ `Expr.resolved_ty` 上で
  適合させる。codegen の `int_lit` は `resolved_ty` を型として定数出力する。
  変数同士の暗黙変換は行わない。
- 明示的キャスト `(T)expr`: parser は `(` の先読みが `[stars] 組み込み型名 )` のときだけ
  キャストとして解釈する（括弧付き式との曖昧性回避）。sema の `castAllowed` で
  数値/char 相互・ポインタ相互・ポインタ↔整数・null→ポインタを許可し、codegen の
  `emitCast` が sext/zext/trunc/sitofp/uitofp/fptosi/fptoui/fpext/fptrunc/ptrtoint/inttoptr を出力する。
  キャスト型とオペランドは関数キャッシュのシリアライズに含まれる。
- 配列リテラルは `insertvalue [N x T] undef, ...` の連鎖、添字アクセスは
  `getelementptr T, ptr <base>, i32 <idx>` + `load/store` で実現する。
  `&a[i]` は同じ GEP の結果をポインタ値として返す。`*T` ポインタへの添字 `p[i]` も
  `getelementptr elem, ptr p, idx` で実現し、ポインタ演算と組み合わせて C バッファを走査できる。
- 文字列リテラルは関数ごとに `@.str_<prefix>_<id>` のグローバル定数
  (`[N x i8]`, NUL 終端, 非表示文字は `\XX` エスケープ) を出力し、opaque `ptr` として扱う。
  文字列内容は関数キャッシュのシリアライズに含まれる。`print(*char)` は `printf("%s\n")`。
- sema は各式の解決済み型を `Expr.resolved_ty` に記録し、codegen はそれを
  参照して構造体フィールドの型や GEP の対象を決める。
- 構造体の操作: リテラルは `insertvalue` の連鎖、フィールド参照は `getelementptr`
  + `load`、フィールド代入は GEP + `store`。`*Name` へのフィールド参照は
  ポインタ値を読み出して GEP する（自動デリファレンス）。
- `enum` は sema の列挙テーブルで解決し、`Name.Member` 参照は sema が
  `Expr.enum_value` に整数値を記録、codegen は i32 定数として出力する
  （列挙型の値は int 型・C enum と同じ ABI）。enum 定義は構造体定義と同様に
  シリアライズしてキャッシュキーに含める。
- `null` は専用の型 `TyKind.NullPtr` を持ち、sema の `typesAssignable(dst, src)` で
  ポインタ型への代入・引数・return・構造体フィールド初期化を許可する。
  codegen では LLVM の `null` 定数として出力する。
- `let` の型注釈（`let p: *int = null;`）は `Stmt.ty` に保持し、sema が注釈型と
  初期化式の代入互換を検査して変数型として採用する。
- 関数キャッシュのシリアライズは `let` の型注釈と target 付き代入
  （`*p = e` / `p.x = e` / `a[i] = e`）の左辺式も含める（変更検知漏れ防止）。
- ポインタ操作: `&x` は変数の alloca をそのままポインタ値として返し、
  `*p` は `load`、`*p = e` は `store` に変換する。
- `break` / `continue` は codegen のループ文脈スタック (`loops`) に現在の
  break 先 / continue 先ラベルを積んで分岐を出力する。for ループでは continue 先を
  step ブロックにし、body 末尾の通常フォールスルーも step へ分岐する。sema はループ深さを
  追跡し、ループ外では診断エラーにする。for の init let は collectLets が再帰して
  alloca を関数先頭にまとめて出す。
- 変数スコープはレキシカルなブロックスコープ。sema と codegen の双方がスコープスタックを持ち、
  `if`/`while`/`for`/`{}` ごとにスコープを push/pop する。`let` は内側スコープに束縛され、
  shadowing を許可し、ブロック終了後は見えなくなる。for の init let はループスコープに閉じる。
  codegen は各 let に `%v_name_N` の一意 alloca を割り当て、`let_regs` で statement から
  reg を解決する。sema は inferred let の型を `Stmt.ty` に記録して per-let の alloca 型を正確にする。
- RAII: `drop_T(p: *T)` convention で scope-based auto-drop。ブロック終了時に非 escaped な
  ローカルを drop する（moved set で escaped を除外）。move/copy 未対応、早期 return/break/continue は leak。
- 関数は `fn name(param: type, ...) -> retType { ... }` 形式。
- `print` は `printf` にマッピングする（float は ABI に合わせて double へ fpext、
  char は i8 から i32 へ zext）。
- 外部 C 依存は「ヘッダーを解析して軽量バインディングへ変換し、コンテンツ
  アドレスキャッシュに載せる」方式で隔離する。未対応型・ポインタ引数などは
  黙って通さず診断エラーにする。
- `import "header.h";` はパーサがパスを収集し、main が解決する。バインディングは
  通常の Shrike ソース（`extern fn` 列）としてパースして関数表に合流させる。
  パス解決はソースディレクトリ優先、見つからなければ `-I`/`--include` の順に探索する。
- ビルド/リンクは `shrike build` が `compileOne` で IR を生成した後、リンクドライバ
  （`--cc`、未指定なら `--clang`、それも無ければ `zig`）を起動する。`-L`/`-l` を
  そのまま渡し、子プロセスの stdout/stderr は継承する。
- vcpkg などの C++ 依存は、C ヘッダーだけを `import` し、C++ 側の薄い
  `extern "C"` ブリッジを静的ライブラリに焼き込む（隔離境界）。ブリッジは
  `malloc` + placement new + 明示デストラクタ、`-fno-exceptions -fno-rtti` で
  ビルドし、Shrike の C リンクに C++ ランタイム依存を持ち込まない。
  C++ ヘッダーの再解析はライブラリ更新時のみで、毎ビルドでは Clang Importer の
  対象 C ヘッダー（と依存ハッシュ）だけを扱う。
- 共有ライブラリ: `export fn` は codegen で `define dllexport ...` として出力し、
  `shrike build --shared` はリンクドライバに `-shared` を渡して DLL を生成する。
  ライブラリビルドでは `main` 必須チェックを免除する（`compileOne` の
  `allow_no_main`）。export/extern フラグは fnkey のシリアライズに `e{d}x{d}`
  として含まれ、関数キャッシュキーに反映される。
- コンパイル全体の結果もコンテンツアドレスでキャッシュする。キーには
  コンパイラバージョン（`COMPILER_VERSION`）を含め、コンパイラ更新時に
  古い IR が再利用されないようにする。
- `--time` で lex / parse / imports / sema / codegen / cache / total の
  マイクロ秒 breakdown を出力する。
- 常駐モード `shrike serve`: stdin から `compile <in> <out> [cache]` 行を読み、
  stdout に `ok` / `err compile-failed` を返すループ。リクエストごとに
  アリーナアロケータを生成・破棄してメモリを一定に保つ。コンパイル本体は
  `compileOne()` として CLI と共有する。診断メッセージは stderr に出す。

## 設計上のトレードオフ

- LLVM C++ API を使わず IR テキストを出力する。
  理由: ホスト環境に LLVM 開発ファイルを要求せず、ビルド環境を最小化できる。
  別バックエンド追加時は codegen を差し替え可能。
- C ヘッダー取り込みは 2 系統:
  1. 軽量スキャナ (`cppimport.zig`, 既定): 外部ツール不要で高速。
     `extern "C"`・基本型・ポインタ・`struct`/`enum`/`typedef`・配列に対応。
  2. Clang Importer (`clangimport.zig`, `--clang`): Clang の JSON AST を利用。
     実ヘッダーに近い構文（不透明ハンドル、typedef 解決、enum 明示値、quoted #include の型）を扱える。
     現状 `union`・可変長引数は
     未対応で、黙って通さず診断エラーにする。関数ポインタは opaque な `*void` コールバックとして
     降下し、Shrike は `&fn`（関数アドレスを LLVM の `@fn` 参照として出力）を C へ渡せる。
     複数段ポインタ・
     unsigned int/long/long long・long long・short/unsigned short・double は対応済み（Windows LLP64 前提）。
     キャッシュは依存ファイル（対象ヘッダーと loc.file に現れた全ファイル）の
     SHA-256 を記録し、読み込み時に再検証して依存変更を検出する。
     `zig cc` は `-Xclang -ast-dump=json` 時に終了コード非 0 を返すことがあるため、
     stdout が JSON として解釈できれば成功とみなす。
  `--cpp` で C++ モード（`-x c++`）に切り替え、`NamespaceDecl` を再帰し、
  `CXXRecordDecl` を opaque struct、public `CXXMethodDecl` を `ClassName_method(self: *ClassName, ...)`
  として取り込む（private/テンプレート/implicit はスキップ）。
  Phase 4 の残り: MSVC ABI・COM・自動ラッパー生成・Vulkan/DX12 実ヘッダー対応。
  解析器バージョンは `shrike-cppimport-v6` / `shrike-clangimport-v8`。
- コンパイルキャッシュは単一ソース前提のファイル単位キャッシュ + 関数単位 IR
  キャッシュ。依存キーには呼び出し先シグネチャ・import ハッシュ・コンパイラ
  バージョンを含める。Phase 3 で複数モジュール・依存グラフ管理・常駐化へ拡張する。
- 論理 `&&` / `||` は短絡評価する。codegen は結果用の i1 alloca と分岐基本ブロックを
  作り、`&&` は左辺が真のときだけ右辺ブロックへ、`||` は左辺が偽のときだけ右辺ブロックへ
  分岐する。右辺ブロックは評価結果を alloca に store し、合流ブロックで load する
  （phi ではなく alloca/store/load で値を受け渡す）。ネストしてもラベルは関数内で
  一意なので、内側の分岐ブロックはすべて閉じてから外側が続く。
- 字句解析・構文解析はシングルスレッドのシンプルな実装。
- メモリはアリーナアロケータで一括管理し、フェーズ1では解放を省略している。

## 既知の制限 (Phase 1)

- if/else で return が先行する場合の後続文は無視される簡易実装。
- C インポートは C ABI の基本型宣言（short/ushort を含む）+ 複数段ポインタ + `struct`/`enum`/`typedef` +
  配列 + `double`/`uint`/`uint64`/`int64` + opaque コールバック（関数ポインタ → `*void`）のみ。
  クラス・テンプレート・COM・union・可変長配列・配列へのポインタ・Shrike 側からの間接関数呼び出しは未対応。
- 多次元配列（`[2][3]int`）と `a[i][j]` は対応済み。配列の値渡し/戻り値、
  RAII（convention-based auto-drop のみ、move/copy 未対応）は未実装（Phase 2 の残り）。
- 構造体の関数キャッシュキーには全構造体定義のシリアライズを含める
  （レイアウト変更時に呼び出し側の IR も無効化するため）。
- 複数ファイルのモジュール化・ディスク上の永続モジュールは未着手（Phase 3）。
