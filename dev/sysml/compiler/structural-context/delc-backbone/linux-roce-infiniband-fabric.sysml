// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Linux RoCEv2 & InfiniBand (libibverbs) Lossy-Tolerant UC, Doorbell Batching & RDMA_WRITE_WITH_IMM

package KontinuumLinuxRoceInfinibandFabric {
    private import ScalarValues::*;

    requirement def <'REQ-USRF-8'> LinuxRoceLossyUcDoorbellAndIbImmRequirement {
        doc /* Linux RoCEv2 & InfiniBand `libibverbs` High-Throughput Multicore Fabric:
             * (1) RoCEv2 data buckets MUST run lossy-tolerant UC (plus Bucket-0 UD/UC gossip) with
             *     ECN/INT/RTT congestion pricing and `:std/ensemble` multi-path IP escape, eliminating
             *     IEEE 802.1Qbb PFC pause storms and cyclic PFC deadlocks (`pfcDeadlockCount == 0`);
             * (2) Each QP MUST bind to a single-writer native Gerbil `actor-thread` backed by
             *     `ibv_alloc_td` (`IBV_THREAD_DOMAIN`, `qpMutexCount == 0`) with chained WR
             *     doorbell batching (`batchSize <= 32`, `mmioDoorbells <= wrPosted`);
             * (3) Lossless InfiniBand lanes MAY upgrade to one-sided `IBV_WR_RDMA_WRITE_WITH_IMM`
             *     encoding `(bucket_cls << 24) | slot_idx` in the 32-bit Immediate CQE for zero
             *     remote CPU read-copy while preserving the exact 64B `k_capsule_hdr_t` boundary. */
    }

    requirement <'REQ-USRF-8'> reqUsrf8 : LinuxRoceLossyUcDoorbellAndIbImmRequirement;

    calc def LinuxRoceIbSafe {
        in pfcDeadlockCount : Integer;
        in qpMutexCount : Integer;
        in wrBatchSize : Integer;
        in mmioDoorbells : Integer;
        in wrPosted : Integer;
        in qpcCacheThrash : Integer;
        return ok : Boolean =
            (pfcDeadlockCount == 0) and
            (qpMutexCount == 0) and
            (wrBatchSize >= 1) and
            (wrBatchSize <= 32) and
            (mmioDoorbells <= wrPosted) and
            (qpcCacheThrash == 0);
    }

    calc def Audit {
        attribute pRoceIbSafe : Boolean =
            LinuxRoceIbSafe(0, 0, 16, 1, 16, 0);
        attribute nRoceRejectPfcDeadlockOrQpMutex : Boolean =
            not LinuxRoceIbSafe(1, 1, 16, 16, 16, 1);
        return passed : Boolean =
            pRoceIbSafe and nRoceRejectPfcDeadlockOrQpMutex;
    }
}
