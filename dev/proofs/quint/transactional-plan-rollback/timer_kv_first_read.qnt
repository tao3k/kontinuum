// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module timer_kv_first_read {
  import fiber_unified_waiter_kernel_fanout as W from "./fiber_unified_waiter_kernel_fanout"
  import gerbil_fiber_bridge_fanout as G from "./gerbil_fiber_bridge_fanout"
  import org_frontier_registration as R from "./org_frontier_registration"

  // One scoped generation, CONTENT_REV=2, manifest=1. Start with an old
  // pair proof sampled at P. authority 0/1/2 = quiet/reserved/published Q.
  // est follows C102. Keep the gap between the parked CAS and %wake-fk!.
  type S = {authority:int,armed:bool,est:int,parked:bool,homeOwed:bool,returned:bool,completion:int,
            decision:int,atEvict:int,backing:int,lease:int,reads:int}
  pure val start:S = {authority:0,armed:false,est:0,parked:false,homeOwed:false,returned:false,completion:0,
                      decision:0,atEvict:-1,backing:1,lease:0,reads:0}
  pure def paths(s:S):int = if (s.authority==2) 8 else 0
  pure def oldPair(s:S):bool = s.authority==0 and paths(s)==R::boot.root
  pure def mayRead(s:S, sameTicket:bool):bool =
    sameTicket and s.completion==1 and paths(s)==8 and s.backing>0 and
      s.lease==s.backing and s.reads==0
  pure def step(s:S,e:str):S =
    if (e=="reserve" and s.authority==0) {...s,authority:1}
    else if (e=="arm" and s.authority==1) {...s,armed:true}
    else if (e=="park" and s.armed and not(s.parked))
      {...s,parked:true,est:if (s.est==0) 1 else s.est,
        returned:if (s.est==4) true else s.returned}
    else if (e=="fire" and s.armed and Set(0,1).contains(s.est)) {...s,est:4,homeOwed:s.est==1}
    else if (e=="normal" and s.armed and Set(0,1).contains(s.est))
      {...s,est:if (s.est==0) 3 else 2}
    else if (e=="home" and s.homeOwed) {...s,returned:true,homeOwed:false}
    else if (e=="post" and s.returned and s.completion==0) {...s,completion:1}
    else if (e=="publish" and s.est==4 and s.authority==1) {...s,authority:2}
    else if (e=="evict" and s.decision==0)
      {...s,atEvict:s.authority,decision:if (oldPair(s)) 1 else 2,
        backing:if (s.lease==0) 0 else s.backing}
    else if (e=="refill" and s.authority==2 and s.backing==0) {...s,backing:2}
    else if (e=="lease" and s.authority==2 and s.backing>0) {...s,lease:s.backing}
    else if (e=="read" and mayRead(s,true)) {...s,reads:s.reads+1}
    else s
  pure val ops = Set("reserve","arm","park","fire","normal","home","post","publish",
                      "evict","refill","lease","read")
  pure def after(s:S,es:List[str]):S = es.foldl(s,step)
  pure def expand(ss:Set[S]):Set[S] = ss.map(s => ops.map(e => step(s,e))).flatten()
  pure val reachable = 1.to(16).fold(Set(start),(ss,i) => expand(ss))
  run allInterleavingsTest = assert(expand(reachable)==reachable and reachable.forall(s =>
    (not(s.armed) or s.authority!=0) and
    (s.decision!=1 or s.atEvict==0) and
    (s.est!=4 or (s.authority>=1 and ops.forall(e => step(s,e).est==4))) and
    (s.completion==0 or (s.returned and s.est==4 and ops.forall(e => step(s,e).completion==1))) and
    (s.reads==0 or (s.reads==1 and s.est==4 and s.completion==1 and
      paths(s)==8 and s.lease>0 and s.lease==s.backing)) and
    not(mayRead(s,false)) and
    (s.est!=4 or after(s,["park","home","post","publish","refill","lease","read"]).reads==1)))

  run evictionBetweenFireAndPublicationTest = assert({
    val won = after(start,["reserve","arm","park","fire"])
    val waiting = after(won,["home","post","evict","lease","read"])
    val later = after(waiting,["publish","read","refill","lease","read","post","fire","read"])
    val rootFirst = after(won,["publish","lease","read","home","post","read"])
    val oldFirst = after(start,["evict","reserve","arm","fire","park","post","publish","lease","read"])
    paths(waiting)==0 and waiting.atEvict==1 and waiting.decision==2 and
      waiting.completion==1 and waiting.reads==0 and later.reads==1 and later.lease==2 and
      rootFirst.reads==1 and oldFirst.decision==1 and oldFirst.backing==0 and
      oldFirst.reads==0 and after(oldFirst,["refill","lease","read"]).reads==1
  })
  run missingFenceAndPulseControlsTest = assert({
    val early = after(start,["reserve","arm","fire","park","post"])
    val stalled = after(start,["reserve","arm","park","fire","publish","lease"])
    // A path-root-only check accepts the old pair in the reserved window.
    // A wake-only first read would touch P. Dropping a wake because Q is
    // absent leaves no second timer edge after publication.
    paths(early)==R::boot.root and not(oldPair(early)) and
      early.completion==1 and not(mayRead(early,true)) and
      step(early,"fire")==early and
      after({...early,returned:false,completion:0},["publish","lease","park","fire","home","post","read"]).reads==0 and
      stalled.est==4 and stalled.completion==0 and step(stalled,"read")==stalled
  })
  // Run the external, stateful actions themselves. Check their boundary
  // states against the split engine transition after the home wake returns.
  run upstreamEarlyWakeTest = W::init.then(W::timerFire).then(all {
    assert(W::est==after(start,["reserve","arm","fire"]).est and W::waiterResumed==0),
    W::waiterPark,
  }).then(all {
    assert(W::timerWon and W::waiterResumed==1 and after(start,["reserve","arm","fire","park"]).returned),
    W::init,
  })
  run upstreamParkedWakeTest = W::init.then(W::waiterPark).then(W::timerFire).then(W::producerClaim).then(all {
    assert(W::timerWon and not(W::producerClaimed) and W::waiterResumed==1 and
      after(start,["reserve","arm","park","fire","home"]).returned),
    W::init,
  })
  run upstreamCompletionTest = G::init.then(G::gerbilWaitOnCompletion).then(G::taskFinish(1))
    .then(G::bridgeTaskToCompletion).then(all {
      assert(G::dirAInv and G::compState==1 and G::bridgeDeliveries==
        after(start,["reserve","arm","fire","park","post","post"]).completion),
      G::init,
    })

  // Protected timeout mode. core retains the original P/Q, Completion,
  // page generation and first-read transitions. Only a real home take can
  // supply core's parked return. A successful park and relinquishment are
  // separate steps. Normal and early returns never issue a park receipt.
  type Home = {core:S, gen:int, parkWon:bool, receipt:int, stage:int, links:int, takes:int}
  pure def fresh(g:int):Home = {core:start,gen:g,parkWon:false,receipt:0,stage:0,links:0,takes:0}
  pure def helpable(h:Home, g:int):bool =
    g==h.gen and h.receipt==g and h.core.est==4
  pure def homeStep(h:Home, e:str, g:int):Home = {
    if (g!=h.gen) h
    else if (e=="release" and h.parkWon) {...h,receipt:g}
    else if (e=="hint" or e=="visit") {
      if (not(helpable(h,g))) h
      else if (h.stage==0) {...h,stage:1,links:h.links+1}
      else if (e=="visit" and h.stage==1)
        {...h,stage:2,takes:h.takes+1,core:step(h.core,"home")}
      else h
    }
    else if (e=="home") h
    else {...h,core:step(h.core,e),parkWon:h.parkWon or
      (e=="park" and h.core.armed and not(h.core.parked) and h.core.est==0)}
  }
  pure def replay(h:Home, es:List[str]):Home = es.foldl(h,(v,e)=>homeStep(v,e,v.gen))
  pure val homeOps = ops.exclude(Set("home")).union(Set("release","hint","visit"))
  pure def homeExpand(ss:Set[Home]):Set[Home] = ss.map(h=>homeOps.map(e=>homeStep(h,e,h.gen))).flatten()
  pure val homeReachable = 1.to(20).fold(Set(fresh(9)),(ss,_)=>homeExpand(ss))
  run protectedHomeClosureTest = assert(homeExpand(homeReachable)==homeReachable and homeReachable.forall(h=>
    h.links==(if(h.stage>0) 1 else 0) and h.takes==(if(h.stage==2) 1 else 0) and
    (h.stage==0 or (h.parkWon and h.receipt==h.gen and h.core.est==4)) and
    (not(h.parkWon) or h.core.returned==(h.takes==1)) and
    (h.core.reads==0 or (h.core.reads==1 and h.core.completion==1 and paths(h.core)==8 and
      h.core.backing>0 and h.core.lease==h.core.backing)) and
    (h.core.decision!=1 or h.core.atEvict==0) and homeStep(h,"hint",8)==h and
    (not(helpable(h,h.gen)) or replay(h,["visit","visit"]).takes==1)))

  run winnerNeverReturnsTest = assert({
    val paused = replay(fresh(9),["reserve","arm","park","fire","hint","evict"])
    val visible = replay(paused,["release","visit"])
    val taken = replay(visible,["visit","post","read"])
    val read = replay(taken,["publish","refill","lease","read","hint","visit","read"])
    val reused = replay(fresh(10),["reserve","arm","park","release","fire"])
    paused.stage==0 and paused.core.decision==2 and visible.stage==1 and
      taken.takes==1 and taken.core.reads==0 and read.core.reads==1 and
      read.core.lease==2 and read.links==1 and read.takes==1 and
      homeStep(reused,"hint",9)==reused and replay(reused,["visit","visit"]).takes==1
  })
  pure def rawPush(h:Home):int = if (h.core.est==4) 1 else 0
  run indistinguishableTerminalControlTest = assert({
    val early = replay(fresh(9),["reserve","arm","fire","park","release"])
    val parked = replay(fresh(9),["reserve","arm","park","release","fire"])
    // A monitor pushing the raw activation on est==4 adds a second
    // dispatch in the early case (self return) or when the winner resumes.
    early.core.est==parked.core.est and early.core.returned and not(parked.core.returned) and
      rawPush(early)+(if(early.core.returned) 1 else 0)==2 and
      rawPush(parked)+(if(parked.core.homeOwed) 1 else 0)==2 and
      replay(early,["visit","visit","hint"]).links==0 and
      homeStep(parked,"read",9)==parked and replay(parked,["hint","hint"]).takes==0
  })
}
