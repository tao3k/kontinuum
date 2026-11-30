// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Refinement of the control/effect trace of one region. Numeric kernels are
// opaque here. RopeScatter.lean supplies a separate conditional word law.
module execution_checkpoint {
  // The loader supplies identities for the actual weights, tokenizer and state
  // semantics. The registry separately qualifies the numerical transition.
  type Logical = { weights: int, tokenizer: int, stateLaw: str, ops: List[str], cutAfter: Set[str], math: str }
  type Physical = { source: Logical, target: str, queue: int, layout: str, math: str, regions: List[List[str]] }
  pure val logical = { weights: 1, tokenizer: 2, stateLaw: "append-kv",
    ops: ["rotate", "storeKV", "capture", "verify", "commit"],
    cutAfter: Set("storeKV", "capture", "verify", "commit"), math: "ordered" }
  pure val cpu = { source: logical, target: "cpu-reference", queue: 1, layout: "dense", math: "ordered",
    regions: [["rotate"], ["storeKV"], ["capture"], ["verify"], ["commit"]] }
  pure val metal = { source: logical, target: "metal", queue: 2, layout: "paged", math: "ordered",
    regions: [["rotate", "storeKV"], ["capture"], ["verify"], ["commit"]] }
  pure val recurrence = { ...logical, weights: 3, tokenizer: 4, stateLaw: "replace-cell",
    ops: ["scale", "addInput", "capture", "verify", "commit"],
    cutAfter: Set("addInput", "capture", "verify", "commit") }
  pure val recurrentPlan = { ...metal, source: recurrence, layout: "cell",
    regions: [["scale", "addInput"], ["capture"], ["verify"], ["commit"]] }
  pure def preserves(l: Logical, p: Physical): bool =
    p.source == l and p.math == l.math and p.regions.foldl([], (acc, r) => acc.concat(r)) == l.ops and
    p.regions.indices().forall(i => {
      val r = p.regions.nth(i)
      r.length() > 0 and r.indices().forall(j => not(l.cutAfter.contains(r.nth(j))) or j == r.length()-1)
    })

