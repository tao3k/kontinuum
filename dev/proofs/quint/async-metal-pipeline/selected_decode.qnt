// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module selected_decode {
  import shared_syntax_mask as S from "./shared_syntax_mask"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_writer as W from "./structured_writer"
  import causal_chunk as C from "./causal_chunk"

  type Ticket = (int,int,int)
  type Edge = {after:R::Key,image:int}
  type Book = {owner:R::Key,edges:int->Edge,images:List[Set[int]]}
  pure def after(k:R::Key,q:int): R::Key = {...k,lr:q,step:k.step+1}
  // Build before target scores exist. Only pure successors ahead of the
  // first visible cut are available. Repeated images are interned exactly.
  pure def compile(k:R::Key,preview:Set[int]): Book = {
    val root=S::table(S::view(k))
    val valid=S::residual(k,root).intersect(preview)
    val states=valid.map(id=>S::finish(k,id,root.post.get(id)))
    val syntax=states.mapBy(q=>S::table(S::view(after(k,q))))
    val empty={owner:k,edges:Map(),images:[]}
    range(0,k.ctx.domain.rows).foldl(empty,(book,id)=>
      if (not(valid.contains(id)) or (k.step+1)%2==0) book else {
        val q=S::finish(k,id,root.post.get(id))
        val key=after(k,q)
        val mask=S::residual(key,syntax.get(q))
        val images=if (book.images.indices().exists(i=>book.images[i]==mask)) book.images else book.images.append(mask)
        val index=range(0,images.length()).select(i=>images[i]==mask).head()
        {...book,images:images,edges:book.edges.put(id,{after:key,image:index})}
      })
  }
  pure def exact(book:Book,k:R::Key,preview:Set[int]): bool =
    book.owner==k and book.edges.keys().subseteq(preview) and book.edges.keys().forall(id=>{
      val edge=book.edges.get(id)
      S::serial(k,id)>=0 and (k.step+1)%2!=0 and edge.after==after(k,S::serial(k,id)) and
        book.images.indices().contains(edge.image) and
        book.images[edge.image]==P::ids.filter(t=>S::serial(edge.after,t)>=0)
    })
  pure val readyPeer = P::take(P::retained(P::prepare(S::mixed,Set(B::b)),[B::b],Map(B::b->193)),B::b)
  pure val key = S::original(readyPeer,B::a)
  pure val allIds = P::ids
  pure val book = compile(key,allIds)
  pure def coversCut(attached:Book,k:R::Key,room:int): bool = {
    val firstIds=P::ids.filter(id=>S::serial(k,id)>=0)
    firstIds!=Set() and firstIds==attached.edges.keys() and firstIds.forall(id=>{
      val e=attached.edges.get(id)
      val possible=attached.images[e.image]
      possible!=Set() and possible.forall(t=>
        Set(3,4).contains(S::serial(e.after,t)) and
        S::spelling(S::view(k),id).length()+S::spelling(S::view(e.after),t).length()<=room)
    })
  }
  pure def rankFirst(mask:Set[int],preferred:int): int =
    mask.fold(-1,(best,t)=>if (t==preferred or best<0 or (best!=preferred and t<best)) t else best)

  // Symbolic two-layer model. The flat serial oracle uses logical (root,pos)
  // keys. The device writes actual page addresses in the existing COW fixture.
  pure def row(root:int,pos:int,id:int): C::Row = {cell:C::cell(root,pos),h:id}
  pure val pre=row(52,21,23)
  pure val peer=row(52,22,193)
  pure val root=row(41,12,70)
  pure def phase(mem:C::Memory,rs:List[C::Row]): C::State = {
    val order=range(0,rs.length())
    [0,1].foldl({mem:mem,out:rs},(s,l)=>C::layer(C::table,l,s.out,order,rs.indices(),s.mem))
  }
  pure val base=phase(C::init((l,c)=>C::addr(C::table,l,c)),[pre]).mem
  // The fixture root's serial hidden word is 875. Vary a fixed score bias
  // across worlds so even an excluded preferred ID exercises the selector.
  pure def rootChoice(hidden:int,biasLabel:int): int = (hidden+149+biasLabel)%256
  pure def scoreChoice(hidden:int): int = if (hidden%2==0) 2 else 3
  pure def selectedPrefix(mem:C::Memory,count:int): List[int] =
    range(0,count).foldl([], (xs,i)=>[0,1].foldl(xs,(ys,l)=>ys.append(mem.get(C::addr(C::table,l,C::cell(41,12+i)))) ))
  pure def logicalPrefix(mem:C::Memory,count:int): List[int] =
    range(0,count).foldl([], (xs,i)=>[0,1].foldl(xs,(ys,l)=>ys.append(mem.get(C::key(l,C::cell(41,12+i)))) ))
  type Second = {ticket:Ticket,ordinal:int,parent:int,edge:Edge,id:int}
  type Payload = {submission:Ticket,heads:List[int],next:List[Second],mem:C::Memory,bodyRows:int}
  pure def firstPhase(t:Ticket,preferred:int): Payload = {
    val first=phase(base,[peer,root])
    val bKey=S::original(readyPeer,B::b)
    val b=rankFirst(P::ids.filter(id=>S::serial(bKey,id)>=0),scoreChoice(first.out[0].h))
    val a=rankFirst(S::residual(key,S::table(S::view(key))),rootChoice(first.out[1].h,preferred))
    {submission:t,heads:[b,a],next:[],mem:first.mem,bodyRows:2}
  }
  pure def feedback(first:Payload,attached:Book): Payload = {
    val a=first.heads[1]
    if (not(attached.edges.keys().contains(a))) first else {
      val e=attached.edges.get(a)
      val second=phase(first.mem,[row(41,13,a)])
      val tok=rankFirst(attached.images[e.image],scoreChoice(second.out.head().h))
      {...first,mem:second.mem,bodyRows:3,next:[{ticket:first.submission,ordinal:2,parent:a,edge:e,id:tok}]}
    }
  }
  pure def device(t:Ticket,attached:Book,preferred:int): Payload = feedback(firstPhase(t,preferred),attached)
  // An eager competitor uses one level-ordered launch per layer. Each child
  // has a private cell at position 13 and reads the same materialized root.
  pure def eagerAddr(l:int,c:C::Cell): C::Key =
    if (c.root>=1000 and c.pos==13) (l,c.root,13)
    else C::addr(C::table,l,if (c.root>=1000) C::cell(41,c.pos) else c)
  pure def eager(t:Ticket,attached:Book,preferred:int): Payload = {
    val rs=range(0,key.ctx.domain.rows).select(i=>attached.edges.keys().contains(i))
      .foldl([peer,root],(xs,i)=>xs.append(row(1000+i,13,i)))
    val result=[0,1].foldl({mem:base,out:rs},(s,l)=>{
      val mem=s.out.foldl(s.mem,(m,r)=>m.put(eagerAddr(l,r.cell),C::project(l,r)))
      val rows=s.out.foldl([], (xs,r)=>xs.append(C::finish(r,C::prefix(r,l,mem,eagerAddr))))
      {mem:mem,out:rows}
    })
    val bKey=S::original(readyPeer,B::b)
    val b=rankFirst(P::ids.filter(i=>S::serial(bKey,i)>=0),scoreChoice(result.out[0].h))
    val a=rankFirst(S::residual(key,S::table(S::view(key))),rootChoice(result.out[1].h,preferred))
    if (not(attached.edges.keys().contains(a))) {submission:t,heads:[b,a],next:[],mem:result.mem,bodyRows:rs.length()}
    else {
      val e=attached.edges.get(a)
      val winner=result.out.select(r=>r.cell.root==1000+a).head()
      val id=rankFirst(attached.images[e.image],scoreChoice(winner.h))
      // Normalize the selected logical view for comparison. A native entry
      // must price making that view usable by the following ordinary step.
      val mem=[0,1].foldl(result.mem,(m,l)=>m.put(C::addr(C::table,l,C::cell(41,13)),m.get(eagerAddr(l,winner.cell))))
      {submission:t,heads:[b,a],next:[{ticket:t,ordinal:2,parent:a,edge:e,id:id}],mem:mem,bodyRows:rs.length()}
    }
  }
  pure def oracle(preferred:int): Payload = {
    val t=(readyPeer.instance,0,readyPeer.nextEpoch)
    val start=C::serial([pre,peer,root])
    val bKey=S::original(readyPeer,B::b)
    val b=rankFirst(P::ids.filter(id=>P::post(bKey,id)>=0),scoreChoice(start.out[1].h))
    val a=rankFirst(P::ids.filter(id=>P::post(key,id)>=0),rootChoice(start.out[2].h,preferred))
    val branch=after(key,P::post(key,a))
    val end=C::serial([pre,peer,root,row(41,13,a)])
    val id=rankFirst(P::ids.filter(t=>P::post(branch,t)>=0),scoreChoice(end.out[3].h))
    {submission:t,heads:[b,a],next:[{ticket:t,ordinal:2,parent:a,edge:{after:branch,image:0},id:id}],mem:end.mem,bodyRows:3}
  }

  // Each finished ticket retains its result and private writes until its
  // original actor adopts them. A prefix may land without its second row.
  pure val issued=B::issuePacked(P::prepare(readyPeer,B::both),[B::b,B::a],false)
  pure val ticket=B::commandKey(issued.fifo.head())
  pure def receive(s:B::S,callback:Ticket,v:Payload): B::S =
    if (s.fifo==[] or v.submission!=callback or B::commandKey(s.fifo.head())!=callback) s
    else B::retire(B::returnPayload(s,callback,v.heads))
  pure def stopA(s:B::S): B::S = {
    val a=s.rows.get(B::a)
    B::updateRow(s,B::a,B::stopCut(a).with("attempt",a.attempt+1))
  }
  type Landing = {batch:B::S,kv:List[int],origin:List[R::Origin],parent:int}
  pure def revoke(s:Landing): Landing =
    {batch:stopA(s.batch),kv:if (s.batch.rows.get(B::a).committed>=2) s.kv else [],origin:[],parent:-1}
  pure def landFirst(s:B::S,issuedTicket:Ticket,v:Payload): Landing = {
    val a=s.rows.get(B::a)
    val source=R::sourceAt(issuedTicket,1,key)
    val initial={batch:s,kv:[],origin:[],parent:-1}
    if (issuedTicket!=v.submission or a.phase!=B::Review or a.origin!=[source] or S::original(s,B::a)!=key or
        a.result.length()!=1 or a.result.head().value!=v.heads[1]) initial else {
      val checked=P::take(s,B::a)
      if (checked.rows.get(B::a).pieces!=key.step+1) initial.with("batch",checked)
      else {batch:checked,kv:selectedPrefix(v.mem,1),origin:[source],parent:v.heads[1]}
    }
  }
  pure def landSecond(s:Landing,v:Payload): Landing = {
    val rowA=s.batch.rows.get(B::a)
    if (s.origin==[] or v.next.length()!=1 or rowA.phase!=B::NeedMask or not(rowA.held)) s else {
      val frame=v.next.head()
      val original=s.origin.head()
      if (original.ticket!=v.submission or original.ticket!=frame.ticket or frame.ordinal!=2 or frame.parent!=s.parent or rowA.staging==[] or
          rowA.staging[rowA.staging.length()-1].value!=frame.parent or S::original(s.batch,B::a)!=frame.edge.after or
          not(R::samePlan(frame.edge.after.ctx,s.batch.activePlan))) s else {
        val observed=R::sourceAt(frame.ticket,frame.ordinal,frame.edge.after)
        val pending=B::updateRow(s.batch,B::a,B::candidate(rowA,observed,frame.id))
        val checked=P::take(pending,B::a)
        if (checked.rows.get(B::a).committed!=original.key.step+2) s
        else {batch:checked,kv:selectedPrefix(v.mem,2),origin:[],parent:-1}
      }
    }
  }
  pure def flush(s:B::S,id:int): W::World =
    P::flush({batch:s,writers:Map(id->W::attachWith(s,id,1,10+id,P::frame))},id)

  type Route = Park | PeerOnly | FirstWave | Eager | Selected
  // Finite service quotes in controller turns. Both two-decision entries
  // promise the same eager-state cut and charge the peer to whole-command
  // completion plus review and local flush. Two serial host waves qualify
  // B on the first wave and determine A's second operand on its return.
  pure def grant(attached:Book,preview:Set[int],ready:bool,specialized:bool,tree:bool,cap:int,
                 other:int,older:int,due:int): Route = {
    val room=due-older-2
    if (older<0 or other<0 or other+3>7 or cap<1) Park
    else {
      val pair=other+4<=7 and cap>=2
      val complete=ready and exact(attached,key,preview) and coversCut(attached,key,readyPeer.rows.get(B::a).payloadLimit)
      if (pair and complete and specialized and cap>=3 and room>=7) Selected
      else if (pair and complete and tree and cap>=2+attached.edges.keys().size() and room>=5) Eager
      else if (pair and room>=3) FirstWave else if (room>=2) PeerOnly else Park
    }
  }
  pure def runPeer(route:Route,attached:Book,preferred:int): W::World = {
    val empty={batch:readyPeer,writers:Map()}
    if (route==Park) empty else if (route==PeerOnly) {
      val one=P::prepare(readyPeer,Set(B::b))
      val b=rankFirst(one.rows.get(B::b).mask.head().allowed,scoreChoice(phase(base,[peer]).out.head().h))
      flush(P::take(P::retained(one,[B::b],Map(B::b->b)),B::b),B::b)
    } else {
      val payload=if (route==Selected) device(ticket,attached,preferred)
        else if (route==Eager) eager(ticket,attached,preferred) else device(ticket,compile(key,Set()),preferred)
      flush(P::take(receive(issued,ticket,payload),B::b),B::b)
    }
  }

  run selectedDictionaryTest = {
    val a=book.edges
    val changed=key.with("ctx",key.ctx.with("facts",5))
    val incomplete=compile(key,allIds.exclude(Set(193)))
    val boundary=compile(key.with("step",1),allIds)
    val wrong=book.with("edges",a.set(0,a.get(1)))
    val choices=Set(0,1,193)
    // Static alternative plans allocate a root plus one eagerly computed
    // child per supported first ID. Enumerate every subset under the same cap.
    assert(and {
      exact(book,key,allIds),coversCut(book,key,4),not(coversCut(book,key,3)),
      not(exact(book,changed,allIds)),not(exact(wrong,key,allIds)),
      not(exact(book,key,allIds.exclude(Set(193)))),boundary.edges.keys()==Set(),
      a.keys()==choices,not(a.keys().contains(66)),compile(changed,allIds).edges.keys()==choices.union(Set(66)),
      a.get(193).image==a.get(1).image,book.images.length()==2,book.images[a.get(0).image]==Set(4),
      book.images[a.get(193).image]==Set(2,3),incomplete.edges.keys()==Set(0,1),
      choices.powerset().forall(rows=>choices.forall(id=>rows.contains(id))==(rows.size()+1>=4)),
    })
  }
  run selectedStateTest = {
    val missing=compile(key,allIds.exclude(Set(193)))
    assert(and {
      Set(0,1,66,193).forall(want=>{
        val v=device(ticket,book,want)
        val packed=eager(ticket,book,want)
        val serial=oracle(want)
        val landed=landSecond(landFirst(receive(issued,ticket,v),ticket,v),v)
        val words=landed.batch.rows.get(B::a).outbox
        val ref=serial.next.head()
        val referenceRoot=P::take(P::retained(P::prepare(readyPeer,B::both),[B::b,B::a],
          Map(B::a->serial.heads[1],B::b->serial.heads[0])),B::a)
        val reference=P::take(P::retained(P::prepare(referenceRoot,Set(B::a)),[B::a],Map(B::a->ref.id)),B::a)
        v.bodyRows==3 and packed.bodyRows==5 and v.heads==packed.heads and v.next==packed.next and
          selectedPrefix(packed.mem,2)==selectedPrefix(v.mem,2) and
          v.heads==serial.heads and v.next.head().id==ref.id and
          landed.kv==logicalPrefix(serial.mem,2) and words.foldl([],(xs,p)=>xs.append(p.value))==[v.heads[1],ref.id] and
          landed.batch.rows.get(B::a)==reference.rows.get(B::a) and
          flush(landed.batch,B::a).writers.get(B::a).accepted==flush(reference,B::a).writers.get(B::a).accepted
      }),
      [1,193].indices().forall(i=>{
        val v=device(ticket,book,[1,193][i])
        val landed=landSecond(landFirst(receive(issued,ticket,v),ticket,v),v)
        v.next.head().id==3 and W::fixture(landed.batch.rows.get(B::a).outbox)==[91,49,50,93] and
          landed.kv.slice(2,4)==[[20,887],[367,620]][i]
      }),
      Set(0,1,193).forall(want=>{
        val v=device(ticket,missing,want)
        val landed=landSecond(landFirst(receive(issued,ticket,v),ticket,v),v)
        val serial=oracle(want)
        if (want!=193) landed.kv==logicalPrefix(serial.mem,2) else {
          val resumedBody=phase(v.mem,[row(41,13,landed.parent)])
          val checkedMask=P::prepare(landed.batch,Set(B::a))
          val id=rankFirst(checkedMask.rows.get(B::a).mask.head().allowed,scoreChoice(resumedBody.out.head().h))
          val resumed=P::take(P::retained(checkedMask,[B::a],Map(B::a->id)),B::a)
          v.bodyRows==2 and v.next==[] and landed.kv==logicalPrefix(serial.mem,1)
            and id==serial.next.head().id and selectedPrefix(resumedBody.mem,2)==logicalPrefix(serial.mem,2)
            and landed.batch.rows.get(B::a).outbox==[] and resumed.rows.get(B::a).committed==2
        }
      }),
    })
  }
  run selectedPeerBudgetTest = {
    val short=compile(key,Set(0,1))
    val changed=compile(key.with("ctx",key.ctx.with("facts",5)),allIds)
    val options=[grant(book,allIds,true,true,true,5,3,0,9),grant(book,allIds,true,true,true,5,3,0,7),
      grant(book,allIds,true,true,true,3,3,0,7),grant(book,allIds,true,true,true,3,4,0,9)]
    val reference=runPeer(PeerOnly,book,193)
    assert(and {
      options==[Selected,Eager,FirstWave,PeerOnly],
      grant(book,allIds,true,true,true,3,3,0,9)==Selected,grant(book,allIds,true,false,true,5,3,0,9)==Eager,
      grant(book,allIds,true,true,true,5,3,3,9)==FirstWave,grant(book,allIds,true,true,true,5,3,5,9)==PeerOnly,
      grant(book,allIds,true,true,true,5,3,6,9)==Park,grant(book,allIds,true,true,true,5,5,0,12)==Park,
      grant(book,allIds,false,true,true,5,3,0,9)==FirstWave,grant(short,allIds,true,true,true,5,3,0,9)==FirstWave,
      grant(changed,allIds,true,true,true,5,3,0,9)==FirstWave,
      grant(book,allIds.exclude(Set(193)),true,true,true,5,3,0,9)==FirstWave,
      reference.batch.rows.get(B::b).sent==2,reference.writers.get(B::b).phase==W::Flushed,
      options.indices().forall(i=>{
        val actual=runPeer(options[i],book,193)
        actual.batch.rows.get(B::b)==reference.batch.rows.get(B::b) and
          actual.writers.get(B::b)==reference.writers.get(B::b)
      }),
    })
  }
  run selectedCancellationTest = {
    val v=device(ticket,book,193)
    val stale=(ticket._1,ticket._2,ticket._3+1)
    val fenced=receive(issued,ticket,v)
    val cancelled=stopA(issued)
    val late=receive(cancelled,ticket,v)
    val first=landFirst(fenced,ticket,v)
    val revoked=revoke(first)
    val done=landSecond(first,v)
    val frame=v.next.head()
    val retry=receive(B::issuePackedAt(P::prepare(readyPeer.with("nextEpoch",stale._3),B::both),
      [B::b,B::a],false,stale._2),stale,device(stale,book,193))
    val other=landFirst(retry,stale,device(stale,book,193))
    assert(and {
      issued.rows.get(B::a).outbox==[],receive(issued,stale,v)==issued,
      receive(issued,ticket,device(stale,book,193))==issued,receive(fenced,ticket,v)==fenced,
      landFirst(late,ticket,v).kv==[] and late.rows.get(B::a)==cancelled.rows.get(B::a),
      first.batch.rows.get(B::a).outbox==[] and first.kv.length()==2,
      landSecond(revoked,v)==revoked and revoked.batch.rows.get(B::a).outbox==[],
      landSecond(first,v.with("next",[frame.with("parent",1)]))==first,
      landSecond(first,v.with("next",[frame.with("ordinal",1)]))==first,
      first.origin.head().ticket!=other.origin.head().ticket and landSecond(other,v)==other,
      landSecond(done,v)==done and done.batch.rows.get(B::a).committed==2,
      flush(P::take(late,B::b),B::b).writers.get(B::b)==runPeer(PeerOnly,book,193).writers.get(B::b),
    })
  }
  // Enumerate every gap for cancellation and each possible B writer turn
  // following retirement. Neither device phase alone releases the FIFO slot.
  run selectedPhaseRaceTest = {
    val standalone=runPeer(PeerOnly,book,193).writers.get(B::b)
    val seed={batch:issued,kv:[],origin:[],parent:-1}
    val start={owner:seed,data:firstPhase(ticket,193),writer:[],retired:false,safe:true}
    val traces=Set(3,4,5).map(peerAt=>[0,1,2,3,4].slice(0,peerAt).append(5).concat([0,1,2,3,4].slice(peerAt,5)))
      .fold(Set(),(orders,p)=>orders.union(0.to(p.length()).map(i=>p.slice(0,i).append(6).concat(p.slice(i,p.length())))))
    assert(traces.size()==21 and traces.forall(order=>{
      val out=order.foldl(start,(s,i)=>{
        val a=s.owner
        val u=if (i==0) s.with("data",feedback(s.data,book))
        else if (i==1) s.with("owner",a.with("batch",B::returnPayload(a.batch,ticket,s.data.heads)))
        else if (i==2) {...s,retired:true,owner:a.with("batch",B::retire(a.batch))}
        else if (i==3) s.with("owner",landFirst(a.batch,ticket,s.data))
        else if (i==4) s.with("owner",landSecond(a,s.data))
        else if (i==5) {
          val written=flush(P::take(a.batch,B::b),B::b)
          {...s,owner:a.with("batch",written.batch),writer:[written.writers.get(B::b)]}
        } else s.with("owner",revoke(a))
        val batch=u.owner.batch
        val custody=B::freeSlot(batch,ticket._2)==u.retired
        val unpublished=u.retired or (batch.rows.get(B::a).outbox==[] and u.owner.kv==[] and
          batch.rows.get(B::b).outbox==[] and u.writer==[])
        u.with("safe",s.safe and custody and unpublished)
      })
      val sealed=order.indices().exists(i=>order[i]==4 and order.slice(i+1,order.length()).indices().exists(j=>order[i+1+j]==6))
      val rowA=out.owner.batch.rows.get(B::a)
      out.safe and out.writer==[standalone] and out.retired and out.owner.batch.fifo==[] and
        out.owner.kv.length()==(if (sealed) 4 else 0) and rowA.committed==(if (sealed) 2 else 0) and
        rowA.outbox.length()==rowA.committed and rowA.staging==[]
    }))
  }
}
