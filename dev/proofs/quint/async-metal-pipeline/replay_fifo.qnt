// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module replay_fifo {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import decode_feedback as D from "./decode_feedback"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"
  import mask_notification as M from "./mask_notification"
  import head_routes as H from "./head_routes"
  import output_domain as O from "./output_domain"

  type Ticket = (int,int,int)
  type Borrow = (Ticket,int)
  type Crew = {owner:Borrow, exited:Set[int]}
  type Job = {wait:R::Key, seal:R::Key, lease:int, first:int, cursor:D::ReplayCursor}
  type PeerHead = {row:R::Key, catalog:H::Catalog, low:int, high:int}
  type SupportHint = {row:R::Key, id:int}
  type S = {world:D::World, job:Job, ring:M::Ring, nextScan:int, acquired:List[Borrow], released:List[Borrow],
            crews:List[Crew], peerHead:List[PeerHead], supportHint:List[SupportHint]}
  pure def ticket(c:B::Command): Ticket = B::commandKey(c)
  pure def batch(s:S,b:B::S): S = s.with("world",s.world.with("batch",b))
  pure def workerExit(s:S,owner:Borrow,lane:int): S =
    s.with("crews",s.crews.foldl([], (xs,c) => xs.append(if (c.owner==owner and Set(0,1).contains(lane))
      c.with("exited",c.exited.union(Set(lane))) else c)))
  pure def join(s:S,owner:Borrow): S =
    s.with("crews",s.crews.select(c => c.owner!=owner or c.exited!=Set(0,1)))
  pure def finishCrew(s:S,owner:Borrow): S = join(workerExit(workerExit(s,owner,0),owner,1),owner)
  pure def current(s:S): bool = {
    val b = s.world.batch
    val r = b.rows.get(B::a)
    r.phase == B::Recovering and B::binding(r,B::a) == s.job.wait and
      s.job.seal == s.world.saved.get(B::a).owner and R::samePlan(s.job.wait.ctx,b.activePlan)
  }
  pure def frozenSlice(s:S,n:int): B::ReplaySlice =
    {wait:s.job.wait,seal:s.job.seal,lease:s.job.lease,first:s.job.first,
     pending:s.job.cursor.pending,ids:s.job.cursor.remaining.slice(0,n)}
  // This finite profile starts with two free slots and an idle device. One
  // stalled hint publisher and one unrelated worker are already charged.
  // B has three shard workers. A requires two through physical release.
  // A parser checkpoint can supply a cheap positive witness. Revalidate one
  // ID against the immutable row policy; the vocabulary width bounds the rest.
  pure def headForWith(s:S, transition:(R::Key,int) => int): List[PeerHead] = {
    val b = s.world.batch
    val r = b.rows.get(B::b)
    val k = B::binding(r,B::b)
    val exact = r.phase==B::Ready and r.maskStep==r.pieces and r.held and r.mask.length()==1 and R::eligible(r.mask.head(),k)
    val future = r.phase==B::NeedMask and s.nextScan>=0 and s.nextScan%8==2 and
      s.supportHint.length()==1 and s.supportHint.indices().forall(i => {
        val hint = s.supportHint[i]
        hint.row==k and O::content(k.ctx.domain,hint.id) and transition(k,hint.id)>=0
      })
    if (not(O::valid(k.ctx.domain)) or not(exact or future)) [] else {
      val low = if (exact) r.mask.head().allowed.size() else 1
      val high = if (exact) low else k.ctx.domain.rows
      val entries = H::singletonChoices(b.catalog,b.activePlan,k,low,high)
      if (entries==[]) [] else [{row:k,catalog:b.catalog.with("entries",entries),low:low,high:high}]
    }
  }
  pure def headFor(s:S): List[PeerHead] = headForWith(s,P::post)
  type Offer = {count:int, headPlan:PeerHead}
  pure def reserveWith(s:S,notice:int,foreign:int,elapsed:int,due:int, transition:(R::Key,int) => int): List[Offer] = {
    val b = s.world.batch
    val r = b.rows.get(B::b)
    val headPlan = headForWith(s,transition)
    val charged = s.ring.writer.length()+foreign+2*s.crews.length()
    if (not(current(s)) or not(B::freeSlot(b,0) and B::freeSlot(b,1)) or s.peerHead!=[] or headPlan==[] or
        r.prefixState!=B::Resident or elapsed<0 or
        not(r.held or B::used(r)<1) or not(R::samePlan(r.ctx,b.activePlan)) or
        foreign<0 or charged+2+3>7 or notice<0) [] else {
      val nMax = [1,2].foldl(0,(best,n) => {
        val submit = elapsed+2
        val device = submit+3+3*n
        val olderRetired = device+notice+18
        val wake = if (r.phase==B::Ready) elapsed else elapsed+19
        val choices = headPlan.head().catalog.entries
        if (n<=s.job.cursor.remaining.length() and olderRetired+56<=due and choices.indices().forall(i => {
          val e = choices[i]
          wake+8+e.packTicks+e.deviceTicks+56<=due and submit+8+e.packTicks+e.deviceTicks+56<=due and
            device+e.deviceTicks+56<=due
        })) n else best
      })
      if (nMax==0) [] else [{count:nMax,headPlan:headPlan.head()}]
    }
  }
  pure def reserve(s:S,notice:int,foreign:int,elapsed:int,due:int): List[Offer] =
    reserveWith(s,notice,foreign,elapsed,due,P::post)
  pure def grant(s:S,notice:int,foreign:int): int =
    reserve(s,notice,foreign,0,89).foldl(0,(_,o) => o.count)
  pure def issueAt(s:S,notice:int,foreign:int,elapsed:int,due:int): S = {
    val offer = reserve(s,notice,foreign,elapsed,due)
    val b = s.world.batch
    if (offer==[]) s else {
      val part = frozenSlice(s,offer.head().count)
      val cmd:B::Command = {instance:b.instance,epoch:b.nextEpoch,slot:0,work:B::ReplayFlight(part),producer:[],scratch:[],entry:[],
        packed:[],outputs:[],prefill:false,signaled:false}
      val hold = (ticket(cmd),part.lease)
      batch(s,{...b,fifo:b.fifo.append(cmd),nextEpoch:b.nextEpoch+1})
        .with("acquired",s.acquired.append(hold)).with("crews",s.crews.append({owner:hold,exited:Set()}))
        .with("peerHead",[offer.head().headPlan])
    }
  }
  pure def issueReplay(s:S,notice:int,foreign:int): S = issueAt(s,notice,foreign,0,89)
  pure def dropRevokedHead(s:S,expected:R::Key): S = {
    val b = s.world.batch
    val r = b.rows.get(B::b)
    if (s.peerHead!=[] and s.peerHead.head().row==expected and
        (r.phase==B::RowError or B::binding(r,B::b)!=expected or not(R::samePlan(expected.ctx,b.activePlan))))
      s.with("peerHead",[]) else s
  }
  // Authenticate against the current physical queue even after cancellation.
  pure def fence(s:S,t:Ticket,ok:bool): S = {
    val b = s.world.batch
    batch(s,b.with("fifo",b.fifo.foldl([], (xs,c) => xs.append(match c.work {
      | ReplayFlight(part) => if (ticket(c)==t)
          {...c,work:B::ReplayFence((part,ok)),signaled:true} else c
      | _ => c
    }))))
  }
  pure def reap(s:S): S = {
    val b = s.world.batch
    val receipt = B::retireWithReceipt(b)
    if (receipt==[]) s else {
      val c = receipt.head()._1
      val reaped = batch(s,receipt.head()._2)
      match c.work {
        | ReplayFence(result) => {
          val part = result._1
          val n = part.ids.length()
          val freed = reaped.with("released",reaped.released.append((ticket(c),part.lease)))
          if (result._2 and current(s) and n<=s.job.cursor.remaining.length() and part==frozenSlice(s,n))
            freed.with("job",{...s.job,first:s.job.first+n,cursor:D::consume(s.job.cursor,part.wait.ctx.weights,n)})
          else freed
        }
        | _ => reaped
      }
    }
  }
  pure def install(s:S): S = {
    val j = s.job
    // These two replay workers retain a read borrow of this private storage.
    // Reusing it as the actor's writable state requires their original join.
    if (not(current(s)) or j.cursor.remaining!=[] or
        s.crews.indices().exists(i => s.crews[i].owner._2==j.lease)) s else
      s.with("world",D::installRestore(s.world,B::a,j.wait,{owner:j.seal,cell:j.cursor.cell,pending:j.cursor.pending}))
  }
  pure def cancel(s:S): S = {
    val b = s.world.batch
    batch(s,B::updateRow(b,B::a,B::stopCut(b.rows.get(B::a))))
  }
  // Acquire and publish B's mask while A owns slot 0. The full channel can
  // drop B's hint. Its independent scan still sees B's durable shard words.
  pure def mask(s:S): S = {
    val b = s.world.batch
    val permits = s.ring.writer.length()+1+2*s.crews.length()+3 <= 7
    val host:M::Work = {batch:B::startGrantedMask(b,B::b,permits),ring:s.ring,
        offering:Set(),returning:Set(),nextScan:s.nextScan}
    val parked = M::attempt(M::storeAll(host,B::b),B::binding(b.rows.get(B::b),B::b))
    val ready = M::visit(parked,s.nextScan)
    {...batch(s,ready.batch),ring:ready.ring,nextScan:ready.nextScan}
  }
  type Wave = {s:S, b:D::Submission}
  pure def trySubmitPeer(s:S): List[Wave] = {
    val ready = if (s.world.batch.rows.get(B::b).phase==B::Ready) s else mask(s)
    val live = ready.world.batch
    val r = live.rows.get(B::b)
    val pinned = s.peerHead
    if (pinned!=[] and (r.phase!=B::Ready or r.mask.length()!=1 or
        B::binding(r,B::b)!=pinned.head().row or not(R::samePlan(pinned.head().row.ctx,live.activePlan)) or
        r.mask.head().allowed.size()<pinned.head().low or r.mask.head().allowed.size()>pinned.head().high)) [] else {
      val candidate = if (pinned==[]) live else live.with("catalog",pinned.head().catalog)
      D::submitReadyAt(ready.world.with("batch",candidate),[B::b],1).foldl([],(xs,b) => {
        // The committed command retains the chosen entry. A newer catalog
        // stays installed for future requests, including across slot reuse.
        val issued = b.issued.with("batch",b.issued.batch.with("catalog",live.catalog))
        xs.append({s:ready.with("world",issued).with("peerHead",[]),b:b.with("issued",issued)})
      })
    }
  }
  pure def submitPeer(s:S): Wave = trySubmitPeer(s).head()
  pure def peerFence(s:S,b:D::Submission): S =
    batch(s,B::returnPayload(s.world.batch,b.table.head().origin.ticket,b.tokens))
  pure def peerAdopt(s:S,b:D::Submission): S = s.with("world",D::adopt(s.world,b,b.children,0))
  pure def complete(w:Wave,peerFirst:bool,ok:bool): S = {
    val t = ticket(w.s.world.batch.fifo.head())
    val both = if (peerFirst) fence(reap(peerFence(w.s,w.b)),t,ok)
               else peerFence(reap(fence(w.s,t,ok)),w.b)
    peerAdopt(reap(reap(both)),w.b)
  }

  type Setup = {s:S, io:W::World}
  pure def beforeGrant(law:D::StateLaw,drainB:bool): Setup = {
    val base = D::start(law,1)
    val seal = D::finish(D::issue(D::finish(D::issue(base,[B::a,B::b])),[B::b,B::a]))
    val ids = seal.batch.rows.get(B::a).outbox.foldl([],(xs,p) => xs.append(p.value))
    val aFlushed = P::flush({batch:seal.batch,writers:B::both.mapBy(i =>
        W::attachWith(seal.batch,i,1,10+i,P::frame))},B::a)
    val io = if (drainB) P::flush(aFlushed,B::b) else aFlushed
    val three = D::finish(D::issue(seal.with("batch",io.batch),[B::a]))
    val four = D::issue(three,[B::a])
    val before = D::retire(four,four.table.head().origin.ticket)
    val check = B::startCheck(before.batch,B::a)
    val a = check.rows.get(B::a)
    val t = a.result.head().value
    val k = a.origin.head().key
    val veto = B::deliverReview(check,B::a,a.origin,t,[P::post(k,t)],P::spelling(k.lr,t),false)
    val recovering = D::beginRestore(before.with("batch",veto),B::a)
    val job = {wait:B::binding(recovering.batch.rows.get(B::a),B::a),seal:seal.saved.get(B::a).owner,
      first:0,lease:1,cursor:{cell:base.cells.get(B::a),pending:1,remaining:ids}}
    // This token belongs to the finite JSON fixture. A real adapter can
    // propose any ID; the scheduler rechecks the bound row and transition.
    val hint = {row:B::binding(recovering.batch.rows.get(B::b),B::b),id:67}
    {s:{world:recovering,job:job,ring:M::reserve(M::empty,k),nextScan:2,acquired:[],released:[],crews:[],
        peerHead:[],supportHint:[hint]},io:io}
  }
  pure def setup(law:D::StateLaw): Setup = beforeGrant(law,true)
  // Fixture provider for the next parser checkpoint. Both state laws may
  // produce a different token, hence a different set of valid successors.
  pure def refreshFixtureHint(s:S): S = {
    val row = B::binding(s.world.batch.rows.get(B::b),B::b)
    val id = P::ids.filter(t => P::post(row,t)>=0).fold(-1,(best,t) => if (best<0 or t<best) t else best)
    s.with("supportHint",if (id<0) [] else [{row:row,id:id}])
  }
  pure def flushPeer(s:S,io:W::World): W::World =
    P::flush(W::nextCutWith(io.with("batch",s.world.batch),B::b,P::frame),B::b)

  run replayInterleavingsTest = assert(D::fixtureLaws.forall(law => {
    val start = setup(law)
    val s = start.s
    val w1 = submitPeer(issueReplay(s,7,1))
    val t1 = ticket(w1.s.world.batch.fifo.head())
    val early = peerFence(w1.s,w1.b)
    val solo = D::finish(D::issue(D::finish(D::issue(s.world,[B::b])),[B::b]))
    val reference = flushPeer(s.with("world",solo),start.io)
    and {
      current(s), s.job.cursor.remaining==[193,2], grant(s,4,1)==2, grant(s,7,1)==1,
      issueReplay(s,95,1)==s, issueReplay(s,7,2)==s,
      M::full(w1.s.ring), not(M::readable(w1.s.ring)), w1.s.ring==s.ring,
      w1.s.world.batch.fifo.length()==2, w1.b.table.head().origin.ticket._2==1,
      early.world.batch.fifo[1].signaled, reap(early)==early, peerAdopt(early,w1.b)==early,
      early.job==s.job, early.released==[], B::returnPayload(early.world.batch,t1,[3])==early.world.batch,
      Set(false,true).forall(first => {
        val retired = complete(w1,first,true)
        val hold = (t1,s.job.lease)
        val singleExit = workerExit(retired,hold,0)
        val m = refreshFixtureHint(finishCrew(retired,hold))
        val w2 = submitPeer(issueReplay(m,7,1))
        val t2 = ticket(w2.s.world.batch.fifo.head())
        and {
          m.job.first==1, m.job.cursor.pending==193, m.job.cursor.remaining==[2], install(m)==m,
          grant(refreshFixtureHint(retired),7,1)==0, grant(finishCrew(retired,hold),7,1)==0,
          join(singleExit,hold)==singleExit, grant(m,7,1)==1,
          finishCrew(w2.s,hold)==w2.s,
          m.released==[(t1,s.job.lease)], m.world.cells.get(B::a)==s.world.cells.get(B::a),
          m.world.batch.rows.get(B::b).pieces==3, t1._2==t2._2, t1._3<t2._3,
          fence(w2.s,t1,false)==w2.s, fence(w2.s,(2,t2._2,t2._3),true)==w2.s,
          peerFence(w2.s,w1.b)==w2.s, B::signalTicket(w2.s.world.batch,t2)==w2.s.world.batch,
          Set(false,true).forall(second => {
            val end = complete(w2,second,true)
            val done = install(finishCrew(end,(t2,s.job.lease)))
            val sent = flushPeer(done,start.io)
            end.released==[(t1,s.job.lease),(t2,s.job.lease)] and end.acquired==end.released and
              reap(end)==end and install(end)==end and install(done)==done and done.world.batch.rows.get(B::a).phase==B::NeedMask and
              done.world.cells.get(B::a)==s.world.saved.get(B::a).cell and done.world.pending.get(B::a)==2 and
              sent.writers==reference.writers and sent.batch.rows.get(B::b).sent==4 and
              done.world.cells.get(B::b)==solo.cells.get(B::b) and done.world.pending.get(B::b)==solo.pending.get(B::b)
          })
        }
      })
    }
  }))

  run replayCancelAndRetryTest = assert(D::fixtureLaws.forall(law => {
    val setup0 = setup(law)
    val s = setup0.s
    val first = submitPeer(issueReplay(s,4,1))
    val t = ticket(first.s.world.batch.fifo.head())
    val poll = peerFence(first.s,first.b)
    val failed = complete(first,false,false)
    val onlyReplay = fence(first.s,t,true)
    val retry = submitPeer(issueReplay(refreshFixtureHint(finishCrew(failed,(t,s.job.lease))),4,1))
    val again = install(finishCrew(complete(retry,true,true),(ticket(retry.s.world.batch.fifo.head()),s.job.lease)))
    val solo = D::finish(D::issue(D::finish(D::issue(s.world,[B::b])),[B::b]))
    val reference = flushPeer(s.with("world",solo),setup0.io)
    and {
      // Missing head fence prevents both reclamation and B's row adoption.
      reap(reap(cancel(poll)))==cancel(poll), grant(cancel(poll),4,1)==0,
      B::retire(onlyReplay.world.batch)==onlyReplay.world.batch,
      failed.job==s.job, failed.acquired==failed.released, failed.world.batch.rows.get(B::b).pieces==3,
      fence(retry.s,t,true)==retry.s, fence(fence(first.s,t,false),t,true)==fence(first.s,t,false),
      again.job.first==2, again.world.cells.get(B::a)==s.world.saved.get(B::a).cell,
      flushPeer(again,setup0.io).writers==reference.writers,
      // Change the live destination generation while the command is in FIFO.
      // The callback releases its own physical borrow. It cannot write the replacement.
      { val replacement = first.s.with("job",first.s.job.with("lease",s.job.lease+1))
        val out = complete(first.with("s",replacement),true,true)
        out.job==replacement.job and out.released==[(t,s.job.lease)] },
      Set(false,true).forall(bFirst => Set(false,true).forall(ok => 0.to(3).forall(i => {
        val at0 = if (i==0) cancel(first.s) else first.s
        val one = if (bFirst) peerFence(at0,first.b) else fence(at0,t,ok)
        val at1 = if (i==1) cancel(one) else one
        val both = if (bFirst) fence(at1,t,ok) else peerFence(at1,first.b)
        val at2 = if (i==2) cancel(both) else both
        val reaped = reap(at2)
        val at3 = if (i==3) cancel(reaped) else reaped
        val end = peerAdopt(reap(at3),first.b)
        val last = submitPeer(end)
        val four = peerAdopt(reap(peerFence(last.s,last.b)),last.b)
        end.acquired==[(t,s.job.lease)] and end.acquired==end.released and
          end.crews==first.s.crews and finishCrew(end,(t,s.job.lease)).crews==[] and
          end.job.first==(if (ok and i==3) 2 else 0) and install(end)==end and
          end.world.cells.get(B::a)==s.world.cells.get(B::a) and end.world.batch.rows.get(B::a).phase==B::RowError and
          fence(end,t,true)==end and end.world.batch.rows.get(B::b).pieces==3 and
          four.world.batch.rows.get(B::b).committed==4 and four.world.cells.get(B::b)==solo.cells.get(B::b) and
          flushPeer(four,setup0.io).writers==reference.writers
      })))
    }
  }))

  run replayPeerCreditTest = assert(D::fixtureLaws.forall(law => {
    val kept = beforeGrant(law,false)
    val stalled = kept.s
    val writer = W::service(kept.io.with("batch",stalled.world.batch),B::b,W::Count(3))
    val partial = batch(stalled,writer.batch)
    val w = writer.writers.get(B::b)
    val allBytes = W::service(writer,B::b,W::Count(w.bytes.length()-w.cursor))
    val ready = batch(partial,W::service(allBytes,B::b,W::FlushOk).batch)
    val noScan = ready.with("nextScan",-1)
    val recorded = mask(noScan).world.batch.rows.get(B::b)
    and {
      grant(stalled,4,1)==0, trySubmitPeer(stalled)==[], writer.writers.get(B::b).cursor==3,
      grant(partial,4,1)==0, trySubmitPeer(partial)==[],
      trySubmitPeer(batch(partial,allBytes.batch))==[],
      grant(ready,4,1)==2, trySubmitPeer(ready).length()==1,
      grant(noScan,4,1)==0, trySubmitPeer(noScan)==[],
      recorded.done==B::shards(B::b), recorded.phase==B::Masking,
    }
  }))
  pure def catalogWith(s:S,entries:List[H::Entry]): S =
    batch(s,s.world.batch.with("catalog",s.world.batch.catalog.with("entries",entries)))

  run replayHeadAdmissionTest = assert(D::fixtureLaws.forall(law => {
    val base = setup(law)
    val s = base.s
    val dense = s.world.batch.catalog.entries.head()
    val slow = {...dense,binary:72,kind:H::Gather,cap:1,packTicks:8,deviceTicks:1}
    val sparse = {...dense,binary:73,kind:H::Gather,cap:2,packTicks:4,deviceTicks:2}
    val miss = catalogWith(s,[])
    val limited = catalogWith(s,[sparse])
    val ready = mask(limited)
    val over = catalogWith(s,[slow,dense])
    val routes = catalogWith(s,[sparse,dense.with("deviceTicks",5),slow])
    val held = issueReplay(routes,4,1)
    val k = B::binding(s.world.batch.rows.get(B::b),B::b)
    val replaced = catalogWith(held,[])
    val submitted = submitPeer(replaced)
    val cmd = submitted.s.world.batch.fifo[1]
    val adopted = complete(submitted,true,true)
    val resumed = catalogWith(adopted,[dense])
    val last = submitPeer(resumed)
    val sent = peerAdopt(reap(peerFence(last.s,last.b)),last.b)
    val serial = D::finish(D::issue(D::finish(D::issue(s.world,[B::b])),[B::b]))
    val denied = catalogWith(s,[dense.with("rows",2),dense.with("order",123),
      dense.with("kind",H::CheckedDense),dense.with("kind",H::IntegerMass(5))])
    val b = held.world.batch
    val r = b.rows.get(B::b)
    val other = batch(held,B::updateRow(b,B::b,r.with("attempt",r.attempt+1)))
    val released = dropRevokedHead(other,k)
    val fresh = s.world.batch.rows.get(B::b)
    val nextGrammar = batch(s,B::updateRow(s.world.batch,B::b,fresh.with("ctx",fresh.ctx.with("grammar",k.ctx.grammar+1))))
    val nextKey = B::binding(nextGrammar.world.batch.rows.get(B::b),B::b)
    def alternate(row:R::Key,id:int): int = if (row.ctx.grammar==nextKey.ctx.grammar and Set(2,67).contains(id)) 1 else -1
    and {
      headFor(miss)==[], issueReplay(miss,4,1)==miss, trySubmitPeer(miss)==[],
      headFor(s.with("supportHint",[]))==[], headFor(s.with("supportHint",[{row:k,id:0}]))==[],
      headFor(s.with("supportHint",[{row:k.with("attempt",k.attempt+1),id:67}]))==[],
      headFor(s.with("supportHint",[{row:k,id:193}]))==headFor(s),
      // ID 67 remains legal, but its old grammar's evidence cannot cross the change.
      reserveWith(nextGrammar,4,1,0,89,alternate)==[],
      reserveWith(nextGrammar.with("supportHint",[{row:nextKey,id:2}]),4,1,0,89,alternate).head().count==2,
      headFor(ready.with("supportHint",[]))==headFor(ready),
      headFor(denied)==[], grant(catalogWith(s,[dense.with("deviceTicks",40)]),4,1)==0,
      // A slow reachable first choice cannot be replaced by a later fast one.
      grant(over,4,1)==0, grant(catalogWith(s,[dense,slow]),4,1)==2,
      grant(limited,4,1)==0, ready.world.batch.rows.get(B::b).mask.head().allowed==Set(67,193),
      reserve(ready,4,1,19,89)==[], reserve(ready,4,1,19,108).head().count==2,
      submitPeer(issueAt(ready,4,1,19,108)).s.world.batch.fifo[1].entry==[sparse],
      // (4,2) and (1,5) both satisfy the original bound. Combining their
      // independent maxima into (4,5) would spuriously reject this grant.
      19+8+4+5+56>89, grant(routes,4,1)==2,
      held.peerHead.head().catalog.entries==[sparse,dense.with("deviceTicks",5)],
      cmd.entry==[sparse], cmd.packed.head().key==k, submitted.s.peerHead==[],
      adopted.world.batch.rows.get(B::b).pieces==3, trySubmitPeer(adopted)==[],
      sent.world.cells.get(B::b)==serial.cells.get(B::b),
      flushPeer(sent,base.io).writers==flushPeer(s.with("world",serial),base.io).writers,
      submitted.b.issued.batch.catalog.entries==[], dropRevokedHead(held,k)==held,
      trySubmitPeer(other)==[], dropRevokedHead(other,k.with("attempt",4))==other,
      released.peerHead==[], released.world==other.world, released.acquired==other.acquired,
      // No positive witness in a closed grammar; a dense head alone cannot promise a token.
      headFor(batch(s,B::updateRow(s.world.batch,B::b,r.with("cursor",4))))==[],
    }
  }))
  run replayCountPolicyTest = {
    val s = setup(D::AppendHistory).s
    val b = s.world.batch
    val k = B::binding(b.rows.get(B::b),B::b)
    val dense = b.catalog.entries.head()
    val one = {...dense,binary:11,kind:H::Gather,cap:1}
    val three = {...dense,binary:12,kind:H::Gather,cap:3}
    val masks = 0.to(3).powerset().exclude(Set()).map(bits => R::empty(k).with("allowed",bits))
    assert(Set([], [one], [three,one], [one,three,dense], [three,one,dense], [dense,one],
        [three.with("order",55),one,dense]).forall(es => 1.to(4).forall(low => low.to(4).forall(high => {
      val full = b.catalog.with("entries",es)
      val choices = H::singletonChoices(full,b.activePlan,k,low,high)
      val possible = masks.filter(m => low<=m.allowed.size() and m.allowed.size()<=high)
      val selected = possible.map(m => H::selectEntry(full,b.activePlan,[m]))
      (choices!=[]) == not(selected.contains([])) and (choices==[] or
        (possible.forall(m => H::selectEntry(full.with("entries",choices),b.activePlan,[m])==
            H::selectEntry(full,b.activePlan,[m])) and
         choices.indices().forall(i => selected.contains([choices[i]]))))
    }))))
  }
}
