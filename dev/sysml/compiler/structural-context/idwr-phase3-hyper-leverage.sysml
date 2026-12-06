// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for IDWR Phase 3 Hyper-Leverage:
//   - REQ-IDWR-7: Shared-Prefix Batched `B = K` Option-Tree Wave over
//     Kontinuum's existing Zero-Clone `SpecTree` (`<= 64` tree nodes,
//     strict inter-option ancestor-mask isolation, `weightReadsPerWave == 1`,
//     `extraPrefixKvBytes == 0`).
//   - REQ-IDWR-8: Zero-Extra-Backbone Parasitic Mid-Generation Probe (`Q_halt`
//     `<think>` cutoff tapping live primary-model `buf_X` at `L_tap`,
//     `probeBytes <= 131072`, `extraBackboneBytes == 0`) & Empirical Brier
//     Quantization Calibration Gate (`Q4_0`/`Q2T`/`PTQ1` <= 15 milli-Brier).
//
// Strictly `< 300L`. Composes cleanly with `KontinuumInlineDecisionWaveRouter`.
package KontinuumIdwrPhase3HyperLeverage {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-IDWR-7'> batchedOptionTreeSpecFrontierWave : 'KontinuumInvariant' {
        doc /* A batched IDWR option-tree wave MUST map `2 <= K <= 20` candidate
             * options into one zero-clone `SpecTree` wave (`totalTreeNodes <= 64`,
             * `extraPrefixKvBytes == 0`, `weightReadsPerWave == 1`) with strict
             * pairwise ancestor-mask isolation (`crossOptionMaskOverlap == 0`)
             * so all `K` options evaluate in one AMX-ridge pass over shared COW
             * `State` without cross-branch contamination. */
    }

    requirement <'REQ-IDWR-8'> parasiticMidGenProbeAndBrierCalibration : 'KontinuumInvariant' {
        doc /* While the active primary model (`Qwen4-35B-A3B`) is already
             * executing a forward wave, a mid-generation parasitic `Q_halt` probe
             * tapping live `buf_X` at `0 < tapLayer < totalLayers` MUST load zero
             * extra backbone weights (`extraBackboneBytes == 0`), stay within
             * `probeBytes <= 131072` (128 KiB), pass Brier calibration
             * (`brierDeltaMilli <= 15`), and fire `<think>` cutoff ONLY when
             * `haltProbMilli >= tauHaltMilli`. */
    }

    part def OptionTreeWaveContract {
        attribute numOptions : Integer;
        attribute totalTreeNodes : Integer;
        attribute extraPrefixKvBytes : Integer;
        attribute weightReadsPerWave : Integer;
        attribute crossOptionMaskOverlap : Integer;
    }

    calc def OptionTreeWaveAdmitted {
        in c : OptionTreeWaveContract;
        return ok : Boolean =
            (c.numOptions >= 2) and
            (c.numOptions <= 20) and
            (c.totalTreeNodes >= c.numOptions) and
            (c.totalTreeNodes <= 64) and
            (c.extraPrefixKvBytes == 0) and
            (c.weightReadsPerWave == 1) and
            (c.crossOptionMaskOverlap == 0);
    }

    part def ParasiticProbeContract {
        attribute tapLayer : Integer;
        attribute totalLayers : Integer;
        attribute probeBytes : Integer;
        attribute extraBackboneBytes : Integer;
        attribute haltProbMilli : Integer;
        attribute tauHaltMilli : Integer;
        attribute brierDeltaMilli : Integer;
        attribute haltCutoffFired : Boolean;
    }

    calc def ParasiticProbeAdmitted {
        in c : ParasiticProbeContract;
        return ok : Boolean =
            (c.tapLayer > 0) and
            (c.tapLayer < c.totalLayers) and
            (c.probeBytes > 0) and
            (c.probeBytes <= 131072) and
            (c.extraBackboneBytes == 0) and
            (c.brierDeltaMilli <= 15) and
            (c.haltCutoffFired implies (c.haltProbMilli >= c.tauHaltMilli));
    }

    // --- Admitted Witnesses ---

    part admittedBatched12Opt48NodeWave : OptionTreeWaveContract {
        attribute :>> numOptions = 12;
        attribute :>> totalTreeNodes = 48;
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 0;
    }

    part admittedParasiticL12HaltProbe : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 0;
        attribute :>> haltProbMilli = 910;
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    // --- Rejected Adversarial Negative Mutants ---

    part rejectedTreeCrossOptionLeak : OptionTreeWaveContract {
        attribute :>> numOptions = 12;
        attribute :>> totalTreeNodes = 48;
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 4; // MUTANT_IDWR_TREE_CROSS_OPTION_LEAK
    }

    part rejectedTreeExceeds64Nodes : OptionTreeWaveContract {
        attribute :>> numOptions = 20;
        attribute :>> totalTreeNodes = 80; // MUTANT_IDWR_TREE_EXCEEDS_64_NODES
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 0;
    }

    part rejectedParasiticLoadsExtraBackbone : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 1073741824; // MUTANT_IDWR_PARASITIC_LOADS_EXTRA_BACKBONE
        attribute :>> haltProbMilli = 910;
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    part rejectedParasiticHaltBelowTau : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 0;
        attribute :>> haltProbMilli = 610; // MUTANT_IDWR_PARASITIC_HALT_BELOW_TAU
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    calc def Audit {
        return ok : Boolean =
            OptionTreeWaveAdmitted(admittedBatched12Opt48NodeWave) and
            ParasiticProbeAdmitted(admittedParasiticL12HaltProbe) and
            not OptionTreeWaveAdmitted(rejectedTreeCrossOptionLeak) and
            not OptionTreeWaveAdmitted(rejectedTreeExceeds64Nodes) and
            not ParasiticProbeAdmitted(rejectedParasiticLoadsExtraBackbone) and
            not ParasiticProbeAdmitted(rejectedParasiticHaltBelowTau);
    }
}
