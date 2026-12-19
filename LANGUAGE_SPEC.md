# LANGUAGE_SPEC (Phase 1)

## 基本構文

```
program    := (fndef | importStmt | structDecl | enumDecl)*
importStmt := "import" STRING ";"
structDecl := "struct" IDENT "{" (field ";")* "}" [";"]
field      := IDENT ":" typ
enumDecl   := "enum" IDENT "{" [enumerator ("," enumerator)* [","]] "}" [";"]
enumerator := IDENT ["=" ["-"] INT]
fndef      := ("extern" | "export")* "fn" IDENT "(" [param ("," param)*] ")" ["->" typ] block
externDecl := "extern" "fn" IDENT "(" [param ("," param)*] ")" ["->" typ] ";"
param      := IDENT ":" typ
typ        := ["*"...] ("int" | "uint" | "int64" | "uint64" | "float" | "double" | "bool" | "char" | "void") | "[" INT "]" typ   (ポインタは最大7段)
block      := "{" stmt* "}"
stmt       := letStmt | assignStmt | ifStmt | whileStmt | forStmt | returnStmt | breakStmt | continueStmt | exprStmt
letStmt    := "let" IDENT [":" typ] "=" expr ";"
assignStmt := (IDENT | "*" unary | postfix) "=" expr ";"
ifStmt     := "if" "(" expr ")" block ["else" block]
whileStmt  := "while" "(" expr ")" block
forStmt    := "for" "(" (letStmt | assignStmt | exprStmt | ";") ";" expr? ";" (assignStmt | expr)? ")" block
returnStmt := "return" [expr] ";"
breakStmt  := "break" ";"
continueStmt := "continue" ";"
exprStmt   := expr ";"
expr       := logicalOr
logicalOr  := logicalAnd ("||" logicalAnd)*
logicalAnd := bitOr ("&&" bitOr)*
bitOr      := bitXor ("|" bitXor)*
bitXor     := bitAnd ("^" bitAnd)*
bitAnd     := comparison ("&" comparison)*
comparison := shift (("=="|"!="|"<"|"<="|">"|">=") shift)*
shift      := additive (("<<"|">>") additive)*
additive   := multiplicative (("+"|"-") multiplicative)*
multiplicative := unary (("*"|"/"|"%") unary)*
unary      := "-" unary | "!" unary | "~" unary | "&" unary | "*" unary | "(" castTyp ")" unary | postfix
castTyp    := ["*"...] ("int"|"uint"|"int64"|"uint64"|"float"|"double"|"bool"|"char"|"void")
postfix    := primary ("(" [expr ("," expr)*] ")" | "." IDENT | "[" expr "]")*
primary    := INT | FLOAT | DOUBLE | BOOL | CHAR | STRING | "null" | IDENT | IDENT "{" [IDENT ":" expr ("," IDENT ":" expr)*] "}" | "[" [expr ("," expr)*] "]" | "(" expr ")"
```

## 型

| 型 | 意味 |
|---|---|
| int | 32ビット符号付き整数 |
| uint | 32ビット符号なし整数 |
| short | 16ビット符号付き整数 |
| ushort | 16ビット符号なし整数 |
| int64 | 64ビット符号付き整数 |
| uint64 | 64ビット符号なし整数 |
| float | 32ビット浮動小数点 |
| double | 64ビット浮動小数点（リテラルは `1.5d` のように `d`/`D` 接尾辞） |
| bool | 論理値 |
| char | 8ビット符号なし整数 |
| void | 値なし戻り値 |

## 型規則

- リテラル `1`, `1.5`, `1.5d`, `true`, `'a'` の型はそれぞれ int, float, double, bool, char。
- 文字列リテラル `"abc"` は NUL 終端の `*char`（読み取り専用グローバル定数）。
  エスケープは `\n` `\t` `\r` `\0` `\\` `\'` `\"` に対応。`print(s)` は `*char` を受け付け
  文字列を 1 行で出力する。文字列の連結や添字読み取り用の専用型は未対応（`*s` で先頭文字、
  添字は C 側関数に渡して行う）。
- `+ - * / %`: 同型同士のみ可。int/uint は i32、int64/uint64 は i64、float/double は浮動小数点。
  `/` と `%` は符号なし型では `udiv`/`urem`、符号付き型では `sdiv`/`srem`。
