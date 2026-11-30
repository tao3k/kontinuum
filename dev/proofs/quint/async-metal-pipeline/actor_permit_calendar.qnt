// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module actor_permit_calendar {
  import peer_prefix_retirement as F from "./peer_prefix_retirement"
  import selected_decode as D from "./selected_decode"
  import structured_batch as B from "./structured_batch"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_row as R from "./structured_row"
  import structured_writer as W from "./structured_writer"
  import causal_chunk as C from "./causal_chunk"
  // A window is half-open. The controller, device and wire appointments
  // are fixed for one offered plan. Worker ordering is the decision.
  type Lane = Control | Device | Socket
  type Window = {lo:int,hi:int}
  type Appointment = {name:str,lane:Lane,w:Window}
  type Job = {name:str,cost:int,release:int,due:int}
  type Entry = {name:str,w:Window}
  type Path = {end:int,log:List[Entry]}
  type Offer = {fixed:List[Appointment],tokenizer:Window,pageAt:int,bWake:int,feedback:int,
                otherLeases:int,writerHeld:bool}
  pure def window(lo:int,hi:int): Window = {lo:lo,hi:hi}
  pure def at(name:str,lane:Lane,lo:int,hi:int): Appointment = {name:name,lane:lane,w:window(lo,hi)}
  pure def apart(x:Window,y:Window): bool = x.hi<=y.lo or y.hi<=x.lo
  pure val ordinary:Offer={
    fixed:[at("issueA",Control,5,6),at("deviceA",Device,6,10),at("retireA",Control,10,11),at("sealA",Control,14,15),
           at("sealB2",Control,2,3),at("flushB2",Socket,3,4),at("issueB3",Control,7,8),at("deviceB3",Device,10,11),
           at("retireB3",Control,11,12),at("adoptB3",Control,15,16),at("issueB4",Control,18,19),
           at("deviceB4",Device,19,20),at("retireB4",Control,20,21),at("sealB4",Control,22,23),at("flushB4",Socket,23,24)],
    tokenizer:window(11,12),pageAt:16,bWake:0,feedback:3,otherLeases:5,writerHeld:true}
  pure def book(o:Offer): str->Window = o.fixed.indices().fold(Map(),(m,i)=>m.put(o.fixed[i].name,o.fixed[i].w))
  pure def replace(o:Offer,name:str,w:Window): Offer =
    o.with("fixed",o.fixed.foldl([], (xs,x)=>xs.append(if (x.name==name) x.with("w",w) else x)))
  pure def inOrder(w:str->Window,names:List[str]): bool =
    names.indices().forall(i=>i==0 or w.get(names[i-1]).hi<=w.get(names[i]).lo)
  pure def physical(o:Offer): bool = {
    val w=book(o)
    o.writerHeld and o.otherLeases>=0 and o.otherLeases+1+1+1<=8 and
      o.tokenizer.lo>=0 and o.tokenizer.hi>o.tokenizer.lo and o.bWake>=0 and o.pageAt>=0 and o.feedback>0 and
      o.fixed.length()==ordinary.fixed.length() and w.keys()==book(ordinary).keys() and
      o.fixed.indices().forall(i=>{
        val a=o.fixed[i]
        val expected=ordinary.fixed.select(x=>x.name==a.name).head()
        a.lane==expected.lane and a.w.lo>=0 and a.w.hi-a.w.lo==expected.w.hi-expected.w.lo and
          o.fixed.indices().forall(j=>i==j or a.lane!=o.fixed[j].lane or apart(a.w,o.fixed[j].w))
      }) and
      inOrder(w,["issueA","deviceA","retireA","sealA"]) and inOrder(w,["sealB2","flushB2","issueB3",
        "deviceB3","retireB3","adoptB3","issueB4","deviceB4","retireB4","sealB4","flushB4"]) and
      ["B3","B4"].indices().forall(i=>{
        val submit=if (i==0) "issueB3" else "issueB4"
        val gpu=if (i==0) "deviceB3" else "deviceB4"
        val retire=if (i==0) "retireB3" else "retireB4"
        val first=w.get("issueA").hi<=w.get(submit).lo
        first==(w.get("deviceA").hi<=w.get(gpu).lo) and first==(w.get("retireA").hi<=w.get(retire).lo)
      })
  }
  pure def job(name:str,cost:int,release:int,due:int): Job={name:name,cost:cost,release:release,due:due}
  pure def work(o:Offer): (List[Job],List[Job]) = {
    val w=book(o)
    ([job("feedbackA",o.feedback,0,w.get("issueA").lo),job("reviewA",2,w.get("retireA").hi,w.get("sealA").lo)],
     [job("reviewB2",2,o.bWake,w.get("sealB2").lo),job("maskB3",2,w.get("flushB2").hi,w.get("issueB3").lo),
      job("reviewB3",1,w.get("retireB3").hi,w.get("adoptB3").lo),
      job("maskB4",2,if (o.pageAt>w.get("adoptB3").hi) o.pageAt else w.get("adoptB3").hi,w.get("issueB4").lo),
      job("reviewB4",1,w.get("retireB4").hi,w.get("sealB4").lo)])
  }
  pure val seed:Path={end:0,log:[]}
  pure def extend(prev:List[Path],j:Job,hole:Window): List[Path] = {
    if (prev==[] or j.cost<=0) [] else {
      val p=prev.head()
      val t=if (p.end>j.release) p.end else j.release
      val lo=if (apart(window(t,t+j.cost),hole)) t else hole.hi
      val hi=lo+j.cost
      if (hi>j.due) [] else [{end:hi,log:p.log.append({name:j.name,w:window(lo,hi)})}]
    }
  }
  pure def choose(left:List[Path],right:List[Path]): List[Path] =
    if (left==[]) right else if (right==[] or left.head().end<=right.head().end) left else right
  pure def table(a:List[Job],b:List[Job],hole:Window): ((int,int)->List[Path]) =
    range(0,a.length()+1).foldl(Map(),(rows,i)=>range(0,b.length()+1).foldl(rows,(m,j)=>{
      val left=if (i==0) [] else extend(m.get((i-1,j)),a[i-1],hole)
      val right=if (j==0) [] else extend(m.get((i,j-1)),b[j-1],hole)
      m.put((i,j),if (i==0 and j==0) [seed] else choose(left,right))
    }))
  pure def grant(o:Offer): List[Path] = {
    if (not(physical(o))) [] else {
      val jobs=work(o)
      table(jobs._1,jobs._2,o.tokenizer).get((jobs._1.length(),jobs._2.length()))
    }
  }
  // Independent unit-time oracle. The adversary may wait at any free turn,
  // or start one whole ready job. It checks every occupied tick, without
  // using the DP's earliest-start formula or its state merging rule.
  type Cursor = {a:int,b:int,free:int}
  pure def moves(s:Cursor,t:int,a:List[Job],b:List[Job],blackout:Set[int]): Set[Cursor] = {
    val wait=Set(s)
    if (t<s.free) wait else Set(0,1).fold(wait,(out,k)=>{
      val xs=if (k==0) a else b
      val i=if (k==0) s.a else s.b
      if (i>=xs.length()) out else {
        val j=xs[i]
        val finish=t+j.cost
        if (t<j.release or finish>j.due or j.cost<=0 or t.to(finish-1).intersect(blackout)!=Set()) out else
          out.union(Set(if (k==0) {...s,a:s.a+1,free:finish} else {...s,b:s.b+1,free:finish}))
      }
    })
  }
  pure def oracle(a:List[Job],b:List[Job],hole:Window,horizon:int): Set[Cursor] =
    range(0,horizon).foldl(Set({a:0,b:0,free:0}),(states,t)=>states.fold(Set(),(out,s)=>
      out.union(moves(s,t,a,b,hole.lo.to(hole.hi-1)))))
  pure def witness(o:Offer): List[str] = grant(o).head().log.foldl([],(xs,e)=>xs.append(e.name))
  pure def fixedPriority(o:Offer,aFirst:bool): Cursor = {
    val j=work(o)
    range(0,24).foldl({a:0,b:0,free:0},(s,t)=>{
      val options=moves(s,t,j._1,j._2,o.tokenizer.lo.to(o.tokenizer.hi-1))
      val pa=options.filter(u=>u.a>s.a)
      val pb=options.filter(u=>u.b>s.b)
      if (pa!=Set() and (aFirst or pb==Set())) pa.getOnlyElement()
      else if (pb!=Set()) pb.getOnlyElement() else s
    })
  }
  run calendarAdmissionTest = {
    val paths=grant(ordinary)
    val impossible=replace(ordinary,"issueA",window(3,4))
    val j=work(impossible)
    val repaired=0.to(book(impossible).get("deviceA").lo-1).filter(t=>
      grant(replace(impossible,"issueA",window(t,t+1)))!=[])
    assert(and {
      paths.length()==1 and paths.head().end==22,
      witness(ordinary)==["reviewB2","feedbackA","maskB3","reviewA","reviewB3","maskB4","reviewB4"],
      fixedPriority(ordinary,true).b<5 and fixedPriority(ordinary,false).a<2,
      physical(impossible) and grant(impossible)==[] and repaired==Set(5),
      table(j._1,[],impossible.tokenizer).get((2,0))!=[] and table([],j._2,impossible.tokenizer).get((0,5))!=[],
      grant(ordinary.with("pageAt",17))==[], grant(ordinary.with("bWake",1))==[],
      grant(ordinary.with("writerHeld",false))==[] and grant(ordinary.with("otherLeases",6))==[],
      not(physical(replace(ordinary,"retireA",window(11,12)))),
    })
  }
  run calendarOracleTest = {
    val offers=Set(ordinary,replace(ordinary,"issueA",window(3,4)),ordinary.with("pageAt",17),
      ordinary.with("tokenizer",window(4,6)),ordinary.with("feedback",2),ordinary.with("bWake",1))
    assert(offers.forall(o=>{
      val j=work(o)
      val states=oracle(j._1,j._2,o.tokenizer,24)
      val grid=table(j._1,j._2,o.tokenizer)
      grid.keys().forall(k=>{
        val reachable=states.filter(s=>s.a==k._1 and s.b==k._2)
        val v=grid.get(k)
        if (reachable==Set()) v==[] else v.length()==1 and reachable.exists(s=>s.free==v.head().end) and reachable.forall(s=>v.head().end<=s.free)
      })
    }))
  }
  run calendarIdleTest = {
    val a=[job("feedbackA",3,0,5)]
    val b=[job("reviewB2",1,1,2)]
    val hole=window(6,7)
    val p=table(a,b,hole).get((1,1)).head()
    val idle=oracle(a,b,hole,5)
    val eager=moves({a:0,b:0,free:0},0,a,b,Set()).filter(s=>s.a==1)
    assert(and { p.log==[{name:"reviewB2",w:window(1,2)},{name:"feedbackA",w:window(2,5)}],
      idle.contains({a:1,b:1,free:5}),
      eager.forall(s=>moves(s,3,a,b,Set())==Set(s)),
    })
  }
  run calendarDominanceTest = {
    val hole=window(9,10)
    val a=[job("feedbackA",1,3,4)]
    val b=[job("reviewB2",2,0,8),job("maskB3",1,4,5)]
    val v=table(a,b,hole)
    val reachable=oracle(a,b,hole,8)
    assert(reachable.contains({a:1,b:1,free:6}) and reachable.contains({a:1,b:1,free:4}) and
      v.get((1,1)).head().end==4 and v.get((1,2)).head().end==5)
  }

  // Replay the admitted intervals against the symbolically paged decoder,
  // original actor rows and actual byte-writer transitions of the model.
  // The root is already transferred. A's successor mask may be previewed
  // by the worker, then the owner rechecks the accepted parser checkpoint.
  type Operand = {ticket:D::Ticket,input:int,mem:C::Memory}
  type Replay = {s:F::S,preview:List[R::Mask],operand:List[Operand],queued:int->D::Ticket,ids:List[int],privateWords:List[int],
                 words:List[int],frames:List[List[int]],ok:bool}
  pure def serialMask(b:B::S,id:int): B::S = {
    val started=B::startGrantedMask(b,id,true)
    val key=B::binding(b.rows.get(id),id)
    B::scan(range(0,B::shards(id).size()).foldl(started,(u,i)=>B::storeShard(u,id,key,i,
      P::ids.filter(t=>t/R::tokenWidth(key)==i and P::post(key,t)>=0))))
  }
  type RangeWait = {key:R::Key,scope:int,saved:Set[int],mask:R::Mask}
  type Parked = {batch:B::S,waiting:List[RangeWait]}
  pure def saveRange(b:B::S,id:int,scope:int,reported:int,exited:bool,joined:bool): List[RangeWait] = {
    val r=b.rows.get(id)
    if (scope!=reported or not(exited and joined) or r.phase!=B::Masking or r.done==Set() or
        r.done==B::shards(id) or r.mask.length()!=1) [] else
      [{key:B::binding(r,id),scope:scope,saved:r.done,mask:r.mask.head()}]
  }
  // Serialized owner turn. A new, width-one crew can borrow the remaining
  // ranges only after the old scope is gone. The partial mask still belongs
  // to its original row. A replay has no second claim on the worker.
  pure def resumeRanges(s:Parked,id:int,k:RangeWait,caller:int,newGrant:bool): (Parked,List[int]) = {
    val b=s.batch
    val r=b.rows.get(id)
    if (not(newGrant) or s.waiting!=[k] or caller!=id or r.phase!=B::Masking or B::binding(r,id)!=k.key or
        r.mask!=[k.mask] or r.done!=k.saved) (s,[]) else {
      val missing=range(0,B::shards(id).size()).select(i=>not(k.saved.contains(i)))
      val completed=missing.foldl(b,(u,i)=>B::storeShard(u,id,k.key,i,
        P::ids.filter(t=>t/R::tokenWidth(k.key)==i and P::post(k.key,t)>=0)))
      ({batch:B::scan(completed),waiting:[]},missing)
    }
  }
  pure def batch(r:Replay,b:B::S): Replay = r.with("s",F::withBatch(r.s,b))
  pure val rootPacket=F::rootData(F::admitted.link.parent)
  pure val peerPages=C::table.set(52,[0,2,3,4])
  pure val rootOnly=F::enqueue(F::initialBatch,true,false)
  pure val returned=F::reapRoot(F::notice(F::gpuRoot(rootOnly,true,false),rootOnly.link.parent))
  pure val start:Replay={s:returned,preview:[],operand:[],queued:Map(),ids:[],privateWords:[],words:[],frames:[],ok:true}
  run calendarRangeYieldTest = {
    val a=B::a
    // B's solo return is ready while A begins its root mask. IDs in both
    // range 0 and range 3 survive the serial policy at this checkpoint.
    val b=P::retained(P::prepare(D::readyPeer,Set(B::b)),[B::b],Map(B::b->2))
    val begun=B::startGrantedMask(b,a,true)
    val key=B::binding(begun.rows.get(a),a)
    val first=B::publishShard(begun,a,key,0,P::ids.filter(t=>t/R::tokenWidth(key)==0 and P::post(key,t)>=0))
    val wait=saveRange(first,a,8,8,true,true).head()
    val peer=P::take(first,B::b)
    val parked={batch:peer,waiting:[wait]}
    val end=resumeRanges(parked,a,wait,a,true)
    val rebound=parked.with("batch",B::updateRow(peer,a,B::emptyRow(key.ctx.with("incarnation",key.ctx.incarnation+1))))
    val rearmed=parked.with("waiting",[wait.with("scope",9)])
    val active=peer.rows.get(a)
    val lost=parked.with("batch",B::updateRow(peer,a,active.with("mask",[wait.mask.with("allowed",Set())])))
    val advanced=table([job("first range",1,0,1),job("remaining ranges",2,0,4)],
      [job("peer",1,1,2)],window(6,7)).get((2,1))
    val duePeer=[job("peer",1,4,5)]
    val charged=table([job("range and join",4,0,4),job("acquire and finish",4,0,11)],duePeer,window(12,13))
    val atomic=table([job("all ranges",6,0,11)],duePeer,window(12,13))
    assert(and {
      table([job("all ranges",3,0,4)],[job("peer",1,1,2)],window(6,7)).get((1,1))==[],
      advanced.head().end==4,advanced.head().log[1].name=="peer",
      charged.get((2,1)).head().end==9 and atomic.get((1,1)).head().end==11,
      table([job("first range",1,0,1),job("restore and finish",3,0,4)],[job("peer",1,1,2)],window(6,7)).get((2,1))==[],
      first.rows.get(a).done==Set(0),peer.rows.get(B::b).committed==2,end._2==[1,2,3],
      wait.mask.allowed.contains(0) and not(wait.mask.allowed.contains(193)),
      end._1.batch.rows.get(a).mask.head().allowed.contains(193),
      end._1.batch.rows.get(a)==serialMask(b,a).rows.get(a),end._1.batch.rows.get(B::b)==peer.rows.get(B::b),
      saveRange(first,a,8,7,true,true)==[] and saveRange(first,a,8,8,false,true)==[] and saveRange(first,a,8,8,true,false)==[],
      resumeRanges(parked,a,wait,B::b,true)==(parked,[]) and resumeRanges(parked,a,wait,a,false)==(parked,[]),
      resumeRanges(rebound,a,wait,a,true)==(rebound,[]) and resumeRanges(rearmed,a,wait,a,true)==(rearmed,[]),
      resumeRanges(lost,a,wait,a,true)==(lost,[]),
      resumeRanges(end._1,a,wait,a,true)==(end._1,[]) and end._1.waiting==[],
    })
  }
  pure def issue(r:Replay,id:int,ordinal:int,slot:int): Replay = {
    val b=r.s.owner.batch
    val sent=B::issuePackedAt(b,[id],false,slot)
    if (sent.fifo.length()!=b.fifo.length()+1) r.with("ok",false) else
      batch(r,sent).with("queued",r.queued.put(ordinal,B::commandKey(sent.fifo[sent.fifo.length()-1])))
  }
  pure def retire(r:Replay,ordinal:int): Replay = {
    val b=r.s.owner.batch
    if (b.fifo==[] or B::commandKey(b.fifo.head())!=r.queued.get(ordinal) or not(b.fifo.head().signaled))
      r.with("ok",false) else batch(r,B::retire(b))
  }
  pure def apply(r:Replay,name:str): Replay = {
    val b=r.s.owner.batch
    if (not(r.ok)) r
    else if (name=="feedbackA") {
      val a=b.rows.get(B::a)
      if (r.s.rootOffer.length()!=1 or r.s.rootOffer.head().submission!=r.s.link.parent or
          a.phase!=B::Review or a.origin!=[R::sourceAt(r.s.link.parent,1,r.s.link.wait)]) r.with("ok",false) else {
        val review=P::review(b,B::a)
        val preview=serialMask(B::accept(review,B::a),B::a).rows.get(B::a).mask
        batch(r,review).with("preview",preview)
      }
    } else if (name=="issueA") {
      val actual=B::accept(b,B::a)
      val a=actual.rows.get(B::a)
      if (a.phase!=B::NeedMask or a.payloadLimit<0 or r.preview.length()!=1 or
          not(R::eligible(r.preview.head(),B::binding(a,B::a))) or not(a.held) or
          r.s.rootOffer.length()!=1 or a.staging.length()!=1 or a.staging.head().value!=r.s.rootOffer.head().heads[1]) r.with("ok",false)
      else {
        val submitted=issue(batch(r,B::updateRow(actual,B::a,{...a,phase:B::Ready,maskStep:a.pieces,mask:r.preview})),B::a,2,1)
        if (not(submitted.ok)) submitted else
          {...submitted,s:submitted.s.with("rootOffer",[]),preview:[],
            operand:[{ticket:submitted.queued.get(2),input:a.staging.head().value,mem:r.s.rootOffer.head().mem}]}
      }
    } else if (name=="deviceA") {
      val cmds=b.fifo.select(x=>B::commandKey(x)==r.queued.get(2))
      if (r.operand.length()!=1 or cmds.length()!=1 or r.operand.head().ticket!=B::commandKey(cmds.head())) r.with("ok",false) else {
        val op=r.operand.head()
        val step=D::phase(op.mem,[D::row(41,13,op.input)])
        val result=D::rankFirst(cmds.head().packed.head().allowed,D::scoreChoice(step.out[0].h))
        batch(r,B::returnPayload(b,op.ticket,[result])).with("privateWords",D::selectedPrefix(step.mem,2))
      }
    } else if (name=="retireA") {
      val done=retire(r,2)
      if (done.ok) done.with("operand",[]) else done
    }
    else if (name=="reviewA") batch(r,P::review(b,B::a))
    else if (name=="sealA") {
      val a=b.rows.get(B::a)
      val accepted=B::accept(b,B::a)
      if (a.origin!=[R::sourceAt(r.queued.get(2),0,B::binding(a,B::a))] or
          accepted.rows.get(B::a).committed!=2) r.with("ok",false)
      else batch(r,accepted).with("words",r.privateWords).with("privateWords",[])
    }
    else if (Set("reviewB2","reviewB3","reviewB4").contains(name)) batch(r,P::review(b,B::b))
    else if (Set("sealB2","adoptB3","sealB4").contains(name)) {
      val v=b.rows.get(B::b).result.head().value
      batch(r,B::accept(b,B::b)).with("ids",r.ids.append(v))
    } else if (name=="flushB2" or name=="flushB4") {
      val w=if (r.s.writers.keys()==Set()) {batch:b,writers:Map(B::b->W::attachWith(b,B::b,1,11,P::frame))}
        else W::nextCutWith({batch:b,writers:r.s.writers},B::b,P::frame)
      val done=P::flush(w,B::b)
      r.with("s",F::withBatch(r.s,done.batch).with("writers",done.writers)).with("frames",r.frames.append(done.writers.get(B::b).accepted))
    } else if (name=="maskB3" or name=="maskB4") batch(r,serialMask(b,B::b))
    else if (name=="issueB3" or name=="issueB4") issue(r,B::b,if (name=="issueB3") 3 else 4,0)
    else if (name=="deviceB3" or name=="deviceB4") {
      val third=name=="deviceB3"
      val input=r.ids[r.ids.length()-1]
      r.with("s",F::runPeer(r.s,if (third) C::table else peerPages,if (third) 23 else 24,input))
    } else if (name=="retireB3" or name=="retireB4") retire(r,if (name=="retireB3") 3 else 4)
    else r.with("ok",false)
  }
  run calendarOwnershipTest = {
    val pre=apply(start,"feedbackA")
    val b=pre.s.owner.batch
    val a=b.rows.get(B::a)
    val changed=apply(batch(pre,B::updateRow(b,B::a,a.with("payloadLimit",a.payloadLimit+7))),"issueA")
    val stale=pre.preview.head().with("key",pre.preview.head().key.with("attempt",a.attempt+1))
    val denied=apply(pre.with("preview",[stale]),"issueA")
    val foreign=start.with("s",start.s.with("rootOffer",[rootPacket.with("submission",(1,0,34))]))
    assert(changed.ok and changed.s.owner.batch.rows.get(B::a).payloadLimit==a.payloadLimit+7 and
      not(denied.ok) and denied.s==pre.s and denied.queued==Map() and not(apply(foreign,"feedbackA").ok))
  }
  run calendarExecutionTest = {
    val worker=grant(ordinary).head().log
    val fixed=ordinary.fixed.foldl([], (xs,x)=>xs.append({name:x.name,w:x.w}))
    val events=fixed.concat(worker)
    val trace=range(1,25).foldl([start],(xs,t)=>xs.append(events.select(e=>e.w.hi==t)
      .foldl(xs[xs.length()-1],(u,e)=>apply(u,e.name))))
    val end=trace[24]
    val b=end.s.owner.batch
    val logical=C::serial([D::pre,D::peer,D::row(52,23,2),D::row(52,24,end.ids[1])])
    val targetA=C::serial([D::pre,D::peer,D::root,D::row(41,13,rootPacket.heads[1])])
    val aKey=D::after(D::key,P::post(D::key,rootPacket.heads[1]))
    assert(and {end.ok,b.fifo==[],b.rows.get(B::a).committed==2,b.rows.get(B::b).sent==4,
      end.privateWords==[] and end.operand==[] and end.s.rootOffer==[] and end.preview==[],
      trace.indices().forall(t=>trace[t].s.owner.batch.rows.get(B::b).sent==(if (t<4) 0 else if (t<24) 2 else 4) and
        trace[t].s.owner.batch.rows.get(B::a).committed==(if (t<15) 0 else 2) and (trace[t].words==[])==(t<15)),
      end.words==D::logicalPrefix(targetA.mem,2),
      b.rows.get(B::a).outbox[1].value==D::rankFirst(P::ids.filter(t=>P::post(aKey,t)>=0),D::scoreChoice(targetA.out[3].h)),
      end.ids[0]==2 and end.ids[1]==(if (logical.out[2].h%2==0) 193 else 67) and end.ids[2]==(if (end.ids[1]==67) 4 else 3),
      end.frames==[[100,97,116,97,58,32,91,49,50,10,10],[100,97,116,97,58,32,44,49,50,93,10,10]],
      0.to(24).forall(p=>Set(0,1).forall(l=>end.s.peerState.head().get(C::addr(peerPages,l,C::cell(52,p)))==logical.mem.get(C::key(l,C::cell(52,p))))),
      end.queued.get(3)._2==end.queued.get(4)._2 and end.queued.get(3)!=end.queued.get(4),
    })
  }
}
