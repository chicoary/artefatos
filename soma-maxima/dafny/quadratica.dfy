include "base.dfy"

method Quadratica(a: seq<int>) returns (s: int, lo: int, hi: int)
  requires |a| > 0
  ensures IsMax(a, s, lo, hi)
{
  var n := |a|;
  s, lo, hi := a[0], 0, 1;
  var i := 0;
  while i < n
    invariant 0 <= i <= n
    invariant 0 <= lo < hi <= n && s == Sum(a, lo, hi)
    invariant forall p, q :: 0 <= p < i && p < q <= n ==> Sum(a, p, q) <= s
  {
    var t, j := 0, i;            // t acumula a[i..j)
    while j < n
      invariant i <= j <= n
      invariant t == Sum(a, i, j)
      invariant 0 <= lo < hi <= n && s == Sum(a, lo, hi)
      invariant forall p, q :: 0 <= p < i && p < q <= n ==> Sum(a, p, q) <= s
      invariant forall q :: i < q <= j ==> Sum(a, i, q) <= s
    {
      t, j := t + a[j], j + 1;
      if t > s { s, lo, hi := t, i, j; }
    }
    i := i + 1;
  }
}
