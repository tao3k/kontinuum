// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0097:
//   - OOPP-1..6: Streaming Weaver Lease, Protected Spine N Pyramidal Compaction,
//                Loss-Gated ExFold Tri-Path MoE, and Zero-Extra-RAM Phase mmap.
//   - ATTN-1..4 & EXEC-5..7: Anchor-First FWHT Attention Short-Circuit, Head-Role
//                KV Split, Persistent Megakernel SM Reservation, & Sparse LM_HEAD.

module oopp_epistemic_attention {
  pure val BUDGET_MB = 5120
  pure val PREFILL_W4A4_MB = 4600
  pure val DECODE_PTQ1_MB = 3100
  pure val LEASE_QUOTA = 32
  pure val MAX_FOLD_FANIN = 4
  pure val TAU_FOLD_BPS = 150
  pure val TOTAL_SMS = 19
  pure val VOCAB_TOTAL = 152064
  pure val N_HEADS = 32
  pure val N_RETRIEVAL = 5
  pure val LOCAL_CAP = 196

  var stage: str            // "idle" | "streaming" | "pyramidal" | "moe_tripath" | "attn_exec" | "decode" | "cancelled"
  var activePhase: str      // "none" | "prefill_w4a4" | "decode_ptq1"
  var residentMb: int
  var leaseExecuted: int
  var leaseBilled: int
  var protectedTokens: int
  var prunableTokens: int
  var survivingTokens: int
  var protectedHalted: int
  var exfoldCount: int
  var exfoldMaxFaninSeen: int
  var exfoldProtectedViolations: int
  var fwhtFalseNegatives: int
  var reservedSms: int
  var sparseLmValid: int
  var seqLen: int
  var wavesCompleted: int

  action init = all {
    stage' = "idle",
    activePhase' = "none",
    residentMb' = 0,
    leaseExecuted' = 0,
    leaseBilled' = 0,
    protectedTokens' = 0,
    prunableTokens' = 0,
    survivingTokens' = 0,
    protectedHalted' = 0,
    exfoldCount' = 0,
    exfoldMaxFaninSeen' = 0,
    exfoldProtectedViolations' = 0,
    fwhtFalseNegatives' = 0,
    reservedSms' = 0,
    sparseLmValid' = VOCAB_TOTAL,
    seqLen' = 256,
    wavesCompleted' = 0,
  }

  // OOPP-4 + OOPP-2: Admit out-of-order streaming prefill with exclusive W4A4 phase mmap
  action startStreamingPrefill = {
    nondet prot = oneOf(Set(32, 64, 128))
    nondet bulk = oneOf(Set(128, 256, 512))
    nondet slices = oneOf(Set(4, 12, 24))
    all {
      stage == "idle" or stage == "cancelled" or stage == "decode",
      stage' = "streaming",
      activePhase' = "prefill_w4a4",
      residentMb' = PREFILL_W4A4_MB,
      leaseExecuted' = slices,
      leaseBilled' = slices,
      protectedTokens' = prot,
      prunableTokens' = bulk,
      survivingTokens' = prot + bulk,
      protectedHalted' = 0,
      exfoldCount' = 0,
      exfoldMaxFaninSeen' = 0,
      exfoldProtectedViolations' = 0,
      fwhtFalseNegatives' = 0,
      reservedSms' = 8,
      sparseLmValid' = VOCAB_TOTAL,
      seqLen' = prot + bulk,
      wavesCompleted' = wavesCompleted,
    }
  }

