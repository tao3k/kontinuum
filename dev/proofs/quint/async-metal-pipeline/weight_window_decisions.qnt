// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module weight_window_decisions {
  pure val pages = 0.to(3)
  pure def high(a: int, b: int): int = if (a > b) a else b
  pure def low(a: int, b: int): int = if (a < b) a else b

  // Interval endpoints are checked before reading the next eligible page.
  pure def observe(live: Set[int], hot: Set[int], limit: int): (bool, int) = {
    val initial = {seen: 0, pending: hot.size(), reads: 0}
    val done = [0,1,2,3].foldl(initial, (s, p) =>
      if (not(hot.contains(p)) or s.seen >= limit or s.seen+s.pending < limit) s
      else {seen: s.seen + (if (live.contains(p)) 1 else 0),
            pending: s.pending-1, reads: s.reads+1})
    (done.seen >= limit, done.reads)
  }

  run inventoryTest = assert(pages.powerset().forall(cold =>
    pages.powerset().forall(live => {
      val hot = pages.exclude(cold)
      val used = hot.intersect(live).size()
      val lo = high(0, live.size()-cold.size())
      val hi = low(live.size(), hot.size())
      lo <= used and used <= hi and 0.to(5).forall(limit => {
        val result = observe(live, hot, limit)
        result._1 == (used >= limit) and result._2 <= hot.size() and
          ((limit == 0 or limit > hot.size()) implies result._2 == 0)
      })
    })))

  run tightBoundsTest = assert(0.to(4).forall(c => 0.to(4).forall(r => {
    val possible = pages.powerset().filter(cold => cold.size()==c).map(cold =>
      pages.powerset().filter(live => live.size()==r)
        .map(live => live.exclude(cold).size())).flatten()
    possible == high(0,r-c).to(low(r,4-c))
  })))

  pure def band(x: int): int = if (x>=5) 3 else if (x>=3) 2 else if (x>=2) 1 else 0
  run fullPressureTest = assert(pages.powerset().forall(hot => pages.powerset().forall(live =>
    0.to(5).forall(base => {
      val s=[0,1,2,3].foldl((base,hot.size()),(state,p)=>
        if (not(hot.contains(p)) or band(state._1)==band(state._1+state._2)) state
        else (state._1+(if(live.contains(p)) 1 else 0),state._2-1))
      band(s._1)==band(base+hot.intersect(live).size())
    }))))

  // A protected cold range is keyed by a non-reusable use epoch. Both an
  // intervening reader and a changed epoch invalidate late retirement credit.
  type Use = { epoch: int, borrowed: bool, cold: bool }
  pure def credit(s: Use, ticket: int): Use =
    if (ticket == s.epoch and not(s.borrowed)) s.with("cold",true) else s
  pure def borrow(s: Use): Use =
    {epoch:s.epoch+1, borrowed:true, cold:false}
  run coldReceiptTest = assert({
    val old = {epoch:7,borrowed:false,cold:false}
    val duplicate = credit(credit(old,7),7)
    val active = borrow(duplicate)
    val retired = active.with("borrowed",false)
    duplicate==credit(old,7) and not(credit(active,7).cold) and
      not(credit(retired,7).cold) and credit(retired,8).cold and
      // Dropping the epoch test would credit an obsolete receipt after release.
      not(retired.borrowed) and not(credit(retired,7).cold)
  })

  run headroomTest = assert({
    val cap=5070-1300
    val limit=(4608*98+99)/100
    220+cap == 3990 and 220+cap+525 < limit and 220+cap+526 == limit and
      220+low(4350,4400-300) < limit and 220+4350 >= limit and
      low(4350,5070-300)==4350
  })

  // Layer depths start at one from the end of the model. A unique backing
  // page belongs in one bucket, at the deepest of all its users.
  pure def pageBucket(users: Set[int], blocked: bool): int =
    if (blocked or users.size()==0) 0 else users.fold(0,(acc,d)=>high(acc,d))
  pure def firstCover(gains: List[int], need: int): int = {
    val s = gains.foldl({depth:0, credit:0, first:if (need<=0) 0 else -1}, (st,x) => {
      val n = st.depth+1
      val total = st.credit+x
      {depth:n,credit:total,first:if (st.first<0 and total>=need) n else st.first}
    })
    s.first
  }
  run physicalTailTest = assert({
    val choices = 1.to(3).powerset()
    choices.forall(u => choices.forall(v => Set(false,true).forall(held => {
      val owners = [u,v]
      val ranks = [pageBucket(u,held),pageBucket(v,false)]
      val gains = [1,2,3].foldl([], (xs,d)=>xs.append(ranks.select(r=>r==d).length()))
      0.to(3).forall(need=>{
        val safe = 0.to(3).filter(k => 0.to(1).filter(p=>{
          val users = owners[p]
          not(p==0 and held) and users.size()>0 and users.forall(d=>d<=k)
        }).size()>=need)
        val picked = firstCover(gains,need)
        if (safe.size()==0) picked== -1 else safe.contains(picked) and safe.forall(k=>picked<=k)
      })
    })))
  })
  run rollingCapTest = assert({
    val target = 4608*90/100
    val need = 192+5716-target
    val avg = 5716*85/(64*100)
    val cap = 64*45/100
    val incumbent = low(cap,(need+avg-1)/avg)
    val heavy = range(0,cap).foldl([], (xs,i)=>xs.append(if(i<24) 90 else 66))
    val light = range(0,cap).foldl([], (xs,i)=>xs.append(if(i<24) 60 else 75))
    target==4147 and need==1761 and avg==75 and incumbent==24 and cap==28 and
      24*90+40*66==24*60+4*75+36*85 and
      firstCover(heavy,need)==20 and firstCover(light,need)== -1 and
      need-(24*60+4*75)==21 and firstCover(light,1740)==28
  })
  run nativeSpanTest = assert({
    // Two tensor pages enclose a protected global page. The current native
    // clamp rejects this entire hull. Two individually supported runs fit.
    val selected = Set(0,2)
    val globalPages = Set(1)
    val hull = 0.to(2)
    val interiorGlobal = globalPages.exists(p=>p>0 and p<2)
    val singleCredit = if (interiorGlobal) 0 else hull.exclude(globalPages).size()
    val independentRuns = selected.exclude(globalPages).size()
    singleCredit==0 and independentRuns==2
  })

  // Ordered folds use a non-associative arithmetic oracle. Force a visible
  // adapter and an intermediate observer as negative eligibility controls.
  pure def accum(x: int, y: int): int = (3*x+y)%257
  pure def epi(g: int, u: int): int = (g+1)*u
  run fusionTest = assert(0.to(2).forall(i => 0.to(2).forall(j => {
    val pairs=[(1,i),(2,j),(i+3,j+4)]
    val serialG=pairs.foldl(0,(a,p)=>accum(a,p._1))
    val serialU=pairs.foldl(0,(a,p)=>accum(a,p._2))
    val both=pairs.foldl((0,0),(a,p)=>(accum(a._1,p._1),accum(a._2,p._2)))
    epi(serialG,serialU)==epi(both._1,both._2) and
      epi(serialG,serialU+1)!=epi(both._1,both._2) and
      [serialG,serialU,epi(serialG,serialU)] != [epi(both._1,both._2)]
  })))
  run trafficTest = assert(0.to(64).forall(l =>
    0.to(8).forall(b => l*5*b*17408*4-l*b*17408*4 == l*16*b*17408)) and
    64*16*17408==17*1024*1024 and 64*(3-1)==128)

  pure def actualTiles(rows: int): int = {
    val bm=if(rows==1) 1 else if(rows<=4) 4 else 8
    0.to(31).filter(r=>r<rows).map(r=>r/bm).size()
  }
  run coalescingTest = assert(0.to(16).forall(a => 0.to(16).forall(b => {
    val joined=actualTiles(a+b)
    val split=actualTiles(a)+actualTiles(b)
    joined==(a+b+7)/8 and joined<=split and split<=joined+1
  })) and (actualTiles(4)*2-actualTiles(8))*2*17408*40*28==38993920 and
    actualTiles(4)+actualTiles(5)==actualTiles(9))

  run nextWaveTest = assert(0.to(28).forall(q => {
    val before = actualTiles(4)+actualTiles(4+q)
    val after = actualTiles(8)+actualTiles(q)
    before-after == (if (q%8==0 or q%8>4) 1 else 0)
  }) and 0.to(28).forall(u =>
    0.to(u).forall(q=>actualTiles(8)+actualTiles(q)<actualTiles(4)+actualTiles(q+4))==(u==0)))

  // Guaranteed service envelopes for one otherwise serial decode lane.
  type Quote = {slot: int, firstLo: int, firstHi: int, secondLo: int,
                joinedHi: int, firstDue: int, secondDue: int}
  pure def cutoff(p: Quote): int = {
    val d = low(p.firstDue-p.firstHi, low(p.firstDue,p.secondDue)-p.joinedHi)
    if (p.joinedHi > p.secondLo) low(d,p.slot+p.firstLo+p.secondLo-p.joinedHi) else d
  }
  // Independent oracle advances a clock along both schedules. Compare every
  // sampled arrival with the cutoff, including an infeasible initial slot.
  pure def feasible(p: Quote,t: int): bool = {
    val start = high(p.slot,t)
    val incumbentA = p.slot+p.firstLo
    val incumbentB = high(incumbentA,t)+p.secondLo
    val pair = start+p.joinedHi
    start+p.firstHi<=p.firstDue and pair<=p.firstDue and pair<=p.secondDue and pair<=incumbentB
  }
  run deadlineWindowTest = assert(0.to(2).forall(s => 1.to(2).forall(a =>
    1.to(2).forall(b => 1.to(4).forall(j => 2.to(7).forall(da => Set(3,6).forall(db => {
      val p = {slot:s,firstLo:a,firstHi:a+1,secondLo:b,joinedHi:j,firstDue:da,secondDue:db}
      0.to(7).forall(t => feasible(p,t)==(s<=cutoff(p) and t<=cutoff(p)))
    })))))))

  pure val fixture = {slot:2,firstLo:4,firstHi:4,secondLo:4,joinedHi:6,firstDue:11,secondDue:14}
  // Owner retains the original A, the reservation generation and a fixed
  // cutoff. A partner's published ready evidence is indexed by generation.
  type Owner = {outcome: str, partnerGen: int, currentGen: int, commits: int}
  pure val pending = {outcome:"open",partnerGen:0,currentGen:7,commits:0}
  pure def publish(o: Owner,g: int): Owner =
    if (g==o.currentGen) o.with("partnerGen",g) else o
  pure def dispatch(o: Owner,p: Quote,t: int,compatible: bool): Owner =
    if (o.outcome!="open" or t<p.slot) o
    else {
      val join = o.partnerGen==o.currentGen and compatible and t<=cutoff(p)
      if (join or t>=cutoff(p))
        o.with("outcome",if (join) "joined" else "solo").with("commits",o.commits+1)
      else o
    }
  run ownerOrderTest = assert({
    val p = fixture
    val c = cutoff(p)
    val early = publish(pending,7)
    val cancelled = early.with("currentGen",8)
    val stale = publish(cancelled,7)
    val split = dispatch(pending,p,c,true)
    val joined = dispatch(early,p,c,true)
    c==4 and feasible(p,4) and not(feasible(p,5)) and
      dispatch(early,p,1,true)==early and dispatch(early,p,2,true).outcome=="joined" and
      dispatch(stale,p,c,true).outcome=="solo" and dispatch(early,p,c,false).outcome=="solo" and
      dispatch(publish(split,7),p,c,true).outcome=="solo" and joined.outcome=="joined" and
      dispatch(joined,p,c,true).commits==1 and dispatch(publish(split,7),p,c,true).commits==1 and
      dispatch(early,p,c+1,true).outcome=="solo"
  })

  run noShowTest = assert({
    val p = fixture.with("firstDue",7)
    val hot = [2,3,4,5,6,7,8]
    val tight = fixture.with("firstDue",6)
    // Sliding a timeout on each unrelated message moves it past A's deadline.
    val moving = hot.foldl(4,(d,t) => if (t<=d) t+2 else d)
    val fixed = hot.foldl(pending,(o,t) => dispatch(o,fixture,t,false))
    not(feasible(p,1)) and high(p.slot,1)+p.firstHi<=p.firstDue and
      high(tight.slot,3)+tight.firstHi>tight.firstDue and
      moving+fixture.firstHi>fixture.firstDue and fixed.outcome=="solo" and fixed.commits==1
  })

  // At binary32 value 1, one ULP is 2^-23. The same candidate bit pattern
  // in two batch shapes and an absolute tolerance can accept this difference.
  run qualificationTest = assert({
    val reference = 8388608
    val single = reference+1
    val batched = single
    val observed=(12,40)
    single==batched and (single-reference)*1000 < 8388608 and single!=reference and
      30<observed._2 and observed._2<50
  })
}
