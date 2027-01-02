// Quint state-machine specification for ZeroBarrierDenseWaveAndKmslSealLaw (ZB-1..ZB-4)
// Verified with: quint run ... --invariant=invAll --max-samples=2000 --max-steps=80
module zero_barrier_dense_wave_and_kmsl_seal_spec {

  // Pure predicates matching Lean 4 + Scheme implementations
  pure def underOccPenPct(n: int, bn: int, cus: int, minTgs: int): int = {
    if (n <= 0 or bn <= 0 or cus <= 0 or minTgs <= 0) 100
    else {
      val gridTgs = (n + bn - 1) / bn
      val targetTgs = cus * minTgs
      if (gridTgs >= targetTgs) 100
      else {
        val raw = (targetTgs * 100 + gridTgs - 1) / gridTgs
        if (raw > 300) 300 else raw
      }
    }
  }

  pure def sb2LiveRegs(m: int, stagedWeights: int): int = 20 + m * stagedWeights

  pure def kmslSealAdmissible(storedCk: int, compCk: int, storedSymDig: int, activeSymDig: int): bool =
    storedCk == compCk and storedSymDig > 0 and storedSymDig == activeSymDig

  pure def shannonCapPct(certRank: int, hValid: bool, hMbits: int, basePct: int): int = {
    if (certRank >= 2 or basePct <= 0) 0
    else {
      val clamped = if (basePct < 125) 125 else if (basePct > 300) 300 else basePct
      if (certRank == 1 or not(hValid)) clamped
      else if (hMbits <= 1500) (if (clamped < 125) clamped else 125)
      else if (hMbits <= 2500) (if (clamped < 150) clamped else 150)
      else clamped
    }
  }

  // Mutable adversarial state machine
  var lastN: int
  var lastBn: int
  var lastCus: int
  var lastMinTgs: int
  var lastOccPen: int

  var lastM: int
  var lastSw: int
  var lastRegs: int

  var cacheCk: int
  var actualCk: int
  var cacheSymDig: int
  var activeSymDig: int
  var lastFastLoadUsed: bool
  var unsafeBypassViolations: int

  var lastCertRank: int
  var lastHValid: bool
  var lastHMbits: int
  var lastBasePct: int
  var lastCapPct: int

  action init = all {
    lastN' = 2048,
    lastBn' = 4,
    lastCus' = 20,
    lastMinTgs' = 2,
    lastOccPen' = 100,
    lastM' = 4,
    lastSw' = 1,
    lastRegs' = 24,
    cacheCk' = 1001,
    actualCk' = 1001,
    cacheSymDig' = 5005,
    activeSymDig' = 5005,
    lastFastLoadUsed' = false,
    unsafeBypassViolations' = 0,
    lastCertRank' = 2,
    lastHValid' = false,
    lastHMbits' = 0,
    lastBasePct' = 150,
    lastCapPct' = 0,
  }

  // Adversarial Action 1 (ZB-1): test diverse (N, bn, cus, minTgs) hardware profiles
  action evalOccupancy = {
    nondet n = oneOf(Set(512, 1024, 2048, 2112, 4096, 8192))
    nondet bn = oneOf(Set(4, 8, 16, 32, 64))
    nondet cus = oneOf(Set(10, 16, 20, 32, 40))
    nondet mt = oneOf(Set(1, 2, 4))
    all {
      lastN' = n,
      lastBn' = bn,
      lastCus' = cus,
      lastMinTgs' = mt,
      lastOccPen' = underOccPenPct(n, bn, cus, mt),
      lastM' = lastM, lastSw' = lastSw, lastRegs' = lastRegs,
      cacheCk' = cacheCk, actualCk' = actualCk,
      cacheSymDig' = cacheSymDig, activeSymDig' = activeSymDig,
      lastFastLoadUsed' = lastFastLoadUsed,
      unsafeBypassViolations' = unsafeBypassViolations,
      lastCertRank' = lastCertRank, lastHValid' = lastHValid,
      lastHMbits' = lastHMbits, lastBasePct' = lastBasePct, lastCapPct' = lastCapPct,
    }
  }

