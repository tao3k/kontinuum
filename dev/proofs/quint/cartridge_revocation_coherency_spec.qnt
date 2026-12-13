// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Cartridge Revocation & Bi-Temporal Coherency Adversarial Specification:
//   - Unified namespace-provenanced O(1) foreign cartridge revocation across BOTH
//     seqlock-hardened `skill-cartridge-bank` AND `epistemic-decision-collapse`
//   - Non-laundering durable A/B PackStore commit & restart hydration preserving
//     `(namespaceId, foreignRevEpoch)` and rejecting revoked foreign slots
//   - Cross-plane epistemic bridge mutated reverify + semantic config
//     hot-reload `policyEpoch` propagation (zero zombies, zero policy split-brain)
//   - Zero collateral evictions of host-native (`ns == 0`) or disjoint-cone slots
//
// Verified with:
//   - `quint test dev/proofs/quint/cartridge_revocation_coherency_spec.qnt`
//   - `quint run --max-samples=1000 --max-steps=60 --invariant=invAll dev/proofs/quint/cartridge_revocation_coherency_spec.qnt`

module cartridge_revocation_coherency_spec {
  val ALL_FACTS: Set[int] = Set(0, 1, 2, 3)
  val MIN_CONF_BP: int = 7000

  // Ground-truth authoritative world, policy & foreign-trust epochs
  var trueFactVer: int -> int
  var trueWorldEpoch: int
  var truePolicyEpoch: int
  var trueForeignRevEpoch: int

  // Live PostBandwidthLiveBridge state
  var bridgeDirtyFacts: Set[int]
  var bridgePolicyEpoch: int

  // Seqlock-hardened SkillCartridgeBank (slot F = foreign ns=1, cone={0})
  var bankOcc: bool
  var bankState: int          // 0=empty, 1=probation, 2=l0-active, 3=revoked
  var bankNs: int
  var bankRevEpoch: int
  var bankLocalProofs: int
  var bankSeq: int
  var bankWriterActive: bool

  // EpistemicDecisionCollapse L0 Slab:
  //   Slot N = host-native (ns=0, cone={2})
  //   Slot F = foreign-seeded (ns=1, cone={0})
  var dcWorldEpoch: int
  var dcPolicyEpoch: int
  var dcForeignRevEpoch: int
  var dcDirtyFacts: Set[int]
  var dcBitEpochs: int -> int

  var nOcc: bool
  var nWorldEpoch: int
  var nPolicyEpoch: int
  var nNs: int
  var nRevEpoch: int
  var nSealedVer2: int

  var fOcc: bool
  var fWorldEpoch: int
  var fPolicyEpoch: int
  var fNs: int
  var fRevEpoch: int
  var fSealedVer0: int

  // Durable A/B PackStore disk image for Slot N & Slot F
  var diskValid: bool
  var diskPolicyEpoch: int
  var diskNOcc: bool
  var diskNNs: int
  var diskNRevEpoch: int
  var diskNSealedVer2: int
  var diskFOcc: bool
  var diskFNs: int
  var diskFRevEpoch: int
  var diskFSealedVer0: int

  // Adversarial safety violation counters (ALL MUST REMAIN == 0)
  var staleForeignServes: int
  var packstoreLaunders: int
  var zombieResurrections: int
  var policySplitBrainServes: int
  var tornCartridgeReads: int
  var nativeCollateralEvictions: int

  // Positive liveness / proof counters
  var nativeL0Hits: int
  var foreignL0Hits: int
  var foreignRevokeBlocks: int
  var zombieBlocks: int
  var packstoreHydrations: int

