// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module profile_demand_repair {
  import cow_join_park as P from "../async-metal-pipeline/cow_join_park"

  // One structural family. Domains are equality-checked governance classes.
  // Flights live until terminal retirement. There is one issuance per epoch,
  // domain and plan, with no eviction or failed-job reissue inside that epoch.
  type Ticket = {epoch:int, domain:int, plan:int}
  type Wait = {id:int, reg:int, grant:int, job:Ticket}
  type Receipt = {job:Ticket, ok:bool}
  type Use = {wait:Wait, observed:int, grant:int, permitted:bool, validated:bool}
  type S = {head:int, epoch:int, seen:int, readers:Set[int], allowed:Set[int], grants:int->int,
    regs:int->int, waits:int->Wait, phases:int->P::Phase, issued:Set[Ticket],
    pending:Set[Ticket], terminal:Set[Receipt], wakes:List[Wait], uses:List[Use]}
  pure def start(n:int):S = {
    val ids=0.to(n-1)
    {head:1,epoch:1,seen:1,readers:ids,allowed:ids,grants:ids.mapBy(_=>1),regs:ids.mapBy(_=>0),
     waits:Map(),phases:Map(),issued:Set(),pending:Set(),terminal:Set(),wakes:[],uses:[]}
  }
  pure def edit(s:S):S = {...s,head:s.head+1,epoch:s.epoch+1}
  pure def carryEdit(s:S):S = s.with("head",s.head+1)
  pure def catchUp(s:S):S = s.with("seen",s.head)
  pure def changeGrant(s:S,i:int,on:bool):S = {...s,grants:s.grants.set(i,s.grants.get(i)+1),
    allowed:if (on) s.allowed.union(Set(i)) else s.allowed.exclude(Set(i))}
  pure def job(s:S,p:int):Ticket = {epoch:s.epoch,domain:4,plan:p}
  pure def matches(s:S,w:Wait):bool = s.waits.keys().contains(w.id) and s.waits.get(w.id)==w
  pure def finished(s:S,t:Ticket):bool = s.terminal.exists(r=>r.job==t)
  pure def eligible(i:int,p:int):bool = p==0 or p==i+1
  pure def demand(s:S,i:int,p:int):S =
    if (not(eligible(i,p)) or s.seen!=s.head or not(s.allowed.contains(i)) or s.waits.keys().contains(i)) s else {
      val t=job(s,p)
      val w={id:i,reg:s.regs.get(i)+1,grant:s.grants.get(i),job:t}
      {...s,regs:s.regs.set(i,w.reg),waits:s.waits.put(i,w),phases:s.phases.put(i,P::Preparing),
        pending:if (s.issued.contains(t)) s.pending else s.pending.union(Set(t)),issued:s.issued.union(Set(t))}
    }
  pure def cancel(s:S,w:Wait):S = if (matches(s,w))
    {...s,waits:s.waits.keys().exclude(Set(w.id)).mapBy(i=>s.waits.get(i)),phases:s.phases.keys().exclude(Set(w.id)).mapBy(i=>s.phases.get(i))} else s
  pure def retire(s:S,t:Ticket,ok:bool):S = if (s.pending.contains(t))
    {...s,pending:s.pending.exclude(Set(t)),terminal:s.terminal.union(Set({job:t,ok:ok}))} else s

  // Execute the existing join's arm, suspend, claim and link projections.
  // The outer wait identity also binds the repair and the grant registration.
  pure def kernel(s:S,w:Wait):P::S = {...P::start,phase:s.phases.get(w.id),
    key:{...P::original,home:w.id,generation:w.reg}}
  pure def advance(s:S,w:Wait,e:str):S = if (not(matches(s,w))) s else {
    val a=kernel(s,w)
    val b=if(e=="arm") P::arm(a,a.key)
      else if(e=="sleep") P::suspend(a,a.key)
      else if(e=="check" and finished(s,w.job)) P::claim(a,a.key,P::RxOwes)
      else if(e=="signal" and finished(s,w.job)) P::claim(a,a.key,P::PubOwes)
      else if(e=="link") P::link(a,a.key,a.phase) else a
    {...s,phases:s.phases.set(w.id,b.phase),
      wakes:if(b.fifo!=[]) s.wakes.append(w) else s.wakes}
  }
  pure def mayUse(s:S,w:Wait):bool = s.epoch==w.job.epoch and s.seen==s.head and
    s.grants.get(w.id)==w.grant and s.allowed.contains(w.id) and
    s.terminal.contains({job:w.job,ok:true})
  // The home dispatch is an exact-owner use event. A stale wake returns to
  // selection (or full validation on a negative receipt). No stale adoption.
  pure def resume(s:S,w:Wait):S =
    if (not(matches(s,w)) or s.phases.get(w.id)!=P::Linked) s else {
      val cleared=cancel(s,w)
      if (not(mayUse(s,w))) cleared else cleared.with("uses",s.uses.append(
        {wait:w,observed:s.epoch,grant:s.grants.get(w.id),permitted:s.allowed.contains(w.id),
         validated:s.terminal.contains({job:w.job,ok:true})}))
    }
  pure def safe(s:S):bool =
    s.pending.intersect(s.terminal.map(r=>r.job))==Set() and
    s.issued==s.pending.union(s.terminal.map(r=>r.job)) and
    s.terminal.size()==s.terminal.map(r=>r.job).size() and
    s.wakes.length()==s.wakes.indices().map(i=>s.wakes[i]).size() and
    s.uses.length()==s.uses.indices().map(i=>s.uses[i].wait).size() and
    s.uses.indices().forall(i=>{
      val u=s.uses[i]
      u.observed==u.wait.job.epoch and u.grant==u.wait.grant and u.permitted and u.validated
    })
  pure def events(s:S,w:Wait,es:List[str]):S = es.foldl(s,(v,e)=>advance(v,w,e))
  pure def settle(s:S,w:Wait):S = resume(events(s,w,["arm","check","sleep","link"]),w)
  pure val seed=demand(start(64),7,0)
  pure val first=seed.waits.get(7)
  pure val pair=demand(seed,23,0)
  pure val peer=pair.waits.get(23)

  run quietEpochTest=assert({
    val asleep=range(0,12).foldl(start(64),(s,_)=>edit(s))
    val current=catchUp(asleep)
    val two=demand(demand(current,7,0),23,0)
    asleep.issued==Set() and asleep.waits==Map() and demand(asleep,7,0)==asleep and
      two.waits.keys().size()==2 and two.issued==Set(job(current,0)) and two.regs.get(63)==0 and demand(current,23,8)==current and
      demand(current,7,8).pending==Set(job(current,8))
  })
  run peerSurvivesCancelTest=assert({
    val switched=demand(cancel(pair,first),7,0)
    val replacement=switched.waits.get(7)
    val done=retire(switched,peer.job,true)
    val a=settle(done,peer)
    val b=settle(a,replacement)
    switched.issued==Set(peer.job) and replacement!=first and
      cancel(switched,first)==switched and settle(done,first)==done and safe(b) and
      b.uses.length()==2 and b.wakes.length()==2 and resume(b,peer)==b and
      retire(b,peer.job,false)==b
  })
  run receiptAfterEditTest=assert({
    val fresh=catchUp(edit(pair))
    val newFlight=demand(fresh,31,0)
    val w=newFlight.waits.get(31)
    val old=retire(newFlight,first.job,true)
    val bad=settle(settle(old,first),peer)
    val ok=settle(retire(bad,w.job,true),w)
    old.pending==Set(w.job) and bad.uses==[] and safe(ok) and ok.uses.length()==1 and
      ok.uses[0].wait==w and retire(ok,first.job,true)==ok and
      retire(newFlight,{...first.job,domain:9},true)==newFlight and
      retire(newFlight,{...first.job,plan:8},true)==newFlight
  })
  run checkedCarryTest=assert({
    val ready=retire(pair,first.job,true)
    val moved=carryEdit(ready)
    val qualified=catchUp(moved)
    val resumed=settle(qualified,first)
    val reset=catchUp(edit(qualified))
    moved.head!=moved.epoch and settle(moved,first).uses==[] and
      demand(moved,31,0)==moved and resumed.uses.length()==1 and
      demand(qualified,31,0).issued==Set(first.job) and settle(reset,first).uses==[]
  })
  run grantAndNegativeReceiptTest=assert({
    val ready=retire(pair,first.job,true)
    val deny=changeGrant(ready,7,false)
    val restored=changeGrant(deny,7,true)
    val stale=settle(restored,first)
    val rejoin=demand(stale,7,0)
    val done=settle(settle(rejoin,rejoin.waits.get(7)),peer)
    val failed=settle(retire(pair,first.job,false),first)
    settle(deny,first).uses==[] and stale.uses==[] and safe(done) and
      done.uses.length()==2 and failed.uses==[] and not(failed.waits.keys().contains(7))
  })

  // Enumerate every merge of three reader steps and two publisher steps,
  // preserving both local orders. Cut is the first instant home can link.
  pure val orders=0.to(4).powerset().filter(xs=>xs.size()==3)
  pure def race(rs:Set[int],n:int,recheck:bool):S =
    range(0,n).foldl({s:seed,r:0,p:0},(v,i)=>
      if(rs.contains(i)) {...v,s:advance(v.s,first,["arm",if(recheck) "check" else "skip","sleep"][v.r]),r:v.r+1}
      else {...v,s:if(v.p==0) retire(v.s,first.job,true) else advance(v.s,first,"signal"),p:v.p+1}).s
  run parkRaceTest=assert(orders.size()==10 and orders.forall(o=>{
    val end=race(o,5,true)
    val done=resume(events(end,first,["link","link"]),first)
    0.to(5).forall(i=>safe(race(o,i,true))) and safe(done) and done.uses.length()==1 and
      done.wakes==[first] and settle(done,first)==done
  }))
  run lostWakeControlTest=assert({
    val stranded=race(Set(2,3,4),5,false)
    stranded.phases.get(7)==P::Parked and finished(stranded,first.job) and
      resume(advance(stranded,first,"link"),first)==stranded
  })
  // Adversarial edits and permission ABA at every cut, including after link.
  run changeBeforeUseTest=assert(orders.forall(o=>0.to(5).forall(i=>{
    val a=race(o,i,true)
    val ready=events(retire(a,first.job,true),first,["arm","check","signal","link"])
    val changed=edit(ready)
    val revoked=changeGrant(changeGrant(ready,7,false),7,true)
    ready.phases.get(7)==P::Linked and mayUse(ready,first) and
      resume(changed,first).uses==[] and resume(revoked,first).uses==[] and
      not(mayUse(changed,first)) and not(mayUse(revoked,first))
  })))

  // Independent offline oracle on three overlapping repair ids.
  type Ledger = {owned:Set[int], left:int->int}
  pure val plans=0.to(2)
  pure def stepCost(b:Ledger,row:Set[int],high:bool):Ledger =
    if(b.owned.intersect(row)!=Set()) b else {
      val k=row.fold(-1,(v,i)=>if(v<0) i else if(b.left.get(i)<b.left.get(v)
        or (b.left.get(i)==b.left.get(v) and (if(high) i>v else i<v))) i else v)
      val debit=b.left.get(k)
      {owned:b.owned.union(Set(k)),left:plans.mapBy(i=>b.left.get(i)-(if(row.contains(i)) debit else 0))}
    }
  pure def cost(xs:Set[int],c:int->int):int=xs.fold(0,(v,i)=>v+c.get(i))
  pure def solve(ms:List[Set[int]],c:int->int,high:bool):Set[int]=
    ms.foldl({owned:Set(),left:c},(b,row)=>stepCost(b,row,high)).owned
  pure def covers(xs:Set[int],ms:List[Set[int]]):bool=
    ms.indices().forall(i=>xs.intersect(ms[i])!=Set())
  run menuOracleTest=assert({
    val rows=plans.powerset().exclude(Set(Set()))
    val portfolios=plans.powerset()
    val c=Map(0->2,1->1,2->3)
    rows.forall(a=>rows.forall(b=>rows.forall(d=>{
      val ms=[a,b,d]
      val f=ms.foldl(0,(v,r)=>if(r.size()>v) r.size() else v)
      Set(true,false).forall(high=>{
        val picks=solve(ms,c,high)
        covers(picks,ms) and portfolios.filter(p=>covers(p,ms)).forall(p=>cost(picks,c)<=f*cost(p,c))
      })
    })))
  })
  run adviceAndFirmControlTest=assert({
    val c=plans.mapBy(_=>1)
    val trace=[plans,Set(1,2),Set(2)]
    val correct=solve(trace,c,true)
    val wrong=solve(trace,c,false)
    // Five announced readers. If four cancel before committing, a global
    // purchase costs ten for a realized demand worth two under private repair.
    val announced=0.to(4)
    val firm=announced.exclude(1.to(4))
    correct==Set(2) and wrong==plans and announced.size()*2==10 and firm.size()*2==2
  })
}
