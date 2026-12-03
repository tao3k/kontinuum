// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shard_ticket_race {
  // One pool incarnation. The independent audit counts grants observed outside
  // the root, so overwriting one erroneous outbox with another cannot hide a bug.
  type Stamp = (int,int)
  type Image = { stamp:Stamp, head:int, free:Set[int] }
  type Local = { phase:int, seen:Image, prepared:bool, retry:Stamp }
  type Run = { root:Image, local:int -> Local, grants:List[Set[int]], returned:bool }
  pure val none = (-1,-1)
  pure val initialImage = { stamp:(0,0), head:20, free:Set(51) }
  pure val idle = { phase:0, seen:initialImage, prepared:false, retry:none }
  pure val initial = { root:initialImage, local:Map(0->idle,1->idle), grants:[], returned:false }

  // The original terminal receipt releases slot 52 once. Candidate handles
  // 2 and 3 are private, distinct and stable for this two-proposer race.
  pure def returnPage(w:Run): Run =
    if (w.returned) w else {...w, returned:true, root:{...w.root,
      stamp:(w.root.stamp._1+1,1),free:w.root.free.union(Set(52))}}

  pure def acquire(w:Run,i:int): Run =
    {...w,local:w.local.set(i,{phase:1,seen:w.root,prepared:false,retry:none})}

  pure def build(w:Run,i:int): Run = {
    val l=w.local.get(i)
    {...w,local:w.local.set(i,{...l,phase:2,prepared:l.seen.head==20 and l.seen.free==Set(51,52)})}
  }

  // mode 0 uses the complete guarded CAS. Mode 1 installs a stale candidate.
  // Mode 2 exposes its ticket before the conditional root publication.
  pure def publish(w:Run,i:int,ownerTurn:bool,mode:int): Run = {
    val l=w.local.get(i)
    val matchRoot=l.seen.stamp==w.root.stamp
    val install=ownerTurn and l.prepared and (matchRoot or mode==1)
    val emit=install or (ownerTurn and l.prepared and mode==2)
    val updated=if (install) {stamp:(l.seen.stamp._1+1,i+2),head:10,free:Set()} else w.root
    {...w,root:updated,grants:if (emit) w.grants.append(l.seen.free) else w.grants,
      local:w.local.set(i,{...l,phase:3,retry:if (ownerTurn and l.prepared and not(install)) w.root.stamp else none})}
  }

  pure def advance(w:Run,i:int,mode:int): Run =
    if (i==2) returnPage(w)
    else if (w.local.get(i).phase==0) acquire(w,i)
    else if (w.local.get(i).phase==1) build(w,i)
    else publish(w,i,true,mode)

  pure def trace(order:List[int],mode:int): Run = order.foldl(initial,(w,i)=>advance(w,i,mode))
  pure def safe(w:Run): bool =
    w.grants.length()<=1 and w.grants.indices().forall(j=>
      w.grants[j]==Set(51,52) and w.grants[j].intersect(w.root.free)==Set())
  pure def freshTurn(w:Run,i:int): Run = publish(build(acquire(w,i),i),i,true,0)
  pure val positions=0.to(6)
  pure val orders: Set[List[int]] = positions.fold(Set(),(acc,ret)=>
    positions.exclude(Set(ret)).powerset().filter(zero=>zero.size()==3).fold(acc,(out,zero)=>
      out.union(Set(range(0,7).foldl([],(xs,k)=>xs.append(if (k==ret) 2 else if (zero.contains(k)) 0 else 1))))))

  run everyRaceOrderTest = {
    val schedules=orders
    assert(schedules.size()==140 and schedules.forall(ord=>{
      val done=trace(ord,0)
      // Both assessments may predate the return. Supply actual fresh owner
      // turns after return before asserting that a ticket eventually exists.
      val served=freshTurn(freshTurn(done,0),1)
      done.returned and 0.to(7).forall(k=>safe(trace(ord.slice(0,k),0))) and
        safe(served) and served.grants==[Set(51,52)] and served.root.head==10
    }))
  }
  run bothReadOldHeadTest = assert(Set(0,1).forall(first=>{
    val other=1-first
    val both=trace([2,0,1,0,1],0)
    val unauthorized=publish(both,first,false,0)
    val win=publish(both,first,true,0)
    val lose=publish(win,other,true,0)
    val readAgain=acquire(lose,other)
    both.local.get(first).seen==both.local.get(other).seen and
      unauthorized.grants==[] and unauthorized.root==both.root and
      win.root.stamp==(2,first+2) and lose.root==win.root and lose.grants==win.grants and
      lose.local.get(other).retry==win.root.stamp and readAgain.local.get(other).seen==win.root and
      not(build(readAgain,other).local.get(other).prepared)
  }))
  run brokenPublicationTest = assert(Set(1,2).forall(mode=>{
    val broken=trace([2,0,1,0,1,0,1],mode)
    broken.root.free==Set() and broken.grants.length()==2 and not(safe(broken))
  }))
}