- ビット演算 `& | ^`: 同型の整数（int/uint/int64/uint64）同士。結果は同じ型。
  `<<` / `>>`: 両オペランドは同じ整数型。`>>` は符号なしなら論理右シフト、符号付きなら算術右シフト。
  単項 `~`: 整数型のビット反転。優先順位は C に合わせ、比較の下・`&&` の上に
  `&` < `^` < `|` を配置（`+ -` > `<< >>` > 比較 > `&` > `^` > `|` > `&&` > `||`）。
- 整数リテラルは、他方のオペランド・型注釈・引数・戻り値・フィールドの整数型へ暗黙に適合する
  （例: `let a: uint = 4000000000;`, `flags & 4`, `one_u64 << 40`）。
  変数同士の暗黙変換は行わない（型が一致しなければ診断エラー）。
- 比較演算子（`== != < <= > >=`）: 同型同士。符号なし整数は符号なし比較（ult 等）、
  符号付きは符号付き比較（slt 等）。bool は `==`/`!=` のみ。
- 単項 `-`: 整数型（int/uint/int64/uint64）/ float / double に対して可。結果は元の型。
- 明示的キャスト `(T)expr`: キャスト先 T に書けるのはプリミティブ型（int/uint/short/ushort/int64/uint64/float/double/char）
  とそのポインタ（`*void` など、最大 7 段）。ポインタ型のキャスト先では構造体名も書ける
  （例: `(*Point)p`、値型 `(Point)p` は曖昧性のため不可）。
  許可される変換: 数値/char 相互（符号拡張・ゼロ拡張・切り詰め・int↔浮動小数点・float↔double）、
  任意のポインタ↔ポインタ（`*void` 経由を含む）、ポインタ↔整数（int/uint/int64/uint64）、
  `null` → ポインタ。bool・構造体・配列のキャストは診断エラー。
- 単項 `~`: 整数型に対して可。ビット反転、結果は元の型。
- 単項 `!`: bool に対して可。結果は bool。
- 代入 `x = e;`: x は宣言済みで、`e` の型は x の型と一致しなければならない。
- `if` / `while` の条件式は bool 型でなければならない。
- `while` の条件式は bool 型。`break;` は最も内側の while/for を抜け、`continue;` は
  while では条件判定へ、for では step 式の実行へ戻る。ループ外での `break` / `continue` は診断エラー。
- `for (init; cond; step) body` は `init`（let/代入/式、空可）→ `cond`（空なら常真）→ body →
  `step`（代入/式、空可）の順に実行する。`continue` は step を経てから cond へ戻る。
- `return e;`: e の型は関数の戻り値型と一致しなければならない。
  void 関数では `return;` のみ可。
- 関数呼び出し: 引数の個数と各引数の型が一致しなければならない。
- `print(e)`: 引数は整数型（int/uint/int64/uint64）/ float / double / bool / `*char` のいずれか（1引数のみ）。
- ポインタ型: `T` へのポインタを `*T`、そのポインタを `**T` と複数段書ける（最大 7 段）。
  LLVM IR ではすべて opaque `ptr`。ポインタの `&`/`*`/`==`/`!=`/`null` 比較/代入が可能。
- `&x`: 変数 `x` のアドレスをとり `*T` を返す（`&` の対象は変数・フィールド・添字・`*p` のみ）。
  配列への `&`（`*[4]int`）は未対応。
- `*p`: `p` は `*T` でなければならず、`T` を返す。`*void` のデリファレンスは禁止
  （`**void` のデリファレンスで `*void` を得るのは可）。
- `*p = e;`: `p` は `*T`、`e` の型は `T` と一致しなければならない。`**pp = e;` も同様。
- ポインタの `==` / `!=` は同型同士で可（大小比較は不可）。`p + n` / `p - n` / `n + p` の
  ポインタ加減算は可能で、結果は同じポインタ型（GEP が要素型のサイズでスケール）。
  ポインタ同士の減算 `p - q` と、ポインタの乗除算は未対応（診断エラー）。
- `p[i]` は `*(p + i)` と等価で、ポインタ（`*void` を除く）への添字アクセスが可能。
  `&p[i]` で要素ポインタを得られる。
- ポインタは単項 `-`・`print` の対象にはできない（加減算・比較・代入・デリファレンスは可）。
- 複数段ポインタのフィールド自動デリファレンスは 1 段のみ（`*Struct` の `p.x` は可、`**Struct` は不可）。
- `struct Name { field: type; ... }` で構造体を宣言する。型として `Name`、ポインタとして `*Name` を使える。
- 構造体リテラル `Name { field: expr, ... }` は全フィールドを過不足なく指定しなければならない。
- `p.x`: ベースが `Name` のときはフィールド値を読み、`*Name` のときは自動デリファレンスしてフィールドを読む。
  ベースが構造体でない場合は診断エラー。未知のフィールドも診断エラー。