  action init = all {
    trueFactVer' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    trueWorldEpoch' = 1,
    truePolicyEpoch' = 1,
    trueForeignRevEpoch' = 1,
    bridgeDirtyFacts' = Set(),
    bridgePolicyEpoch' = 1,
    bankOcc' = false,
    bankState' = 0,
    bankNs' = 0,
    bankRevEpoch' = 1,
    bankLocalProofs' = 0,
    bankSeq' = 0,
    bankWriterActive' = false,
    dcWorldEpoch' = 1,
    dcPolicyEpoch' = 1,
    dcForeignRevEpoch' = 1,
    dcDirtyFacts' = Set(),
    dcBitEpochs' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    nOcc' = false,
    nWorldEpoch' = 0,
    nPolicyEpoch' = 0,
    nNs' = 0,
    nRevEpoch' = 1,
    nSealedVer2' = 0,
    fOcc' = false,
    fWorldEpoch' = 0,
    fPolicyEpoch' = 0,
    fNs' = 0,
    fRevEpoch' = 0,
    fSealedVer0' = 0,
    diskValid' = false,
    diskPolicyEpoch' = 0,
    diskNOcc' = false,
    diskNNs' = 0,
    diskNRevEpoch' = 1,
    diskNSealedVer2' = 0,
    diskFOcc' = false,
    diskFNs' = 0,
    diskFRevEpoch' = 0,
    diskFSealedVer0' = 0,
    staleForeignServes' = 0,
    packstoreLaunders' = 0,
    zombieResurrections' = 0,
    policySplitBrainServes' = 0,
    tornCartridgeReads' = 0,
    nativeCollateralEvictions' = 0,
    nativeL0Hits' = 0,
    foreignL0Hits' = 0,
    foreignRevokeBlocks' = 0,
    zombieBlocks' = 0,
    packstoreHydrations' = 0,
  }

  // Begin seqlock-guarded write into SkillCartridgeBank (odd seq)
  action bankImportForeignBegin = all {
    not(bankWriterActive),
    bankWriterActive' = true,
    bankSeq' = bankSeq + 1,
    bankOcc' = true,
    bankState' = 1,
    bankNs' = 1,
    bankRevEpoch' = trueForeignRevEpoch,
    bankLocalProofs' = 0,
    trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
    truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
    bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
    dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
    dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
    dcBitEpochs' = dcBitEpochs,
    nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
    nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
    fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
    fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
    diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
    diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
    diskNSealedVer2' = diskNSealedVer2,
    diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
    diskFSealedVer0' = diskFSealedVer0,
    staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
    zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
    tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
    nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
    foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    packstoreHydrations' = packstoreHydrations,
  }

  // Commit seqlock write (even seq) and promote foreign cartridge after local verification
  action bankVerifyAndCommit = all {
    bankWriterActive,
    bankRevEpoch == trueForeignRevEpoch,
    bankWriterActive' = false,
    bankSeq' = bankSeq + 1,
    bankState' = 2,
    bankLocalProofs' = 1,
    bankOcc' = bankOcc, bankNs' = bankNs, bankRevEpoch' = bankRevEpoch,
    trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
    truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
    bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
    dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
    dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
    dcBitEpochs' = dcBitEpochs,
    nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
    nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
    fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
    fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
    diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
    diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
    diskNSealedVer2' = diskNSealedVer2,
    diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
    diskFSealedVer0' = diskFSealedVer0,
    staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
    zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
    tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
    nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
    foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    packstoreHydrations' = packstoreHydrations,
  }

  // Lock-free seqlock reader on SkillCartridgeBank (retries if odd seq)
  action bankLookupSeqlock = all {
    val canAccept = (bankSeq % 2 == 0) and bankOcc and (bankState == 2) and
                    (bankLocalProofs >= 1) and
                    (bankNs == 0 or bankRevEpoch == trueForeignRevEpoch)
    all {
      tornCartridgeReads' = if (canAccept and bankWriterActive) tornCartridgeReads + 1 else tornCartridgeReads,
      staleForeignServes' = if (canAccept and bankNs > 0 and bankRevEpoch != trueForeignRevEpoch) staleForeignServes + 1 else staleForeignServes,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
      dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      packstoreLaunders' = packstoreLaunders, zombieResurrections' = zombieResurrections,
      policySplitBrainServes' = policySplitBrainServes,
      nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
      packstoreHydrations' = packstoreHydrations,
    }
  }

