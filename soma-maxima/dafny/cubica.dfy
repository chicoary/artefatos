include "base.dfy"

method Cubica(a: seq<int>) returns (s: int, lo: int, hi: int)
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
    var j := i + 1;
    while j <= n
      invariant i + 1 <= j <= n + 1
      invariant 0 <= lo < hi <= n && s == Sum(a, lo, hi)
      invariant forall p, q :: 0 <= p < i && p < q <= n ==> Sum(a, p, q) <= s
      invariant forall q :: i < q < j ==> Sum(a, i, q) <= s
    {
      var t, k := 0, i;          // soma a[i..j) do zero
      while k < j
        invariant i <= k <= j
        invariant t == Sum(a, i, k)
      {
        t, k := t + a[k], k + 1;
      }
      if t > s { s, lo, hi := t, i, j; }
      j := j + 1;
    }
    i := i + 1;
  }
}
