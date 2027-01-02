// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module org_context_profile_pricing {
  import org_context_demand_buffer as B from "./org_context_demand_buffer"

  type W = {lo:int, hi:int}
  type Price = {work:int, move:int, rent:int}
  type Offer = {s:W, work:int, move:int, pages:int, prepaid:bool}
  type Edge = {id:int, lo:int, stop:int, fee:int}
  type Row = {value:int, kept:Set[int]}
  pure def w(a:int,b:int):W = {lo:a,hi:b}
  pure def offer(a:int,b:int,work:int,move:int,pages:int):Offer =
    {s:w(a,b),work:work,move:move,pages:pages,prepaid:false}
  pure def tariff(r:int):Price = {work:10,move:10,rent:r}
  pure def quoted(q:Offer,p:Price):int = if (q.prepaid) 0 else
    p.work*q.work + p.move*q.move + p.rent*q.pages*(q.s.hi-q.s.lo+1)
  pure def inside(a:W,b:W):bool = b.lo<=a.lo and a.hi<=b.hi
  pure def meets(a:W,b:W):bool = a.lo<=b.hi and b.lo<=a.hi
  pure def tighter(a:W,b:W):bool = a.hi<b.hi or (a.hi==b.hi and a.lo>b.lo)
  pure def basis(rs:List[W]):List[W] = {
    val minimal=rs.foldl([],(xs,r) => if (xs.indices().exists(i => inside(xs[i],r))) xs
      else xs.select(x => not(inside(r,x))).append(r))
    // Unique ranks in the containment antichain.
    range(0,minimal.length()).foldl([],(xs,i) =>
      xs.concat(minimal.select(x => minimal.select(y => tighter(y,x)).length()==i)))
  }
  pure def edges(pool:List[Offer],rs:List[W],p:Price):List[Edge] = {
    val bs=basis(rs)
    range(0,pool.length()).foldl([],(xs,i) => {
      val covered=bs.indices().filter(k => meets(pool[i].s,bs[k]))
      if (covered==Set()) xs else {
        val first=covered.fold(bs.length(),(a,k) => if (k<a) k else a)
        val last=covered.fold(-1,(a,k) => if (a<k) k else a)
        xs.append({id:i,lo:first,stop:last+1,fee:quoted(pool[i],p)})
      }
    })
  }
  pure val initial:Row = {value:0,kept:Set()}
  pure val missing:Row = {value:-1,kept:Set()}
  pure def table(es:List[Edge],n:int):List[Row] =
    range(0,n).foldl([initial],(rows,i) => rows.append(es.foldl(missing,(inc,q) =>
      if (q.lo>i or i>=q.stop or rows[q.lo].value<0) inc else {
        val c=rows[q.lo].value+q.fee
        if (inc.value>=0 and inc.value<=c) inc
        else {value:c,kept:rows[q.lo].kept.union(Set(q.id))}
      })))
  // Insert a quote once at its first covered read and retain its prefix price
  // until its last read. This model scans live entries for the minimum.
  pure def sweep(es:List[Edge],n:int):int =
    range(0,n).foldl({v:0,active:[]},(s,i) => {
      val added=es.select(q => q.lo==i and s.v>=0)
        .foldl([],(xs,q) => xs.append({endAt:q.stop,total:s.v+q.fee}))
      val live=s.active.select(x => i<x.endAt).concat(added)
      val low=live.foldl(-1,(m,x) => if (m<0 or x.total<m) x.total else m)
      {v:low,active:live}
    }).v
  pure def plan(pool:List[Offer],rs:List[W],p:Price):Row = {
    val n=basis(rs).length()
    table(edges(pool,rs,p),n)[n]
  }
  // Original physical timestamps, unreduced reader collection and actual allocation IDs.
  pure def delivers(pool:List[Offer],rs:List[W],ids:Set[int]):bool =
    ids.subseteq(pool.indices()) and rs.indices().forall(j => ids.exists(i =>
      rs[j].lo.to(rs[j].hi).exists(t => pool[i].s.lo<=t and t<=pool[i].s.hi)))
  pure def paid(pool:List[Offer],ids:Set[int],p:Price):int =
    ids.fold(0,(c,i) => c+quoted(pool[i],p))
  pure def oracle(pool:List[Offer],rs:List[W],p:Price):int =
    pool.indices().powerset().filter(ids => delivers(pool,rs,ids))
      .fold(-1,(best,ids) => {val c=paid(pool,ids,p)
        if (best<0 or c<best) c else best})
  pure def certify(pool:List[Offer],rs:List[W],p:Price,ids:Set[int],d:List[int]):bool = {
    val es=edges(pool,rs,p)
    val n=basis(rs).length()
    d.length()==n+1 and d[0]==0 and range(0,n).indices().forall(i => d[i]<=d[i+1])
      and es.indices().forall(i => {val q=es[i]
        d[q.stop]<=d[q.lo]+q.fee})
      and delivers(pool,rs,ids) and paid(pool,ids,p)==d[n]
  }
  pure def amounts(pool:List[Offer],rs:List[W],p:Price):List[int] =
    table(edges(pool,rs,p),basis(rs).length()).foldl([],(xs,r) => xs.append(r.value))
  pure def subset(xs:List[W],idx:Set[int]):List[W] =
    range(0,xs.length()).foldl([],(a,i) => if (idx.contains(i)) a.append(xs[i]) else a)
  pure val workload=[w(0,0),w(2,2),w(1,3),w(0,3),w(0,2)]
  pure val grid=[offer(0,2,7,0,1),offer(0,0,1,2,1),offer(1,1,3,0,2),offer(2,3,2,1,1)]
  run weightedOracleTest = assert(grid.indices().powerset().forall(available =>
    workload.indices().powerset().forall(idx => Set(0,1,4).forall(rent => {
      val pool=range(0,grid.length()).foldl([],(xs,i) => if (available.contains(i)) xs.append(grid[i]) else xs)
      val rs=subset(workload,idx)
      val p=tariff(rent)
      val out=plan(pool,rs,p)
      val ref=oracle(pool,rs,p)
      out.value==ref and sweep(edges(pool,rs,p),basis(rs).length())==ref and (ref<0 or certify(pool,rs,p,out.kept,amounts(pool,rs,p)))
    }))))
  pure val original=[w(0,0),w(4,4),w(0,4),w(4,4)]
  pure val menu=[offer(0,4,1,0,2),offer(0,4,2,2,1),offer(0,0,4,0,1),offer(4,4,4,0,1)]
  run containmentTest = assert({
    val rs=[w(0,4),w(3,4),w(3,4),w(0,1)]
    basis(rs)==[w(0,1),w(3,4)] and basis(original).length()==2 and
      not(delivers(menu,original,Set(2))) and delivers(menu,original,Set(2,3)) and
      plan(menu,[],tariff(0))==initial and plan([],original,tariff(0))==missing
  })
  run priceFrontierTest = assert(0.to(100).forall(r => {
    val out=plan(menu,original,tariff(r))
    val want=if (r<=6) 10+10*r else if (r<=13) 40+5*r else 80+2*r
    out.value==want and oracle(menu,original,tariff(r))==want and
      certify(menu,original,tariff(r),out.kept,amounts(menu,original,tariff(r)))
  }))
  run certificateTest = assert({
    val p=tariff(9)
    val d=amounts(menu,original,p)
    val cheaper=menu.append(offer(0,4,0,0,1))
    certify(menu,original,p,Set(1),d) and not(certify(cheaper,original,p,Set(1),d)) and
      not(certify(menu,original,p,Set(0),[15,60,100])) and
      not(certify(menu,original,p,Set(2),d)) and paid(menu,Set(2,3),p)==98 and d[2]==85
  })
  run overlapDualTest = assert({
    val rs=[w(0,0),w(1,1),w(2,2)]
    val pool=[offer(0,1,1,0,1),offer(1,2,1,0,1),offer(0,2,9,0,1)]
    val p={work:1,move:0,rent:0}
    plan(pool,rs,p).value==2 and not(certify(pool,rs,p,Set(2),[0,8,1,9]))
  })
  pure def blend(a:int,b:int,x:Price,y:Price):Price =
    {work:a*x.work+b*y.work,move:a*x.move+b*y.move,rent:a*x.rent+b*y.rent}
  run profileConeTest = assert(0.to(5).forall(a => 0.to(5).forall(b => {
    val x=tariff(6)
    val y=tariff(13)
    val u=amounts(menu,original,x)
    val v=amounts(menu,original,y)
    val joined=range(0,3).foldl([],(z,i) => z.append(a*u[i]+b*v[i]))
    certify(menu,original,blend(a,b,x,y),Set(1),joined)
  })))
  run warmTest = assert({
    val p=tariff(9)
    val warm=menu.append(offer(0,0,0,0,1).with("prepaid",true))
    val out=plan(warm,original,p)
    out.value==49 and out.kept==Set(3,4) and certify(warm,original,p,out.kept,amounts(warm,original,p)) and
      not(certify(warm,original,p,Set(1),amounts(menu,original,p)))
  })

  // Real capacity is a hard constraint in addition to any preference for fewer page-ticks.
  pure def fits(pool:List[Offer],ids:Set[int],cap:int,last:int):bool =
    0.to(last).forall(t => ids.fold(0,(n,i) => n+(if (pool[i].s.lo<=t and t<=pool[i].s.hi) pool[i].pages else 0))<=cap)
  run peakConflictTest = assert({
    val pool=[offer(0,2,9,0,1),offer(0,1,2,0,1),offer(1,2,2,0,1)]
    val rs=[w(0,0),w(2,2)]
    val p={work:1,move:0,rent:0}
    val cheap=plan(pool,rs,p)
    val withoutA=plan([pool[0],pool[2]],rs,p)
    val withoutB=plan([pool[0],pool[1]],rs,p)
    val legal=pool.indices().powerset().filter(s => delivers(pool,rs,s) and fits(pool,s,1,2))
    cheap.value==4 and fits(pool,cheap.kept,2,2) and not(fits(pool,cheap.kept,1,2)) and
      withoutA.value==9 and withoutB.value==9 and legal.forall(s => paid(pool,s,p)>=9)
      and fits(pool,Set(0),1,2)
  })

  // Post-expansion data at the Interface boundary. Spelling and owner are
  // distinct so a same-named slot in a different hygienic binding is observable.
  type Decl = {owner:str, slot:str, form:str, amount:int}
  type Root = {pub:int, cut:int, optionalPages:int, p:Price, cell:B::State, holds:int, reclaimed:int}
  type Receipt = {pub:int, cut:int, key:B::Key}
  pure val root={pub:7,cut:11,optionalPages:2,p:tariff(0),cell:B::start(B::base),holds:0,reclaimed:0}
  pure def tuningField(name:str,n:int):Decl = {owner:"InferenceProfiles",slot:name,form:"literal",amount:n}
  pure def valid(ds:List[Decl]):bool =
    ds.indices().forall(i => {
      val d=ds[i]
      d.owner=="InferenceProfiles" and d.form=="literal" and d.amount>=0 and
        Set("work-price","transfer-price","page-tick-price").contains(d.slot) and
        ds.indices().forall(j => i==j or ds[j].slot!=d.slot)
    })
  pure def install(s:Root,expected:int,ds:List[Decl]):Root =
    if (s.pub!=expected or not(valid(ds))) s else {
      val p=ds.foldl(s.p,(old,d) => if (d.slot=="work-price") old.with("work",d.amount)
        else if (d.slot=="transfer-price") old.with("move",d.amount) else old.with("rent",d.amount))
      {...s,pub:s.pub+1,p:p}
    }
  pure def stamp(s:Root):Receipt = {pub:s.pub,cut:s.cut,key:B::key(s.cell.c)}
  pure val reader=B::reader(B::base,8,1)
  pure def issue(s:Root,e:Receipt,r:B::Reader):Root =
    if (e!=stamp(s) or not(B::allowed(s.cell.c,r)) or s.cell.flight!=[]) s else {
      val c=B::service(B::request(s.cell,r))
      if (c.flight==[]) s else {...s,cell:c,holds:2}
    }
  pure def retire(s:Root,t:B::Ticket):Root =
    if (s.cell.flight!=[t]) s else
      {...s,cell:B::finish(s.cell,t),holds:0,reclaimed:s.reclaimed+s.holds}
  type Region = {cut:int, optionalPages:int, key:B::Key, lower:int, upper:int, work:int, move:int, ids:Set[int]}
  // Only the owner creates these records after checking the same plan against
  // both endpoint potentials on the complete, compatible offer calendar.
  pure def prepare(s:Root,pool:List[Offer],low:int,high:int,ids:Set[int]):List[Region] = {
    val x={...s.p,rent:low}
    val y={...s.p,rent:high}
    if (low>high or not(fits(pool,ids,s.optionalPages,4)) or not(certify(pool,original,x,ids,amounts(pool,original,x))) or
        not(certify(pool,original,y,ids,amounts(pool,original,y)))) []
    else [{cut:s.cut,optionalPages:s.optionalPages,key:B::key(s.cell.c),lower:low,upper:high,work:x.work,move:x.move,ids:ids}]
  }
  pure def lookup(s:Root,rs:List[Region]):List[Region] = rs.select(z =>
    z.cut==s.cut and z.optionalPages==s.optionalPages and z.key==B::key(s.cell.c) and z.work==s.p.work and z.move==s.p.move and
      z.lower<=s.p.rent and s.p.rent<=z.upper)
  run interfacePathTest = assert({
    val zones=prepare(root,menu,0,6,Set(0)).concat(prepare(root,menu,6,13,Set(1)))
      .concat(prepare(root,menu,14,100,Set(2,3)))
    val wrong=prepare(root,menu,0,20,Set(0))
    val tuned=install(root,7,[tuningField("page-tick-price",9)])
    val alt=install(tuned,8,[tuningField("transfer-price",100)])
    val changed=tuned.with("cut",12)
    val pressure=tuned.with("optionalPages",1)
    val extra=menu.append(offer(0,4,0,0,1))
    val stale=issue(tuned,stamp(root),reader)
    val fresh=issue(tuned,stamp(tuned),reader)
    val replay=lookup(tuned,zones)
    zones.length()==3 and wrong==[] and replay.length()==1 and replay[0].ids==Set(1) and
      stale==tuned and fresh.holds==2 and lookup(alt,zones)==[] and lookup(changed,zones)==[] and
      prepare(pressure,menu,0,6,Set(0))==[] and lookup(pressure,zones)==[] and
      plan(extra,original,changed.p).value==45 and
      0.to(100).forall(r => {
        val live=install(root,7,[tuningField("page-tick-price",r)])
        val entries=lookup(live,zones)
        entries.length()>0 and entries.indices().forall(i =>
          paid(menu,entries[i].ids,live.p)==oracle(menu,original,live.p))
      })
  })
  run bindingTest = assert({
    val d=tuningField("page-tick-price",9)
    val sets=[d,tuningField("transfer-price",12)]
    val fresh=install(root,7,sets)
    fresh.pub==8 and fresh.p=={work:10,move:12,rent:9} and
      fresh==install(root,7,[sets[1],d]) and
      install(root,7,[d.with("owner","OtherInterface")])==root and
      install(root,7,[d.with("form","call")])==root and
      install(root,7,[d.with("amount",-1)])==root and
      install(root,7,[d,tuningField("page-tick-price",2)])==root and
      install(root,7,[d,tuningField("assurance-floor",0)])==root and
      install(root,7,[tuningField("device-page-count",999)])==root
  })
  run publicationRaceTest = assert({
    val a=[tuningField("page-tick-price",9)]
    val b=[tuningField("page-tick-price",20)]
    val middle=install(root,7,a)
    val rival=install(root,7,b)
    val restore=install(middle,8,[tuningField("page-tick-price",0)])
    install(middle,7,b)==middle and install(rival,7,a)==rival and
      install(middle,8,b).p==tariff(20) and restore.p==root.p and restore.pub==9 and
      issue(restore,stamp(root),reader)==restore and
      issue(restore.with("cut",12),stamp(restore),reader).holds==0
  })
  run physicalCustodyTest = assert({
    val start=issue(root,stamp(root),reader)
    val old=start.cell.flight[0]
    val edited=install(start,7,[tuningField("page-tick-price",9)])
    val revoked=edited.with("cell",B::publish(edited.cell,{...B::base,rev:2,allowed:Set()}))
    val done=retire(revoked,old)
    val fresh=done.with("cell",B::evict(B::publish(done.cell,B::base)))
    val second=issue(fresh,stamp(fresh),reader)
    val late=retire(second,old)
    edited.holds==2 and edited.cell.flight==[old] and done.reclaimed==2 and done.holds==0 and
      retire(done,old)==done and B::adopt(done.cell,reader)==done.cell and
      issue(revoked,stamp(revoked),reader)==revoked and second.holds==2 and
      late==second and retire(second,second.cell.flight[0]).reclaimed==4
  })
  // Compare schedules under a fixed service objective, including switching.
  pure def improves(old:int,proposed:int,switchFee:int):bool = proposed+switchFee<old
  run commonObjectiveTest = assert({
    val actual=tariff(9)
    val generated=plan(menu,original,tariff(0))
    val incumbent=plan(menu,original,actual)
    generated.value==10 and incumbent.value==85 and paid(menu,generated.kept,actual)==100 and
      not(improves(incumbent.value,paid(menu,generated.kept,actual),0)) and
      improves(100,85,14) and not(improves(100,85,15))
  })
}
