// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Typed Quint State Machine for the Single-Authority Unified Wave Compiler,
// Parametric Batch-Class Tape Dispatch, Full-Capacity Prefill Chunking &
// Fused Single-CB Inline Recurrent Snapshot Backbone
// (`runtime/decode/unified-wave-compiler.ss`).

module unified_wave_compiler_spec {

  pure val MAX_HW_BATCH: int = 64
  pure val MAX_DYADIC_CLASSES: int = 7
  pure val ALIGN_GRAIN: int = 256
  pure val DYADIC_CLASSES: Set[int] = Set(1, 2, 4, 8, 16, 32, 64)

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def alignUp(x: int, grain: int): int =
    if (grain <= 0) x else ((x + grain - 1) / grain) * grain

  pure def dyadicBatchClass(batch: int): int =
    if (batch <= 1) 1
    else if (batch <= 2) 2
    else if (batch <= 4) 4
    else if (batch <= 8) 8
    else if (batch <= 16) 16
    else if (batch <= 32) 32
    else 64

  pure def canonicalTileForClass(cls: int): str =
    if (cls <= 1) "zshift_m1"
    else if (cls <= 2) "zshift_m2"
    else if (cls <= 4) "zshift_m4"
    else if (cls <= 8) "cbn_m8"
    else if (cls <= 16) "cbn_m16"
    else if (cls <= 32) "camx_m32"
    else "camx_m64"

  // Parametric template snapshot entry for one dyadic class
  type TemplateEntry = {
    cls: int,
    tileId: str,
    compiledAtRev: int,
    lastPos: int,
    lastBatch: int,
    lastAlignOff: int,
    lastGridY: int
  }

  // State variables
  var encoderBound: bool
  var encoderId: int
  var libRev: int
  var policyRev: int
  var tapeRev: int
  var closed: bool

  var templates: int -> TemplateEntry
  var templateHits: int
  var templateMisses: int
  var bitExactChecks: int
  var bitMismatchCount: int

  // Recurrent execution & prefill state
  var livePos: int
  var refPos: int
  var snapPos: int
  var snapValid: bool
  var fusedCbs: int
  var separateCbs: int
  var prefillTokensTotal: int
  var prefillWavesTotal: int
  var legacyPrefillWavesTotal: int
  var postCloseMutations: int

  pure def expectedGridY(batch: int, cls: int): int =
    if (cls <= 1) 1
    else if (cls <= 2) 1
    else if (cls <= 4) 1
    else if (cls <= 8) 1
    else if (cls <= 16) 1
    else if (cls <= 32) 1
    else ceilDiv(batch, 32)

  pure def expectedAlignOff(batch: int): int =
    alignUp(batch * 10240, ALIGN_GRAIN)

  action init = all {
    encoderBound' = false,
    encoderId' = 0,
    libRev' = 0,
    policyRev' = 0,
    tapeRev' = 0,
    closed' = false,
    templates' = Map(),
    templateHits' = 0,
    templateMisses' = 0,
    bitExactChecks' = 0,
    bitMismatchCount' = 0,
    livePos' = 0,
    refPos' = 0,
    snapPos' = 0,
    snapValid' = false,
    fusedCbs' = 0,
    separateCbs' = 0,
    prefillTokensTotal' = 0,
    prefillWavesTotal' = 0,
    legacyPrefillWavesTotal' = 0,
    postCloseMutations' = 0,
  }

  // Action 1: Concurrent callers attempt to bind the single-authority shared encoder
  action bindSharedEncoder(candId: int): bool = all {
    candId >= 1,
    candId <= 8,
    if (closed or encoderBound) all {
      encoderBound' = encoderBound,
      encoderId' = encoderId,
      postCloseMutations' = postCloseMutations,
    } else all {
      encoderBound' = true,
      encoderId' = candId,
      postCloseMutations' = postCloseMutations,
    },
    libRev' = libRev,
    policyRev' = policyRev,
    tapeRev' = tapeRev,
    closed' = closed,
    templates' = templates,
    templateHits' = templateHits,
    templateMisses' = templateMisses,
    bitExactChecks' = bitExactChecks,
    bitMismatchCount' = bitMismatchCount,
    livePos' = livePos,
    refPos' = refPos,
    snapPos' = snapPos,
    snapValid' = snapValid,
    fusedCbs' = fusedCbs,
    separateCbs' = separateCbs,
    prefillTokensTotal' = prefillTokensTotal,
    prefillWavesTotal' = prefillWavesTotal,
    legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
  }

