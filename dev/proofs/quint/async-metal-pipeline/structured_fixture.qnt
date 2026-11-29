// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structured_fixture {
  import structured_row as R from "./structured_row"
  import head_routes as H from "./head_routes"
  import output_domain as D from "./output_domain"
  // Anonymous four-word output head. Each of A's four shards owns one word.
  pure val regular = { incarnation: 1, plan: 7, tokenizer: 3, grammar: 2, facts: 5, root: 1,
    weights: 12, stateLaw: 1, order: 1, checkedScores: false, domain: { rows: 256, mapped: Set((0,253)), controls: Set(252) } }
  // A head with one hole, one reserved token and a partial final word.
  pure val narrow = { ...regular, plan: 8, weights: 19, tokenizer: 4, stateLaw: 2,
    domain: { rows: 73, mapped: Set((0,49),(51,72)), controls: Set(2) } }
  pure def baseline(ctx: R::Context): H::Catalog =
    { bound: ctx, entries: [ { binary: 31, kind: H::Dense, order: ctx.order, rows: 1, cap: 0, packTicks: 1, deviceTicks: 4 },
                             { binary: 32, kind: H::Dense, order: ctx.order, rows: 2, cap: 0, packTicks: 2, deviceTicks: 5 } ] }
  // Synthetic provider for interleaving tests. Issue admits any qualified
  // stored shard; callers may supply their own predicate and device outputs.
  pure def projected(k: R::Key): Set[int] =
    Set((k.step+1)%2,10+(k.step+1)%2,200).filter(t => D::content(k.ctx.domain,t))
  pure def shardBits(k: R::Key, shard: int): Set[int] =
    projected(k).filter(t => t/R::tokenWidth(k) == shard)
  pure def logit(k: R::Key, t: int): int =
    if (t == 70) 9 else if (t == 10*k.row + (k.step+1)%2 or t == 200) 8 else 1
  pure def greedy(k: R::Key, allowed: Set[int]): int = allowed.fold(-1,(best,t) =>
    if (best < 0 or logit(k,t) > logit(k,best) or (logit(k,t) == logit(k,best) and t < best)) t else best)
}