- `p.x = e;` / `q.x = e;`（`q` は `*Name`）でフィールドへ代入できる。型は一致必須。
- `&x` は変数・フィールド・`*p` のアドレスをとれる（例: `&r.origin` で `*Point`）。
- 構造体の値渡し・値返しは可。構造体同士の比較（`==`/`!=`）は不可。
- 自分自身を値メンバに持つ再帰的構造体は診断エラー（ポインタメンバでの自己参照も未対応）。
- `enum Name { A, B = 5, C }` で列挙型を宣言する。値は 0 から自動採番、`= <int>` で
  明示指定（負値可）する。`Name.A` でアクセスし、型は `int`（C enum と同じ ABI）。
  未知の enumerator は診断エラー。`Name` 自体を変数型として使うことはできない。
- `[N]T` は長さ N（正の整数）の固定長配列型。要素型 T はプリミティブ・ポインタ・構造体・配列。
  多次元配列 `[2][3]int` と `a[i][j]` に対応する。配列へのポインタ（`*[4]int`）、
  配列の値渡し/戻り値は診断エラー。
- `[e0, e1, ...]` は配列リテラル。全要素の型が一致しなければならない。空配列リテラルは不可。
- `a[i]`: `a` は配列型、`i` は int。要素型を返す。非配列への添字付けは診断エラー。
- `a[i] = e`: 要素型と e の型が一致必須。`&a[i]` で要素ポインタ（`*T`）を得られる。
- 配列同士の比較（`==`/`!=`）は不可。
- `let x: T = e;` の型注釈は任意。注釈がある場合 `e` の型は `T` と代入互換でなければならない
  （`null` は任意のポインタ型へ代入可）。
- `null` はポインタのヌル値。ポインタ型との `==` / `!=` 比較、ポインタ型への代入・
  引数渡し・構造体フィールド初期化・return に使える。`null` のデリファレンスや
  添字付けは不可。

## エラー

- 未定義変数、再定義、型不一致、引数数/型不一致、未知の関数、
  void 関数への値返し、int 関数への return なし（検出時はエラー）など。

## 外部 C 関数（隔離された C/C++ 依存）

`import "header.h";` で C ヘッダーを取り込むと、コンパイラがヘッダーを
隔離解析して `extern fn` バインディングを生成し、プログラムに自動で
取り込む。`header.h` はソースファイルからの相対パスを優先し、
見つからなければ `-I`/`--include` で指定したディレクトリを順に探索する。
`--clang <zig-or-clang>` を指定すると、軽量スキャナの代わりに Clang の
JSON AST を使って解析する（不透明ハンドル `typedef struct X_T* X;` 等に対応）。
`--cpp` を付けると Clang を C++ モードで動かし、`class` 名と public メソッドを
`struct ClassName {}` + `extern fn ClassName_method(self: *ClassName, ...) -> ret`
として取り込める（private メンバ・テンプレートはスキップ）。

`extern fn` 宣言は外部 C ABI の関数を宣言する（本体なし）。
`shrike import <header.h> [-I dir]...` でバインディングファイルだけを生成することもできる。
`shrike build <input.sk> [-I dir]... [-L dir]... [-l lib]...` は IR 生成から
リンクまで行い、`-L`/`-l` をリンクドライバへ渡す（vcpkg の
`installed/x64-windows/{include,lib}` をそのまま指定できる）。
C++ API のみのライブラリは C++ 側の薄い `extern "C"` ブリッジ（C ヘッダー +
静的ライブラリ）を介して利用し、Shrike はその C ヘッダーだけを `import` する。

Shrike モジュール: `import "lib.sk";` で別の `.sk` モジュールの関数シグネチャを
`extern` 宣言として取り込む。`shrike build` は依存 `.sk` を自動収集して
コンパイル・リンクする（ライブラリ/モジュール分割の基礎）。

共有ライブラリ: 定義側の関数に `export fn` と付けると Windows では `dllexport`
として出力される。`shrike build <lib.sk> --shared -o <name>.dll` は `main` の
無い入力でも DLL としてリンクする。利用側は `extern fn` でシグネチャを宣言し、
`shrike build ... -L <dir> -l <name>` で DLL（またはインポートライブラリ）を
リンクする。実行時は DLL を実行ファイルと同じディレクトリか `PATH` に置く。