  // Adversarial Action 2 (ZB-2): schedule zero-barrier sb2 Linear (sw=1) or GLU (sw=2) for M in {1,2,4,8}
  action evalSb2Regs = {
    nondet m = oneOf(Set(1, 2, 4, 8))
    nondet sw = oneOf(Set(1, 2))
    all {
      lastM' = m,
      lastSw' = sw,
      lastRegs' = sb2LiveRegs(m, sw),
      lastN' = lastN, lastBn' = lastBn, lastCus' = lastCus, lastMinTgs' = lastMinTgs, lastOccPen' = lastOccPen,
      cacheCk' = cacheCk, actualCk' = actualCk,
      cacheSymDig' = cacheSymDig, activeSymDig' = activeSymDig,
      lastFastLoadUsed' = lastFastLoadUsed,
      unsafeBypassViolations' = unsafeBypassViolations,
      lastCertRank' = lastCertRank, lastHValid' = lastHValid,
      lastHMbits' = lastHMbits, lastBasePct' = lastBasePct, lastCapPct' = lastCapPct,
    }
  }

  // Adversarial Action 3 (ZB-3): corrupt payload, zero legacy seal, or drift required-symbol list
  action evalKmslLoad = {
    nondet sck = oneOf(Set(1001, 1002))
    nondet ack = oneOf(Set(1001, 1002))
    nondet sdig = oneOf(Set(0, 5005, 5006))
    nondet adig = oneOf(Set(5005, 5006))
    val adm = kmslSealAdmissible(sck, ack, sdig, adig)
    val bad = adm and (sck != ack or sdig == 0 or sdig != adig)
    all {
      cacheCk' = sck,
      actualCk' = ack,
      cacheSymDig' = sdig,
      activeSymDig' = adig,
      lastFastLoadUsed' = adm,
      unsafeBypassViolations' = if (bad) unsafeBypassViolations + 1 else unsafeBypassViolations,
      lastN' = lastN, lastBn' = lastBn, lastCus' = lastCus, lastMinTgs' = lastMinTgs, lastOccPen' = lastOccPen,
      lastM' = lastM, lastSw' = lastSw, lastRegs' = lastRegs,
      lastCertRank' = lastCertRank, lastHValid' = lastHValid,
      lastHMbits' = lastHMbits, lastBasePct' = lastBasePct, lastCapPct' = lastCapPct,
    }
  }

  // Adversarial Action 4 (ZB-4): evaluate Shannon-envelope wave-union cap across entropy & cert ranks
  action evalShannonCap = {
    nondet rk = oneOf(Set(0, 1, 2))
    nondet hv = oneOf(Set(true, false))
    nondet hm = oneOf(Set(0, 800, 1500, 1501, 2500, 2501, 4000))
    nondet bp = oneOf(Set(0, 125, 150, 200, 250))
    all {
      lastCertRank' = rk,
      lastHValid' = hv,
      lastHMbits' = hm,
      lastBasePct' = bp,
      lastCapPct' = shannonCapPct(rk, hv, hm, bp),
      lastN' = lastN, lastBn' = lastBn, lastCus' = lastCus, lastMinTgs' = lastMinTgs, lastOccPen' = lastOccPen,
      lastM' = lastM, lastSw' = lastSw, lastRegs' = lastRegs,
      cacheCk' = cacheCk, actualCk' = actualCk,
      cacheSymDig' = cacheSymDig, activeSymDig' = activeSymDig,
      lastFastLoadUsed' = lastFastLoadUsed,
      unsafeBypassViolations' = unsafeBypassViolations,
    }
  }

  action step = any {
    evalOccupancy,
    evalSb2Regs,
    evalKmslLoad,
    evalShannonCap,
  }

  // Invariants
  val invOccBounds = lastOccPen >= 100 and lastOccPen <= 300
  val invSb2NoSpill = lastRegs <= 36
  val invKmslFailClosed = unsafeBypassViolations == 0 and
    (lastFastLoadUsed implies (cacheCk == actualCk and cacheSymDig > 0 and cacheSymDig == activeSymDig))
  val invZeroUlpUnbounded = (lastCertRank >= 2) implies (lastCapPct == 0)
  val invBoundedKlMonotone =
    shannonCapPct(0, true, 1200, 150) <= shannonCapPct(0, true, 2000, 150) and
    shannonCapPct(0, true, 2000, 250) <= shannonCapPct(0, true, 3000, 250)

  val invAll = invOccBounds and invSb2NoSpill and invKmslFailClosed and invZeroUlpUnbounded and invBoundedKlMonotone
}
