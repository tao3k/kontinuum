// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module mask_worker_crew {
  import mask_notification as M from "./mask_notification"
  import structured_batch as B from "./structured_batch"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"
  import structured_row as R from "./structured_row"

  // A still holds the original channel reservation. Its following four-worker
  // scope published every range; the owner conservatively holds all four
  // permits until its join is acknowledged. A then parks on a partial write.
  pure val first = M::runRows(M::visit(M::hole,2),[B::b,B::a],Map(B::a->0,B::b->193))
  pure val peer = M::startMask(first,B::a)
  pure val peerKey = B::binding(peer.batch.rows.get(B::a),B::a)
  pure val published = M::visit(M::attempt(M::storeAll(peer,B::a),peerKey),10)
  pure val sealed = M::runRows(published,[B::a],Map(B::a->4))
  pure val socket = W::issue(W::service({batch:sealed.batch,
    writers:Map(B::a->W::attachWith(sealed.batch,B::a,1,10,P::frame))},B::a,W::Count(1)),B::a)

  type Lane = Idle | Range(int) | Notifying | Exited
  type Crew = { key: R::Key, next: int, lanes: List[Lane], waitsOnControl: bool }
  type S = { host: M::Work, joinedPeer: bool, crew: List[Crew] }
  pure val start: S = {host:sealed.with("batch",socket.batch), joinedPeer:false, crew:[]}
  // The provider sends this receipt after all peers' last physical exits
  // and the caller's join. A completed mask alone cannot mint the receipt.
  pure def observePeerJoin(s: S,key: R::Key,exited: Set[int]): S =
    if (key==peerKey and exited==B::shards(B::a)) s.with("joinedPeer",true) else s
  pure def other(s: S): int = M::load(s.host)-B::permits(B::b,s.host.batch.rows.get(B::b))+
    (if (s.joinedPeer) 0 else B::shards(B::a).size())
  pure def charge(s: S): int = other(s)+(if (s.crew==[]) 0 else s.crew.head().lanes.length())
  pure def grant(s: S,width: int,waitsOnControl: bool): S = {
    val batch = s.host.batch
    val r = batch.rows.get(B::b)
    val ok = width>0 and width<=B::shards(B::b).size() and s.crew==[] and charge(s)+width<=7
    val begun = B::startGrantedMask(batch,B::b,ok)
    if (begun==batch) s else { ...s, host:s.host.with("batch",begun),
      crew:[{key:B::binding(r,B::b),next:0,lanes:range(0,width).foldl([],(xs,_)=>xs.append(Idle)),waitsOnControl:waitsOnControl}] }
  }
  pure def setLane(c: Crew,i: int,v: Lane): Crew = c.with("lanes",c.lanes.replaceAt(i,v))
  pure def claim(s: S,i: int): S = {
    val c = s.crew.head()
    if (c.lanes[i]!=Idle or c.next>=B::shards(B::b).size()) s else
      s.with("crew",[setLane(c,i,Range(c.next)).with("next",c.next+1)])
  }
  pure def store(s: S,i: int): S = {
    val c = s.crew.head()
    match c.lanes[i] {
      | Range(j) => {
        val k = c.key
        val bits = P::ids.filter(t=>t/R::tokenWidth(k)==j and P::post(k,t)>=0)
        val batch = B::publishShard(s.host.batch,B::b,k,j,bits)
        if (batch==s.host.batch) s else { ...s,host:s.host.with("batch",batch),
          crew:[setLane(c,i,if (batch.rows.get(B::b).done==B::shards(B::b)) Notifying else Idle)] }
      }
      | _ => s
    }
  }
  // A's original reservation makes this try-send return full.
  pure def tryHint(s: S,i: int): S = {
    val c = s.crew.head()
    if (c.lanes[i]==Notifying and M::full(s.host.ring)) s.with("crew",[setLane(c,i,Idle)]) else s
  }
  pure def exitLane(s: S,i: int): S = {
    val c = s.crew.head()
    if (c.lanes[i]==Idle and c.next==B::shards(B::b).size()) s.with("crew",[setLane(c,i,Exited)]) else s
  }
  pure def joined(s: S,k: R::Key): S =
    if (s.crew!=[] and s.crew.head().key==k and s.crew.head().lanes.indices().forall(i=>s.crew.head().lanes[i]==Exited))
      s.with("crew",[]) else s
  pure def control(s: S): bool = s.crew==[] or not(s.crew.head().waitsOnControl)
  pure def scan(s: S): S = if (control(s)) s.with("host",M::visit(s.host,s.host.nextScan)) else s
  pure def gpu(s: S,chosen: int): S = if (not(control(s)) or s.host.batch.rows.get(B::b).phase!=B::Ready) s else
    s.with("host",s.host.with("batch",P::retained(s.host.batch,[B::b],Map(B::b->chosen))))
  pure def review(s: S): S = if (not(control(s)) or charge(s)>=7 or s.host.batch.rows.get(B::b).phase!=B::Review) s else
    s.with("host",s.host.with("batch",P::take(s.host.batch,B::b)))
  pure def workerEdges(s: S): Set[S] =
    if (s.crew==[]) Set() else {
      val c = s.crew.head()
      c.lanes.indices().fold(Set(joined(s,c.key)),(xs,i)=>
        xs.union(Set(claim(s,i),store(s,i),tryHint(s,i),exitLane(s,i)))).exclude(Set(s))
    }
  pure def rank(s: S): int =
    if (s.crew==[]) 32 else {
      val c = s.crew.head()
      c.next+s.host.batch.rows.get(B::b).done.size()+c.lanes.select(x=>x==Exited).length()+
        (if (s.host.batch.rows.get(B::b).done==B::shards(B::b) and not(c.lanes.indices().exists(i=>c.lanes[i]==Notifying))) 1 else 0)
    }
  pure def closure(s: S): Set[S] = 1.to(12).fold(Set(s),(states,_)=>states.fold(states,(acc,u)=>acc.union(workerEdges(u))))
  run crewOrdersTest = assert(Set(1,2).forall(width=>{
    val begin = grant(start,width,false)
    val states = closure(begin)
    val ref = P::prepare(start.host.batch,Set(B::b)).rows.get(B::b).mask
    val b = B::b
    and { begin!=start, charge(begin)==5+width, grant(start,3,false)==start,
      states.forall(s=>workerEdges(s).subseteq(states) and workerEdges(s).forall(u=>rank(s)<rank(u)) and
        charge(s)<=7 and s.host.ring==start.host.ring and s.host.batch.rows.get(B::a)==start.host.batch.rows.get(B::a)),
      states.exists(s=>s.crew==[]), states.forall(s=>workerEdges(s)!=Set() or
        (s.crew==[] and scan(s).host.batch.rows.get(b).phase==B::Ready and scan(s).host.batch.rows.get(b).mask==ref)) }
  }))
  // The same participant can claim again while the other runs the first range.
  pure def built(s: S,blocksOwner: bool): S = {
    val running = claim(claim(grant(s,2,blocksOwner),0),1)
    store(store(claim(store(running,1),1),1),0)
  }
  pure def release(s: S): S = joined(exitLane(exitLane(tryHint(s,0),1),0),s.crew.head().key)
  pure def decodeNext(s: S,t: int): S = review(gpu(release(scan(built(s,false))),t))
  run crewBackpressureTest = {
    val done = built(start,false)
    val held = gpu(scan(done),2)
    val inline = built(start,true)
    val two = review(release(held))
    val writers = socket.writers.put(B::b,W::attachWith(two.host.batch,B::b,1,11,P::frame))
    val flushed = P::flush({batch:two.host.batch,writers:writers},B::b)
    val more = decodeNext(decodeNext(two.with("host",two.host.with("batch",flushed.batch)),193),3)
    val out = P::flush(W::nextCutWith(flushed.with("batch",more.host.batch),B::b,P::frame),B::b)
    val drain = observePeerJoin(more,peerKey,B::shards(B::a))
    assert(and { M::load(peer)==5, other(start)==5, M::full(start.host.ring), not(M::readable(start.host.ring)),
      start.host.batch.rows.get(B::a).outbox!=[],start.host.batch.rows.get(B::a).sent==0,
      done.crew.head().lanes[0]==Notifying, scan(inline)==inline,scan(release(inline)).host.batch.rows.get(B::b).phase==B::Ready,
      held.host.batch.rows.get(B::b).phase==B::Review, review(held)==held,
      joined(held,peerKey)==held, joined(held,held.crew.head().key)==held,
      out.batch.rows.get(B::a)==start.host.batch.rows.get(B::a), out.writers.get(B::a)==socket.writers.get(B::a),
      flushed.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      out.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      out.batch.rows.get(B::b).sent==4 and more.host.ring==start.host.ring and charge(more)==5,
      observePeerJoin(more,M::ka,B::shards(B::a))==more, observePeerJoin(more,peerKey,Set(0,1,2))==more,
      charge(drain)==1 and observePeerJoin(drain,peerKey,B::shards(B::a))==drain,
    })
  }
  run crewSpareReviewerTest = {
    val one = grant(start,1,false)
    val done = 1.to(3).fold(one,(s,_)=>store(claim(s,0),0))
    val two = review(gpu(scan(done),2))
    val written = P::flush({ batch:two.host.batch,
      writers:socket.writers.put(B::b,W::attachWith(two.host.batch,B::b,1,11,P::frame)) },B::b)
    val held = two.with("host",two.host.with("batch",written.batch))
    val finished = exitLane(tryHint(held,0),0)
    val freed = joined(finished,one.crew.head().key)
    assert(and { charge(done)==6, done.crew.head().lanes==[Notifying],
      written.batch.rows.get(B::b).sent==2, written.writers.get(B::a)==socket.writers.get(B::a),
      grant(held,1,false)==held, charge(held)==6 and joined(held,one.crew.head().key)==held,
      charge(freed)==5 and grant(freed,1,false)!=freed,
    })
  }
}
