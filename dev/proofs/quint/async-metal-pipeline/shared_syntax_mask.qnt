// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shared_syntax_mask {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import output_domain as D from "./output_domain"
  import token_piece_wave as P from "./token_piece_wave"
  import mask_notification as N from "./mask_notification"
  import structured_writer as W from "./structured_writer"
  import causal_chunk as C from "./causal_chunk"

  type View = {tokenizer:int,grammar:int,parser:int,domain:D::Domain,bytePolicy:int}
  pure def view(k:R::Key): View =
    {tokenizer:k.ctx.tokenizer,grammar:k.ctx.grammar,parser:k.lr,domain:k.ctx.domain,
      bytePolicy:if (k.ctx.grammar==8) k.ctx.facts else 0}
  pure def spelling(v:View,t:int): List[int] =
    if (v.tokenizer==4 and t==66) [50] else P::spelling(v.parser,t)
  pure def step(v:View,q:int,b:int): int =
    if ((v.grammar==9 or (v.grammar==8 and v.bytePolicy==6)) and q==0 and b==91) -1 else P::byteStep(q,b)
  type Table = {post:int->int,edges:int}
  pure def table(v:View): Table = {
    val tokens=P::ids.filter(t=>D::content(v.domain,t) and spelling(v,t)!=[])
    val prefixes=tokens.fold(Set(),(xs,t)=>{
      val bytes=spelling(v,t)
      1.to(bytes.length()).fold(xs,(ps,n)=>ps.union(Set(bytes.slice(0,n))))
    })
    val depth=prefixes.fold(0,(n,p)=>if (p.length()>n) p.length() else n)
    val walk=range(1,depth+1).foldl((Map([]->v.parser),0),(s,n)=>
      prefixes.filter(p=>p.length()==n).fold(s,(acc,p)=>{
        val parent=p.slice(0,n-1)
        if (not(acc._1.keys().contains(parent)) or acc._1.get(parent)<0) acc else
          (acc._1.put(p,step(v,acc._1.get(parent),p[n-1])),acc._2+1)
      }))
    val posts=tokens.fold(Map(),(m,t)=>{
      val bytes=spelling(v,t)
      if (walk._1.keys().contains(bytes) and walk._1.get(bytes)>=0) m.put(t,walk._1.get(bytes)) else m
    })
    {post:posts,edges:walk._2}
  }
  pure def finish(k:R::Key,t:int,q:int): int =
    if (t==66 and k.ctx.facts==6) -1 else q
  pure def residual(k:R::Key,u:Table): Set[int] = u.post.keys().filter(t=>finish(k,t,u.post.get(t))>=0)
  // Independent per-ID scalar reference for all fixture revisions.
  pure def serial(k:R::Key,t:int): int = {
    val v=view(k)
    val bytes=spelling(v,t)
    if (not(D::content(v.domain,t)) or bytes==[]) -1 else finish(k,t,bytes.foldl(v.parser,(q,b)=>step(v,q,b)))
  }
  pure def original(batch:B::S,id:int): R::Key = B::binding(batch.rows.get(id),id)
  pure val mixed: B::S = {
    val a=B::prefilled.rows.get(B::a)
    B::updateRow(B::prefilled,B::a,a.with("ctx",a.ctx.with("facts",6)))
  }
  run syntaxSemanticTest = {
    val a=original(mixed,B::a)
    val b=original(mixed,B::b)
    val compiled=table(view(b))
    val tok=b.with("ctx",b.ctx.with("tokenizer",4))
    val hole=b.with("ctx",b.ctx.with("domain",b.ctx.domain.with("controls",Set(66))))
    val grammar=b.with("ctx",b.ctx.with("grammar",9))
    val earlyA=a.with("ctx",a.ctx.with("grammar",8))
    val earlyB=b.with("ctx",b.ctx.with("grammar",8))
    assert(and {
      view(a)==view(b),a!=b,compiled.edges==6,compiled.post.keys()==Set(0,1,66,193),
      residual(a,compiled)==Set(0,1,193),residual(b,compiled)==Set(0,1,66,193),
      view(earlyA)!=view(earlyB),serial(earlyA,1)<0,serial(earlyB,1)==2,
      residual(earlyA,table(view(earlyB))).contains(1),
      Set(a,b,tok,hole,grammar,earlyA,earlyB,b.with("lr",3)).forall(k=>{
        val shared=table(view(k))
        P::ids.forall(t=>if (shared.post.keys().contains(t)) finish(k,t,shared.post.get(t))==serial(k,t) else serial(k,t)<0)
      }),
      serial(tok,66)<0,serial(hole,66)<0,serial(grammar,1)<0,
      table(view(b.with("lr",3))).post.get(193)!=compiled.post.get(193) or
        spelling(view(b.with("lr",3)),193)!=spelling(view(b),193),
    })
  }

  type Phase = Empty | Building | Published | Draining
  type Ticket = {slot:int,epoch:int,syntax:View}
  type Sub = {ticket:Ticket,wait:R::Key,serial:int}
  type S = {batch:B::S,nextSub:int,ticket:Ticket,phase:Phase,worker:bool,subs:int->Sub,table:Table}
  pure val blank = {post:Map(),edges:0}
  pure def init(batch:B::S): S = {batch:batch,nextSub:1,ticket:{slot:0,epoch:0,syntax:view(original(batch,B::b))},
    phase:Empty,worker:false,subs:Map(),table:blank}
  pure def charge(s:S,other:int): int = B::workers(s.batch)+other+(if (s.worker) 1 else 0)
  pure def attach(s:S,id:int,other:int,reserve:int): S = {
    val row=s.batch.rows.get(id)
    val k=original(s.batch,id)
    val fresh=s.phase==Empty
    val ticket=if (fresh) {slot:0,epoch:s.ticket.epoch+1,syntax:view(k)} else s.ticket
    if (other<0 or reserve<0 or s.subs.keys().contains(id) or s.phase==Draining or ticket.syntax!=view(k)
      or row.phase!=B::NeedMask or row.prefixState!=B::Resident or not(R::samePlan(k.ctx,s.batch.activePlan))
      or (not(row.held) and B::used(row)>=1) or charge(s,other)+reserve+(if (fresh) 1 else 0)>7) s
    else {...s,ticket:ticket,nextSub:s.nextSub+1,phase:if (fresh) Building else s.phase,worker:fresh or s.worker,
      batch:B::updateRow(s.batch,id,row.with("held",true)),subs:s.subs.put(id,{ticket:ticket,wait:k,serial:s.nextSub})}
  }
  pure def detach(s:S,sub:Sub): S = {
    val id=sub.wait.row
    if (not(s.subs.keys().contains(id)) or s.subs.get(id)!=sub) s else {
      val remaining=s.subs.keys().exclude(Set(id)).mapBy(i=>s.subs.get(i))
      val empty=remaining.keys()==Set()
      {...s,subs:remaining,phase:if (not(empty)) s.phase else if (s.worker) Draining else Empty,
        table:if (empty and not(s.worker)) blank else s.table}
    }
  }
  pure def cancel(s:S,sub:Sub): S = {
    val id=sub.wait.row
    val detached=detach(s,sub)
    if (detached==s or original(s.batch,id)!=sub.wait) detached else {
      val row=s.batch.rows.get(id)
      detached.with("batch",B::updateRow(s.batch,id,B::stopCut(row).with("attempt",row.attempt+1)))
    }
  }
  pure def publish(s:S,t:Ticket): S =
    if (s.phase!=Building or not(s.worker) or s.ticket!=t) s else {...s,phase:Published,table:table(t.syntax)}
  // A suspension leaves the unfinished scope live. A terminal winding fault
  // exposes no partial table. Only the original nursery exit returns its permit.
  pure def producerFault(s:S,t:Ticket): S =
    if (s.phase==Building and s.worker and t==s.ticket) s.with("phase",Draining) else s
  pure def join(s:S,t:Ticket): S = {
    if (not(s.worker) or s.ticket!=t or (s.phase!=Published and s.phase!=Draining)) s else {
      val empty=s.subs.keys()==Set()
      {...s,worker:false,phase:if (empty) Empty else s.phase,table:if (empty) blank else s.table}
    }
  }
  // The actor owns the wait, output reservation and page root. A shared
  // table holds pure syntax. Each subscriber formats its own shard geometry.
  pure def install(s:S,sub:Sub,other:int): S = {
    val id=sub.wait.row
    val k=original(s.batch,id)
    if (s.phase!=Published or not(s.subs.keys().contains(id)) or s.subs.get(id)!=sub or
      s.ticket!=sub.ticket or k!=sub.wait or view(k)!=s.ticket.syntax or not(R::samePlan(k.ctx,s.batch.activePlan)) or
      s.batch.rows.get(id).phase!=B::NeedMask or s.batch.rows.get(id).prefixState!=B::Resident or
      not(s.batch.rows.get(id).held) or other<0 or charge(s,other)+B::shards(id).size()>7) s else {
      val mask=residual(k,s.table)
      val started=B::startMask(s.batch,id)
      val written=B::shards(id).fold(started,(acc,j)=>B::storeShard(acc,id,k,j,mask.filter(t=>t/R::tokenWidth(k)==j)))
      detach(s.with("batch",B::scan(written)),sub)
    }
  }
  run syntaxOrderTest = {
    val a=attach(init(mixed),B::a,0,3)
    val both=attach(a,B::b,0,3)
    val sa=both.subs.get(B::a)
    val sb=both.subs.get(B::b)
    val stopped=cancel(both,sa)
    val returned=publish(stopped,sa.ticket)
    val b=install(returned,sb,3)
    val clean=join(b,sa.ticket)
    val replaced=B::updateRow(both.batch,B::b,both.batch.rows.get(B::b).with("attempt",1))
    val stale=publish(both.with("batch",replaced),sb.ticket)
    val ready=publish(both,both.ticket)
    val first=install(install(ready,sa,0),sb,0)
    val second=install(install(ready,sb,0),sa,0)
    assert(and {
      sa.ticket==sb.ticket,charge(both,0)==1,attach(init(mixed),B::a,4,3)==init(mixed),
      stopped.phase==Building and stopped.subs.keys()==Set(B::b),
      install(returned,sb,4)==returned,b.batch.rows.get(B::b).mask.head().allowed==Set(0,1,66,193),
      b.batch.rows.get(B::b).phase==B::Ready,b.phase==Draining and b.worker,
      clean.phase==Empty and not(clean.worker),join(clean,sa.ticket)==clean,install(clean,sb,0)==clean,
      install(stale,sb,0)==stale,cancel(stale,sb).batch.rows.get(B::b)==replaced.rows.get(B::b),
      first==second,first.batch==P::prepare(mixed,B::both),first.batch.rows.get(B::a).mask.head().key==sa.wait,
    })
  }
  run syntaxGenerationTest = {
    val one=attach(init(mixed),B::a,0,3)
    val sub=one.subs.get(B::a)
    val stopped=cancel(one,sub)
    val released=join(stopped,sub.ticket)
    val b=attach(released,B::b,0,3)
    val newer=b.subs.get(B::b)
    val old=publish(b,sub.ticket)
    val own=install(join(publish(old,newer.ticket),newer.ticket),newer,0)
    assert(and {
      stopped.phase==Draining and stopped.worker,attach(stopped,B::b,0,3)==stopped,
      publish(stopped,sub.ticket)==stopped,sub.ticket.slot==newer.ticket.slot and sub.ticket.epoch!=newer.ticket.epoch,
      old==b,join(b,sub.ticket)==b,detach(b,sub)==b,own.phase==Empty,
      own.batch.rows.get(B::b).phase==B::Ready and own.batch.rows.get(B::b).mask.head().key==newer.wait,
    })
  }

  run syntaxSubscriptionTest = {
    val a=attach(init(mixed),B::a,0,3)
    val both=attach(a,B::b,0,3)
    val old=both.subs.get(B::b)
    val again=attach(detach(both,old),B::b,0,3)
    val current=again.subs.get(B::b)
    val ready=publish(again,again.ticket)
    val changedKey=current.wait.with("ctx",current.wait.ctx.with("facts",6))
    val changedRow=ready.batch.rows.get(B::b).with("ctx",changedKey.ctx)
    val changed=ready.with("batch",B::updateRow(ready.batch,B::b,changedRow))
    val rebound=attach(detach(changed,current),B::b,0,3)
    val repaired=install(rebound,rebound.subs.get(B::b),0)
    val retok=changedRow.with("ctx",changedRow.ctx.with("tokenizer",4))
    val detached=detach(changed,current)
    val changedPlan=detached.batch.activePlan.with("tokenizer",4)
    val reload=detached.with("batch",B::updateRow(detached.batch.with("activePlan",changedPlan),B::b,retok))
    assert(and {
      old.ticket==current.ticket and old.wait==current.wait and old.serial!=current.serial,
      cancel(again,old)==again,detach(again,old)==again,install(ready,old,0)==ready,
      install(changed,current,0)==changed,view(changedKey)==ready.ticket.syntax,
      repaired.batch.rows.get(B::b).mask.head().allowed==Set(0,1,193),
      repaired.batch.rows.get(B::b).mask.head().key==changedKey,
      attach(reload,B::b,0,3)==reload and view(original(reload.batch,B::b))!=reload.ticket.syntax,
    })
  }

  // This repair wrapper models the gateway order after compiling its digit
  // buckets. A positive list replaces the base; a negative list filters it.
  type Repair = Keep | Allow(Set[int]) | Ban(Set[int])
  pure def repair(base:Set[int],policy:Repair): Set[int] =
    match policy { Keep => base | Allow(ids) => ids | Ban(ids) => base.exclude(ids) }
  pure def shortCost(v:View,ids:Set[int]): int = ids.fold(0,(n,t)=>n+spelling(v,t).length()+1)
  run syntaxShortListTest = {
    val k=original(mixed,B::b)
    val broad=residual(k,table(view(k)))
    val restricted=Set(0)
    val priceState=k.with("lr",2)
    val candidates=repair(Set(3),Allow(Set(2)))
    assert(and {
      broad.contains(66),broad.exclude(Set(66))!=broad,
      restricted.filter(t=>serial(k,t)>=0)==broad.intersect(restricted),shortCost(view(k),restricted)==2,
      candidates==Set(2),Set(3).intersect(candidates)!=candidates,serial(priceState,2)==3,
      repair(Set(2,3),Ban(Set(3)))==Set(2),repair(broad,Keep)==broad,
    })
  }
  type Bid = {direct:int,bind:int}
  pure def work(bids:List[Bid],use:Set[int],setup:int): int =
    bids.indices().fold(if (use==Set()) 0 else setup,(n,i)=>n+(if (use.contains(i)) bids[i].bind else bids[i].direct))
  pure def selectRows(bids:List[Bid],setup:int): Set[int] = {
    val useful=bids.indices().filter(i=>bids[i].bind<bids[i].direct)
    val saving=useful.fold(0,(n,i)=>n+bids[i].direct-bids[i].bind)
    if (saving>setup) useful else Set()
  }
  run syntaxBidsTest = {
    val b=original(mixed,B::b)
    val u=table(view(b))
    val broad={direct:u.edges+u.post.keys().size(),bind:1+u.post.keys().size()}
    // Dedicated positive-list entry, with a separately proven complete support.
    val cheap={direct:shortCost(view(b),Set(0)),bind:broad.bind}
    val sixteen=range(0,16).foldl([], (xs,_)=>xs.append(broad))
    val bids=[broad,cheap,broad]
    val setup=u.edges+2
    assert(and {
      selectRows([broad],setup)==Set(),selectRows([broad,broad],setup)==Set(0,1),
      selectRows(bids,setup)==Set(0,2),work(bids,Set(0,2),setup)==20,work(bids,Set(),setup)==22,
      work(sixteen,Set(),setup)==160,work(sixteen,selectRows(sixteen,setup),setup)==88,
      0.to(12).forall(c=>bids.indices().powerset().forall(alt=>work(bids,selectRows(bids,c),c)<=work(bids,alt,c))),
      selectRows([broad,broad],10)==Set(),selectRows([cheap,cheap],0)==Set(),
    })
  }

  type Budget = {mask:int,pack:int,device:int,review:int,write:int}
  pure def localBound(k:R::Key): Budget = {
    val u=table(view(k))
    {mask:u.edges+u.post.keys().size(),pack:1,device:3,review:1,write:2}
  }
  pure def total(c:Budget): int = c.mask+c.pack+c.device+c.review+c.write
  pure def poll(s:S,sub:Sub,ring:N::Ring,t:int,other:int,due:int,extraBindDelay:int): S = {
    val local=localBound(sub.wait)
    val bind=1+s.table.post.keys().size()+extraBindDelay
    if (s.phase==Published and extraBindDelay>=0 and t+total(local.with("mask",bind))<=due and
        (N::readable(ring) or t%8==2)) install(s,sub,other) else s
  }
  // Controller timer independent of the shared producer and wake channel.
  // A protected private permit bundle is available by the recorded turn.
  pure def bypass(s:S,sub:Sub,t:int,alarm:int,due:int,other:int): S = {
    val k=sub.wait
    if (not(s.subs.keys().contains(k.row)) or s.subs.get(k.row)!=sub or original(s.batch,k.row)!=k
        or s.batch.rows.get(k.row).phase!=B::NeedMask or s.batch.rows.get(k.row).prefixState!=B::Resident
        or not(s.batch.rows.get(k.row).held)
        or not(R::samePlan(k.ctx,s.batch.activePlan)) or t%8!=2 or t<alarm or t+total(localBound(k))>due
        or other<0 or charge(s,other)+B::shards(k.row).size()>7) s else {
      val free=detach(s,sub)
      val started=B::startMask(free.batch,k.row)
      val ids=residual(k,table(view(k)))
      val written=B::shards(k.row).fold(started,(u,j)=>B::storeShard(u,k.row,k,j,ids.filter(id=>id/R::tokenWidth(k)==j)))
      free.with("batch",B::scan(written))
    }
  }
  // Both branches have actually emitted "[1". B's second mask goes through
  // the shared or private route, seals and flushes; its third/fourth tokens
  // after that cut use ordinary masks and the existing row-local writer.
  pure val firstCommon = {
    val batch=P::retained(P::prepare(mixed,B::both),[B::a,B::b],Map(B::a->1,B::b->193))
    P::take(P::take(batch,B::a),B::b)
  }
  pure def firstFlush(s:S,writers:int->W::Writer): W::World = {
    val chosen=P::retained(s.batch,[B::b],Map(B::b->2))
    val second=P::take(chosen,B::b)
    P::flush({batch:second,writers:writers.put(B::b,W::attachWith(second,B::b,1,11,P::frame))},B::b)
  }
  pure def followingFlush(cut:W::World): W::World = {
    val third=P::take(P::retained(P::prepare(cut.batch,Set(B::b)),[B::b],Map(B::b->193)),B::b)
    val fourth=P::take(P::retained(P::prepare(third,Set(B::b)),[B::b],Map(B::b->3)),B::b)
    P::flush(W::nextCutWith(cut.with("batch",fourth),B::b,P::frame),B::b)
  }
  run syntaxDeadlineTest = {
    val a=attach(init(firstCommon),B::a,0,3)
    val both=attach(a,B::b,0,3)
    val sa=both.subs.get(B::a)
    val sb=both.subs.get(B::b)
    val ring=N::reserve(N::empty,sa.wait)
    val ready=publish(both,sb.ticket)
    val solo=total(localBound(sb.wait))
    val due=solo+10
    val alarm=due-solo-7
    val byScan=poll(ready,sb,ring,2,3,due,0)
    val expensive=poll(ready,sb,ring,10,3,due,solo)
    val timed=bypass(both,sb,10,alarm,due,3)
    val late=publish(timed,sa.ticket)
    val stopped=cancel(both,sa)
    val last=bypass(stopped,sb,10,alarm,due,3)
    val past=join(last,sb.ticket)
    val cut=firstFlush(byScan,Map())
    val one=followingFlush(cut)
    val two=followingFlush(firstFlush(late,Map()))
    val three=followingFlush(firstFlush(past,Map()))
    val failed=producerFault(both,sb.ticket)
    val fallback=bypass(join(failed,sb.ticket),sb,10,alarm,due,3)
    val sharedA=install(ready,sa,0)
    val sealed=P::take(P::retained(sharedA.batch,[B::a],Map(B::a->3)),B::a)
    val attached={batch:sealed,writers:Map(B::a->W::attachWith(sealed,B::a,1,10,P::frame))}
    val slow=W::issue(W::service(attached,B::a,W::Count(2)),B::a)
    val bReady=poll(sharedA.with("batch",slow.batch),sb,ring,2,3,due,0)
    val bCut=firstFlush(bReady,slow.writers)
    val bDone=followingFlush(bCut)
    val writer=one.writers.get(B::b)
    assert(and {
      charge(both,3)==4,N::full(ring) and not(N::readable(ring)),
      poll(ready,sb,ring,1,3,due,0)==ready,byScan.batch.rows.get(B::b).phase==B::Ready,
      expensive==ready,bypass(expensive,sb,10,alarm,due,3).batch==byScan.batch,
      bypass(both,sb,2,alarm,due,3)==both,bypass(both,sb,9,alarm,due,3)==both,
      bypass(both,sb,18,alarm,due,3)==both,
      bypass(both,sb,10,alarm,due,4)==both,timed.batch.rows.get(B::b).phase==B::Ready,
      install(late,sb,0)==late,last.phase==Draining and past.phase==Empty and not(past.worker),
      one.batch.rows.get(B::b)==two.batch.rows.get(B::b) and two.batch.rows.get(B::b)==three.batch.rows.get(B::b),
      writer==two.writers.get(B::b) and writer==three.writers.get(B::b),
      cut.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      failed.worker and failed.phase==Draining and failed.table==blank,
      poll(failed,sb,ring,2,3,due,0)==failed and publish(failed,sb.ticket)==failed,
      fallback.batch.rows.get(B::b)==timed.batch.rows.get(B::b),
      slow.writers.get(B::a).pending and slow.writers.get(B::a).accepted==[100,97],
      B::startMask(slow.batch,B::a)==slow.batch,bDone.writers.get(B::a)==slow.writers.get(B::a),
      bDone.batch.rows.get(B::a)==slow.batch.rows.get(B::a),bCut.writers.get(B::b)==cut.writers.get(B::b),
      bDone.writers.get(B::b)==writer,
      writer.accepted==[100,97,116,97,58,32,44,49,50,93,10,10] and one.batch.rows.get(B::b).sent==4,
      one.batch.rows.get(B::a)==both.batch.rows.get(B::a) and three.batch.rows.get(B::a).phase==B::RowError,
    })
  }

  run syntaxInterleavingTest = {
    val start=attach(attach(init(mixed),B::a,0,3),B::b,0,3)
    val sa=start.subs.get(B::a)
    val sb=start.subs.get(B::b)
    val bell=N::reserve(N::empty,sa.wait)
    val due=total(localBound(sb.wait))+10
    val expected=P::prepare(cancel(start,sa).batch,Set(B::b))
    val schedules=C::orders(5)
    assert(schedules.size()==120 and schedules.forall(order=>{
      val raced=order.foldl(start,(s,event)=>
        if (event==0) cancel(s,sa) else if (event==1) publish(s,sb.ticket)
        else if (event==2) join(s,sb.ticket) else if (event==3) poll(s,sb,bell,10,3,due,0)
        else bypass(s,sb,10,3,due,3))
      // An early physical-exit probe can miss an active producer. Complete
      // the original scope when it exits. Replays confer no row authority.
      val settled=join(raced,sb.ticket)
      settled.phase==Empty and not(settled.worker) and settled.subs.keys()==Set()
        and settled.batch==expected and cancel(settled,sa)==settled and install(settled,sb,0)==settled
    }))
  }
}
