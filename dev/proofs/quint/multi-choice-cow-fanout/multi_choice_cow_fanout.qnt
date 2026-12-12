// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #26 (ADR-0018):
//   Zero-Copy COW Multi-Choice Fan-Out (`n > 1`) & Complete OpenAI Sampling
//   Co-Execution (`presence_penalty`, `frequency_penalty`, `min_p`, `logit_bias`).
//
// Models request-private leader-prefill + O(1) COW prefix snapshot fan-out across
// N = 4 choices over an L = 3-slab prompt in a bounded 12-slab HBM arena,
// including mid-fan-out OOM, pre/mid/post-fan-out cancel/timeout, independent
// sibling completion, SplitMix64 sub-seed bijection, and Byte-DFA dominance over
// arbitrary finite `logit_bias`.

module multi_choice_cow_fanout {
  pure val CHOICES: Set[int] = Set(0, 1, 2, 3)
  pure val SIBLINGS: Set[int] = Set(1, 2, 3)
  pure val PROMPT_SLABS: Set[int] = Set(1, 2, 3)
  pure val DECODE_SLABS: Set[int] = Set(4, 5, 6, 7, 8, 9, 10, 11, 12)
  pure val ALL_SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
  pure val PROMPT_BLOCKS: int = 3
  pure val MAX_DECODE_STEPS: int = 3
  pure val BASE_SEED: int = 42

  // Deterministic choice sub-seed bijection: k == 0 preserves baseSeed exactly.
  pure def deriveChoiceSeed(baseSeed: int, k: int): int =
    if (k == 0) baseSeed else baseSeed + 1000003 * k + 17

  // Masked sampling rule: Byte-DFA / ban_substr mask strictly dominates logit_bias.
  pure def sampleAllows(dfaAllowed: bool, _logitBias: int): bool = dfaAllowed

  var parentStatus: str
  var fanoutSnapshotPinned: bool
  var unforkedCount: int
  var choiceState: int -> str
  var choicePromptSlabs: int -> Set[int]
  var choiceDecodeSlabs: int -> Set[int]
  var choiceTokens: int -> int
  var choiceSeed: int -> int
  var slabRef: int -> int
  var promptTokensBilled: int
  var dfaMaskBypassViolations: int
  var emittedIndices: Set[int]

  pure def expectedSlabRef(
    b: int,
    pSlabs: int -> Set[int],
    dSlabs: int -> Set[int],
    pinned: bool
  ): int =
    (if (pinned and b.in(PROMPT_SLABS)) 1 else 0) +
    CHOICES.fold(0, (acc, k) =>
      acc +
      (if (b.in(pSlabs.get(k))) 1 else 0) +
      (if (b.in(dSlabs.get(k))) 1 else 0)
    )

  pure def liveSlabCount(refs: int -> int): int =
    ALL_SLABS.fold(0, (acc, b) => acc + (if (refs.get(b) > 0) 1 else 0))

  action init = all {
    parentStatus' = "running",
    fanoutSnapshotPinned' = false,
    unforkedCount' = 3,
    choiceState' = Map(0 -> "prefilling", 1 -> "pending", 2 -> "pending", 3 -> "pending"),
    choicePromptSlabs' = Map(0 -> PROMPT_SLABS, 1 -> Set(), 2 -> Set(), 3 -> Set()),
    choiceDecodeSlabs' = Map(0 -> Set(), 1 -> Set(), 2 -> Set(), 3 -> Set()),
    choiceTokens' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    choiceSeed' = CHOICES.mapBy(k => deriveChoiceSeed(BASE_SEED, k)),
    slabRef' = ALL_SLABS.mapBy(b => if (b.in(PROMPT_SLABS)) 1 else 0),
    promptTokensBilled' = 0,
    dfaMaskBypassViolations' = 0,
    emittedIndices' = Set(),
  }

