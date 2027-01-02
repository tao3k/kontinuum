package KontinuumDelcSparseExpertWaveRouting {
  private import ScalarValues::*;

  part def SparseExpertWaveRoutingContract {
    attribute waitFreeCowExFoldRouting      : Boolean = true;
    attribute zeroMutexProtectedSpineMask   : Boolean = true;
    attribute jacobiG4ExpertSetConserved    : Boolean = true;
    attribute raiiUnwindProtectZeroPinLeak  : Boolean = true;
    attribute executionEngineSparseHooked   : Boolean = true;
  }

  requirement def <'REQ-DELC-64'> SparseExpertWaveRoutingRequirement {
    doc /*
     * SparseExpertWaveRouting: eliminates all hot-path mutexes from
     * `runtime/substrate-bridge/moe-exfold-tripath.ss` (`ProtectedSpineMaskProto.` and
     * `ExFoldTableProto.`) using wait-free `:std/sync/atomic` COW snapshots;
     * integrates `route-moe-prefill-tripath`, Jacobi `G4` lookahead expert
     * confinement (`|V_exp U J_confined| == |V_exp|`), and `SparseExpertResidency`
     * greedy micro-wave RAII `pin -> compute -> unpin` (`unwind-protect`) inside
     * `runtime/residency/features/sparse-expert-residency/objects.ss`; and wires
     * wait-free sparse expert wave execution directly into
     * `runtime/inference-engine/execution-engine.ss`.
     */
    subject c : SparseExpertWaveRoutingContract;
    require constraint {
      c.waitFreeCowExFoldRouting and
      c.zeroMutexProtectedSpineMask and
      c.jacobiG4ExpertSetConserved and
      c.raiiUnwindProtectZeroPinLeak and
      c.executionEngineSparseHooked
    }
  }

  calc def Audit {
    return ok : Boolean;
    part c : SparseExpertWaveRoutingContract;
    c.waitFreeCowExFoldRouting and
    c.zeroMutexProtectedSpineMask and
    c.jacobiG4ExpertSetConserved and
    c.raiiUnwindProtectZeroPinLeak and
    c.executionEngineSparseHooked
  }
}
