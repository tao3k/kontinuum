// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structural_decision_panel {
  import structural_context_reads as Graph from "./structural_context_reads"

  type View = {project:int, cut:int, principal:int, grant:int, scope:int, visible:Set[int],
    allowed:bool, closed:bool, parser:int, rules:int, model:int, tokenizer:int, numeric:int,
    calibration:int, isolated:bool, stage:int, position:int, attentionPlan:int}
  pure val view = {project:1,cut:1,principal:7,grant:1,scope:0,visible:0.to(2),
    allowed:true,closed:true,parser:1,rules:1,model:1,tokenizer:1,numeric:1,calibration:1,isolated:true,stage:0,position:0,attentionPlan:1}
  // Graph selectors come from the existing model: waiting, linked, public
  // signatures and public bodies. The observation is the chosen research
  // target. -1 is a certified empty set and -2 is a withheld decision.
  type PrefixKey = {project:int,principal:int,grant:int,scope:int,visible:Set[int],tokens:List[int],
    model:int,tokenizer:int,numeric:int,isolated:bool,stage:int,position:int,attentionPlan:int}
  type Head = {selector:int,question:int,choices:Graph::Answer,calibration:int}
  type Request = {key:PrefixKey,head:Head,cut:int,parser:int,rules:int,allowed:bool,closed:bool}
  pure def request(w:Graph::World,v:View,q:int):Request = {
    val visible=if (v.allowed) v.visible else Set()
    val ids=Graph::owners.foldl([],(xs,i)=>if (visible.contains(i)) xs.append(i) else xs)
    // Full ordered visible bodies are the model input in this fixture.
    // The graph gate may observe only a signature and still require that input.
    val tokens=ids.foldl([],(xs,i)=>xs.append(w.get(i).body))
    val rows=Graph::answer(w,q).foldl([],(xs,r)=>if (visible.contains(r._1)) xs.append(r) else xs)
    {key:{project:v.project,principal:v.principal,grant:v.grant,scope:v.scope,visible:visible,tokens:tokens,
      model:v.model,tokenizer:v.tokenizer,numeric:v.numeric,isolated:v.isolated,stage:v.stage,position:v.position,attentionPlan:v.attentionPlan},
     head:{selector:q,question:q,choices:rows,calibration:v.calibration},cut:v.cut,parser:v.parser,rules:v.rules,
     allowed:v.allowed,closed:v.closed}
  }
  pure def world(g:int):Graph::World = {
    val w=Graph::base
    if (g==0) w.set(2,{...w.get(2),exported:false}) else
      if (g==1) w else w.set(2,{...w.get(2),linked:true})
  }
  pure def questions(g:int):List[Request] =
    [0,1,2,3].foldl([],(xs,q)=>xs.append(request(world(g),{...view,scope:g},q)))
  pure def pending(r:Request):bool = r.allowed and r.closed and r.head.choices.length()>1
  pure def governed(r:Request,pick:int):int =
    if (not(r.allowed) or not(r.closed)) -2 else if (r.head.choices.length()==0) -1
    else if (r.head.choices.length()==1) r.head.choices.nth(0)._1
    else if (r.head.choices.indices().exists(i=>r.head.choices.nth(i)._1==pick)) pick else -2
  pure def encode(k:PrefixKey):int = k.tokens.foldl(k.position,(x,t)=>3*x+t)
  pure def score(enc:int,h:Head):int =
    if (h.choices.length()==0) -1 else h.choices.nth((enc+h.question+h.calibration)%h.choices.length())._1
  pure def solo(r:Request):int = governed(r,score(encode(r.key),r.head))

  // The physical fixture groups independent residuals by an exact prefix
  // key. Configuration and authority are compared before materializing it.
  type Report = {out:int -> int,prefills:int,heads:int,bundles:int}
  pure val blank = {out:Map(),prefills:0,heads:0,bundles:0}
  pure def solve(jobs:List[Request],early:bool,batch:bool):Report = {
    val ids=jobs.indices()
    val live=ids.filter(i=>jobs.nth(i).allowed and jobs.nth(i).closed and
      (not(early) or pending(jobs.nth(i))))
    val ready=ids.exclude(live).fold(blank,(a,i)=>{...a,out:a.out.put(i,governed(jobs.nth(i),-2))})
    live.map(i=>jobs.nth(i).key).fold(ready,(a,k)=>{
      val members=live.filter(i=>jobs.nth(i).key==k)
      if (batch and k.isolated) {
        val common=encode(k)
        members.fold({...a,prefills:a.prefills+1,bundles:a.bundles+1},(d,i)=>{
          val r=jobs.nth(i)
          {...d,heads:d.heads+1,out:d.out.put(i,governed(r,score(common,r.head)))}
        })
      } else members.fold(a,(d,i)=>{...d,prefills:d.prefills+1,heads:d.heads+1,out:d.out.put(i,solo(jobs.nth(i)))})
    })
  }

  // A return is owned by one invocation. Rebinding to a later cut requires
  // authoritative rereads of the gate and full model inputs (or an equivalent
  // closed journal proof). A changed cut alone never authorizes consumption.
  type Receipt = {at:Request,id:int,value:int}
  pure def validReceipt(issued:Set[Receipt],r:Receipt,now:Request,id:int):bool =
    issued.contains(r) and now.allowed and now.closed and r.id==id and r.at==now
  pure def canRebind(issued:Set[Receipt],r:Receipt,now:Request,id:int,requalified:bool):bool =
    issued.contains(r) and r.id==id and now.allowed and now.closed and
    now.cut>=r.at.cut and requalified and {...r.at,cut:now.cut}==now

  run panelEquivalenceTest = assert({
    val jobs=questions(0).concat(questions(1)).concat(questions(2))
    val expected=jobs.indices().mapBy(i=>solo(jobs.nth(i)))
    val early=solve(jobs,true,true)
    val late=solve(jobs,false,true)
    early.out==expected and late.out==expected and solve(jobs,true,false).out==expected and
      early.prefills==2 and early.heads==5 and early.bundles==2 and late.prefills==3 and late.heads==12 and
      [0,1,2].foldl([],(ns,g)=>ns.append(questions(g).indices().filter(i=>pending(questions(g).nth(i))).size()))==[0,2,3] and
      solve([request(world(1),{...view,allowed:false},3),request(world(1),{...view,closed:false},0)],true,true)
        =={...blank,out:Map(0 -> -2,1 -> -2)} and
      governed(request(world(0),view,0),-2)== -1
  })
  run panelIsolationTest = assert({
    val w=world(1)
    val r=request(w,view,2)
    val second={...r,head:{...r.head,question:r.head.question+1}}
    val good=solve([r,second],true,true)
    val boundaries=Set({...view,principal:9},{...view,grant:2},{...view,scope:7},
      {...view,model:2},{...view,tokenizer:2},{...view,numeric:2},{...view,stage:1},
      {...view,project:2},{...view,position:1},{...view,attentionPlan:2},{...view,visible:Set(0,2)})
    val changedHead={...r,head:{...r.head,calibration:r.head.calibration+1}}
    val noIsolation={...r,key:{...r.key,isolated:false}}
    val reversed={...r,key:{...r.key,tokens:[15,11,11]}}
    val mixedScore=score(encode(r.key)+second.head.question,r.head)
    good.prefills==1 and good.heads==2 and good.out.get(0)!=good.out.get(1) and
      solve([r,changedHead],true,true).out.get(1)!=good.out.get(0) and
      boundaries.forall(v=>solve([r,request(w,v,2)],true,true).prefills==2) and
      solve([r,reversed],true,true).prefills==2 and
      solve([noIsolation,noIsolation],true,true).prefills==2 and mixedScore!=good.out.get(0) and
      // A second question conditioned on the first answer must first bind that answer.
      score(encode(r.key),{...second.head,question:second.head.question+1})!=good.out.get(1)
  })
  run panelRevisionTest = assert({
    val w=world(1)
    val r=request(w,view,2)
    val cert={at:r,id:8,value:solo(r)}
    val emptyCert={at:request(w,view,0),id:4,value: -1}
    val issued=Set(cert,emptyCert)
    val changed=w.set(1,{...w.get(1),body:w.get(1).body+1})
    val changedBody=request(changed,{...view,cut:2},2)
    val grants=request(w,{...view,cut:2,grant:2},2)
    val same=request(w,{...view,cut:2},2)
    val oldEmpty=request(w,view,0)
    val added=w.set(1,{...w.get(1),waiting:true})
    val delta=Graph::writes(1,w.get(1),added.get(1))
    val b=request(added,{...view,cut:2},0)
    val blind=Graph::reads(w,0).exclude(Set(0))
    r.head==changedBody.head and encode(r.key)!=encode(changedBody.key) and solo(r)!=solo(changedBody) and
      validReceipt(issued,cert,r,8) and not(validReceipt(issued,cert,same,8)) and canRebind(issued,cert,same,8,true) and
      not(canRebind(issued,{...cert,value:99},same,8,true)) and
      not(canRebind(issued,cert,same,8,false)) and not(canRebind(issued,cert,same,9,true)) and
      not(canRebind(issued,cert,changedBody,8,true)) and not(canRebind(issued,cert,grants,8,true)) and
      not(canRebind(issued,cert,{...same,rules:7},8,true)) and not(canRebind(issued,cert,{...same,parser:2},8,true)) and
      Graph::candidates(Graph::index(w),delta).contains(0) and blind.intersect(delta)==Set() and
      solo(oldEmpty)== -1 and solo(b)==1 and not(canRebind(issued,emptyCert,b,4,true))
  })

  run observableBoundaryTest = assert({
    val req=request(world(1),view,2)
    val ids=req.head.choices.indices().map(i=>req.head.choices.nth(i)._1)
    val route=Map(0 -> 7,2 -> 7)
    // Target identity can distinguish the candidates. A consumer observing
    // only this route can drop the entire scoring call, even with two IDs.
    // Adding abstention or a confidence response changes that observable.
    ids==Set(0,2) and ids.map(i=>route.get(i))==Set(7) and
      // A later continuation which reads the actual source changes the observable.
      ids.map(i=>(route.get(i),world(1).get(i).body)).size()==2 and
      ids.union(Set(-2)).map(i=>if (i== -2) -2 else route.get(i)).size()==2 and
      Set((7,20),(7,90)).size()==2
  })

  // All modes pay for parsing, indexing, governed GQL reads and output checks.
  // Early materialization and bundle checks are charged only to modes using them.
  pure def cost(g:int,mode:int,prefill:int):int = {
    val report=solve(questions(g),mode>=2,mode%2==1)
    report.prefills*prefill+report.heads*3+report.bundles*2+(if (mode>=2) 2 else 0)
  }
  pure def total(a:int,b:int,c:int,prefill:int):int = 6+4+12+12+cost(0,a,prefill)+cost(1,b,prefill)+cost(2,c,prefill)
  run panelCostTest = assert({
    val modes=0.to(3)
    val plans=tuples(modes,modes,modes)
    val cold=plans.map(p=>total(p._1,p._2,p._3,24))
    val warm=plans.map(p=>total(p._1,p._2,p._3,0))
    val bills=[0,1,2,3].foldl([],(xs,m)=>xs.append(total(m,m,m,24)))
    val hot=[0,1,2,3].foldl([],(xs,m)=>xs.append(total(m,m,m,0)))
    plans.size()==64 and bills==[358,148,175,107] and hot==[70,76,55,59] and
      cold.contains(107) and cold.forall(n=>n>=107) and warm.contains(55) and warm.forall(n=>n>=55)
  })
  pure def retainedTotal(early:bool,hit:int):int =
    [0,1,2].foldl(34,(units,g)=>{
      val report=solve(questions(g),early,false)
      val n=report.heads
      units+(if (early) 2 else 0)+(if (n==0) 0 else 24+n*3+(n-1)*hit)
    })
  run retainedPrefixTest = assert(
    retainedTotal(false,0)==142 and retainedTotal(true,0)==103 and
    retainedTotal(true,1)==106 and retainedTotal(true,2)==109 and
    retainedTotal(true,1)<total(3,3,3,24) and retainedTotal(true,2)>total(3,3,3,24))

  // This consumer subscribes only to a research queue in scope 1. Scopes
  // 0 and 2 still observe the exact target. Negative and withheld results
  // keep their own meaning. Every successful rank is a required choice.
  pure def delivery(r:Request,id:int):int =
    if (id<0 or r.key.scope!=1) id else if (Set(0,2).contains(id)) 7 else 8
  pure def projectGate(r:Request):Request = {
    val rows=r.head.choices
    val outcomes=rows.indices().map(i=>delivery(r,rows.nth(i)._1))
    if (pending(r) and outcomes.size()==1)
      {...r,head:{...r.head,choices:[rows.nth(0)]}} else r
  }
  run queueConsumerTest = assert({
    val jobs=questions(0).concat(questions(1)).concat(questions(2))
    val ids=jobs.indices()
    val reduced=jobs.foldl([],(xs,r)=>xs.append(projectGate(r)))
    val result=solve(reduced,true,true)
    val mixed=request(world(1).set(1,{...world(1).get(1),exported:true}),{...view,scope:1},2)
    ids.forall(i=>delivery(jobs.nth(i),result.out.get(i))==delivery(jobs.nth(i),solo(jobs.nth(i)))) and
      projectGate(mixed)==mixed and result.heads==3 and result.prefills==1 and result.bundles==1 and
      34+6+4+result.prefills*24+result.heads*3+result.bundles*2==79 and
      34+6+4+result.prefills*24+result.heads*3==77 and 34+6+4+result.heads*3==53
  })
}
