// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Model-checked state machine & 15-mutant adversarial counterexample suite for
// Top-Level `Reasoning`-Driven Live Causal Anti-Collapse + Adaptive Abliterated
// Basin-Depth Repulsion & Non-EOS Escape Support.

module reasoning_causal_anti_collapse_spec {

  val RISK_TOP32 = 4294967295
  val FIXNUM_CEILING60 = 1152921504606846976
  val K_MAX = 64
  val TAU_ESC_MILLI = 500
  val TAU_HARD_STOP_MILLI = 1800
  val HARD_STALL_LIMIT = 4
  val CONFIRMED_ATTRACTOR_DELTA = 14000
  val HYSTERESIS_MIN_MARGIN = 200
  val HYSTERESIS_COOLDOWN = 2

  pure def clauseCausallyStagnant(exactSeen: bool, skeletonSeen: bool): bool =
    exactSeen or skeletonSeen

  pure def riskOtimes(r1: int, r2: int): int =
    if (r1 + r2 >= RISK_TOP32) RISK_TOP32 else r1 + r2

  pure def packProvenance60(epoch: int, cutPos: int, riskMilli: int): int =
    (epoch % 4096) * 281474976710656 + (cutPos % 65536) * 4294967296 +
      (if (riskMilli >= RISK_TOP32) RISK_TOP32 else riskMilli)

  pure def lyapunovAdmits(kMax: int, kPrev: int, hPrev: int, cPrev: int,
                          kNext: int, hNext: int, cNext: int): bool =
    ((kMax - kNext) < (kMax - kPrev)) or
    ((kMax - kNext) == (kMax - kPrev) and hNext < hPrev) or
    ((kMax - kNext) == (kMax - kPrev) and hNext == hPrev and cNext < cPrev)

  pure def banActiveAtVersion(banVer: int, curVer: int): bool =
    banVer == curVer

  pure def reasoningDampingDeltaMilli(openDefeaters: int, gradNonPos: bool,
                                      lyapStalled: bool, skelLoop: bool,
                                      riskMilli: int, tauEscMilli: int): int =
    if (openDefeaters == 0 and not(gradNonPos) and not(lyapStalled) and not(skelLoop)) 0
    else if (skelLoop and riskMilli >= tauEscMilli) CONFIRMED_ATTRACTOR_DELTA
    else if (lyapStalled or riskMilli >= tauEscMilli) 7500
    else if (openDefeaters > 0 or gradNonPos) 3000
    else 0

  pure def hysteresisAdmit(deltaMilli: int, minMargin: int,
                           curWave: int, lastWave: int, cooldown: int): bool =
    minMargin > 0 and cooldown >= 1 and curWave >= lastWave and
    (curWave - lastWave) >= cooldown and deltaMilli >= minMargin

  pure def escapeLiftsWell(wellDepthMilli: int, deltaMilli: int, candIsEos: bool): bool =
    not(candIsEos) and wellDepthMilli < deltaMilli

  pure def decayingRepulsionMilli(ageWaves: int, premiseMatches: bool): int =
    if (not(premiseMatches)) 0
    else if (ageWaves == 0) 14000
    else if (ageWaves == 1) 7000
    else if (ageWaves == 2) 4500
    else if (ageWaves == 3) 2500
    else 0

  pure def unrecoverableStop(consecStalls: int, riskVal: int): bool =
    consecStalls >= HARD_STALL_LIMIT and riskVal >= TAU_HARD_STOP_MILLI

  pure def inThinkEosRedirectTok(inTh: bool, predIsEos: bool, predTok: int, closeTok: int): int =
    if (inTh and predIsEos) closeTok else predTok

  pure def naturalForkStopAdmitted(inTh: bool, trigReady: bool, safeW: int): bool =
    not(inTh) and trigReady and safeW > 1

  // Live causal anti-collapse reasoning state
  var wave: int
  var inThink: bool
  var premiseVer: int
  var activeBanVer: int
  var knownK: int
  var hardness: int
  var loopCore: int
  var riskMilli: int
  var culpritCutPos: int
  var openDefeaters: int
  var consecStalls: int
  var lastTransitionWave: int
  var dampingDeltaMilli: int
  var extraGpuWaves: int

