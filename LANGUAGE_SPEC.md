# LANGUAGE_SPEC (Phase 1)

## 基本構文

```
program    := fndef*
fndef      := "fn" IDENT "(" [param ("," param)*] ")" block
param      := IDENT ":" typ
typ        := "int" | "float" | "bool" | "char" | "void"
block      := "{" stmt* "}"
stmt       := letStmt | assignStmt | ifStmt | whileStmt | returnStmt | exprStmt
letStmt    := "let" IDENT "=" expr ";"
assignStmt := IDENT "=" expr ";"
ifStmt     := "if" "(" expr ")" block ["else" block]
whileStmt  := "while" "(" expr ")" block
returnStmt := "return" [expr] ";"
exprStmt   := expr ";"
expr       := unary (("+"|"-"|"*"|"/"|"%"|"=="|"!="|"<"|"<="|">"|">=") unary)*
unary      := "-" unary | "!" unary | postfix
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

## エラー

- 未定義変数、再定義、型不一致、引数数/型不一致、未知の関数、
  void 関数への値返し、int 関数への return なし（検出時はエラー）など。

## 出力

コンパイラは入力 `.ac` ファイルを LLVM IR テキスト (`.ll`) に変換する。
`print` は `printf` にマッピングされる。
