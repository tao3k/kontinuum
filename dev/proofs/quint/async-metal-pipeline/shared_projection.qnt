// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shared_projection {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import head_routes as H from "./head_routes"
  import gerbil_actor_wave as A from "./gerbil_actor_wave"
  import greedy_score_return as G from "./greedy_score_return"
  import decode_feedback as D from "./decode_feedback"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"
  import scratch_order as X from "./scratch_order"

  // POO resolves frozen inputs for each wait. The head can read a held
  // result or a fresh output reserved through this command's retirement.
  type Node = {id:int, operands:List[int], replayable:bool}
  type Graph = {inputs:Set[int], nodes:List[Node], output:int}
  // Compile the input frontier of each pure SSA result. The second map omits
  // opaque values while scope records every definition, including effects.
  pure def frontier(g:Graph): List[Set[int]] = {
    val initial = {valid:true,scope:g.inputs,deps:g.inputs.mapBy(i=>Set(i))}
    val end = g.nodes.foldl(initial,(s,n)=>{
      val args = n.operands.indices().map(i=>n.operands[i])
      val usable = n.replayable and args.subseteq(s.deps.keys())
      {valid:s.valid and not(s.scope.contains(n.id)) and args.subseteq(s.scope),
       scope:s.scope.union(Set(n.id)),deps:if (usable) s.deps.put(n.id,args.fold(Set(),(u,i)=>u.union(s.deps.get(i)))) else s.deps}
    })
    if (end.valid and end.deps.keys().contains(g.output)) [end.deps.get(g.output)] else []
  }
  type View = {domain:int, version:int->D::Cell, buffer:int, generation:int, offset:int, width:int, site:int, weights:int}
  type Read = {owner:R::Key, graph:Graph, view:View, inputs:int->D::Cell, leased:bool, held:bool, reserved:bool}
  type Charge = (int,int)  // pack before submit, device after FIFO availability
  type Prices = {model:R::Context,graph:Graph,pairBinary:int,singleBinary:int,rates:H::ProducerJob->Charge}
  type Board = {slotFree:int,deviceFree:int,olderRetired:int,lag:int,adopt:int}
  type DeviceOrder = OrderedCommands | IndependentCommands | UnorderedProducer
  type Kernel = {model:R::Context, graph:Graph, head:H::Entry, resident:H::Entry, single:H::Entry, residentSingle:H::Entry,
    prices:Prices, selected:Set[int], board:Board, deviceOrder:DeviceOrder, layouts:int->X::HeadABI, site:int, width:int, weightView:int, maxUnion:int}
  type Packet = {batch:B::S, command:B::Command, source:View, ids:Set[int], layout:X::HeadABI}
  pure def pinnedInputs(g:Graph,r:Read): bool = r.leased and r.graph==g and
    g.nodes.indices().forall(i=>g.nodes[i].operands.indices().forall(j=>{
      val id = g.nodes[i].operands[j]
      not(g.inputs.contains(id)) or r.inputs.keys().contains(id)})) and
    (not(g.inputs.contains(g.output)) or r.inputs.keys().contains(g.output))
  pure def fits(b:Board,now:int,due:int,e:H::Entry): bool =
    Set(now,b.slotFree,b.deviceFree,b.olderRetired,b.lag,b.adopt,e.packTicks,e.deviceTicks).forall(x=>x>=0) and
    A::maxTime(A::maxTime(A::maxTime(now,b.slotFree)+b.lag+e.packTicks,b.deviceFree)+e.deviceTicks,b.olderRetired)+b.adopt<=due
  // The fixture resolver maps the logical view directly to canonical cells.
  // Only the backend recipe supplies order. Looking at a FIFO of host
  // tickets alone cannot certify visibility between two device dispatches.
  pure def place(before:B::S,wave:B::S,v:View,recipe:DeviceOrder): B::S = {
    val covered = before.fifo.indices().forall(i=>{
      val old = before.fifo[i]
      if (old.scratch.length()!=1 or old.entry.length()!=1) false else
        old.scratch.head().ticket==G::ticket(old) and old.scratch.head().binary==old.entry.head().binary
    })
    if (wave.nextEpoch==before.nextEpoch or not(covered)) before else {
      val index = wave.fifo.length()-1
      val c = wave.fifo[index]
      // Fixture encoding: first-layer scratch write, final norm and sparse
      // head. The sole queue's serialized submit gives these commands a
      // commit index equal to their epoch. Real queues supply their own order.
      val op = {queue:1,commit:c.epoch,pass:0,call:0,resource:v.buffer,serial:recipe!=UnorderedProducer,trackedDirect:recipe==OrderedCommands}
      val norm = op.with("call",2)
      val consumer = op.with("call",3)
      val tape = [{op:op,kind:X::Store},{op:op.with("call",1),kind:X::Load},{op:norm,kind:X::Store},{op:consumer,kind:X::Load}]
      val placed = X::resolve(G::ticket(c),c.entry.head().binary,v.buffer,v.offset,v.width,tape,norm,consumer)
      val older = before.fifo.indices().map(i=>before.fifo[i].scratch.head())
      if (placed==[] or not(X::fromDispatches(placed.head(),older))) before else wave.with("fifo",wave.fifo.replaceAt(index,c.with("scratch",placed)))
    }
  }
  pure def work(k:Kernel,reads:int->Read,pair:bool): List[H::ProducerJob] = k.graph.nodes.foldl([], (jobs,n)=>
    if (not(pair)) jobs.append((n.id,H::Solo)) else {
      val ds = frontier(k.graph.with("output",n.id))
      val same = ds!=[] and ds.head().forall(i=>B::both.forall(id=>reads.get(id).inputs.keys().contains(i)) and
        reads.get(B::a).inputs.get(i)==reads.get(B::b).inputs.get(i))
      jobs.append((n.id,H::Representative)).append((n.id,if (k.selected.contains(n.id) and same) H::Borrow else H::Client))
    })
  pure def quoted(k:Kernel,e:H::Entry,jobs:List[H::ProducerJob]): List[H::Entry] = {
    val book = k.prices
    val valid = jobs.indices().forall(i=>book.rates.keys().contains(jobs[i]) and
      book.rates.get(jobs[i])._1>=0 and book.rates.get(jobs[i])._2>=0)
    if (not(valid) or book.graph!=k.graph or not(R::samePlan(book.model,k.model)) or
        book.model.order!=k.model.order or e.order!=book.model.order or
        (if (e.rows==2) book.pairBinary else book.singleBinary)!=e.binary or e.packTicks<0 or e.deviceTicks<=0) [] else
      [jobs.foldl(e,(acc,j)=>{val cost=book.rates.get(j)
        {...acc,packTicks:acc.packTicks+cost._1,deviceTicks:acc.deviceTicks+cost._2}})]
  }
  pure def commitPair(s:B::S, order:List[int], slot:int, reads:int->Read, k:Kernel, now:int, due:int,
      entry:H::Entry,jobs:List[H::ProducerJob],fresh:bool): List[Packet] = {
    if (order.length()!=2 or order.indices().map(i=>order[i])!=B::both or not(B::both.subseteq(reads.keys())) or
        not(R::samePlan(k.model,s.activePlan)) or not(k.model.checkedScores) or
        entry.kind!=H::CheckedGather or entry.rows!=2 or not(fits(k.board,now,due,entry)) or
        not(k.layouts.keys().contains(entry.binary))) [] else {
      val layout = k.layouts.get(entry.binary)
      val source = reads.get(order.head()).view
      val ok = source.site==k.site and source.width==k.width and source.width>0 and source.weights==k.weightView and
        B::both.forall(id=>{ val r=reads.get(id)
          r.owner==B::binding(s.rows.get(id),id) and r.view==source and
          (if (fresh) pinnedInputs(k.graph,r) and r.reserved and not(r.held) else r.held and not(r.reserved)) })
      // Consult this qualified entry for this proposal only. An ordinary
      // command cannot accidentally select a binary requiring shared input.
      val offered = s.with("catalog",{bound:k.model,entries:[entry]})
      val proposed = B::issueWithPlanAt(offered,order,false,slot,[],jobs)
      val wave = if (fresh) place(offered,proposed,source,k.deviceOrder) else proposed
      if (not(ok) or not(X::canShare(layout,order.length())) or layout!=X::UnionScores or wave.nextEpoch==s.nextEpoch) [] else {
        val c = wave.fifo[wave.fifo.length()-1]
        val ids = c.packed.foldl(Set(),(u,m)=>u.union(m.allowed))
        if (ids.size()>k.maxUnion) [] else [{batch:wave.with("catalog",s.catalog),command:c,source:source,ids:ids,layout:layout}]
      }
    }
  }
  pure def issueFrozen(s:B::S, order:List[int], slot:int, reads:int->Read, k:Kernel, now:int, due:int): List[Packet] =
    commitPair(s,order,slot,reads,k,now,due,k.resident,[],false)
  // New materialization also needs equality of the producer's input slice.
  // A pre-existing immutable result can go directly to issueFrozen.
  pure def issue(s:B::S, order:List[int], slot:int, reads:int->Read, k:Kernel, now:int, due:int): List[Packet] = {
    val deps = frontier(k.graph)
    val proved = deps!=[] and k.graph.output==k.site and (k.graph.inputs.contains(k.site) or k.selected.contains(k.site)) and B::both.subseteq(reads.keys()) and
      B::both.forall(id=>{ val r = reads.get(id)
        r.graph==k.graph and deps==[r.view.version.keys()] and r.view.version.keys().forall(i=>
          r.inputs.keys().contains(i) and r.inputs.get(i)==r.view.version.get(i)) })
    if (not(proved)) [] else {
      val jobs = work(k,reads,true)
      val priced = quoted(k,k.head,jobs)
      if (priced==[]) [] else commitPair(s,order,slot,reads,k,now,due,priced.head(),jobs,true)
    }
  }

  type Image = {ticket:(int,int,int), binary:int, source:View, words:int->int}
  pure def project(p:Packet,dot:(View,int)=>int): Image =
    {ticket:G::ticket(p.command),binary:p.command.entry.head().binary,source:p.source,words:p.ids.mapBy(t=>dot(p.source,t))}
  pure def returns(p:Packet, image:Image): List[List[int]] =
    if (image.ticket!=G::ticket(p.command) or image.binary!=p.command.entry.head().binary or
        image.source!=p.source or image.words.keys()!=p.ids) [] else [p.command.packed.foldl([],(out,m)=>
      out.append(G::wire(m.allowed.fold(0,(best,t)=>G::imax(best,G::leaf(m.key.ctx.domain.rows,m.allowed,t,image.words.get(t)))))))]

  // The pure prefix computes a sign from token and position. In the
  // parent-reading graph a particular frozen state reverses that sign.
  pure def fixtureDot(weights:int,position:int,pending:int,parentTerm:int,t:int): int = {
    val weight = if (t==66) (if (weights==6) G::inf+2^22 else G::inf)
      else if (t==193 or t==2) 1065353216 else 0
    val reverse = (position%2==1 and pending==66) != (parentTerm==9)
    if (reverse) (weight+G::sign)%(2*G::sign) else weight
  }
  pure def score(input:View,t:int): int = fixtureDot(input.weights,D::observed(input.version.get(0)),
    D::observed(input.version.get(1)),if (input.version.keys().contains(2)) D::observed(input.version.get(2)) else 0,t)
  pure val parentPlan = 71
  pure val tokenPlan = 72
  pure def setupParents(law:D::StateLaw,nan:bool,common:bool,plan:int): D::World = {
    val w = D::start(law,if (nan) 6 else 5)
    val base = G::boot({...w.batch.activePlan,checkedScores:true,plan:plan})
    val row = base.rows.get(B::b)
    val peer = {...row.ctx,facts:6,root:if (common) base.rows.get(B::a).ctx.root else 9}
    val ready = T::prepare(B::updateRow(base,B::b,row.with("ctx",peer)),B::both)
    val cells = w.cells.set(B::b,if (common) w.cells.get(B::a) else D::initialCell(law,9))
    {...w,batch:ready,cells:cells,saved:B::both.mapBy(id=>
      {owner:B::binding(ready.rows.get(id),id),cell:cells.get(id),pending:w.pending.get(id)})}
  }
  pure def setup(law:D::StateLaw,nan:bool): D::World = setupParents(law,nan,true,parentPlan)
  // Two anonymous producer graphs. The stateful node at port 5 remains
  // branch-owned. One graph uses frozen parent state in its pure slice.
  pure def body(usesParent:bool): Graph = {inputs:Set(0,1,2,3),output:7,nodes:[
    {id:4,operands:[1,0],replayable:true},{id:5,operands:[2,1],replayable:false},
    {id:7,operands:if (usesParent) [4,2] else [4],replayable:true}]}
  pure val graphs = Map(parentPlan->body(true),tokenPlan->body(false))
  pure def catalog(s:B::S): Kernel = {
    val g = graphs.get(s.activePlan.plan)
    val rates = tuples(Set(4,5,7),Set(H::Representative,H::Client,H::Borrow,H::Solo)).mapBy(j=>
      if (j._2==H::Borrow) (if (j._1==7) 1 else 0,0) else (0,1))
    val entry = {binary:901,kind:H::CheckedGather,order:s.activePlan.order,rows:2,cap:4,packTicks:1,deviceTicks:1}
    {model:s.activePlan,graph:g,site:7,width:1,weightView:s.activePlan.weights,maxUnion:4,head:entry,
     resident:entry.with("binary",900),single:{...entry,binary:902,kind:H::CheckedDense,rows:1},
     residentSingle:{...entry,binary:903,kind:H::CheckedDense,rows:1},
     prices:{model:s.activePlan,graph:g,pairBinary:901,singleBinary:902,rates:rates},selected:Set(4,7),
     board:{slotFree:3,deviceFree:5,olderRetired:9,lag:1,adopt:2},deviceOrder:OrderedCommands,
     layouts:Map(900->X::UnionScores,901->X::UnionScores)}
  }
  pure def bindings(w:D::World): int->Read = B::both.mapBy(id=>{
    val r = w.batch.rows.get(id)
    val inputs = Map(0->D::Scalar(r.pieces),1->D::Scalar(w.pending.get(id)),2->w.cells.get(id),3->D::Scalar(r.ctx.facts))
    val deps = frontier(catalog(w.batch).graph).head()
    {owner:B::binding(r,id),graph:catalog(w.batch).graph,inputs:inputs,leased:true,held:false,reserved:true,view:{domain:3,version:deps.mapBy(i=>inputs.get(i)),buffer:8,generation:5,
      offset:0,width:1,site:7,weights:r.ctx.weights}}
  })
  pure def heldRead(r:Read): Read = {...r,held:true,reserved:false,inputs:Map(),leased:false}
  pure def independent(w:D::World,wave:B::S,c:B::Command): D::Submission = {
    D::fromCommandWith(w,wave,c,(masks,_)=>masks.foldl([],(xs,m)=>{
      val id = m.key.row
      val parentTerm = if (m.key.ctx.plan==parentPlan) D::observed(w.cells.get(id)) else 0
      xs.append(G::serial(m.key.ctx.domain.rows,m.allowed,t=>fixtureDot(m.key.ctx.weights,m.key.step,w.pending.get(id),parentTerm,t),range(0,m.key.ctx.domain.rows)))
    }))
  }
  pure def delivered(s:B::S,c:B::Command,words:List[int]): B::S = B::retire(B::returnPayload(s,G::ticket(c),words))
  // Only B is service-protected here. Reconsider it on the same clock,
  // using its qualified single-row entry when the pair cannot issue.
  pure def protect(s:B::S,reads:int->Read,k:Kernel,now:int,due:int): B::S = {
    val slot = if (B::freeSlot(s,0)) 0 else 1
    val frozen = issueFrozen(s,[B::b,B::a],slot,reads,k,now,due)
    val pair = if (frozen!=[]) frozen else issue(s,[B::b,B::a],slot,reads,k,now,due)
    if (pair!=[]) pair.head().batch else {
      val single = if (not(reads.keys().contains(B::b))) [] else {
        val r = reads.get(B::b)
        if (r.owner!=B::binding(s.rows.get(B::b),B::b)) []
        else if (r.held and not(r.reserved) and r.view.width==k.width and r.view.site==k.site and r.view.weights==k.weightView) [k.residentSingle]
        else if (not(r.held) and r.reserved and r.view.width==k.width and r.view.site==k.site and
                 r.view.weights==k.weightView and pinnedInputs(k.graph,r)) quoted(k,k.single,work(k,reads,false)) else []
      }
      val singles = single.select(e=>e.rows==1 and fits(k.board,now,due,e))
      if (not(R::samePlan(k.model,s.activePlan)) or singles==[]) s
      else {
        val jobs = if (reads.get(B::b).held) [] else work(k,reads,false)
        val proposed = B::issueWithPlanAt(s.with("catalog",{bound:k.model,entries:singles}),[B::b],false,slot,[],jobs)
        (if (reads.get(B::b).held) proposed else place(s,proposed,reads.get(B::b).view,k.deviceOrder)).with("catalog",s.catalog)
      }
    }
  }

  run projectionFanoutTest = assert(D::fixtureLaws.forall(law=>D::orders.forall(order=>Set(false,true).forall(nan=>{
    val w = setup(law,nan)
    val reads = bindings(w)
    val p = issue(w.batch,order,0,reads,catalog(w.batch),5,15).head()
    val c = p.command
    val image = project(p,score)
    val tokens = returns(p,image).head()
    val direct = c.packed.foldl([],(xs,m)=>xs.append(G::serial(m.key.ctx.domain.rows,m.allowed,
      t=>score(reads.get(m.key.row).view,t),range(0,m.key.ctx.domain.rows))))
    if (tokens!=direct) false else {
      val shared = D::fromCommandWith(w,p.batch,c,(_,_)=>tokens)
      val baseline = B::issuePackedAt(w.batch,order,false,0)
      val done = D::finish(shared)
      val expected = D::finish(independent(w,baseline,baseline.fifo.head()))
      val i = if (order.head()==B::b) 0 else 1
      val r = D::retire(shared,G::ticket(c))
      val stale = B::emptyRow(w.batch.activePlan.with("incarnation",27))
      val changed = r.with("batch",delivered(B::updateRow(p.batch,B::a,stale),c,tokens))
      val survivor = D::adopt(D::adopt(changed,shared,shared.children,1-i),shared,shared.children,i)
      val following = G::submit(survivor.batch,[B::b])
      val nextCmd = following.fifo.head()
      val late = B::returnPayload(following,G::ticket(c),tokens)
      val step = independent(survivor,late,nextCmd)
      val sealed = D::finish(step)
      val socket = {batch:sealed.batch,writers:Map(B::b->W::attachWith(sealed.batch,B::b,1,11,T::frame))}
      and {
        p.ids==Set(0,1,66,193), c.packed.foldl(0,(n,m)=>n+m.allowed.size())==7, image.words.keys().size()==4,
        tokens[i]==193, tokens[1-i]==(if (nan) -2 else 66),
        returns(p,image.with("words",p.ids.exclude(Set(193)).mapBy(t=>score(p.source,t))))==[], done==expected,
        returns(p,image.with("source",p.source.with("generation",27)))==[],
        returns(p,image.with("ticket",G::ticket(nextCmd)))==[],
        shared.children[i].dest!=shared.children[1-i].dest,
        D::adopt(r,shared,[shared.children[1],shared.children[0]],i)==r,
        survivor.batch.rows.get(B::a)==stale, survivor.cells.get(B::a)==w.cells.get(B::a),
        survivor.pending.get(B::b)==193, survivor.cells.get(B::b)==expected.cells.get(B::b),
        late==following, nextCmd.slot==c.slot, nextCmd.epoch>c.epoch,
        T::flush(socket,B::b).writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      }
    }
  }))))

  run projectionAdmissionTest = {
    val w = setup(D::AppendHistory,false)
    val s = w.batch
    val k = catalog(s)
    val reads = bindings(w)
    val b = reads.get(B::b)
    val order = [B::b,B::a]
    pure def withB(v:View): List[Packet] = issue(s,order,0,reads.set(B::b,b.with("view",v)),k,5,15)
    val a = s.rows.get(B::a)
    val closed = B::updateRow(s,B::a,B::stopCut(a).with("attempt",a.attempt+1))
    val solo = protect(closed,reads,k,5,15)
    assert(and {
      withB(b.view).length()==1, withB(b.view.with("domain",9))==[], withB(b.view.with("generation",6))==[],
      withB(b.view.with("offset",1))==[], withB(b.view.with("weights",3))==[],
      withB(b.view.with("version",b.view.version.set(0,D::Scalar(17))))==[],
      issue(s,order,0,reads.set(B::b,b.with("leased",false)),k,5,15)==[],
      issue(s,order,0,reads.set(B::b,b.with("owner",b.owner.with("attempt",b.owner.attempt+1))),k,5,15)==[],
      issue(s,order,0,reads,k.with("model",k.model.with("weights",50)),5,15)==[],
      issue(s,order,0,reads,k.with("maxUnion",3),5,15)==[], issue(s,order,0,reads,k,6,15)==[],
      protect(s,reads,k,5,15).fifo.head().entry==[{...k.head,packTicks:2,deviceTicks:5}],
      protect(s,reads,k,6,15).fifo.head().packed.length()==1, protect(s,reads,k,10,15)==s,
      issue(closed,order,0,reads,k,5,15)==[], solo.fifo.head().packed.length()==1,
      solo.fifo.head().packed.head().allowed==Set(0,1,193),
    })
  }
  run projectionProducerSliceTest = assert(D::fixtureLaws.forall(law=>graphs.keys().forall(plan=>Set(false,true).forall(nan=>{
    val w = setupParents(law,nan,false,plan)
    val k = catalog(w.batch)
    val reads = bindings(w)
    val order = [B::b,B::a]
    val a = reads.get(B::a)
    val b = reads.get(B::b)
    val pair = issue(w.batch,order,0,reads,k,5,15)
    val opaque = {id:7,operands:[4,5],replayable:true}
    val altered = k.graph.with("nodes",[k.graph.nodes[0],k.graph.nodes[1],opaque])
    and {
      frontier(k.graph)==[if (plan==parentPlan) Set(0,1,2) else Set(0,1)],
      a.inputs.get(3)!=b.inputs.get(3), a.inputs.get(2)!=b.inputs.get(2),
      frontier(altered)==[], frontier(k.graph.with("output",5))==[],
      frontier(k.graph.with("nodes",[opaque]))==[],
      frontier(k.graph.with("nodes",k.graph.nodes.append(k.graph.nodes[0])))==[],
      issue(w.batch,order,0,reads,k.with("graph",altered),5,15)==[],
      issue(w.batch,order,0,reads.set(B::b,b.with("inputs",b.inputs.set(1,D::Scalar(66)))),k,5,15)==[],
      if (plan==parentPlan) true else {
        val released = B::both.mapBy(id=>heldRead(reads.get(id)))
        val resident = issueFrozen(w.batch,order,0,released,k,5,15)
        issue(w.batch,order,0,released,k,5,15)==[] and resident.length()==1 and resident.head().ids==pair.head().ids
      },
      if (plan==parentPlan) {
        val baseline = B::issuePackedAt(w.batch,order,false,0)
        val c = baseline.fifo.head()
        val m = c.packed.head()
        val incorrect = G::serial(m.key.ctx.domain.rows,m.allowed,t=>score(a.view,t),range(0,m.key.ctx.domain.rows))
        pair==[] and m.key.row==B::b and independent(w,baseline,c).tokens[0]==0 and incorrect==193
      } else if (pair==[]) false else {
        val p = pair.head()
        val xs = D::fromCommandWith(w,p.batch,p.command,(_,_)=>returns(p,project(p,score)).head())
        val reference = independent(w,p.batch,p.command)
        xs.children[0].cell!=xs.children[1].cell and D::finish(xs)==D::finish(reference)
      }
    }
  }))))
  run projectionProducerBudgetTest = assert(D::fixtureLaws.forall(law=>graphs.keys().forall(plan=>{
    val w = setupParents(law,false,true,plan)
    val s = w.batch
    val order = [B::b,B::a]
    val k = catalog(s)
    val reads = bindings(w)
    val held = B::both.mapBy(id=>heldRead(reads.get(id)))
    val tar = k.prices.rates
    val jobs = [(4,H::Representative),(4,H::Borrow),(5,H::Representative),(5,H::Client),(7,H::Representative),(7,H::Borrow)]
    val pair = issue(s,order,0,reads,k,5,15).head()
    val slow = k.with("prices",k.prices.with("rates",tar.set((5,H::Client),(0,2))))
    val noClient = tar.keys().exclude(Set((5,H::Client))).mapBy(j=>tar.get(j))
    val noPair = k.with("prices",k.prices.with("rates",noClient))
    val solo = protect(s,reads,slow,5,15)
    val old = place(s,B::issuePackedAt(s,[B::a],false,0),reads.get(B::a).view,k.deviceOrder)
    val busy = k.with("board",{...k.board,deviceFree:12,olderRetired:16})
    val both = protect(old,reads,busy,5,18)
    if (both.fifo.length()!=2) false else {
      val first = both.fifo[0]
      val second = both.fifo[1]
      val xa = independent(w,both,first)
      val xb = independent(w,both,second)
      val late = B::returnPayload(both,G::ticket(second),xb.tokens)
      val headDone = B::retire(B::returnPayload(late,G::ticket(first),xa.tokens))
      val wa = D::adopt(w.with("batch",headDone),xa,xa.children,0)
      val wb = D::adopt(wa.with("batch",B::retire(wa.batch)),xb,xb.children,0)
      val turn = wb.with("batch",T::prepare(wb.batch,Set(B::b)))
      val another = protect(turn.batch,bindings(turn),catalog(turn.batch),19,27)
      val done = D::finish(independent(turn,another,another.fifo.head()))
      val io = {batch:done.batch,writers:Map(B::b->W::attachWith(done.batch,B::b,1,11,T::frame))}
      and {
        pair.command.producer==jobs, pair.command.entry==[{...k.head,packTicks:2,deviceTicks:5}],
        issueFrozen(s,order,0,reads,k,5,15)==[], issueFrozen(s,order,0,held,k,5,11).length()==1,
        protect(s,held,k,5,11).fifo.head().entry==[k.resident],
        protect(s,Map(B::b->held.get(B::b)),k,5,11).fifo.head().entry==[k.residentSingle],
        issue(s,order,0,reads,slow,5,15)==[], issue(s,order,0,reads,slow,5,16).length()==1,
        issue(s,order,0,reads,k.with("selected",Set(7)),5,15)==[],
        solo.fifo.head().entry==[{...k.single,packTicks:1,deviceTicks:4}],solo.fifo.head().packed.head().key.row==B::b,
        protect(s,reads,noPair,5,15)==solo,protect(s,reads,slow,5,12)==s,
        issue(s,order,0,reads,k.with("prices",k.prices.with("pairBinary",900)),5,15)==[],
        issue(s,order,0,reads,k.with("prices",k.prices.with("graph",body(not(plan==parentPlan)))),5,15)==[],
        protect(s,reads,k.with("prices",k.prices.with("model",k.model.with("weights",99))),5,15)==s,
        protect(s,reads,k.with("prices",k.prices.with("model",k.model.with("order",99))),5,15)==s,
        protect(s,reads,k.with("board",k.board.with("olderRetired",14)),5,15)==s,
        protect(old,reads,busy,5,17)==old, first==old.fifo.head(),first.slot==0,second.slot==1,
        second.entry==solo.fifo.head().entry,second.producer==[(4,H::Solo),(5,H::Solo),(7,H::Solo)],B::retire(late)==late,wb.batch.rows.get(B::b).pieces==1,
        T::flush(io,B::b).writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      }
    }
  })))
  run projectionBackpressureTest = {
    val w = setup(D::AppendHistory,false)
    val p = issue(w.batch,[B::b,B::a],0,bindings(w),catalog(w.batch),5,15).head()
    val first = D::finish(D::fromCommandWith(w,p.batch,p.command,(_,_)=>returns(p,project(p,score)).head()))
    val pairReady = T::prepare(first.batch,B::both)
    val reads = bindings(first.with("batch",pairReady))
    val ordinary = B::issuePacked(pairReady,[B::b,B::a],false)
    val c = ordinary.fifo.head()
    val sealed = D::finish(independent(first,ordinary,c))
    val io = {batch:sealed.batch,writers:B::both.mapBy(id=>W::attachWith(sealed.batch,id,1,11+id,T::frame))}
    val blocked = W::service(io,B::a,W::Blocked)
    val openB = T::flush(blocked,B::b)
    val ready = T::prepare(openB.batch,B::both)
    val issued = protect(ready,bindings(sealed.with("batch",ready)),catalog(ready),5,15)
    if (issued.fifo.length()!=1) assert(false) else {
      val third = D::finish(independent(sealed,issued,issued.fifo.head()))
      val another = G::submit(third.batch,[B::b])
      val fourth = D::finish(independent(third,another,another.fifo.head()))
      val done = T::flush(W::nextCutWith(openB.with("batch",fourth.batch),B::b,T::frame),B::b)
      assert(and {
        // Same emitted bytes and same next mask. The model consumes
        // different pending IDs and needs two distinct projection inputs.
        c.packed[0].allowed==Set(2,3), c.packed[1].allowed==c.packed[0].allowed,
        first.batch.rows.get(B::a).staging.head().bytes==first.batch.rows.get(B::b).staging.head().bytes,
        issue(pairReady,[B::b,B::a],0,reads,catalog(pairReady),5,15)==[],
        sealed.pending.get(B::a)==3, sealed.pending.get(B::b)==2,
        B::used(ready.rows.get(B::a))==1, ready.rows.get(B::a).phase==B::NeedMask,
        ready.rows.get(B::b).phase==B::Ready, issued.fifo.head().packed.length()==1,
        issued.fifo.head().packed.head().key.row==B::b, done.batch.rows.get(B::b).sent==4,
        done.writers.get(B::a)==blocked.writers.get(B::a), done.batch.rows.get(B::a)==sealed.batch.rows.get(B::a),
        done.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,10,10],
      })
    }
  }
}
