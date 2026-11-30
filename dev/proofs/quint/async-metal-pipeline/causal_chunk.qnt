// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module causal_chunk {
  import tool_prefill_decode as M from "./tool_prefill_decode"
  type Cell = { root: int, pos: int }
  type Row = { cell: Cell, h: int }
  type Key = (int,int,int)
  type Memory = Key -> int
  type State = { mem: Memory, out: List[Row] }
  type Tables = int -> List[int]
  pure val table = Map(52 -> [0,2,3],41 -> [0,1])
  pure def addr(t: Tables,l: int,c: Cell): Key =
    (l,t.get(c.root)[c.pos/8],c.pos%8)
  pure def key(l: int,c: Cell): Key = (l,c.root,c.pos)
  pure def cell(root: int,pos: int): Cell = {root:root,pos:pos}
  pure def args(k: int): List[Row] =
    M::packed(k).foldl([], (xs,c) => xs.append({cell:c,h:c.pos+2*c.root}))
  pure def project(l: int,r: Row): int = (r.h*7+r.cell.pos+17*l)%997
  pure def finish(r: Row,kv: List[int]): Row =
    r.with("h",kv.foldl(r.h,(n,v) => (3*n+v)%997))
  pure def seed(l: int,c: Cell): int =
    5*l+c.pos+(if (c.pos<8) 0 else c.root)
  pure def resident(root: int): List[Cell] =
    range(0,if (root==52) 21 else 12).foldl([], (xs,p) => xs.append(cell(root,p)))
  pure def init(address: (int,Cell) => Key): Memory =
    [0,1].foldl(Map(),(m,l) =>
      resident(52).concat(resident(41)).foldl(m,(a,c) => a.put(address(l,c),seed(l,c))))
  pure def prefix(r: Row,l: int,m: Memory,address: (int,Cell) => Key): List[int] =
    range(0,r.cell.pos+1).foldl([], (xs,p) => xs.append(m.get(address(l,cell(r.cell.root,p)))))

  // Token-major oracle with logical keys. The device path below instead
  // uses a flattened row table, concrete pages, and advances one layer at a time.
  pure def serial(rs: List[Row]): State =
    rs.foldl({mem:init(key),out:[]}, (s,r) => {
      val pass = [0,1].foldl((s.mem,r),(z,l) => {
        val m = z._1.put(key(l,r.cell),project(l,z._2))
        (m,finish(z._2,prefix(z._2,l,m,key)))
      })
      {mem:pass._1,out:s.out.append(pass._2)}
    })
  pure def layer(t: Tables,l: int,rs: List[Row],order: List[int],keep: Set[int],m: Memory): State = {
    val after = order.foldl(m,(a,i) => a.put(addr(t,l,rs[i].cell),project(l,rs[i])))
    val out = range(0,rs.length()).select(i => keep.contains(i)).foldl([], (xs,i) =>
      xs.append(finish(rs[i],prefix(rs[i],l,after,(j,c) => addr(t,j,c)))))
    {mem:after,out:out}
  }
  pure def want(k: int): Set[int] = if (k==3) Set(0,3) else Set(0)
  pure def selectOutput(rs: List[Row],keep: Set[int]): List[Row] =
    range(0,rs.length()).select(i => keep.contains(i)).foldl([], (xs,i) => xs.append(rs[i]))
  // Bounded independent bijections for this service opportunity.
  pure def orders(n: int): Set[List[int]] =
    range(0,n).foldl(Set(List()),(prefixes,_) => prefixes.fold(Set(),(candidates,part) =>
      candidates.union(0.to(n-1).filter(i => not(part.indices().exists(j => part[j]==i))).map(i => part.append(i)))))
  pure def physical(k: int): Memory = {
    val m = serial(args(k)).mem
    m.keys().fold(Map(),(p,x) => p.put(addr(table,x._1,cell(x._2,x._3)),m.get(x)))
  }
  pure def mixed(k: int): bool = {
    val rs = args(k)
    val allRows = rs.indices()
    val natural = range(0,k+1)
    val base = init((l,c) => addr(table,l,c))
    val first = layer(table,0,rs,natural,allRows,base)
    val serialOut = selectOutput(serial(rs).out,want(k))
    val serialKV = physical(k)
    // Compare the complete first-layer state for every issue order. This
    // common result is the input to every final-layer issue order.
    orders(k+1).forall(order => {
      val last = layer(table,1,first.out,order,want(k),first.mem)
      and { layer(table,0,rs,order,allRows,base)==first,
            last.out==serialOut,last.mem==serialKV }
    })
  }
  run mixedChunkOrdersTest = assert(and {
    orders(4).size()==24, Set(0,1,2,3).forall(mixed),
    want(3).size()==2, want(2).size()==1,
  })

  run physicalIsolationTest = {
    val rs = args(3)
    val base = init((l,c) => addr(table,l,c))
    val ord = range(0,4)
    val first = layer(table,0,rs,ord,rs.indices(),base)
    // A13 and B21 have the same offset in two distinct writable pages.
    val bad = table.set(41,[0,3])
    val alias = layer(bad,1,first.out,ord,want(3),first.mem)
    // Lose A13's scatter after registering it as an output-free row.
    // Preplant stale data so this fault is a legal memory read.
    val stale = first.mem.put(addr(table,1,M::a(1)),0)
    val missing = layer(table,1,first.out,[0,1,3],want(3),stale)
    val good = layer(table,1,first.out,ord,want(3),first.mem)
    // Reading before the final scatter models absence of the layer dependency.
    val before = stale.put(addr(table,1,M::b),1).put(addr(table,1,M::a(0)),1).put(addr(table,1,M::a(2)),1)
    val early = finish(first.out[3],prefix(first.out[3],1,before,(l,c)=>addr(table,l,c)))
    assert(and {
      addr(table,0,cell(52,3))==addr(table,0,cell(41,3)),
      addr(table,1,M::a(1))!=addr(table,1,M::b),addr(bad,1,M::a(1))==addr(bad,1,M::b),
      alias.out[0]!=good.out[0],missing.out[0]==good.out[0],missing.out[1]!=good.out[1],
      missing.mem!=good.mem,early!=good.out[1],
    })
  }

  // The reference observation for the fixture head is the integer hidden
  // value. The device returns a compact value vector. Only the frozen
  // source table carries ownership; the callback supplies no branch IDs.
  type Ticket = (int,int,int)
  type Wave = { window: M::State, ticket: Ticket, sources: List[int],
                retained: List[int], aOutput: List[int], bOutput: List[int] }
  pure def issue(k: int): Wave =
    { window:M::issue(M::openSlot(M::start(4)),k),ticket:(1,0,8),
      sources:range(0,k+1).select(i => want(k).contains(i)),retained:[],aOutput:[],bOutput:[] }
  pure def callback(s: Wave,t: Ticket,values: List[int]): Wave =
    if (s.window.stage!="flight" or t!=s.ticket) s else {
      val retired = M::retire(s.window)
      if (values.length()!=s.sources.length())
        s.with("window",retired.with("stage","failed"))
      else { ...s,window:retired,retained:values }
    }
  pure def deliver(s: Wave,toB: bool): Wave = {
    val w = if (toB) M::deliverB(s.window) else M::deliverA(s.window)
    if (w==s.window) s else {
      val original = if (toB) 0 else w.k
      val own = s.sources.indices().filter(i => s.sources[i]==original)
      val values = range(0,s.sources.length()).select(i => own.contains(i)).foldl([], (xs,i) => xs.append(s.retained[i]))
      if (toB) { ...s,window:w,bOutput:values } else { ...s,window:w,aOutput:values }
    }
  }
  run compactReturnTest = assert(Set(1,2,3).forall(k => {
    val w = issue(k)
    val rs = args(k)
    val ord = range(0,k+1)
    val base = init((l,c) => addr(table,l,c))
    val first = layer(table,0,rs,ord,rs.indices(),base)
    val lastLayer = layer(table,1,first.out,ord,want(k),first.mem)
    val values = lastLayer.out.foldl([], (xs,r) => xs.append(r.h))
    val ready = callback(w,w.ticket,values)
    val onlyB = deliver(ready,true)
    val done = deliver(onlyB,false)
    val reference = serial(rs).out
    val short = callback(w,w.ticket,[])
    and {
      deliver(w,true)==w,callback(w,(1,0,7),values)==w,callback(ready,w.ticket,values)==ready,
      onlyB.bOutput==[reference[0].h],onlyB.window.aEnd==12,
      done==deliver(deliver(ready,false),true),deliver(done,true)==done,deliver(done,false)==done,
      done.window.aEnd==12+k,done.aOutput==(if (k==3) [reference[3].h] else []),
      short.window.free==4,short.window.stage=="failed",deliver(short,true)==short,
    }
  }))
}
