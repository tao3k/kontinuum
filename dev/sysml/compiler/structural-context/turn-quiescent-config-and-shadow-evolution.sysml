// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TurnQuiescentConfigAndShadowEvolution {
  doc /* Ceiling XXX (Cross-Plane Defect M22: M12 x M15 x M16 x M18 x M19 x M20 x M21):
         Turn-Quiescent Live Config Governance, Watermark-Guarded GDN Pool Shrink,
         Shadow-Isolated Pareto Evolution with Base-Gen CAS Promotion, and
         Zero-GC Pillar-1 Immortal Still Telemetry Slab & Graduated Fast-Exit. */

  private import ScalarValues::*;

  part def TurnQuiescentConfigFence {
    doc /* Pillar-1 immortal 128B still u64vector governor pinning active turn
           config generation, thinking mode, fact-projection mode, and GDN
           soft-slot limit across open <think> and staged speculative tools. */
    attribute liveGen : Integer;
    attribute pinnedTurnGen : Integer;
    attribute pendingGen : Integer;
    attribute physSlotCap : Integer;
    attribute softSlotLimit : Integer;
    attribute orphanedPinnedSlots : Integer;
    attribute liveSlotOverwrites : Integer;
    attribute midTurnPolicyTears : Integer;
    attribute unverifiedTrialTrafficLeaks : Integer;
    attribute rollbackCorruptions : Integer;
    attribute weightReloads : Integer;
  }

  part def ShadowIsolatedEvolutionDriver {
    doc /* Isolated shadow-candidate evaluator over Runtime.config executing
           Pareto trials without mutating live serving generation and promoting
           strictly via base-generation compare-and-swap (CAS). */
    attribute maxHostJitterPct : Integer;
    attribute shadowTrialsRun : Integer;
    attribute staleBaseGenConflicts : Integer;
    attribute unverifiedTrialTrafficLeaks : Integer;
    attribute rollbackCorruptions : Integer;
  }

  part def ZeroGcEpistemicTelemetrySlab {
    doc /* Single 128B (16 x u64) Pillar-1 immortal still u64vector telemetry
           slab paired with graduated L0 slab zero-mutex fast-exit. */
    attribute slabWords : Integer;
    attribute graduatedFastHits : Integer;
    attribute graduatedMutexAcquires : Integer;
  }

  part def CeilingThirtyConvergenceGovernor {
    doc /* Unified 9-plane runtime and serving spine governor closing Ceilings
           I-XXX with zero C11 FFI. */
    part fence : TurnQuiescentConfigFence;
    part shadowEvo : ShadowIsolatedEvolutionDriver;
    part telemetry : ZeroGcEpistemicTelemetrySlab;
  }

  requirement def <'REQ-TQCE-1'> WatermarkGuardedGdnPoolShrink {
    doc /* Shrinking gdn-snapshot-slots via live Runtime.config hot-reload
           MUST NEVER evict, orphan, or overwrite active refcounted Metal GDN
           slots (orphanedPinnedSlots == 0, liveSlotOverwrites == 0); new
           allocations MUST stay strictly within [0, softSlotLimit). */
    subject fence : TurnQuiescentConfigFence;
    require constraint {
      fence.orphanedPinnedSlots == 0 and
      fence.liveSlotOverwrites == 0 and
      fence.softSlotLimit >= 1 and
      fence.softSlotLimit <= fence.physSlotCap
    }
  }

  requirement def <'REQ-TQCE-2'> ShadowIsolatedEvolutionAndCasPromotion {
    doc /* Pareto Evolution trials MUST evaluate candidate overlays in an
           isolated shadow snapshot without mutating live serving traffic
           (unverifiedTrialTrafficLeaks == 0), and promote ONLY via base-gen
           CAS after passing verified M7 quality and host jitter <= 15%
           (rollbackCorruptions == 0, weightReloads == 0). */
    subject evo : ShadowIsolatedEvolutionDriver;
    require constraint {
      evo.maxHostJitterPct <= 15 and
      evo.unverifiedTrialTrafficLeaks == 0 and
      evo.rollbackCorruptions == 0
    }
  }

  requirement def <'REQ-TQCE-3'> TurnQuiescentPolicyPinning {
    doc /* Live config hot-reloads arriving while a turn has an unclosed
           <think> block (M16/M19) or uncommitted staged tools (M10/M18) MUST
           stage into pendingGen without tearing active turn policy
           (midTurnPolicyTears == 0), committing strictly at quiescent turn
           boundaries. */
    subject fence : TurnQuiescentConfigFence;
    require constraint {
      fence.midTurnPolicyTears == 0 and
      fence.weightReloads == 0
    }
  }

  requirement def <'REQ-TQCE-4'> ZeroGcPillarOneTelemetryAndGraduatedFastExit {
    doc /* Graduated L0 EMMU slab slots MUST bypass mutex/seqlock writes on
           clean hits (graduatedMutexAcquires == 0), and serving-plane hot-path
           telemetry MUST reside in a single 128B (16-word) immortal still
           u64vector slab with zero hot-path heap allocation. */
    subject tel : ZeroGcEpistemicTelemetrySlab;
    require constraint {
      tel.slabWords == 16 and
      tel.graduatedMutexAcquires == 0
    }
  }
}
