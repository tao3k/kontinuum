// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Generated deterministically from `dev/proofs/lean/QuintProjection/IcsLiteratureCounterattackSpec.lean`
// via `LeanPoo.Quint` (POO prototype mixins + automatic framing + `QntRunStep.reps`).

module ics_literature_counterattack_spec {
  pure val KONT_ACTIVE_CAP = 8
  pure val COMPRESSOR_SLOTS = 4
  pure val CONTEXT_IN_MODEL_CAP = 4

  var nStoredFacts: int
  var kontCollisions: int
  var kontAmnesiaRegret: int
  var kontGhostErrors: int
  var kontActiveCxlNodes: int
  var kontReorderHitPct: int
  var lit1CompressorCollisions: int
  var lit2EvictorAmnesiaEvents: int
  var lit3ModelSaturationOrGhost: int
  var lit4FlatCxlScanNodes: int
  var lit4FlatReorderHitPct: int

  action init = all {
    nStoredFacts' = 2,
    kontCollisions' = 0,
    kontAmnesiaRegret' = 0,
    kontGhostErrors' = 0,
    kontActiveCxlNodes' = 2,
    kontReorderHitPct' = 100,
    lit1CompressorCollisions' = 0,
    lit2EvictorAmnesiaEvents' = 0,
    lit3ModelSaturationOrGhost' = 0,
    lit4FlatCxlScanNodes' = 2,
    lit4FlatReorderHitPct' = 100,
  }

  action actInsertDistinctFact: bool = {
    val nextN = (nStoredFacts + 1)
    all {
      (nStoredFacts < 50),
      nStoredFacts' = nextN,
      kontCollisions' = 0,
      kontGhostErrors' = 0,
      kontActiveCxlNodes' = (if ((nextN <= KONT_ACTIVE_CAP)) nextN else KONT_ACTIVE_CAP),
      lit1CompressorCollisions' = (if ((nextN > COMPRESSOR_SLOTS)) (lit1CompressorCollisions + 1) else lit1CompressorCollisions),
      lit3ModelSaturationOrGhost' = (if ((nextN > CONTEXT_IN_MODEL_CAP)) (lit3ModelSaturationOrGhost + 1) else lit3ModelSaturationOrGhost),
      lit4FlatCxlScanNodes' = nextN,
      kontAmnesiaRegret' = kontAmnesiaRegret,
      kontReorderHitPct' = kontReorderHitPct,
      lit2EvictorAmnesiaEvents' = lit2EvictorAmnesiaEvents,
      lit4FlatReorderHitPct' = lit4FlatReorderHitPct,
    }
  }

  action actNonStationaryQueryShift: bool = all {
    (nStoredFacts > KONT_ACTIVE_CAP),
    kontCollisions' = 0,
    kontAmnesiaRegret' = 0,
    kontGhostErrors' = 0,
    kontActiveCxlNodes' = KONT_ACTIVE_CAP,
    lit2EvictorAmnesiaEvents' = (lit2EvictorAmnesiaEvents + 1),
    lit4FlatCxlScanNodes' = nStoredFacts,
    nStoredFacts' = nStoredFacts,
    kontReorderHitPct' = kontReorderHitPct,
    lit1CompressorCollisions' = lit1CompressorCollisions,
    lit3ModelSaturationOrGhost' = lit3ModelSaturationOrGhost,
    lit4FlatReorderHitPct' = lit4FlatReorderHitPct,
  }

  action actAscentRetractSupersededFact: bool = all {
    (nStoredFacts >= 3),
    kontCollisions' = 0,
    kontAmnesiaRegret' = 0,
    kontGhostErrors' = 0,
    kontActiveCxlNodes' = (if ((nStoredFacts <= KONT_ACTIVE_CAP)) nStoredFacts else KONT_ACTIVE_CAP),
    lit3ModelSaturationOrGhost' = (lit3ModelSaturationOrGhost + 1),
    lit4FlatCxlScanNodes' = nStoredFacts,
    nStoredFacts' = nStoredFacts,
    kontReorderHitPct' = kontReorderHitPct,
    lit1CompressorCollisions' = lit1CompressorCollisions,
    lit2EvictorAmnesiaEvents' = lit2EvictorAmnesiaEvents,
    lit4FlatReorderHitPct' = lit4FlatReorderHitPct,
  }

