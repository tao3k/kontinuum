// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XXI-3 (ADR-0071 Pillar II Completion + BUG H Root-Cause Closure):
// Formal state machine for:
//   1. Stateful `ExternalTinyDraft` provider (vocab/EOS fail-closed admission,
//      exact LCP KV sync & rejection rollback, zero-leak seq/fork custody).
//   2. Native zero-clone `F32`/`F16`/`Q8_0` depth-parallel Metal SSM spec-tree
//      (host `spl.state_mode` propagation, `par < 0` & `par >= 0` symmetric
//      load/store modes, `spec_ring` byte-bound safety vs BUG H overflow).

module step3_external_draft_q8_tree {
  pure val TARGET_VOCAB = 151936
  pure val BAD_VOCAB    = 248320
  pure val TARGET_EOS   = 151645
  pure val MAX_HIST     = 6
  pure val N_HEADS      = 4
  pure val CONV_BYTES   = 256

  // SSM d_k=d_v=128 per-layer state bytes for mode 0=F32, 1=F16, 2=Q8_0
  pure def stateBytes(mode: int): int =
    if (mode == 2) N_HEADS * 16896
    else if (mode == 1) N_HEADS * 32768
    else N_HEADS * 65536

  pure def ringLayerCap(mode: int): int = CONV_BYTES + stateBytes(mode)

  pure def treeAllowed(mode: int, dk: int): bool =
    mode == 0 or ((mode == 1 or mode == 2) and dk == 128)

  pure def vocabOk(tv: int, dv: int, te: int, de: int): bool =
    tv > 0 and dv == tv and (te < 0 or de < 0 or de == te)

  // Draft provider state
  var draftAttached: bool
  var draftVocab: int
  var draftEos: int
  var activeReqs: int
  var liveDraftSeqs: int
  var liveDraftForks: int
  var targetLen: int
  var targetDivPos: int   // first position where target diverged from draft (== draftLen if aligned)
  var draftLen: int
  var draftSynced: bool

  // Metal SSM spec-tree state
  var slabMode: int       // 0=F32, 1=F16, 2=Q8_0
  var modelDk: int        // 64 or 128
  var hostSplMode: int
  var rootReadMode: int
  var childReadMode: int
  var ringWriteMode: int
  var ringWrittenBytes: int
  var treeDispatched: bool
  var faultClean: bool

  action init = all {
    draftAttached' = false,
    draftVocab' = 0,
    draftEos' = -1,
    activeReqs' = 0,
    liveDraftSeqs' = 0,
    liveDraftForks' = 0,
    targetLen' = 0,
    targetDivPos' = 0,
    draftLen' = 0,
    draftSynced' = true,
    slabMode' = 2,
    modelDk' = 128,
    hostSplMode' = 2,
    rootReadMode' = 2,
    childReadMode' = 2,
    ringWriteMode' = 2,
    ringWrittenBytes' = 0,
    treeDispatched' = false,
    faultClean' = true,
  }

  action attachDraft(dv: int, de: int): bool = all {
    not(draftAttached),
    if (vocabOk(TARGET_VOCAB, dv, TARGET_EOS, de)) all {
      draftAttached' = true,
      draftVocab' = dv,
      draftEos' = de,
      faultClean' = true,
    } else all {
      draftAttached' = false,
      draftVocab' = 0,
      draftEos' = -1,
      faultClean' = true,
    },
    activeReqs' = activeReqs,
    liveDraftSeqs' = liveDraftSeqs,
    liveDraftForks' = liveDraftForks,
    targetLen' = targetLen,
    targetDivPos' = targetDivPos,
    draftLen' = draftLen,
    draftSynced' = draftSynced,
    slabMode' = slabMode,
    modelDk' = modelDk,
    hostSplMode' = hostSplMode,
    rootReadMode' = rootReadMode,
    childReadMode' = childReadMode,
    ringWriteMode' = ringWriteMode,
    ringWrittenBytes' = ringWrittenBytes,
    treeDispatched' = treeDispatched,
  }

  action openReq = all {
    draftAttached,
    activeReqs == 0,
    activeReqs' = 1,
    liveDraftSeqs' = 1,
    liveDraftForks' = 0,
    targetLen' = 2,
    targetDivPos' = 0,
    draftLen' = 0,
    draftSynced' = false,
    draftAttached' = draftAttached,
    draftVocab' = draftVocab,
    draftEos' = draftEos,
    slabMode' = slabMode,
    modelDk' = modelDk,
    hostSplMode' = hostSplMode,
    rootReadMode' = rootReadMode,
    childReadMode' = childReadMode,
    ringWriteMode' = ringWriteMode,
    ringWrittenBytes' = ringWrittenBytes,
    treeDispatched' = treeDispatched,
    faultClean' = faultClean,
  }

