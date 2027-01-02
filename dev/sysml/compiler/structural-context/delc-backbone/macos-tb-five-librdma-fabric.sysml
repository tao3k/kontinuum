// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// macOS Thunderbolt 5 RDMA (librdma / AppleThunderboltRDMA, Apple TN3205) Staging Fabric

package KontinuumMacosThunderboltRdmaFabric {
    private import ScalarValues::*;

    requirement def <'REQ-USRF-7'> MacosTbFiveSingleMrAndTenQpRequirement {
        doc /* Apple TN3205 Thunderbolt 5 `librdma` Hard Silicon & Driver Envelope:
             * (1) Each process MUST register strictly ONE static 32 MiB Memory Region (`mrCount == 1`)
             *     and ONE Protection Domain (`pdCount == 1`) for the full process lifetime, refuting
             *     dynamic per-tensor `ibv_reg_mr` (~100 MR kernel exhaustion & reboot-required `errno 60`);
             * (2) Active direct `IBV_QPT_UC` Queue Pairs MUST NEVER exceed `10`, outstanding Work Requests
             *     MUST stay `<= 4095`, single-frame bytes MUST stay `<= 8388608 < 16773120`, and raw
             *     `rdma_enX` interfaces MUST bypass macOS `bridge0` (preventing `EINVAL` / `errno 22` on RTR);
             * (3) Per-bucket fixed RQ/SRQ lengths MUST guarantee strict `TX_len == RX_len`; peers `>= 10`
             *     and UC wire drops (detected via remote Fast-NACK/timeout, NOT local `tx_cq`) MUST
             *     escape idempotently over `:std/ensemble` IP using identical `epoch_seq`. */
    }

    requirement <'REQ-USRF-7'> reqUsrf7 : MacosTbFiveSingleMrAndTenQpRequirement;

    calc def MacosTbFiveRdmaSafe {
        in mrCount : Integer;
        in activeUcQps : Integer;
        in outstandingWrs : Integer;
        in maxFrameBytes : Integer;
        in bridgeZeroBound : Integer;
        in txRxLenMismatch : Integer;
        in silentUcDrops : Integer;
        return ok : Boolean =
            (mrCount == 1) and
            (activeUcQps >= 0) and
            (activeUcQps <= 10) and
            (outstandingWrs <= 4095) and
            (maxFrameBytes <= 8388608) and
            (bridgeZeroBound == 0) and
            (txRxLenMismatch == 0) and
            (silentUcDrops == 0);
    }

    calc def Audit {
        attribute pTbFiveSafe : Boolean =
            MacosTbFiveRdmaSafe(1, 10, 512, 8388608, 0, 0, 0);
        attribute nTbFiveRejectMrLeakOrBridgeZero : Boolean =
            not MacosTbFiveRdmaSafe(101, 10, 512, 8388608, 1, 0, 0);
        attribute nTbFiveRejectElevenQpsOrLenMismatch : Boolean =
            not MacosTbFiveRdmaSafe(1, 11, 512, 8388608, 0, 1, 1);
        return passed : Boolean =
            pTbFiveSafe and
            nTbFiveRejectMrLeakOrBridgeZero and
            nTbFiveRejectElevenQpsOrLenMismatch;
    }
}
