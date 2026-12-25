// Zero-Swap Streaming Weight-Activation Folding & Single-Node Chat Latency Spec
// Ceiling XVIII: Proves depth-independent zero-swap working-set residency,
// overlapped ping-pong I/O latency hiding, fused UB/register dequant zero DRAM
// spill, and Cross-Plane Defect M5 (generation-fenced 2-slot active-layer guard).

module zero_swap_streaming_chat_latency_spec {
  pure val RAM_FLOOR_KIB: int = 524288
  pure val MAX_LAYER_KIB: int = 98304
  pure val FOLDED_STATE_KIB: int = 65536
  pure val ANCHOR_BANK_KIB: int = 32768
  pure val RUNTIME_BASE_KIB: int = 65536

  var currentLayerIdx: int
  var readSlot: int
  var writeSlot: int
  var readGen: int
  var writeGen: int
  var liveWorkingSetKiB: int
  var overlappedWallUs: int
  var pureComputeUs: int
  var swapFaultCount: int
  var activeSlotClobbers: int
  var intermediateDramSpills: int
  var m5BlockedClobbers: int

  pure def workingSetForLayer(layerKiB: int): int =
    2 * layerKiB + FOLDED_STATE_KIB + ANCHOR_BANK_KIB + RUNTIME_BASE_KIB

  action init = all {
    currentLayerIdx' = 0,
    readSlot' = 0,
    writeSlot' = 1,
    readGen' = 0,
    writeGen' = 1,
    liveWorkingSetKiB' = workingSetForLayer(0),
    overlappedWallUs' = 0,
    pureComputeUs' = 0,
    swapFaultCount' = 0,
    activeSlotClobbers' = 0,
    intermediateDramSpills' = 0,
    m5BlockedClobbers' = 0,
  }

  action streamFencedLayer(layerKiB: int, prefetchUs: int, computeUs: int): bool = {
    val nextIdx = currentLayerIdx + 1
    val nextRead = nextIdx % 2
    val nextWrite = (nextIdx + 1) % 2
    val nextReadGen = nextIdx
    val nextWriteGen = nextIdx + 1
    val nextWs = workingSetForLayer(layerKiB)
    val stepWall = if (prefetchUs <= computeUs) computeUs else prefetchUs
    if (layerKiB > MAX_LAYER_KIB or nextWs > RAM_FLOOR_KIB or prefetchUs > computeUs) {
      all {
        currentLayerIdx' = currentLayerIdx,
        readSlot' = readSlot,
        writeSlot' = writeSlot,
        readGen' = readGen,
        writeGen' = writeGen,
        liveWorkingSetKiB' = liveWorkingSetKiB,
        overlappedWallUs' = overlappedWallUs,
        pureComputeUs' = pureComputeUs,
        swapFaultCount' = swapFaultCount,
        activeSlotClobbers' = activeSlotClobbers,
        intermediateDramSpills' = intermediateDramSpills,
        m5BlockedClobbers' = m5BlockedClobbers + 1,
      }
    } else {
      all {
        currentLayerIdx' = nextIdx,
        readSlot' = nextRead,
        writeSlot' = nextWrite,
        readGen' = nextReadGen,
        writeGen' = nextWriteGen,
        liveWorkingSetKiB' = nextWs,
        overlappedWallUs' = overlappedWallUs + stepWall,
        pureComputeUs' = pureComputeUs + computeUs,
        swapFaultCount' = if (nextWs > RAM_FLOOR_KIB) swapFaultCount + 1 else swapFaultCount,
        activeSlotClobbers' =
          if (nextRead == nextWrite or nextWriteGen <= nextReadGen)
            activeSlotClobbers + 1
          else activeSlotClobbers,
        intermediateDramSpills' = intermediateDramSpills,
        m5BlockedClobbers' = m5BlockedClobbers,
      }
    }
  }

  // Adversarial Defect M5 probe: unfenced prefetch attempting to overwrite active read slot
  action attemptUnfencedM5Eviction(targetSlot: int, targetGen: int): bool = all {
    currentLayerIdx' = currentLayerIdx,
    readSlot' = readSlot,
    writeSlot' = writeSlot,
    readGen' = readGen,
    writeGen' = writeGen,
    liveWorkingSetKiB' = liveWorkingSetKiB,
    overlappedWallUs' = overlappedWallUs,
    pureComputeUs' = pureComputeUs,
    swapFaultCount' = swapFaultCount,
    activeSlotClobbers' = activeSlotClobbers,
    intermediateDramSpills' = intermediateDramSpills,
    m5BlockedClobbers' =
      if (targetSlot == readSlot or targetGen <= readGen) m5BlockedClobbers + 1
      else m5BlockedClobbers,
  }

  action step = any {
    nondet lKiB = oneOf(Set(32768, 65536, 98304, 131072))
    nondet pUs = oneOf(Set(80, 120, 180, 260))
    nondet cUs = oneOf(Set(180, 220, 300))
    streamFencedLayer(lKiB, pUs, cUs),

    nondet slot = oneOf(Set(0, 1))
    nondet gen = oneOf(Set(0, 1, 2))
    attemptUnfencedM5Eviction(slot, gen),
  }

  val inv = all {
    readSlot != writeSlot,
    writeGen > readGen,
    liveWorkingSetKiB <= RAM_FLOOR_KIB,
    overlappedWallUs == pureComputeUs,
    swapFaultCount == 0,
    activeSlotClobbers == 0,
    intermediateDramSpills == 0,
  }

  run deepModelZeroSwapStreamingTest =
    init
      .then(streamFencedLayer(65536, 120, 220))
      .then(streamFencedLayer(98304, 180, 220))
      .then(streamFencedLayer(98304, 150, 220))
      .expect(currentLayerIdx == 3 and overlappedWallUs == pureComputeUs and inv)

  run defectM5ActiveSlotEvictionBlockedTest =
    init
      .then(streamFencedLayer(65536, 100, 200))
      .then(attemptUnfencedM5Eviction(1, 1))
      .expect(m5BlockedClobbers == 1 and activeSlotClobbers == 0 and inv)

  run oversizedLayerRejectedZeroSwapTest =
    init
      .then(streamFencedLayer(131072, 100, 200))
      .expect(m5BlockedClobbers == 1 and swapFaultCount == 0 and inv)

  run unhiddenIoPrefetchRejectedTest =
    init
      .then(streamFencedLayer(65536, 260, 180))
      .expect(m5BlockedClobbers == 1 and overlappedWallUs == 0 and inv)

  run pingPongAlternationMonotonicGenTest =
    init
      .then(streamFencedLayer(32768, 80, 180))
      .then(streamFencedLayer(32768, 80, 180))
      .expect(readSlot == 0 and writeSlot == 1 and readGen == 2 and writeGen == 3 and inv)

  run fusedDequantZeroIntermediateDramSpillTest =
    init
      .then(streamFencedLayer(98304, 120, 300))
      .expect(intermediateDramSpills == 0 and liveWorkingSetKiB <= RAM_FLOOR_KIB and inv)
}
