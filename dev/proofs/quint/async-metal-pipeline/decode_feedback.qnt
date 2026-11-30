// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module decode_feedback {
  import structured_batch as B from "./structured_batch"
  import structured_fixture as F from "./structured_fixture"
  import structured_row as R from "./structured_row"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  // Two exact state laws for exercising the same service, with two loadable weights.
  type StateLaw = AppendHistory | ReplaceCell
  pure val fixtureLaws = Set(AppendHistory,ReplaceCell)
  pure def stateLawId(law: StateLaw): int = match law {
    | AppendHistory => 1
    | ReplaceCell => 2
  }
  type Cell = History(List[int]) | Scalar(int)
  pure def initialCell(law: StateLaw, seed: int): Cell = match law {
    | AppendHistory => History([seed])
    | ReplaceCell => Scalar(seed)
  }
  pure def feed(cell: Cell, weight: int, input: int): Cell = match cell {
    | History(xs) => History(xs.append(weight*input))
    | Scalar(h) => Scalar(weight*h+input)
  }
  pure def observed(cell: Cell): int = match cell {
    | History(xs) => xs.foldl(0,(acc,x) => acc+x)
    | Scalar(h) => h
  }
  pure def choice(lr: int, value: int): int =
    if (lr == 0) 193 else if ((value/4)%2 == 0) 2 else 3

  type Mark = { owner:R::Key, cell:Cell, pending:int }
  type World = { batch: B::S, cells: int -> Cell, pending: int -> int, saved: int -> Mark }
  pure def start(law: StateLaw, weight: int): World = {
    val ctx = { ...F::regular, stateLaw:stateLawId(law), weights:weight }
    val empty = B::initialize(ctx,F::baseline(ctx))
    val encoded = B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(empty,B::a),B::b),B::b),B::a)
    val batch = B::throughGpu(encoded,B::both,true)
    val cells = B::both.mapBy(id => initialCell(law,id))
    {batch:batch, cells:cells, pending:B::both.mapBy(_ => 1),
     saved:B::both.mapBy(id => {owner:B::binding(batch.rows.get(id),id),cell:cells.get(id),pending:1})}
  }
  type Destination = { origin:R::Origin, generation:int, input:int }
  type Child = { dest:Destination, cell:Cell }
  type Submission = { issued:World, table:List[Destination], children:List[Child], tokens:List[int] }
  // The coalescer can append behind a replay already in the other slot.
  // Freeze the table from the command actually appended by this submission.
  pure def fromCommandWith(w: World, wave:B::S, cmd:B::Command, selectTokens:(List[R::Mask],List[Child])=>List[int]): Submission = {
    val table = cmd.packed.foldl([], (xs,m) => xs.append({
      origin:R::sourceAt(B::commandKey(cmd),xs.length(),m.key),
      generation:1+2*cmd.epoch+xs.length(),input:w.pending.get(m.key.row)}))
    val children = table.foldl([], (xs,d) => xs.append({dest:d,
      cell:feed(w.cells.get(d.origin.key.row),d.origin.key.ctx.weights,d.input)}))
    {issued:w.with("batch",wave),table:table,children:children,tokens:selectTokens(cmd.packed,children)}
  }
  pure def feedbackHead(masks:List[R::Mask],children:List[Child]): List[int] =
    masks.foldl([], (xs,m) => {
      val want = choice(m.key.lr,observed(children[xs.length()].cell))
      xs.append(m.allowed.fold(-1,(best,t) =>
        if (t == want or best < 0 or (best != want and t < best)) t else best))
    })
  pure def fromCommand(w: World, wave:B::S, cmd:B::Command): Submission =
    fromCommandWith(w,wave,cmd,feedbackHead)
  pure def submitReadyAt(w: World, pack: List[int], slot:int): List[Submission] = {
    val wave = B::issuePackedAt(w.batch,pack,false,slot)
    if (wave.nextEpoch == w.batch.nextEpoch) [] else [fromCommand(w,wave,wave.fifo[wave.fifo.length()-1])]
  }
  pure def issue(w: World, pack: List[int]): Submission =
    submitReadyAt(w.with("batch",T::prepare(w.batch,pack.indices().map(i => pack[i]))),pack,0).head()
  pure def retire(x: Submission, notice: (int,int,int)): World =
    x.issued.with("batch",B::retire(B::returnPayload(x.issued.batch,notice,x.tokens)))
  // On malformed input keep the candidate private. Fault cleanup is an
  // independent transition. Only the owning actor can advance its frontier.
  pure def adopt(w: World, x: Submission, receipts: List[Child], i: int): World = {
    val d = x.table[i]
    val id = d.origin.key.row
    val row = w.batch.rows.get(id)
    if (x.table.length() != receipts.length() or row.origin != [d.origin] or
        B::binding(row,id) != d.origin.key or receipts[i].dest != d or d.input != w.pending.get(id)) w
    else {
      val reviewed = T::take(w.batch,id)
      val adoptedRow = reviewed.rows.get(id)
      if (adoptedRow.pieces != row.pieces+1) w
      else {
        val branch = adoptedRow.with("ctx",adoptedRow.ctx.with("root",d.generation))
        val token = row.result.head().value
        val saved = {owner:B::binding(branch,id),cell:receipts[i].cell,pending:token}
        {batch:B::updateRow(reviewed,id,branch),cells:w.cells.set(id,saved.cell),pending:w.pending.set(id,token),
         saved:if (branch.committed > row.committed) w.saved.set(id,saved) else w.saved}
      }
    }
  }
  pure def finish(x: Submission): World = {
    val w = retire(x,x.table.head().origin.ticket)
    x.table.foldl((w,x.table.length()),(s,_) => (adopt(s._1,x,x.children,s._2-1),s._2-1))._1
  }
  // The original reviewer must first authorize a retry. Restoring the actor's
  // sealed state also restores the predecessor operand and its versioned root.
  pure def beginRestore(w: World,id: int): World = {
    val before = w.batch.rows.get(id)
    val result = B::reject(w.batch,id)
    val row = result.rows.get(id)
    val m = w.saved.get(id)
    if (row.attempt != before.attempt+1 or m.owner.row != id or m.owner.step != row.pieces or
        m.owner.lr != row.cursor or m.owner.ctx.incarnation != row.ctx.incarnation or
        not(R::samePlan(m.owner.ctx,row.ctx))) w
    else w.with("batch",B::updateRow(result,id,row.with("phase",B::Recovering)))
  }
  pure def installRestore(w: World,id: int,wait: R::Key,material: Mark): World = {
    val row = w.batch.rows.get(id)
    // Mark equality is the abstract retained/rebuilt image qualification.
    if (row.phase != B::Recovering or wait != B::binding(row,id) or w.saved.get(id) != material) w
    else { ...w, batch:B::updateRow(w.batch,id,{ ...row,phase:B::NeedMask,ctx:row.ctx.with("root",material.owner.ctx.root) }),
           cells:w.cells.set(id,material.cell),pending:w.pending.set(id,material.pending) }
  }
  pure val orders = Set([B::a,B::b],[B::b,B::a])

  // The close notification names a connection and incarnation. This witness
  // starts with the actor at a seal and no GPU row outstanding on that branch.
  pure def closeAtSeal(s: W::World,id: int,life: int,connection: int): W::World = {
    val key = s.writers.get(id).key
    val row = s.batch.rows.get(id)
    if (key.branch != id or key.incarnation != life or key.connection != connection or row.ctx.incarnation != life
        or row.phase != B::NeedMask or row.pieces != row.committed) s
    else W::cancel(s,id).with("batch",B::updateRow(s.batch,id,B::stopCut(row).with("attempt",row.attempt+1)))
  }

  run feedbackLoadsTest = {
    assert(fixtureLaws.forall(law => Set(2,3).forall(weight => orders.forall(first => orders.forall(second => {
      val w = finish(issue(finish(issue(start(law,weight),first)),second))
      val attached = {batch:w.batch,writers:B::both.mapBy(id => W::attachWith(w.batch,id,1,10+id,T::frame))}
      val written = T::flush(T::flush(attached,B::a),B::b)
      B::both.forall(id => {
        // Serial reference unrolled from the prompt operand 1 and the returned ID 193.
        val source = match law {
          | AppendHistory => History([id,weight,193*weight])
          | ReplaceCell => Scalar(weight*(weight*id+1)+193)
        }
        val token = choice(2,observed(source))
        val frame = [100,97,116,97,58,32,91,49,50].concat(if (token == 3) [93] else []).concat([10,10])
        w.cells.get(id) == source and w.pending.get(id) == token and
          w.batch.rows.get(id).outbox.foldl([], (xs,p) => xs.append(p.value)) == [193,token] and
          written.writers.get(id).accepted == frame and written.batch.rows.get(id).sent == 2
      })
    })))))
  }

  // The cursor is private to this recovery. Each count records a successful
  // transfer of original selected IDs. Zero records a deferred grant.
  type ReplayCursor = { cell:Cell, pending:int, remaining:List[int] }
  pure def consume(c:ReplayCursor, weight:int, count:int): ReplayCursor = {
    val n = if (count < c.remaining.length()) count else c.remaining.length()
    val out = c.remaining.slice(0,n).foldl((c.cell,c.pending),
      (p,id) => (feed(p._1,weight,p._2),id))
    {cell:out._1,pending:out._2,remaining:c.remaining.slice(n,c.remaining.length())}
  }
  run feedbackReplayAcrossLoadsTest = {
    assert(fixtureLaws.forall(law => Set(2,3).forall(weight => {
      val s = start(law,weight)
      val w = finish(issue(finish(issue(s,[B::a,B::b])),[B::b,B::a]))
      B::both.forall(id => {
        val saved = w.saved.get(id)
        val ids = w.batch.rows.get(id).outbox.foldl([], (xs,p) => xs.append(p.value))
        val base = {cell:s.cells.get(id),pending:s.pending.get(id),remaining:ids}
        val first = consume(base,weight,1)
        val target = {cell:saved.cell,pending:saved.pending,remaining:[]}
        ids.length() == 2 and first.remaining == [ids[1]] and first.pending == ids[0] and
          consume(base,weight,0) == base and
          Set([2],[1,1],[0,1,0,1]).forall(grants =>
            grants.foldl(base,(c,n) => consume(c,weight,n)) == target) and
          consume(base,weight,2).cell != consume(base,weight+1,2).cell
      })
    })))
  }

  run feedbackForeignChildTest = {
    val x = issue(start(ReplaceCell,2),[B::a,B::b])
    val w = retire(x,x.table[0].origin.ticket)
    val second = issue(finish(x),[B::b,B::a])
    val retired = retire(second,second.table[0].origin.ticket)
    val row = w.batch.rows.get(B::a)
    val replaced = w.with("batch",B::updateRow(w.batch,B::a,row.with("ctx",row.ctx.with("incarnation",7))))
    val bad = x.children[0].with("dest",x.table[0].with("generation",99))
    val own = adopt(w,x,x.children,0)
    assert(and {
      x.tokens == [193,193], x.children[0].cell == Scalar(1), x.children[1].cell == Scalar(3),
      choice(2,observed(feed(x.children[0].cell,2,193))) == 2,
      choice(2,observed(feed(x.children[1].cell,2,193))) == 3,
      adopt(w,x,[x.children[1],x.children[0]],0) == w, adopt(w,x,[bad,x.children[1]],0) == w,
      adopt(w,x,[x.children[0]],0) == w, adopt(replaced,x,x.children,0) == replaced,
      own.cells.get(B::a) == Scalar(1), adopt(own,x,x.children,0) == own,
      x.table[0].origin.ticket._2 == second.table[0].origin.ticket._2,
      x.table[0].origin.ticket._3 != second.table[0].origin.ticket._3,
      retire(second,x.table[0].origin.ticket) == second.issued,
      adopt(retired,second,x.children,0) == retired, finish(second).pending.get(B::b) == 3,
    })
  }

  run feedbackRewindAndCloseTest = {
    // A holds its first sealed credit. B drains its first cut, adopts a
    // private third ID, then loses the fourth verdict and retries both steps.
    val s0 = start(ReplaceCell,6)
    val sealed = finish(issue(finish(issue(s0,[B::a,B::b])),[B::b,B::a]))
    val attached = {batch:sealed.batch,writers:B::both.mapBy(id => W::attachWith(sealed.batch,id,1,10+id,T::frame))}
    val parked = W::issue(W::service(attached,B::a,W::Count(7)),B::a)
    val ticket = W::operation(parked.writers.get(B::a))
    val available = T::flush(parked,B::b)
    val base = sealed.with("batch",available.batch)
    val third = finish(issue(base,[B::b]))
    val fourth = issue(third,[B::b])
    val current = retire(fourth,fourth.table[0].origin.ticket)
    val busy = B::startCheck(current.batch,B::b)
    val row = busy.rows.get(B::b)
    val k = row.origin.head().key
    val t = row.result.head().value
    val veto = B::deliverReview(busy,B::b,row.origin,t,[T::post(k,t)],T::spelling(k.lr,t),false)
    val recovering = beginRestore(current.with("batch",veto),B::b)
    val wait = B::binding(recovering.batch.rows.get(B::b),B::b)
    val mark = recovering.saved.get(B::b)
    val retry = installRestore(recovering,B::b,wait,mark)
    val stopped = recovering.with("batch",B::updateRow(recovering.batch,B::b,B::stopCut(recovering.batch.rows.get(B::b))))
    val again = finish(issue(finish(issue(retry,[B::b])),[B::b]))
    val out = W::nextCutWith(available.with("batch",again.batch),B::b,T::frame)
    val done = T::flush(out,B::b)
    val closing = closeAtSeal(done,B::a,1,10)
    val a = parked.writers.get(B::a)
    val remaining = a.bytes.length()-a.cursor
    val early = closeAtSeal(parked,B::a,1,10)
    val drained = W::issue(W::receipt(done,B::a,ticket,W::Count(remaining)),B::a)
    val finalOp = W::operation(drained.writers.get(B::a))
    val flushFirst = closeAtSeal(W::receipt(drained,B::a,finalOp,W::FlushOk),B::a,1,10)
    val closeFirst = W::receipt(closeAtSeal(drained,B::a,1,10),B::a,finalOp,W::FlushOk)
    assert(and {
      sealed.pending.get(B::b) == 2, sealed.cells.get(B::b) == Scalar(235),
      third.pending.get(B::b) == 67, third.cells.get(B::b) == Scalar(1412),
      third.saved.get(B::b) == base.saved.get(B::b), t == 4,
      retry.cells == base.cells, retry.pending == base.pending, retry.saved == base.saved,
      retry.batch.rows.get(B::b).ctx.root == base.batch.rows.get(B::b).ctx.root,
      retry.batch.rows.get(B::b).cursor == 3, retry.batch.rows.get(B::b).pieces == 2,
      retry.batch.rows.get(B::b).attempt == 1, adopt(retry,fourth,fourth.children,0) == retry,
      B::startMask(recovering.batch,B::b) == recovering.batch,
      B::issuePackedAt(recovering.batch,[B::b],false,0) == recovering.batch,
      installRestore(recovering,B::b,k,mark) == recovering, installRestore(retry,B::b,wait,mark) == retry,
      installRestore(recovering,B::b,wait,mark.with("cell",Scalar(1412))) == recovering,
      installRestore(stopped,B::b,wait,mark) == stopped,
      again.cells.get(B::b) == Scalar(6*(6*235+2)+67),
      again.batch.rows.get(B::b).committed == 4, done.batch.rows.get(B::b).sent == 4,
      available.writers.get(B::b).accepted.concat(done.writers.get(B::b).accepted) ==
        [100,97,116,97,58,32,91,49,50,10,10,100,97,116,97,58,32,44,49,50,93,10,10],
      a.bytes == [100,97,116,97,58,32,91,49,50,93,10,10], a.cursor == 7, remaining == 5,
      done.writers.get(B::a) == a, done.batch.rows.get(B::a) == parked.batch.rows.get(B::a),
      B::startMask(done.batch,B::a) == done.batch, W::issue(closing,B::a) == closing,
      closeAtSeal(done,B::a,2,10) == done, closeAtSeal(done,B::a,1,11) == done,
      flushFirst.batch.rows.get(B::a).sent == 2, closeFirst.batch.rows.get(B::a).sent == 0,
      Set(flushFirst,closeFirst).forall(s => s.writers.get(B::a).accepted == a.bytes and
        B::startMask(s.batch,B::a) == s.batch and closeAtSeal(s,B::a,1,10) == s),
      0.to(remaining).forall(extra => {
        val lost = W::receipt(closing,B::a,ticket,W::FailedAfter(extra))
        val old = lost.writers.get(B::a)
        // Move A's close and failed write ahead of B's entire second cut.
        val first = T::flush(W::receipt(early,B::a,ticket,W::FailedAfter(extra)),B::b)
        val bOnly = issue(sealed.with("batch",first.batch),[B::b])
        val bThird = finish(bOnly)
        val bFourth = finish(issue(bThird,[B::b]))
        val uninterrupted = T::flush(W::nextCutWith(first.with("batch",bFourth.batch),B::b,T::frame),B::b)
        old.phase == W::Abandoned and old.accepted == a.bytes.slice(0,a.cursor+extra) and
          lost.batch.rows.get(B::a).sent == 0 and lost.batch.rows.get(B::b).sent == 4 and
          W::receipt(lost,B::a,ticket,W::FlushOk) == lost and W::issue(lost,B::a) == lost and
          uninterrupted.writers == lost.writers and bFourth.cells == again.cells and bFourth.pending == again.pending and
          uninterrupted.batch.rows.get(B::b).sent == 4 and B::startMask(lost.batch,B::a) == lost.batch
      }),
    })
  }
}
