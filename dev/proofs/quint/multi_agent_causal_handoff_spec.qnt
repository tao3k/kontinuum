// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXVI Adversarial Quint Specification:
// Multi-Agent Causal-Contract Handoff Isolation (Cross-Plane Defect M11).

module multi_agent_causal_handoff_spec {
  pure val MAX_ENVELOPE_SLOTS: int = 4
  pure val FACT_DOMAIN: Set[int] = Set(1, 2, 3, 4, 5, 6)

  var worldEpoch: int
  var sealedFacts: Set[int]
  var dirtyFacts: Set[int]
  var acceptedHandoffs: int
  var rejectedHandoffs: int
  var staleHandoffs: int
  var crossAgentPhantoms: int
  var peakPayloadSlots: int

  action init = all {
    worldEpoch' = 1,
    sealedFacts' = Set(1, 2),
    dirtyFacts' = Set(),
    acceptedHandoffs' = 0,
    rejectedHandoffs' = 0,
    staleHandoffs' = 0,
    crossAgentPhantoms' = 0,
    peakPayloadSlots' = 0,
  }

  action receiveEnvelope(envEpoch: int, facts: Set[int], slots: int, verified: bool): bool =
    if (verified and envEpoch == worldEpoch and facts.intersect(dirtyFacts) == Set() and slots <= MAX_ENVELOPE_SLOTS and slots >= 1) {
      all {
        worldEpoch' = worldEpoch,
        sealedFacts' = sealedFacts.union(facts),
        dirtyFacts' = dirtyFacts,
        acceptedHandoffs' = acceptedHandoffs + 1,
        rejectedHandoffs' = rejectedHandoffs,
        staleHandoffs' = staleHandoffs,
        crossAgentPhantoms' = crossAgentPhantoms,
        peakPayloadSlots' = if (slots > peakPayloadSlots) slots else peakPayloadSlots,
      }
    } else {
      all {
        worldEpoch' = worldEpoch,
        sealedFacts' = sealedFacts,
        dirtyFacts' = dirtyFacts,
        acceptedHandoffs' = acceptedHandoffs,
        rejectedHandoffs' = rejectedHandoffs + 1,
        staleHandoffs' = staleHandoffs,
        crossAgentPhantoms' = crossAgentPhantoms,
        peakPayloadSlots' = peakPayloadSlots,
      }
    }

  action externalWorldShift(impacted: Set[int]): bool = {
    val newlyDirty = sealedFacts.intersect(impacted)
    all {
      worldEpoch' = worldEpoch + 1,
      sealedFacts' = sealedFacts.exclude(newlyDirty),
      dirtyFacts' = dirtyFacts.union(newlyDirty),
      acceptedHandoffs' = acceptedHandoffs,
      rejectedHandoffs' = rejectedHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
    }
  }

  action surgicalReverify(target: Set[int]): bool = {
    val cleaned = dirtyFacts.intersect(target)
    all {
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts.union(cleaned),
      dirtyFacts' = dirtyFacts.exclude(cleaned),
      acceptedHandoffs' = acceptedHandoffs,
      rejectedHandoffs' = rejectedHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
    }
  }

  action step = any {
    nondet f = FACT_DOMAIN.oneOf()
    nondet ep = Set(worldEpoch, worldEpoch - 1).oneOf()
    nondet sl = Set(1, 2, 4, 8).oneOf()
    nondet ver = Set(true, false).oneOf()
    receiveEnvelope(ep, Set(f), sl, ver),
    nondet f = FACT_DOMAIN.oneOf()
    externalWorldShift(Set(f)),
    nondet f = FACT_DOMAIN.oneOf()
    surgicalReverify(Set(f)),
  }

  val safetyInvariant: bool = and {
    worldEpoch >= 1,
    staleHandoffs == 0,
    crossAgentPhantoms == 0,
    peakPayloadSlots <= MAX_ENVELOPE_SLOTS,
    sealedFacts.intersect(dirtyFacts) == Set(),
  }

  run staleWorldEnvelopeRejectedTest =
    init
      .then(externalWorldShift(Set(1)))
      .then(receiveEnvelope(1, Set(3), 2, true))
      .expect(safetyInvariant and rejectedHandoffs == 1 and not(3.in(sealedFacts)))

  run dirtyConeEnvelopeRejectedTest =
    init
      .then(externalWorldShift(Set(1)))
      .then(receiveEnvelope(2, Set(1, 3), 2, true))
      .expect(safetyInvariant and rejectedHandoffs == 1 and not(3.in(sealedFacts)))

  run oversizedTranscriptDumpRejectedTest =
    init
      .then(receiveEnvelope(1, Set(3), 16, true))
      .expect(safetyInvariant and rejectedHandoffs == 1 and peakPayloadSlots <= MAX_ENVELOPE_SLOTS)

  run unverifiedEnvelopeRejectedTest =
    init
      .then(receiveEnvelope(1, Set(4), 2, false))
      .expect(safetyInvariant and rejectedHandoffs == 1 and not(4.in(sealedFacts)))

  run surgicalReverifyRestoresHandoffAcceptanceTest =
    init
      .then(externalWorldShift(Set(1)))
      .then(surgicalReverify(Set(1)))
      .then(receiveEnvelope(2, Set(1, 5), 3, true))
      .expect(safetyInvariant and acceptedHandoffs == 1 and 5.in(sealedFacts) and dirtyFacts == Set())

  run cleanConeHandoffProceedsDuringUnrelatedDriftTest =
    init
      .then(externalWorldShift(Set(1)))
      .then(receiveEnvelope(2, Set(2, 6), 2, true))
      .expect(safetyInvariant and acceptedHandoffs == 1 and 6.in(sealedFacts) and dirtyFacts == Set(1))
}
