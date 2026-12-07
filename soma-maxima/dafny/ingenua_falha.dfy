include "base.dfy"

// Tentativa de provar a versão ingênua sem condição: o Dafny recusa.
method MaxMenosMinGlobalSemCondicao(a: seq<int>) returns (d: int, lo: int, hi: int)
  requires |a| > 0
  ensures IsMax(a, d, lo, hi)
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
  d, lo, hi := maxP - minP, minI, maxI;
}
