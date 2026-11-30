// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module mixed_result {
  import causal_chunk as C from "./causal_chunk"
  import tool_prefill_decode as M from "./tool_prefill_decode"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Item = Sample(int) | Hidden(int)
  type Wait = { row: R::Key, waitId: int, start: int }
  type Receipt = { owner: Wait, extent: int, tail: List[int] }
  type Command = { ticket: C::Ticket, lease: int, owner: Wait, rows: List[C::Cell], sources: List[int] }
  type World = { stream: W::World, current: Wait, permitA: bool, endA: int, endB: int, kv: C::Memory, kept: List[int],
                 pending: List[Receipt], flight: List[Command] }

  // The mask service and causal page tables use the same roots from the start.
  pure val warm = {
    val enc = B::both.fold(B::initial,(s,id) => {
      val r = s.rows.get(id)
      val bound = B::updateRow(s,id,r.with("ctx",r.ctx.with("root",if (id==B::b) M::b.root else M::a(0).root)))
      B::encodeReturn(B::encodeStart(bound,id),id)
    })
    val first = T::retained(T::prepare(B::throughGpu(enc,B::both,true),B::both),[B::b,B::a],Map(B::a->0,B::b->193))
    val following = T::prepare(T::take(T::take(first,B::a),B::b),B::both)
    val second = T::retained(following,[B::a,B::b],Map(B::a->4,B::b->2))
    val sealed = T::take(T::take(second,B::a),B::b)
    val writers = B::both.mapBy(id => W::attachWith(sealed,id,1,10+id,T::frame))
    val parked = W::issue(W::service({batch:sealed,writers:writers},B::a,W::Count(2)),B::a)
    T::flush(parked,B::b)
  }
  pure val initial = {stream:warm,current:{row:B::binding(warm.batch.rows.get(B::a),B::a),waitId:8,start:12},
                      permitA:true,endA:12,endB:21,kv:C::init((l,c)=>C::addr(C::table,l,c)),kept:[],pending:[],flight:[]}
  pure def grant(room: int, receiptCell: bool, hiddenBytes: int): int =
    M::choose(room,2,if (receiptCell) 3 else 0,M::certified(M::plan,3),
      if (hiddenBytes>=4) M::chunks else Set(1,2),true,true)
  // A single FIFO command. Its B-only mask table is the token projection
  // of the mixed layout. The optional second result is an owned hidden vector.
  pure def submit(s: World, room: int, receiptCell: bool, hiddenBytes: int): World = {
    val k = grant(room,receiptCell and s.permitA,hiddenBytes)
    if (k<0 or s.flight!=[] or s.pending!=[] or s.endA!=s.current.start or s.kept!=[]) s else {
      val prepared = T::prepare(s.stream.batch,Set(B::b))
      val issued = B::issuePacked(prepared,[B::b],false)
      if (issued==prepared or issued.fifo.length()!=1) s else {
        val command = issued.fifo.head()
        val layout = {ticket:(1,command.slot,command.epoch),lease:100+command.epoch,owner:s.current,rows:M::packed(k),
                      sources:range(0,k+1).select(i => C::want(k).contains(i))}
        { ...s, stream:s.stream.with("batch",issued),flight:[layout] }
      }
    }
  }
  pure def layers(rows: List[C::Row], keep: Set[int], mem: C::Memory): C::State = {
    val order = range(0,rows.length())
    val first = C::layer(C::table,0,rows,order,rows.indices(),mem)
    C::layer(C::table,1,first.out,order,keep,first.mem)
  }
  pure def embed(token: int): int = if (token==2) 125 else token
  pure def inputs(k: int): List[C::Row] = C::args(k).replaceAt(0,
    {cell:M::b,h:embed(warm.batch.rows.get(B::b).lastWrite[1].value)})
  pure def device(k: int): C::State = layers(inputs(k),C::want(k),initial.kv)
  pure def rank(h: int,t: int): int = (h*t)%31
  pure def sampled(h: int,mask: R::Mask): int =
    mask.allowed.fold(-1,(best,t) => if (best<0 or rank(h,t)>rank(h,best) or
      (rank(h,t)==rank(h,best) and t<best)) t else best)
  pure def encoded(s: World, result: C::State): List[Item] = {
    val mask = s.stream.batch.fifo.head().packed.head()
    range(0,result.out.length()).foldl([], (items,i) => items.append(
      if (i==0) Sample(sampled(result.out[i].h,mask)) else Hidden(result.out[i].h)))
  }
  pure def samples(x: Item): List[int] = match x { Sample(t) => [t] | Hidden(_) => [] }
  pure def hidden(x: Item): List[int] = match x { Sample(_) => [] | Hidden(h) => [h] }

  // The queue owns the original destination. An unrelated await cannot
  // consume it. For its own fence, malformed output retires as a failure.
  pure def retire(s: World,t: C::Ticket,lease: int,out: List[Item]): World = {
    if (s.flight==[] or s.stream.batch.fifo==[]) s else {
      val c = s.flight.head()
      val first = s.stream.batch.fifo.head()
      if (c.ticket!=t or (1,first.slot,first.epoch)!=t or c.lease!=lease) s else {
        val k = c.rows.length()-1
        val expected = if (k==3) [0,k] else [0]
        val intact = c.sources==expected and out.length()==c.sources.length()
        val tokens = if (intact) samples(out[0]) else []
        val finalHidden = if (intact and k==3) hidden(out[1]) else []
        val valid = tokens.length()==1 and (k!=3 or finalHidden.length()==1)
        val batch = B::retire(B::returnPayload(s.stream.batch,t,if (valid) tokens else []))
        val same = c.owner==s.current and c.owner.row==B::binding(batch.rows.get(B::a),B::a) and
          R::samePlan(c.owner.row.ctx,batch.activePlan)
        val receipt = if (valid and k>0 and same)
          [{owner:c.owner,extent:c.rows[k].pos+1,tail:finalHidden}] else []
        { ...s,stream:s.stream.with("batch",batch),flight:[],pending:receipt }
      }
    }
  }
  pure def resumeA(s: World,enteredTarget: bool): World = if (s.pending==[]) s else {
    val r = s.pending.head()
    if (not(s.permitA) or s.current!=r.owner or s.endA!=r.owner.start or r.owner.row!=B::binding(s.stream.batch.rows.get(B::a),B::a) or
        not(R::samePlan(r.owner.row.ctx,s.stream.batch.activePlan)))
      s.with("pending",[])
    else if (enteredTarget) { ...s,endA:r.extent,kept:r.tail,pending:[],permitA:false }
    else { ...s,pending:[],permitA:false }
  }
  pure def adoptA(s: World): World = resumeA(s,true)
  pure def reviewB(s: World): World =
    if (s.stream.batch.rows.get(B::b).phase==B::Review)
      s.with("stream",s.stream.with("batch",T::review(s.stream.batch,B::b))) else s
  pure def acceptB(s: World): World = {
    val prior = s.stream.batch.rows.get(B::b)
    if (prior.phase!=B::Verdict) s else {
      val batch = B::accept(s.stream.batch,B::b)
      { ...s,stream:s.stream.with("batch",batch),endB:s.endB+batch.rows.get(B::b).pieces-prior.pieces }
    }
  }
  pure def takeB(s: World): World = acceptB(reviewB(s))

  // B's next input is its adopted token. Use the KV memory left by the
  // mixed dispatch, then run the actual finite byte grammar and SSE writer.
  pure def returnNextB(s: World): World = {
    val r = s.stream.batch.rows.get(B::b)
    if (r.phase!=B::NeedMask or r.pieces!=3 or r.staging.length()!=1) s else {
      val following = {cell:C::cell(r.ctx.root,s.endB),h:embed(r.staging.head().value)}
      val layer = layers([following],Set(0),s.kv)
      val issued = B::issuePacked(T::prepare(s.stream.batch,Set(B::b)),[B::b],false)
      val cmd = issued.fifo.head()
      val t = sampled(layer.out[0].h,cmd.packed.head())
      val retained = B::retire(B::returnPayload(issued,(1,cmd.slot,cmd.epoch),[t]))
      { ...s,stream:s.stream.with("batch",retained),kv:layer.mem }
    }
  }
  pure def attachB(s: World): World =
    s.with("stream",W::nextCutWith(s.stream,B::b,T::frame))
  pure def nextB(s: World): World = {
    val framed = attachB(takeB(returnNextB(s)))
    framed.with("stream",T::flush(framed.stream,B::b))
  }
  pure def completed(s: World): World = {
    val c = s.flight.head()
    val k = c.rows.length()-1
    val executed = layers(inputs(k),C::want(k),s.kv)
    retire(s.with("kv",executed.mem),c.ticket,c.lease,encoded(s,executed))
  }
  run compactStreamTest = assert(0.to(3).forall(k => {
    val issued = submit(initial,k+1,true,4)
    val ready = completed(issued)
    val third = takeB(ready)
    val done = nextB(third)
    val mask = issued.stream.batch.fifo.head().packed.head()
    val serial = C::serial(inputs(k)).out
    val winner = sampled(serial[0].h,mask)
    val serialNext = C::serial(inputs(k).append({cell:C::cell(52,22),h:embed(winner)})).out[k+1]
    val nextMask = T::prepare(third.stream.batch,Set(B::b)).rows.get(B::b).mask.head()
    val adopted = adoptA(done)
    and {
      grant(k+1,true,4)==k,issued.flight.head().sources==(if (k==3) [0,3] else [0]),
      ready.stream.batch.fifo==[],ready.endA==12,ready.stream.batch.rows.get(B::b).phase==B::Review,
      third.stream.batch.rows.get(B::b).staging.head().value==winner,winner==193,
      sampled(serialNext.h,nextMask)==3,done.stream.batch.rows.get(B::b).lastWrite[1].value==3,
      done.stream.batch.rows.get(B::b).sent==4,done.stream.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      ready.endB==21,third.endB==22,done.endB==23,
      adopted==nextB(takeB(adoptA(ready))),
      adopted==nextB(adoptA(third)),adoptA(adopted)==adopted,
      adopted.endA==12+k,adopted.kept==(if (k==3) [serial[3].h] else []),
      done.stream.writers.get(B::a)==warm.writers.get(B::a),done.stream.batch.rows.get(B::a)==warm.batch.rows.get(B::a),
    }
  }))
  run returnCreditTest = {
    val full = submit(initial,4,true,4)
    val c = full.flight.head()
    val out = encoded(full,device(3))
    val mask = full.stream.batch.fifo.head().packed.head()
    val foreign = full.with("current",full.current.with("waitId",9))
    val ready = completed(full)
    val stale = completed(foreign)
    val late = adoptA(ready.with("current",foreign.current))
    val aborted = resumeA(ready,false)
    val batch = ready.stream.batch
    val rebound = ready.with("stream",ready.stream.with("batch",batch.with("activePlan",
      batch.activePlan.with("weights",batch.activePlan.weights+1))))
    assert(and {
      warm.writers.get(B::a).pending,B::startMask(warm.batch,B::a)==warm.batch,
      0.to(3).forall(bytes => grant(4,true,bytes)==2),grant(4,false,4)==0,submit(initial,0,true,4)==initial,
      adoptA(completed(submit(initial,4,true,3))).endA==14,
      completed(submit(initial,4,false,4)).stream.batch.rows.get(B::b).phase==B::Review,
      retire(full,c.ticket,c.lease+1,out)==full,retire(full,(1,c.ticket._2,c.ticket._3-1),c.lease,out)==full,
      retire(ready,c.ticket,c.lease,out)==ready,stale.pending==[],late.endA==12,late.kept==[],late.permitA,
      not(aborted.permitA),aborted.endA==12,aborted.kept==[],adoptA(aborted)==aborted,
      nextB(takeB(aborted)).stream.batch.rows.get(B::b).sent==4,
      adoptA(rebound).endA==12,adoptA(rebound).kept==[],
      takeB(stale).stream.batch.rows.get(B::b).pieces==3,
      sampled(device(3).out[1].h,mask)==67,mask.allowed.contains(67),out==[Sample(193),Hidden(567)],
      Set([Sample(193)],[Hidden(567),Sample(193)],[Sample(193),Hidden(0),Hidden(0),Hidden(567)]).forall(bad=>{
        val failed = retire(full,c.ticket,c.lease,bad)
        failed.flight==[] and failed.pending==[] and failed.endA==12 and
        failed.stream.batch.fifo==[] and failed.stream.batch.rows.get(B::b).phase==B::RowError
      }),
    })
  }

  // Ordered B dependencies, with every possible positive short-write size.
  // Only A's extent adoption may interleave. Compare complete successor
  // sets, including bytes, custody and actor state; local IO must progress.
  pure def bSteps(s: World): Set[World] = {
    val row = s.stream.batch.rows.get(B::b)
    val writer = s.stream.writers.get(B::b)
    if (row.phase==B::Review) Set(reviewB(s))
    else if (row.phase==B::Verdict) Set(acceptB(s))
    else if (row.pieces==3) Set(returnNextB(s))
    else if (row.committed==4 and writer.key.cutEnd==2) Set(attachB(s))
    else if (writer.key.cutEnd==4 and writer.phase!=W::Flushed)
      W::paths(s.stream).map(w => s.with("stream",w))
    else Set()
  }
  // Check the B-only frontier; commutation covers every insertion of A's
  // idempotent receipt, including after the final flush or no receipt turn.
  run independentOwnersTest = {
    val retired = completed(submit(initial,4,true,4))
    val frontiers = 1.to(20).fold([Set(retired)],(levels,_) =>
      levels.append(levels[levels.length()-1].fold(Set(),(out,s)=>out.union(bSteps(s)))))
    val reached = frontiers.foldl(Set(),(acc,level)=>acc.union(level))
    val stops = reached.filter(s => bSteps(s)==Set())
    assert(and {
      frontiers[19]!=Set(),frontiers[20]==Set(),stops!=Set(),stops.forall(s => s.stream.batch.rows.get(B::b).sent==4),
      reached.forall(s => {
        val edges = bSteps(s)
        val aFirst = adoptA(s)
        and { s.endA==12,s.kept==[],s.stream.writers.get(B::a)==warm.writers.get(B::a),
          aFirst.endA==15,aFirst.kept==[567],adoptA(aFirst)==aFirst,
          not(edges.contains(s)),edges.subseteq(reached),edges.map(adoptA)==bSteps(aFirst) }
      })
    })
  }
}
