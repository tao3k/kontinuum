// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_prepaid_settlement {
  import entropy_branch_budget_forecast.* from "./entropy_branch_budget_forecast"
  import entropy_branch_noisy_paired.* from "./entropy_branch_noisy_paired"
  import entropy_branch_commission_offer.* from "./entropy_branch_commission_offer"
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
}