  // Seal host-native slot N (ns=0, cone={2}) when fact 2 is clean
  action sealNativeSlot = all {
    not(dcDirtyFacts.contains(2)),
    nOcc' = true,
    nWorldEpoch' = dcWorldEpoch,
    nPolicyEpoch' = dcPolicyEpoch,
    nNs' = 0,
    nRevEpoch' = dcForeignRevEpoch,
    nSealedVer2' = trueFactVer.get(2),
    trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
    truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
    bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
    bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
    bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
    bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
    dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
    dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
    dcBitEpochs' = dcBitEpochs,
    fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
    fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
    diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
    diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
    diskNSealedVer2' = diskNSealedVer2,
    diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
    diskFSealedVer0' = diskFSealedVer0,
    staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
    zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
    tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
    nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
    foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    packstoreHydrations' = packstoreHydrations,
  }

  // Seed foreign cartridge (ns=1, cone={0}) from verified bank into collapse slab with exact (ns, revEpoch)
  action seedForeignFromBank = all {
    not(bankWriterActive),
    bankOcc,
    bankState == 2,
    bankLocalProofs >= 1,
    bankRevEpoch == trueForeignRevEpoch,
    not(dcDirtyFacts.contains(0)),
    fOcc' = true,
    fWorldEpoch' = dcWorldEpoch,
    fPolicyEpoch' = dcPolicyEpoch,
    fNs' = bankNs,
    fRevEpoch' = bankRevEpoch,
    fSealedVer0' = trueFactVer.get(0),
    trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
    truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
    bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
    bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
    bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
    bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
    dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
    dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
    dcBitEpochs' = dcBitEpochs,
    nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
    nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
    diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
    diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
    diskNSealedVer2' = diskNSealedVer2,
    diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
    diskFSealedVer0' = diskFSealedVer0,
    staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
    zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
    tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
    nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
    foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    packstoreHydrations' = packstoreHydrations,
  }

  // Unified O(1) foreign revocation across BOTH bank AND attached collapse slab!
  action revokeForeignUnified = all {
    val nextRev = trueForeignRevEpoch + 1
    all {
      trueForeignRevEpoch' = nextRev,
      dcForeignRevEpoch' = nextRev,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcDirtyFacts' = dcDirtyFacts, dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
      zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
      packstoreHydrations' = packstoreHydrations,
    }
  }

  // Lookup foreign-seeded slot F in EpistemicDecisionCollapse
  action lookupForeignSlot = all {
    val nsOk = (fNs == 0) or (fRevEpoch == dcForeignRevEpoch)
    val polOk = (fPolicyEpoch == dcPolicyEpoch)
    val cleanOk = not(dcDirtyFacts.contains(0))
    val freshOk = fWorldEpoch >= dcBitEpochs.get(0)
    val hit = fOcc and nsOk and polOk and cleanOk and freshOk
    all {
      foreignL0Hits' = if (hit) foreignL0Hits + 1 else foreignL0Hits,
      foreignRevokeBlocks' = if (fOcc and not(nsOk)) foreignRevokeBlocks + 1 else foreignRevokeBlocks,
      zombieBlocks' = if (fOcc and cleanOk and not(freshOk)) zombieBlocks + 1 else zombieBlocks,
      staleForeignServes' = if (hit and fNs > 0 and fRevEpoch != trueForeignRevEpoch) staleForeignServes + 1 else staleForeignServes,
      zombieResurrections' = if (hit and fSealedVer0 != trueFactVer.get(0)) zombieResurrections + 1 else zombieResurrections,
      policySplitBrainServes' = if (hit and fPolicyEpoch != truePolicyEpoch) policySplitBrainServes + 1 else policySplitBrainServes,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
      dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      packstoreLaunders' = packstoreLaunders,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, packstoreHydrations' = packstoreHydrations,
    }
  }

