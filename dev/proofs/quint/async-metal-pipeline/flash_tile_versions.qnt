// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module flash_tile_versions {
  import speculative_winner_page as W from "./speculative_winner_page"
  import speculative_tree_pages as G from "./speculative_tree_pages"
  import causal_chunk as C from "./causal_chunk"
  import structured_batch as B from "./structured_batch"

  // A position denotes a whole encoded K/V pair in one layer/head. One
  // component is enough to distinguish two physical operand images.
  pure def hazards(p:int,n:int,w:int): Set[int] =
    range(p+1,p+n+1).select(i=>(i-1)/w==i/w).foldl(Set(),(s,i)=>s.union(Set(i)))
  pure def stageNo(p:int,cuts:Set[int],i:int): int = cuts.filter(j=>p<j and j<=i).size()
  pure def phaseSafe(p:int,n:int,w:int,saved:Set[int],cuts:Set[int]): bool =
    p.to(p+n).forall(q=>p.to(p+n).forall(i=>q>=i or q/w!=i/w or
      stageNo(p,cuts,q)!=stageNo(p,cuts,i) or saved.contains(i)))
  run tileCutMinimumTest = assert(Set(1,3,8,16).forall(w=>0.to(w-1).forall(p=>{
    val n=4
    val edges=(p+1).to(p+n)
    val bad=hazards(p,n,w)
    bad.size()==n-((p+n)/w-p/w) and edges.powerset().forall(saved=>{
      val forced=bad.exclude(saved)
      phaseSafe(p,n,w,saved,forced) and edges.powerset().forall(cuts=>
        phaseSafe(p,n,w,saved,cuts)==forced.subseteq(cuts))
    })
  })))

  pure val exceptional = -12345
  pure def seed(l:int,id:int,i:int,poison:int): int =
    if (id!=G::peer and i==poison) exceptional else 13*l+i+(if (id==G::peer) 19 else 3)
  pure def branchSeed(l:int,id:int,i:int,poison:int,rightAlt:int): int =
    seed(l,id,i,poison)+(if (id==G::right and i==rightAlt and i!=poison) 1 else 0)
  pure def at(m:C::Memory,k:C::Key,defaultWord:int): int =
    if (m.keys().contains(k)) m.get(k) else defaultWord
  type Trace = {row:C::Row, image:List[int]}
  type Eval = {mem:C::Memory, rows:List[C::Row], seen:List[Trace]}
  // Preserve the native full-tile footprint. An exceptional V in a zero-
  // weighted lane propagates in this illustrative arithmetic. Compare raw
  // operand vectors as well, so equal token choices cannot hide a bad read.
  pure def consume(r:C::Row,read:int=>int): Trace = {
    val end = 16*((r.cell.pos/16)+1)
    val image = range(0,end).foldl([], (xs,i)=>xs.append(read(i)))
    val ordinary = C::finish(r,image.slice(0,r.cell.pos+1))
    val out = if ((r.cell.pos+1).to(end-1).exists(i=>image[i]==exceptional)) r.with("h",exceptional) else ordinary
    {row:out,image:image}
  }
  pure def oracleWith(p:int,id:int,poison:int,rightAlt:int): Eval = {
    val rows=if (id==G::peer) [G::row(id,G::bpos,193)]
      else [G::row(id,p,70),G::row(id,p+1,1),G::row(id,p+2,if (id==G::right) 2 else 0)]
    rows.foldl({mem:Map(),rows:[],seen:[]},(s,r)=>{
      val both=[0,1].foldl((s.mem,r,s.seen),(z,l)=>{
        val m=z._1.put(C::key(l,r.cell),C::project(l,z._2))
        val t=consume(z._2,i=>at(m,C::key(l,C::cell(id,i)),branchSeed(l,id,i,poison,rightAlt)))
        (m,t.row,z._3.append(t))
      })
      {mem:both._1,rows:s.rows.append(both._2),seen:both._3}
    })
  }
  pure def oracle(p:int,id:int,poison:int): Eval = oracleWith(p,id,poison,-1)
  pure def packed(p:int,saved:Set[int],cuts:Set[int],poison:int): Eval =
    [0,1].foldl({mem:Map(),rows:G::operands(p,3),seen:[]},(prev,l)=>{
      range(0,cuts.size()+1).foldl(prev,(s,j)=>{
        val active=s.rows.indices().filter(index=>{
          val c=s.rows[index].cell
          if (c.root==G::peer) j==0 else stageNo(p,cuts,c.pos)==j
        })
        val m=active.fold(s.mem,(u,index)=>{
          val r=s.rows[index]
          u.put(W::readAt(p,l,r.cell),C::project(l,r))
        })
        active.fold(s.with("mem",m),(u,index)=>{
          val r=s.rows[index]
          val id=r.cell.root
          val tr=consume(r,i=>{
            val original=seed(l,id,i,poison)
            if (id!=G::peer and i>r.cell.pos and saved.contains(i)) original
            else at(m,W::readAt(p,l,C::cell(id,i)),original)
          })
          {...u,rows:u.rows.replaceAt(index,tr.row),seen:u.seen.append(tr)}
        })
      })
    })
  pure def agrees(p:int,actual:Eval,id:int,poison:int): bool = {
    val expected=oracle(p,id,poison)
    expected.seen.indices().forall(index=>{
      val k=index/2
      val ordinal=if (id==G::peer) 4 else if (k==2 and id==G::right) 3 else k
      val phys=G::operands(p,3)[ordinal].cell
      val same=actual.seen.select(t=>t.row.cell==phys)
      same.length()==2 and same[index%2].image==expected.seen[index].image and
        same[index%2].row.h==expected.seen[index].row.h
    })
  }
  run tilePhysicalOracleTest = assert(16.to(31).forall(p=>{
    val bad=hazards(p,2,16)
    bad.powerset().forall(saved=>{
      val safe=packed(p,saved,bad.exclude(saved),-1)
      G::sides.forall(id=>agrees(p,safe,id,-1))
    })
  }))
  run tilePoisonTest = {
    val p=29
    val q=p+2
    val naive=packed(p,Set(),Set(),q)
    val versioned=packed(p,hazards(p,2,16),Set(),q)
    val phased=packed(p,Set(),hazards(p,2,16),q)
    assert(and {
      oracle(p,G::left,q).seen[0].row.h==exceptional,
      naive.seen.select(t=>t.row.cell==C::cell(G::left,p))[0].row.h!=exceptional,
      not(agrees(p,naive,G::left,q)),G::sides.forall(id=>agrees(p,versioned,id,q) and agrees(p,phased,id,q)),
    })
  }

  // All admitted seed coordinates are pinned in Parent. The committed
  // directory selects the real destination (including a promoted side page).
  pure def repairTasks(m:C::Memory,p:int,side:int,kept:int): List[W::Copy] = {
    val q=p+kept
    if (kept==0) [] else [0,1].foldl([], (tasks,l)=>
      range(q+1,16*((q/16)+1)).foldl(tasks,(xs,i)=>{
        val dest=W::ordinaryArea(p,side,kept,C::cell(side,i))
        if (m.get(W::slot(l,dest,i))==m.get(W::slot(l,W::Parent,i))) xs else
          xs.append({layer:l,pos:i,from:W::Parent,dst:dest})
      }))
  }
  // Submit W's already-qualified visible-state installation to a *physical*
  // ordinary one-input successor. Recycled private slots can carry unrelated
  // words, including untouched high lanes. Repair the exact discrepancies.
  pure def successor(p:int,side:int,kept:int,fix:bool,custom:bool): (bool,int) = {
    val s=W::wave(p)
    val cursor=p+kept
    val seeded=range(0,16*(cursor/16+1)).foldl(s.mem,(m,i)=>[0,1].foldl(m,(u,l)=>{
      val parent=seed(l,side,i,-1)
      val c=C::cell(side,i)
      val dest=W::ordinary(p,side,kept,l,c)
      val base=if (i>cursor) u.put(W::slot(l,W::Parent,i),parent) else u
      if (i>=p+3) base.put(dest,if (custom) exceptional else parent) else base
    }))
    val patch=repairTasks(seeded,p,side,kept)
    val m=W::execute(seeded,W::jobs(p,side,kept).concat(if (fix) patch else []))
    val expected=G::reference(p,side)
    val bias=if (G::secondId(s.out[1].h,0)==(if (side==G::right) 2 else 0)) 0 else 1
    val pending=G::aReturn(G::hidden(s),bias)[kept-1]
    val r=G::row(side,cursor,pending)
    val z=[0,1].foldl((r,r,true),(pair,l)=>{
      val written=C::project(l,pair._1)
      val correct=C::project(l,pair._2)
      def serialWord(i) = if (i<cursor) at(expected.mem,C::key(l,C::cell(side,i)),seed(l,side,i,-1)) else seed(l,side,i,-1)
      def address(i) = W::ordinary(p,side,kept,l,C::cell(side,i))
      val appended=m.put(address(cursor),written)
      val got=consume(pair._1,i=>at(appended,address(i),seed(l,side,i,-1)))
      val want=consume(pair._2,i=>if (i==cursor) correct else serialWord(i))
      (got.row,want.row,pair._3 and got.image==want.image and got.row==want.row)
    })
    (z._3,patch.length())
  }
  run tileOrdinaryCutTest = assert(and {
    Set(18,29,30,31).forall(p=>Set(G::left,G::right).forall(id=>1.to(3).forall(n=>
      successor(p,id,n,true,false)._1 and successor(p,id,n,true,true)._1))),
    not(successor(29,G::left,1,false,false)._1),successor(29,G::left,1,true,false)._2==2,
    not(successor(18,G::left,3,false,true)._1),successor(18,G::left,3,true,true)._2==20,
  })

  type Grant = {key:W::Key, readSet:int, verifier:int, successor:int, positions:Set[int], tailHeld:bool, exclusiveAppend:bool, leftPoison:int, rightPoison:int, rightAlt:int}
  pure def commonImage(p:int,g:Grant): bool =
    p.to(p+1).forall(q=>(q+1).to(16*((q/16)+1)-1).forall(i=>
      0.to(1).forall(l=>seed(l,G::left,i,g.leftPoison)==branchSeed(l,G::right,i,g.rightPoison,g.rightAlt))))
  // This fixture's causal model consumes finite live words. The illustrative
  // raw helper propagates an exceptional pre-write word in its masked suffix.
  pure def causalSource(p:int,count:int,poison:int): bool =
    p.to(p+count-1).forall(q=>poison<=q or poison>=16*((q/16)+1))
  pure def current(g:Grant,key:W::Key): bool =
    g.key==key and g.readSet==7 and g.verifier==10 and g.successor==11 and g.tailHeld and g.exclusiveAppend
  // Per-cut worst case includes ordinary directory formation and the physical
  // background of the exclusive first successor. Two layers, independent of
  // model weights. Dropped future pages must reacquire a qualified base.
  pure def tailBound(p:int,dirty:bool): int =
    [1,2,3].foldl(0,(peak,k)=>[G::left,G::right].foldl(peak,(acc,id)=>{
      val q=p+k
      val future=(q+1).to(16*((q/16)+1)-1).filter(i=>dirty or i<=p+2)
      val work=W::jobs(p,id,k).length()+2*future.size()
      if (work>acc) work else acc
    }))
  type Offer = {saved:Set[int],cuts:Set[int],ticks:int}
  pure def best(p:int,g:Grant,seedCost:int,barrierCost:int): Offer = {
    val bad=hazards(p,2,16)
    val eager={saved:Set(),cuts:bad,ticks:6+2*barrierCost*bad.size()}
    bad.intersect(g.positions).powerset().fold(eager,(choice,saved)=>{
      val cuts=bad.exclude(saved)
      val ticks=6+2*(seedCost*saved.size()+barrierCost*cuts.size())
      if (ticks<choice.ticks) {saved:saved,cuts:cuts,ticks:ticks} else choice
    })
  }
  pure def offered(p:int,key:W::Key,g:Grant,bDue:int,aDue:int,dirty:bool): W::Route = {
    val entry=best(p,g,1,2)
    // Independently qualified ordinary offers at p=29. Both bind the same
    // reference background. Full-slab COW is charged through the original
    // read; earlier queries finish before overwriting the unsaved lanes.
    val edgePrice=4
    val eager=5+2*(32+G::copies(p))+edgePrice*hazards(p,2,16).size()
    val short=3+2*16+edgePrice*hazards(p,1,16).size()
    val sourceOK=causalSource(p,3,g.leftPoison) and causalSource(p,3,g.rightPoison)
    val legal=sourceOK and current(g,key) and commonImage(p,g) and phaseSafe(p,2,16,entry.saved,entry.cuts)
    val chainOK=causalSource(p,2,g.leftPoison) and causalSource(p,2,g.rightPoison)
    W::pricedRoute(5,true,p==29 and sourceOK and commonImage(p,g),p==29 and chainOK,legal,true,eager,short,entry.ticks,
      tailBound(p,dirty),bDue,aDue)
  }
  run tileBudgetTest = {
    val p=29
    val a=W::begin(p)
    val g={key:a.key,readSet:7,verifier:10,successor:11,positions:Set(30,31),tailHeld:true,exclusiveAppend:true,leftPoison:-1,rightPoison:-1,rightAlt:-1}
    val half=g.with("positions",Set(30))
    val slow=best(p,g,3,2)
    val stale=g.with("key",g.key.with("allocationGen",32))
    assert(and {
      best(p,g,1,2).ticks==10,best(p,half,1,2)=={saved:Set(30),cuts:Set(31),ticks:12},
      slow.cuts==Set(30,31) and slow.saved==Set(),tailBound(p,false)==28,tailBound(p,true)==58,
      offered(p,a.key,g,11,40,false)==W::Deferred,offered(p,a.key,half,11,40,false)==W::PeerOnly,
      offered(p,a.key,half,13,40,false)==W::Deferred,offered(p,a.key,half,13,39,false)==W::PeerOnly,
      offered(p,a.key,half,13,40,true)==W::PeerOnly,offered(p,a.key,stale,13,40,false)==W::PeerOnly,
      offered(p,a.key,g.with("successor",12),13,40,false)==W::PeerOnly,
      offered(p,a.key,g.with("tailHeld",false),13,40,false)==W::PeerOnly,
      offered(p,a.key,stale,39,70,false)==W::PeerOnly,offered(p,a.key,stale,40,70,false)==W::CommonChain,
      offered(p,a.key,g.with("exclusiveAppend",false),13,40,false)==W::PeerOnly,
    })
  }
  run tileSharedLineageTest = {
    val p=29
    val owner=W::begin(p)
    val g={key:owner.key,readSet:7,verifier:10,successor:11,positions:Set(30,31),
      tailHeld:true,exclusiveAppend:true,leftPoison:31,rightPoison:-1,rightAlt:-1}
    val left=oracle(p,G::left,31).seen[0]
    val right=oracle(p,G::right,-1).seen[0]
    val ordinary=oracle(p,G::left,-1).seen[0]
    val changed=oracleWith(p,G::right,-1,31).seen[0]
    val finite=g.with("leftPoison",-1).with("rightAlt",31)
    assert(and {
      left.image.slice(0,30)==right.image.slice(0,30),left.image!=right.image,left.row.h!=right.row.h,
      not(commonImage(p,g)),offered(p,g.key,g,13,40,false)==W::PeerOnly,
      ordinary.image!=changed.image and ordinary.row.h==changed.row.h and causalSource(p,3,-1),
      not(commonImage(p,finite)),offered(p,g.key,finite,13,40,false)==W::PeerOnly,
      commonImage(p,g.with("leftPoison",34)),
      commonImage(p,g.with("rightPoison",31)),not(causalSource(p,3,31)),
      offered(p,g.key,g.with("rightPoison",31),40,100,false)==W::PeerOnly,
    })
  }
  run tileActorCutTest = {
    val p=29
    val owner=W::begin(p)
    val g={key:owner.key,readSet:7,verifier:10,successor:11,positions:Set(30),tailHeld:true,exclusiveAppend:true,leftPoison:-1,rightPoison:-1,rightAlt:-1}
    val offer=best(p,g,1,2)
    val body=packed(p,offer.saved,offer.cuts,-1)
    val words=W::outputWords({out:body.rows,mem:body.mem},4)
    val f=G::collect(owner.f,owner.key.ticket,words)
    // Materialize the actual sparse projected cells in their lease, preserving
    // the ordinary fixture's older live prefix. Here the serial old lane at
    // 31 is pinned in Parent; both private layers contain speculative values.
    val retained=body.mem.keys().fold(owner.mem,(m,k)=>m.put(k,body.mem.get(k)))
    val withSeed=[0,1].foldl(retained,(m,l)=>m.put(W::slot(l,W::Parent,31),seed(l,G::left,31,-1)))
    val cut=W::plan({...owner,f:f,mem:withSeed,phase:W::Retained},g.key,1)
    val patch=repairTasks(cut.mem,p,cut.winner,cut.kept)
    val whole=cut.with("tasks",cut.tasks.concat(patch))
    val eager=W::grant(whole,0,1,cut.tasks.length())
    val copied=W::acknowledge(eager,eager.busy[0])
    val held=W::grant(copied,0,1,2)
    val ack=held.busy[0]
    val peer=W::morePeer(W::peerFlush(held,5),0)
    val kept=W::finish(W::acknowledge(peer,ack),g.key)
    val revoked=W::cancel(peer)
    val gone=W::finish(W::acknowledge(revoked,ack),g.key)
    val peerRow=peer.f.batch.rows.get(B::b)
    val independent=W::appendOne(G::reference(p,G::peer).mem,G::row(G::peer,G::bpos+1,2),C::key)
    val after=[0,1].foldl((G::row(G::left,30,kept.pending),true),(pair,l)=>{
      val r=pair._1
      def address(i)=W::ordinary(p,G::left,1,l,C::cell(G::left,i))
      val actual=kept.mem.put(address(30),C::project(l,r))
      val got=consume(r,i=>actual.get(address(i)))
      val serial=consume(r,i=>if (i<30) G::reference(p,G::left).mem.get(C::key(l,C::cell(G::left,i)))
        else if (i==30) C::project(l,r) else seed(l,G::left,i,-1))
      (got.row,pair._2 and got.image==serial.image and got.row==serial.row)
    })
    assert(and {
      offered(p,g.key,g,13,40,false)==W::Deferred,cut.phase==W::Copying,patch.length()==2,
      W::finish(copied,g.key)==copied,W::finish(peer,g.key)==peer,
      peerRow.pieces==3 and peerRow.staging.head().value==(if (independent._2.h%2==0) 67 else 193),
      peer.wire==[100,97,116,97,58,32,91,49,50,10,10],peer.busy==held.busy,
      kept.phase==W::Installed and kept.cursor==30 and kept.pending==1 and after._2 and W::balanced(kept),
      W::finish(revoked,g.key)==revoked,gone.phase==W::Discarded and gone.root==17 and W::balanced(gone),
    })
  }
}
