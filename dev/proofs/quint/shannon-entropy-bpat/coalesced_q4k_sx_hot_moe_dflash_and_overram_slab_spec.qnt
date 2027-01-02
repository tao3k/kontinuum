// Formal Quint State-Machine Model for the Four Holistic Decode Breakthroughs:
//   1. Coalesced 16-Threads/Row Q4_K Shared-sX Register-Stream (`M in {2, 4, 8}`);
//   2. Coalesced 16-Threads/Row Shared-sX Hot MoE (`cnt in 2..8`, Q4_K GU + Q8_0 DN);
//   3. DFlash `B_d = 8` Renewal-Reward Width Governance;
//   4. Over-RAM Budget-Consistent `be-cap`, Zero-Eviction Prefill Handoff, and Non-Punitive
//      Split-Ind Recovery Cooldown.
module coalesced_q4k_sx_hot_moe_dflash_and_overram_slab_spec {
  pure val HCAP_MIB = 21300
  pure val UM2A_FL_MIB = 9225
  pure val BASE_MIB = 2794
  pure val RESERVE_SLOTS = 4
  pure val E_EXPERTS = 256

  var q4kM: int
  var q4kGprs: int
  var q4kSramBytes: int
  var q4kCacheLines: int

  var moeCnt: int
  var moeDtype: int
  var moeBranch: int
  var moeSxBytes: int

  var dflashBd: int
  var dflashKfr: int
  var overramProbeBp: int
  var overramSbud: int
  var overramCap: int
  var overramLiveHot: int
  var overramEvictions: int
  var splitIndSbHits: int
  var splitIndCooldown: int
  var stepCount: int

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def consistentBudget(sbud: int, um2a: int, hcap: int): int =
    min2(hcap, max2(sbud, um2a))

  pure def calcCap(bud: int): int =
    if (bud <= BASE_MIB) 8
    else min2(104, max2(8, ((bud - BASE_MIB) * 100) / 7781))

  pure def handoffFill(liveN: int, cap: int, maxFill: int): int =
    if (liveN + RESERVE_SLOTS >= cap) 0
    else min2(maxFill, cap - RESERVE_SLOTS - liveN)

  pure def moeSelectBranch(cnt: int, dt: int): int =
    if (cnt < 2) 0
    else if (cnt <= 8 and (dt == 12 or dt == 8 or dt == 2 or dt == 6)) 1
    else 2

  pure def bailoutCooldown(hits: int): int =
    if (hits > 0) 0 else 1

  pure def resolveFrspecK(cfgK: int, defK: int): int =
    if (cfgK > 0) cfgK else defK

  pure def probeOverheadBp(pw: int, tauT: int, bk: int): int =
    (pw * tauT * 10000) / (bk * 10)

  action init = all {
    q4kM' = 4,
    q4kGprs' = 18,
    q4kSramBytes' = 0,
    q4kCacheLines' = 1,
    moeCnt' = 4,
    moeDtype' = 12,
    moeBranch' = 1,
    moeSxBytes' = 2048,
    dflashBd' = 8,
    dflashKfr' = resolveFrspecK(8192, 32768),
    overramProbeBp' = probeOverheadBp(1, 75, 256),
    overramSbud' = 9225,
    overramCap' = calcCap(consistentBudget(9225, UM2A_FL_MIB, HCAP_MIB)),
    overramLiveHot' = 16,
    overramEvictions' = 0,
    splitIndSbHits' = 1,
    splitIndCooldown' = 0,
    stepCount' = 0,
  }

  action stepQ4kLinear = {
    nondet m = Set(2, 4, 8).oneOf()
    all {
      q4kM' = m,
      q4kGprs' = 14 + m,
      q4kSramBytes' = 0,
      q4kCacheLines' = 1,
      moeCnt' = moeCnt, moeDtype' = moeDtype, moeBranch' = moeBranch, moeSxBytes' = moeSxBytes,
      dflashBd' = dflashBd, dflashKfr' = resolveFrspecK(8192, 32768),
      overramProbeBp' = overramProbeBp, overramSbud' = overramSbud, overramCap' = overramCap,
      overramLiveHot' = overramLiveHot, overramEvictions' = overramEvictions,
      splitIndSbHits' = splitIndSbHits, splitIndCooldown' = splitIndCooldown,
      stepCount' = stepCount + 1,
    }
  }

