// Espelho, em Dafny, do esboço em Pharo for Dafny: índices a partir de 1,
// trechos fechados [i..j], um único valor de retorno.
function SumOf(a: seq<int>, i: int, j: int): int
  requires 1 <= i && i <= j + 1 && j <= |a|
  decreases j - i + 1
{
  if j < i then 0 else SumOf(a, i, j - 1) + a[j - 1]
}

method MaxSubarrayKadane(a: seq<int>) returns (result: int)
  requires |a| > 0
  ensures exists i, j :: 1 <= i <= j <= |a| && result == SumOf(a, i, j)
  ensures forall i, j :: 1 <= i <= j <= |a| ==> SumOf(a, i, j) <= result
{
  var cur, cs, lo, hi, k := a[0], 1, 1, 1, 1;
  result := a[0];
  while k < |a|
    invariant 1 <= k <= |a|
    invariant 1 <= cs <= k && cur == SumOf(a, cs, k)
    invariant forall p :: 1 <= p <= k ==> SumOf(a, p, k) <= cur
    invariant 1 <= lo <= hi <= k && result == SumOf(a, lo, hi)
    invariant forall p, q :: 1 <= p <= q <= k ==> SumOf(a, p, q) <= result
    decreases |a| - k
  {
    k := k + 1;
    if cur < 0 { cur, cs := a[k - 1], k; } else { cur := cur + a[k - 1]; }
    if cur > result { result, lo, hi := cur, cs, k; }
  }
}
