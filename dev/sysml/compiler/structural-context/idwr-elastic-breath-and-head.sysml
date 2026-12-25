// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum IDWR Structural Context — Feature Namespace: Elastic Spine Breathing &
// Zero-Copy Row Embedding / Tiled LM-Head Streaming (`REQ-IDWR-63`).

package KontinuumIdwrElasticBreathAndHead {
    private import ScalarValues::*;

    requirement <'REQ-IDWR-63'> ElasticBreathAndHeadContractRequirement {
        doc /* Elastic Spine Breathing (`2/L <-> 1/L <-> 0/L`) + Zero-Copy Row `token_embd`
             * & Tiled `output.weight` LM-Head MUST maintain 0 B MAP_ANON weight slabs and
             * 0 B CPU weight slab copies. Breathing down from 2/L -> 1/L -> 0/L MUST
             * monotonically reduce Metal allocation (`mtl0L < mtl1L < mtl2L <= 320 MiB`,
             * `mtl0L <= 48 MiB`) and re-expanding back to 2/L MUST show 0 memory leak
             * (`mtlReexpand <= mtl2L + 8 MiB`). Zero-Copy Row Embedding MUST stay
             * <= 1024 KiB peak mapped window and Tiled LM-Head MUST stay <= 24 MiB peak
             * tile with <= 10 ppm parity across the full 248K/262K vocabulary under
             * active_big <= 1 and 0 NaN/Inf. */
    }

    part def ElasticBreathAndHeadContract {
        attribute anonSlabBytes : Integer;
        attribute cpuCopyBytes : Integer;
        attribute mtl2lMb : Integer;
        attribute mtl1lMb : Integer;
        attribute mtl0lMb : Integer;
        attribute mtlReexpandMb : Integer;
        attribute lmHeadTileMb : Integer;
        attribute lmHeadParityPpm : Integer;
        attribute embdPeakKb : Integer;
        attribute maxActiveBigModels : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ElasticBreathAndHeadAdmitted {
        in c : ElasticBreathAndHeadContract;
        return ok : Boolean =
            c.anonSlabBytes == 0 and
            c.cpuCopyBytes == 0 and
            c.mtl2lMb >= 1 and
            c.mtl2lMb <= 320 and
            c.mtl1lMb < c.mtl2lMb and
            c.mtl0lMb < c.mtl1lMb and
            c.mtl0lMb <= 48 and
            c.mtlReexpandMb <= c.mtl2lMb + 8 and
            c.lmHeadTileMb >= 1 and
            c.lmHeadTileMb <= 24 and
            c.lmHeadParityPpm <= 10 and
            c.embdPeakKb >= 1 and
            c.embdPeakKb <= 1024 and
            c.maxActiveBigModels <= 1 and
            c.totalNanInf == 0;
    }

    part admittedBreathHeadQwen35b : ElasticBreathAndHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> mtl2lMb = 145; attribute :>> mtl1lMb = 78;
        attribute :>> mtl0lMb = 12; attribute :>> mtlReexpandMb = 145;
        attribute :>> lmHeadTileMb = 16; attribute :>> lmHeadParityPpm = 0;
        attribute :>> embdPeakKb = 32; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part admittedBreathHeadGemma26b : ElasticBreathAndHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> mtl2lMb = 204; attribute :>> mtl1lMb = 108;
        attribute :>> mtl0lMb = 14; attribute :>> mtlReexpandMb = 204;
        attribute :>> lmHeadTileMb = 16; attribute :>> lmHeadParityPpm = 0;
        attribute :>> embdPeakKb = 32; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedEbhSkipZeroCopy : ElasticBreathAndHeadContract {
        attribute :>> anonSlabBytes = 600; attribute :>> cpuCopyBytes = 600;
        attribute :>> mtl2lMb = 145; attribute :>> mtl1lMb = 78;
        attribute :>> mtl0lMb = 12; attribute :>> mtlReexpandMb = 145;
        attribute :>> lmHeadTileMb = 16; attribute :>> lmHeadParityPpm = 0;
        attribute :>> embdPeakKb = 32; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedEbhSkipElasticBreath : ElasticBreathAndHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> mtl2lMb = 145; attribute :>> mtl1lMb = 145;
        attribute :>> mtl0lMb = 145; attribute :>> mtlReexpandMb = 290;
        attribute :>> lmHeadTileMb = 16; attribute :>> lmHeadParityPpm = 0;
        attribute :>> embdPeakKb = 32; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedEbhSkipZcHeadParity : ElasticBreathAndHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> mtl2lMb = 145; attribute :>> mtl1lMb = 78;
        attribute :>> mtl0lMb = 12; attribute :>> mtlReexpandMb = 145;
        attribute :>> lmHeadTileMb = 512; attribute :>> lmHeadParityPpm = 5000;
        attribute :>> embdPeakKb = 409600; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            ElasticBreathAndHeadAdmitted(c = admittedBreathHeadQwen35b) and
            ElasticBreathAndHeadAdmitted(c = admittedBreathHeadGemma26b) and
            not ElasticBreathAndHeadAdmitted(c = rejectedEbhSkipZeroCopy) and
            not ElasticBreathAndHeadAdmitted(c = rejectedEbhSkipElasticBreath) and
            not ElasticBreathAndHeadAdmitted(c = rejectedEbhSkipZcHeadParity);
    }
}
