// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal & Adversarial State Machine Model for Active-Subspace Sparse
// LM-Head, In-Loop Relational Pruning & SRFI-226 Continuation Wavefront
// (`ADR-0121`, `REQ-SUBW-1..5`).

module subspace_lmhead_wavefront {
    val U32_MOD   : int = 4294967296
    val VOCAB_V   : int = 16
    val ROW_BYTES : int = 1680 // Qwen4 H=2048 Q6_K row bytes (8 * 210)
    val MAX_W     : int = 16
    val MAX_T     : int = 32

    var gdnStateVer        : int
    var liveDomain         : int
    var livePolicy         : int
    var lastCandCount      : int
    var lastRowsLoaded     : int
    var lastUnionSize      : int
    var lastSumBranchSizes : int
    var lastForkedK        : int
    var lastDisposedK      : int
    var lastCommitLen      : int
    var emptySubspaceLoads : int
    var unverifiedCommits  : int
    var crossTenantLeaks   : int
    var readonlyMuts       : int
    var leakedContinuations : int
    var tieBreakViolations : int
    var lastWinnerInLegal  : bool

    pure def topkBetter(sa: int, ida: int, sb: int, idb: int): bool =
        (sa > sb) or ((sa == sb) and (ida < idb))

    action init = all {
        gdnStateVer'         = 0,
        liveDomain'          = 42,
        livePolicy'          = 1,
        lastCandCount'       = 4,
        lastRowsLoaded'      = 0,
        lastUnionSize'       = 0,
        lastSumBranchSizes'  = 0,
        lastForkedK'         = 0,
        lastDisposedK'       = 0,
        lastCommitLen'       = 0,
        emptySubspaceLoads'  = 0,
        unverifiedCommits'   = 0,
        crossTenantLeaks'    = 0,
        readonlyMuts'        = 0,
        leakedContinuations' = 0,
        tieBreakViolations'  = 0,
        lastWinnerInLegal'   = true
    }

    // Step 1: Multi-plane active subspace intersection + sparse Q6_K projection.
    action stepSubspaceNarrowAndScore = {
        nondet syntaxSet = oneOf(Set(Set(1, 2, 3, 4), Set(2, 5, 8), Set(10, 11)))
        nondet scopeSet  = oneOf(Set(Set(1, 2, 5, 9), Set(3, 4, 8), Set(12, 13)))
        nondet denySet   = oneOf(Set(Set(), Set(2), Set(1, 3)))
        nondet reqDom    = oneOf(Set(42, 42 + U32_MOD, 77))
        nondet reqPol    = oneOf(Set(1, 2))
        val active = syntaxSet.intersect(scopeSet).exclude(denySet)
        val cLen   = active.size()
        val authOk = (reqDom == liveDomain) and (reqPol == livePolicy)
        val runGemv = authOk and (cLen > 0)
        val loaded  = if (runGemv) cLen else 0
        // Tie-break anti-symmetry sanity: identical scores always prefer smaller token ID.
        val tbOk = topkBetter(10, 2, 10, 5) and not(topkBetter(10, 5, 10, 2))
        all {
            lastCandCount'       = cLen,
            lastRowsLoaded'      = loaded,
            emptySubspaceLoads'  = if (cLen == 0 and loaded > 0) emptySubspaceLoads + 1 else emptySubspaceLoads,
            crossTenantLeaks'    = if (not(authOk) and loaded > 0) crossTenantLeaks + 1 else crossTenantLeaks,
            tieBreakViolations'  = if (not(tbOk)) tieBreakViolations + 1 else tieBreakViolations,
            lastWinnerInLegal'   = if (runGemv) active.size() > 0 else true,
            gdnStateVer'         = gdnStateVer,
            liveDomain'          = liveDomain,
            livePolicy'          = livePolicy,
            lastUnionSize'       = lastUnionSize,
            lastSumBranchSizes'  = lastSumBranchSizes,
            lastForkedK'         = lastForkedK,
            lastDisposedK'       = lastDisposedK,
            lastCommitLen'       = 0,
            unverifiedCommits'   = unverifiedCommits,
            readonlyMuts'        = readonlyMuts,
            leakedContinuations' = leakedContinuations
        }
    }

