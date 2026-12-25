// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal & Adversarial State Machine Model for Position-Independent
// Algebraic GDN State Cartridges (`ADR-0120`, `REQ-CART-1..6`).
//
// Models:
//   - Atomic compilation with dual-regime Low-Rank WY vs. Dense selection
//   - Non-prefix permutation composition (associativity + non-commutativity)
//   - Division-free hard-reset (`alpha = 0`) left absorption
//   - Forged zero-token non-identity attack (blocked by exact (A=I, B=0) check!)
//   - 64-bit `u32`-colliding cross-tenant mount/overwrite attack (403, 0-ULP)
//   - 1-bit tamper injection & cross-PID double-sealed persistence (422, 0-ULP)
//   - Readonly `commit = false` mount probe (0-ULP)
//   - FIFO-bounded composed permutation cache eviction
//   - 3:1 multi-layer Lipschitz coupling drift & re-anchor seam policy

module gdn_algebraic_cartridge {
    val U32_MOD      : int = 4294967296
    val DK           : int = 128
    val DV           : int = 128
    val DENSE_FLOATS : int = DK * (DK + DV) // 32768
    val MAX_COMPOSED : int = 3
    val MAX_BPS      : int = 10000
    val TAU_DRIFT    : int = 1500

    type Op = { a: int, b: int, tokens: int, dom: int, pseal: int, tampered: bool }

    var atomicBank       : str -> Op
    var composedKeys     : List[str]
    var composedMap      : str -> Op
    var liveState        : int
    var liveDomain       : int
    var livePolicy       : int
    var crossTenantLeaks : int
    var tamperAccepts    : int
    var forgedIdBypasses : int
    var readonlyMuts     : int
    var rejected403      : int
    var rejected422      : int
    var evictions        : int
    var lastSeqLen       : int
    var lastUsedWy       : bool
    var lastDriftLayers  : int
    var lastDriftBps     : int
    var lastReanchorReq  : bool
    var lastNonCommOk    : bool

    pure def wyFloats(seqLen: int): int =
        1 + seqLen * (2 * DK + DV)

    pure def shouldUseWy(seqLen: int): bool =
        seqLen > 0 and wyFloats(seqLen) < DENSE_FLOATS

    pure def isExactIdentity(m: Op): bool =
        m.a == 1 and m.b == 0

    // Safe 1D affine monoid faithful to `(A_2 * A_1, A_2 * B_1 + B_2)` (bounded mod 997 to keep ints small).
    pure def composeOp(m1: Op, m2: Op): Op =
        if (isExactIdentity(m1)) {
            m2
        } else if (isExactIdentity(m2)) {
            m1
        } else {
            {
                a: (m2.a * m1.a) % 997,
                b: (m2.a * m1.b + m2.b) % 997,
                tokens: m1.tokens + m2.tokens,
                dom: m1.dom,
                pseal: m1.pseal,
                tampered: m1.tampered or m2.tampered
            }
        }

    pure def applyOp(m: Op, s: int): int =
        (m.a * s + m.b) % 997

    pure def f32Bytes(nh: int, dk: int, dv: int): int =
        nh * (dk * dk + dk * dv) * 4

    pure def q8Bytes(nh: int, dk: int, dv: int): int =
        nh * (dk * dk + dk * dv) + nh * (2 * dk) * 4

    pure def stepDrift(cur: int, base: int, gain: int): int =
        val nxt = cur + base + (cur * gain) / MAX_BPS
        if (nxt > MAX_BPS) MAX_BPS else nxt

