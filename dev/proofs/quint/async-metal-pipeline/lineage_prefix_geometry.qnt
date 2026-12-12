// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module lineage_prefix_geometry {
  pure def lo(x:int,y:int):int = if(x<y) x else y
  pure def hi(x:int,y:int):int = if(x>y) x else y
  type Row={pt:List[int],pos:int}
  pure def full(r:Row,tpb:int):int = lo((r.pos+1)/tpb,r.pt.length())
  pure def supports(a:Row,b:Row,k:int,tpb:int):bool =
    k<=full(a,tpb) and k<=full(b,tpb) and 0.to(k-1).forall(i=>a.pt[i]>=0 and a.pt[i]==b.pt[i])
  pure def lcp(a:Row,b:Row,tpb:int):int =
    0.to(lo(full(a,tpb),full(b,tpb))).filter(k=>supports(a,b,k,tpb)).fold(0,(best,k)=>hi(best,k))
  pure def reference(rows:List[Row],tpb:int):int =
    if(rows.length()<2) 0 else 1.to(rows.length()-1).fold(full(rows[0],tpb),
      (n,i)=>lo(n,lcp(rows[0],rows[i],tpb)))
  pure def neighbors(rows:List[Row],tpb:int):int =
    if(rows.length()<2) 0 else 1.to(rows.length()-1).fold(full(rows[0],tpb),
      (n,i)=>lo(n,lcp(rows[i-1],rows[i],tpb)))
  pure val a:Row = {pt:[3,4],pos:127}
  pure val b:Row = {pt:[3,7],pos:127}
  pure val hole:Row = {pt:[3,-1],pos:127}
  pure val partial:Row = {pt:[3,4],pos:126}
  pure val short:Row = {pt:[3],pos:127}
  pure val cases=Set(a,b,hole,partial,short,{pt:[],pos:0},{pt:[5,4],pos:127})
  run allIntervalsTest=assert(cases.tuples(cases).tuples(cases).forall(t=>{
    val rows=[t._1._1,t._1._2,t._2]
    0.to(3).forall(i=>i.to(3).forall(j=>{
      val group=rows.slice(i,j)
      neighbors(group,64)==reference(group,64)
    }))
  }))
  run invalidReuseTest=assert(reference([a,a],64)==2 and neighbors([a,b],64)==1 and
    neighbors([a,partial],64)==1 and neighbors([hole,hole],64)==1 and neighbors([short],64)==0)

  // The comparator examines signed page IDs even after an equal negative
  // sentinel. Only lcp stops at that sentinel. Longer visible rows sort first.
  pure def precedes(rs:List[Row],tpb:int,i:int,j:int):bool = {
    val x=rs[i]
    val y=rs[j]
    val nx=full(x,tpb)
    val ny=full(y,tpb)
    val lim=lo(nx,ny)
    val first=range(0,lim).foldl(lim,(k,p)=>if(k==lim and x.pt[p]!=y.pt[p]) p else k)
    if(first<lim) x.pt[first]<y.pt[first] else if(nx!=ny) nx>ny else i<j
  }
  pure def permutation(rs:List[Row],tpb:int):List[int] =
    range(0,rs.length()).foldl([],(sorted,i)=>{
      val cut=sorted.select(j=>precedes(rs,tpb,j,i)).length()
      sorted.slice(0,cut).append(i).concat(sorted.slice(cut,sorted.length()))
    })
  type Group={start:int,len:int,sh:int}
  type Geometry={order:List[int],clusters:List[Group],lin:List[(List[int],int)],linSaved:int,
    tiles:List[(int,int,int,int)],byRow:int->int,superSaved:int}
  // opt=false is the anchor reference (no adjacent cache). Both emit the
  // same value-level descriptors; a native call builds only the selected arm.
  pure def geometry(rs:List[Row],tpb:int,mul:int,opt:bool):Geometry = {
    val order=permutation(rs,tpb)
    val sorted=order.foldl([],(xs,i)=>xs.append(rs[i]))
    val n=order.length()
    val threshold=(64+tpb-1)/tpb
    val adj=if(opt) range(1,n).foldl([],(xs,i)=>xs.append(lcp(sorted[i-1],sorted[i],tpb))) else []
    val starts=range(1,n).foldl([0],(xs,i)=>{
      val probe=if(opt) adj[i-1] else lcp(sorted[xs[xs.length()-1]],sorted[i],tpb)
      if(probe<threshold) xs.append(i) else xs
    }).append(n)
    def shared(start,len)=if(len<=1) 0 else if(opt)
      range(start+1,start+len).foldl(adj[start],(k,i)=>lo(k,adj[i-1]))
      else reference(sorted.slice(start,start+len),tpb)
    val groups=range(0,starts.length()-1).foldl([],(xs,i)=>{
      val p=starts[i]
      val count=starts[i+1]-p
      xs.append({start:p,len:count,sh:shared(p,count)})
    })
    val empty:Geometry={order:order,clusters:groups,lin:[],linSaved:0,tiles:[],byRow:Map(),superSaved:0}
    groups.foldl(empty,(acc,g)=>{
      val byRow=range(g.start,g.start+g.len).foldl(acc.byRow,(m,i)=>m.put(order[i],g.sh))
      val tiles=range(0,(g.len*mul+31)/32).foldl(acc.tiles,
        (ts,t)=>ts.append((g.start,g.len,32*t,g.sh)))
      val lins=range(0,(g.len+3)/4).foldl((acc.lin,acc.linSaved),(ls,i)=>{
        val p=g.start+4*i
        val cnt=lo(4,g.start+g.len-p)
        val sh=shared(p,cnt)
        val lanes=range(0,4).foldl([],(xs,k)=>xs.append(if(k<cnt) order[p+k] else -1))
        (ls._1.append((lanes,sh)),ls._2+(if(sh>=threshold) (cnt-1)*sh else 0))
      })
      {...acc,byRow:byRow,tiles:tiles,lin:lins._1,linSaved:lins._2,
        superSaved:acc.superSaved+(if(g.sh>=threshold) (g.len-1)*g.sh else 0)}
    })
  }
  pure def privateMax(rs:List[Row],g:Geometry,tpb:int):int =
    range(0,rs.length()).foldl(0,(m,i)=>hi(m,hi(0,rs[i].pos/16-g.byRow.get(i)*(tpb/16)+1)))
  type Policy={audit:bool,overrideMode:int,buffersAndLin:bool,superPipelines:bool,fastFA2:bool}
  pure val fast:Policy={audit:false,overrideMode:0,buffersAndLin:true,superPipelines:true,fastFA2:false}
  // Mode 0 delegates to the original encoder, 1 is LIN4, 2 is SUPER32.
  pure def choose(g:Geometry,tpb:int,p:Policy,tailMax:int):int = {
    val biggest=g.clusters.foldl(0,(m,c)=>hi(m,c.len))
    val tokens=g.clusters.foldl(0,(m,c)=>hi(m,c.sh*tpb))
    val request=if(p.overrideMode==0) biggest>=12 and tokens>=512 else p.overrideMode==2
    if(not(p.buffersAndLin) or (not(p.audit) and p.fastFA2) or biggest<2 or tokens<64) 0
    else if(not(p.audit) and request and p.superPipelines and g.tiles.length()>0 and
      g.tiles.length()<=256 and tailMax<=32) 2
    else if(g.linSaved>0) 1 else 0
  }
  type Ticket={backend:int,slot:int,queue:int,epoch:int,plan:int}
  type Command={key:Ticket,rs:List[Row],tpb:int,mul:int,image:int,held:bool}
  type Cache={key:Ticket,image:int,tpb:int,mul:int,g:Geometry,tailMax:int}
  pure def prepare(c:Command,opt:bool):Cache = {
    val g=geometry(c.rs,c.tpb,c.mul,opt)
    {key:c.key,image:c.image,tpb:c.tpb,mul:c.mul,g:g,tailMax:privateMax(c.rs,g,c.tpb)}
  }
  pure def admits(c:Command,cache:Cache):bool =
    c.held and c.key==cache.key and c.image==cache.image and c.tpb==cache.tpb and c.mul==cache.mul
  pure def bind(c:Command,cache:Cache,p:Policy):(Geometry,int) = {
    val plan=if(admits(c,cache)) cache else prepare(c,false)
    (plan.g,choose(plan.g,c.tpb,p,plan.tailMax))
  }
  type Layer={index:int,offset:int,kvBytesPerToken:int,alreadyCounted:bool}
  // Per-layer counter increments in this helper, excluding the earlier
  // generic command plan. Offsets are byte offsets in the bound slab.
  pure def accounting(c:Command,choice:(Geometry,int),l:Layer):(int,int,int,int) = {
    val saved=if(l.alreadyCounted or choice._2==0) 0
      else if(choice._2==2) choice._1.superSaved else choice._1.linSaved
    (l.offset,saved,saved*c.tpb*l.kvBytesPerToken,
      if(saved>0 and l.offset==0 and l.index==0) 1 else 0)
  }
  pure val rows12=range(0,12).foldl([],(rs,i)=>rs.append({
    pt:range(0,8).concat(range(0,9).foldl([],(xs,j)=>xs.append(100+12*j+11-i))),pos:1023}))
  pure val cmd:Command={key:{backend:1,slot:0,queue:9,epoch:41,plan:4},
    rs:rows12,tpb:64,mul:6,image:1,held:true}
  run dispatchTest=assert({
    val ref=prepare(cmd,false)
    val cand=prepare(cmd,true)
    val g=cand.g
    ref==cand and g.order[0]==11 and g.order[11]==0 and g.clusters==[{start:0,len:12,sh:8}] and
      g.tiles==[(0,12,0,8),(0,12,32,8),(0,12,64,8)] and g.linSaved==72 and g.superSaved==88 and
      g.lin[0]==([11,10,9,8],8) and cand.tailMax==32 and bind(cmd,cand,fast)._2==2 and
      bind(cmd,cand,{...fast,audit:true})._2==1 and bind(cmd,cand,{...fast,overrideMode:1})._2==1 and
      bind(cmd,cand,{...fast,superPipelines:false})._2==1 and bind(cmd,cand,{...fast,fastFA2:true})._2==0 and
      bind(cmd,cand,{...fast,buffersAndLin:false})._2==0
  })
  run scopeTest=assert({
    val cache=prepare(cmd,true)
    val resumed={...cmd,key:{...cmd.key,epoch:42},image:2,
      rs:rows12.replaceAt(0,{...rows12[0],pos:1024})}
    val ref=prepare(resumed,false)
    val cow={...resumed,rs:resumed.rs.replaceAt(0,{...resumed.rs[0],pt:resumed.rs[0].pt.replaceAt(0,90)}),image:3}
    val cut=prepare(cow,false)
    ref.g==cache.g and ref.tailMax==33 and choose(ref.g,64,fast,cache.tailMax)==2 and
      bind(resumed,cache,fast)==(ref.g,1) and
      cut.g.byRow.get(0)==0 and cut.g.byRow.get(11)==8 and prepare(cow,true)==cut and
      cut.g.lin[3]==([0,-1,-1,-1],0) and bind(cow,cache,fast)==(cut.g,1) and
      not(admits({...cmd,key:{...cmd.key,plan:5}},cache)) and
      not(admits({...cmd,key:{...cmd.key,queue:10}},cache)) and
      not(admits({...cmd,image:2},cache)) and not(admits({...cmd,held:false},cache))
  })
  run mixedGroupsTest=assert({
    val rs=[a,a,b,partial,b,hole,short]
    val g=geometry(rs,64,2,false)
    val privateRows=[{pt:[0],pos:63},{pt:[1],pos:63},{pt:[2],pos:63},{pt:[3],pos:63}]
    val none=geometry(privateRows,64,2,true)
    val suffix=geometry([{pt:[3,-1,8],pos:191},{pt:[3,-1,4],pos:191},a,a],64,2,true)
    val deeper=geometry([a,a,a,a,b],64,2,true)
    g==geometry(rs,64,2,true) and g.order==[5,0,1,2,4,3,6] and g.lin[1]==([4,3,6,-1],1) and
      suffix.order==[1,0,2,3] and suffix.clusters[0].sh==1 and
      deeper==geometry([a,a,a,a,b],64,2,false) and deeper.clusters[0].sh==1 and
      deeper.lin[0]._2==2 and deeper.lin[1]._2==0 and deeper.linSaved==6 and
      choose(none,64,fast,privateMax(privateRows,none,64))==0
  })
  run layerAccountingTest=assert({
    val cand=prepare(cmd,true)
    val ref=prepare(cmd,false)
    val l={index:0,offset:0,kvBytesPerToken:256,alreadyCounted:false}
    val audit={...fast,audit:true}
    val l1={...l,index:1,offset:4096}
    val obs=bind(cmd,cand,fast)
    val obs1=bind(cmd,cand,audit)
    obs==(ref.g,choose(ref.g,64,fast,ref.tailMax)) and
      obs1==(ref.g,choose(ref.g,64,audit,ref.tailMax)) and
      accounting(cmd,obs,l)==(0,88,88*64*256,1) and
      accounting(cmd,obs1,l1)==(4096,72,72*64*256,0) and
      accounting(cmd,obs1,{...l1,alreadyCounted:true})==(4096,0,0,0)
  })
}
