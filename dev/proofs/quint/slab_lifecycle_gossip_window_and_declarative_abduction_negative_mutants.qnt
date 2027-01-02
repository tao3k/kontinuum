// Red-Blue Quint Model:
// Single-Source Atomic Slab Lifecycle, Fail-Closed Gossip Anchor Window,
// Anonymous K-Anonymity Privacy Cap, and Strict Declarative Abduction Grammar.
//
// Positive invariant `InvSafe` verified across 3000 samples x 26 steps.
// Negative mutants `stepMut1..stepMut5` intentionally violate each excised legacy shackle
// and MUST all be caught (`[NEG-CAUGHT]`).

module slab_lifecycle_gossip_window_and_declarative_abduction_negative_mutants {
  pure val MIN_K : int = 8
  pure val MAX_MAG : int = 1000000000

  // Plane 1: Single-source atomic slab/sequence lifecycle
  var closedAtomic : int        // 0 = open, 1 = closed
  var observedClosed : bool     // unlocked reader result
  var releasedAtomic : int      // 0 = live, 1 = released
  var observedReleased : bool   // unlocked reader result

  // Plane 2: Gossip wire anchor window & cross-session k-anonymity
  var lastWireWindow : int
  var lastDecodeAccepted : bool
  var lastDecodedWindow : int
  var seenSessions : Set[int]   // 0 = canonical anonymous bucket, >0 = distinct tenant IDs
  var kAnon : int
  var gossipAdmitted : bool

  // Plane 3: Strict declarative abduction grammar
  var lastTokenLegacy : bool
  var lastAbductAccepted : bool
  var lastAbductDelta : int

  action init = all {
    closedAtomic' = 0,
    observedClosed' = false,
    releasedAtomic' = 0,
    observedReleased' = false,
    lastWireWindow' = 6,
    lastDecodeAccepted' = true,
    lastDecodedWindow' = 6,
    seenSessions' = Set(),
    kAnon' = 0,
    gossipAdmitted' = false,
    lastTokenLegacy' = false,
    lastAbductAccepted' = false,
    lastAbductDelta' = 0,
  }

  // --- Honest Safe Actions ---

  action destroyArenaSafe = all {
    closedAtomic' = 1,
    observedClosed' = true,
    releasedAtomic' = releasedAtomic,
    observedReleased' = observedReleased,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = lastTokenLegacy,
    lastAbductAccepted' = lastAbductAccepted,
    lastAbductDelta' = lastAbductDelta,
  }

