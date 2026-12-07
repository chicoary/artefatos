include "base.dfy"

// Versão ingênua: máximo global menos mínimo global dos prefixos.
// O que se pode provar: quando ok é verdadeiro (o mínimo vem antes do máximo),
// a resposta está certa.
method MaxMenosMinGlobal(a: seq<int>) returns (d: int, lo: int, hi: int, ok: bool)
  requires |a| > 0
  ensures ok ==> IsMax(a, d, lo, hi)
{
  var p, maxP, maxI, minP, minI := 0, 0, 0, 0, 0;
  var j := 0;
  while j < |a|
    invariant 0 <= j <= |a|
    invariant p == Sum(a, 0, j)
    invariant 0 <= maxI <= j && maxP == Sum(a, 0, maxI)
    invariant 0 <= minI <= j && minP == Sum(a, 0, minI)
    invariant forall i :: 0 <= i <= j ==> minP <= Sum(a, 0, i) <= maxP
  {
    p, j := p + a[j], j + 1;
    if p > maxP { maxP, maxI := p, j; }
    if p < minP { minP, minI := p, j; }
  }
  d, lo, hi, ok := maxP - minP, minI, maxI, minI < maxI;
  if ok {
    PrefixDiff(a, minI, maxI);
    forall i, q | 0 <= i < q <= |a| ensures Sum(a, i, q) <= d { PrefixDiff(a, i, q); }
  }
}

// O que não se pode provar: a mesma especificação sem a condição.
// Para a = [5, -10] a diferença é 10, e nenhum trecho soma 10.
lemma Contraexemplo()
  ensures var a := [5, -10];
          forall i, j :: 0 <= i < j <= |a| ==> Sum(a, i, j) != 10
{
  var a := [5, -10];
  assert Sum(a, 0, 1) == 5;
  assert Sum(a, 1, 2) == -10;
  assert Sum(a, 0, 2) == -5;
}