  action init = all {
    wave' = 0,
    inThink' = true,
    premiseVer' = 1,
    activeBanVer' = 0,
    knownK' = 0,
    hardness' = 0,
    loopCore' = 0,
    riskMilli' = 0,
    culpritCutPos' = 0,
    openDefeaters' = 0,
    consecStalls' = 0,
    lastTransitionWave' = 0,
    dampingDeltaMilli' = 0,
    extraGpuWaves' = 0,
  }

  // Novel causal clause discovered: advances |K_r|, retracts stale bans, resets stalls, keeps damping = 0
  action stepNovelCausalClause = all {
    knownK < K_MAX,
    wave' = wave + 1,
    inThink' = inThink,
    premiseVer' = premiseVer + 1,
    activeBanVer' = activeBanVer,
    knownK' = knownK + 1,
    hardness' = 0,
    loopCore' = 0,
    riskMilli' = 0,
    culpritCutPos' = 0,
    openDefeaters' = 0,
    consecStalls' = 0,
    lastTransitionWave' = lastTransitionWave,
    dampingDeltaMilli' = reasoningDampingDeltaMilli(0, false, false, false, 0, TAU_ESC_MILLI),
    extraGpuWaves' = extraGpuWaves,
  }

  // Template-incrementing / duplicate / abliterated attractor clause detected
  action stepStagnantOrTemplateClause = all {
    val nextWave = wave + 1
    val nextRisk = riskOtimes(riskMilli, 450)
    val nextDef  = openDefeaters + 1
    val nextHard = hardness + 1
    val nextCore = loopCore + 1
    val stalled  = not(lyapunovAdmits(K_MAX, knownK, hardness, loopCore, knownK, nextHard, nextCore))
    val skel     = nextDef >= 2
    val candDelta = reasoningDampingDeltaMilli(nextDef, true, stalled, skel, nextRisk, TAU_ESC_MILLI)
    val hystOk   = hysteresisAdmit(nextRisk, HYSTERESIS_MIN_MARGIN, nextWave, lastTransitionWave, HYSTERESIS_COOLDOWN)
    val effDelta = if (hystOk or dampingDeltaMilli > 0) candDelta else dampingDeltaMilli
    all {
      wave' = nextWave,
      inThink' = inThink,
      premiseVer' = premiseVer,
      activeBanVer' = if (effDelta > 0) premiseVer else activeBanVer,
      knownK' = knownK,
      hardness' = nextHard,
      loopCore' = nextCore,
      riskMilli' = nextRisk,
      culpritCutPos' = if (culpritCutPos == 0) nextWave else culpritCutPos,
      openDefeaters' = nextDef,
      consecStalls' = consecStalls + 1,
      lastTransitionWave' = if (hystOk) nextWave else lastTransitionWave,
      dampingDeltaMilli' = effDelta,
      extraGpuWaves' = extraGpuWaves,
    }
  }

  // Think -> Answer phase boundary: surgical premise retraction rehabilitates all stale think-phase bans
  action stepExitThinkPhase = all {
    inThink,
    wave' = wave + 1,
    inThink' = false,
    premiseVer' = premiseVer + 1,
    activeBanVer' = activeBanVer,
    knownK' = knownK,
    hardness' = 0,
    loopCore' = 0,
    riskMilli' = 0,
    culpritCutPos' = 0,
    openDefeaters' = 0,
    consecStalls' = 0,
    lastTransitionWave' = wave + 1,
    dampingDeltaMilli' = 0,
    extraGpuWaves' = extraGpuWaves,
  }

  action step = any {
    stepNovelCausalClause,
    stepStagnantOrTemplateClause,
    stepExitThinkPhase,
  }

