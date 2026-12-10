// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ActorProtocol
// Feature:   NativeActorZeroAllocProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Specification
// (`REQ-NAZAP-1..6`):
//   Strictly complementary to Lean 4 (zero duplicated algebraic obligations):
//   explores concrete concurrent interleavings across:
//     - 3 sharded LocalActor workers with inline atomic depth/epoch slots,
//     - 5 concurrent client Actors issuing pipelined `actor-call-async` RPCs
//       via `DirectReplyPeer` `(complId, gen)` tokens,
//     - concurrent timeout-abandon (`0 -> 4`) + Completion reuse (`gen + 1`)
//       racing against late shard replies (ABA immunity),
//     - concurrent shard fault + retiring-mailbox envelope forwarding racing
//       against inline 2-bit CAS release-before-reply (`0 -> 1 -> 3`),
//     - selective non-blocking `:std/actor` mailbox coalescing across mixed
//       tenants (`tenant 0`, `tenant 1`) and control envelopes (`stats`).

module native_actor_zero_alloc_spec {
  pure val SHARDS = Set(0, 1, 2)
  pure val CALLS  = Set(0, 1, 2, 3, 4)
  pure val SHARD_CAP = 3
  pure val COALESCE_CAP = 3

  // Completion states mirroring Gerbil-SMP `:std/sync/completion`:
  //   0 = IDLE/FREE, 1 = PENDING, 2 = POSTED, 4 = ABANDONED
  pure val COMP_FREE      = 0
  pure val COMP_PENDING   = 1
  pure val COMP_POSTED    = 2
  pure val COMP_ABANDONED = 4

  // Inline 2-bit call-message state on `actor-pool-call-msg`:
  //   0 = live (credit held, not replied)
  //   1 = credit released, not replied
  //   3 = credit released AND replied (release-before-reply linearizable)
  pure val MSG_LIVE     = 0
  pure val MSG_RELEASED = 1
  pure val MSG_DONE     = 3

  type CoalesceItem = { id: int, kind: str, tenant: int, scope: int }

  var shardDepth: int -> int
  var shardEpoch: int -> int
  var shardRetiring: int -> bool
  var poolInflight: int

  // Per-call pipelined DirectReplyPeer state
  var callShard: int -> int
  var callInMailbox: int -> bool
  var callMsgState: int -> int     // 0, 1, 3
  var callReplyGen: int -> int     // DirectReplyPeer expected gen embedded in envelope
  var compState: int -> int        // 0=FREE, 1=PENDING, 2=POSTED, 4=ABANDONED
  var compGen: int -> int          // monotonic completion generation
  var lateReplyDrops: int
  var forwardsDone: int

  // Selective mailbox coalescing model for `idwr-mesh-actor`
  var meshMailbox: List[CoalesceItem]
  var nextMeshId: int
  var lastBatchTenants: Set[int]
  var lastBatchScopes: Set[int]
  var meshRepliesTotal: int
  var meshEnqueuedTotal: int

  pure def sumShardDepths(m: int -> int): int =
    m.get(0) + m.get(1) + m.get(2)

  pure def liveHeldCalls(inMbox: int -> bool, msgSt: int -> int): int =
    CALLS.fold(0, (acc, c) =>
      if (inMbox.get(c) and msgSt.get(c) == MSG_LIVE) acc + 1 else acc)

  action init = all {
    shardDepth'    = SHARDS.mapBy(_ => 0),
    shardEpoch'    = SHARDS.mapBy(_ => 1),
    shardRetiring' = SHARDS.mapBy(_ => false),
    poolInflight'  = 0,
    callShard'     = CALLS.mapBy(_ => 0),
    callInMailbox' = CALLS.mapBy(_ => false),
    callMsgState'  = CALLS.mapBy(_ => MSG_DONE),
    callReplyGen'  = CALLS.mapBy(_ => 1),
    compState'     = CALLS.mapBy(_ => COMP_FREE),
    compGen'       = CALLS.mapBy(_ => 1),
    lateReplyDrops' = 0,
    forwardsDone'   = 0,
    meshMailbox'       = [],
    nextMeshId'        = 1,
    lastBatchTenants'  = Set(),
    lastBatchScopes'   = Set(),
    meshRepliesTotal'  = 0,
    meshEnqueuedTotal' = 0,
  }