  // pc and private values describe one suspended suffix. 'word' is a ghost
  // witness for the contents observed at the physical root, never its address.
  type Frame = { pc: str, root: int, word: int, pos: int, rng: int, lr: int,
                 checked: int, draft: List[int], frontier: List[int] }
  type Cut = { plan: Physical, frame: Frame }
  type Key = { queue: int, epoch: int, slot: int }
  type Job = { key: Key, owner: int, source: Frame, dst: int, token: int, phase: str }
  type S = { plan: Physical, gen: int, live: bool, f: Frame, cuts: Set[Cut],
             mem: int -> int, jobs: int -> Job, issued: int, wait: int,
             pins: Set[(int,int)], wakes: List[int], journal: List[int], wire: List[int] }
  pure val pages = Set(0,1,2)
  pure val base = { pc: "decode", root: 0, word: 5, pos: 0, rng: 7, lr: 0,
                    checked: 0, draft: [], frontier: [] }
  pure def start(loaded: Logical, p: Physical): S = { plan: p, gen: 0, live: preserves(loaded,p), f: base,
    cuts: Set(), mem: pages.mapBy(i => if (i == 0) 5 else 0), jobs: Map(), issued: 0,
    wait: 0, pins: Set(), wakes: [], journal: [], wire: [] }
  pure def cut(s: S): Cut = { plan: s.plan, frame: s.f }
  pure def capture(s: S): S =
    if (s.live and s.wait == 0 and s.f.pc == "decode")
      { ...s, cuts: s.cuts.union(Set(cut(s))) } else s
  pure def release(s: S, c: Cut): S = { ...s, cuts: s.cuts.exclude(Set(c)) }
  pure def cancel(s: S): S = { ...s, live: false, wait: 0 }
  pure def restore(s: S, c: Cut): S =
    if (not(s.live) and s.cuts.contains(c) and c.plan == s.plan and c.frame.frontier == s.journal)
      { ...s, live: true, gen: s.gen+1, f: c.frame, wait: 0 } else s
  pure def held(s: S, page: int): bool =
    (s.live and s.f.root == page) or s.cuts.exists(c => c.frame.root == page) or
    s.pins.exists(pair => pair._2 == page)
  pure def key(p: Physical, e: int): Key = { queue: p.queue, epoch: e, slot: (e-1)%2 }
  pure def leases(j: Job): Set[(int,int)] = Set((j.key.epoch,j.source.root),(j.key.epoch,j.dst))
  pure def submit(s: S, page: int, token: int): S = {
    val e = s.issued+1
    val k = key(s.plan,e)
    val job = { key: k, owner: s.gen, source: s.f, dst: page, token: token, phase: "flight" }
    if (s.live and s.wait == 0 and s.f.pc == "decode" and pages.contains(page) and
        not(held(s,page)) and not(s.jobs.keys().exists(i => s.jobs.get(i).key.slot == k.slot)))
      { ...s, wait: e, issued: e, jobs: s.jobs.put(e,job), pins: s.pins.union(leases(job)) } else s
  }
  // An abstract state transition with observable private state. Both positive
  // and negative tokens can arrive. The validator only accepts positive tokens.
  pure def deviceWord(j: Job): int = j.source.word + j.source.pos + j.token
  pure def returned(j: Job): Frame = { ...j.source, pc: "verify", root: j.dst, word: deviceWord(j),
    pos: j.source.pos+1, rng: (j.source.rng*3+1)%17, lr: j.source.lr+j.token,
    draft: j.source.draft.append(j.token) }
  pure def matches(s: S, k: Key): bool =
    s.jobs.keys().contains(k.epoch) and s.jobs.get(k.epoch).key == k
  // Fence delivery may occur after the logical branch no longer exists.
  pure def signal(s: S, k: Key, success: bool): S =
    if (not(matches(s,k))) s else {
      val j = s.jobs.get(k.epoch)
      if (j.phase != "flight") s else
        { ...s, jobs: s.jobs.set(k.epoch,{ ...j, phase: if (success) "done" else "failed" }),
          mem: if (success) s.mem.set(j.dst,deviceWord(j)) else s.mem }
    }
  pure def retire(s: S, k: Key): S =
    if (not(matches(s,k))) s else {
      val j = s.jobs.get(k.epoch)
      val mine = s.live and s.wait == k.epoch and s.gen == j.owner and s.f == j.source
      // The device callback only signals. The queue owner retires in FIFO
      // order and transfers the output to its original wait, or discards it.
      if (j.phase == "flight" or s.jobs.keys().exists(e => e < k.epoch)) s else {
        val drained = { ...s, jobs: s.jobs.keys().exclude(Set(k.epoch)).mapBy(i => s.jobs.get(i)), pins: s.pins.exclude(leases(j)) }
        if (not(mine)) drained
        else if (j.phase == "failed") cancel(drained)
        else { ...drained, wait: 0, f: returned(j), wakes: s.wakes.append(k.epoch) }
      }
    }
  pure def validate(s: S): S =
    if (s.live and s.f.pc == "verify" and s.wait == 0)
      if (s.f.draft.nth(s.f.draft.length()-1) > 0)
        { ...s, f: { ...s.f, pc: "decode", checked: s.f.pos } } else cancel(s)
    else s
  pure def committable(s: S): bool = s.live and s.wait == 0 and s.f.pc == "decode" and
    s.f.checked == s.f.pos and s.f.draft.length() > 0 and s.journal == s.f.frontier
  pure def commit(s: S): S =
    if (committable(s)) {
      val out = s.journal.concat(s.f.draft)
      { ...s, journal: out, f: { ...s.f, frontier: out, draft: [] } }
    } else s
  pure def receive(s: S): S =
    if (s.wire.length() < s.journal.length())
      { ...s, wire: s.wire.append(s.journal.nth(s.wire.length())) } else s

  pure def safe(s: S): bool = and {
    s.cuts.forall(c => s.mem.get(c.frame.root) == c.frame.word),
    not(s.live) or s.mem.get(s.f.root) == s.f.word,
    s.pins == s.jobs.keys().fold(Set(), (pins,e) => pins.union(leases(s.jobs.get(e)))),
    s.jobs.keys().forall(e => {
      val j = s.jobs.get(e)
      s.mem.get(j.source.root) == j.source.word and
      not(s.cuts.exists(c => c.frame.root == j.dst)) and
      not(s.live and s.f.root == j.dst) and
      s.jobs.keys().exclude(Set(e)).forall(i => s.jobs.get(i).dst != j.dst and s.jobs.get(i).source.root != j.dst)
    }),
    s.wire.length() <= s.journal.length() and s.wire == s.journal.slice(0,s.wire.length()),
    s.journal.indices().forall(i => s.journal.nth(i) > 0),
    s.wakes.indices().forall(i => s.wakes.indices().forall(j => i == j or s.wakes.nth(i) != s.wakes.nth(j))),
  }
  pure def legalEdge(a: S, b: S): bool = and {
    safe(b),
    b.journal == a.journal or (committable(a) and b.journal == a.journal.concat(a.f.draft)),
    b.wire == a.wire or (a.wire.length() < a.journal.length() and
      b.wire == a.wire.append(a.journal.nth(a.wire.length()))),
    b.wakes == a.wakes or (a.jobs.keys().contains(a.wait) and {
      val j = a.jobs.get(a.wait)
      a.live and j.owner == a.gen and j.phase == "done" and a.f == j.source and
        b.wakes == a.wakes.append(a.wait) and b.f == returned(j)
    }),
  }

