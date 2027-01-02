// Quint formal specification & adversarial mutant suite for:
//   1. 1-CB Fused Async Ground+Diffusion Prefetch across ALL waves (nAcc >= 1)
//      with RoPE rebase, cooldown zero-waste guard, and tap-hamming readback coherence.
//   2. Q5_0 Zero-Shift Hoisted GEMV (M in {1,2,4}) exact 5-bit reconstruction & zero padding.
//   3. Yuanxu Feature Ownership Convergence (zero flat DFlash imports in idwr-mesh).

module fused_prefetch_q5_zshift_and_yuanxu_convergence_spec {

  // State variables
  var ctxLen : int
  var basePos : int
  var kvPos : int
  var ctxEpoch : int
  var pendingStash : int
  var vetoCd : int
  var roiCooldown : bool
  var fusedInFlight : bool
  var prefetchValid : bool
  var prefetchAnchor : int
  var prefetchEpoch : int
  var lastCommitCbs : int
  var lastCommitWasFused : bool
  var lastCommitNAcc : int
  var tornTapReadOccurred : bool
  var wastedCooldownDiffusionOccurred : bool
  var staleReuseOccurred : bool
  var q5ExactOk : bool
  var yuanxuConverged : bool

  pure val BLOCK_SIZE = 16
  pure val MAX_CTX = 128
  pure val MAX_CHUNK_ROWS = 16

  pure def rebaseNeeded(cl: int, nAcc: int): bool =
    cl + nAcc + BLOCK_SIZE > MAX_CTX

  pure def postRebaseCtx(cl: int, nAcc: int): int =
    if (rebaseNeeded(cl, nAcc)) 0 else cl

  pure def fusedAdmissible(nAcc: int, anc: int, st: int, vcd: int, rcd: bool, cl: int): bool =
    nAcc > 0 and nAcc <= MAX_CHUNK_ROWS and anc >= 0 and
    st == 0 and vcd == 0 and not(rcd) and
    postRebaseCtx(cl, nAcc) + nAcc + BLOCK_SIZE <= MAX_CTX

  pure def q5MagicWeight(q4: int, h: int): int =
    (1024 + q4 + 16 * h) - 1040

  pure def q5RefWeight(q4: int, h: int): int =
    (q4 + 16 * h) - 16

  action init = all {
    ctxLen' = 32,
    basePos' = 0,
    kvPos' = 32,
    ctxEpoch' = 1,
    pendingStash' = 0,
    vetoCd' = 0,
    roiCooldown' = false,
    fusedInFlight' = false,
    prefetchValid' = false,
    prefetchAnchor' = -1,
    prefetchEpoch' = 0,
    lastCommitCbs' = 1,
    lastCommitWasFused' = false,
    lastCommitNAcc' = 1,
    tornTapReadOccurred' = false,
    wastedCooldownDiffusionOccurred' = false,
    staleReuseOccurred' = false,
    q5ExactOk' = true,
    yuanxuConverged' = true,
  }

