// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module late_mask_head {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import greedy_score_return as G from "./greedy_score_return"
  import head_routes as H from "./head_routes"
  import token_piece_wave as T from "./token_piece_wave"
  import decode_feedback as D from "./decode_feedback"
  import structured_writer as W from "./structured_writer"

  type Route = Reuse(int) | Reduce(Set[int]) | Ordinary
  pure def headRoute(old:Set[int],winner:int,fresh:Set[int]): Route = {
    val residual=fresh.exclude(old)
    if (winner<0 or not(old.contains(winner)) or not(fresh.contains(winner))) Ordinary
    else if (residual==Set()) Reuse(winner)
    else if (residual.size()+1<fresh.size()) Reduce(residual.union(Set(winner)))
    else Ordinary
  }
  pure def reads(r:Route,allowed:Set[int]): Set[int] = match r {
    | Reuse(_) => Set() | Reduce(ids) => ids | Ordinary => allowed
  }
  pure def result(r:Route,allowed:Set[int],v:int,score:int=>int): int = match r {
    | Reuse(t) => t
    | _ => { val ids=reads(r,allowed)
      G::wire(ids.fold(0,(best,t)=>G::imax(best,G::leaf(v,allowed,t,score(t))))) }
  }
  run lateMaskReferenceTest = {
    val supports=0.to(3).powerset()
    pure def word(style:int,t:int): int =
      if (style==0) (if (t%2==0) G::sign else 0)
      else if (style==1 and t==3) G::inf+1 else if (t==2) G::inf else 1065353216+t
    assert(and {
      tuples(supports,supports,0.to(2)).forall(x=>{
        pure def score(t:int): int = word(x._3,t)
        val win=G::serial(4,x._1,score,[3,2,1,0])
        result(headRoute(x._1,win,x._2),x._2,4,score)==G::serial(4,x._2,score,[1,2,3,0])
      }),
      headRoute(Set(0,1,2),1,Set(0,1))==Reuse(1),
      headRoute(Set(0,1,2),1,Set(0,1,3))==Reduce(Set(1,3)),
      headRoute(Set(0,1),1,Set(1,3))==Ordinary,
      headRoute(Set(0,1),1,Set(0))==Ordinary and headRoute(Set(0,1),-2,Set(0))==Ordinary,
      // Identical old winner and new ID's raw word. Rescoring only the
      // extra ID would miss that the old winner's strength changed.
      Set(1065353216,1077936128).forall(strength=>{
        pure def scores(t:int):int = if (t==1) strength else if (t==3) 1073741824 else 0
        G::serial(4,Set(0,1,2),scores,[0,1,2,3])==1 and
          result(headRoute(Set(0,1,2),1,Set(0,1,3)),Set(0,1,3),4,scores)==
            (if (strength<1073741824) 3 else 1)
      }),
    })
  }

  // Two stronger eager baselines retain either the winner's exact raw
  // word or all words computed for B. Charge new projections from A's
  // actual requests to that retained image, including cache misses.
  pure def cached(v:int,mask:Set[int],requested:Set[int],saved:int->int,score:int=>int): (int,Set[int]) = {
    val missing=requested.exclude(saved.keys())
    val k=requested.fold(0,(best,t)=>G::imax(best,G::leaf(v,mask,t,
      if (saved.keys().contains(t)) saved.get(t) else score(t))))
    (G::wire(k),missing)
  }
  run lateMaskRetentionTest = {
    val old=Set(0,1,193)
    val fresh=old.union(Set(66))
    val wordOnly=Map(193->sampleWord(193))
    val full=old.mapBy(sampleWord)
    val ids=reads(headRoute(old,193,fresh),fresh)
    val reference=G::serial(256,fresh,sampleWord,range(0,256))
    val dropped=Set(0,1)
    assert(and {
      cached(256,fresh,ids,Map(),sampleWord)==(reference,Set(193,66)),
      cached(256,fresh,ids,wordOnly,sampleWord)==(reference,Set(66)),
      cached(256,fresh,fresh,full,sampleWord)==(reference,Set(66)),
      headRoute(old,193,dropped)==Ordinary and cached(256,dropped,dropped,full,sampleWord)==(0,Set()),
      cached(256,fresh,ids,wordOnly,t=>if (t==66) G::inf+1 else sampleWord(t))._1 == -2,
    })
  }

  // The fixture starts at a separately owned post-body checkpoint. A
  // qualified provider materializes an immutable hidden operand for both
  // rows and preserves a distinct state receipt per original ordinal.
  type Stamp={load:int,weights:int,domain:int,version:int,generation:int,head:int,order:int}
  type Cut={body:R::Origin,stamp:Stamp,child:D::Cell}
  type Memo={origin:R::Origin,mask:R::Mask,stamp:Stamp,word:int}
  type Family={batch:B::S,cuts:int->Cut,adopted:int->D::Cell}
  pure def prepared(narrowA:bool,law:D::StateLaw): Family = {
    val ctx=G::start.activePlan.with("stateLaw",D::stateLawId(law))
    val kernels=G::start.catalog.entries.select(e=>e.kind==H::CheckedDense).foldl([],(ls,e)=>
      ls.append({...e,binary:e.binary+30,kind:H::CheckedGather,cap:4}))
    val blank=B::initialize(ctx,{bound:ctx,entries:kernels})
    val id=if (narrowA) B::a else B::b
    val r=blank.rows.get(id)
    val init=B::updateRow(blank,id,r.with("ctx",r.ctx.with("facts",6)))
    val prompts=B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(init,B::a),B::b),B::a),B::b)
    val issued=B::issuePacked(prompts,[B::a,B::b],true)
    val c=issued.fifo.head()
    val retired=B::retire(B::returnPayload(issued,B::commandKey(c),[]))
    val stamp={load:ctx.plan,weights:ctx.weights,domain:3,version:7,generation:4,head:19,order:ctx.order}
    val parents=B::both.mapBy(n=>D::initialCell(law,9))
    {batch:retired,cuts:B::both.mapBy(n=>{body:R::sourceAt(B::commandKey(c),n,c.packed[n].key),
      stamp:stamp,child:D::feed(parents.get(n),ctx.weights,1)}),adopted:parents}
  }
  type HeadIssue={issued:B::S,origin:R::Origin,producer:Cut,mask:R::Mask,binary:int}
  pure def issueLead(f:Family): HeadIssue = {
    val s=G::submit(f.batch,[B::b])
    val c=s.fifo.head()
    {issued:s,origin:R::sourceAt(B::commandKey(c),0,c.packed[0].key),
      producer:f.cuts.get(B::b),mask:c.packed[0],binary:c.entry[0].binary}
  }
  pure def publish(h:HeadIssue,s:B::S,ticket:(int,int,int),words:List[int]): List[Memo] = {
    val retired=B::retireWithReceipt(B::returnPayload(s,ticket,words))
    if (retired==[]) [] else {
      val c=retired[0]._1
      val r=retired[0]._2.rows.get(B::b)
      if (B::commandKey(c)!=ticket or h.origin.ticket!=ticket or c.packed.length()!=1 or words.length()!=1 or
          c.prefill or not(H::checkedGreedy(c.entry.head().kind)) or
          h.mask!=c.packed[0] or h.binary!=c.entry[0].binary or
          not(B::currentResult(retired[0]._2,B::b)) or r.result.length()!=1 or
          r.origin!=[h.origin] or h.producer.body.key!=c.packed[0].key) []
      else [{origin:h.origin,mask:h.mask,stamp:h.producer.stamp,word:r.result[0].value}]
    }
  }
  pure def route(m:Memo,cut:Cut,expected:R::Origin,mask:R::Mask): Route =
    if (m.origin!=expected or m.mask.key!=expected.key or cut.stamp!=m.stamp or
        not(R::samePlan(m.mask.key.ctx,mask.key.ctx)) or m.mask.key.ctx.order!=mask.key.ctx.order or
        not(mask.key.ctx.checkedScores)) Ordinary
    else headRoute(m.mask.allowed,m.word,mask.allowed)
  type Quote={pack:int,gpu:int}
  pure def atHeadVisit(cell:List[Memo],cut:Cut,expected:R::Origin,mask:R::Mask,
      paid:bool,local:int,alt:Quote,solo:Quote): Route =
    if (cell.length()!=1 or not(paid) or Set(local,alt.pack,alt.gpu,solo.pack,solo.gpu).exists(t=>t<0)) Ordinary
    else {
      val r=route(cell[0],cut,expected,mask)
      match r {
        | Reuse(_) => if (local<=solo.pack+solo.gpu) r else Ordinary
        | Reduce(_) => if (alt.pack+alt.gpu<=solo.pack+solo.gpu and alt.gpu<=solo.gpu) r else Ordinary
        | Ordinary => Ordinary
      }
    }
  // Only the current owner's checked cut can consume A's independent
  // checkpoint. A hit never invents an A row in the old B command.
  pure def consume(f:Family,cut:Cut,id:int,origin:R::Origin): Family = {
    val r=f.batch.rows.get(id)
    if (cut!=f.cuts.get(id) or cut.body.key!=B::binding(r,id) or
        r.phase!=B::Review or not(r.held) or r.origin!=[origin] or not(B::currentResult(f.batch,id))) f else {
      val taken=T::take(f.batch,id)
      if (taken.rows.get(id).pieces!=r.pieces+1) f else
        {...f,batch:taken,adopted:f.adopted.set(id,cut.child)}
    }
  }
  pure def land(f:Family,cut:Cut,id:int,token:int): Family = {
    val r=f.batch.rows.get(id)
    if (cut!=f.cuts.get(id) or cut.body.key!=B::binding(r,id) or r.phase!=B::Ready or
        not(r.held) or r.mask.length()!=1 or not(R::eligible(r.mask[0],cut.body.key)) or
        not(r.mask[0].allowed.contains(token))) f else {
      val review=B::candidate(r,cut.body,token)
      consume(f.with("batch",B::updateRow(f.batch,id,review)),cut,id,cut.body)
    }
  }
  pure def sampleWord(t:int): int = if (t==193) G::inf else if (t==66) 1065353216 else 0
  // The priced head-only command retains its frozen list of fetched IDs.
  // The ordinary entry in this abstract batch carries the checked signed
  // result ABI. Eligibility of the reduced numerical kernel is a premise.
  pure def besideB(f:Family,m:Memo,source:R::Origin,acut:Cut): bool = {
    val bb=G::submit(f.batch,[B::b])
    val bc=bb.fifo.head()
    val bt=B::commandKey(bc)
    val aReady=T::prepare(bb,Set(B::a))
    val mask=aReady.rows.get(B::a).mask[0]
    val solo={pack:2,gpu:4}
    val alt={pack:3,gpu:2}
    val r=atHeadVisit([m],acut,source,mask,true,3,alt,solo)
    val token=result(r,mask.allowed,256,sampleWord)
    val bbDone=B::returnPayload(aReady,bt,[2])
    val finished=match r {
      | Reuse(_) => {
        val hit=land(f.with("batch",aReady),acut,B::a,token)
        hit.with("batch",B::retire(B::returnPayload(hit.batch,bt,[2])))
      }
      | _ => {
        val ab=B::issuePackedAt(aReady,[B::a],false,1-bc.slot)
        val aticket=B::commandKey(ab.fifo[1])
        val notice=B::returnPayload(ab,aticket,[token])
        val both=B::retire(B::retire(B::returnPayload(notice,bt,[2])))
        if (B::retire(notice)!=notice) f
        else consume(f.with("batch",both),acut,B::a,R::sourceAt(aticket,0,acut.body.key))
      }
    }
    val done=T::take(finished.batch,B::b)
    val sent=T::flush({batch:done,writers:Map(B::b->W::attachWith(done,B::b,1,11,T::frame))},B::b)
    val alone=T::take(B::retire(bbDone),B::b)
    val single=T::flush({batch:alone,writers:Map(B::b->W::attachWith(alone,B::b,1,11,T::frame))},B::b)
    and {
      atHeadVisit([],acut,source,mask,true,3,alt,solo)==Ordinary and
        atHeadVisit([m],acut,source,mask,false,3,alt,solo)==Ordinary,
      atHeadVisit([m],acut,source,mask,true,7,{pack:1,gpu:5},solo)==Ordinary,
      bt._2==source.ticket._2 and bt!=source.ticket and B::returnPayload(bb,source.ticket,[193])==bb,
      done.rows.get(B::a).pieces==1 and finished.adopted.get(B::a)==acut.child and sent.batch.rows.get(B::b).sent==2 and
        sent.writers.get(B::b).accepted==single.writers.get(B::b).accepted,
      done.nextEpoch-bb.nextEpoch==(if (r==Reuse(193)) 0 else 1),
    }
  }
  run lateMaskActorTest = assert(D::fixtureLaws.forall(law=>Set(false,true).forall(narrow=>{
    val f=prepared(narrow,law)
    val h=issueLead(f)
    val issued=h.issued
    val c=issued.fifo.head()
    val ticket=B::commandKey(c)
    val bcut=f.cuts.get(B::b)
    val acut=f.cuts.get(B::a)
    val bmask=c.packed[0]
    val bword=G::device(256,bmask.allowed,sampleWord,[range(0,256).select(t=>bmask.allowed.contains(t))])
    val reports=publish(h,issued,ticket,[bword])
    if (reports.length()!=1) false else {
      val m=reports[0]
      val reviewed=B::retire(B::returnPayload(issued,ticket,[bword]))
      val bFirst=T::take(reviewed,B::b)
      val ready=T::prepare(bFirst,Set(B::a))
      val amask=ready.rows.get(B::a).mask[0]
      val source=R::sourceAt(ticket,0,c.packed[0].key)
      val chosen=route(m,acut,source,amask)
      val score=result(chosen,amask.allowed,256,sampleWord)
      val serial=G::serial(256,amask.allowed,sampleWord,range(0,256))
      val staged=f.with("batch",ready)
      val after=land(staged,acut,B::a,score)
      val replacement=B::emptyRow(acut.body.key.ctx.with("incarnation",89))
      val reused=staged.with("batch",B::updateRow(ready,B::a,replacement))
      val stopped=staged.with("batch",B::updateRow(ready,B::a,B::stopCut(ready.rows.get(B::a))))
      and {
        c.packed.length()==1 and c.packed[0].key.row==B::b and bFirst.rows.get(B::b).pieces==1,
        bFirst.rows.get(B::a).phase==B::NeedMask and acut.body!=m.origin,
        score==serial and score==193 and after==land(staged,acut,B::a,serial),
        after.batch.rows.get(B::a).pieces==1 and after.adopted.get(B::a)==acut.child and
          after.batch.rows.get(B::b)==bFirst.rows.get(B::b),
        reads(chosen,amask.allowed)==(if (narrow) Set() else Set(66,193)),
        besideB(f.with("batch",bFirst),m,source,acut),
        land(after,acut,B::a,score)==after and land(staged,bcut,B::a,score)==staged and
          land(reused,acut,B::a,score)==reused and land(stopped,acut,B::a,score)==stopped,
        publish(h,issued,(ticket._1,ticket._2,ticket._3+1),[bword])==[] and
          publish(h,issued,ticket,[])==[] and publish(h,issued,ticket,[-2])==[] and
          publish(h.with("mask",amask),issued,ticket,[bword])==[] and
          publish(h.with("binary",h.binary+1),issued,ticket,[bword])==[],
        route(m,acut,m.origin.with("ticket",(ticket._1,ticket._2,ticket._3+1)),amask)==Ordinary and
          route(m,acut.with("stamp",acut.stamp.with("generation",8)),m.origin,amask)==Ordinary,
      }
    }
  })))
}