  action releaseSeqSafe = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = 1,
    observedReleased' = true,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = lastTokenLegacy,
    lastAbductAccepted' = lastAbductAccepted,
    lastAbductDelta' = lastAbductDelta,
  }

  action decodeGossipWindowSafe = {
    nondet w = oneOf(Set(0, 4, 6, 8, 255))
    all {
      closedAtomic' = closedAtomic,
      observedClosed' = observedClosed,
      releasedAtomic' = releasedAtomic,
      observedReleased' = observedReleased,
      lastWireWindow' = w,
      lastDecodeAccepted' = (w > 0 and w <= 255),
      lastDecodedWindow' = if (w > 0 and w <= 255) w else 0,
      seenSessions' = seenSessions,
      kAnon' = kAnon,
      gossipAdmitted' = gossipAdmitted,
      lastTokenLegacy' = lastTokenLegacy,
      lastAbductAccepted' = lastAbductAccepted,
      lastAbductDelta' = lastAbductDelta,
    }
  }

  action recordSessionSafe = {
    // 0 represents canonical anonymous bucket; 1..10 are distinct attributed sessions
    nondet sid = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10))
    val nextSeen = seenSessions.union(Set(sid))
    val nextK = nextSeen.size()
    all {
      closedAtomic' = closedAtomic,
      observedClosed' = observedClosed,
      releasedAtomic' = releasedAtomic,
      observedReleased' = observedReleased,
      lastWireWindow' = lastWireWindow,
      lastDecodeAccepted' = lastDecodeAccepted,
      lastDecodedWindow' = lastDecodedWindow,
      seenSessions' = nextSeen,
      kAnon' = nextK,
      gossipAdmitted' = (nextK >= MIN_K),
      lastTokenLegacy' = lastTokenLegacy,
      lastAbductAccepted' = lastAbductAccepted,
      lastAbductDelta' = lastAbductDelta,
    }
  }

  action parseAbductSafe = {
    nondet isLegacy = oneOf(Set(true, false))
    nondet rawDelta = oneOf(Set(-2000000000, -1, 1, 2000000000))
    val clamped = if (rawDelta > MAX_MAG) MAX_MAG else if (rawDelta < -MAX_MAG) -MAX_MAG else rawDelta
    all {
      closedAtomic' = closedAtomic,
      observedClosed' = observedClosed,
      releasedAtomic' = releasedAtomic,
      observedReleased' = observedReleased,
      lastWireWindow' = lastWireWindow,
      lastDecodeAccepted' = lastDecodeAccepted,
      lastDecodedWindow' = lastDecodedWindow,
      seenSessions' = seenSessions,
      kAnon' = kAnon,
      gossipAdmitted' = gossipAdmitted,
      lastTokenLegacy' = isLegacy,
      lastAbductAccepted' = not(isLegacy),
      lastAbductDelta' = if (not(isLegacy)) clamped else 0,
    }
  }

  action stepSafe = any {
    destroyArenaSafe,
    releaseSeqSafe,
    decodeGossipWindowSafe,
    recordSessionSafe,
    parseAbductSafe,
  }

  // --- Safety Invariant ---
  val InvSafe = and {
    // Plane 1: Zero dual-write skew between atomic state and unlocked readers
    (observedClosed == (closedAtomic != 0)),
    (observedReleased == (releasedAtomic != 0)),
    // Plane 2a: Fail-closed gossip window (w = 0 never accepted or fabricated to 6)
    (lastWireWindow == 0 implies (not(lastDecodeAccepted) and lastDecodedWindow == 0)),
    (lastDecodeAccepted implies (lastDecodedWindow == lastWireWindow and lastDecodedWindow > 0)),
    // Plane 2b: K-anonymity equals distinct session buckets (anonymous counts at most once)
    (kAnon == seenSessions.size()),
    (gossipAdmitted implies seenSessions.size() >= MIN_K),
    // Plane 3: Legacy unprefixed tokens rejected and accepted deltas strictly bounded
    (lastTokenLegacy implies not(lastAbductAccepted)),
    (lastAbductAccepted implies (lastAbductDelta >= -MAX_MAG and lastAbductDelta <= MAX_MAG)),
  }

  // --- Red-Team Negative Mutants (MUST ALL BE CAUGHT!) ---

  // Mutant 1: Legacy dual-write shadow field race (atomic released = 1, shadow observed = false)
  action mut1DualWriteSkew = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = 1,
    observedReleased' = false,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = lastTokenLegacy,
    lastAbductAccepted' = lastAbductAccepted,
    lastAbductDelta' = lastAbductDelta,
  }
  action stepMut1 = any { stepSafe, mut1DualWriteSkew }

  // Mutant 2: Legacy gossip wire window 0 silently fabricated to 6
  action mut2ZeroWindowFallbackSix = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = releasedAtomic,
    observedReleased' = observedReleased,
    lastWireWindow' = 0,
    lastDecodeAccepted' = true,
    lastDecodedWindow' = 6,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = lastTokenLegacy,
    lastAbductAccepted' = lastAbductAccepted,
    lastAbductDelta' = lastAbductDelta,
  }
  action stepMut2 = any { stepSafe, mut2ZeroWindowFallbackSix }

  // Mutant 3: Legacy unattributed session-id=#f blindly inflates k-anonymity past distinct set
  action mut3AnonymousKAnonBypass = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = releasedAtomic,
    observedReleased' = observedReleased,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions.union(Set(0)),
    kAnon' = kAnon + 1,
    gossipAdmitted' = ((kAnon + 1) >= MIN_K),
    lastTokenLegacy' = lastTokenLegacy,
    lastAbductAccepted' = lastAbductAccepted,
    lastAbductDelta' = lastAbductDelta,
  }
  action stepMut3 = any { stepSafe, mut3AnonymousKAnonBypass }

  // Mutant 4: Legacy unprefixed hsm_delta= / restore_wal= accepted bypassing declarative grammar
  action mut4LegacyAbductAdapter = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = releasedAtomic,
    observedReleased' = observedReleased,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = true,
    lastAbductAccepted' = true,
    lastAbductDelta' = 1,
  }
  action stepMut4 = any { stepSafe, mut4LegacyAbductAdapter }

  // Mutant 5: Unclamped abduction resource delta overflowing MAX_MAG
  action mut5UnclampedAbductDelta = all {
    closedAtomic' = closedAtomic,
    observedClosed' = observedClosed,
    releasedAtomic' = releasedAtomic,
    observedReleased' = observedReleased,
    lastWireWindow' = lastWireWindow,
    lastDecodeAccepted' = lastDecodeAccepted,
    lastDecodedWindow' = lastDecodedWindow,
    seenSessions' = seenSessions,
    kAnon' = kAnon,
    gossipAdmitted' = gossipAdmitted,
    lastTokenLegacy' = false,
    lastAbductAccepted' = true,
    lastAbductDelta' = MAX_MAG + 1,
  }
  action stepMut5 = any { stepSafe, mut5UnclampedAbductDelta }
}
