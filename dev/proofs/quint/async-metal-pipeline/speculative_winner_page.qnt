// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module speculative_winner_page {
  import speculative_tree_pages as G from "./speculative_tree_pages"
  import causal_chunk as C from "./causal_chunk"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  // Distinct pinned physical arenas inside this two-block fixture. The side
  // allocation is an ordinary page when its block can be promoted by handle.
  type Area = Parent | Trunk | Side | Peer
  pure def slot(l:int,area:Area,pos:int): C::Key = {
    val region = match area { | Parent => 0 | Trunk => 1 | Side => 2 | Peer => 3 }
    (l,4*(pos/16)+region,pos%16)
  }
  pure def readAt(start:int,l:int,c:C::Cell): C::Key =
    slot(l,if (c.root==G::peer) Peer else if (c.pos<start) Parent
      else if (c.root==G::right and c.pos==start+2) Side else Trunk,c.pos)
  pure def ordinaryArea(start:int,winner:int,kept:int,c:C::Cell): Area =
    if (c.root==G::peer) Peer else if (kept==0 or c.pos/16<start/16) Parent
    else if (winner==G::right and kept==3 and (start+2)%16==0 and c.pos/16==(start+2)/16) Side else Trunk
  pure def ordinary(start:int,winner:int,kept:int,l:int,c:C::Cell): C::Key =
    slot(l,ordinaryArea(start,winner,kept,c),c.pos)
  pure def initial(start:int): C::Memory =
    [0,1].foldl(Map(),(layers,l)=>[Parent,Trunk,Side,Peer].foldl(layers,(m,area)=>
      range(0,if (start+5>G::bpos+4) start+5 else G::bpos+4).foldl(m,(u,p)=>{
        val old = if (area==Parent and p<start) 3 else if (area==Peer and p<G::bpos) 19 else -1
        u.put(slot(l,area,p),if (old<0) -901 else 13*l+p+old)
      })))
  pure def wave(start:int): C::State = [0,1].foldl({mem:initial(start),out:G::operands(start,3)},(s,l)=>{
    val m = s.out.foldl(s.mem,(u,r)=>u.put(readAt(start,l,r.cell),C::project(l,r)))
    val out = s.out.foldl([], (xs,r)=>xs.append(C::finish(r,C::prefix(r,l,m,(j,c)=>readAt(start,j,c)))))
    {mem:m,out:out}
  })
  type Copy = {layer:int,pos:int,from:Area,dst:Area}
  pure def jobs(p:int,winner:int,kept:int): List[Copy] =
    if (kept==0) [] else [0,1].foldl([], (tasks,l)=>{
      val old = range(p-p%16,p).foldl(tasks,(xs,i)=>xs.append({layer:l,pos:i,from:Parent,dst:Trunk}))
      if (kept==3 and winner==G::right and (p+2)%16!=0) old.append({layer:l,pos:p+2,from:Side,dst:Trunk}) else old
    })
  pure def execute(m:C::Memory,tasks:List[Copy]): C::Memory =
    tasks.foldl(m,(u,j)=>u.put(slot(j.layer,j.dst,j.pos),u.get(slot(j.layer,j.from,j.pos))))
  pure def samePrefix(p:int,winner:int,kept:int,m:C::Memory): bool = {
    val serial = G::reference(p,winner)
    0.to(1).forall(l=>0.to(p+kept-1).forall(i=>{
      val c = C::cell(winner,i)
      m.get(ordinary(p,winner,kept,l,c))==serial.mem.get(C::key(l,c))
    }))
  }
  pure def appendOne(m:C::Memory,r:C::Row,address:(int,C::Cell)=>C::Key): (C::Memory,C::Row) =
    [0,1].foldl((m,r),(z,l)=>{
      val fresh = z._1.put(address(l,z._2.cell),C::project(l,z._2))
      (fresh,C::finish(z._2,C::prefix(z._2,l,fresh,address)))
    })
  run winnerLayoutTest = assert(16.to(31).forall(p=>{
    val computed = wave(p)
    val plain = G::runWave(p,3,G::Fanout,false)
    val oldPositions = range(p-p%16,p)
    val eagerOld = oldPositions.foldl(0,(n,i)=>n+Set(G::cellAddr(p,0,C::cell(G::left,i),G::Fanout),
      G::cellAddr(p,0,C::cell(G::right,i),G::Fanout)).size())
    and {
      computed.out==plain.out,eagerOld+G::copies(p)==p%16+(p+2)%16,
      Set(G::left,G::right).forall(side=>0.to(3).forall(kept=>{
        val tasks = jobs(p,side,kept)
        val prepared = execute(computed.mem,tasks)
        val src = G::reference(p,side)
        val answer = G::aReturn(G::hidden(computed),if (G::secondId(computed.out[1].h,0)==(if (side==G::right) 2 else 0)) 0 else 1)
        val continued = if (kept==0) tasks==[] and prepared==computed.mem else {
          val r = G::row(side,p+kept,answer[kept-1])
          val successor = appendOne(prepared,r,(l,c)=>ordinary(p,side,kept,l,c))
          val serial = appendOne(src.mem,r,C::key)
          successor._2==serial._2 and 0.to(1).forall(l=>0.to(p+kept).forall(i=>{
            val c = C::cell(side,i)
            successor._1.get(ordinary(p,side,kept,l,c))==serial._1.get(C::key(l,c))
          }))
        }
        and {
          tasks.length()==2*(if (kept==0) 0 else p%16+(if (kept==3 and side==G::right and (p+2)%16!=0) 1 else 0)),
          samePrefix(p,side,kept,prepared),continued,
        }
      })),
    }
  }))

  type Key = {ticket:G::Ticket,owner:R::Key,oldRoot:int,newRoot:int,allocationGen:int}
  type Slice = {key:Key,offset:int,count:int}
  type Asset = ParentBorrow | TrunkPages | SidePage | NewDirectory
  pure val assets = Set(ParentBorrow,TrunkPages,SidePage,NewDirectory)
  type Phase = Device | Retained | Copying | Installed | Discarded
  type State = {f:G::Flight,key:Key,phase:Phase,revoked:bool,root:int,cursor:int,pending:int,
    mem:C::Memory,kept:int,winner:int,tasks:List[Copy],done:int,busy:List[Slice],
    wire:List[int],held:Set[Asset],adopted:Set[Asset],released:List[Asset]}
  type Route = Eager | Deferred | CommonChain | PeerOnly | Wait
  // Synthetic integer service bounds for two layers. A and B are independently due;
  // eager pays before the device result, deferred pays worst-case materialization after.
  pure def pricedRoute(cap:int,grantA:bool,eagerOK:bool,chainOK:bool,overlayOK:bool,crew:bool,
      eager:int,short:int,peer:int,merge:int,bDue:int,aDue:int): Route = {
    val eagerFits = eagerOK and eager+1<=bDue and eager<=aDue
    val lateFits = overlayOK and (merge==0 or crew) and peer+1<=bDue and peer+merge<=aDue
    if (cap>=5 and grantA and eagerFits and (not(lateFits) or eager<=peer+merge)) Eager
    else if (cap>=5 and grantA and lateFits) Deferred
    else if (cap>=3 and grantA and chainOK and short+1<=bDue and short<=aDue) CommonChain
    else if (cap>=1 and bDue>=2) PeerOnly else Wait
  }
  pure def route(p:int,cap:int,grantA:bool,ordinaryOK:bool,overlayOK:bool,crew:bool,
      device:int,segmented:int,bDue:int,aDue:int): Route = {
    pricedRoute(cap,grantA,ordinaryOK,ordinaryOK,overlayOK,crew,
      device+2*(p%16+(p+2)%16),3+2*(p%16),device+segmented,
      2*(p%16+(if ((p+2)%16==0) 0 else 1)),bDue,aDue)
  }
  pure def issuedImage(f:G::Flight,generation:int): State = {
    {f:f,key:{ticket:f.ticket,owner:f.aOwner,oldRoot:17,newRoot:18,allocationGen:generation},
      phase:Device,revoked:false,root:17,cursor:f.start,pending:70,mem:initial(f.start),
      kept:0,winner:G::left,tasks:[],done:0,busy:[],wire:[],held:assets,adopted:Set(),released:[]}
  }
  pure def beginAt(p:int,batch:B::S,generation:int): State = {
    val prep = P::prepare(batch,Set(B::b))
    // These fixture constructors supply a qualified five-row offer at every tested offset.
    val offer = route(p,5,G::treeCredit(prep),false,true,true,5,1,8,40)
    issuedImage(G::bindDepth(prep,p,if (offer==Deferred) 3 else -1),generation)
  }
  pure def begin(p:int): State = beginAt(p,G::base,31)
  // The same peer head in the short and full waves keeps B's grammar open.
  pure def outputWords(body:C::State,ordinal:int): List[int] = {
    val raw = G::hidden(body)
    raw.replaceAt(ordinal,raw[ordinal]+1)
  }
  pure def fence(s:State,t:G::Ticket,success:bool): State = {
    if (s.phase!=Device or not(s.f.open) or s.f.depth!=3 or s.key.ticket!=t) s else {
      val body = wave(s.f.start)
      val words = if (success) outputWords(body,s.f.ordinal) else []
      {...s,f:G::collect(s.f,t,words),phase:Retained,revoked:s.revoked or not(success),mem:body.mem}
    }
  }
  pure def bound(s:State,k:Key): bool = {
    val row = s.f.batch.rows.get(B::a)
    k==s.key and s.root==k.oldRoot and row.held and row.phase==B::Decoding and
      B::binding(row,B::a)==k.owner and R::samePlan(k.owner.ctx,s.f.batch.activePlan)
  }
  pure def current(s:State,k:Key): bool = not(s.revoked) and bound(s,k)
  pure def plan(s:State,k:Key,n:int): State = {
    if (s.phase!=Retained or not(current(s,k)) or n<0 or n>s.f.aWords.length()) s
    else if (n==0) cancel(s) else {
      val side = if (n==3 and s.f.aWords[1]==2) G::right else G::left
      {...s,phase:Copying,kept:n,winner:side,tasks:jobs(s.f.start,side,n)}
    }
  }
  pure def cancel(s:State): State = {
    if (s.revoked or s.phase==Installed or s.phase==Discarded) s else {
      val a = s.f.batch.rows.get(B::a)
      val stopped = if (bound(s,s.key)) B::updateRow(s.f.batch,B::a,B::stopCut(a).with("attempt",a.attempt+1))
        else s.f.batch
      {...s,revoked:true,f:s.f.with("batch",stopped)}
    }
  }
  pure def grant(s:State,others:int,reservedB:int,quantum:int): State = {
    val rem = s.tasks.length()-s.done
    if (s.phase!=Copying or not(current(s,s.key)) or s.busy!=[] or quantum<1 or rem<1 or
        others<0 or reservedB<1 or B::workers(s.f.batch)+others+reservedB+1>7) s else
      s.with("busy",[{key:s.key,offset:s.done,count:if (quantum<rem) quantum else rem}])
  }
  pure def acknowledge(s:State,job:Slice): State = {
    if (s.busy!=[job]) s else {
      val after = job.offset+job.count
      {...s,busy:[],done:after,mem:execute(s.mem,s.tasks.slice(job.offset,after))}
    }
  }
  pure def finish(s:State,k:Key): State = {
    if (s.phase==Device or s.phase==Installed or s.phase==Discarded or s.busy!=[] or k!=s.key) s else {
      val adopt = s.phase==Copying and current(s,k) and s.done==s.tasks.length()
      if (not(adopt) and current(s,k)) s else {
        val transferred = if (not(adopt)) Set() else if (s.kept==3 and s.winner==G::right and (s.f.start+2)%16==0)
          Set(TrunkPages,SidePage,NewDirectory) else Set(TrunkPages,NewDirectory)
        val returned = s.held.exclude(transferred).fold(s.released,(xs,x)=>xs.append(x))
        {...s,phase:if (adopt) Installed else Discarded,held:Set(),adopted:transferred,released:returned,
          root:if (adopt) k.newRoot else s.root,cursor:if (adopt) s.f.start+s.kept else s.cursor,
          pending:if (adopt) s.f.aWords[s.kept-1] else s.pending}
      }
    }
  }
  pure def balanced(s:State): bool = {
    val dropped = s.released.indices().map(i=>s.released[i])
    dropped.size()==s.released.length() and dropped.union(s.held).union(s.adopted)==assets and
      dropped.intersect(s.adopted)==Set() and dropped.intersect(s.held)==Set() and s.held.intersect(s.adopted)==Set()
  }
  pure def peerFlush(s:State,others:int): State = {
    if (s.f.batch.rows.get(B::b).phase!=B::Review or
        B::workers(s.f.batch)+others+s.busy.length()+1>7) s else {
      val taken = P::take(s.f.batch,B::b)
      val io = P::flush({batch:taken,writers:Map(B::b->W::attachWith(taken,B::b,1,11,P::frame))},B::b)
      {...s,f:s.f.with("batch",io.batch),wire:io.writers.get(B::b).accepted}
    }
  }
  pure def morePeer(s:State,others:int): State = {
    val b = s.f.batch.rows.get(B::b)
    if (b.sent!=2 or b.pieces!=2 or b.cursor!=3 or others<0 or B::workers(s.f.batch)+others+s.busy.length()+B::shards(B::b).size()>7) s else {
      val prep = P::prepare(s.f.batch,Set(B::b))
      val flight = B::issuePacked(prep,[B::b],false)
      val cmd = flight.fifo.head()
      val r = G::row(G::peer,G::bpos+1,b.lastWrite[1].value)
      val eval = appendOne(s.mem,r,(l,c)=>slot(l,Peer,c.pos))
      val word = if (eval._2.h%2==0) 67 else 193
      val got = B::retire(B::returnPayload(flight,B::commandKey(cmd),[word]))
      {...s,mem:eval._1,f:s.f.with("batch",P::take(got,B::b))}
    }
  }
  pure def oneSlice(s:State): State = {
    val g = grant(s,0,1,5)
    if (g.busy==[]) g else acknowledge(g,g.busy.head())
  }
  run winnerHandoffTest = assert(Set(18,30,31).forall(p=>{
    val a = begin(p)
    val retired = fence(a,a.key.ticket,true)
    val ready = plan(retired,a.key,3)
    val held = grant(ready,0,1,1)
    val peer = morePeer(peerFlush(held,5),0)
    val completed = 1.to(8).fold(ready,(u,_)=>oneSlice(u))
    val live = finish(completed,a.key)
    val stale = a.key.with("allocationGen",a.key.allocationGen+1)
    val otherTicket = (a.key.ticket._1,a.key.ticket._2,a.key.ticket._3+1)
    val independent = appendOne(G::reference(p,G::peer).mem,G::row(G::peer,G::bpos+1,2),C::key)
    val peerRow = peer.f.batch.rows.get(B::b)
    and {
      a.f.open,ready.phase==Copying,held.busy.length()==1,
      fence(a,otherTicket,true)==a,plan(retired,stale,3)==retired, finish(held,a.key)==held,
      acknowledge(held,held.busy[0].with("key",stale))==held,
      grant(ready,6,1,1)==ready,peerFlush(held,6)==held,
      peer.wire==[100,97,116,97,58,32,91,49,50,10,10],
      peerRow.sent==2 and peerRow.pieces==3 and peerRow.staging.head().value==(if (independent._2.h%2==0) 67 else 193),
      peer.busy==held.busy and peer.done==0 and peer.root==a.root,
      peer.f.batch.nextEpoch==held.f.batch.nextEpoch+1, live.phase==Installed and balanced(live),
      live.cursor==p+3 and live.pending==retired.f.aWords[2],
      samePrefix(p,live.winner,live.kept,live.mem),finish(live,a.key)==live,
      finish(completed,stale)==completed,cancel(live)==live,
    }
  }))
  run winnerCancelOrderTest = {
    val a = begin(18)
    val returned = fence(a,a.key.ticket,true)
    val work = plan(returned,a.key,3)
    val g = grant(work,0,1,1)
    val job = g.busy[0]
    val delayed = cancel(g)
    val settled = acknowledge(delayed,job)
    val complete = 1.to(6).fold(work,(u,_)=>oneSlice(u))
    val cases = Set(fence(cancel(a),a.key.ticket,true),cancel(returned),plan(returned,a.key,0),cancel(work),settled,cancel(complete),
      fence(a,a.key.ticket,false))
    assert(and {
      finish(cancel(a),a.key)==cancel(a),finish(delayed,a.key)==delayed,delayed.held==assets,
      acknowledge(settled,job)==settled,settled.done==1 and settled.busy==[],
      cases.forall(s=>{
        val freed = finish(s,s.key)
        freed.phase==Discarded and freed.root==17 and freed.cursor==18 and freed.pending==70 and
          balanced(freed) and freed.adopted==Set() and freed.released.length()==4 and
          finish(freed,freed.key)==freed and grant(freed,0,1,1)==freed
      }),
    })
  }
  run winnerOfferTest = assert(and {
    route(29,5,true,true,true,true,5,1,70,70)==Deferred,
    route(30,5,true,true,true,true,5,1,70,70)==Eager,
    route(29,5,true,true,true,false,5,1,8,40)==PeerOnly,
    route(29,5,true,true,true,true,5,1,8,30)==PeerOnly,
    route(29,5,true,true,false,true,5,1,8,40)==PeerOnly,
    route(29,4,true,true,true,true,5,1,70,70)==CommonChain,
    route(29,5,false,true,true,true,5,1,70,70)==PeerOnly,
    route(29,5,true,true,true,true,5,1,0,70)==Wait,
  })
  run winnerDependentPassTest = {
    val p = 29
    val prep = P::prepare(G::base,Set(B::b))
    val ordinaryRoute = route(p,5,G::treeCredit(prep),true,false,true,5,1,40,70)
    val competingRoute = route(p,5,G::treeCredit(prep),true,true,true,5,1,40,70)
    val issued = G::bindDepth(prep,p,if (ordinaryRoute==CommonChain) 2 else -1)
    val one = G::runWave(p,issued.depth,G::SingleStore,false)
    val shortFlight = G::collect(issued,issued.ticket,outputWords(one,issued.ordinal))
    val short = shortFlight.aWords
    val start = issuedImage(G::bindDepth(prep,p,if (competingRoute==Deferred) 3 else -1),31)
    val received = fence(start,start.key.ticket,true)
    val full = received.f.aWords
    val checked = plan(received,received.key,full.length())
    val installed = finish(1.to(8).fold(checked,(s,_)=>oneSlice(s)),checked.key)
    val shortPeer = peerFlush(start.with("f",shortFlight),0)
    val fullPeer = peerFlush(installed,0)
    val leaf = if (short[1]==2) G::right else G::left
    // The observer follows the accepted token on the common chain's single
    // physical table. It writes the child input in a second target submission.
    val r = G::row(leaf,p+2,short[1])
    val extra = appendOne(one.mem,r,(l,c)=>G::cellAddr(p,l,c,G::SingleStore))
    val serial = G::reference(p,leaf)
    assert(and {
      ordinaryRoute==CommonChain,competingRoute==Deferred,
      installed.phase==Installed and installed.cursor==p+3 and installed.pending==full[2],
      samePrefix(p,leaf,3,installed.mem),issued.ordinal==2 and start.f.ordinal==4,
      shortPeer.wire==[100,97,116,97,58,32,91,49,50,10,10] and fullPeer.wire==shortPeer.wire,
      issued.open and issued.depth==2 and short.length()==2,full.length()==3,
      one.out.length()+1==4 and wave(p).out.length()==5,
      extra._2==serial.out[2],short.append(extra._2.h%7)==full,
      0.to(1).forall(l=>0.to(p+2).forall(i=>{
        val c = C::cell(leaf,i)
        extra._1.get(G::cellAddr(p,l,c,G::SingleStore))==serial.mem.get(C::key(l,c))
      })),
    })
  }
  run winnerReusedSlotTest = {
    val old = begin(18)
    val o = grant(plan(fence(old,old.key.ticket,true),old.key,3),0,1,1)
    val late = o.busy[0]
    val dead = finish(acknowledge(cancel(o),late),old.key)
    val batch = G::base.with("nextEpoch",old.key.ticket._3+1)
    val a = batch.rows.get(B::a)
    val newer = beginAt(18,B::updateRow(batch,B::a,a.with("attempt",a.attempt+1)),32)
    val retired = fence(newer,newer.key.ticket,true)
    val fresh = grant(plan(retired,newer.key,3),0,1,1)
    val successor = grant(acknowledge(fresh,fresh.busy[0]),0,1,1)
    val installed = finish(1.to(8).fold(acknowledge(successor,successor.busy[0]),(u,_)=>oneSlice(u)),newer.key)
    assert(and {
      balanced(dead),dead.phase==Discarded,old.key.ticket._2==newer.key.ticket._2,
      old.key.owner!=newer.key.owner,old.key.ticket!=newer.key.ticket,
      fence(newer,old.key.ticket,true)==newer,acknowledge(fresh,late)==fresh,
      finish(cancel(fresh),old.key)==cancel(fresh),plan(retired,old.key,3)==retired,
      acknowledge(successor,fresh.busy[0])==successor,successor.done==1 and successor.busy[0].offset==1,
      installed.phase==Installed,balanced(installed),samePrefix(18,installed.winner,3,installed.mem),
    })
  }
  run winnerLostOwnerTest = {
    val a = begin(18)
    val oldOwner = a.f.batch.rows.get(B::a)
    val replacement = oldOwner.with("attempt",oldOwner.attempt+1)
    val replaced = a.with("f",a.f.with("batch",B::updateRow(a.f.batch,B::a,replacement)))
    val retired = fence(replaced,a.key.ticket,true)
    val released = finish(retired,a.key)
    val active = grant(plan(fence(a,a.key.ticket,true),a.key,3),0,1,1)
    val reused = active.with("f",active.f.with("batch",B::updateRow(active.f.batch,B::a,replacement)))
    val drained = finish(acknowledge(reused,active.busy[0]),a.key)
    assert(and {
      retired.f.aWords==[],retired.f.batch.rows.get(B::b).phase==B::Review,
      released.phase==Discarded and balanced(released) and released.root==a.root,
      cancel(replaced).f.batch.rows.get(B::a)==replacement,finish(reused,a.key)==reused,
      drained.phase==Discarded and balanced(drained) and drained.f.batch.rows.get(B::a)==replacement,
      drained.cursor==18 and drained.pending==70 and drained.root==17,
    })
  }
  // Enumerate the cancellation cut and B's runnable turn independently on a fixed
  // A schedule. A dispatches single-word slices. No cancellation is also covered.
  run winnerInterleavingTest = {
    val first = begin(18)
    val returned = fence(first,first.key.ticket,true)
    val planned = plan(returned,first.key,3)
    val end = 3+2*planned.tasks.length()
    assert(0.to(end+1).forall(stop=>1.to(end).forall(flushAt=>{
      val result = range(0,end+1).foldl(first,(s,t)=>{
        val a = if (t==stop) cancel(s) else s
        val b = if (t==flushAt) morePeer(peerFlush(a,0),0) else a
        if (t==0) fence(b,b.key.ticket,true) else if (t==1) plan(b,b.key,3)
        else if (t>=end-1) finish(b,b.key) else if (t%2==0) grant(b,0,1,1)
        else if (b.busy!=[]) acknowledge(b,b.busy[0]) else b
      })
      val adopted = stop>=end
      balanced(result) and result.held==Set() and result.busy==[] and
        result.f.batch.rows.get(B::b).pieces==3 and result.wire==[100,97,116,97,58,32,91,49,50,10,10] and
        (if (adopted) result.phase==Installed and result.root==18 and samePrefix(18,result.winner,3,result.mem)
         else result.phase==Discarded and result.root==17 and result.cursor==18 and result.pending==70)
    })))
  }

}
