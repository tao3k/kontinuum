// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_lookahead {
  pure val universe=0.to(5)
  pure val left=Set(0,1,2,3)
  pure val right=Set(0,1,4,5)
  pure def legal(early:Set[int],a:Set[int],b:Set[int],before:int,after:int):bool =
    early.subseteq(a) and early.subseteq(b) and early.size()<=before and
    a.exclude(early).size()<=after and b.exclude(early).size()<=after
  run deadlineTest = assert(0.to(4).forall(x => 0.to(4).forall(y => {
    val i=left.intersect(right).size()
    universe.powerset().exists(e => legal(e,left,right,x,y))==((if (x<i) x else i)+y>=4)
  })))
  run skipAndVersionTest = assert(legal(Set(0,1),left,right,2,2) and
    left.union(right).size()==6 and left.size()==4 and
    universe.powerset().forall(e => not(legal(e,left,Set(),2,2))) and
    // Same two logical offsets at different epochs get different physical keys.
    left.intersect(Set(6,7,4,5))==Set() and not(legal(Set(0,1),left,Set(6,7,4,5),2,2)))
  pure def reduceOrder(rows:List[int]):int = rows.foldl(0,(a,b) => a*7+b)
  run bindingTest = assert(reduceOrder([1,2,3])!=reduceOrder([3,2,1]) and
    reduceOrder([1,2,3])!=reduceOrder([1,3]) and
    Set(1,2,3)==Set(3,2,1))
}
