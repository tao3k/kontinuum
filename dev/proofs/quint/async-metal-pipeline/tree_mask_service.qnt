// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module tree_mask_service {
  import speculative_tree_budget as U from "./speculative_tree_budget"
  import mixed_result as M from "./mixed_result"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_batch as B from "./structured_batch"
  import speculative_tree_pages as P from "./speculative_tree_pages"
  import causal_chunk as C from "./causal_chunk"
  import gerbil_actor_wave as G from "./gerbil_actor_wave"

  type Path = List[int]
  type Scope = { image: int, policy: int, incarnation: int }
  type Cell = { key: Scope, images: Set[int] -> Set[int], hints: List[int] }
  pure val original = { image:1,policy:8,incarnation:4 }
  pure val rows = [[],[1],[1,0],[1,2],[1,2,3]]
  pure val atoms = Set(0,1,2,3,7)
  // Token 65 is an alias, token 130 changes spelling on reload. A control
  // and an incomplete spelling share bytes with content or start a legal piece.
  pure def bytes(g:int,decoder:int,id:int): List[int] =
    if (id==65 or id==252) T::spelling(decoder,1) else if (id==130)
      T::spelling(decoder,if (g==1) 3 else 0)
    else if (id==7) [55] else if (id==129) [120] else T::spelling(decoder,id)
  pure def classify(g:int,id:int): int =
    if (Set(0,1,2,3,7).contains(id)) id else if (id==65) 1
    else if (id==130) (if (g==1) 3 else 0) else -1
  pure def edge(q:int,k:int): int =
    if (q==0 and k==1) 1 else if (q==0 and k==7) 6
    else if (q==1 and k==0) 2 else if (q==1 and k==2) 3
    else if (q==2 and Set(0,3).contains(k)) 5
    else if (q==3 and k==3) 4 else if (q==3 and k==0) 6
    else if (q==4 and Set(1,7).contains(k)) 6 else -1
  // Independently interpret every byte, including an intermediate state.
  pure def readByte(q:int,b:int): int =
    if (q==0 and b==91) 10 else if (q==10 and b==49) 11
    else if (q==0 and b==50) 20 else if (q==20 and b==93) 21
    else if (q==0 and b==55) 30 else if (q==0 and b==120) 40 else -1
  pure def serialStep(g:int,q:int,id:int): int = {
    val term=bytes(g,0,id).foldl(0,readByte)
    if (not(Set(0,1,2,3,7,65,129,130).contains(id))) -1
    else if (q==0 and term==11) 1 else if (q==0 and term==30) 6
    else if (q==1 and term==10) 2 else if (q==1 and term==20) 3
    else if (q==2 and Set(10,21).contains(term)) 5
    else if (q==3 and term==21) 4 else if (q==3 and term==10) 6
    else if (q==4 and Set(11,30).contains(term)) 6 else -1
  }
  pure def state(g:int,path:Path): int = path.foldl(0,(q,id)=>edge(q,classify(g,id)))
  pure def signature(q:int): Set[int] = atoms.filter(c=>edge(q,c)>=0)
  pure def posting(g:int,c:int): Set[int] =
    if (c==1) Set(1,65) else if ((g==1 and c==3) or (g==2 and c==0)) Set(c,130) else Set(c)
  pure def imageOf(g:int,sig:Set[int]): Set[int] = sig.fold(Set(),(ids,c)=>ids.union(posting(g,c)))
  pure def direct(g:int,q:int): Set[int] = 0.to(255).filter(id=>serialStep(g,q,id)>=0)
  pure def classes(g:int): Set[Set[int]] = rows.indices().map(i=>signature(state(g,rows[i])))
  pure def empty(k:Scope): Cell = {key:k,images:Map(),hints:[9]}
  pure def publish(cell:Cell,k:Scope,sig:Set[int]): Cell =
    if (cell.key!=k or cell.images.keys().contains(sig)) cell else {
      val durable=cell.with("images",cell.images.put(sig,imageOf(k.image,sig)))
      if (durable.hints.length()==1) durable else durable.with("hints",durable.hints.append(k.incarnation))
    }
  pure def scan(cell:Cell,k:Scope): bool = cell.key==k and classes(k.image).subseteq(cell.images.keys())
  pure def filled(k:Scope): Cell = classes(k.image).fold(empty(k),(cell,s)=>publish(cell,k,s))

  pure def pick(ids:Set[int],pref:int): int = ids.fold(-1,(best,t)=>
    if (t==pref or best<0 or (best!=pref and t<best)) t else best)
  pure def preference(path:Path,future:Path): int =
    if (path==future.slice(0,path.length()) and path.length()<future.length()) future[path.length()] else 7
  pure def packRow(c:Cell,i:int,future:Path): int = {
    val path=rows[i]
    val sig=signature(state(c.key.image,path))
    pick(c.images.get(sig),preference(path,future))
  }
  type Walk = {path:Path,q:int}
  // Path lookup uses the original selected ID, even for byte-identical aliases.
  pure def walk(g:int,table:Path -> int): Walk =
    range(0,4).foldl({path:[],q:0},(acc,_)=>{
      if (acc.q>=5 or not(table.keys().contains(acc.path))) acc else {
        val id=table.get(acc.path)
        {path:acc.path.append(id),q:edge(acc.q,classify(g,id))}
      }
    })
  pure def serial(g:int,future:Path): Walk =
    range(0,4).foldl({path:[],q:0},(acc,_)=>{
      if (acc.q>=5 or not(rows.indices().exists(i=>rows[i]==acc.path))) acc else {
        val id=pick(direct(g,acc.q),preference(acc.path,future))
        {path:acc.path.append(id),q:serialStep(g,acc.q,id)}
      }
    })

  // Reserve one control permit and one for B; charge previously live scopes.
  // A job is an atomic materialization. Each extra wave costs 'cost' ticks.
  pure def ready(n:int,old:int,start:int,setup:int,cost:int): int = {
    val lanes=8-1-1-old
    if (lanes<=0) -1 else start+setup+((n+lanes-1)/lanes)*cost
  }
  pure def pairAllowed(cell:Cell,k:Scope,published:int): bool =
    published>=0 and published<=18 and scan(cell,k)
  type Route = Solo | Shared | Private | Selective(Set[Set[int]])
  type PrivateMasks = { key:Scope, masks:Path -> Set[int] }
  pure def individual(k:Scope): PrivateMasks =
    {key:k,masks:rows.indices().map(i=>rows[i]).mapBy(path=>direct(k.image,state(k.image,path)))}
  pure def choose(shared:int,privateAt:int): Route =
    if (privateAt>=0 and privateAt<=18 and (shared<0 or privateAt<=shared)) Private
    else if (shared>=0 and shared<=18) Shared else Solo

  // Freeze the physical directory at issue. Only its B entry may be
  // projected onto the single logical subscriber's ordinal zero.
  pure def projectPeer(issued:B::S,ord:List[int],ticket:(int,int,int),ix:int,out:int -> int): B::S = {
    if (issued.fifo==[] or not(ord.indices().contains(ix))) issued
    else if (ticket!=B::commandKey(issued.fifo.head()) or
        ord[ix]!=5 or out.keys()!=ord.indices()) issued
    else B::retire(B::returnPayload(issued,ticket,[out.get(ix)]))
  }
  pure def enterPeer(s:G::World,caller:int): G::World = G::enterWith(s,caller,(r,t)=>{
    val key=r.origin.head().key
    val successor=T::post(key,t)
    {successor:if (successor>=0) [successor] else [],bytes:T::spelling(key.lr,t),canSeal:Set(3,4).contains(successor)}
  })
  pure def acceptPeer(s:M::World,wait:G::World): M::World = {
    val batch=s.stream.batch
    val checking=B::startCheck(batch,B::b)
    if (checking==batch) s else {
      val parked=wait.with("batch",checking)
      val posted=G::publish(G::post(parked,G::forRow(parked)))
      val resumed=enterPeer(G::directTurn(posted,G::branchActor),G::branchActor).batch
      { ...s,stream:s.stream.with("batch",resumed),
        endB:s.endB+resumed.rows.get(B::b).pieces-batch.rows.get(B::b).pieces }
    }
  }

  // Shared observation point for a physical device result in its issued order.
  pure def firstReturn(g:int,stream:B::S,wait:G::World,ord:List[int],out:int -> int,peerMem:C::Memory): (Walk,M::World) = {
    val base=M::initial
    val peerAt=range(0,ord.length()).select(i=>ord[i]==5).head()
    val result=projectPeer(stream,ord,B::commandKey(stream.fifo.head()),peerAt,out)
    val table=ord.indices().fold(Map(),(acc,i)=>if (ord[i]==5) acc else acc.put(rows[ord[i]],out.get(i)))
    val m={...base,kv:peerMem,stream:base.stream.with("batch",result)}
    (walk(g,table),acceptPeer(m,wait))
  }
  pure def finishReturn(g:int,stream:B::S,wait:G::World,ord:List[int],out:int -> int,peerMem:C::Memory): (Walk,M::World) = {
    val (a,first)=firstReturn(g,stream,wait,ord,out,peerMem)
    val nextPark=G::begin(first.stream.batch)
    val nextWait={...nextPark,replyCell:wait.replyCell+1,wait:nextPark.wait.with("waitId",wait.wait.waitId+1)}
    val framed=M::attachB(acceptPeer(M::returnNextB(first),nextWait))
    (a,framed.with("stream",T::flush(framed.stream,B::b)))
  }

  // The physical return directory contains B (logical tag 5) and, on the
  // admitted route, the five distinct A positions. structured_batch carries
  // the one real B subscriber; the other results remain private to the tree.
  pure def dispatchWith(cell:Cell,k:Scope,priv:PrivateMasks,route:Route,at:int,order:List[int],
      selectA:(int,Set[int])=>int,gpu:C::State): (Walk,M::World) = {
    val base=M::initial
    val validLayout=order.length()==6 and order.indices().map(i=>order[i])==0.to(5)
    val individualReady=at>=0 and at<=18 and priv.key==k and
      rows.indices().forall(i=>priv.masks.keys().contains(rows[i]))
    val takeShared=match route { | Shared => classes(k.image) | Selective(ss) => ss | _ => Set() }
    val hybrid=match route {
      | Selective(ss) => at>=0 and at<=18 and cell.key==k and priv.key==k and ss.subseteq(classes(k.image)) and
          rows.indices().forall(i=>{ val sig=signature(state(k.image,rows[i]))
            if (ss.contains(sig)) cell.images.keys().contains(sig) else priv.masks.keys().contains(rows[i]) })
      | _ => false }
    val both=validLayout and ((route==Shared and pairAllowed(cell,k,at)) or (route==Private and individualReady) or hybrid)
    val ord=if (both) order else [5]
    val stream=B::issuePacked(T::prepare(base.stream.batch,Set(B::b)),[B::b],false)
    val cmd=stream.fifo.head()
    val wait=G::begin(stream)
    val peer=M::sampled(gpu.out[0].h,cmd.packed.head())
    val out=ord.indices().mapBy(i=>if (ord[i]==5) peer else {
      val sig=signature(state(k.image,rows[ord[i]]))
      selectA(ord[i],if (takeShared.contains(sig)) cell.images.get(sig) else priv.masks.get(rows[ord[i]]))
    })
    finishReturn(k.image,stream,wait,ord,out,gpu.mem)
  }
  pure def dispatch(cell:Cell,k:Scope,priv:PrivateMasks,route:Route,at:int,order:List[int],future:Path): (Walk,M::World) =
    dispatchWith(cell,k,priv,route,at,order,(i,ids)=>pick(ids,preference(rows[i],future)),
      M::layers(M::inputs(0),Set(0),M::initial.kv))
  pure def issue(cell:Cell,k:Scope,at:int,order:List[int],future:Path): (Walk,M::World) =
    dispatch(cell,k,{key:k,masks:Map()},Shared,at,order,future)

  run maskProgramTest = {
    val fresh=original.with("image",2)
    // One request-wide bitset passed to every physical row, as in the
    // coalesced C entry. At the second position the faithful policy changes.
    val fixed=direct(1,0)
    val after=serialStep(1,0,pick(fixed,1))
    assert(and {
      after==1 and pick(fixed,2)==1 and serialStep(1,after,pick(fixed,2))<0 and
        pick(direct(1,after),2)==2 and serialStep(1,after,2)==3,
      rows.indices().map(i=>rows[i])==U::cutRows(3,4) and classes(1).size()==3,
      T::ids.forall(id=>Set(0,2,3).forall(lr=>bytes(1,lr,id)==T::spelling(lr,id))),
      Set(1,2).forall(g=>0.to(6).forall(q=>0.to(255).forall(id=>
        serialStep(g,q,id)==edge(q,classify(g,id))) and imageOf(g,signature(q))==direct(g,q))),
      signature(2)==signature(3) and serialStep(1,2,130)==5 and serialStep(1,3,130)==4,
      not(direct(1,1).contains(130)) and direct(2,1).contains(130),
      rows.indices().forall(i=>packRow(filled(original),i,U::right)==
        pick(direct(1,state(1,rows[i])),preference(rows[i],U::right))),
      not(scan(filled(original),fresh)),
    })
  }
  run maskOwnerTest = {
    val stream=B::issuePacked(T::prepare(M::initial.stream.batch,Set(B::b)),[B::b],false)
    val wait=G::begin(stream)
    val ticket=B::commandKey(stream.fifo.head())
    val ord=[3,1,5,4,2,0]
    val out=ord.indices().mapBy(i=>if (i==2) 193 else 0)
    val retained=projectPeer(stream,ord,ticket,2,out)
    val check=wait.with("batch",B::startCheck(retained,B::b))
    val reply=G::forRow(check)
    val posting=G::post(check,reply)
    val posted=G::publish(posting)
    val claimed=G::directTurn(posted,G::branchActor)
    val done=enterPeer(claimed,G::branchActor)
    val cancelled=G::revoke(G::cancelRequest(claimed),G::branchActor)
    val late=G::publish(G::revoke(G::cancelRequest(posting),G::branchActor))
    val reused=claimed.with("wait",claimed.wait.with("generation",claimed.wait.generation+1))
    assert(and {
      projectPeer(stream,ord,ticket,0,out)==stream and projectPeer(stream,ord,(ticket._1,ticket._2,ticket._3+1),2,out)==stream,
      projectPeer(stream,ord,ticket,2,Map(2->193))==stream and retained!=stream,
      projectPeer(retained,ord,ticket,2,out)==retained and projectPeer(stream,ord,ticket,9,out)==stream,
      G::directTurn(posted,G::workerActor)==posted and enterPeer(claimed,G::workerActor)==claimed,
      done.consumed==1 and done.contextOnEntry==[G::branchContext] and done.batch==T::take(retained,B::b),
      enterPeer(G::directTurn(done,G::branchActor),G::branchActor)==done and
        enterPeer(cancelled,G::branchActor)==cancelled and enterPeer(reused,G::branchActor)==reused,
      G::directTurn(late,G::branchActor)==late and late.batch==check.batch and late.consumed==0,
    })
  }
  run maskFamilyReturnTest = {
    val cell=filled(original)
    val layouts=Set([0,1,2,3,4,5],[5,4,3,2,1,0],[3,1,5,4,2,0])
    assert(layouts.forall(order=>Set(U::left,U::right,[1,2,130,7],[7,1,2,3]).forall(f=>{
      val (a,b)=issue(cell,original,18,order,f)
      a==serial(1,f) and (f!=[1,2,130,7] or a=={path:[1,2,130],q:4}) and
        b.stream.writers.get(B::a)==M::initial.stream.writers.get(B::a) and
        b.endB==23 and b.stream.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10]
    })))
  }
  run maskAdmissionTest = {
    val k=original
    val late=k.with("incarnation",k.incarnation+1)
    val partial=publish(empty(k),k,signature(0))
    val order=[5,0,1,2,3,4]
    val cell=filled(k)
    val miss=issue(cell,k,ready(rows.length(),4,13,0,2),order,U::right)
    val hit=issue(cell,k,ready(classes(1).size(),4,13,1,2),order,U::right)
    val bad=issue(cell,k,18,[0,1,3,3,4,5],U::right)
    assert(and {
      ready(5,4,13,0,2)==19 and ready(3,4,13,1,2)==18,
      ready(5,1,16,0,2)==18 and ready(3,1,16,1,2)==19,
      ready(5,4,13,0,1)==16 and ready(3,6,13,1,2)==-1,
      cell.hints==[9] and pairAllowed(cell,k,18) and not(pairAllowed(cell,k,19)),
      not(pairAllowed(partial,k,18)) and publish(partial,late,signature(3))==partial and
        publish(partial,k.with("policy",9),signature(3))==partial and not(scan(cell,late)),
      hit._1.path==U::right and bad._1.path==[] and bad._2==miss._2 and hit._2==miss._2 and
        miss._1.path==[] and miss._2.stream.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
    })
  }
  // Independent optimum enumerates lane partitions of each concrete job
  // list. Include the setup once if any materialization is shared.
  pure def costs(ss:Set[Set[int]]): List[int] = {
    val own=rows.foldl([], (xs,path)=>{ val sig=signature(state(1,path))
      if (ss.contains(sig)) xs else xs.append(if (sig==Set(0,3)) 4 else 1) })
    ss.fold(own,(xs,sig)=>xs.append(if (sig==Set(1,7)) 5 else if (sig==Set(0,3)) 4 else 1))
  }
  pure def earliest(ss:Set[Set[int]]): int = {
    val jobs=costs(ss)
    val begin=if (ss==Set()) 13 else 14
    jobs.indices().powerset().fold(100,(low,left)=>{
      val a=left.fold(begin,(t,i)=>t+jobs[i])
      val b=jobs.indices().exclude(left).fold(begin,(t,i)=>t+jobs[i])
      val finish=if (a>b) a else b
      if (finish<low) finish else low
    })
  }
  run maskSelectiveTest = {
    val k=original
    val share=Set(Set(0,3))
    val plans=classes(1).powerset()
    val ok=plans.filter(ss=>earliest(ss)<=18)
    val cell=publish(empty(k),k,Set(0,3))
    val priv=individual(k)
    val privatePaths=priv.masks.keys().filter(p=>not(share.contains(signature(state(1,p)))))
    val held=priv.with("masks",privatePaths.mapBy(p=>priv.masks.get(p)))
    val order=[3,0,4,5,2,1]
    val take=dispatch(cell,k,held,Selective(share),earliest(share),order,U::right)
    val old=dispatch(cell,k,held.with("key",k.with("incarnation",7)),Selective(share),18,order,U::right)
    val missing=dispatch(empty(k),k,held,Selective(share),18,order,U::right)
    val fast=dispatch(empty(k),k,priv,choose(19,18),18,order,U::right)
    assert(and {
      earliest(Set())==19 and earliest(classes(1))==19 and earliest(share)==18 and plans.size()==8,
      ok==Set(share,share.union(Set(Set(0,2)))) and plans.forall(ss=>earliest(ss)>=18),
      choose(18,19)==Shared and choose(19,18)==Private and choose(-1,19)==Solo and choose(17,16)==Private,
      take._1==serial(1,U::right) and take==fast and old._1.path==[] and missing._1.path==[],
      old._2==take._2 and missing._2==take._2 and take._2.endB==23,
    })
  }
  // Both branches use the same two-layer arithmetic and score function as B.
  // The first operand varies with the request. All following inputs use the
  // original pending ID's embedding. B keeps its already published prefix.
  pure def leaf(seed:int,side:int): List[C::Row] = {
    val words=if (side==P::left) [seed,1,0] else [seed,1,M::embed(2),3]
    range(0,words.length()).foldl([], (xs,i)=>xs.append(P::row(side,16+i,words[i])))
  }
  pure def serialLeaf(seed:int,side:int): C::State =
    leaf(seed,side).foldl({mem:P::seeded(16,false,P::Fanout),out:[]},(s,r)=>{
      val layer=[0,1].foldl((s.mem,r),(acc,l)=>{
        val m=acc._1.put(C::key(l,r.cell),C::project(l,acc._2))
        (m,C::finish(acc._2,C::prefix(acc._2,l,m,C::key)))
      })
      {mem:layer._1,out:s.out.append(layer._2)}
    })
  pure def physicalRows(seed:int,packed:List[int],order:List[int]): C::State = {
    val logical=leaf(seed,P::left).concat(leaf(seed,P::right).slice(2,4)).concat(M::inputs(0))
    val input=packed.foldl([], (out,i)=>out.append(logical[i]))
    val mem=[0,1].foldl(P::seeded(16,true,P::Fanout),(acc,l)=>C::resident(P::peer).foldl(acc,(m,c)=>
      m.put(P::cellAddr(16,l,c,P::Fanout),M::initial.kv.get(C::addr(C::table,l,c)))))
    val lower=P::stage(16,0,input,order,mem,3,P::Fanout)
    P::stage(16,1,lower.out,order,lower.mem,3,P::Fanout)
  }
  pure def physical(seed:int,reverse:bool): C::State =
    physicalRows(seed,range(0,6),if (reverse) [5,4,3,2,1,0] else range(0,6))
  pure def greedy(h:int,ids:Set[int]): int = ids.fold(-1,(best,t)=>
    if (best<0 or M::rank(h,t)>M::rank(h,best) or (M::rank(h,t)==M::rank(h,best) and t<best)) t else best)
  run maskCausalTest = assert(Set(0,16,144).forall(seed=>Set(true,false).forall(back=>{
    val packed=physical(seed,back)
    val left=serialLeaf(seed,P::left)
    val right=serialLeaf(seed,P::right)
    val ref=left.out.concat(right.out.slice(2,4))
    val peer=M::inputs(0).head().cell
    val peerMem=[0,1].foldl(M::initial.kv,(m,l)=>m.put(C::addr(C::table,l,peer),
      packed.mem.get(P::cellAddr(16,l,peer,P::Fanout))))
    val peerResult={mem:peerMem,out:[packed.out[5]]}
    val want=rows.indices().fold(Map(),(t,i)=>t.put(rows[i],
      greedy(ref[i].h,direct(1,state(1,rows[i])))))
    val both=dispatchWith(filled(original),original,individual(original),Selective(Set(Set(0,3))),18,
      [2,5,3,0,4,1],(i,ids)=>greedy(packed.out[i].h,ids),peerResult)
    and {
      rows.indices().forall(i=>ref[i].h==packed.out[i].h) and peerResult==M::device(0),
      Set(P::left,P::right).forall(side=>Set(0,1).forall(l=>range(0,16+leaf(seed,side).length()).indices().forall(pos=>{
        val c=C::cell(side,pos)
        packed.mem.get(P::cellAddr(16,l,c,P::Fanout))==(if (side==P::left) left else right).mem.get(C::key(l,c))
      }))),
      both._1==walk(1,want) and both._1.path==(if (seed==0) U::right else if (seed==144) [1,0,0] else [1,2,130]),
      both._2.endB==23 and both._2.stream.writers.get(B::a)==M::initial.stream.writers.get(B::a) and
        both._2.stream.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
    }
  })))
}
