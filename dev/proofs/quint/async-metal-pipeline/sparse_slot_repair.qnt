// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module sparse_slot_repair {
  import tree_mask_service as T from "./tree_mask_service"
  import mixed_result as M from "./mixed_result"
  import token_piece_wave as L from "./token_piece_wave"
  import structured_batch as B from "./structured_batch"
  import gerbil_actor_wave as G from "./gerbil_actor_wave"
  import causal_chunk as C from "./causal_chunk"
  import speculative_tree_pages as P from "./speculative_tree_pages"

  type Mem = int -> int
  type Lists = List[List[int]]
  type Ticket = (int,int,int)
  type Phase = Free | Filling | Issued | Signalled
  // Counts are in a distinct buffer. Each nonnegative address is one
  // uint32 in the native 2,048-ID stride. RAM and its writer's knowledge
  // are distinct. Untouched RAM is concretized as poison for the oracle.
  type Bank = { phase:Phase, ticket:Ticket, allocations:(int,int), ram:Mem, known:Mem,
                order:List[int], lists:Lists, written:int, generation:int, turn:int }
  type Queue = { banks:int -> Bank, fifo:List[Ticket], epoch:int }
  pure val layout=range(0,6)
  pure val arrival=[2,5,3,0,4,1]
  pure val peerStream=B::issuePacked(L::prepare(M::initial.stream.batch,Set(B::b)),[B::b],false)
  pure val sourceTicket=B::commandKey(peerStream.fifo.head())
  pure def program(g:int): Lists = layout.foldl([], (lists,tag)=>{
    val ids=if (tag==5) peerStream.fifo.head().packed.head().allowed
      else T::imageOf(g,T::signature(T::state(g,T::rows[tag])))
    lists.append(range(0,256).select(i=>ids.contains(i)))
  })
  pure def cells(b:int,ids:List[int]): Mem =
    ids.indices().fold(Map(-1-b -> ids.length()),(m,i)=>m.put(b*2048+i,ids[i]))
  pure def valAt(m:Mem,a:int): int = if (m.keys().contains(a)) m.get(a) else 253
  pure def needed(known:Mem,m:Mem): Set[int] =
    m.keys().filter(a=>not(known.keys().contains(a)) or known.get(a)!=m.get(a))
  pure def free(s:int): Bank = {
    phase:Free,ticket:(1,s,0),allocations:(10+s,20+s),ram:Map(),known:Map(),
    order:[],lists:[],written:0,generation:0,turn:0
  }
  pure val empty={banks:Map(0->free(0),1->free(1)),fifo:[],epoch:sourceTicket._3-1}
  pure def begin(s:Bank,g:int,ord:List[int],lists:Lists): Bank =
    if (s.phase!=Free or (ord!=[5] and (ord.length()!=6 or ord.indices().map(i=>ord[i])!=layout.indices())) or
        lists.length()!=6 or not(ord.indices().forall(i=>lists[ord[i]].length()>0 and lists[ord[i]].length()<=2048))) s
    else {...s,phase:Filling,generation:g,turn:s.turn+1,lists:lists,order:ord,written:0}
  pure def row(s:Bank,b:int): Mem = cells(b,s.lists[s.order[b]])
  pure def fillRow(s:Bank,b:int): Bank = {
    if (s.phase!=Filling or not(s.order.indices().contains(b))) s else {
      val goal=row(s,b)
      val diff=needed(s.known,goal)
      // The serialized CPU owner records partial physical stores, including
      // stores before an aborted preparation or fallback.
      {...s,ram:diff.fold(s.ram,(m,a)=>m.put(a,goal.get(a))),
            known:diff.fold(s.known,(m,a)=>m.put(a,goal.get(a))),written:s.written+diff.size()}
    }
  }
  pure def abort(s:Bank): Bank = if (s.phase==Filling) s.with("phase",Free) else s
  pure def replaceAlloc(s:Bank,alloc:(int,int)): Bank = {
    pure def stays(a:int): bool = if (a<0) alloc._1==s.allocations._1 else alloc._2==s.allocations._2
    if (s.phase!=Free) s else {...s,allocations:alloc,
      ram:s.ram.keys().filter(stays).mapBy(a=>s.ram.get(a)),
      known:s.known.keys().filter(stays).mapBy(a=>s.known.get(a))}
  }
  pure def staged(s:Bank,g:int,ord:List[int],lists:Lists): Bank =
    range(0,ord.length()).foldl(begin(s,g,ord,lists),fillRow)
  pure def publish(w:Queue,sid:int,turn:int): Queue = {
    val s=w.banks.get(sid)
    if (s.phase!=Filling or s.turn!=turn or not(s.order.indices().forall(b=>needed(s.known,row(s,b))==Set()))) w
    else {
      val ticket=(1,sid,w.epoch+1)
      {...w,banks:w.banks.set(sid,{...s,ticket:ticket,phase:Issued}),fifo:w.fifo.append(ticket),epoch:ticket._3}
    }
  }
  // One serialized slot owner installs and publishes the exact plan. A
  // public completion or retry carries the original ticket. Gerbil mask
  // workers supply lists and never write through this slot handle.
  pure def issue(w:Queue,sid:int,g:int,ord:List[int],lists:Lists): Queue = {
    val before=w.banks.get(sid)
    if (before.phase!=Free) w else {
      val bank=staged(before,g,ord,lists)
      publish(w.with("banks",w.banks.set(sid,bank)),sid,bank.turn)
    }
  }
  pure def members(xs:List[int]): Set[int] = xs.indices().map(i=>xs[i])
  pure def sameOffer(xs:List[int],ref:List[int],canReorder:bool): bool =
    xs==ref or (canReorder and xs.length()==ref.length() and members(xs)==members(ref))
  pure def firstWaveWith(w:Queue,sid:int,g:int,ord:List[int],receipt:T::Scope,lists:Lists,canReorder:bool): Queue = {
    val current=T::original.with("image",g)
    val trusted=program(g)
    if (receipt!=current or lists.length()!=6 or
        not(ord.indices().forall(i=>layout.indices().contains(ord[i]) and sameOffer(lists[ord[i]],trusted[ord[i]],canReorder)))) w
    else issue(w,sid,g,ord,lists)
  }
  pure def firstWave(w:Queue,sid:int,g:int,ord:List[int],receipt:T::Scope,lists:Lists): Queue =
    firstWaveWith(w,sid,g,ord,receipt,lists,false)
  pure def signal(w:Queue,t:Ticket): Queue = {
    val s=w.banks.get(t._2)
    if (s.ticket!=t or s.phase!=Issued) w else w.with("banks",w.banks.set(t._2,s.with("phase",Signalled)))
  }
  pure def take(w:Queue,t:Ticket): Queue = {
    val s=w.banks.get(t._2)
    if (w.fifo==[] or w.fifo.head()!=t or s.ticket!=t or s.phase!=Signalled) w
    else {...w,fifo:w.fifo.tail(),banks:w.banks.set(t._2,s.with("phase",Free))}
  }
  pure def read(s:Bank,b:int): List[int] =
    range(0,valAt(s.ram,-1-b)).foldl([],(ids,i)=>ids.append(valAt(s.ram,b*2048+i)))
  pure def matrix(bank:Bank,goal:Lists): int -> (int -> int) = layout.indices().mapBy(r=>
    layout.indices().mapBy(b=>needed(bank.known,cells(b,goal[r])).size()))
  pure def allOrders(tags:List[int]): Set[List[int]] =
    tags.foldl(Set([]),(orders,r)=>orders.fold(Set(),(acc,ord)=>
      0.to(ord.length()).fold(acc,(res,i)=>res.union(Set(ord.slice(0,i).append(r).concat(ord.slice(i,ord.length())))))))
  pure def stores(m:int -> (int -> int),ord:List[int]): int = ord.indices().fold(0,(v,b)=>v+m.get(ord[b]).get(b))
  run slotAssignmentTest = {
    val src=program(1)
    val dest=program(2)
    val seeded=abort(staged(free(0),1,layout,src))
    val m=matrix(seeded,dest)
    val perms=allOrders(layout)
    val filled=staged(seeded,2,layout,dest)
    val knownTail=abort(staged(abort(filled),1,layout,src))
    assert(and {
      src==[[1,7,65],[0,2],[0,3,130],[0,3,130],[1,7,65],[67,193]] and dest==src.replaceAt(1,[0,2,130]),
      seeded.written==22 and staged(free(0),2,layout,dest).written==23,
      perms.size()==720 and perms.forall(ord=>stores(m,ord)>=2) and stores(m,arrival)==12 and filled.written==2,
      staged(knownTail,2,layout,dest).written==1 and staged(seeded,1,layout,src).written==0,
      layout.indices().forall(b=>read(filled,b)==dest[b]),
    })
  }
  run slotAbortTest = {
    val a=program(1)
    val b=program(2)
    val old=abort(staged(free(0),1,layout,a))
    val changed=abort(fillRow(begin(old,2,layout,b),1))
    val restored=staged(changed,1,layout,a)
    val reopened=begin(changed,1,layout,a)
    val finished=fillRow(reopened,1)
    val completedQueue=empty.with("banks",empty.banks.set(0,finished))
    val openQueue=empty.with("banks",empty.banks.set(0,reopened))
    val growth=replaceAlloc(old,(old.allocations._1,99))
    val rebuilt=staged(growth,1,layout,a)
    val stale=staged(changed.with("known",old.known),1,layout,a)
    assert(and {
      publish(completedQueue,0,changed.turn)==completedQueue and publish(completedQueue,0,finished.turn)!=completedQueue,
      publish(openQueue,0,changed.turn)==openQueue and publish(openQueue,0,reopened.turn)==openQueue,
      not(a[1].indices().exists(i=>a[1][i]==130)),
      restored.written==1 and read(restored,1)==[0,2] and valAt(restored.ram,2050)==130,
      read(stale,1)==[0,2,130] and T::pick(read(stale,1).indices().map(i=>read(stale,1)[i]),130)==130,
      replaceAlloc(begin(old,2,layout,b),(44,55)).allocations==old.allocations,
      rebuilt.written==16 and layout.indices().forall(i=>read(rebuilt,i)==a[i]),
    })
  }
  run slotFenceTest = {
    val a=program(1)
    val b=program(2)
    val first=issue(empty,0,1,layout,a)
    val x=first.fifo.head()
    val pair=issue(first,1,2,arrival,b)
    val y=pair.fifo[1]
    val later=signal(pair,y)
    val retired=take(signal(later,x),x)
    val reused=issue(retired,0,2,layout,b)
    val z=reused.fifo[1]
    val early=signal(reused,z)
    val last=take(take(early,y),z)
    assert(and {
      take(later,y)==later and take(later,x)==later and issue(later,1,1,[5],a)==later,
      read(later.banks.get(0),1)==a[1] and read(later.banks.get(1),5)==b[1],
      x._2==z._2 and x._3<z._3 and read(early.banks.get(0),1)==b[1] and reused.banks.get(0).written==2,
      signal(reused,x)==reused and signal(reused,(2,z._2,z._3))==reused and take(early,x)==early and take(early,z)==early,
      last.fifo==[] and last.banks.get(0).phase==Free and last.banks.get(1).phase==Free,
    })
  }

  pure def idsAt(s:Bank,i:int): Set[int] = {
    val ids=read(s,i)
    ids.indices().map(j=>ids[j])
  }
  pure def streamAt(batch:B::S,sid:int): B::S = B::issuePackedAt(L::prepare(batch,Set(B::b)),[B::b],false,sid)
  // Only the actual head retirement lands a mixed result. Its logical B
  // subscriber and the physical directory must share the original ticket.
  pure def land(w:Queue,t:Ticket,stream:B::S,seed:int): List[(T::Walk,M::World)] = {
    val bank=w.banks.get(t._2)
    if (take(w,t)==w or stream.fifo==[] or B::commandKey(stream.fifo.head())!=t) [] else {
      val ord=bank.order
      val packed=T::physicalRows(seed,ord,range(0,ord.length()))
      val out=ord.indices().mapBy(i=>T::greedy(packed.out[i].h,idsAt(bank,i)))
      val peer=M::inputs(0).head().cell
      val mem=[0,1].foldl(M::initial.kv,(m,l)=>m.put(C::addr(C::table,l,peer),packed.mem.get(P::cellAddr(16,l,peer,P::Fanout))))
      [T::firstReturn(bank.generation,stream,G::begin(stream),ord,out,mem)]
    }
  }
  pure def nextB(w:Queue,first:M::World,sid:int): (Queue,M::World) = {
    val r=first.stream.batch.rows.get(B::b)
    if (r.phase!=B::NeedMask or r.pieces!=3 or r.staging.length()!=1 or w.banks.get(sid).phase!=Free) (w,first)
    else {
      val logical=streamAt(first.stream.batch,sid)
      val mask=logical.fifo.head().packed.head()
      val ids=range(0,256).select(i=>mask.allowed.contains(i))
      val issued=issue(w,sid,2,[5],[[],[],[],[],[],ids])
      val ticket=B::commandKey(logical.fifo.head())
      val ready=signal(issued,ticket)
      val retired=take(ready,ticket)
      if (retired==ready) (w,first) else {
        val following={cell:C::cell(r.ctx.root,first.endB),h:M::embed(r.staging.head().value)}
        val layer=M::layers([following],Set(0),first.kv)
        val selected=T::greedy(layer.out[0].h,idsAt(ready.banks.get(sid),0))
        val received=T::projectPeer(logical,[5],ticket,0,Map(0->selected))
        val parked=G::begin(first.stream.batch)
        val wait={...parked,replyCell:parked.replyCell+1,wait:parked.wait.with("waitId",parked.wait.waitId+1)}
        val adopted=T::acceptPeer({...first,kv:layer.mem,stream:first.stream.with("batch",received)},wait)
        val frame=M::attachB(adopted)
        (retired,frame.with("stream",L::flush(frame.stream,B::b)))
      }
    }
  }
  pure val frameBytes=[100,97,116,97,58,32,44,49,50,93,10,10]
  type Directory = { pool:List[int], index:List[int] -> int, bases:List[int], counts:List[int] }
  pure def compact(request:Lists): Directory = request.foldl({pool:[],index:Map(),bases:[],counts:[]},(d,ids)=>{
    val hit=d.index.keys().contains(ids)
    val offset=if (hit) d.index.get(ids) else d.pool.length()
    {pool:if (hit) d.pool else d.pool.concat(ids),index:d.index.put(ids,offset),
     bases:d.bases.append(offset),counts:d.counts.append(ids.length())}
  })
  pure def fromPool(directory:Directory,pool:List[int],b:int): List[int] =
    pool.slice(directory.bases[b],directory.bases[b]+directory.counts[b])
  type Arena = { generation:int, pool:List[int], pins:Set[Ticket] }
  type View = { bases:List[int],counts:List[int],generation:int }
  type Borrowed = { queue:Queue,arena:Arena,views:Ticket -> View }
  // Atomic admission at the queue owner. All descriptors and the one pin
  // for this backing are frozen before the command is visible to the GPU.
  pure def lend(w:Borrowed,sid:int,g:int,ord:List[int],d:Directory): Borrowed = {
    val slot=w.queue.banks.get(sid)
    val lists=program(g)
    val valid=ord==[5] or (ord.length()==6 and members(ord)==layout.indices())
    if (slot.phase!=Free or w.arena.generation!=g or not(valid) or
        d.bases.length()!=ord.length() or d.counts.length()!=ord.length() or
        not(ord.indices().forall(i=>d.bases[i]>=0 and d.counts[i]==lists[ord[i]].length() and
          d.bases[i]+d.counts[i]<=w.arena.pool.length() and fromPool(d,w.arena.pool,i)==lists[ord[i]]))) w
    else {
      val ticket=(1,sid,w.queue.epoch+1)
      val bank={...slot,phase:Issued,ticket:ticket,order:ord,generation:g,written:0}
      val q={...w.queue,epoch:ticket._3,banks:w.queue.banks.set(sid,bank),fifo:w.queue.fifo.append(ticket)}
      {...w,queue:q,arena:w.arena.with("pins",w.arena.pins.union(Set(ticket))),
            views:w.views.put(ticket,{bases:d.bases,counts:d.counts,generation:g})}
    }
  }
  pure def recycleArena(arena:Arena,g:int,d:Directory): Arena =
    if (arena.pins!=Set()) arena else {generation:g,pool:d.pool,pins:Set()}
  pure def settle(w:Borrowed,t:Ticket): Borrowed = {
    val after=take(w.queue,t)
    if (after==w.queue or not(w.arena.pins.contains(t))) w else
      {...w,queue:after,arena:w.arena.with("pins",w.arena.pins.exclude(Set(t))),
         views:w.views.keys().exclude(Set(t)).mapBy(k=>w.views.get(k))}
  }
  pure def borrowedIds(w:Borrowed,t:Ticket,b:int): List[int] = {
    val v=w.views.get(t)
    w.arena.pool.slice(v.bases[b],v.bases[b]+v.counts[b])
  }
  run slotDirectoryTest = {
    val a=program(1)
    val b=program(2)
    val src=compact(a)
    val dest=compact(b)
    val start={queue:empty,arena:{generation:1,pool:src.pool,pins:Set()},views:Map()}
    val one=lend(start,0,1,layout,src)
    val held=lend(one,1,1,layout,src)
    val x=held.queue.fifo[0]
    val y=held.queue.fifo[1]
    val late=held.with("queue",signal(held.queue,y))
    val first=late.with("queue",signal(late.queue,x))
    val middle=settle(first,x)
    val end=settle(middle,y)
    val bad=fromPool(src,dest.pool,5)
    val h=M::device(0).out[0].h
    val many=layout.foldl([], (ls,_)=>ls.append(range(0,512)))
    val large=compact(many)
    assert(and {
      src.pool.length()==10 and dest.pool.length()==11 and src.bases==[0,3,5,5,0,8],
      layout.indices().forall(i=>borrowedIds(held,x,i)==a[i] and fromPool(dest,dest.pool,i)==b[i]),
      lend(start.with("arena",start.arena.with("pool",dest.pool)),0,1,layout,src).queue==empty,
      lend(start,0,2,layout,dest)==start and lend(start,0,1,layout,dest)==start,
      held.arena.pins==Set(x,y) and settle(late,y)==late and middle.arena.pins==Set(y) and settle(middle,x)==middle,
      recycleArena(held.arena,2,dest)==held.arena and recycleArena(middle.arena,2,dest)==middle.arena and
        recycleArena(end.arena,2,dest).pool==dest.pool and end.views==Map(),
      bad==[130,67] and T::greedy(h,bad.indices().map(i=>bad[i]))!=193 and T::greedy(h,Set(67,193))==193,
      large.pool.length()+2*large.bases.length()==524 and layout.length()*513==3078,
    })
  }
  run slotResultTest = assert(Set(0,16,144).forall(seed=>Set(1,2).forall(g=>Set(layout,arrival).forall(ord=>{
    val start=abort(staged(free(0),1,layout,program(1)))
    val w=firstWave(empty.with("banks",empty.banks.set(0,start)),0,g,ord,T::original.with("image",g),program(g))
    val bank=w.banks.get(0)
    val canonical=T::physical(seed,false)
    val packed=T::physicalRows(seed,ord,range(0,ord.length()))
    val expected=T::rows.indices().fold(Map(),(m,i)=>m.put(T::rows[i],T::greedy(canonical.out[i].h,T::direct(g,T::state(g,T::rows[i])))))
    val ready=signal(w,bank.ticket)
    val (a,b)=land(ready,bank.ticket,peerStream,seed).head()
    val (retired,b2)=nextB(take(ready,bank.ticket),b,0)
    and {
      land(w,bank.ticket,peerStream,seed)==[] and land(ready,(2,0,bank.ticket._3),peerStream,seed)==[],
      bank.ticket==sourceTicket and retired.fifo==[] and a==T::walk(g,expected),
      packed.mem==canonical.mem and ord.indices().forall(i=>packed.out[i]==canonical.out[ord[i]]),
      b2.endB==23 and b2.stream.writers.get(B::b).accepted==frameBytes and
        b2.stream.writers.get(B::a)==M::initial.stream.writers.get(B::a),
    }
  }))))
  // Equal lengths, two distinct-ID lists. Keep every legal word in place
  // and fill each excluded position from the as-yet missing original IDs.
  pure def keepEligible(old:List[int],wanted:List[int]): List[int] = {
    val legal=members(wanted)
    val present=members(old)
    val missing=wanted.select(id=>not(present.contains(id)))
    if (old.length()!=wanted.length() or present.size()!=old.length() or legal.size()!=wanted.length()) wanted
    else old.foldl(([],0), (p,id)=>if (legal.contains(id)) (p._1.append(id),p._2)
      else (p._1.append(missing[p._2]),p._2+1))._1
  }
  run slotHolesTest = {
    val before=range(0,8)
    val wanted=range(1,9)
    val rotated=keepEligible(before,wanted)
    val previous=cells(0,before)
    val a=program(1)
    val shifted=a.foldl([], (ls,ids)=>ls.append(ids.tail().append(ids.head())))
    val bank=abort(staged(free(0),1,layout,shifted))
    val w=empty.with("banks",empty.banks.set(0,bank))
    val offered=layout.foldl([], (ls,i)=>ls.append(keepEligible(read(bank,i),a[i])))
    val accepted=firstWaveWith(w,0,1,layout,T::original,offered,true)
    val t=accepted.fifo.head()
    val ready=signal(accepted,t)
    val obs=land(ready,t,peerStream,0).head()
    val (retired,b)=nextB(take(ready,t),obs._2,0)
    val orders=allOrders([0,1,2,3])
    assert(and {
      rotated==[8,1,2,3,4,5,6,7] and needed(previous,cells(0,wanted)).size()==8 and needed(previous,cells(0,rotated)).size()==1,
      orders.forall(prior=>{ val goal=[1,2,3,4]
        val actual=keepEligible(prior,goal)
        val edits=needed(cells(0,prior),cells(0,actual)).size()
        sameOffer(actual,goal,true) and edits==1 and allOrders(goal).forall(alt=>edits<=needed(cells(0,prior),cells(0,alt)).size())
      }),
      not(sameOffer([2,2],[1,2],true)) and firstWave(w,0,1,layout,T::original,offered)==w,
      accepted.banks.get(0).written==0 and obs._1.path==[1,2,3,7] and retired.fifo==[] and b.stream.writers.get(B::b).accepted==frameBytes,
    })
  }
  run slotServiceTest = assert(Set(false,true).forall(keepTail=>{
    val a=program(1)
    val b=program(2)
    val prev=if (keepTail) abort(staged(free(0),2,layout,b)) else free(0)
    val six=abort(staged(prev,1,layout,a))
    val solo=abort(staged(free(1),1,[5],a))
    val ready=empty.with("banks",Map(0->six,1->solo))
    val writes=stores(matrix(six,b),layout)
    // One lane holds the near/far job (4); the other two roots (1 each)
    // and fork (1 plus the exact repairs). Both start at 14.
    val pairReady=14+(if (3+writes>4) 3+writes else 4)
    val sid=if (pairReady<=18) 0 else 1
    val order=if (pairReady<=18) layout else [5]
    val scope=T::original.with("image",2)
    val issued=firstWave(ready,sid,2,order,scope,b)
    val t=issued.fifo.head()
    val first=land(signal(issued,t),t,streamAt(M::initial.stream.batch,sid),0).head()
    val afterFirst=take(signal(issued,t),t)
    val (retired,second)=nextB(afterFirst,first._2,1)
    and {
      firstWave(ready,0,2,layout,scope,a)==ready and firstWave(ready,1,2,[5],T::original,b)==ready,
      pairReady==(if (keepTail) 18 else 19) and writes==(if (keepTail) 1 else 2),
      first._1.path==(if (keepTail) [1,2,3,7] else []) and issued.banks.get(sid).written==(if (keepTail) 1 else 0),
      retired.banks.get(1).written==2 and retired.fifo==[] and second.endB==23 and
        second.stream.writers.get(B::b).accepted==frameBytes and second.stream.writers.get(B::a)==M::initial.stream.writers.get(B::a),
    }
  }))
}
