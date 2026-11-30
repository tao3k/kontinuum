// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module packed_row_publication {
  import segmented_device_page_table as D from "./segmented_device_page_table"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Branch = (int,int) // branch, incarnation
  type H = (Branch,int)   // immutable row handle including revision
  type Stamp = (int,int,int) // packing owner incarnation, packing generation, root revision
  type Edit = (int,H)
  type Root = {stamp:Stamp,dir:D::Root,base:List[H],index:Branch->int,live:Branch->H,
               edits:List[Edit],lost:bool}
  type Lease = {ticket:D::Ticket,cut:Stamp,dir:D::Root,base:List[H],edits:List[Edit],
                dense:bool,scanned:int}
  type Notice = (Stamp,Branch)
  type World = {root:Root,inbox:List[Notice],cmds:List[Lease],sample:Stamp}
  pure def bid(b:int):Branch=(b,1)
  pure def initial(b:int):H=(bid(b),0)
  pure val order=D::branches.foldl([],(xs,b)=>xs.append(initial(b)))
  pure def packed(xs:List[H],stamp:Stamp):Root = {
    {stamp:stamp,dir:D::key,base:xs,index:xs.indices().fold(Map(),(m,i)=>m.put(xs[i]._1,i)),
      live:xs.indices().fold(Map(),(m,i)=>m.put(xs[i]._1,xs[i])),edits:[],lost:false}
  }
  pure val r0=packed(order,(7,10,0))
  pure def lookup(l:Lease,i:int):H = {
    val e=l.edits.select(x=>x._1==i)
    if (e==[]) l.base[i] else e.head()._2
  }
  // Only this fallback materializes all row handles, from a single captured root.
  pure def oracle(r:Root):List[H]=r.base.foldl([],(xs,h)=>xs.append(r.live.get(h._1)))
  pure def bind(r:Root,observed:Stamp,owner:int,gen:int,dir:D::Root,width:int,t:D::Ticket):List[Lease] = {
    if (observed!=r.stamp) [] else {
      val fast=owner==r.stamp._1 and gen==r.stamp._2 and dir==r.dir and not(r.lost) and r.edits.length()<=width
      [{ticket:t,cut:r.stamp,dir:r.dir,base:if (fast) r.base else oracle(r),
        edits:if (fast) r.edits else [],dense:not(fast),scanned:if (fast) 0 else r.base.length()}]
    }
  }
  pure val c41=bind(r0,r0.stamp,7,10,D::key,2,D::t41).head()
  pure val start:World={root:r0,inbox:[],cmds:[c41],sample:r0.stamp}

  // Actor compares the proposed parent and expected row, then publishes all
  // fields in one immutable child. Wake hints can be dropped or duplicated.
  pure def cow(r:Root,parent:Stamp,old:H,newer:H):Root = {
    val b=old._1
    if (parent!=r.stamp or newer._1!=b or newer._2<=old._2 or not(r.index.keys().contains(b))) r
    else if (r.live.get(b)!=old) r else {
      val i=r.index.get(b)
      val existing=r.edits.indices().filter(j=>r.edits[j]._1==i)
      val lost=r.lost or (existing.size()==0 and r.edits.length()==2)
      {...r,stamp:(parent._1,parent._2,parent._3+1),live:r.live.put(b,newer),lost:lost,
        edits:if (lost) [] else if (existing.size()==0) r.edits.append((i,newer))
              else r.edits.replaceAt(existing.getOnlyElement(),(i,newer))}
    }
  }
  pure def change(r:Root,b:int):Root=cow(r,r.stamp,initial(b),(bid(b),1))
  pure def sampleNow(w:World):World=w.with("sample",w.root.stamp)
  pure def attempt(w:World):World =
    if (w.cmds.length()!=1) w else w.with("cmds",w.cmds.concat(bind(w.root,w.sample,7,10,D::key,2,D::t42)))
  pure def deliver(w:World,stamp:Stamp,b:int):World=w.with("inbox",w.inbox.append((stamp,bid(b))))
  pure def invalidate(r:Root):Root =
    {...r,stamp:(r.stamp._1,r.stamp._2,r.stamp._3+1),edits:[],lost:true}
  pure val r1=change(r0,17)
  pure val r2=change(r1,23)
  pure val reversed=deliver(deliver(start.with("root",r2),r2.stamp,23),r1.stamp,17)
  pure def agrees(l:Lease,r:Root):bool =
    l.cut==r.stamp and l.dir==r.dir and r.base.indices().forall(i=>lookup(l,i)==r.live.get(r.base[i]._1))
  pure def repack(r:Root,xs:List[H]):Root = {
    val resolved=xs.foldl([],(rows,h)=>rows.append(if (r.live.keys().contains(h._1)) r.live.get(h._1) else h))
    val fresh=packed(resolved,(r.stamp._1,r.stamp._2+1,r.stamp._3+1)).with("dir",r.dir)
    if (fresh.index.keys().size()!=xs.length()) r else fresh
  }

  run lateFirstNoticeTest = {
    val afterSecondOnly=deliver(start.with("root",r2),r2.stamp,23)
    val b=attempt(sampleNow(afterSecondOnly))
    val duplicate=attempt(sampleNow(deliver(reversed,r2.stamp,23)))
    val silent=attempt(sampleNow(start.with("root",r2)))
    val h=b.cmds[1]
    assert(h==duplicate.cmds[1] and h==silent.cmds[1] and h.ticket==D::t42 and
      not(h.dense) and h.scanned==0 and h.edits==[(17,(bid(17),1)),(23,(bid(23),1))] and
      agrees(b.cmds[0],r0) and agrees(h,r2) and b.cmds[0].ticket==D::t41 and
      lookup(b.cmds[0],17)==initial(17) and lookup(b.cmds[0],23)==initial(23))
  }
  run rebuildOrRetryTest = {
    val reverseRows=range(0,64).foldl([],(xs,i)=>xs.append(r2.live.get(bid(63-i))))
    val moved=repack(r2,reverseRows)
    val back=repack(moved,order) // stale offers for surviving branches resolve at the current cut
    val third=change(r2,31)
    val again=cow(r2,r2.stamp,(bid(17),1),(bid(17),2))
    val hole=invalidate(r2)
    val changedScope=r2.with("stamp",(8,10,2))
    val falls=[moved,back,third,hole,change(hole,31),changedScope,r2.with("dir",D::key.with("generation",6))]
    val narrow=bind(r2,r2.stamp,7,10,D::key,1,D::t42).head()
    val repaired=bind(again,again.stamp,7,10,D::key,2,D::t42).head()
    assert(back.base[17]==(bid(17),1) and back.base[23]==(bid(23),1) and
      repack(r2,order.replaceAt(23,initial(17)))==r2 and falls.indices().forall(i=>{
      val r=falls[i]
      val l=bind(r,r.stamp,7,10,D::key,2,D::t42).head()
      l.dense and l.scanned==64 and agrees(l,r)
    }) and narrow.dense and agrees(narrow,r2) and not(repaired.dense) and agrees(repaired,again) and
      lookup(repaired,17)==(bid(17),2) and repaired.edits.length()==2 and
      bind(r2,r1.stamp,7,10,D::key,2,D::t42)==[] and
      cow(r2,r2.stamp,initial(17),(bid(17),2))==r2 and
      cow(r2,r1.stamp,initial(31),(bid(31),1))==r2 and
      cow(r2,r2.stamp,initial(31),((31,2),1))==r2 and agrees(c41,r0))
  }

  // Both histories present precisely the same stamp and final hint to a consumer.
  run noticeOnlyCounterexampleTest = {
    val alternative=change(change(r0,31),23)
    val wa=deliver(start.with("root",r2),r2.stamp,23)
    val wb=deliver(start.with("root",alternative),alternative.stamp,23)
    // Broken split publication exposes new live versions while advertising the prior summary.
    val torn=r2.with("edits",[(23,(bid(23),1))])
    val incorrect=bind(torn,torn.stamp,7,10,D::key,2,D::t42).head()
    val only=c41.with("edits",[(23,(bid(23),1))]).with("cut",r2.stamp)
    assert(wa.inbox==wb.inbox and r2.stamp==alternative.stamp and
      not(agrees(incorrect,torn)) and oracle(r2)[17]!=oracle(alternative)[17] and oracle(r2)[31]!=oracle(alternative)[31] and
      not(agrees(only,r2)) and not(agrees(only,alternative)))
  }

  // 0,1 publish 17 then 23. 2,3 deliver their hints. 4,5 sample then seal.
  pure def step(w:World,e:int):World =
    if (e==0) w.with("root",change(w.root,17)) else if (e==1) w.with("root",change(w.root,23))
    else if (e==2) deliver(w,r1.stamp,17) else if (e==3) deliver(w,r2.stamp,23)
    else if (e==4) sampleNow(w) else attempt(w)
  pure def before(xs:List[int],a:int,b:int):bool=xs.indices().exists(i=>xs[i]==a and
    xs.indices().exists(j=>i<j and xs[j]==b))
  run allPublicationCutsTest = {
    val schedules=P::permutations([0,1,2,3,4,5]).filter(xs=>
      before(xs,0,1) and before(xs,0,2) and before(xs,1,3) and before(xs,4,5))
    assert(schedules.size()==45 and schedules.forall(xs=>{
      val w=xs.foldl(start,(u,e)=>step(u,e))
      val retried=attempt(sampleNow(w))
      val c=retried.cmds[1]
      val captured=if (c.cut==r0.stamp) r0 else if (c.cut==r1.stamp) r1 else r2
      val whenSeal=xs.slice(0,xs.indices().filter(i=>xs[i]==5).getOnlyElement()).foldl(start,(u,e)=>step(u,e))
      val eligible=whenSeal.sample==whenSeal.root.stamp
      agrees(retried.cmds[0],r0) and agrees(c,captured) and
        (w.cmds.length()==2)==eligible and c.cut==(if (eligible) whenSeal.root.stamp else r2.stamp)
    }))
  }
}