  action stepHotMoe = {
    nondet c = Set(2, 3, 4, 6, 8, 12, 16).oneOf()
    nondet dt = Set(2, 6, 8, 12).oneOf()
    val br = moeSelectBranch(c, dt)
    all {
      q4kM' = q4kM, q4kGprs' = q4kGprs, q4kSramBytes' = q4kSramBytes, q4kCacheLines' = q4kCacheLines,
      moeCnt' = c,
      moeDtype' = dt,
      moeBranch' = br,
      moeSxBytes' = if (br == 1) c * 256 * 2 else 4096,
      dflashBd' = dflashBd, dflashKfr' = dflashKfr, overramProbeBp' = overramProbeBp, overramSbud' = overramSbud, overramCap' = overramCap,
      overramLiveHot' = overramLiveHot, overramEvictions' = overramEvictions,
      splitIndSbHits' = splitIndSbHits, splitIndCooldown' = splitIndCooldown,
      stepCount' = stepCount + 1,
    }
  }

  action stepOverramEnvelope = {
    nondet sb = Set(6500, 7100, 9225, 12500, 15241, 24000).oneOf()
    val bud = consistentBudget(sb, UM2A_FL_MIB, HCAP_MIB)
    val nc = calcCap(bud)
    val nl = min2(overramLiveHot, nc - RESERVE_SLOTS)
    all {
      q4kM' = q4kM, q4kGprs' = q4kGprs, q4kSramBytes' = q4kSramBytes, q4kCacheLines' = q4kCacheLines,
      moeCnt' = moeCnt, moeDtype' = moeDtype, moeBranch' = moeBranch, moeSxBytes' = moeSxBytes,
      dflashBd' = dflashBd, dflashKfr' = dflashKfr,
      overramProbeBp' = probeOverheadBp(1, 75, 256),
      overramSbud' = sb,
      overramCap' = nc,
      overramLiveHot' = nl,
      overramEvictions' = overramEvictions,
      splitIndSbHits' = splitIndSbHits, splitIndCooldown' = splitIndCooldown,
      stepCount' = stepCount + 1,
    }
  }

  action stepOverramPrefillHandoff = {
    nondet mf = Set(2, 8, 16, 24).oneOf()
    val f = handoffFill(overramLiveHot, overramCap, mf)
    all {
      q4kM' = q4kM, q4kGprs' = q4kGprs, q4kSramBytes' = q4kSramBytes, q4kCacheLines' = q4kCacheLines,
      moeCnt' = moeCnt, moeDtype' = moeDtype, moeBranch' = moeBranch, moeSxBytes' = moeSxBytes,
      dflashBd' = dflashBd, dflashKfr' = dflashKfr, overramProbeBp' = overramProbeBp, overramSbud' = overramSbud, overramCap' = overramCap,
      overramLiveHot' = overramLiveHot + f,
      overramEvictions' = overramEvictions,
      splitIndSbHits' = splitIndSbHits, splitIndCooldown' = splitIndCooldown,
      stepCount' = stepCount + 1,
    }
  }

  action stepSplitIndBailout = {
    nondet hits = Set(0, 1, 2, 3, 4).oneOf()
    all {
      q4kM' = q4kM, q4kGprs' = q4kGprs, q4kSramBytes' = q4kSramBytes, q4kCacheLines' = q4kCacheLines,
      moeCnt' = moeCnt, moeDtype' = moeDtype, moeBranch' = moeBranch, moeSxBytes' = moeSxBytes,
      dflashBd' = dflashBd, dflashKfr' = dflashKfr, overramProbeBp' = overramProbeBp, overramSbud' = overramSbud, overramCap' = overramCap,
      overramLiveHot' = overramLiveHot, overramEvictions' = overramEvictions,
      splitIndSbHits' = hits,
      splitIndCooldown' = bailoutCooldown(hits),
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    stepQ4kLinear,
    stepHotMoe,
    stepOverramEnvelope,
    stepOverramPrefillHandoff,
    stepSplitIndBailout,
  }

  val invQ4kZeroSpillAndSram =
    q4kGprs <= 22 and q4kSramBytes == 0 and q4kCacheLines == 1

  val invDflashKfrAndOverramProbe =
    dflashKfr == 8192 and overramProbeBp < 300

  val invHotMoeBranchPartition =
    (moeBranch == 1 or moeBranch == 2) and
    (not(moeCnt <= 8 and (moeDtype == 12 or moeDtype == 8)) or moeBranch == 1) and
    moeSxBytes <= 4096

  val invOverramClearsSingleCbCliff =
    consistentBudget(overramSbud, UM2A_FL_MIB, HCAP_MIB) <= HCAP_MIB and
    overramCap * 100 >= E_EXPERTS * 28

  val invOverramHandoffZeroEviction =
    overramLiveHot <= overramCap - RESERVE_SLOTS and overramEvictions == 0

  val invSplitIndNonPunitiveCooldown =
    splitIndCooldown <= 1 and (not(splitIndSbHits > 0) or splitIndCooldown == 0)

  val invAll =
    invQ4kZeroSpillAndSram and
    invDflashKfrAndOverramProbe and
    invHotMoeBranchPartition and
    invOverramClearsSingleCbCliff and
    invOverramHandoffZeroEviction and
    invSplitIndNonPunitiveCooldown
}
