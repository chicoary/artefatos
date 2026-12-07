// Soma de a[i..j), definida a partir da direita.
function Sum(a: seq<int>, i: int, j: int): int
  requires 0 <= i <= j <= |a|
  decreases j - i
{
  if i == j then 0 else Sum(a, i, j - 1) + a[j - 1]
}

// Somar dois trechos vizinhos dá a soma do trecho todo.
lemma SumSplit(a: seq<int>, i: int, m: int, j: int)
  requires 0 <= i <= m <= j <= |a|
  ensures Sum(a, i, j) == Sum(a, i, m) + Sum(a, m, j)
  decreases j - m
{
  if m < j { SumSplit(a, i, m, j - 1); }
}

// A soma de um trecho é a diferença de dois prefixos.
lemma PrefixDiff(a: seq<int>, i: int, j: int)
  requires 0 <= i <= j <= |a|
  ensures Sum(a, i, j) == Sum(a, 0, j) - Sum(a, 0, i)
{
  SumSplit(a, 0, i, j);
}

// Especificação: [lo, hi) é um trecho não vazio com soma s, e nenhum trecho soma mais.
ghost predicate IsMax(a: seq<int>, s: int, lo: int, hi: int)
{
  0 <= lo < hi <= |a| && s == Sum(a, lo, hi) &&
  forall i, j :: 0 <= i < j <= |a| ==> Sum(a, i, j) <= s
}

ghost predicate IsMin(a: seq<int>, s: int, lo: int, hi: int)
{
  0 <= lo < hi <= |a| && s == Sum(a, lo, hi) &&
  forall i, j :: 0 <= i < j <= |a| ==> Sum(a, i, j) >= s
}
