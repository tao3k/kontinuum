// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module taken_one_shot {
  import timer_park_transfer as P from "./timer_park_transfer"
  import srfi226_lockfree_oneshot_fanout as O from "./srfi226_lockfree_oneshot_fanout"

  // 1 and 2 are dispatch activations on the same logical home. A pin
  // addresses one immutable cell generation, never the recyclable FIFO node.
  // winner is a ghost for the private success return edge, invisible to
  // helpers. The public C25 cell state distinguishes only LIVE/CONSUMED.
  type S = {z:P::T, directory:bool, pins:int->int, winner:int}
  pure def taken(g:int):P::T=P::go(P::boot(g),["seal","park","fire","evict","visit","visit"])
  pure def start(g:int):S={z:taken(g),directory:true,pins:Map(1->0,2->0),winner:0}
  pure def cellState(s:S):int=if(s.winner==0) O::STATE_LIVE else O::STATE_CONSUMED
  pure def probe(s:S,f:int,g:int,homeOk:bool):S=
    if(homeOk and s.directory and g==s.z.h.gen and s.z.h.stage==2 and cellState(s)==O::STATE_LIVE)
      {...s,pins:s.pins.put(f,g)} else s
  pure def attempt(s:S,f:int,homeOk:bool,barrierOk:bool,promptOk:bool):S=
    if(s.pins.get(f)==s.z.h.gen and s.z.h.stage==2 and homeOk and barrierOk and promptOk and
       cellState(s)==O::STATE_LIVE) {...s,winner:f} else s
  pure def enter(s:S,f:int):S=
    if(s.winner==f and s.z.invoked==0) {...s,z:P::blockedOrNext(s.z,"invokeHome",s.z.h.gen)} else s
  pure def finish(s:S,e:str):S={...s,z:P::blockedOrNext(s.z,e,s.z.h.gen)}
  pure def op(s:S,f:int,e:str):S=
    if(e=="probe") probe(s,f,s.z.h.gen,true)
    else if(e=="attempt") attempt(s,f,true,true,true)
    else if(e=="enter") enter(s,f)
    else if(e=="unpin") {...s,pins:s.pins.put(f,0)}
    else if(e=="retire" and s.z.h.core.completion==1) {...s,directory:false}
    else if(Set("publish","post","refill","lease","read").contains(e)) finish(s,e)
    else s
  pure def drive(s:S,f:int,es:List[str]):S=es.foldl(s,(v,e)=>op(v,f,e))
  pure val ops=Set("probe","attempt","enter","unpin","retire","publish","post","refill","lease","read")
  pure def expand(ss:Set[S]):Set[S]=ss.map(s=>Set(1,2).map(f=>ops.map(e=>op(s,f,e))).flatten()).flatten()
  pure val states=1.to(15).fold(Set(start(9)),(ss,_)=>expand(ss))
  run cutsClosedTest=assert(expand(states)==states and states.forall(s=>
    s.z.h.links==1 and s.z.h.takes==1 and Set(0,1).contains(s.z.invoked) and
    (s.z.invoked==0 or cellState(s)==O::STATE_CONSUMED) and
    (s.z.invoked!=0 or s.directory) and
    (s.directory or (s.z.h.core.completion==1 and s.z.invoked==1 and cellState(s)==O::STATE_CONSUMED)) and
    (s.z.h.core.completion==0 or s.z.invoked==1) and
    (s.z.h.core.reads==0 or (s.z.invoked==1 and s.z.h.core.reads==1 and
      s.z.h.core.lease==2 and s.z.h.core.backing==2)) and
    Set(1,2).forall(f=>
      (s.winner==0 or attempt(s,f,true,true,true)==s) and
      (s.winner==f or enter(s,f)==s) and
      (s.winner!=0 or drive(s,f,["probe","attempt","enter"]).z.invoked==1))))

  run lateTakerAndRefillTest=assert({
    val both=probe(probe(start(9),1,9,true),2,9,true)
    val won=attempt(both,2,true,true,true)
    val late=drive(won,1,["attempt","enter","post","read"])
    val entered=enter(late,2)
    val stillP=drive(entered,2,["post","read"])
    val done=drive(stillP,2,["publish","refill","lease","read","enter","retire"])
    both.z.h.takes==1 and both.pins.get(1)==9 and both.pins.get(2)==9 and
      late==won and cellState(won)==O::STATE_CONSUMED and won.z.invoked==0 and
      stillP.z.invoked==1 and stillP.z.h.core.reads==0 and done.z.h.core.reads==1 and
      done.z.h.core.lease==2 and drive(done,1,["attempt","enter"])==done and
      drive(drive(both,1,["attempt"]),2,["attempt","enter"]).z.invoked==0
  })
  run pinnedGenerationAndPrecheckTest=assert({
    val a=probe(start(9),1,9,true)
    val b=drive(a,2,["probe","attempt","enter","post","retire"])
    // The index is reused only after entry acknowledgment. Old pins keep
    // the old consumed object alive; new lookup yields a distinct cell.
    val reused=if(not(b.directory)) {...start(10),pins:b.pins} else b
    probe(start(9),1,9,false)==start(9) and probe(start(9),2,8,true)==start(9) and
      attempt(a,1,true,false,true)==a and attempt(a,1,true,true,false)==a and
      attempt(a,1,false,true,true)==a and op(a,1,"retire")==a and
      reused.pins.get(1)==9 and attempt(reused,1,true,true,true)==reused and
      drive(reused,2,["probe","attempt","enter"]).z.invoked==1
  })
  // Mutant keeps private CAS returns when an operator forcibly reopens
  // the public cell. Count actual landing events along the single trace.
  type ResetTrace={publicState:S, permits:Set[int], landings:List[int]}
  pure def mutantJump(m:ResetTrace,f:int):ResetTrace=
    if(m.permits.contains(f)) {...m,permits:m.permits.exclude(Set(f)),landings:m.landings.append(f)} else m
  run privatePayloadAndRearmControlsTest=assert({
    val hidden={...start(9),directory:false}
    val won=drive(start(9),1,["probe","attempt"])
    // Clearing CONSUMED leaves the paused first winner's return edge
    // intact; the mutant gives a second frame its own successful edge.
    val reset:ResetTrace={publicState:{...won,winner:0},permits:Set(won.winner),landings:[]}
    val second=drive(reset.publicState,2,["probe","attempt"])
    val twice={...reset, publicState:second,permits:reset.permits.union(Set(second.winner))}
    val late=mutantJump(mutantJump(twice,2),1)
    drive(hidden,2,["probe","attempt","enter"])==hidden and
      drive(won,2,["probe","attempt","enter"])==won and
      late.landings==[2,1] and late.permits==Set()
  })
  run supplierConsumeRaceTest=O::init.then(O::invokeOneShot(2)).then(O::invokeOneShot(1))
    .expect(O::allInvariants and O::cellState==O::STATE_CONSUMED and O::invokeWins==1)
}