  // Lookup host-native slot N (cone={2}) verifying zero native collateral eviction
  action lookupNativeSlot = all {
    val nsOk = (nNs == 0) or (nRevEpoch == dcForeignRevEpoch)
    val polOk = (nPolicyEpoch == dcPolicyEpoch)
    val cleanOk = not(dcDirtyFacts.contains(2))
    val freshOk = nWorldEpoch >= dcBitEpochs.get(2)
    val hit = nOcc and nsOk and polOk and cleanOk and freshOk
    all {
      nativeL0Hits' = if (hit) nativeL0Hits + 1 else nativeL0Hits,
      nativeCollateralEvictions' = if (nOcc and polOk and cleanOk and freshOk and not(nsOk)) nativeCollateralEvictions + 1 else nativeCollateralEvictions,
      zombieResurrections' = if (hit and nSealedVer2 != trueFactVer.get(2)) zombieResurrections + 1 else zombieResurrections,
      policySplitBrainServes' = if (hit and nPolicyEpoch != truePolicyEpoch) policySplitBrainServes + 1 else policySplitBrainServes,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
      dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
      tornCartridgeReads' = tornCartridgeReads,
      foreignL0Hits' = foreignL0Hits, foreignRevokeBlocks' = foreignRevokeBlocks,
      zombieBlocks' = zombieBlocks, packstoreHydrations' = packstoreHydrations,
    }
  }

  // Non-laundering PackStore commit: persists only fresh, unrevoked slots with exact (ns, revEpoch)
  action packstoreCommit = all {
    val nExport = nOcc and (nPolicyEpoch == dcPolicyEpoch) and not(dcDirtyFacts.contains(2)) and
                  (nWorldEpoch >= dcBitEpochs.get(2)) and (nNs == 0 or nRevEpoch == dcForeignRevEpoch)
    val fExport = fOcc and (fPolicyEpoch == dcPolicyEpoch) and not(dcDirtyFacts.contains(0)) and
                  (fWorldEpoch >= dcBitEpochs.get(0)) and (fNs == 0 or fRevEpoch == dcForeignRevEpoch)
    all {
      diskValid' = true,
      diskPolicyEpoch' = dcPolicyEpoch,
      diskNOcc' = nExport,
      diskNNs' = if (nExport) nNs else 0,
      diskNRevEpoch' = if (nExport) nRevEpoch else 1,
      diskNSealedVer2' = if (nExport) nSealedVer2 else 0,
      diskFOcc' = fExport,
      diskFNs' = if (fExport) fNs else 0,
      diskFRevEpoch' = if (fExport) fRevEpoch else 0,
      diskFSealedVer0' = if (fExport) fSealedVer0 else 0,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
      dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
      zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
      packstoreHydrations' = packstoreHydrations,
    }
  }

  // Cold-start PackStore hydrate rejecting stale policy & revoked foreign slots, NEVER laundering ns!
  action packstoreRestartHydrate = all {
    diskValid,
    diskPolicyEpoch == dcPolicyEpoch,
    val nAdmit = diskNOcc and not(dcDirtyFacts.contains(2)) and (diskNNs == 0 or diskNRevEpoch == dcForeignRevEpoch) and
                 (diskNSealedVer2 == trueFactVer.get(2))
    val fAdmit = diskFOcc and not(dcDirtyFacts.contains(0)) and (diskFNs == 0 or diskFRevEpoch == dcForeignRevEpoch) and
                 (diskFSealedVer0 == trueFactVer.get(0))
    val nextFNs = if (fAdmit) diskFNs else 0
    all {
      nOcc' = nAdmit,
      nWorldEpoch' = if (nAdmit) dcWorldEpoch else 0,
      nPolicyEpoch' = if (nAdmit) dcPolicyEpoch else 0,
      nNs' = if (nAdmit) diskNNs else 0,
      nRevEpoch' = if (nAdmit) diskNRevEpoch else 1,
      nSealedVer2' = if (nAdmit) diskNSealedVer2 else 0,
      fOcc' = fAdmit,
      fWorldEpoch' = if (fAdmit) dcWorldEpoch else 0,
      fPolicyEpoch' = if (fAdmit) dcPolicyEpoch else 0,
      fNs' = nextFNs,
      fRevEpoch' = if (fAdmit) diskFRevEpoch else 0,
      fSealedVer0' = if (fAdmit) diskFSealedVer0 else 0,
      packstoreLaunders' =
        if (fAdmit and diskFNs > 0 and (nextFNs == 0 or diskFRevEpoch != trueForeignRevEpoch))
          packstoreLaunders + 1
        else packstoreLaunders,
      packstoreHydrations' = packstoreHydrations + 1,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
      bridgeDirtyFacts' = bridgeDirtyFacts, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcPolicyEpoch' = dcPolicyEpoch,
      dcForeignRevEpoch' = dcForeignRevEpoch, dcDirtyFacts' = dcDirtyFacts,
      dcBitEpochs' = dcBitEpochs,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      staleForeignServes' = staleForeignServes,
      zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    }
  }

