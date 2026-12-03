// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module timer_park_transfer {
  import timer_kv_first_read as H from "./timer_kv_first_read"

  // One admitted descriptor at a time. The physical cell is (fresh ticket
  // ordinal, word); 4 is early timeout and 5 is timeout after park transfer.
  // h.receipt is always zero in concrete storage. The old model receives
  // a projection of this cell only while servicing a hint or home visit.
  type T = {h:H::Home, word:int, sealed:bool, switched:bool, reported:bool, invoked:int}
  pure def boot(g:int):T = {h:H::replay(H::fresh(g),["reserve","arm"]),word:0,
    sealed:false,switched:false,reported:false,invoked:0}
  pure def baseEst(w:int):int = if (w==5) 4 else w
  pure def observed(z:T):H::Home =
    {...z.h,receipt:if (z.word==5) z.h.gen else 0}
  pure def sealFor(z:T, exits:Set[str]):T =
    if (exits!=Set() and exits.forall(x=>x=="scheduler" or x=="advisory")) {...z,sealed:true} else z
  pure def oldView(z:T):List[int] = [baseEst(z.word),if(z.h.parkWon) 1 else 0,if(z.reported) 1 else 0]
  pure def blockedOrNext(z:T, e:str, g:int):T = {
    if (z.h.gen!=g) z
    else if (e=="seal") sealFor(z,Set("scheduler","advisory"))
    else if (e=="park" and z.sealed and not(z.h.core.parked))
      {...z,h:H::homeStep(z.h,"park",g),word:if (z.word==0) 1 else z.word}
    else if (e=="fire" and Set(0,1).contains(z.word))
      {...z,h:H::homeStep(z.h,"fire",g),word:if(z.word==0) 4 else 5}
    else if (e=="normal" and Set(0,1).contains(z.word))
      {...z,h:H::homeStep(z.h,"normal",g),word:if(z.word==0) 3 else 2}
    else if (e=="switch" and z.h.parkWon) {...z,switched:true}
    else if (e=="report" and z.switched) {...z,reported:true}
    else if (e=="visit" or e=="hint") {
      val seen = H::homeStep(observed(z),e,g)
      {...z,h:{...seen,receipt:0}}
    }
    else if (e=="invokeHome" and z.h.takes==1 and z.invoked==0) {...z,invoked:1}
    else if ((e=="post" and (not(z.h.parkWon) or z.invoked==1)) or
      Set("publish","evict","refill","lease","read").contains(e))
      {...z,h:H::homeStep(z.h,e,g)}
    else z
  }
  pure def go(z:T, es:List[str]):T = es.foldl(z,(v,e)=>blockedOrNext(v,e,v.h.gen))
  pure val moves=Set("seal","park","fire","normal","switch","report","visit","hint",
                     "invokeHome","post","publish","evict","refill","lease","read")
  pure def expand(ss:Set[T]):Set[T] = ss.map(z=>moves.map(e=>blockedOrNext(z,e,z.h.gen))).flatten()
  // Breadth-first layers stop growing once the frontier is closed.
  pure val states=1.to(20).fold(Set(boot(9)),(ss,_)=>expand(ss))
  pure val homeOnly=["visit","visit","invokeHome","post","publish","refill","lease","read"]
  run transferClosureTest = assert(expand(states)==states and states.forall(z=>
    baseEst(z.word)==z.h.core.est and z.h.receipt==0 and
    (z.h.parkWon==Set(1,2,5).contains(z.word)) and
    (not(z.h.parkWon) or z.sealed) and (not(z.reported) or z.switched) and
    (z.h.takes==0 or z.word==5) and z.invoked<=z.h.takes and z.h.takes<=z.h.links and z.h.links<=1 and
    (not(z.h.parkWon) or z.h.core.reads==0 or z.invoked==1) and
    (z.h.core.reads==0 or (z.h.core.reads==1 and H::paths(z.h.core)==8 and z.h.core.lease>0 and
      z.h.core.lease==z.h.core.backing)) and
    (z.h.core.decision!=1 or z.h.core.atEvict==0) and
    (z.word!=5 or (go(z,homeOnly).invoked==1 and go(z,homeOnly).h.core.reads==1))))

  run switchedBeforeReportTest = assert({
    val cut=go(boot(9),["seal","park","switch","fire","evict"])
    val recovered=go(cut,homeOnly)
    val late=go(recovered,["report","hint","park","switch","visit","invokeHome","read"])
    val beforeSwitch=go(boot(9),["seal","park","fire","visit","visit","invokeHome"])
    cut.switched and not(cut.reported) and cut.h.receipt==0 and cut.h.core.decision==2 and
      not(recovered.reported) and recovered.invoked==1 and recovered.h.core.lease==2 and
      late.reported and late.h==recovered.h and late.invoked==1 and
      not(beforeSwitch.switched) and beforeSwitch.invoked==1
  })
  run earlyNormalAndReuseTest = assert({
    val early=go(boot(9),["fire","seal","park","visit","visit","invokeHome","post"])
    val normal=go(boot(9),["seal","park","normal","switch","fire","visit","invokeHome"])
    val old=go(boot(9),["seal","park","switch","fire","visit","visit","invokeHome"])
    // New occupancy of the same physical index has a fresh, non-recycled tag.
    val current=if(old.h.takes==1) go(boot(10),["seal","park","fire"]) else old
    val stale=blockedOrNext(blockedOrNext(current,"hint",9),"report",9)
    early.word==4 and early.h.core.returned and early.h.core.completion==1 and early.h.takes==0 and
      normal.word==2 and normal.h.takes==0 and stale==current and
      blockedOrNext(stale,"park",9)==current and go(current,homeOnly).invoked==1
  })
  run legacyGapAndUnsafeTailTest = assert({
    val privateTail=go(boot(9),["seal","park","fire"])
    val offStack=go(privateTail,["switch"])
    // Erase timeout origin and expose only a post-switch acknowledgment.
    val noAck=H::replay(offStack.h,["visit","visit","hint"])
    val unsafeTail=Set("scheduler","resumeOld")
    val wrong=go(privateTail,["visit","visit","invokeHome"]).invoked+
      (if(unsafeTail.contains("resumeOld")) 1 else 0)
    oldView(privateTail)==oldView(offStack) and noAck.takes==0 and wrong==2 and
      go(sealFor(boot(9),unsafeTail),["park","switch","fire","visit","invokeHome"]).h.takes==0
  })
}