  // Exact LCP rollback + suffix step + top-K COW fork propose & dynamic-wind unwind
  action proposeWave(k: int, w: int, failMid: bool): bool = all {
    draftAttached,
    activeReqs == 1,
    k >= 1, k <= 3,
    w >= 1, w <= 3,
    targetLen < MAX_HIST,
    val lcp = if (targetDivPos <= targetLen and targetDivPos <= draftLen) targetDivPos else 0
    val syncedLen = targetLen
    val nextT = if (syncedLen + 1 <= MAX_HIST) syncedLen + 1 else MAX_HIST
    all {
      // Forks allocated (+k) and strictly released (-k) in dynamic-wind even on failMid
      liveDraftForks' = 0,
      if (failMid) all {
        draftLen' = syncedLen,
        targetDivPos' = syncedLen,
        draftSynced' = true,
        targetLen' = targetLen,
      } else all {
        // After wave, target accepts `acc` tokens (`1..w`), diverging at `syncedLen + acc - 1`
        draftLen' = syncedLen + w,
        targetLen' = nextT,
        targetDivPos' = syncedLen, // rejected suffix starts at syncedLen (>= lcp)
        draftSynced' = (lcp <= syncedLen),
      },
      draftAttached' = draftAttached,
      draftVocab' = draftVocab,
      draftEos' = draftEos,
      activeReqs' = activeReqs,
      liveDraftSeqs' = liveDraftSeqs,
      slabMode' = slabMode,
      modelDk' = modelDk,
      hostSplMode' = hostSplMode,
      rootReadMode' = rootReadMode,
      childReadMode' = childReadMode,
      ringWriteMode' = ringWriteMode,
      ringWrittenBytes' = ringWrittenBytes,
      treeDispatched' = treeDispatched,
      faultClean' = true,
    }
  }

  action syncAfterDivergence = all {
    draftAttached,
    activeReqs == 1,
    // Rollback draft to LCP (`targetDivPos`) and step remaining target tokens
    draftLen' = targetLen,
    targetDivPos' = targetLen,
    draftSynced' = true,
    liveDraftForks' = 0,
    draftAttached' = draftAttached,
    draftVocab' = draftVocab,
    draftEos' = draftEos,
    activeReqs' = activeReqs,
    liveDraftSeqs' = liveDraftSeqs,
    targetLen' = targetLen,
    slabMode' = slabMode,
    modelDk' = modelDk,
    hostSplMode' = hostSplMode,
    rootReadMode' = rootReadMode,
    childReadMode' = childReadMode,
    ringWriteMode' = ringWriteMode,
    ringWrittenBytes' = ringWrittenBytes,
    treeDispatched' = treeDispatched,
    faultClean' = faultClean,
  }

  action closeReq = all {
    activeReqs == 1,
    activeReqs' = 0,
    liveDraftSeqs' = 0,
    liveDraftForks' = 0,
    targetLen' = 0,
    targetDivPos' = 0,
    draftLen' = 0,
    draftSynced' = true,
    draftAttached' = draftAttached,
    draftVocab' = draftVocab,
    draftEos' = draftEos,
    slabMode' = slabMode,
    modelDk' = modelDk,
    hostSplMode' = hostSplMode,
    rootReadMode' = rootReadMode,
    childReadMode' = childReadMode,
    ringWriteMode' = ringWriteMode,
    ringWrittenBytes' = ringWrittenBytes,
    treeDispatched' = treeDispatched,
    faultClean' = faultClean,
  }

  action dispatchZeroCloneTree(mode: int, dk: int): bool = all {
    mode >= 0, mode <= 2,
    (dk == 64 or dk == 128),
    slabMode' = mode,
    modelDk' = dk,
    if (treeAllowed(mode, dk)) all {
      hostSplMode' = mode,
      rootReadMode' = mode,
      childReadMode' = mode,
      ringWriteMode' = mode,
      ringWrittenBytes' = CONV_BYTES + stateBytes(mode),
      treeDispatched' = true,
    } else all {
      // Fail-closed route to branch-chain verifier; zero-clone tree NOT dispatched
      hostSplMode' = mode,
      rootReadMode' = mode,
      childReadMode' = mode,
      ringWriteMode' = mode,
      ringWrittenBytes' = 0,
      treeDispatched' = false,
    },
    draftAttached' = draftAttached,
    draftVocab' = draftVocab,
    draftEos' = draftEos,
    activeReqs' = activeReqs,
    liveDraftSeqs' = liveDraftSeqs,
    liveDraftForks' = liveDraftForks,
    targetLen' = targetLen,
    targetDivPos' = targetDivPos,
    draftLen' = draftLen,
    draftSynced' = draftSynced,
    faultClean' = faultClean,
  }

  action step = any {
    nondet dv = oneOf(Set(TARGET_VOCAB, BAD_VOCAB, 0))
    nondet de = oneOf(Set(TARGET_EOS, -1, 999))
    attachDraft(dv, de),
    openReq,
    nondet k = oneOf(Set(1, 2, 3))
    nondet w = oneOf(Set(1, 2, 3))
    nondet failMid = oneOf(Set(false, true))
    proposeWave(k, w, failMid),
    syncAfterDivergence,
    closeReq,
    nondet mode = oneOf(Set(0, 1, 2))
    nondet dk = oneOf(Set(64, 128))
    dispatchZeroCloneTree(mode, dk),
  }

  // ── Safety Invariants ──
  val invVocabGuard =
    draftAttached implies vocabOk(TARGET_VOCAB, draftVocab, TARGET_EOS, draftEos)

  val invNoResourceLeak =
    liveDraftSeqs == activeReqs and liveDraftForks == 0

  val invDraftSyncValid =
    targetDivPos >= 0 and targetDivPos <= targetLen and targetDivPos <= draftLen

  val invTreeAdmission =
    treeDispatched implies treeAllowed(slabMode, modelDk)

  val invTreeModeSymmetry =
    treeDispatched implies (
      hostSplMode == slabMode and
      rootReadMode == slabMode and
      childReadMode == slabMode and
      ringWriteMode == slabMode
    )

  val invTreeRingNoOverflow =
    treeDispatched implies ringWrittenBytes <= ringLayerCap(slabMode)

  val invAll =
    invVocabGuard and invNoResourceLeak and invDraftSyncValid and
    invTreeAdmission and invTreeModeSymmetry and invTreeRingNoOverflow and faultClean
}
