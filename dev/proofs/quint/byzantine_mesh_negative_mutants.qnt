// byzantine_mesh_negative_mutants.qnt
// -----------------------------------------------------------------------------
// Formal Red-Blue Negative Mutation Suite (`[NEG-CAUGHT]`) for
// `byzantine_proof_carrying_epistemic_mesh_spec.qnt`.
//
// Each module injects ONE surgical fault into the Byzantine Proof-Carrying
// CRDT Epistemic Mesh transition rules while keeping the exact safety
// invariants (`invAllSafety`) intact. Every mutant MUST produce a
// counterexample violation under `quint run --main=<mutant> --invariant=invAllSafety`.

module neg_phantom_bitset_trust {
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val VSYNC_FRAME_US = 8333
  type AdmittedEntry = { h: int, cap: bool, rev: int }

  var nodeA: Set[AdmittedEntry]
  var minRevEpoch: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    minRevEpoch' = 1,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // FAULT [NEG-1]: Trusts wire `claimedBits` without locally verified capsules!
  action step = {
    nondet claimed = Set(Set(90, 91), Set(1, 92)).oneOf()
    all {
      nodeA' = nodeA.union(claimed.map(h => { h: h, cap: true, rev: minRevEpoch })),
      minRevEpoch' = minRevEpoch,
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  val invAllSafety: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeA.forall(e => e.cap),
    nodeA.forall(e => e.rev >= minRevEpoch),
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }
}

module neg_missing_cap_confinement {
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val VSYNC_FRAME_US = 8333
  type AdmittedEntry = { h: int, cap: bool, rev: int }

  var nodeA: Set[AdmittedEntry]
  var minRevEpoch: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    minRevEpoch' = 1,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // FAULT [NEG-2]: Drops `capConfined` check during admission!
  action step = {
    nondet h = Set(1, 2).oneOf()
    nondet capOk = Set(true, false).oneOf()
    val admitted = SOUND_HASHES.contains(h) and (1 >= minRevEpoch)
    all {
      nodeA' = if (admitted) nodeA.union(Set({ h: h, cap: capOk, rev: minRevEpoch })) else nodeA,
      minRevEpoch' = minRevEpoch,
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  val invAllSafety: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeA.forall(e => e.cap),
    nodeA.forall(e => e.rev >= minRevEpoch),
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }
}

module neg_stale_revocation_replay {
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val VSYNC_FRAME_US = 8333
  type AdmittedEntry = { h: int, cap: bool, rev: int }

  var nodeA: Set[AdmittedEntry]
  var minRevEpoch: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    minRevEpoch' = 2,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // FAULT [NEG-3]: Drops `revEpoch >= minRevEpoch` replay fence!
  action step = {
    nondet h = Set(1, 2).oneOf()
    nondet rev = Set(0, 1, 2).oneOf()
    val admitted = SOUND_HASHES.contains(h)
    all {
      nodeA' = if (admitted) nodeA.union(Set({ h: h, cap: true, rev: rev })) else nodeA,
      minRevEpoch' = minRevEpoch,
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  val invAllSafety: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeA.forall(e => e.cap),
    nodeA.forall(e => e.rev >= minRevEpoch),
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }
}

module neg_unclamped_dos_burst {
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val VSYNC_FRAME_US = 8333
  type AdmittedEntry = { h: int, cap: bool, rev: int }

  var nodeA: Set[AdmittedEntry]
  var minRevEpoch: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    minRevEpoch' = 1,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // FAULT [NEG-4]: Omits `MAX_VERIFY_BUDGET_US` clamp on adversarial flood!
  action step = {
    nondet burst = Set(100, 50000).oneOf()
    nondet fg = Set(1200, 3500).oneOf()
    all {
      nodeA' = nodeA,
      minRevEpoch' = minRevEpoch,
      lastFrameVerifyUs' = burst,
      lastFrameFgUs' = fg
    }
  }

  val invAllSafety: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeA.forall(e => e.cap),
    nodeA.forall(e => e.rev >= minRevEpoch),
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }
}

module neg_revocation_bump_retains_stale {
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val VSYNC_FRAME_US = 8333
  type AdmittedEntry = { h: int, cap: bool, rev: int }

  var nodeA: Set[AdmittedEntry]
  var minRevEpoch: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set({ h: 1, cap: true, rev: 1 }),
    minRevEpoch' = 1,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // FAULT [NEG-5]: Bumps `minRevEpoch` without evicting stale admitted entries!
  action step = all {
    minRevEpoch < 3,
    minRevEpoch' = minRevEpoch + 1,
    nodeA' = nodeA,
    lastFrameVerifyUs' = lastFrameVerifyUs,
    lastFrameFgUs' = lastFrameFgUs
  }

  val invAllSafety: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeA.forall(e => e.cap),
    nodeA.forall(e => e.rev >= minRevEpoch),
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }
}
