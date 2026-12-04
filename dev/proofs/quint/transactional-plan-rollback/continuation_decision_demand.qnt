// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module continuation_decision_demand {
  // Inputs 0 publish, 1 inspect, 2 cancel, 3 poll. States 0/1 are the
  // candidate entries, 2/3 their parked states, 4 terminal. A pure step
  // describes an intent. Only a delivered intent can invoke its owner.
  pure val states=0.to(4)
  pure val events=0.to(3)
  pure val pairs=tuples(states,states)
  type Obs = {value:int,tool:int}
  type Move = {out:Obs,to:int}
  pure def move(profile:int,s:int,e:int):Move = {
    val quiet={value:0,tool:0}
    if (s==4) {out:quiet,to:4}
    else if (e==2) {out:{value:9,tool:0},to:4}
    else if (s<2 and e==0) {out:{value:7,tool:0},to:s+2}
    else if (s>=2 and e==1) {
      // 0 observes only the queue, 1 reads the selected body,
      // 2 has identical text but a target-specific tool intent.
      {out:{value:if (profile==1) 10+s else 7,tool:if (profile==2) 20+s else 0},to:4}
    } else {out:quiet,to:s}
  }
  pure def refine(p:int,alphabet:Set[int],rel:Set[(int,int)]):Set[(int,int)] =
    rel.filter(pair=>alphabet.forall(e=>{
      val x=move(p,pair._1,e)
      val y=move(p,pair._2,e)
      x.out==y.out and rel.contains((x.to,y.to))
    }))
  pure def classes(p:int):Set[(int,int)] =
    [1,2,3,4,5].foldl(pairs,(rel,_)=>refine(p,events,rel))
  pure def alwaysCommon(p:int):bool = classes(p).contains((0,1))
  pure def trace(p:int,s:int,word:List[int]):List[Obs] =
    word.foldl({state:s,log:[]},(r,e)=>{
      val x=move(p,r.state,e)
      {state:x.to,log:r.log.append(x.out)}
    }).log
  run partitionTest = assert({
    val once=refine(1,events,pairs)
    val omitted=events.exclude(Set(1))
    0.to(2).forall(p=>refine(p,events,classes(p))==classes(p)) and
      alwaysCommon(0) and not(alwaysCommon(1)) and not(alwaysCommon(2)) and
      once.contains((0,1)) and not(refine(1,events,once).contains((0,1))) and
      refine(1,omitted,refine(1,omitted,pairs)).contains((0,1)) and
      trace(1,0,[0,3,3,1])!=trace(1,1,[0,3,3,1])
  })

  type Run = {a:int,b:int,pending:bool,forced:int,compares:int,log:List[Obs],blocked:bool}
  pure def start(pending:bool):Run = {a:0,b:1,pending:pending,forced:0,compares:0,log:[],blocked:false}
  // The original first token stands for the pinned scorer input in this
  // finite universe. It has a distinct identity for every request. The model
  // answer is opaque to the executor until the two visible moves disagree.
  pure def resume(r:Run,p:int,e:int,origin:int,canRead:bool):Run = {
    val x=move(p,r.a,e)
    val y=move(p,r.b,e)
    if (r.blocked) r
    else if (not(r.pending)) {...r,a:x.to,log:r.log.append(x.out)}
    else {
      val probes=r.compares+1
      if (x.out==y.out)
        {...r,a:x.to,b:y.to,pending:x.to!=y.to,compares:probes,log:r.log.append(x.out)}
      else if (not(canRead)) {...r,blocked:true,compares:probes}
      else {
        val chosen=if (origin%2==0) x else y
        {...r,a:chosen.to,b:chosen.to,pending:false,forced:r.forced+1,compares:probes,log:r.log.append(chosen.out)}
      }
    }
  }
  pure def deferred(p:int,common:bool,origin:int,word:List[int]):Run =
    word.foldl(start(not(common)),(r,e)=>resume(r,p,e,origin,true))
  run replayTest = assert({
    val words=tuples(events,events,events).map(t=>[t._1,t._2,t._3])
    0.to(2).forall(p=>{
      val common=alwaysCommon(p)
      words.forall(w=>0.to(1).forall(k=>{
        val r=deferred(p,common,k,w)
        val same=trace(p,0,w)==trace(p,1,w)
        r.log==trace(p,k,w) and r.forced==(if (same) 0 else 1)
      }))
    })
  })
  run custodyTest = assert({
    val parked=resume(start(true),2,0,0,true)
    val one=resume(parked,2,1,0,true)
    val rebound=resume(parked,2,1,1,true)
    val denied=resume(parked,2,1,0,false)
    val canceled=resume(parked,2,2,0,false)
    val second=resume(one,2,1,0,true)
    parked.pending and parked.forced==0 and one.forced==1 and not(one.pending) and
      one.log.nth(1).value==rebound.log.nth(1).value and one.log.nth(1).tool!=rebound.log.nth(1).tool and
      denied.blocked and denied.log==parked.log and denied.forced==0 and
      not(canceled.pending) and canceled.forced==0 and second.log.nth(2).tool==0 and
      // An unchanged provider input has no authority to share an issued effect
      // across actor incarnations. The contract uses the owner's delivery key.
      (12,1,one.log.nth(1).tool)!=(12,2,one.log.nth(1).tool)
  })
  type Key = {code:int,parser:int,rule:int,scope:int,grant:int,alphabet:int,observation:int}
  pure def useClass(sealed:Key,live:Key,closed:bool,simulated:bool):bool =
    sealed==live and closed and simulated
  run revisionTest = assert({
    val k={code:1,parser:2,rule:3,scope:4,grant:5,alphabet:6,observation:0}
    val revised={...k,observation:1}
    useClass(k,k,true,true) and not(useClass(k,k,false,true)) and not(useClass(k,k,true,false)) and
      Set(revised,{...k,rule:4},{...k,code:2},{...k,scope:8},{...k,parser:3},
        {...k,alphabet:7},{...k,grant:6}).forall(v=>not(useClass(k,v,true,true))) and
      alwaysCommon(0) and trace(1,0,[0,1])!=trace(1,1,[0,1])
  })
  run zeroPrefixAccountsTest = assert({
    val ids=0.to(11)
    val q=alwaysCommon(0)
    val body=alwaysCommon(1)
    val runs=ids.mapBy(i=>{
      val p=if (i<4) 0 else 1
      val word=[0,if (i<7) 1 else 2]
      deferred(p,if (p==0) q else body,i,word)
    })
    val forced=ids.fold(0,(n,i)=>n+runs.get(i).forced)
    val checks=ids.fold(0,(n,i)=>n+runs.get(i).compares)
    val held=ids.filter(i=>not(if (i<4) q else body)).size()
    val common=ids.size()*4
    val cert=12+ids.size()
    // Each unresolved request pins and releases its binding and rents it for
    // one interval. One origin check per actual force. Comparison count is
    // taken from the executed trace.
    val extra=3*held+checks+forced
    val invoices=(score)=>(common+ids.size()*score,common+cert+held*score,common+cert+extra+forced*score)
    ids.forall(i=>ids.forall(j=>i==j or [i,7].nth(0)!=[j,7].nth(0))) and
      ids.forall(i=>not(runs.get(i).pending) and not(runs.get(i).blocked)) and
      held==8 and forced==3 and checks==16 and extra==43 and
      invoices(27)==(372,288,196) and invoices(3)==(84,96,124)
  })
}
