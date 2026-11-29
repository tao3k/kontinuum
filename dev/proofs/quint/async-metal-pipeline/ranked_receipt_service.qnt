// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module ranked_receipt_service {
  import ranked_receipt as R from "./ranked_receipt"
  import greedy_score_return as G from "./greedy_score_return"
  import head_routes as H from "./head_routes"
  import structured_batch as B from "./structured_batch"
  import structured_writer as W from "./structured_writer"
  import token_piece_wave as T from "./token_piece_wave"

  pure def raw(t:int,favorite:int): int =
    if (t==favorite) G::inf else if (t==66) 1073741824 else G::sign
  pure def priorities(ds:List[int],width:int,score:int=>int): int->int =
    R::dictionary(ds).mapBy(t=>{
      val k=G::leaf(width,R::dictionary(ds),t,score(t))
      if (k==G::bad) -1 else k
    })
  // The submitted candidate offer uses a dedicated result format. Bind
  // its ordered dictionary and numerical expression to the frozen row.
  // The ordinary batch receives the decoded signed IDs at its ABI boundary.
  type Offer={plan:int,weights:int,expression:int,parentBinary:int,binary:int,rows:int,kind:R::Kind}
  pure def origin(c:B::Command,i:int,e:Offer): R::Origin = {
    val m=c.packed[i]
    {queue:c.instance,slot:c.slot,epoch:c.epoch,ordinal:i,rows:c.packed.length(),
     kind:e.kind,binary:e.binary,cut:m.key.ctx.root,domain:m.key.ctx.weights,width:m.key.ctx.domain.rows,
     ids:range(0,m.key.ctx.domain.rows).select(t=>m.allowed.contains(t))}
  }
  pure def qualify(c:B::Command,e:Offer): List[R::Origin] =
    if (c.prefill or c.entry==[] or not(H::checkedGreedy(c.entry.head().kind)) or
        c.entry.head().binary!=e.parentBinary or c.entry.head().order!=e.expression or
        c.packed.length()!=e.rows or e.kind!=R::RankedSubset or
        c.packed.indices().exists(i=>{
          val m=c.packed[i]
          not(m.key.ctx.checkedScores) or m.key.ctx.plan!=e.plan or m.key.ctx.weights!=e.weights or
            m.key.ctx.order!=e.expression or m.allowed.size()>12
        })) [] else range(0,e.rows).foldl([],(xs,i)=>xs.append(origin(c,i,e)))
  pure def runPeer(world:W::World,physical:int,cap:int,preferred:int): W::World =
    if (physical+10>cap) world else {
      val ready=T::prepare(world.batch,Set(B::b))
      world.with("batch",T::take(T::retained(ready,[B::b],Map(B::b->preferred)),B::b))
    }
  // The two original return words and the ordinary per-row result cells
  // are already funded. Only the retained A summary needs a new cell.
  pure def land(s:B::S,original:B::Command,e:Offer,hold:R::Cell,success:bool): List[(B::S,R::Cell)] =
    if (s.fifo==[]) [] else {
      val c=s.fifo.head()
      val rows=qualify(c,e)
      if (not(c.signaled) or B::commandKey(c)!=B::commandKey(original) or c.packed!=original.packed or
          rows.length()!=2 or hold.source!=rows[1] or not(hold.pinned)) [] else {
        val saved=R::retire(hold,rows[1],c.outputs,success)
        val ids=rows.foldl([],(xs,o)=>{
          val got=if (not(success) or c.outputs.length()!=o.rows) [] else
            R::selectWord(o.ids,c.outputs[o.ordinal],R::dictionary(o.ids))
          xs.append(if (got==[]) -3 else got.head())
        })
        val adapted=s.with("fifo",[c.with("outputs",ids)].concat(s.fifo.tail()))
        [(B::retireWithReceipt(adapted).head()._2,saved)]
      }
    }
  run rankedPeerPressureTest = {
    val issued=G::submit(G::start,[B::b,B::a])
    val cmd=issued.fifo.head()
    val offer={plan:71,weights:G::start.activePlan.weights,expression:18,parentBinary:132,binary:231,rows:2,kind:R::RankedSubset}
    val offers=qualify(cmd,offer)
    val aOrigin=offers[1]
    val words=offers.foldl([],(xs,o)=>{
      val favorite=if (cmd.packed[o.ordinal].key.row==B::a) 0 else 193
      xs.append(R::pack(o.ids,R::order(o.ids,priorities(o.ids,256,t=>raw(t,favorite)))))
    })
    val hold=R::admit(aOrigin,R::dictionary(aOrigin.ids),10,12,4,2,23).head()
    val noticed=B::returnPayload(issued,B::commandKey(cmd),words)
    val published=land(noticed,cmd,offer,hold,true).head()
    val failed=land(noticed,cmd,offer,hold,false).head()
    val poison=R::pack(aOrigin.ids,R::order(aOrigin.ids,priorities(aOrigin.ids,256,
      t=>if (t==66) G::inf+1 else raw(t,0))))
    val faultyScore=land(B::returnPayload(issued,B::commandKey(cmd),[words[0],poison]),cmd,offer,hold,true).head()
    val returned=published._1
    val first=T::take(T::take(returned,B::a),B::b)
    val second=T::retained(T::prepare(first,B::both),[B::a,B::b],Map(B::a->4,B::b->2))
    val sealed=T::take(T::take(second,B::b),B::a)
    val out={batch:sealed,writers:Map(B::a->W::attachWith(sealed,B::a,1,10,T::frame),
                                      B::b->W::attachWith(sealed,B::b,1,11,T::frame))}
    val parked=W::issue(W::service(out,B::a,W::Count(2)),B::a)
    val free=T::flush(parked,B::b)
    val cell=published._2
    val remaining=12+cell.word.length()+(if (cell.pinned) 4 else 0)
    val third=runPeer(free,remaining,23,193)
    val fourth=runPeer(third,remaining,23,3)
    val sent=T::flush(W::nextCutWith(fourth,B::b,T::frame),B::b)
    val deferred=Set(1,66)
    assert(and {
      qualify(B::issuePacked(T::ready,[B::b,B::a],false).fifo.head(),offer)==[] and
        qualify(cmd,offer.with("weights",offer.weights+1))==[] and qualify(cmd,offer.with("kind",R::TokenId))==[],
      land(issued,cmd,offer,hold,true)==[] and land(returned,cmd,offer,hold,true)==[] and
        land(noticed,cmd.with("epoch",cmd.epoch+1),offer,hold,true)==[],
      failed._2.failed and not(failed._2.pinned) and failed._2.word==[] and failed._1.fifo==[] and
        failed._1.rows.get(B::b).phase==B::RowError,
      faultyScore._1.rows.get(B::a).phase==B::RowError and not(faultyScore._2.failed) and
        R::consume(faultyScore._2,aOrigin,Set(1,193),true,true,true)==[1],
      returned.rows.get(B::b).result.head().value==193 and returned.rows.get(B::a).result.head().value==0 and
        cell.source.ordinal==1 and cell.source.ids.length()==4,
      R::consume(cell,aOrigin,deferred,true,true,B::used(free.batch.rows.get(B::a))<1)==[] and
        R::consume(cell,aOrigin,deferred,true,true,true)==[G::serial(256,deferred,t=>raw(t,0),aOrigin.ids)],
      sent.writers.get(B::a)==parked.writers.get(B::a) and sent.batch.rows.get(B::a)==sealed.rows.get(B::a),
      sent.batch.rows.get(B::b).sent==4 and
        sent.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      runPeer(free,12+aOrigin.ids.length(),23,193)==free and runPeer(free,12+4,23,193)==free,
      B::safeWith(sent.batch,T::expected),
    })
  }
  run rankedPhysicalWordsTest = {
    val ds=[193,1,66]
    val masks=R::dictionary(ds).powerset()
    val alphabet=Set(0,G::sign,1,G::inf,G::inf+G::sign,G::inf+1)
    assert(tuples(alphabet,alphabet,alphabet).forall(v=>{
      val img=Map(193->v._1,1->v._2,66->v._3)
      val encoded=R::pack(ds,R::order(ds,priorities(ds,256,t=>img.get(t))))
      masks.forall(m=>R::selectWord(ds,encoded,m)==[G::serial(256,m,t=>img.get(t),ds)])
    }))
  }
}
