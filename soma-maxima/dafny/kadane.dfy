include "base.dfy"

method Kadane(a: seq<int>) returns (s: int, lo: int, hi: int)
  requires |a| > 0
  ensures IsMax(a, s, lo, hi)
{
  var cur, cs := a[0], 0;
  s, lo, hi := a[0], 0, 1;
  var k := 1;
  while k < |a|
    invariant 1 <= k <= |a|
    // cur é a melhor soma de um trecho que termina em k
    invariant 0 <= cs < k && cur == Sum(a, cs, k)
    invariant forall p :: 0 <= p < k ==> Sum(a, p, k) <= cur
    // s é a melhor soma entre todos os trechos dentro de a[0..k)
    invariant 0 <= lo < hi <= k && s == Sum(a, lo, hi)
    invariant forall p, q :: 0 <= p < q <= k ==> Sum(a, p, q) <= s
  {
    if cur < 0 { cur, cs := a[k], k; } else { cur := cur + a[k]; }
    k := k + 1;
    if cur > s { s, lo, hi := cur, cs, k; }
  }
}
