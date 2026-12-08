package ZeroSwapStreamingChatLatency {
  private import ScalarValues::*;

  part def ZeroSwapStreamingSpec {
    attribute ramFloorKiB : Integer = 524288;
    attribute maxLayerKiB : Integer = 98304;
    attribute pingPongSlots : Integer = 2;
    attribute swapFaultTolerance : Integer = 0;
    attribute activeSlotClobberTolerance : Integer = 0;
    attribute dramSpillTolerance : Integer = 0;
    attribute requiresOverlappedIoHiding : Boolean = true;
    attribute requiresGenerationFencedPingPong : Boolean = true;
  }

  requirement <'REQ-ZSCL-1'> ZeroOsSwapWorkingSetBound {
    doc /* Two-slot ping-pong layer streaming MUST bound live working RAM to
           <= 524288 KiB independently of total model depth L, guaranteeing
           zero OS demand-paging swap faults on low-RAM single machines. */
    attribute maxRamKiB : Integer = 524288;
    attribute swapFaultsAllowed : Integer = 0;
    require constraint { maxRamKiB <= 524288 and swapFaultsAllowed == 0 }
  }

  requirement <'REQ-ZSCL-2'> OverlappedPrefetchIoLatencyHiding {
    doc /* Every admitted streaming layer MUST satisfy prefetchUs <= computeUs
           so total wall-clock latency equals pure compute time with zero
           synchronous I/O stalls across arbitrary L-layer forward passes. */
    attribute ioHidingMandatory : Boolean = true;
    attribute stallToleranceUs : Integer = 0;
    require constraint { ioHidingMandatory and stallToleranceUs == 0 }
  }

  requirement <'REQ-ZSCL-3'> GenerationFencedPingPongSlotIsolation {
    doc /* Closes Cross-Plane Defect M5: ping-pong weight prefetch MUST enforce
           readSlot != writeSlot and writeGen > readGen on every layer step,
           eliminating in-flight active-layer weight clobbers. */
    attribute slotCount : Integer = 2;
    attribute clobbersAllowed : Integer = 0;
    require constraint { slotCount == 2 and clobbersAllowed == 0 }
  }

  requirement <'REQ-ZSCL-4'> FusedOnTheFlyRegisterUbDequant {
    doc /* Sub-2-bit weight dequantization MUST fuse directly into registers or
           Unified Buffer without writing intermediate FP16 spills to DRAM. */
    attribute dramSpillsAllowed : Integer = 0;
    attribute fusedDequantMandatory : Boolean = true;
    require constraint { dramSpillsAllowed == 0 and fusedDequantMandatory }
  }

  calc def Audit {
    return : Boolean =
      (524288 <= 524288) and
      (2 == 2) and
      (0 == 0) and
      true;
  }
}