  // Bridge retract + mutate fact 0 -> reverify-mutated advances dcBitEpochs[0] without touching cone {2}
  action bridgeRetractFact0 = all {
    bridgeDirtyFacts' = bridgeDirtyFacts.union(Set(0)),
    dcDirtyFacts' = dcDirtyFacts.union(Set(0)),
    trueWorldEpoch' = trueWorldEpoch + 1,
    dcWorldEpoch' = dcWorldEpoch + 1,
    trueFactVer' = trueFactVer.set(0, trueFactVer.get(0) + 1),
    truePolicyEpoch' = truePolicyEpoch, trueForeignRevEpoch' = trueForeignRevEpoch,
    bridgePolicyEpoch' = bridgePolicyEpoch,
    bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
    bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
    bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
    dcPolicyEpoch' = dcPolicyEpoch, dcForeignRevEpoch' = dcForeignRevEpoch,
    dcBitEpochs' = dcBitEpochs,
    nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
    nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
    fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
    fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
    diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
    diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
    diskNSealedVer2' = diskNSealedVer2,
    diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
    diskFSealedVer0' = diskFSealedVer0,
    staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
    zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
    tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
    nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
    foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
    packstoreHydrations' = packstoreHydrations,
  }

  action bridgeReverifyMutatedFact0 = all {
    bridgeDirtyFacts.contains(0),
    val nextWep = dcWorldEpoch + 1
    all {
      bridgeDirtyFacts' = bridgeDirtyFacts.exclude(Set(0)),
      dcDirtyFacts' = dcDirtyFacts.exclude(Set(0)),
      trueWorldEpoch' = nextWep,
      dcWorldEpoch' = nextWep,
      dcBitEpochs' = dcBitEpochs.set(0, nextWep),
      trueFactVer' = trueFactVer, truePolicyEpoch' = truePolicyEpoch,
      trueForeignRevEpoch' = trueForeignRevEpoch, bridgePolicyEpoch' = bridgePolicyEpoch,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcPolicyEpoch' = dcPolicyEpoch, dcForeignRevEpoch' = dcForeignRevEpoch,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
      zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
      packstoreHydrations' = packstoreHydrations,
    }
  }

  // Bridge semantic config hot-reload propagates policyEpoch atomically into dc
  action bridgeHotReloadSemantic = all {
    val nextPol = truePolicyEpoch + 1
    all {
      truePolicyEpoch' = nextPol,
      bridgePolicyEpoch' = nextPol,
      dcPolicyEpoch' = nextPol,
      trueFactVer' = trueFactVer, trueWorldEpoch' = trueWorldEpoch,
      trueForeignRevEpoch' = trueForeignRevEpoch, bridgeDirtyFacts' = bridgeDirtyFacts,
      bankOcc' = bankOcc, bankState' = bankState, bankNs' = bankNs,
      bankRevEpoch' = bankRevEpoch, bankLocalProofs' = bankLocalProofs,
      bankSeq' = bankSeq, bankWriterActive' = bankWriterActive,
      dcWorldEpoch' = dcWorldEpoch, dcForeignRevEpoch' = dcForeignRevEpoch,
      dcDirtyFacts' = dcDirtyFacts, dcBitEpochs' = dcBitEpochs,
      nOcc' = nOcc, nWorldEpoch' = nWorldEpoch, nPolicyEpoch' = nPolicyEpoch,
      nNs' = nNs, nRevEpoch' = nRevEpoch, nSealedVer2' = nSealedVer2,
      fOcc' = fOcc, fWorldEpoch' = fWorldEpoch, fPolicyEpoch' = fPolicyEpoch,
      fNs' = fNs, fRevEpoch' = fRevEpoch, fSealedVer0' = fSealedVer0,
      diskValid' = diskValid, diskPolicyEpoch' = diskPolicyEpoch,
      diskNOcc' = diskNOcc, diskNNs' = diskNNs, diskNRevEpoch' = diskNRevEpoch,
      diskNSealedVer2' = diskNSealedVer2,
      diskFOcc' = diskFOcc, diskFNs' = diskFNs, diskFRevEpoch' = diskFRevEpoch,
      diskFSealedVer0' = diskFSealedVer0,
      staleForeignServes' = staleForeignServes, packstoreLaunders' = packstoreLaunders,
      zombieResurrections' = zombieResurrections, policySplitBrainServes' = policySplitBrainServes,
      tornCartridgeReads' = tornCartridgeReads, nativeCollateralEvictions' = nativeCollateralEvictions,
      nativeL0Hits' = nativeL0Hits, foreignL0Hits' = foreignL0Hits,
      foreignRevokeBlocks' = foreignRevokeBlocks, zombieBlocks' = zombieBlocks,
      packstoreHydrations' = packstoreHydrations,
    }
  }

