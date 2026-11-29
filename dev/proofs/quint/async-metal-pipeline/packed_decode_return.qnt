// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module packed_decode_return {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import weight_view as V from "./weight_view"
  import metal_context_wave as G from "./metal_context_wave"

  // Host prepare starts at row zero. The native count and each accepted
  // ordinal are independent observations. Only accepted offers enter admission.
  pure def issue(s: B::S, pushes: List[(int,int)], nativeCount: int, readers: V::Prepared): V::Flight = {
    val pack = pushes.foldl({ok:true,ids:[]}, (p,reply) =>
      if (reply._2 == -1) p else {ok:p.ok and reply._2 == p.ids.length(),ids:p.ids.append(reply._1)})
    if (not(pack.ok) or nativeCount<1 or nativeCount!=pack.ids.length()) {batch:s,holds:[]}
    else V::command(s,pack.ids,V::keyOf(readers.image),readers)
  }
  pure def catalog(weights: int, widths: List[int]): V::Prepared =
    V::qualify(V::preparedFor(weights,V::Split),
      widths.foldl([], (rs,n) => rs.append(V::makeReader(V::Split,n,true,V::HalfProduct).with("weights",weights))))
  pure val pair = [(B::a,0),(B::b,1)]
  pure def origin(c: B::Command,i: int): R::Origin = R::sourceAt(B::commandKey(c),i,c.packed[i].key)
  type Pending = { flight: V::Flight, revoked: Set[R::Origin] }
  pure def cancel(p: Pending,i: int): Pending = {
    val c = p.flight.batch.fifo.head()
    val ack = origin(c,i)
    val s = p.flight.batch
    val id = ack.key.row
    val r = s.rows.get(id)
    if (B::binding(r,id)!=ack.key or r.phase!=B::Decoding) p else {
      val stopped = B::updateRow(s,id,B::stopCut(r).with("attempt",r.attempt+1))
      {flight:p.flight.with("batch",stopped),revoked:p.revoked.union(Set(ack))}
    }
  }
  // Called on the fenced FIFO head. The host offers its original exclusive
  // lease with the supplied capacity; context_wave covers foreign leases.
  type Collected = { retired: bool, batch: B::S, copied: List[int] }
  pure def collect(p: Pending, arrived: List[R::Origin], capacity: int, success: bool): Collected = {
    val s = p.flight.batch
    val c = s.fifo.head()
    val hold = p.flight.holds.head()
    val covered = c.packed.indices().forall(i => {
      val ack = origin(c,i)
      p.revoked.contains(ack) and arrived.indices().exists(j => arrived[j]==ack)
    })
    if (success and not(covered) and capacity<c.packed.length()) {retired:false,batch:s,copied:[]}
    else {
      val words = if (success and not(covered))
        c.packed.foldl([], (xs,m)=>xs.append(V::pick(hold.image,hold.reader,m))) else []
      {retired:true,batch:B::retire(B::returnPayload(s,hold.ticket,words)),copied:words}
    }
  }

  run packedAdmissionTest = {
    val s = V::opening
    val entries = catalog(s.activePlan.weights,[1,2])
    val decline = [(B::a,-1),(B::b,0)]
    val solo = issue(s,decline,1,entries)
    val cmd = solo.batch.fifo.head()
    val done = collect({flight:solo,revoked:Set()},[],1,true)
    assert(and {
      cmd.packed.length()==1,origin(cmd,0).key.row==B::b,done.copied==[0],
      done.batch.rows.get(B::b).origin==[origin(cmd,0)],
      issue(s,decline,1,catalog(s.activePlan.weights,[2])).holds==[],
      issue(s,decline,2,entries).holds==[],issue(s,[(B::a,-1)],0,entries).holds==[],
      issue(s,[(B::a,0),(B::b,0)],2,entries).holds==[],
      issue(s,[(B::a,0),(B::a,1)],2,entries).holds==[],
    })
  }
  run packedLoadReturnTest = assert(Set(V::ctx.weights,V::ctx.weights+2).forall(w=>{
    val entries = catalog(w,[1,2])
    val base = {flight:issue(V::resident(w),pair,2,entries),revoked:Set()}
    val cmd = base.flight.batch.fifo.head()
    val a = origin(cmd,0)
    val b = origin(cmd,1)
    val expected = if (w==V::ctx.weights) 0 else 1
    val one = cancel(base,0)
    val got = collect(one,[a,a],2,true)
    val reviewed = G::resumeReview(got.batch)
    val second = issue(reviewed,[(B::b,0)],1,entries)
    val sealed = G::resumeReview(collect({flight:second,revoked:Set()},[],1,true).batch)
    val flushed = V::flushB({batch:sealed,writers:Map(B::b->V::writer(sealed,B::b))})
    val afterCopy = got.batch.rows.get(B::b)
    val cancelledLate = B::updateRow(got.batch,B::b,B::stopCut(afterCopy).with("attempt",afterCopy.attempt+1))
    and {
      got.retired, got.copied==[1,expected], got.batch.rows.get(B::a).result==[],
      afterCopy.origin==[b],afterCopy.result.head().value==expected,
      not(collect(one,[a,a],1,true).retired),
      G::resumeReview(cancelledLate)==cancelledLate,
      flushed.batch.rows.get(B::b).sent==2,
      flushed.writers.get(B::b).accepted==[100,97,116,97,58,32,34,48+expected,48+expected,34,10,10],
      flushed.batch.rows.get(B::a).sent==0,
    }
  }))
  run packedReceiptTest = {
    val p = {flight:issue(V::opening,pair,2,catalog(V::ctx.weights,[2])),revoked:Set()}
    val cmd = p.flight.batch.fifo.head()
    val a = origin(cmd,0)
    val b = origin(cmd,1)
    val one = cancel(p,0)
    val both = cancel(one,1)
    val foreign = b.with("ticket",(b.ticket._1+1,b.ticket._2,b.ticket._3))
    val stale = b.with("key",b.key.with("ctx",b.key.ctx.with("incarnation",b.key.ctx.incarnation+1)))
    val wrongIndex = b.with("ordinal",0)
    val drained = collect(both,[b,a],0,true)
    val failed = collect(p,[],0,false)
    assert(and {
      cancel(one,0)==one, cancel(cancel(p,1),0)==both,
      not(collect(one,[a,b],1,true).retired),
      not(collect(both,[a,a,stale,foreign,wrongIndex],1,true).retired),
      collect(both,[a],2,true).copied==[1,0],
      drained.retired,drained.copied==[],drained.batch.fifo==[],drained.batch.rows==both.flight.batch.rows,
      failed.retired,failed.copied==[],failed.batch.fifo==[],failed.batch.rows.get(B::b).result==[],
    })
  }
}
