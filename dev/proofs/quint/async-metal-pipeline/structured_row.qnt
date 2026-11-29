// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structured_row {
  import output_domain as D from "./output_domain"
  // plan interns the lowered graph, shape regime, numeric rules, backend
  // and executable ABI. order pins the concrete reference head expression for
  // this row under that plan. The actor also binds its incarnation and root.
  type Context = { incarnation: int, plan: int, tokenizer: int, grammar: int, facts: int, root: int,
                   weights: int, stateLaw: int, order: int, checkedScores: bool, domain: D::Domain }
  type Key = { ctx: Context, row: int, attempt: int, step: int, lr: int }
  type Mask = { key: Key, words: int, allowed: Set[int] }
  type Origin = { ticket: (int,int,int), ordinal: int, key: Key }
  pure def samePlan(a: Context,b: Context): bool = a.plan == b.plan and a.weights == b.weights and
    a.stateLaw == b.stateLaw and a.tokenizer == b.tokenizer and a.domain == b.domain and a.checkedScores == b.checkedScores
  pure def empty(k: Key): Mask = { key: k, words: D::words(k.ctx.domain), allowed: Set() }
  pure def shards(id: int): Set[int] = if (id == 0) 0.to(3) else 0.to(2)
  pure def tokenWidth(k: Key): int = D::wordsPerShard(k.ctx.domain,shards(k.row).size())*64
  pure def eligible(mask: Mask, current: Key): bool =
    mask.key == current and D::valid(current.ctx.domain) and mask.words == D::words(current.ctx.domain)
      and mask.allowed != Set() and mask.allowed.forall(t => D::content(current.ctx.domain,t))
  pure def sourceAt(ticket: (int,int,int), ordinal: int, k: Key): Origin =
    { ticket: ticket, ordinal: ordinal, key: k }
  pure def source(slot: int, epoch: int, ordinal: int, k: Key): Origin =
    sourceAt((1,slot,epoch),ordinal,k)
  pure def shiftKey(k: Key): Key = k.with("step",k.step+2)
  pure def shiftMask(m: Mask): Mask = m.with("key",shiftKey(m.key))
  pure def shiftOrigin(o: Origin): Origin =
    sourceAt((o.ticket._1,o.ticket._2,o.ticket._3+2),o.ordinal,shiftKey(o.key))
}
