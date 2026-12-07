include "base.dfy"

method PassadaDupla(a: seq<int>) returns (s: int, lo: int, hi: int, w: int, wlo: int, whi: int, total: int)
  requires |a| > 0
  ensures IsMax(a, s, lo, hi)
  ensures IsMin(a, w, wlo, whi)
  ensures total == Sum(a, 0, |a|)
{
  var p, loP, loI, hiP, hiI := 0, 0, 0, 0, 0;
  s, lo, hi := a[0], 0, 1;
  w, wlo, whi := a[0], 0, 1;
  var j := 0;
  while j < |a|
    invariant 0 <= j <= |a|
    invariant p == Sum(a, 0, j)
    invariant 0 <= loI <= j && loP == Sum(a, 0, loI)
    invariant 0 <= hiI <= j && hiP == Sum(a, 0, hiI)
    invariant forall i :: 0 <= i <= j ==> loP <= Sum(a, 0, i) <= hiP
    invariant 0 <= lo < hi <= |a| && s == Sum(a, lo, hi)
    invariant 0 <= wlo < whi <= |a| && w == Sum(a, wlo, whi)
    invariant forall i, q :: 0 <= i < q <= j ==> w <= Sum(a, i, q) <= s
  {
    p, j := p + a[j], j + 1;
    PrefixDiff(a, loI, j);
    PrefixDiff(a, hiI, j);
    if p - loP > s { s, lo, hi := p - loP, loI, j; }
    if p - hiP < w { w, wlo, whi := p - hiP, hiI, j; }
    forall i | 0 <= i < j ensures w <= Sum(a, i, j) <= s { PrefixDiff(a, i, j); }
    if p < loP { loP, loI := p, j; }
    if p > hiP { hiP, hiI := p, j; }
  }
  total := p;
}

// Trecho circular: a[i..n) seguido de a[0..j), com j < i (sem sobreposição).
// Se j == 0 ou i == n, é um trecho linear comum.
ghost predicate IsMaxCirc(a: seq<int>, c: int)
{
  (exists i, j :: 0 <= i < j <= |a| && c == Sum(a, i, j)) || 
  (exists i, j :: 0 <= j < i <= |a| && j + (|a| - i) >= 1 && c == Sum(a, i, |a|) + Sum(a, 0, j))
}

ghost predicate CircBound(a: seq<int>, c: int)
{
  (forall i, j :: 0 <= i < j <= |a| ==> Sum(a, i, j) <= c) &&
  (forall i, j :: 0 <= j < i <= |a| && j + (|a| - i) >= 1 ==> Sum(a, i, |a|) + Sum(a, 0, j) <= c)
}

method MaximoCircular(a: seq<int>) returns (c: int)
  requires |a| > 0
  ensures IsMaxCirc(a, c) && CircBound(a, c)
{
  var s, lo, hi, w, wlo, whi, total := PassadaDupla(a);
  var n := |a|;
  // toda volta é o total menos um trecho do meio
  forall i, j | 0 <= j < i <= n
    ensures Sum(a, i, n) + Sum(a, 0, j) == total - Sum(a, j, i)
  { SumSplit(a, 0, j, i); SumSplit(a, 0, i, n); }
  if wlo == 0 && whi == n {
    // o mínimo é a sequência inteira: todo prefixo e todo sufixo somam <= 0
    forall i, j | 0 <= j < i <= n && j + (n - i) >= 1
      ensures Sum(a, i, n) + Sum(a, 0, j) <= s
    {
      if j >= 1 { SumSplit(a, 0, j, n); }
      if i < n  { SumSplit(a, 0, i, n); }
      if j >= 1 && i < n {
        assert Sum(a, 0, j) <= 0 && Sum(a, i, n) <= 0;
      } else if j >= 1 {
        assert Sum(a, i, n) == 0;
      } else {
        assert Sum(a, 0, j) == 0;
      }
    }
    c := s;
  } else {
    var cw := total - w;
    assert cw == Sum(a, whi, n) + Sum(a, 0, wlo);
    if cw > s { c := cw; } else { c := s; }
  }
}
