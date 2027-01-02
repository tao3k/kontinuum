// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_budget_forecast {
  // A resource unit is deterministic work. A world is one complete future,
  // evaluated by the same terminal verifier for all three allocations.
  pure val worlds = 0.to(7)
  pure val profiles = Set("diverse","redundant","tie","later","disjoint3","overlap3")
  type Ledger = { cap:int, charged:int, reserve:int, pages:int, held:int, revision:int, forkFee:int }
  pure val base = {cap:12, charged:2, reserve:2, pages:4, held:2, revision:1, forkFee:0}
  pure def free(b:Ledger):int = b.cap - b.charged - b.reserve
  // Exact integer comparison for H > u/v on unnormalized token counts.
  pure def power(a:int,n:int):int = 1.to(n).fold(1,(acc,i) => acc*a)
  pure def high(bins:List[int],u:int,v:int):bool = {
    val n = bins.foldl(0,(a,x) => a+x)
    val prod = bins.foldl(1,(a,x) => a*power(x,x))
    n>0 and v>0 and u>=0 and bins.indices().forall(i => bins.nth(i)>=0) and
      power(2,u*n)*power(prod,v)<power(n,v*n)
  }
  // Bound certificate keyed to observable cohort, verifier/horizon (fixed
  // throughout this module), revision and remaining work. Held pages are
  // read anew. No realized world is an input to the Governor.
  type Cert = { profile:str, revision:int, work:int, forkFee:int, keepGain:int, keepLoss:int, laterGain:int, laterLoss:int }
  pure def cert(p:str):Cert = {
    val f = if (p=="diverse" or p=="later") Set(0,1,4,5,6,7)
            else if (p=="redundant") Set(0,1) else if (p=="disjoint3") Set(0,1,4,5,6)
            else if (p=="overlap3") Set(0,1,2) else Set(0,1,4,5)
    val k = Set(0,1,2,3)
    val l = if (p=="later") worlds else Set(0,3,7)
    {profile:p,revision:1,work:8,forkFee:0,keepGain:f.exclude(k).size(),keepLoss:k.exclude(f).size(),
     laterGain:f.exclude(l).size(),laterLoss:l.exclude(f).size()}
  }
  // The issued row is available before the choice. A consumer may widen
  // the bounds, but may neither improve them nor re-label their cost context.
  pure def issuedFor(p:str,c:Cert):bool = {
    val row = cert(p)
    profiles.contains(p) and c.profile==p and c.revision==row.revision and
      c.work==row.work and c.forkFee==row.forkFee and
      c.keepGain>=0 and c.keepGain<=row.keepGain and c.keepLoss>=row.keepLoss and
      c.laterGain>=0 and c.laterGain<=row.laterGain and c.laterLoss>=row.laterLoss
  }
  pure def mayFork(b:Ledger,p:str,c:Cert,above:bool,distinct:bool):bool =
    above and distinct and issuedFor(p,c) and b.revision==c.revision and
    b.charged>=0 and b.reserve>=0 and b.held>=0 and b.forkFee>=0 and b.forkFee==c.forkFee and
    free(b)==c.work and free(b)>=8+b.forkFee and b.held+2<=b.pages and
    c.keepGain>c.keepLoss and c.laterGain>c.laterLoss

  // Independent replay. Continuation work is allocated before observing w.
  // Keep: one check. Later: one transition and one check. Fork: one setup,
  // two scores/checks and one retirement, then divide decode work.
  pure def parentDepth(w:int):int = if (w<2) 2 else if (w<4) 6 else 99
  pure def childDepth(p:str,w:int):int = {
    val easy = if (p=="redundant") w<2 else if (p=="tie") w==4 or w==5
      else if (p=="disjoint3") w>=4 and w<=6 else if (p=="overlap3") w<=2 else w>=4
    if (easy) 2 else 99
  }
  pure def laterDepth(p:str,w:int):int = if (p=="later" or Set(0,3,7).contains(w)) 4 else 99
  pure def keepWins(b:Ledger):Set[int] = worlds.filter(w => parentDepth(w)<=free(b)-1)
  pure def laterWins(b:Ledger,p:str):Set[int] = worlds.filter(w => laterDepth(p,w)<=free(b)-2)
  pure def forkWins(b:Ledger,p:str):Set[int] = {
    val left = (free(b)-4-b.forkFee)/2
    val right = free(b)-4-b.forkFee-left
    worlds.filter(w => parentDepth(w)<=left or childDepth(p,w)<=right)
  }
  run entropyGateTest = assert(and {
    high([1,1],1,2), not(high([1,1],1,1)), high([3,1,0],1,2),
    not(high([9,1],1,2)), not(high([],0,1)), not(high([1,1],0,0))
  })
  run certificateTest = assert(profiles.forall(p => {
    val c = cert(p)
    val f = forkWins(base,p)
    val k = keepWins(base)
    val l = laterWins(base,p)
    c.keepGain==f.exclude(k).size() and c.keepLoss==k.exclude(f).size() and
      c.laterGain==f.exclude(l).size() and c.laterLoss==l.exclude(f).size() and
      mayFork(base,p,c,true,true)==(f.size()>k.size() and f.size()>l.size())
  }))
  run fixedBudgetTest = assert(and {
    keepWins(base).size()==4, laterWins(base,"diverse").size()==3,
    forkWins(base,"diverse").size()==6, forkWins(base,"redundant").size()==2,
    forkWins(base,"tie").size()==4, laterWins(base,"later").size()==8,
    not(mayFork(base,"later",cert("later"),true,true)),
    not(mayFork(base,"tie",cert("tie"),true,true)),
    cert("diverse").keepGain==4, cert("diverse").keepLoss==2,
    not(mayFork(base,"diverse",cert("diverse"),high([9,1],1,2),true))
  })
  run correlationTest = assert({
    val a = "disjoint3"
    val b = "overlap3"
    worlds.filter(w => childDepth(a,w)==2).size()==worlds.filter(w => childDepth(b,w)==2).size() and
      forkWins(base,a).size()==5 and forkWins(base,b).size()==3 and
      mayFork(base,a,cert(a),true,true) and not(mayFork(base,b,cert(b),true,true))
  })
  run overlapThresholdTest = assert({
    val parent = Set(0,1)
    val children = worlds.powerset().filter(s => s.size()==3)
    val best = keepWins(base).size()
    children.size()==56 and children.forall(s =>
      (parent.union(s).size()>best)==(parent.intersect(s).size()==0)) and
      children.map(s => parent.union(s).size())==Set(3,4,5)
  })
  // Price an extra fork-only lookup or refresh. Keep and defer do not pay it.
  // Replay even the shortened fork to see its value independently of admission.
  run upkeepTest = assert({
    val one = {...base,forkFee:1}
    val two = {...base,forkFee:2}
    forkWins(base,"diverse").size()==6 and forkWins(one,"diverse").size()==4 and
      forkWins(two,"diverse").size()==0 and keepWins(two).size()==4 and
      not(mayFork(one,"diverse",cert("diverse"),true,true))
  })
  run admissionTest = assert({
    val c = cert("diverse")
    val budgets = tuples(10.to(14),1.to(4),Set(1,2),Set(false,true),Set(false,true))
    budgets.forall(((cap,held,rev,above,distinct)) => {
      val b = {...base,cap:cap,held:held,revision:rev}
      mayFork(b,"diverse",c,above,distinct)==(cap==12 and held<=2 and rev==1 and above and distinct)
    }) and mayFork(base,"diverse",{...c,keepGain:3},true,true) and
      not(mayFork(base,"diverse",{...c,keepGain:7},true,true)) and
      not(mayFork({...base,revision:2},"diverse",{...c,revision:2},true,true)) and
      not(mayFork(base,"redundant",c,true,true)) and
      not(mayFork(base,"unknown",cert("unknown"),true,true)) and
      not(mayFork(base,"diverse",{...c,keepGain:c.keepLoss},true,true))
  })

  // Prospective chosen-only study. Slots are assigned before any outcomes
  // arrive. This is one realized balanced schedule on independent eligible
  // encounters; only the assigned policy produces a receipt.
  pure val arms = Set("fork","keep","later")
  pure val slots = 0.to(74)
  pure def assigned(i:int):str = ["fork","keep","later"].nth(i%3)
  pure def price(a:str):int = if (a=="fork") 8 else if (a=="keep") 5 else 4
  type StudyKey = {cohort:int, policies:int, verifier:int, horizon:int, tariff:int, design:int, batch:int}
  pure val study = {cohort:1,policies:3,verifier:1,horizon:4,tariff:1,design:1,batch:2}
  type Counts = {hits:int, misses:int}
  type History = {key:StudyKey, issued:Set[int], terminal:Set[int], tally:str -> Counts, spent:int}
  pure val emptyLog = {key:study,issued:Set(),terminal:Set(),
    tally:arms.mapBy(_ => {hits:0,misses:0}),spent:0}
  pure def pendingCount(s:History):int = s.issued.exclude(s.terminal).size()
  // Protect two units for unrelated committed work and one settlement per
  // pending trial. Charge the fixed execution quote and assignment/log write.
  pure def funds(s:History,cap:int):int = cap-2-s.spent-pendingCount(s)
  pure def issueTrial(s:History,i:int,cap:int):History =
    if (slots.contains(i) and not(s.issued.contains(i)) and funds(s,cap)>=price(assigned(i))+2)
      {...s,issued:s.issued.union(Set(i)),spent:s.spent+price(assigned(i))+1} else s
  type TrialResult = {key:StudyKey,slot:int,arm:str,hit:bool}
  pure def receive(s:History,r:TrialResult,cap:int):History = {
    val valid = r.key==s.key and s.issued.exclude(s.terminal).contains(r.slot) and r.arm==assigned(r.slot)
    if (valid) {
      val old = s.tally.get(r.arm)
      val updated = if (r.hit) {...old,hits:if (old.hits<2) old.hits+1 else 2}
                 else {...old,misses:if (old.misses<2) old.misses+1 else 2}
      {...s,terminal:s.terminal.union(Set(r.slot)),tally:s.tally.set(r.arm,updated),spent:s.spent+1}
    } else if (funds(s,cap)>=1) {...s,spent:s.spent+1} else s
  }
  pure def resultFor(i:int,counts:str -> int):TrialResult =
    {key:study,slot:i,arm:assigned(i),hit:i/3<counts.get(assigned(i))}
  pure def history(counts:str -> int,cap:int):History =
    range(0,75).foldl(emptyLog,(s,i) => receive(issueTrial(s,i,cap),resultFor(i,counts),cap))
  pure def historyFor(a:str):History = history(arms.mapBy(x => if (x==a) 24 else 1),586)
  // At a sealed quota every arm has exactly 25 distinct terminal outcomes.
  pure def band(s:History,a:str):str = {
    val c = s.tally.get(a)
    if (c.misses<2) "high" else if (c.hits<2) "low" else "wide"
  }
  pure def fallback(feasible:Set[str]):str =
    if (feasible.contains("keep")) "keep" else if (feasible.contains("later")) "later" else "none"
  type Decision = {arm:str,certified:bool,lookup:int,paid:int}
  pure def decision(s:History,live:StudyKey,cap:int,freePages:int,hot:bool,distinct:bool):Decision = {
    val allowed = if (hot and distinct and freePages>=2) arms else Set("keep","later")
    val before = allowed.filter(a => price(a)<=funds(s,cap))
    val after = before.filter(a => price(a)+1<=funds(s,cap))
    // A paid lookup must leave the pre-query fallback funded, with at least
    // two contenders. A miss, ambiguous band or stale key still pays for it.
    val look = after.size()>=2 and after.contains(fallback(before))
    val usable = look and s.terminal==slots and live==s.key and hot and distinct
    val winners = if (usable) after.filter(a => band(s,a)=="high" and
      after.exclude(Set(a)).forall(b => band(s,b)=="low")) else Set()
    val chosen = if (winners.size()==1) winners.getOnlyElement() else fallback(before)
    val fee = if (look) 1 else 0
    {arm:chosen,certified:winners.size()==1,lookup:fee,
      paid:s.spent+fee+(if (chosen=="none") 0 else price(chosen))}
  }
  run chosenOnlyAmbiguityTest = assert({
    val ids = 0.to(2)
    val names = ["fork","keep","later"]
    def left(i:int,a:str):bool = a=="fork" or a==names.nth(i)
    def right(i:int,a:str):bool = a=="keep" or a==names.nth(i)
    ids.forall(i => left(i,names.nth(i))==right(i,names.nth(i))) and
      ids.filter(i => left(i,"fork")).size()>ids.filter(i => left(i,"keep")).size() and
      ids.filter(i => right(i,"fork")).size()<ids.filter(i => right(i,"keep")).size()
  })
  // Independent binomial count histogram. Column k counts successes (or,
  // for a low declaration, failures). No counterfactual pairs enter it.
  pure def countHistogram(d:int,p:int,n:int):List[int] =
    range(0,n).foldl([1],(old,i) => range(0,i+2).foldl([],(row,k) => row.append(
      (if (k==0) 0 else p*old.nth(k-1)) + (if (k>i) 0 else (d-p)*old.nth(k)))))
  run chosenConfidenceTest = assert({
    val hist = countHistogram(4,3,25)
    val highMass = hist.nth(24)+hist.nth(25)
    val shorter = countHistogram(4,3,24)
    highMass*120<=power(4,25) and (shorter.nth(23)+shorter.nth(24))*120>power(4,24) and
      hist.foldl(0,(n,x)=>n+x)==power(4,25) and
      0.to(12).forall(p => {
        val h = countHistogram(12,p,25)
        (p>9 or 120*(h.nth(24)+h.nth(25))<=power(12,25)) and
          (p<3 or 120*(h.nth(0)+h.nth(1))<=power(12,25))
      })
  })
  run chosenCustodyTest = assert({
    val counts = arms.mapBy(a => if (a=="fork") 24 else 1)
    val allIssued = range(0,75).foldl(emptyLog,(s,i)=>issueTrial(s,i,586))
    val reversed = range(0,75).foldl(allIssued,(s,i)=>receive(s,resultFor(74-i,counts),586))
    val pending = issueTrial(emptyLog,0,586)
    val ok = resultFor(0,counts)
    val bad = Set({...ok,key:{...study,verifier:9}},{...ok,arm:"keep"},{...ok,slot:3})
    val first = receive(pending,ok,586)
    val duplicate = receive(first,{...ok,hit:false},586)
    reversed==history(counts,586) and reversed.spent==575 and pendingCount(allIssued)==75 and
      bad.forall(r => {
        val s = receive(pending,r,586)
        s.terminal==Set() and s.tally==emptyLog.tally and s.spent==pending.spent+1
      }) and duplicate.tally==first.tally and duplicate.terminal==first.terminal and
      duplicate.spent==first.spent+1 and not(decision(allIssued,study,586,2,true,true).certified)
  })
  run chosenMinimumTest = assert({
    val both = issueTrial(issueTrial(emptyLog,0,586),3,586)
    val r = {key:study,slot:0,arm:"fork",hit:true}
    val x = receive(both,r,586)
    val y = receive(both,{...r,slot:3},586)
    // Same slot count, per-arm tally and expense. Receiving slot 0 again
    // must settle only y. An unqualified counter cannot answer this query.
    val f = historyFor("fork")
    val k = historyFor("keep")
    x.tally==y.tally and x.spent==y.spent and pendingCount(x)==pendingCount(y) and
      pendingCount(receive(x,r,586))==1 and pendingCount(receive(y,r,586))==0 and
      arms.fold(0,(n,a)=>n+f.tally.get(a).hits)==arms.fold(0,(n,a)=>n+k.tally.get(a).hits) and
      decision(f,study,586,2,true,true).arm!=decision(k,study,586,2,true,true).arm and
      0.to(25).forall(s => {
        val count = {hits:if (s<2) s else 2,misses:if (25-s<2) 25-s else 2}
        band({...f,tally:f.tally.set("fork",count)},"fork")==
          (if (s>=24) "high" else if (s<=1) "low" else "wide")
      })
  })
  run chosenBudgetTest = assert({
    val f = historyFor("fork")
    val uncertain = history(arms.mapBy(_ => 12),586)
    val peers = history(arms.mapBy(a => if (a=="later") 1 else 24),586)
    def pick(b:int):Decision = decision(f,study,b,2,true,true)
    arms.forall(a => decision(historyFor(a),study,586,2,true,true).arm==a and
      decision(historyFor(a),study,586,2,true,true).certified) and
      pick(586)=={arm:"fork",certified:true,lookup:1,paid:584} and
      pick(585)=={arm:"keep",certified:false,lookup:1,paid:581} and
      pick(582)=={arm:"keep",certified:false,lookup:0,paid:580} and
      pick(581)=={arm:"later",certified:false,lookup:0,paid:579} and pick(580).arm=="none" and
      577.to(590).forall(b => pick(b).paid+2<=b) and
      not(decision(f,study,586,1,true,true).certified) and
      not(decision(f,study,586,2,true,false).certified) and
      not(decision(f,study,586,2,false,true).certified) and
      not(decision(historyFor("later"),study,586,2,false,true).certified) and
      Set({...study,cohort:9},{...study,policies:9},{...study,verifier:9},{...study,horizon:9},
          {...study,tariff:9},{...study,design:9},{...study,batch:9}).forall(k =>
            decision(f,k,586,2,true,true)=={arm:"keep",certified:false,lookup:1,paid:581}) and
      not(decision(uncertain,study,586,2,true,true).certified) and
      not(decision(peers,study,586,2,true,true).certified)
  })

  // A regime is drawn once per campaign, before any receipt. Its payload is
  // available only to the predictive calculation and its scoring oracle.
  // Each request has success numerator rate[a] over a common denominator.
  type Regime = { weight:int, rate:str -> int }
  pure val priorRare = [
    {weight:1,rate:Map("fork"->20,"keep"->1,"later"->0)},
    {weight:19,rate:Map("fork"->0,"keep"->1,"later"->0)}]
  pure val panelExpense = arms.fold(0,(n,a) => n+25*(price(a)+1+1))
  pure val triples = tuples(0.to(2),0.to(2),0.to(2))
  // Low/wide/high masses from the full count distribution. Distinct trial
  // encounters are independent *conditional on the shared regime*.
  pure def labelMasses(den:int,p:int):List[int] = {
    val xs = countHistogram(den,p,25)
    val lowMass = xs.nth(0)+xs.nth(1)
    val highMass = xs.nth(24)+xs.nth(25)
    [lowMass,power(den,25)-lowMass-highMass,highMass]
  }
  pure def sealed(labels:str -> int):History =
    {...emptyLog,issued:slots,terminal:slots,spent:panelExpense,tally:arms.mapBy(a =>
        if (labels.get(a)==0) {hits:1,misses:2}
        else if (labels.get(a)==2) {hits:2,misses:1} else {hits:2,misses:2})}
  type Deployment = {paid:int,reward:int,queries:int}
  // The Governor sees one fixed sealed panel throughout. Each arrival uses
  // the existing decision, including fee, bypass, page guard and fallback.
  pure def scoreVisits(s:History,cap:int,n:int,pages:int,p:str -> int):Deployment =
    range(0,n).foldl({paid:s.spent,reward:0,queries:0},(v,_) => {
      val d = decision({...s,spent:v.paid},s.key,cap,pages,true,true)
      {paid:d.paid,queries:v.queries+d.lookup,
       reward:v.reward+(if (d.arm=="none") 0 else p.get(d.arm))}
    })
  // The reward of the 75 original requests is included in every outcome.
  // Expectation is over whole observation paths; money is checked on each.
  pure def studyValue(prior:List[Regime],den:int,cap:int,n:int,pages:int):int =
    prior.foldl(0,(v,w) => {
      val bands = arms.mapBy(a => labelMasses(den,w.rate.get(a)))
      val future = triples.fold(0,(acc,t) => {
        val mass = bands.get("fork").nth(t._1)*bands.get("keep").nth(t._2)*bands.get("later").nth(t._3)
        if (mass==0) acc else {
          val s = sealed(Map("fork"->t._1,"keep"->t._2,"later"->t._3))
          acc+mass*scoreVisits(s,cap,n,pages,w.rate).reward
        }
      })
      val early = arms.fold(0,(a,i)=>a+25*w.rate.get(i))
      v+w.weight*(early*power(den,75)+future)
    })
  // Direct fixed-price policies may use all available savings on the same
  // arrivals. Enumerate every mix of keep/defer, including all 75 keep.
  // Unserved arrivals have zero verified successes.
  type Direct = {keeps:int,defers:int,reward:int}
  pure def directCounts(prior:List[Regime],cash:int,requests:int):Direct = {
    val k = prior.foldl(0,(v,w)=>v+w.weight*w.rate.get("keep"))
    val d = prior.foldl(0,(v,w)=>v+w.weight*w.rate.get("later"))
    val kMax = if (cash/5<requests) cash/5 else requests
    0.to(kMax).fold({keeps:0,defers:0,reward:0},(best,i)=>{
      val room = (cash-5*i)/4
      val j = if (requests-i<room) requests-i else room
      val score = i*k+j*d
      val more = i+j>best.keeps+best.defers
      val cheaper = i+j==best.keeps+best.defers and i<best.keeps
      if (score>best.reward or (score==best.reward and (more or cheaper)))
        {keeps:i,defers:j,reward:score} else best
    })
  }
  pure def directPlan(prior:List[Regime],cap:int,n:int):Direct =
    directCounts(prior,if (cap>=2) cap-2 else 0,75+n)
  pure def blindValue(prior:List[Regime],den:int,cap:int,n:int):int =
    directPlan(prior,cap,n).reward*power(den,75)
  // If the direct arms themselves reveal the latent type, an adaptive
  // direct policy has to be priced too. The fixed-mix optimum is exact
  // here because direct receipts have the same law in every supported type.
  pure def uninformativeDirect(prior:List[Regime]):bool = {
    val supported = prior.indices().filter(i=>prior.nth(i).weight>0)
    Set("keep","later").forall(a=>supported.map(i=>prior.nth(i).rate.get(a)).size()<=1)
  }
  pure def purchase(prior:List[Regime],den:int,cap:int,n:int,pages:int):bool =
    prior.indices().exists(i=>prior.nth(i).weight>0) and den>0 and n>=0 and
    prior.indices().forall(i=>prior.nth(i).weight>=0 and arms.forall(a=>
      prior.nth(i).rate.get(a)>=0 and prior.nth(i).rate.get(a)<=den)) and
    cap>=2+panelExpense and pages>=2 and uninformativeDirect(prior) and
      studyValue(prior,den,cap,n,pages)>blindValue(prior,den,cap,n)

  // The forecast is sourced outside this panel. Its horizon counts future
  // matching opportunities and its tariff and outcome law must match the cut.
  type Forecast = {key:StudyKey,independent:bool,prior:List[Regime],den:int,reuses:int}
  pure def mayCommission(s:History,f:Forecast,cap:int,pages:int):bool =
    s.issued==Set() and s.terminal==Set() and f.key==s.key and f.independent and
      purchase(f.prior,f.den,cap-s.spent,f.reuses,pages)

  run acquisitionLawTest = assert({
    val pk = labelMasses(20,1)
    val full = power(20,25)
    val f = sealed(Map("fork"->2,"keep"->0,"later"->0))
    val unknown = sealed(Map("fork"->2,"keep"->1,"later"->0))
    val rates = priorRare.nth(0).rate
    panelExpense==575 and 75*price("keep")==375 and pk.nth(0)==power(19,25)+25*power(19,24) and
      pk.foldl(0,(m,x)=>m+x)==full and
      arms.forall(a=>band(f,a)==band(historyFor("fork"),a)) and
      scoreVisits(f,950,41,2,rates)=={paid:944,reward:820,queries:41} and
      scoreVisits(f,950,42,2,rates)=={paid:948,reward:820,queries:41} and
      scoreVisits(unknown,950,42,2,rates)=={paid:827,reward:42,queries:42}
  })
  run acquisitionThresholdTest = assert({
    // Independent exact comparison with the Lean specialization. Score on
    // the same denominator in the enumeration, 20 (prior) * 20 * 20^75.
    val den = power(20,25)
    val low = power(19,25)+25*power(19,24)
    val n = 41
    val forecast = (25*40*den+(20*den+19*low)*n)*power(20,50)
    studyValue(priorRare,20,950,n,2)==forecast and
      blindValue(priorRare,20,950,n)==(75+n)*20*power(20,75) and
      not(purchase(priorRare,20,950,40,2)) and purchase(priorRare,20,950,41,2) and
      not(purchase(priorRare,20,950,42,2)) and not(purchase(priorRare,20,945,41,2)) and
      not(purchase(priorRare,20,950,114,2)) and
      purchase(priorRare,20,946,41,2) and purchase(priorRare,20,955,42,2)
  })
  run acquisitionAlternativesTest = assert({
    val k = [{weight:1,rate:Map("fork"->0,"keep"->20,"later"->0)}]
    val d = [{weight:1,rate:Map("fork"->0,"keep"->1,"later"->20)}]
    val ties = [{weight:1,rate:arms.mapBy(_=>0)}]
    val equalRates = [{weight:1,rate:arms.mapBy(_=>1)}]
    val mix = [{weight:1,rate:Map("fork"->0,"keep"->6,"later"->5)}]
    not(purchase(k,20,950,41,2)) and not(purchase(d,20,950,41,2)) and
      directPlan(d,950,41)=={keeps:0,defers:116,reward:2320} and
      directPlan(k,950,41)=={keeps:116,defers:0,reward:2320} and
      directPlan(mix,342,0)=={keeps:40,defers:35,reward:415} and
      studyValue(equalRates,2,586,1,2)==blindValue(equalRates,2,586,1) and
      not(purchase(ties,20,950,41,2)) and not(purchase([],20,950,41,2)) and
      not(purchase(priorRare,20,576,41,2)) and not(purchase(priorRare,20,950,41,1))
  })
  run acquisitionProvenanceTest = assert({
    val f = {key:study,independent:true,prior:priorRare,den:20,reuses:41}
    val changed = {...study,tariff:4}
    val learnsFromKeep = priorRare.replaceAt(0,{weight:1,rate:arms.mapBy(_=>20)})
    mayCommission(emptyLog,f,950,2) and not(mayCommission(emptyLog,{...f,key:changed},950,2)) and
      not(mayCommission(emptyLog,{...f,independent:false},950,2)) and
      not(mayCommission(issueTrial(emptyLog,0,950),f,950,2)) and
      not(mayCommission({...emptyLog,spent:5},f,950,2)) and
      not(purchase(learnsFromKeep,20,950,41,2))
  })

  // One row per *enrolled independent cluster*, including windows with no
  // arrivals. The request key is local to the cluster. Ingress observes
  // offered work even when keep/defer/collection did not serve it.
  type Arrival = {id:int,at:int,eligible:bool}
  type Diagnostic = {unit:int,key:StudyKey,arm:str,version:int,at:int,hit:bool,tag:int}
  type Past = {unit:int,key:StudyKey,anchor:int,expiry:int,watermark:int,
    result:Diagnostic,ingress:Set[Arrival]}
  pure val enrollment = 0.to(99)
  pure val cutoff = 200
  pure val targetUnit = 100
  pure def windowCount(w:Past):int = {
    val arrivals = w.ingress.filter(e => e.eligible and w.anchor<=e.at and e.at<w.expiry)
    val n = arrivals.map(e=>e.id).size()
    if (n>41) 41 else n
  }
  // Contract 1: in the deterministic specialist witness, one verified
  // fork distinguishes the type. Contract 2: a separately qualified typed
  // keep/defer receipt has an exact diagnostic tag. An ordinary success
  // bit on either direct arm is uninformative in the rare-specialist law.
  pure def label(r:Diagnostic):int =
    if (r.version==1 and r.arm=="fork") (if (r.hit) 1 else 0)
    else if (r.version==2 and Set("keep","later").contains(r.arm) and Set(0,1).contains(r.tag))
      r.tag else -1
  pure def cleanRow(w:Past):bool =
    w.key==study and w.result.unit==w.unit and w.result.key==w.key and label(w.result)>=0 and
    w.result.at<=w.anchor and w.anchor<cutoff and w.expiry<cutoff and
    w.watermark>=w.expiry and w.watermark<cutoff and
    w.ingress.forall(e=>e.at<=w.watermark) and
    w.ingress.map(e=>e.id).size()==w.ingress.size()
  pure def closedHistory(rows:Set[Past]):bool =
    rows.size()==100 and rows.map(w=>w.unit)==enrollment and
    rows.forall(w=>cleanRow(w))
  type CountsByWindow = {n:int,good:int,long:int,joint:int}
  pure def projectWindows(rows:Set[Past]):CountsByWindow =
    rows.fold({n:0,good:0,long:0,joint:0},(c,w)=>{
      val g = label(w.result)==1
      val l = windowCount(w)==41
      {n:c.n+1,good:c.good+(if (g) 1 else 0),long:c.long+(if (l) 1 else 0),
       joint:c.joint+(if (g and l) 1 else 0)}
    })
  pure def capitalCross(s:int,n:int,u:int,v:int,unit:int):bool =
    power(u,s)*power(v,n-s)>=120*power(unit,n)
  pure def issuesJointFloor(c:CountsByWindow):bool =
    c.n==100 and c.joint>=0 and c.joint<=c.good and c.joint<=c.long and
      c.good+c.long-c.joint<=c.n and capitalCross(c.joint,100,30,10,11)
  pure def issuesExternal(c:CountsByWindow):bool =
    issuesJointFloor(c) and
      capitalCross(100-c.good,100,20,10,17) and capitalCross(c.long,100,20,0,19)
  pure val encounters = 0.to(40).map(i=>{id:i,at:60+i,eligible:true})
  pure def archived(i:int):Past = {unit:i,key:study,anchor:60,expiry:101,watermark:105,
    result:{unit:i,key:study,at:50,arm:"fork",version:1,hit:i<16,tag:-1},ingress:encounters}
  pure val archive = enrollment.map(i=>archived(i))
  // Marginal tariff on immutable, recoverable historical artifacts. A signed
  // aggregate costs one read. Raw receipts need index construction; a cold
  // diagnostic must also be recovered at its arm's tariff. Previously paid
  // service is common sunk work. Auxiliary historical queries earn no new
  // successes among the 116 live arrivals.
  pure def forecastFee(rows:Set[Past],material:str):int =
    if (material=="sealed") 1 else rows.fold(1,(fee,w)=>
      fee+1+w.ingress.size()+(if (material=="cold") price(w.result.arm) else 0))
  // The rare-law guarantee from the joined lower bound is valid at EVERY
  // matching count 0..41 with a fully funded deployment. Post-expiry the
  // same offered arrivals go directly to keep; there is no paid stale use.
  // Require that even a failed forecast lookup preserves the no-study route.
  // A seal is the output of a prior trusted validation for this enrollment,
  // cutoff and design. A warm reader only pays to retrieve that bound seal.
  // The cold path obtains an upper quote from archive sizes before opening it.
  type Seal = {key:StudyKey,roots:Set[int],closed:bool,cells:CountsByWindow}
  type ForecastPurchase = {buy:bool,fee:int}
  pure def sealForecast(rows:Set[Past]):Seal =
    {key:study,roots:rows.map(w=>w.unit),closed:closedHistory(rows),cells:projectWindows(rows)}
  pure def forecastDecision(seal:Seal,quote:int,cap:int,pages:int,
      externalDesign:bool,readAuthorized:bool,live:StudyKey,liveRoot:int,started:bool,receiptLaw:str):ForecastPurchase = {
    val canRead = not(started) and externalDesign and readAuthorized and receiptLaw=="rare-ordinary" and
      pages>=2 and quote>=0 and cap>=quote+2+5*116 and cap>=quote+2+panelExpense+9*41
    if (not(canRead)) {buy:false,fee:0}
    else {buy:seal.key==live and not(seal.roots.contains(liveRoot)) and
      seal.closed and issuesJointFloor(seal.cells),fee:quote}
  }
  pure def historicalGrant(rows:Set[Past],material:str,cap:int,pages:int,
      externalDesign:bool,live:StudyKey,started:bool,receiptLaw:str):bool =
    Set("sealed","raw","cold").contains(material) and
      forecastDecision(sealForecast(rows),forecastFee(rows,material),cap,pages,
        externalDesign,true,live,targetUnit,started,receiptLaw).buy

  run independentWindowTest = assert({
    val row = archived(0)
    val other = archive.exclude(Set(row))
    val ordinary = {...row,result:{...row.result,arm:"keep",version:1}}
    val stale = {...row,key:{...study,horizon:99}}
    val leaked = {...row,result:{...row.result,at:cutoff}}
    val partial = {...row,watermark:100}
    val misbound = {...row,result:{...row.result,key:{...study,verifier:99}}}
    val duplicate = {...row,ingress:row.ingress.union(Set({id:0,at:61,eligible:true}))}
    val direct = {...row,result:{...row.result,arm:"later",version:2,hit:false,tag:1}}
    val boundary = {...row,ingress:Set({id:0,at:59,eligible:true},{id:1,at:60,eligible:true},
      {id:2,at:101,eligible:true},{id:3,at:80,eligible:false})}
    val c = projectWindows(archive)
    c=={n:100,good:16,long:100,joint:16} and issuesExternal(c) and closedHistory(archive) and
      not(closedHistory(other)) and
      Set(ordinary,stale,leaked,partial,duplicate,misbound,{...row,unit:targetUnit}).forall(w=>
        not(closedHistory(other.union(Set(w))))) and
      cleanRow(direct) and label(direct.result)==1 and label(ordinary.result)== -1 and
      projectWindows(other.union(Set({...row,ingress:Set()})))=={n:100,good:16,long:99,joint:15} and
      windowCount(boundary)==1 and windowCount({...row,expiry:55})==0 and
      not(issuesExternal({...c,good:5,joint:5})) and not(issuesExternal({...c,long:99}))
  })
  run jointWindowPriceTest = assert({
    val den = power(20,25)
    val q = power(19,25)+25*power(19,24)
    // Twenty equally likely target types; margins P(good)=1/20,
    // P(long)=19/20 in both populations. Only their intersection changes.
    def delta(j:int):int = (500-50*20)*den+41*19*j*q
    forecastFee(archive,"sealed")==1 and forecastFee(archive,"raw")==4201 and
      forecastFee(archive,"cold")==5001 and delta(0)<0 and delta(1)>0 and
      historicalGrant(archive,"sealed",950,2,true,study,false,"rare-ordinary") and
      not(historicalGrant(archive,"sealed",946,2,true,study,false,"rare-ordinary")) and
      not(historicalGrant(archive,"cold",950,2,true,study,false,"rare-ordinary")) and
      historicalGrant(archive,"cold",5947,2,true,study,false,"rare-ordinary") and
      not(historicalGrant(archive,"cold",5946,2,true,study,false,"rare-ordinary")) and
      historicalGrant(archive,"raw",5147,2,true,study,false,"rare-ordinary") and
      not(historicalGrant(archive,"raw",5146,2,true,study,false,"rare-ordinary")) and
      not(historicalGrant(archive,"sealed",950,2,false,study,false,"rare-ordinary")) and
      not(historicalGrant(archive,"sealed",950,2,true,study,true,"rare-ordinary")) and
      not(historicalGrant(archive,"sealed",950,2,true,study,false,"diagnostic-tag")) and
      // A legal completion of the confidence set actually loses at the
      // one-unit boundary, even though the direct route skips the lookup.
      studyValue(priorRare,20,945,41,2)<blindValue(priorRare,20,946,41)
  })

  run paidForecastFallbackTest = assert({
    val seal = sealForecast(archive)
    val stale = {...seal,key:{...study,verifier:99}}
    val weak = {...seal,cells:{...seal.cells,good:5,joint:5}}
    val partial = {...seal,cells:{n:100,good:30,long:70,joint:20}}
    def decide(s:Seal,fee:int,cap:int):ForecastPurchase =
      forecastDecision(s,fee,cap,2,true,true,study,targetUnit,false,"rare-ordinary")
    decide(stale,1,950)=={buy:false,fee:1} and decide(weak,1,950)=={buy:false,fee:1} and
      not(issuesExternal(partial.cells)) and decide(partial,1,950)=={buy:true,fee:1} and
      forecastDecision(seal,1,950,2,true,true,study,0,false,"rare-ordinary")=={buy:false,fee:1} and
      forecastDecision(seal,1,950,2,true,false,study,targetUnit,false,"rare-ordinary")=={buy:false,fee:0} and
      decide(seal,5001,950)=={buy:false,fee:0} and decide(seal,1,947)=={buy:true,fee:1} and
      950-decide(weak,1,950).fee>=2+5*116
  })

  // Read the chosen arm's ordinary terminal bit. Acting costs its normal
  // quote; conditioning on the receipt costs one extra update. Policies
  // must make a common next choice for histories with the same observed bit.
  // Numerator is on sum(weight)*den^2. This feasible adaptive comparator
  // is exact for two types separated by the first bit; otherwise it is a
  // lower bound on the best direct policy and can already disqualify a study.
  pure def readDirect(prior:List[Regime],den:int,cap:int,requests:int,a:str):int = {
    val remaining = cap-2-price(a)-1
    if (remaining<0 or requests<=0) 0 else {
      def following(hit:bool):int = {
        val posterior = prior.foldl([],(xs,w)=>{
          val p = w.rate.get(a)
          xs.append({...w,weight:w.weight*(if (hit) p else den-p)})
        })
        directCounts(posterior,remaining,requests-1).reward
      }
      prior.foldl(0,(v,w)=>v+den*w.weight*w.rate.get(a))+following(true)+following(false)
    }
  }
  run ordinaryReceiptValueTest = assert({
    val types = [{weight:1,rate:Map("fork"->1,"keep"->1,"later"->0)},
                 {weight:1,rate:Map("fork"->1,"keep"->0,"later"->1)}]
    val panel = studyValue(types,1,950-1,41,2)
    val fixed = directPlan(types,950,41).reward
    panel==141 and fixed==116 and panel>fixed and
      Set("keep","later").forall(a => readDirect(types,1,950,116,a)==231) and
      readDirect(priorRare,20,950,116,"keep")==20*directPlan(priorRare,950,41).reward and
      readDirect(types,1,6,1,"keep")==0 and readDirect(types,1,7,1,"later")==1
  })
  run authorizedDirectTest = assert({
    // A diagnostic tag on either normal direct receipt authorizes the cheap
    // comparator. Take 25 forks in G, otherwise keep. Remaining eligible
    // work can follow the tag on every long or short window.
    historicalGrant(archive,"sealed",950,2,true,study,false,"single-probe")==false and
    price("fork")+1+24*9+50*5+41*9+2==846 and 25*20+50>25*20+25 and 74>25 and
    Set("keep","later").forall(a=>{
      val reg = archived(0).result
      val tag = {...reg,arm:a,version:2,tag:1}
      val first = if (a=="keep") 1 else 0
      label(tag)==1 and label({...tag,tag:0})==0 and
        first+25*20+49>25*20+25 and first+74>25 and
        price(a)+1+25*9+49*5+41*9+2<=950
    })
  })
  run forecastTailOracleTest = assert({
    // Independent exact binomial enumeration at each null boundary.
    def falseMass(p:int,u:int,v:int,unit:int):int = {
      val counts = countHistogram(20,p,100)
      range(0,101).foldl(0,(m,i)=>m+(if (capitalCross(i,100,u,v,unit)) counts.nth(i) else 0))
    }
    val space = power(20,100)
    0.to(100).forall(i=>capitalCross(i,100,30,10,11)==(i>=14) and
      capitalCross(i,100,20,10,17)==(i>=84) and capitalCross(i,100,20,0,19)==(i==100)) and
      120*falseMass(1,30,10,11)<=space and 120*falseMass(14,20,10,17)<=space and
      120*falseMass(19,20,0,19)<=space
  })
  run forecastBeforeReadTest = assert({
    // True rare rate 1/25 with every window long. Integrate over every
    // archive that could be seen; a refused read still leaves all keeps.
    val target = priorRare.replaceAt(1,{...priorRare.nth(1),weight:24})
    val paths = countHistogram(25,1,100)
    val issued = range(0,101).foldl(0,(n,i)=>n+(if (
      issuesJointFloor({n:100,good:i,long:100,joint:i})) paths.nth(i) else 0))
    val total = power(25,100)
    val direct = blindValue(target,20,950,41)
    val paid = studyValue(target,20,949,41,2)
    issued>0 and paths.nth(16)>0 and issued*paid+(total-issued)*direct<total*direct
  })
}
