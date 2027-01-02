// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shared_org_order {
  pure val moved = Set(0,5,3)
  pure val domain = 0.to(6)
  pure val oldDoc = [4,0,5,3,1,6,2]
  pure val newDoc = [4,1,6,0,5,3,2]
  pure def project(doc:List[int], rights:Set[int], gate:bool):List[int] =
    doc.foldl([], (rows,r) => if (rights.contains(r) and (gate or not(moved.contains(r))))
      rows.append(r) else rows)
  pure def first(k:int, xs:List[int]):List[int] = xs.slice(0,if (k < xs.length()) k else xs.length())
  pure def threshold(rights:Set[int],was:bool,now:bool):int = {
    val leading = rights.intersect(Set(4)).size()
    val crossedCount = rights.intersect(Set(1,6)).size()
    if (rights.intersect(moved)==Set() or (not(was) and not(now))) -1
    else if (was and now and crossedCount==0) -1
    else if (not(was)) leading+crossedCount
    else leading
  }
  run subscriptionRangeTest = assert(domain.powerset().forall(g =>
    Bool.forall(was => Bool.forall(now => {
      val cut = threshold(g,was,now)
      val notified = 0.to(8).filter(k => cut>=0 and k>cut)
      notified==0.to(8).filter(k => first(k,project(oldDoc,g,was))!=first(k,project(newDoc,g,now)))
    }))))
  run orderMutantsTest = assert({
    val before = project(oldDoc,domain,true)
    val after = project(newDoc,domain,true)
    // Both membership sets match, yet top-2 differs. A newly granted
    // chunk starts after the crossed band; using the old position over-notifies.
    before.foldl(Set(),(a,x)=>a.union(Set(x)))==after.foldl(Set(),(a,x)=>a.union(Set(x))) and
      first(1,before)==first(1,after) and first(2,before)!=first(2,after) and
      threshold(domain,false,true)==3 and first(3,project(oldDoc,domain,false))==first(3,after) and
      // Two distinct occurrences can expose the same projected value.
      [0,1]!=[1,0] and [0,1].foldl([], (a,x)=>a.append(7))==[1,0].foldl([], (a,x)=>a.append(7))
  })

  // A reply for the 0 -> 1 move carries the prepared token cut. It may
  // arrive after another publication, a revoke, or recycling the same slot.
  type Owner = {parent:int,root:int,grant:int,generation:int,accepted:int}
  type Reply = {parent:int,root:int,grant:int,generation:int,sealed:bool}
  pure val initial:Owner = {parent:0,root:0,grant:0,generation:3,accepted:0}
  pure val reply:Reply = {parent:0,root:1,grant:0,generation:3,sealed:true}
  pure def adopt(s:Owner,r:Reply):bool =
    s.root==r.root and s.parent==r.parent and s.grant==r.grant and s.generation==r.generation and r.sealed
  pure def advance(s:Owner,e:str):Owner =
    if (e=="move" and s.root==0) {...s,root:1,parent:0}
    else if (e=="undo" and s.root==1) {...s,root:2,parent:1}
    else if (e=="revoke") {...s,grant:1}
    else if (e=="recycle") {...s,generation:4}
    else if (e=="deliver" and s.accepted==0 and adopt(s,reply)) {...s,accepted:1}
    else s
  pure val events = Set("move","undo","revoke","recycle","deliver")
  run lateReplyTest = assert(events.forall(a=>events.forall(b=>events.forall(c=>events.forall(d=>{
    val trace = [a,b,c,d]
    val owner = trace.foldl(initial,advance)
    val oracle = trace.foldl({moved:false,undone:false,revoked:false,recycled:false,uses:0},(s,e)=>{
      {moved:s.moved or e=="move",undone:s.undone or (s.moved and e=="undo"),
       revoked:s.revoked or e=="revoke",recycled:s.recycled or e=="recycle",
       uses:if (e=="deliver" and s.moved and not(s.undone or s.revoked or s.recycled)) 1 else s.uses}
    })
    owner.accepted==oracle.uses
  })))))
  run evidenceMutantsTest = assert({
    val ready = advance(initial,"move")
    val lost = advance(ready,"revoke")
    val recycled = advance(ready,"recycle")
    val wrongBase = {...reply,parent:7}
    adopt(ready,reply) and not(adopt(ready,wrongBase)) and not(adopt(ready,{...reply,sealed:false})) and
      lost.root==reply.root and not(adopt(lost,reply)) and recycled.root==reply.root and not(adopt(recycled,reply)) and
      not(adopt(advance(ready,"undo"),reply))
  })
}