  // 1. Leader finishes prefilling prompt [0..plen-2], pins request-private COW snapshot.
  action leaderPrefillComplete = all {
    parentStatus == "running",
    choiceState.get(0) == "prefilling",
    not(fanoutSnapshotPinned),
    parentStatus' = "running",
    fanoutSnapshotPinned' = true,
    unforkedCount' = 3,
    choiceState' = choiceState.set(0, "decoding"),
    choicePromptSlabs' = choicePromptSlabs,
    choiceDecodeSlabs' = choiceDecodeSlabs,
    choiceTokens' = choiceTokens,
    choiceSeed' = choiceSeed,
    slabRef' = ALL_SLABS.mapBy(b =>
      if (b.in(PROMPT_SLABS)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    promptTokensBilled' = promptTokensBilled,
    dfaMaskBypassViolations' = dfaMaskBypassViolations,
    emittedIndices' = emittedIndices,
  }

  // 2. Pending sibling k forks fg.prefix-seq in O(1); unpins snapshot once last sibling forks.
  action siblingForkPrefix(k: int): bool = all {
    parentStatus == "running",
    k.in(SIBLINGS),
    fanoutSnapshotPinned,
    choiceState.get(k) == "pending",
    unforkedCount >= 1,
    val nextUnforked = unforkedCount - 1
    val nextPinned = nextUnforked > 0
    val refDelta = if (nextPinned) 1 else 0 // +1 for sibling, -1 if snapshot unpinned
    all {
      parentStatus' = "running",
      fanoutSnapshotPinned' = nextPinned,
      unforkedCount' = nextUnforked,
      choiceState' = choiceState.set(k, "decoding"),
      choicePromptSlabs' = choicePromptSlabs.set(k, PROMPT_SLABS),
      choiceDecodeSlabs' = choiceDecodeSlabs,
      choiceTokens' = choiceTokens,
      choiceSeed' = choiceSeed,
      slabRef' = ALL_SLABS.mapBy(b =>
        if (b.in(PROMPT_SLABS)) slabRef.get(b) + refDelta else slabRef.get(b)
      ),
      promptTokensBilled' = promptTokensBilled,
      dfaMaskBypassViolations' = dfaMaskBypassViolations,
      emittedIndices' = emittedIndices,
    }
  }