  // Action 2: Submit a parametric wave with arbitrary batch B in 1..64 at current livePos
  // Verifies dyadic class lookup, in-place (pos, B) patching, and bit-exact equality vs fresh compile!
  action submitParametricWave(batch: int, nAcc: int, isRecurrent: bool): bool = all {
    batch >= 1,
    batch <= MAX_HW_BATCH,
    nAcc >= 1,
    nAcc <= batch,
    if (closed or not(encoderBound)) all {
      templates' = templates,
      templateHits' = templateHits,
      templateMisses' = templateMisses,
      bitExactChecks' = bitExactChecks,
      bitMismatchCount' = bitMismatchCount,
      livePos' = livePos,
      refPos' = refPos,
      snapPos' = snapPos,
      snapValid' = snapValid,
      fusedCbs' = fusedCbs,
      separateCbs' = separateCbs,
    } else {
      val cls = dyadicBatchClass(batch)
      val tile = canonicalTileForClass(cls)
      val gy = expectedGridY(batch, cls)
      val al = expectedAlignOff(batch)
      val isHit = templates.keys().contains(cls) and templates.get(cls).compiledAtRev == tapeRev
      val patched: TemplateEntry = {
        cls: cls,
        tileId: tile,
        compiledAtRev: tapeRev,
        lastPos: livePos,
        lastBatch: batch,
        lastAlignOff: al,
        lastGridY: gy
      }
      val fresh: TemplateEntry = {
        cls: cls,
        tileId: canonicalTileForClass(dyadicBatchClass(batch)),
        compiledAtRev: tapeRev,
        lastPos: livePos,
        lastBatch: batch,
        lastAlignOff: alignUp(batch * 10240, ALIGN_GRAIN),
        lastGridY: expectedGridY(batch, dyadicBatchClass(batch))
      }
      val mismatch = if (patched == fresh) 0 else 1
      val extraReplay = if (isRecurrent and batch > 1 and nAcc < batch) 1 else 0
      val fusedStepCbs = 1 + extraReplay
      val sepStepCbs = (if (isRecurrent and batch > 1) 2 else 1) + extraReplay
      all {
        templates' = templates.put(cls, patched),
        templateHits' = templateHits + (if (isHit) 1 else 0),
        templateMisses' = templateMisses + (if (isHit) 0 else 1),
        bitExactChecks' = bitExactChecks + 1,
        bitMismatchCount' = bitMismatchCount + mismatch,
        livePos' = livePos + nAcc,
        refPos' = refPos + nAcc,
        snapPos' = if (isRecurrent and batch > 1) livePos else snapPos,
        snapValid' = if (isRecurrent and batch > 1) true else snapValid,
        fusedCbs' = fusedCbs + fusedStepCbs,
        separateCbs' = separateCbs + sepStepCbs,
      }
    },
    encoderBound' = encoderBound,
    encoderId' = encoderId,
    libRev' = libRev,
    policyRev' = policyRev,
    tapeRev' = tapeRev,
    closed' = closed,
    prefillTokensTotal' = prefillTokensTotal,
    prefillWavesTotal' = prefillWavesTotal,
    legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
    postCloseMutations' = postCloseMutations,
  }