  pure def finish(s: S, epoch: int): S = retire(signal(s,key(s.plan,epoch),true),key(s.plan,epoch))
  pure def first(loaded: Logical, p: Physical): S = submit(capture(start(loaded,p)),1,1)
  // Fork again from the child's verified, uncommitted suffix. Replaying the
  // outer and inner cuts restores different RNG, LR and validation cursors.
  pure def nested(loaded: Logical, p: Physical): bool = {
    val parent = first(loaded,p)
    val child = capture(validate(finish(parent,1)))
    val outerCut = cut(start(loaded,p))
    val innerCut = cut(child)
    val repeated = restore(cancel(child),outerCut)
    val discarded = submit(repeated,2,2)
    val again = restore(cancel(discarded),innerCut)
    val drained = finish(again,2)
    val accepted = validate(finish(submit(drained,2,3),3))
    val delivered = receive(receive(commit(accepted)))
    val end = release(release(cancel(delivered),outerCut),innerCut)
    child.f.pos == 1 and repeated.f == base and again.f == child.f and
      not(held(drained,2)) and held(again,2) and drained.wakes == [1] and
      restore(cancel(delivered),outerCut) == cancel(delivered) and safe(delivered) and
      end.journal == [1,3] and end.wire == [1,3] and end.wakes == [1,3] and
      end.pins == Set() and end.jobs.keys() == Set() and pages.forall(page => not(held(end,page)))
  }
  run targetAndBoundaryTest = assert(and {
    preserves(logical,cpu), preserves(logical,metal),
    not(preserves(logical,{ ...metal, regions: [["rotate","storeKV","capture"],["verify"],["commit"]] })),
    not(preserves(logical,{ ...cpu, regions: [["rotate"],["storeKV"],["capture"],["commit"],["verify"]] })),
    not(start(logical,{ ...metal, math: "fast" }).live),
    not(start({ ...logical, tokenizer: 7 },metal).live),
  })
  run nestedMultiShotRefinementTest = assert(Set(cpu,metal).forall(p => nested(logical,p)))
  run modelBindingTest = {
    val tuned = { ...logical, weights: 8 }
    val rebound = { ...metal, source: tuned }
    val current = capture(start(tuned,rebound))
    val saved = cut(start(logical,metal))
    // A mixed cache can contain the old cut. Membership alone cannot restore it.
    val stopped = cancel({ ...current, cuts: current.cuts.union(Set(saved)) })
    assert(and {
      nested(tuned,rebound), nested(recurrence,recurrentPlan),
      not(start(tuned,metal).live), not(start(logical,rebound).live),
      not(start({ ...logical, stateLaw: recurrence.stateLaw },metal).live),
      not(start(recurrence,metal).live),
      restore(stopped,saved) == stopped, restore(stopped,cut(current)).live,
    })
  }

  // Explore all event orders after cancellation and same-cut replay, with two
  // submissions outstanding. Retirement may race signalling, validation and
  // client reads. Every non-stuttering action is irreversible in this suffix.
  pure val old = first(logical,metal)
  pure val replacement = restore(cancel(old),cut(start(logical,metal)))
  pure val overlap = submit(replacement,2,2)
  pure def edges(s: S): Set[S] =
    Set(cancel(s),validate(s),commit(s),receive(s)).union(Set(1,2).fold(Set(),(acc,e) => {
      val k = key(s.plan,e)
      acc.union(Set(signal(s,k,true),signal(s,k,false),retire(s,k)))
    }))
  pure def expand(ss: Set[S]): Set[S] = ss.fold(ss,(acc,s) => acc.union(edges(s)))
  pure val reached = 1.to(9).fold(Set(overlap),(ss,_) => expand(ss))
  run allEventOrdersTest = assert(reached.forall(s =>
    edges(s).subseteq(reached) and edges(s).forall(t => legalEdge(s,t))))
  run cancellationDrainTest = assert(reached.forall(s => {
    val dead = cancel(s)
    val drained = release(finish(finish(dead,1),2),cut(start(logical,metal)))
    not(drained.live) and pages.forall(page => not(held(drained,page)))
  }))
  run independentFailuresTest = {
    val signalled = signal(overlap,key(metal,1),true)
    val fresh = validate(finish(retire(signalled,key(metal,1)),2))
    val published = commit(fresh)
    val rejected = validate(finish(submit(capture(start(logical,cpu)),1,-1),1))
    assert(and {
      capture(old) == old, submit(replacement,1,2) == replacement,
      signal(overlap,key(cpu,1),true) == overlap, retire(signalled,key(metal,2)) == signalled,
      restore(cancel(old),cut(start(logical,cpu))) == cancel(old),
      not(safe({ ...overlap, pins: Set() })),
      not(safe({ ...overlap, mem: overlap.mem.set(0,99) })),
      not(legalEdge(signalled,{ ...signalled, wakes: [1], f: returned(signalled.jobs.get(1)) })),
      not(legalEdge(overlap,{ ...overlap, wire: [2] })),
      not(legalEdge(published,{ ...published, journal: [2,2] })),
      rejected.journal == [] and not(rejected.live) and commit(rejected) == rejected,
    })
  }
}