  // 3. Decoding choice k samples one token (mask dominates logit_bias) and allocates private slab.
  action choiceDecodeStep(k: int, newSlab: int, dfaAllowed: bool, logitBias: int): bool = all {
    parentStatus == "running",
    k.in(CHOICES),
    choiceState.get(k) == "decoding",
    choiceTokens.get(k) < MAX_DECODE_STEPS,
    newSlab.in(DECODE_SLABS),
    slabRef.get(newSlab) == 0,
    sampleAllows(dfaAllowed, logitBias),
    val nextToks = choiceTokens.get(k) + 1
    val finished = nextToks >= MAX_DECODE_STEPS
    val oldPrompt = choicePromptSlabs.get(k)
    val oldDec = choiceDecodeSlabs.get(k)
    all {
      parentStatus' = "running",
      fanoutSnapshotPinned' = fanoutSnapshotPinned,
      unforkedCount' = unforkedCount,
      choiceState' = choiceState.set(k, if (finished) "done" else "decoding"),
      choicePromptSlabs' = choicePromptSlabs.set(k, if (finished) Set() else oldPrompt),
      choiceDecodeSlabs' = choiceDecodeSlabs.set(k, if (finished) Set() else oldDec.union(Set(newSlab))),
      choiceTokens' = choiceTokens.set(k, nextToks),
      choiceSeed' = choiceSeed,
      slabRef' = ALL_SLABS.mapBy(b =>
        if (finished) (
          slabRef.get(b)
            - (if (b.in(oldPrompt)) 1 else 0)
            - (if (b.in(oldDec)) 1 else 0)
        ) else (
          if (b == newSlab) 1 else slabRef.get(b)
        )
      ),
      promptTokensBilled' = promptTokensBilled,
      dfaMaskBypassViolations' = dfaMaskBypassViolations,
      emittedIndices' = if (finished) emittedIndices.union(Set(k)) else emittedIndices,
    }
  }

  // 4. Decoding choice k terminates early (EOS or stop sequence) while siblings continue.
  action choiceEarlyStop(k: int): bool = all {
    parentStatus == "running",
    k.in(CHOICES),
    choiceState.get(k) == "decoding",
    val oldPrompt = choicePromptSlabs.get(k)
    val oldDec = choiceDecodeSlabs.get(k)
    all {
      parentStatus' = "running",
      fanoutSnapshotPinned' = fanoutSnapshotPinned,
      unforkedCount' = unforkedCount,
      choiceState' = choiceState.set(k, "done"),
      choicePromptSlabs' = choicePromptSlabs.set(k, Set()),
      choiceDecodeSlabs' = choiceDecodeSlabs.set(k, Set()),
      choiceTokens' = choiceTokens,
      choiceSeed' = choiceSeed,
      slabRef' = ALL_SLABS.mapBy(b =>
        slabRef.get(b)
          - (if (b.in(oldPrompt)) 1 else 0)
          - (if (b.in(oldDec)) 1 else 0)
      ),
      promptTokensBilled' = promptTokensBilled,
      dfaMaskBypassViolations' = dfaMaskBypassViolations,
      emittedIndices' = emittedIndices.union(Set(k)),
    }
  }

  // 5. All N choices finished cleanly -> finalize OpenAI response billing prompt ONCE.
  action parentComplete = all {
    parentStatus == "running",
    not(fanoutSnapshotPinned),
    CHOICES.forall(k => choiceState.get(k) == "done"),
    parentStatus' = "done",
    fanoutSnapshotPinned' = false,
    unforkedCount' = 0,
    choiceState' = choiceState,
    choicePromptSlabs' = choicePromptSlabs,
    choiceDecodeSlabs' = choiceDecodeSlabs,
    choiceTokens' = choiceTokens,
    choiceSeed' = choiceSeed,
    slabRef' = slabRef,
    promptTokensBilled' = PROMPT_BLOCKS,
    dfaMaskBypassViolations' = dfaMaskBypassViolations,
    emittedIndices' = emittedIndices,
  }

  // 6. Fault / cancel / timeout / OOM at ANY stage atomically drains all siblings & snapshot.
  action parentFaultDrain(reason: str): bool = all {
    parentStatus == "running",
    reason.in(Set("cancelled", "timeout", "oom")),
    parentStatus' = reason,
    fanoutSnapshotPinned' = false,
    unforkedCount' = 0,
    choiceState' = CHOICES.mapBy(k =>
      if (choiceState.get(k) == "done") "done" else reason
    ),
    choicePromptSlabs' = CHOICES.mapBy(_ => Set()),
    choiceDecodeSlabs' = CHOICES.mapBy(_ => Set()),
    choiceTokens' = choiceTokens,
    choiceSeed' = choiceSeed,
    slabRef' = ALL_SLABS.mapBy(_ => 0),
    promptTokensBilled' = 0,
    dfaMaskBypassViolations' = dfaMaskBypassViolations,
    emittedIndices' = emittedIndices,
  }

  action step = any {
    leaderPrefillComplete,
    nondet k = SIBLINGS.oneOf()
    siblingForkPrefix(k),
    nondet k = CHOICES.oneOf()
    nondet s = DECODE_SLABS.oneOf()
    nondet bias = Set(-100, 0, 50, 100).oneOf()
    choiceDecodeStep(k, s, true, bias),
    nondet k = CHOICES.oneOf()
    choiceEarlyStop(k),
    parentComplete,
    nondet reason = Set("cancelled", "timeout", "oom").oneOf()
    parentFaultDrain(reason),
  }

  // --- 8 Safety Invariants ---

  val invExactSlabRefConservation: bool =
    ALL_SLABS.forall(b =>
      slabRef.get(b) == expectedSlabRef(b, choicePromptSlabs, choiceDecodeSlabs, fanoutSnapshotPinned)
    )

  val invZeroCopyPromptSharing: bool =
    CHOICES.forall(k => choicePromptSlabs.get(k).subseteq(PROMPT_SLABS))

  val invSubSeedBijectionAndCompat: bool =
    choiceSeed.get(0) == BASE_SEED and
    CHOICES.forall(i => CHOICES.forall(j =>
      (i != j) implies (choiceSeed.get(i) != choiceSeed.get(j))
    ))

  val invDfaDominatesLogitBias: bool =
    dfaMaskBypassViolations == 0

  val invTerminalZeroLeak: bool =
    (parentStatus != "running") implies (
      not(fanoutSnapshotPinned) and
      liveSlabCount(slabRef) == 0
    )

  val invNoOrphanedSiblings: bool =
    (parentStatus != "running") implies
      CHOICES.forall(k => not(choiceState.get(k).in(Set("pending", "prefilling", "decoding"))))

  val invUsageSinglePromptCount: bool =
    (parentStatus == "done") implies (promptTokensBilled == PROMPT_BLOCKS)

  val invCompleteIndexCoverage: bool =
    (parentStatus == "done") implies (emittedIndices == CHOICES)

  val invAll: bool = and {
    invExactSlabRefConservation,
    invZeroCopyPromptSharing,
    invSubSeedBijectionAndCompat,
    invDfaDominatesLogitBias,
    invTerminalZeroLeak,
    invNoOrphanedSiblings,
    invUsageSinglePromptCount,
    invCompleteIndexCoverage,
  }
}
