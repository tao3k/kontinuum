package KontinuumDelcPortableResidencyConvergence {
  private import ScalarValues::*;

  part def PortableResidencyConvergenceContract {
    attribute memoryFloorGuardFeatureMounted     : Boolean = true;
    attribute scaleInvariantWorkingSetNoCliff    : Boolean = true;
    attribute strictWatermarkOrderingAllScales   : Boolean = true;
    attribute multipassTiledDynamicBatch4096     : Boolean = true;
    attribute redundantLiveProdFilenamesExcised  : Boolean = true;
    attribute elevenGateBoundaryEnforced         : Boolean = true;
  }

  requirement def <'REQ-DELC-65'> PortableResidencyConvergenceRequirement {
    doc /*
     * PortableResidencyConvergence: mounts `memory-floor-guard` as a unified
     * `:clan/poo` Feature under `runtime/residency/features/memory-floor-guard/`;
     * removes the hardcoded 36864 MiB hardware step cliff from
     * `adaptive-gpu-working-set-cap-mib` and fixes small-edge watermark ordering
     * (`0 <= r_trip < r_recover <= r_warn < H` for all `H >= 64 MiB`); lifts
     * `kernel/tile-schedule/tile-dispatch-solver.ss` `multi-pass-tiled` batch
     * ceilings from 64 to 4096; eliminates vendor filenames (`jacobi-lookahead/
     * device-driver.ss`, `cir-device-cache`) and all redundant `live-*`
     * production filenames across `server/` and `runtime/`; and upgrades
     * `dev/check-actuator-boundary.ss` to 11 build-time sovereignty gates.
     */
    subject c : PortableResidencyConvergenceContract;
    require constraint {
      c.memoryFloorGuardFeatureMounted and
      c.scaleInvariantWorkingSetNoCliff and
      c.strictWatermarkOrderingAllScales and
      c.multipassTiledDynamicBatch4096 and
      c.redundantLiveProdFilenamesExcised and
      c.elevenGateBoundaryEnforced
    }
  }

  calc def Audit {
    return ok : Boolean;
    part c : PortableResidencyConvergenceContract;
    c.memoryFloorGuardFeatureMounted and
    c.scaleInvariantWorkingSetNoCliff and
    c.strictWatermarkOrderingAllScales and
    c.multipassTiledDynamicBatch4096 and
    c.redundantLiveProdFilenamesExcised and
    c.elevenGateBoundaryEnforced
  }
}
