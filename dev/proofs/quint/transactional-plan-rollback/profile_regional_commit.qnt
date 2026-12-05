// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module profile_regional_commit {
  pure val region=0.to(5)
  pure val worlds=Set(true,false)
  pure def left(c:bool):Set[int]=if(c) Set(0,1) else Set(2)
  pure def right(c:bool):Set[int]=if(c) Set(3) else Set(4,5)
  pure def demand(c:bool):Set[int]=left(c).union(right(c))
  // 6 and 9 are rival regional repairs. 7 crosses to outside row 8.
  // 10 is the challenger: one private job can discharge two certified rows.
  pure def effects(j:int):Set[int]=if(j==6 or j==9) region
    else if(j==7) Set(1,2,8) else if(j==10) Set(0,3) else Set(j)
  pure def served(js:Set[int]):Set[int]=js.fold(Set(),(s,j)=>s.union(effects(j)))
  pure def price(j:int,g:int):int=if(j==6 or j==9) g else if(j==7) 3 else 2
  pure def bill(js:Set[int],g:int):int=js.fold(0,(v,j)=>v+price(j,g))
  pure def options(abort:bool):Set[Set[int]]=
    worlds.map(c=>demand(c)).union(if(abort) Set(Set()) else Set())
  pure def boundary(pool:Set[int],zone:Set[int],possibleOutside:Set[int]):Set[int]=
    pool.filter(j=>effects(j).intersect(zone)!=Set() and effects(j).intersect(possibleOutside)!=Set())
  pure val bridges=boundary(0.to(9),region,Set(8))
  pure def cheap(ps:Set[int],g:int):Set[Set[int]]=ps.powerset().filter(p=>bill(p,g)<g)
  pure def exact(ws:Set[Set[int]],ps:Set[int],free:Set[int],g:int):bool=
    ws.forall(rows=>cheap(ps,g).forall(p=>not(rows.subseteq(served(p.union(free))))))
  pure def rowPair(c:bool):Set[int]=if(c) Set(0,3) else Set(4,5)
  pure def rowProof(rows:Set[int],support:Set[int],ps:Set[int],free:Set[int],g:int):bool=
    support.size()==2 and support.subseteq(rows) and support.intersect(served(free))==Set() and
    ps.forall(j=>2*effects(j).intersect(support).size()<=price(j,g)) and g<=4

  // Global oracle enumerates every available purchase and uses actual row coverage.
  pure def opt(pool:Set[int],rows:Set[int],must:Set[int],g:int):int=
    pool.powerset().filter(p=>must.subseteq(p) and rows.subseteq(served(p)))
      .fold(-1,(v,p)=>if(v<0 or bill(p,g)<v) bill(p,g) else v)
  run regionalGlobalOracleTest=assert({
    val inside=options(false)
    val pool=0.to(8)
    bridges==Set(7) and exact(inside,region,bridges,4) and not(exact(inside,region,bridges,5)) and
      inside.forall(rows=>Set(Set(),Set(8)).forall(out=>{
        val allRows=rows.union(out)
        opt(pool,allRows,Set(6),4)==opt(pool,allRows,Set(),4)
      })) and
      // Only the bridge can serve the external demand in this allowed exterior.
      inside.forall(rows=>{
        val allRows=rows.union(Set(8))
        val pinned=pool.exclude(Set(8))
        opt(pinned,allRows,Set(),5)==7 and opt(pinned,allRows,Set(6),5)==8
      }) and exact(inside,region,Set(),5)
  })
  pure def premium(g:int,floor:int):int=if(g>floor) g-floor else 0
  run regionalPremiumTest=assert({
    val pool=0.to(8)
    val pinned=pool.exclude(Set(8))
    options(false).forall(rows=>{
      val ext=rows.union(Set(8))
      // When outside row 8 has its own cheap repair, price 5 still ties the
      // full optimum. When only 7 serves outside, the additive bound is tight.
      opt(pool,ext,Set(6),5)==opt(pool,ext,Set(),5) and
        0.to(8).forall(g=>{
          val extra=premium(g,4)
          opt(pinned,ext,Set(6),g)==opt(pinned,ext,Set(),g)+extra and
          opt(pool,rows,Set(6),g)<=opt(pool,rows,Set(),g)+extra
        })
    })
  })
  run regionalScopeTest=assert({
    val independent=worlds.map(a=>worlds.map(b=>left(a).union(right(b)))).flatten()
    val cheap4=cheap(region,4)
    val real=options(false)
    real.size()==2 and real.fold(region,(a,r)=>a.intersect(r))==Set() and
      independent.size()==4 and not(exact(independent,region,bridges,4)) and
      not(exact(options(true),region,bridges,4)) and not(exact(Set(Set(0)),region,bridges,4)) and
      cheap4.size()==7 and cheap(region,5).size()==22 and
      real.size()*cheap4.size()==14 and real.size()*bridges.powerset().size()*region.powerset().size()==256
  })
  run regionalPairProofTest=assert({
    worlds.forall(c=>rowProof(demand(c),rowPair(c),region,bridges,4)) and
      not(rowProof(demand(true),Set(0),region,bridges,4)) and
      not(rowProof(demand(true),Set(0,4),region,bridges,4)) and
      not(rowProof(demand(true),Set(0,1),region,bridges,4)) and
      not(rowProof(demand(true),rowPair(true),region.union(Set(10)),bridges,4)) and
      not(exact(options(false),region.union(Set(10)),bridges,4)) and
      exact(Set(demand(false)),region.union(Set(10)),bridges,4)
  })

  type Scope={pool:int,domain:int,head:int, grant:int, pricing:int}
  type Ticket={at:Scope, plan:int, serial:int, units:int}
  type Owner={root:int,scope:Scope,seen:int,allowed:bool,canAbort:bool,tariff:int,capacity:int,
    initial:int,funds:int,issued:Set[Ticket],pending:Set[Ticket],retired:Set[Ticket],serial:int}
  type Quote={at:Scope,plan:int,wasPaid:Set[int],verified:bool}
  pure def start(funds:int,slots:int):Owner={root:0,scope:{pool:1,domain:4,head:1,grant:1,pricing:1},seen:1,
    allowed:true,canAbort:false,tariff:4,capacity:slots,initial:funds,funds:funds,
    issued:Set(),pending:Set(),retired:Set(),serial:0}
  pure def paid(s:Owner):Set[int]=s.issued.filter(t=>t.at==s.scope).map(t=>t.plan)
  pure def eligible(s:Owner):bool=s.allowed and s.seen==s.scope.head
  // Quote is minted by the checker. The model supplies row witnesses only.
  pure def quote(s:Owner,p:int):Quote={
    val ps=region.union(Set(if(p==6) 9 else 6))
    val free=bridges.union(paid(s))
    val checked=eligible(s) and Set(6,9).contains(p) and not(s.canAbort) and
      worlds.forall(c=>rowProof(demand(c),rowPair(c),ps,free,s.tariff))
    {at:s.scope,plan:p,wasPaid:paid(s),verified:checked}
  }
  pure def charge(s:Owner,p:int):Owner={
    val units=price(p,s.tariff)
    if(not(eligible(s)) or paid(s).contains(p) or s.funds<units or s.pending.size()>=s.capacity) s else {
      val t={at:s.scope,plan:p,serial:s.serial+1,units:units}
      {...s,root:s.root+1,funds:s.funds-units,serial:t.serial,issued:s.issued.union(Set(t)),pending:s.pending.union(Set(t))}
    }
  }
  pure def currentFloor(s:Owner,q:Quote):bool={
    val extra=paid(s).exclude(q.wasPaid)
    val given=served(bridges.union(q.wasPaid))
    q.wasPaid.subseteq(paid(s)) and served(extra).intersect(region).subseteq(given)
  }
  pure def issue(s:Owner,q:Quote):Owner=
    if(q.verified and q.at==s.scope and currentFloor(s,q)) charge(s,q.plan) else s
  pure def normal(s:Owner,p:int):Owner=
    if(region.union(Set(7,8)).contains(p)) charge(s,p) else s
  pure def retire(s:Owner,t:Ticket):Owner=if(s.pending.contains(t))
    {...s,root:s.root+1,pending:s.pending.exclude(Set(t)),retired:s.retired.union(Set(t))} else s
  pure def edit(s:Owner,abort:bool):Owner={...s,root:s.root+1,scope:s.scope.with("head",s.scope.head+1),canAbort:abort}
  pure def catchUp(s:Owner):Owner={...s,root:s.root+1,seen:s.scope.head}
  pure def grant(s:Owner,on:bool):Owner={...s,root:s.root+1,scope:s.scope.with("grant",s.scope.grant+1),allowed:on}
  pure def reprice(s:Owner,v:int):Owner={...s,root:s.root+1,scope:s.scope.with("pricing",s.scope.pricing+1),tariff:v}
  pure def safe(s:Owner):bool=s.funds>=0 and s.pending.size()<=s.capacity and
    s.funds+s.issued.fold(0,(v,t)=>v+t.units)==s.initial and
    s.issued==s.pending.union(s.retired) and s.pending.intersect(s.retired)==Set() and
    s.serial==s.issued.size() and s.issued.map(t=>t.serial).size()==s.issued.size()
  // Computation of the candidate root and its publication are separate.
  // A failed publication leaves the observed ledger available for a fresh attempt.
  type Attempt={expected:int,pool:int,next:Owner}
  pure def sample(s:Owner,q:Quote):Attempt=
    {expected:s.root,pool:s.scope.pool,next:issue(s,q)}
  pure def publish(s:Owner,a:Attempt):Owner=
    if(a.expected==s.root and a.pool==s.scope.pool) a.next else s
  pure val initOwner=start(12,2)
  pure val first=quote(initOwner,6)
  pure val twin=quote(initOwner,9)
  pure val accepted=issue(initOwner,first)
  pure val ticket={at:initOwner.scope,plan:6,serial:1,units:4}
  run regionalTwinTest=assert({
    val a=accepted
    val b=issue(initOwner,twin)
    val naive=charge(a,9)
    first.verified and twin.verified and a.funds==8 and b.funds==8 and
      issue(a,twin)==a and issue(b,first)==b and not(quote(a,9).verified) and
      naive.funds==4 and safe(naive) and safe(a) and safe(b) and
      issue(a,first)==a and issue(naive,twin)==naive
  })
  run regionalConcurrentCarryTest=assert({
    val crossing=normal(initOwner,7)
    val ext=normal(initOwner,8)
    val priv=normal(initOwner,0)
    paid(issue(crossing,first))==Set(7,6) and paid(issue(ext,first))==Set(8,6) and
      issue(priv,first)==priv and not(quote(priv,6).verified) and
      issue(accepted,twin)==accepted
  })
  run regionalFundsAndSlotTest=assert({
    val tight=normal(start(6,2),7)
    val one=normal(start(12,1),8)
    val old={at:one.scope,serial:1,plan:8,units:2}
    val freed=retire(one,old)
    currentFloor(tight,first) and issue(tight,first)==tight and issue(one,first)==one and
      paid(issue(freed,first))==Set(8,6) and issue(freed,first).funds==6 and
      freed.funds==one.funds and retire(freed,old)==freed and safe(issue(freed,first))
  })
  run regionalFenceTest=assert({
    val changed=edit(initOwner,true)
    val revoked=grant(initOwner,false)
    val restored=grant(revoked,true)
    val costly=reprice(initOwner,5)
    val after=catchUp(edit(accepted,false))
    val newJob=issue(after,quote(after,6))
    val returned=retire(newJob,ticket)
    val current={at:after.scope,plan:6,serial:2,units:4}
    issue(initOwner,first.with("at",first.at.with("pool",2)))==initOwner and
      issue(initOwner,first.with("at",first.at.with("domain",5)))==initOwner and
      issue(changed,first)==changed and not(quote(changed,6).verified) and
      not(quote(catchUp(changed),6).verified) and issue(restored,first)==restored and
      not(quote(revoked,6).verified) and issue(costly,first)==costly and not(quote(costly,6).verified) and
      newJob.pending==Set(ticket,current) and returned.pending==Set(current) and
      retire(returned,ticket)==returned and retire(returned,current.with("serial",1))==returned and safe(returned)
  })
  run regionalPublishRaceTest=assert({
    val a=sample(initOwner,first)
    val b=sample(initOwner,twin)
    val winner=publish(initOwner,a)
    val crossed=normal(initOwner,7)
    val changed=edit(initOwner,true)
    val filled=normal(start(12,1),8)
    val fullSample=sample(filled,first)
    val afterRetire=retire(filled,{at:filled.scope,serial:1,plan:8,units:2})
    Set(a,b).forall(x=>Set(a,b).forall(y=>{
      val state=publish(initOwner,x)
      publish(state,y)==state and safe(state) and state.issued.size()==1
    })) and publish(winner,sample(winner,twin))==winner and
      publish(crossed,a)==crossed and paid(publish(crossed,sample(crossed,first)))==Set(6,7) and
      publish(changed,a)==changed and publish(afterRetire,fullSample)==afterRetire and
      paid(publish(afterRetire,sample(afterRetire,first)))==Set(6,8)
  })

}