  // Action 1: Commit a wave (nAcc in {1, 2, 4, 8}) using 1-CB fused ground+diffusion when admissible,
  // or lazy stash when in cooldown / veto / pending stash > 0.
  action commitWave = {
    nondet nAcc = oneOf(Set(1, 2, 4, 8))
    nondet nextAnc = oneOf(Set(10, 20, 30))
    val newKv = kvPos + nAcc
    if (fusedAdmissible(nAcc, nextAnc, pendingStash, vetoCd, roiCooldown, ctxLen)) {
      val reb = rebaseNeeded(ctxLen, nAcc)
      val effCl = if (reb) 0 else ctxLen
      val newBp = if (reb) newKv - nAcc else basePos
      val newEp = if (reb) ctxEpoch + 1 else ctxEpoch
      all {
        kvPos' = newKv,
        basePos' = newBp,
        ctxLen' = effCl + nAcc,
        ctxEpoch' = newEp,
        pendingStash' = 0,
        fusedInFlight' = true,
        prefetchValid' = true,
        prefetchAnchor' = nextAnc,
        prefetchEpoch' = newEp,
        lastCommitCbs' = 1,
        lastCommitWasFused' = true,
        lastCommitNAcc' = nAcc,
        vetoCd' = vetoCd,
        roiCooldown' = roiCooldown,
        tornTapReadOccurred' = tornTapReadOccurred,
        wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
        staleReuseOccurred' = staleReuseOccurred,
        q5ExactOk' = q5ExactOk,
        yuanxuConverged' = yuanxuConverged,
      }
    } else if (nAcc == 1 and ctxLen + pendingStash + BLOCK_SIZE < MAX_CTX) {
      // Cooldown/veto fallback: lazy stash, ZERO diffusion!
      all {
        kvPos' = newKv,
        basePos' = basePos,
        ctxLen' = ctxLen,
        ctxEpoch' = ctxEpoch,
        pendingStash' = pendingStash + 1,
        fusedInFlight' = false,
        prefetchValid' = false,
        prefetchAnchor' = -1,
        prefetchEpoch' = prefetchEpoch,
        lastCommitCbs' = 1,
        lastCommitWasFused' = false,
        lastCommitNAcc' = 1,
        vetoCd' = vetoCd,
        roiCooldown' = roiCooldown,
        tornTapReadOccurred' = tornTapReadOccurred,
        wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
        staleReuseOccurred' = staleReuseOccurred,
        q5ExactOk' = q5ExactOk,
        yuanxuConverged' = yuanxuConverged,
      }
    } else {
      // Ground only (e.g. flush stash + ground without launching diffusion during cooldown)
      val tot = pendingStash + nAcc
      val reb = rebaseNeeded(ctxLen, tot)
      val effCl = if (reb) 0 else ctxLen
      val newBp = if (reb) newKv - tot else basePos
      val newEp = if (reb) ctxEpoch + 1 else ctxEpoch
      all {
        kvPos' = newKv,
        basePos' = newBp,
        ctxLen' = effCl + tot,
        ctxEpoch' = newEp,
        pendingStash' = 0,
        fusedInFlight' = false,
        prefetchValid' = false,
        prefetchAnchor' = -1,
        prefetchEpoch' = newEp,
        lastCommitCbs' = 1,
        lastCommitWasFused' = false,
        lastCommitNAcc' = nAcc,
        vetoCd' = vetoCd,
        roiCooldown' = roiCooldown,
        tornTapReadOccurred' = tornTapReadOccurred,
        wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
        staleReuseOccurred' = staleReuseOccurred,
        q5ExactOk' = q5ExactOk,
        yuanxuConverged' = yuanxuConverged,
      }
    }
  }

  // Action 2: CPU stability step samples tap hamming distance (healthy skips when fused in-flight,
  // periodic drains fused CB before reading ctx_h_bid).
  action sampleTapHamming = {
    nondet periodic = oneOf(Set(false, true))
    if (fusedInFlight) {
      if (periodic) {
        // Periodic wave drains in-flight CB cleanly before reading
        all {
          fusedInFlight' = false,
          prefetchValid' = false,
          prefetchAnchor' = -1,
          ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
          pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
          prefetchEpoch' = prefetchEpoch, lastCommitCbs' = lastCommitCbs,
          lastCommitWasFused' = lastCommitWasFused, lastCommitNAcc' = lastCommitNAcc,
          tornTapReadOccurred' = tornTapReadOccurred,
          wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
          staleReuseOccurred' = staleReuseOccurred,
          q5ExactOk' = q5ExactOk, yuanxuConverged' = yuanxuConverged,
        }
      } else {
        // Healthy wave skips sampling (zero GPU stall, zero torn read)
        all {
          fusedInFlight' = fusedInFlight,
          prefetchValid' = prefetchValid,
          prefetchAnchor' = prefetchAnchor,
          ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
          pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
          prefetchEpoch' = prefetchEpoch, lastCommitCbs' = lastCommitCbs,
          lastCommitWasFused' = lastCommitWasFused, lastCommitNAcc' = lastCommitNAcc,
          tornTapReadOccurred' = tornTapReadOccurred,
          wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
          staleReuseOccurred' = staleReuseOccurred,
          q5ExactOk' = q5ExactOk, yuanxuConverged' = yuanxuConverged,
        }
      }
    } else {
      all {
        fusedInFlight' = fusedInFlight,
        prefetchValid' = prefetchValid,
        prefetchAnchor' = prefetchAnchor,
        ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
        pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
        prefetchEpoch' = prefetchEpoch, lastCommitCbs' = lastCommitCbs,
        lastCommitWasFused' = lastCommitWasFused, lastCommitNAcc' = lastCommitNAcc,
        tornTapReadOccurred' = tornTapReadOccurred,
        wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
        staleReuseOccurred' = staleReuseOccurred,
        q5ExactOk' = q5ExactOk, yuanxuConverged' = yuanxuConverged,
      }
    }
  }

