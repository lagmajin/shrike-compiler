# LANGUAGE_SPEC (Phase 1)

## 基本構文

```
program    := (fndef | importStmt)*
importStmt := "import" STRING ";"
fndef      := ["extern"] "fn" IDENT "(" [param ("," param)*] ")" ["->" typ] block
externDecl := "extern" "fn" IDENT "(" [param ("," param)*] ")" ["->" typ] ";"
param      := IDENT ":" typ
typ        := ["*"] ("int" | "float" | "bool" | "char" | "void")
block      := "{" stmt* "}"
stmt       := letStmt | assignStmt | ifStmt | whileStmt | returnStmt | exprStmt
letStmt    := "let" IDENT "=" expr ";"
assignStmt := (IDENT | "*" unary) "=" expr ";"
ifStmt     := "if" "(" expr ")" block ["else" block]
whileStmt  := "while" "(" expr ")" block
returnStmt := "return" [expr] ";"
exprStmt   := expr ";"
expr       := logicalOr
logicalOr  := logicalAnd ("||" logicalAnd)*
logicalAnd := comparison ("&&" comparison)*
comparison := additive (("=="|"!="|"<"|"<="|">"|">=") additive)*
additive   := multiplicative (("+"|"-") multiplicative)*
multiplicative := unary (("*"|"/"|"%") unary)*
unary      := "-" unary | "!" unary | "&" unary | "*" unary | postfix
postfix    := primary ("(" [expr ("," expr)*] ")")?
primary    := INT | FLOAT | BOOL | CHAR | IDENT | "(" expr ")"
```

## 型

| 型 | 意味 |
|---|---|
| int | 32ビット符号付き整数 |
| float | 32ビット浮動小数点 |
| bool | 論理値 |
| char | 8ビット符号なし整数 |
| void | 値なし戻り値 |

## 型規則

- リテラル `1`, `1.5`, `true`, `'a'` の型はそれぞれ int, float, bool, char。
- `+ - * / %`: 同型同士のみ可。int 同士なら int、float 同士なら float。
  `/` と `%` は int 同士の場合のみ int のまま（int 除算 / 剰余）、float 同士なら float。
- 比較演算子（`== != < <= > >=`）: 同型（int/int, float/float, bool/bool のうち
  `==`/`!=` のみ bool 同士可）のとき bool を返す。
- 単項 `-`: int または float に対して可。結果は元の型。
- 単項 `!`: bool に対して可。結果は bool。
- 代入 `x = e;`: x は宣言済みで、`e` の型は x の型と一致しなければならない。
- `if` / `while` の条件式は bool 型でなければならない。
- `return e;`: e の型は関数の戻り値型と一致しなければならない。
  void 関数では `return;` のみ可。
- 関数呼び出し: 引数の個数と各引数の型が一致しなければならない。
- `print(e)`: 引数は int / float / bool のいずれか（1引数のみ）。
- ポインタ型: 単一レベルのみ（`*int`, `*float`, `*bool`, `*char`, `*void`）。
- `&x`: 変数 `x` のアドレスをとり `*T` を返す（`&` の対象は変数のみ）。
- `*p`: `p` は `*T` でなければならず、`T` を返す。`*void` のデリファレンスは禁止。
- `*p = e;`: `p` は `*T`、`e` の型は `T` と一致しなければならない。
- ポインタの `==` / `!=` は同型同士で可（大小比較は不可）。ポインタ演算は未対応。
- 複数レベルのポインタ（`**int`）は診断エラー。

## エラー

- 未定義変数、再定義、型不一致、引数数/型不一致、未知の関数、
  void 関数への値返し、int 関数への return なし（検出時はエラー）など。

## 外部 C 関数（隔離された C/C++ 依存）

`import "header.h";` で C ヘッダーを取り込むと、コンパイラがヘッダーを
隔離解析して `extern fn` バインディングを生成し、プログラムに自動で
取り込む（`header.h` はソースファイルからの相対パス）。

`extern fn` 宣言は外部 C ABI の関数を宣言する（本体なし）。
`shrike import <header.h>` でバインディングファイルだけを生成することもできる。

- C の `int` / `float` / `char` / `void` と、その単一レベルポインタ（`int*` → `*int`、
  `const` 修飾子は無視）に対応（プロトタイプ段階）。ポインタ戻り値も対応。
- 参照 / 複数レベルポインタ / 構造体 / `double` などは未対応で、ミスコンパイルせず
  診断エラーで失敗する。
- ヘッダー解析結果は「コンパイラバージョン + ヘッダー内容」の SHA-256 を
  キーに `.shrike-cache/` へキャッシュされ、変更がなければ再解析を省略する。
- コンパイル結果（IR）も「コンパイラバージョン + ソース + 取り込んだ
  ヘッダーのハッシュ」をキーにキャッシュする（`.shrike-cache/cc-<hash>.ll`）。
  `--time` でフェーズ別の所要時間を stderr に出力する。

## 論理演算

- `&&` / `||` は bool オペランドを要求し bool を返す。
  Phase 1 では短絡評価せず両辺を評価する（副作用は print のみ）。
- 優先順位: `!` > 算術 > 比較 > `&&` > `||`。

## 出力

コンパイラは入力 `.sk` ファイルを LLVM IR テキスト (`.ll`) に変換する。
`print` は `printf` にマッピングされる。
