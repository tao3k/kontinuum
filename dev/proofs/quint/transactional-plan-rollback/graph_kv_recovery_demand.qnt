// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_recovery_demand {
  // U is unaffected by Q, H consumes U and Q, L and R consume H.
  pure val nodes = Set("U","H","L","R")
  pure val roots = Set("L","R")
  pure def parents(n:str):Set[str] =
    if (n=="U") Set() else if (n=="H") Set("U") else Set("H")
  pure def operand(n:str,q:int,read:str->int):int =
    if (n=="U") 17 else if (n=="H") read.get("U")*3+q
    else if (n=="L") read.get("H")+2 else read.get("H")*2
  pure val order = ["U","H","L","R"]
  pure val blank = nodes.mapBy(_ => -100)
  pure def evaluate(q:int,eval:Set[str],donor:str->int):str->int =
    order.foldl(donor,(a,n) => if (eval.contains(n)) a.set(n,operand(n,q,a)) else a)
  pure def cut(want:Set[str],donor:Set[str]):Set[str] =
    ["R","L","H","U"].foldl(want.exclude(donor),(w,n) =>
      if (w.contains(n)) w.union(parents(n).exclude(donor)) else w)
  pure def serves(want:Set[str],donor:Set[str],plan:Set[str]):bool =
    want.subseteq(plan.union(donor)) and plan.forall(n => parents(n).subseteq(plan.union(donor)))
  run leastCutTest = assert(nodes.powerset().forall(w =>
    nodes.powerset().forall(d => {
      val plan=cut(w,d)
      val ref=evaluate(2,nodes,blank)
      val image=nodes.mapBy(n => if (d.contains(n)) ref.get(n) else -100)
      serves(w,d,plan) and w.forall(n => evaluate(2,plan,image).get(n)==ref.get(n)) and
        nodes.powerset().forall(candidate => serves(w,d,candidate) implies plan.subseteq(candidate))
    })))
  run editOrHoleTest = assert({
    val prior=evaluate(1,nodes,blank)
    val current=evaluate(2,nodes,blank)
    val resident=nodes.exclude(Set("L"))
    val valid=resident.filter(n => prior.get(n)==current.get(n))
    val work=cut(roots,valid)
    cut(roots,resident)==Set("L") and work==Set("L","R","H") and
    cut(Set("L"),valid).size()+cut(Set("R"),valid).size()==4 and
    evaluate(2,work,prior)==current and evaluate(2,cut(roots,resident),prior)!=current
  })

  // 'fence' is an atomic handoff of the last OLD read of immutable a. Its
  // ticket also owns write x. Another ticket writes y and may retire first.
  type S = { t0:bool, t1:bool, pin:bool, decided:bool, finished:bool,
             source:str, spent:int, left:int, right:int, commits:int, toolCalls:int,
             receipt:int, peak:int }
  pure val policies=Set("cold","onRead","pin","fence","native","eagerCold")
  pure def initial(pol:str,eligible:bool):S = {
    t0:true,t1:true,pin:pol=="pin" and eligible,decided:false,finished:false,
    source:"",spent:4+(if (pol=="pin" and eligible) 2 else 0)+
      (if (pol=="fence" and eligible) 1 else 0)+(if (pol=="eagerCold") 21 else 0),
    left:if (pol=="eagerCold") evaluate(2,nodes,blank).get("L") else 0,
    right:if (pol=="eagerCold") evaluate(2,nodes,blank).get("R") else 0,
    commits:0,toolCalls:1,receipt:22,peak:if (pol=="eagerCold") 6 else 3
  }
  pure def held(s:S):Set[str] =
    (if (s.t0) Set("a","x") else Set()).union(if (s.t1) Set("y") else Set())
      .union(if (s.pin or s.source=="hit") Set("a") else Set())
      .union(if (s.source=="cold") Set("newU") else Set())
      .union(if (s.source=="cold" or s.source=="hit") Set("w1","w2") else Set())
  pure def sample(s:S):S = s.with("peak", if (held(s).size()>s.peak) held(s).size() else s.peak)
  pure def advance(s:S,ev:str,pol:str,need:bool,eligible:bool):S = {
    val watched=pol=="fence"
    if (ev=="x" and s.t0) {
      // Native comparator uses a reverse lookup at retirement. Both
      // controllers see the same public events and pay one unit per episode.
      val nativeClaim=pol=="native" and not(s.decided)
      val claim=((watched and not(s.decided)) or nativeClaim) and eligible
      val keep=s.pin or claim
      sample({...s,t0:false,pin:keep,spent:s.spent+1+(if (pol=="native" and eligible) 1 else 0)+(if (claim) 2 else 0)+(if (keep) 2 else 0)})
    } else if (ev=="y" and s.t1) sample({...s,t1:false,spent:s.spent+1})
    else if (ev=="d" and not(s.decided)) {
      val hit=eligible and (s.pin or s.t0) and pol!="cold" and pol!="eagerCold"
      val source=if (not(need)) "" else if (pol=="eagerCold") "ready" else if (hit) "hit" else "cold"
      val extra=if (source=="hit") 11 else if (source=="cold") 21 else 0
      // New read lifetime is acquired before the branch's standing pin drops.
      sample({...s,decided:true,pin:false,source:source,spent:s.spent+1+extra})
    } else if (ev=="f" and s.decided and not(s.finished)) {
      val material = if (eligible) 17 else 18
      val value = if (s.source=="ready") blank.set("L",s.left).set("R",s.right)
                  else if (s.source=="hit") evaluate(2,cut(roots,Set("U")),blank.set("U",material))
                  else if (s.source=="cold") evaluate(2,nodes,blank) else blank
      sample({...s,finished:true,source:"",spent:s.spent+1,commits:s.commits+1,
              left:if (s.source!="") value.get("L") else 0,right:if (s.source!="") value.get("R") else 0})
    } else s.with("spent",s.spent+1) // consume and deduplicate a repeated notice
  }
  pure val events=Set("x","y","d","f")
  // All 12 linear extensions, including delayed completion of the new read.
  pure val traces=events.tuples(events,events,events).filter(t =>
    Set(t._1,t._2,t._3,t._4).size()==4).map(t => [t._1,t._2,t._3,t._4])
    .filter(t => t.indices().exists(i => t.nth(i)=="d" and t.indices().exists(j => i<j and t.nth(j)=="f")))
  pure def play(trace:List[str],p:str,n:bool,eligible:bool):S =
    trace.foldl(initial(p,eligible),(s,e) => advance(s,e,p,n,eligible))
  run interleavingsTest = assert(traces.size()==12 and traces.forall(t => policies.forall(p =>
    Bool.forall(n => Bool.forall(g => {
      val s=play(t,p,n,g)
      val ref=evaluate(2,nodes,blank)
      s.finished and s.commits==1 and s.toolCalls==1 and s.receipt==22 and
        s.left==(if (n) ref.get("L") else 0) and s.right==(if (n) ref.get("R") else 0) and
        s.peak<=7 and s.spent<=29 and held(s)==Set() and
        ["y","f","x","d"].foldl(s,(a,e) => advance(a,e,p,n,g))==s.with("spent",s.spent+4)
    })))))
  // Checkpoint image is a,b,c. Only a is on the sealed observer slice.
  // Cold replay keeps immutable input and the effect receipt outside the pool.
  pure def keepPages(mode:str):Set[str] =
    if (mode=="full") Set("a","b","c") else if (mode=="anchor") Set("a") else Set()
  pure def occupied(t0:bool,t1:bool,mode:str):Set[str] =
    keepPages(mode).union(if (t0) Set("a","x") else Set()).union(if (t1) Set("y") else Set())
  pure def counts(t0:bool,t1:bool):List[int] =
    [occupied(t0,t1,"full").size(),occupied(t0,t1,"anchor").size(),occupied(t0,t1,"cold").size()]
  run physicalCutTest = assert(counts(true,true)==[5,3,3] and counts(false,true)==[4,2,1] and
    counts(true,false)==[4,2,2] and counts(false,false)==[3,1,0] and
    Bool.forall(x => Bool.forall(y => Set("full","anchor","cold").forall(m =>
      occupied(x,y,m).size()+(if (m=="cold") 3 else 2)<=7))))
  run lateTicketTest = assert({
    val a=play(["d","x"],"onRead",true,true)
    val b=advance(a,"x","onRead",true,true)
    b==a.with("spent",a.spent+1) and not(a.t0) and a.t1 and held(a)==Set("a","y","w1","w2") and
    held(advance(b,"f","onRead",true,true))==Set("y") and
    held(play(["y","d","f"],"onRead",false,true))==Set("a","x")
  })
  // Simulate reusing x for a new incarnation before the queued old device
  // store lands. Filtering the completion notification cannot undo that store.
  run outstandingWriteTest = assert({
    val atCancel=play(["y","d","f"],"onRead",false,true)
    val reassigned=Map("x"->99)
    val afterOldWrite=if (atCancel.t0) reassigned.set("x",7) else reassigned
    held(atCancel).contains("x") and afterOldWrite.get("x")!=99 and
      not(held(advance(atCancel,"x","onRead",false,true)).contains("x"))
  })
  // Both states can render the same text now. A later observer reads the
  // numerical suffix and the addressed existing receipt separately.
  pure def future(kv:int,receipt:int):(int,int,int) = (7,kv*3+2,receipt)
  pure def compatible(text:int,kv:int,receipt:int):bool =
    text==7 and future(kv,receipt)==future(17,22)
  // Two alternative replay recipes each require the immutable receipt.
  // Independent singleton release certificates cannot be unioned.
  pure def replayable(kept:Set[str],hasReceipt:bool,hasGrant:bool):bool =
    hasReceipt and hasGrant and (kept.contains("a") or kept.contains("original"))
  run recipeCutTest = assert(replayable(Set("a"),true,true) and replayable(Set("original"),true,true) and
    not(replayable(Set(),true,true)) and not(replayable(Set("original"),false,true)) and
    not(replayable(Set("a"),true,false)) and occupied(true,true,"full").size()<=5 and
    occupied(true,true,"full").size()+2>5)
  // A late index hit carries a prior physical generation. A write page cannot
  // become a donor by the mere fact that another branch still holds it.
  pure def readable(issued:int,current:int,grant:bool,immutable:bool,ready:bool):bool =
    issued==current and grant and immutable and ready
  run handoffTest = assert(readable(1,1,true,true,true) and not(readable(1,2,true,true,true)) and
    not(readable(1,1,false,true,true)) and not(readable(1,1,true,false,true)) and
    not(readable(1,1,true,true,false)) and
    not(held(play(["x","d"],"onRead",true,true)).contains("a")) and
    held(play(["d","x"],"onRead",true,true)).contains("a"))
  run observationTest = assert(compatible(7,17,22) and not(compatible(7,18,22)) and
    not(compatible(7,17,21)) and
    play(["x","y"],"fence",true,true)==play(["x","y"],"fence",false,true) and
    play(["y"],"fence",true,true)==play(["y"],"fence",false,true))
  pure def bill(p:str):int =
    3*play(["d","x","y","f"],p,true,true).spent+5*play(["d","x","y","f"],p,false,true).spent+
    3*play(["x","d","y","f"],p,true,true).spent+play(["x","d","y","f"],p,false,true).spent
  pure def rows(p:str):List[int] =
    [play(["d","x","y","f"],p,true,true).spent,play(["d","x","y","f"],p,false,true).spent,
     play(["x","d","y","f"],p,true,true).spent,play(["x","d","y","f"],p,false,true).spent]
  run commonBudgetTest = assert(bill("eagerCold")==348 and bill("cold")==222 and
    bill("pin")==194 and bill("onRead")==192 and bill("fence")==190 and bill("native")==190 and
    rows("eagerCold")==[29,29,29,29] and rows("cold")==[29,8,29,8] and rows("pin")==[21,10,23,12] and
    rows("onRead")==[19,8,29,8] and rows("fence")==[20,9,24,13] and rows("native")==rows("fence") and
    policies.forall(p => bill(p)<=348) and traces.forall(t => Bool.forall(n =>
      play(t,"fence",n,true).spent==play(t,"native",n,true).spent)))
}
