// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_coded_delivery {
  pure val two = 0.to(3)
  pure val three = 0.to(7)
  pure def a(w:int): int = w % 2
  pure def b(w:int): int = (w/2) % 2
  pure def c(w:int): int = (w/4) % 2
  pure def xor(x:int,y:int): int = (x+y) % 2

  // A truth set specifies an arbitrary deterministic one-bit encoder.
  // Within a message and local observation a demanded value must be unique.
  pure def decodes(worlds:Set[int], table:Set[int], side:int->int, need:int->int): bool =
    worlds.forall(x => worlds.forall(y =>
      side.get(x)!=side.get(y) or table.contains(x)!=table.contains(y) or need.get(x)==need.get(y)))
  run pairTest = assert({
    val av = two.mapBy(a)
    val bv = two.mapBy(b)
    val none = two.mapBy(_ => 0)
    val encoders = two.powerset()
    encoders.filter(t => decodes(two,t,bv,av) and decodes(two,t,av,bv)) ==
      Set(Set(0,3),Set(1,2)) and
    encoders.forall(t => not(decodes(two,t,none,av) and decodes(two,t,av,bv))) and
    two.forall(w => xor(xor(a(w),b(w)),1-b(w))!=a(w))
  })

  run cycleTest = assert({
    val av = three.mapBy(a)
    val bv = three.mapBy(b)
    val cv = three.mapBy(c)
    // Each knows the successor, including the last who knows A.
    three.powerset().forall(t => not(decodes(three,t,bv,av) and
      decodes(three,t,cv,bv) and decodes(three,t,av,cv))) and
    three.forall(w => {
      val ac = xor(a(w),c(w))
      val bc = xor(b(w),c(w))
      xor(ac,xor(bc,b(w)))==a(w) and xor(bc,c(w))==b(w) and xor(ac,a(w))==c(w) and
      // Owning A plus both differences also reveals the third-party value B.
      xor(bc,xor(ac,a(w)))==b(w)
    })
  })

  // Follow-up to the preceding study: no receiver-side page, one early
  // bit before the choice of AB, AC or BC, one adaptive late bit.
  // A binary late symbol can distinguish at most two demanded pairs
  // per early symbol. This tests every early code, including nonlinear ones.
  run priorCutTest = assert(three.powerset().forall(table => {
    val projections = Set(three.mapBy(w => 2*a(w)+b(w)),
      three.mapBy(w => 2*a(w)+c(w)),three.mapBy(w => 2*b(w)+c(w)))
    Set(table,three.exclude(table)).exists(cell =>
      projections.exists(p => cell.map(w => p.get(w)).size()>2))
  }))

  run observerTest = assert({
    val reads = Set(three.mapBy(a),three.mapBy(b),three.mapBy(c))
    val none = three.mapBy(_ => 0)
    reads.forall(read => decodes(three,three.filter(w => read.get(w)==1),none,read)) and
    three.powerset().forall(t => reads.exists(read => not(decodes(three,t,none,read)))) and
    // A caller demanding the actual page can distinguish two equal projections.
    a(0)==a(2) and b(0)!=b(2)
  })

  // All queued sends hold their original side generation and output until
  // the matching terminal completion. Rebinding logical request 0 does not
  // release either hold or revoke reader 1's independent right.
  type Cut = { old:Set[int], pending:Set[int], visible:Set[int], receipts:Set[int],
               delivered:Set[int], commits:int }
  pure val observers = Set(0,1)
  pure val posted: Cut = { old:observers, pending:observers, visible:Set(),
                           receipts:Set(), delivered:Set(), commits:0 }
  pure def retire(s:Cut,i:int):Cut =
    if (s.pending.contains(i)) s.with("pending",s.pending.exclude(Set(i)))
      .with("visible",s.visible.union(Set(i))) else s
  pure def event(s:Cut,e:int):Cut = {
    val updated = if (e<=1) retire(s,e)
      else if (e==2) s.with("old",s.old.exclude(Set(0)))
      else s.with("receipts",s.receipts.union(Set(e-3)))
    val eligible = updated.old.intersect(updated.visible).intersect(updated.receipts).exclude(updated.delivered)
    updated.with("delivered",updated.delivered.union(eligible)).with("commits",updated.commits+eligible.size())
  }
  run custodyTest = assert({
    val events = 0.to(4)
    val ok = events.forall(x => events.forall(y => events.forall(z => events.forall(t => {
      val final = [x,y,z,t].foldl(posted,(s,e) => event(s,e))
      val seen = Set(x,y,z,t)
      final.pending == observers.exclude(seen) and
      final.delivered.subseteq(final.visible.intersect(final.receipts)) and
      final.commits==final.delivered.size() and
      final.delivered.contains(1)==(seen.contains(1) and seen.contains(4))
    }))))
    val revoked = [2,3,0,4,1].foldl(posted,(s,e) => event(s,e))
    ok and event(posted,2).pending==observers and revoked.pending==Set() and
    revoked.delivered==Set(1) and [3,0,2,0,3].foldl(posted,(s,e) => event(s,e)).commits==1
  })

  pure def hub(frames:int,coding:bool):int =
    8 + 2*3 + frames*16 + 2*2 + (if (coding) 2+2*2+2+2 else 0)
  pure def indexed(n:int,hits:int):int =
    18 + hits*hub(1,true) + (n-hits)*(2+hub(2,false))
  pure def lookup(n:int,hits:int,fee:int):int =
    fee*n + hits*(hub(1,true)-2) + (n-hits)*hub(2,false)
  run priceTest = assert(
    hub(2,false)==50 and hub(1,true)==44 and hub(2,true)==60 and
    8+2*(3+8+2)==34 and 8+2*5==18 and 8+2*1==10 and
    8+1+(3+16+2)==30 and
    indexed(12,0)==642 and indexed(12,5)==602 and indexed(12,6)==594 and
    indexed(12,12)==546 and lookup(12,5,3)==596 and lookup(12,6,3)==588 and
    0.to(12).forall(h => indexed(12,h)<=642 and ((indexed(12,h)<12*50)==(h>=6)) and
      lookup(12,h,3)<indexed(12,h) and ((lookup(12,h,3)<12*50)==(h>=5))))

  pure def later(x:int,y:int):int = if (x>y) x else y
  pure def deadlines(first:int,second:int,join:int): List[int] =
    [first+3+1,later(second,first+3)+3+1,later(join,later(first,second))+1+3+1+1]
  run timeTest = assert(deadlines(1,1,1)==[5,8,7] and
    deadlines(1,4,4)==[5,8,10] and deadlines(1,1,4)==[5,8,10])
}
