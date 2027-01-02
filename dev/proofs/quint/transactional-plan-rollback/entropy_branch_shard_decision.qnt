// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module entropy_branch_shard_decision {
  import clause_suffix_rejoin as Rejoin from "./clause_suffix_rejoin"
  import entropy_branch_budget_forecast.* from "./entropy_branch_budget_forecast"
  import entropy_branch_commission_offer.* from "./entropy_branch_commission_offer"
  import entropy_branch_prepaid_settlement.* from "./entropy_branch_prepaid_settlement"
  // Conditional enrollment: L8 may receive the ordinary final S publication
  // and delegate its read scope. The historical local grants do not say this.
  pure val reviewers = 10.to(17)
  pure def stripe(b:int):Set[int] = slots.filter(i=>10+i%8==b)
  pure def bookedAt(b:int):int = 2*b+1
  pure def escrowQuote(b:int):int = summaryReadAt-bookedAt(b) +
    (if (b==8) 3+75 else if (b==9) 3+8+75 else 9+8*stripe(b).size())
  type RouteLease = {reader:int,sourceBlock:int,sourceArm:int,rev:int,scope:StudyKey,version:str,
    fromTime:int,moneyThrough:int,readThrough:int,held:int}
  type Roster = int -> RouteLease
  pure def leaseFor(b:int):RouteLease =
    {reader:originalCampaign(b,2).id,sourceBlock:19,sourceArm:0,rev:1,scope:study,version:commissionVersion,
     fromTime:bookedAt(b),moneyThrough:40,readThrough:40,held:escrowQuote(b)}
  pure def entitledFor(rs:Roster,b:int,t:int,required:int):bool =
    if (not(rs.keys().contains(b))) false else {
      val g=rs.get(b)
      val expected=leaseFor(b)
      g.reader==expected.reader and g.sourceBlock==19 and g.sourceArm==0 and g.rev==1 and
        g.scope==study and g.version==commissionVersion and g.fromTime==bookedAt(b) and
        g.fromTime<=t and t<=g.moneyThrough and t<=g.readThrough and
        g.held>=required and 836+g.held<=950
    }
  pure def entitled(rs:Roster,b:int,t:int):bool = entitledFor(rs,b,t,escrowQuote(b))
  type ReviewLayout = {domains:int -> Set[int],quotes:int -> int,generation:int}
  pure val moduloLayout = {domains:reviewers.mapBy(b=>stripe(b)),quotes:reviewers.mapBy(b=>escrowQuote(b)),generation:1}
  pure def enrollRoute(rs:Roster,b:int,t:int,localOpen:bool,subscriberGrant:bool):Roster = {
    // This action has no scalar payload, no final random assignment, and no score input.
    val eligible=b==8 or b==9 or reviewers.contains(b)
    val parent=if (b==8) subscriberGrant else entitled(rs,if (b==9) 8 else 9,t)
    if (eligible and localOpen and t==bookedAt(b) and t<2*b+2 and t<39 and
        not(rs.keys().contains(b)) and parent and 836+escrowQuote(b)<=950)
      rs.put(b,leaseFor(b)) else rs
  }
  pure def advanceRoster(right:bool):Roster =
    range(8,18).foldl(Map(),(rs,b)=>enrollRoute(rs,b,bookedAt(b),true,right))

  type RoutedInbox = {ok:bool,header:PaidSnapshot,pairs:int -> ScalarPair,fee:int}
  pure def capturePanel(rs:Roster,o:ScalarOwner,t:int,sourceFee:int):RoutedInbox = {
    val h=o.snap
    val ok=t==39 and entitled(rs,8,t) and o.sourceSpent==950 and sourceFee==0 and o.planOpen and
      o.block==19 and h.source==originalCampaign(19,0).id and h.plan==500+h.source and
      h.enrolled and h.local and h.key==study and h.version==commissionVersion and h.revision==1 and h.closedAt==40
    val ids=if (ok) slots.intersect(o.rows.keys()) else Set()
    {ok:ok,header:h,pairs:ids.mapBy(i=>o.rows.get(i)),fee:if (ok) slots.size() else 0}
  }
  type SlotDelivery = {receiver:int,delivered:int,ok:bool,header:PaidSnapshot,pairs:int -> ScalarPair,attempts:int}
  pure def dispatchStripe(rs:Roster,box:RoutedInbox,b:int,t:int):SlotDelivery = {
    val ok=reviewers.contains(b) and box.ok and 39<=t and entitled(rs,8,t) and entitled(rs,9,t) and entitled(rs,b,t)
    val assigned=if (ok) stripe(b) else Set()
    val present=assigned.intersect(box.pairs.keys())
    {ok:ok,receiver:originalCampaign(b,2).id,delivered:t,header:box.header,
      pairs:present.mapBy(i=>box.pairs.get(i)),attempts:assigned.size()}
  }
  type ShardSeal = {reader:int,source:int,revision:int,scope:StudyKey,version:str,
    assigned:Set[int],k:Set[int],l:Set[int],tries:int,written:int,returnBlock:int,returnArm:int}
  // Immutable output of the registered verifier. The return channel authenticates
  // the writer; only this operation can mint an entry in the reducer's mailbox.
  pure def checkDeliveries(rs:Roster,box:SlotDelivery,b:int,t:int,k:CapCover,l:CapCover,order:List[int]):ShardSeal = {
    val ids=stripe(b)
    val seed={reader:originalCampaign(b,2).id,source:box.header.source,revision:box.header.revision,
      scope:box.header.key,version:box.header.version,assigned:Set(),k:Set(),l:Set(),tries:0,written:t,returnBlock:19,returnArm:2}
    val authorized=box.ok and box.receiver==seed.reader and t>=box.delivered and t>=39 and entitled(rs,b,t)
    if (not(authorized) or not(reviewers.contains(b))) seed else
      order.foldl(seed,(acc,i)=>{
        val charged={...acc,tries:acc.tries+1}
        val billed={...charged,assigned:acc.assigned.union(Set(i))}
        if (acc.tries>=ids.size()) acc else if (not(ids.contains(i)) or acc.assigned.contains(i)) charged
        else if (not(box.pairs.keys().contains(i)) or not(box.header.offerClauses.keys().contains(i))) billed else {
          val row=box.pairs.get(i)
          val h={...box.header,clauseRows:Map(row.cut.clause->row.cut),writes:Map(row.receipt.write->row.receipt)}
          if (not(paidBindings(h,i)) or k!=keepCover or l!=laterCover) billed else
            {...billed,k:if (capExcludes(k,row.cut.budget)) billed.k.union(Set(i)) else billed.k,
              l:if (capExcludes(l,row.cut.budget)) billed.l.union(Set(i)) else billed.l}
        }
      })
  }
  pure def slotOrder(b:int):List[int] =
    range(0,stripe(b).size()).foldl([],(is,j)=>is.append(b-10+8*j))
  pure def verifyStripe(rs:Roster,box:SlotDelivery,b:int,t:int,k:CapCover,l:CapCover):ShardSeal =
    checkDeliveries(rs,box,b,t,k,l,slotOrder(b))
  pure def receiptMailbox(rs:Roster,box:RoutedInbox,t:int):int -> ShardSeal =
    reviewers.mapBy(b=>verifyStripe(rs,dispatchStripe(rs,box,b,39),b,t,keepCover,laterCover))
  type ReductionDesk = {reader:int,opened:int,spendThrough:int,returnThrough:int,held:int}
  pure val finalDesk = {reader:originalCampaign(19,2).id,opened:39,spendThrough:40,returnThrough:40,held:50}
  type ShardMerge = {seen:Set[int],k:Set[int],l:Set[int],fee:int}
  pure val emptyMerge = {seen:Set(),k:Set(),l:Set(),fee:2}
  // A delivery is an ID in the authenticated return mailbox, never a supplied
  // count. Every admitted return attempt spends six, including a replay or miss.
  pure def mergeLayout(m:ShardMerge,mail:int -> ShardSeal,rs:Roster,b:int,t:int,desk:ReductionDesk,layout:ReviewLayout):ShardMerge = {
    if (t!=40 or desk.reader!=originalCampaign(19,2).id or t<desk.opened or t>desk.spendThrough or
        t>desk.returnThrough or m.fee+6>desk.held or 836+61+desk.held>950) m else {
      val paid={...m,fee:m.fee+6}
      if (not(layout.domains.keys().contains(b)) or m.seen.contains(b) or not(mail.keys().contains(b)) or
          not(rs.keys().contains(b))) paid else {
        val x=mail.get(b)
        val ok=entitledFor(rs,b,x.written,layout.quotes.get(b)) and x.written>=39 and x.written<=t and x.returnBlock==19 and x.returnArm==2 and
          x.reader==rs.get(b).reader and x.source==originalCampaign(19,0).id and
          x.revision==1 and x.scope==study and x.version==commissionVersion and x.assigned==layout.domains.get(b) and
          x.tries==layout.domains.get(b).size() and x.k.subseteq(x.assigned) and x.l.subseteq(x.assigned)
        if (ok) {...paid,seen:m.seen.union(Set(b)),k:m.k.union(x.k),l:m.l.union(x.l)} else paid
      }
    }
  }
  pure def mergeStripe(m:ShardMerge,mail:int -> ShardSeal,rs:Roster,b:int,t:int,desk:ReductionDesk):ShardMerge =
    mergeLayout(m,mail,rs,b,t,desk,moduloLayout)
  // Return only the one b19 contribution to the existing 20-source reducer.
  // Six on every local L covers its own root seal, including a zero-credit root.
  pure def routedBooks(rs:Roster,box:RoutedInbox,mail:int -> ShardSeal,m:ShardMerge):List[PaidBook] =
    range(0,20).foldl([],(books,b)=>{
      val local=finishPaid(openPaid(b,if (b==19) box.header else paidSnapshotFor(b,_=>9),keepCover,laterCover,2))
      val extra=if (b==19) m.fee else if (not(rs.keys().contains(b))) 0 else {
        val fixed=40-bookedAt(b)
        if (b==8) fixed+3+box.fee else if (b==9) fixed+3+reviewers.size()+reviewers.fold(0,(n,r)=>n+dispatchStripe(rs,box,r,39).attempts)
        else fixed+9+8*mail.get(b).tries
      }
      books.append({...local,fees:local.fees+extra,
        k:if (b==19) m.k else Set(),l:if (b==19) m.l else Set()})
    })
  run shardLeaseTest = assert({
    val rs=advanceRoster(true)
    val no=advanceRoster(false)
    val g=rs.get(10)
    val bad=Set({...g,reader:originalCampaign(10,1).id},{...g,sourceArm:1},{...g,sourceBlock:10},
      {...g,rev:2},{...g,version:"new rules"},{...g,scope:{...study,verifier:99}},
      {...g,readThrough:39},{...g,moneyThrough:2*10+2},{...g,held:g.held-1})
    val start=enrollRoute(Map(),8,17,true,true)
    val local=openPaid(10,paidSnapshotFor(19,_=>3),keepCover,laterCover,2)
    no==Map() and not(local.opened) and rs.keys()==8.to(17) and
      enrollRoute(start,10,21,true,true)==start and enrollRoute(start,9,19,false,true)==start and
      enrollRoute(rs,10,39,true,true)==rs and enrollRoute(Map(),8,39,true,true)==Map() and
      rs.keys().forall(b=>entitled(rs,b,40) and not(entitled(rs,b,41))) and
      bad.forall(x=>not(entitled(rs.put(10,x),10,40))) and
      slots.forall(i=>reviewers.filter(b=>stripe(b).contains(i)).size()==1)
  })
  run shardScalarReplayTest = assert({
    val rs=advanceRoster(true)
    val o=scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,true,false)))
    val box=capturePanel(rs,o,39,0)
    val b=10
    val packet=dispatchStripe(rs,box,b,39)
    val one=verifyStripe(rs,packet,b,40,keepCover,laterCover)
    val mail=Map(b->one)
    val first=mergeStripe(emptyMerge,mail,rs,b,40,finalDesk)
    val dup=mergeStripe(first,mail,rs,b,40,finalDesk)
    val i=0
    val row=box.pairs.get(i)
    val corrupt={...row,receipt:{...row.receipt,argClause:0}}
    val invalid=verifyStripe(rs,{...packet,pairs:packet.pairs.put(i,corrupt)},b,40,keepCover,laterCover)
    val short=rs.put(b,{...rs.get(b),moneyThrough:39})
    val repeated=checkDeliveries(rs,packet,b,40,keepCover,laterCover,slotOrder(b).replaceAt(9,0).append(72))
    val early=verifyStripe(short,packet,b,39,keepCover,laterCover)
    box.ok and box.fee==75 and packet.attempts==10 and packet.pairs.keys()==stripe(b) and
      verifyStripe(rs,packet,11,40,keepCover,laterCover).tries==0 and
      not(dispatchStripe(rs,box,b,38).ok) and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,spendThrough:39})==emptyMerge and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,returnThrough:39})==emptyMerge and
      mergeStripe(emptyMerge,mail,rs,b,40,{...finalDesk,reader:one.reader})==emptyMerge and
      verifyStripe(rs,dispatchStripe(rs,box,b,40),b,39,keepCover,laterCover).tries==0 and
      early.tries==10 and mergeStripe(emptyMerge,Map(b->early),short,b,40,finalDesk).seen==Set(b) and
      repeated.tries==10 and repeated.assigned.size()==9 and
      mergeStripe(emptyMerge,Map(b->repeated),rs,b,40,finalDesk).seen==Set() and
      one.tries==10 and one.k.contains(i) and not(invalid.k.contains(i)) and
      invalid.tries==one.tries and invalid.l==one.l.exclude(Set(i)) and first.k==one.k and
      dup.k==first.k and dup.l==first.l and dup.fee==first.fee+6 and
      mergeStripe(first,mail,rs,11,40,finalDesk).fee==first.fee+6 and
      mergeStripe(emptyMerge,mail.put(11,one),rs,11,40,finalDesk).seen==Set() and
      mergeStripe(emptyMerge,mail,short,b,40,finalDesk).k==Set() and
      verifyStripe(rs,packet,b,38,keepCover,laterCover).tries==0 and
      verifyStripe(rs,packet,b,40,{...keepCover,paths:Set([1])},laterCover).k==Set() and
      Set(capturePanel(rs,o,38,0),capturePanel(rs,o,39,1),
        capturePanel(advanceRoster(false),o,39,0),capturePanel(rs,scalarEvent(o,"close"),39,0)).forall(x=>not(x.ok))
  })
  run shardConcentratedRepaymentTest = assert({
    val rs=advanceRoster(true)
    def campaign(border:bool,active:bool):bool = {
      val o=scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border)))
      val box=capturePanel(rs,o,39,0)
      val mail=receiptMailbox(rs,box,40)
      val order=[17,10,16,11,15,12,14,13]
      val m=order.foldl(emptyMerge,(a,b)=>mergeStripe(a,mail,rs,b,40,finalDesk))
      val bs=routedBooks(rs,box,mail,m)
      val z=closePaidArchive(bs)
      val expected=[836,836,836,836,836,836,836,836,937,943,944,942,940,930,928,926,924,922,836,947]
      val premature=mergeStripe(emptyMerge,mail,rs,10,39,finalDesk)
      val replay=[10,10,11,12,13,14,15,16,17].foldl(emptyMerge,(a,b)=>mergeStripe(a,mail,rs,b,40,finalDesk))
      z.qualified and m.seen==reviewers and m.fee==50 and z.charged==61 and premature==emptyMerge and
        box.fee==75 and bs.indices().forall(b=>{val p=bs.nth(b)
          p.baseCost+p.fees+p.held==expected.nth(b) and expected.nth(b)<=950}) and
        bs.foldl(0,(n,p)=>n+950+946+p.baseCost+p.fees+p.held)==55727 and
        rs.keys().forall(b=>836+rs.get(b).held==expected.nth(b)) and
        m.k==slots.filter(i=>capExcludes(keepCover,denseCap(i,active,border))) and
        m.l==slots.filter(i=>capExcludes(laterCover,denseCap(i,active,border))) and
        z.k==(if (active) 61 else 0) and z.l==(if (not(active)) 0 else if (border) 60 else 61) and
        (8000*220>1000*(1820-(if (z.k<z.l) z.k else z.l)))==(active and not(border)) and
        replay.fee==50 and replay.seen==reviewers.exclude(Set(17)) and
        replay.k==m.k.exclude(stripe(17)) and replay.l==m.l.exclude(stripe(17)) and
        (not(active) or border or (replay.k.size()==54 and replay.l.size()==54 and 1820-54-1760==6))
    }
    campaign(false,true) and campaign(true,true) and campaign(false,false)
  })

  // The preallocated address uses the future source and destination roles.
  // The authenticated scope includes the original policy, tariff and verifier.
  type ReturnAddress = {generation:int,scope:StudyKey,version:str,srcBlock:int,srcArm:int,revision:int,
    writer:int,destBlock:int,destArm:int}
  pure def returnAddr(rs:Roster,b:int):ReturnAddress = {
    val g=rs.get(b)
    {generation:1,scope:g.scope,version:g.version,srcBlock:g.sourceBlock,srcArm:g.sourceArm,
      revision:g.rev,writer:g.reader,destBlock:19,destArm:2}
  }
  type ReturnGrant = {address:ReturnAddress,through:int,extraHeld:int}
  type ReturnPacket = {addr:ReturnAddress,payload:ShardSeal,principal:int,ordinal:int,at:int}
  type ReturnBoard = {clock:int,rs:Roster,layout:ReviewLayout,grants:int -> ReturnGrant,tries:int -> int,redeliveries:int -> int,
    wire:(int,int) -> ReturnPacket,retired:Set[(int,int)],cells:int -> ReturnPacket,
    looked:Set[int],merged:ShardMerge,desk:ReductionDesk,closed:bool,complete:bool}
  pure val pullDesk = {...finalDesk,held:53}
  pure def newReturnBoard(rs:Roster,desk:ReductionDesk):ReturnBoard =
    {clock:0,rs:rs,layout:moduloLayout,grants:Map(),tries:Map(),redeliveries:Map(),wire:Map(),retired:Set(),cells:Map(),
      looked:Set(),merged:emptyMerge,desk:desk,closed:false,complete:false}
  pure def boardAddress(s:ReturnBoard,b:int):ReturnAddress =
    {...returnAddr(s.rs,b),generation:s.layout.generation}
  pure def reserveReturn(s:ReturnBoard,b:int,t:int,retries:int,localOpen:bool):ReturnBoard = {
    val hold=3+3*retries
    if (not(s.layout.domains.keys().contains(b)) or s.grants.keys().contains(b) or not(localOpen) or t<s.clock or
        t!=bookedAt(b) or retries<0 or not(entitledFor(s.rs,b,t,s.layout.quotes.get(b)))) s else {
      val g=s.rs.get(b)
      if (836+g.held+hold>950) s else
        {...s,clock:t,grants:s.grants.put(b,{address:boardAddress(s,b),through:40,extraHeld:hold}),
          tries:s.tries.put(b,0),redeliveries:s.redeliveries.put(b,0)}
    }
  }
  pure def reservedBoard(rs:Roster,desk:ReductionDesk):ReturnBoard =
    range(10,18).foldl(newReturnBoard(rs,desk),(s,b)=>reserveReturn(s,b,bookedAt(b),1,true))
  pure def putExtra(tries:int):int = if (tries==0) 2 else 3+3*(tries-1)
  // Each physical send that can reach the slot consumes one prepaid attempt,
  // including a lost request, replay or conflict. No debit on receipt after expiry.
  pure def sendReturn(s:ReturnBoard,mail:int -> ShardSeal,b:int,addr:ReturnAddress,t:int):ReturnBoard = {
    if (s.closed or t<s.clock or not(s.grants.keys().contains(b)) or
        not(entitledFor(s.rs,b,t,s.layout.quotes.get(b)))) s else {
      val n=s.tries.get(b)+1
      if (n==1 and not(mail.keys().contains(b))) s else {
        // Reuse the already sealed local object even if a later mailbox view changes.
        val x=if (n==1) mail.get(b) else s.wire.get((b,1)).payload
        val g=s.grants.get(b)
        if (t<39 or x.written>t or t>g.through or putExtra(n)+2*s.redeliveries.get(b)>g.extraHeld) s else
          {...s,clock:t,tries:s.tries.put(b,n),wire:s.wire.put((b,n),
            {addr:addr,payload:x,principal:s.rs.get(b).reader,ordinal:n,at:t})}
      }
    }
  }
  pure def installReturn(s:ReturnBoard,id:(int,int),target:int,t:int):ReturnBoard = {
    val msg=s.wire.get(id)
    if (s.closed or not(s.grants.keys().contains(target))) s else {
      val g=s.grants.get(target)
      if (msg.at>t or t>g.through or id._1!=target or msg.principal!=g.address.writer or
          msg.addr!=g.address or msg.payload.reader!=g.address.writer or
          s.cells.keys().contains(target)) s else {...s,cells:s.cells.put(target,msg)}
    }
  }
  // The original prepaid network attempt has one disposition. A second
  // physical arrival of those same bytes goes through redeliverReturn.
  pure def settleReturn(s:ReturnBoard,id:(int,int),target:int,t:int,delivered:bool):ReturnBoard = {
    if (t<s.clock or s.retired.contains(id) or not(s.wire.keys().contains(id))) s else {
      val paid={...s,clock:t,retired:s.retired.union(Set(id))}
      if (delivered) installReturn(paid,id,target,t) else paid
    }
  }
  pure def redeliverReturn(s:ReturnBoard,id:(int,int),target:int,t:int):ReturnBoard = {
    val b=id._1
    if (s.closed or t<s.clock or not(s.wire.keys().contains(id))) s else {
      val g=s.grants.get(b)
      val n=s.redeliveries.get(b)+1
      if (t>g.through or not(entitledFor(s.rs,b,t,s.layout.quotes.get(b))) or putExtra(s.tries.get(b))+2*n>g.extraHeld) s else
        installReturn({...s,clock:t,redeliveries:s.redeliveries.put(b,n)},id,target,t)
    }
  }
  pure def liveDesk(s:ReturnBoard,t:int):bool =
    not(s.closed) and t>=s.clock and t==40 and s.desk.opened<=t and t<=s.desk.spendThrough and
      t<=s.desk.returnThrough and s.desk.reader==originalCampaign(19,2).id and 897+s.desk.held<=950
  // Reserve the full possible lookup before observing the cell and leave one
  // unit for the final comparison. No free readiness oracle or empty sweep.
  pure def pullReturn(s:ReturnBoard,b:int,t:int):ReturnBoard = {
    val m=s.merged
    if (not(liveDesk(s,t)) or not(s.layout.domains.keys().contains(b))) s else if (m.seen.contains(b)) {
      if (m.fee+1+1>s.desk.held) s else {...s,clock:t,merged:{...m,fee:m.fee+1}}
    } else {
      val retry=if (s.looked.contains(b)) 1 else 0
      if (m.fee+retry+6+1>s.desk.held) s else {
        val started={...m,fee:m.fee+retry}
        val addressed=s.grants.keys().contains(b) and s.grants.get(b).through>=t and
          s.grants.get(b).address==boardAddress(s,b)
        val result=if (not(addressed) or not(s.cells.keys().contains(b))) {...started,fee:started.fee+1}
          else mergeLayout(started,Map(b->s.cells.get(b).payload),s.rs,b,t,{...s.desk,held:s.desk.held-1},s.layout)
        {...s,clock:t,looked:s.looked.union(Set(b)),merged:result}
      }
    }
  }
  pure def closeReturns(s:ReturnBoard,t:int):ReturnBoard =
    if (not(liveDesk(s,t)) or s.merged.fee+1>s.desk.held) s else
      {...s,clock:t,closed:true,complete:s.layout.domains.keys().size()>0 and s.merged.seen==s.layout.domains.keys(),merged:{...s.merged,fee:s.merged.fee+1}}
  pure def slotInvoices(s:ReturnBoard,box:RoutedInbox,mail:int -> ShardSeal):List[PaidBook] = {
    val bs=routedBooks(s.rs,box,mail,s.merged)
    bs.indices().fold(bs,(acc,b)=>if (not(s.grants.keys().contains(b))) acc else {
      val ledger=bs.nth(b)
      acc.replaceAt(b,{...ledger,fees:ledger.fees+putExtra(s.tries.get(b))+2*s.redeliveries.get(b)})
    })
  }
  pure def pushAll(s:ReturnBoard,mail:int -> ShardSeal):ReturnBoard =
    range(10,18).foldl(s,(x,b)=>sendReturn(x,mail,b,returnAddr(x.rs,b),39))
  pure def landAll(s:ReturnBoard,order:List[int]):ReturnBoard =
    order.foldl(s,(x,b)=>settleReturn(x,(b,1),b,40,true))
  pure def pullAll(s:ReturnBoard,order:List[int]):ReturnBoard = order.foldl(s,(x,b)=>pullReturn(x,b,40))
  run returnSlotAuthorityTest = assert({
    val rs=advanceRoster(true)
    val fresh=newReturnBoard(rs,pullDesk)
    val s=reservedBoard(rs,pullDesk)
    val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,_=>3)),39,0)
    val mail=receiptMailbox(rs,box,39)
    val b=10
    val addr=returnAddr(rs,b)
    val wrong=Set({...addr,generation:2},{...addr,revision:2},{...addr,destArm:1},
      {...addr,scope:{...study,verifier:99}},returnAddr(rs,11))
    val sent=sendReturn(s,mail,b,addr,39)
    val failed=settleReturn(sent,(b,1),b,39,false)
    val twice=sendReturn(failed,Map(),b,addr,40)
    val good=settleReturn(twice,(b,2),b,40,true)
    val copyFirst=redeliverReturn(sent,(b,1),b,39)
    val originalSecond=settleReturn(copyFirst,(b,1),b,40,true)
    val origFirst=settleReturn(sent,(b,1),b,39,true)
    val copySecond=redeliverReturn(origFirst,(b,1),b,40)
    val changed=sendReturn(settleReturn(sent,(b,1),b,39,true),mail.put(b,{...mail.get(b),k:Set()}),b,addr,40)
    originalSecond.cells==copySecond.cells and originalSecond.cells==origFirst.cells and
      originalSecond.redeliveries.get(b)==1 and copySecond.redeliveries.get(b)==1 and
      944+putExtra(originalSecond.tries.get(b))+2*originalSecond.redeliveries.get(b)==949 and
      redeliverReturn(copySecond,(b,1),b,40)==copySecond and sendReturn(copySecond,mail,b,addr,40)==copySecond and
      s.grants.keys()==reviewers and s.grants.keys().forall(w=>836+rs.get(w).held+s.grants.get(w).extraHeld<=950) and
      reserveReturn(fresh,10,21,2,true)==fresh and reserveReturn(fresh,10,39,0,true)==fresh and
      reserveReturn(fresh,10,21,0,false)==fresh and reservedBoard(advanceRoster(false),pullDesk).grants==Map() and
      wrong.forall(a=>settleReturn(sendReturn(s,mail,b,a,39),(b,1),b,40,true).cells==Map()) and
      settleReturn(sent,(b,1),11,40,true).cells==Map() and failed.cells==Map() and
      settleReturn(sent,(b,1),b,41,true).cells==Map() and good.cells.get(b).payload==mail.get(b) and
      putExtra(good.tries.get(b))==6 and sendReturn(good,mail,b,addr,40)==good and
      changed.wire.get((b,2)).payload==mail.get(b) and settleReturn(changed,(b,2),b,40,true).cells==changed.cells and
      pullReturn({...good,desk:{...pullDesk,reader:addr.writer}},b,40).merged.seen==Set() and
      pullReturn({...good,desk:{...pullDesk,returnThrough:39}},b,40).merged.seen==Set()
  })
  run returnSlotDeliveryTest = assert({
    val rs=advanceRoster(true)
    val order=[16,13,10,14,12,11,15,17]
    def trace(border:bool,active:bool):bool = {
      val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border))),39,0)
      val mail=receiptMailbox(rs,box,39)
      val sent=pushAll(reservedBoard(rs,pullDesk),mail)
      // L10's identical second packet wins the race; both physical attempts are charged.
      val repeated=sendReturn(sent,mail,10,returnAddr(rs,10),39)
      val reverse=settleReturn(repeated,(10,2),10,39,true)
      val firstSeven=landAll(reverse,[14,13,10,11,15,12,16])
      val before=pullAll(firstSeven,order)
      val arrived=settleReturn(before,(17,1),17,40,true)
      val full=closeReturns(pullReturn(arrived,17,40),40)
      val clean=closeReturns(pullAll(landAll(sent,order),order),40)
      val books=slotInvoices(full,box,mail)
      val z=closePaidArchive(books)
      val cleanBooks=slotInvoices(clean,box,mail)
      def bill(book:PaidBook):int = book.baseCost+book.held+book.fees
      clean.complete and clean.merged.seen==reviewers and bill(cleanBooks.nth(19))==948 and
        cleanBooks.foldl(0,(n,p)=>n+950+946+bill(p))==55752 and
        before.merged.seen==reviewers.exclude(Set(17)) and before.looked==reviewers and
        full.closed and full.complete and full.cells.get(10).ordinal==2 and full.retired.size()==9 and
        full.merged.k==clean.merged.k and full.merged.l==clean.merged.l and z.qualified and
        books.indices().forall(b=>bill(books.nth(b))<=950) and bill(books.nth(19))==950 and
        bill(books.nth(10))==950 and books.foldl(0,(n,p)=>n+950+946+bill(p))==55757 and
        z.k==(if (active) 61 else 0) and z.l==(if (not(active)) 0 else if (border) 60 else 61) and
        (8000*220>1000*(1820-(if (z.k<z.l) z.k else z.l)))==(active and not(border))
    }
    trace(false,true) and trace(true,true) and trace(false,false)
  })
  run returnSlotDeadlineTest = assert({
    val rs=advanceRoster(true)
    val box=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,true,false))),39,0)
    val mail=receiptMailbox(rs,box,39)
    val members=range(10,18)
    val sent=pushAll(reservedBoard(rs,pullDesk),mail)
    val seven=landAll(sent,range(10,17))
    val once=pullAll(seven,members)
    val twice=pullReturn(once,17,40)
    val arrived=settleReturn(twice,(17,1),17,40,true)
    val refused=pullReturn(arrived,17,40)
    val cut=closeReturns(refused,40)
    val late=settleReturn(closeReturns(once,40),(17,1),17,41,true)
    val hadAll=landAll(sent,members)
    val readAll=pullAll(hadAll,members)
    val duplicate=pullReturn(readAll,10,40)
    val oldDesk={...hadAll,desk:finalDesk}
    val incomplete={...hadAll,cells:hadAll.cells.put(17,{...hadAll.cells.get(17),payload:{...mail.get(17),assigned:Set()}})}
    val rejected=closeReturns(pullAll(incomplete,members),40)
    // The original immutable caps on L17's nine offers may also all be 9.
    // Every address and response observed by the seven-stripe reader agrees.
    val otherBox=capturePanel(rs,scalarOwner(19,paidSnapshotFor(19,i=>
      if (stripe(17).contains(i)) 9 else denseCap(i,true,false))),39,0)
    val otherMail=receiptMailbox(rs,otherBox,39)
    val otherSent=pushAll(reservedBoard(rs,pullDesk),otherMail)
    val otherPrefix=pullAll(landAll(otherSent,range(10,17)),members)
    val otherFinal=closeReturns(pullAll(landAll(otherSent,members),members),40)
    otherPrefix.merged==once.merged and otherPrefix.cells==once.cells and
      otherFinal.complete and otherFinal.merged.k.size()==54 and otherFinal.merged.l.size()==54 and
      readAll.merged.k.size()==61 and readAll.merged.l.size()==61 and
    refused==arrived and cut.closed and not(cut.complete) and cut.cells.keys()==reviewers and
      cut.merged.k.size()==54 and cut.merged.l.size()==54 and 897+cut.merged.fee==945 and
      late.closed and not(late.complete) and 897+late.merged.fee==943 and late.cells.keys()==reviewers.exclude(Set(17)) and
      late.merged.k==cut.merged.k and late.merged.l==cut.merged.l and pullReturn(late,17,41)==late and
      closeReturns(cut,40)==cut and duplicate.merged.k==readAll.merged.k and
      duplicate.merged.fee==readAll.merged.fee+1 and closeReturns(duplicate,40).complete and
      not(closeReturns(pullAll(oldDesk,members),40).complete) and not(rejected.complete) and
      rejected.merged.seen==reviewers.exclude(Set(17)) and 1766-1760==6
  })

  // The consumer asks only for the worst of the two original debt ceilings.
  // Use one failure set only when the more restrictive credit implies the other.
  pure def guardFloor(p:CapCover):int = {
    val peaks=p.paths.map(path=>path.foldl(0,(n,x)=>if (n>x) n else x))
    peaks.fold(-1,(n,x)=>if (n<0 or x<n) x else n)
  }
  pure def boundCover(p:CapCover):bool = p.key==study and p.version==commissionVersion and
    p.complete and p.stableInput and p.paths.size()>0 and
    p.paths.forall(path=>path.indices().forall(i=>path.nth(i)>=0))
  pure def mayProject(k:CapCover,l:CapCover,consumer:str,dk:int,dl:int):bool =
    boundCover(k) and boundCover(l) and k.arm=="keep" and l.arm=="later" and
    consumer=="worst-loss" and dk==dl and guardFloor(l)<=guardFloor(k)
  // Consecutive slots in each run let the dispatcher walk a checked descriptor
  // once and send once per attempted input. The descriptor has its own fee.
  pure def rangeLayout(first:int,widths:List[int],gen:int):ReviewLayout = {
    val domains=widths.indices().map(j=>first+j).mapBy(b=>{
      val start=range(0,b-first).foldl(0,(n,j)=>n+widths.nth(j))
      start.to(start+widths.nth(b-first)-1)
    })
    {domains:domains,generation:gen,quotes:domains.keys().mapBy(b=>40-bookedAt(b)+9+6*domains.get(b).size())}
  }
  pure val sixLayout=rangeLayout(12,[12,12,12,13,13,13],2)
  pure val fiveLayout=rangeLayout(14,[14,15,15,15,16],3)
  pure def layoutOK(layout:ReviewLayout,l18:bool):bool = {
    val bs=layout.domains.keys()
    bs.size()>0 and bs==layout.quotes.keys() and
      bs.forall(b=>10<=b and b<=(if (l18) 18 else 17) and layout.domains.get(b).size()>0 and
        layout.domains.get(b).subseteq(slots) and layout.quotes.get(b)==40-bookedAt(b)+9+6*layout.domains.get(b).size() and
        836+layout.quotes.get(b)+6<=950) and
      bs.fold(0,(n,b)=>n+layout.domains.get(b).size())==75 and
      slots.forall(i=>bs.filter(b=>layout.domains.get(b).contains(i)).size()==1) and
      935+2*bs.size()+1<=950 and 900+6*bs.size()<=950
  }
  type DecisionPlan = {layout:ReviewLayout,rs:Roster,k:CapCover,l:CapCover,cut:int,ok:bool}
  pure def decisionPlan(layout:ReviewLayout,l18:bool,right:bool,k:CapCover,l:CapCover,consumer:str):DecisionPlan = {
    val owners=layout.domains.keys()
    val ready=right and (layout==fiveLayout or layout==sixLayout) and k==keepCover and l==laterCover and mayProject(k,l,consumer,1820,1820) and layoutOK(layout,l18)
    val inbox=enrollRoute(Map(),8,17,true,ready)
    val dispatch=enrollRoute(inbox,9,19,true,ready)
    val rs=if (not(ready)) Map() else {
      val hubs=dispatch.put(8,{...dispatch.get(8),held:947-836}).put(9,{...dispatch.get(9),held:935+2*owners.size()+1-836})
      range(10,19).foldl(hubs,(r,b)=>if (owners.contains(b) and entitled(hubs,9,bookedAt(b)))
        r.put(b,{...leaseFor(b),held:layout.quotes.get(b)}) else r)
    }
    {layout:layout,rs:rs,k:k,l:l,cut:if (ready) guardFloor(l) else 0,ok:ready}
  }
  pure def decisionBoard(p:DecisionPlan):ReturnBoard = {
    val base={...newReturnBoard(p.rs,pullDesk),layout:p.layout}
    if (not(p.ok)) base else range(10,19).foldl(base,(s,b)=>if (p.layout.domains.keys().contains(b))
      reserveReturn(s,b,bookedAt(b),1,true) else s)
  }
  type DecisionDelivery = {generation:int,packet:SlotDelivery}
  pure def decisionDispatch(p:DecisionPlan,box:RoutedInbox,b:int):DecisionDelivery = {
    val group=p.layout.domains.get(b)
    val live=p.ok and box.ok and entitled(p.rs,8,39) and entitled(p.rs,9,39) and
      entitledFor(p.rs,b,39,p.layout.quotes.get(b))
    val present=if (live) group.intersect(box.pairs.keys()) else Set()
    {generation:p.layout.generation,packet:{ok:live,receiver:originalCampaign(b,2).id,delivered:39,header:box.header,
      pairs:present.mapBy(i=>box.pairs.get(i)),attempts:if (live) group.size() else 0}}
  }
  // One bitset is built. The two lower-bound fields of the archive view below
  // both refer to that same result; neither claims an exact keep count.
  pure def decisionSeal(p:DecisionPlan,delivery:DecisionDelivery,b:int):ShardSeal = {
    val box=delivery.packet
    val group=p.layout.domains.get(b)
    val live=p.ok and box.ok and delivery.generation==p.layout.generation and box.delivered<=39 and
      box.receiver==originalCampaign(b,2).id and entitledFor(p.rs,b,39,p.layout.quotes.get(b)) and
      box.header.key==study and box.header.version==commissionVersion
    val acc=if (not(live)) {attempts:0,hits:Set()} else group.fold({attempts:0,hits:Set()},(a,i)=>{
      val paid={...a,attempts:a.attempts+1}
      if (not(box.pairs.keys().contains(i)) or not(box.header.offerClauses.keys().contains(i))) paid else {
        val pair=box.pairs.get(i)
        val h={...box.header,clauseRows:Map(pair.cut.clause->pair.cut),writes:Map(pair.receipt.write->pair.receipt)}
        if (paidBindings(h,i) and pair.cut.budget<p.cut) {...paid,hits:a.hits.union(Set(i))} else paid
      }
    })
    {reader:originalCampaign(b,2).id,source:box.header.source,revision:box.header.revision,scope:box.header.key,
      version:box.header.version,assigned:if (live) group else Set(),k:acc.hits,l:acc.hits,tries:acc.attempts,
      written:39,returnBlock:19,returnArm:2}
  }
  pure def decisionBooks(p:DecisionPlan,box:RoutedInbox,mail:int -> ShardSeal,s:ReturnBoard):List[PaidBook] =
    range(0,20).foldl([],(books,b)=>{
      val local=finishPaid(openPaid(b,if (b==19) box.header else paidSnapshotFor(b,_=>9),keepCover,laterCover,2))
      val r=p.layout.domains.keys().size()
      val extra=if (b==19) s.merged.fee else if (b==8) 3+23+box.fee+10
        else if (b==9) 3+21+2*r+1+slots.size()
        else if (s.grants.keys().contains(b)) 9+40-bookedAt(b)+6*mail.get(b).tries+
          putExtra(s.tries.get(b))+2*s.redeliveries.get(b) else 0
      books.append({...local,fees:local.fees+extra,k:if (b==19) s.merged.k else Set(),l:if (b==19) s.merged.l else Set()})
    })
  run decisionDominanceTest = assert({
    val covers=Set(keepCover,laterCover,{...keepCover,paths:Set([], [6])},
      {...laterCover,paths:Set([1,3],[9,2],[8])})
    val wrong={...laterCover,paths:Set([7])}
    val incomparable=Set(0,1)
    covers.forall(p=>0.to(15).forall(c=>capExcludes(p,c)==(c<guardFloor(p)))) and
      guardFloor(keepCover)==6 and guardFloor(laterCover)==5 and
      mayProject(keepCover,laterCover,"worst-loss",1820,1820) and
      not(mayProject(keepCover,laterCover,"exact-pair",1820,1820)) and
      not(mayProject(keepCover,laterCover,"worst-loss",1822,1820)) and
      not(mayProject(keepCover,wrong,"worst-loss",1820,1820)) and
      capExcludes(wrong,6) and not(capExcludes(keepCover,6)) and
      Set({...laterCover,complete:false},{...laterCover,stableInput:false},{...laterCover,key:{...study,verifier:99}},
        {...laterCover,paths:Set()}).forall(p=>not(mayProject(keepCover,p,"worst-loss",1820,1820))) and
      not(decisionPlan(fiveLayout,true,true,keepCover,{...laterCover,paths:Set([4])},"worst-loss").ok) and
      incomparable.filter(i=>i==0).size()==incomparable.filter(i=>i==1).size() and
      not(Set(0).subseteq(Set(1)))
  })
  run decisionPartitionTest = assert({
    def cap(b:int):int = (950-836-9-(40-bookedAt(b))-3-3)/6
    val choices=reviewers.powerset()
    val overlap={...fiveLayout,domains:fiveLayout.domains.put(14,fiveLayout.domains.get(14).exclude(Set(0)).union(Set(14)))}
    layoutOK(sixLayout,false) and layoutOK(fiveLayout,true) and not(layoutOK(fiveLayout,false)) and
      not(layoutOK(overlap,true)) and not(layoutOK(rangeLayout(14,[15,15,15,15,15],3),true)) and
      choices.forall(bs=>bs.size()>5 or bs.fold(0,(n,b)=>n+cap(b))<=73) and
      not(decisionPlan(fiveLayout,true,false,keepCover,laterCover,"worst-loss").ok) and
      10.to(18).forall(b=>cap(b)<=16) and 4*16<75
  })
  run decisionArchiveTest = assert({
    def exercise(layout:ReviewLayout,first:int,last:int,border:bool,active:bool):bool = {
      val p=decisionPlan(layout,last==18,true,keepCover,laterCover,"worst-loss")
      val box=capturePanel(p.rs,scalarOwner(19,paidSnapshotFor(19,i=>denseCap(i,active,border))),39,0)
      val coldK=slots.filter(i=>capExcludes(keepCover,denseCap(i,active,border)))
      val coldL=slots.filter(i=>capExcludes(laterCover,denseCap(i,active,border)))
      val bs=range(first,last+1)
      val packets=layout.domains.keys().mapBy(b=>decisionDispatch(p,box,b))
      val mail=layout.domains.keys().mapBy(b=>decisionSeal(p,packets.get(b),b))
      val booked=decisionBoard(p)
      val sent=bs.foldl(booked,(s,b)=>sendReturn(s,mail,b,boardAddress(s,b),39))
      val stale=sendReturn(booked,mail,first,returnAddr(p.rs,first),39)
      val early=landAll(sent,range(first,last))
      val before=pullAll(early,range(first,last))
      val clean=closeReturns(pullReturn(settleReturn(before,(last,1),last,40,true),last,40),40)
      val maxMiss=if (last==18) 10 else 7
      def attempt(n:int):ReturnBoard = {
        val emptyReads=range(0,n).foldl(before,(s,_)=>pullReturn(s,last,40))
        val landed=settleReturn(emptyReads,(last,1),last,40,true)
        closeReturns(pullReturn(landed,last,40),40)
      }
      val limit=attempt(maxMiss)
      val denied=attempt(maxMiss+1)
      val books=decisionBooks(p,box,mail,clean)
      val archive=closePaidArchive(books)
      def bill(b:PaidBook):int = b.baseCost+b.fees+b.held
      val original=(if (coldK.size()<coldL.size()) coldK.size() else coldL.size())
      val keyed=box.pairs.get(0)
      val bad={...keyed,receipt:{...keyed.receipt,argClause:0}}
      val invalid=decisionSeal(p,decisionDispatch(p,{...box,pairs:box.pairs.put(0,bad)},first),first)
      val wrongRecipient=decisionSeal(p,packets.get(first),last)
      val obsolete=decisionSeal(p,{...packets.get(first),generation:1},first)
      p.ok and box.ok and booked.grants.keys()==layout.domains.keys() and wrongRecipient.tries==0 and obsolete.tries==0 and
        layout.domains.keys().forall(b=>packets.get(b).packet.pairs.keys()==layout.domains.get(b)) and
        settleReturn(stale,(first,1),first,40,true).cells==Map() and invalid.tries==mail.get(first).tries and
        invalid.l==mail.get(first).l.exclude(Set(0)) and coldL.subseteq(coldK) and
        clean.complete and limit.complete and limit.merged.l==clean.merged.l and
        897+limit.merged.fee==950 and not(denied.complete) and denied.merged.l==coldL.exclude(layout.domains.get(last)) and
        archive.qualified and archive.l==original and archive.k==original and clean.merged.l==coldL and
        (archive.l>=61)==(coldK.size()>=61 and coldL.size()>=61) and
        books.indices().forall(b=>bill(books.nth(b))<=950) and layout.domains.keys().forall(b=>bill(books.nth(b))+3<=950) and
        books.foldl(0,(n,b)=>n+950+946+bill(b))==(if (last==18) 55500 else 55545) and
        bill(books.nth(19))==(if (last==18) 930 else 936) and
        (not(border) or (coldK.size()==61 and coldL.size()==60 and archive.k==60)) and
        (not(active) or border or last!=18 or (archive.l==61 and denied.merged.l.size()==49))
    }
    exercise(sixLayout,12,17,false,true) and exercise(fiveLayout,14,18,false,true) and
      exercise(fiveLayout,14,18,true,true) and exercise(fiveLayout,14,18,false,false)
  })

  // Prospective original plan syntax, with no independent hidden per-slot path.
  // Both arms enter the same slot-specific world on the default clause. The
  // canonical overrides are the only other constructors in this finite model.
  type DirectFamily = {receipt:CampaignScore,scope:StudyKey,epoch:int,until:int,syntax:str,exceptions:int -> str}
  pure def familyPath(f:DirectFamily,i:int):(OfferKey,OfferPath,OfferPath) = {
    val r=f.receipt
    val k={...offerKey,id:i,root:r.id,chosen:if (r.arm==1) "keep" else "later",other:if (r.arm==1) "later" else "keep"}
    val state={...Rejoin::base,receipt:if (i<r.whole) 7 else 6}
    val src={...factualPath,arm:k.chosen,world:state}
    val alt={...src,arm:k.other}
    val op=if (f.exceptions.keys().contains(i)) f.exceptions.get(i) else "shared input"
    (k,src,if (op=="bypass") {...alt,selectB:false} else if (op=="extra cash") {...alt,cash:8} else alt)
  }
  pure def countDirectFamily(owner:DirectFamily,candidate:DirectFamily,root:int,now:int,setup:int):{ok:bool,paid:int,matches:int,upper:int} = {
    val r=owner.receipt
    val ex=owner.exceptions.keys()
    val ok=owner==candidate and owner.syntax=="shared suffix with closed overrides" and owner.scope==study and
      owner.epoch==2 and r.id==root and r.key==study and r.version==commissionVersion and r.linked and
      r.disposition=="direct" and Set(1,2).contains(r.arm) and r.whole>=0 and r.whole<=116 and
      r.serviceCost==116*(if (r.arm==1) 5 else 4) and r.at<=now and now<=owner.until and
      ex.subseteq(0.to(115)) and ex.forall(i=>Set("bypass","extra cash").contains(owner.exceptions.get(i)))
    val paid=13+setup+3*ex.size()
    if (setup<0 or r.serviceCost+5+paid>950) {ok:false,paid:0,matches:0,upper:116}
    else if (not(ok)) {ok:false,paid:paid,matches:0,upper:116} else {
      val m=ex.fold(116-ex.size(),(n,i)=>{
        val x=familyPath(owner,i)
        n+(if (classifyOffer(x._1,x._1,x._2,x._3,offerFacts)==1) 1 else 0)
      })
      {ok:true,paid:paid,matches:m,upper:116-(if (m>r.whole) m-r.whole else 0)}
    }
  }
  run decisionDirectFamilyTest = assert({
    def check(arm:int,hidden:bool):bool = {
      val r=originalCampaign(0,arm)
      val base={receipt:r,scope:study,epoch:2,until:40,syntax:"shared suffix with closed overrides",
        exceptions:Map(12->"extra cash",43->"extra cash",72->"extra cash",115->"extra cash")}
      val f=if (hidden) {...base,exceptions:base.exceptions.put(115,"bypass")} else base
      val fast=countDirectFamily(f,f,r.id,40,86)
      val alt=if (arm==1) "later" else "keep"
      val cold=range(0,116).foldl({book:openOfferIndex(r,offerManifest(false)),chosen:0,other:0},(s,i)=>{
        val x=familyPath(f,i)
        {book:inspectOffer(s.book,x._1,x._1,x._2,x._3,offerFacts),
          chosen:s.chosen+(if (coldOffer(x._2,x._1)) 1 else 0),other:s.other+(if (coldOffer(x._3,x._1)) 1 else 0)}
      })
      val omitted=countDirectFamily(f,{...f,exceptions:Map()},r.id,40,86)
      val prefixEqual=0.to(114).forall(i=>familyPath(f,i)==familyPath(base,i))
      fast.ok and fast.paid==111 and cold.book.paid==361 and cold.chosen==r.whole and
        fast.matches==cold.book.matches.size() and fast.upper==cold.other and
        fast.upper==sealedUpper({...cold.book,sealed:true},r.id,alt,2) and
        fast.upper==r.whole+(if (hidden) 1 else 0) and prefixEqual and
        not(omitted.ok) and omitted.paid==111 and omitted.upper==116 and
        not(countDirectFamily(f,f,r.id+1,40,86).ok) and not(countDirectFamily(f,f,r.id,41,86).ok) and
        not(countDirectFamily({...f,syntax:"dense rows"},{...f,syntax:"dense rows"},r.id,40,86).ok)
    }
    Set(1,2).forall(a=>check(a,false) and check(a,true)) and
      40*(361-111)==10000 and 55500-10000==45500 and 1820+1-61==1760
  })
}
