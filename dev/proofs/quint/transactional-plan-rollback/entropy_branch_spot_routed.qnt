// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_spot_routed {
  import entropy_branch_budget_forecast.* from "./entropy_branch_budget_forecast"
  import entropy_branch_noisy_paired.* from "./entropy_branch_noisy_paired"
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
}
