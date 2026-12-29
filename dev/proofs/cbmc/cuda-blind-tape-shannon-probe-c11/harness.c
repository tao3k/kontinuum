/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `csrc/backends/cuda/` Zero-Graph Blind NVIDIA CUDA Driver + NVRTC `256B`
 *      Dispatch-Tape Actuator (`REQ-EDVM-59`: dynamic `cuda_resolve_target_arch`
 *      intersection over `nvrtcGetSupportedArchs` with zero hardcoded SM list,
 *      64-byte `0x7FFFFFFFu` `"KCUD"` silicon register readback bounds safety,
 *      and `256B` `kont_gpu_dispatch_t` `ptr_param_mask` device-pointer vs
 *      immediate-struct parameter marshaling & immediate byte-range bounds),
 *   2. `runtime/inference-engine/cuda-silicon-probe.ss` Zero-Hardcoding Dynamic
 *      Physical Silicon Register Shannon Channel Derivation (`REQ-EDVM-60`:
 *      fail-closed magic/register validation, exact opt-in shared-memory budget,
 *      positive dual-edge memory bandwidth, and 2-bank Ping-Pong zero-HBM law).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

#define KONT_CUDA_CAPS_SENTINEL 0x7FFFFFFFu
#define KONT_CUDA_CAPS_MAGIC    0x4B435544u
#define KONT_GPU_DISP_IMM_BYTES 128u
#define KONT_MAX_SLOTS          16u

typedef struct {
  uint32_t magic;
  uint32_t cc_major;
  uint32_t cc_minor;
  uint32_t sm_count;
  uint32_t max_smem_per_block_optin;
  uint32_t max_smem_per_sm;
  uint32_t l2_cache_bytes;
  uint32_t warp_size;
  uint32_t vram_mib;
  uint32_t mem_bus_width_bits;
  uint32_t mem_clock_khz;
  uint32_t sm_clock_khz;
  uint32_t driver_version;
  uint32_t nvrtc_compiles;
  uint32_t ptx_cache_hits;
  uint32_t tape_submits;
} kont_cuda_hw_caps_t;

static uint32_t resolve_nvrtc_arch(uint32_t cc_major, uint32_t cc_minor,
                                   const uint32_t supported[4]) {
  uint32_t hw_arch = cc_major * 10u + cc_minor;
#ifdef MUTANT_1
  /* Adversarial: pick unsupported future arch strictly above physical silicon */
  (void)supported;
  return hw_arch + 10u;
#else
  uint32_t best = 0u;
  for (uint32_t i = 0u; i < 4u; ++i) {
    uint32_t a = supported[i];
    if (a <= hw_arch && a > best) best = a;
  }
  return (best > 0u) ? best : supported[0];
#endif
}

static int read_caps_sentinel(const kont_cuda_hw_caps_t *hw, uint32_t buf_id,
                              uint32_t off, uint8_t *dst, uint32_t nb) {
  if (buf_id != KONT_CUDA_CAPS_SENTINEL || !dst) return -1;
#ifdef MUTANT_2
  /* Adversarial: omit 64-byte sentinel readback bounds check */
#else
  if (off > (uint32_t)sizeof(kont_cuda_hw_caps_t) ||
      nb > (uint32_t)sizeof(kont_cuda_hw_caps_t) - off) {
    return -2;
  }
#endif
  const uint8_t *src = (const uint8_t *)hw;
  for (uint32_t i = 0u; i < 4u; ++i) {
    if (i < nb) dst[i] = src[off + i];
  }
  return 0;
}

typedef struct {
  uint32_t sram_budget_bytes;
  uint32_t tile_row_granularity;
  uint32_t peak_bw_gbps;
  uint32_t channel_cost_per_byte;
  uint32_t matrix_wakeup_overhead;
} DerivedShannonProto;

