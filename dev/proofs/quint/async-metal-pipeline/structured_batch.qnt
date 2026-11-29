// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structured_batch {
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import head_routes as H from "./head_routes"
  import output_domain as D from "./output_domain"
  import scratch_order as X from "./scratch_order"
  // Two admitted streaming rows. Token identities are quotiented to positions;
  // a successful contract cut covers two accepted positions. Full tickets for
  // stale callbacks are checked separately in branch_slot_reuse.
  type Phase = Prompt | Encoding | NeedMask | Masking | Ready | Decoding | Drawing | Review | Checking | Verdict | Recovering | RowError
  type Prefix = Unknown | Encoded | Prefilling | Resident
  type ScoreFault = EligibleNaN | NoEligible | MalformedResult
  type ScoreResult = ScoreToken(int) | ScoreFailure(ScoreFault)
  // The checked greedy ABI uses signed 32-bit return words. A previously
  // frozen nonempty mask makes an empty-set report a protocol error.
  pure def readScore(m: R::Mask,word: int): ScoreResult =
    if (m.key.ctx.domain.rows<=0 or m.key.ctx.domain.rows>2147483648) ScoreFailure(MalformedResult)
    else if (word == -2 and m.allowed != Set()) ScoreFailure(EligibleNaN)
    else if (word == -1 and m.allowed == Set()) ScoreFailure(NoEligible)
    else if (word >= 0 and word < 2147483648 and word < m.key.ctx.domain.rows and m.allowed.contains(word)) ScoreToken(word)
    else ScoreFailure(MalformedResult)
  // Symbolic bytes distinguish stream and within-cut token. Position is the
  // original row binding, which the actor can check independently of value.
  type Piece = { stream: int, pos: int, value: int, bytes: List[int] }
  pure def samplePiece(id: int, pos: int, t: int): Piece =
    { stream: id, pos: pos, value: t, bytes: [194,160+t%32] }
  pure def sample(id: int, pos: int): Piece = samplePiece(id,pos,10*id + pos%2)
  pure def byteCount(xs: List[Piece]): int = xs.foldl(0,(n,p) => n+p.bytes.length())
  pure def moveCut(xs: List[Piece]): List[Piece] =
    xs.foldl([], (acc,x) => acc.append(x.with("pos",x.pos+2)))
  type Row = { phase: Phase, prefixState: Prefix, attempt: int, pieces: int, committed: int, sent: int, held: bool,
               done: Set[int], maskStep: int, cursor: int, sealedCursor: int, reviewed: List[int], payloadLimit: int, result: List[Piece], staging: List[Piece],
               outbox: List[Piece], lastWrite: List[Piece], ctx: R::Context, mask: List[R::Mask], origin: List[R::Origin],
               scoreFault: List[(R::Origin,ScoreFault)] }
  type ReplaySlice = { wait:R::Key, seal:R::Key, lease:int, first:int, pending:int, ids:List[int] }
  type CommandWork = Ordinary | ReplayFlight(ReplaySlice) | ReplayFence((ReplaySlice,bool)) | FeedbackChild((int,int,int))
  type Command = { instance: int, epoch: int, slot: int, entry: List[H::Entry], packed: List[R::Mask], outputs: List[int],
                   prefill: bool, signaled: bool, producer:List[H::ProducerJob], scratch:List[X::Access], work:CommandWork }
  type S = { instance: int, activePlan: R::Context, catalog: H::Catalog, rows: int -> Row, fifo: List[Command], nextEpoch: int, bell: int }
  pure def commandKey(c: Command): (int,int,int) = (c.instance,c.slot,c.epoch)
  pure val a = 0
  pure val b = 1
  pure val both = Set(a,b)
  pure def shards(id: int): Set[int] = R::shards(id)
  pure def admittedRow(ctx: R::Context, startCursor: int, limit: int): Row =
    { phase: Prompt, prefixState: Unknown, attempt: 0, pieces: 0, committed: 0, sent: 0, held: false,
      done: Set(), maskStep: -1, cursor: startCursor, sealedCursor: startCursor, reviewed: [], payloadLimit: limit,
      result: [], staging: [], outbox: [], lastWrite: [], ctx: ctx, mask: [], origin: [], scoreFault: [] }
  pure def emptyRow(ctx: R::Context): Row = admittedRow(ctx,0,8)
  pure def initialize(ctx: R::Context, catalog: H::Catalog): S =
    { instance: 1, activePlan: ctx, catalog: catalog, rows: Map(a -> emptyRow(ctx),b -> emptyRow(ctx)), fifo: [], nextEpoch: 0, bell: -1 }
  pure val initial = initialize(F::regular,F::baseline(F::regular))
  pure def updateRow(s: S, id: int, r: Row): S = s.with("rows",s.rows.set(id,r))
  pure def binding(r: Row, id: int): R::Key =
    { ctx: r.ctx, row: id, attempt: r.attempt, step: r.pieces, lr: r.cursor }
  pure def currentResult(s: S, id: int): bool = {
    val r = s.rows.get(id)
    R::samePlan(r.ctx,s.activePlan) and r.origin.length() == 1 and
      r.origin.head().ticket._1 == s.instance and r.origin.head().key == binding(r,id)
  }
  pure def used(r: Row): int = (r.committed-r.sent)/2 + (if (r.held) 1 else 0)
  pure def permits(id: int, r: Row): int =
    if (r.phase == Encoding or r.phase == Checking) 1 else if (r.phase == Masking) shards(id).exclude(r.done).size() else 0
  pure def workers(s: S): int = permits(a,s.rows.get(a))+permits(b,s.rows.get(b))
  pure def encodeStart(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.phase == Prompt and workers(s) < 7) updateRow(s,id,{ ...r, phase: Encoding }) else s
  }
  pure def encodeReturn(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.phase == Encoding) updateRow(s,id,{ ...r, phase: NeedMask, prefixState: Encoded }) else s
  }
  // Acquire a branch-owned byte-bounded chunk cell before the first decode
  // of that cut. The same reservation survives every tentative token.
  pure def startGrantedMask(s: S, id: int, grant: bool): S = {
    val r = s.rows.get(id)
    if (grant and r.phase == NeedMask and r.payloadLimit >= 0 and (r.held or used(r) < 1))
      updateRow(s,id,{ ...r, phase: Masking, done: Set(), held: true, mask: [R::empty(binding(r,id))] }) else s
  }
  pure def startMask(s: S, id: int): S =
    startGrantedMask(s,id,workers(s)+shards(id).size() <= 7)
  // Each unique shard receipt names its original branch, binding and predecessor token step.
  pure def publishShard(s: S, id: int, key: R::Key, k: int, bits: Set[int]): S = {
    val r = s.rows.get(id)
    if (r.phase != Masking or binding(r,id) != key or r.mask.head().key != key or
        not(shards(id).contains(k)) or r.done.contains(k) or
        not(D::valid(key.ctx.domain)) or
        not(bits.forall(t => D::content(key.ctx.domain,t) and t/R::tokenWidth(key) == k))) s
    else {
      val done = r.done.union(Set(k))
      val mask = r.mask.head()
      updateRow(s,id,{ ...r, done: done, mask: [mask.with("allowed",mask.allowed.union(bits))] })
    }
  }
  pure def storeShard(s: S, id: int, key: R::Key, k: int, bits: Set[int]): S = {
    val stored = publishShard(s,id,key,k,bits)
    if (stored != s and stored.rows.get(id).done == shards(id) and s.bell == -1)
      stored.with("bell",id) else stored
  }
  pure def returnShard(s: S, id: int, attempt: int, step: int, k: int): S = {
    val key = { ...binding(s.rows.get(id),id), attempt: attempt, step: step }
    storeShard(s,id,key,k,F::shardBits(key,k))
  }
  // This row terminates at its last sealed cut. Outstanding GPU work has
  // already retired, or the row failed before submit. Its sibling can run.
  pure def stopCut(r: Row): Row = { ...r, phase: RowError, held: false, cursor: r.sealedCursor, reviewed: [],
    pieces: r.committed, done: Set(), mask: [], maskStep: -1, result: [], staging: [], origin: [] }
  // One notification slot. Publish into owned storage *before* try-notify.
  // A control turn takes the hint and scans both owners even if the ID differs.
  pure def collectRows(s: S): S =
    both.fold(s,(acc,id) => {
      val r = acc.rows.get(id)
      if (r.phase == Masking and r.done == shards(id))
        updateRow(acc,id,if (R::eligible(r.mask.head(),binding(r,id)))
          { ...r, phase: Ready, maskStep: r.pieces, done: Set() } else stopCut(r)) else acc
    })
  pure def scan(s: S): S = if (s.bell == -1) s else collectRows(s.with("bell",-1))
  pure def scheduledScan(s: S, turn: int): S =
    if (turn >= 0 and turn%8 == 2) collectRows(s) else s
  // Commit-time slot comes from the coalescer. The ordinary path takes the
  // first free slot. A direct-write preparation must commit its own slot.
  pure def freeSlot(s: S, slot: int): bool = Set(0,1).contains(slot) and s.fifo.length() < 2 and
    not(s.fifo.indices().exists(i => s.fifo[i].slot == slot))
  pure def issueWithPlanAt(s: S, ids: List[int], pf: bool, slot: int, samplePolicy: List[int], producer:List[H::ProducerJob]): S = {
    val members = ids.indices().map(i => ids[i])
    val legal = members.subseteq(both) and members.forall(id => {
      val r = s.rows.get(id)
      R::samePlan(r.ctx,s.activePlan) and D::valid(r.ctx.domain) and
      (if (pf) r.prefixState == Encoded else
        r.prefixState == Resident and r.phase == Ready and r.maskStep == r.pieces and r.held and
        r.mask.length() == 1 and R::eligible(r.mask.head(),binding(r,id)))
    })
    if ((pf and samplePolicy!=[]) or ids.length() == 0 or ids.length() != members.size() or not(legal) or not(freeSlot(s,slot))) s else {
      val packed = ids.foldl([], (xs,id) => {
        val r = s.rows.get(id)
        xs.append(if (pf) R::empty(binding(r,id)) else r.mask.head())
      })
      val entry = if (pf) [] else H::selectFor(s.catalog,s.activePlan,packed,samplePolicy)
      if (not(pf) and entry.length() != 1) s else {
        val cmd = { instance: s.instance, epoch: s.nextEpoch, slot: slot, entry: entry, packed: packed, outputs: [], prefill: pf, signaled: false, producer:producer, scratch:[], work:Ordinary }
        val pending = members.fold(s,(acc,id) => {
          val r = acc.rows.get(id)
          updateRow(acc,id,if (pf) r.with("prefixState",Prefilling) else r.with("phase",Decoding))
        })
        { ...pending, fifo: s.fifo.append(cmd), nextEpoch: s.nextEpoch+1 }
      }
    }
  }
  pure def issueForAt(s: S, ids: List[int], pf: bool, slot: int, samplePolicy: List[int]): S =
    issueWithPlanAt(s,ids,pf,slot,samplePolicy,[])
  pure def issuePackedAt(s: S, ids: List[int], pf: bool, slot: int): S =
    issueForAt(s,ids,pf,slot,[])
  pure def issuePacked(s: S, ids: List[int], pf: bool): S =
    issuePackedAt(s,ids,pf,if (s.fifo.indices().exists(i => s.fifo[i].slot == 0)) 1 else 0)
  pure def issue(s: S, ids: Set[int], pf: bool): S =
    if (ids.subseteq(both)) issuePacked(s,[a,b].select(id => ids.contains(id)),pf) else s
  // The caller supplies the priority row (e.g. B's reserved decode turn).
  // A singleton has a fresh shape lookup and the original row order contract.
  pure def schedulePair(s: S, priority: int, peer: int): S = {
    if (Set(priority,peer) != both) s else {
      val group = issuePacked(s,[priority,peer],false)
      if (group != s) group else issuePacked(issuePacked(s,[priority],false),[peer],false)
    }
  }
  // The device returns integer values in physical output order. The command
  // retains the layout and mask that qualified each entry of that buffer.
  pure def returnPayload(s: S, ticket: (int,int,int), outputs: List[int]): S =
    s.with("fifo",s.fifo.foldl([], (acc,c) =>
      acc.append(if (ticket._1 == s.instance and ticket == commandKey(c) and c.work == Ordinary and not(c.signaled) and
          (c.prefill or H::sampler(c.entry.head()) == []))
        { ...c, signaled: true, outputs: outputs } else c)))
  // Symbolic device used by the interleaving fixture.
  pure def signalTicket(s: S, ticket: (int,int,int)): S = {
    val matches = s.fifo.select(c => ticket == commandKey(c))
    if (matches.length() != 1) s else {
      val c = matches.head()
      if (c.work != Ordinary or (not(c.prefill) and H::checkedGreedy(c.entry.head().kind))) s else
        returnPayload(s,ticket,if (c.prefill) [] else c.packed.foldl([], (xs,m) => xs.append(F::greedy(m.key,m.allowed))))
    }
  }
  pure def signal(s: S, epoch: int): S = {
    val matches = s.fifo.select(c => c.epoch == epoch)
    if (matches.length() == 1) signalTicket(s,commandKey(matches.head())) else s
  }
  pure def candidate(r: Row, orig: R::Origin, token: int): Row =
    { ...r, phase: Review, origin: [orig],
      result: [{ stream: orig.key.row, pos: orig.key.step+1, value: token, bytes: [] }] }
  // Return the original command with the post-retirement state. Its work
  // kind determines which owner consumes the custody receipt.
  pure def retireWithReceipt(s: S): List[(Command,S)] = if (s.fifo.length() == 0) [] else {
    val oldest = s.fifo.head()
    if (not(oldest.signaled)) [] else {
      val saved = oldest.packed.indices().fold(s,(acc,i) => {
        val m = oldest.packed[i]
        val id = m.key.row
        val r = acc.rows.get(id)
        if (binding(r,id) != m.key or not(R::samePlan(m.key.ctx,s.activePlan))) acc
        else if (oldest.prefill) updateRow(acc,id,r.with("prefixState",Resident))
        else if (H::checkedGreedy(oldest.entry.head().kind)) {
          val orig = R::sourceAt(commandKey(oldest),i,m.key)
          val result = if (oldest.outputs.length()==oldest.packed.length()) readScore(m,oldest.outputs[i])
                       else ScoreFailure(MalformedResult)
          updateRow(acc,id,match result {
            ScoreToken(t) => candidate(r,orig,t) |
            ScoreFailure(why) => stopCut(r).with("scoreFault",[(orig,why)])
          })
        }
        else if (oldest.outputs.length() != oldest.packed.length() or not(m.allowed.contains(oldest.outputs[i]))) updateRow(acc,id,stopCut(r))
        else updateRow(acc,id,candidate(r,R::sourceAt(commandKey(oldest),i,m.key),oldest.outputs[i]))
      })
      [(oldest,saved.with("fifo",s.fifo.tail()))]
    }
  }
  pure def retire(s: S): S = {
    if (s.fifo==[] or s.fifo.head().work!=Ordinary) s else {
      val receipt = retireWithReceipt(s)
      if (receipt==[]) s else receipt.head()._2
    }
  }
  // The row result survives retirement. Detokenization and LR/POO checks
  // use a nursery permit. A reserved actor result cell receives the verdict.
  pure def startCheck(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.phase == Review and workers(s) < 7) updateRow(s,id,r.with("phase",Checking)) else s
  }
  // A qualified reviewer computes the successor of the retained ID at the
  // original decoder/parser checkpoint. [] is a rejection. This service
  // profile has reserved one cell for a cut of at most two token positions.
  type ReviewData = { successor: List[int], bytes: List[int], canSeal: bool }
  pure def deliverReview(s: S, id: int, original: List[R::Origin], token: int, successor: List[int], bytes: List[int], canSeal: bool): S = {
    val r = s.rows.get(id)
    if (r.phase == Checking and currentResult(s,id) and r.origin == original and
        r.result.length() == 1 and r.result.head().value == token and successor.length() <= 1)
      {
        val ok = successor.length() == 1 and ((r.pieces+1)%2 != 0 or canSeal) and
          byteCount(r.staging)+bytes.length() <= r.payloadLimit and bytes.indices().forall(i => 0 <= bytes[i] and bytes[i] < 256)
        updateRow(s,id,{ ...r, phase: Verdict, reviewed: if (ok) successor else [],
          result: if (ok) [r.result.head().with("bytes",bytes)] else r.result })
      }
    else s
  }
  // The scheduler-only fixture alternates two checkpoints and permits its
  // two-position cuts. Concrete grammar profiles call deliverReview directly.
  pure def deliverVerdict(s: S, id: int, original: List[R::Origin], valid: bool): S = {
    val r = s.rows.get(id)
    if (r.result.length() != 1) s else
      deliverReview(s,id,original,r.result.head().value,if (valid) [(r.cursor+1)%2] else [],
        samplePiece(id,r.pieces+1,r.result.head().value).bytes,true)
  }
  pure def finishCheck(s: S, id: int, valid: bool): S = deliverVerdict(s,id,s.rows.get(id).origin,valid)
  pure def checked(s: S, id: int): S = finishCheck(startCheck(s,id),id,true)
  // Only the branch actor may accept a validated result and seal a cut.
  pure def accept(s: S, id: int): S = {
    val r = s.rows.get(id)
    val n = r.pieces+1
    if (r.phase != Verdict or not(currentResult(s,id)) or r.reviewed.length() != 1 or not(r.held) or r.result.length() != 1) s
    else if (r.result.head().stream != id or r.result.head().pos != n) s else {
      val chunk = r.staging.concat(r.result)
      val post = r.reviewed.head()
      updateRow(s,id,{ ...r, phase: NeedMask, pieces: n, maskStep: -1, origin: [], mask: [], reviewed: [], result: [],
        cursor: post, sealedCursor: if (n%2 == 0) post else r.sealedCursor,
        staging: if (n%2 == 0) [] else chunk, outbox: if (n%2 == 0) chunk else r.outbox,
        committed: if (n%2 == 0) n else r.committed, held: n%2 != 0 })
    }
  }
  pure def reject(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.phase != Verdict or not(currentResult(s,id)) or r.reviewed != []) s else updateRow(s,id,{ ...r, phase: NeedMask, attempt: r.attempt+1, pieces: r.committed,
                        cursor: r.sealedCursor, held: false, maskStep: -1, result: [], staging: [], origin: [], mask: [] })
  }
  // A credit includes any pending partial socket write. Only the completed
  // write releases it. No lane is consumed while the HTTP writer is parked.
  pure def writeChunk(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.outbox.length() == 0) s else
      updateRow(s,id,{ ...r, sent: r.sent+r.outbox.length(), lastWrite: r.outbox, outbox: [] })
  }
  // The assertion compares the same protocol against the reference output
  // for the loaded model. The synthetic interleaving fixture supplies sample.
  pure def safeWithScan(s: S, expected: (int,int) => Piece, independentScanArmed: bool): bool = and {
    workers(s)+1 <= 8, s.fifo.length() <= 2, s.fifo.indices().forall(i => s.fifo[i].instance == s.instance),
    s.fifo.indices().forall(i => {
      val c = s.fifo[i]
      if (c.work != Ordinary) c.entry == [] and c.packed == [] and c.outputs == [] and not(c.prefill) and
        (match c.work { | ReplayFlight(_) => not(c.signaled) | ReplayFence(_) => c.signaled
          | FeedbackChild(parent) => c.instance==parent._1 and c.slot!=parent._2 and c.epoch==parent._3+1
          | Ordinary => false })
      else if (c.prefill) c.entry == [] else c.entry.length() == 1 and H::covers(c.entry.head(),c.packed)
    }),
    s.fifo.length() < 2 or (s.fifo[0].epoch+1 == s.fifo[1].epoch and s.fifo[0].slot != s.fifo[1].slot),
    both.forall(id => {
      val r = s.rows.get(id)
      val tickets = s.fifo.select(c => c.packed.indices().exists(i => c.packed[i].key == binding(r,id)))
      and {
        r.origin.length() == (if (Set(Review,Checking,Verdict).contains(r.phase)) 1 else 0),
        r.origin.length() == 0 or currentResult(s,id),
        0 <= used(r), used(r) <= 1, r.sent <= r.committed, r.committed <= r.pieces,
        r.committed % 2 == 0, r.sent % 2 == 0, r.pieces-r.committed <= 1,
        r.reviewed.length() <= 1, r.reviewed == [] or r.phase == Verdict,
        r.pieces != r.committed or r.cursor == r.sealedCursor,
        byteCount(r.staging)+byteCount(r.outbox) <= r.payloadLimit,
        r.result == (if (Set(Review,Checking,Verdict).contains(r.phase))
          [if (r.reviewed == []) expected(id,r.pieces+1).with("bytes",[]) else expected(id,r.pieces+1)] else []),
        r.staging == (if (r.pieces > r.committed) [expected(id,r.pieces)] else []),
        r.outbox == (if (r.committed > r.sent) [expected(id,r.sent+1),expected(id,r.sent+2)] else []),
        r.lastWrite == (if (r.sent > 0) [expected(id,r.sent-1),expected(id,r.sent)] else []),
        r.pieces == r.committed or r.held,
        r.phase != Review or r.held, r.phase != Masking or r.held,
        r.phase != Ready or (r.maskStep == r.pieces and r.held),
        r.phase != Decoding or (r.maskStep == r.pieces and r.held),
        r.phase != Masking or r.done != shards(id) or s.bell != -1 or independentScanArmed,
        tickets.length() == (if (r.prefixState == Prefilling or r.phase == Decoding) 1 else 0),
        tickets.length() == 0 or tickets.head().prefill == (r.prefixState == Prefilling),
        r.phase != Decoding or r.prefixState == Resident,
      }
    }),
  }
  pure def safeWith(s: S, expected: (int,int) => Piece): bool = safeWithScan(s,expected,false)
  pure def safe(s: S): bool = safeWith(s,(id,pos) => sample(id,pos))
  pure def allShards(s: S, id: int): S =
    shards(id).fold(s,(acc,k) => returnShard(acc,id,s.rows.get(id).attempt,s.rows.get(id).pieces,k))
  pure def throughGpu(s: S, ids: Set[int], pf: bool): S =
    retire(signal(issue(s,ids,pf),s.nextEpoch))
  pure val encoding = encodeStart(encodeStart(initial,a),b)
  pure val encoded = encodeReturn(encodeReturn(encoding,b),a)
  pure val prefilled = throughGpu(encoded,both,true)
  pure val seven = startMask(startMask(prefilled,a),b)
  pure val bellFull = allShards(seven,a)
  pure val joined = scan(allShards(bellFull,b))
  pure val review1 = throughGpu(joined,both,false)
  pure val checkingRows = startCheck(startCheck(review1,b),a)
  pure val tentative = accept(accept(finishCheck(finishCheck(checkingRows,b,true),a,true),a),b)
  pure val secondMasks = startMask(startMask(tentative,b),a)
  pure val ready2 = scan(allShards(allShards(secondMasks,b),a))
  pure val review2 = throughGpu(ready2,both,false)
  pure val verdicts = checked(checked(review2,a),b)
  pure val sealedCuts = accept(accept(verdicts,b),a)
  pure val saturated = writeChunk(sealedCuts,b)

  pure def maskEvents(s: S): Set[S] = both.fold(Set(scan(s)),(edges,id) =>
    edges.union(shards(id).map(k => returnShard(s,id,0,0,k)))).exclude(Set(s))
  // Both fixtures drive the same protocol. Only the admitted token sets
  // and the payload from the qualified device are provider inputs.
  pure def profileRound(s: S, ta: int, tb: int): S = {
    val started = startMask(startMask(s,a),b)
    val ready = scan(both.fold(started,(acc,id) => {
      val key = binding(acc.rows.get(id),id)
      val token = if (id == a) ta else tb
      shards(id).fold(acc,(part,i) =>
        storeShard(part,id,key,i,Set(token).filter(t => t/R::tokenWidth(key) == i)))
    }))
    issuePacked(ready,[b,a],false)
  }
  pure def acknowledge(s: S, ta: int, tb: int): S = {
    val c = s.fifo.head()
    retire(returnPayload(s,commandKey(c),[tb,ta]))
  }
  pure def adoptBoth(s: S): S = accept(accept(checked(checked(s,a),b),a),b)
  pure def modelSubstitution(ctx: R::Context, ta: int, tb: int): bool = {
    val start = initialize(ctx,F::baseline(ctx))
    val prompts = encodeReturn(encodeReturn(encodeStart(encodeStart(start,a),b),b),a)
    val pf = issuePacked(prompts,[a,b],true)
    val resident = retire(returnPayload(pf,(1,0,0),[]))
    val pending = profileRound(resident,ta,tb)
    val returned = acknowledge(pending,ta,tb)
    val first = adoptBoth(returned)
    val second = adoptBoth(acknowledge(profileRound(first,tb,ta),tb,ta))
    val done = writeChunk(writeChunk(second,a),b)
    val replaced = Set(ctx.with("weights",ctx.weights+1),ctx.with("stateLaw",ctx.stateLaw+1),
                       ctx.with("tokenizer",ctx.tokenizer+1))
    and {
      Set(start,prompts,pf,resident,pending,returned,first,second,done).forall(state =>
        safeWith(state,(id,pos) => samplePiece(id,pos,if ((id == a) == (pos%2 == 1)) ta else tb))),
      returned.rows.get(b).origin.head().ordinal == 0, returned.rows.get(a).origin.head().ordinal == 1,
      done.rows.get(a).lastWrite == [samplePiece(a,1,ta),samplePiece(a,2,tb)],
      done.rows.get(b).lastWrite == [samplePiece(b,1,tb),samplePiece(b,2,ta)],
      replaced.forall(other => {
        val old = pending.with("activePlan",other)
        val late = acknowledge(old,ta,tb)
        val checkedOld = checked(returned,a).with("activePlan",other)
        and { late.fifo.length() == 0, late.rows == old.rows,
              issuePacked(prompts.with("activePlan",other),[a,b],true).fifo == [],
              checked(returned.with("activePlan",other),a).rows.get(a).phase != Verdict,
              accept(checkedOld,a) == checkedOld }
      }),
    }
  }
  run modelSubstitutionTest = {
    val d = F::narrow.domain
    val rowKey = binding(initialize(F::narrow,F::baseline(F::narrow)).rows.get(a),a)
    assert(and {
      modelSubstitution(F::regular,0,253), modelSubstitution(F::narrow,72,51),
      D::valid(d), D::words(d) == 2, not(D::valid(d.with("rows",72))),
      Set(2,50,73,127).forall(t => not(R::eligible({key:rowKey,words:2,allowed:Set(t)},rowKey))),
      not(R::eligible({key:rowKey,words:1,allowed:Set(72)},rowKey)),
    })
  }

  run workerInterleavingsTest = {
    // At most seven unique completions and two control turns. Explore
    // frontiers and also check that the final set is successor-closed.
    val domain = 1.to(9).fold((Set(seven),Set(seven)),(layers,_) => {
      val fresh = layers._2.fold(Set(),(acc,s) => acc.union(maskEvents(s))).exclude(layers._1)
      (layers._1.union(fresh),fresh)
    })._1
    assert(domain.contains(joined) and domain.forall(s =>
      safe(s) and maskEvents(s).subseteq(domain) and ((maskEvents(s) == Set()) == (s == joined))))
  }

  run coldBatchTest = assert(and {
    Set(initial,encoding,encoded,prefilled,seven,bellFull,joined,review1,checkingRows,tentative,
         secondMasks,ready2,review2,sealedCuts,saturated).forall(s => safe(s)),
    workers(encoding) == 2, workers(seven)+1 == 8, workers(bellFull) == 3, workers(checkingRows) == 2,
    accept(checkingRows,b) == checkingRows,
    bellFull.bell == a, allShards(bellFull,b).bell == a,
    joined.rows.get(a).phase == Ready, joined.rows.get(b).phase == Ready,
    tentative.rows.get(b).pieces == 1, writeChunk(tentative,b) == tentative,
    sealedCuts.rows.get(a).committed == 2, saturated.rows.get(a).sent == 0,
    saturated.rows.get(b).sent == 2, startMask(saturated,a) == saturated,
  })

  run maskDuringPrefillTest = {
    val device = issue(encoded,both,true)
    val pool = startMask(startMask(device,a),b)
    val masks = scan(allShards(allShards(pool,b),a))
    val same = retire(signal(masks,0))
    assert(and {
      pool.fifo.length() == 1, workers(pool) == 7, safe(pool),
      masks.rows.get(b).phase == Ready, masks.bell == -1,
      issue(masks,both,false) == masks, same == joined,
      issue(same,both,false).fifo.head().packed.length() == 2,
    })
  }

  run dualSlotAndRefusalTest = {
    // A's longer prompt occupies one slot. B was prefetched first.
    val bReady = scan(allShards(startMask(throughGpu(encoded,Set(b),true),b),b))
    val older = issue(bReady,Set(a),true)
    val paired = issue(older,Set(b),false)
    val later = signal(paired,older.nextEpoch)
    val first = retire(signal(later,bReady.nextEpoch))
    val second = retire(first)
    val failed = finishCheck(startCheck(checked(review2,a),b),b,false)
    val rolled = reject(failed,b)
    val retried = startMask(rolled,b)
    val wrongRow = updateRow(verdicts,b,verdicts.rows.get(b).with("result",verdicts.rows.get(a).result))
    val wrongOrder = updateRow(sealedCuts,b,sealedCuts.rows.get(b).with("outbox",[sample(b,2),sample(b,1)]))
    assert(and {
      paired.fifo.length() == 2, safe(later), retire(later) == later,
      first.rows.get(b).phase == Decoding, second.rows.get(b).phase == Review,
      issue(prefilled,Set(b),false) == prefilled, writeChunk(review2,b) == review2,
      returnShard(secondMasks,b,0,0,0) == secondMasks,
      returnShard(returnShard(seven,b,0,0,0),b,0,0,0) == returnShard(seven,b,0,0,0),
      accept(failed,b) == failed, reject(verdicts,b) == verdicts, rolled.rows.get(b).pieces == 0, used(rolled.rows.get(b)) == 0,
      returnShard(retried,b,0,0,0) == retried, returnShard(retried,b,1,0,0) != retried,
      accept(wrongRow,b) == wrongRow, not(safe(writeChunk(wrongOrder,b))),
      rolled.rows.get(a) == verdicts.rows.get(a), writeChunk(rolled,b) == rolled,
    })
  }

  run frozenMasksTest = {
    val k = binding(seven.rows.get(a),a)
    val stale = Set(k.ctx.with("incarnation",2), k.ctx.with("root",2), k.ctx.with("plan",8),
      k.ctx.with("tokenizer",4), k.ctx.with("grammar",3), k.ctx.with("facts",6))
    val missing = shards(a).fold(seven,(s,i) => storeShard(s,a,k,i,Set()))
    val refused = scan(allShards(missing,b))
    val changed = updateRow(joined,a,joined.rows.get(a).with("ctx",k.ctx.with("plan",8)))
    val truncated = joined.rows.get(a).mask.head().with("words",D::words(k.ctx.domain)-1)
    val shortRow = updateRow(joined,a,joined.rows.get(a).with("mask",[truncated]))
    val zeroKey = binding(ready2.rows.get(a),a)
    assert(and {
      stale.forall(ctx => storeShard(seven,a,k.with("ctx",ctx),0,Set(1)) == seven),
      storeShard(seven,a,k.with("lr",1),0,Set(1)) == seven,
      storeShard(seven,a,k,0,Set(200)) == seven,
      storeShard(seven,a,k,3,Set(255)) == seven, storeShard(seven,a,k,3,Set(252)) == seven,
      not(R::eligible({ key: k, words: D::words(k.ctx.domain), allowed: Set(1,255) },k)),
      refused.rows.get(a).phase == RowError, not(refused.rows.get(a).held), safe(refused),
      issue(refused,Set(b),false) != refused, issue(refused,Set(a),false) == refused,
      issue(changed,both,false) == changed, issue(changed,Set(b),false) != changed,
      issue(shortRow,Set(a),false) == shortRow, issuePacked(joined,[b,b],false) == joined,
      F::greedy(zeroKey,Set()) == -1, F::greedy(zeroKey,Set(0)) == 0,
      F::greedy(k,Set(1,200)) == 1, F::greedy(k,Set(1,70)) == 70,
    })
  }

  run physicalOrderTest = {
    val permuted = issuePacked(ready2,[b,a],false)
    val epoch = ready2.nextEpoch
    val armed = signal(permuted,epoch)
    val cmd = armed.fifo.head()
    val saved = retire(armed)
    val done = accept(accept(checked(checked(saved,b),a),a),b)
    val flipped = retire(armed.with("fifo",[cmd.with("outputs",[cmd.outputs[1],cmd.outputs[0]])]))
    val badWire = writeChunk(accept(checked(flipped,b),b),b)
    val invalid = retire(armed.with("fifo",[cmd.with("outputs",[70,0])]))
    val partial = retire(armed.with("fifo",[cmd.with("outputs",[10])]))
    assert(and {
      cmd.outputs == [10,0], cmd.slot == 0, signalTicket(permuted,(1,1,epoch)) == permuted,
      signalTicket(permuted,(2,0,epoch)) == permuted, signalTicket(permuted,(1,0,epoch-1)) == permuted,
      saved.rows.get(b).origin.head().ordinal == 0, saved.rows.get(a).origin.head().ordinal == 1,
      writeChunk(writeChunk(done,a),b) == writeChunk(writeChunk(sealedCuts,a),b),
      cmd.packed[0].allowed.contains(cmd.outputs[1]), cmd.packed[1].allowed.contains(cmd.outputs[0]),
      badWire.rows.get(b).lastWrite[1].value == 0, not(safe(badWire)),
      invalid.rows.get(b).phase == RowError, invalid.rows.get(a).phase == Review, safe(invalid),
      partial.rows.get(a).phase == RowError, partial.rows.get(b).phase == RowError, safe(partial),
    })
  }

  run lateVerdictTest = {
    val pending = issuePacked(ready2,[b,a],false)
    val cmd = pending.fifo.head()
    val saved = retire(signal(pending,cmd.epoch))
    val busy = startCheck(saved,a)
    val old = busy.rows.get(a).origin.head()
    val replaced = updateRow(pending,a,emptyRow(pending.rows.get(a).ctx.with("incarnation",2)))
    val late = retire(signal(replaced,cmd.epoch))
    val nextRow = busy.rows.get(a).with("ctx",busy.rows.get(a).ctx.with("facts",9))
    val changed = updateRow(busy,a,nextRow)
    assert(and {
      safe(replaced), safe(late), late.fifo.length() == 0,
      late.rows.get(a) == replaced.rows.get(a), late.rows.get(b) == saved.rows.get(b),
      deliverVerdict(busy,a,[old.with("ordinal",0)],true) == busy,
      deliverVerdict(busy,a,[old.with("ticket",(1,cmd.slot,cmd.epoch-1))],true) == busy,
      deliverVerdict(changed,a,[old],true) == changed,
      accept(changed,a) == changed, finishCheck(busy,a,true) != busy,
    })
  }

  // One periodic service window after A's socket stops. Every productive
  // event of these two rows on the successful path is available here. A's
  // attempts to run and stale/duplicate wakes stutter. B's socket can write.
  pure def events(s: S): Set[S] = {
    val r = s.rows.get(b)
    val host = Set(startMask(s,a),startMask(s,b),scan(s),startCheck(s,b),finishCheck(s,b,true),accept(s,b),writeChunk(s,b))
    val device = Set(issue(s,Set(b),false),retire(s),signal(s,s.nextEpoch-1))
    host.union(device).union(shards(b).map(k => returnShard(s,b,r.attempt,r.pieces,k))).exclude(Set(s))
  }
  pure def rank(s: S, base: int): int = {
    val r = s.rows.get(b)
    val pos = match r.phase {
      | Masking => 1+r.done.size()
      | Ready => 5
      | Decoding => if (s.fifo.head().signaled) 7 else 6
      | Review => 8
      | Checking => 9
      | Verdict => 10
      | _ => 0
    }
    11*(r.pieces-base)+pos+(if (r.sent > base) 1 else 0)
  }
  pure def windowEdges(s: S, base: int): Set[S] =
    if (s.rows.get(b).sent == base+2) Set() else events(s)
  pure def window(start: S): Set[S] = {
    val base = start.rows.get(b).sent
    1.to(23).fold((Set(start),Set(start)),(layers,_) => {
      val newStates = layers._2.fold(Set(),(acc,s) => acc.union(windowEdges(s,base))).exclude(layers._1)
      (layers._1.union(newStates),newStates)
    })._1
  }
  pure def nextBoundary(s: S): S = {
    val r = s.rows.get(b)
    updateRow(s.with("nextEpoch",s.nextEpoch+2),b,
      { ...r, sent: r.sent+2, committed: r.committed+2, pieces: r.pieces+2, lastWrite: moveCut(r.lastWrite) })
  }
  pure def closes(start: S): bool = {
    val base = start.rows.get(b).sent
    val domain = window(start)
    val finish = nextBoundary(start)
    and {
      domain.size() == 32, domain.contains(finish),
      domain.forall(s => {
        val edges = windowEdges(s,base)
        and {
          safe(s), s.rows.get(a) == start.rows.get(a), edges.subseteq(domain),
          (edges == Set()) == (s == finish), rank(s,base) <= 23,
          edges.forall(t => rank(t,base) == rank(s,base)+1),
        }
      }),
    }
  }
  // Translation by two preserves the free-slot choice, clause boundary and local
  // capacity. Check the isomorphism on every state AND outgoing edge,
  // including the two distinct outstanding tickets in consecutive windows.
  pure def shift(s: S): S = {
    val r = s.rows.get(b)
    val cmds = s.fifo.foldl([], (acc,c) => acc.append({ ...c, epoch: c.epoch+2, packed: c.packed.foldl([], (xs,m) => xs.append(R::shiftMask(m))) }))
    updateRow({ ...s, nextEpoch: s.nextEpoch+2, fifo: cmds },b,{ ...r,
      sent: r.sent+2, committed: r.committed+2, pieces: r.pieces+2,
      mask: r.mask.foldl([], (xs,m) => xs.append(R::shiftMask(m))),
      origin: r.origin.foldl([], (xs,o) => xs.append(R::shiftOrigin(o))),
      result: moveCut(r.result), staging: moveCut(r.staging), outbox: moveCut(r.outbox), lastWrite: moveCut(r.lastWrite),
      maskStep: if (r.maskStep < 0) -1 else r.maskStep+2 })
  }
  run backpressureProgressTest = {
    val start = saturated
    val n = start.rows.get(b).sent
    val following = nextBoundary(start)
    assert(and {
      closes(start), closes(following), shift(start) == following,
      window(start).forall(s => windowEdges(s,n).map(t => shift(t)) == windowEdges(shift(s),n+2)),
      writeChunk(start,a) != start, startMask(start,b) != start,
    })
  }

  run blockedControlsTest = {
    val bothStored = allShards(bellFull,b)
    // Wake only the ID in the full channel and silently lose B's notification.
    val lost = updateRow(bothStored.with("bell",-1),a,scan(bothStored).rows.get(a))
    // Mutant: both writers consume a common capacity-one budget occupied by A.
    val globalStart = if (both.exists(id => used(saturated.rows.get(id)) >= 1))
      saturated else startMask(saturated,b)
    val atFence = issue(scan(allShards(startMask(saturated,b),b)),Set(b),false)
    assert(and {
      not(safe(lost)), scan(lost) == lost, issue(lost,Set(b),false) == lost,
      globalStart == saturated, startMask(saturated,b) != saturated,
      startMask(sealedCuts,b) == sealedCuts, startMask(writeChunk(sealedCuts,b),b) != writeChunk(sealedCuts,b),
      retire(atFence) == atFence, writeChunk(atFence,b) == atFence,
      signal(atFence,atFence.nextEpoch-2) == atFence,
    })
  }

  // Refine the atomic scan used above. The last shard's durable store,
  // try-notify, take-and-clear and each row visit can interleave.
  type Notices = { stored: Set[int], tried: Set[int], adopted: Set[int], hint: int, visit: int }
  pure val quiet = { stored: Set(), tried: Set(), adopted: Set(), hint: -1, visit: -1 }
  pure def storeLast(n: Notices, id: int): Notices = n.with("stored",n.stored.union(Set(id)))
  pure def tryHint(n: Notices, id: int): Notices =
    if (not(n.stored.contains(id)) or n.tried.contains(id)) n else
      { ...n, tried: n.tried.union(Set(id)), hint: if (n.hint == -1) id else n.hint }
  pure def takeHint(n: Notices): Notices = if (n.visit == -1 and n.hint != -1)
    { ...n, hint: -1, visit: a } else n
  pure def visitRow(n: Notices): Notices = if (n.visit == -1) n else
    { ...n, adopted: n.adopted.union(n.stored.intersect(Set(n.visit))), visit: if (n.visit == a) b else -1 }
  pure def noticeEdges(n: Notices): Set[Notices] =
    Set(storeLast(n,a),storeLast(n,b),tryHint(n,a),tryHint(n,b),takeHint(n),visitRow(n)).exclude(Set(n))
  pure def wakeCovered(n: Notices): bool = n.adopted.subseteq(n.stored) and
    n.stored.exclude(n.adopted).forall(id => not(n.tried.contains(id)) or n.hint != -1 or
      (n.visit != -1 and n.visit <= id))
  run notificationHandoffTest = {
    val domain = 1.to(10).fold((Set(quiet),Set(quiet)),(layers,_) => {
      val fresh = layers._2.fold(Set(),(acc,n) => acc.union(noticeEdges(n))).exclude(layers._1)
      (layers._1.union(fresh),fresh)
    })._1
    val scannedA = visitRow(takeHint(tryHint(storeLast(quiet,b),b)))
    val lateA = tryHint(storeLast(scannedA,a),a)
    val finished = visitRow(lateA)
    val lost = finished.with("hint",-1)
    assert(and {
      domain.forall(n => wakeCovered(n) and noticeEdges(n).subseteq(domain) and
        (noticeEdges(n) != Set() or (n.stored == both and n.adopted == both))),
      domain.contains(finished), finished.hint == a, finished.adopted == Set(b),
      not(wakeCovered(lost)), noticeEdges(lost) == Set(),
    })
  }
}