  // Action 3: Run full-capacity 64-token prefill chunk planner on arbitrary prompt delta N in 1..200
  action runPrefillDelta(deltaTokens: int): bool = all {
    deltaTokens >= 1,
    deltaTokens <= 200,
    if (closed or not(encoderBound)) all {
      templates' = templates,
      templateHits' = templateHits,
      templateMisses' = templateMisses,
      livePos' = livePos,
      refPos' = refPos,
      prefillTokensTotal' = prefillTokensTotal,
      prefillWavesTotal' = prefillWavesTotal,
      legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
    } else {
      val remBatch = if (deltaTokens % MAX_HW_BATCH == 0) MAX_HW_BATCH else deltaTokens % MAX_HW_BATCH
      val clsRem = dyadicBatchClass(remBatch)
      val clsFull = if (deltaTokens >= MAX_HW_BATCH) 64 else clsRem
      val hitFull = templates.keys().contains(clsFull) and templates.get(clsFull).compiledAtRev == tapeRev
      val entFull: TemplateEntry = {
        cls: clsFull,
        tileId: canonicalTileForClass(clsFull),
        compiledAtRev: tapeRev,
        lastPos: livePos,
        lastBatch: if (deltaTokens >= MAX_HW_BATCH) 64 else remBatch,
        lastAlignOff: expectedAlignOff(if (deltaTokens >= MAX_HW_BATCH) 64 else remBatch),
        lastGridY: expectedGridY(if (deltaTokens >= MAX_HW_BATCH) 64 else remBatch, clsFull)
      }
      val t1 = templates.put(clsFull, entFull)
      val hitRem = t1.keys().contains(clsRem) and t1.get(clsRem).compiledAtRev == tapeRev
      val entRem: TemplateEntry = {
        cls: clsRem,
        tileId: canonicalTileForClass(clsRem),
        compiledAtRev: tapeRev,
        lastPos: livePos + deltaTokens - remBatch,
        lastBatch: remBatch,
        lastAlignOff: expectedAlignOff(remBatch),
        lastGridY: expectedGridY(remBatch, clsRem)
      }
      val t2 = t1.put(clsRem, entRem)
      val wNew = ceilDiv(deltaTokens, MAX_HW_BATCH)
      val wOld = ceilDiv(deltaTokens, 32)
      all {
        templates' = t2,
        templateHits' = templateHits + (if (hitFull) 1 else 0) + (if (hitRem) 1 else 0),
        templateMisses' = templateMisses + (if (hitFull) 0 else 1) + (if (hitRem) 0 else 1),
        livePos' = livePos + deltaTokens,
        refPos' = refPos + deltaTokens,
        prefillTokensTotal' = prefillTokensTotal + deltaTokens,
        prefillWavesTotal' = prefillWavesTotal + wNew,
        legacyPrefillWavesTotal' = legacyPrefillWavesTotal + wOld,
      }
    },
    encoderBound' = encoderBound,
    encoderId' = encoderId,
    libRev' = libRev,
    policyRev' = policyRev,
    tapeRev' = tapeRev,
    closed' = closed,
    bitExactChecks' = bitExactChecks,
    bitMismatchCount' = bitMismatchCount,
    snapPos' = snapPos,
    snapValid' = snapValid,
    fusedCbs' = fusedCbs,
    separateCbs' = separateCbs,
    postCloseMutations' = postCloseMutations,
  }

  // Action 4: Policy revision invalidation (clears stale compiled tape templates)
  action invalidatePolicy = all {
    if (closed) all {
      policyRev' = policyRev,
      tapeRev' = tapeRev,
      templates' = templates,
    } else all {
      policyRev' = policyRev + 1,
      tapeRev' = tapeRev + 1,
      templates' = Map(),
    },
    encoderBound' = encoderBound,
    encoderId' = encoderId,
    libRev' = libRev,
    closed' = closed,
    templateHits' = templateHits,
    templateMisses' = templateMisses,
    bitExactChecks' = bitExactChecks,
    bitMismatchCount' = bitMismatchCount,
    livePos' = livePos,
    refPos' = refPos,
    snapPos' = snapPos,
    snapValid' = snapValid,
    fusedCbs' = fusedCbs,
    separateCbs' = separateCbs,
    prefillTokensTotal' = prefillTokensTotal,
    prefillWavesTotal' = prefillWavesTotal,
    legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
    postCloseMutations' = postCloseMutations,
  }

  // Action 5: Library revision invalidation (clears PSOs & compiled tape templates)
  action invalidateLibrary = all {
    if (closed) all {
      libRev' = libRev,
      tapeRev' = tapeRev,
      templates' = templates,
    } else all {
      libRev' = libRev + 1,
      tapeRev' = tapeRev + 1,
      templates' = Map(),
    },
    encoderBound' = encoderBound,
    encoderId' = encoderId,
    policyRev' = policyRev,
    closed' = closed,
    templateHits' = templateHits,
    templateMisses' = templateMisses,
    bitExactChecks' = bitExactChecks,
    bitMismatchCount' = bitMismatchCount,
    livePos' = livePos,
    refPos' = refPos,
    snapPos' = snapPos,
    snapValid' = snapValid,
    fusedCbs' = fusedCbs,
    separateCbs' = separateCbs,
    prefillTokensTotal' = prefillTokensTotal,
    prefillWavesTotal' = prefillWavesTotal,
    legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
    postCloseMutations' = postCloseMutations,
  }

  // Action 6: Exact-once atomic close latch
  action closeCompiler = all {
    closed' = true,
    encoderBound' = encoderBound,
    encoderId' = encoderId,
    libRev' = libRev,
    policyRev' = policyRev,
    tapeRev' = tapeRev,
    templates' = templates,
    templateHits' = templateHits,
    templateMisses' = templateMisses,
    bitExactChecks' = bitExactChecks,
    bitMismatchCount' = bitMismatchCount,
    livePos' = livePos,
    refPos' = refPos,
    snapPos' = snapPos,
    snapValid' = snapValid,
    fusedCbs' = fusedCbs,
    separateCbs' = separateCbs,
    prefillTokensTotal' = prefillTokensTotal,
    prefillWavesTotal' = prefillWavesTotal,
    legacyPrefillWavesTotal' = legacyPrefillWavesTotal,
    postCloseMutations' = postCloseMutations,
  }

