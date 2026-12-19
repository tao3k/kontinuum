// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module segmented_device_page_table {
  import pool_issuer_restart as P from "./pool_issuer_restart"
  type Page = (int,int) // physical ID, allocation generation
  type Ticket = (int,int,int) // queue incarnation, slot, epoch
  type Root = {scope:int,arena:int,device:int,abi:int,generation:int,layout:int,descriptor:int}
  type Row = {branch:int,inc:int,revision:int,root:Root,visible:int,tail:Page}
  type Cmd = {ticket:Ticket,root:Root,order:List[int],status:int,compact:bool,changed:int,newHandle:int}
  type S = {roots:Root->List[Page],rows:int->Row,active:List[int],installed:Set[int],
    template:List[int],bindingWrites:int,commandWords:int,slots:int->Cmd,fifo:List[Ticket],released:Set[Ticket],epoch:int,source:int,data:Page->int,
    baseWrites:int,tailWrites:int,recordWrites:int,handleWrites:int,headerWrites:int}

  pure val key:Root={scope:1,arena:2,device:3,abi:4,generation:5,layout:6,descriptor:7}
  pure val branches=range(0,64)
  pure val base=range(0,256).foldl([],(xs,i)=>xs.append((1000+i,3)))
  pure def privatePage(b:int):Page=(2000+b,4)
  pure val fresh:Page=(3017,1)
  pure val cold: S = {
    val rs=branches.foldl(Map(),(m,b)=>m.put(b,{branch:b,inc:1,revision:0,root:key,visible:257,tail:privatePage(b)}))
    {roots:Map(),rows:rs,active:branches,installed:Set(),template:[],bindingWrites:0,commandWords:0,slots:Map(),fifo:[],released:Set(),epoch:41,
      source:0,data:Map(privatePage(17)->11),baseWrites:0,tailWrites:0,recordWrites:0,handleWrites:0,headerWrites:0}
  }
  pure val t41:Ticket=(9,0,41)
  pure val t42:Ticket=(9,1,42)
  pure val t43:Ticket=(9,0,43)

  pure def submit(s:S,ord:List[int],k:Root,writer:bool):S = {
    val slot=(s.epoch-41)%2
    if (s.slots.keys().contains(slot) or ord.length()!=64 or
        not(branches.indices().forall(b=>ord.indices().exists(i=>ord[i]==b)))) s else {
      val ids=ord.foldl([],(xs,b)=>xs.append(s.active[b]))
      if (not(ids.indices().forall(i=>s.rows.get(ids[i]).root==k))) s else {
        val misses=ids.foldl(Set(),(acc,h)=>acc.union(Set(h))).exclude(s.installed)
        val hit=s.roots.keys().contains(k)
        val t=(9,slot,s.epoch)
        // The fixture's membership/order generation changes on repack; only row 17 can detach.
        // ids remains the explicit command oracle. Device compact lookup uses the resident template.
        val compact=ord==branches
        val makeTemplate=compact and s.template==[]
        val view=if (makeTemplate) ids else s.template
        val j=if (not(compact)) -1 else if (view[17]!=ids[17]) 17 else -1
        val c:Cmd={ticket:t,root:k,order:ids,status:0,compact:compact,changed:j,
          newHandle:if (j<0) -1 else ids[j]}
        {...s,roots:if (hit) s.roots else s.roots.put(k,base),installed:s.installed.union(misses),
          template:view,bindingWrites:s.bindingWrites+(if (makeTemplate or not(compact)) ids.length() else 0),
          commandWords:s.commandWords+(if (compact) 5 else 2),
          slots:s.slots.put(slot,c),fifo:s.fifo.append(t),epoch:s.epoch+1,
          source:if (t==t41 and writer) 1 else s.source,
          baseWrites:s.baseWrites+(if (hit) 0 else base.length()),tailWrites:s.tailWrites+misses.size(),
          recordWrites:s.recordWrites+3*misses.size(),handleWrites:s.handleWrites+ids.length(),headerWrites:s.headerWrites+2}
      }
    }
  }

  // Logical load through the original ticket, including its packed ordinal. An invalid load returns a sentinel.
  pure val absent:Page=(-1,-1)
  pure def lookupGpu(s:S,t:Ticket,ordinal:int,i:int):Page = {
    if (not(s.slots.keys().contains(t._2))) absent else {
      val c=s.slots.get(t._2)
      if (c.ticket!=t or ordinal<0 or ordinal>=c.order.length()) absent else {
        val h=if (not(c.compact)) c.order[ordinal] else if (ordinal==c.changed) c.newHandle else s.template[ordinal]
        val v=s.rows.get(h)
        val xs=s.roots.get(c.root)
        if (c.root!=v.root or i<0 or i>=v.visible) absent
        else if (i<xs.length()) xs[i] else v.tail
      }
    }
  }
  // An active row or a still outstanding original command owns the old record and its tail.
  pure def held(s:S,h:int):bool = s.active.indices().exists(i=>s.active[i]==h) or
    s.slots.keys().exists(i=>s.slots.get(i).order.indices().exists(j=>s.slots.get(i).order[j]==h))
  pure def collect(s:S,h:int):S = if (held(s,h)) s else {
    val keep=s.rows.keys().exclude(Set(h))
    {...s,rows:keep.mapBy(i=>s.rows.get(i)),installed:s.installed.exclude(Set(h))}
  }
  // This finite fixture has one possible writer of the source, ticket 41. Success makes its last write visible.
  pure def terminal(s:S,t:Ticket,ok:bool):S = {
    if (not(s.slots.keys().contains(t._2))) s else {
      val c=s.slots.get(t._2)
      if (c.ticket!=t or c.status!=0) s else {
        val writer=t==t41 and s.source==1
        {...s,slots:s.slots.put(t._2,c.with("status",if (ok) 1 else 2)),
          source:if (writer) (if (ok) 2 else 3) else s.source,
          data:if (writer and ok) s.data.put(privatePage(17),29) else s.data}
      }
    }
  }
  // A completed copy carries the expected row, source access epoch and copied word.
  // The arena excludes every reachable physical ID through publication.
  type Copy = {expected:int,access:int,dst:Page,word:int}
  pure def canCopy17(s:S,expected:int,dst:Page):bool =
    s.active[17]==expected and expected==17 and not(s.rows.keys().contains(64)) and
    (s.source==0 or s.source==2) and not(base.indices().exists(i=>base[i]._1==dst._1)) and
    not(s.rows.keys().exists(h=>s.rows.get(h).tail._1==dst._1))
  pure def prepare17(s:S,expected:int,dst:Page):List[Copy] =
    if (canCopy17(s,expected,dst))
      [{expected:expected,access:s.source,dst:dst,word:s.data.get(s.rows.get(expected).tail)}] else []
  pure def publish17(s:S,job:List[Copy],copyVisible:bool):S = {
    if (job==[] or not(copyVisible)) s else {
      val j=job.head()
      if (not(canCopy17(s,j.expected,j.dst)) or s.source!=j.access) s else {
        val v=s.rows.get(j.expected)
        {...s,rows:s.rows.put(64,{...v,revision:v.revision+1,tail:j.dst}),active:s.active.replaceAt(17,64),
          data:s.data.put(j.dst,j.word)}
      }
    }
  }
  pure def detach17(s:S,expected:int,dst:Page):S = publish17(s,prepare17(s,expected,dst),true)
  pure def retire(s:S,t:Ticket):S = {
    if (s.fifo==[] or s.fifo.head()!=t or not(s.slots.keys().contains(t._2))) s else {
      val c=s.slots.get(t._2)
      if (c.ticket!=t or c.status==0) s else {
        val keep=s.slots.keys().exclude(Set(t._2))
        {...s,slots:keep.mapBy(i=>s.slots.get(i)),fifo:s.fifo.tail(),released:s.released.union(Set(t))}
      }
    }
  }
  pure def finishHead(s:S):S = { val t=s.fifo.head() retire(terminal(s,t,true),t) }
  pure val first=submit(cold,branches,key,false)
  pure val forked=detach17(first,17,fresh)
  pure val pair=submit(forked,branches,key,false)
  pure def more(s:S):S=submit(finishHead(s),branches,key,false)
  run eightCommandsTest = {
    val full=range(0,6).foldl(pair,(s,_)=>more(s))
    val end=finishHead(finishHead(full))
    assert(end.epoch==49 and end.released.size()==8 and end.fifo==[] and
      end.baseWrites==256 and end.tailWrites==65 and end.recordWrites==195 and
      end.handleWrites==512 and end.headerWrites==16 and
      4*(end.baseWrites+end.tailWrites+end.recordWrites+end.handleWrites+end.headerWrites)==4176 and
      end.bindingWrites==64 and end.commandWords==40 and
      4*(end.baseWrites+end.tailWrites+end.recordWrites+end.bindingWrites+end.commandWords)==2480)
  }
  run oldAndNewTest = {
    val rev=branches.foldl([],(xs,b)=>xs.append(63-b))
    val reordered=submit(forked,rev,key,false)
    val collected=collect(finishHead(pair),17)
    val reused=submit(collected,branches,key,false)
    val eligible=terminal(finishHead(reused),t43,true)
    val retired=retire(eligible,t43)
    assert(pair.slots.get(0).changed == -1 and pair.slots.get(1).changed==17 and
      not(reordered.slots.get(1).compact) and reordered.bindingWrites==128 and
      submit(forked,branches.replaceAt(17,18),key,false)==forked and
      lookupGpu(pair,t41,17,256)==privatePage(17) and lookupGpu(pair,t42,17,256)==fresh and
      base.indices().forall(i=>lookupGpu(reordered,t41,17,i)==base[i] and
      lookupGpu(reordered,t42,46,i)==base[i]) and submit(first,branches,key.with("generation",6),false)==first and
      submit(pair,branches,key,false)==pair and
      branches.indices().forall(b=>{
        val seen=if (b==17) fresh else privatePage(b)
        lookupGpu(reordered,t41,b,256)==privatePage(b) and lookupGpu(reordered,t42,63-b,256)==seen and
        lookupGpu(reordered,t41,b,255)==base[255] and lookupGpu(reordered,t42,63-b,255)==base[255] and
        lookupGpu(reordered,t42,63-b,257)==absent
      }) and collect(pair,17)==pair and not(collected.rows.keys().contains(17)) and
      held(collected,64) and lookupGpu(reused,t43,17,256)==fresh and
      retire(terminal(reused,t41,false),t41)==reused and
      retire(eligible,(10,0,43))==eligible and retire(eligible,(9,1,43))==eligible and
      retire(eligible,t41)==eligible and held(eligible,64) and lookupGpu(eligible,t43,17,256)==fresh and
      retired.fifo==[] and retired.released==Set(t41,t42,t43) and retire(retired,t43)==retired and
      lookupGpu(reused,t41,17,256)==absent)
  }
  run sourceHazardsTest = {
    val writing=submit(cold,branches,key,true)
    val failed=terminal(writing,t41,false)
    val visible=terminal(writing,t41,true)
    val updated=detach17(visible,17,fresh)
    val wrong=(privatePage(17)._1,999)
    val candidate=prepare17(cold,17,fresh)
    assert(publish17(first,candidate,false)==first and publish17(writing,candidate,true)==writing and
      publish17(visible,candidate,true)==visible and detach17(writing,17,fresh)==writing and detach17(failed,17,fresh)==failed and
      detach17(first,17,wrong)==first and detach17(first,17,base[0])==first and
      updated.active[17]==64 and updated.data.get(fresh)==29 and lookupGpu(updated,t41,17,256)==privatePage(17) and
      detach17(updated,17,fresh)==updated and retire(first,t41)==first and
      retire(terminal(pair,t42,true),t42)==terminal(pair,t42,true))
  }
  // Break the address ABI by resolving through the current branch, and break immutability by writing the old record.
  run mutantsTest = {
    val h=pair.slots.get(0).order[17]
    val wrong=pair.rows.get(pair.active[pair.rows.get(h).branch]).tail
    val inPlace=pair.with("rows",pair.rows.put(h,pair.rows.get(h).with("tail",fresh)))
    assert(wrong!=lookupGpu(pair,t41,17,256) and lookupGpu(inPlace,t41,17,256)!=privatePage(17))
  }
  // All 24 orders, including ignored early submits/retirements. Check every intermediate cut.
  pure def event(s:S,e:int):S =
    if (e==0) terminal(s,t41,true) else if (e==1) detach17(s,17,fresh)
    else if (e==2) submit(s,branches,key,false) else retire(s,t41)
  pure def isolated(s:S):bool = s.slots.keys().forall(i=>{
    val c=s.slots.get(i)
    val h=c.order[17]
    lookupGpu(s,c.ticket,17,256)==(if (h==17) privatePage(17) else fresh) and
      (c.ticket!=t41 or h==17) and s.rows.keys().contains(h) and
      (h!=64 or s.data.get(fresh)==29)
  })
  run raceCutsTest = {
    val w=submit(cold,branches,key,true)
    val schedules=P::permutations([0,1,2,3])
    assert(schedules.size()==24 and schedules.forall(xs=>
      0.to(4).forall(i=>isolated(xs.slice(0,i).foldl(w,(s,e)=>event(s,e))))))
  }
}
