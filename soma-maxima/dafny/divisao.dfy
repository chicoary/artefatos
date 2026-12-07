include "base.dfy"

method DivisaoConquista(a: seq<int>, l: int, r: int) returns (s: int, lo: int, hi: int)
  requires 0 <= l < r <= |a|
  ensures l <= lo < hi <= r && s == Sum(a, lo, hi)
  ensures forall i, j :: l <= i < j <= r ==> Sum(a, i, j) <= s
  decreases r - l
{
  if r - l == 1 { return a[l], l, r; }
  var m := (l + r) / 2;
  var s1, l1, h1 := DivisaoConquista(a, l, m);
  var s2, l2, h2 := DivisaoConquista(a, m, r);

  // melhor trecho que termina no meio: a[la..m)
  var t, k := a[m - 1], m - 1;
  var ls, la := t, k;
  while k > l
    invariant l <= k <= m - 1
    invariant t == Sum(a, k, m)
    invariant l <= la < m && ls == Sum(a, la, m)
    invariant forall p :: k <= p < m ==> Sum(a, p, m) <= ls
  {
    k := k - 1;
    SumSplit(a, k, k + 1, m);
    t := t + a[k];
    if t > ls { ls, la := t, k; }
  }

  // melhor trecho que começa no meio: a[m..rb)
  var u, q := a[m], m + 1;
  var rs, rb := u, q;
  while q < r
    invariant m + 1 <= q <= r
    invariant u == Sum(a, m, q)
    invariant m < rb <= r && rs == Sum(a, m, rb)
    invariant forall p :: m < p <= q ==> Sum(a, m, p) <= rs
  {
    u, q := u + a[q], q + 1;
    if u > rs { rs, rb := u, q; }
  }

  SumSplit(a, la, m, rb);
  s, lo, hi := s1, l1, h1;
  if s2 > s { s, lo, hi := s2, l2, h2; }
  if ls + rs > s { s, lo, hi := ls + rs, la, rb; }

  // um trecho qualquer está à esquerda, à direita ou cruza o meio
  forall i, j | l <= i < j <= r ensures Sum(a, i, j) <= s {
    if i < m < j { SumSplit(a, i, m, j); }
  }
}

method MaxDC(a: seq<int>) returns (s: int, lo: int, hi: int)
  requires |a| > 0
  ensures IsMax(a, s, lo, hi)
{
  s, lo, hi := DivisaoConquista(a, 0, |a|);
}
