// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module flash_row_packing {
  import tool_prefill_decode as M from "./tool_prefill_decode"
  type Q = { origin: int, pos: int, query: int, pages: List[int] }
  type Load = { block: int, bid: int }
  type Tile = { block: int, bid: int, lanes: int, query: int }
  type Scratch = { ms: int -> int, output: int -> int }
  pure def row(i: int,pos: int,pages: List[int]): Q =
    {origin:i,pos:pos,query:17*i+pos,pages:pages}
  // Preserve the original A/B cursor fixture. Prefix pages before the A
  // write extent are immutable. B and A have separate writable tails.
  pure def wave(k: int,shift: int): List[Q] = {
    val prefixPages = range(0,shift/16)
    range(0,k+1).foldl([], (xs,i) => {
      val pos = M::packed(k)[i].pos+shift
      val pages = if (i==0) prefixPages.concat([92,93]) else prefixPages.append(81)
      xs.append(row(i,pos,pages))
    })
  }
  pure def selectRows(rs: List[Q],k: int): List[Q] = rs.select(r => r.origin==0 or (k==3 and r.origin==3))
  pure def blocks(rs: List[Q]): List[int] =
    range(0,1+rs.foldl(0,(v,r) => if (v<r.pos/16) r.pos/16 else v))
  pure def live(rs: List[Q],b: int): List[Q] = rs.select(r => b<=r.pos/16)
  pure def bids(rs: List[Q],b: int,grouped: bool): List[int] =
    live(rs,b).foldl([], (ids,r) => {
      val bid = r.pages[b]
      if (grouped and ids.indices().exists(i => ids[i]==bid)) ids else ids.append(bid)
    })
  pure def loads(rs: List[Q],grouped: bool): List[Load] = blocks(rs).foldl([], (xs,b) =>
    bids(rs,b,grouped).foldl(xs,(acc,p) => acc.append({block:b,bid:p})))
  pure def tile(r: Q,b: int,bid: int): Tile =
    { block:b,bid:bid,lanes:if (b==r.pos/16) 1+r.pos%16 else 16,query:r.query }
  pure def fromGroup(rs: List[Q],r: Q,s: int): List[Tile] =
    loads(rs,true).foldl([], (xs,op) => {
      if (op.block%8!=s or op.block>r.pos/16) xs
      else if (op.bid!=r.pages[op.block]) xs else xs.append(tile(r,op.block,op.bid))
    })
  pure def fromSingle(r: Q,s: int): List[Tile] =
    range(0,1+r.pos/16).select(b => b%8==s).foldl([], (xs,b) => xs.append(tile(r,b,r.pages[b])))
  // Order-sensitive witness of one common slab helper, not an FP emulator.
  // One KV head, one observed output lane. The eight records are addressed
  // by the packed ordinal. An inactive split's O word can survive slot reuse.
  pure def write(xs: List[Tile],index: int,stale: int,mem: Scratch): Scratch =
    { ms:mem.ms.put(index,xs.length()), output:mem.output.put(index,if (xs==[]) stale else
      xs.foldl(0,(a,t) => (23*a+t.block+37*t.bid+5*t.lanes+t.query)%65521)) }
  pure def dispatch(rs: List[Q],grouped: bool,stale: int): Scratch =
    range(0,rs.length()).foldl({ms:Map(),output:Map()},(mem,i) =>
      range(0,8).foldl(mem,(p,s) => write(if (grouped) fromGroup(rs,rs[i],s) else fromSingle(rs[i],s),i*8+s,stale,p)))
  pure def mergeAt(mem: Scratch,i: int): int = range(0,8).foldl(0,(a,s) =>
    if (mem.ms.get(i*8+s)>0) (7*a+mem.output.get(i*8+s))%65521 else a)
  pure def matches(k: int,shift: int): bool = {
    val rs = wave(k,shift)
    val qs = selectRows(rs,k)
    val full = dispatch(rs,true,35)
    val packed = dispatch(qs,false,91)
    qs.indices().forall(i => range(0,8).indices().forall(s =>
      fromGroup(rs,rs[qs[i].origin],s)==fromSingle(qs[i],s)) and
      mergeAt(full,qs[i].origin)==mergeAt(packed,i))
  }
  run splitOrderTest = assert(and {
    Set(0,16,128,256).forall(shift => Set(2,3).forall(k => matches(k,shift))),
    fromSingle(wave(3,128)[0],0).length()==2,
    fromSingle(wave(3,0)[3],1)==[],
  })
  run stageCountsTest = {
    val rs = wave(3,0)
    val qs = selectRows(rs,3)
    val long = wave(3,128)
    val lq = selectRows(long,3)
    val part = wave(2,0)
    assert(and {
      loads(rs,true)==[{block:0,bid:92},{block:0,bid:81},{block:1,bid:93}],
      loads(qs,false).length()==3,loads(qs,true)==loads(rs,true),
      loads(part,true).length()==3,loads(selectRows(part,2),false).length()==2,
      loads(long,true).length()==11,loads(lq,true)==loads(long,true),loads(lq,false).length()==19,
    })
  }
  run compactScratchTest = {
    val rs = wave(3,0)
    val qs = selectRows(rs,3)
    val full = dispatch(rs,true,0)
    val compact = dispatch(qs,false,700)
    val badQ = [qs[0],qs[1].with("query",rs[1].query)]
    val swapped = dispatch([qs[1],qs[0]],false,700)
    assert(and {
      mergeAt(full,3)==mergeAt(compact,1),mergeAt(full,1)!=mergeAt(compact,1),
      full.ms.get(3*8+1)==0,compact.ms.get(8+1)==0,
      full.output.get(3*8+1)!=compact.output.get(8+1),
      mergeAt(swapped,0)!=mergeAt(full,0),mergeAt(dispatch(badQ,false,700),1)!=mergeAt(full,3),
    })
  }
}
