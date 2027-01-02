// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module continuation_choice_elimination {
  // World ids use global choice positions. Positive rows are projected tuples.
  type F = {keys:Set[int],rows:Set[int]}
  pure def bit(w:int,k:int):bool=(w/(2^k))%2==1
  pure def project(w:int,ks:Set[int]):int=ks.fold(0,(r,k)=>if(bit(w,k)) r+2^k else r)
  pure def cube(ks:Set[int]):Set[int]=ks.fold(Set(0),(ws,k)=>ws.union(ws.map(w=>w+2^k)))
  pure def holds(f:F,w:int):bool=f.rows.contains(project(w,f.keys))
  pure def scope(fs:List[F]):Set[int]=fs.foldl(Set(),(ks,f)=>ks.union(f.keys))
  pure def accepts(fs:List[F],w:int):bool=fs.indices().forall(i=>holds(fs[i],w))
  pure def rel(ks:Set[int],rows:Set[int]):F={keys:ks,rows:rows}
  pure def incident(fs:List[F],k:int,on:bool):List[F]=
    fs.foldl([], (xs,f)=>if(f.keys.contains(k)==on) xs.append(f) else xs)
  pure def takeStep(fs:List[F],k:int):List[F]={
    val use=incident(fs,k,true)
    val keep=scope(use).exclude(Set(k))
    val rows=cube(keep).filter(w=>accepts(use,w) or accepts(use,w+2^k))
    incident(fs,k,false).append(rel(keep,rows))
  }
  type Plan={scopes:List[Set[int]],peak:int,visits:int}
  pure def dry(fs:List[F],order:List[int]):Plan=order.foldl(
    {scopes:fs.foldl([], (xs,f)=>xs.append(f.keys)),peak:fs.foldl(0,(a,f)=>if(f.keys.size()>a) f.keys.size() else a),visits:0},(s,k)=>{
      val touched=s.scopes.foldl(Set(),(ks,v)=>if(v.contains(k)) ks.union(v) else ks)
      val remain=s.scopes.foldl([],(xs,v)=>if(v.contains(k)) xs else xs.append(v))
      val leftKeys=touched.exclude(Set(k))
      val width=leftKeys.size()+1
      {scopes:remain.append(leftKeys),peak:if(width>s.peak) width else s.peak,visits:s.visits+2^width}
    })
  type Msg=Unknown | Known(F)
  pure def build(fs:List[F],bound:Set[int],order:List[int],cap:int):Msg={
    val p=dry(fs,order)
    val residual=p.scopes.foldl(Set(),(ks,s)=>ks.union(s))
    if(p.peak>cap or bound.size()>cap or order.indices().exists(i=>bound.contains(order[i])) or
      not(residual.subseteq(bound))) Unknown else {
      val final=order.foldl(fs,(current,k)=>takeStep(current,k))
      Known(rel(bound,cube(bound).filter(w=>accepts(final,w))))
    }
  }
  type Answer=NeedCheck | Possible | Impossible
  pure def ask(m:Msg,local:F):Answer=match m {
    | Unknown => NeedCheck
    | Known(f) => if(not(local.keys.subseteq(f.keys))) NeedCheck else
      if(f.rows.exists(w=>holds(local,w))) Possible else Impossible
  }
  // Enumerates complete worlds independently of takeStep and cube.
  pure def oracle(fs:List[F],local:F,n:int):bool=
    0.to(2^n-1).exists(w=>holds(local,w) and accepts(fs,w))
  pure def pair(i:int,j:int,m:int):F={
    val ks=Set(i,j)
    rel(ks,cube(ks).filter(w=>bit(m,(if(bit(w,i)) 1 else 0)+(if(bit(w,j)) 2 else 0))))
  }
  run choiceOracleTest=assert({
    val masks=0.to(15)
    val disjointBlock=rel(Set(),Set())
    build([disjointBlock,pair(0,1,9)],Set(0),[1],2)==Known(rel(Set(0),Set())) and
    masks.forall(a=>masks.forall(b=>{
      val fs=[pair(0,1,a),pair(1,2,b)]
      val summary=build(fs,Set(0,2),[1],3)
      val direct=0.to(7).filter(w=>accepts(fs,w)).map(w=>project(w,Set(0,2)))
      summary==Known(rel(Set(0,2),direct)) and
        Set(0,1,5,9,15).forall(p=>{
          val local=pair(0,2,p)
          (ask(summary,local)==Possible)==oracle(fs,local,3)
        })
    }))
  })
  run choiceSeparatorTest=assert({
    // Both choices may occur separately. The exterior requires equality.
    val equality=[pair(0,1,9)]
    val opposite=pair(0,1,6)
    val exact=build(equality,Set(0,1),[],2)
    val lost=build(equality,Set(0),[1],2)
    val independent=Set(0,1).forall(k=>build(equality,Set(k),[1-k],2)==Known(rel(Set(k),cube(Set(k)))))
    independent and ask(exact,opposite)==Impossible and not(oracle(equality,opposite,2)) and
      ask(lost,opposite)==NeedCheck and build(equality,Set(0,1),[1],2)==Unknown and
      build(equality,Set(0),[],2)==Unknown and ask(Unknown,opposite)==NeedCheck
  })
  run choiceOrderTest=assert({
    val star=range(1,9).foldl([], (xs,i)=>xs.append(pair(0,i,9)))
    val leaves=range(1,9).append(0)
    val hub=[0].concat(range(1,9))
    dry(star,leaves).peak==2 and dry(star,hub).peak==9 and
      build(star,Set(),leaves,2)==Known(rel(Set(),Set(0))) and build(star,Set(),hub,2)==Unknown
  })
  run choiceChainTest=assert({
    val fs=range(0,15).foldl([], (xs,i)=>xs.append(pair(i,i+1,if(i==7) 6 else 9)))
    val order=range(0,6).concat(range(0,7).foldl([], (xs,i)=>xs.append(15-i)))
    val bd=Set(6,7,8)
    val p=dry(fs,order)
    val answer=build(fs,bd,order,3)
    // (0,0,1) and (1,1,0). Every other bit is determined from the two ends.
    val expected=Set(2^8,2^6+2^7)
    val shapes=order.foldl(fs,(cur,k)=>takeStep(cur,k)).foldl([], (xs,f)=>xs.append(f.keys))
    p.visits==52 and p.peak==2 and shapes==p.scopes and answer==Known(rel(bd,expected)) and
      build(fs,bd,order,2)==Unknown and 0.to(255).forall(m=>{
        val candidate=rel(bd,cube(bd).filter(w=>bit(m,w/64)))
        (ask(answer,candidate)==Possible)==(bit(m,4) or bit(m,3))
      })
  })
  // Current identity is supplied by the governed index owner. The external
  // portfolio dependency can change even with the same VM and Profile family.
  type Key={domain:int,fragment:int,port:int,mode:int,law:int,outsideCoverage:int,schema:List[int]}
  type Pub={key:Key,at:int,table:Msg}
  type Receipt={pub:Pub,who:int,registration:int,grant:int,profile:int,local:F}
  pure def consume(r:Receipt,want:Key,currentCut:int,reader:int,generation:int,grant:int,
      profile:int,local:F,live:bool):Answer={
    val valid=r.pub.key==want and r.pub.at==currentCut and r.who==reader and r.registration==generation and
      r.grant==grant and r.profile==profile and r.local==local and live
    if(valid) ask(r.pub.table,local) else NeedCheck
  }
  run choiceDeliveryTest=assert({
    val key={domain:2,fragment:1,port:3,mode:0,law:5,outsideCoverage:9,schema:[0,1]}
    val local=pair(0,1,9)
    val r={pub:{key:key,at:4,table:build([local],Set(0,1),[],2)},
      who:8,registration:1,grant:2,profile:3,local:local}
    consume(r,key,4,8,1,2,3,local,true)==Possible and
      Set(key.with("domain",3),key.with("fragment",2),key.with("port",2),key.with("mode",1),
        key.with("law",6),key.with("outsideCoverage",10),key.with("schema",[1,0])).forall(k=>
          consume(r,k,4,8,1,2,3,local,true)==NeedCheck) and
      consume(r,key,5,8,1,2,3,local,true)==NeedCheck and consume(r,key,4,8,2,2,3,local,true)==NeedCheck and
      consume(r,key,4,8,1,3,3,local,true)==NeedCheck and consume(r,key,4,9,1,2,3,local,true)==NeedCheck and
      consume(r,key,4,8,1,2,3,local,false)==NeedCheck and consume(r,key,4,8,1,2,4,local,true)==NeedCheck and
      consume(r,key,4,8,1,2,3,pair(0,1,6),true)==NeedCheck
  })
  pure def updateNegative(old:Set[int],fresh:Set[int],local:Set[int]):bool=
    fresh.exclude(old).intersect(local)!=Set()
  run choiceDeltaTest=assert({
    val rows=Set(0,1,2)
    val tables=rows.powerset()
    tables.forall(old=>tables.forall(fresh=>tables.forall(local=>
      old.intersect(local)!=Set() or
        updateNegative(old,fresh,local)==(fresh.intersect(local)!=Set())))) and
      tables.forall(a=>tables.forall(b=>a==b or rows.exists(v=>a.contains(v)!=b.contains(v))))
  })
  run choiceMultiplicityTest=assert({
    val f=rel(Set(0,1),Set(0,2))
    val once=f.with("rows",Set(0))
    val gone=f.with("rows",Set())
    val bd=Set(0)
    val m=build([f],bd,[1],2)
    val after=build([once],bd,[1],2)
    val last=build([gone],bd,[1],2)
    m==Known(rel(bd,Set(0))) and m==after and last==Known(rel(bd,Set())) and
      project(2,bd)==0
  })
  // One remaining bit per boundary valuation, not one bit per hidden derivation.
  type Verdict=Inconsistent | MustHit | MustMiss | Undetermined
  pure def infer(universe:Set[int],yes:Set[Set[int]],no:Set[Set[int]],query:Set[int]):Verdict={
    val permitted=universe.exclude(no.flatten())
    if(yes.exists(p=>p.intersect(permitted)==Set())) Inconsistent
    else if(permitted.intersect(query)==Set()) MustMiss
    else if(yes.exists(p=>p.intersect(permitted).subseteq(query))) MustHit else Undetermined
  }
  pure def fits(world:Set[int],yes:Set[Set[int]],no:Set[Set[int]]):bool=
    yes.forall(p=>p.intersect(world)!=Set()) and no.forall(p=>p.intersect(world)==Set())
  pure def classify(worlds:Set[Set[int]],query:Set[int]):Verdict=
    if(worlds==Set()) Inconsistent else if(worlds.forall(w=>w.intersect(query)!=Set())) MustHit
    else if(worlds.forall(w=>w.intersect(query)==Set())) MustMiss else Undetermined
  run choiceEvictedOracleTest=assert({
    val cells=Set(0,1,2)
    val probes=cells.powerset()
    probes.forall(a=>probes.forall(b=>0.to(3).forall(mask=>{
      val yes=(if(bit(mask,0)) Set(a) else Set()).union(if(bit(mask,1)) Set(b) else Set())
      val no=(if(bit(mask,0)) Set() else Set(a)).union(if(bit(mask,1)) Set() else Set(b))
      val possible=probes.filter(w=>fits(w,yes,no))
      probes.forall(q=>infer(cells,yes,no,q)==classify(possible,q))
    })))
  })
  run choiceEvictedWitnessTest=assert({
    val cells=0.to(3)
    val p=Set(0,1,2)
    val negative=Set(0,2)
    val extra=Set(0,3)
    val pos=Set(p)
    val neg=Set(negative)
    val upper=cells.exclude(negative)
    val lower=upper.exclude(extra)
    val proposals=cells.powerset()
    val definite=proposals.filter(q=>infer(cells,pos,neg,q)==MustHit)
    val excluded=proposals.filter(q=>infer(cells,pos,neg,q)==MustMiss)
    infer(cells,pos,neg,Set(1))==MustHit and infer(cells,pos,neg,Set(2))==MustMiss and
      proposals.size()==16 and definite.size()==8 and excluded.size()==4 and
      infer(cells,pos,neg,extra)==Undetermined and fits(upper,pos,neg) and fits(lower,pos,neg) and
      upper.intersect(extra)!=Set() and lower.intersect(extra)==Set() and
      infer(cells,Set(Set(0,1),Set(1,2)),Set(),Set(1))==Undetermined and
      infer(cells,Set(Set(1)),Set(Set(1)),extra)==Inconsistent
  })
  type Prior={key:Key,cut:int,probe:Set[int],hit:bool,evidence:str}
  pure def supported(o:Prior):bool=o.evidence=="exact" or
    (o.hit and o.evidence=="witness") or (not(o.hit) and o.evidence=="upperBound")
  pure def qualifiedBook(k:Key,rev:int,obs:Set[Prior],cells:Set[int],q:Set[int]):Verdict={
    if(not(q.subseteq(cells)) or obs.exists(o=>o.key!=k or o.cut!=rev or not(supported(o)) or
      not(o.probe.subseteq(cells)))) Inconsistent
    else infer(cells,obs.filter(o=>o.hit).map(o=>o.probe),obs.filter(o=>not(o.hit)).map(o=>o.probe),q)
  }
  run choiceEvictedScopeTest=assert({
    val k={domain:2,fragment:1,port:0,mode:0,law:5,outsideCoverage:9,schema:[0,1]}
    val a={key:k,cut:5,probe:Set(0,1,2),hit:true,evidence:"witness"}
    val b={key:k,cut:5,probe:Set(0,2),hit:false,evidence:"upperBound"}
    val q=Set(1)
    val cells=0.to(3)
    qualifiedBook(k,5,Set(a,b),cells,q)==MustHit and
      qualifiedBook(k,5,Set(a,b.with("cut",4)),cells,q)==Inconsistent and
      qualifiedBook(k,5,Set(a,b.with("key",k.with("mode",1))),cells,q)==Inconsistent and
      qualifiedBook(k,5,Set(a.with("evidence","upperBound"),b),cells,q)==Inconsistent and
      qualifiedBook(k,5,Set(a,b.with("evidence","witness")),cells,q)==Inconsistent and
      qualifiedBook(k,5,Set(a.with("evidence","hint"),b),cells,q)==Inconsistent
  })

}
