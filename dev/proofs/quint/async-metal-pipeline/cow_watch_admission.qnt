// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_watch_admission {
  import cow_timer_watch as W from "./cow_timer_watch"
  import cow_wake_help as H from "./cow_wake_help"
  import cow_join_park as P from "./cow_join_park"

  type Intent = {epoch:int, offer:H::Offer, consumed:int, due:int}
  // Physical lane order in this epoch. Packing #42 runs at home 3.
  pure val homes = [1,2,3]
  pure def request(lane:int,g:int):Intent = {
    val k={...P::original,home:homes.nth(lane),generation:g}
    {epoch:4,offer:H::binding(k),consumed:0,due:10}
  }
  pure val cold=request(2,7)
  pure def preparing(r:Intent):H::S = W::initial.with("w",
    {...W::initial.w,key:r.offer.key,sample:r.consumed})
  type Entry = {lane:int, ordinal:int, intent:Intent}
  type Pick = {entry:Entry,index:int,tag:int,turn:int}
  type State = {bank:W::Bank, logs:int->List[Intent], heads:int->int,
    pos:int, vacancy:int, selected:int, fence:int, cancelled:Set[Entry], awarded:Entry->Pick, closing:Set[Pick], grants:List[W::Watch], returns:int}
  // Start with every physical seat occupied. These two initial bindings
  // represent ordinary, distinct continuations, independent of #42.
  pure val full:State = {
    val first=W::bind(W::empty.with("width",2), preparing(request(0,80)),0,10)
    {bank:W::bind(first,preparing(request(1,81)),1,10),
     logs:Map(0->[],1->[],2->[]),heads:Map(0->0,1->0,2->0),
     pos:0,vacancy:-1,selected:-1,fence:-1,cancelled:Set(),awarded:Map(),closing:Set(),grants:[],returns:0}
  }
  // A home publishes the fully initialized intent and pinned attempt handle
  // in its own log. A replay of the same wait cannot acquire a second ordinal.
  pure def post(s:State,l:int,r:Intent):State = {
    if (not(s.logs.keys().contains(l)) or r.epoch!=s.bank.epoch) s else {
      val q=s.logs.get(l)
      if (homes.nth(l)!=r.offer.key.home or r.offer!=H::binding(r.offer.key) or
          q.indices().exists(i=>q.nth(i).offer.key==r.offer.key)) s
      else s.with("logs",s.logs.put(l,q.append(r)))
    }
  }
  pure def pending(s:State,l:int):List[Intent] = {
    val log=s.logs.get(l)
    log.slice(s.heads.get(l),log.length())
  }
  // Exact ack and take come from the old watch protocol, including its
  // tagged lease check. A second return cannot expose an outstanding vacancy.
  pure def retire(s:State,old:W::Watch,receipt:H::S):State = {
    val b=W::release(s.bank,receipt,old)
    if (s.vacancy>=0 or b==s.bank) s else
      {...s,bank:b,vacancy:old.index,returns:s.returns+1}
  }
  // Build a legitimate receipt by running the old occupant through its home.
  pure def due(s:State,i:int):{s:State,w:W::Watch,receipt:H::S} = {
    val w=s.bank.seats.get(i).w
    val r={epoch:w.epoch,offer:w.offer,due:w.due,consumed:w.consumed}
    val home=W::park(s.bank,preparing(r),i)
    val seal=home.with("w",P::inspect(P::commit17(home.w)))
    val b=W::probe(s.bank,seal,i,100)
    {s:s.with("bank",b),w:w,receipt:W::finish(b,seal,w)}
  }
  pure def freeOne(s:State,i:int):State = {
    val x=due(s,i)
    retire(x.s,x.w,x.receipt)
  }
  // Each probe reads one home. A vacancy survives a preemption or an empty
  // probe. The sole shard consumer freezes the selected FIFO head ordinal.
  pure def probe(s:State):State =
    if (s.vacancy<0 or s.selected>=0) s else {
      val found=pending(s,s.pos)!=[]
      {...s,pos:(s.pos+1)%homes.length(),selected:if (found) s.pos else -1,
       fence:if (found) s.logs.get(s.pos).length() else -1}
    }
  pure def sample(s:State):List[Pick] =
    if (s.selected<0 or s.vacancy<0 or s.heads.get(s.selected)>=s.fence) [] else [{
      entry:{lane:s.selected,ordinal:s.heads.get(s.selected),intent:pending(s,s.selected).head()},
      index:s.vacancy,tag:s.bank.serial,turn:s.returns}]
  pure def known(s:State,e:Entry):bool =
    s.logs.keys().contains(e.lane) and e.ordinal>=0 and e.ordinal<s.logs.get(e.lane).length() and
      s.logs.get(e.lane).nth(e.ordinal)==e.intent and e.intent.epoch==s.bank.epoch
  // The home acts under the authenticated owner context for this wait.
  // cancelled and awarded are two mutually exclusive terminal cell images.
  pure def cancel(s:State,owner:P::Key,e:Entry):State =
    if (not(known(s,e)) or owner!=e.intent.offer.key) s
    else if (s.awarded.keys().contains(e)) {
      val pick=s.awarded.get(e)
      val live=sample(s)==[pick] or (s.bank.seats.keys().contains(pick.index) and
        s.bank.seats.get(pick.index).w.tag==pick.tag and s.bank.seats.get(pick.index).w.offer==e.intent.offer)
      if (live) s.with("closing",s.closing.union(Set(pick))) else s
    } else s.with("cancelled",s.cancelled.union(Set(e)))
  // Sole shard owner checks the live sample before attempting its strong CAS.
  pure def claim(s:State,p:Pick):State =
    if (sample(s)!=[p] or s.cancelled.contains(p.entry) or s.awarded.keys().contains(p.entry)) s
    else s.with("awarded",s.awarded.put(p.entry,p))
  pure def materialize(s:State,p:Pick):State = {
    if (sample(s)!=[p] or not(s.awarded.keys().contains(p.entry)) or s.awarded.get(p.entry)!=p) s else {
      val l=p.entry.lane
      val r=p.entry.intent
      val b=W::bind(s.bank,preparing(r),p.index,r.due)
      if (b==s.bank) s else {
        val w=b.seats.get(p.index).w
        {...s,bank:b,vacancy:-1,selected:-1,fence:-1,heads:s.heads.put(l,p.entry.ordinal+1),
         grants:s.grants.append(w)}
      }
    }
  }
  pure def skipCancelled(s:State,p:Pick):State =
    if (sample(s)!=[p] or not(s.cancelled.contains(p.entry))) s else {
      val afterHead=p.entry.ordinal+1
      val more=afterHead<s.fence
      {...s,heads:s.heads.put(p.entry.lane,afterHead),selected:if (more) p.entry.lane else -1,
       fence:if (more) s.fence else -1}
    }
  pure def resolve(s:State,p:Pick):State =
    if (s.cancelled.contains(p.entry)) skipCancelled(s,p) else materialize(claim(s,p),p)
  pure def grant(s:State):State = sample(s).foldl(s,(v,p)=>resolve(v,p))
  // Finite closed-input driver for a qualified owner turn. Interleaving tests
  // call the very same probe, claim, skip and materialize as separate actions.
  pure def assignVacancy(s:State):State = {
    val work=homes.indices().fold(homes.length(),(n,l)=>n+pending(s,l).length())
    range(0,work).foldl(s,(v,_)=>if (v.vacancy<0) v else grant(probe(v)))
  }
  pure def eligibleToPark(s:State,r:Intent):bool = s.grants.indices().exists(i=>{
    val w=s.grants.nth(i)
    w.offer==r.offer and w.epoch==r.epoch and w.consumed==r.consumed and
      w.due==r.due and W::matches(s.bank,w) and
      not(s.closing.exists(p=>p.index==w.index and p.tag==w.tag and p.entry.intent==r))
  })
  pure def pressure(s:State,n:int):State =
    post(post(s,0,request(0,100+n)),1,request(1,100+n))
  pure def paid(s:State,n:int):State = assignVacancy(freeOne(pressure(s,n),n%2))

  run gateFullAndReplayTest = {
    val older=request(2,6)
    val old=post(full,2,older)
    val queued=post(old,2,cold)
    val x=due(queued,0)
    val vacant=retire(x.s,x.w,x.receipt)
    val selected=probe(probe(probe(vacant)))
    val hot=post(selected,0,request(0,90))
    val given=grant(hot)
    assert(queued.bank.seats.keys().size()==queued.bank.width and pending(queued,2)==[older,cold] and
      not(eligibleToPark(queued,cold)) and W::park(queued.bank,preparing(cold),0)==preparing(cold) and
      post(queued,2,cold)==queued and post(queued,0,cold)==queued and
      post(queued,2,cold.with("due",99))==queued and post(queued,2,cold.with("epoch",5))==queued and
      retire(x.s,x.w,preparing(older))==x.s and retire(vacant,x.w,x.receipt)==vacant and
      retire(vacant,queued.bank.seats.get(1).w,x.receipt)==vacant and
      given.grants.length()==1 and given.grants.head().offer==older.offer and pending(given,2)==[cold] and
      grant(given)==given and retire(given,x.w,x.receipt)==given and not(eligibleToPark(given,cold)))
  }

  // All hot lanes remain backlogged. Two physical seats, three ingress lanes,
  // one older request at cold's own home. Later same-home requests stay behind.
  run gateTightAndJoinTest = {
    val queued=post(post(post(full,2,request(2,6)),2,cold),2,request(2,8))
    val five=range(0,5).foldl(queued,(s,i)=>paid(s,i))
    val six=paid(five,5)
    val w=six.grants.nth(5)
    val home=W::park(six.bank,preparing(cold),w.index)
    val seal=home.with("w",P::inspect(P::commit17(home.w)))
    val adopted=W::probe(six.bank,seal,w.index,16)
    val ran=W::finish(adopted,seal,w)
    // Independent ordering: the seal arrives while #42 is still queued.
    val early=W::initial.with("w",P::commit17(P::start))
    val recheck=W::park(six.bank,early,w.index)
    assert(five.returns==5 and pending(five,2).head()==cold and not(eligibleToPark(five,cold)) and
      six.returns==6 and eligibleToPark(six,cold) and w.offer==H::token and
      six.grants.foldl([],(xs,w)=>xs.append(w.offer.key.home))==[1,2,3,1,2,3] and pending(six,2)==[request(2,8)] and
      six.grants.indices().map(i=>six.grants.nth(i).tag).size()==6 and home.w.phase==P::Parked and
      ran.links==[H::original] and ran.takes==ran.links and H::safe(ran) and
      recheck.w.phase!=P::Parked and recheck.w.fifo==[cold.offer.key])
  }

  // Releases can race arrivals between individual acquires and between
  // selection and grant. Exhaust all subsets of the nine hot arrival cuts
  // for three returns with cold at the head, reusing valid retirement receipts.
  pure def window(s:State,n:int,traffic:Set[int]):State = {
    val vacancy=freeOne(s,n%2)
    val result=range(0,3).foldl(vacancy,(v,k)=>{
      val j=3*n+k
      val arrived=if (traffic.contains(j)) pressure(v,j) else v
      probe(arrived)
    })
    grant(result)
  }
  run gateArrivalCutsTest = {
    val queued=post(full,2,cold)
    val patterns=0.to(8).powerset()
    assert(patterns.size()==512 and patterns.forall(p=>{
      val endState=range(0,3).foldl(queued,(s,n)=>
        if (eligibleToPark(s,cold)) s else window(s,n,p))
      eligibleToPark(endState,cold) and endState.returns<=3 and
        endState.grants.select(w=>w.offer==cold.offer).length()==1
    }))
  }

  // Mutant: a newly arriving hot home directly binds the freed seat.
  // No slot leaks. The owner and both seats keep working, but the cold
  // pending ordinal is identical after each iteration.
  pure def barge(s:State,n:int):State = {
    val vacancy=freeOne(s,n%2)
    val hot=post(vacancy,0,request(0,200+n))
    grant(probe(hot.with("pos",0)))
  }
  run gateBargingTest = {
    val queued=post(full,2,cold)
    val endState=range(0,12).foldl(queued,(s,n)=>barge(s,n))
    val quiet=range(0,12).foldl(queued,(s,n)=>assignVacancy(pressure(s,n)))
    assert(endState.returns==12 and endState.grants.length()==12 and
      endState.bank.seats.keys().size()==2 and endState.heads.get(2)==0 and
      pending(endState,2)==[cold] and not(eligibleToPark(endState,cold)) and
      quiet.returns==0 and quiet.grants==[] and pending(quiet,2)==[cold])
  }

  // A private intent has no release bound. Even the fair allocator can
  // complete earlier returns before the home takes its publication turn.
  run gatePrivateCutTest = {
    val before=range(0,8).foldl(full,(s,i)=>paid(s,i))
    val published=post(before,2,cold)
    val service=range(8,11).foldl(published,(s,i)=>
      if (eligibleToPark(s,cold)) s else paid(s,i))
    assert(before.returns==8 and pending(before,2)==[] and not(eligibleToPark(before,cold)) and
      pending(published,2)==[cold] and eligibleToPark(service,cold) and
      service.returns-published.returns<=3)
  }
}
