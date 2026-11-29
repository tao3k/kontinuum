// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module speculative_tree_pages {
  import causal_chunk as C from "./causal_chunk"
  import speculative_tree_budget as Tree from "./speculative_tree_budget"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Mode = Fanout | SingleStore | AliasedChildren
  pure val left = 41
  pure val right = 42
  pure val peer = 52
  pure val sides = Set(left,right,peer)
  pure val bpos = 21
  pure def row(id:int,p:int,h:int): C::Row = {cell:C::cell(id,p),h:h}
  // Original physical ordinal of B changes at each selected depth.
  pure def operands(start:int,depth:int): List[C::Row] = {
    val a = [row(left,start,70),row(left,start+1,1),row(left,start+2,0),row(right,start+2,2)]
    a.slice(0,Tree::cover(depth).size()).append(row(peer,bpos,193))
  }
  pure def cellAddr(start:int,l:int,c:C::Cell,mode:Mode): C::Key = {
    val block = c.pos/16
    val slab = 3*block+(if (c.root==peer) 2 else
      if (mode!=AliasedChildren and c.root==right and block==(start+2)/16) 1 else 0)
    (l,slab,c.pos%16)
  }
  pure def targets(start:int,l:int,r:C::Row,depth:int,mode:Mode): Set[C::Key] = {
    val dest = cellAddr(start,l,r.cell,if (depth==3) mode else SingleStore)
    if (depth==3 and r.cell.root==left and r.cell.pos<start+2 and mode==Fanout)
      Set(dest,cellAddr(start,l,C::cell(right,r.cell.pos),mode)) else Set(dest)
  }
  // Same resident bytes on both paths, disjoint B. Poison the uninitialized
  // tail so that a missing producer is observable without an undefined read.
  pure def seeded(start:int,physical:bool,mode:Mode): C::Memory =
    [0,1].foldl(Map(),(m,l)=>sides.fold(m,(acc,id)=>{
      val end = if (id==peer) bpos else start
      range(0,end+3).foldl(acc,(u,p)=>{
        val c = C::cell(id,p)
        val word = if (p<end) 13*l+p+(if (id==peer) 19 else 3) else -901
        u.put(if (physical) cellAddr(start,l,c,mode) else C::key(l,c),word)
      })
    }))
  pure def stage(start:int,l:int,rows:List[C::Row],order:List[int],mem:C::Memory,depth:int,mode:Mode): C::State = {
    val after = order.foldl(mem,(m,i)=>{
      val r = rows[i]
      val word = C::project(l,r)
      targets(start,l,r,depth,mode).fold(m,(u,k)=>u.put(k,word))
    })
    val out = rows.foldl([], (xs,r)=>xs.append(C::finish(r,C::prefix(r,l,after,(j,c)=>cellAddr(start,j,c,mode)))))
    {mem:after,out:out}
  }
  pure def runWave(start:int,depth:int,mode:Mode,reverseWrites:bool): C::State = {
    val rows = operands(start,depth)
    val order = range(0,rows.length()).foldl([], (xs,i)=>xs.append(if (reverseWrites) rows.length()-1-i else i))
    val lower = stage(start,0,rows,order,seeded(start,true,mode),depth,mode)
    stage(start,1,lower.out,order,lower.mem,depth,mode)
  }
  // Independent token-major reference on logical addresses, one private
  // history per leaf. No page-map or multi-destination scatter in the oracle.
  pure def reference(start:int,id:int): C::State = {
    val path = if (id==peer) [row(peer,bpos,193)] else
      [row(id,start,70),row(id,start+1,1),row(id,start+2,if (id==left) 0 else 2)]
    path.foldl({mem:seeded(start,false,Fanout),out:[]},(s,r)=>{
      val done = [0,1].foldl((s.mem,r),(z,l)=>{
        val m = z._1.put(C::key(l,r.cell),C::project(l,z._2))
        (m,C::finish(z._2,C::prefix(z._2,l,m,C::key)))
      })
      {mem:done._1,out:s.out.append(done._2)}
    })
  }
  pure def sameView(start:int,id:int,n:int,actual:C::State,mode:Mode): bool = {
    val expected = reference(start,id)
    val end = if (id==peer) bpos+1 else start+n
    0.to(1).forall(l=>range(0,end).indices().forall(p=>{
      val c = C::cell(id,p)
      actual.mem.get(cellAddr(start,l,c,mode))==expected.mem.get(C::key(l,c))
    }))
  }
  pure def hidden(s:C::State): List[int] = s.out.foldl([], (xs,r)=>xs.append(r.h))
  pure def copies(start:int): int = Set(start,start+1).filter(p=>p/16==(start+2)/16).size()
  // Bytes and old-prefix preparation are reserved before this service turn.
  // Synthetic whole-wave price per row plus each extra K/V destination.
  pure def price(start:int,d:int): int = operands(start,d).length()+(if (d==3) copies(start) else 0)
  pure def selectDepth(start:int,rowCap:int,deviceBudget:int,treeCredit:bool,replicatedScatter:bool): int =
    range(0,4).foldl(-1,(best,d)=>if ((d==0 or treeCredit) and
      (d<3 or copies(start)==0 or replicatedScatter) and
      operands(start,d).length()<=rowCap and price(start,d)<=deviceBudget) d else best)
  run pagePlacementsTest = assert(0.to(15).forall(offset=>{
    val p = 16+offset
    val out = runWave(p,3,Fanout,false)
    val l = hidden(reference(p,left))
    val r = hidden(reference(p,right))
    val peerH = hidden(reference(p,peer))[0]
    val direct = runWave(p,3,SingleStore,false)
    and {
      l.slice(0,2)==r.slice(0,2),hidden(out)==l.append(r[2]).append(peerH),
      sides.forall(id=>sameView(p,id,3,out,Fanout)),
      runWave(p,3,Fanout,true)==out,
      sameView(p,right,3,direct,SingleStore)==(offset==14),
      not(sameView(p,left,3,runWave(p,3,AliasedChildren,false),AliasedChildren)),
      not(sameView(p,right,3,runWave(p,3,AliasedChildren,true),AliasedChildren)),
      operands(p,3).foldl(0,(n,r0)=>n+targets(p,0,r0,3,Fanout).size())==5+copies(p),
      copies(p)==(if (offset==14) 0 else if (offset==15) 1 else 2),
    }
  }))
  // The same qualified greedy head sees three actual hidden words on the
  // selected ancestry. The final word is pending; the stored inputs are
  // 70,1 and the selected leaf input. bias is fixed before either run.
  pure def secondId(h:int,bias:int): int = if ((h+bias)%2==0) 0 else 2
  pure def aReturn(words:List[int],bias:int): List[int] = {
    val table = Map([]->1,[1]->secondId(words[1],bias),[1,0]->(words[2]%7),[1,2]->(words[3]%7))
    range(0,3).foldl([], (xs,_)=>xs.append(table.get(xs)))
  }
  // Resume precisely one winner after retirement. One pending input crosses
  // both layers, starting with its adopted path table and logical cursor.
  pure def resumeAddr(start:int,physical:bool,l:int,c:C::Cell): C::Key =
    if (physical) cellAddr(start,l,c,Fanout) else C::key(l,c)
  pure def resume(start:int,winner:int,input:int,mem:C::Memory,physical:bool): (C::Memory,C::Row) =
    [0,1].foldl((mem,row(winner,start+3,input)),(z,l)=>{
      val m = z._1.put(resumeAddr(start,physical,l,z._2.cell),C::project(l,z._2))
      (m,C::finish(z._2,C::prefix(z._2,l,m,(j,c)=>resumeAddr(start,physical,j,c))))
    })

  run pageScatterOrderTest = {
    val p = 31
    val rows = operands(p,3)
    val baseMem = seeded(p,true,Fanout)
    val natural = range(0,rows.length())
    val lower = stage(p,0,rows,natural,baseMem,3,Fanout)
    val upper = stage(p,1,lower.out,natural,lower.mem,3,Fanout)
    val orders = C::orders(5)
    val r = rows[3]
    val correct = C::prefix(r,0,lower.mem,(l,c)=>cellAddr(p,l,c,Fanout))
    val triangular = correct.slice(0,r.cell.pos).append(C::project(0,rows[2])).append(correct[r.cell.pos])
    assert(and {
      orders.size()==120,orders.forall(order=>and {
        stage(p,0,rows,order,baseMem,3,Fanout)==lower,
        stage(p,1,lower.out,order,lower.mem,3,Fanout)==upper,
      }),
      C::finish(r,triangular)!=lower.out[3],
    })
  }
  run pageAdoptedStateTest = assert(0.to(1).forall(bias=>{
    val p = 31
    val packed = runWave(p,3,Fanout,false)
    val answer = aReturn(hidden(packed),bias)
    val winner = if (answer[1]==0) left else right
    val words = hidden(reference(p,winner))
    val continued = resume(p,winner,answer[2],packed.mem,true)
    val serial = resume(p,winner,answer[2],reference(p,winner).mem,false)
    and {
      answer==[1,secondId(words[1],bias),words[2]%7],sameView(p,winner,answer.length(),packed,Fanout),
      aReturn(hidden(packed),0)[1]!=aReturn(hidden(packed),1)[1],
      continued._2==serial._2,0.to(1).forall(l=>range(0,p+4).indices().forall(pos=>{
        val c = C::cell(winner,pos)
        continued._1.get(cellAddr(p,l,c,Fanout))==serial._1.get(C::key(l,c))
      })),
      resume(p,if (winner==left) right else left,answer[2],packed.mem,true)._2.h!=serial._2.h,
    }
  }))
  type Ticket = (int,int,int)
  type Flight = {batch:B::S,depth:int,start:int,owner:R::Key,ticket:Ticket,ordinal:int,open:bool,aOwner:R::Key,aWords:List[int]}
  pure val base = B::updateRow(P::first,B::a,B::prefilled.rows.get(B::a))
  // Both layout families bind the same actor waits after their own admission.
  pure def treeCredit(prep:B::S): bool = {
    val a = prep.rows.get(B::a)
    a.phase==B::NeedMask and B::used(a)==0 and a.prefixState==B::Resident and R::samePlan(a.ctx,prep.activePlan)
  }
  pure def bindDepth(prep:B::S,p:int,d:int): Flight = {
    val a = prep.rows.get(B::a)
    val b = prep.rows.get(B::b)
    val ok = d>=0 and prep.fifo==[] and b.phase==B::Ready and B::workers(prep)<=7
    val changed = if (ok) B::updateRow(prep,B::b,b.with("phase",B::Decoding)).with("nextEpoch",prep.nextEpoch+1) else prep
    val reserved = if (ok and d>0) B::updateRow(changed,B::a,{...a,phase:B::Decoding,held:true}) else changed
    {batch:reserved,aOwner:B::binding(a,B::a),aWords:[],depth:d,start:p,owner:B::binding(b,B::b),ticket:(prep.instance,0,prep.nextEpoch),
      ordinal:if (ok) operands(p,d).length()-1 else -1,open:ok}
  }
  pure def issue(batch:B::S,p:int,cap:int,budget:int,entry:bool): Flight = {
    val prep = P::prepare(batch,Set(B::b))
    bindDepth(prep,p,selectDepth(p,cap,budget,treeCredit(prep),entry))
  }
  pure def collect(s:Flight,t:Ticket,outputs:List[int]): Flight = {
    val b = s.batch.rows.get(B::b)
    if (not(s.open) or s.ticket!=t) s else {
      val valid = b.phase==B::Decoding and B::binding(b,B::b)==s.owner and R::samePlan(b.ctx,s.batch.activePlan)
      val word = if (outputs.length()==s.ordinal+1) outputs[s.ordinal] else -1
      val choice = if (word%2==0) 2 else 3
      val received = if (not(valid)) b else if (word<0 or not(b.mask.head().allowed.contains(choice))) B::stopCut(b)
        else B::candidate(b,R::sourceAt(t,s.ordinal,s.owner),choice)
      val a = s.batch.rows.get(B::a)
      val own = s.depth>0 and a.phase==B::Decoding and a.held and B::binding(a,B::a)==s.aOwner and R::samePlan(a.ctx,s.batch.activePlan)
      val complete = outputs.length()==s.ordinal+1
      val updated = if (own and not(complete)) B::updateRow(s.batch,B::a,B::stopCut(a)) else s.batch
      val words = if (not(own) or not(complete)) [] else if (s.depth==3) aReturn(outputs,0)
        else if (s.depth==2) [1,secondId(outputs[1],0)] else [1]
      {...s,open:false,aWords:words,batch:B::updateRow(updated,B::b,received)}
    }
  }
  run pagePeerDeadlineTest = {
    val available = issue(base,30,5,5,true)
    val late = issue(base,31,5,5,true)
    val tight = issue(base,31,4,8,true)
    val parked = B::updateRow(base,B::a,B::sealedCuts.rows.get(B::a))
    val solo = issue(parked,31,5,8,true)
    val full = hidden(runWave(available.start,available.depth,Fanout,false))
    val a = available.batch.rows.get(B::a)
    val stopped = B::updateRow(available.batch,B::a,B::stopCut(a).with("attempt",a.attempt+1))
    val replaced = available.with("batch",stopped)
    val returned = collect(replaced,replaced.ticket,full)
    assert(and {
      available.batch.rows.get(B::a).held,collect(available,available.ticket,full).aWords==aReturn(full,0),
      returned.aWords==[] and returned.batch.rows.get(B::a)==stopped.rows.get(B::a) and
        returned.batch.rows.get(B::b).phase==B::Review,
      available.depth==3, available.ordinal==4,late.depth==2,tight.depth==2,
      issue(base,31,5,6,true).depth==3,issue(base,31,5,8,false).depth==2,
      solo.depth==0, not(issue(base,31,0,8,true).open),
      Set(available,late,tight,solo).forall(f=>{
        val output = hidden(runWave(f.start,f.depth,Fanout,false))
        val got = collect(f,f.ticket,output)
        val expected = if (hidden(reference(f.start,peer))[0]%2==0) 2 else 3
        val adopted = P::take(got.batch,B::b)
        val io = P::flush({batch:adopted,writers:Map(B::b->W::attachWith(adopted,B::b,1,11,P::frame))},B::b)
        val w = io.writers.get(B::b)
        and {
          f.open, got.batch.rows.get(B::b).origin==[R::sourceAt(f.ticket,f.ordinal,f.owner)],
          got.batch.rows.get(B::b).result.head().value==expected,
          collect(f,(f.ticket._1,1,f.ticket._3),output)==f,collect(got,f.ticket,output)==got,
          collect(f,f.ticket,output.tail()).batch.rows.get(B::b).phase==B::RowError,
          io.batch.rows.get(B::b).sent==2,io.batch.rows.get(B::a)==f.batch.rows.get(B::a),
          w.phase==W::Flushed,w.accepted==[100,97,116,97,58,32,91,49].concat(P::spelling(f.owner.lr,expected)).concat([10,10]),
        }
      }),
    })
  }
  // A wrong hidden return can still select B's correct token by coincidence.
  // Require a discriminating pair and check actual bytes for every alignment.
  run pageOrdinalAttackTest = {
    val positions = 16.to(31)
    assert(and {
      hidden(reference(18,left))[0]==938,hidden(reference(18,peer))[0]==133,
      positions.exists(p=>hidden(reference(p,left))[0]%2!=hidden(reference(p,peer))[0]%2),
      positions.forall(p=>{
        val f = issue(base,p,5,7,true)
        val out = hidden(runWave(p,3,Fanout,false))
        val got = collect(f,f.ticket,out)
        val expected = if (hidden(reference(p,peer))[0]%2==0) 2 else 3
        val adopted = P::take(got.batch,B::b)
        val io = P::flush({batch:adopted,writers:Map(B::b->W::attachWith(adopted,B::b,1,11,P::frame))},B::b)
        val frame = [100,97,116,97,58,32,91,49].concat(P::spelling(f.owner.lr,expected)).concat([10,10])
        f.ordinal==4 and io.writers.get(B::b).accepted==frame and io.batch.rows.get(B::b).sent==2
      }),
    })
  }

}