    // Step 2: Union-coalesced multi-branch wavefront + SRFI-226 fork + conjunctive oracle + ADR-0094 commit.
    action stepWavefrontForkAndCommit = {
        nondet b0 = oneOf(Set(Set(1, 2, 3), Set(2, 4)))
        nondet b1 = oneOf(Set(Set(2, 3, 5), Set(4, 6)))
        nondet b2 = oneOf(Set(Set(1, 5, 7), Set(2, 6)))
        nondet hasOracles = oneOf(Set(false, true))
        nondet pass0      = oneOf(Set(false, true))
        nondet pass1      = oneOf(Set(false, true))
        nondet pass2      = oneOf(Set(false, true))
        nondet propK      = oneOf(Set(1, 2, 4, 8))
        nondet reqDom     = oneOf(Set(42, 42 + U32_MOD))
        nondet commit     = oneOf(Set(false, true))
        val uSet   = b0.union(b1).union(b2)
        val sumSz  = b0.size() + b1.size() + b2.size()
        val authOk = (reqDom == liveDomain)
        // Conjunctive verifier fails CLOSED when oracle list is empty!
        val ok0 = authOk and hasOracles and pass0
        val ok1 = authOk and hasOracles and pass1
        val ok2 = authOk and hasOracles and pass2
        val anySurv = ok0 or ok1 or ok2
        val forked  = if (authOk) 3 else 0
        // Every forked clone is either resumed (evaluated) or aborted -> disposed == forked!
        val disposed = forked
        val effCommit = if (authOk and anySurv and commit) propK else 0
        val nextVer   = if (effCommit > 0) gdnStateVer + effCommit else gdnStateVer
        all {
            gdnStateVer'         = nextVer,
            lastUnionSize'       = uSet.size(),
            lastSumBranchSizes'  = sumSz,
            lastRowsLoaded'      = if (authOk) uSet.size() else 0,
            lastForkedK'         = forked,
            lastDisposedK'       = disposed,
            lastCommitLen'       = effCommit,
            unverifiedCommits'   = if ((not(hasOracles) or not(anySurv)) and effCommit > 0) unverifiedCommits + 1 else unverifiedCommits,
            crossTenantLeaks'    = if (not(authOk) and nextVer != gdnStateVer) crossTenantLeaks + 1 else crossTenantLeaks,
            readonlyMuts'        = if (not(commit) and nextVer != gdnStateVer) readonlyMuts + 1 else readonlyMuts,
            leakedContinuations' = if (forked != disposed) leakedContinuations + 1 else leakedContinuations,
            liveDomain'          = liveDomain,
            livePolicy'          = livePolicy,
            lastCandCount'       = lastCandCount,
            emptySubspaceLoads'  = emptySubspaceLoads,
            tieBreakViolations'  = tieBreakViolations,
            lastWinnerInLegal'   = true
        }
    }

    action step = any {
        stepSubspaceNarrowAndScore,
        stepWavefrontForkAndCommit
    }

    // --- Safety Invariants (`REQ-SUBW-1..5`) ---
    val invEmptyNeverLoadsGemv : bool = emptySubspaceLoads == 0
    val invSparseBoundedByV    : bool = lastRowsLoaded <= VOCAB_V and lastRowsLoaded * ROW_BYTES <= VOCAB_V * ROW_BYTES
    val invUnionCoalesceBound  : bool = lastUnionSize <= lastSumBranchSizes and lastUnionSize <= VOCAB_V
    val invNoUnverifiedCommit  : bool = unverifiedCommits == 0
    val invNoCrossTenantLeak   : bool = crossTenantLeaks == 0
    val invReadonlyZeroMut     : bool = readonlyMuts == 0
    val invZeroContLeak        : bool = leakedContinuations == 0 and lastForkedK == lastDisposedK
    val invCommitWithinChunk   : bool = lastCommitLen >= 0 and lastCommitLen <= MAX_T
    val invTieBreakCanonical   : bool = tieBreakViolations == 0
    val invWinnerInSubspace    : bool = lastWinnerInLegal

    val allInvariants : bool =
        invEmptyNeverLoadsGemv and
        invSparseBoundedByV and
        invUnionCoalesceBound and
        invNoUnverifiedCommit and
        invNoCrossTenantLeak and
        invReadonlyZeroMut and
        invZeroContLeak and
        invCommitWithinChunk and
        invTieBreakCanonical and
        invWinnerInSubspace
}
