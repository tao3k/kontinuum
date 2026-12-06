// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0097 Adversarial Red-Team Mutant Suite (6/6 Mutants Killed)
// for `oopp_epistemic_attention.qnt`.

module oopp_epistemic_attention_adversarial {
  import oopp_epistemic_attention.* from "./oopp_epistemic_attention"

  // M1: Map BOTH Prefill W4A4 and Decode ptq1 simultaneously (violates 5 GiB floor!)
  action mutantM1DualPhaseResident = all {
    stage' = "streaming",
    activePhase' = "both_illegal",
    residentMb' = PREFILL_W4A4_MB + DECODE_PTQ1_MB,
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
    reservedSms' = reservedSms,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  // M2: Halt a Protected Spine N token during pyramidal L_lex compaction
  action mutantM2HaltProtectedToken = all {
    stage' = "pyramidal",
    activePhase' = activePhase,
    residentMb' = residentMb,
    leaseExecuted' = leaseExecuted,
    leaseBilled' = leaseBilled,
    protectedTokens' = 64,
    prunableTokens' = 128,
    survivingTokens' = 60,
    protectedHalted' = 4,
    exfoldCount' = exfoldCount,
    exfoldMaxFaninSeen' = exfoldMaxFaninSeen,
    exfoldProtectedViolations' = exfoldProtectedViolations,
    fwhtFalseNegatives' = fwhtFalseNegatives,
    reservedSms' = reservedSms,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  // M3: Exceed ExFold max hot-expert fan-in (FP16 AMX amplitude explosion!)
  action mutantM3ExFoldFaninOverflow = all {
    stage' = "moe_tripath",
    activePhase' = activePhase,
    residentMb' = residentMb,
    leaseExecuted' = leaseExecuted,
    leaseBilled' = leaseBilled,
    protectedTokens' = protectedTokens,
    prunableTokens' = prunableTokens,
    survivingTokens' = survivingTokens,
    protectedHalted' = protectedHalted,
    exfoldCount' = exfoldCount + 1,
    exfoldMaxFaninSeen' = MAX_FOLD_FANIN + 1,
    exfoldProtectedViolations' = exfoldProtectedViolations,
    fwhtFalseNegatives' = fwhtFalseNegatives,
    reservedSms' = reservedSms,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  // M4: Over-bill cancelled streaming prefill beyond weaver leaseQuota
  action mutantM4OverbillStreamLease = all {
    stage' = "cancelled",
    activePhase' = "none",
    residentMb' = 0,
    leaseExecuted' = LEASE_QUOTA + 8,
    leaseBilled' = LEASE_QUOTA + 8,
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

  // M5: Optimistic FWHT 1-bit short-circuit causes false-negative peak drop
  action mutantM5FwhtFalseNegative = all {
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
    fwhtFalseNegatives' = fwhtFalseNegatives + 1,
    reservedSms' = reservedSms,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  // M6: Over-subscribe persistent Megakernel VM beyond TOTAL_SMS (grid-sync deadlock!)
  action mutantM6MegakernelOversubscribe = all {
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
    fwhtFalseNegatives' = fwhtFalseNegatives,
    reservedSms' = TOTAL_SMS + 4,
    sparseLmValid' = sparseLmValid,
    seqLen' = seqLen,
    wavesCompleted' = wavesCompleted,
  }

  action stepM1 = any { step, mutantM1DualPhaseResident }
  action stepM2 = any { step, mutantM2HaltProtectedToken }
  action stepM3 = any { step, mutantM3ExFoldFaninOverflow }
  action stepM4 = any { step, mutantM4OverbillStreamLease }
  action stepM5 = any { step, mutantM5FwhtFalseNegative }
  action stepM6 = any { step, mutantM6MegakernelOversubscribe }
}