  // OOPP-4: Upstream cancellation settles strictly within executed <= leaseQuota
  action cancelStreamingLease = all {
    stage == "streaming",
    stage' = "cancelled",
    activePhase' = "none",
    residentMb' = 0,
    leaseExecuted' = leaseExecuted,
    leaseBilled' = if (leaseExecuted <= LEASE_QUOTA) leaseExecuted else LEASE_QUOTA,
    protectedTokens' = protectedTokens,
    prunableTokens' = prunableTokens,
    survivingTokens' = survivingTokens,
    protectedHalted' = protectedHalted,
    exfoldCount' = exfoldCount,
    exfoldMaxFaninSeen' = exfoldMaxFaninSeen,
    exfoldProtectedViolations' = exfoldProtectedViolations,
    fwhtFalseNegatives' = fwhtFalseNegatives,
    reservedSms' = 0,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  // OOPP-1: Pyramidal L_lex halt & dense compaction preserving 100% of Protected Spine N
  action pyramidalCompact = {
    nondet keptBulk = oneOf(Set(32, 64, 128))
    val actualKept = if (keptBulk <= prunableTokens) keptBulk else prunableTokens
    all {
      stage == "streaming",
      stage' = "pyramidal",
      activePhase' = activePhase,
      residentMb' = residentMb,
      leaseExecuted' = leaseExecuted,
      leaseBilled' = leaseBilled,
      protectedTokens' = protectedTokens,
      prunableTokens' = prunableTokens,
      survivingTokens' = protectedTokens + actualKept,
      protectedHalted' = 0,
      exfoldCount' = exfoldCount,
      exfoldMaxFaninSeen' = exfoldMaxFaninSeen,
      exfoldProtectedViolations' = exfoldProtectedViolations,
      fwhtFalseNegatives' = fwhtFalseNegatives,
      reservedSms' = reservedSms,
      sparseLmValid' = sparseLmValid,
      seqLen' = seqLen,
      wavesCompleted' = wavesCompleted,
    }
  }

  // OOPP-3: Loss-gated ExFold tri-path MoE routing respecting fan-in cap & protected immunity
  action routeMoeTriPath = {
    nondet isProt = oneOf(Set(true, false))
    nondet lossBps = oneOf(Set(20, 90, 220))
    nondet fanin = oneOf(Set(0, 2, 4))
    val admitFold = (not(isProt)) and (lossBps < TAU_FOLD_BPS) and (fanin < MAX_FOLD_FANIN)
    all {
      stage == "pyramidal",
      stage' = "moe_tripath",
      activePhase' = activePhase,
      residentMb' = residentMb,
      leaseExecuted' = leaseExecuted,
      leaseBilled' = leaseBilled,
      protectedTokens' = protectedTokens,
      prunableTokens' = prunableTokens,
      survivingTokens' = survivingTokens,
      protectedHalted' = protectedHalted,
      exfoldCount' = if (admitFold) exfoldCount + 1 else exfoldCount,
      exfoldMaxFaninSeen' = if (admitFold) (fanin + 1) else exfoldMaxFaninSeen,
      exfoldProtectedViolations' = exfoldProtectedViolations,
      fwhtFalseNegatives' = fwhtFalseNegatives,
      reservedSms' = 16,
      sparseLmValid' = sparseLmValid,
      seqLen' = seqLen,
      wavesCompleted' = wavesCompleted,
    }
  }

  // ATTN-1..4 + EXEC-6: Anchor-first FWHT attention & persistent Megakernel reservation
  action executeAttentionWave = {
    nondet sTrue = oneOf(Set(100, 400, 1200))
    nondet slack = oneOf(Set(50, 150, 300))
    val sUpper = sTrue + slack
    val mRun = 2600
    val theta = 1800
    val skip = (sUpper + theta) < mRun
    val fnViol = skip and ((sTrue + theta) >= mRun)
    all {
      stage == "moe_tripath",
      stage' = "attn_exec",
      activePhase' = activePhase,
      residentMb' = residentMb,
      leaseExecuted' = leaseExecuted,
      leaseBilled' = leaseBilled,
      protectedTokens' = protectedTokens,
      prunableTokens' = prunableTokens,
      survivingTokens' = survivingTokens,
      protectedHalted' = protectedHalted,
      exfoldCount' = exfoldCount,
      exfoldMaxFaninSeen' = exfoldMaxFaninSeen,
      exfoldProtectedViolations' = exfoldProtectedViolations,
      fwhtFalseNegatives' = if (fnViol) fwhtFalseNegatives + 1 else fwhtFalseNegatives,
      reservedSms' = 16,
      sparseLmValid' = sparseLmValid,
      seqLen' = seqLen,
      wavesCompleted' = wavesCompleted,
    }
  }

  // OOPP-2 + EXEC-5: Switch exclusively to ptq1 decode phase & grammar-pruned sparse LM_HEAD
  action enterDecodePhase = {
    nondet vValid = oneOf(Set(64, 512, 2048, VOCAB_TOTAL))
    all {
      stage == "attn_exec",
      stage' = "decode",
      activePhase' = "decode_ptq1",
      residentMb' = DECODE_PTQ1_MB,
      leaseExecuted' = leaseExecuted,
      leaseBilled' = leaseBilled,
      protectedTokens' = protectedTokens,
      prunableTokens' = prunableTokens,
      survivingTokens' = survivingTokens,
      protectedHalted' = protectedHalted,
      exfoldCount' = exfoldCount,
      exfoldMaxFaninSeen' = exfoldMaxFaninSeen,
      exfoldProtectedViolations' = exfoldProtectedViolations,
      fwhtFalseNegatives' = fwhtFalseNegatives,
      reservedSms' = 12,
      sparseLmValid' = vValid,
      seqLen' = seqLen,
      wavesCompleted' = wavesCompleted + 1,
    }
  }

  action step = any {
    startStreamingPrefill,
    cancelStreamingLease,
    pyramidalCompact,
    routeMoeTriPath,
    executeAttentionWave,
    enterDecodePhase,
  }

  // Formal safety invariants
  val invPhaseMemoryExclusive = residentMb <= BUDGET_MB
  val invProtectedSpineImmune = protectedHalted == 0 and survivingTokens >= protectedTokens
  val invExFoldSafe = exfoldProtectedViolations == 0 and exfoldMaxFaninSeen <= MAX_FOLD_FANIN
  val invLeaseBounded = leaseBilled >= 0 and leaseBilled <= leaseExecuted and leaseExecuted <= LEASE_QUOTA
  val invFwhtZeroFalseNegative = fwhtFalseNegatives == 0
  val invHeadRoleKvReduced =
    val effLocal = if (seqLen < LOCAL_CAP) seqLen else LOCAL_CAP
    (N_RETRIEVAL * seqLen + (N_HEADS - N_RETRIEVAL) * effLocal) <= (N_HEADS * seqLen)
  val invMegakernelDeadlockFree = reservedSms >= 0 and reservedSms <= TOTAL_SMS
  val invSparseLmHeadValid = sparseLmValid > 0 and sparseLmValid <= VOCAB_TOTAL

  val invAll = all {
    invPhaseMemoryExclusive,
    invProtectedSpineImmune,
    invExFoldSafe,
    invLeaseBounded,
    invFwhtZeroFalseNegative,
    invHeadRoleKvReduced,
    invMegakernelDeadlockFree,
    invSparseLmHeadValid,
  }
}
