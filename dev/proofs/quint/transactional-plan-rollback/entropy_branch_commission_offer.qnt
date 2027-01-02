// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_commission_offer {
  import clause_suffix_rejoin as Rejoin from "./clause_suffix_rejoin"
  import entropy_branch_budget_forecast.* from "./entropy_branch_budget_forecast"
  import entropy_branch_noisy_paired.* from "./entropy_branch_noisy_paired"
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
}