  // Core safety invariants
  val invUnboxed60Bit = packProvenance60(premiseVer, culpritCutPos, riskMilli) < FIXNUM_CEILING60
  val invRiskBounded = riskMilli >= 0 and riskMilli <= RISK_TOP32
  val invDampingBounded = dampingDeltaMilli >= 0 and dampingDeltaMilli <= CONFIRMED_ATTRACTOR_DELTA
  val invHealthyZeroPerturbation =
    (openDefeaters == 0 and hardness == 0) implies (dampingDeltaMilli == 0)
  val invNoStaleBanAfterRetraction =
    (activeBanVer < premiseVer) implies not(banActiveAtVersion(activeBanVer, premiseVer))
  val invZeroExtraGpuWaves = extraGpuWaves == 0

  val invAllSafe = all {
    invUnboxed60Bit,
    invRiskBounded,
    invDampingBounded,
    invHealthyZeroPerturbation,
    invNoStaleBanAfterRetraction,
    invZeroExtraGpuWaves,
  }

  // =========================================================================
  // 15 Adversarial Mutants (Every mutant MUST be refuted / killed)
  // =========================================================================

  val invMutant1SkeletonLoopMissed = not(clauseCausallyStagnant(false, true))
  val invMutant2HealthyNovelFlaggedStagnant = clauseCausallyStagnant(false, false)
  val invMutant3Prov60OverflowsFixnum = packProvenance60(4095, 65535, RISK_TOP32) >= FIXNUM_CEILING60
  val invMutant4RiskOtimesOverflow = riskOtimes(RISK_TOP32, 1000) > RISK_TOP32
  val invMutant5LyapunovRejectsNovelJump = not(lyapunovAdmits(64, 5, 1, 1, 6, 3, 2))
  val invMutant6LyapunovAdmitsStall = lyapunovAdmits(64, 5, 2, 2, 5, 3, 3)
  val invMutant7StaleBanSurvivesPhaseExit = banActiveAtVersion(1, 2)
  val invMutant8HealthyProsePerturbed = reasoningDampingDeltaMilli(0, false, false, false, 0, TAU_ESC_MILLI) != 0
  val invMutant9SkeletonLoopUnderDamped = reasoningDampingDeltaMilli(2, true, true, true, 700, TAU_ESC_MILLI) < CONFIRMED_ATTRACTOR_DELTA
  val invMutant10AdjacentWaveFlapping = hysteresisAdmit(500, HYSTERESIS_MIN_MARGIN, 6, 5, HYSTERESIS_COOLDOWN)
  val invMutant11SubMarginJitterPasses = hysteresisAdmit(50, HYSTERESIS_MIN_MARGIN, 10, 5, HYSTERESIS_COOLDOWN)
  val invMutant12DampingExceedsCeiling = reasoningDampingDeltaMilli(5, true, true, true, RISK_TOP32, TAU_ESC_MILLI) > CONFIRMED_ATTRACTOR_DELTA
  // M13: Legacy 5.5-nat cap traps 8.04-nat abliterated attractor OR allows <eos> hijack
  val invMutant13AbliteratedWellStuckOrEosHijack =
    escapeLiftsWell(8040, 5500, false) or not(escapeLiftsWell(8040, CONFIRMED_ATTRACTOR_DELTA, false)) or escapeLiftsWell(8040, CONFIRMED_ATTRACTOR_DELTA, true)
  // M14: Decaying repulsion fails to resist wave t+1 snap-back OR fails to clear on premise retraction
  val invMutant14SnapBackOrStaleDecay =
    decayingRepulsionMilli(1, true) == 0 or decayingRepulsionMilli(1, false) != 0
  // M15: Premature stop after 0 rehabilitated stalls OR fails to stop at 4 unrecoverable stalls
  val invMutant15PrematureOrUnboundedStop =
    unrecoverableStop(0, 2000) or not(unrecoverableStop(4, 2000))
  // M16: Premature EOS inside `<think>` terminates stream with `closed=false, answer=0` instead of closing `</think>`
  val invMutant16InThinkEosAbortsEmpty =
    inThinkEosRedirectTok(true, true, 1, 248069) == 1 or inThinkEosRedirectTok(false, true, 1, 248069) != 1
  pure def clauseGenuinelyNovel(exactDup: bool, skelDup: bool, rollingD3Bp: int, novelBigramBp: int): bool =
    not(exactDup) and not(skelDup) and rollingD3Bp >= 5800 and novelBigramBp >= 4500

