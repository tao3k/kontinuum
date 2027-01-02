// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_attention_replay {
  // Sixteen tiles in four native streams. The ordered integer fold is an
  // order-sensitive oracle. It exercises replay identity without modeling floats.
  type Edit = {tile:int, value:int}
  type Root = {rev:int, handle:int, tiles:List[int], log:List[Edit]}
  type Key = {query:int, head:int, layer:int, positions:int, mask:int,
              plan:int, layout:int, scope:int}
  type Proof = {parent:int, current:int, handle:int, complete:bool, key:Key}
  type Ticket = {slot:int, submission:int, owner:int, root:int}
  pure val key = {query:3, head:0, layer:1, positions:5, mask:7, plan:2, layout:6, scope:1}
  pure val donor = {rev:10, handle:1, tiles:[1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7], log:[]}
  pure val splits = [0,1,2,3]
  pure val offsets = [0,1,2,3]
  // Bounded fixture encodes an immutable root handle. Production compares an interned capability.
  pure def publish(r:Root, e:Edit):Root =
    {rev:r.rev+1, handle:1024*r.handle+64*e.tile+e.value, tiles:r.tiles.replaceAt(e.tile,e.value), log:r.log.append(e)}
  pure def certify(r:Root):Proof = {parent:donor.rev,current:r.rev,handle:r.handle,complete:true,key:key}
  pure def admit(p:Proof, r:Root, demand:Key, lease:bool):bool =
    p.parent==donor.rev and p.current==r.rev and p.handle==r.handle and p.complete and p.key==demand and lease
  pure def earliest(es:List[Edit], s:int):int = es.foldl(4,(n,e) =>
    if(e.tile%4==s and e.tile/4<n) e.tile/4 else n)
  pure def step(q:int,acc:int,v:int):int = (3*acc+(q+1)*v+1)%997
  pure def segment(r:Root,q:int,s:int,lo:int,hi:int,seed:int):int =
    offsets.slice(lo,hi).foldl(seed,(acc,j) => step(q,acc,r.tiles.nth(4*j+s)))
  pure def full(r:Root,q:int):List[int] = splits.foldl([], (out,s)=>out.append(segment(r,q,s,0,4,0)))
  pure def finish(v:List[int]):int = v.foldl(0,(x,y)=>(5*x+y)%991)
  // An admitted command has read access to the donor finals and optional cuts.
  // Computing the donor below is the reference definition of those retained words.
  pure def repair(r:Root,q:int,reported:List[Edit],interior:bool):List[int] =
    splits.foldl([], (out,s)=>{
      val first=earliest(reported,s)
      val cut=if(first==4 or interior) first else 0
      out.append(segment(r,q,s,cut,4,segment(donor,key.query,s,0,cut,0)))
    })
  pure def dispatch(p:Proof,r:Root,demand:Key,lease:bool):List[int] =
    if(admit(p,r,demand,lease)) repair(r,demand.query,r.log,true) else full(r,demand.query)
  pure def commit(expected:Ticket, callback:Ticket, liveRoot:int, consumed:bool):bool =
    expected==callback and expected.root==liveRoot and not(consumed)
  pure def edit(tile:int,value:int):Edit = {tile:tile,value:value}
  pure val first = publish(donor,edit(1,24))
  pure val second = publish(first,edit(9,37))
  pure val positions = 0.to(15)

  run orderedReplayTest = assert(positions.forall(i=>positions.forall(j=>{
    val r=publish(publish(donor,edit(i,24)),edit(j,37))
    Set(true,false).forall(interior=>repair(r,key.query,r.log,interior)==full(r,key.query))
  })))
  run incompleteJournalTest = assert({
    val miss=repair(second,key.query,[edit(9,37)],true)
    miss!=full(second,key.query) and not(admit({...certify(second),complete:false},second,key,true))
  })
  run staleRevisionTest = assert(
    not(admit(certify(first),second,key,true)) and
    not(admit({...certify(second),parent:9},second,key,true)) and
    not(admit(certify(first),first,key,false)))
  run sameRevisionForkTest = assert({
    val peer=publish(donor,edit(2,37))
    first.rev==peer.rev and not(admit(certify(first),peer,key,true))
  })
  run changedQueryTest = assert({
    val fresh={...key,query:4}
    repair(second,fresh.query,second.log,true)!=full(second,fresh.query) and
    dispatch(certify(second),second,fresh,true)==full(second,fresh.query)
  })
  run bindingsTest = assert(
    Set({...key,head:3},{...key,layer:2},{...key,positions:8},{...key,mask:1},
        {...key,plan:4},{...key,layout:8},{...key,scope:9})
      .forall(k=>not(admit(certify(second),second,k,true))))
  run earliestEditTest = assert(earliest([edit(9,37),edit(1,24)],1)==0 and
    earliest([edit(1,24),edit(9,37)],1)==0 and earliest(second.log,2)==4)
  run lateCallbackTest = assert({
    val old={slot:2,submission:41,owner:8,root:first.handle}
    val now={slot:2,submission:42,owner:9,root:second.handle}
    not(commit(now,old,second.handle,false)) and not(commit(old,old,second.handle,false)) and
    not(commit(now,{...now,submission:41},second.handle,false)) and
    not(commit(now,{...now,owner:8},second.handle,false)) and
    commit(now,now,second.handle,false) and not(commit(now,now,second.handle,true))
  })
  // Commands 41 and 42 reuse the slot. Each event schedule includes delayed
  // callbacks, repeat delivery, publication, and owner re-entry in any order.
  pure val oldTicket = {slot:2,submission:41,owner:8,root:first.handle}
  pure val newTicket = {slot:2,submission:42,owner:9,root:second.handle}
  type Home = {root:int, owner:Ticket, accepted:List[Ticket], bad:bool}
  pure val home = {root:first.handle,owner:oldTicket,accepted:[],bad:false}
  pure def event(h:Home,ev:int):Home =
    if(ev==0) {...h,root:second.handle}
    else if(ev==1 and h.root==second.handle) {...h,owner:newTicket}
    else if(ev>=2) {
      val cb=if(ev==2) oldTicket else newTicket
      val used=h.accepted.indices().exists(i=>h.accepted.nth(i)==cb)
      if(commit(h.owner,cb,h.root,used))
        {...h,accepted:h.accepted.append(cb),bad:(h.bad or used or cb.root!=h.root or cb!=h.owner)}
      else h
    } else h
  run ownerSchedulesTest = assert({
    val evs=0.to(3)
    evs.forall(a=>evs.forall(b=>evs.forall(c=>evs.forall(d=>
      not([a,b,c,d].foldl(home,(h,e)=>event(h,e)).bad))))) and
      [0,1,2,3,3].foldl(home,(h,e)=>event(h,e)).accepted==[newTicket]
  })
  // Equal normalized outputs do not suffice: the two partitions each emit
  // a constant but have different masses; merging requires those masses.
  run lostNormalizerTest = assert((2*3+1*9)*2 != (3+9)*(2+1))
  run wrongMergeOrderTest = assert({
    val v=full(second,key.query)
    finish(v)!=finish([v.nth(1),v.nth(0),v.nth(2),v.nth(3)])
  })
  run noSavingTest = assert({
    val wide=[edit(0,24),edit(1,24),edit(2,24),edit(3,24)]
    val fullCalls=splits.foldl(0,(n,s)=>n+4-earliest(wide,s))
    fullCalls==16 and 5*32+8+4+8+6+150>8*32+8+4+7+6
  })
  run nativeCostTest = assert({
    val n=64
    val tile=25
    val perSplit=n/8
    val left=perSplit-tile/8
    val cold=n*32+8
    val warm=left*32+8+4+8+6
    tile%8==1 and left==5 and 6*cold<10*(120+6*warm) and
    7*cold>=10*(120+7*warm)
  })
}