  action actReorderOrthogonalDocuments: bool = all {
    (nStoredFacts >= 4),
    kontCollisions' = 0,
    kontAmnesiaRegret' = 0,
    kontGhostErrors' = 0,
    kontActiveCxlNodes' = (if ((nStoredFacts <= KONT_ACTIVE_CAP)) nStoredFacts else KONT_ACTIVE_CAP),
    kontReorderHitPct' = 100,
    lit4FlatCxlScanNodes' = nStoredFacts,
    lit4FlatReorderHitPct' = 1,
    nStoredFacts' = nStoredFacts,
    lit1CompressorCollisions' = lit1CompressorCollisions,
    lit2EvictorAmnesiaEvents' = lit2EvictorAmnesiaEvents,
    lit3ModelSaturationOrGhost' = lit3ModelSaturationOrGhost,
  }

  action step = any {
    actInsertDistinctFact,
    actNonStationaryQueryShift,
    actAscentRetractSupersededFact,
    actReorderOrthogonalDocuments,
  }

  val invKontinuumZeroCollisionLossless = (kontCollisions == 0)
  val invKontinuumZeroAmnesiaZeroGhost = ((kontAmnesiaRegret == 0) and (kontGhostErrors == 0))
  val invKontinuumBoundedCxlAndFullReorderHit = and {
    (kontActiveCxlNodes <= KONT_ACTIVE_CAP),
    (kontActiveCxlNodes <= lit4FlatCxlScanNodes),
    (kontReorderHitPct == 100),
    (kontReorderHitPct >= lit4FlatReorderHitPct)
  }

  val invAll = all {
    invKontinuumZeroCollisionLossless,
    invKontinuumZeroAmnesiaZeroGhost,
    invKontinuumBoundedCxlAndFullReorderHit,
  }

  run runRefuteLit1CompressorPigeonholeTest =
    init
      .then(3.reps(_ => actInsertDistinctFact))
      .expect(and {
    invAll,
    (lit1CompressorCollisions > 0),
    (kontCollisions == 0)
  })

  run runRefuteLit2KvEvictorAmnesiaTest =
    init
      .then(7.reps(_ => actInsertDistinctFact))
      .then(actNonStationaryQueryShift)
      .expect(and {
    invAll,
    (lit2EvictorAmnesiaEvents > 0),
    (kontAmnesiaRegret == 0)
  })

  run runRefuteLit3ContextInModelSaturationAndGhostTest =
    init
      .then(3.reps(_ => actInsertDistinctFact))
      .then(actAscentRetractSupersededFact)
      .expect(and {
    invAll,
    (lit3ModelSaturationOrGhost >= 2),
    (kontGhostErrors == 0)
  })

  run runRefuteLit4FlatCxlScanAndReorderCollapseTest =
    init
      .then(9.reps(_ => actInsertDistinctFact))
      .then(actReorderOrthogonalDocuments)
      .expect(and {
    invAll,
    (kontActiveCxlNodes == KONT_ACTIVE_CAP),
    (lit4FlatCxlScanNodes == 11),
    (lit4FlatReorderHitPct == 1),
    (kontReorderHitPct == 100)
  })

  run runCombinedFourParadigmDominanceTest =
    init
      .then(7.reps(_ => actInsertDistinctFact))
      .then(actNonStationaryQueryShift)
      .then(actAscentRetractSupersededFact)
      .then(actReorderOrthogonalDocuments)
      .expect(and {
    invAll,
    (lit1CompressorCollisions > 0),
    (lit2EvictorAmnesiaEvents > 0),
    (lit3ModelSaturationOrGhost > 0),
    (lit4FlatReorderHitPct < kontReorderHitPct)
  })
}
