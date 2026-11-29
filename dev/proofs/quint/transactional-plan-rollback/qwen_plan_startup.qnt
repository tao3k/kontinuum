// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module qwen_plan_startup {
  // The seven-position Q4 witness in compile.ss; numeric keys denote identities.
  type Keys = { sem:int, rules:int, target:int }
  type Node = { op:str, effect:str, boundary:bool, done:str, numeric:str, reads:List[str], writes:List[str] }
  pure val stepNode = { op:"step", effect:"state", boundary:false, done:"row", numeric:"q4-greedy",
    reads:["weights","kv@in","pending"], writes:["kv@out","proposal"] }
  pure val captureNode = { op:"capture", effect:"capture", boundary:true, done:"root-held", numeric:"exact-control",
    reads:["state","proposal","frontier"], writes:["cut"] }
  pure val validateNode = { op:"validate", effect:"verify", boundary:true, done:"verdict", numeric:"exact-control",
    reads:["proposal","replays"], writes:["accepted"] }
  pure val commitNode = { op:"commit", effect:"external", boundary:true, done:"stable-segment", numeric:"exact-control",
    reads:["accepted","frontier"], writes:["frontier"] }
  pure val program = [stepNode,captureNode,stepNode,captureNode,stepNode,validateNode,commitNode]
  pure val positions = 0.to(6)
  pure val roles = ["accepted","cut","frontier","kv@in","kv@out","pending","proposal","replays","state","weights"]
  pure val qwen = { sem:1, rules:1, target:2 }
  type Graph = { sem:int, nodes:List[Node] }
  type Product = { graph:Graph, legal:Set[int], code:List[str], target:int }
  pure def logical(k: Keys): Graph = { sem:k.sem, nodes:program }
  pure val candidates = Set((10,1,4,0,0),(11,1,4,2,2),(12,1,4,4,4),(20,2,4,0,0),(21,2,4,2,2),
    (22,2,4,4,4),(30,2,4,2,4),(31,3,4,2,2),(32,2,4,1,2))
  pure def admit(g: Graph, rules: int): Set[int] = {
    val caps = if (rules==1) Set((1,4),(2,4),(3,32)) else Set((1,4),(3,32))
    candidates.filter(r => caps.contains((r._2,r._3)) and
      not(positions.exists(i => r._4<=i and i<=r._5 and g.nodes.nth(i).boundary))).map(r => r._1)
  }
  // Empty code is an unsupported plan. The loader cannot silently change target.
  pure def lower(g: Graph, ids: Set[int], target: int): Product = {
    val entry = if (target==2) "metal-q4-submit-retire" else "numpy-q4-forward"
    val ok = positions.forall(i => g.nodes.nth(i).op!="step" or
      candidates.exists(r => r._2==target and r._4==i and r._5==i and ids.contains(r._1)))
    { graph:g, legal:ids, target:target, code:if (ok) g.nodes.foldl([],(s,n) => s.append(if (n.op=="step") entry else n.op)) else [] }
  }
  pure def compile(k: Keys): Product = {
    val g = logical(k)
    lower(g,admit(g,k.rules),k.target)
  }

  // An exchange projection with stable occurrence position, two directions of
  // ports, explicit operand/output ordinal, and archive-local role/occurrence IDs.
  // Direction is a port property, not a requirement for two adjacency indexes.
  type Port = (int,bool,int,int)
  type GraphRows = { sem:int, legal:Set[int], target:int, nodes:int -> (int,Node,str), labels:int -> str, ports:Set[Port] }
  pure def numbered(i: int,last: int,flip: bool): int = if (flip) last-i else i
  pure def edgesFor(i: int,dst: bool,names: List[str],flip: bool): Set[Port] =
    names.indices().map(ord => {
      val ri = roles.indices().filter(j => roles.nth(j)==names.nth(ord)).getOnlyElement()
      (numbered(i,6,flip),dst,ord,numbered(ri,9,flip))
    })
  pure def pack(p: Product, flip: bool): GraphRows = {
    val rows = positions.mapBy(id => {
      val pos = numbered(id,6,flip)
      val node = p.graph.nodes.nth(pos)
      (pos,{ ...node, reads:[], writes:[] },p.code.nth(pos))
    })
    val ports = positions.fold(Set(),(acc,i) => {
      val n = p.graph.nodes.nth(i)
      acc.union(edgesFor(i,false,n.reads,flip)).union(edgesFor(i,true,n.writes,flip))
    })
    { sem:p.graph.sem, legal:p.legal, target:p.target, nodes:rows, labels:roles.indices().mapBy(i => roles.nth(numbered(i,9,flip))), ports:ports }
  }
  pure def side(a: GraphRows,id: int,dst: bool): Set[Port] = a.ports.filter(e => e._1==id and e._2==dst)
  pure def complete(a: GraphRows): bool = and {
    a.nodes.keys().size()==7 and a.nodes.keys().map(i => a.nodes.get(i)._1)==positions,
    a.labels.keys().size()==10 and a.labels.keys().map(i => a.labels.get(i))==roles.indices().map(i => roles.nth(i)),
    a.ports.forall(e => a.nodes.keys().contains(e._1) and a.labels.keys().contains(e._4)),
    a.nodes.keys().forall(i => Set(true,false).forall(w => {
      val ps = side(a,i,w)
      ps.map(e => e._3)==0.to(ps.size()-1)
    })),
  }
  pure def portsAt(a: GraphRows,id: int,w: bool): List[str] = {
    val ps = side(a,id,w)
    range(0,ps.size()).foldl([],(out,i) => out.append(a.labels.get(ps.filter(e => e._3==i).getOnlyElement()._4)))
  }
  pure def unpack(a: GraphRows): Product = {
    val table = range(0,7).foldl([],(out,i) => out.append(a.nodes.keys().filter(j => a.nodes.get(j)._1==i).getOnlyElement()))
    { graph:{ sem:a.sem, nodes:table.foldl([],(out,id) => {
      val row = a.nodes.get(id)._2
      out.append({ ...row, reads:portsAt(a,id,false), writes:portsAt(a,id,true) })
    }) }, legal:a.legal, target:a.target, code:table.foldl([],(out,id) => out.append(a.nodes.get(id)._3)) }
  }
  // Equalities model an independently anchored producer commitment. Comparing
  // with a digest supplied only by the incoming archive gives no such evidence.
  pure def authentic(p: Product,seal: Product,depth: int): bool =
    p.graph==seal.graph and (depth<1 or p.legal==seal.legal) and
      (depth<2 or (p.code==seal.code and p.target==seal.target))
  pure def permitted(a: GraphRows,seal: Product): bool =
    if (complete(a)) authentic(unpack(a),seal,2) else false

  type Seal = { issuedUnder:Keys, committed:Product }
  type Restore = { data:Product, work:str }
  pure def restore(k: Keys, saved: Keys, p: Product, seal: Seal, depth: int, manifestOK: bool): Restore =
    if (not(manifestOK) or saved!=seal.issuedUnder or not(authentic(p,seal.committed,depth)) or k.sem!=saved.sem) { data:compile(k),work:"rebuild" }
    else if (depth==0 or k.rules!=saved.rules) { data:lower(p.graph,admit(p.graph,k.rules),k.target),work:"admit+lower" }
    else if (depth==1 or k.target!=saved.target) { data:lower(p.graph,p.legal,k.target),work:"lower" }
    else { data:p, work:"bind" }

  pure val kinds = Set("model","arena","batch","context","entries","owners")
  // The product stands for the identity resolved by the native resource owner.
  type Domain = (int,int) // process and device incarnation
  type Handles = str -> (Domain,Product)
  pure val here: Domain = (2,11)
  pure def ready(p: Product, domain: Domain, supported: bool, hs: Handles): bool =
    supported and p.code.length()==7 and hs.keys()==kinds and
      kinds.forall(r => hs.get(r)==(domain,p))
  run plansTest = {
    val p = compile(qwen)
    val metal = "metal-q4-submit-retire"
    assert(and {
      p.code==[metal,"capture",metal,"capture",metal,"validate","commit"],
      p.legal==Set(10,11,12,20,21,22), pack(p,false).ports.size()==29,
      Set(false,true).forall(f => {
        val a = pack(p,f)
        complete(a) and unpack(a)==p
      }),
    })
  }
  run matrixTest = {
    val p = compile(qwen)
    val graphLoad = unpack(pack(p,true))
    val seal = { issuedUnder:qwen, committed:p }
    // Run both carriers even though canonicalization yields the same product.
    assert(Set("poo","graphar").forall(car => 0.to(2).forall(depth =>
      1.to(2).forall(s => 1.to(2).forall(r => 1.to(2).forall(t => {
        val k = { sem:s,rules:r,target:t }
        val obj = if (car=="poo") p else graphLoad
        val x = restore(k,qwen,obj,seal,depth,true)
        val expected = if (s!=1) "rebuild" else if (depth==0 or r!=1) "admit+lower"
          else if (depth==1 or t!=2) "lower" else "bind"
        x.work==expected and x.data==compile(k)
      }))))))
  }
  run badImageTest = {
    val p = compile(qwen)
    val a = pack(p,false)
    val row = a.nodes.get(1)
    val badEffect = { ...a, nodes:a.nodes.put(1,(1,{ ...row._2, boundary:false },row._3)) }
    val port = (0,false,0,9)
    val other = (0,false,1,3)
    val swapped = { ...a, ports:a.ports.exclude(Set(port,other)).union(Set((0,false,0,3),(0,false,1,9))) }
    val injected = { ...p, legal:p.legal.union(Set(30)) }
    val seal = { issuedUnder:qwen, committed:p }
    val hs = kinds.mapBy(_ => (here,p))
    val cpu = compile({ ...qwen,target:1 })
    assert(and {
      a.ports.contains(port) and a.ports.contains(other),
      restore({ ...qwen,rules:2 },{ ...qwen,rules:2 },p,seal,2,true).work=="rebuild",
      not(permitted({ ...a,legal:a.legal.union(Set(30)) },p)), not(permitted({ ...a,sem:2 },p)),
      not(permitted(badEffect,p)), not(permitted(swapped,p)),
      not(permitted({ ...a,ports:a.ports.exclude(Set(port)) },p)),
      not(permitted({ ...a,ports:a.ports.union(Set((0,false,0,100))) },p)),
      not(permitted({ ...a,nodes:a.nodes.put(1,(0,row._2,row._3)) },p)),
      restore(qwen,qwen,injected,seal,2,true).work=="rebuild",
      restore(qwen,qwen,{ ...p,code:p.code.replaceAt(0,"numpy-q4-forward") },seal,2,true).work=="rebuild",
      restore(qwen,qwen,p,seal,2,false).work=="rebuild",
      ready(p,here,true,hs) and not(ready(compile({ ...qwen,rules:2 }),here,true,hs)) and not(ready(p,here,false,hs)),
      kinds.forall(r => not(ready(p,here,true,hs.put(r,((1,11),p)))) and
        not(ready(p,here,true,hs.put(r,((2,10),p)))) and not(ready(p,here,true,hs.put(r,(here,cpu))))),
    })
  }
  run secondProcessTest = {
    val sealed = compile(qwen)
    val archive = unpack(pack(sealed,true))
    val anchor = { issuedUnder:qwen, committed:sealed }
    val imported = restore(qwen,qwen,archive,anchor,2,true)
    // Restore of a complete recipe creates no local binding. Enumerate every
    // subset of the six resource families prepared by the second process.
    assert(imported.work=="bind" and kinds.powerset().forall(done => {
      val hs = done.mapBy(_ => (here,imported.data))
      ready(imported.data,here,true,hs)==(done==kinds)
    }))
  }
  run economyTest = {
    val p = compile(qwen)
    val a = pack(p,false)
    val v = 4+a.nodes.keys().size()+a.ports.size()
    val nativeIO = p.code.length()
    val graphIO = 6+a.nodes.keys().size()+a.labels.keys().size()+a.ports.size()
    val sourceFacts = candidates.size()+3+positions.filter(i => program.nth(i).boundary).size()
    def regen(price: int): int = positions.size()+sourceFacts+candidates.size()*price+p.code.length()
    assert(0.to(60).forall(n => {
      val native = 4+nativeIO+n*(nativeIO+v)
      val graph = graphIO+n*(graphIO+v)
      (graph<n*regen(7))==(n>=53) and (graph<n*regen(12))==(n>=2) and
        (native<n*regen(12))==(n>=1) and graph>=native and native>=n*regen(1)
    }))
  }
}
