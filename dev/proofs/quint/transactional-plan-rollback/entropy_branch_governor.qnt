// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_governor {
  import clause_suffix_rejoin as Rejoin from "./clause_suffix_rejoin"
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

  // Persistent type, conditionally independent factual terminal bits. Cash
  // excludes the protected reserve and any already paid external lookup.
  type Belief = {g:int,b:int}
  type NoiseState = {m:Belief,cash:int}
  type ReadMove = {arm:str,read:bool}
  type NoiseLaw = {den:int,rates:str -> Belief,reward:str -> Belief,fee:int}
  pure val shortRates = Map("keep"->{g:4,b:7},"later"->{g:6,b:3},"fork"->{g:9,b:1})
  pure val smallNoise = {den:10,rates:shortRates,reward:shortRates,fee:1}
  pure def updateOdds(law:NoiseLaw,m:Belief,a:str,hit:bool):Belief = {
    val x = law.rates.get(a)
    if (hit) {g:m.g*x.g,b:m.b*x.b} else {g:m.g*(law.den-x.g),b:m.b*(law.den-x.b)}
  }
  pure def move(a:str,read:bool):ReadMove = {arm:a,read:read}
  pure val moves = tuples(arms,Set(false,true)).map(t=>move(t._1,t._2))
  pure def cost(law:NoiseLaw,a:ReadMove):int = price(a.arm)+(if (a.read) law.fee else 0)
  pure def afterMove(law:NoiseLaw,s:NoiseState,a:ReadMove,hit:bool):NoiseState =
    {cash:s.cash-cost(law,a),m:if (a.read) updateOdds(law,s.m,a.arm,hit) else s.m}

  // Short-horizon oracle, all cuts permit ordinary forks, too few remaining
  // offers for a 75-slot panel. Build all reachable information states, then
  // optimize backward including both consuming and discarding each result.
  pure def noiseScores(law:NoiseLaw,s:NoiseState,n:int,following:NoiseState -> int):ReadMove -> int =
    moves.mapBy(a => {
      val r = law.reward.get(a.arm)
      if (cost(law,a)>s.cash) -1 else
        (s.m.g*r.g+s.m.b*r.b)*power(law.den,n-1)+(if (n==1) 0 else
          if (a.read) following.get(afterMove(law,s,a,true))+following.get(afterMove(law,s,a,false))
          else law.den*following.get(afterMove(law,s,a,false)))
    })
  pure def maxNoise(scores:ReadMove -> int):int = moves.fold(0,(v,a)=>
    if (scores.get(a)>v) scores.get(a) else v)
  pure def menu(law:NoiseLaw,root:NoiseState,n:int):ReadMove -> int = {
    val layers = range(1,n).foldl([Set(root)],(levels,_)=>{
      val frontier = levels.nth(levels.length()-1)
      val children = frontier.map(s=>moves.filter(a=>cost(law,a)<=s.cash).map(a=>
        Set(afterMove(law,s,a,true),afterMove(law,s,a,false))).flatten()).flatten()
      levels.append(children)
    })
    val values = range(1,n).foldl(Map(),(table,i)=>layers.nth(n-i).mapBy(s=>
      maxNoise(noiseScores(law,s,i,table))))
    noiseScores(law,root,n,values)
  }
  pure def opt(law:NoiseLaw,m:Belief,cash:int,n:int):Set[ReadMove] = {
    val scores = menu(law,{m:m,cash:cash},n)
    moves.filter(a=>scores.get(a)==maxNoise(scores))
  }
  // If paying and bypassing yield the same value, bypass the query.
  run noisyStoppingTest = assert({
    val start = menu(smallNoise,{m:{g:1,b:4},cash:32},5)
    maxNoise(start)==1607776 and moves.filter(a=>start.get(a)==maxNoise(start))==Set(move("keep",true)) and
      opt(smallNoise,{g:1,b:2},26,4)==Set(move("keep",true)) and
      opt(smallNoise,{g:1,b:1},20,3)==Set(move("keep",true)) and
      opt(smallNoise,{g:2,b:1},14,2)==Set(move("fork",true)) and
      opt(smallNoise,{g:2,b:1},13,2)==Set(move("later",true)) and
      opt({...smallNoise,fee:2},{g:2,b:1},14,2)==Set(move("later",true)) and
      opt(smallNoise,{g:4,b:7},14,2).contains(move("keep",false)) and
      opt(smallNoise,{g:18,b:1},5,1).contains(move("later",false)) and
      opt(smallNoise,{g:2,b:9},5,1).contains(move("keep",false))
  })

  // One in-flight choice in this sequential experiment. Issue binds the
  // selected arm, law key, slot and decision to read before the bit exists.
  // The read is prepaid and only that slot can settle it, once.
  type LiveNoise = {key:StudyKey,nextId:int,pending:bool,chosen:ReadMove,s:NoiseState,left:int}
  pure val noisyRoot = {key:study,nextId:0,pending:false,chosen:move("keep",false),
    s:{m:{g:1,b:4},cash:32},left:5}
  pure def issueNoise(log:LiveNoise,a:ReadMove):LiveNoise =
    if (log.pending or log.left<=0 or not(moves.contains(a)) or cost(smallNoise,a)>log.s.cash) log
    else {...log,pending:true,chosen:a,left:log.left-1,
      s:{...log.s,cash:log.s.cash-cost(smallNoise,a)}}
  pure def settleNoise(log:LiveNoise,r:TrialResult):LiveNoise = {
    val m = if (log.chosen.read and r.arm==log.chosen.arm)
      updateOdds(smallNoise,log.s.m,log.chosen.arm,r.hit) else log.s.m
    if (not(log.pending) or r.key!=log.key or r.slot!=log.nextId or r.arm!=log.chosen.arm or m.g+m.b==0) log
    else {...log,pending:false,nextId:log.nextId+1,s:{...log.s,m:m}}
  }
  run noisyHistoryTest = assert({
    val openSlot = issueNoise(noisyRoot,move("keep",true))
    val r = {key:study,slot:0,arm:"keep",hit:false}
    val done = settleNoise(openSlot,r)
    val bypass = settleNoise(issueNoise(noisyRoot,move("keep",false)),r)
    val laterHit = updateOdds(smallNoise,{g:1,b:4},"later",true)
    val keepHit = updateOdds(smallNoise,{g:1,b:4},"keep",true)
    done.s=={m:{g:6,b:12},cash:26} and done.left==4 and settleNoise(done,r)==done and
      issueNoise(openSlot,move("later",true))==openSlot and
      Set({...r,key:{...study,verifier:9}},{...r,slot:1},{...r,arm:"fork"}).forall(x=>settleNoise(openSlot,x)==openSlot) and
      bypass.s=={m:{g:1,b:4},cash:27} and keepHit.g*laterHit.b!=laterHit.g*keepHit.b and
      updateOdds(smallNoise,keepHit,"later",false)==
        updateOdds(smallNoise,updateOdds(smallNoise,{g:1,b:4},"later",false),"keep",true) and
      // Same reported bit, opposite one-visit choice under an open cut.
      opt(smallNoise,updateOdds(smallNoise,{g:1,b:1},"keep",true),8,1).contains(move("keep",false)) and
      opt(smallNoise,updateOdds(smallNoise,{g:1,b:1},"later",true),8,1).contains(move("fork",false))
  })

  run noisyChannelTest = assert({
    // Same observed keep bit. Under a second admissible diagnostic version
    // the tag has opposite likelihoods, with identical verified rewards.
    val alternate = {...smallNoise,rates:shortRates.set("keep",{g:7,b:4})}
    val prior = {g:1,b:1}
    val a = updateOdds(smallNoise,prior,"keep",true)
    val b = updateOdds(alternate,prior,"keep",true)
    opt(smallNoise,a,8,1).contains(move("keep",false)) and
      opt(alternate,b,8,1).contains(move("fork",false)) and
      not(opt(smallNoise,a,8,1).contains(move("fork",false)))
  })
  run noisyCountMinimumTest = assert({
    // Same six paid keep receipts, same capped (2,2) tally and same free
    // budget. Retaining the arm histogram or the likelihood odds separates them.
    def six(hits:int):Belief = range(0,6).foldl({g:1,b:4},(m,i)=>
      updateOdds(smallNoise,m,"keep",i<hits))
    val one = opt(smallNoise,six(2),8,1)
    val two = opt(smallNoise,six(4),8,1)
    one.contains(move("fork",false)) and not(two.contains(move("fork",false))) and
      two.contains(move("keep",false)) and not(one.contains(move("keep",false)))
  })
  // External calibration counts by independently labeled type and selected
  // arm. Disjoint roots here give one calibration observation each. Counts
  // alone do not certify ignorability, transport or the true error rate.
  type CalBit = {root:int,key:StudyKey,good:bool,arm:str,bit:bool}
  pure def calibrations(rows:Set[CalBit],liveRoot:int):bool =
    not(rows.exists(r=>r.root==liveRoot)) and rows.map(r=>r.root).size()==rows.size() and
    rows.forall(r=>r.key==study and arms.contains(r.arm)) and
    tuples(arms,Set(false,true)).forall(t=>rows.exists(r=>r.arm==t._1 and r.good==t._2))
  run noisyCalibrationTest = assert({
    val names = ["keep","later","fork"]
    val rows = 0.to(59).map(i=>{
      val a = names.nth((i/10)%3)
      val good = i<30
      val p = shortRates.get(a)
      {root:i,key:study,good:good,arm:a,bit:(i%10)<(if (good) p.g else p.b)}
    })
    calibrations(rows,60) and not(calibrations(rows,0)) and
      not(calibrations(rows.filter(r=>r.good or r.arm!="later"),60)) and
      tuples(arms,Set(true,false)).forall(t=>{
        val cell = rows.filter(r=>r.arm==t._1 and r.good==t._2)
        val p = shortRates.get(t._1)
        cell.size()==10 and cell.filter(r=>r.bit).size()==(if (t._2) p.g else p.b)
      })
  })

  run noisyPanelTest = assert({
    val d = 10000000
    val p = 500000
    val hi = 501000
    val fg = 9000000
    val fb = 100000
    val types = [{weight:1,rate:Map("fork"->fg,"keep"->p,"later"->(p+1))},
                 {weight:19,rate:Map("fork"->fb,"keep"->(p+1),"later"->p)}]
    val sealDen = power(d,75)
    val grant = labelMasses(d,p).nth(0)*labelMasses(d,p+1).nth(0)*labelMasses(d,fg).nth(2)
    // At any direct stopping time before a fresh panel the good type has
    // posterior <= hi/d. At least one delayed offer leaves at most 40 uses.
    def early(t:int):int = 25*(fb*d+(fg-fb)*t-p*d)*sealDen
    val immediate = 116*p*d*sealDen+early(p)+41*(fg-p)*p*grant-
      41*(d-p)*p*power(d,50)*labelMasses(d,fb).nth(2)
    val waitBound = 116*(p+1)*d*sealDen+early(hi)+40*(fg-p)*hi*grant
    val actual = studyValue(types,d,950-1,41,2)
    // The immediate lower bound has scale d^77; studyValue has 20*d^76.
    // Open cut: one noisy fork, read once, fork on hit and keep on miss.
    // Drop the positive rewards on incorrectly classified continuations.
    // Scale is 20*d²; the payoff further uses independent future trials.
    val openFloor = fg*d+115*fg*fg+19*(fb*d+115*(d-fb)*p)
    val pairs = types.nth(0).rate
    val peers = types.nth(1).rate
    val rowsOK = Set("keep","later").forall(a=>Set(false,true).forall(bit=>{
      val x = if (bit) pairs.get(a) else d-pairs.get(a)
      val y = if (bit) peers.get(a) else d-peers.get(a)
      x*p<=y*(p+1) and x>0 and y>0
    }))
    rowsOK and 4*hi<3*d and 0.to(116).forall(k=>(d-hi)*power(p+1,k)<=19*hi*power(p,k)) and
      d*actual>=20*immediate and immediate>waitBound and
      1000000*actual/(20*power(d,76))==6107513 and
      1000000*immediate/power(d,77)==6107506 and
      (1000000*waitBound+power(d,77)-1)/power(d,77)==6105368 and
      actual<openFloor*power(d,74) and 1000000*openFloor==10119875*20*d*d and
      1+2+116*price("fork")+1<=950 and
      1+2+panelExpense+41*9<=950 and 0.to(41).forall(k=>1+2+6*k+panelExpense+9*(41-k)<=950)
  })
  run noisyPanelShadowTest = assert({
    // Same arm/data/eligibility contract: replay its 75 factual assignments
    // with one read each and reconstruct the *same* seal classification.
    val bits = Map("fork"->25,"keep"->1,"later"->0)
    val s = history(bits,950)
    val simulation = range(0,75).foldl(arms.mapBy(_=>0),(t,i)=>{
      val r = resultFor(i,bits)
      t.set(r.arm,t.get(r.arm)+(if (r.hit) 1 else 0))
    })
    arms.forall(a=>(if (simulation.get(a)<=1) "low" else if (simulation.get(a)>=24) "high" else "wide")==band(s,a)) and
      panelExpense==575 and 25*(8+5+4)+75==500
  })

  // Complete frame of the chosen arm's factual receipts. Unknown references
  // remain in their own +/- columns; the reference is at cluster level.
  type PartialArm = {gh:int,gm:int,bh:int,bm:int,uh:int,um:int}
  type FactualRow = {root:int,key:StudyKey,arm:str,hit:bool}
  type Gold = {root:int,key:StudyKey,source:str,at:int,good:bool}
  type GoldBook = {frame:Set[FactualRow],labels:int -> bool,pending:Set[int],cutoff:int,spent:int}
  pure def frameOK(frame:Set[FactualRow],ids:Set[int],live:int):bool =
    frame.size()==ids.size() and frame.map(r=>r.root)==ids and not(ids.contains(live)) and
      frame.forall(r=>r.key==study and arms.contains(r.arm))
  pure def askGold(book:GoldBook,id:int,fee:int,cap:int,protectedWork:int):GoldBook =
    if (fee<0 or protectedWork<0 or book.spent+fee+protectedWork>cap or
        not(book.frame.exists(r=>r.root==id)) or book.labels.keys().contains(id) or book.pending.contains(id))
      book else {...book,pending:book.pending.union(Set(id)),spent:book.spent+fee}
  pure def takeGold(book:GoldBook,r:Gold):GoldBook =
    if (not(book.pending.contains(r.root)) or r.key!=study or r.source!="independent-reference" or r.at>=book.cutoff) book
    else {...book,pending:book.pending.exclude(Set(r.root)),labels:book.labels.put(r.root,r.good)}
  pure def projectArm(book:GoldBook,a:str):PartialArm = {
    val rows = book.frame.filter(r=>r.arm==a)
    def cell(tag:int,b:bool):int = rows.filter(r=>r.hit==b and
      (if (book.labels.keys().contains(r.root)) (if (book.labels.get(r.root)) 1 else 0) else -1)==tag).size()
    {gh:cell(1,true),gm:cell(1,false),bh:cell(0,true),bm:cell(0,false),uh:cell(-1,true),um:cell(-1,false)}
  }
  pure def chooseType(a:PartialArm,x:int,y:int):{gh:int,gn:int,bh:int,bn:int} =
    {gh:a.gh+x,gn:a.gh+a.gm+x+y,bh:a.bh+a.uh-x,bn:a.bh+a.bm+a.uh+a.um-x-y}
  // Region for a probability numerator p over d under the fixed-look
  // binomial second-moment law. Conditional denominators may differ by arm.
  pure def inCountBand(p:int,d:int,h:int,n:int):bool =
    d>0 and 0<=p and p<=d and 0<=h and h<=n and
      (h*d-n*p)*(h*d-n*p)<=120*n*p*(d-p)
  pure def canExplain(a:PartialArm,x:int,y:int,g:int,b:int,d:int):bool = {
    val c = chooseType(a,x,y)
    0<=x and x<=a.uh and 0<=y and y<=a.um and
      inCountBand(g,d,c.gh,c.gn) and inCountBand(b,d,c.bh,c.bn)
  }
  pure val shortAudits = Map("keep"->{gh:4,gm:5,bh:6,bm:3,uh:1,um:1},
    "later"->{gh:5,gm:4,bh:3,bm:6,uh:1,um:1},"fork"->{gh:8,gm:1,bh:1,bm:8,uh:1,um:1})
  run partialCustodyTest = assert({
    val ids = 0.to(19)
    val frame = ids.map(i=>{root:i,key:study,arm:"keep",hit:i<4 or (i>=9 and i<15) or i==18})
    val empty = {frame:frame,labels:0.to(17).mapBy(i=>i<9),pending:Set(),cutoff:20,spent:1}
    val paid = askGold(empty,18,3,34,2+3*6)
    val r = {root:18,key:study,source:"independent-reference",at:19,good:true}
    val settled = takeGold(paid,r)
    frameOK(frame,ids,20) and not(frameOK(frame,ids,0)) and
      not(frameOK(frame.filter(r=>r.root!=0),ids,20)) and
      projectArm(empty,"keep")==shortAudits.get("keep") and projectArm(paid,"keep")==projectArm(empty,"keep") and
      paid.spent==4 and askGold(paid,18,3,34,0)==paid and takeGold(settled,r)==settled and
      projectArm(settled,"keep")=={gh:5,gm:5,bh:6,bm:3,uh:0,um:1} and
      takeGold(paid,{...r,source:"chosen-receipt"})==paid and takeGold(paid,{...r,root:19})==paid and
      takeGold(paid,{...r,key:{...study,verifier:99}})==paid and takeGold(paid,{...r,at:20})==paid and
      askGold(empty,18,3,23,20)==empty
  })
  run partialBandTest = assert({
    // Exact false exclusion probability per cell, including zero rate,
    // unit rate and an empty cell. No independence across cells is needed.
    0.to(10).forall(p=>Set(0,9,25).forall(n=>{
      val hist = countHistogram(10,p,n)
      val excluded = 0.to(n).fold(0,(v,k)=>v+(if (inCountBand(p,10,k,n)) 0 else hist.nth(k)))
      120*excluded<=power(10,n)
    })) and
      tuples(arms,0.to(1),0.to(1)).forall(t=>{
        val a = shortAudits.get(t._1)
        val c = chooseType(a,t._2,t._3)
        canExplain(a,t._2,t._3,990*c.gh/c.gn,990*c.bh/c.bn,990)
      })
  })
  pure val choicesOfGold = tuples(0.to(3),0.to(3),0.to(3))
  pure def completedLaw(ks:(int,int,int)):NoiseLaw = {
    val ix = Map("keep"->ks._1,"later"->ks._2,"fork"->ks._3)
    val rates = arms.mapBy(a=>{
      val i = ix.get(a)
      val c = chooseType(shortAudits.get(a),i/2,i%2)
      {g:990*c.gh/c.gn,b:990*c.bh/c.bn}
    })
    {den:990,rates:rates,reward:rates,fee:1}
  }
  pure def afterThree(law:NoiseLaw):Belief =
    range(0,3).foldl({g:1,b:4},(m,_)=>updateOdds(law,m,"keep",false))
  type TwoPolicy = {a:ReadMove,hit:str,miss:str}
  pure def twoPolicies(cash:int):Set[TwoPolicy] =
    moves.filter(a=>cost(smallNoise,a)<=cash).map(a=>{
      val followingArms = arms.filter(b=>price(b)+cost(smallNoise,a)<=cash).union(Set("none"))
      tuples(followingArms,followingArms).filter(t=>a.read or t._1==t._2).map(t=>{a:a,hit:t._1,miss:t._2})
    }).flatten()
  type Share = {v:int,d:int}
  pure def fixedPay(law:NoiseLaw,m:Belief,k:TwoPolicy):Share = {
    val r = law.reward.get(k.a.arm)
    def succ(a:str,g:bool):int = if (a=="none") 0 else
      (if (g) law.reward.get(a).g else law.reward.get(a).b)
    def two(p:int,g:bool):int = law.den*p+p*succ(k.hit,g)+(law.den-p)*succ(k.miss,g)
    {v:m.g*two(r.g,true)+m.b*two(r.b,false),d:(m.g+m.b)*law.den*law.den}
  }
  pure def floorPay(cash:int,a:str):Share = {
    val worldsById = choicesOfGold.mapBy(i=>completedLaw(i))
    val m = choicesOfGold.mapBy(i=>afterThree(worldsById.get(i)))
    twoPolicies(cash).filter(k=>k.a.arm==a).fold({v:0,d:1},(best,k)=>{
      val worst = choicesOfGold.fold({v:3,d:1},(lo,i)=>{
        val s = fixedPay(worldsById.get(i),m.get(i),k)
        if (s.v*lo.d<lo.v*s.d) s else lo
      })
      if (worst.v*best.d>best.v*worst.d) worst else best
    })
  }
  run threeMissRobustTest = assert({
    val k = floorPay(13,"keep")
    val f = floorPay(13,"fork")
    val l = floorPay(13,"later")
    val labelWorld = completedLaw((1,1,0))
    val m = afterThree(labelWorld)
    val nominal = completedLaw((1,2,2))
    val at14 = opt(nominal,afterThree(nominal),14,2)
    val at13 = opt(nominal,afterThree(nominal),13,2)
    val freeLookup = floorPay(14,"keep")
    val forkWorld = completedLaw((2,0,3))
    val fw = afterThree(forkWorld)
    val richer = menu(forkWorld,{m:fw,cash:14},2)
    choicesOfGold.size()==64 and 100*k.v==101*k.d and
      377190*f.v==343349*f.d and 3810*l.v==3679*l.d and
      3771900*freeLookup.v==3980039*freeLookup.d and
      Set(false,true).forall(b=>377190*richer.get(move("fork",b))<=343349*(fw.g+fw.b)*990*990) and
      arms.forall(a=>canExplain(shortAudits.get(a),0,0,5,5,10)) and
      at14==Set(move("fork",true)) and at13==Set(move("later",true)) and
      // After one new label even perfect disclosure of the entire law
      // cannot buy more than one expected success in this compatible world.
      maxNoise(menu(labelWorld,{m:m,cash:10},2))==(m.g+m.b)*990*990 and
      34-2-3*(5+1)-1==13 and 54*3+1>34
  })
  pure val longForkAudit = {gh:70,gm:10,bh:100,bm:9880,uh:20,um:20}
  pure def longDirectAudit(g:int,b:int):PartialArm =
    {gh:g-1,gm:10000000-g,bh:b,bm:10000000-b-1,uh:1,um:1}
  run partialPanelReversalTest = assert({
    val d = 10000000
    val p = 500000
    val kg = longDirectAudit(p,p+1)
    val dg = longDirectAudit(p+1,p)
    val adverse = [{weight:1,rate:Map("fork"->7000000,"keep"->p,"later"->(p+1))},
                   {weight:19,rate:Map("fork"->120000,"keep"->(p+1),"later"->p)}]
    val before = studyValue(adverse,d,950-1,41,2)
    val after = studyValue(adverse,d,950-1-3,41,2)
    val scale = 20*power(d,76)
    val later = 116*((p+1)+19*p)*power(d,75)
    canExplain(longForkAudit,20,0,9000000,100000,d) and canExplain(longForkAudit,0,20,7000000,120000,d) and
      canExplain(kg,1,0,p,p+1,d) and canExplain(dg,1,0,p+1,p,d) and
      before==after and 1000000*before/scale==5710870 and 100000000*later/scale==580000058 and
      before<later and 1000*before<5713*scale and
      tuples(Set(kg,dg),0.to(1),0.to(1)).forall(t=>{
        val c = chooseType(t._1,t._2,t._3)
        d*c.gh<=500003*c.gn and d*c.bh<=500003*c.bn
      }) and
      tuples(0.to(1),0.to(1)).forall(t=>{
        val c = chooseType(dg,t._1,t._2)
        20*c.gh>=c.gn and 20*c.bh>=c.bn and c.gh>=500000 and c.bh>=500000 and
          c.gn<=10000001 and c.bn<=10000001 and
          not(inCountBand(4925,100000,c.gh,c.gn)) and not(inCountBand(4925,100000,c.bh,c.bn))
      }) and
      // Any one new fork reference can take either value. In each case
      // an adverse completion remains, with the same previously seen bits.
      tuples(Set(true,false),Set(true,false)).forall(t=>{
        val x = if (t._1 and t._2) 1 else 0
        val y = if (not(t._1) and not(t._2)) 19 else 20
        val c = chooseType(longForkAudit,x,y)
        (if (t._1) (if (t._2) x>0 else x<20) else (if (t._2) y>0 else y<20)) and
          100*c.gh<=71*c.gn and 10000*c.bh<=121*c.bn
      }) and 1+2+3+575+41*9==950 and 1+2+6+575+41*9>950
  })

  // One slot per root and versioned source in this frozen design. The arbiter
  // is another observed vote. Its error allowance comes from a separate contract.
  type ReviewSlot = (int,str)
  type ReviewBook = {frame:Set[FactualRow],issuedAt: ReviewSlot -> int,closed:Set[ReviewSlot],
                     votes: ReviewSlot -> bool,cutoff:int,spent:int}
  pure val firstReader = "first/v1"
  pure val secondReader = "second/v1"
  pure val arbiter = "arbiter/v1"
  pure def buyReview(s:ReviewBook,slot:ReviewSlot,cap:int,held:int,at:int):ReviewBook = {
    val fee = if (slot._2==secondReader) 1 else 3
    if (Set(secondReader,arbiter).contains(slot._2) and s.frame.exists(r=>r.root==slot._1) and
        0<=at and at<s.cutoff and held>=0 and not(s.issuedAt.keys().contains(slot)) and s.spent+fee+held<=cap)
      {...s,issuedAt:s.issuedAt.put(slot,at),spent:s.spent+fee}
    else s
  }
  pure def recordReview(s:ReviewBook,slot:ReviewSlot,key:StudyKey,at:int,v:int):ReviewBook =
    if (not(s.issuedAt.keys().contains(slot))) s
    else if (key==study and s.issuedAt.get(slot)<=at and at<s.cutoff and
             Set(-1,0,1).contains(v) and not(s.closed.contains(slot)))
      {...s,closed:s.closed.union(Set(slot)),votes:if (v==0) s.votes else s.votes.put(slot,v==1)}
    else s
  pure def voteCode(s:ReviewBook,id:int,who:str):int =
    if (not(s.votes.keys().contains((id,who)))) 0 else (if (s.votes.get((id,who))) 1 else -1)
  pure def crossRows(s:ReviewBook,a:str,bit:bool,left:int,right:int):Set[FactualRow] =
    s.frame.filter(r=>r.arm==a and r.hit==bit and voteCode(s,r.root,firstReader)==left and
      voteCode(s,r.root,secondReader)==right)
  // An admitted external warrant for one disjoint cell. A pooled warrant
  // instead constrains the sum of flips as in pairedReferenceTest.
  type CellWarrant = {key:StudyKey,source:str,arm:str,bit:bool,left:int,right:int,
                      maxWrong:int,expires:int}
  pure def admitsReviewed(s:ReviewBook,a:str,bit:bool,left:int,right:int,
                          warrants:Set[CellWarrant],z:int):bool = {
    val rows = crossRows(s,a,bit,left,right)
    val g = rows.filter(r=>voteCode(s,r.root,arbiter)==1).size()
    val b = rows.filter(r=>voteCode(s,r.root,arbiter)== -1).size()
    val applicable = warrants.filter(w=>w.key==study and w.source==arbiter and w.arm==a and w.bit==bit and
      w.left==left and w.right==right and w.maxWrong>=0 and s.cutoff<w.expires)
    0<=z and z<=rows.size() and applicable.forall(w=>possibleGood(g,b,rows.size()-g-b,w.maxWrong,z))
  }
  run pairedReviewCustodyTest = assert({
    val rows = 0.to(2).map(i=>{root:i,key:study,arm:"keep",hit:i!=2})
    val slots1 = rows.map(r=>(r.root,firstReader))
    val s = {frame:rows,issuedAt:slots1.mapBy(k=>0),closed:slots1,votes:slots1.mapBy(k=>k._1!=2),cutoff:20,spent:1}
    val slot = (0,secondReader)
    val paid = buyReview(s,slot,34,20,12)
    val done = recordReview(paid,slot,study,15,1)
    val abstain = recordReview(paid,slot,study,15,0)
    val request = buyReview(done,(0,arbiter),34,20,16)
    val revised = recordReview(request,(0,arbiter),study,17,-1)
    val w = {key:study,source:arbiter,arm:"keep",bit:true,left:1,right:1,maxWrong:0,expires:21}
    def admissible(ws:Set[CellWarrant]):Set[int] = 0.to(1).filter(z=>admitsReviewed(revised,"keep",true,1,1,ws,z))
    frameOK(rows,0.to(2),20) and paid.spent==2 and buyReview(paid,slot,34,20,12)==paid and
      recordReview(paid,(0,firstReader),study,15,-1)==paid and
      recordReview(paid,(1,secondReader),study,15,1)==paid and
      recordReview(paid,slot,{...study,verifier:99},15,1)==paid and
      recordReview(paid,slot,study,11,1)==paid and recordReview(paid,slot,study,20,1)==paid and
      recordReview(done,slot,study,15,-1)==done and recordReview(abstain,slot,study,16,1)==abstain and
      abstain.closed.contains(slot) and crossRows(abstain,"keep",true,1,0).size()==2 and
      crossRows(paid,"keep",true,1,0).size()==2 and crossRows(revised,"keep",true,1,1).size()==1 and
      crossRows(revised,"keep",true,1,0).size()==1 and crossRows(revised,"keep",false,-1,0).size()==1 and
      voteCode(revised,0,arbiter)== -1 and revised.spent==5 and
      admissible(Set())==Set(0,1) and admissible(Set(w))==Set(0) and
      admissible(Set({...w,maxWrong:1}))==Set(0,1) and
      admissible(Set({...w,expires:20},{...w,key:{...study,design:99}},{...w,source:secondReader},
                     {...w,arm:"fork"},{...w,bit:false},{...w,right: -1}))==Set(0,1) and
      buyReview(done,(0,arbiter),34,30,16)==done and buyReview(done,(0,arbiter),34,20,20)==done
  })

  pure def possibleGood(g:int,b:int,u:int,e:int,z:int):bool =
    0<=z and z<=g+b+u and g<=z+e and z<=g+u+e
  run pairedReferenceTest = assert({
    val roots = 0.to(5)
    val hit = Set(0,1,2)
    val left = Set(0,1,2)
    val right = Set(0,1,3)
    val conflict = left.exclude(right).union(right.exclude(left))
    // Even the arbiter's entire published voting pattern is the same.
    // Only its two conflict labels have externally warranted zero error.
    val admitted = roots.powerset().filter(truth=>truth.intersect(conflict)==Set(2) and truth.size()==3)
    def errors(truth:Set[int],vote:Set[int]):int =
      vote.exclude(truth).size()+truth.exclude(vote).size()
    val errorPairs = admitted.map(t=>(hit.exclude(t).size(),t.exclude(hit).size()))
    val examples = tuples(0.to(3),0.to(3),0.to(2),0.to(2))
    errorPairs==Set((0,0),(1,1),(2,2)) and conflict==Set(2,3) and
      // Equal reader marginals (three G each) also permit identical votes.
      left.size()==right.size() and left.exclude(left).size()==0 and left.exclude(right).size()==1 and
      // All six arbitral votes happen to copy the first reader. A qualified
      // pooled one-error cap plus the certified G margin excludes BOTH flips.
      admitted.filter(t=>errors(t,left)<=1)==Set(hit) and
      admitted.filter(t=>errors(t,left)<=2).map(t=>errors(t,hit))==Set(0,2) and
      roots.powerset().forall(t=>{
        val jointlyWrong = roots.filter(i=>left.contains(i)!=t.contains(i) and right.contains(i)!=t.contains(i))
        errors(t,left)+errors(t,right)==conflict.size()+2*jointlyWrong.size()
      }) and
      examples.forall(c=>{
        val allocations = tuples(0.to(c._1),0.to(c._2),0.to(c._3)).filter(x=>x._1+x._2<=c._4)
        val exact = allocations.map(x=>c._1-x._1+x._2+x._3)
        exact==0.to(c._1+c._2+c._3).filter(z=>possibleGood(c._1,c._2,c._3,c._4,z))
      }) and
      // Two returned G, one returned B, one unresolved: a fallible
      // reference with at most one error admits 1..4; an exact one 2..3.
      0.to(4).filter(z=>possibleGood(2,1,1,1,z))==1.to(4) and
      0.to(4).filter(z=>possibleGood(2,1,1,0,z))==2.to(3)
  })

  run pairedThreeMissTest = assert({
    val rates = arms.mapBy(a=>{g:1,b:0})
    val extreme = {den:1,rates:rates,reward:rates,fee:1}
    val observed = arms.mapBy(a=>{
      val s = shortAudits.get(a)
      (s.gh+s.bh+s.uh,s.gm+s.bm+s.um)
    })
    val m = afterThree(extreme)
    observed==Map("keep"->(11,9),"later"->(9,11),"fork"->(10,10)) and
      m=={g:0,b:4} and 34-2-3*(5+1)-1==13 and
      Set(13,12,10,9).forall(cash=>maxNoise(menu(extreme,{m:m,cash:cash},2))==0 and
        twoPolicies(cash).forall(k=>fixedPay(extreme,m,k).v==0)) and 2*4<=9
  })
  run pairedPanelBudgetTest = assert({
    val d = 19999999*10099
    val p = 1000001*10099
    val f = 190*19999999
    val adverse = [{weight:1,rate:Map("keep"->p,"later"->p,"fork"->f)},
                   {weight:19,rate:arms.mapBy(a=>0)}]
    val upper = 25*(2*p+f)+41*p
    val floorNum = 116*1000001
    val h = longDirectAudit(500001,500000)
    val a = longForkAudit
    h.gh+h.bh+h.uh==1000001 and h.gm+h.bm+h.um==18999999 and
      a.gh+a.bh+a.uh==190 and a.gm+a.bm+a.um==9910 and
      19999999*p==1000001*d and 10099*f==190*d and f<=p and
      inCountBand(p,d,1000001,19999999) and inCountBand(f,d,190,10099) and inCountBand(0,d,0,1) and
      // Full-cap and shortened deployments both include all prefix rewards.
      Set(0,1,3,4).forall(reviewFee=>{
        val actual = studyValue(adverse,d,950-1-reviewFee,41,2)
        actual<=upper*power(d,75)
      }) and upper*20000000<floorNum*d and upper*1000<116*45*d and
      2+1+panelExpense+41*9==947 and 947+1+3==951 and
      2+116*price("later")<=950
  })

  // Frozen without-replacement design. The admitted sampler draws a
  // uniform permutation independently of hidden truth. A permutation
  // supplied by a convenience sample cannot establish that design premise.
  type SpotPlan = {key:StudyKey,snapshot:ReviewBook,eligibleRoots:Set[int],liveRoot:int,
                   arm:str,bit:bool,vote:int,frame:Set[int],order:List[int],
                   looks:Set[int],limit:int,reference:str,refAllowance:int,familySize:int,until:int,uniform:bool}
  type SpotBook = {plan:SpotPlan,issued:List[int],at:int,answers:int -> int,spent:int}
  pure def spotDesign(p:SpotPlan):bool = {
    val book = p.snapshot
    val ids = crossRows(book,p.arm,p.bit,p.vote,p.vote).map(r=>r.root)
    frameOK(book.frame,p.eligibleRoots,p.liveRoot) and p.uniform and p.key==study and Set(-1,1).contains(p.vote) and p.frame==ids and
      p.order.length()==ids.size() and p.order.indices().map(i=>p.order.nth(i))==ids and
      p.limit>0 and p.limit<=ids.size() and p.refAllowance>=0 and p.familySize>0 and
      (p.looks==Set(p.limit) or (p.limit==5 and p.looks==Set(3,5))) and
      book.cutoff<p.until and p.reference=="external-replay/v1"
  }
  pure def drawSpot(s:SpotBook,when:int,cap:int,held:int):SpotBook = {
    val n = s.issued.length()
    val adaptive = s.plan.looks==Set(3,5)
    val mayContinue = if (not(adaptive) or n<3) true else
      range(0,3).foldl(0,(err,i)=>{
        val id = s.issued.nth(i)
        if (s.answers.keys().contains(id)) err+(if (s.answers.get(id)==s.plan.vote) 0 else 1) else err
      })==1
    if (spotDesign(s.plan) and n==s.answers.keys().size() and n<s.plan.limit and
        mayContinue and when>=s.plan.snapshot.cutoff and when>=s.at and when<s.plan.until and held>=0 and s.spent+4+held<=cap)
      {...s,issued:s.issued.append(s.plan.order.nth(n)),at:when,spent:s.spent+4} else s
  }
  // 0 is a terminal nonresponse. Tickets reserve verification and read
  // when issued, including failed or missing references.
  pure def settleSpot(s:SpotBook,id:int,key:StudyKey,source:str,when:int,label:int):SpotBook =
    if (s.issued.length()==0) s
    else if (s.issued.nth(s.issued.length()-1)==id and not(s.answers.keys().contains(id)) and
             key==s.plan.key and source==s.plan.reference and s.at<=when and when<s.plan.until and
             Set(-1,0,1).contains(label))
      {...s,answers:s.answers.put(id,label),at:when} else s
  pure def spotErrors(s:SpotBook,againstArbiter:bool):int =
    s.issued.indices().filter(i=>{
      val id = s.issued.nth(i)
      val guess = if (againstArbiter) voteCode(s.plan.snapshot,id,arbiter) else s.plan.vote
      if (not(s.answers.keys().contains(id))) true else
        s.answers.get(id)==0 or guess==0 or s.answers.get(id)!=guess
    }).size()
  pure def spotLook(s:SpotBook,when:int):bool =
    s.at<=when and when<s.plan.until and s.plan.looks.contains(s.issued.length()) and s.issued.length()==s.answers.keys().size()

  run spotFrameTest = assert({
    val rows = 0.to(3).map(i=>{root:i,key:study,arm:if (i==3) "keep" else "fork",hit:i!=2})
    val slots_ = tuples(0.to(3),Set(firstReader,secondReader,arbiter))
    val book = {frame:rows,issuedAt:slots_.mapBy(k=>0),closed:slots_,
                votes:slots_.mapBy(k=>k._2!=arbiter),cutoff:10,spent:0}
    val p = {key:study,snapshot:book,eligibleRoots:0.to(3),liveRoot:99,arm:"fork",bit:true,vote:1,frame:Set(0,1),order:[1,0],looks:Set(2),
             limit:2,reference:"external-replay/v1",refAllowance:0,familySize:1,until:20,uniform:true}
    val s = {plan:p,issued:[],at:10,answers:Map(),spent:1}
    val paid = drawSpot(s,11,34,20)
    val first = settleSpot(paid,1,study,p.reference,12,1)
    val second = drawSpot(first,13,34,20)
    val absent = settleSpot(second,0,study,p.reference,14,0)
    spotDesign(p) and not(spotDesign({...p,frame:Set(1),order:[1],limit:1,looks:Set(1)})) and
      not(spotDesign({...p,order:[1,1]})) and not(spotDesign({...p,uniform:false})) and
      not(spotDesign({...p,looks:Set(1,2)})) and not(spotDesign({...p,familySize:0})) and
      not(spotDesign({...p,arm:"keep"})) and not(spotDesign({...p,bit:false})) and
      not(spotDesign({...p,liveRoot:1})) and not(spotDesign({...p,snapshot:{...book,frame:rows.filter(r=>r.root!=3)}})) and
      not(spotDesign({...p,snapshot:{...book,frame:rows.map(r=>{...r,key:{...study,batch:8}})}})) and
      not(spotDesign({...p,snapshot:{...book,frame:rows.union(Set({root:0,key:study,arm:"keep",hit:false}))}})) and
      paid.spent==5 and paid.issued==[1] and drawSpot(paid,12,34,20)==paid and
      drawSpot(s,11,24,20)==s and settleSpot(paid,0,study,p.reference,12,1)==paid and
      settleSpot(paid,1,study,arbiter,12,1)==paid and settleSpot(paid,1,{...study,batch:9},p.reference,12,1)==paid and
      settleSpot(paid,1,study,p.reference,20,1)==paid and settleSpot(first,1,study,p.reference,13,-1)==first and
      not(spotLook(first,19)) and not(spotLook(second,19)) and spotLook(absent,19) and not(spotLook(absent,20)) and absent.spent==9 and
      spotErrors(absent,false)==1 and spotErrors(absent,true)==2
  })

  pure def combinations(n:int,k:int):int =
    if (k<0 or k>n) 0 else range(1,k+1).foldl(1,(v,i)=>v*(n-i+1)/i)
  pure def spotTail(n:int,e:int,m:int,r:int):int =
    0.to(r).fold(0,(v,i)=>v+combinations(e,i)*combinations(n-e,m-i))
  pure def spotUpper(n:int,m:int,r:int,tests:int):int =
    0.to(n).fold(0,(u,e)=>if (20*tests*spotTail(n,e,m,r)>combinations(n,m)) e else u)
  pure def spotWarrant(s:SpotBook,when:int,againstArbiter:bool,bound:int):bool = {
    val p = s.plan
    val m = s.issued.length()
    val observed = spotErrors(s,againstArbiter)
    val ceiling = if (observed+p.refAllowance<m) observed+p.refAllowance else m
    if (not(spotDesign(p)) or not(spotLook(s,when)) or bound<0 or bound>p.frame.size()) false
    else if (p.looks==Set(p.limit))
      spotUpper(p.frame.size(),m,ceiling,p.familySize)<=bound
    else p.frame.size()==20 and p.familySize==1 and p.refAllowance==0 and not(againstArbiter) and bound>=12 and
      ((m==3 and observed==0) or (m==5 and observed<=1))
  }
  run spotRiskTest = assert({
    val ids = 0.to(5)
    // Unordered hypergeometric counts vs actual subsets of distinct roots.
    val exact = tuples(0.to(6),0.to(6),0.to(3)).forall(t=>{
      val bad = ids.filter(i=>i<t._1)
      spotTail(6,t._1,t._2,t._3)==ids.powerset().filter(s=>s.size()==t._2 and s.intersect(bad).size()<=t._3).size()
    })
    // Count both stops on one uniform five-draw experiment. Prefix positions
    // within a five-subset are uniform; there are ten choices for the prefix.
    def accepted(e:int):int = 0.to(5).fold(0,(v,bad)=>{
      val suffixCount = combinations(e,bad)*combinations(20-e,5-bad)
      v+suffixCount*(combinations(5-bad,3)+(if (bad==1) combinations(4,2) else 0))
    })
    val den = 10*combinations(20,5)
    exact and spotUpper(20,1,0,1)==18 and spotUpper(20,2,0,1)==15 and spotUpper(20,3,0,1)==11 and
      spotUpper(20,4,1,1)==14 and spotUpper(20,5,1,1)==12 and
      spotUpper(20,15,0,1)>1 and spotUpper(20,16,0,1)==1 and
      spotUpper(20,18,0,1)>0 and spotUpper(20,19,0,1)==0 and
      spotUpper(20,3,0,2)>12 and spotUpper(20,4,0,2)<=12 and
      13.to(20).forall(e=>20*accepted(e)<=den) and 15504*accepted(13)==749*den
  })
  run spotStoppingTest = assert({
    val ids = 0.to(19)
    val rows = ids.map(i=>{root:i,key:study,arm:"fork",hit:true})
    val slots_ = tuples(ids,Set(firstReader,secondReader,arbiter))
    val book = {frame:rows,issuedAt:slots_.mapBy(k=>0),closed:slots_,votes:slots_.mapBy(k=>true),cutoff:10,spent:0}
    val p = {key:study,snapshot:book,eligibleRoots:ids,liveRoot:99,arm:"fork",bit:true,vote:1,frame:ids,order:range(0,20),looks:Set(3,5),limit:5,
             reference:"external-replay/v1",refAllowance:0,familySize:1,until:30,uniform:true}
    val start = {plan:p,issued:[],at:10,answers:Map(),spent:1}
    def read(s:SpotBook,i:int,label:int):SpotBook =
      settleSpot(drawSpot(s,11+i,950,2),i,study,p.reference,11+i,label)
    val clean = range(0,3).foldl(start,(s,i)=>read(s,i,1))
    val one = range(0,3).foldl(start,(s,i)=>read(s,i,if (i==0) -1 else 1))
    val two = range(0,3).foldl(start,(s,i)=>read(s,i,if (i<2) -1 else 1))
    val fourth = read(one,3,1)
    val fifth = read(fourth,4,1)
    val fixed = {...p,limit:3,looks:Set(3)}
    def fixedClean(contract:SpotPlan):SpotBook =
      range(0,3).foldl({...start,plan:contract},(s,i)=>read(s,i,1))
    drawSpot(clean,18,950,2)==clean and drawSpot(two,18,950,2)==two and
      clean.spent==13 and spotLook(one,19) and not(spotLook(fourth,19)) and spotLook(fifth,19) and
      spotWarrant(clean,19,false,12) and not(spotWarrant(clean,19,false,11)) and
      spotWarrant(fifth,19,false,12) and not(spotWarrant(one,19,false,12)) and not(spotWarrant(fifth,30,false,12)) and
      spotWarrant(fixedClean(fixed),19,true,11) and not(spotWarrant(fixedClean({...fixed,refAllowance:1}),19,true,12)) and
      not(spotWarrant(fixedClean({...fixed,familySize:2}),19,false,12)) and
      fifth.spent==21 and spotErrors(fifth,false)==1 and drawSpot(fifth,19,950,2)==fifth
  })
  run spotShortTest = assert({
    val cold = tuples(arms,Set(true,false),Set(true,false)).forall(t=>{
      val hitIsG = t._2==t._3
      val x = if (hitIsG) {g:1,b:0} else {g:0,b:1}
      val r = arms.mapBy(a=>x)
      val law = {den:1,rates:r,reward:r,fee:1}
      val s = shortAudits.get(t._1)
      s.gh+s.bh+s.uh>0 and s.gm+s.bm+s.um>0 and maxNoise(menu(law,{m:afterThree(law),cash:9},2))==0
    })
    // With funded and independently known direct laws, only a G fork hit
    // excludes the all-B fork-hit completion. Enumerate the 10+10 fork frame.
    val cells = tuples(0.to(10),0.to(10)).filter(t=>0<t._1+t._2 and t._1+t._2<20)
    cold and cells.filter(t=>t._1>=1).forall(t=>11*t._1>=t._1+t._2) and cells.contains((1,10)) and
      cells.contains((0,9)) and 13-4==9 and 13-8<price("fork")
  })

  pure val payoffUnit = 20*power(10000000,76)
  pure val deferAll = 116*(500001+19*500000)*power(10000000,75)
  pure def auditWorld(e:int):List[Regime] =
    [{weight:1,rate:Map("fork"->(9000000-100000*e),"keep"->500000,"later"->500001)},
     {weight:19,rate:Map("fork"->(100000+1000*e),"keep"->500001,"later"->500000)}]
  // Every non-fork band has enough cash for 41 direct visits in the tested
  // range. Compute category counts from ordinary scoreVisits below.
  pure def warmForkPay(e:int,path:{f:int,k:int,l:int}):int = {
    val d = 10000000
    def high(p:int):int = power(p,25)+25*(d-p)*power(p,24)
    auditWorld(e).foldl(0,(v,w)=>{
      val f = w.rate.get("fork")
      val k = w.rate.get("keep")
      val l = w.rate.get("later")
      val wf = high(f)*high(d-k)*high(d-l)
      val wl = high(l)*high(d-k)*high(d-f)
      v+w.weight*(25*(f+k+l)*power(d,75)+wf*(path.f*f+path.k*k+path.l*l)+
        wl*(41*l)+(power(d,75)-wf-wl)*(41*k))
    })
  }
  run spotCampaignTest = assert({
    val ns = 0.to(9)
    def plan(t:(int,int,int)):History = sealed(Map("fork"->t._1,"keep"->t._2,"later"->t._3))
    def visits(n:int,t:(int,int,int),arm:str):int =
      scoreVisits(plan(t),950-1-4*n,41,2,arms.mapBy(a=>if (a==arm) 1 else 0)).reward
    val paths = ns.mapBy(n=>{f:visits(n,(2,0,0),"fork"),k:visits(n,(2,0,0),"keep"),l:visits(n,(2,0,0),"later")})
    def pay(n:int,e:int):int = warmForkPay(e,paths.get(n))
    // One base-42 observation encodes the three visit counts without carry.
    val codes = Map("fork"->1764,"keep"->42,"later"->1)
    val fullPaths = tuples(ns,triples).forall(x=>{
      val n=x._1
      val t=x._2
      val p=paths.get(n)
      val want=if (t==(2,0,0)) 1764*p.f+42*p.k+p.l else (if (t==(0,0,2)) 41 else 42*41)
      scoreVisits(plan(t),950-1-4*n,41,2,codes).reward==want
    })
    val adverse = pay(3,13)
    val laterAdverse = pay(5,13)
    // 35/1140 clean prefixes; conditional extensions count the remaining
    // one-error paths. Both fallback arms serve every deferred offer.
    val firstWays = combinations(7,3)*combinations(17,2)
    val secondWays = 13*combinations(7,2)*combinations(5,2)
    val total = combinations(20,3)*combinations(17,2)
    val exAnte = firstWays*adverse+secondWays*laterAdverse+(total-firstWays-secondWays)*deferAll
    fullPaths and tuples(Set(3,5),0.to(20)).forall(t=>(pay(t._1,t._2)>deferAll)==(t._2<=12)) and
      0.to(8).forall(n=>pay(n,20-n)<=deferAll) and 0.to(11).forall(e=>pay(9,e)>deferAll) and
      pay(3,11)==studyValue(auditWorld(11),10000000,950-1-12,41,2) and
      1000000*pay(3,11)/payoffUnit==5813989 and 1000000*pay(5,12)/payoffUnit==5800460 and
      1000000*pay(8,12)/payoffUnit==5799957 and 1000000*pay(9,11)/payoffUnit==5812958 and
      1000000*exAnte/(total*payoffUnit)==5799426 and exAnte<total*deferAll and
      466+1+4*9<=950
  })

  // The immutable chosen-receipt inventory supplies four disjoint ranges.
  // Ballots and truth are observed only after the selected root is charged.
  // 0 defer hit/GG, 1 keep miss/GG, 2 keep hit/BB, 3 defer miss/BB.
  pure val routeGroups = 0.to(3)
  pure val routeQuota = Map(0->7,1->25,2->10,3->6)
  pure val routeSize = Map(0->1000001,1->18999999,2->1000001,3->18999999)
  pure val routeWant = Map(0->1,1->1,2-> -1,3-> -1)
  pure val routeOrder = range(0,25).foldl([],(order,round)=>
    range(0,4).foldl(order,(seq,g)=>if (round<routeQuota.get(g)) seq.append(g) else seq))
  type RoutePlan = {key:StudyKey,orders:int -> List[int],uniform:bool,independentFrames:bool,version:str,cutoff:int,
                    reference:str,ballots:(str,str),setup:int}
  type RouteReturn = {g:int,id:int,key:StudyKey,version:str,at:int,reference:str,ballots:(str,str),
                      left:int,right:int,truth:int}
  type RouteTicket = {g:int,id:int,at:int}
  type RouteBook = {p:RoutePlan,tickets:List[RouteTicket],answers:int -> RouteReturn,spent:int}
  // Group IDs still name the same chosen action and factual bit. The new
  // comparator changes which types must be returned in the two keep frames.
  pure val sixFrameVersion = "six-frames/direct-oracle/v1"
  pure val jointQuota = Map(0->2,1->2,2->2,3->2,4->4,5->48)
  pure val jointWant = Map(0->1,1-> -1,2->1,3-> -1,4-> -1,5->1)
  pure val jointOrder = range(0,60).foldl([],(xs,i)=>xs.append(if (i<48) 5 else if (i<52) 4 else (i-52)%4))
  pure def quotaFor(p:RoutePlan):int -> int = if (p.version==sixFrameVersion) jointQuota else routeQuota
  pure def wantFor(p:RoutePlan):int -> int = if (p.version==sixFrameVersion) jointWant else routeWant
  pure def orderFor(p:RoutePlan):List[int] = if (p.version==sixFrameVersion) jointOrder else routeOrder
  pure def reserveAfter(p:RoutePlan):int =
    if (p.version==sixFrameVersion) 116*price("keep") else 575+81
  pure def routeOK(p:RoutePlan):bool = {
    val quota = quotaFor(p)
    val sizes = routeSize.put(4,190).put(5,9910)
    p.key==study and p.uniform and p.setup>=0 and
      (p.version=="four-frames/v1" or (p.version==sixFrameVersion and p.independentFrames)) and
      p.reference=="external-replay/v1" and p.ballots==(firstReader,secondReader) and p.orders.keys()==quota.keys() and
      quota.keys().forall(g=>{
        val xs = p.orders.get(g)
        val ids = xs.indices().map(i=>xs.nth(i))
        xs.length()==quota.get(g) and ids.size()==xs.length() and
          ids.forall(id=>g*20000000<=id and id<g*20000000+sizes.get(g))
      })
  }
  pure def allMatched(s:RouteBook):bool = s.answers.keys().forall(id=>{
    val r = s.answers.get(id)
    r.left==wantFor(s.p).get(r.g) and r.left==r.right and r.truth==r.left
  })
  pure def routeGroup(s:RouteBook,when:int):int = {
    val n=s.tickets.length()
    val order=orderFor(s.p)
    if (not(routeOK(s.p)) or when>=s.p.cutoff or n!=s.answers.keys().size() or
        n>=order.length() or not(allMatched(s)) or s.spent+6*(order.length()-n)+2+reserveAfter(s.p)>950) -1
    else order.nth(n)
  }
  pure def issueRoute(s:RouteBook,when:int):RouteBook = {
    val g=routeGroup(s,when)
    if (g<0 or when<0 or s.answers.keys().exists(id=>s.answers.get(id).at>when)) s else {
      val i=s.tickets.indices().filter(j=>s.tickets.nth(j).g==g).size()
      val id=s.p.orders.get(g).nth(i)
      {...s,tickets:s.tickets.append({g:g,id:id,at:when}),spent:s.spent+6}
    }
  }
  pure def takeRoute(s:RouteBook,r:RouteReturn):RouteBook =
    if (s.tickets.length()==0) s else {
      val t=s.tickets.nth(s.tickets.length()-1)
      if (r.key==s.p.key and r.version==s.p.version and r.ballots==s.p.ballots and r.reference==s.p.reference and
          r.id==t.id and r.g==t.g and t.at<=r.at and r.at<s.p.cutoff and not(s.answers.keys().contains(r.id)) and
          Set(-1,0,1).contains(r.truth) and Set(-1,0,1).contains(r.left) and Set(-1,0,1).contains(r.right))
        {...s,answers:s.answers.put(r.id,r)} else s
    }
  pure def routeGrant(s:RouteBook,when:int):bool =
    s.p.version=="four-frames/v1" and completeRoute(s,when)
  pure def jointGrant(s:RouteBook,when:int):bool =
    s.p.version==sixFrameVersion and completeRoute(s,when)
  pure def completeRoute(s:RouteBook,when:int):bool =
    routeOK(s.p) and when<s.p.cutoff and s.answers.keys().forall(id=>s.answers.get(id).at<=when) and
      s.tickets.length()==orderFor(s.p).length() and s.answers.keys().size()==s.tickets.length() and
      allMatched(s) and s.spent+2+reserveAfter(s.p)<=950
  run routedCustodyTest = assert({
    val plan={key:study,orders:routeGroups.mapBy(g=>range(g*20000000,g*20000000+routeQuota.get(g))),
      uniform:true,independentFrames:false,version:"four-frames/v1",cutoff:100,reference:"external-replay/v1",ballots:(firstReader,secondReader),setup:0}
    def start(p:RoutePlan):RouteBook = {p:p,tickets:[],answers:Map(),spent:1+p.setup}
    def reply(s:RouteBook):RouteReturn = {
      val t=s.tickets.nth(s.tickets.length()-1)
      val v=routeWant.get(t.g)
      {g:t.g,id:t.id,key:s.p.key,version:s.p.version,at:t.at+1,reference:s.p.reference,
       ballots:s.p.ballots,left:v,right:v,truth:v}
    }
    def clean(s:RouteBook,when:int):RouteBook = {
      val p=issueRoute(s,when)
      takeRoute(p,reply(p))
    }
    val a=start(plan)
    val p=issueRoute(a,0)
    val good=reply(p)
    val yes=takeRoute(p,good)
    val bad=takeRoute(p,{...good,truth: -1})
    val absent=takeRoute(p,{...good,truth:0})
    val split=takeRoute(p,{...good,left: -1})
    val finished=range(0,48).foldl(a,(s,i)=>clean(s,2*i))
    val costly=start({...plan,setup:4})
    routeOrder.length()==48 and routeGroup(a,0)==0 and p.spent==7 and issueRoute(p,0)==p and
      not(routeOK({...plan,orders:plan.orders.put(0,[0,0,1,2,3,4,5])})) and
      not(routeOK({...plan,orders:plan.orders.put(0,range(20000000,20000007))})) and
      not(routeOK({...plan,uniform:false})) and takeRoute(p,{...good,reference:arbiter})==p and
      takeRoute(p,{...good,version:"other"})==p and takeRoute(p,{...good,key:{...study,batch:7}})==p and
      takeRoute(p,{...good,g:1})==p and
      takeRoute(p,{...good,ballots:(firstReader,firstReader)})==p and takeRoute(p,{...good,id:1})==p and
      takeRoute(p,{...good,at:100})==p and takeRoute(yes,good)==yes and routeGroup(yes,2)==1 and
      Set(bad,absent,split).forall(s=>issueRoute(s,2)==s and s.spent==7 and not(routeGrant(s,2))) and
      routeGrant(finished,96) and finished.spent==289 and not(routeGrant(finished,92)) and
      not(routeGrant(finished,100)) and issueRoute(costly,0)==costly and not(routeGrant(costly,96))
  })

  run routedShortTest = assert({
    // Identical fork-hit/GG, verified G, same 11/9, 9/11, 10/10 factual
    // totals. Type placement in unobserved roots changes the best move.
    val favor=Map("keep"->{g:0,b:10},"later"->{g:0,b:10},"fork"->{g:10,b:0})
    val against=Map("keep"->{g:6,b:5},"later"->{g:4,b:5},"fork"->{g:6,b:4})
    def law(r:str -> Belief):NoiseLaw = {den:10,rates:r,reward:r,fee:1}
    val pos=law(favor)
    val neg=law(against)
    val m=afterThree(neg)
    val fork=menu(neg,{m:m,cash:9},2).get(move("fork",false))
    val dl=fixedPay(neg,m,{a:move("later",false),hit:"later",miss:"later"})
    afterThree(pos)=={g:1000,b:0} and opt(pos,afterThree(pos),9,2).forall(a=>a.arm=="fork") and
      fork*dl.d<dl.v*(m.g+m.b)*100 and 34-2-18-1-4==9 and 34-2-18-1-6<8 and
      tuples(arms,Set(true,false),Set(true,false)).forall(t=>{
        // Whichever row was chosen, both labels occur in the against table.
        val r=against.get(t._1)
        val x=if (t._3) r.g else r.b
        (if (t._2) x else 10-x)>=4
      })
  })
  run routedNineTest = assert({
    val e=10000000
    val d=e*19999999
    val k={g:500000*19999999,b:500001*19999999}
    val f={g:9000000*19999999,b:100000*19999999}
    def replay(g:int,b:int,paid:int):int = studyValue([
      {weight:1,rate:Map("fork"->f.g,"keep"->k.g,"later"->g)},
      {weight:19,rate:Map("fork"->f.b,"keep"->k.b,"later"->b)}],d,950-1-paid,41,2)
    val lo=replay(1000001*e,0,36)
    val hi=replay(1000000*e,d,36)
    val unit=20*power(d,76)
    val kg=500000*499
    val kb=500001*499
    def lostMargin(paid:int):int = studyValue([
      {weight:1,rate:Map("fork"->(7500000*499),"keep"->kg,"later"->kb)},
      {weight:19,rate:Map("fork"->(5*e),"keep"->kb,"later"->kg)}],499*e,950-1-paid,41,2)
    1000000*lo/unit==4899869 and 1000000*hi/unit==51807064 and
      lo>116*1000001*e*power(d,75) and hi<116*(1000000*e+19*d)*power(d,75) and
      1000000*replay(1000001*e,0,54)/unit==4889796 and
      1000000*replay(1000000*e,d,54)/unit==51796992 and
      1000000*lostMargin(36)/(20*power(499*e,76))==5729206 and
      1000000*lostMargin(54)/(20*power(499*e,76))==5728989 and
      chooseType(longForkAudit,20,20)=={gh:90,gn:120,bh:100,bn:9980} and
      chooseType(longForkAudit,20,0)=={gh:90,gn:100,bh:100,bn:10000} and
      // Nine verified G hits fit both worlds even if all 20 fork GG hits
      // are independently known true. Actual identifiers may be preserved.
      950-1-2-575==372 and 93*4==372 and 62*6==372
  })
  run routedBlindPathTest = assert({
    // Coupling on a small complete pair of frames. The next frame depends
    // on previously observed references. Check every underlying pivot pair.
    val H=5
    val M=7
    val pivots=tuples(0.to(H-1),0.to(M-1))
    def pays(i:int,j:int,high:bool,firstHit:bool):bool = {
      def readB(hit:bool,id:int):bool = if (hit) high and i==id else not(high) and j==id
      val firstB=readB(firstHit,0)
      val secondHit=if (firstB) firstHit else not(firstHit)
      firstB!=readB(secondHit,1)
    }
    Set(false,true).forall(first=>{
      val diff=pivots.filter(t=>pays(t._1,t._2,false,first)!=pays(t._1,t._2,true,first)).size()
      diff<=M+H and diff*H<=2*pivots.size()
    }) and tuples(0.to(93),0.to(93)).filter(t=>t._1+t._2<=93).forall(t=>
      t._1*18999999+t._2*1000001<=93*18999999) and
      // Any globally funded observations in one arm/bit fit both truth
      // multiplicities even if all checks were routed to that same arm.
      Set(95,4955,500001,9499999,500000,9500000).forall(n=>n>=95)
  })
  run routedBoundTest = assert({
    val d=100
    val p=24
    val low=labelMasses(d,p).nth(0)
    val votes=Map("fork"->0,"keep"->1,"later"->0)
    // Normal service sees a non-low keep band. All feasible band triples
    // give at least 13 keep visits even after all 48 cold checks.
    val service=triples.filter(t=>t._2!=0).forall(t=>
      scoreVisits(sealed(Map("fork"->t._1,"keep"->t._2,"later"->t._3)),950-289,41,2,votes).reward>=13)
    service and 100*low<2*power(d,25) and
      Set((65,7),(60,6),(73,10),(88,25)).forall(t=>20*power(t._1,t._2)<=power(100,t._2)) and
      100*73*1000001>=24*(73*1000001+12*18999999) and
      100*35*1000001<=3*(35*1000001+60*18999999) and
      (25*100+13*98)*19*24-91*157*100==292244 and 1+2+48*6+116*5==871
  })
  run jointRouteTest = assert({
    val p={key:study,uniform:true,independentFrames:true,version:sixFrameVersion,cutoff:125,
      reference:"external-replay/v1",ballots:(firstReader,secondReader),setup:0,
      orders:jointQuota.keys().mapBy(g=>range(g*20000000,g*20000000+jointQuota.get(g)))}
    def start(plan:RoutePlan):RouteBook = {p:plan,tickets:[],answers:Map(),spent:1+plan.setup}
    def reply(s:RouteBook):RouteReturn = {
      val t=s.tickets.nth(s.tickets.length()-1)
      val v=jointWant.get(t.g)
      {g:t.g,id:t.id,key:p.key,version:p.version,at:t.at+1,reference:p.reference,
        ballots:p.ballots,left:v,right:v,truth:v}
    }
    def advance(s:RouteBook,i:int):RouteBook = {
      val issued=issueRoute(s,2*i)
      takeRoute(issued,reply(issued))
    }
    val empty=start(p)
    val ticket=issueRoute(empty,0)
    val answer=reply(ticket)
    val beforeSwitch=range(0,48).foldl(empty,advance)
    val penultimate=range(48,59).foldl(beforeSwitch,advance)
    val done=advance(penultimate,59)
    jointOrder.length()==60 and routeGroup(empty,0)==5 and issueRoute(ticket,1)==ticket and
      not(routeOK({...p,independentFrames:false})) and not(routeOK({...p,orders:p.orders.put(4,[1,2,3,4])})) and
      not(jointGrant(beforeSwitch,96)) and routeGroup(beforeSwitch,96)==4 and not(jointGrant(penultimate,118)) and
      routeGroup(takeRoute(ticket,{...answer,truth: -1}),2)== -1 and routeGroup(takeRoute(ticket,{...answer,truth:0}),2)== -1 and
      takeRoute(ticket,{...answer,version:"four-frames/v1"})==ticket and
      done.spent==361 and jointGrant(done,120) and not(routeGrant(done,120)) and not(jointGrant(done,125)) and
      routeGroup(start({...p,setup:7}),0)==5 and routeGroup(start({...p,setup:8}),0)== -1 and
      950-2-done.spent-575==12 and 950-2-done.spent-116*5==7 and 34-2-18-1-6<price("fork")
  })

  run jointRiskTest = assert({
    val cuts=[0,240,259,278,303,353,533,1000]
    val H=1000001
    val M=18999999
    // Independently round the smallest feasible fork misses UP and compare
    // exact integer products (the Lean upper envelope rounds down).
    0.to(6).forall(i=>{
      val lo=cuts.nth(i)
      val hi=cuts.nth(i+1)
      val t=if (475*lo>101000) 475*lo-101000 else 0
      val f=0.to(190).fold(0,(best,x)=>{
        val y=(x*(1000-hi)+hi-1)/hi
        val v=power(x,4)*power(9910-y,48)
        if (best>v) best else v
      })
      val c=100*M*t
      val n=if (t==0) 1 else 0.to(99).fold(0,(best,j)=>{
        val m=(j+1)*H*(1729000-t)
        val v=power(100-j,2)*power(if (c<m) c else m,2)
        if (best>v) best else v
      })
      val d=if (t==0) 1 else 10000*c*c
      20*f*n<=power(190,4)*power(9910,48)*d
    })
  })

  run jointCampaignTest = assert({
    // Same six chosen inventories and target. Only type assignments on fork
    // misses differ. Honest ballots in both worlds. On rejection, all keep.
    def value(bFork:int):int = studyValue([
      {weight:1,rate:Map("fork"->0,"keep"->10,"later"->10)},
      {weight:19,rate:Map("fork"->bFork,"keep"->0,"later"->0)}],10,950-361,41,2)
    val scale=20*power(10,76)
    val good=value(10)
    val bad=value(1)
    val direct=116*scale/20
    def ways(pop:int,n:int):int = range(0,n).foldl(1,(a,j)=>a*(pop-j))
    val pass=ways(8200,48)
    val total=ways(9910,48)
    val loss=pass*(direct-bad)
    val gain=total*(good-direct)
    val threshold=gain+loss
    val prefixDraws=range(0,48).foldl(0,(a,j)=>a+ways(8200,j)*(total/ways(9910,j)))
    val drawNumer=prefixDraws+12*pass
    val reverseDraws=12*total+prefixDraws
    10*good==273*scale and 1000000*bad/scale==4975000 and bad<direct and
      1000000000*pass/total==109947 and 1000000*drawNumer/total==5793204 and
      6*(reverseDraws-drawNumer)==72*(total-pass) and
      1000000000*loss/threshold==4218 and pass*bad+(total-pass)*direct<total*direct and
      2+1+6*60+116*price("keep")<=950 and 2+1+6*(48+60)+575>950 and
      // Four-frame all-match world: keep only B succeeds, defer only G.
      25*(20+19+1)+20*(84/4)<116*19
  })

  // 0 commissions the complete six-frame route, 1 keeps, 2 defers.
  // The three root IDs in a preregistered block are distinct campaigns.
  pure val allocations = Set([0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0])
  type CommissionDesign = {key:StudyKey,version:str,orders:int -> List[int],randomized:bool,
                           representative:bool,until:int,live:int}
  type CampaignScore = {id:int,arm:int,at:int,key:StudyKey,version:str,disposition:str,
                        whole:int,serviceCost:int,linked:bool}
  type CommissionState = {p:CommissionDesign,n:int,openBlock:bool,returns:int -> CampaignScore,
                          auditKeep:int,auditLater:int,den:int,fees:int}
  pure val commissionVersion = "six-frame-start/keep/defer:116/950/meta3/v1"
  pure def commissionDesign(p:CommissionDesign):bool =
    p.key==study and p.version==commissionVersion and p.randomized and p.representative and
      p.orders.keys()==range(0,p.orders.keys().size()).indices() and
      p.until>0 and p.live>=3*p.orders.keys().size() and p.orders.keys().forall(i=>allocations.contains(p.orders.get(i)))
  pure def blankCommission(p:CommissionDesign):CommissionState =
    {p:p,n:0,openBlock:false,returns:Map(),auditKeep:1,auditLater:1,den:1,fees:0}
  pure def openCommission(s:CommissionState):CommissionState =
    if (s.openBlock or 2*s.n>=s.p.until or not(commissionDesign(s.p)) or not(s.p.orders.keys().contains(s.n))) s
    else {...s,openBlock:true,fees:s.fees+9}
  pure def recordCampaign(s:CommissionState,r:CampaignScore):CommissionState = {
    val i=r.id-3*s.n
    if (not(s.openBlock) or i<0 or i>=3 or r.key!=s.p.key or r.version!=s.p.version or
        r.at<2*s.n or r.at>=2*s.n+2 or r.at>=s.p.until or not(r.linked) or r.whole<0 or r.whole>116 or r.serviceCost<0 or r.serviceCost+2+3>950) s
    else if (s.p.orders.get(s.n).nth(i)!=r.arm or s.returns.keys().contains(r.arm)) s
    else if (r.arm==0 and not(Set("bought","rejected","expired","abandoned").contains(r.disposition))) s
    else if (r.disposition=="bought" and (r.serviceCost<936 or r.whole>77)) s
    else if (r.arm==0 and r.disposition!="bought" and
      (r.serviceCost<581 or r.serviceCost>941 or (r.serviceCost-581)%6!=0)) s
    else if (r.arm!=0 and (r.disposition!="direct" or r.serviceCost!=116*(if (r.arm==1) 5 else 4))) s
    else {...s,returns:s.returns.put(r.arm,r)}
  }
  // The watermark is the registered deadline for this block. A funded
  // missing chosen score stays in the denominator with its worst endpoint.
  pure def sealCommission(s:CommissionState,watermark:int):CommissionState = {
    val rows=s.returns
    if (not(s.openBlock) or rows.keys().exists(a=>rows.get(a).at>watermark) or
        (rows.keys().size()!=3 and watermark<2*s.n+2)) s else {
      def score(a:int):int = if (rows.keys().contains(a)) rows.get(a).whole else if (a==0) 0 else 116
      {...s,n:s.n+1,openBlock:false,returns:Map(),
        auditKeep:s.auditKeep*(116+score(0)-score(1)),auditLater:s.auditLater*(116+score(0)-score(2)),
        den:s.den*116}
    }
  }
  pure def commissionLook(s:CommissionState,key:StudyKey,live:int,when:int,meta:int):bool =
    commissionDesign(s.p) and not(s.openBlock) and s.n>0 and s.p.key==key and live==s.p.live and
      2*s.n<=when and when<s.p.until and meta==3 and
      2+1+meta+360+580<=950 and s.auditKeep>=20*s.den and s.auditLater>=20*s.den
  // Two writes are already reserved. Every performed read, including a
  // stale/negative look, consumes one unit. A second read changes the tariff.
  type CommissionQuery = {paid:int,mayStart:bool}
  pure def readCommission(q:CommissionQuery,s:CommissionState,key:StudyKey,live:int,when:int):CommissionQuery =
    if (2+q.paid+1+580>950) {...q,mayStart:false} else
      {paid:q.paid+1,mayStart:commissionLook(s,key,live,when,q.paid+1)}
  pure def syntheticCampaign(s:CommissionState,i:int):CampaignScore = {
    val a=s.p.orders.get(s.n).nth(i)
    {id:3*s.n+i,arm:a,at:2*s.n+1,key:s.p.key,version:s.p.version,linked:true,
     disposition:if (a==0) "bought" else "direct",
     whole:if (a==0) 25 else if (a==1) 5 else 6,
     serviceCost:if (a==0) 1+360+575+9 else 116*(if (a==1) 5 else 4)}
  }
  run commissionArchiveTest = assert({
    val plan={key:study,version:commissionVersion,randomized:true,representative:true,until:100,live:201,
      orders:0.to(30).mapBy(i=>if (i%2==0) [0,1,2] else [2,0,1])}
    val blank=blankCommission(plan)
    def block(s:CommissionState,missing:int):CommissionState = {
      val b=openCommission(s)
      val rs=range(0,3).foldl(b,(acc,i)=>{
        val r=syntheticCampaign(b,i)
        if (r.arm==missing) acc else recordCampaign(acc,r)
      })
      sealCommission(rs,2*s.n+2)
    }
    val b=openCommission(blank)
    val r=syntheticCampaign(b,0)
    val yes=recordCampaign(b,r)
    val rejected=recordCampaign(b,{...r,disposition:"rejected",serviceCost:1+6+580})
    val s19=range(0,19).foldl(blank,(s,_)=>block(s,-1))
    val s20=block(s19,-1)
    val absentAudit=block(blank,0)
    val gap=block(s19,2)
    val end30=range(0,10).foldl(gap,(s,_)=>block(s,-1))
    def launch(s:CommissionState):bool = commissionLook(s,study,plan.live,2*s.n,3)
    val q={paid:2,mayStart:false}
    val first=readCommission(q,s20,study,plan.live,40)
    absentAudit.auditKeep==111 and absentAudit.auditLater==110 and absentAudit.fees==9 and
      allocations.size()==6 and first=={paid:3,mayStart:true} and
      readCommission(first,s20,study,plan.live,40)=={paid:4,mayStart:false} and
      readCommission(q,gap,study,plan.live,40)=={paid:3,mayStart:false} and
      readCommission(q,s20,study,plan.live,100)=={paid:3,mayStart:false} and
      not(commissionDesign({...plan,randomized:false})) and
      not(commissionDesign({...plan,representative:false})) and not(commissionDesign({...plan,live:10})) and
      not(commissionDesign({...plan,orders:plan.orders.put(0,[0,0,1])})) and
      not(commissionDesign({...plan,orders:plan.orders.put(34,[0,1,2])})) and
      openCommission(b)==b and r.disposition=="bought" and yes.returns.get(0).whole==25 and rejected.returns.get(0).whole==25 and
      recordCampaign(yes,r)==yes and sealCommission(yes,0)==yes and
      recordCampaign(b,{...r,at:2})==b and recordCampaign(b,{...r,arm:2})==b and recordCampaign(b,{...r,id:3})==b and
      recordCampaign(b,{...r,linked:false})==b and recordCampaign(b,{...r,version:"inner only"})==b and
      recordCampaign(b,{...r,key:{...study,verifier:2+study.verifier}})==b and
      recordCampaign(b,{...r,disposition:"bought",serviceCost:590})==b and
      recordCampaign(b,{...r,disposition:"rejected",serviceCost:588})==b and recordCampaign(b,{...r,serviceCost:946})==b and recordCampaign(b,{...r,whole:117})==b and
      not(launch(s19)) and s19.auditKeep>=20*s19.den and s19.auditLater<20*s19.den and
      launch(s20) and s20.fees==180 and not(commissionLook(s20,study,plan.live,100,3)) and
      not(commissionLook(s20,study,plan.live,40,0)) and not(commissionLook(s20,study,0,40,3)) and
      not(commissionLook(openCommission(s20),study,plan.live,42,3)) and not(launch(gap)) and
      not(launch(end30)) and launch(block(end30,-1)) and recordCampaign(openCommission(gap),r)==openCommission(gap)
  })

  run commissionAssignmentTest = assert({
    val good=[[25,5,6],[25,5,6],[25,5,6]]
    val bad=[[25,100,100],[0,5,100],[0,100,6]]
    def chosen(w:List[List[int]],p:List[int]):List[int] =
      range(0,3).foldl([],(ys,i)=>ys.append(w.nth(i).nth(p.nth(i))))
    def column(w:List[List[int]],a:int):int = w.foldl(0,(n,row)=>n+row.nth(a))
    def score(w:List[List[int]],p:List[int],a:int):int =
      range(0,3).foldl(0,(n,i)=>n+(if (p.nth(i)==a) w.nth(i).nth(a) else 0))
    chosen(good,[0,1,2])==chosen(bad,[0,1,2]) and Set(1,2).forall(a=>
      column(good,0)>column(good,a) and column(bad,0)<column(bad,a) and
      Set(good,bad).forall(w=>allocations.fold(0,(n,p)=>n+116+score(w,p,0)-score(w,p,a))==
        6*116+2*(column(w,0)-column(w,a))))
  })

  run commissionStoppingTest = assert({
    // Identical potential scores [116,0,0] under all three policies.
    // Two equiprobable assignments each double, preserve, or erase capital.
    // Enumerate every 7-block factor path including crossing before the end.
    val ns=range(0,7).foldl([{capital:1,ever:false}],(xs,_)=>xs.foldl([],(ys,x)=>
      [0,1,2].foldl(ys,(zs,f)=>zs.append({capital:x.capital*f,ever:x.ever or x.capital*f>=20}))))
    val crossed=ns.foldl(0,(n,x)=>n+(if (x.ever) 1 else 0))
    val finalOnly=ns.foldl(0,(n,x)=>n+(if (x.capital>=20) 1 else 0))
    // Re-count the SAME random allocation five times: when audit got
    // root zero both controls score zero in all copies, under equal policies.
    val reused=allocations.filter(p=>p.nth(0)==0 and power(2,5)>=20).size()
    reused==2 and 20*reused>allocations.size() and crossed>finalOnly and 20*crossed<=ns.length() and
      20*power(116220,20)<=power(135000,20) and power(135000,20)<20*power(116221,20)
  })

  run commissionServiceTest = assert({
    def pay(b:int):int = studyValue([
      {weight:1,rate:Map("fork"->0,"keep"->10,"later"->10)},
      {weight:19,rate:Map("fork"->b,"keep"->0,"later"->0)}],10,950-361-3,41,2)
    val unit=20*power(10,76)
    val archive=20*(1+360+575+9+116*price("keep")+116*price("later")+3*(2+3))
    val full=pay(10)
    val poor=pay(1)
    archive==40080 and 20*(116+116+6-36)==4040 and
      18363*220<=4040*1000 and 18364*220>4040*1000 and full*100==2725*unit and 1000000*poor/unit==4925000 and
      950-2-361-575-3==9 and 950-2-361-580-3==4 and
      2+1+3+3+360+580<=950 and 2+1+3+6+360+580>950 and 34-2-18-1-3-6<8
  })

  // The alternate world in this finite model is constructed from the
  // frozen pre-dispatch state and policy, without a second outcome receipt.
  type OfferKey = {root:int,id:int,chosen:str,other:str,verifier:int,epoch:int,horizon:int,tape:int}
  type OfferPath = {arm:str,selectB:bool,arrival:int,steps:int,cash:int,
                    commit:List[int],world:Rejoin::World}
  pure val offerKey = {root:8,id:0,chosen:"keep",other:"later",verifier:1,epoch:2,horizon:10,tape:1}
  pure val factualPath = {arm:"keep",selectB:true,arrival:1,steps:2,cash:5,
                           commit:[42],world:Rejoin::base}
  pure def reachesOffer(p:OfferPath,k:OfferKey):bool =
    p.selectB and p.arrival>=0 and p.steps>=0 and p.arrival+p.steps<=k.horizon and p.steps<=p.cash
  pure def offerVerdict(commit:List[int],d:Rejoin::Delta):bool =
    commit!=[42] or d.receipt!=6 or d.tokens!=[2]
  pure val offerFacts = Rejoin::allKeys.union(Set("policy reach","commit"))
  // A -1 decision at the start is a sealed verifier refusal. Other
  // committed tokens have no such monotonicity rule.
  pure def rejectedBeforeChoice(p:OfferPath,k:OfferKey):bool =
    p.arrival>=0 and p.arrival<=k.horizon and p.commit.length()>0 and p.commit.nth(0)== -1
  pure def coldOffer(p:OfferPath,k:OfferKey):bool =
    if (rejectedBeforeChoice(p,k)) false else if (reachesOffer(p,k)) offerVerdict(p.commit,Rejoin::cold(p.world,0))
    else true   // A different route can already have a verified answer.
  // 0 unknown; 1 comparator success implies chosen success; 2 forced zero.
  pure def classifyOffer(k:OfferKey,lookup:OfferKey,source:OfferPath,alt:OfferPath,presentFacts:Set[str]):int =
    if (k!=lookup or source.arm!=k.chosen or alt.arm!=k.other or source.arm==alt.arm or
        not(Set("policy reach","commit").subseteq(presentFacts))) 0
    else if (source.commit==alt.commit and rejectedBeforeChoice(source,k) and rejectedBeforeChoice(alt,k)) 2
    else if (not(rejectedBeforeChoice(source,k)) and reachesOffer(source,k) and reachesOffer(alt,k) and
      source.commit==alt.commit and Rejoin::passes(Rejoin::saved(source.world,1),Rejoin::entered(alt.world,1),1,presentFacts)) 1
    else 0
  run offerTerminalTest = assert({
    val p=factualPath
    val a={...p,arm:"later",world:Rejoin::edited}
    val kv={...a,world:{...a.world,kv:1}}
    val tool={...a,world:{...a.world,receipt:7}}
    val miss={...a,arrival:10}
    val other={...a,selectB:false}
    val cash={...a,cash:1}
    def cl(b:OfferPath):int = classifyOffer(offerKey,offerKey,p,b,offerFacts)
    cl(a)==1 and not(coldOffer(p,offerKey)) and not(coldOffer(a,offerKey)) and
      Set(kv,tool,miss,other,cash,{...a,commit:[42,7]}).forall(b=>
        cl(b)==0 and coldOffer(b,offerKey)!=coldOffer(p,offerKey)) and
      Set(kv,tool).forall(b=>b.world.shown==p.world.shown and b.commit==p.commit) and
      classifyOffer(offerKey,offerKey,p,a,offerFacts.exclude(Set("member")))==0 and
      Set({...offerKey,root:9},{...offerKey,id:1},{...offerKey,epoch:3},{...offerKey,horizon:11},
          {...offerKey,tape:2},{...offerKey,verifier:2},{...offerKey,other:"fork"}).forall(k=>
        classifyOffer(offerKey,k,p,a,offerFacts)==0) and
      classifyOffer(offerKey,offerKey,{...p,commit:[-1]},{...miss,commit:[-1]},Set("policy reach","commit"))==2 and
      not(coldOffer({...miss,commit:[-1]},offerKey)) and cl({...miss,commit:[-1]})==0 and
      Set(a,kv,tool,miss,other,cash).forall(b=>cl(b)!=1 or not(coldOffer(b,offerKey)) or coldOffer(p,offerKey))
  })

  // Only counts needed after sealing an immutable, validated offer index.
  // Inputs are unique identities from the same source root/comparator.
  pure def offerCeiling(n:int,chosen:int,veto:Set[int],aligned:Set[int]):int = {
    val m=aligned.exclude(veto).size()
    n-veto.size()-(if (m>chosen) m-chosen else 0)
  }
  run offerEnvelopeTest = assert({
    val ids=0.to(2)
    val masks=ids.powerset()
    // Enumerate all factual/comparator bits, including overlapping evidence.
    tuples(masks,masks,0.to(3)).forall(t=>{
      val v=t._1
      val e=t._2
      val s=t._3
      val possible=masks.filter(other=>other.intersect(v)==Set() and masks.exists(chosen=>
        chosen.size()==s and other.intersect(e).subseteq(chosen)))
      val mx=possible.fold(0,(n,x)=>if (x.size()>n) x.size() else n)
      mx==offerCeiling(3,s,v,e)
    }) and offerCeiling(3,2,Set(1),Set(1))==2 and
      offerCeiling(3,2,Set(),Set(0,1))==3
  })

  type OfferIndex = {root:int,source:str,target:str,receipt:CampaignScore,epoch:int,endAt:int,paid:int,available:int,
                     sealed:bool,manifest:int -> Set[int],retained:Set[int],inspected:Set[int],veto:Set[int],matches:Set[int]}
  pure val commonOfferEdges = Set(-4,-3,-2,-1)
  pure def offerManifest(privateRows:bool):int -> Set[int] =
    0.to(115).mapBy(i=>if (privateRows) commonOfferEdges.union(Set(i)) else commonOfferEdges)
  // linked denotes the unique closed receipt validated on the campaign log.
  // Its whole score and service charge stay bound to the same source root.
  pure def openOfferIndex(r:CampaignScore,manifest:int -> Set[int]):OfferIndex = {
    val src=if (r.arm==1) "keep" else "later"
    val service=r.serviceCost+2+3
    val valid=r.key==study and r.version==commissionVersion and r.linked and
      Set(1,2).contains(r.arm) and r.disposition=="direct" and r.whole>=0 and r.whole<=116 and
      r.serviceCost==116*price(src) and manifest.keys()==0.to(115)
    {root:r.id,source:src,target:if (src=="keep") "later" else "keep",receipt:r,epoch:2,endAt:10,
      paid:if (valid and service+13<=950) 13 else 0,available:950-service,sealed:false,
      manifest:manifest,retained:commonOfferEdges,inspected:Set(),veto:Set(),matches:Set()}
  }
  pure def directOfferReceipt(root:int,src:str,score:int):CampaignScore =
    {id:root,arm:if (src=="keep") 1 else 2,at:1,key:study,version:commissionVersion,
      linked:true,disposition:"direct",whole:score,serviceCost:116*price(src)}
  // Opening prepays work on four shared edges and a terminal index read.
  // Each attempted offer and new private dependency is charged, even on a miss.
  pure def inspectOffer(b:OfferIndex,k:OfferKey,lookup:OfferKey,src:OfferPath,alt:OfferPath,
                        presentFacts:Set[str]):OfferIndex = {
    if (b.sealed or b.paid==0 or k.id<0 or k.id>=116 or
        k.root!=b.root or k.chosen!=b.source or k.other!=b.target or k.epoch!=b.epoch or
        k.horizon!=b.endAt or k.tape!=1 or k.verifier!=1 or b.inspected.contains(k.id)) b
    else {
      val deps=b.manifest.get(k.id)
      val cost=3*(1+deps.exclude(b.retained).size())
      val v=classifyOffer(k,lookup,src,alt,presentFacts)
      if (b.paid+cost>b.available) b else {...b,paid:b.paid+cost,retained:b.retained.union(deps),inspected:b.inspected.union(Set(k.id)),
        matches:if (v==1) b.matches.union(Set(k.id)) else b.matches,
        veto:if (v==2) b.veto.union(Set(k.id)) else b.veto}
    }
  }
  pure def sealedUpper(b:OfferIndex,root:int,target:str,epoch:int):int =
    if (not(b.sealed) or b.paid==0 or root!=b.root or target!=b.target or epoch!=b.epoch) 116
    else offerCeiling(116,b.receipt.whole,b.veto,b.matches)
  run offerAccountingTest = assert({
    val src=factualPath
    val alt={...src,arm:"later"}
    val receipt=directOfferReceipt(8,"keep",5)
    val k=openOfferIndex(receipt,offerManifest(false))
    val sat=openOfferIndex({...receipt,id:9,arm:0,disposition:"bought",serviceCost:945},offerManifest(false))
    def attempt(b:OfferIndex,i:int):OfferIndex = {
      val key={...offerKey,id:i,root:b.root}
      val w={...Rejoin::base,receipt:if (i<5) 7 else 6}
      inspectOffer(b,key,key,{...src,world:w},{...alt,world:w},offerFacts)
    }
    val full=range(0,116).foldl(k,(b,i)=>attempt(b,i))
    val privateBook=openOfferIndex(receipt,offerManifest(true))
    val limited=range(0,116).foldl(privateBook,(b,i)=>attempt(b,i))
    val mixed=offerManifest(false).put(0,Set(707)).put(1,Set(707))
    val shared=attempt(attempt(openOfferIndex(receipt,mixed),0),1)
    val missing=inspectOffer(k,offerKey,offerKey,src,alt,Set())
    val stale=inspectOffer(k,offerKey,{...offerKey,epoch:3},src,alt,offerFacts)
    val partial=range(0,101).foldl(missing,(b,i)=>attempt(b,i))
    val done={...partial,sealed:true}
    Set({...receipt,linked:false},{...receipt,serviceCost:0},{...receipt,key:{...study,tariff:9}},
        {...receipt,version:"unpriced"}).forall(r=>openOfferIndex(r,offerManifest(false)).paid==0) and
      shared.paid==22 and shared.retained.size()==5 and attempt(sat,0)==sat and full.paid==361 and full.matches.size()==116 and limited.matches.size()==58 and
      limited.paid==361 and missing.paid==16 and stale.paid==16 and stale.matches==Set() and
      missing.matches==Set() and attempt(missing,0)==missing and done.paid==316 and done.matches.size()==100 and
      sealedUpper(partial,8,"later",2)==116 and sealedUpper(done,8,"later",2)==21 and
      sealedUpper(done,9,"later",2)==116 and sealedUpper(done,8,"keep",2)==116 and
      sealedUpper(done,8,"later",3)==116 and attempt(done,101)==done
  })

  run offerCampaignReplayTest = assert({
    // At most m receipts are inspected. The cold comparator score below
    // is an independent test oracle and never enters the evidence index.
    def replay(arm:str,obs:int,m:int):bool = {
      val other=if (arm=="keep") "later" else "keep"
      val root=if (arm=="keep") 31 else 32
      val b=openOfferIndex(directOfferReceipt(root,arm,obs),offerManifest(false))
      val xs=range(0,116).foldl({book:b,chosen:0,alt:0},(s,i)=>{
        val key={...offerKey,id:i,root:root,chosen:arm,other:other}
        val state={...Rejoin::base,receipt:if (i<obs) 7 else 6}
        val source={...factualPath,arm:arm,world:state}
        val target={...source,arm:other,selectB:i<m}
        val after=if (i>=m) s.book else inspectOffer(s.book,key,key,source,target,offerFacts)
        {book:after,chosen:s.chosen+(if (coldOffer(source,key)) 1 else 0),
          alt:s.alt+(if (coldOffer(target,key)) 1 else 0)}
      })
      xs.chosen==obs and xs.book.matches.size()==m and xs.book.paid==13+3*m and
        sealedUpper({...xs.book,sealed:true},root,other,2)==xs.alt
    }
    Set(98,100,116).forall(m=>replay("keep",5,m) and replay("later",6,m))
  })
  pure def archiveDebt(k:int,l:int):int = {
    val keep=20*(5+116+offerCeiling(116,6,Set(),range(0,l).indices())-36)
    val defer=20*(6+116+offerCeiling(116,5,Set(),range(0,k).indices())-36)
    if (keep>defer) keep else defer
  }
  run offerExpiryTest = assert({
    def uses(d:int):int = d*1000/220+1
    val budget=40080
    def cost(n:int,x:int):int = 13+3*(n+x)
    // Unique, funded offers already reserved in the same scope before expiry.
    // The uncertainty set bounds total future losses among these bookings.
    val reservations=0.to(9999)
    val excluded=0.to(269).union(Set(0,1,270,271))
    469+cost(100,0)+1<=950 and 469+cost(100,0)+2*reservations.size()+1>950 and
      archiveDebt(0,0)==4040 and uses(archiveDebt(0,0))==18364 and
      archiveDebt(100,100)==2140 and uses(archiveDebt(100,100))==9728 and
      uses(archiveDebt(116,116))==8273 and archiveDebt(116,116)==1820 and
      archiveDebt(97,116)==2200 and archiveDebt(98,98)==2180 and
      10000*220==1000*archiveDebt(116,97) and 10000*220>1000*archiveDebt(98,98) and
      budget+20*(cost(100,0)+cost(100,0))==52600 and budget+40*cost(116,0)==54520 and
      585+cost(58,58)<=950 and 585+cost(59,59)>950 and
      469+cost(78,78)==950 and 469+cost(79,79)>950 and
      archiveDebt(58,78)==archiveDebt(58,58) and uses(archiveDebt(58,78))==13546 and
      reservations.exclude(excluded).size()==9728 and
      220*reservations.exclude(excluded).size()>1000*archiveDebt(100,100) and
      220*reservations.exclude(excluded.union(Set(272))).size()<=1000*archiveDebt(100,100)
  })

  // A policy compiler supplies the minimum immutable input cap on EACH
  // possible accepting path. A missing/opaque guard contributes zero.
  // A nonempty exhaustive cover is required for this particular witness.
  type CapCover = {arm:str,version:str,key:StudyKey,stableInput:bool,complete:bool,paths:Set[List[int]]}
  pure def capExcludes(p:CapCover,budget:int):bool =
    p.version==commissionVersion and p.key==study and p.stableInput and p.complete and
      p.paths.size()>0 and p.paths.forall(path=>path.indices().exists(i=>path.nth(i)>budget))
  pure val keepCover = {arm:"keep",version:commissionVersion,key:study,stableInput:true,complete:true,paths:Set([6],[4,7])}
  pure val laterCover = {...keepCover,arm:"later",paths:Set([5])}
  // Opaque IDs model the existing session/clause/write identities. The
  // campaign-to-plan/offer join lives in the original enrollment manifest.
  type PaidCutRow = {plan:int,clause:int,revision:int,budget:int,write:int}
  type PaidWriteRow = {session:int,request:int,write:int,tool:str,argClause:int,argCap:int,at:int}
  type PaidSnapshot = {key:StudyKey,version:str,source:int,revision:int,
    plan:int,offerClauses:int -> int,clauseRows:int -> PaidCutRow,writes:int -> PaidWriteRow,
    local:bool,enrolled:bool,closedAt:int}
  pure val paidPlan = {key:study,version:commissionVersion,randomized:true,representative:true,until:100,live:201,
    orders:0.to(19).mapBy(i=>if (i%2==0) [0,1,2] else [2,0,1])}
  pure def originalCampaign(b:int,arm:int):CampaignScore = {
    val slot=0.to(2).filter(i=>paidPlan.orders.get(b).nth(i)==arm).getOnlyElement()
    syntheticCampaign({...blankCommission(paidPlan),n:b},slot)
  }
  pure val scanSlots=[1,2,4,5]
  pure def paidSnapshotFor(b:int,capFor:(int)=>int):PaidSnapshot = {
    val root=originalCampaign(b,0).id
    val plan=500+root
    val idx=0.to(115).mapBy(i=>1000+i)
    val rows=idx.keys().map(i=>idx.get(i)).mapBy(c=>
      {plan:plan,clause:c,revision:1,budget:capFor(c-1000),
       write:100000+200*root+c})
    val journal=rows.keys().map(c=>rows.get(c).write).mapBy(w=>{
      val c=w-100000-200*root
      {session:plan,request:c,write:w,tool:"record-budget-authorization",argClause:c,argCap:rows.get(c).budget,at:2*b+1}
    })
    {key:study,version:commissionVersion,source:root,revision:1,plan:plan,offerClauses:idx,
     clauseRows:rows,writes:journal,local:true,enrolled:true,closedAt:2*b+2}
  }
  pure def paidSnapshot(b:int):PaidSnapshot = paidSnapshotFor(b,i=>
    if (scanSlots.indices().exists(j=>(j<3 or b==19) and scanSlots.nth(j)==i)) 3 else 9)
  type PaidBook = {block:int,snap:PaidSnapshot,keep:CapCover,later:CapCover,reader:int,
    baseCost:int,fees:int,held:int,opened:bool,sealed:bool,k:Set[int],l:Set[int]}
  pure def openPaid(b:int,a:PaidSnapshot,k:CapCover,l:CapCover,readerArm:int):PaidBook = {
    val src=originalCampaign(b,0)
    val reader=originalCampaign(b,readerArm)
    val used=reader.serviceCost+2+3+(if (readerArm==0) 0 else 1+3*(4+116))
    val held=if (b==19) 3*20+1 else 0
    val open=used+6+held<=950 and readerArm==2
    {block:b,snap:a,keep:k,later:l,reader:reader.id,baseCost:used,fees:if (open) 6 else 0,
     held:held,opened:open and a.source==src.id and a.key==study and a.version==commissionVersion and
       a.enrolled and a.local and a.plan==500+src.id and a.revision==1 and a.closedAt==2*b+2 and a.closedAt<=paidPlan.until and
       k.arm=="keep" and l.arm=="later",sealed:false,k:Set(),l:Set()}
  }
  pure def paidBindings(s:PaidSnapshot,i:int):bool = {
    val c=s.offerClauses.get(i)
    // Pre-enrolled injective addressing in this fixture needs no scan.
    if (not(s.clauseRows.keys().contains(c))) false else {
      val x=s.clauseRows.get(c)
      if (not(s.writes.keys().contains(x.write))) false else {
        val w=s.writes.get(x.write)
        c==1000+i and
          x.plan==s.plan and x.clause==c and x.revision==s.revision and x.budget>=1 and
          w.write==x.write and w.session==s.plan and w.request==c and w.argClause==c and
          w.tool=="record-budget-authorization" and w.argCap==x.budget and w.at==s.closedAt-1
      }
    }
  }
  pure def inspectPaidAt(b:PaidBook,i:int,limit:int):PaidBook = {
    if (not(b.opened) or b.sealed or b.baseCost+b.held+b.fees+6>limit) b else {
      val billed={...b,fees:b.fees+6}
      if (i<0 or i>=116 or not(b.snap.offerClauses.keys().contains(i)) or not(paidBindings(b.snap,i))) billed else {
        val cap=b.snap.clauseRows.get(b.snap.offerClauses.get(i)).budget
        {...billed,k:if (capExcludes(b.keep,cap)) b.k.union(Set(i)) else b.k,
          l:if (capExcludes(b.later,cap)) b.l.union(Set(i)) else b.l}
      }
    }
  }
  pure def inspectPaid(b:PaidBook,i:int):PaidBook = inspectPaidAt(b,i,950)
  pure def finishPaid(b:PaidBook):PaidBook = if (b.opened) {...b,sealed:true} else b
  pure def readPaidBlock(i:int,k:CapCover,l:CapCover,shortLast:bool):PaidBook = {
    val start=openPaid(i,paidSnapshot(i),k,l,2)
    val ids=if (i==19 and not(shortLast)) scanSlots else [1,2,4]
    finishPaid(ids.foldl(start,inspectPaid))
  }
  // Final reducer reads all twenty seals, deduplicates the enrolled source
  // and checks its binding on the last L ledger. No score is a new trial.
  pure def closePaidArchive(bs:List[PaidBook]):{qualified:bool,k:int,l:int,charged:int} = {
    val cost=3*20+1
    if (bs.length()!=20) {qualified:false,k:0,l:0,charged:0} else {
      val last=bs.nth(19)
      if (last.reader!=originalCampaign(19,2).id or last.baseCost+last.fees+cost>950)
        {qualified:false,k:0,l:0,charged:0} else {
        val ok=bs.indices().forall(i=>{
          val b=bs.nth(i)
          b.sealed and b.block==i and b.snap.source==originalCampaign(i,0).id and
            b.reader==originalCampaign(i,2).id and b.snap.version==commissionVersion and
            b.snap.key==study and b.keep==keepCover and b.later==laterCover and b.baseCost+b.fees+b.held<=950
        })
        // Root IDs are distinct by enrollment; each root already has offer sets.
        {qualified:ok,k:if (ok) bs.foldl(0,(n,b)=>n+b.k.size()) else 0,
          l:if (ok) bs.foldl(0,(n,b)=>n+b.l.size()) else 0,charged:cost}
      }
    }
  }
  run prepaidIndistinguishableTest = assert({
    // Same exact factual bits, checkpoints, write identities, bands, and
    // paid actions. Only whether the unchosen policy bypasses the guard changes.
    val snap=paidSnapshot(0)
    val hidden=Set(false,true)
    def chosen(i:int):bool = i<75 and assigned(i)=="fork"
    def alternate(s:PaidSnapshot,i:int,bypass:bool):bool =
      bypass or s.clauseRows.get(s.offerClauses.get(i)).budget>=4
    val hist=history(Map("fork"->25,"keep"->0,"later"->0),950)
    val weak={...keepCover,paths:Set([],[4])}
    val looked=inspectPaid(openPaid(0,snap,weak,{...weak,arm:"later"},2),1)
    scoreVisits(hist,586,41,2,arms.mapBy(_=>0)).paid==584 and
      hist.spent==575 and hist.terminal==slots and band(hist,"keep")=="low" and band(hist,"later")=="low" and
      0.to(115).filter(chosen).size()==25 and looked.k==Set() and looked.l==Set() and
      hidden.forall(b=>coldOffer({...factualPath,selectB:not(b)},offerKey)==b) and
      not(alternate(snap,1,false)) and 0.to(115).forall(i=>alternate(snap,i,true)) and
      scanSlots.indices().forall(j=>not(chosen(scanSlots.nth(j))))
  })
  run prepaidCustodyTest = assert({
    val s=paidSnapshot(0)
    val b=openPaid(0,s,keepCover,laterCover,2)
    val a=inspectPaid(b,1)
    val dup=inspectPaid(a,1)
    val c=s.offerClauses.get(1)
    val x=s.clauseRows.get(c)
    val w=s.writes.get(x.write)
    def stale(t:PaidSnapshot):PaidBook = inspectPaid(openPaid(0,t,keepCover,laterCover,2),1)
    val malformed=Set({...s,clauseRows:s.clauseRows.put(c,{...x,revision:2})},
      {...s,offerClauses:s.offerClauses.put(1,s.offerClauses.get(9))}, {...s,writes:Map()},
      {...s,writes:s.writes.put(x.write,{...w,tool:"other"})},
      {...s,writes:s.writes.put(x.write,{...w,argCap:99})},
      {...s,writes:s.writes.put(x.write,{...w,request:c+1})},
      {...s,writes:s.writes.put(x.write,{...w,session:s.plan+1})},
      {...s,writes:s.writes.put(x.write,{...w,at:0})},
      {...s,writes:s.writes.put(x.write,{...w,at:3})})
    val onlyLater=inspectPaid(openPaid(0,s,{...keepCover,paths:Set([],[4])},laterCover,2),1)
    dup.fees==18 and a.k==Set(1) and dup.k==Set(1) and dup.l==Set(1) and
      inspectPaid(finishPaid(a),2)==finishPaid(a) and onlyLater.k==Set() and onlyLater.l==Set(1) and
      malformed.forall(t=>stale(t).k==Set() and stale(t).l==Set() and stale(t).fees==12) and
      Set({...s,local:false},{...s,enrolled:false},{...s,source:s.source+1},{...s,key:{...study,batch:99}}).forall(t=>
        not(stale(t).opened) and stale(t).fees==6) and
      Set({...keepCover,complete:false},{...keepCover,stableInput:false},{...keepCover,version:"new"},
          {...keepCover,key:{...study,verifier:99}},{...keepCover,paths:Set()}).forall(p=>not(capExcludes(p,3))) and
      a.baseCost==830 and not(openPaid(0,s,keepCover,laterCover,0).opened) and
      not(openPaid(0,s,keepCover,laterCover,1).opened)
  })
  // Both worlds have the same registered bypass-capable direct policies and
  // identical original S observations. Only their unobserved path choices
  // differ. Enumerate all offers on every S root, including the 41 later offers.
  run prepaidArchiveWorldsTest = assert({
    def totals(b:int):(int,int,int,bool) = {
      val s=paidSnapshot(b)
      val ids=s.offerClauses.keys()
      val counts=Map("fork"->25,"keep"->0,"later"->0)
      // Whole-policy dispatch can consult unobserved state. The S trial
      // receipts and the rest of its factual score are fixed in every world.
      def succeeds(i:int,bypass:bool):bool =
        bypass or s.clauseRows.get(s.offerClauses.get(i)).budget>=4
      val bypassWorld=ids.filter(i=>succeeds(i,true))
      val guardWorld=ids.filter(i=>succeeds(i,false))
      val chosenHits=0.to(74).filter(i=>assigned(i)=="fork")
      (bypassWorld.size(),guardWorld.size(),chosenHits.size(),
       ids.exclude(guardWorld).intersect(chosenHits)==Set() and slots.forall(i=>resultFor(i,counts).hit==chosenHits.contains(i)) and
        chosenHits.size()==originalCampaign(b,0).whole and originalCampaign(b,1).whole==5 and originalCampaign(b,2).whole==6)
    }
    val votes=range(0,20).foldl((0,0,0,true),(v,b)=>{
      val t=totals(b)
      (v._1+t._1,v._2+t._2,v._3+t._3,v._4 and t._4)
    })
    votes==(2320,2259,500,true)
  })
  run prepaidRepaymentTest = assert({
    val bs=range(0,20).foldl([],(acc,i)=>acc.append(readPaidBlock(i,keepCover,laterCover,false)))
    val last=bs.nth(19)
    val seal=closePaidArchive(bs)
    // Cold oracle for the two original covers, independent of lookups and
    // deduplication: K accepts iff cap>=6 or (cap>=4 and cap>=7), L iff cap>=5.
    val sound=bs.indices().forall(i=>{
      val b=bs.nth(i)
      def cap(j:int):int = b.snap.clauseRows.get(b.snap.offerClauses.get(j)).budget
      b.k.forall(j=>not(cap(j)>=6 or (cap(j)>=4 and cap(j)>=7))) and b.l.forall(j=>cap(j)<5)
    })
    val weak={...laterCover,paths:Set([],[5])}
    // In a fixed registered L verifier, changing just one immutable cap
    // from 3 to 5 denies that column credit. Keep still has its own floor.
    val a=paidSnapshot(19)
    val c=a.offerClauses.get(5)
    val x=a.clauseRows.get(c)
    val w=a.writes.get(x.write)
    val changed={...a,clauseRows:a.clauseRows.put(c,{...x,budget:5}),writes:a.writes.put(x.write,{...w,argCap:5})}
    val border=finishPaid(scanSlots.foldl(openPaid(19,changed,keepCover,laterCover,2),inspectPaid))
    val paired=closePaidArchive(bs.replaceAt(19,border))
    def repays(k:int,l:int):bool = 220*8000>1000*(1820-(if (k<l) k else l))
    val insufficient=finishPaid(scanSlots.foldl(openPaid(19,a,keepCover,weak,2),inspectPaid))
    val repeated=closePaidArchive(bs.replaceAt(0,bs.nth(1)))
    val substituted=closePaidArchive(bs.replaceAt(19,insufficient))
    val charged=bs.foldl(54520,(n,b)=>n+b.fees)+seal.charged
    sound and seal.qualified and seal.k==61 and seal.l==61 and repays(seal.k,seal.l) and
      paired.k==61 and paired.l==60 and not(repays(paired.k,paired.l)) and
      insufficient.l.size()==0 and not(substituted.qualified) and not(repeated.qualified) and repeated.charged==61 and
      charged==55067 and last.baseCost+last.fees+seal.charged==921 and
      bs.nth(0).baseCost+bs.nth(0).fees==854 and 20*(950+946+830)==54520 and
      7995*220<=1759*1000 and 7996*220>1759*1000 and not(repays(0,0))
  })

  // Prospective replacement tariff in hundredths. The old chosen projection
  // remains observable after every admission. Only settlement receives events.
  // 'snap' is the immutable data version attached to these events in the fixture.
  type SettlementIndex = {snap:PaidSnapshot,h:History,entries:List[int],attempts:int,ticks:int,ok:bool,closed:bool}
  pure def beginIndex(s:PaidSnapshot):SettlementIndex =
    {snap:s,h:emptyLog,entries:[],attempts:0,ticks:100,ok:s.enrolled and s.key==study,closed:false}
  pure def postSettlement(x:SettlementIndex,r:TrialResult):SettlementIndex = {
    if (x.closed or x.attempts>=75) x else {
      val i=r.slot
      // issue/receive is the original chosen-history projection, including
      // duplicate disposition. Its old spent field is a reference tariff.
      val issued=issueTrial(x.h,i,950)
      val h=receive(issued,r,950)
      val fresh=not(x.h.terminal.contains(i)) and h.terminal.contains(i)
      val bound=fresh and x.snap.offerClauses.keys().contains(i) and paidBindings(x.snap,i)
      val admit=bound and x.snap.clauseRows.get(x.snap.offerClauses.get(i)).budget<6
      {...x,h:h,entries:if (admit) x.entries.append(i) else x.entries,attempts:x.attempts+1,
        ticks:x.ticks+60+12+12+12,ok:x.ok and bound}
    }
  }
  pure def endIndex(x:SettlementIndex):SettlementIndex =
    if (x.closed) x else {...x,closed:true,ticks:x.ticks+200,ok:x.ok and x.h.terminal==slots and x.attempts==75}
  pure val indexCounts=Map("fork"->25,"keep"->0,"later"->0)
  pure def settleStream(s:PaidSnapshot,order:List[int]):SettlementIndex =
    endIndex(order.foldl(beginIndex(s),(x,i)=>postSettlement(x,resultFor(i,indexCounts))))

  // Permuted raw caps belong to the environment. Readers get the sealed
  // posting, never the permutation, the desired count or a candidate list.
  pure def unknownSnapshot(b:int,seed:int,border:bool):PaidSnapshot = paidSnapshotFor(b,i=>{
    val n=if (b==0) 0 else if (b<=3 or b==19) 4 else 3
    val rank=(17*(2*((i-21)/3)+i%3-1)+11*b+seed)%36
    if (i>=21 and i<75 and i%3!=0 and rank<n) (if (border and b==19 and rank==0) 5 else 3) else 9
  })
  pure def readPosting(b:int,x:SettlementIndex):PaidBook = {
    val start=openPaid(b,x.snap,keepCover,laterCover,2)
    // One directory lookup and one termination/cutoff check, including empty.
    val usable=start.opened and x.closed and x.ok and x.ticks<=7500
    val book={...start,fees:start.fees+2,opened:usable}
    // Sealed vector length is in the directory. Access only paid positions.
    val limit=(950-book.baseCost-book.held-book.fees)/7
    val n=if (not(usable)) 0 else if (x.entries.length()<limit) x.entries.length() else limit
    val reviewed=range(0,n).foldl(book,(v,j)=>{
      val i=x.entries.nth(j)
      if (not(x.h.terminal.contains(i))) {...v,fees:v.fees+7}
      else inspectPaid({...v,fees:v.fees+1},i)
    })
    finishPaid(reviewed)
  }
  run settlementIndexCustodyTest = assert({
    val raw=unknownSnapshot(2,37,false)
    val order=range(0,75)
    val reverse=order.foldl([],(xs,i)=>xs.append(74-i))
    val clean=settleStream(raw,order)
    val backwards=settleStream(raw,reverse)
    val twice=settleStream(raw,order.replaceAt(74,42))
    val missing=settleStream(raw,range(0,74))
    val c=raw.offerClauses.get(42)
    val w=raw.clauseRows.get(c).write
    val badRaw={...raw,writes:raw.writes.put(w,{...raw.writes.get(w),request:c+1})}
    val bad=settleStream(badRaw,order)
    val oracle=slots.filter(i=>raw.clauseRows.get(raw.offerClauses.get(i)).budget<6)
    val prefix=order.foldl({x:beginIndex(raw),original:emptyLog,equal:true},(p,i)=>{
      val r=resultFor(i,indexCounts)
      val x=postSettlement(p.x,r)
      val orig=receive(issueTrial(p.original,i,950),r,950)
      {x:x,original:orig,equal:p.equal and x.h==orig and x.ticks+96*(75-x.attempts)+200==7500}
    })
    val unindexed=settleStream(paidSnapshotFor(2,i=>if (i>=75) 3 else 9),order)
    val endpoints=readPosting(2,settleStream(paidSnapshotFor(2,i=>if (i==0 or i==74) 3 else 9),reverse))
    val moved=settleStream(unknownSnapshot(2,22,false),order)
    val first=readPosting(2,clean)
    // A duplicate cursor delivery and an out-of-panel locator both cost a visit.
    val redelivered=readPosting(2,{...clean,entries:clean.entries.append(clean.entries.nth(0)).append(76)})
    prefix.equal and clean.h==history(indexCounts,950) and clean.h.spent==575 and clean.ticks==7500 and
      clean.ok and backwards.ok and clean.entries.length()==oracle.size() and
      clean.entries.indices().map(j=>clean.entries.nth(j))==oracle and
      backwards.entries.indices().map(j=>backwards.entries.nth(j))==oracle and clean.h==backwards.h and
      clean.h==moved.h and clean.entries!=moved.entries and
      redelivered.k==first.k and redelivered.l==first.l and redelivered.fees==first.fees+14 and
      not(twice.ok) and twice.ticks==7500 and not(missing.ok) and not(bad.ok) and
      readPosting(2,twice).k==Set() and readPosting(2,bad).fees==8 and
      not(readPosting(1,clean).opened) and endIndex(clean)==clean and
      postSettlement(clean,resultFor(42,indexCounts))==clean and unindexed.ok and unindexed.entries==[] and
      readPosting(2,unindexed).fees==8 and endpoints.k==Set(0,74) and endpoints.l==Set(0,74) and
      87500+clean.ticks==95000 and 875+1+75*3+1+1==1103
  })
  run settlementBlindSearchTest = assert({
    // Late panel positions all lie outside a maximal blind prefix scan.
    // They still change each original direct verifier's terminal verdict.
    val blocks=range(0,20)
    val books=blocks.foldl([],(acc,b)=>{
      val raw=unknownSnapshot(b,37,false)
      val start=openPaid(b,raw,keepCover,laterCover,2)
      val probes=range(0,if (b==19) 8 else 19)
      acc.append(finishPaid(probes.foldl(start,inspectPaid)))
    })
    val seal=closePaidArchive(books)
    // Rerun discovery on the identical source snapshots with only the
    // prospectively paid posting available to the new readers.
    val withIndex=closePaidArchive(blocks.foldl([],(acc,b)=>
      acc.append(readPosting(b,settleStream(books.nth(b).snap,range(0,75))))))
    val hidden=books.foldl(0,(n,b)=>n+slots.filter(i=>{
      val cap=b.snap.clauseRows.get(b.snap.offerClauses.get(i)).budget
      capExcludes(keepCover,cap) and capExcludes(laterCover,cap)
    }).size())
    seal.qualified and seal.k==0 and seal.l==0 and hidden==61 and withIndex.qualified and withIndex.k==61 and withIndex.l==61 and
      19*19+8==369 and books.nth(0).baseCost+books.nth(0).fees==950 and
      books.nth(19).baseCost+books.nth(19).fees+seal.charged==945 and
      books.foldl(54520,(n,b)=>n+b.fees)+seal.charged==56915
  })
  run settlementIndexedRepaymentTest = assert({
    def books(seed:int,border:bool):List[PaidBook] = range(0,20).foldl([],(acc,b)=>
      acc.append(readPosting(b,settleStream(unknownSnapshot(b,seed,border),range(0,75)))))
    val good=books(37,false)
    val seal=closePaidArchive(good)
    val mixed=closePaidArchive(books(11,true))
    val last=good.nth(19)
    val empty=good.nth(0)
    // A single overloaded reader cannot borrow the nineteen other caps.
    val dense=readPosting(1,settleStream(paidSnapshotFor(1,i=>if (i<61) 3 else 9),range(0,75)))
    val cold=good.indices().forall(b=>{
      val book=good.nth(b)
      def cap(i:int):int = book.snap.clauseRows.get(book.snap.offerClauses.get(i)).budget
      book.k==slots.filter(i=>cap(i)<6) and book.l==slots.filter(i=>cap(i)<5) and
        book.baseCost+book.held+book.fees<=950
    })
    cold and seal.qualified and seal.k==61 and seal.l==61 and mixed.qualified and mixed.k==61 and mixed.l==60 and
      empty.k==Set() and empty.baseCost+empty.fees==838 and last.baseCost+last.fees+seal.charged==927 and
      good.foldl(54520,(n,b)=>n+b.fees)+seal.charged==55168 and dense.k.size()==16 and dense.fees+830==950 and
      8000*220>1000*(1820-seal.l) and 8000*220==1000*(1820-mixed.l) and 8000*220<1000*1820
  })

  // Exact effect and lifetime of a completed operation. The old unit price
  // is indivisible. Reusing a result never refunds the price of that unit.
  type SummaryWork = {root:int,epoch:int,slot:int,effect:str,through:int}
  pure def work(root:int,i:int,e:str,t:int):SummaryWork = {root:root,epoch:1,slot:i,effect:e,through:t}
  pure def fulfilled(t:SummaryWork,receipts:Set[SummaryWork]):bool =
    receipts.exists(r=>r.through>=t.through and {...r,through:t.through}==t)
  pure def uncovered(needs:Set[SummaryWork],paid:Set[SummaryWork]):Set[SummaryWork] =
    needs.filter(n=>not(fulfilled(n,paid)))
  pure val summaryReadAt=40
  pure val oldChosen=history(indexCounts,950)
  pure def oldEffects(root:int):Set[SummaryWork] = slots.fold(Set(),(rs,i)=>
    rs.union(Set(work(root,i,"chosen freshness",1),work(root,i,"terminal mark",1),work(root,i,"capped chosen tally",1))))
  pure def archiveNeeds(root:int):Set[SummaryWork] =
    Set("scoped original words","committed word authority","closed panel binding","local access through expiry")
      .map(e=>work(root,-1,e,summaryReadAt))
  run summaryPaidOperationsTest = assert({
    val paid=oldEffects(1)
    val fresh=slots.map(i=>work(1,i,"chosen freshness",1))
    val residual=slots.fold(Set(work(1,-1,"create index",1),work(1,-1,"seal derived counts",40),
      work(1,-1,"retain derived view",40)),(a,i)=>a.union(Set(work(1,i,"join authorization",1),work(1,i,"update counts",1))))
    val wanted=archiveNeeds(1)
    val pinned=paid.union(wanted)
    uncovered(fresh.union(fresh),paid)==Set() and uncovered(residual.union(fresh),paid)==residual and
      residual.size()==153 and 875+75+residual.size()==1103 and oldChosen.spent==575 and
      uncovered(wanted,paid)==wanted and uncovered(wanted,pinned)==Set() and
      not(fulfilled(work(1,0,"terminal mark",40),paid)) and not(fulfilled(work(2,0,"chosen freshness",1),paid)) and
      not(fulfilled({...work(1,0,"chosen freshness",1),epoch:2},paid)) and
      not(fulfilled(work(1,0,"continue failure",1),paid)) and 875+75+1>950
  })

  // Native four-bit authorized inputs as four 64-bit planes. A bounded set
  // of lanes is the Quint semantics of one word. Lean checks the word logic.
  type CapWords = {b0:Set[int],b1:Set[int],b2:Set[int],b3:Set[int]}
  type WordAuth = {root:int,block:int,revision:int,write:int,tool:str,words:CapWords}
  type SummaryOwner = {root:int,key:StudyKey,version:str,revision:int,layout:str,
    keep:CapCover,later:CapCover,pins:Set[SummaryWork],receipts:List[WordAuth],terminal:List[Set[int]],closedAt:int}
  type SummaryView = {root:int,revision:int,blocks:List[WordAuth]}
  type SummaryBook = {b:int,root:int,reader:int,ok:bool,k:int,l:int,fees:int,srcCost:int}
  pure def lanes(w:int):Set[int] = if (w==0) 0.to(63) else 0.to(10)
  pure def nativeWords(w:int,caps:(int)=>int):CapWords = {
    def plane(bit:int):Set[int] = 0.to(63).filter(j=>(caps(64*w+j)/(2^bit))%2==1)
    {b0:plane(0),b1:plane(1),b2:plane(2),b3:plane(3)}
  }
  // Environment-owned original source of truth. This fixture constructor is
  // outside the reader; converting scalar rows on S would be new work.
  pure def originalWords(b:int,caps:(int)=>int):SummaryOwner = {
    val root=originalCampaign(b,0).id
    val receipts=range(0,2).foldl([],(rs,w)=>rs.append({root:root,block:w,revision:1,write:2*root+w,
      tool:"immutable-cap-word",words:nativeWords(w,caps)}))
    val terminal=range(0,2).foldl([],(ts,w)=>ts.append(0.to(63).filter(j=>oldChosen.terminal.contains(64*w+j))))
    // The test environment cannot silently truncate a wider source into U4.
    val layout=if (slots.forall(i=>0<caps(i) and caps(i)<16)) "original-u4-no-overrides" else "incompatible-source"
    {root:root,key:study,version:commissionVersion,revision:1,layout:layout,keep:keepCover,
      later:laterCover,pins:archiveNeeds(root),receipts:receipts,terminal:terminal,closedAt:2*b+2}
  }
  pure def originalView(a:SummaryOwner):SummaryView = {root:a.root,revision:a.revision,blocks:a.receipts}
  pure def verdictCounts(z:CapWords,valid:Set[int]):(int,int) = {
    val k=valid.exclude(z.b3.union(z.b2.intersect(z.b1)))
    (k.size(),k.exclude(z.b2.intersect(z.b0)).size())
  }
  pure val wordReviewFee=4+1+4+1+4+11
  pure def checkSummary(b:int,a:SummaryOwner,v:SummaryView):SummaryBook = {
    val src=originalCampaign(b,0).id
    val reader=originalCampaign(b,2).id
    // Missing pins cannot be retrospectively purchased. No debit to S.
    val base={b:b,root:src,reader:reader,ok:false,k:0,l:0,fees:9,srcCost:950}
    val ready=a.root==src and v.root==src and a.key==study and a.version==commissionVersion and a.revision==1 and
      a.keep==keepCover and a.later==laterCover and a.layout=="original-u4-no-overrides" and
      a.closedAt==2*b+2 and a.closedAt<=summaryReadAt and summaryReadAt<paidPlan.until and v.revision==a.revision and
      uncovered(archiveNeeds(src),a.pins)==Set() and a.terminal==[lanes(0),lanes(1)] and
      a.receipts.length()==2 and v.blocks.length()==2
    if (not(ready)) base else {
      val checked=range(0,2).foldl({...base,ok:true},(book,w)=>{
        val target=a.receipts.nth(w)
        val got=v.blocks.nth(w)
        val ok=target.root==src and target.block==w and target.revision==a.revision and target.write==2*src+w and
          target.tool=="immutable-cap-word" and got==target
        val n=verdictCounts(got.words,lanes(w))
        {...book,ok:book.ok and ok,k:book.k+n._1,l:book.l+n._2,fees:book.fees+wordReviewFee}
      })
      if (checked.ok) checked else {...checked,k:0,l:0}
    }
  }
  pure def closeSummaries(books:List[SummaryBook]):(bool,int,int,int) = {
    if (books.length()!=20) (false,0,0,0) else {
      val valid=books.indices().forall(i=>{
        val b=books.nth(i)
        b.ok and b.b==i and b.root==originalCampaign(i,0).id and b.reader==originalCampaign(i,2).id and
          b.srcCost<=950 and 946<=950 and 830+b.fees+(if (i==19) 61 else 0)<=950
      })
      if (valid) (true,books.foldl(0,(n,b)=>n+b.k),books.foldl(0,(n,b)=>n+b.l),61) else (false,0,0,61)
    }
  }
  // A permutation scatters the 61 low caps across both words of one root.
  pure def denseCap(i:int,active:bool,border:bool):int = {
    val rank=(17*i+23)%75
    if (i>=75) 0 else if (active and rank<61) (if (border and rank==0) 5 else 3) else 9
  }
  run summaryConcentratedTest = assert({
    def books(where:int,border:bool):List[SummaryBook] = range(0,20).foldl([],(rs,b)=>{
      val a=originalWords(b,i=>denseCap(i,b==where,border))
      rs.append(checkSummary(b,a,originalView(a)))
    })
    val dense=books(19,false)
    val pair=closeSummaries(dense)
    val mixed=closeSummaries(books(19,true))
    val earlier=closeSummaries(books(2,false))
    val empty=closeSummaries(books(-1,false))
    val oracle=dense.indices().forall(i=>{
      val b=dense.nth(i)
      b.k==slots.filter(j=>denseCap(j,i==19,false)<6).size() and b.l==slots.filter(j=>denseCap(j,i==19,false)<5).size()
    })
    oracle and pair==(true,61,61,61) and earlier==pair and mixed==(true,61,60,61) and empty==(true,0,0,61) and
      dense.foldl(54520,(n,b)=>n+b.fees)+pair._4==55761 and 830+dense.nth(19).fees+61==950 and
      220*8000>1000*(1820-pair._3) and 220*8000==1000*(1820-mixed._3) and
      closeSummaries(dense.replaceAt(0,dense.nth(19)))==(false,0,0,61)
  })
  run summarySubstitutionTest = assert({
    val a=originalWords(19,i=>denseCap(i,true,false))
    val v=originalView(a)
    val other=originalWords(19,i=>denseCap(i,false,false))
    val r=v.blocks.nth(1)
    val flipped=if (r.words.b3.contains(0)) r.words.b3.exclude(Set(0)) else r.words.b3.union(Set(0))
    val bit={...r,words:{...r.words,b3:flipped}}
    def check(o:SummaryOwner,s:SummaryView):SummaryBook = checkSummary(19,o,s)
    val forged=check(other,v)
    val tampered=check(a,{...v,blocks:v.blocks.replaceAt(1,bit)})
    val repeats=check(a,{...v,blocks:v.blocks.replaceAt(1,v.blocks.nth(0))})
    val short=check(a,{...v,blocks:[]})
    val gap={...a,pins:a.pins.exclude(Set(work(a.root,-1,"local access through expiry",40)))}
    val expired={...gap,pins:gap.pins.union(Set(work(a.root,-1,"local access through expiry",39)))}
    val weak={...laterCover,paths:Set([],[5])}
    val scalar={...a,layout:"per-clause-receipts"}
    val wide=originalWords(19,i=>if (i==0) 19 else denseCap(i,true,false))
    val pivot=slots.filter(i=>denseCap(i,true,false)!=denseCap(i,true,true))
    val shortTrace=0.to(15).forall(i=>denseCap(i,true,false)==denseCap(i,true,true))
    val cases=Set(expired,scalar,wide,{...a,terminal:[lanes(0),lanes(1).exclude(Set(5))]},
      {...a,later:weak},{...a,revision:2},{...a,key:{...study,verifier:9}})
    pivot==Set(56) and shortTrace and cases.forall(o=>not(check(o,v).ok) and check(o,v).fees==9) and
      not(forged.ok) and forged.fees==59 and forged.k==0 and forged.l==0 and not(repeats.ok) and
      not(tampered.ok) and short.fees==9 and not(short.ok) and
      check(a,v).k==61 and check(other,originalView(other)).k==0 and a.terminal==other.terminal and
      830+8+7*16==950 and 830+8+7*7+61<=950 and 830+8+7*8+61>950
  })

  // Public revisions contain an embedded copy of the scalar write. Closing
  // the plan removes the revision/cut; the separate write journal can survive.
  type ScalarLink = {root:int,reader:int,slot:int,revision:int,scope:StudyKey,through:int,cut:PaidCutRow}
  type HeldScalar = {link:ScalarLink,receipt:PaidWriteRow}
  type ScalarPair = {cut:PaidCutRow,receipt:PaidWriteRow}
  type ScalarOwner = {block:int,snap:PaidSnapshot,planOpen:bool,journalOpen:bool,
    sourceSpent:int,rows:int -> ScalarPair,journal:int -> PaidWriteRow,links:int -> ScalarLink,copies:int -> HeldScalar}
  pure def scalarOwner(b:int,s:PaidSnapshot):ScalarOwner = {
    val cuts=s.offerClauses.keys().filter(i=>s.clauseRows.keys().contains(s.offerClauses.get(i)))
    def cut(i:int):PaidCutRow = s.clauseRows.get(s.offerClauses.get(i))
    val rows=cuts.filter(i=>s.writes.keys().contains(cut(i).write)).mapBy(i=>
      {cut:cut(i),receipt:s.writes.get(cut(i).write)})
    {block:b,snap:{...s,clauseRows:Map(),writes:Map()},planOpen:true,journalOpen:true,
      sourceSpent:950,rows:rows,journal:s.writes,links:Map(),copies:Map()}
  }
  pure def scalarEvent(o:ScalarOwner,event:str):ScalarOwner =
    if (event=="close" or event=="owner unavailable") {...o,planOpen:false,rows:Map()}
    else if (event=="clear writes") {...o,journalOpen:false,journal:Map()}
    else if (event=="restart") {...o,planOpen:false,journalOpen:false,rows:Map(),journal:Map()}
    else o // disconnect, quote revision and facts-only reset preserve both records
  pure def retainScalar(o:ScalarOwner,i:int,reader:int,through:int,fee:int,limit:int):ScalarOwner = {
    if (fee<=0 or o.sourceSpent+fee>limit) o else {
      val paid={...o,sourceSpent:o.sourceSpent+fee}
      if (not(o.planOpen) or not(slots.contains(i)) or not(o.rows.keys().contains(i)) or through<o.snap.closedAt) paid else {
        val row=o.rows.get(i)
        val link={root:o.snap.source,reader:reader,slot:i,revision:o.snap.revision,scope:o.snap.key,through:through,cut:row.cut}
        {...paid,copies:paid.copies.put(i,{link:link,receipt:row.receipt})}
      }
    }
  }
  // An opportunistic final-time read may succeed without a prospective
  // lease. The reader still needs the original enrollment and policy covers.
  // The plan and journal maps have independent lifetimes. The enrollment
  // header carries no scalar payload after the last live copy disappears.
  pure def scalarVisit(o:ScalarOwner,b:PaidBook,i:int,limit:int):PaidBook = {
    if (not(b.opened) or b.sealed or b.baseCost+b.held+b.fees+6>limit) b else {
      val miss={...b,fees:b.fees+6}
      def usePair(row:ScalarPair):PaidBook = {
        val local={...b.snap,clauseRows:Map(row.cut.clause -> row.cut),writes:Map(row.receipt.write -> row.receipt)}
        val result=inspectPaidAt({...b,snap:local},i,limit)
        {...result,snap:b.snap}
      }
      def matches(p:ScalarLink):bool = p.root==b.snap.source and p.reader==b.reader and p.scope==b.snap.key and
        p.slot==i and p.through>=summaryReadAt and p.revision==b.snap.revision
      if (b.block!=o.block or b.snap.source!=o.snap.source or not(slots.contains(i))) miss
      else if (o.planOpen and o.rows.keys().contains(i)) usePair(o.rows.get(i))
      else if (o.copies.keys().contains(i) and matches(o.copies.get(i).link)) {
        val p=o.copies.get(i)
        usePair({cut:p.link.cut,receipt:p.receipt})
      } else if (o.journalOpen and o.links.keys().contains(i) and matches(o.links.get(i))) {
        val cut=o.links.get(i).cut
        if (o.journal.keys().contains(cut.write)) usePair({cut:cut,receipt:o.journal.get(cut.write)}) else miss
      } else miss
    }
  }
  pure def reviewScalars(o:ScalarOwner,order:List[int],limit:int):PaidBook = {
    val b=openPaid(o.block,o.snap,keepCover,laterCover,2)
    finishPaid(order.foldl(b,(book,i)=>scalarVisit(o,book,i,limit)))
  }
  run scalarReceiptCustodyTest = assert({
    val i=5
    val src=scalarOwner(19,paidSnapshotFor(19,_=>3))
    val reader=originalCampaign(19,2).id
    val disconnected=scalarEvent(src,"disconnect")
    val revised=scalarEvent(disconnected,"revise quote")
    val closed=scalarEvent(revised,"close")
    val cleared=scalarEvent(src,"clear writes")
    val lost=scalarEvent(closed,"clear writes")
    val restart=scalarEvent(src,"restart")
    def review(o:ScalarOwner):PaidBook = reviewScalars(o,[i],950)
    val late=retainScalar(lost,i,reader,40,1,951)
    val refused=retainScalar(src,i,reader,40,1,950)
    // 951 is a diagnostic invoice for a pre-close copy, not an admissible S.
    val pinned=scalarEvent(retainScalar(src,i,reader,40,1,951),"restart")
    val pin=pinned.copies.get(i)
    val link=pin.link
    def altered(p:ScalarLink):ScalarOwner = {...pinned,copies:pinned.copies.put(i,{...pin,link:p})}
    val linked={...closed,links:Map(i->link)}
    val mismatch={...pinned,copies:Map(i->{...pin,receipt:{...pin.receipt,argCap:99}})}
    revised==src and scalarEvent(src,"reset facts")==src and closed.journalOpen and not(closed.planOpen) and
      review(closed).k==Set() and not(cleared.journalOpen) and review(cleared).k==Set(i) and
      lost==restart and review(lost).k==Set() and review(lost).fees==12 and refused==src and
      late.sourceSpent==951 and late.copies==Map() and pinned.sourceSpent==951 and review(pinned).l==Set(i) and
      review(linked).k==Set(i) and review(scalarEvent(linked,"clear writes")).k==Set() and review(mismatch).k==Set() and
      Set({...link,through:39},{...link,reader:reader+1},{...link,root:link.root-1},{...link,slot:6},
          {...link,scope:{...study,verifier:9}},{...link,revision:2}).forall(p=>
        review(altered(p)).k==Set() and review(altered(p)).l==Set()) and
      reviewScalars(src,[i,i],950).fees==18 and reviewScalars(src,[i,i],950).k==Set(i) and
      review(scalarOwner(19,{...src.snap,enrolled:false})).k==Set()
  })
  run scalarReceiptInvoiceTest = assert({
    // The auditor sees one scalar per attempted slot. These orders use no
    // index; the environment places the low caps early or late on the last S.
    val first=scalarOwner(19,paidSnapshotFor(19,i=>if (i<61) 3 else 9))
    val last=scalarOwner(19,paidSnapshotFor(19,i=>if (i>=14 and i<75) 3 else 9))
    val border=scalarOwner(19,paidSnapshotFor(19,i=>if (i==74) 5 else if (i>=14 and i<75) 3 else 9))
    def bill(b:PaidBook):int = b.baseCost+b.fees+b.held
    val eight=reviewScalars(first,range(0,75),950)
    val blind=reviewScalars(last,range(0,75),950)
    val favorable=reviewScalars(first,range(0,61),1263)
    val oneLess=reviewScalars(first,range(0,61),1262)
    val full=reviewScalars(last,range(0,75),1347)
    val short=reviewScalars(last,range(0,75),1346)
    val changed=reviewScalars(border,range(0,75),1347)
    val bs=range(0,20).foldl([],(rows,i)=>rows.append(if (i==19) eight else
      reviewScalars(scalarOwner(i,paidSnapshotFor(i,_=>9)),[],950)))
    val bounded=closePaidArchive(bs)
    val tooCostly=closePaidArchive(bs.replaceAt(19,favorable))
    def total(books:List[PaidBook]):int = books.foldl(0,(n,b)=>n+950+946+bill(b))
    val setup=6
    bounded.qualified and bounded.k==8 and bounded.l==8 and bill(eight)==945 and bill(blind)==945 and
      blind.k==Set() and blind.l==Set() and bs.indices().forall(i=>bill(bs.nth(i))<=950) and total(bs)==54749 and
      favorable.k.size()==61 and favorable.l==favorable.k and bill(favorable)==1263 and
      oneLess.k.size()==60 and not(tooCostly.qualified) and total(bs.replaceAt(19,favorable))==55067 and
      full.k.size()==61 and full.l==full.k and bill(full)==1347 and short.k.size()==60 and
      changed.k.size()==61 and changed.l.size()==60 and
      range(0,74).indices().forall(i=>last.rows.get(i)==border.rows.get(i)) and
      830+61+61==952 and 830+setup+6*61==1202 and 950+61==1011 and
      8000*220<1000*(1820-bounded.l) and 1820-8-1760==52
  })


  // Conditional enrollment: L8 may receive the ordinary final S publication
  // and delegate its read scope. The historical local grants do not say this.
  pure val reviewers = 10.to(17)
  pure def stripe(b:int):Set[int] = slots.filter(i=>10+i%8==b)
  pure def bookedAt(b:int):int = 2*b+1
  pure def escrowQuote(b:int):int = summaryReadAt-bookedAt(b) +
    (if (b==8) 3+75 else if (b==9) 3+8+75 else 9+8*stripe(b).size())
  type RouteLease = {reader:int,sourceBlock:int,sourceArm:int,rev:int,scope:StudyKey,version:str,
    fromTime:int,moneyThrough:int,readThrough:int,held:int}
  type Roster = int -> RouteLease
  pure def leaseFor(b:int):RouteLease =
    {reader:originalCampaign(b,2).id,sourceBlock:19,sourceArm:0,rev:1,scope:study,version:commissionVersion,
     fromTime:bookedAt(b),moneyThrough:40,readThrough:40,held:escrowQuote(b)}
  pure def entitledFor(rs:Roster,b:int,t:int,required:int):bool =
    if (not(rs.keys().contains(b))) false else {
      val g=rs.get(b)
      val expected=leaseFor(b)
      g.reader==expected.reader and g.sourceBlock==19 and g.sourceArm==0 and g.rev==1 and
        g.scope==study and g.version==commissionVersion and g.fromTime==bookedAt(b) and
        g.fromTime<=t and t<=g.moneyThrough and t<=g.readThrough and
        g.held>=required and 836+g.held<=950
    }
  pure def entitled(rs:Roster,b:int,t:int):bool = entitledFor(rs,b,t,escrowQuote(b))
  type ReviewLayout = {domains:int -> Set[int],quotes:int -> int,generation:int}
  pure val moduloLayout = {domains:reviewers.mapBy(b=>stripe(b)),quotes:reviewers.mapBy(b=>escrowQuote(b)),generation:1}
  pure def enrollRoute(rs:Roster,b:int,t:int,localOpen:bool,subscriberGrant:bool):Roster = {
    // This action has no scalar payload, no final random assignment, and no score input.
    val eligible=b==8 or b==9 or reviewers.contains(b)
    val parent=if (b==8) subscriberGrant else entitled(rs,if (b==9) 8 else 9,t)
    if (eligible and localOpen and t==bookedAt(b) and t<2*b+2 and t<39 and
        not(rs.keys().contains(b)) and parent and 836+escrowQuote(b)<=950)
      rs.put(b,leaseFor(b)) else rs
  }
  pure def advanceRoster(right:bool):Roster =
    range(8,18).foldl(Map(),(rs,b)=>enrollRoute(rs,b,bookedAt(b),true,right))

  type RoutedInbox = {ok:bool,header:PaidSnapshot,pairs:int -> ScalarPair,fee:int}
  pure def capturePanel(rs:Roster,o:ScalarOwner,t:int,sourceFee:int):RoutedInbox = {
    val h=o.snap
    val ok=t==39 and entitled(rs,8,t) and o.sourceSpent==950 and sourceFee==0 and o.planOpen and
      o.block==19 and h.source==originalCampaign(19,0).id and h.plan==500+h.source and
      h.enrolled and h.local and h.key==study and h.version==commissionVersion and h.revision==1 and h.closedAt==40
    val ids=if (ok) slots.intersect(o.rows.keys()) else Set()
    {ok:ok,header:h,pairs:ids.mapBy(i=>o.rows.get(i)),fee:if (ok) slots.size() else 0}
  }
  type SlotDelivery = {receiver:int,delivered:int,ok:bool,header:PaidSnapshot,pairs:int -> ScalarPair,attempts:int}
  pure def dispatchStripe(rs:Roster,box:RoutedInbox,b:int,t:int):SlotDelivery = {
    val ok=reviewers.contains(b) and box.ok and 39<=t and entitled(rs,8,t) and entitled(rs,9,t) and entitled(rs,b,t)
    val assigned=if (ok) stripe(b) else Set()
    val present=assigned.intersect(box.pairs.keys())
    {ok:ok,receiver:originalCampaign(b,2).id,delivered:t,header:box.header,
      pairs:present.mapBy(i=>box.pairs.get(i)),attempts:assigned.size()}
  }
  type ShardSeal = {reader:int,source:int,revision:int,scope:StudyKey,version:str,
    assigned:Set[int],k:Set[int],l:Set[int],tries:int,written:int,returnBlock:int,returnArm:int}
  // Immutable output of the registered verifier. The return channel authenticates
  // the writer; only this operation can mint an entry in the reducer's mailbox.
  pure def checkDeliveries(rs:Roster,box:SlotDelivery,b:int,t:int,k:CapCover,l:CapCover,order:List[int]):ShardSeal = {
    val ids=stripe(b)
    val seed={reader:originalCampaign(b,2).id,source:box.header.source,revision:box.header.revision,
      scope:box.header.key,version:box.header.version,assigned:Set(),k:Set(),l:Set(),tries:0,written:t,returnBlock:19,returnArm:2}
    val authorized=box.ok and box.receiver==seed.reader and t>=box.delivered and t>=39 and entitled(rs,b,t)
    if (not(authorized) or not(reviewers.contains(b))) seed else
      order.foldl(seed,(acc,i)=>{
        val charged={...acc,tries:acc.tries+1}
        val billed={...charged,assigned:acc.assigned.union(Set(i))}
        if (acc.tries>=ids.size()) acc else if (not(ids.contains(i)) or acc.assigned.contains(i)) charged
        else if (not(box.pairs.keys().contains(i)) or not(box.header.offerClauses.keys().contains(i))) billed else {
          val row=box.pairs.get(i)
          val h={...box.header,clauseRows:Map(row.cut.clause->row.cut),writes:Map(row.receipt.write->row.receipt)}
          if (not(paidBindings(h,i)) or k!=keepCover or l!=laterCover) billed else
            {...billed,k:if (capExcludes(k,row.cut.budget)) billed.k.union(Set(i)) else billed.k,
              l:if (capExcludes(l,row.cut.budget)) billed.l.union(Set(i)) else billed.l}
        }
      })
  }
  pure def slotOrder(b:int):List[int] =
    range(0,stripe(b).size()).foldl([],(is,j)=>is.append(b-10+8*j))
  pure def verifyStripe(rs:Roster,box:SlotDelivery,b:int,t:int,k:CapCover,l:CapCover):ShardSeal =
    checkDeliveries(rs,box,b,t,k,l,slotOrder(b))
  pure def receiptMailbox(rs:Roster,box:RoutedInbox,t:int):int -> ShardSeal =
    reviewers.mapBy(b=>verifyStripe(rs,dispatchStripe(rs,box,b,39),b,t,keepCover,laterCover))
  type ReductionDesk = {reader:int,opened:int,spendThrough:int,returnThrough:int,held:int}
  pure val finalDesk = {reader:originalCampaign(19,2).id,opened:39,spendThrough:40,returnThrough:40,held:50}
  type ShardMerge = {seen:Set[int],k:Set[int],l:Set[int],fee:int}
  pure val emptyMerge = {seen:Set(),k:Set(),l:Set(),fee:2}
  // A delivery is an ID in the authenticated return mailbox, never a supplied
  // count. Every admitted return attempt spends six, including a replay or miss.
  pure def mergeLayout(m:ShardMerge,mail:int -> ShardSeal,rs:Roster,b:int,t:int,desk:ReductionDesk,layout:ReviewLayout):ShardMerge = {
    if (t!=40 or desk.reader!=originalCampaign(19,2).id or t<desk.opened or t>desk.spendThrough or
        t>desk.returnThrough or m.fee+6>desk.held or 836+61+desk.held>950) m else {
      val paid={...m,fee:m.fee+6}
      if (not(layout.domains.keys().contains(b)) or m.seen.contains(b) or not(mail.keys().contains(b)) or
          not(rs.keys().contains(b))) paid else {
        val x=mail.get(b)
        val ok=entitledFor(rs,b,x.written,layout.quotes.get(b)) and x.written>=39 and x.written<=t and x.returnBlock==19 and x.returnArm==2 and
          x.reader==rs.get(b).reader and x.source==originalCampaign(19,0).id and
          x.revision==1 and x.scope==study and x.version==commissionVersion and x.assigned==layout.domains.get(b) and
          x.tries==layout.domains.get(b).size() and x.k.subseteq(x.assigned) and x.l.subseteq(x.assigned)
        if (ok) {...paid,seen:m.seen.union(Set(b)),k:m.k.union(x.k),l:m.l.union(x.l)} else paid
      }
    }
  }
  pure def mergeStripe(m:ShardMerge,mail:int -> ShardSeal,rs:Roster,b:int,t:int,desk:ReductionDesk):ShardMerge =
    mergeLayout(m,mail,rs,b,t,desk,moduloLayout)
  // Return only the one b19 contribution to the existing 20-source reducer.
  // Six on every local L covers its own root seal, including a zero-credit root.
  pure def routedBooks(rs:Roster,box:RoutedInbox,mail:int -> ShardSeal,m:ShardMerge):List[PaidBook] =
    range(0,20).foldl([],(books,b)=>{
      val local=finishPaid(openPaid(b,if (b==19) box.header else paidSnapshotFor(b,_=>9),keepCover,laterCover,2))
      val extra=if (b==19) m.fee else if (not(rs.keys().contains(b))) 0 else {
        val fixed=40-bookedAt(b)
        if (b==8) fixed+3+box.fee else if (b==9) fixed+3+reviewers.size()+reviewers.fold(0,(n,r)=>n+dispatchStripe(rs,box,r,39).attempts)
        else fixed+9+8*mail.get(b).tries
      }
      books.append({...local,fees:local.fees+extra,
        k:if (b==19) m.k else Set(),l:if (b==19) m.l else Set()})
    })
  run shardLeaseTest = assert({
    val rs=advanceRoster(true)
    val no=advanceRoster(false)
    val g=rs.get(10)
    val bad=Set({...g,reader:originalCampaign(10,1).id},{...g,sourceArm:1},{...g,sourceBlock:10},
      {...g,rev:2},{...g,version:"new rules"},{...g,scope:{...study,verifier:99}},
      {...g,readThrough:39},{...g,moneyThrough:2*10+2},{...g,held:g.held-1})
    val start=enrollRoute(Map(),8,17,true,true)
    val local=openPaid(10,paidSnapshotFor(19,_=>3),keepCover,laterCover,2)
    no==Map() and not(local.opened) and rs.keys()==8.to(17) and
      enrollRoute(start,10,21,true,true)==start and enrollRoute(start,9,19,false,true)==start and
      enrollRoute(rs,10,39,true,true)==rs and enrollRoute(Map(),8,39,true,true)==Map() and
      rs.keys().forall(b=>entitled(rs,b,40) and not(entitled(rs,b,41))) and
      bad.forall(x=>not(entitled(rs.put(10,x),10,40))) and
      slots.forall(i=>reviewers.filter(b=>stripe(b).contains(i)).size()==1)
  })
  run shardScalarReplayTest = assert({
    val rs=advanceRoster(true)
    val o=scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,true,false)))
    val box=capturePanel(rs,o,39,0)
    val b=10
    val packet=dispatchStripe(rs,box,b,39)
    val one=verifyStripe(rs,packet,b,40,keepCover,laterCover)
    val mail=Map(b->one)
    val first=mergeStripe(emptyMerge,mail,rs,b,40,finalDesk)
    val dup=mergeStripe(first,mail,rs,b,40,finalDesk)
    val i=0
    val row=box.pairs.get(i)
    val corrupt={...row,receipt:{...row.receipt,argClause:0}}
    val invalid=verifyStripe(rs,{...packet,pairs:packet.pairs.put(i,corrupt)},b,40,keepCover,laterCover)
    val short=rs.put(b,{...rs.get(b),moneyThrough:39})
    val repeated=checkDeliveries(rs,packet,b,40,keepCover,laterCover,slotOrder(b).replaceAt(9,0).append(72))
    val early=verifyStripe(short,packet,b,39,keepCover,laterCover)
    box.ok and box.fee==75 and packet.attempts==10 and packet.pairs.keys()==stripe(b) and
      verifyStripe(rs,packet,11,40,keepCover,laterCover).tries==0 and
      not(dispatchStripe(rs,box,b,38).ok) and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,spendThrough:39})==emptyMerge and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,returnThrough:39})==emptyMerge and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,reader:one.reader})==emptyMerge and
      verifyStripe(rs,dispatchStripe(rs,box,b,40),b,39,keepCover,laterCover).tries==0 and
      early.tries==10 and mergeStripe(emptyMerge,Map(b->early),short,b,40,finalDesk).seen==Set(b) and
      repeated.tries==10 and repeated.assigned.size()==9 and
      mergeStripe(emptyMerge,Map(b->repeated),rs,b,40,finalDesk).seen==Set() and
      one.tries==10 and one.k.contains(i) and not(invalid.k.contains(i)) and
      invalid.tries==one.tries and invalid.l==one.l.exclude(Set(i)) and first.k==one.k and
      dup.k==first.k and dup.l==first.l and dup.fee==first.fee+6 and
      mergeStripe(first,mail,rs,11,40,finalDesk).fee==first.fee+6 and
      mergeStripe(emptyMerge,mail.put(11,one),rs,11,40,finalDesk).seen==Set() and
      mergeStripe(emptyMerge,mail,short,b,40,finalDesk).k==Set() and
      verifyStripe(rs,packet,b,38,keepCover,laterCover).tries==0 and
      verifyStripe(rs,packet,b,40,{...keepCover,paths:Set([1])},laterCover).k==Set() and
      Set(capturePanel(rs,o,38,0),capturePanel(rs,o,39,1),
        capturePanel(advanceRoster(false),o,39,0),capturePanel(rs,scalarEvent(o,"close"),39,0)).forall(x=>not(x.ok))
  })
  run shardConcentratedRepaymentTest = assert({
    val rs=advanceRoster(true)
    def campaign(border:bool,active:bool):bool = {
      val o=scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border)))
      val box=capturePanel(rs,o,39,0)
      val mail=receiptMailbox(rs,box,40)
      val order=[17,10,16,11,15,12,14,13]
      val m=order.foldl(emptyMerge,(a,b)=>mergeStripe(a,mail,rs,b,40,finalDesk))
      val bs=routedBooks(rs,box,mail,m)
      val z=closePaidArchive(bs)
      val expected=[836,836,836,836,836,836,836,836,937,943,944,942,940,930,928,926,924,922,836,947]
      val premature=mergeStripe(emptyMerge,mail,rs,10,39,finalDesk)
      val replay=[10,10,11,12,13,14,15,16,17].foldl(emptyMerge,(a,b)=>mergeStripe(a,mail,rs,b,40,finalDesk))
      z.qualified and m.seen==reviewers and m.fee==50 and z.charged==61 and premature==emptyMerge and
        box.fee==75 and bs.indices().forall(b=>{val p=bs.nth(b)
          p.baseCost+p.fees+p.held==expected.nth(b) and expected.nth(b)<=950}) and
        bs.foldl(0,(n,p)=>n+950+946+p.baseCost+p.fees+p.held)==55727 and
        rs.keys().forall(b=>836+rs.get(b).held==expected.nth(b)) and
        m.k==slots.filter(i=>capExcludes(keepCover,denseCap(i,active,border))) and
        m.l==slots.filter(i=>capExcludes(laterCover,denseCap(i,active,border))) and
        z.k==(if (active) 61 else 0) and z.l==(if (not(active)) 0 else if (border) 60 else 61) and
        (8000*220>1000*(1820-(if (z.k<z.l) z.k else z.l)))==(active and not(border)) and
        replay.fee==50 and replay.seen==reviewers.exclude(Set(17)) and
        replay.k==m.k.exclude(stripe(17)) and replay.l==m.l.exclude(stripe(17)) and
        (not(active) or border or (replay.k.size()==54 and replay.l.size()==54 and 1820-54-1760==6))
    }
    campaign(false,true) and campaign(true,true) and campaign(false,false)
  })

  // The preallocated address uses the future source and destination roles.
  // The authenticated scope includes the original policy, tariff and verifier.
  type ReturnAddress = {generation:int,scope:StudyKey,version:str,srcBlock:int,srcArm:int,revision:int,
    writer:int,destBlock:int,destArm:int}
  pure def returnAddr(rs:Roster,b:int):ReturnAddress = {
    val g=rs.get(b)
    {generation:1,scope:g.scope,version:g.version,srcBlock:g.sourceBlock,srcArm:g.sourceArm,
      revision:g.rev,writer:g.reader,destBlock:19,destArm:2}
  }
  type ReturnGrant = {address:ReturnAddress,through:int,extraHeld:int}
  type ReturnPacket = {addr:ReturnAddress,payload:ShardSeal,principal:int,ordinal:int,at:int}
  type ReturnBoard = {clock:int,rs:Roster,layout:ReviewLayout,grants:int -> ReturnGrant,tries:int -> int,redeliveries:int -> int,
    wire:(int,int) -> ReturnPacket,retired:Set[(int,int)],cells:int -> ReturnPacket,
    looked:Set[int],merged:ShardMerge,desk:ReductionDesk,closed:bool,complete:bool}
  pure val pullDesk = {...finalDesk,held:53}
  pure def newReturnBoard(rs:Roster,desk:ReductionDesk):ReturnBoard =
    {clock:0,rs:rs,layout:moduloLayout,grants:Map(),tries:Map(),redeliveries:Map(),wire:Map(),retired:Set(),cells:Map(),
      looked:Set(),merged:emptyMerge,desk:desk,closed:false,complete:false}
  pure def boardAddress(s:ReturnBoard,b:int):ReturnAddress =
    {...returnAddr(s.rs,b),generation:s.layout.generation}
  pure def reserveReturn(s:ReturnBoard,b:int,t:int,retries:int,localOpen:bool):ReturnBoard = {
    val hold=3+3*retries
    if (not(s.layout.domains.keys().contains(b)) or s.grants.keys().contains(b) or not(localOpen) or t<s.clock or
        t!=bookedAt(b) or retries<0 or not(entitledFor(s.rs,b,t,s.layout.quotes.get(b)))) s else {
      val g=s.rs.get(b)
      if (836+g.held+hold>950) s else
        {...s,clock:t,grants:s.grants.put(b,{address:boardAddress(s,b),through:40,extraHeld:hold}),
          tries:s.tries.put(b,0),redeliveries:s.redeliveries.put(b,0)}
    }
  }
  pure def reservedBoard(rs:Roster,desk:ReductionDesk):ReturnBoard =
    range(10,18).foldl(newReturnBoard(rs,desk),(s,b)=>reserveReturn(s,b,bookedAt(b),1,true))
  pure def putExtra(tries:int):int = if (tries==0) 2 else 3+3*(tries-1)
  // Each physical send that can reach the slot consumes one prepaid attempt,
  // including a lost request, replay or conflict. No debit on receipt after expiry.
  pure def sendReturn(s:ReturnBoard,mail:int -> ShardSeal,b:int,addr:ReturnAddress,t:int):ReturnBoard = {
    if (s.closed or t<s.clock or not(s.grants.keys().contains(b)) or
        not(entitledFor(s.rs,b,t,s.layout.quotes.get(b)))) s else {
      val n=s.tries.get(b)+1
      if (n==1 and not(mail.keys().contains(b))) s else {
        // Reuse the already sealed local object even if a later mailbox view changes.
        val x=if (n==1) mail.get(b) else s.wire.get((b,1)).payload
        val g=s.grants.get(b)
        if (t<39 or x.written>t or t>g.through or putExtra(n)+2*s.redeliveries.get(b)>g.extraHeld) s else
          {...s,clock:t,tries:s.tries.put(b,n),wire:s.wire.put((b,n),
            {addr:addr,payload:x,principal:s.rs.get(b).reader,ordinal:n,at:t})}
      }
    }
  }
  pure def installReturn(s:ReturnBoard,id:(int,int),target:int,t:int):ReturnBoard = {
    val msg=s.wire.get(id)
    if (s.closed or not(s.grants.keys().contains(target))) s else {
      val g=s.grants.get(target)
      if (msg.at>t or t>g.through or id._1!=target or msg.principal!=g.address.writer or
          msg.addr!=g.address or msg.payload.reader!=g.address.writer or
          s.cells.keys().contains(target)) s else {...s,cells:s.cells.put(target,msg)}
    }
  }
  // The original prepaid network attempt has one disposition. A second
  // physical arrival of those same bytes goes through redeliverReturn.
  pure def settleReturn(s:ReturnBoard,id:(int,int),target:int,t:int,delivered:bool):ReturnBoard = {
    if (t<s.clock or s.retired.contains(id) or not(s.wire.keys().contains(id))) s else {
      val paid={...s,clock:t,retired:s.retired.union(Set(id))}
      if (delivered) installReturn(paid,id,target,t) else paid
    }
  }
  pure def redeliverReturn(s:ReturnBoard,id:(int,int),target:int,t:int):ReturnBoard = {
    val b=id._1
    if (s.closed or t<s.clock or not(s.wire.keys().contains(id))) s else {
      val g=s.grants.get(b)
      val n=s.redeliveries.get(b)+1
      if (t>g.through or not(entitledFor(s.rs,b,t,s.layout.quotes.get(b))) or putExtra(s.tries.get(b))+2*n>g.extraHeld) s else
        installReturn({...s,clock:t,redeliveries:s.redeliveries.put(b,n)},id,target,t)
    }
  }
  pure def liveDesk(s:ReturnBoard,t:int):bool =
    not(s.closed) and t>=s.clock and t==40 and s.desk.opened<=t and t<=s.desk.spendThrough and
      t<=s.desk.returnThrough and s.desk.reader==originalCampaign(19,2).id and 897+s.desk.held<=950
  // Reserve the full possible lookup before observing the cell and leave one
  // unit for the final comparison. No free readiness oracle or empty sweep.
  pure def pullReturn(s:ReturnBoard,b:int,t:int):ReturnBoard = {
    val m=s.merged
    if (not(liveDesk(s,t)) or not(s.layout.domains.keys().contains(b))) s else if (m.seen.contains(b)) {
      if (m.fee+1+1>s.desk.held) s else {...s,clock:t,merged:{...m,fee:m.fee+1}}
    } else {
      val retry=if (s.looked.contains(b)) 1 else 0
      if (m.fee+retry+6+1>s.desk.held) s else {
        val started={...m,fee:m.fee+retry}
        val addressed=s.grants.keys().contains(b) and s.grants.get(b).through>=t and
          s.grants.get(b).address==boardAddress(s,b)
        val result=if (not(addressed) or not(s.cells.keys().contains(b))) {...started,fee:started.fee+1}
          else mergeLayout(started,Map(b->s.cells.get(b).payload),s.rs,b,t,{...s.desk,held:s.desk.held-1},s.layout)
        {...s,clock:t,looked:s.looked.union(Set(b)),merged:result}
      }
    }
  }
  pure def closeReturns(s:ReturnBoard,t:int):ReturnBoard =
    if (not(liveDesk(s,t)) or s.merged.fee+1>s.desk.held) s else
      {...s,clock:t,closed:true,complete:s.layout.domains.keys().size()>0 and s.merged.seen==s.layout.domains.keys(),merged:{...s.merged,fee:s.merged.fee+1}}
  pure def slotInvoices(s:ReturnBoard,box:RoutedInbox,mail:int -> ShardSeal):List[PaidBook] = {
    val bs=routedBooks(s.rs,box,mail,s.merged)
    bs.indices().fold(bs,(acc,b)=>if (not(s.grants.keys().contains(b))) acc else {
      val ledger=bs.nth(b)
      acc.replaceAt(b,{...ledger,fees:ledger.fees+putExtra(s.tries.get(b))+2*s.redeliveries.get(b)})
    })
  }
  pure def pushAll(s:ReturnBoard,mail:int -> ShardSeal):ReturnBoard =
    range(10,18).foldl(s,(x,b)=>sendReturn(x,mail,b,returnAddr(x.rs,b),39))
  pure def landAll(s:ReturnBoard,order:List[int]):ReturnBoard =
    order.foldl(s,(x,b)=>settleReturn(x,(b,1),b,40,true))
  pure def pullAll(s:ReturnBoard,order:List[int]):ReturnBoard = order.foldl(s,(x,b)=>pullReturn(x,b,40))
  run returnSlotAuthorityTest = assert({
    val rs=advanceRoster(true)
    val fresh=newReturnBoard(rs,pullDesk)
    val s=reservedBoard(rs,pullDesk)
    val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,_=>3)),39,0)
    val mail=receiptMailbox(rs,box,39)
    val b=10
    val addr=returnAddr(rs,b)
    val wrong=Set({...addr,generation:2},{...addr,revision:2},{...addr,destArm:1},
      {...addr,scope:{...study,verifier:99}},returnAddr(rs,11))
    val sent=sendReturn(s,mail,b,addr,39)
    val failed=settleReturn(sent,(b,1),b,39,false)
    val twice=sendReturn(failed,Map(),b,addr,40)
    val good=settleReturn(twice,(b,2),b,40,true)
    val copyFirst=redeliverReturn(sent,(b,1),b,39)
    val originalSecond=settleReturn(copyFirst,(b,1),b,40,true)
    val origFirst=settleReturn(sent,(b,1),b,39,true)
    val copySecond=redeliverReturn(origFirst,(b,1),b,40)
    val changed=sendReturn(settleReturn(sent,(b,1),b,39,true),mail.put(b,{...mail.get(b),k:Set()}),b,addr,40)
    originalSecond.cells==copySecond.cells and originalSecond.cells==origFirst.cells and
      originalSecond.redeliveries.get(b)==1 and copySecond.redeliveries.get(b)==1 and
      944+putExtra(originalSecond.tries.get(b))+2*originalSecond.redeliveries.get(b)==949 and
      redeliverReturn(copySecond,(b,1),b,40)==copySecond and sendReturn(copySecond,mail,b,addr,40)==copySecond and
      s.grants.keys()==reviewers and s.grants.keys().forall(w=>836+rs.get(w).held+s.grants.get(w).extraHeld<=950) and
      reserveReturn(fresh,10,21,2,true)==fresh and reserveReturn(fresh,10,39,0,true)==fresh and
      reserveReturn(fresh,10,21,0,false)==fresh and reservedBoard(advanceRoster(false),pullDesk).grants==Map() and
      wrong.forall(a=>settleReturn(sendReturn(s,mail,b,a,39),(b,1),b,40,true).cells==Map()) and
      settleReturn(sent,(b,1),11,40,true).cells==Map() and failed.cells==Map() and
      settleReturn(sent,(b,1),b,41,true).cells==Map() and good.cells.get(b).payload==mail.get(b) and
      putExtra(good.tries.get(b))==6 and sendReturn(good,mail,b,addr,40)==good and
      changed.wire.get((b,2)).payload==mail.get(b) and settleReturn(changed,(b,2),b,40,true).cells==changed.cells and
      pullReturn({...good,desk:{...pullDesk,reader:addr.writer}},b,40).merged.seen==Set() and
      pullReturn({...good,desk:{...pullDesk,returnThrough:39}},b,40).merged.seen==Set()
  })
  run returnSlotDeliveryTest = assert({
    val rs=advanceRoster(true)
    val order=[16,13,10,14,12,11,15,17]
    def trace(border:bool,active:bool):bool = {
      val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border))),39,0)
      val mail=receiptMailbox(rs,box,39)
      val sent=pushAll(reservedBoard(rs,pullDesk),mail)
      // L10's identical second packet wins the race; both physical attempts are charged.
      val repeated=sendReturn(sent,mail,10,returnAddr(rs,10),39)
      val reverse=settleReturn(repeated,(10,2),10,39,true)
      val firstSeven=landAll(reverse,[14,13,10,11,15,12,16])
      val before=pullAll(firstSeven,order)
      val arrived=settleReturn(before,(17,1),17,40,true)
      val full=closeReturns(pullReturn(arrived,17,40),40)
      val clean=closeReturns(pullAll(landAll(sent,order),order),40)
      val books=slotInvoices(full,box,mail)
      val z=closePaidArchive(books)
      val cleanBooks=slotInvoices(clean,box,mail)
      def bill(book:PaidBook):int = book.baseCost+book.held+book.fees
      clean.complete and clean.merged.seen==reviewers and bill(cleanBooks.nth(19))==948 and
        cleanBooks.foldl(0,(n,p)=>n+950+946+bill(p))==55752 and
        before.merged.seen==reviewers.exclude(Set(17)) and before.looked==reviewers and
        full.closed and full.complete and full.cells.get(10).ordinal==2 and full.retired.size()==9 and
        full.merged.k==clean.merged.k and full.merged.l==clean.merged.l and z.qualified and
        books.indices().forall(b=>bill(books.nth(b))<=950) and bill(books.nth(19))==950 and
        bill(books.nth(10))==950 and books.foldl(0,(n,p)=>n+950+946+bill(p))==55757 and
        z.k==(if (active) 61 else 0) and z.l==(if (not(active)) 0 else if (border) 60 else 61) and
        (8000*220>1000*(1820-(if (z.k<z.l) z.k else z.l)))==(active and not(border))
    }
    trace(false,true) and trace(true,true) and trace(false,false)
  })
  run returnSlotDeadlineTest = assert({
    val rs=advanceRoster(true)
    val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,true,false))),39,0)
    val mail=receiptMailbox(rs,box,39)
    val members=range(10,18)
    val sent=pushAll(reservedBoard(rs,pullDesk),mail)
    val seven=landAll(sent,range(10,17))
    val once=pullAll(seven,members)
    val twice=pullReturn(once,17,40)
    val arrived=settleReturn(twice,(17,1),17,40,true)
    val refused=pullReturn(arrived,17,40)
    val cut=closeReturns(refused,40)
    val late=settleReturn(closeReturns(once,40),(17,1),17,41,true)
    val hadAll=landAll(sent,members)
    val readAll=pullAll(hadAll,members)
    val duplicate=pullReturn(readAll,10,40)
    val oldDesk={...hadAll,desk:finalDesk}
    val incomplete={...hadAll,cells:hadAll.cells.put(17,{...hadAll.cells.get(17),payload:{...mail.get(17),assigned:Set()}})}
    val rejected=closeReturns(pullAll(incomplete,members),40)
    // The original immutable caps on L17's nine offers may also all be 9.
    // Every address and response observed by the seven-stripe reader agrees.
    val otherBox=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>
      if (stripe(17).contains(i)) 9 else denseCap(i,true,false))),39,0)
    val otherMail=receiptMailbox(rs,otherBox,39)
    val otherSent=pushAll(reservedBoard(rs,pullDesk),otherMail)
    val otherPrefix=pullAll(landAll(otherSent,range(10,17)),members)
    val otherFinal=closeReturns(pullAll(landAll(otherSent,members),members),40)
    otherPrefix.merged==once.merged and otherPrefix.cells==once.cells and
      otherFinal.complete and otherFinal.merged.k.size()==54 and otherFinal.merged.l.size()==54 and
      readAll.merged.k.size()==61 and readAll.merged.l.size()==61 and
    refused==arrived and cut.closed and not(cut.complete) and cut.cells.keys()==reviewers and
      cut.merged.k.size()==54 and cut.merged.l.size()==54 and 897+cut.merged.fee==945 and
      late.closed and not(late.complete) and 897+late.merged.fee==943 and late.cells.keys()==reviewers.exclude(Set(17)) and
      late.merged.k==cut.merged.k and late.merged.l==cut.merged.l and pullReturn(late,17,41)==late and
      closeReturns(cut,40)==cut and duplicate.merged.k==readAll.merged.k and
      duplicate.merged.fee==readAll.merged.fee+1 and closeReturns(duplicate,40).complete and
      not(closeReturns(pullAll(oldDesk,members),40).complete) and not(rejected.complete) and
      rejected.merged.seen==reviewers.exclude(Set(17)) and 1766-1760==6
  })

  // The consumer asks only for the worst of the two original debt ceilings.
  // Use one failure set only when the more restrictive credit implies the other.
  pure def guardFloor(p:CapCover):int = {
    val peaks=p.paths.map(path=>path.foldl(0,(n,x)=>if (n>x) n else x))
    peaks.fold(-1,(n,x)=>if (n<0 or x<n) x else n)
  }
  pure def boundCover(p:CapCover):bool = p.key==study and p.version==commissionVersion and
    p.complete and p.stableInput and p.paths.size()>0 and
    p.paths.forall(path=>path.indices().forall(i=>path.nth(i)>=0))
  pure def mayProject(k:CapCover,l:CapCover,consumer:str,dk:int,dl:int):bool =
    boundCover(k) and boundCover(l) and k.arm=="keep" and l.arm=="later" and
    consumer=="worst-loss" and dk==dl and guardFloor(l)<=guardFloor(k)
  // Consecutive slots in each run let the dispatcher walk a checked descriptor
  // once and send once per attempted input. The descriptor has its own fee.
  pure def rangeLayout(first:int,widths:List[int],gen:int):ReviewLayout = {
    val domains=widths.indices().map(j=>first+j).mapBy(b=>{
      val start=range(0,b-first).foldl(0,(n,j)=>n+widths.nth(j))
      start.to(start+widths.nth(b-first)-1)
    })
    {domains:domains,generation:gen,quotes:domains.keys().mapBy(b=>40-bookedAt(b)+9+6*domains.get(b).size())}
  }
  pure val sixLayout=rangeLayout(12,[12,12,12,13,13,13],2)
  pure val fiveLayout=rangeLayout(14,[14,15,15,15,16],3)
  pure def layoutOK(layout:ReviewLayout,l18:bool):bool = {
    val bs=layout.domains.keys()
    bs.size()>0 and bs==layout.quotes.keys() and
      bs.forall(b=>10<=b and b<=(if (l18) 18 else 17) and layout.domains.get(b).size()>0 and
        layout.domains.get(b).subseteq(slots) and layout.quotes.get(b)==40-bookedAt(b)+9+6*layout.domains.get(b).size() and
        836+layout.quotes.get(b)+6<=950) and
      bs.fold(0,(n,b)=>n+layout.domains.get(b).size())==75 and
      slots.forall(i=>bs.filter(b=>layout.domains.get(b).contains(i)).size()==1) and
      935+2*bs.size()+1<=950 and 900+6*bs.size()<=950
  }
  type DecisionPlan = {layout:ReviewLayout,rs:Roster,k:CapCover,l:CapCover,cut:int,ok:bool}
  pure def decisionPlan(layout:ReviewLayout,l18:bool,right:bool,k:CapCover,l:CapCover,consumer:str):DecisionPlan = {
    val owners=layout.domains.keys()
    val ready=right and (layout==fiveLayout or layout==sixLayout) and k==keepCover and l==laterCover and mayProject(k,l,consumer,1820,1820) and layoutOK(layout,l18)
    val inbox=enrollRoute(Map(),8,17,true,ready)
    val dispatch=enrollRoute(inbox,9,19,true,ready)
    val rs=if (not(ready)) Map() else {
      val hubs=dispatch.put(8,{...dispatch.get(8),held:947-836}).put(9,{...dispatch.get(9),held:935+2*owners.size()+1-836})
      range(10,19).foldl(hubs,(r,b)=>if (owners.contains(b) and entitled(hubs,9,bookedAt(b)))
        r.put(b,{...leaseFor(b),held:layout.quotes.get(b)}) else r)
    }
    {layout:layout,rs:rs,k:k,l:l,cut:if (ready) guardFloor(l) else 0,ok:ready}
  }
  pure def decisionBoard(p:DecisionPlan):ReturnBoard = {
    val base={...newReturnBoard(p.rs,pullDesk),layout:p.layout}
    if (not(p.ok)) base else range(10,19).foldl(base,(s,b)=>if (p.layout.domains.keys().contains(b))
      reserveReturn(s,b,bookedAt(b),1,true) else s)
  }
  type DecisionDelivery = {generation:int,packet:SlotDelivery}
  pure def decisionDispatch(p:DecisionPlan,box:RoutedInbox,b:int):DecisionDelivery = {
    val group=p.layout.domains.get(b)
    val live=p.ok and box.ok and entitled(p.rs,8,39) and entitled(p.rs,9,39) and
      entitledFor(p.rs,b,39,p.layout.quotes.get(b))
    val present=if (live) group.intersect(box.pairs.keys()) else Set()
    {generation:p.layout.generation,packet:{ok:live,receiver:originalCampaign(b,2).id,delivered:39,header:box.header,
      pairs:present.mapBy(i=>box.pairs.get(i)),attempts:if (live) group.size() else 0}}
  }
  // One bitset is built. The two lower-bound fields of the archive view below
  // both refer to that same result; neither claims an exact keep count.
  pure def decisionSeal(p:DecisionPlan,delivery:DecisionDelivery,b:int):ShardSeal = {
    val box=delivery.packet
    val group=p.layout.domains.get(b)
    val live=p.ok and box.ok and delivery.generation==p.layout.generation and box.delivered<=39 and
      box.receiver==originalCampaign(b,2).id and entitledFor(p.rs,b,39,p.layout.quotes.get(b)) and
      box.header.key==study and box.header.version==commissionVersion
    val acc=if (not(live)) {attempts:0,hits:Set()} else group.fold({attempts:0,hits:Set()},(a,i)=>{
      val paid={...a,attempts:a.attempts+1}
      if (not(box.pairs.keys().contains(i)) or not(box.header.offerClauses.keys().contains(i))) paid else {
        val pair=box.pairs.get(i)
        val h={...box.header,clauseRows:Map(pair.cut.clause->pair.cut),writes:Map(pair.receipt.write->pair.receipt)}
        if (paidBindings(h,i) and pair.cut.budget<p.cut) {...paid,hits:a.hits.union(Set(i))} else paid
      }
    })
    {reader:originalCampaign(b,2).id,source:box.header.source,revision:box.header.revision,scope:box.header.key,
      version:box.header.version,assigned:if (live) group else Set(),k:acc.hits,l:acc.hits,tries:acc.attempts,
      written:39,returnBlock:19,returnArm:2}
  }
  pure def decisionBooks(p:DecisionPlan,box:RoutedInbox,mail:int -> ShardSeal,s:ReturnBoard):List[PaidBook] =
    range(0,20).foldl([],(books,b)=>{
      val local=finishPaid(openPaid(b,if (b==19) box.header else paidSnapshotFor(b,_=>9),keepCover,laterCover,2))
      val r=p.layout.domains.keys().size()
      val extra=if (b==19) s.merged.fee else if (b==8) 3+23+box.fee+10
        else if (b==9) 3+21+2*r+1+slots.size()
        else if (s.grants.keys().contains(b)) 9+40-bookedAt(b)+6*mail.get(b).tries+
          putExtra(s.tries.get(b))+2*s.redeliveries.get(b) else 0
      books.append({...local,fees:local.fees+extra,k:if (b==19) s.merged.k else Set(),l:if (b==19) s.merged.l else Set()})
    })
  run decisionDominanceTest = assert({
    val covers=Set(keepCover,laterCover,{...keepCover,paths:Set([], [6])},
      {...laterCover,paths:Set([1,3],[9,2],[8])})
    val wrong={...laterCover,paths:Set([7])}
    val incomparable=Set(0,1)
    covers.forall(p=>0.to(15).forall(c=>capExcludes(p,c)==(c<guardFloor(p)))) and
      guardFloor(keepCover)==6 and guardFloor(laterCover)==5 and
      mayProject(keepCover,laterCover,"worst-loss",1820,1820) and
      not(mayProject(keepCover,laterCover,"exact-pair",1820,1820)) and
      not(mayProject(keepCover,laterCover,"worst-loss",1822,1820)) and
      not(mayProject(keepCover,wrong,"worst-loss",1820,1820)) and
      capExcludes(wrong,6) and not(capExcludes(keepCover,6)) and
      Set({...laterCover,complete:false},{...laterCover,stableInput:false},{...laterCover,key:{...study,verifier:99}},
        {...laterCover,paths:Set()}).forall(p=>not(mayProject(keepCover,p,"worst-loss",1820,1820))) and
      not(decisionPlan(fiveLayout,true,true,keepCover,{...laterCover,paths:Set([4])},"worst-loss").ok) and
      incomparable.filter(i=>i==0).size()==incomparable.filter(i=>i==1).size() and
      not(Set(0).subseteq(Set(1)))
  })
  run decisionPartitionTest = assert({
    def cap(b:int):int = (950-836-9-(40-bookedAt(b))-3-3)/6
    val choices=reviewers.powerset()
    val overlap={...fiveLayout,domains:fiveLayout.domains.put(14,fiveLayout.domains.get(14).exclude(Set(0)).union(Set(14)))}
    layoutOK(sixLayout,false) and layoutOK(fiveLayout,true) and not(layoutOK(fiveLayout,false)) and
      not(layoutOK(overlap,true)) and not(layoutOK(rangeLayout(14,[15,15,15,15,15],3),true)) and
      choices.forall(bs=>bs.size()>5 or bs.fold(0,(n,b)=>n+cap(b))<=73) and
      not(decisionPlan(fiveLayout,true,false,keepCover,laterCover,"worst-loss").ok) and
      10.to(18).forall(b=>cap(b)<=16) and 4*16<75
  })
  run decisionArchiveTest = assert({
    def exercise(layout:ReviewLayout,first:int,last:int,border:bool,active:bool):bool = {
      val p=decisionPlan(layout,last==18,true,keepCover,laterCover,"worst-loss")
      val box=capturePanel(p.rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border))),39,0)
      val coldK=slots.filter(i=>capExcludes(keepCover,denseCap(i,active,border)))
      val coldL=slots.filter(i=>capExcludes(laterCover,denseCap(i,active,border)))
      val bs=range(first,last+1)
      val packets=layout.domains.keys().mapBy(b=>decisionDispatch(p,box,b))
      val mail=layout.domains.keys().mapBy(b=>decisionSeal(p,packets.get(b),b))
      val booked=decisionBoard(p)
      val sent=bs.foldl(booked,(s,b)=>sendReturn(s,mail,b,boardAddress(s,b),39))
      val stale=sendReturn(booked,mail,first,returnAddr(p.rs,first),39)
      val early=landAll(sent,range(first,last))
      val before=pullAll(early,range(first,last))
      val clean=closeReturns(pullReturn(settleReturn(before,(last,1),last,40,true),last,40),40)
      val maxMiss=if (last==18) 10 else 7
      def attempt(n:int):ReturnBoard = {
        val emptyReads=range(0,n).foldl(before,(s,_)=>pullReturn(s,last,40))
        val landed=settleReturn(emptyReads,(last,1),last,40,true)
        closeReturns(pullReturn(landed,last,40),40)
      }
      val limit=attempt(maxMiss)
      val denied=attempt(maxMiss+1)
      val books=decisionBooks(p,box,mail,clean)
      val archive=closePaidArchive(books)
      def bill(b:PaidBook):int = b.baseCost+b.fees+b.held
      val original=(if (coldK.size()<coldL.size()) coldK.size() else coldL.size())
      val keyed=box.pairs.get(0)
      val bad={...keyed,receipt:{...keyed.receipt,argClause:0}}
      val invalid=decisionSeal(p,decisionDispatch(p,{...box,pairs:box.pairs.put(0,bad)},first),first)
      val wrongRecipient=decisionSeal(p,packets.get(first),last)
      val obsolete=decisionSeal(p,{...packets.get(first),generation:1},first)
      p.ok and box.ok and booked.grants.keys()==layout.domains.keys() and wrongRecipient.tries==0 and obsolete.tries==0 and
        layout.domains.keys().forall(b=>packets.get(b).packet.pairs.keys()==layout.domains.get(b)) and
        settleReturn(stale,(first,1),first,40,true).cells==Map() and invalid.tries==mail.get(first).tries and
        invalid.l==mail.get(first).l.exclude(Set(0)) and coldL.subseteq(coldK) and
        clean.complete and limit.complete and limit.merged.l==clean.merged.l and
        897+limit.merged.fee==950 and not(denied.complete) and denied.merged.l==coldL.exclude(layout.domains.get(last)) and
        archive.qualified and archive.l==original and archive.k==original and clean.merged.l==coldL and
        (archive.l>=61)==(coldK.size()>=61 and coldL.size()>=61) and
        books.indices().forall(b=>bill(books.nth(b))<=950) and layout.domains.keys().forall(b=>bill(books.nth(b))+3<=950) and
        books.foldl(0,(n,b)=>n+950+946+bill(b))==(if (last==18) 55500 else 55545) and
        bill(books.nth(19))==(if (last==18) 930 else 936) and
        (not(border) or (coldK.size()==61 and coldL.size()==60 and archive.k==60)) and
        (not(active) or border or last!=18 or (archive.l==61 and denied.merged.l.size()==49))
    }
    exercise(sixLayout,12,17,false,true) and exercise(fiveLayout,14,18,false,true) and
      exercise(fiveLayout,14,18,true,true) and exercise(fiveLayout,14,18,false,false)
  })

  // Prospective original plan syntax, with no independent hidden per-slot path.
  // Both arms enter the same slot-specific world on the default clause. The
  // canonical overrides are the only other constructors in this finite model.
  type DirectFamily = {receipt:CampaignScore,scope:StudyKey,epoch:int,until:int,syntax:str,exceptions:int -> str}
  pure def familyPath(f:DirectFamily,i:int):(OfferKey,OfferPath,OfferPath) = {
    val r=f.receipt
    val k={...offerKey,id:i,root:r.id,chosen:if (r.arm==1) "keep" else "later",other:if (r.arm==1) "later" else "keep"}
    val state={...Rejoin::base,receipt:if (i<r.whole) 7 else 6}
    val src={...factualPath,arm:k.chosen,world:state}
    val alt={...src,arm:k.other}
    val op=if (f.exceptions.keys().contains(i)) f.exceptions.get(i) else "shared input"
    (k,src,if (op=="bypass") {...alt,selectB:false} else if (op=="extra cash") {...alt,cash:8} else alt)
  }
  pure def countDirectFamily(owner:DirectFamily,candidate:DirectFamily,root:int,now:int,setup:int):{ok:bool,paid:int,matches:int,upper:int} = {
    val r=owner.receipt
    val ex=owner.exceptions.keys()
    val ok=owner==candidate and owner.syntax=="shared suffix with closed overrides" and owner.scope==study and
      owner.epoch==2 and r.id==root and r.key==study and r.version==commissionVersion and r.linked and
      r.disposition=="direct" and Set(1,2).contains(r.arm) and r.whole>=0 and r.whole<=116 and
      r.serviceCost==116*(if (r.arm==1) 5 else 4) and r.at<=now and now<=owner.until and
      ex.subseteq(0.to(115)) and ex.forall(i=>Set("bypass","extra cash").contains(owner.exceptions.get(i)))
    val paid=13+setup+3*ex.size()
    if (setup<0 or r.serviceCost+5+paid>950) {ok:false,paid:0,matches:0,upper:116}
    else if (not(ok)) {ok:false,paid:paid,matches:0,upper:116} else {
      val m=ex.fold(116-ex.size(),(n,i)=>{
        val x=familyPath(owner,i)
        n+(if (classifyOffer(x._1,x._1,x._2,x._3,offerFacts)==1) 1 else 0)
      })
      {ok:true,paid:paid,matches:m,upper:116-(if (m>r.whole) m-r.whole else 0)}
    }
  }
  run decisionDirectFamilyTest = assert({
    def check(arm:int,hidden:bool):bool = {
      val r=originalCampaign(0,arm)
      val base={receipt:r,scope:study,epoch:2,until:40,syntax:"shared suffix with closed overrides",
        exceptions:Map(12->"extra cash",43->"extra cash",72->"extra cash",115->"extra cash")}
      val f=if (hidden) {...base,exceptions:base.exceptions.put(115,"bypass")} else base
      val fast=countDirectFamily(f,f,r.id,40,86)
      val alt=if (arm==1) "later" else "keep"
      val cold=range(0,116).foldl({book:openOfferIndex(r,offerManifest(false)),chosen:0,other:0},(s,i)=>{
        val x=familyPath(f,i)
        {book:inspectOffer(s.book,x._1,x._1,x._2,x._3,offerFacts),
          chosen:s.chosen+(if (coldOffer(x._2,x._1)) 1 else 0),other:s.other+(if (coldOffer(x._3,x._1)) 1 else 0)}
      })
      val omitted=countDirectFamily(f,{...f,exceptions:Map()},r.id,40,86)
      val prefixEqual=0.to(114).forall(i=>familyPath(f,i)==familyPath(base,i))
      fast.ok and fast.paid==111 and cold.book.paid==361 and cold.chosen==r.whole and
        fast.matches==cold.book.matches.size() and fast.upper==cold.other and
        fast.upper==sealedUpper({...cold.book,sealed:true},r.id,alt,2) and
        fast.upper==r.whole+(if (hidden) 1 else 0) and prefixEqual and
        not(omitted.ok) and omitted.paid==111 and omitted.upper==116 and
        not(countDirectFamily(f,f,r.id+1,40,86).ok) and not(countDirectFamily(f,f,r.id,41,86).ok) and
        not(countDirectFamily({...f,syntax:"dense rows"},{...f,syntax:"dense rows"},r.id,40,86).ok)
    }
    Set(1,2).forall(a=>check(a,false) and check(a,true)) and
      40*(361-111)==10000 and 55500-10000==45500 and 1820+1-61==1760
  })
}