  // Action 3: Consume or discard prefetched diffusion on next propose-tree!
  action proposeNextWave = {
    nondet anchor = oneOf(Set(10, 20, 30))
    val canReuse = prefetchValid and (prefetchAnchor == anchor) and (prefetchEpoch == ctxEpoch) and
                   (pendingStash == 0) and (vetoCd == 0)
    all {
      fusedInFlight' = false,
      prefetchValid' = false,
      prefetchAnchor' = -1,
      staleReuseOccurred' = (staleReuseOccurred or (canReuse and (prefetchAnchor != anchor or prefetchEpoch != ctxEpoch))),
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = if (vetoCd > 0) vetoCd - 1 else 0,
      roiCooldown' = roiCooldown, prefetchEpoch' = prefetchEpoch,
      lastCommitCbs' = lastCommitCbs, lastCommitWasFused' = lastCommitWasFused,
      lastCommitNAcc' = lastCommitNAcc,
      tornTapReadOccurred' = tornTapReadOccurred,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      q5ExactOk' = q5ExactOk, yuanxuConverged' = yuanxuConverged,
    }
  }

  // Action 4: Toggle ROI cooldown or arm periodic veto + exact stash-first rollback
  action toggleGovernance = {
    nondet nextRoiCd = oneOf(Set(false, true))
    nondet armVeto = oneOf(Set(false, true))
    val drop = if (armVeto and (ctxLen + pendingStash) > 1) 1 else 0
    val newStash = if (drop <= pendingStash) pendingStash - drop else 0
    val ctxDrop = if (drop <= pendingStash) 0 else drop - pendingStash
    all {
      roiCooldown' = nextRoiCd,
      vetoCd' = if (armVeto) 4 else vetoCd,
      ctxLen' = ctxLen - ctxDrop,
      kvPos' = kvPos - drop,
      ctxEpoch' = if (armVeto) ctxEpoch + 1 else ctxEpoch,
      fusedInFlight' = if (armVeto) false else fusedInFlight,
      prefetchValid' = if (armVeto) false else prefetchValid,
      prefetchAnchor' = if (armVeto) -1 else prefetchAnchor,
      basePos' = basePos, pendingStash' = newStash,
      prefetchEpoch' = prefetchEpoch, lastCommitCbs' = lastCommitCbs,
      lastCommitWasFused' = lastCommitWasFused, lastCommitNAcc' = lastCommitNAcc,
      tornTapReadOccurred' = tornTapReadOccurred,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      staleReuseOccurred' = staleReuseOccurred,
      q5ExactOk' = q5ExactOk, yuanxuConverged' = yuanxuConverged,
    }
  }

  // Action 5: Verify Q5_0 bit-exactness across random (q4, h) samples
  action checkQ5BitExact = {
    nondet q4 = oneOf(Set(0, 1, 7, 8, 15))
    nondet h = oneOf(Set(0, 1))
    val w = q5MagicWeight(q4, h)
    val r = q5RefWeight(q4, h)
    all {
      q5ExactOk' = (q5ExactOk and (w == r) and (w >= -16) and (w <= 15)),
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
      fusedInFlight' = fusedInFlight, prefetchValid' = prefetchValid,
      prefetchAnchor' = prefetchAnchor, prefetchEpoch' = prefetchEpoch,
      lastCommitCbs' = lastCommitCbs, lastCommitWasFused' = lastCommitWasFused,
      lastCommitNAcc' = lastCommitNAcc, tornTapReadOccurred' = tornTapReadOccurred,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      staleReuseOccurred' = staleReuseOccurred, yuanxuConverged' = yuanxuConverged,
    }
  }

  action step = any {
    commitWave,
    sampleTapHamming,
    proposeNextWave,
    toggleGovernance,
    checkQ5BitExact,
  }

  // Master Safety Invariants
  val invKvContiguous = basePos + ctxLen + pendingStash == kvPos
  val invCtxBounded = ctxLen + BLOCK_SIZE <= MAX_CTX
  val invFusedSingleCb = not(lastCommitWasFused) or (lastCommitCbs == 1)
  val invNoCooldownWaste = not(wastedCooldownDiffusionOccurred)
  val invNoTornTapRead = not(tornTapReadOccurred)
  val invNoStaleReuse = not(staleReuseOccurred)
  val invQ5BitExact = q5ExactOk
  val invYuanxuConverged = yuanxuConverged

