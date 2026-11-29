// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module forced_span {
  import causal_chunk as C from "./causal_chunk"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import output_domain as D from "./output_domain"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Ticket = (int,int,int)
  type Frame = { key: R::Key, input: int, id: int, byte: int, post: int, cut: bool }
  // A's declared byte vocabulary spells [12]. A duplicate spelling at a
  // different eligible ID invalidates uniqueness. The two-ID cut is visible.
  pure def piece(id: int,alias: bool): int =
    if (id==66 and alias) 91 else if (id>=0 and id<4) [91,49,50,93][id] else -1
  pure def successor(k: R::Key,id: int,alias: bool): int =
    if (not(D::content(k.ctx.domain,id)) or piece(id,alias)<0) -1 else T::byteStep(k.lr,piece(id,alias))
  pure def preview(start: R::Key,previous: int,budget: int,alias: bool,externalAt: int): List[Frame] =
    range(0,budget).foldl({fs:[],key:start,last:previous,stop:false},(s,_)=>{
      val k = s.key
      if (s.stop or k.step==externalAt) s.with("stop",true) else {
        val valid = range(0,k.ctx.domain.rows).select(id=>successor(k,id,alias)>=0)
        if (valid.length()!=1) s.with("stop",true) else {
          val id = valid.head()
          val post = successor(k,id,alias)
          val cut = (k.step+1)%2==0 or post==4
          val f = {key:k,input:s.last,id:id,byte:piece(id,alias),post:post,cut:cut}
          {fs:s.fs.append(f),key:{...k,step:k.step+1,lr:post},last:id,stop:cut}
        }
      }
    }).fs

  // A finite catalog for a single free slot. Each entry is for B plus n
  // forced A positions. The bound includes packing, FIFO service and B's
  // own review. Zero denotes the separately qualified B-only shape.
  pure def grant(limit: int,offer: int -> int,deadline: int): int =
    range(0,limit+1).foldl(-1,(best,n)=>
      if (offer.keys().contains(n) and offer.get(n)>=0 and offer.get(n)<=deadline) n else best)
  pure val costs = Map(0->3,1->5,2->6)
  pure val bInput = {cell:C::cell(52,21),h:23}
  pure def inputs(fs: List[Frame]): List[C::Row] =
    fs.foldl([bInput],(xs,f)=>xs.append({cell:C::cell(41,12+f.key.step),h:f.input}))
  pure val initialMem = C::init((l,c)=>C::addr(C::table,l,c))
  pure def compute(rs: List[C::Row],base: C::Memory,keep: Set[int]): C::State = {
    val order = range(0,rs.length())
    val lower = C::layer(C::table,0,rs,order,rs.indices(),base)
    C::layer(C::table,1,lower.out,order,keep,lower.mem)
  }
  pure def device(rs: List[C::Row]): C::State = compute(rs,initialMem,Set(0))
  pure def peerToken(hidden: int): int = if (hidden%2==0) 193 else 1
  type Phase = Idle | Submitted | Succeeded | Failed | Retired
  type S = {batch:B::S,ticket:Ticket,phase:Phase,fs:List[Frame],peer:R::Key,
            base:C::Memory,soloA:bool,body:List[C::State],ready:bool,offset:int,live:int,scratch:int,sealed:int}
  // An already-complete nursery publication. A delayed or stale preview
  // contributes zero A positions at the protected turn.
  pure def schedule(batch: B::S,offers: List[Frame],deadline: int): S = {
    val a = batch.rows.get(B::a)
    val b = batch.rows.get(B::b)
    val origin = B::binding(a,B::a)
    val witness = if (offers!=[] and offers.head().key==origin and offers.head().input==70) offers else []
    val byteRoom = a.payloadLimit-B::byteCount(a.staging)
    val cap = if (byteRoom<witness.length()) byteRoom else witness.length()
    val n = grant(if (a.pieces==0 and a.phase==B::NeedMask and a.prefixState==B::Resident and (a.held or B::used(a)<1)
        and B::workers(batch)+B::shards(B::a).size()<=7 and R::samePlan(a.ctx,batch.activePlan)
        and cap>0) cap else 0,costs,deadline)
    val seed = {batch:batch,ticket:(batch.instance,0,batch.nextEpoch),phase:Idle,fs:[],peer:B::binding(b,B::b),
                base:initialMem,soloA:false,body:[],ready:false,offset:0,live:0,scratch:0,sealed:0}
    if (n<0 or batch.fifo!=[] or b.pieces!=0) seed else {
      val prepared = T::prepare(batch,Set(B::b))
      if (prepared.rows.get(B::b).phase!=B::Ready or not(R::samePlan(b.ctx,batch.activePlan))) seed else {
        val fs = witness.slice(0,n)
        val marked = B::updateRow(prepared,B::b,prepared.rows.get(B::b).with("phase",B::Decoding))
        val joined = if (fs==[]) marked else B::updateRow(marked,B::a,{...a,phase:B::Decoding,held:true})
        {...seed,batch:joined.with("nextEpoch",batch.nextEpoch+1),phase:Submitted,fs:fs}
      }
    }
  }
  pure def start(batch: B::S,deadline: int): S =
    schedule(batch,preview(B::binding(batch.rows.get(B::a),B::a),70,4,false,-1),deadline)
  pure def signal(s: S,ticket: Ticket,success: bool): S =
    if (s.phase!=Submitted or s.ticket!=ticket) s else {
      val rs = inputs(s.fs)
      {...s,phase:if (success) Succeeded else Failed,body:if (not(success)) [] else
        [if (s.soloA) compute(rs.tail(),s.base,Set()) else compute(rs,s.base,Set(0))]}
    }
  pure def retire(s: S): S = if (s.phase!=Succeeded and s.phase!=Failed) s else {
    val good = s.phase==Succeeded
    val a = s.batch.rows.get(B::a)
    val b = s.batch.rows.get(B::b)
    val peerLive = not(s.soloA) and b.phase==B::Decoding and B::binding(b,B::b)==s.peer and R::samePlan(b.ctx,s.batch.activePlan)
    val bNext = if (not(peerLive)) b else if (not(good)) B::stopCut(b) else
      B::candidate(b,R::sourceAt(s.ticket,0,s.peer),peerToken(s.body.head().out.head().h))
    val owns = s.fs!=[] and a.phase==B::Decoding and B::binding(a,B::a)==s.fs.head().key and R::samePlan(a.ctx,s.batch.activePlan)
    val aNext = if (owns and not(good)) B::stopCut(a) else a
    {...s,phase:Retired,ready:owns and good,live:if (owns and not(good)) s.sealed else s.live,
      scratch:if (owns and not(good)) s.sealed else s.scratch,batch:B::updateRow(B::updateRow(s.batch,B::b,bNext),B::a,aNext)}
  }

  // One finite worker turn. A modulo-six draw over eight words rejects 7.
  // The offset and scratch cursor authenticate duplicate or reordered replies.
  pure def word(cursor: int): int = [7,0,7,2][cursor%4]
  pure def take(s: S,ticket: Ticket,offset: int,ordinal: int,cursor: int,pass: bool): S = {
    val r = s.batch.rows.get(B::a)
    if (not(s.ready) or s.phase!=Retired or ticket!=s.ticket or offset!=s.offset or ordinal!=offset+(if (s.soloA) 0 else 1) or
        cursor!=s.scratch or not(s.fs.indices().contains(offset)) or B::workers(s.batch)>=7) s else {
      val f = s.fs[offset]
      if (B::binding(r,B::a)!=f.key or not(R::samePlan(r.ctx,s.batch.activePlan)) or not(r.held)) s else
      if (word(cursor)>=6) s.with("scratch",cursor+1) else {
        val orig = R::sourceAt(ticket,ordinal,f.key)
        val cand = B::updateRow(s.batch,B::a,B::candidate(r,orig,f.id))
        val observed = successor(f.key,f.id,false)
        val valid = pass and observed>=0 and f.post==observed and f.byte==piece(f.id,false)
        val check = B::deliverReview(B::startCheck(cand,B::a),B::a,[orig],f.id,if (valid) [observed] else [],[f.byte],f.cut)
        val ok = check.rows.get(B::a).reviewed==[f.post]
        val adopted = if (ok) B::accept(check,B::a) else B::reject(check,B::a)
        val end = if (ok) cursor+1 else s.sealed
        {...s,batch:adopted,offset:if (ok) offset+1 else offset,ready:ok and offset+1<s.fs.length(),
          live:end,scratch:end,sealed:if (ok and f.cut) end else s.sealed}
      }
    }
  }
  pure def advance(s: S): S = take(s,s.ticket,s.offset,s.offset+(if (s.soloA) 0 else 1),s.scratch,true)
  // Matched one-step baseline. The retained predecessor and the new ticket
  // supply the second body's input, base memory, parser and entropy position.
  pure def nextSingle(s: S,soloQualified: bool): S = {
    val a = s.batch.rows.get(B::a)
    if (not(soloQualified) or s.phase!=Retired or s.fs.length()!=1 or s.offset!=1 or s.body==[] or
        a.phase!=B::NeedMask or not(a.held) or a.pieces!=1 or a.staging.length()!=1) s else {
      val last = a.staging.head().value
      val fs = preview(B::binding(a,B::a),last,1,false,-1)
      if (fs.length()!=1 or not(R::samePlan(a.ctx,s.batch.activePlan))) s else {
        val marked = B::updateRow(s.batch,B::a,a.with("phase",B::Decoding))
        {...s,phase:Submitted,ticket:(marked.instance,0,marked.nextEpoch),fs:fs,soloA:true,
          batch:marked.with("nextEpoch",marked.nextEpoch+1),base:s.body.head().mem,body:[],offset:0,ready:false}
      }
    }
  }
  pure def readableA(s: S,l: int,pos: int): List[int] = {
    val r = s.batch.rows.get(B::a)
    if (s.fs==[] or pos<12 or pos>=12+r.pieces or pos>=12+s.fs.head().key.step+s.offset or
        s.fs.head().key.ctx!=r.ctx or (r.attempt!=s.fs.head().key.attempt and (s.sealed==0 or pos>=12+r.committed))) []
    else if (pos<12+s.fs.head().key.step) [s.base.get(C::addr(C::table,l,C::cell(41,pos)))]
    else if (s.phase==Retired and s.body!=[]) [s.body.head().mem.get(C::addr(C::table,l,C::cell(41,pos)))] else []
  }
  pure def cancel(s: S): S = {
    val a = s.batch.rows.get(B::a)
    {...s,ready:false,live:s.sealed,scratch:s.sealed,
      batch:B::updateRow(s.batch,B::a,B::stopCut(a).with("attempt",a.attempt+1))}
  }
  pure def bFirst(s: S): S = s.with("batch",T::take(s.batch,B::b))
  pure def bSecond(s: S): S = {
    val nextB = T::prepare(s.batch,Set(B::b))
    s.with("batch",T::take(T::retained(nextB,[B::b],Map(B::b->2)),B::b))
  }
  pure def flush(batch: B::S,id: int): W::World = {
    val writers = B::both.mapBy(i=>W::attachWith(batch,i,1,10+i,T::frame))
    T::flush({batch:batch,writers:writers},id)
  }
  pure val submitted = start(B::prefilled,6)
  pure val fenced = signal(submitted,submitted.ticket,true)
  pure val ready = retire(fenced)

  run spanOperandsTest = {
    val k = B::binding(B::prefilled.rows.get(B::a),B::a)
    val fs = preview(k,70,4,false,-1)
    val rs = inputs(fs)
    val d = device(rs)
    assert(and {
      fs.length()==2,rs.foldl([], (xs,r)=>xs.append(r.h))==[23,70,0],
      fs[0].id==0 and fs[1].id==1 and fs[1].cut,fs[1].key.lr==1,
      preview(k,70,4,true,-1)==[],preview(k,70,4,false,1)==fs.slice(0,1),
      d.out==C::serial(rs).out.slice(0,1),
      0.to(2).forall(n=>{
        val truncated = C::serial(rs.slice(0,n+1)).mem
        truncated.keys().forall(x=>truncated.get(x)==d.mem.get(C::addr(C::table,x._1,C::cell(x._2,x._3))))
      }),
      // Feeding the already predicted ID into its own position poisons KV.
      device([bInput,rs[1].with("h",0),rs[2].with("h",1)]).mem!=d.mem,
    })
  }
  run spanRetirementTest = {
    val one = advance(advance(ready))
    val staged = advance(one)
    val rejected = take(staged,staged.ticket,1,2,3,false)
    val done = advance(staged)
    val late = retire(signal(cancel(submitted),submitted.ticket,true))
    val failed = retire(signal(submitted,submitted.ticket,false))
    assert(and {
      submitted.phase==Submitted,advance(submitted)==submitted,advance(fenced)==fenced,
      signal(submitted,(1,0,99),true)==submitted,retire(ready)==ready,
      one.batch.rows.get(B::a).pieces==1,one.batch.rows.get(B::a).outbox==[],one.live==2 and one.sealed==0,
      staged.scratch==3 and staged.live==2,
      Set(0,1).forall(l=>readableA(one,l,12)==[C::serial(inputs(one.fs.slice(0,1))).mem.get(C::key(l,C::cell(41,12)))]
        and readableA(staged,l,13)==[] and readableA(rejected,l,12)==[] and readableA(ready,l,12)==[]),
      take(staged,staged.ticket,0,1,3,true)==staged,take(staged,staged.ticket,1,1,3,true)==staged,
      take(staged,staged.ticket,1,2,2,true)==staged,
      rejected.batch.rows.get(B::a).pieces==0 and rejected.live==0 and not(rejected.ready),
      advance(cancel(staged)).batch.rows.get(B::a).outbox==[],cancel(staged).live==0,
      done.live==4 and done.sealed==4,advance(done)==done,readableA(done,1,13).length()==1,
      readableA(cancel(done),1,13)==readableA(done,1,13),
      flush(done.batch,B::a).writers.get(B::a).accepted==[100,97,116,97,58,32,91,49,10,10],
      not(late.ready) and late.batch.rows.get(B::b).phase==B::Review,
      not(failed.ready) and failed.batch.rows.get(B::a).phase==B::RowError and failed.batch.rows.get(B::b).phase==B::RowError,
    })
  }
  run spanPeerTest = {
    val parked = advance(ready)
    val peer = bSecond(bFirst(parked))
    val wrote = flush(peer.batch,B::b)
    val broad = start(B::prefilled,6)
    val narrow = start(B::prefilled,5)
    val solo = start(B::prefilled,3)
    val backpressured = B::updateRow(B::prefilled,B::a,B::sealedCuts.rows.get(B::a))
    val oneByte = B::updateRow(B::prefilled,B::a,B::prefilled.rows.get(B::a).with("payloadLimit",1))
    val protected = start(backpressured,6)
    val isolated = bSecond(bFirst(retire(signal(protected,protected.ticket,true))))
    assert(and {
      broad.fs.length()==2,narrow.fs.length()==1,solo.fs==[] and solo.phase==Submitted,start(B::prefilled,2).phase==Idle,
      grant(2,Map(0->3,2->5),5)==2,
      start(oneByte,6).fs.length()==1,schedule(B::prefilled,[],6).phase==Submitted and schedule(B::prefilled,[],6).fs==[],
      schedule(B::prefilled,[ready.fs[1]],6).fs==[],
      wrote.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      wrote.batch.rows.get(B::a)==parked.batch.rows.get(B::a),peer.live==0 and peer.scratch==1,
      B::startMask(backpressured,B::a)==backpressured,protected.phase==Submitted and protected.fs==[],
      flush(isolated.batch,B::b).batch.rows.get(B::b).sent==2,isolated.batch.rows.get(B::a)==backpressured.rows.get(B::a),
    })
  }
  run spanAgainstTwoTicketsTest = {
    val short = start(B::prefilled,5)
    val first = advance(advance(retire(signal(short,short.ticket,true))))
    val second = nextSingle(first,true)
    val good = retire(signal(second,second.ticket,true))
    val split = bFirst(advance(advance(good)))
    val fused = bFirst(advance(advance(advance(advance(ready)))))
    val failed = retire(signal(second,second.ticket,false))
    assert(and {
      first.batch.rows.get(B::a).staging.head().value==0,second.fs.head().input==0,second.fs.head().key.lr==1,
      nextSingle(first,false)==first,second.ticket!=first.ticket,second.live==2,second.scratch==2,second.sealed==0,
      signal(second,first.ticket,true)==second,take(good,first.ticket,0,0,2,true)==good,
      readableA(second,1,12)==readableA(first,1,12),readableA(second,1,13)==[],
      split.body.head().mem==fused.body.head().mem,split.batch.rows==fused.batch.rows,
      split.live==fused.live and split.sealed==fused.sealed,split.live==4,
      split.batch.nextEpoch==fused.batch.nextEpoch+1,
      flush(split.batch,B::a).writers.get(B::a).accepted==flush(fused.batch,B::a).writers.get(B::a).accepted,
      failed.batch.rows.get(B::a).pieces==0 and failed.live==0 and readableA(failed,1,12)==[],
      failed.batch.rows.get(B::b)==first.batch.rows.get(B::b),
    })
  }
}