static int derive_shannon_proto(const kont_cuda_hw_caps_t *c, DerivedShannonProto *out) {
#ifdef MUTANT_3
  /* Adversarial: bypass "KCUD" magic and non-zero SM/warp validation */
#else
  if (c->magic != KONT_CUDA_CAPS_MAGIC) return 0;
  if (c->cc_major < 7u || c->sm_count == 0u || c->warp_size < 2u) return 0;
  if (c->max_smem_per_block_optin == 0u && c->max_smem_per_sm == 0u) return 0;
#endif
#ifdef MUTANT_4
  /* Adversarial: hardcode Hopper 233472B SRAM budget ignoring physical silicon registers */
  out->sram_budget_bytes = 233472u;
#else
  out->sram_budget_bytes = (c->max_smem_per_block_optin > 0u)
      ? c->max_smem_per_block_optin : c->max_smem_per_sm;
#endif
  out->tile_row_granularity = (c->warp_size / 2u) > 0u ? (c->warp_size / 2u) : 1u;
  uint64_t bw = ((uint64_t)2u * (uint64_t)c->mem_bus_width_bits * (uint64_t)c->mem_clock_khz) / 8000000ULL;
  out->peak_bw_gbps = (bw > 0ULL) ? (uint32_t)bw : 1u;
  uint32_t sm_mhz = (c->sm_clock_khz >= 1000u) ? (c->sm_clock_khz / 1000u) : 1u;
  uint32_t ridge = (uint32_t)(((uint64_t)c->sm_count * (uint64_t)sm_mhz) / (uint64_t)out->peak_bw_gbps);
  if (ridge == 0u) ridge = 1u;
  out->channel_cost_per_byte = (ridge + 63u) / 64u;
  if (out->channel_cost_per_byte == 0u) out->channel_cost_per_byte = 1u;
  uint32_t wake = c->sm_count * 2u;
  out->matrix_wakeup_overhead = (wake >= c->warp_size) ? wake : c->warp_size;
  return 1;
}

static int validate_tape_imm_marshal(uint32_t ptr_mask, uint32_t sidx,
                                     uint32_t imm_off, uint32_t imm_len,
                                     int *used_device_ptr) {
#ifdef MUTANT_5
  /* Adversarial: allow out-of-bounds immediate slice beyond 128B tape imm_data */
  (void)imm_off;
#else
  if (sidx >= KONT_MAX_SLOTS || imm_len == 0u ||
      imm_off > KONT_GPU_DISP_IMM_BYTES ||
      imm_len > KONT_GPU_DISP_IMM_BYTES - imm_off) {
    return 0;
  }
#endif
  *used_device_ptr = ((ptr_mask & (1u << sidx)) != 0u) ? 1 : 0;
  return 1;
}

int main(void) {
  const uint32_t nvrtc_archs[4] = { 75u, 80u, 86u, 89u };
  uint32_t maj = 7u + (nondet_uint() % 3u);
  uint32_t min = nondet_uint() % 10u;
  uint32_t arch = resolve_nvrtc_arch(maj, min, nvrtc_archs);
  uint32_t hw_arch = maj * 10u + min;
  if (hw_arch >= 75u) {
    assert(arch <= hw_arch);
    assert(arch >= 75u);
  }

  kont_cuda_hw_caps_t l4 = {
    KONT_CUDA_CAPS_MAGIC, 8u, 9u, 58u, 101376u, 102400u, 50331648u,
    32u, 23034u, 192u, 6251000u, 2040000u, 12090u, 4u, 4u, 32u
  };
  uint8_t probe_dst[4] = {0u, 0u, 0u, 0u};
  assert(read_caps_sentinel(&l4, KONT_CUDA_CAPS_SENTINEL, 0u, probe_dst, 4u) == 0);
  /* Out-of-bounds sentinel read past 64 bytes MUST fail closed */
  assert(read_caps_sentinel(&l4, KONT_CUDA_CAPS_SENTINEL, 62u, probe_dst, 4u) == -2);

  DerivedShannonProto sp;
  assert(derive_shannon_proto(&l4, &sp) == 1);
  assert(sp.sram_budget_bytes == l4.max_smem_per_block_optin);
  assert(sp.tile_row_granularity == 16u);
  assert(sp.peak_bw_gbps == 300u);
  assert(sp.channel_cost_per_byte >= 1u);
  assert(sp.matrix_wakeup_overhead == 116u);

  /* Bad magic MUST fail closed */
  kont_cuda_hw_caps_t bad = l4;
  bad.magic = 0xDEADBEEFu;
  assert(derive_shannon_proto(&bad, &sp) == 0);

  /* Out-of-bounds immediate slice in 256B dispatch record MUST fail closed */
  int used_dptr = 0;
  assert(validate_tape_imm_marshal(0x0Fu, 3u, 0u, 16u, &used_dptr) == 1);
  assert(used_dptr == 1);
  assert(validate_tape_imm_marshal(0x07u, 3u, 0u, 16u, &used_dptr) == 1);
  assert(used_dptr == 0);
  assert(validate_tape_imm_marshal(0x0Fu, 3u, 120u, 16u, &used_dptr) == 0);
  return 0;
}
