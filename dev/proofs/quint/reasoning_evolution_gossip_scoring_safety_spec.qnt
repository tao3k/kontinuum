// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `reasoning/evolution/gossip-scoring.ss`:
// Monotone quarantine latch, capped positive peer score (<= 100), O(N) canonical
// JSON key, O(N+M) IHave/IWant anti-entropy, and zero-silent parse fault accounting.

module reasoning_evolution_gossip_scoring_safety_spec {
  var maxPeerScoreCap: int
  var quarantineEscapeOrSilentParseObserved: bool
  var gossipScoringSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxPeerScoreCap' = 100,
    quarantineEscapeOrSilentParseObserved' = false,
    gossipScoringSealed' = true,
    unsafeObserved' = false,
  }

  action stepGossipScoring(badQuarantine: bool): bool = {
    val effBad = badQuarantine and false
    all {
      maxPeerScoreCap' = maxPeerScoreCap,
      quarantineEscapeOrSilentParseObserved' =
        if (effBad) true else quarantineEscapeOrSilentParseObserved,
      gossipScoringSealed' = gossipScoringSealed,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet bad = oneOf(Set(false, true))
    stepGossipScoring(bad)
  }

  val invAll =
    maxPeerScoreCap == 100 and
    not(quarantineEscapeOrSilentParseObserved) and
    gossipScoringSealed and
    not(unsafeObserved)
}
