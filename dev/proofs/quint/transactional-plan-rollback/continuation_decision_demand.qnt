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
    else if (s<2 and e==0) {out:{value:if (profile==3) 17 else 7,tool:0},to:s+2}
    else if (s>=2 and e==1) {
      // 0 observes only the queue, 1 reads the selected body,
      // 2 has identical text but a target-specific tool intent.
      {out:{value:if (profile==1) 10+s else if (profile==3) 17 else 7,tool:if (profile==2) 20+s else 0},to:4}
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
  // Specialize the pair interpreter into the existing actor dispatch in
  // this five-state graph. The original choice is needed only at the body
  // or tool read. Until then the representative emits common intents.
  type Guard = {force:bool,left:Move,right:Move}
  type Dispatch = (int,int) -> Guard
  pure def compileDispatch(p:int):Dispatch = tuples(Set(0,2),events).mapBy(key=>{
    val x=move(p,key._1,key._2)
    val y=move(p,key._1+1,key._2)
    {force:x.out!=y.out,left:x,right:y}
  })
  pure def guarded(r:Run,p:int,dispatch:Dispatch,k:int,e:int):Run =
    if (not(r.pending)) {
      val x=move(p,r.a,e)
      {...r,a:x.to,log:r.log.append(x.out)}
    } else {
      val row=dispatch.get((r.a,e))
      val x=if (row.force and k%2==1) row.right else row.left
      {...r,a:x.to,log:r.log.append(x.out),pending:not(row.force) and row.left.to!=row.right.to,
        forced:r.forced+(if (row.force) 1 else 0)}
    }
  run compiledGuardTest = assert(0.to(2).forall(p=>{
    val dispatch=compileDispatch(p)
    val common=alwaysCommon(p)
    // Local simulation closes over every reachable pending pair and every
    // event. A resolved machine uses the reference transition directly.
    val closed=dispatch.keys().forall(key=>{
      val g=dispatch.get(key)
      g.left==move(p,key._1,key._2) and g.right==move(p,key._1+1,key._2) and
        g.force==(g.left.out!=g.right.out) and (g.force or g.left.to==g.right.to or
          (Set(0,2).contains(g.left.to) and g.right.to==g.left.to+1))
    })
    dispatch.keys().size()==8 and closed and
      tuples(events,events,events,events).forall(t=>{
        val w=[t._1,t._2,t._3,t._4]
        0.to(1).forall(k=>{
          val ref=deferred(p,common,k,w)
          val fast=w.foldl(start(not(common)),(r,e)=>guarded(r,p,dispatch,k,e))
          fast.log==ref.log and fast.forced==ref.forced and fast.pending==ref.pending
        })
      })
  }))

  type Delivery = (int,int,int)
  type Book = {sent:Delivery -> int,rejected:bool}
  pure def commit(book:Book,id:Delivery,intent:int):Book =
    if (book.sent.keys().contains(id)) {...book,rejected:book.sent.get(id)!=intent or book.rejected}
    else {...book,sent:book.sent.put(id,intent)}
  run custodyTest = assert({
    val parked=resume(start(true),2,0,0,true)
    val one=resume(parked,2,1,0,true)
    val rebound=resume(parked,2,1,1,true)
    val denied=resume(parked,2,1,0,false)
    val canceled=resume(parked,2,2,0,false)
    val second=resume(one,2,1,0,true)
    val key=(12,1,1)
    val first=commit({sent:Map(),rejected:false},key,one.log.nth(1).tool)
    val repeat=commit(first,key,one.log.nth(1).tool)
    val sibling=commit(repeat,(12,2,1),one.log.nth(1).tool)
    parked.pending and parked.forced==0 and one.forced==1 and not(one.pending) and
      one.log.nth(1).value==rebound.log.nth(1).value and one.log.nth(1).tool!=rebound.log.nth(1).tool and
      denied.blocked and denied.log==parked.log and denied.forced==0 and
      not(canceled.pending) and canceled.forced==0 and second.log.nth(2).tool==0 and
      // An unchanged provider input has no authority to share an issued effect
      // across actor incarnations. The contract uses the owner's delivery key.
      first==repeat and first.sent.keys().size()==1 and sibling.sent.keys().size()==2 and
      commit(first,key,rebound.log.nth(1).tool).rejected and not(sibling.rejected)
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
      alwaysCommon(0) and trace(1,0,[0,1])!=trace(1,1,[0,1]) and
      // Recheck the old relation at the new cut. Labels changed for both
      // choices. The certificate remains valid for emitting the fresh label.
      refine(3,events,classes(0))==classes(0) and trace(3,0,[0,1])!=trace(0,0,[0,1]) and
      trace(3,0,[0,1])==trace(3,1,[0,1]) and refine(1,events,classes(0))!=classes(0)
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
    def invoices(score)=(common+ids.size()*score,common+cert+held*score,common+cert+extra+forced*score)
    def fused(score,build,read)=common+cert+build+checks*read+3*held+forced+forced*score
    ids.forall(i=>ids.forall(j=>i==j or [i,7].nth(0)!=[j,7].nth(0))) and
      ids.forall(i=>not(runs.get(i).pending) and not(runs.get(i).blocked)) and
      held==8 and forced==3 and checks==16 and extra==43 and
      invoices(27)==(372,288,196) and invoices(3)==(84,96,124) and
      fused(27,8,0)==188 and fused(3,8,0)==116 and fused(27,8,1)>196
  })

  // A different numerical producer with a balanced, immutable physical
  // reduction tree. Heap addresses 64..127 are independent leaf values.
  // No algebraic reassociation is available for this operator.
  pure def mix(x:int,y:int):int = (3*x+y+1)%97
  pure def tree(leaves:int -> int):int -> int =
    [32,16,8,4,2,1].foldl(leaves,(nodes,startAt)=>
      startAt.to(2*startAt-1).fold(nodes,(out,i)=>out.put(i,mix(nodes.get(2*i),nodes.get(2*i+1)))))
  pure def patchPath(old:int -> int,address:int,fresh:int):int =
    [1,2,3,4,5,6].foldl({node:address,value:fresh},(r,_)=>{
      val left=r.node%2==0
      val sib=old.get(if (left) r.node+1 else r.node-1)
      {node:r.node/2,value:if (left) mix(r.value,sib) else mix(sib,r.value)}
    }).value
  run originalTreeTest = assert({
    val leaves=64.to(127).mapBy(i=>i)
    val saved=tree(leaves)
    val twoEdits=leaves.set(64,5).set(65,66)
    64.to(127).forall(i=>patchPath(saved,i,5)==tree(leaves.set(i,5)).get(1)) and
      patchPath(saved,64,5)!=tree(twoEdits).get(1) and
      mix(mix(1,2),3)!=mix(1,mix(2,3))
  })
  run jointWorkTest = assert({
    val ids=0.to(11)
    val runs=ids.mapBy(i=>{
      val prev=64.to(127).mapBy(j=>if (j==64) 1000+i else j+i)
      val fresh=prev.set(64,i)
      val current=tree(fresh).get(1)
      val repaired=patchPath(tree(prev),64,i)
      val p=if (i<4) 0 else 1
      val word=[0,if (i<7) 1 else 2]
      val r=deferred(p,p==0,repaired,word)
      {exact:repaired==current and r.log==trace(p,current%2,word),forced:r.forced}
    })
    val f=ids.fold(0,(acc,i)=>acc+runs.get(i).forced)
    val n=ids.size()-4
    val full=63
    val patch=6+6+2
    // Preserve the six sibling words for every request before demand is
    // known. Each costs one capture and one holding/release unit.
    val custody=ids.size()*6*2
    val overhead=5*n+f
    ids.forall(i=>runs.get(i).exact and ids.forall(j=>1000+i!=j)) and
      (72+n*full,72+overhead+f*full,custody+72+n*patch,custody+72+overhead+f*patch)==(576,304,328,301) and
      2*(full-patch)<custody and f*(full-patch)>custody
  })
}
