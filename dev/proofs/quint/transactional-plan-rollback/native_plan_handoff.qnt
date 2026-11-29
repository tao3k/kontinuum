// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module native_plan_handoff {
  // Anonymous descriptors. Numerical kernels and any recursive rule blocks
  // must already have qualified semantics for their declared domains.
  type Source = { ops:List[str], weights:int, tokenizer:int }
  type Row = { id:int, backend:int, start:int, end:int }
  type Reg = { rows:Set[Row], caps:Set[int], deny:int, left:bool }
  type World = { src:Source, reg:Reg, abi:int, layout:int, proc:int, device:int, branch:int, baked:bool }
  type Tables = { crossed:Set[int], admitted:Set[int], cover:int -> int }
  type Recipe = { operations:List[str], stages:int -> int, abi:int, layout:int, embedded:List[int] }
  type Image = { graph:List[str], weights:int, tokenizer:int, schema:int, recipe:Recipe, tables:Tables }
  type Head = { scope:int, generation:int, policy:int }
  type Packet = { head:Head, origin:World, body:Image }
  pure val graphs = Set(["project","cut","project","commit"],["update","update","cut","read","commit"])
  pure def barriers(s: Source): Set[int] = s.ops.indices().filter(i => Set("cut","commit").contains(s.ops.nth(i)))
  pure def slots(s: Source): Set[int] = s.ops.indices().exclude(barriers(s))
  pure def row(i: int,b: int): Row = { id:10*b+i,backend:b,start:i,end:i }
  pure val overlap: Row = { id:50,backend:2,start:0,end:3 }
  pure def initial(ops: List[str],w: int): World = {
    val s = { ops:ops, weights:w, tokenizer:1 }
    val catalog = slots(s).tuples(Set(1,2)).map(pair => row(pair._1,pair._2))
    val endpoints = barriers(s).filter(i => slots(s).contains(i+1)).map(i =>
      {id:100+i,backend:2,start:i,end:i+1})
    { src:s, reg:{rows:catalog.union(endpoints).union(Set(overlap)),caps:Set(1,2),deny:-1,left:true},
      abi:1,layout:16,proc:7,device:1,branch:1,baked:false }
  }
  pure def crossesCut(w: World,r: Row): bool = barriers(w.src).exists(i =>
    (r.start<i and i<r.end) or i==r.end or (w.reg.left and i==r.start))
  pure def eligible(w: World,r: Row,x: bool): bool = w.reg.caps.contains(r.backend) and r.id!=w.reg.deny and not(x)
  pure def eligibleIds(rs: Set[Row],f: Row => bool): Set[int] = rs.filter(f).map(r => r.id)
  pure def choices(w: World,legal: Set[int],i: int): Set[int] =
    eligibleIds(w.reg.rows,r => r.backend==2 and r.start==i and r.end==i and legal.contains(r.id))
  pure def winner(ids: Set[int]): int = ids.fold(-1,(best,i) => if (best<0 or i<best) i else best)
  pure def embedded(w:World): List[int] = if (w.baked) [w.src.weights] else []
  pure def imageAt(w: World,t: Tables): Image =
    { graph:w.src.ops,weights:w.src.weights,tokenizer:w.src.tokenizer,schema:1,
      recipe:{operations:w.src.ops,stages:t.cover,abi:w.abi,layout:w.layout,embedded:embedded(w)},tables:t }
  pure def cold(w: World): Image = {
    val x = eligibleIds(w.reg.rows,r => crossesCut(w,r))
    val a = eligibleIds(w.reg.rows,r => eligible(w,r,x.contains(r.id)))
    imageAt(w,{crossed:x,admitted:a,cover:slots(w.src).mapBy(i => winner(choices(w,a,i)))})
  }
  // Recompute a crossesCut only for new candidates or affected cut witnesses.
  // In this catalog a row's entire record is immutable under its unique ID.
  pure def patch(prev: World,updated: World,t: Tables): Image = {
    val x = eligibleIds(updated.reg.rows,r =>
      if (not(prev.reg.rows.contains(r)) or barriers(prev.src)!=barriers(updated.src) or
          (prev.reg.left!=updated.reg.left and barriers(updated.src).contains(r.start))) crossesCut(updated,r)
      else t.crossed.contains(r.id))
    val a = eligibleIds(updated.reg.rows,r => {
      val blocked = x.contains(r.id)
      if (not(prev.reg.rows.contains(r)) or blocked!=t.crossed.contains(r.id) or
          prev.reg.caps.contains(r.backend)!=updated.reg.caps.contains(r.backend) or
          (prev.reg.deny==r.id)!=(updated.reg.deny==r.id)) eligible(updated,r,blocked)
      else t.admitted.contains(r.id)
    })
    val c = slots(updated.src).mapBy(i => {
      val old = choices(prev,t.admitted,i)
      val live = choices(updated,a,i)
      if (not(t.cover.keys().contains(i)) or old!=live) winner(live) else t.cover.get(i)
    })
    imageAt(updated,{crossed:x,admitted:a,cover:c})
  }
  // Independent full check can also accept a submitted closure without
  // trusting its issuer. Validate the source and closed-world universe first.
  pure def check(w: World,s: Image): bool = {
    val rs = w.reg.rows
    val t = s.tables
    val ids = rs.map(r => r.id)
    s==imageAt(w,t) and ids.size()==rs.size() and t.crossed.subseteq(ids) and t.admitted.subseteq(ids) and
      rs.forall(r => t.crossed.contains(r.id)==crossesCut(w,r) and
        t.admitted.contains(r.id)==eligible(w,r,t.crossed.contains(r.id))) and
      t.cover.keys()==slots(w.src) and slots(w.src).forall(i => t.cover.get(i)==winner(choices(w,t.admitted,i)))
  }
  // An independent authority resolves the exact old packet in an approved
  // namespace. The final install must also match the currently authorized head.
  pure def trusted(original:Packet, incoming:Packet, granted:bool): bool = granted and original==incoming
  pure def fullCover(w: World,s:Image): bool = slots(w.src).forall(i => s.tables.cover.get(i)>=0)
  pure val parts = Set("model","arena","batch","queue","ctx","submit","retire","actor")
  pure def matchKey(w:World,r:str): List[int] =
    if (r=="model") [w.src.weights] else if (r=="arena") [w.layout]
    else if (r=="batch") [w.src.weights,w.layout] else if (r=="actor") [w.branch]
    else if (r=="queue") [w.device] else if (r=="ctx") [w.device,w.src.weights,w.layout]
    else [w.device,w.src.weights,w.layout,w.abi].concat(embedded(w))
  pure def stamp(w:World,r:str): List[int] = [w.proc].concat(matchKey(w,r))
  pure def bindings(w:World): str -> List[int] = parts.mapBy(r => stamp(w,r))
  // A verified immutable installation token is minted through either path.
  // The authority qualifies the BASE closure and independently supplies the
  // current rule definitions/catalog for patch. compare-and-install resolves
  // the current world and head at the same linearization point.
  pure def recheck(h:Head,w:World,s:Image): Set[Packet] =
    if (check(w,s)) Set({head:h,origin:w,body:s}) else Set()
  pure def derive(original:Packet,file:Packet,allowed:bool,h:Head,w:World): Set[Packet] =
    if (trusted(original,file,allowed))
      Set({head:h,origin:w,body:patch(file.origin,w,file.body.tables)}) else Set()
  pure def mayInstall(grants:Set[Packet],live:Head,w:World,s:Image,hs:str -> List[int],qualified:bool): bool =
    grants.contains({head:live,origin:w,body:s}) and qualified and fullCover(w,s) and hs==bindings(w)

  // The added row is cheaper than the incumbent. It was absent from all
  // previous positive supports. Removing it later must restore the incumbent.
  pure val alternative:Row = {id:1,backend:2,start:0,end:0}
  pure def variants(w:World): Set[World] = Set(w,
    { ...w,reg:{...w.reg,deny:20} }, { ...w,reg:{...w.reg,deny:10} },
    { ...w,reg:{...w.reg,rows:w.reg.rows.union(Set(alternative))} },
    { ...w,reg:{...w.reg,caps:Set(1)} }, { ...w,reg:{...w.reg,left:false} },
    { ...w,abi:2 }, { ...w,layout:32 }, { ...w,src:{ ...w.src,weights:9 } })
  run closureMatrixTest = assert({
    val worlds = graphs.map(ops => variants(initial(ops,5))).flatten()
    worlds.forall(before => worlds.forall(after => {
      val prior = cold(before)
      val repaired = patch(before,after,prior.tables)
      repaired==cold(after) and check(after,repaired)
    }))
  })
  run trustAndCompletenessTest = assert(graphs.forall(ops => {
    val w = initial(ops,5)
    val good = cold(w)
    val h = {scope:3,generation:7,policy:1}
    val packet = {head:h,origin:w,body:good}
    val t = good.tables
    val missingCPU = {...good,tables:{...t,admitted:t.admitted.exclude(Set(10))}}
    val forged = {...packet,body:missingCPU}
    val newW = {...w,reg:{...w.reg,rows:w.reg.rows.union(Set(alternative))}}
    val newS = patch(w,newW,t)
    val deny = {...w,reg:{...w.reg,deny:20}}
    val partial = patch(w,deny,t)
    trusted(packet,packet,true) and not(trusted(packet,forged,true)) and not(trusted(packet,packet,false)) and
      not(trusted(packet,{...packet,head:{...h,scope:8}},true)) and not(trusted(packet,{...packet,origin:newW},true)) and
      not(check(w,missingCPU)) and fullCover(w,missingCPU) and
      not(check(w,{...good,tables:{...t,admitted:t.admitted.union(Set(999))}})) and
      not(check(w,{...good,graph:good.graph.replaceAt(0,"commit")})) and not(check(w,{...good,tokenizer:9})) and
      derive(packet,forged,true,h,w)==Set() and derive(packet,packet,false,h,w)==Set() and
      not(mayInstall(recheck(h,w,good),h,w,missingCPU,bindings(w),true)) and
      derive(packet,packet,true,h,newW)==recheck(h,newW,newS) and
      not(check(newW,good)) and newS.tables.cover.get(0)==1 and
      check(deny,partial) and not(fullCover(deny,partial)) and
      not(mayInstall(recheck(h,deny,partial),h,deny,partial,bindings(deny),true)) and
      mayInstall(derive(packet,packet,true,h,w),h,w,good,bindings(w),true) and not(mayInstall(derive(packet,packet,true,h,w),h,w,good,bindings(w),false)) and
      not(mayInstall(recheck(h,w,good),{...h,generation:9},w,good,bindings(w),true))
  }))
  run ruleEditsTest = assert(graphs.forall(ops => {
    val base = initial(ops,5)
    val prior = cold(base).tables
    val deny = {...base,reg:{...base.reg,deny:20}}
    val removed = patch(base,deny,prior)
    val boundary = {...base,reg:{...base.reg,left:false}}
    val opened = patch(base,boundary,prior)
    val endpoints = base.reg.rows.filter(r => r.id>=100).map(r => r.id)
    endpoints.size()>0 and removed.tables.crossed==prior.crossed and
      removed.tables.admitted==prior.admitted.exclude(Set(20)) and
      slots(base.src).filter(i => prior.cover.get(i)!=removed.tables.cover.get(i))==Set(0) and
      not(fullCover(deny,removed)) and
      opened.tables.crossed==prior.crossed.exclude(endpoints) and
      opened.tables.admitted==prior.admitted.union(endpoints) and opened.tables.cover==prior.cover
  }))
  run weightSubstitutionTest = assert(graphs.forall(ops => Set(false,true).forall(b => {
    val base = { ...initial(ops,5), baked:b }
    val prior = cold(base)
    Set(0,5,9999).forall(wid => {
      val other = {...base,src:{...base.src,weights:wid}}
      val s = patch(base,other,prior.tables)
      s==cold(other) and check(other,s) and s.tables==prior.tables and
        (s.recipe==prior.recipe)==(not(b) or wid==5) and
        check(other,{...s,recipe:prior.recipe})==(not(b) or wid==5) and
        (stamp(other,"model")==stamp(base,"model"))==(wid==5) and
        (s.weights==prior.weights)==(wid==5)
    })
  })))
  run bindingMatrixTest = assert(graphs.forall(ops => {
    val w = initial(ops,5)
    val call = {...w,abi:2}
    val layout = {...w,layout:32}
    val fresh = {...call,proc:8}
    val h = {scope:3,generation:7,policy:1}
    val hs = bindings(w)
    val s = cold(call)
    val need = parts.filter(r => hs.get(r)!=stamp(call,r))
    val saved = {head:h,origin:w,body:cold(w)}
    val handoff = derive(saved,saved,true,h,fresh)
    s.tables==cold(w).tables and s.recipe.abi!=cold(w).recipe.abi and
      need==Set("submit","retire") and parts.forall(r => hs.get(r)!=stamp(fresh,r)) and
      mayInstall(handoff,h,fresh,cold(fresh),bindings(fresh),true) and
      not(mayInstall(handoff,h,fresh,cold(fresh),hs,true)) and
      parts.filter(r => hs.get(r)!=stamp(layout,r))==Set("arena","batch","ctx","submit","retire") and
      parts.powerset().forall(chosen => {
        val rebound = parts.mapBy(r => if (chosen.contains(r)) stamp(call,r) else hs.get(r))
        mayInstall(recheck(h,call,s),h,call,s,rebound,true)==need.subseteq(chosen)
      })
  }))
}
