// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module continuation_retention_choice {
  // One optional successor publication installs a timeout clause. Capsule
  // e0 arrives asynchronously from ASCENT. The pool owner commits placement
  // once. Later evidence cannot restore an already evicted private page.
  type Pool = {epoch:int,capsule:bool,cutEpoch:int,aPages:int,tool:bool,timeout:bool,
               a:int,b:bool,first:int,rows:int}
  pure val initPool:Pool = {epoch:0,capsule:false,cutEpoch:-1,aPages:-1,tool:false,timeout:false,
                             a:0,b:false,first:-1,rows:0}
  pure def work(p:int):int = if (p==5) 4 else 43-8*p
  pure val ops = Set("capsule","newPlan","cut","tool","timeout","aRead","aCommit","receipt","bRead")
  pure def event(s:Pool,e:str):Pool =
    if (e=="capsule") {...s,capsule:true}
    else if (e=="newPlan") {...s,epoch:1}
    else if (e=="cut" and s.aPages<0)
      {...s,cutEpoch:s.epoch,aPages:if (s.capsule and s.epoch==0) 5 else 3}
    else if (e=="tool") {...s,tool:true}
    else if (e=="timeout" and s.epoch==1) {...s,timeout:true}
    else if (e=="aRead" and s.aPages>=0 and s.a==0)
      {...s,a:1,first:if (s.first<0) 0 else s.first,rows:s.rows+work(s.aPages)}
    else if (e=="aCommit" and s.a==1) {...s,a:2}
    else if (e=="receipt" and s.a==2) {...s,a:3}
    else if (e=="bRead" and s.aPages>=0 and not(s.b) and ((s.a==3 and s.tool) or s.timeout))
      {...s,b:true,first:if (s.first<0) 1 else s.first,rows:s.rows+work(5-s.aPages)}
    else s
  pure def succs(s:Pool):Set[Pool] = ops.map(e => event(s,e))
  pure def expand(states:Set[Pool]):Set[Pool] = states.map(s => succs(s)).flatten()
  // Monotone one-shot transitions; check fixed-point closure explicitly.
  pure val reachable = 1.to(10).fold(Set(initPool),(states,i) => expand(states))
  run serviceAndPlacementTest = assert(expand(reachable)==reachable and reachable.forall(s =>
    (s.cutEpoch!=1 or s.aPages==3) and (s.epoch!=0 or s.first!=1) and
    (s.aPages!=5 or s.cutEpoch==0) and
    (s.a==0 or not(s.b) or s.rows==(if (s.aPages==5) 47 else 46)) and
    (s.first!=1 or s.a!=0 or s.rows==work(5-s.aPages))))

  pure def follow(es:List[str]):Pool = es.foldl(initPool,event)
  run orderWitnessesTest = assert({
    val late = follow(["capsule","cut","newPlan","timeout","bRead"])
    val stale = follow(["newPlan","capsule","cut","timeout","bRead"])
    val waiting = follow(["capsule","tool","cut","bRead","aRead"])
    val both = follow(["capsule","tool","cut","aRead","aCommit","receipt","bRead"])
    late.first==1 and late.rows==43 and stale.first==1 and stale.rows==27 and
      waiting.first==0 and waiting.rows==4 and both.first==0 and both.rows==47 and
      Set(late,stale,waiting,both).subseteq(reachable)
  })

  // Two live members (0,1) of a certified frontier; 2 stands for any of
  // twelve outsiders. Only the owner can consume a capsule for epoch 0 at
  // eviction. A new plan opens an independent route for the outsider.
  type Frontier = {epoch:int, seen:bool, cutEpoch:int, usePair:bool, first:int, released:bool, outsideRead:bool}
  pure val start:Frontier = {epoch:0, seen:false, cutEpoch:-1, usePair:false, first:-1, released:false, outsideRead:false}
  pure val moves = Set("capsule","newPlan","evict","a","b","release","outside")
  pure def move(s:Frontier,e:str):Frontier =
    if (e=="capsule") {...s,seen:true}
    else if (e=="newPlan") {...s,epoch:1}
    else if (e=="evict" and s.cutEpoch<0)
      {...s,cutEpoch:s.epoch,usePair:s.seen and s.epoch==0}
    else if (s.cutEpoch>=0 and s.first<0 and (e=="a" or e=="b"))
      {...s,first:if (e=="a") 0 else 1}
    else if (e=="release" and Set(0,1).contains(s.first)) {...s,released:true}
    else if (e=="outside" and s.cutEpoch>=0 and (s.released or s.epoch==1))
      {...s,outsideRead:true,first:if (s.first<0) 2 else s.first}
    else s
  pure def nextFrontier(states:Set[Frontier]): Set[Frontier] =
    states.map(s => moves.map(e => move(s,e))).flatten()
  pure val allFrontiers = 1.to(8).fold(Set(start),(ss,i) => nextFrontier(ss))
  run pairPlacementTest = assert(nextFrontier(allFrontiers)==allFrontiers and allFrontiers.forall(s =>
    (s.epoch!=0 or s.first!=2) and (not(s.usePair) or s.cutEpoch==0) and
    (not(s.usePair and s.first==2) or s.epoch==1) and
    (not(s.released) or Set(0,1).contains(s.first))))
  pure def path(es:List[str]):Frontier = es.foldl(start,move)
  run incompleteTraceTest = assert({
    val onTime = path(["capsule","evict","a","release","outside"])
    val late = path(["evict","capsule","a","release","outside"])
    val alternateFirst = path(["capsule","evict","newPlan","outside"])
    val stale = path(["newPlan","capsule","evict","outside"])
    onTime.first==late.first and onTime.outsideRead and late.outsideRead and
      onTime.usePair and not(late.usePair) and alternateFirst.usePair and
      alternateFirst.first==2 and not(stale.usePair) and stale.first==2 and
      path(["capsule","evict","b"]).first==1 and
      Set(onTime,late,alternateFirst,stale).subseteq(allFrontiers)
  })

  // CONTENT_REV 1 -> 2; the old index manifest names 1. An independent
  // path can be added for peer 8. Compare the compiled posting roots with
  // a family-by-family cold scan at the owner's eviction event.
  pure val families = 0.to(13)
  pure val producers = families.filter(q => q<2)
  pure def coldRows(doc:int,receipt:int,escape:bool):Set[int] =
    families.filter(q => q<2 or doc==receipt or (q==8 and escape))
  type Edit = {doc:int, receipt:int, escape:bool, phase:int, srcDoc:int, srcReceipt:int,
               srcEscape:bool, gate:bool, result:Set[int], done:bool, adopted:bool, exact:bool}
  pure val beginEdit:Edit = {doc:1,receipt:1,escape:false,phase:0,srcDoc:0,srcReceipt:0,
                             srcEscape:false,gate:false,result:Set(),done:false,adopted:false,exact:false}
  pure val editOps = Set("edit","capture","gate","emit","timeout","manifest","evict")
  pure def editStep(s:Edit,e:str):Edit =
    if (e=="edit") {...s,doc:2}
    else if (e=="manifest" and s.doc==2) {...s,receipt:2}
    else if (e=="timeout") {...s,escape:true}
    else if (e=="capture" and s.doc==2 and s.phase==0)
      {...s,phase:1,srcDoc:s.doc,srcReceipt:s.receipt,srcEscape:s.escape}
    else if (e=="gate" and s.phase==1) {...s,phase:2,gate:s.srcDoc==s.srcReceipt}
    else if (e=="emit" and s.phase==2)
      {...s,phase:3,result:if (s.gate) families else if (s.srcEscape) producers.union(Set(8)) else producers}
    else if (e=="evict" and not(s.done)) {
      val valid = s.phase==3 and s.srcDoc==s.doc and s.srcReceipt==s.receipt and s.srcEscape==s.escape
      {...s,done:true,adopted:valid,exact:s.result==coldRows(s.doc,s.receipt,s.escape)}
    }
    else s
  pure def editExpand(states:Set[Edit]):Set[Edit] =
    states.map(s => editOps.map(e => editStep(s,e))).flatten()
  pure val reachableEdit = 1.to(8).fold(Set(beginEdit),(ss,i) => editExpand(ss))
  pure def editPath(es:List[str]):Edit = es.foldl(beginEdit,editStep)
  run generatedEditFrontierTest = assert(editExpand(reachableEdit)==reachableEdit and
    reachableEdit.forall(s => not(s.adopted) or (s.done and s.exact)) and {
      val pair = editPath(["edit","capture","gate","emit","evict"])
      val three = editPath(["edit","timeout","capture","gate","emit","evict"])
      pair.adopted and pair.result==Set(0,1) and three.adopted and three.result==Set(0,1,8)
    })
  run cutDuringRepairTest = assert({
    val late = editPath(["edit","capture","gate","evict","emit"])
    val ruleRace = editPath(["edit","capture","gate","timeout","emit","evict"])
    val receiptRace = editPath(["edit","capture","gate","manifest","emit","evict"])
    late.done and not(late.adopted) and late.phase==3 and
      not(ruleRace.adopted) and not(receiptRace.adopted) and
      // A mutant checking only content revision would accept both wrong pairs.
      Set(ruleRace,receiptRace).forall(s =>
        s.srcDoc==s.doc and s.phase==3 and s.result==producers and not(s.exact))
  })
}
