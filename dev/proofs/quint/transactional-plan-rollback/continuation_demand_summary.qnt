// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module continuation_demand_summary {
  import profile_demand_repair as Home from "./profile_demand_repair"
  import cow_join_park as Park from "../async-metal-pipeline/cow_join_park"
  // Ports are return, stop, two distinct parked sites. Row 3 is foreign.
  pure val ports=0.to(3)
  pure val universe=0.to(3)
  type Node={op:str,key:int,a:int,b:int,rows:Set[int]}
  pure def leaf(e:int,rows:Set[int]):Node={op:"leaf",key:e,a:0,b:0,rows:rows}
  pure def join(op:str,k:int,a:int,b:int):Node={op:op,key:k,a:a,b:b,rows:Set()}
  pure val hole=join("opaque",0,0,0)
  type Path={port:int,rows:Set[int]}
  pure def path(e:int,rows:Set[int]):Path={port:e,rows:rows}
  // Enumerative semantic oracle over one fixed valuation, independent of the circuit.
  pure def paths(g:List[Node],yes:bool):Set[Path]=g.foldl(List(),(tab,n)=>{
    val result=if(n.op=="leaf") Set(path(n.key,n.rows))
      else if(n.op=="opaque") ports.map(e=>universe.powerset().map(xs=>path(e,xs))).flatten()
      else {
        val a=tab[n.a]
        val b=tab[n.b]
        if(n.op=="alt") a.union(b) else if(n.op=="choice") (if(yes) a else b)
        else a.filter(x=>x.port!=n.key).union(a.filter(x=>x.port==n.key).map(x=>
          b.map(y=>path(y.port,x.rows.union(y.rows)))).flatten())
      }
    tab.append(result)
  })[g.length()-1]
  type Pair={clean:Set[int],escape:Set[int]}
  type Table=int->Pair
  pure val zero:Pair={clean:Set(),escape:Set()}
  pure def plus(a:Pair,b:Pair):Pair={clean:a.clean.union(b.clean),escape:a.escape.union(b.escape)}
  pure def times(a:Pair,b:Pair):Pair={
    clean:a.clean.intersect(b.clean),
    escape:a.escape.intersect(b.clean.union(b.escape)).union(a.clean.intersect(b.escape))}
  pure def limit(a:Pair,mask:Set[int]):Pair={clean:a.clean.intersect(mask),escape:a.escape.intersect(mask)}
  // Lanes may have distinct cover/choice columns. Every complement is scoped to live.
  pure def evaluated(g:List[Node],live:Set[int],covers:int->Set[int],yes:Set[int]):Table=
    g.foldl(List(),(tab,n)=>tab.append(ports.mapBy(e=>{
      if(n.op=="leaf"){
        val pass=n.rows.fold(live,(s,r)=>s.intersect(covers.get(r)))
        if(e==n.key) {clean:pass,escape:live.exclude(pass)} else zero
      }else if(n.op=="opaque") {clean:live,escape:live}
      else {
        val a=tab[n.a]
        val b=tab[n.b]
        if(n.op=="alt") plus(a.get(e),b.get(e))
        else if(n.op=="choice") plus(limit(a.get(e),yes),limit(b.get(e),live.exclude(yes)))
        else plus(if(e==n.key) zero else a.get(e),times(a.get(n.key),b.get(e)))
      }
    })))[g.length()-1]
  pure def wellFormed(g:List[Node]):bool=g!=[] and g.indices().forall(i=>{
    val n=g[i]
    if(n.op=="leaf") ports.contains(n.key) and n.rows.subseteq(universe)
    else if(n.op=="opaque") true else
      Set("alt","choice","attach").contains(n.op) and n.a>=0 and n.b>=0 and n.a<i and n.b<i and
      (n.op!="choice" or n.key==0) and (n.op!="attach" or Set(0,2,3).contains(n.key))
  })
  pure def packed(g:List[Node],live:Set[int],covers:int->Set[int],yes:Set[int]):Table=
    if(wellFormed(g)) evaluated(g,live,covers,yes)
    else ports.mapBy(_=>{clean:live,escape:live})
  pure val probes=0.to(15)
  pure def allowed(i:int):Set[int]=0.to(2).filter(r=>if(r==0) i%2==1 else if(r==1) (i/2)%2==1 else (i/4)%2==1)
  pure def columns(live:Set[int]):int->Set[int]=universe.mapBy(r=>live.filter(i=>allowed(i).contains(r)))
  pure def choice(live:Set[int]):Set[int]=live.filter(i=>(i/8)%2==1)
  pure def kernel(g:List[Node]):Table=packed(g,probes,columns(probes),choice(probes))
  pure def agrees(g:List[Node]):bool={
    val table=kernel(g)
    val a=paths(g,true)
    val b=paths(g,false)
    probes.forall(i=>{
      val options=if(choice(probes).contains(i)) a else b
      ports.forall(e=>{
        val exit=options.filter(x=>x.port==e)
        val v=table.get(e)
        v.clean.contains(i)==exit.exists(x=>x.rows.subseteq(allowed(i))) and
        v.escape.contains(i)==exit.exists(x=>not(x.rows.subseteq(allowed(i))))
      })
    })
  }
  pure val atoms=[leaf(0,Set(0)),leaf(0,Set(1))]
  pure val correlated=atoms.concat([join("choice",0,0,1),join("choice",0,1,0),join("attach",0,2,3)])
  run summaryCorrelationTest=assert({
    val mixed=atoms.concat([join("alt",0,0,1),join("alt",0,1,0),join("attach",0,2,3)])
    agrees(correlated) and agrees(mixed) and kernel(mixed).get(0).clean.contains(1) and
      not(kernel(correlated).get(0).clean.contains(1)) and not(kernel(correlated).get(0).clean.contains(9))
  })
  run summaryHistoryTest=assert({
    val first=atoms.append(join("choice",0,0,1))
    val swapped=atoms.append(join("choice",0,1,0))
    val aligned=first.append(join("attach",0,2,2))
    val alternatives=Set(false,true)
    val alignedReads=alternatives.map(v=>paths(first,v)).flatten()
    val swappedReads=alternatives.map(v=>paths(swapped,v)).flatten()
    // Lanes 1 and 9 both cover row 0, under opposite valuations.
    val worlds=Set(1,9)
    alignedReads==swappedReads and agrees(aligned) and agrees(correlated) and
      kernel(aligned).get(0).clean.intersect(worlds)==Set(9) and
      kernel(correlated).get(0).clean.intersect(worlds)==Set()
  })
  run summaryOracleTest=assert({
    val ops=Set("alt","choice","attach")
    val atomsToTry=Set(leaf(0,Set()),leaf(0,Set(0)),leaf(1,Set(1)),leaf(2,Set(0,2)),hole)
    atomsToTry.forall(a=>atomsToTry.forall(b=>ops.forall(op=>
      (if(op=="attach") Set(0,2) else Set(0)).forall(k=>agrees([a,b,join(op,k,0,1)])))))
  })
  run summaryResumeTest=assert({
    val g=[leaf(2,Set(0)),leaf(3,Set(1)),join("alt",0,0,1),leaf(0,Set(2)),join("attach",2,2,3)]
    val bad=[leaf(1,Set()),leaf(0,Set(2)),join("attach",0,0,1)]
    agrees(g) and paths(g,false)==Set(path(3,Set(1)),path(0,Set(0,2))) and
      kernel(bad).get(0)==zero and kernel(bad).get(1).clean==probes and agrees(bad)
  })
  run summaryOpaqueTest=assert({
    val g=[leaf(0,Set(0)),hole,join("attach",0,0,1)]
    val mixed=[leaf(0,Set()),leaf(0,Set(2)),join("alt",0,0,1)]
    agrees(g) and agrees(mixed) and ports.forall(e=>not(kernel(g).get(e).clean.contains(0)) and
      kernel(g).get(e).clean.contains(1) and kernel(g).get(e).escape==probes) and
      kernel(mixed).get(0).clean==probes and kernel(mixed).get(0).escape.contains(0)
  })
  run summaryPackingTest=assert({
    // Two words, one tail lane, a hole in the first word and an out-of-cohort choice bit.
    val live=0.to(64).exclude(Set(23))
    val c=columns(live)
    val yes=choice(live).union(Set(89))
    val whole=packed(correlated,live,c,yes)
    val chunks=Set(live.intersect(0.to(63)),Set(64))
    val emptyRead=[leaf(0,Set())]
    ports.forall(e=>whole.get(e)==chunks.fold(zero,(z,part)=>plus(z,packed(correlated,part,c,yes).get(e)))) and
      chunks.forall(part=>packed(emptyRead,part,c,yes).get(0)=={clean:part,escape:Set()}) and
      whole.get(0).clean==live.filter(i=>Set(0,1).subseteq(allowed(i))) and
      whole.get(0).escape==live.exclude(whole.get(0).clean)
  })

  run summaryGapTest=assert({
    val malformed=Set([join("foreign-op",0,0,0)],[join("alt",0,1,1)],
      [leaf(8,Set())],atoms.append(join("attach",1,0,1)),atoms.append(join("choice",7,0,1)))
    malformed.forall(g=>not(wellFormed(g)) and ports.forall(e=>
      kernel(g).get(e)=={clean:probes,escape:probes}))
  })
  pure def noCoveredExit(t:Table,live:Set[int]):Set[int]=
    ports.fold(live,(s,e)=>s.exclude(t.get(e).clean))
  run summaryAllExitsTest=assert({
    val g=[leaf(0,Set(0)),leaf(1,Set()),join("alt",0,0,1)]
    val t=kernel(g)
    val noCheap=noCoveredExit(t,probes)
    not(t.get(0).clean.contains(0)) and t.get(1).clean.contains(0) and noCheap==Set()
  })
  pure def pairChain(stages:Set[int],lanes:Set[int],columns:int->Set[int]):Pair={
    val clean=stages.fold(lanes,(s,k)=>s.intersect(columns.get(2*k).union(columns.get(2*k+1))))
    val stay=stages.fold(lanes,(s,k)=>s.intersect(columns.get(2*k).intersect(columns.get(2*k+1))))
    {clean:clean,escape:lanes.exclude(stay)}
  }
  run summaryEightStagesTest=assert({
    val stages=0.to(7)
    val traces=stages.fold(Set(Set()),(prefixes,k)=>
      prefixes.map(xs=>xs.union(Set(2*k))).union(prefixes.map(xs=>xs.union(Set(2*k+1)))))
    val lanes=0.to(63)
    val divisors=[1,2,4,8,16,32]
    val cover=lanes.mapBy(i=>0.to(15).filter(r=>
      if(r<6) (i/divisors[r])%2==1 else (i+r*r+3*r)%17<i%18))
    val columns=0.to(15).mapBy(r=>lanes.filter(i=>cover.get(i).contains(r)))
    val answer=pairChain(stages,lanes,columns)
    traces.size()==256 and traces.forall(t=>t.size()==8) and lanes.map(i=>cover.get(i)).size()==64 and lanes.forall(i=>
      answer.clean.contains(i)==traces.exists(t=>t.subseteq(cover.get(i))) and
        answer.escape.contains(i)==traces.exists(t=>not(t.subseteq(cover.get(i)))))
  })
  type Stamp={domain:int,shape:int,index:int}
  type Key={site:int,owner:int,reg:int}
  type Lane={key:Key,grant:int,profile:int,cover:int,valuation:bool,live:bool}
  type S={at:Stamp,lane:Lane,adoptions:int}
  type Receipt={at:Stamp,who:Lane,closed:bool}
  pure val initial:S={at:{domain:4,shape:1,index:1},lane:{key:{site:2,owner:8,reg:1},
    grant:1,profile:3,cover:3,valuation:false,live:true},adoptions:0}
  // One lane with known positive closure (reachable clean, no escape).
  // The word is private to the owner. Dispatch still needs its one-shot.
  pure def prepare(s:S):Receipt={
    val t=kernel(correlated).get(0)
    val probe=s.lane.cover+(if(s.lane.valuation) 8 else 0)
    {at:s.at,who:s.lane,closed:s.lane.cover>=0 and s.lane.cover<8 and
      t.clean.contains(probe) and not(t.escape.contains(probe))}
  }
  pure def dispatch(s:S,r:Receipt):S=if(r.closed and r.at==s.at and r.who==s.lane and s.lane.live)
    {...s,lane:s.lane.with("live",false),adoptions:s.adoptions+1} else s
  pure def rearm(s:S,profile:int):S={...s,lane:{...s.lane,
    key:s.lane.key.with("reg",s.lane.key.reg+1),profile:profile,live:true}}
  run summaryCustodyTest=assert({
    val old=prepare(initial)
    val once=dispatch(initial,old)
    val reused=rearm(once,3)
    val revoked=initial.with("lane",initial.lane.with("grant",2))
    val recut=initial.with("at",initial.at.with("index",2))
    val other=initial.with("at",initial.at.with("domain",5))
    val changed=initial.with("lane",initial.lane.with("profile",1))
    val narrower=initial.with("lane",initial.lane.with("cover",1))
    val newDraw=initial.with("lane",initial.lane.with("valuation",true))
    val current=dispatch(reused,prepare(reused))
    old.closed and once.adoptions==1 and dispatch(once,old)==once and
      dispatch(reused,old)==reused and current.adoptions==2 and
      dispatch(revoked,old)==revoked and dispatch(recut,old)==recut and dispatch(other,old)==other and
      dispatch(changed,old)==changed and prepare(changed).closed and
      dispatch(narrower,old)==narrower and not(prepare(narrower).closed) and
      dispatch(newDraw,old)==newDraw and prepare(newDraw).closed
  })
  // The flight owner retains the immutable original table on first retirement.
  // A positive group receipt allows the home to inspect each reader's lane.
  type Result={origin:Home::Ticket,at:Stamp,entries:Set[Receipt]}
  type Book={home:Home::S,results:Home::Ticket->Result}
  pure def retireEvidence(b:Book,t:Home::Ticket,r:Result):Book={
    val h=b.home
    val valid=r.at.domain==t.domain and r.at.shape==t.epoch and
      r.at.shape==h.epoch and r.at.index==h.head
    if(r.origin!=t or not(h.pending.contains(t))) b else
      {home:Home::retire(h,t,valid),results:b.results.put(t,r)}
  }
  // One supplied manifest lane per live registration. The home reads its own
  // identity and grant. An old wake cannot clear a newer registration.
  pure def resumeEvidence(b:Book,lane:S,w:Home::Wait):Home::S={
    val h=b.home
    if(not(Home::matches(h,w)) or not(b.results.keys().contains(w.job))) h else {
      val r=b.results.get(w.job)
      val mine=r.entries.filter(e=>e.at==r.at and e.who==lane.lane)
      val ok=mine.size()==1 and mine.forall(e=>e.closed) and r.at==lane.at and
        r.at.index==h.head and lane.lane.live and lane.lane.key.owner==w.id and
        lane.lane.key.reg==w.reg and lane.lane.grant==w.grant
      if(ok) Home::resume(h,w) else if(h.phases.get(w.id)==Park::Linked) Home::cancel(h,w) else h
    }
  }
  run summaryParkedHomeTest=assert({
    val h=Home::demand(Home::start(16),8,0)
    val w=h.waits.get(8)
    val r={origin:w.job,at:initial.at,entries:Set(prepare(initial))}
    val parked=Home::events(h,w,["arm","check","sleep"])
    val book:Book={home:parked,results:Map()}
    val ready=retireEvidence(book,w.job,r)
    val pending=ready.with("home",Home::events(ready.home,w,["signal","link"]))
    val once=resumeEvidence(pending,initial,w)
    val changed=Home::changeGrant(pending.home,8,false)
    val reused=Home::demand(Home::cancel(pending.home,w),8,0)
    val moved=Home::catchUp(Home::carryEdit(pending.home))
    ready.home.pending==Set() and once.uses.length()==1 and Home::safe(once) and
      resumeEvidence(pending.with("home",once),initial,w)==once and
      resumeEvidence(pending.with("home",changed),initial,w).uses==[] and
      resumeEvidence(pending.with("home",moved),initial,w).uses==[] and
      resumeEvidence(pending.with("home",reused),initial,w)==reused and
      resumeEvidence(pending,rearm(initial,3),w).uses==[] and
      retireEvidence(book.with("home",Home::carryEdit(parked)),w.job,r).home.terminal==Set({job:w.job,ok:false}) and
      retireEvidence(book,w.job,r.with("origin",w.job.with("plan",9)))==book and
      retireEvidence(ready,w.job,r.with("entries",Set()))==ready
  })
  run summarySharedFlightTest=assert({
    val h=Home::demand(Home::demand(Home::start(16),8,0),9,0)
    val w=h.waits.get(9)
    val peer=initial.with("lane",initial.lane.with("key",initial.lane.key.with("owner",9)))
    val park=Home::events(h,w,["arm","check","sleep"])
    val start:Book={home:park,results:Map()}
    val r={origin:w.job,at:initial.at,entries:Set(prepare(initial))}
    // Reader 9 has the same Profile and ticket. Only the second table includes 9.
    val fixtures=Set(r,r.with("entries",r.entries.union(Set(prepare(peer)))))
    fixtures.forall(table=>{
      val ready=retireEvidence(start,w.job,table)
      val linked=ready.with("home",Home::events(ready.home,w,["signal","link"]))
      val used=resumeEvidence(linked,peer,w)
      Home::safe(used) and used.uses.length()==(if(table==r) 0 else 1) and
        resumeEvidence(linked,initial,w).uses==[]
    })
  })

}