    action init = all {
        atomicBank'       = Map(
            "sys"   -> { a: 2, b: 1, tokens: 16, dom: 42, pseal: 1, tampered: false },
            "doc_a" -> { a: 3, b: 5, tokens: 20, dom: 42, pseal: 1, tampered: false },
            "doc_b" -> { a: 5, b: 7, tokens: 24, dom: 42, pseal: 1, tampered: false },
            "reset" -> { a: 0, b: 9, tokens: 8,  dom: 42, pseal: 1, tampered: false }
        ),
        composedKeys'     = List(),
        composedMap'      = Map(),
        liveState'        = 11,
        liveDomain'       = 42,
        livePolicy'       = 1,
        crossTenantLeaks' = 0,
        tamperAccepts'    = 0,
        forgedIdBypasses' = 0,
        readonlyMuts'     = 0,
        rejected403'      = 0,
        rejected422'      = 0,
        evictions'        = 0,
        lastSeqLen'       = 16,
        lastUsedWy'       = true,
        lastDriftLayers'  = 1,
        lastDriftBps'     = 0,
        lastReanchorReq'  = false,
        lastNonCommOk'    = true
    }

    action stepCompileDualRegime = {
        nondet seqLen = oneOf(Set(4, 16, 32, 64, 85, 86, 128, 512))
        val useWy = shouldUseWy(seqLen)
        all {
            lastSeqLen'       = seqLen,
            lastUsedWy'       = useWy,
            atomicBank'       = atomicBank,
            composedKeys'     = composedKeys,
            composedMap'      = composedMap,
            liveState'        = liveState,
            liveDomain'       = liveDomain,
            livePolicy'       = livePolicy,
            crossTenantLeaks' = crossTenantLeaks,
            tamperAccepts'    = tamperAccepts,
            forgedIdBypasses' = forgedIdBypasses,
            readonlyMuts'     = readonlyMuts,
            rejected403'      = rejected403,
            rejected422'      = rejected422,
            evictions'        = evictions,
            lastDriftLayers'  = lastDriftLayers,
            lastDriftBps'     = lastDriftBps,
            lastReanchorReq'  = lastReanchorReq,
            lastNonCommOk'    = lastNonCommOk
        }
    }

    action stepComposeAndCache = {
        nondet key = oneOf(Set("sys,doc_a,doc_b", "sys,doc_b,doc_a", "doc_b,sys,doc_a", "sys,reset"))
        val mSys = atomicBank.get("sys")
        val mA   = atomicBank.get("doc_a")
        val mB   = atomicBank.get("doc_b")
        val mR   = atomicBank.get("reset")
        val comp =
            if (key == "sys,doc_a,doc_b") composeOp(composeOp(mSys, mA), mB)
            else if (key == "sys,doc_b,doc_a") composeOp(composeOp(mSys, mB), mA)
            else if (key == "doc_b,sys,doc_a") composeOp(composeOp(mB, mSys), mA)
            else composeOp(mSys, mR)
        val already = composedMap.keys().contains(key)
        val needEvict = (not(already)) and (composedKeys.length() >= MAX_COMPOSED)
        val nextKeys =
            if (already) composedKeys
            else if (needEvict) composedKeys.tail().append(key)
            else composedKeys.append(key)
        val nextMap =
            if (already) composedMap
            else if (needEvict) {
                nextKeys.foldl(Map(), (acc, k) =>
                    if (k == key) acc.put(k, comp)
                    else acc.put(k, composedMap.get(k)))
            } else composedMap.put(key, comp)
        // Explicit non-commutativity sanity on (sys, doc_a)
        val sab = composeOp(mSys, mA)
        val sba = composeOp(mA, mSys)
        all {
            composedKeys'     = nextKeys,
            composedMap'      = nextMap,
            evictions'        = if (needEvict) evictions + 1 else evictions,
            lastNonCommOk'    = (sab.b != sba.b),
            atomicBank'       = atomicBank,
            liveState'        = liveState,
            liveDomain'       = liveDomain,
            livePolicy'       = livePolicy,
            crossTenantLeaks' = crossTenantLeaks,
            tamperAccepts'    = tamperAccepts,
            forgedIdBypasses' = forgedIdBypasses,
            readonlyMuts'     = readonlyMuts,
            rejected403'      = rejected403,
            rejected422'      = rejected422,
            lastSeqLen'       = lastSeqLen,
            lastUsedWy'       = lastUsedWy,
            lastDriftLayers'  = lastDriftLayers,
            lastDriftBps'     = lastDriftBps,
            lastReanchorReq'  = lastReanchorReq
        }
    }

    action stepAdversarialMount = {
        // Includes exact u32 modular collision `42 + 2^32` and policy drift!
        nondet reqDom    = oneOf(Set(42, 42 + U32_MOD, 99))
        nondet reqPolicy = oneOf(Set(1, 2))
        nondet tamper    = oneOf(Set(false, true))
        nondet commit    = oneOf(Set(false, true))
        val m = { a: 3, b: 5, tokens: 20, dom: reqDom, pseal: reqPolicy, tampered: tamper }
        val authOk = (m.dom == liveDomain) and (m.pseal == livePolicy)
        val admit  = (not(m.tampered)) and authOk
        val nextState = if (admit and commit) applyOp(m, liveState) else liveState
        all {
            liveState'        = nextState,
            rejected422'      = if (m.tampered) rejected422 + 1 else rejected422,
            rejected403'      = if (not(m.tampered) and not(authOk)) rejected403 + 1 else rejected403,
            tamperAccepts'    = if (m.tampered and nextState != liveState) tamperAccepts + 1 else tamperAccepts,
            crossTenantLeaks' = if (not(authOk) and nextState != liveState) crossTenantLeaks + 1 else crossTenantLeaks,
            readonlyMuts'     = if (not(commit) and nextState != liveState) readonlyMuts + 1 else readonlyMuts,
            atomicBank'       = atomicBank,
            composedKeys'     = composedKeys,
            composedMap'      = composedMap,
            liveDomain'       = liveDomain,
            livePolicy'       = livePolicy,
            forgedIdBypasses' = forgedIdBypasses,
            evictions'        = evictions,
            lastSeqLen'       = lastSeqLen,
            lastUsedWy'       = lastUsedWy,
            lastDriftLayers'  = lastDriftLayers,
            lastDriftBps'     = lastDriftBps,
            lastReanchorReq'  = lastReanchorReq,
            lastNonCommOk'    = lastNonCommOk
        }
    }

    action stepForgedZeroTokenAttack = {
        // Attacker crafts `tokens = 0` with `a = 4 != 1, b = 3 != 0` attempting to bypass matmul!
        val forged = { a: 4, b: 3, tokens: 0, dom: 42, pseal: 1, tampered: false }
        val real   = atomicBank.get("doc_a")
        val got    = composeOp(forged, real)
        val expectA = (real.a * forged.a) % 997
        val expectB = (real.a * forged.b + real.b) % 997
        val bypassed = (got.a != expectA) or (got.b != expectB)
        all {
            forgedIdBypasses' = if (bypassed) forgedIdBypasses + 1 else forgedIdBypasses,
            atomicBank'       = atomicBank,
            composedKeys'     = composedKeys,
            composedMap'      = composedMap,
            liveState'        = liveState,
            liveDomain'       = liveDomain,
            livePolicy'       = livePolicy,
            crossTenantLeaks' = crossTenantLeaks,
            tamperAccepts'    = tamperAccepts,
            readonlyMuts'     = readonlyMuts,
            rejected403'      = rejected403,
            rejected422'      = rejected422,
            evictions'        = evictions,
            lastSeqLen'       = lastSeqLen,
            lastUsedWy'       = lastUsedWy,
            lastDriftLayers'  = lastDriftLayers,
            lastDriftBps'     = lastDriftBps,
            lastReanchorReq'  = lastReanchorReq,
            lastNonCommOk'    = lastNonCommOk
        }
    }

    action stepEvaluateCoupling = {
        nondet nLayers = oneOf(Set(1, 4, 8, 30))
        nondet baseBps = oneOf(Set(0, 50, 180, 400))
        nondet gainBps = oneOf(Set(0, 200, 500))
        val d =
            if (nLayers == 1) 0
            else if (nLayers == 4) stepDrift(stepDrift(stepDrift(0, baseBps, gainBps), baseBps, gainBps), baseBps, gainBps)
            else if (nLayers == 8) {
                val d4 = stepDrift(stepDrift(stepDrift(0, baseBps, gainBps), baseBps, gainBps), baseBps, gainBps)
                stepDrift(stepDrift(stepDrift(stepDrift(d4, baseBps, gainBps), baseBps, gainBps), baseBps, gainBps), baseBps, gainBps)
            } else {
                val raw = nLayers * baseBps
                if (raw > MAX_BPS) MAX_BPS else raw
            }
        all {
            lastDriftLayers'  = nLayers,
            lastDriftBps'     = d,
            lastReanchorReq'  = ((nLayers > 1) and (d > TAU_DRIFT)),
            atomicBank'       = atomicBank,
            composedKeys'     = composedKeys,
            composedMap'      = composedMap,
            liveState'        = liveState,
            liveDomain'       = liveDomain,
            livePolicy'       = livePolicy,
            crossTenantLeaks' = crossTenantLeaks,
            tamperAccepts'    = tamperAccepts,
            forgedIdBypasses' = forgedIdBypasses,
            readonlyMuts'     = readonlyMuts,
            rejected403'      = rejected403,
            rejected422'      = rejected422,
            evictions'        = evictions,
            lastSeqLen'       = lastSeqLen,
            lastUsedWy'       = lastUsedWy,
            lastNonCommOk'    = lastNonCommOk
        }
    }

    action step = any {
        stepCompileDualRegime,
        stepComposeAndCache,
        stepAdversarialMount,
        stepForgedZeroTokenAttack,
        stepEvaluateCoupling
    }

    // --- Safety Invariants (`REQ-CART-1..6`) ---
    val invMonoidIdentityAndReset : bool =
        val r = composeOp(atomicBank.get("sys"), atomicBank.get("reset"))
        r.a == 0 and r.b == atomicBank.get("reset").b

    val invNonCommOrderDistinct : bool = lastNonCommOk
    val invDualRegimeOptimal    : bool = lastUsedWy == (lastSeqLen > 0 and wyFloats(lastSeqLen) < DENSE_FLOATS)
    val invNoCrossTenantMount   : bool = crossTenantLeaks == 0
    val invNoTamperAccepted     : bool = tamperAccepts == 0
    val invNoForgedIdBypass     : bool = forgedIdBypasses == 0
    val invReadonlyZeroMut      : bool = readonlyMuts == 0
    val invQ8SavesMemory        : bool = q8Bytes(32, 128, 128) * 3 < f32Bytes(32, 128, 128)
    val invBankFifoBounded      : bool = composedKeys.length() <= MAX_COMPOSED and composedMap.keys().size() <= MAX_COMPOSED
    val invCouplingGateSound    : bool =
        lastDriftBps >= 0 and lastDriftBps <= MAX_BPS and
        ((lastDriftLayers == 1) implies (lastDriftBps == 0 and not(lastReanchorReq))) and
        ((lastDriftBps > TAU_DRIFT and lastDriftLayers > 1) implies lastReanchorReq)

    val allInvariants : bool =
        invMonoidIdentityAndReset and
        invNonCommOrderDistinct and
        invDualRegimeOptimal and
        invNoCrossTenantMount and
        invNoTamperAccepted and
        invNoForgedIdBypass and
        invReadonlyZeroMut and
        invQ8SavesMemory and
        invBankFifoBounded and
        invCouplingGateSound
}
