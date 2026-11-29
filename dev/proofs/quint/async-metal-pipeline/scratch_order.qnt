// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module scratch_order {
  type Ticket = (int,int,int)
  type Dispatch = {queue:int, commit:int, pass:int, call:int, resource:int, serial:bool, trackedDirect:bool}
  type Access = {ticket:Ticket,binary:int,backing:int,base:int,count:int, firstWrite:Dispatch, producer:Dispatch, head:Dispatch}
  type Direction = Load | Store | Unknown
  type Touch = {op:Dispatch, kind:Direction}
  type HeadABI = PackedRows | BroadcastRows | UnionScores
  pure def sourceRow(abi:HeadABI,ordinal:int): int = if (abi==PackedRows) ordinal else 0
  pure def canShare(abi:HeadABI,rows:int): bool = rows>0 and range(0,rows).indices().forall(b=>sourceRow(abi,b)==0)
  pure def ordered(a:Dispatch,b:Dispatch): bool = a.queue==b.queue and (
    (a.commit==b.commit and a.pass==b.pass and a.serial and b.serial and a.call<b.call) or
    (a.resource==b.resource and a.trackedDirect and b.trackedDirect and
       (a.commit<b.commit or (a.commit==b.commit and a.pass<b.pass))))
  // Input is the complete alias-resolved list of touches of this span.
  // The single-head recipe must end at its registered producer and reader.
  pure def resolve(ticket:Ticket,binary:int,backing:int,base:int,count:int,tape:List[Touch],
      producer:Dispatch,consumer:Dispatch): List[Access] = {
    val n = tape.length()
    if (n<2) [] else {
      val first = tape[0]
      val ok = first.kind==Store and tape[n-2]=={op:producer,kind:Store} and tape[n-1]=={op:consumer,kind:Load} and
        ordered(producer,consumer) and range(0,n-2).indices().forall(i=>{
          val x = tape[i]
          x.kind!=Unknown and ordered(x.op,producer) and (i==0 or ordered(first.op,x.op))})
      if (ok) [{ticket:ticket,binary:binary,backing:backing,base:base,count:count,firstWrite:first.op,producer:producer,head:consumer}] else []
    }
  }
  // Each write event ends after all producer stores become visible; each
  // read event covers every consumer of that scratch version. The fixture
  // dispatches are atomic at this granularity. Lean permits per-lane times.
  type Event = (Access,bool) // false = write, true = read
  type Edge = (Event,Event)
  pure def separate(a:Access,b:Access): bool = a.backing!=b.backing or a.base+a.count<=b.base or b.base+b.count<=a.base
  pure def qualified(a:Access,previous:Set[Access],edges:Set[Edge]): bool = {
    pure def produces(x:Access): bool = x.base>=0 and x.count>0 and edges.contains(((x,false),(x,true)))
    // This two-slot profile consumes direct, resource-qualified edges.
    produces(a) and previous.forall(x=>produces(x) and a.ticket!=x.ticket and
      (separate(x,a) or edges.contains(((x,true),(a,false)))))
  }
  pure def fromDispatches(a:Access,older:Set[Access]): bool = {
    val accesses = older.union(Set(a))
    val own = accesses.filter(x=>ordered(x.producer,x.head)).map(x=>((x,false),(x,true)))
    val reuseEdges = older.filter(x=>ordered(x.head,a.firstWrite)).map(x=>((x,true),(a,false)))
    qualified(a,older,own.union(reuseEdges))
  }
}
