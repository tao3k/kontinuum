// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: KontinuumFrontierGovernanceCrossPillar
// Feature: Structural contract for unified Post-Bandwidth live frontier governance
//          (`server/actor-protocol/features/epistemic-control/frontier-governance.ss`) and serving pipeline
//          composition (`server/scheduler-plane/post-bandwidth-live-pipeline.ss`),
//          wiring all eight verified Still-Slab / Still-Bitset `Std.Algorithms`
//          engines under triple-epoch causal-rewind / Godelian fencing, zero-GC
//          Unsat-Core refutation, bounds-safe depth-adaptive exit, and exact-once
//          atomic shutdown freeze.

package KontinuumFrontierGovernanceCrossPillar {
    private import ScalarValues::*;

    requirement def UnifiedEightEngineBackingReq {
        doc /* Live FrontierGovernanceCoord backs all post-bandwidth frontier operations
               with the eight verified Still-Slab / Still-Bitset Std.Algorithms engines:
               graph-diff-morphism, reversible-epistemic-continuation,
               counterfactual-causal-refutation, proof-carrying-skill-cartridge,
               byzantine-epistemic-mesh, self-evolving-verifier,
               epistemic-silicon-synthesis, and semantic-residual-transport. */
    }

    requirement def CausalRewindTripleEpochFenceReq {
        doc /* Every surgical causal-cone rewind bumps rewindEpoch and closes the
               epistemic-to-silicon effect fence; silicon tile execution and semantic
               residual transport admission enforce exact live (graphEpoch, rewindEpoch,
               godelianEpoch) parity so stale pre-rewind certificates cannot execute. */
    }

    requirement def ZeroCensorshipStillBitsetUnsatReq {
        doc /* Wait-free Unsat-Core queries read the zero-GC Still-Bitset directly;
               unverified peer refutation clauses never poison the bitset or lineage
               pool, while verified refutations quarantine lineage cones outside the
               coordinator mutex. */
    }

    requirement def SovereignGodelianTcbSoundnessReq {
        doc /* Verifier tactic evolution preserves fastOracleMask subseteq rootTcbMask;
               advancing godelianEpoch requires humanSigned == true and fences open
               silicon synthesis certificates. */
    }

    requirement def DepthExitBoundsAndAtomicShutdownReq {
        doc /* Depth-adaptive early-exit enforces 0 <= sliceUs <= 1500,
               0 <= remPerturb <= maxPerturbBound, recurrentSynced, and strict
               Lipschitz margin z1 - z2 > 2 * remPerturb; exact-once atomic shutdown
               freezes all mutations and closes the silicon fence with unwind-protected
               zero-closure locking. */
    }

    requirement unifiedEightEngineBacking : UnifiedEightEngineBackingReq;
    requirement causalRewindTripleEpochFence : CausalRewindTripleEpochFenceReq;
    requirement zeroCensorshipStillBitsetUnsat : ZeroCensorshipStillBitsetUnsatReq;
    requirement sovereignGodelianTcbSoundness : SovereignGodelianTcbSoundnessReq;
    requirement depthExitBoundsAndAtomicShutdown : DepthExitBoundsAndAtomicShutdownReq;

    part def FrontierGovernancePlane {
        attribute maxWaveOps : Integer = 16;
        attribute maxWaveRetries : Integer = 2;
        attribute maxVsyncSliceUs : Integer = 1500;
        attribute maxSlcMib : Integer = 24;
        attribute maxAntiDosVerifyUs : Integer = 500;
        attribute backedStillEngineCount : Integer = 8;
        attribute zeroFfi : Boolean = true;
        attribute zeroAny : Boolean = true;
        attribute unwindProtectedLocking : Boolean = true;

        satisfy unifiedEightEngineBacking;
        satisfy causalRewindTripleEpochFence;
        satisfy zeroCensorshipStillBitsetUnsat;
        satisfy sovereignGodelianTcbSoundness;
        satisfy depthExitBoundsAndAtomicShutdown;
    }

    verification def CrossPillarFormalClosure {
        doc /* Closed across Lean 4 (FrontierGovernanceCrossPillarSafety.lean),
               Quint (frontier_governance_cross_pillar_spec.qnt),
               Std.Testing PBT/Complexity/Bench, and GAMBOPT=p4 Actor-Fanout stress. */
        subject plane : FrontierGovernancePlane;
    }
}
