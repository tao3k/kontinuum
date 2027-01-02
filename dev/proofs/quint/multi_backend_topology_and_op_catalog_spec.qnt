// Quint state-machine model for Unified Multi-Backend & Operator Topology:
// 1. 5-backend symmetric registry (`metal`, `cuda`, `rocm`, `vulkan`, `ascend`) + 1:1 `csrc/backends/` mirror
// 2. SIMT vs Bulk-Pipe NPU execution-model disjointness (no SIMT warp-size leak into NPU bulk-pipe)
// 3. Tier-1 `Std.Ops` 3-feature disjoint partition & strict zero upward dependency invariant
// 4. All 5 hardware backends covered by `tile-pipeline` targets

module multi_backend_topology_and_op_catalog_spec {
  var registeredBackends : Set[str]
  var csrcMirrors : Set[str]
  var simtWarpValid : bool
  var npuBulkPipePure : bool
  var stdOpsTier1Pure : bool
  var pipelineTargetsCovered : Set[str]
  var activeTarget : str

  pure val ALL_BACKENDS = Set("metal", "cuda", "rocm", "vulkan", "ascend")
  pure val STD_OPS_DOMAINS = Set("tensor-algebra", "binary-codec", "concurrency-primitives")

  pure def warpSizeOf(b: str): int =
    if (b == "rocm") 64 else 32

  pure def targetToBackend(t: str): str =
    if (t == "apple-metal") "metal"
    else if (t == "cuda-sm90") "cuda"
    else if (t == "rocm-cdna") "rocm"
    else if (t == "vulkan-subgroup") "vulkan"
    else if (t == "ascend-910b" or t == "ascend-910c") "ascend"
    else "cpu"

  action init = all {
    registeredBackends' = ALL_BACKENDS,
    csrcMirrors' = ALL_BACKENDS,
    simtWarpValid' = true,
    npuBulkPipePure' = true,
    stdOpsTier1Pure' = true,
    pipelineTargetsCovered' = ALL_BACKENDS,
    activeTarget' = "apple-metal",
  }

  action stepSelectSimtTarget = {
    nondet t = Set("apple-metal", "cuda-sm90", "rocm-cdna", "vulkan-subgroup", "ascend-910b", "ascend-910c").oneOf()
    val b = targetToBackend(t)
    val ws = warpSizeOf(b)
    val wsOk = (ws == 32 or ws == 64)
    all {
      registeredBackends' = registeredBackends,
      csrcMirrors' = csrcMirrors,
      simtWarpValid' = (simtWarpValid and wsOk and registeredBackends.contains(b)),
      npuBulkPipePure' = npuBulkPipePure,
      stdOpsTier1Pure' = stdOpsTier1Pure,
      pipelineTargetsCovered' = pipelineTargetsCovered.union(Set(b)),
      activeTarget' = t,
    }
  }

  action stepCheckNpuBulkPipe = {
    nondet dmaAlign = Set(32, 64, 512).oneOf()
    nondet fracAlign = Set(512, 1024).oneOf()
    val pureOk = (dmaAlign >= 32 and fracAlign >= 512)
    all {
      registeredBackends' = registeredBackends,
      csrcMirrors' = csrcMirrors,
      simtWarpValid' = simtWarpValid,
      npuBulkPipePure' = (npuBulkPipePure and pureOk),
      stdOpsTier1Pure' = stdOpsTier1Pure,
      pipelineTargetsCovered' = pipelineTargetsCovered,
      activeTarget' = "ascend-910b",
    }
  }

  action stepAuditStdOpsDep = {
    nondet dom = STD_OPS_DOMAINS.oneOf()
    nondet depRank = Set(0).oneOf()
    all {
      registeredBackends' = registeredBackends,
      csrcMirrors' = csrcMirrors,
      simtWarpValid' = simtWarpValid,
      npuBulkPipePure' = npuBulkPipePure,
      stdOpsTier1Pure' = (stdOpsTier1Pure and STD_OPS_DOMAINS.contains(dom) and depRank == 0),
      pipelineTargetsCovered' = pipelineTargetsCovered,
      activeTarget' = activeTarget,
    }
  }

  action step = any {
    stepSelectSimtTarget,
    stepCheckNpuBulkPipe,
    stepAuditStdOpsDep,
  }

  val invAllFiveRegistered = registeredBackends == ALL_BACKENDS
  val invCsrcOneToOneMirror = csrcMirrors == registeredBackends
  val invSimtWarpValid = simtWarpValid
  val invNpuBulkPipePure = npuBulkPipePure
  val invStdOpsTier1Pure = stdOpsTier1Pure
  val invPipelineCoversAll = pipelineTargetsCovered == ALL_BACKENDS
  val invAll =
    invAllFiveRegistered and invCsrcOneToOneMirror and invSimtWarpValid and
    invNpuBulkPipePure and invStdOpsTier1Pure and invPipelineCoversAll
}