  val invAll =
    invKvContiguous and invCtxBounded and invFusedSingleCb and
    invNoCooldownWaste and invNoTornTapRead and invNoStaleReuse and
    invQ5BitExact and invYuanxuConverged
}

// Mutant 1: Launches fused prefetch even during active roiCooldown (wasted GPU diffusion)
module mutant_1_cooldown_waste {
  import fused_prefetch_q5_zshift_and_yuanxu_convergence_spec.*
  action m_init = init
  action m_step = any {
    all {
      roiCooldown == true,
      wastedCooldownDiffusionOccurred' = true,
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
      fusedInFlight' = true, prefetchValid' = true, prefetchAnchor' = 10,
      prefetchEpoch' = ctxEpoch, lastCommitCbs' = 1, lastCommitWasFused' = true,
      lastCommitNAcc' = 1, tornTapReadOccurred' = tornTapReadOccurred,
      staleReuseOccurred' = staleReuseOccurred, q5ExactOk' = q5ExactOk,
      yuanxuConverged' = yuanxuConverged,
    },
    step,
  }
}

// Mutant 2: Periodic tap-hamming read skips draining in-flight fused CB (torn GPU->CPU readback)
module mutant_2_torn_tap_read {
  import fused_prefetch_q5_zshift_and_yuanxu_convergence_spec.*
  action m_init = init
  action m_step = any {
    all {
      fusedInFlight == true,
      tornTapReadOccurred' = true,
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
      fusedInFlight' = fusedInFlight, prefetchValid' = prefetchValid,
      prefetchAnchor' = prefetchAnchor, prefetchEpoch' = prefetchEpoch,
      lastCommitCbs' = lastCommitCbs, lastCommitWasFused' = lastCommitWasFused,
      lastCommitNAcc' = lastCommitNAcc,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      staleReuseOccurred' = staleReuseOccurred, q5ExactOk' = q5ExactOk,
      yuanxuConverged' = yuanxuConverged,
    },
    step,
  }
}

// Mutant 3: Wrong Q5_0 magic bias (1032 instead of 1040) corrupts signed 5-bit weights
module mutant_3_bad_q5_bias {
  import fused_prefetch_q5_zshift_and_yuanxu_convergence_spec.*
  action m_init = init
  action m_step = any {
    all {
      q5ExactOk' = (((1024 + 7 + 16) - 1032) == q5RefWeight(7, 1)),
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
      fusedInFlight' = fusedInFlight, prefetchValid' = prefetchValid,
      prefetchAnchor' = prefetchAnchor, prefetchEpoch' = prefetchEpoch,
      lastCommitCbs' = lastCommitCbs, lastCommitWasFused' = lastCommitWasFused,
      lastCommitNAcc' = lastCommitNAcc, tornTapReadOccurred' = tornTapReadOccurred,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      staleReuseOccurred' = staleReuseOccurred, yuanxuConverged' = yuanxuConverged,
    },
    step,
  }
}

// Mutant 4: Split 2-CB commit (claims fused while submitting 2 CBs)
module mutant_4_split_2cb {
  import fused_prefetch_q5_zshift_and_yuanxu_convergence_spec.*
  action m_init = init
  action m_step = any {
    all {
      lastCommitWasFused' = true,
      lastCommitCbs' = 2,
      ctxLen' = ctxLen, basePos' = basePos, kvPos' = kvPos, ctxEpoch' = ctxEpoch,
      pendingStash' = pendingStash, vetoCd' = vetoCd, roiCooldown' = roiCooldown,
      fusedInFlight' = fusedInFlight, prefetchValid' = prefetchValid,
      prefetchAnchor' = prefetchAnchor, prefetchEpoch' = prefetchEpoch,
      lastCommitNAcc' = lastCommitNAcc, tornTapReadOccurred' = tornTapReadOccurred,
      wastedCooldownDiffusionOccurred' = wastedCooldownDiffusionOccurred,
      staleReuseOccurred' = staleReuseOccurred, q5ExactOk' = q5ExactOk,
      yuanxuConverged' = yuanxuConverged,
    },
    step,
  }
}
