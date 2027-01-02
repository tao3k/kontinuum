package KontinuumDelcDeviceActuatorLifecycle {
  private import ScalarValues::*;

  part def DeviceActuatorLifecycleContract {
    attribute zeroNewFfiCeilingPreserved             : Boolean = true;
    attribute dynamicGrowableArcSafeTables           : Boolean = true;
    attribute epochQuiescedBufferQuarantineReclaim   : Boolean = true;
    attribute exactWeightAndPsoDeduplication         : Boolean = true;
    attribute failClosedInvalidHandleResolution      : Boolean = true;
    attribute rwlockOutsideSlowCompileAndWait        : Boolean = true;
    attribute pureSchemeDeviceSlabFeature            : Boolean = true;
    attribute asyncBlitCopyTapeExposed               : Boolean = true;
  }

  requirement def <'REQ-DELC-58'> DeviceActuatorLifecycleRequirement {
    doc /*
     * DeviceActuatorLifecycle: eliminates static C actuator ceiling exhaustion
     * (16 mmaps / 64 chunks / 2048 bufs / 4096 weights / 512 PSOs / 16 tickets),
     * adds ARC-safe dynamic table growth, pthread_rwlock_t structural safety
     * held strictly outside shader compile and GPU wait, epoch-quiesced buffer
     * reclaim via the zero-new-FFI n_bytes == 0 sentinel, fail-closed handle
     * resolution (only explicit KONT_GPU_BUF_DUMMY maps to dummy_buf), async
     * BLIT_COPY tape helper, and pure-Scheme `(decode +device-slab)` feature.
     */
    subject c : DeviceActuatorLifecycleContract;
    require constraint {
      c.zeroNewFfiCeilingPreserved and
      c.dynamicGrowableArcSafeTables and
      c.epochQuiescedBufferQuarantineReclaim and
      c.exactWeightAndPsoDeduplication and
      c.failClosedInvalidHandleResolution and
      c.rwlockOutsideSlowCompileAndWait and
      c.pureSchemeDeviceSlabFeature and
      c.asyncBlitCopyTapeExposed
    }
  }

  calc def Audit {
    return ok : Boolean;
    part c : DeviceActuatorLifecycleContract;
    c.zeroNewFfiCeilingPreserved and
    c.dynamicGrowableArcSafeTables and
    c.epochQuiescedBufferQuarantineReclaim and
    c.exactWeightAndPsoDeduplication and
    c.failClosedInvalidHandleResolution and
    c.rwlockOutsideSlowCompileAndWait and
    c.pureSchemeDeviceSlabFeature and
    c.asyncBlitCopyTapeExposed
  }

  requirement reqDelc58 : DeviceActuatorLifecycleRequirement;
}