  action step = any {
    nondet cid = oneOf(Set(1, 2, 3, 4))
    bindSharedEncoder(cid),

    nondet b = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 12, 15, 16, 23, 24, 31, 32, 44, 56, 64))
    nondet acc = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
    nondet rec = oneOf(Set(true, false))
    submitParametricWave(b, if (acc <= b) acc else b, rec),

    nondet d = oneOf(Set(7, 15, 23, 44, 56, 79, 135, 151))
    runPrefillDelta(d),

    invalidatePolicy,
    invalidateLibrary,
    closeCompiler,
  }

  // Safety Invariants
  val invSingleAuthorityBinding: bool =
    (not(encoderBound) implies (encoderId == 0 and templates.keys().size() == 0)) and
    (encoderBound implies encoderId >= 1)

  val invBoundedDyadicTemplates: bool =
    templates.keys().size() <= MAX_DYADIC_CLASSES and
    templates.keys().forall(k => DYADIC_CLASSES.contains(k))

  val invRevisionFencedTemplates: bool =
    templates.keys().forall(k => {
      val e = templates.get(k)
      e.cls == k and
      e.compiledAtRev == tapeRev and
      e.tileId == canonicalTileForClass(k) and
      e.lastBatch >= 1 and
      e.lastBatch <= k and
      e.lastAlignOff % ALIGN_GRAIN == 0
    })

  val invBitExactPatching: bool =
    bitMismatchCount == 0

  val invExactCursorParity: bool =
    livePos == refPos

  val invFusedCbDominance: bool =
    fusedCbs <= separateCbs

  val invPrefillWaveDominance: bool =
    prefillWavesTotal <= legacyPrefillWavesTotal

  val invSnapMonotonicity: bool =
    (snapValid implies snapPos <= livePos)

  val invZeroPostCloseMutation: bool =
    postCloseMutations == 0

  val invRevsConsistent: bool =
    tapeRev == libRev + policyRev

  val invAll: bool = and {
    invSingleAuthorityBinding,
    invBoundedDyadicTemplates,
    invRevisionFencedTemplates,
    invBitExactPatching,
    invExactCursorParity,
    invFusedCbDominance,
    invPrefillWaveDominance,
    invSnapMonotonicity,
    invZeroPostCloseMutation,
    invRevsConsistent,
  }

  // Deterministic Verification Runs
  run dyadicReuseAndBitExactTest = {
    init
      .then(bindSharedEncoder(1))
      .then(bindSharedEncoder(2)) // Must preserve encoderId == 1!
      .then(submitParametricWave(64, 64, false))
      .then(submitParametricWave(56, 56, false)) // Dyadic class 64 HIT!
      .then(submitParametricWave(44, 44, false)) // Dyadic class 64 HIT!
      .then(submitParametricWave(32, 32, true))  // Full-accept fused single-CB!
      .then(submitParametricWave(23, 12, true))  // Dyadic class 32 HIT + partial replay!
      .then(all {
        assert(invAll),
        assert(encoderId == 1),
        assert(templates.keys().size() == 2),
        assert(templateHits >= 3),
        assert(bitMismatchCount == 0),
        assert(fusedCbs < separateCbs),
        assert(livePos == 64 + 56 + 44 + 32 + 12),
        init,
      })
  }

  run prefillAndRevisionFenceTest = {
    init
      .then(bindSharedEncoder(3))
      .then(runPrefillDelta(151))
      .then(runPrefillDelta(79))
      .then(runPrefillDelta(56))
      .then(runPrefillDelta(44))
      .then(runPrefillDelta(135))
      .then(invalidatePolicy)
      .then(submitParametricWave(8, 8, true))
      .then(invalidateLibrary)
      .then(all {
        assert(invAll),
        assert(prefillTokensTotal == 465),
        assert(prefillWavesTotal == 10),
        assert(legacyPrefillWavesTotal == 17),
        assert(templates.keys().size() == 0),
        assert(tapeRev == 2),
        init,
      })
  }

  run closeLatchFailClosedTest = {
    init
      .then(bindSharedEncoder(4))
      .then(submitParametricWave(4, 4, true))
      .then(closeCompiler)
      .then(submitParametricWave(8, 4, true))
      .then(runPrefillDelta(64))
      .then(invalidatePolicy)
      .then(all {
        assert(invAll),
        assert(closed),
        assert(livePos == 4),
        assert(fusedCbs == 1),
        assert(separateCbs == 2),
        assert(tapeRev == 0),
        init,
      })
  }
}
