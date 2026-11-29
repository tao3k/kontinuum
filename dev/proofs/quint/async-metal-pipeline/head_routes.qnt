// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module head_routes {
  import structured_row as R from "./structured_row"
  type TableGather = { policy: int, maxMass: int, accumulator: int, zeroGapMass: int, stateOnly: bool }
  type ProducerRole = Representative | Client | Borrow | Solo
  type ProducerJob = (int,ProducerRole)
  type Kind = Dense | Gather | CheckedDense | CheckedGather | IntegerMass(int) | GatheredMass(TableGather)
  pure def checkedGreedy(k: Kind): bool = k==CheckedDense or k==CheckedGather
  // Catalog entries represent qualified binaries for the bound graph/device.
  // order identifies the executed word operations at this concrete pack size.
  type Entry = { binary: int, kind: Kind, order: int, rows: int, cap: int, packTicks: int, deviceTicks: int }
  type Catalog = { bound: R::Context, entries: List[Entry] }

  pure def greedyCap(e:Entry,k:R::Key): int =
    if (e.kind==Gather or e.kind==CheckedGather) e.cap else k.ctx.domain.rows
  pure def rowOrder(e:Entry,k:R::Key): bool = e.order==k.ctx.order and
    (not(checkedGreedy(e.kind)) or k.ctx.domain.rows<=2147483648)
  pure def covers(e: Entry, packed: List[R::Mask]): bool =
    e.rows == packed.length() and e.rows > 0 and e.packTicks >= 0 and e.deviceTicks > 0 and packed.indices().forall(i => {
      val m = packed[i]
      rowOrder(e,m.key) and R::eligible(m,m.key) and
      (match e.kind {
        GatheredMass(q) => m.allowed.size() <= e.cap and q.zeroGapMass >= 0 and q.zeroGapMass <= q.maxMass and
          m.allowed.size()*q.maxMass <= q.accumulator |
        _ => m.allowed.size()<=greedyCap(e,m.key)
      })
    })

  // Entries are in compiler policy order. A common dense entry can cover
  // a wave when a bounded gather cannot cover every row.
  pure def sampler(e: Entry): List[int] = match e.kind {
    IntegerMass(policy) => [policy] | GatheredMass(q) => [q.policy] | _ => []
  }
  pure def selectFor(c: Catalog, active: R::Context, packed: List[R::Mask], policy: List[int]): List[Entry] =
    if (not(R::samePlan(c.bound,active)) or not(packed.indices().forall(i =>
        R::samePlan(packed[i].key.ctx,active)))) []
    else {
      val matches = c.entries.select(e => sampler(e)==policy and checkedGreedy(e.kind)==active.checkedScores and covers(e,packed))
      if (matches.length() == 0) [] else [matches.head()]
    }
  pure def selectEntry(c: Catalog, active: R::Context, packed: List[R::Mask]): List[Entry] =
    selectFor(c,active,packed,[])

  // First-match greedy singleton dispatch on every positive count in a
  // qualified interval. A record matters only when it extends the already
  // covered prefix. Preserve priority even when a later binary is faster.
  pure def singletonChoices(c:Catalog, active:R::Context, k:R::Key, low:int, high:int): List[Entry] = {
    if (low<1 or low>high or high>k.ctx.domain.rows or not(R::samePlan(c.bound,active)) or
        not(R::samePlan(k.ctx,active))) [] else {
      val covered = c.entries.foldl((low-1,[]), (acc,e) => {
        val cap = greedyCap(e,k)
        if (acc._1>=high or cap<=acc._1 or e.rows!=1 or e.packTicks<0 or e.deviceTicks<=0 or
            sampler(e)!=[] or checkedGreedy(e.kind)!=active.checkedScores or not(rowOrder(e,k))) acc
        else (cap,acc._2.append(e))
      })
      if (covered._1<high) [] else covered._2
    }
  }
}
