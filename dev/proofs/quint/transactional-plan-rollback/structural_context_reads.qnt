// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structural_context_reads {
  type Owner = { waiting:bool, linked:bool, exported:bool, rank:int, signature:int, body:int }
  type World = int -> Owner
  type Answer = List[(int,int)]
  pure val owners = [0,1,2]
  pure val queries = Set(0,1,2,3)
  pure val ranks = [0,1,2]
  pure val sourceKeys = 0.to(15)
  // 0 = Org WAIT by scope; 1 = GQL edge from skill to a visible document;
  // 2/3 = ASP public signature/body projections. Input is already scoped.
  pure def member(q:int,o:Owner):bool =
    if (q==0) o.waiting else if (q==1) o.linked else o.exported
  pure def fieldKey(q:int,id:int):int = 4+2*id+(if (q==2) 0 else 1)
  pure def data(q:int,o:Owner):int = if (q==2) o.signature else o.body
  pure def ordered(w:World,q:int):List[int] = ranks.foldl([], (acc,r) =>
    owners.foldl(acc,(xs,i) => if (w.get(i).rank==r and member(q,w.get(i))) xs.append(i) else xs))
  pure def answer(w:World,q:int):Answer =
    ordered(w,q).foldl([], (xs,i) => xs.append((i,data(q,w.get(i)))))
  pure def reads(w:World,q:int):Set[int] =
    ordered(w,q).foldl(Set(q),(s,i) => s.union(Set(fieldKey(q,i))))
  pure def index(w:World):int -> Set[int] = sourceKeys.mapBy(k => queries.filter(q => reads(w,q).contains(k)))

  // Journal producer visits the edited owner. Membership changes in either
  // direction and ordering changes inside a predicate revise its bucket.
  pure def writes(i:int,a:Owner,b:Owner):Set[int] =
    queries.filter(q => member(q,a)!=member(q,b) or (member(q,a) and a.rank!=b.rank))
      .union(if (a.signature!=b.signature) Set(fieldKey(2,i)) else Set())
      .union(if (a.body!=b.body) Set(fieldKey(3,i)) else Set())
  pure def candidates(idx:int -> Set[int],delta:Set[int]):Set[int] =
    delta.fold(Set(),(found,k) => found.union(idx.get(k)))
  pure def patched(w:World,newW:World,dirty:Set[int],q:int):Answer =
    if (dirty.contains(q)) answer(newW,q) else answer(w,q)
  // Replace postings after reevaluation; a later edit can address a newly
  // discovered member. All unchanged queries retain their installed edges.
  pure def reindex(idx:int -> Set[int],newW:World,dirty:Set[int]):int -> Set[int] =
    sourceKeys.mapBy(k => idx.get(k).exclude(dirty).union(dirty.filter(q => reads(newW,q).contains(k))))

  pure val baseOwner = {waiting:false,linked:false,exported:false,rank:1,signature:7,body:11}
  pure val base = Map(0 -> {...baseOwner,linked:true,exported:true}, 1 -> baseOwner,
                      2 -> {...baseOwner,exported:true,rank:2,body:15})
  pure def edits(o:Owner):Set[Owner] = Set({...o,waiting:not(o.waiting)}, {...o,linked:not(o.linked)},
    {...o,exported:not(o.exported)}, {...o,rank:(o.rank+1)%3},
    {...o,signature:o.signature+1}, {...o,body:o.body+1})
  run twoEditTest = assert(0.to(2).forall(i => edits(base.get(i)).forall(a => {
    val w1 = base.set(i,a)
    val d1 = candidates(index(base),writes(i,base.get(i),a))
    val idx1 = reindex(index(base),w1,d1)
    idx1==index(w1) and queries.forall(q => patched(base,w1,d1,q)==answer(w1,q)) and
      0.to(2).forall(j => edits(w1.get(j)).forall(b => {
        val w2 = w1.set(j,b)
        val d2 = candidates(idx1,writes(j,w1.get(j),b))
        queries.forall(q => patched(w1,w2,d2,q)==answer(w2,q)) and reindex(idx1,w2,d2)==index(w2)
      }))
  })))
  run emptyAndNewMemberTest = assert({
    val a = {...base.get(1),waiting:true,linked:true}
    val w1 = base.set(1,a)
    val d1 = candidates(index(base),writes(1,base.get(1),a))
    val b = {...a,body:42}
    val w2 = w1.set(1,b)
    val delta = writes(1,a,b)
    answer(base,0)==[] and d1==Set(0,1) and answer(w1,0)==[(1,11)] and
      patched(w1,w2,candidates(index(base),delta),0)!=answer(w2,0) and
      candidates(reindex(index(base),w1,d1),delta)==Set(0,1)
  })
  run signatureBodyAndOrderTest = assert({
    val change = {...base.get(0),body:20}
    val w = base.set(0,change)
    val move = {...base.get(2),rank:0}
    val reordered = base.set(2,move)
    candidates(index(base),writes(0,base.get(0),change))==Set(1,3) and
      answer(w,2)==answer(base,2) and answer(w,3)!=answer(base,3) and
      answer(reordered,2)!=answer(base,2) and
      candidates(index(base),writes(2,base.get(2),move)).contains(2)
  })
  pure def firstStart(common:int,starts:Set[int]):int =
    starts.fold(common, (m,s) => if (s<m) s else m)
  run journalCutTest = assert(0.to(3).powerset().forall(changed =>
    0.to(3).powerset().forall(starts => {
      val cut = firstStart(4,starts)
      val covered = changed.forall(i => starts.exists(s => s<=i))
      (not(covered) or 0.to(3).forall(i => i>=cut or not(changed.contains(i)))) and
        // A reported changed block at 2 misses a merge back into block 1.
        firstStart(4,Set(2))>1 and firstStart(4,Set(1,2))==1
    })))
  // Same observed fragment and absolute position. Dense history still changes.
  pure def dense(ids:List[int]):List[int] =
    ids.foldl({h:0,rows:[]},(s,t) => {val h=2*s.h+t {h:h,rows:s.rows.append(h)}}).rows
  pure def localPair(ids:List[int],i:int):int =
    (if (i==0) 0 else 2*ids.nth(i-1)) + ids.nth(i)
  run downstreamKVTest = assert({
    val before = [5,7,9]
    val after = [6,7,9]
    before.nth(1)==after.nth(1) and before.nth(2)==after.nth(2) and
      dense(before).nth(1)!=dense(after).nth(1) and dense(before).nth(2)!=dense(after).nth(2) and
      localPair(before,1)!=localPair(after,1) and localPair(before,2)==localPair(after,2)
  })
}
