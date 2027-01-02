// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Crash-Safe Monotonic Coordinator Epoch Ledger
// & Restart Handover (`dev/sysml/compiler/structural-context/coordinator-epoch-ledger-ha.sysml`).

package KontinuumCoordinatorEpochLedgerHA {
  private import ScalarValues::*;

  part def AtomicEpochLedgerFile {
    attribute magicHeader : String = "KONTEP01";
    attribute persistedEpoch : Integer;
    attribute complementValid : Boolean = true;
    attribute fsyncAtomicRename : Boolean = true;
  }

  part def CoordinatorProcess {
    attribute incarnation : Integer;
    attribute liveEpoch : Integer;
    attribute staleTicketsRejected : Integer;
    part ledger : AtomicEpochLedgerFile;
  }

  part def SurvivingWorkerPool {
    attribute workerRestartCount : Integer = 0;
    attribute synchronizedEpoch : Integer;
  }

  part def CoordinatorHaSystem {
    part coordinator : CoordinatorProcess;
    part workers : SurvivingWorkerPool;
  }

  requirement def ReqMonotonicEpochAcrossCoordinatorRestart {
    doc /* A replacement coordinator process booting from the atomic epoch ledger
         * MUST advance and fsync-persist `bootEpoch = persistedEpoch + 1` BEFORE
         * admitting any worker or serving any RPC. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqStalePreCrashTicketRejection {
    doc /* Every route ticket minted before coordinator SIGKILL (`ticketEpoch < bootEpoch`)
         * MUST fail `verify-route-epoch` strictly after restart handover. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqCorruptLedgerFailClosed {
    doc /* A torn or tampered epoch ledger file MUST fail closed on boot instead
         * of silently resetting `clusterEpoch` to 1. */
    attribute admitted : Boolean = true;
  }

  part haSystem : CoordinatorHaSystem;
  requirement reqMonotonic : ReqMonotonicEpochAcrossCoordinatorRestart;
  requirement reqStaleReject : ReqStalePreCrashTicketRejection;
  requirement reqCorruptFailClosed : ReqCorruptLedgerFailClosed;
}
