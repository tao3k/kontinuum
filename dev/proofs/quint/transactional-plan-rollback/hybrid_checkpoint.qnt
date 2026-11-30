// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module hybrid_checkpoint {
  import execution_checkpoint as E from "./execution_checkpoint"
  import structured_batch as B from "../async-metal-pipeline/structured_batch"
  import token_piece_wave as T from "../async-metal-pipeline/token_piece_wave"
  import structured_writer as W from "../async-metal-pipeline/structured_writer"

  type Image = { kv: List[int], cell: int }
  pure val emptyImage: Image = {kv:[],cell:0}
  pure def lastKV(v: Image): int = if (v.kv == []) 0 else v.kv[v.kv.length()-1]
  // The physical key reads the old cell and the last KV. The update consumes
  // a resolved driver that also depends on the new key.
  pure def keyValue(v: Image, x: int): int = lastKV(v)+v.cell+x
  pure def roll(h: int, driver: int): int = 2*h+driver
  pure def step(v: Image, x: int): Image = {
    val k = keyValue(v,x)
    {kv:v.kv.append(k),cell:roll(v.cell,k+x)}
  }
  pure def forward(xs: List[int]): Image = xs.foldl(emptyImage,(v,x)=>step(v,x))
  pure val spec = { ...E::logical, stateLaw:"append-and-update",
    ops:["keyAndDriver","updateCell","capture","verify","commit"],
    cutAfter:Set("updateCell","capture","verify","commit") }
  pure val plan = { ...E::metal, source:spec, layout:"paged-and-cell",
    regions:[["keyAndDriver","updateCell"],["capture"],["verify"],["commit"]] }
  pure val firstFlight = E::first(spec,plan)
  pure val afterFirst = E::capture(E::validate(E::finish(firstFlight,1)))
  pure val saved = E::cut(afterFirst)
  pure val stopped = E::cancel(E::submit(afterFirst,2,2))
  type Source = { branch: int, incarnation: int, cut: E::Cut, origin: E::Key }
  type Wait = { source: Source, attempt: int }
  pure val source = { branch:4,incarnation:afterFirst.gen,cut:saved,origin:E::key(plan,1) }
  type Bundle = { source:Source, kv:List[int], anchor:Image, drivers:List[int] }
  type Lease = { allocation:int, generation:int }
  type Position = { owner:int, input:int }
  type Span = { program:E::Physical, branch:int, job:E::Job, rows:List[Position],
                seeds:int -> Image, keep:Set[int], destination:Lease, base:int, pitch:int, port:int }
  type Handle = { source:Source, span:Span, reader:int, worker:List[Wait] }
  type Page = { allocation:int, generation:int, capacity:int, command:List[Span], status:str,
                words:int -> int, images:int -> Image, holders:List[Handle], nextReader:int }
  pure def freshPage(id: int, capacity: int): Page =
    {allocation:id,generation:0,capacity:capacity,command:[],status:"free",
     words:range(0,capacity).indices().mapBy(_=>63),images:Map(),holders:[],nextReader:0}
  pure def compact(d: Span): List[Position] = d.rows.select(r=>d.keep.contains(r.owner))
  type Route = MissingDemand | NoArchive | RecordDrivers
  pure def route(owners: List[int],required: Set[int],kept: Set[int],complete: bool): Route =
    if (not(complete) or owners.indices().exists(i=>required.contains(owners[i]) and not(kept.contains(owners[i]))))
      MissingDemand else if (owners.indices().exists(i=>kept.contains(owners[i]))) RecordDrivers else NoArchive
  pure val issued: Span = {program:plan,branch:4,job:firstFlight.jobs.get(1),
    rows:[{owner:5,input:3},{owner:4,input:1},{owner:4,input:2}],
    seeds:Map(4->emptyImage,5->emptyImage),keep:Set(4),destination:{allocation:7,generation:1},
    base:1,pitch:3,port:1}
  pure def reserve(p: Page, flight: E::S, d: Span): Page = {
    val own = d.rows.select(r=>r.owner==d.branch)
    if (p.status!="free" or p.holders!=[] or d.destination.allocation!=p.allocation or
        d.destination.generation!=p.generation+1 or not(E::matches(flight,d.job.key)) or
        flight.jobs.get(d.job.key.epoch)!=d.job or d.job.phase!="flight" or flight.plan!=d.program or
        own==[] or own[0].input!=d.job.token or
        route(d.rows.foldl([],(xs,r)=>xs.append(r.owner)),Set(d.branch),d.keep,true)!=RecordDrivers or
        not(d.rows.indices().forall(i=>d.seeds.keys().contains(d.rows[i].owner))) or
        d.seeds.get(d.branch).kv.length()!=d.job.source.pos or d.port!=1 or d.pitch<2 or d.base<0 or
        d.base+compact(d).length()*d.pitch>p.capacity) p else
      {...p,generation:d.destination.generation,command:[d],status:"flight",images:d.seeds}
  }
  // Preview both admissions from the same immutable state. A refusal
  // publishes neither the GPU ticket nor the destination writer.
  pure def issuePair(ctl: E::S, page: Page, d: Span): {ctl:E::S,page:Page} = {
    val proposed = E::submit(ctl,d.job.dst,d.job.token)
    val prepared = reserve(page,proposed,d)
    if (proposed.issued!=ctl.issued+1 or prepared==page) {ctl:ctl,page:page}
    else {ctl:proposed,page:prepared}
  }
  // Word 0 and word 1 encode one nonnegative driver in base four. Word 2
  // is padding in the fixture. A real entry qualifies its encoding and range.
  pure def emit(p: Page, ticket: E::Key, success: bool): Page =
    if (p.status!="flight" or p.command[0].job.key!=ticket) p else if (not(success)) p.with("status","failed") else {
      val d = p.command[0]
      val out = d.rows.foldl({states:p.images,mem:p.words,n:0},(acc,r)=>{
        val old = acc.states.get(r.owner)
        val keyWord = lastKV(old)+old.cell+r.input
        val cellInput = keyWord+r.input
        val cellOut = 2*old.cell+cellInput
        val registers = Map(1->cellInput,2->cellOut)
        val driver = registers.get(d.port)
        val record = d.keep.contains(r.owner)
        val address = d.base+acc.n*d.pitch
        {states:acc.states.set(r.owner,{kv:old.kv.append(keyWord),cell:cellOut}),
         mem:if (record) acc.mem.set(address,driver%4).set(address+1,driver/4) else acc.mem,
         n:acc.n+(if (record) 1 else 0)}
      })
      {...p,images:out.states,words:out.mem,status:"done"}
    }
  // The owner retires the FIFO head. In one transition the readable archive
  // takes a hold on this allocation. The command slot can now be reused.
  pure def finishPage(p: Page, fence: E::S, ticket: E::Key): Page =
    if (p.command==[] or not(E::matches(fence,ticket))) p else {
      val d = p.command[0]
      val j = fence.jobs.get(ticket.epoch)
      if (d.job.key!=ticket or d.program!=fence.plan or p.status!=j.phase or
          (j.phase!="done" and j.phase!="failed") or j!=d.job.with("phase",j.phase)) p else {
        val drained = E::retire(fence,ticket)
        if (drained.jobs.keys().contains(ticket.epoch)) p else {
          val held = E::capture(E::validate(drained))
          val src = {branch:d.branch,incarnation:d.job.owner,cut:E::cut(held),origin:ticket}
          val allowed = drained.wakes==fence.wakes.append(ticket.epoch) and held.live and
            held.cuts.contains(E::cut(held)) and d.keep.contains(d.branch)
          val holders = if (allowed) [{source:src,span:d,reader:p.nextReader,worker:[]}] else []
          {...p,command:[],status:"free",holders:holders,nextReader:p.nextReader+holders.length()}
        }
      }
    }
  pure def borrow(p: Page,h: Handle,w: Wait): Page =
    if (not(p.holders.indices().exists(i=>p.holders[i]==h)) or h.worker!=[] or h.source!=w.source) p else
      {...p,holders:p.holders.append({...h,reader:p.nextReader,worker:[w]}),nextReader:p.nextReader+1}
  pure def finishPair(p: Page, fence: E::S, ticket: E::Key): {ctl:E::S,page:Page} = {
    val page = finishPage(p,fence,ticket)
    if (page==p) {ctl:fence,page:p} else {
      val drained = E::retire(fence,ticket)
      val ctl = if (drained.wakes!=fence.wakes) E::capture(E::validate(drained)) else drained
      {ctl:ctl,page:page}
    }
  }
  pure def releasePage(p: Page,h: Handle): Page = p.with("holders",p.holders.select(held=>held!=h))
  pure def readDriver(p: Page, d: Span, ordinal: int): int = {
    val address = d.base+ordinal*d.pitch
    p.words.get(address)+4*p.words.get(address+1)
  }
  pure def readArchive(p: Page,h: Handle,w: Wait,count: int): List[Bundle] =
    if (not(p.holders.indices().exists(i=>p.holders[i]==h)) or h.source!=w.source or h.worker!=[w] or h.span.destination!=
        {allocation:p.allocation,generation:p.generation} or count<0) [] else {
      val rows = compact(h.span)
      val ordinals = range(0,rows.length()).select(i=>rows[i].owner==w.source.branch)
      val n = w.source.cut.frame.pos
      val kv = p.images.get(w.source.branch).kv
      if (count!=n-h.span.job.source.pos or n>kv.length() or count>ordinals.length()) [] else
        [{source:h.source,kv:kv.slice(0,n),anchor:h.span.seeds.get(w.source.branch),
          drivers:ordinals.slice(0,count).foldl([], (xs,i)=>xs.append(readDriver(p,h.span,i)))}]
    }
  pure val firstPair = issuePair(E::capture(E::start(spec,plan)),freshPage(7,7),issued)
  pure val terminal = E::signal(firstPair.ctl,issued.job.key,true)
  pure val reserved = firstPair.page
  pure val completed = emit(reserved,issued.job.key,true)
  pure val firstReturn = finishPair(completed,terminal,issued.job.key)
  pure val archived = firstReturn.page
  pure val lease = archived.holders[0]
  pure val firstWait = {source:source,attempt:1}
  pure val borrowed = borrow(archived,lease,firstWait)
  pure val data = readArchive(borrowed,borrowed.holders[1],firstWait,1).head()
  type KV = { key:Wait, vals:List[int] }
  type Cell = { key:Wait, value:int }
  pure def kvPart(w: Wait, b: Bundle): List[KV] = {
    val n = w.source.cut.frame.pos
    if (w.source!=b.source or n<0 or n>b.kv.length()) []
    else [{key:w,vals:b.kv.slice(0,n)}]
  }
  pure def cellPart(w: Wait, b: Bundle): List[Cell] = {
    val n = w.source.cut.frame.pos-b.anchor.kv.length()
    if (w.source!=b.source or n<0 or n>b.drivers.length()) []
    else [{key:w,value:b.drivers.slice(0,n).foldl(b.anchor.cell,(h,d)=>roll(h,d))}]
  }
  type Phase = Waiting | Claimed | Installed | Revoked
  type S = { ctl:E::S, wait:Wait, phase:Phase, kv:List[KV], cell:List[Cell], visible:List[Image] }
  pure val initial: S = {ctl:stopped,wait:{source:source,attempt:1},phase:Waiting,kv:[],cell:[],visible:[]}
  pure def postKV(s: S, msg: List[KV]): S =
    if (s.phase==Waiting and s.kv==[] and msg.length()==1 and msg[0].key==s.wait) s.with("kv",msg) else s
  pure def postCell(s: S, msg: List[Cell]): S =
    if (s.phase==Waiting and s.cell==[] and msg.length()==1 and msg[0].key==s.wait) s.with("cell",msg) else s
  pure def eligible(s: S): bool = not(s.ctl.live) and s.ctl.cuts.contains(s.wait.source.cut) and
    s.wait.source.cut.plan==s.ctl.plan and s.wait.source.cut.frame.frontier==s.ctl.journal
  pure def claim(s: S): S =
    if (s.phase==Waiting and eligible(s) and s.kv.length()==1 and s.cell.length()==1) s.with("phase",Claimed) else s
  // Revocation discards only this restore attempt and its private receipts.
  // An intervening owner may already have installed a different continuation.
  pure def revoke(s: S): S = if (s.phase==Waiting or s.phase==Claimed)
    {...s,phase:Revoked,kv:[],cell:[]} else s
  pure def retry(s: S): S = if (s.phase==Revoked and eligible(s))
    {...s,phase:Waiting,wait:s.wait.with("attempt",s.wait.attempt+1)} else s
  pure def land(s: S, w: Wait, entered: bool): S =
    if (s.phase!=Claimed or s.wait!=w) s else if (not(entered) or not(eligible(s))) revoke(s) else {
      val restored = E::restore(s.ctl,w.source.cut)
      if (not(restored.live)) revoke(s) else
        {...s,phase:Installed,ctl:restored,visible:[{kv:s.kv[0].vals,cell:s.cell[0].value}],kv:[],cell:[]}
    }
  pure def signalled(s: S): S = s.with("ctl",E::signal(s.ctl,E::key(plan,2),true))
  pure def retired(s: S): S = s.with("ctl",E::retire(s.ctl,E::key(plan,2)))
  pure def materialFor(w: Wait): List[Bundle] = {
    val owned = borrow(archived,lease,w)
    if (owned==archived) [] else readArchive(owned,owned.holders[1],w,w.source.cut.frame.pos-lease.span.job.source.pos)
  }
  pure def currentKV(s: S): S = materialFor(s.wait).foldl(s,(u,b)=>postKV(u,kvPart(s.wait,b)))
  pure def currentCell(s: S): S = materialFor(s.wait).foldl(s,(u,b)=>postCell(u,cellPart(s.wait,b)))
  pure def nextToken(v: Image): int = lastKV(v)+v.cell
  pure def publish(s: S): E::S = {
    if (s.phase!=Installed or s.visible.length()!=1 or s.ctl.f!=s.wait.source.cut.frame or
        s.ctl.journal!=s.wait.source.cut.frame.frontier) s.ctl else {
      val ticket = s.ctl.issued+1
      val submitted = E::submit(s.ctl,2,nextToken(s.visible[0]))
      if (submitted.issued!=ticket) s.ctl else
        E::receive(E::receive(E::commit(E::validate(E::finish(submitted,ticket)))))
    }
  }

  pure def edges(s: S): Set[S] = Set(currentKV(s),currentCell(s),claim(s),land(s,s.wait,true),signalled(s),retired(s))
  pure val reachable = 1.to(6).fold(Set(initial),(ss,_)=>ss.fold(ss,(allSeen,s)=>allSeen.union(edges(s))))
  pure val serial = forward([1])
  run hybridOrdersTest = assert(and {
    firstPair.ctl==firstFlight and firstReturn.ctl==afterFirst,
    data.source==source,completed.images.get(4)=={kv:[1,5],cell:11},data.kv==[1],data.drivers==[2],readDriver(completed,issued,1)==7,serial=={kv:[1],cell:2},
    finishPage(completed,firstFlight,issued.job.key)==completed,
    finishPage(emit(reserved,issued.job.key,false),E::signal(firstFlight,issued.job.key,false),issued.job.key).holders==[],
    finishPage(completed,terminal,E::key(plan,3))==completed,finishPage(completed,E::cancel(terminal),issued.job.key).holders==[],
    finishPage(archived,afterFirst,issued.job.key)==archived,
    initial.ctl.jobs.keys()==Set(2),initial.ctl.cuts.contains(saved),initial.ctl.pins!=Set(),
    reachable.forall(s=>edges(s).subseteq(reachable) and E::safe(s.ctl) and
      s.ctl.wakes==[1] and s.ctl.journal==[] and s.ctl.wire==[] and
      (if (s.phase==Installed) s.ctl.live and s.visible==[serial] and s.ctl.gen==1 and s.ctl.f==saved.frame
       else not(s.ctl.live) and s.visible==[] and s.ctl.gen==0) and
      (edges(s)!=Set(s) or (s.phase==Installed and s.ctl.pins==Set() and publish(s).wire==[1,nextToken(serial)]))),
    reachable.exists(s=>edges(s)==Set(s) and publish(s).wire==[1,3] and publish(s).wakes==[1,3]),
  })

  run hybridReuseTest = {
    val half = currentKV(initial)
    val claimed = claim(currentCell(half))
    val fresh = retry(revoke(claimed))
    val cellReady = currentCell(fresh)
    val both = claim(currentKV(cellReady))
    val installed = land(both,both.wait,true)
    val staleCut = data.with("source",data.source.with("branch",5))
    val otherWeights = plan.with("source",spec.with("weights",spec.weights+1))
    val foreignLoad = data.with("source",data.source.with("cut",saved.with("plan",otherWeights)))
    val denied = land(claimed,claimed.wait,false)
    val changedFrontier = claimed.with("ctl",claimed.ctl.with("journal",[99]))
    val intervening = E::restore(claimed.ctl,E::cut(E::start(spec,plan)))
    val lost = land(claimed.with("ctl",intervening),claimed.wait,true)
    assert(and {
      claim(half)==half,land(half,half.wait,true)==half,currentKV(half)==half,publish(half)==half.ctl,
      fresh.wait!=initial.wait and fresh.wait.source==initial.wait.source,
      postKV(cellReady,kvPart(initial.wait,data))==cellReady,postCell(fresh,cellPart(initial.wait,data))==fresh,
      land(both,claimed.wait,true)==both,land(installed,both.wait,true)==installed,
      denied.phase==Revoked and denied.visible==[] and land(denied,denied.wait,true)==denied,
      land(changedFrontier,claimed.wait,true).phase==Revoked,
      intervening.live and lost.ctl==intervening and lost.visible==[] and lost.phase==Revoked,
      kvPart(fresh.wait,staleCut)==[] and cellPart(fresh.wait,foreignLoad)==[],
      kvPart(fresh.wait,data.with("kv",[]))==[] and cellPart(fresh.wait,data.with("drivers",[]))==[],
      publish(installed)==installed.ctl,publish(retired(signalled(installed))).wire==[1,3],
      // A layout-only restore that shortens KV but retains the terminal cell
      // passes the stream protocol and emits the wrong next token.
      publish(retired(signalled(installed.with("visible",[{kv:serial.kv,cell:completed.images.get(4).cell}])))).wire==[1,12],
    })
  }

  pure def wireFrom(b: Bundle): List[int] = {
    val join = claim(postCell(postKV(initial,kvPart(firstWait,b)),cellPart(firstWait,b)))
    publish(retired(signalled(land(join,firstWait,true)))).wire
  }
  run hybridPackedRowsTest = {
    val allRows = issued.with("keep",Set(4,5))
    val wide = freshPage(7,10)
    val busy = reserve(wide,firstFlight,allRows)
    val gpu = emit(busy,issued.job.key,true)
    val retained = finishPage(gpu,terminal,issued.job.key)
    val reading = borrow(retained,retained.holders[0],firstWait)
    val view = readArchive(reading,reading.holders[1],firstWait,1)[0]
    assert(and {
      completed.images==gpu.images,gpu.images.get(5)==forward([3]),nextToken(gpu.images.get(5))==9,
      compact(issued).length()==2 and compact(allRows).length()==3,
      completed.words==Map(0->63,1->2,2->0,3->63,4->3,5->1,6->63),
      range(0,3).foldl([], (xs,i)=>xs.append(readDriver(gpu,allRows,i)))==[6,2,7],
      wireFrom(data)==[1,3] and wireFrom(view)==[1,3],
      // Substituting the scheduling ordinal for the frozen archive ordinal
      // produces a legal but different stream, with an otherwise current key.
      wireFrom(view.with("drivers",[readDriver(gpu,allRows,0)]))==[1,7],
      wireFrom(data.with("drivers",[readDriver(completed,issued,1)]))==[1,8],
      readArchive(reading,reading.holders[1],firstWait,2)==[],
      reserve(freshPage(7,9),firstFlight,allRows)==freshPage(7,9),
      reserve(wide,firstFlight,allRows.with("port",2))==wide,
      reserve(wide,firstFlight,allRows.with("pitch",1))==wide,
    })
  }
  type Pair = {ctl:E::S,page:Page}
  pure def reuseEdges(s: Pair, d: Span): Set[Pair] = Set(
    s.with("page",releasePage(s.page,lease)),s.with("page",releasePage(s.page,borrowed.holders[1])),
    issuePair(s.ctl,s.page,d),s.with("page",emit(s.page,d.job.key,true)),
    s.with("ctl",E::signal(s.ctl,d.job.key,true)),finishPair(s.page,s.ctl,d.job.key))
  run hybridTapeReuseTest = {
    val host = borrowed.holders[1]
    val pinned = releasePage(borrowed,lease)
    val free = releasePage(pinned,host)
    val freshCtl = retired(signalled(land(claim(currentCell(currentKV(initial))),firstWait,true))).ctl
    val replacement = E::submit(freshCtl,2,3)
    val freshJob = replacement.jobs.get(3)
    val d = {...issued,job:freshJob,destination:{allocation:7,generation:2},
      seeds:issued.seeds.set(4,serial),rows:[{owner:5,input:4},{owner:4,input:3}]}
    val other = d.with("destination",{allocation:8,generation:1})
    val separate = issuePair(freshCtl,freshPage(8,7),other).page
    val reused = issuePair(freshCtl,free,d).page
    val newGpu = emit(reused,freshJob.key,true)
    val ready = finishPage(newGpu,E::signal(replacement,freshJob.key,true),freshJob.key)
    val newRoot = ready.holders[0]
    val waitAgain = {source:newRoot.source,attempt:2}
    val cpu = borrow(ready,newRoot,waitAgain)
    val atTwo = readArchive(cpu,cpu.holders[1],waitAgain,1)[0]
    val begin = {ctl:freshCtl,page:borrowed}
    val reached = 1.to(6).fold(Set(begin),(ss,_)=>ss.fold(ss,(acc,s)=>acc.union(reuseEdges(s,d))))
    assert(and {
      freshJob.key.slot==issued.job.key.slot and freshJob.key!=issued.job.key,
      releasePage(pinned,lease)==pinned and issuePair(freshCtl,pinned,d)=={ctl:freshCtl,page:pinned},
      separate.status=="flight" and emit(separate,freshJob.key,true).images.get(5)==forward([4]),
      readArchive(pinned,host,firstWait,1)==[data],readArchive(pinned,host,firstWait.with("attempt",2),1)==[],
      reused.status=="flight" and reused.generation==2 and free.holders==[],
      emit(reused,issued.job.key,true)==reused and finishPage(reused,terminal,issued.job.key)==reused,
      readArchive(cpu,host,firstWait,1)==[] and releasePage(cpu,host)==cpu,
      atTwo.kv==[1,6] and atTwo.drivers==[9] and cellPart(waitAgain,atTwo)[0].value==13,
      reached.forall(s=>reuseEdges(s,d).subseteq(reached) and E::safe(s.ctl) and
        (if (s.page.generation==1) s.page.words==borrowed.words and s.ctl==freshCtl
         else readArchive(s.page,host,firstWait,1)==[] and releasePage(s.page,host)==s.page) and
        (reuseEdges(s,d)!=Set(s) or (s.page==ready and s.ctl.wakes==[1,3]))),
      reached.exists(s=>reuseEdges(s,d)==Set(s) and s.page==ready),
    })
  }

  // One protected structured step in an independently qualified no-archive
  // shape. Each step still needs B's normal mask, slot and cut credit.
  type Peer = { batch:B::S, page:Page }
  pure def solo(s: Peer, required: Set[int], complete: bool, token: int): Peer = {
    if (route([B::b],required,Set(),complete)!=NoArchive) s else {
      val prepared = T::prepare(s.batch,Set(B::b))
      val started = B::issuePacked(prepared,[B::b],false)
      if (started==prepared) s.with("batch",prepared) else {
        val cmd = started.fifo[started.fifo.length()-1]
        val landed = B::retire(B::returnPayload(started,(1,cmd.slot,cmd.epoch),[token]))
        s.with("batch",if (landed.rows.get(B::b).phase==B::Review) T::take(landed,B::b) else landed)
      }
    }
  }
  run hybridPinnedPeerTest = {
    val fullA = B::sealedCuts.rows.get(B::a)
    val initialPeer = {page:releasePage(borrowed,lease),batch:B::updateRow(B::prefilled,B::a,fullA)}
    val first = solo(initialPeer,Set(),true,193)
    val second = solo(first,Set(),true,2)
    val world = {batch:second.batch,writers:B::both.mapBy(id=>W::attachWith(second.batch,id,1,10+id,T::frame))}
    val wrote = T::flush(world,B::b)
    val older = B::issuePacked(T::prepare(B::prefilled,Set(B::a)),[B::a],false)
    val blocked = solo(initialPeer.with("batch",older),Set(),true,193)
    val headCmd = older.fifo[0]
    val freed = B::retire(B::returnPayload(blocked.batch,(1,headCmd.slot,headCmd.epoch),[0]))
    val peerRow = B::retire(freed).rows.get(B::b)
    assert(and {
      B::used(fullA)==1 and initialPeer.page.holders.length()==1,
      solo(initialPeer,Set(B::b),true,193)==initialPeer and solo(initialPeer,Set(),false,193)==initialPeer,
      first.batch.rows.get(B::b).pieces==1 and second.batch.nextEpoch==initialPeer.batch.nextEpoch+2,
      second.page==initialPeer.page and readArchive(second.page,borrowed.holders[1],firstWait,1)==[data],
      wrote.batch.rows.get(B::a)==fullA and wrote.batch.rows.get(B::b).sent==2,
      wrote.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      blocked.batch.fifo.length()==2 and not(blocked.batch.fifo[0].signaled) and blocked.batch.fifo[1].signaled,
      blocked.batch.rows.get(B::b).pieces==0 and peerRow.phase==B::Review and peerRow.result[0].value==193,
    })
  }

  // Fixed outstanding host replay borrows include cancelled or detached
  // workers until they return. Filter the actual batch edges by the same
  // seven worker permits. The eighth permit is reserved for control.
  pure def peerEdges(s: B::S, base: int, borrowed: int): Set[B::S] =
    B::windowEdges(s,base).filter(t => B::workers(t)+borrowed<=7)
  run hybridBackpressureTest = {
    val start = B::saturated
    val base = start.rows.get(B::b).sent
    val states = B::window(start)
    assert(and {
      B::used(start.rows.get(B::a))==1 and B::startMask(start,B::a)==start,
      states.size()==32 and B::closes(start),
      states.forall(s=>0.to(4).forall(borrowed=>
        B::workers(s)+borrowed<=7 and peerEdges(s,base,borrowed)==B::windowEdges(s,base))),
      peerEdges(start,base,4)!=Set() and peerEdges(start,base,5)==Set(),
    })
  }
}
