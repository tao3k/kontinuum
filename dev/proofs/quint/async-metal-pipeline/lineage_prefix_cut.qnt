// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module lineage_prefix_cut {
  import lineage_attention as L from "./lineage_attention"
  import decode_feedback as D from "./decode_feedback"
  import structured_batch as B from "./structured_batch"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"
  import mask_notification as N from "./mask_notification"

  // A key resolves the complete ordered vector of full, visible page
  // generations in one immutable snapshot and attention domain.
  type Image = { root:int, epoch:int, domain:int, pages:List[int] }
  type Receipt = { anchor:Image, member:Image, depth:int }
  type Proof = { depth:int, comparisons:int }
  pure def least(a:int,b:int): int = if (a<b) a else b
  pure def compare(a:List[int],b:List[int],start:int,limit:int): Proof =
    range(start,least(limit,least(a.length(),b.length()))).foldl({depth:start,comparisons:0},(s,i)=>
      if (s.depth!=i) s else {depth:if (a[i]==b[i]) i+1 else i,comparisons:s.comparisons+1})
  pure def receipt(a:Image,r:Image): Receipt =
    {anchor:a,member:r,depth:compare(a.pages,r.pages,0,a.pages.length()).depth}
  pure def direct(rs:List[Image],start:int): Proof = {
    val first=rs.head().pages
    rs.tail().foldl({depth:first.length(),comparisons:0},(s,r)=>{
      val p=compare(first,r.pages,start,s.depth)
      {depth:p.depth,comparisons:s.comparisons+p.comparisons}
    })
  }
  // Receipt depths are producer-issued. Only look up the original immutable
  // anchor and every actual selected member at issue. No positional zip.
  pure def choose(a:Image,rs:List[Image],book:Set[Receipt]): Proof = {
    val hits=rs.foldl(List(),(found,r)=>{
      val matching=book.filter(q=>q.anchor==a and q.member==r and r.domain==a.domain)
      if (matching.size()==1) found.append(matching.getOnlyElement().depth) else found
    })
    if (rs.indices().exists(i=>rs[i].domain!=a.domain)) {depth:-1,comparisons:0}
    else if (hits.length()!=rs.length()) direct(rs,0) else {
      val d=hits.foldl(a.pages.length(),least)
      if (rs.indices().exists(i=>rs[i]==a)) {depth:d,comparisons:0}
      else direct(rs,d)
    }
  }
  pure def testRows(n:int): List[Image] = {
    val stem=range(0,n)
    range(0,4).foldl(List(),(rs,i)=>rs.append({root:i,epoch:3,domain:8,
      pages:stem.concat([if (i==0 or i==3) 700 else 704,801+i])}))
  }
  pure def bookFor(a:Image,rs:List[Image]): Set[Receipt] =
    rs.indices().map(i=>receipt(a,rs[i]))
  // All page handles in the native-comparator fixture belong to the same
  // arena and live generation. Break bounded-key ties by length, then the
  // original row ordinal, as in cmp_rows_by_lineage.
  pure def before(rs:List[Image],a:int,b:int,cap:int): bool = {
    val x=rs[a].pages
    val y=rs[b].pages
    val n=least(cap,least(x.length(),y.length()))
    val k=compare(x,y,0,n).depth
    if (k<n) x[k]<y[k] else if (x.length()!=y.length()) x.length()>y.length() else a<b
  }
  pure def sorted(rs:List[Image],cap:int): List[int] =
    range(0,rs.length()).foldl(List(),(order,i)=>{
      val at=order.foldl(0,(n,j)=>if (before(rs,j,i,cap)) n+1 else n)
      order.slice(0,at).append(i).concat(order.slice(at,order.length()))
    })
  pure def arranged(rs:List[Image],ord:List[int]): List[Image] =
    ord.foldl(List(),(out,i)=>out.append(rs[i]))
  pure def endpoint(rs:List[Image]): Proof =
    compare(rs.head().pages,rs[rs.length()-1].pages,0,rs.head().pages.length())
  run cutBoundTest = {
    val rows=testRows(256)
    val ordered=arranged(rows,sorted(rows,256))
    val evidence=bookFor(rows[0],rows)
    val shallow=testRows(255)
    val exactSort=arranged(rows,sorted(rows,258))
    val subset=[rows[1],rows[2]]
    val revised=rows[2].with("epoch",4).with("pages",rows[2].pages.replaceAt(2,977))
    val prior=choose(rows[0],ordered,evidence)
    assert(and {
      sorted(rows,256)==[0,1,2,3] and sorted(shallow,256)==[0,3,1,2],
      L::sourceGroups(ordered.foldl([], (xs,r)=>xs.append(r.pages)))==[[0,1,2,3]],
      endpoint(ordered)=={depth:257,comparisons:258} and direct(ordered,0)=={depth:256,comparisons:769},
      prior=={depth:256,comparisons:0} and endpoint(exactSort).depth==256,
      choose(rows[0],subset,evidence)=={depth:257,comparisons:2} and direct(subset,0).comparisons==258,
      choose(rows[0],[rows[1],revised],evidence)=={depth:2,comparisons:3},
      choose(rows[0],[rows[0],rows[1].with("domain",9)],evidence).depth == -1,
      choose(rows[0],subset,evidence.exclude(Set(receipt(rows[0],rows[2]))))==direct(subset,0),
    })
  }
  run cutAllMembersTest = {
    val words=Set(List(),[1],[2],[1,1],[1,2],[2,1],[2,2])
    val anchor={root:9,epoch:1,domain:8,pages:[1,2,1]}
    assert(words.forall(x=>words.forall(y=>words.forall(z=>{
      val rs=[anchor.with("root",0).with("pages",x),anchor.with("root",1).with("pages",y),
        anchor.with("root",2).with("pages",z)]
      val frozen=bookFor(anchor,rs)
      val result=choose(anchor,rs,frozen)
      0.to(3).forall(n=>(n<=result.depth)==rs.indices().forall(i=>
        if (n>x.length() or n>rs[i].pages.length()) false else x.slice(0,n)==rs[i].pages.slice(0,n))) and
        choose(anchor,[rs[2],rs[0],rs[1]],frozen).depth==result.depth and
        choose(rs[1],rs,bookFor(rs[1],rs))=={depth:result.depth,comparisons:0}
    }))))
  }
  // Recurrent-state issues these immutable edges when appending or forking
  // from a sealed prefix. No caller-supplied claim of unchanged memory.
  type Edit={parent:Image,child:Image,kept:int}
  pure def rewrite(p:Image,root:int,kept:int,suffix:List[int]): Edit =
    {parent:p,kept:kept,child:{...p,root:root,epoch:p.epoch+1,pages:p.pages.slice(0,kept).concat(suffix)}}
  pure def repair(old:Receipt,a:Edit,r:Edit): Proof = {
    if (a.child.domain!=r.child.domain) {depth:-1,comparisons:0}
    else if (old.anchor!=a.parent or old.member!=r.parent)
      compare(a.child.pages,r.child.pages,0,a.child.pages.length())
    else {
      val seed=least(old.depth,least(a.kept,r.kept))
      if (old.depth<a.kept and old.depth<r.kept) {depth:old.depth,comparisons:0}
      else compare(a.child.pages,r.child.pages,seed,a.child.pages.length())
    }
  }
  run cutRenewalTest = {
    val rs=testRows(512)
    val a=rs[0]
    val b=rs[1]
    val old=receipt(a,b)
    val extA=rewrite(a,10,514,[901])
    val extB=rewrite(b,11,514,[902])
    val diverge=rewrite(b,12,512,[708,888])
    val converge=rewrite(b,13,512,[700,888])
    val shorter=rewrite(b,14,511,[])
    val ancestor=a.with("pages",a.pages.slice(0,512))
    val ended=receipt(ancestor,b)
    val grow=rewrite(ancestor,15,512,[704,809])
    val foreign=old.with("member",b.with("epoch",2))
    assert(and {
      repair(old,extA,extB)=={depth:512,comparisons:0},
      repair(old,extA,diverge)=={depth:512,comparisons:1},
      repair(old,extA,converge)=={depth:513,comparisons:2},
      repair(old,extA,shorter)=={depth:511,comparisons:0},
      repair(ended,grow,extB)=={depth:513,comparisons:2},
      repair(foreign,extA,extB)=={depth:512,comparisons:513},
      Set(extB,diverge,converge,shorter).forall(e=>repair(old,extA,e).depth==L::prefixSize(extA.child.pages,e.child.pages)),
      // The next cohort can lose the old anchor and retain its descendants.
      // Re-issued per-member receipts on the new roots are lower bounds
      // for that subset; checking the suffix finds its longer prefix.
      choose(extA.child,[extB.child,diverge.child],Set(
        {anchor:extA.child,member:extB.child,depth:repair(old,extA,extB).depth},
        {anchor:extA.child,member:diverge.child,depth:repair(old,extA,diverge).depth}))=={depth:512,comparisons:1},
    })
  }
  // Reproduce the shader's ordered eight splits. First dynamic visits seed
  // during Q load when split>=sh. Otherwise the last static iteration
  // prefetches the next block. Each later dynamic step prefetches its successor.
  // -1 is the no-read sentinel for a padded or exhausted row.
  pure def tile(row:List[int],i:int): int = if (i<row.length()) row[i] else -1
  pure def splitIds(rep:List[int],row:List[int],sh:int,s:int,blocks:int): List[int] = {
    val boot=if (s>=sh) tile(row,s) else -1
    val finish=range(0,(blocks+7)/8).foldl((List(),boot),(state,j)=>{
      val i=s+8*j
      if (i>=blocks) state else {
        val bid=if (i<sh) rep[i] else state._2
        val nextBid=if (i+8>=sh) tile(row,i+8) else -1
        (state._1.append(bid),nextBid)
      }
    })
    finish._1
  }
  pure def serialIds(row:List[int],s:int,blocks:int): List[int] =
    range(0,blocks).select(i=>i%8==s).foldl(List(),(out,i)=>out.append(tile(row,i)))
  pure def oracle(row:List[int],rep:List[int],sh:int,blocks:int): bool =
    0.to(7).forall(s=>splitIds(rep,row,sh,s,blocks)==serialIds(row,s,blocks))
  run cutSplitTest = {
    val rows=testRows(256)
    val small=range(40,59)
    val short=small.slice(0,13)
    val mixed=testRows(4)
    assert(and {
      0.to(13).forall(sh=>oracle(short,small,sh,19)),
      mixed.indices().forall(i=>oracle(mixed[i].pages,mixed[0].pages,4,6)),
      splitIds(mixed[0].pages,mixed[1].pages,4,4,6)==[704],
      rows.indices().forall(i=>oracle(rows[i].pages,rows[0].pages,256,258)),
      splitIds(rows[0].pages,rows[1].pages,257,0,258)[32]==700 and
        serialIds(rows[1].pages,0,258)[32]==704,
      not(oracle(rows[1].pages,rows[0].pages,257,258)),
    })
  }
  // Charge logical row/block directory operands and distinct staged slabs
  // independently. On a uniform block the dynamic suffix can stage one tile
  // after inspecting every active row's page ID. These are no DRAM counters.
  pure def bill(rs:List[Image],d:int): (int,int) = {
    val lastBlock=rs.foldl(0,(n,r)=>if (r.pages.length()>n) r.pages.length() else n)
    range(0,lastBlock).foldl((0,0),(s,i)=>{
      val owners=if (i<d) Set(0) else rs.indices().filter(j=>i<rs[j].pages.length())
      (s._1+owners.size(),s._2+owners.map(j=>rs[j].pages[i]).size())
    })
  }
  run cutWorkTest = {
    val short=testRows(256)
    val longRows=testRows(512)
    val cert=choose(longRows[0],longRows,bookFor(longRows[0],longRows))
    val clipped=least(256,endpoint(longRows).depth)
    assert(and {
      short.indices().forall(i=>short[i].pages.slice(0,256)==short[0].pages.slice(0,256)) and
        bill(short,4)==(1020,262) and bill(short,256)==(264,262),
      longRows.indices().forall(i=>longRows[i].pages.slice(0,clipped)==longRows[0].pages.slice(0,clipped)),
      clipped==256 and cert=={depth:512,comparisons:0} and bill(longRows,clipped)==(1288,518) and
        bill(longRows,cert.depth)==(520,518),
      bill(longRows,endpoint(longRows).depth)._2==517 and
        not(oracle(longRows[1].pages,longRows[0].pages,endpoint(longRows).depth,514)),
    })
  }

  // One exact attention value lane with Q=K=0 and uniform score weights.
  // Each full slab contains 16 identical values. All means used by the
  // service witness are integers. The serial oracle walks its own row only.
  pure def valueOf(bid:int): int = if (bid==704) 1032 else 0
  pure def serialLane(xs:List[int]): int =
    xs.foldl(0,(n,bid)=>n+valueOf(bid))/xs.length()
  pure def deviceLanes(rs:List[Image],order:List[int],d:int): int -> int = {
    val rep=rs[order.head()].pages
    val blocks=rs.foldl(0,(n,r)=>if (n>r.pages.length()) n else r.pages.length())
    range(0,order.length()).foldl(Map(),(out,slot)=>{
      val id=order[slot]
      val r=rs[id].pages
      val sum=range(0,8).foldl(0,(n,s)=>
        n+splitIds(rep,r,d,s,blocks).foldl(0,(m,bid)=>m+valueOf(bid)))
      out.put(id,sum/r.length())
    })
  }
  // Two foreground actors are the first two original directory ordinals
  // in a four-row group. The other two queries exercise the page selection;
  // their HTTP state is outside this projection. Bind values before head
  // selection and retirement so the next step sees the actual child state.
  pure def withContext(x:D::Submission,lanes:int->int): D::Submission = {
    val children=x.children.foldl(List(),(out,c)=>{
      val row=c.dest.origin.key.row
      out.append(c.with("cell",D::Scalar(D::observed(c.cell)+lanes.get(row))))
    })
    {...x,children:children,tokens:D::feedbackHead(x.issued.batch.fifo.head().packed,children)}
  }
  pure def sockets(w:D::World): W::World =
    {batch:w.batch,writers:B::both.mapBy(i=>W::attachWith(w.batch,i,1,i+10,T::frame))}
  pure def service(lanes:int->int,serial:int->int,wrong:int->int): bool = {
    val first=D::finish(D::issue(D::start(D::ReplaceCell,2),[B::b,B::a]))
    val crew={batch:first.batch,ring:N::empty,offering:Set(),returning:Set(),nextScan:2}
    val building=N::startMask(N::startMask(crew,B::a),B::b)
    val stored=N::storeAll(N::storeAll(building,B::a),B::b)
    val ka=B::binding(first.batch.rows.get(B::a),B::a)
    val kb=B::binding(first.batch.rows.get(B::b),B::b)
    val hole=N::attempt(N::attempt(stored,ka),kb)
    val wave=N::visit(hole,2)
    val nextCmd=D::submitReadyAt(first.with("batch",wave.batch),[B::a,B::b],0).head()
    val verified=withContext(nextCmd,lanes)
    val w=D::finish(verified)
    val bad=D::finish(withContext(nextCmd,wrong))
    val wrongWire=T::flush(sockets(bad),B::b)
    val parked=W::issue(W::service(sockets(w),B::a,W::Count(7)),B::a)
    val free=T::flush(parked,B::b)
    val awake=wave.with("batch",free.batch)
    val noVisit=N::nextMask(awake.with("nextScan",-1),B::b,10)
    val ready3=N::nextMask(awake,B::b,10)
    val third=D::submitReadyAt(w.with("batch",ready3.batch),[B::b],0).head()
    val after3=D::finish(third)
    val ready4=N::nextMask(ready3.with("batch",after3.batch),B::b,18)
    val after4=D::finish(D::submitReadyAt(after3.with("batch",ready4.batch),[B::b],1).head())
    val delivered=T::flush(W::nextCutWith(free.with("batch",after4.batch),B::b,T::frame),B::b)
    and {
      lanes.get(B::b)==4 and wrong.get(B::b)==0,
      w==D::finish(withContext(nextCmd,serial)) and verified.tokens==[2,2] and
        w.cells.get(B::b)==D::Scalar(203) and bad.cells.get(B::b)==D::Scalar(199),
      w.pending.get(B::b)==2 and bad.pending.get(B::b)==3,
      free.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10] and
        wrongWire.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,93,10,10],
      B::startMask(free.batch,B::a)==free.batch and third.table.length()==1 and
        third.table.head().input==2 and after3.pending.get(B::b)==67,
      N::load(building)==7 and N::load(hole)==1 and N::full(hole.ring) and not(N::readable(hole.ring)),
      ready4.ring==hole.ring and N::load(ready4)==1 and hole.ring.writer==[ka] and
        D::submitReadyAt(w.with("batch",noVisit.batch),[B::b],0)==[],
      D::retire(third,verified.table.head().origin.ticket)==third.issued,
      delivered.writers.get(B::a)==parked.writers.get(B::a) and delivered.writers.get(B::a).pending,
      delivered.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10] and
        delivered.batch.rows.get(B::b).sent==4 and after4.cells.get(B::b)==D::Scalar(883),
    }
  }
  run cutFeedbackTest = {
    val rows=testRows(256)
    val perm=[1,0,3,2]
    val cert=choose(rows[0],arranged(rows,perm),bookFor(rows[0],rows))
    val lanes=deviceLanes(rows,perm,cert.depth)
    val serial=rows.indices().mapBy(i=>serialLane(rows[i].pages))
    val wrong=deviceLanes(rows,[0,1,2,3],endpoint(rows).depth)
    assert(if (lanes==serial) service(lanes,serial,wrong) else false)
  }
}