  pure def nextCollapseDebt(debt: int, syntaxHard: bool, skelLoop: bool, genuinelyNovel: bool, rollingD3Bp: int): int =
    if (syntaxHard or rollingD3Bp < 3800) debt + 2
    else if (skelLoop or rollingD3Bp < 4800) debt + 1
    else if (genuinelyNovel and rollingD3Bp >= 6500) (if (debt > 0) debt - 1 else 0)
    else debt

  pure def collapseDebtHaltsAnswer(inThink: bool, debt: int, debtLimit: int): bool =
    not(inThink) and debt >= debtLimit

  // M17: Natural-fork stops `run-pass!` inside `<think>` OR when `safeCollapseWidth == 1` (orphan truncation)
  val invMutant17NaturalForkOrphanStop =
    naturalForkStopAdmitted(true, true, 4) or naturalForkStopAdmitted(false, true, 1)
  // M18: 1-char mutated clause during fuzzy loop (`d3=3400`) wrongly passes novelty gate and resets stalls
  val invMutant18OneCharMutationBypass =
    clauseGenuinelyNovel(false, false, 3400, 7800) or clauseGenuinelyNovel(false, false, 6500, 2500)
  // M19: Severe fuzzy loop (`d3=3400`) fails to strictly increase collapse debt
  val invMutant19FuzzyLoopDebtStagnates =
    nextCollapseDebt(10, false, false, false, 3400) <= 10
  // Two-Tier Capability-Separated POO JSON Prototype Contract
  pure def keyVisibleToLlm(tier: str): bool = tier == "tunable"

  pure def tunableEnvelopeAdmissible(m: int, ttl: int, d3m: int, nbi: int, debtL: int, thL: int): bool =
    m >= 500 and m <= 4000 and
    ttl >= 1 and ttl <= 6 and
    d3m >= 3800 and d3m <= 5500 and
    nbi >= 3500 and nbi <= 6000 and
    debtL >= 12 and debtL <= 36 and
    thL >= 4 and thL <= 12

  pure def patchAdmitted(touchesSealedOrUnknown: bool, m: int, ttl: int, d3m: int, nbi: int, debtL: int, thL: int): bool =
    not(touchesSealedOrUnknown) and tunableEnvelopeAdmissible(m, ttl, d3m, nbi, debtL, thL)

  pure def siliconAdaptiveDeltaMilli(stagnant: bool, margin: int, tunableMargin: int, sealedMax: int): int =
    if (not(stagnant)) 0
    else if (margin + tunableMargin < sealedMax) margin + tunableMargin
    else sealedMax

  // M20: Unbounded fuzzy collapse fails to halt at debtLimit=24 OR halts prematurely inside `<think>`
  val invMutant20InfiniteFuzzyLoopOrThinkKill =
    not(collapseDebtHaltsAnswer(false, 24, 24)) or collapseDebtHaltsAnswer(true, 30, 24)
  // M21: Sealed internal invariant key leaks into LLM-visible tunable JSON projection
  val invMutant21SealedKeyLeaksToLlm =
    keyVisibleToLlm("sealed") or keyVisibleToLlm("unknown")
  // M22: Adversarial JSON patch touching sealed/unknown key is accepted
  val invMutant22SealedPatchAccepted =
    patchAdmitted(true, 2000, 3, 4800, 4500, 24, 6)
  // M23: Out-of-envelope tunable JSON patch (`debtLimit=999` or `ttl=0`) is accepted
  val invMutant23OutOfEnvelopePatchAccepted =
    patchAdmitted(false, 2000, 3, 4800, 4500, 999, 6) or patchAdmitted(false, 2000, 0, 4800, 4500, 24, 6)
  // M24: Silicon-adaptive damping exceeds sealed 14000 ceiling OR fails to lift 8040 well OR perturbs healthy prose
  val invMutant24AdaptiveDeltaViolatesSealedLaw =
    siliconAdaptiveDeltaMilli(true, 20000, 4000, 14000) > 14000 or
    siliconAdaptiveDeltaMilli(true, 8040, 2000, 14000) <= 8040 or
    siliconAdaptiveDeltaMilli(false, 8040, 2000, 14000) != 0