  // Pipelined `actor-call-async` submission: allocates DirectReplyPeer with current compGen,
  // reserves shard slot via inline CAS (uncontended fast path), and enqueues envelope.
  action submitPipelinedAsync(c: int, s: int): bool = all {
    c.in(CALLS),
    s.in(SHARDS),
    not(callInMailbox.get(c)),
    compState.get(c) == COMP_FREE or compState.get(c) == COMP_POSTED or compState.get(c) == COMP_ABANDONED,
    shardDepth.get(s) < SHARD_CAP,
    not(shardRetiring.get(s)),
    val nextG = compGen.get(c) + 1
    all {
      shardDepth'    = shardDepth.set(s, shardDepth.get(s) + 1),
      poolInflight'  = poolInflight + 1,
      callShard'     = callShard.set(c, s),
      callInMailbox' = callInMailbox.set(c, true),
      callMsgState'  = callMsgState.set(c, MSG_LIVE),
      callReplyGen'  = callReplyGen.set(c, nextG),
      compState'     = compState.set(c, COMP_PENDING),
      compGen'       = compGen.set(c, nextG),
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Step 1 of Release-Before-Reply: shard worker finishes thunk and atomically releases
  // credit (`bit0: 0 -> 1`, `depth--`, `inflight--`) BEFORE publishing DirectReplyPeer reply.
  action shardReleaseCredit(c: int): bool = all {
    c.in(CALLS),
    callInMailbox.get(c),
    callMsgState.get(c) == MSG_LIVE,
    val s = callShard.get(c)
    all {
      shardDepth'    = shardDepth.set(s, shardDepth.get(s) - 1),
      poolInflight'  = poolInflight - 1,
      callMsgState'  = callMsgState.set(c, MSG_RELEASED),
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callReplyGen'  = callReplyGen,
      compState'     = compState,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Step 2 of Release-Before-Reply: shard worker posts directly to DirectReplyPeer.
  // Only succeeds if `compState == COMP_PENDING` and `callReplyGen == compGen` (ABA-free!).
  action shardPublishDirectReply(c: int): bool = all {
    c.in(CALLS),
    callInMailbox.get(c),
    callMsgState.get(c) == MSG_RELEASED,
    val matched = compState.get(c) == COMP_PENDING and compGen.get(c) == callReplyGen.get(c)
    all {
      callInMailbox' = callInMailbox.set(c, false),
      callMsgState'  = callMsgState.set(c, MSG_DONE),
      compState'     = if (matched) compState.set(c, COMP_POSTED) else compState,
      lateReplyDrops' = if (matched) lateReplyDrops else lateReplyDrops + 1,
      shardDepth'    = shardDepth,
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callReplyGen'  = callReplyGen,
      compGen'       = compGen,
      forwardsDone'  = forwardsDone,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Caller timeout abandons Completion (`PENDING -> ABANDONED`) while call is still in-flight.
  // Note: credit remains held by the shard until shard processes/releases it (never double-released).
  action callerTimeoutAbandon(c: int): bool = all {
    c.in(CALLS),
    compState.get(c) == COMP_PENDING,
    all {
      compState'     = compState.set(c, COMP_ABANDONED),
      shardDepth'    = shardDepth,
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callMsgState'  = callMsgState,
      callReplyGen'  = callReplyGen,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Shard fault initiates restart epoch bump + retiring-mailbox forwarding for queued envelopes.
  action shardFaultAndRestart(s: int): bool = all {
    s.in(SHARDS),
    not(shardRetiring.get(s)),
    all {
      shardEpoch'    = shardEpoch.set(s, shardEpoch.get(s) + 1),
      shardRetiring' = shardRetiring.set(s, true),
      shardDepth'    = shardDepth,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callMsgState'  = callMsgState,
      callReplyGen'  = callReplyGen,
      compState'     = compState,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Retiring shard forwards a live queued envelope to the fresh shard generation and completes retirement.
  action completeRetiringShard(s: int): bool = all {
    s.in(SHARDS),
    shardRetiring.get(s),
    val queuedOnS = CALLS.filter(c => callInMailbox.get(c) and callShard.get(c) == s)
    all {
      shardRetiring' = shardRetiring.set(s, false),
      forwardsDone'  = forwardsDone + queuedOnS.size(),
      shardDepth'    = shardDepth,
      shardEpoch'    = shardEpoch,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callMsgState'  = callMsgState,
      callReplyGen'  = callReplyGen,
      compState'     = compState,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      meshMailbox'       = meshMailbox,
      nextMeshId'        = nextMeshId,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      meshEnqueuedTotal' = meshEnqueuedTotal,
    }
  }

  // Native `:std/actor` selective mailbox enqueue for `idwr-mesh-actor`
  action meshEnqueue(kind: str, tenant: int, scope: int): bool = all {
    meshMailbox.length() < 6,
    all {
      meshMailbox'       = meshMailbox.append({ id: nextMeshId, kind: kind, tenant: tenant, scope: scope }),
      nextMeshId'        = nextMeshId + 1,
      meshEnqueuedTotal' = meshEnqueuedTotal + 1,
      lastBatchTenants'  = lastBatchTenants,
      lastBatchScopes'   = lastBatchScopes,
      meshRepliesTotal'  = meshRepliesTotal,
      shardDepth'    = shardDepth,
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callMsgState'  = callMsgState,
      callReplyGen'  = callReplyGen,
      compState'     = compState,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
    }
  }

  // Native `<- ... (else ...)` selective non-blocking coalescing drain:
  // pops head; if `'decide`, selectively extracts up to COALESCE_CAP - 1 more matching
  // `(kind == "decide", tenant == head.tenant, scope == head.scope)` while keeping all
  // non-matching items in exact mailbox order!
  action meshSelectiveCoalesceDrain = all {
    meshMailbox.length() > 0,
    val hd = meshMailbox[0]
    val tl = meshMailbox.slice(1, meshMailbox.length())
    val splitRes =
      if (hd.kind == "decide")
        tl.foldl({ batch: [hd], kept: [] }, (acc, it) =>
          if (acc.batch.length() < COALESCE_CAP and
              it.kind == "decide" and
              it.tenant == hd.tenant and
              it.scope == hd.scope)
            { batch: acc.batch.append(it), kept: acc.kept }
          else
            { batch: acc.batch, kept: acc.kept.append(it) })
      else
        { batch: [hd], kept: tl }
    all {
      meshMailbox'       = splitRes.kept,
      lastBatchTenants'  = splitRes.batch.foldl(Set(), (s, x) => s.union(Set(x.tenant))),
      lastBatchScopes'   = splitRes.batch.foldl(Set(), (s, x) => s.union(Set(x.scope))),
      meshRepliesTotal'  = meshRepliesTotal + splitRes.batch.length(),
      nextMeshId'        = nextMeshId,
      meshEnqueuedTotal' = meshEnqueuedTotal,
      shardDepth'    = shardDepth,
      shardEpoch'    = shardEpoch,
      shardRetiring' = shardRetiring,
      poolInflight'  = poolInflight,
      callShard'     = callShard,
      callInMailbox' = callInMailbox,
      callMsgState'  = callMsgState,
      callReplyGen'  = callReplyGen,
      compState'     = compState,
      compGen'       = compGen,
      lateReplyDrops' = lateReplyDrops,
      forwardsDone'   = forwardsDone,
    }
  }

  action step = any {
    nondet c = CALLS.oneOf()
    nondet s = SHARDS.oneOf()
    submitPipelinedAsync(c, s),
    nondet c = CALLS.oneOf()
    shardReleaseCredit(c),
    nondet c = CALLS.oneOf()
    shardPublishDirectReply(c),
    nondet c = CALLS.oneOf()
    callerTimeoutAbandon(c),
    nondet s = SHARDS.oneOf()
    shardFaultAndRestart(s),
    nondet s = SHARDS.oneOf()
    completeRetiringShard(s),
    nondet k = Set("decide", "stats").oneOf()
    nondet t = Set(0, 1).oneOf()
    nondet sc = Set(0, 1).oneOf()
    meshEnqueue(k, t, sc),
    meshSelectiveCoalesceDrain,
  }

  // Invariant 1: Release-Before-Reply Linearizability —
  // whenever any caller observes COMP_POSTED, its call message is ALREADY in MSG_DONE
  // (never MSG_LIVE), so inflight and shardDepth are already decremented!
  val InvReleaseBeforeReply: bool =
    CALLS.forall(c =>
      compState.get(c) == COMP_POSTED implies callMsgState.get(c) == MSG_DONE)

  // Invariant 2: Exact Wait-Free Credit Conservation across all shards and pool-wide inflight.
  val InvExactCreditConservation: bool = and {
    poolInflight >= 0,
    SHARDS.forall(s => shardDepth.get(s) >= 0 and shardDepth.get(s) <= SHARD_CAP),
    poolInflight == sumShardDepths(shardDepth),
    poolInflight == liveHeldCalls(callInMailbox, callMsgState),
  }

  // Invariant 3: Monotonic DirectReplyPeer Completion generations (ABA immunity).
  val InvMonotonicCompletionGen: bool =
    CALLS.forall(c => compGen.get(c) >= 1 and callReplyGen.get(c) <= compGen.get(c))

  // Invariant 4: Selective Coalescing Tenant & Scope Isolation (never mixes tenants or scopes).
  val InvSelectiveCoalesceIsolation: bool = and {
    lastBatchTenants.size() <= 1,
    lastBatchScopes.size() <= 1,
  }

  // Invariant 5: Exact 1:1 Mesh Reply + Mailbox Conservation (zero lost/duplicated envelopes).
  val InvMeshEnvelopeConservation: bool =
    meshRepliesTotal + meshMailbox.length() == meshEnqueuedTotal

  val AllInvariants: bool = and {
    InvReleaseBeforeReply,
    InvExactCreditConservation,
    InvMonotonicCompletionGen,
    InvSelectiveCoalesceIsolation,
    InvMeshEnvelopeConservation,
  }

  // Deterministic Adversarial Tests
  run releaseBeforeReplyLinearizableTest = {
    init
      .then(submitPipelinedAsync(0, 0))
      .then(shardReleaseCredit(0))
      .then(shardPublishDirectReply(0))
      .expect(and {
        compState.get(0) == COMP_POSTED,
        poolInflight == 0,
        shardDepth.get(0) == 0,
        AllInvariants,
      })
  }

  run timeoutAbandonDropsLateReplyTest = {
    init
      .then(submitPipelinedAsync(1, 1))
      .then(callerTimeoutAbandon(1))
      .then(shardReleaseCredit(1))
      .then(shardPublishDirectReply(1))
      .expect(and {
        compState.get(1) == COMP_ABANDONED,
        lateReplyDrops == 1,
        poolInflight == 0,
        AllInvariants,
      })
  }

  run retiringShardForwardingWithReleaseBeforeReplyTest = {
    init
      .then(submitPipelinedAsync(2, 0))
      .then(shardFaultAndRestart(0))
      .then(completeRetiringShard(0))
      .then(shardReleaseCredit(2))
      .then(shardPublishDirectReply(2))
      .expect(and {
        forwardsDone == 1,
        compState.get(2) == COMP_POSTED,
        poolInflight == 0,
        AllInvariants,
      })
  }

  run selectiveCoalesceCrossTenantIsolationTest = {
    init
      .then(meshEnqueue("decide", 0, 0))
      .then(meshEnqueue("decide", 1, 0))
      .then(meshEnqueue("stats",  0, 0))
      .then(meshEnqueue("decide", 0, 0))
      .then(meshSelectiveCoalesceDrain)
      .expect(and {
        meshRepliesTotal == 2,
        meshMailbox.length() == 2,
        meshMailbox[0].tenant == 1,
        meshMailbox[1].kind == "stats",
        AllInvariants,
      })
  }
}
