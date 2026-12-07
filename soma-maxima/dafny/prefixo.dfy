include "base.dfy"

method PrefixoMinimo(a: seq<int>) returns (s: int, lo: int, hi: int)
  requires |a| > 0
  ensures IsMax(a, s, lo, hi)
{
  var p, minP, minI := 0, 0, 0;
  s, lo, hi := a[0], 0, 1;
  var j := 0;
  while j < |a|
    invariant 0 <= j <= |a|
    invariant p == Sum(a, 0, j)
    // minP é o menor prefixo até aqui
    invariant 0 <= minI <= j && minP == Sum(a, 0, minI)
    invariant forall i :: 0 <= i <= j ==> minP <= Sum(a, 0, i)
    invariant 0 <= lo < hi <= |a| && s == Sum(a, lo, hi)
    invariant forall i, q :: 0 <= i < q <= j ==> Sum(a, i, q) <= s
  {
    p, j := p + a[j], j + 1;
    PrefixDiff(a, minI, j);
    if p - minP > s { s, lo, hi := p - minP, minI, j; }
    // todo trecho que termina em j soma no máximo p − minP
    forall i | 0 <= i < j ensures Sum(a, i, j) <= s { PrefixDiff(a, i, j); }
    if p < minP { minP, minI := p, j; }
  }
}
