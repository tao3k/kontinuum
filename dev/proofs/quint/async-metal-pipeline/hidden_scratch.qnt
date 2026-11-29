// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module hidden_scratch {
  import scratch_order as X from "./scratch_order"
  import shared_projection as P from "./shared_projection"
  import structured_batch as B from "./structured_batch"
  import greedy_score_return as G from "./greedy_score_return"
  import decode_feedback as D from "./decode_feedback"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Heap = (int,int)->bool
  type Device = {heap:Heap, latched:X::Ticket->List[int]}
  pure val empty:Device = {heap:Map(),latched:Map()}
  pure def produce(v:P::View): bool =
    (D::observed(v.version.get(0))%2==1 and D::observed(v.version.get(1))==66) !=
      (if (v.version.keys().contains(2)) D::observed(v.version.get(2))==9 else false)
  pure def word(weights:int,negative:bool,id:int): int = {
    val magnitude = if (id==66) (if (weights==6) G::inf+2^22 else G::inf) else if (id==193 or id==2) 1065353216 else 0
    if (negative) G::sign+magnitude else magnitude
  }
  pure def store(dev:Device,u:X::Access,v:P::View): Device =
    dev.with("heap",dev.heap.put((u.backing,u.base),produce(v)))
  pure def raw(dev:Device,u:X::Access,weights:int,id:int): int = word(weights,dev.heap.get((u.backing,u.base)),id)
  // Every consumer latches its own signed result before the next overwrite.
  pure def read(dev:Device,u:X::Access,c:B::Command): Device = {
    val xs = c.packed.foldl([], (acc,m)=>acc.append(G::device(m.key.ctx.domain.rows,m.allowed,
      id=>raw(dev,u,m.key.ctx.weights,id),[range(0,m.key.ctx.domain.rows)])))
    dev.with("latched",dev.latched.put(u.ticket,xs))
  }
  pure def execute(order:List[int],commands:List[B::Command],operands:List[P::View]): Device =
    order.foldl(empty,(d,op)=>{
      val i = op/2
      val c = commands[i]
      val u = c.scratch.head()
      if (op%2==0) store(d,u,operands[i]) else read(d,u,c)
    })
  pure def pins(s:B::S): Set[X::Ticket] = s.fifo.foldl(Set(),(held,c)=>
    held.union(c.scratch.indices().map(i=>c.scratch[i].ticket)))

  // Lower the bound head into physical (hidden row, token) dot products.
  // A broadcast operand still executes one dot per original row demand.
  pure def dots(p:P::Packet,abi:X::HeadABI): List[(int,int)] = {
    if (abi==X::UnionScores) p.ids.fold([],(xs,id)=>xs.append((0,id))) else
      range(0,p.command.packed.length()).foldl([],(xs,b)=>
        p.command.packed[b].allowed.fold(xs,(acc,id)=>acc.append((X::sourceRow(abi,b),id))))
  }
  pure def runHead(dev:Device,p:P::Packet,abi:X::HeadABI): List[int] = {
    val u = p.command.scratch.head()
    val table = dots(p,abi).foldl(Map(),(out,j)=>out.put(j,
      word(p.source.weights,dev.heap.get((u.backing,u.base+j._1*p.source.width)),j._2)))
    range(0,p.command.packed.length()).foldl([],(xs,b)=>{
      val m = p.command.packed[b]
      xs.append(G::wire(m.allowed.fold(0,(best,id)=>G::imax(best,
        G::leaf(m.key.ctx.domain.rows,m.allowed,id,table.get((X::sourceRow(abi,b),id)))))))
    })
  }
  // Separate source geometry: 32 actual columns, two packed rows. Only
  // column zero has nonzero weights. Every product and partial sum is an
  // exactly representable integer in F16/F32; order cannot change its value.
  pure def finiteHead32(p:P::Packet,abi:X::HeadABI,second:int): List[int] = {
    val heap = 0.to(63).mapBy(i=>if (i<32) 1 else second)
    val scores = dots(p,abi).foldl(Map(),(out,j)=>{
      val coefficient = if (j._2==66) 2 else if (j._2==193) 1 else 0
      val value = range(0,32).foldl(0,(total,i)=>total+heap.get(32*j._1+i)*(if (i==0) coefficient else 0))
      out.put(j,value)
    })
    range(0,p.command.packed.length()).foldl([],(ids,b)=>{
      val r = X::sourceRow(abi,b)
      val best = p.command.packed[b].allowed.fold(-1,(winner,id)=>if (winner<0) id else {
        val s = scores.get((r,id))
        val prev = scores.get((r,winner))
        if (s>prev or (s==prev and id<winner)) id else winner
      })
      ids.append(best)
    })
  }

  // Pick the two positions for command 0. The complement belongs to
  // command 1. This enumerates every order respecting each write -> read.
  pure val schedules = tuples(0.to(3),0.to(3)).filter(p=>p._1<p._2).map(p=>
    range(0,4).foldl([],(xs,i)=>xs.append(if (i==p._1) 0 else if (i==p._2) 1
      else if (xs.indices().exists(j=>xs[j]==2)) 3 else 2)))

  run scratchInterleavingsTest = assert(D::fixtureLaws.forall(law=>{
    val w = P::setupParents(law,false,false,P::parentPlan)
    val s = w.batch
    val k = P::catalog(s)
    val reads = P::bindings(w)
    val va = reads.get(B::a).view
    val b = reads.get(B::b)
    val old = P::place(s,B::issuePackedAt(s,[B::a],false,0),va,k.deviceOrder)
    val busy = k.with("board",{...k.board,deviceFree:12,olderRetired:16})
    val free = busy.with("deviceOrder",P::IndependentCommands)
    val unknown = B::issuePackedAt(s,[B::a],false,0)
    val apart = {...b.view,generation:12,offset:1}
    val alias = b.view.with("generation",12)
    val different = P::protect(old,reads.set(B::b,b.with("view",apart)),free,5,18)
    val ordered = P::protect(old,reads.set(B::b,b.with("view",alias)),busy,5,18)
    if (ordered.fifo.length()!=2 or different.fifo.length()!=2) false else {
      val ca = ordered.fifo[0]
      val cb = ordered.fifo[1]
      val aTicket = G::ticket(ca)
      val bTicket = G::ticket(cb)
      val ua = ca.scratch.head()
      val ub = cb.scratch.head()
      val local = Set(((ua,false),(ua,true)),((ub,false),(ub,true)))
      val staleEdge = ((ua.with("ticket",(aTicket._1,aTicket._2,aTicket._3+7)),true),(ub,false))
      val wrongEntry = ((ua,true),(ub.with("binary",ub.binary+1),false))
      val separateHandle = ub.with("firstWrite",ub.firstWrite.with("resource",99))
      val anotherQueue = ub.with("firstWrite",ub.firstWrite.with("queue",91))
      val badDirectory = old.with("fifo",[ca.with("scratch",[ua.with("ticket",bTicket)])])
      val expectedA = P::independent(w,ordered,ca).tokens
      val expectedB = P::independent(w,ordered,cb).tokens
      val orderedReads = execute([0,1,2,3],ordered.fifo,[va,alias]).latched
      val overwritten = execute([0,2,1,3],ordered.fifo,[va,alias]).latched
      val stopped = B::updateRow(ordered,B::a,B::stopCut(ordered.rows.get(B::a)).with("attempt",ca.packed.head().key.attempt+1))
      val signaled = B::returnPayload(stopped,bTicket,orderedReads.get(bTicket))
      val headDone = P::delivered(signaled,ca,orderedReads.get(aTicket))
      val stale = B::returnPayload(headDone,aTicket,overwritten.get(aTicket))
      val done = B::retire(stale)
      and {
        schedules.size()==6, expectedA==[66], expectedB==[0],
        X::qualified(ub,Set(ua),local.union(Set(((ua,true),(ub,false))))) and
          not(X::qualified(ub,Set(ua),local.union(Set(staleEdge,wrongEntry)))),
        X::fromDispatches(ub,Set(ua)), not(X::fromDispatches(separateHandle,Set(ua))),
        not(X::fromDispatches(anotherQueue,Set(ua))),
        not(X::fromDispatches(ub.with("firstWrite",ua.producer),Set(ua))),
        orderedReads==Map(aTicket->expectedA,bTicket->expectedB),
        schedules.forall(seq=>execute(seq,different.fifo,[va,apart]).latched==orderedReads),
        overwritten.get(aTicket)==[0], overwritten.get(bTicket)==expectedB,
        P::protect(old,reads.set(B::b,b.with("view",alias)),free,5,18)==old,
        P::protect(old,reads,busy.with("deviceOrder",P::UnorderedProducer),5,18)==old,
        P::protect(unknown,reads,busy,5,18)==unknown,
        P::protect(badDirectory,reads,busy,5,18)==badDirectory,
        pins(stopped)==Set(aTicket,bTicket), pins(signaled)==pins(stopped), B::retire(signaled)==signaled,
        pins(headDone)==Set(bTicket), stale==headDone, pins(done)==Set(), B::retire(done)==done,
        done.rows.get(B::a)==stopped.rows.get(B::a), done.rows.get(B::b).result.head().value==expectedB.head(),
      }
    }
  }))

  run scratchSharedResultTest = assert(D::fixtureLaws.forall(law=>P::graphs.keys().forall(plan=>Set(false,true).forall(nan=>{
    val w = P::setupParents(law,nan,true,plan)
    val s = w.batch
    val k = P::catalog(s)
    val order = [B::b,B::a]
    val bindings = P::bindings(w)
    val p = P::issue(s,order,0,bindings,k,5,15).head()
    val c = p.command
    val u = c.scratch.head()
    val d = store(empty,u,p.source)
    val image = P::project(p,(v,id)=>raw(d,u,v.weights,id))
    val values = P::returns(p,image).head()
    val baseline = P::independent(w,p.batch,c)
    val retired = P::delivered(p.batch,c,values)
    and {
      pins(p.batch)==Set(G::ticket(c)), pins(retired)==Set(),
      read(d,u,c).latched.get(G::ticket(c))==values, values==baseline.tokens,
      D::finish(D::fromCommandWith(w,p.batch,c,(_,_)=>values))==D::finish(baseline),
      P::issue(s,order,0,bindings,k.with("deviceOrder",P::UnorderedProducer),5,15)==[],
    }
  }))))

  run scratchEncodedHeadTest = assert(D::fixtureLaws.forall(law=>{
    val w = P::setup(law,false)
    val s = w.batch
    val k = P::catalog(s)
    val reads = P::bindings(w)
    val order = [B::b,B::a]
    val p = P::issue(s,order,0,reads,k,5,15).head()
    val u = p.command.scratch.head()
    val d = store(empty,u,p.source)
    // Allocation has room for another word, last written by a different
    // generation. The one-row producer has no right to publish that word.
    val poisoned = d.with("heap",d.heap.put((u.backing,u.base+p.source.width),true))
    val copied = d.with("heap",d.heap.put((u.backing,u.base+p.source.width),produce(p.source)))
    val uses = [{op:u.firstWrite,kind:X::Store},{op:u.producer,kind:X::Store},{op:u.head,kind:X::Load}]
    pure def bind(xs:List[X::Touch]): List[X::Access] = X::resolve(u.ticket,u.binary,u.backing,u.base,u.count,xs,u.producer,u.head)
    val packed = k.with("layouts",k.layouts.set(901,X::PackedRows))
    val broadcast = k.with("layouts",k.layouts.set(901,X::BroadcastRows))
    val released = B::both.mapBy(id=>P::heldRead(reads.get(id)))
    val first = P::protect(s,reads,packed,5,15)
    val solo = first.fifo.head()
    val firstUse = solo.scratch.head()
    val firstTokens = read(store(empty,firstUse,reads.get(B::b).view),firstUse,solo).latched.get(G::ticket(solo))
    val one = D::finish(D::fromCommandWith(w,first,solo,(_,_)=>firstTokens))
    val ready = one.with("batch",T::prepare(one.batch,Set(B::b)))
    val nextReads = P::bindings(ready)
    val again = P::protect(ready.batch,Map(B::b->nextReads.get(B::b)),packed,19,27)
    val nextCmd = again.fifo.head()
    val nextUse = nextCmd.scratch.head()
    val nextTokens = read(store(empty,nextUse,nextReads.get(B::b).view),nextUse,nextCmd).latched.get(G::ticket(nextCmd))
    val two = D::finish(D::fromCommandWith(ready,again,nextCmd,(_,_)=>nextTokens))
    val io = {batch:two.batch,writers:Map(B::b->W::attachWith(two.batch,B::b,1,11,T::frame))}
    val reference = P::independent(w,p.batch,p.command).tokens
    and {
      reference==[193,66], runHead(poisoned,p,X::PackedRows)==[193,0],
      bind(uses)==[u], bind(uses.append({op:u.head.with("call",7),kind:X::Load}))==[],
      bind(uses.replaceAt(0,{op:u.firstWrite,kind:X::Unknown}))==[],
      runHead(copied,p,X::PackedRows)==reference,
      finiteHead32(p,X::PackedRows,-1)==[193,0], finiteHead32(p,X::PackedRows,1)==reference,
      finiteHead32(p,X::BroadcastRows,-1)==reference, finiteHead32(p,X::UnionScores,-1)==reference,
      runHead(poisoned,p,X::BroadcastRows)==reference, runHead(poisoned,p,p.layout)==reference,
      dots(p,p.layout).length()==4, dots(p,X::BroadcastRows).length()==7, dots(p,X::PackedRows).length()==7,
      P::issue(s,order,0,reads,packed,5,15)==[], P::issue(s,order,0,reads,broadcast,5,15)==[],
      P::issueFrozen(s,order,0,released,k.with("layouts",k.layouts.set(900,X::PackedRows)),5,15)==[],
      firstTokens==P::independent(w,first,solo).tokens, nextTokens==P::independent(ready,again,nextCmd).tokens,
      solo.packed.length()==1, solo.packed.head().key.row==B::b, two.batch.rows.get(B::a)==s.rows.get(B::a),
      T::flush(io,B::b).writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
    }
  }))
}
