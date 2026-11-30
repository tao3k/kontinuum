// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module metal_context_wave {
  import structured_batch as B from "./structured_batch"
  import weight_view as V from "./weight_view"
  import structured_writer as W from "./structured_writer"
  import gerbil_actor_wave as G from "./gerbil_actor_wave"

  type Ticket = (int,int,int)
  type Destination = { allocation: int, generation: int }
  type Buffer = { generation: int, capacity: int, held: List[Ticket], words: List[int] }
  type Receipt = { read: V::Hold, dst: Destination }
  type Context = { batch: B::S, prepared: V::Prepared, borrowed: List[Receipt] }
  type Board = { ctx: int -> Context, buffers: int -> Buffer, device: List[Ticket], completed: Set[Ticket] }
  pure val left = 11
  pure val right = 12
  pure val row = B::b // same local actor number in each context
  pure def context(id: int, weights: int): Context = {
    val image = V::preparedFor(weights,V::Split)
    val reader = V::makeReader(V::Split,1,true,V::HalfProduct).with("weights",weights)
    {batch:V::residentOn(weights,id),prepared:V::qualify(image,[reader]),borrowed:[]}
  }
  pure val empty: Buffer = {generation:3,capacity:1,held:[],words:[]}
  pure val initial = {ctx:Map(left->context(left,V::ctx.weights),right->context(right,V::ctx.weights+2)),
    buffers:Map(8->empty,9->empty),device:[],completed:Set()}
  pure def destination(s: Board, alloc: int): Destination =
    {allocation:alloc,generation:s.buffers.get(alloc).generation}
  pure def foreignWorkers(s: Board,id: int): int =
    s.ctx.keys().exclude(Set(id)).fold(0,(n,k)=>n+B::workers(s.ctx.get(k).batch))
  pure def startWorkers(s: Board,id: int,local: int): Board = {
    val lane = s.ctx.get(id)
    val mask = B::startMask(lane.batch,local)
    if (foreignWorkers(s,id)+B::workers(mask)>7) s
    else s.with("ctx",s.ctx.set(id,lane.with("batch",mask)))
  }
  pure def issue(s: Board, id: int, alloc: int): Board = {
    val lane = s.ctx.get(id)
    val buf = s.buffers.get(alloc)
    val masking = B::startMask(lane.batch,row)
    if (s.device.length()+s.completed.size() >= 2 or lane.borrowed!=[] or buf.held!=[] or buf.capacity<1 or
        foreignWorkers(s,id)+B::workers(masking)>7) s else {
      val f = V::command(lane.batch,[row],V::keyOf(lane.prepared.image),lane.prepared)
      if (f.holds==[]) s else {
        val read = f.holds.head()
        val grant = {...buf,generation:buf.generation+1,held:[read.ticket]}
        val dst = {allocation:alloc,generation:grant.generation}
        val issued = {batch:f.batch,prepared:lane.prepared,borrowed:[{read:read,dst:dst}]}
        {...s,ctx:s.ctx.set(id,issued),buffers:s.buffers.set(alloc,grant),
          device:s.device.append(read.ticket)}
      }
    }
  }
  // One physical queue. A completed command can wait for its context's host
  // owner while the device serves later work for another context.
  pure def deviceStep(s: Board): Board =
    if (s.device==[]) s else {...s,device:s.device.tail(),completed:s.completed.union(Set(s.device.head()))}

  pure def splitOffer(s: Board, grants: int): Board = {
    if (grants<1) s else {
      val priority = issue(s,right,9)
      if (priority==s or grants<2) priority else issue(priority,left,8)
    }
  }
  pure def resumeReview(s: B::S): B::S = {
    val checking = B::startCheck(s,row)
    val owner = checking.rows.get(row)
    if (owner.phase!=B::Checking or owner.origin.length()!=1) s else {
      val parked = G::begin(checking)
      val delivered = G::publish(G::post(parked,G::forRow(parked)))
      G::enterWith(G::directTurn(delivered,G::branchActor),G::branchActor,V::digitReview).batch
    }
  }
  pure def collect(s: Board, id: int, notice: Ticket, offered: Destination): Board = {
    val lane = s.ctx.get(id)
    if (lane.borrowed==[] or lane.batch.rows.get(row).phase!=B::Decoding or
        not(s.completed.contains(notice)) or not(s.buffers.keys().contains(offered.allocation))) s else {
      val saved = lane.borrowed.head()
      val cmd = lane.batch.fifo.head()
      val buf = s.buffers.get(offered.allocation)
      if (foreignWorkers(s,id)+B::workers(lane.batch)>=7 or
          saved.read.ticket!=notice or B::commandKey(cmd)!=notice or saved.dst!=offered or
          buf.generation!=offered.generation or buf.held!=[notice] or buf.capacity<cmd.packed.length()) s else {
        val words = cmd.packed.foldl([], (xs,m)=>xs.append(V::pick(saved.read.image,saved.read.reader,m)))
        val copied = {...buf,words:words,held:[]}
        val retired = B::retire(B::returnPayload(lane.batch,notice,copied.words))
        val reviewed = resumeReview(retired)
        {...s,ctx:s.ctx.set(id,{...lane,batch:reviewed,borrowed:[]}),buffers:s.buffers.set(offered.allocation,copied),
          completed:s.completed.exclude(Set(notice))}
      }
    }
  }
  pure def owned(s: Board,id: int): Ticket = s.ctx.get(id).borrowed.head().read.ticket
  pure def reap(s: Board,id: int): Board =
    collect(s,id,owned(s,id),s.ctx.get(id).borrowed.head().dst)
  pure def revoke(s: Board,id: int): Board = {
    val lane = s.ctx.get(id)
    val r = lane.batch.rows.get(row)
    val stopped = B::stopCut(r).with("attempt",r.attempt+1)
    if (lane.borrowed==[] or r.phase!=B::Decoding) s else
      s.with("ctx",s.ctx.set(id,lane.with("batch",B::updateRow(lane.batch,row,stopped))))
  }
  // One row per foreign-context singleton. Its actor revoked the wait; the
  // host still owes a null-target drain on the original, completed FIFO head.
  pure def discard(s: Board,id: int,notice: Ticket): Board = {
    val lane = s.ctx.get(id)
    if (lane.borrowed==[] or lane.batch.rows.get(row).phase!=B::RowError or not(s.completed.contains(notice))) s else {
      val hold = lane.borrowed.head()
      val buf = s.buffers.get(hold.dst.allocation)
      if (hold.read.ticket!=notice or B::commandKey(lane.batch.fifo.head())!=notice) s else {
        val retired = B::retire(B::returnPayload(lane.batch,notice,[]))
        val released = if (buf.held==[notice] and buf.generation==hold.dst.generation)
          s.buffers.set(hold.dst.allocation,buf.with("held",[])) else s.buffers
        {...s,ctx:s.ctx.set(id,{...lane,batch:retired,borrowed:[]}),buffers:released,completed:s.completed.exclude(Set(notice))}
      }
    }
  }
  pure def bothRounds(s: Board): Board = {
    val issued = issue(issue(s,left,8),right,9)
    val done = deviceStep(deviceStep(issued))
    reap(reap(done,right),left)
  }
  pure def writer(s: Board,id: int): W::World = {
    val batch = s.ctx.get(id).batch
    {batch:batch,writers:Map(row->W::attachWith(batch,row,batch.rows.get(row).ctx.incarnation,id,ps=>V::frame(ps)))}
  }
  pure def applyIO(s: Board,id: int,io: W::World): Board =
    s.with("ctx",s.ctx.set(id,s.ctx.get(id).with("batch",io.batch)))
  pure def staged(s: Board,id: int): int = s.ctx.get(id).batch.rows.get(row).staging.head().value

  run contextCopyTest = {
    val issued = issue(issue(initial,left,8),right,9)
    val a = owned(issued,left)
    val b = owned(issued,right)
    val aa = destination(issued,8)
    val bb = destination(issued,9)
    val older = deviceStep(issued)
    val both = deviceStep(older)
    val wrongBuffer = both.buffers.get(9)
    val recycled = both.with("buffers",both.buffers.set(9,wrongBuffer.with("generation",bb.generation+1)))
    val released = both.with("buffers",both.buffers.set(9,wrongBuffer.with("held",[])))
    val short = both.with("buffers",both.buffers.set(9,wrongBuffer.with("capacity",0)))
    val gotB = reap(both,right)
    val gotBoth = reap(gotB,left)
    val again = deviceStep(issue(gotBoth,right,9))
    val later = owned(again,right)
    val bRetired = B::retire(B::returnPayload(issued.ctx.get(right).batch,b,[1]))
    val originalRow = bRetired.rows.get(row).origin.head()
    val waiting = G::begin(B::startCheck(bRetired,row))
    val reply = G::forRow(waiting)
    val foreign = reply.with("origin",reply.origin.with("ticket",a))
    val ignored = G::mailboxTurn(G::mail(waiting,foreign),G::branchActor)
    val claim = G::mailboxTurn(G::mail(ignored,reply),G::branchActor)
    val landed = G::enterWith(claim,G::branchActor,V::digitReview)
    val rebound = claim.with("batch",claim.batch.with("activePlan",both.ctx.get(left).batch.activePlan))
    assert(and {
      issued.device==[a,b],a._1!=b._1,a._2==b._2,a._3==b._3,
      B::returnPayload(both.ctx.get(right).batch,a,[0])==both.ctx.get(right).batch,
      collect(older,right,b,bb)==older, collect(both,right,a,bb)==both, collect(both,right,b,aa)==both,
      collect(recycled,right,b,bb)==recycled,collect(recycled,right,b,destination(recycled,9))==recycled,
      collect(released,right,b,bb)==released,collect(short,right,b,bb)==short,
      gotB.ctx.get(left)==both.ctx.get(left),gotB.buffers.get(8)==both.buffers.get(8),
      gotB.buffers.get(9).words==[1],staged(gotB,right)==1,gotBoth.buffers.get(8).words==[0],staged(gotBoth,left)==0,
      collect(gotBoth,right,b,bb)==gotBoth,gotBoth.completed==Set(),gotBoth.device==[],
      originalRow.ticket==b,originalRow.ordinal==0,originalRow.key.ctx.weights==V::ctx.weights+2,
      ignored.phase==G::Parked,ignored.consumed==0,landed.consumed==1,landed.batch==gotB.ctx.get(right).batch,
      G::enterWith(rebound,G::branchActor,V::digitReview)==rebound,
      G::enterWith(landed,G::branchActor,V::digitReview)==landed,
      later._1==b._1,later._2==b._2,later._3>b._3,destination(again,9).generation>bb.generation,
      collect(again,right,later,bb)==again,collect(again,right,b,destination(again,9))==again,
      reap(again,right).ctx.get(right).batch.rows.get(row).committed==2,
      gotBoth.ctx.get(left).prepared.readers.head().entry==gotBoth.ctx.get(right).prepared.readers.head().entry,
    })
  }

  run contextPressureTest = {
    val ra = initial.ctx.get(left).batch
    val rb = initial.ctx.get(right).batch
    val readyA = V::wordMasks(ra,[B::a])
    val readyB = V::wordMasks(rb,[row])
    val mixed = B::updateRow(readyA,row,readyB.rows.get(row))
    val localPair = V::wordMasks(ra,[B::a,row])
    val oneGrant = splitOffer(initial,1)
    val twoGrants = splitOffer(initial,2)
    val four = startWorkers(initial,left,B::a)
    val seven = startWorkers(four,right,row)
    val cuts = bothRounds(bothRounds(initial))
    val parked = W::service(W::service(writer(cuts,left),row,W::Count(1)),row,W::Blocked)
    val firstB = V::flushB(writer(cuts,right))
    val start = applyIO(applyIO(cuts,left,parked),right,firstB)
    val third = reap(deviceStep(issue(start,right,9)),right)
    val fourth = reap(deviceStep(issue(third,right,9)),right)
    val finalB = V::flushB(writer(fourth,right))
    assert(and {
      B::issuePacked(localPair,[B::a,row],false).fifo.length()==1,B::issuePacked(mixed,[B::a,row],false)==mixed,
      oneGrant.device==[owned(oneGrant,right)],oneGrant.ctx.get(left)==initial.ctx.get(left),
      twoGrants.device==[owned(twoGrants,right),owned(twoGrants,left)],
      B::workers(four.ctx.get(left).batch)==4,startWorkers(four,right,B::a)==four,
      foreignWorkers(seven,right)+B::workers(seven.ctx.get(right).batch)==7,
      issue(seven,right,9).device.length()==1,
      issue(cuts,right,9)==cuts,
      parked.writers.get(row).accepted==[100],issue(start,left,8)==start,
      firstB.writers.get(row).accepted==[100,97,116,97,58,32,34,49,49,34,10,10],
      finalB.writers.get(row).accepted==firstB.writers.get(row).accepted,finalB.batch.rows.get(row).sent==4,
      fourth.ctx.get(left)==start.ctx.get(left),fourth.buffers.get(8)==start.buffers.get(8),
      parked.batch.rows.get(row).sent==0,parked.batch.rows.get(row).outbox.foldl([],(xs,p)=>xs.append(p.value))==[0,0],
    })
  }
  run contextDiscardTest = {
    val pending = issue(issue(initial,left,8),right,9)
    val a = owned(pending,left)
    val b = owned(pending,right)
    val withdrawn = revoke(pending,left)
    val done = deviceStep(deviceStep(withdrawn))
    val drained = discard(done,left,a)
    val live = reap(drained,right)
    assert(and {
      discard(withdrawn,left,a)==withdrawn,discard(done,left,b)==done,discard(done,right,b)==done,
      collect(done,left,a,destination(done,8))==done,
      drained.ctx.get(left).batch.fifo==[],drained.ctx.get(left).batch.rows.get(row).phase==B::RowError,
      drained.buffers.get(8).words==[],drained.buffers.get(8).held==[],drained.completed==Set(b),
      drained.ctx.get(right)==done.ctx.get(right),drained.buffers.get(9)==done.buffers.get(9),
      discard(drained,left,a)==drained,live.buffers.get(9).words==[1],staged(live,right)==1,
    })
  }

  // From two already-issued singleton commands, enumerate device service,
  // cancellation, copying and null retirement in every enabled order.
  pure def settlementEdges(s: Board): Set[Board] =
    s.ctx.keys().fold(Set(deviceStep(s)),(states,id)=>{
      if (s.ctx.get(id).borrowed==[]) states else
        states.union(Set(revoke(s,id),reap(s,id),discard(s,id,owned(s,id))))
    }).exclude(Set(s))
  pure def settlementRank(s: Board): int =
    s.ctx.keys().fold(s.device.length(),(n,id)=>{
      val lane = s.ctx.get(id)
      n+lane.borrowed.length()+(if (lane.borrowed!=[] and lane.batch.rows.get(row).phase==B::Decoding) 1 else 0)
    })
  run contextOrdersTest = {
    val start = issue(issue(initial,left,8),right,9)
    val reached = 1.to(6).fold(Set(start),(states,_)=>states.fold(states,(acc,s)=>acc.union(settlementEdges(s))))
    val terminal = reached.filter(s=>settlementEdges(s)==Set())
    assert(and {
      settlementRank(start)==6,
      reached.forall(s=>settlementEdges(s).subseteq(reached) and
        settlementEdges(s).forall(after=>settlementRank(after)<settlementRank(s)) and s.ctx.keys().forall(id=>{
        val lane = s.ctx.get(id)
        val r = lane.batch.rows.get(row)
        val buf = s.buffers.get(if (id==left) 8 else 9)
        val t = owned(start,id)
        val waiting = lane.borrowed!=[]
        val refToken = if (id==left) 0 else 1
        and {
          waiting==(s.device.indices().exists(i=>s.device[i]==t) or s.completed.contains(t)),
          waiting==(lane.batch.fifo!=[]),buf.held==(if (waiting) [t] else []),
          if (waiting or r.phase==B::RowError) buf.words==[] and r.staging==[] else
            buf.words==[refToken] and r.staging.length()==1 and staged(s,id)==refToken,
        }
      })),
      terminal.forall(s=>s.device==[] and s.completed==Set()),
      terminal.map(s=>(s.ctx.get(left).batch.rows.get(row).phase==B::RowError,
                       s.ctx.get(right).batch.rows.get(row).phase==B::RowError))
        ==tuples(Set(false,true),Set(false,true)),
    })
  }
}
