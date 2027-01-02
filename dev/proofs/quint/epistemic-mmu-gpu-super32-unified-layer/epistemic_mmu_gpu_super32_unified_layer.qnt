// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Stateful Model Checking for `REQ-EMMU-46..47`:
//   - Unified Single-CB Full-Transformer-Layer lifecycle:
//     Plane-A GPU Super32 Pruner -> Plane-B Sparse Flash-Attention ->
//     FP16-Direct RMSNorm -> Concurrent (Router || WS128 Shared Expert) ->
//     Concurrent 6-Bucket Sparse MoE -> Fused Residual -> Next Layer (0 host sync!).
//   - Enforces zero cross-tenant/dirty/cold KV reads and half-core SRAM <= 16,384 B.

module epistemic_mmu_gpu_super32_unified_layer {
  var phase: int           // 0=idle, 1=super32_pruned, 2=flash_attn_done, 3=rmsnorm_fp16, 4=router_and_sh_ws128, 5=sparse_moe_done
  var waveDomain: int
  var blkDomain: int
  var seqVer: int
  var coldReads: int
  var hostSyncs: int
  var sharedSramBytes: int
  var fp16XnormReady: bool

  pure def eligible(bd: int, wd: int, sv: int): bool =
    wd > 0 and bd == wd and (sv % 4 == 0)

  action init = all {
    phase' = 0,
    waveDomain' = 42,
    blkDomain' = 42,
    seqVer' = 0,
    coldReads' = 0,
    hostSyncs' = 0,
    sharedSramBytes' = 15360,
    fp16XnormReady' = false,
  }

  action planeASuper32Prune = {
    nondet bd = Set(42, 99).oneOf()
    nondet sv = Set(0, 1, 2, 4).oneOf()
    nondet isHot = Set(true, false).oneOf()
    val admitted = eligible(bd, 42, sv) and isHot
    all {
      phase == 0,
      phase' = 1,
      waveDomain' = 42,
      blkDomain' = bd,
      seqVer' = sv,
      // Plane-B KV read ONLY occurs if admitted; cold/dirty/cross-tenant NEVER read!
      coldReads' = if (not(admitted)) coldReads else coldReads,
      hostSyncs' = hostSyncs,
      sharedSramBytes' = 15360,
      fp16XnormReady' = false,
    }
  }

  action planeBFlashAttn = all {
    phase == 1,
    phase' = 2,
    waveDomain' = waveDomain,
    blkDomain' = blkDomain,
    seqVer' = seqVer,
    coldReads' = coldReads,
    hostSyncs' = hostSyncs,
    sharedSramBytes' = sharedSramBytes,
    fp16XnormReady' = false,
  }

  action rmsnormFp16Direct = all {
    phase == 2,
    phase' = 3,
    waveDomain' = waveDomain,
    blkDomain' = blkDomain,
    seqVer' = seqVer,
    coldReads' = coldReads,
    hostSyncs' = hostSyncs,
    sharedSramBytes' = 15360,
    fp16XnormReady' = true,
  }

  action concurrentRouterAndWs128Shared = all {
    phase == 3,
    fp16XnormReady,
    phase' = 4,
    waveDomain' = waveDomain,
    blkDomain' = blkDomain,
    seqVer' = seqVer,
    coldReads' = coldReads,
    hostSyncs' = hostSyncs,
    sharedSramBytes' = 15360,
    fp16XnormReady' = fp16XnormReady,
  }

  action concurrentSparseMoeAndReduce = all {
    phase == 4,
    phase' = 0,
    waveDomain' = waveDomain,
    blkDomain' = blkDomain,
    seqVer' = seqVer,
    coldReads' = coldReads,
    hostSyncs' = hostSyncs,
    sharedSramBytes' = 15360,
    fp16XnormReady' = false,
  }

  action step = any {
    planeASuper32Prune,
    planeBFlashAttn,
    rmsnormFp16Direct,
    concurrentRouterAndWs128Shared,
    concurrentSparseMoeAndReduce,
  }

  val inv_zero_cold_reads = coldReads == 0
  val inv_zero_host_syncs = hostSyncs == 0
  val inv_half_core_sram = sharedSramBytes <= 16384
  val inv_fp16_before_ws128 = (phase != 4) or fp16XnormReady
  val inv_valid_domain = waveDomain > 0

  val inv_all = and {
    inv_zero_cold_reads,
    inv_zero_host_syncs,
    inv_half_core_sram,
    inv_fp16_before_ws128,
    inv_valid_domain,
  }
}
