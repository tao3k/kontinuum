// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_noisy_paired {
  import entropy_branch_budget_forecast.* from "./entropy_branch_budget_forecast"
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
}