RAII: `drop_T(p: *T)` convention で scope-based auto-drop。ブロック終了時に
非 escaped なローカルを drop する。move/copy 未対応、早期 return/break/continue は leak。

- C の `int` / `float` / `char` / `void` と、その単一レベルポインタ（`int*` → `*int`、
  `const` 修飾子は無視）に対応（プロトタイプ段階）。ポインタ戻り値も対応。
- `struct Name { ... }` と `typedef struct [Name] { ... } Alias;` を取り込み、
  `struct Name*` / `Name*` 引数を `*Name` に変換する。基本型やポインタの
  `typedef`（例: `typedef int FmInt;`, `typedef struct Vec* VecPtr;`）も解決する。
- `enum Name { ... }` と `typedef enum [Name] { ... } Alias;` を取り込み、Shrike の
  `enum` 宣言として出力する。enum 型を使う引数/戻り値は `int` として扱う
  （`= 5` や `= -1` の整数値に対応、式による値指定は未対応）。
- 構造体フィールドの配列（`int v[4];` → `v: [4]int;`）と、配列引数
  （`int v[4]` → ポインタ `*int` に減衰）に対応する。
- Clang Importer では基本型（int/float/double/char/void）、ポインタ、struct、enum、
  typedef（基本型・ポインタ・構造体・enum）、配列フィールド、不透明ハンドル、
  関数宣言、`#include` 経由の型定義に対応する。typedef 名は解決済みの型に展開され、
  不透明ハンドルは `struct X_T {}` + `*X_T` として参照する。
- Clang Importer の整数型対応: `unsigned int`/`unsigned long` → `uint`、
  `unsigned long long`/`unsigned __int64` → `uint64`、`long long`/`__int64` → `int64`、
  `long` → `int`（Windows LLP64 前提）、`unsigned char`/`signed char` → `char`、
  `short`/`signed short` → `short`、`unsigned short` → `ushort`（いずれも i16）。
- 参照 / 配列へのポインタ / `union` / 可変長引数などは未対応で、ミスコンパイルせず診断エラーで失敗する。
- 関数ポインタは C ABI 境界で opaque な `*void` コールバックポインタとして扱う。Shrike では
  `&関数名` で関数アドレス（`*void`）を作り、C 側のコールバック引数へ渡せる。C 側が実際の
  プロトタイプで呼び出し、Shrike 側からポインタ経由で間接呼び出しすることや、コールバックの
  シグネチャを Shrike 側で検査することは未対応。
- ポインタは複数段（`int**`、`VkHandle*` = `**VkHandle_T` 等）に対応する。
- ヘッダー解析結果は「コンパイラバージョン + ヘッダー内容 + `-I` ディレクトリ列」の
  SHA-256 をキーに `.shrike-cache/` へキャッシュされ、変更がなければ再解析を省略する。
- コンパイル結果（IR）も「コンパイラバージョン + ソース + 取り込んだ
  ヘッダーのハッシュ」をキーにキャッシュする（`.shrike-cache/cc-<hash>.ll`）。
  `--time` でフェーズ別の所要時間を stderr に出力する。

## 論理演算

- `&&` / `||` は bool オペランドを要求し bool を返す。短絡評価を行い、
  `&&` は左辺が偽なら右辺を評価せず偽、`||` は左辺が真なら右辺を評価せず真になる。
  これにより `p != null && *p == v` のような null チェック後のデリファレンスを安全に書ける。
- 優先順位: `!` > 算術 > 比較 > `&&` > `||`。

## スコープ

- `if` / `while` / `for` / `{ ... }` ブロック内で `let` を宣言できる。内側の束縛は
  外側を shadowing でき、ブロック終了後は見えなくなる（参照すると診断エラー）。
- `for (let i = ...; ...; ...)` の init 束縛はループ本体に閉じ、ループ終了後に
  外側の同名変数があればそれが復活する。
- 変数の再定義は同一ブロック内のみ診断エラー。外側と同名の宣言は shadowing として許可。
- `continue` は while では条件判定へ、for では step 式へ戻る。

## 出力

コンパイラは入力 `.sk` ファイルを LLVM IR テキスト (`.ll`) に変換する。
`print` は `printf` にマッピングされる。
