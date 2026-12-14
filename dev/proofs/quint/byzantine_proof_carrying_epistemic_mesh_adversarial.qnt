// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ByzantineEpistemicMeshSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Super-Byzantine Epistemic Mesh.

module byzantine_proof_carrying_epistemic_mesh_adversarial {
  import byzantine_proof_carrying_epistemic_mesh_spec.* from "./byzantine_proof_carrying_epistemic_mesh_spec"

  action bugPhantomBitsetTrust: bool = all {
    true,
    nodeA' = nodeA.union(Set({ h: 90, cap: true, rev: minRevEpoch })),
    nodeB' = nodeB, nodeC' = nodeC, minRevEpoch' = minRevEpoch, byzantineAttacksDeflected' = byzantineAttacksDeflected, capEscalationsBlocked' = capEscalationsBlocked, phantomBitsIgnored' = phantomBitsIgnored,
    lastFrameVerifyUs' = lastFrameVerifyUs, lastFrameFgUs' = lastFrameFgUs,
  }

  action bugMissingCapConfinement: bool = all {
    true,
    nodeA' = nodeA.union(Set({ h: 1, cap: false, rev: minRevEpoch })),
    nodeB' = nodeB, nodeC' = nodeC, minRevEpoch' = minRevEpoch, byzantineAttacksDeflected' = byzantineAttacksDeflected, capEscalationsBlocked' = capEscalationsBlocked, phantomBitsIgnored' = phantomBitsIgnored,
    lastFrameVerifyUs' = lastFrameVerifyUs, lastFrameFgUs' = lastFrameFgUs,
  }

  action bugStaleRevocationReplay: bool = all {
    (minRevEpoch > 0),
    nodeA' = nodeA.union(Set({ h: 1, cap: true, rev: (minRevEpoch - 1) })),
    nodeB' = nodeB, nodeC' = nodeC, minRevEpoch' = minRevEpoch, byzantineAttacksDeflected' = byzantineAttacksDeflected, capEscalationsBlocked' = capEscalationsBlocked, phantomBitsIgnored' = phantomBitsIgnored,
    lastFrameVerifyUs' = lastFrameVerifyUs, lastFrameFgUs' = lastFrameFgUs,
  }

  action bugUnclampedDosBurst: bool = all {
    true,
    lastFrameVerifyUs' = 50000,
    lastFrameFgUs' = 3500,
    nodeA' = nodeA, nodeB' = nodeB, nodeC' = nodeC, minRevEpoch' = minRevEpoch, byzantineAttacksDeflected' = byzantineAttacksDeflected, capEscalationsBlocked' = capEscalationsBlocked,
    phantomBitsIgnored' = phantomBitsIgnored,
  }

  action bugRevocationBumpRetainsStale: bool = all {
    (nodeA.size() > 0),
    minRevEpoch' = (minRevEpoch + 1),
    nodeA' = nodeA, nodeB' = nodeB, nodeC' = nodeC, byzantineAttacksDeflected' = byzantineAttacksDeflected, capEscalationsBlocked' = capEscalationsBlocked, phantomBitsIgnored' = phantomBitsIgnored,
    lastFrameVerifyUs' = lastFrameVerifyUs, lastFrameFgUs' = lastFrameFgUs,
  }

  run posCrossNodeMeshConvergenceAndRevocationTest =
    init
      .then(ingestPeerPacket(0, 1, true, 1, 100, 1500))
      .then(ingestPeerPacket(1, 2, true, 2, 100, 1500))
      .then(gossipMerge(0, 1))
      .then(gossipMerge(1, 2))
      .then(gossipMerge(2, 0))
      .then(bumpRevocationEpoch)
      .expect(and {
    invAllSafety,
    (minRevEpoch == 2),
    (entryHashes(nodeA) == Set(2)),
    (entryHashes(nodeB) == Set(2)),
    (entryHashes(nodeC) == Set(2))
  })

  run negPhantomBitsetTrustCaughtTest =
    init
      .then(bugPhantomBitsetTrust)
      .expect(not(invAllSafety))

  run negMissingCapConfinementCaughtTest =
    init
      .then(bugMissingCapConfinement)
      .expect(not(invAllSafety))

  run negStaleRevocationReplayCaughtTest =
    init
      .then(bumpRevocationEpoch)
      .then(bugStaleRevocationReplay)
      .expect(not(invAllSafety))

  run negUnclampedDosBurstCaughtTest =
    init
      .then(bugUnclampedDosBurst)
      .expect(not(invAllSafety))

  run negRevocationBumpRetainsStaleCaughtTest =
    init
      .then(ingestPeerPacket(0, 1, true, 1, 100, 1500))
      .then(bugRevocationBumpRetainsStale)
      .expect(not(invAllSafety))
}
