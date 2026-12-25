// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module engine_optimization_composition {
  pure def high(x:int,y:int):int=if(x>y) x else y
  pure def total(ws:List[int]):int=ws.foldl(0,(s,w)=>s+w)
  type Cut={i:int,peak:int}
  // One sweep over a pinned cost vector and legal-cut set. The comparison
  // oracle independently materializes both intervals for every allowed cut.
  pure def streamWithCap(ws:List[int],allowed:Set[int],cap:int=>int):Cut={
    val n=total(ws)
    val empty:Cut={i:-1,peak:0}
    range(0,ws.length()).foldl((0,empty),(s,i)=>{
      val p=s._1+ws[i]
      val carry=if(p<cap(i+1)) p else cap(i+1)
      val score=high(p,n-p+carry)
      val ok=i+1<ws.length() and allowed.contains(i+1)
      (p,if(ok and (s._2.i<0 or score<s._2.peak)) {i:i+1,peak:score} else s._2)
    })._2
  }
  pure def stream(ws:List[int],allowed:Set[int]):Cut=streamWithCap(ws,allowed,_=>0)
  pure def candidates(ws:List[int],allowed:Set[int]):Set[Cut]=
    1.to(ws.length()-1).intersect(allowed).map(i=>
      {i:i,peak:high(total(ws.slice(0,i)),total(ws.slice(i,ws.length())))})
  run optimalCutsTest=assert(0.to(4).powerset().forall(heavy=>{
    val ws=range(0,5).foldl([],(xs,i)=>xs.append(if(heavy.contains(i)) 5 else 1))
    1.to(4).powerset().forall(allowed=>{
      val cs=candidates(ws,allowed)
      val pick=stream(ws,allowed)
      if(cs.size()==0) pick.i == -1 else cs.contains(pick) and
        cs.forall(c=>c.peak>pick.peak or (c.peak==pick.peak and pick.i<=c.i))
    })
  }))
  pure val cold=[9,9,1,1,1,1,1,1,1,1,1,1]
  run residualCutTest=assert({
    val cuts=1.to(11)
    def cap(i)=if(i==2) 18 else 0
    val pick=streamWithCap(cold,cuts,cap)
    // Independently enumerate the actual residuals at every legal cut.
    def peaks(i)={
      val left=total(cold.slice(0,i))
      val right=total(cold.slice(i,cold.length()))
      0.to(left).filter(r=>r<=cap(i)).map(r=>high(left,right+r))
    }
    pick=={i:1,peak:19} and peaks(2).contains(28) and peaks(pick.i).contains(pick.peak) and
      peaks(pick.i).forall(v=>v<=pick.peak) and cuts.forall(i=>peaks(i).exists(v=>pick.peak<=v)) and
      streamWithCap(cold,cuts,_=>28)=={i:1,peak:28} and
      [(18,9),(0,10)].foldl(18,(peak,v)=>high(peak,v._1+v._2))==27 and high(18,10+0)==18
  })
  run pressureTest=assert({
    val allCuts=1.to(11)
    val chosen=stream(cold,allCuts)
    val forced=stream(cold,Set(6))
    val first=0.to(17)
    val second=18.to(27)
    chosen=={i:2,peak:18} and forced=={i:6,peak:22} and
      high(first.size(),second.size())==18 and first.union(second).size()==28 and
      stream(cold,Set()).i == -1
  })
  // absLayer, sliceEnd and totalLayers are distinct inputs to an encoder.
  // Each stage emits a KV write and produces state for its successor.
  type State={x:int,kv:List[int],logits:List[int]}
  pure val empty:State={x:1,kv:[],logits:[]}
  pure def segment(s:State,lo:int,hi:int,layers:int,wrongLast:bool):State=
    range(lo,hi).foldl(s,(v,i)=>{
      val kv=v.x+i
      val globalLast=i+1==layers
      val skipTail=if(wrongLast) i+1==hi else globalLast
      val x=if(skipTail) v.x else 2*kv+1
      {x:x,kv:v.kv.append(kv),logits:if(globalLast) v.logits.append(kv) else v.logits}
    })
  run sliceStateTest=assert(0.to(4).powerset().forall(cuts=>{
    val ends=range(1,5).select(i=>cuts.contains(i)).append(5)
    val actual=ends.foldl((empty,0),(a,e)=>(segment(a._1,a._2,e,5,false),e))._1
    actual==segment(empty,0,5,5,false)
  }) and segment(segment(empty,0,1,2,true),1,2,2,true)!=segment(empty,0,2,2,false))
  // Baseline has already paid C4 normalization; only missing target rows are
  // counted. KV retention and single-flight can remove the same occurrences.
  run occurrenceLedgerTest=assert({
    val work=0.to(4)
    work.powerset().forall(memo=>work.powerset().forall(retained=>work.powerset().forall(coalesced=>{
      val live=work.exclude(memo)
      val saved=live.intersect(retained.union(coalesced))
      val joint=live.exclude(retained).exclude(coalesced)
      val sum=live.intersect(retained).size()+live.intersect(coalesced).size()
      joint.size()+saved.size()==live.size() and sum==saved.size()+live.intersect(retained.intersect(coalesced)).size()
    })))
  })
  run tariffTest=assert({
    // A candidate can save ten times the rows and double host work.
    val ref=(40,80,2)
    val candidate=(4,8,4)
    def bill(w,r,d,h)=w._1*r+w._2*d+w._3*h
    10*bill(candidate,1,0,0)==bill(ref,1,0,0) and
      bill(candidate,0,0,1)>bill(ref,0,0,1) and
      0.to(4).forall(f=>0.to(5).forall(c=>0.to(70).forall(b=>
        (10*(f+c)<=f+b)==(9*f+10*c<=b))))
  })
  // Keep the same target, ABI and SRAM. An innocuous opcode substitution is
  // invisible to the current top-level structural projection.
  run providerTest=assert({
    val add=(1,16,0,true,"add")
    val sub=(1,16,0,true,"sub")
    def headers(k)=(k._1,k._2,k._3,k._4)
    def body(k,x)=if(k._5=="add") x+1 else x-1
    headers(add)==headers(sub) and body(add,3)==4 and body(sub,3)==2
  })
  run deviceCheckpointTest=assert({
    val saved=Map(7->3,8->5)
    val writes=tuples(Set(7,8),Set(3,9))
    val original=(1,7,41,13,2)
    val reused=(1,7,42,14,2)
    tuples(writes,writes).forall(pair=>{
      val flight=[pair._1,pair._2]
      val now=flight.foldl(saved,(mem,w)=>mem.set(w._1,w._2))
      (pair._1._1!=7 and pair._2._1!=7) implies now.get(7)==saved.get(7)
    }) and 6.to(10).forall(addr=>{
      val bytes=Map(6->0,7->3,8->5,9->0,10->0)
      val changed=bytes.set(addr,99)
      ((addr<7 or 9<=addr) ==
        (changed.get(7)==bytes.get(7) and changed.get(8)==bytes.get(8)))
    }) and original!=reused and original._2==reused._2 and
      saved.set(reused._2,9).get(original._2)!=saved.get(7) and
      2*4*64*4096==2097152
  })
  // (destination, arithmetic tag, left, right); negative tag emits (port, left).
  type Instruction=(int,int,int,int)
  pure def demanded(ops:List[Instruction],out:Set[int],keepWrites:bool):List[Instruction]=
    range(0,ops.length()).foldl(([],out),(pair,i)=>{
      val op=ops[ops.length()-1-i]
      val need=pair._2
      if(op._2<0 and keepWrites) ([op].concat(pair._1),need.union(Set(op._3)))
      else if(op._2>=0 and need.contains(op._1))
        ([op].concat(pair._1),need.exclude(Set(op._1)).union(Set(op._3,op._4)))
      else pair
    })._1
  pure def execute(ops:List[Instruction],seed:int):(int -> int,List[(int,int)])=
    ops.foldl((Map(0->seed,1->1,2->0),[]),(s,op)=>{
      val a=s._1.get(op._3)
      val b=s._1.get(op._4)
      if(op._2<0) (s._1,s._2.append((op._1,a)))
      else (s._1.set(op._1,if(op._2==0) a+b else a-b),s._2)
    })
  run demandedPlanTest=assert({
    val add=(2,0,0,1)
    val sub=(2,1,0,1)
    val use=(1,0,2,0)
    val kv=(7,-1,2,0)
    val alphabet=Set(add,sub,use,kv)
    val holds=tuples(alphabet,alphabet,alphabet,alphabet).forall(t=>{
      val ops=[t._1,t._2,t._3,t._4]
      0.to(2).powerset().forall(out=>{
        val core=demanded(ops,out,true)
        Set(-3,0,3).forall(seed=>{
          val old=execute(ops,seed)
          val newState=execute(core,seed)
          old._2==newState._2 and out.forall(i=>old._1.get(i)==newState._1.get(i))
        })
      })
    })
    holds and demanded([add,kv,sub],Set(),true)==[add,kv] and
      demanded([add,kv],Set(),true)!=demanded([sub,kv],Set(),true) and
      execute(demanded([add,kv],Set(),false),3)._2!=execute([add,kv],3)._2
  })
  // Integrated planning witness: two peers read a common prefix, then a
  // demand can arrive in a new generation. Paths retain current observable
  // data and the reusable generation in the search key.
  type Plan={gen:int,held:int,answer:int,rows:int,bytes:int,host:int,peak:int}
  pure val start:Plan={gen:1,held:0,answer:0,rows:0,bytes:0,host:0,peak:0}
  pure def dominates(a:Plan,b:Plan,ignoreKey:bool):bool =
    (ignoreKey or (a.gen==b.gen and a.held==b.held and a.answer==b.answer)) and
      a.rows<=b.rows and a.bytes<=b.bytes and a.host<=b.host and a.peak<=b.peak
  pure def frontier(ps:Set[Plan],ignoreKey:bool):Set[Plan] =
    ps.filter(b=>not(ps.exists(a=>a!=b and dominates(a,b,ignoreKey) and not(dominates(b,a,ignoreKey)))))
  pure def choices(p:Plan,stage:int,edit:bool):Set[Plan] =
    if(stage==0) Set({...p,rows:8,answer:8},{...p,rows:4,host:1,answer:8})
    else if(stage==1) Set(p,{...p,held:p.gen,host:p.host+1,peak:high(p.peak,4)})
    else if(stage==2) Set({...p,gen:if(edit) p.gen+1 else p.gen})
    else {
      val hit=p.held==p.gen
      // Both executions compute the demanded value at the current generation.
      Set({...p,held:0,answer:p.answer+4*p.gen,rows:p.rows+(if(hit) 0 else 4),
        bytes:p.bytes+(if(hit) 0 else 8)})
    }
  pure def plans(edit:bool,compact:bool,ignoreKey:bool):Set[Plan] =
    range(0,4).foldl(Set(start),(ps,i)=>{
      val expanded=ps.map(p=>choices(p,i,edit)).flatten()
      if(compact) frontier(expanded,ignoreKey) else expanded
    })
  run wholePlanTest=assert(Set(false,true).forall(edit=>{
    val allPlans=plans(edit,false,false)
    val kept=plans(edit,true,false)
    kept==frontier(allPlans,false) and
      allPlans.forall(b=>kept.exists(a=>dominates(a,b,false))) and
      kept.forall(a=>a.answer==(if(edit) 16 else 12))
  }) and {
    val exact=plans(false,true,false)
    val collapsed=plans(false,true,true)
    exact.exists(p=>p.rows==4 and p.bytes==0) and
      not(collapsed.exists(p=>p.rows==4 and p.bytes==0))
  })
}
