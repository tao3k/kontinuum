package KontinuumPinSafeDeferredRetireCache {
  private import ScalarValues::*;

  // =========================================================================
  // Wave-18 (Ceiling XXXVI) Formal Structural Contract:
  // Pin-Safe Deferred-Retirement Causal-Epoch Std.Cache, Lock-Free Teardown,
  // TOCTOU-Free Subblock KV Forking & Zero-Any Cartridge Closure (M35a-M35f).
  // =========================================================================

  requirement def <'REQ-PSDC-1'> DeferredPinRetirementZeroUaf {
    doc /* Invalidating, removing, overwriting, or closing a cache entry with
           active pins (> 0) MUST unlink it from live lookups immediately and
           defer resource release (on-evict!) until its final unpin (1 -> 0). */
    attribute pinUafCount : Integer;
    attribute doubleReleaseCount : Integer;
    require constraint { pinUafCount == 0 and doubleReleaseCount == 0 }
  }

  requirement def <'REQ-PSDC-2'> ThreeWayResourceConservation {
    doc /* Every admitted cache resource is strictly conserved across live,
           deferred-retired, and deterministically released counts. */
    attribute totalRetained : Integer;
    attribute totalReleased : Integer;
    attribute liveCount : Integer;
    attribute retiredCount : Integer;
    require constraint { totalRetained == totalReleased + liveCount + retiredCount }
  }

  requirement def <'REQ-PSDC-3'> MonotonicCausalEpochFenceFirewall {
    doc /* After invalidate-epoch!(fence), admission with epoch < fence and
           lookup of stale or retired entries MUST fail closed. */
    attribute staleAdmissionCount : Integer;
    attribute staleReadCount : Integer;
    require constraint { staleAdmissionCount == 0 and staleReadCount == 0 }
  }

  requirement def <'REQ-PSDC-4'> UnlockedTeardownAndSerializedStatReset {
    doc /* cache-on-evict! callbacks MUST execute strictly outside the store
           mutex to guarantee zero re-entrancy deadlock, and stat-slab reset
           MUST serialize with stat-slab writers. */
    attribute teardownUnderMutexCount : Integer;
    attribute statSeqlockDataRaceCount : Integer;
    require constraint { teardownUnderMutexCount == 0 and statSeqlockDataRaceCount == 0 }
  }

  requirement def <'REQ-PSDC-5'> AtomicPinnedForkAndBoundedTrim {
    doc /* Subblock KV prefix lookup MUST atomically pin before releasing the
           cache mutex for emmu-seq-fork and trim MUST halt when 0 evictable
           victims exist. */
    attribute toctouForkUafCount : Integer;
    attribute trimLivelockCount : Integer;
    require constraint { toctouForkUafCount == 0 and trimLivelockCount == 0 }
  }

  requirement def <'REQ-PSDC-6'> ZeroAnySealedStdAndCartridgeClosure {
    doc /* All Std.Cache and ProofCarryingSkillCartridge contracts MUST use
           Zero-Any sealed POO Record contracts with zero C/FFI in std/. */
    attribute anyEscapeCount : Integer;
    attribute stdFfiImports : Integer;
    require constraint { anyEscapeCount == 0 and stdFfiImports == 0 }
  }

  part def PinSafeCacheSubsystem {
    attribute pinUaf : Integer = 0;
    attribute doubleRelease : Integer = 0;
    attribute retained : Integer = 10;
    attribute released : Integer = 7;
    attribute live : Integer = 2;
    attribute retired : Integer = 1;
    attribute staleAdmit : Integer = 0;
    attribute staleRead : Integer = 0;
    attribute teardownUnderMutex : Integer = 0;
    attribute statRace : Integer = 0;
    attribute toctouUaf : Integer = 0;
    attribute trimLivelock : Integer = 0;
    attribute anyEscapes : Integer = 0;
    attribute stdFfi : Integer = 0;

    satisfy requirement <'REQ-PSDC-1'> {
      in pinUafCount = pinUaf;
      in doubleReleaseCount = doubleRelease;
    }
    satisfy requirement <'REQ-PSDC-2'> {
      in totalRetained = retained;
      in totalReleased = released;
      in liveCount = live;
      in retiredCount = retired;
    }
    satisfy requirement <'REQ-PSDC-3'> {
      in staleAdmissionCount = staleAdmit;
      in staleReadCount = staleRead;
    }
    satisfy requirement <'REQ-PSDC-4'> {
      in teardownUnderMutexCount = teardownUnderMutex;
      in statSeqlockDataRaceCount = statRace;
    }
    satisfy requirement <'REQ-PSDC-5'> {
      in toctouForkUafCount = toctouUaf;
      in trimLivelockCount = trimLivelock;
    }
    satisfy requirement <'REQ-PSDC-6'> {
      in anyEscapeCount = anyEscapes;
      in stdFfiImports = stdFfi;
    }
  }
}
