// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `bpe_tokenizer_utf8_and_fanout.qnt` (ADR-0047).
// Verifies that all 5 targeted bug-injection mutants break their respective
// safety invariants and are caught fail-closed.

module bpe_tokenizer_utf8_and_fanout_adversarial {
  import bpe_tokenizer_utf8_and_fanout.* from "./bpe_tokenizer_utf8_and_fanout"

  // Mutant 1: Accept 2-byte UTF-8 lead without validating continuation byte
  action mutUtf8SkipCont: bool = all {
    utf8LastLen' = 2,
    utf8LastConsumed' = 2,
    utf8BadContAccepted' = true,
    htLastProbes' = htLastProbes,
    specialBitset' = specialBitset,
    specialMissed' = specialMissed,
    bpeLastEmitted' = bpeLastEmitted,
    bpeLastMaxIds' = bpeLastMaxIds,
    fanoutClaimedSlots' = fanoutClaimedSlots,
    fanoutOverlapDetected' = fanoutOverlapDetected,
    stepCount' = stepCount + 1,
  }

  // Mutant 2: Unbounded open-addressing probe loops past HT_CAP on full table
  action mutHtUnboundedProbe: bool = all {
    utf8BadContAccepted' = utf8BadContAccepted,
    utf8LastConsumed' = utf8LastConsumed,
    utf8LastLen' = utf8LastLen,
    htLastProbes' = HT_CAP + 1,
    specialBitset' = specialBitset,
    specialMissed' = specialMissed,
    bpeLastEmitted' = bpeLastEmitted,
    bpeLastMaxIds' = bpeLastMaxIds,
    fanoutClaimedSlots' = fanoutClaimedSlots,
    fanoutOverlapDetected' = fanoutOverlapDetected,
    stepCount' = stepCount + 1,
  }

  // Mutant 3: Legacy `text[i] == '<'` guard misses '[INST]' (tag 2)
  action mutSpecialLtOnly: bool = all {
    utf8BadContAccepted' = utf8BadContAccepted,
    utf8LastConsumed' = utf8LastConsumed,
    utf8LastLen' = utf8LastLen,
    htLastProbes' = htLastProbes,
    specialBitset' = Set(1), // only '<'
    specialMissed' = true,
    bpeLastEmitted' = bpeLastEmitted,
    bpeLastMaxIds' = bpeLastMaxIds,
    fanoutClaimedSlots' = fanoutClaimedSlots,
    fanoutOverlapDetected' = fanoutOverlapDetected,
    stepCount' = stepCount + 1,
  }

  // Mutant 4: Skip `emitted > max_ids` clamp in `bpe_encode_chunk`
  action mutBpeExceedMaxIds: bool = all {
    utf8BadContAccepted' = utf8BadContAccepted,
    utf8LastConsumed' = utf8LastConsumed,
    utf8LastLen' = utf8LastLen,
    htLastProbes' = htLastProbes,
    specialBitset' = specialBitset,
    specialMissed' = specialMissed,
    bpeLastEmitted' = 12,
    bpeLastMaxIds' = 4,
    fanoutClaimedSlots' = fanoutClaimedSlots,
    fanoutOverlapDetected' = fanoutOverlapDetected,
    stepCount' = stepCount + 1,
  }

  // Mutant 5: Two fan-out workers write into overlapping flat s32vector slice
  action mutFanoutSliceOverlap: bool = all {
    utf8BadContAccepted' = utf8BadContAccepted,
    utf8LastConsumed' = utf8LastConsumed,
    utf8LastLen' = utf8LastLen,
    htLastProbes' = htLastProbes,
    specialBitset' = specialBitset,
    specialMissed' = specialMissed,
    bpeLastEmitted' = bpeLastEmitted,
    bpeLastMaxIds' = bpeLastMaxIds,
    fanoutClaimedSlots' = Set(5),
    fanoutOverlapDetected' = true,
    stepCount' = stepCount + 1,
  }

  run catchUtf8SkipContTest =
    init.then(mutUtf8SkipCont).expect(not(invUtf8ContSafe))

  run catchHtUnboundedProbeTest =
    init.then(mutHtUnboundedProbe).expect(not(invHtProbeBounded))

  run catchSpecialLtOnlyTest =
    init.then(mutSpecialLtOnly).expect(not(invSpecialDispatchComplete))

  run catchBpeExceedMaxIdsTest =
    init.then(mutBpeExceedMaxIds).expect(not(invBpeEmitClamped))

  run catchFanoutSliceOverlapTest =
    init.then(mutFanoutSliceOverlap).expect(not(invFanoutSlicesDisjoint))
}