  action step = any {
    bankImportForeignBegin,
    bankVerifyAndCommit,
    bankLookupSeqlock,
    sealNativeSlot,
    seedForeignFromBank,
    revokeForeignUnified,
    lookupForeignSlot,
    lookupNativeSlot,
    packstoreCommit,
    packstoreRestartHydrate,
    bridgeRetractFact0,
    bridgeReverifyMutatedFact0,
    bridgeHotReloadSemantic,
  }

  val invZeroForeignRevocationEscape = staleForeignServes == 0
  val invZeroPackStoreLaundering = packstoreLaunders == 0
  val invZeroZombieResurrections = zombieResurrections == 0
  val invZeroPolicySplitBrain = policySplitBrainServes == 0 and (dcPolicyEpoch == bridgePolicyEpoch)
  val invZeroTornCartridgeReads = tornCartridgeReads == 0
  val invZeroNativeCollateral = nativeCollateralEvictions == 0
  val invSeqlockParity = (bankWriterActive implies (bankSeq % 2 == 1)) and
                         (not(bankWriterActive) implies (bankSeq % 2 == 0))

  val invAll = all {
    invZeroForeignRevocationEscape,
    invZeroPackStoreLaundering,
    invZeroZombieResurrections,
    invZeroPolicySplitBrain,
    invZeroTornCartridgeReads,
    invZeroNativeCollateral,
    invSeqlockParity,
  }

  run testForeignRevokeAndPackstoreNonLaundering =
    init
      .then(sealNativeSlot)
      .then(bankImportForeignBegin)
      .then(bankLookupSeqlock)     // in-flight write blocked by odd seqlock -> 0 torn reads
      .then(bankVerifyAndCommit)
      .then(seedForeignFromBank)
      .then(lookupForeignSlot)     // active foreign hit
      .then(packstoreCommit)
      .then(revokeForeignUnified)  // O(1) revoke across bank + dc
      .then(lookupForeignSlot)     // blocked! staleForeignServes == 0
      .then(lookupNativeSlot)      // native slot still hits!
      .then(packstoreRestartHydrate) // revoked foreign rejected, native hydrated!
      .then(lookupForeignSlot)
      .then(lookupNativeSlot)
      .expect(invAll and foreignRevokeBlocks >= 1 and nativeL0Hits >= 2 and foreignL0Hits == 1)

  run testBridgeMutatedReverifyAndPolicySync =
    init
      .then(sealNativeSlot)
      .then(bankImportForeignBegin)
      .then(bankVerifyAndCommit)
      .then(seedForeignFromBank)
      .then(bridgeRetractFact0)
      .then(bridgeReverifyMutatedFact0)
      .then(lookupForeignSlot)     // zombie blocked!
      .then(lookupNativeSlot)      // disjoint cone {2} preserved!
      .then(bridgeHotReloadSemantic)
      .then(lookupNativeSlot)      // stale policy blocked!
      .expect(invAll and zombieBlocks >= 1 and nativeL0Hits == 1)
}