  // Pre-Collapse Precision, Coherence-Gated Patch, Clean-History Excise & Recent-32 Liveness
  pure def suffixEchoBanAdmitted(isSuffixEcho: bool, isEos: bool, isCloseThink: bool, _freq: int): bool =
    isSuffixEcho and not(isEos) and not(isCloseThink)

  pure def classifyRegime(rollingD3Bp: int, recent32D3Bp: int, echoRateBp: int, d3DropBp: int): str =
    if (rollingD3Bp < 5000 and recent32D3Bp < 5200) "collapsed"
    else if (echoRateBp >= 2200 or d3DropBp >= 1000 or recent32D3Bp < 5800) "pre_collapse"
    else "healthy"

  pure def coherentPatchAdmitted(rollingD3Bp: int, recent32D3Bp: int, lalrValid: bool, touchesSealed: bool): bool =
    rollingD3Bp >= 5500 and recent32D3Bp >= 5500 and lalrValid and not(touchesSealed)

  pure def nextLivenessDebt(debt: int, syntaxHard: bool, skelLoop: bool, genuinelyNovel: bool, rolling96D3: int, recent32D3: int): int =
    if (recent32D3 >= 5800 and not(syntaxHard) and not(skelLoop))
      (if (genuinelyNovel) (if (debt >= 2) debt - 2 else 0) else debt)
    else if (syntaxHard or (rolling96D3 < 3800 and recent32D3 < 4200)) debt + 2
    else if (skelLoop or (rolling96D3 < 4600 and recent32D3 < 5000)) debt + 1
    else debt

  pure def livenessHardStop(inThink: bool, debt: int, debtLimit: int, recent32D3: int): bool =
    not(inThink) and debt >= debtLimit and recent32D3 < 5000

  pure def exciseNextPos(cleanPos: int, curPos: int, excUsed: int, maxExc: int, hasRec: bool, loopTail: bool): int =
    if (not(hasRec) and loopTail and cleanPos < curPos and excUsed < maxExc) cleanPos else curPos

  // M25: Non-echo frequent CJK particle/punctuation (`freq=12`) wrongly banned OR EOS banned
  val invMutant25FunctionWordOrEosCollateralBan =
    suffixEchoBanAdmitted(false, false, false, 12) or suffixEchoBanAdmitted(true, true, false, 4)
  // M26: Pre-collapse tendency (`d3=6800, echoRate=2800`) missed before history corrupts
  val invMutant26PreCollapseTendencyMissed =
    classifyRegime(6800, 6600, 2800, 1200) != "pre_collapse"
  // M27: Collapsed LLM (`d3=3400`) OR invalid LALR JSON is wrongly allowed to mutate policy
  val invMutant27CollapsedOrBadJsonPatchAccepted =
    coherentPatchAdmitted(3400, 3200, true, false) or coherentPatchAdmitted(7500, 7500, false, false)
  // M28: Stale 96-token window (`rolling96=3600`) falsely increments debt or truncates a recovered turn (`recent32=7600`)
  val invMutant28StaleWindowFalseTruncation =
    nextLivenessDebt(10, false, false, false, 3600, 7600) > 10 or livenessHardStop(false, 25, 18, 7600)
  // M29: Unrecoverable recent collapse (`recent32=3200`) fails to accumulate debt or halt
  val invMutant29RecentCollapseFailsToHalt =
    nextLivenessDebt(10, false, false, false, 3200, 3200) <= 10 or not(livenessHardStop(false, 18, 18, 3200))
  // M30: Clean-checkpoint excise fails to restore cleanPos OR exceeds maxExcises budget
  val invMutant30CleanExciseCorruptsOrLivelocks =
    exciseNextPos(40, 64, 0, 6, false, true) != 40 or exciseNextPos(40, 64, 6, 6, false, true) != 64
}
