/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AUTO-GENERATED via S-expr C-AST (`dev/codegen/idwr-scheme-abi-gen.ss`) — DO NOT HAND-EDIT.
 * Single-source REQ-IDWR-102..105 Zero-String Pure-Numeric Scheme<->C ABI & `_Static_assert` proofs.
 */

#ifndef KONT_IDWR_SCHEME_ABI_GEN_H
#define KONT_IDWR_SCHEME_ABI_GEN_H

/* Pure-numeric Scheme->C ABI slot indices, wire strides, and taxonomy enum IDs. */
#define KONT_IDWR_OJ_SLOT_Q_PROJ_W 0u /* question_projection.weight [512, 2560] */
#define KONT_IDWR_OJ_SLOT_Q_PROJ_B 1u /* question_projection.bias [512] */
#define KONT_IDWR_OJ_SLOT_O_PROJ_W 2u /* option_projection.weight [512, 2560] */
#define KONT_IDWR_OJ_SLOT_O_PROJ_B 3u /* option_projection.bias [512] */
#define KONT_IDWR_OJ_SLOT_Q_COMPAT_W 4u /* question_compatibility.weight [512, 512] */
#define KONT_IDWR_OJ_SLOT_O_COMPAT_W 5u /* option_compatibility.weight [512, 512] */
#define KONT_IDWR_OJ_BASE_TENSORS 6u /* Fixed global projection/compat tensors before set blocks */
#define KONT_IDWR_OJ_BLOCK_TENSORS 12u /* Tensors per OpenJev set-interactor transformer block */
#define KONT_IDWR_OJ_TENSOR_COUNT 30u /* Total OpenJev-4B decision_head tensors (6 + 2 * 12) */
#define KONT_IDWR_OJ_SPAN_WORDS 2u /* u64 words per tensor span: (byte_off, byte_len) */
#define KONT_IDWR_GGUF_STRATUM_SPINE 0u /* Always-resident or dense spine tensor stratum */
#define KONT_IDWR_GGUF_STRATUM_EXPERT 1u /* Sparse routed MoE expert tensor stratum */
#define KONT_IDWR_GGUF_STRATUM_PLE 2u /* Cold per-layer token embedding (PLE) stratum */
#define KONT_IDWR_GGUF_ROLE_OTHER 0u /* Non-expert or general dense tensor role */
#define KONT_IDWR_GGUF_ROLE_GATE 1u /* Routed MoE gate projection tensor */
#define KONT_IDWR_GGUF_ROLE_UP 2u /* Routed MoE up projection tensor */
#define KONT_IDWR_GGUF_ROLE_DOWN 3u /* Routed MoE down projection tensor */
#define KONT_IDWR_GGUF_ROLE_GATE_UP 4u /* Fused routed MoE gate+up projection tensor */
#define KONT_IDWR_GGUF_ROW_U64_WORDS 6u /* Packed u64 words per GGUF tensor row in Scheme->C ABI */
#define KONT_IDWR_ZDR_TLOC_U64_WORDS 4u /* u64 words per tensor loc: (off, len, d0|d1<<32, dt|pres<<32) */
#define KONT_IDWR_ZDR_LAYER_U64_WORDS 17u /* u64 words per layer: 4 tlocs (16) + layer_dense_bytes (1) */
#define KONT_IDWR_ZCH_PAIR_U64_WORDS 10u /* u64 words: embd(off,d0,d1,dt,pres) + head(off,d0,d1,dt,pres) */
#define KONT_IDWR_SB_META_U64_WORDS 10u /* u64 words: router(off,d0,d1,dt,0) + exp(off,d0,d1,d2,dt) */
#define KONT_IDWR_QWEN4_WIRE_U32_WORDS 25u /* Pure u32 config fields validated from Scheme Record Contract */
#define KONT_IDWR_SCHEME_ABI_VERSION 1u /* REQ-IDWR-102 zero-string Scheme->C numeric ABI version */
#define KONT_IDWR_PREPLAN_MAX_SPINE 4u /* Max Tier-0 persistent spine slots per layer in pre-plan */
#define KONT_IDWR_PREPLAN_MAX_COLD 16u /* Max Tier-1 cold expert IDs per layer in pre-plan (<= 48 strata) */
#define KONT_IDWR_PREPLAN_HDR_WORDS 3u /* Header u32 words per layer: (k_disp, n_spine, n_cold) */
#define KONT_IDWR_PREPLAN_LAYER_WORDS 23u /* Total u32 words per layer: 3 hdr + 4 spine slots + 16 cold eids */
#define KONT_IDWR_PREPLAN_RANGE_CFG_WORDS 9u /* u32 cfg words: (active_tok, k_max, start_l, end_l, min_exit, allow_exit, init_act, in_par, rel_cold) */
#define KONT_IDWR_PREPLAN_ABI_VERSION 2u /* REQ-IDWR-103..106 Scheme-planned MoE wavefront ABI version */
#define KONT_IDWR_EPISTEMIC_HANDLE_WORDS 8u /* Unboxed u64 words in 64-byte Actor EpistemicHandle capability descriptor */
#define KONT_IDWR_EPISTEMIC_HANDLE_BYTES 64u /* Exact byte size of cache-line-aligned Actor EpistemicHandle */
#define KONT_IDWR_EXPERT_SKETCH_WORDS 4u /* u64 words in 256-bit per-Actor Expert Affinity Sketch (32 bytes) */
#define KONT_IDWR_EXPERT_SKETCH_BITS 256u /* Total expert bits tracked in inline Actor Expert Affinity Sketch */
#define KONT_IDWR_GDN_BASE_MIB 15u /* Shared read-only 30-layer Q8_0 GDN base footprint (MiB, commit=0) */
#define KONT_IDWR_SLC_BUDGET_MIB 24u /* Apple Silicon M2 Pro on-chip SLC capacity budget (MiB) */
#define KONT_IDWR_GDN_WY_MAX_RANK 16u /* Max low-rank Chunked-WY delta-log depth before atomic trunk commit */
#define KONT_IDWR_PLAS_ABI_VERSION 1u /* REQ-IDWR-105 PLAS Actor-Native Epistemic-Merkle-Affinity ABI version */
#define KONT_IDWR_PLAS_LIVE_METAL_ABI_VERSION 1u /* REQ-IDWR-106 PLAS Actor-Native live Metal 3 AMX serving ABI version */
#define KONT_IDWR_OS_SPAN_OP_PREFETCH 0u /* Atomic OS sidecar op: F_RDADVISE + MADV_WILLNEED + prime touch */
#define KONT_IDWR_OS_SPAN_OP_MINCORE 1u /* Atomic OS sidecar op: XNU/POSIX mincore() resident page count */
#define KONT_IDWR_OS_SPAN_OP_TOUCH 2u /* Atomic OS sidecar op: foreground page-stride demand touch */
#define KONT_IDWR_OS_SPAN_OP_EVICT 3u /* Atomic OS sidecar op: proactive MADV_FREE + MADV_DONTNEED eviction */
#define KONT_IDWR_OS_SPAN_OP_UNMAP 4u /* Atomic OS sidecar op: munmap span cleanly */
#define KONT_IDWR_OS_SPAN_OUT_U64_WORDS 7u /* u64 output words from atomic kont_idwr_os_span_mmap */
#define KONT_IDWR_PLAS_WAVE3_DECODE_ABI_VERSION 1u /* REQ-IDWR-107 Scheme-foundation Wave-3 excision & E2E decode ABI version */
#define KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM 1u /* macOS Mach task_info/host_statistics64/sysctl & POSIX signals/flock */
#define KONT_IDWR_SIDECAR_DOMAIN_POSIX_ZEROCOPY_IO 2u /* POSIX mmap/F_RDADVISE/madvise/mincore/munmap/off-heap slab */
#define KONT_IDWR_SIDECAR_DOMAIN_METAL_OBJC_GPU 3u /* macOS Objective-C Metal 3 AMX MTLDevice/bytesNoCopy/1-CB dispatch */
#define KONT_IDWR_SIDECAR_DOMAIN_ARM64_SIMD_NEON 4u /* ARM64 NEON SIMD quantized LM-Head/router/bitplane/SVD kernels */
#define KONT_IDWR_CAP_OP_DARWIN_VM_PROBE 1u /* Query Darwin Mach/sysctl VM headroom & memorystatus pressure */
#define KONT_IDWR_CAP_OP_PHYS_FOOTPRINT_KB 2u /* Query Darwin Mach task_info TASK_VM_INFO phys_footprint (KiB) */
#define KONT_IDWR_CAP_OP_PAGE_SIZE 3u /* Query OS virtual memory page size in bytes */
#define KONT_IDWR_CAP_OP_METAL_ALLOC_BYTES 4u /* Query Objective-C MTLDevice currentAllocatedSize in bytes */
#define KONT_IDWR_CAP_OP_PACK_LOCK_RELEASE 5u /* POSIX flock(LOCK_UN) + close(fd) on packstore lock fd */
#define KONT_IDWR_CAP_OP_SIGNAL_INSTALL_STOP 6u /* Install POSIX SIGTERM/SIGINT graceful-stop handlers */
#define KONT_IDWR_CAP_OP_SIGNAL_STOP_REQUESTED 7u /* Read atomic POSIX stop-signal flag */
#define KONT_IDWR_CAP_OP_SIGNAL_RESET 8u /* Clear atomic POSIX stop-signal flag */
#define KONT_IDWR_CAP_OP_SIGNAL_RAISE_SELF 9u /* Send POSIX signal arg0 to current process via kill(getpid(), arg0) */
#define KONT_IDWR_CAP_OP_SIGNAL_INSTALL_RELOAD 10u /* Install POSIX SIGHUP live-reload handler */
#define KONT_IDWR_CAP_OP_SIGNAL_RELOAD_CONSUME 11u /* Atomically read and clear POSIX SIGHUP reload flag */
#define KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS 8u /* Fixed u64 output vector width for kont_idwr_sidecar_cap_query */
#define KONT_IDWR_SIDECAR_CAP_ABI_VERSION 1u /* REQ-IDWR-108 capability-oriented native sidecar ABI version */
#define KONT_IDWR_FFI_CONVERGENCE_ABI_VERSION 1u /* REQ-IDWR-109 zero-admitted-FFI pure-Scheme convergence ABI version */
#define KONT_IDWR_EMMU_DEFFI_ABI_VERSION 1u /* REQ-IDWR-110 complete EMMU/ref/legacy FFI eradication ABI version */
#define KONT_IDWR_MAX_HARDWARE_ONLY_FFI_TOTAL 60u /* Strict ceiling on hardware-only 4-domain native sidecar FFI bindings */
#define KONT_IDWR_ZERO_C_GGUF_PARSER_ABI_VERSION 1u /* REQ-IDWR-111 zero-C-GGUF-parser & pure-Scheme Jacobi/Gate ABI version */
#define KONT_IDWR_MAX_WAVE6_FFI_TOTAL 56u /* Strict Wave-6 ceiling on hardware-only native sidecar FFI bindings */
#define KONT_IDWR_SCHEME_BPE_ABI_VERSION 1u /* REQ-IDWR-112 Wave-7 pure-Scheme Gerbil-stdlib GGUF BPE tokenizer ABI version */
#define KONT_IDWR_MAX_WAVE7_FFI_TOTAL 50u /* Strict Wave-7 sub-50 ceiling on hardware-only 4-domain native sidecar FFI bindings */
#define KONT_IDWR_COMPONENT_SHELL_ABI_VERSION 1u /* REQ-IDWR-113 Wave-8 component C shell excision ABI version */
#define KONT_IDWR_MAX_WAVE8_FFI_TOTAL 42u /* Strict Wave-8 ceiling on 4-domain hardware-only native sidecar FFI bindings */
#define KONT_IDWR_STATELESS_NEON_ABI_VERSION 1u /* REQ-IDWR-114 Wave-9 pure-system 18-primitive native sidecar ABI version */
#define KONT_IDWR_MAX_WAVE9_FFI_TOTAL 18u /* Strict Wave-9 ceiling on pure-system & hardware 4-domain sidecar FFI bindings */
#define KONT_IDWR_MAX_WAVE9_OPAQUE_PTRS 3u /* Strict Wave-9 ceiling on opaque OS/Metal C ptr-types (0 in Domain 4) */
#define KONT_IDWR_PLAS_STREAM_DECODE_ABI_VERSION 1u /* REQ-IDWR-115 Wave-10 multi-step self-speculative streaming PLAS decode ABI version */
#define KONT_IDWR_MAX_WAVE10_FFI_TOTAL 18u /* Strict Wave-10 zero-growth ceiling on 4-domain hardware sidecar FFI bindings */
#define KONT_IDWR_WAVE10_NEW_FFI_MAX 0u /* Zero new C FFI bindings permitted for Wave-10 streaming decode */
#define KONT_IDWR_WAVE10_MIN_STREAM_STEPS 8u /* Minimum multi-step autoregressive decode horizon for Wave-10 verification */
#define KONT_IDWR_POLICY_EVOLUTION_ABI_VERSION 1u /* REQ-IDWR-116 Wave-11 live-evolution autonomous policy optimizer ABI version */
#define KONT_IDWR_MAX_WAVE11_FFI_TOTAL 18u /* Strict Wave-11 zero-growth ceiling on 4-domain hardware sidecar FFI bindings */
#define KONT_IDWR_WAVE11_NEW_FFI_MAX 0u /* Zero new C FFI bindings permitted for Wave-11 live-evolution optimizer */
#define KONT_IDWR_WAVE11_MIN_GENERATIONS 2u /* Minimum multi-generation POO prototype evolution depth for Wave-11 */
#define KONT_IDWR_LINEAGE_AUTOEVOLVE_ABI_VERSION 1u /* REQ-IDWR-117 Wave-12 top-level Runtime.evolution lineage registry and online auto-evolution ABI version */
#define KONT_IDWR_MAX_WAVE12_FFI_TOTAL 18u /* Strict Wave-12 zero-growth ceiling on 4-domain hardware sidecar FFI bindings */
#define KONT_IDWR_WAVE12_NEW_FFI_MAX 0u /* Zero new C FFI bindings permitted for Wave-12 persistent lineage and online auto-evolution */
#define KONT_IDWR_WAVE12_MIN_DOMAINS 3u /* Minimum independent POO Evolvable domains proven over top-level Runtime.evolution */
#define KONT_IDWR_FEDERATED_LINEAGE_ABI_VERSION 1u /* REQ-IDWR-118 Wave-13 top-level Runtime.evolution federated multi-peer lineage gossip ABI version */
#define KONT_IDWR_MAX_WAVE13_FFI_TOTAL 18u /* Strict Wave-13 zero-growth ceiling on 4-domain hardware sidecar FFI bindings */
#define KONT_IDWR_WAVE13_NEW_FFI_MAX 0u /* Zero new C FFI bindings permitted for Wave-13 federated lineage gossip and 3-stage import gate */
#define KONT_IDWR_WAVE13_MIN_DOMAINS 4u /* Minimum independent POO Evolvable domains proven over top-level Runtime.evolution */
#define KONT_IDWR_ENSEMBLE_FEDERATION_ABI_VERSION 1u /* REQ-IDWR-119 Wave-14 top-level Runtime.evolution Ensemble overlay sub-cluster federation and defederation ABI version */
#define KONT_IDWR_MAX_WAVE14_FFI_TOTAL 18u /* Strict Wave-14 zero-growth ceiling on 4-domain hardware sidecar FFI bindings */
#define KONT_IDWR_WAVE14_NEW_FFI_MAX 0u /* Zero new C FFI bindings permitted for Wave-14 Ensemble network overlay and dynamic federation */
#define KONT_IDWR_WAVE14_MIN_DOMAINS 5u /* Minimum independent POO Evolvable domains proven over top-level Runtime.evolution */

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert((KONT_IDWR_OJ_TENSOR_COUNT == KONT_IDWR_OJ_BASE_TENSORS + 2u * KONT_IDWR_OJ_BLOCK_TENSORS), "OpenJev tensor count must equal 6 base + 2 * 12 block tensors");
_Static_assert((KONT_IDWR_ZDR_LAYER_U64_WORDS == 4u * KONT_IDWR_ZDR_TLOC_U64_WORDS + 1u), "Dense router layer wire stride must equal 4 tensor locs + 1 dense_bytes word");
_Static_assert((KONT_IDWR_GGUF_ROW_U64_WORDS == 6u), "GGUF sparse-pager wire row must remain exactly 6 u64 words (48 bytes)");
_Static_assert((KONT_IDWR_ZCH_PAIR_U64_WORDS == 10u), "Zero-copy embd+head pair wire must remain exactly 10 u64 words");
_Static_assert((KONT_IDWR_SB_META_U64_WORDS == 10u), "Spectral basis pair wire must remain exactly 10 u64 words");
_Static_assert((KONT_IDWR_QWEN4_WIRE_U32_WORDS == 25u), "Qwen4 config wire vector must remain exactly 25 u32 words");
_Static_assert((KONT_IDWR_PREPLAN_LAYER_WORDS == KONT_IDWR_PREPLAN_HDR_WORDS + (KONT_IDWR_PREPLAN_MAX_SPINE + KONT_IDWR_PREPLAN_MAX_COLD)), "Pre-planned MoE layer metadata stride must equal 3 header + 4 spine + 6 cold u32 words");
_Static_assert((KONT_IDWR_PREPLAN_RANGE_CFG_WORDS == 9u), "Pre-planned MoE range actuator cfg vector must remain exactly 9 u32 words");
_Static_assert((KONT_IDWR_EPISTEMIC_HANDLE_BYTES == KONT_IDWR_EPISTEMIC_HANDLE_WORDS * 8u), "EpistemicHandle must remain exactly 64 bytes (8 x u64 cache-line aligned)");
_Static_assert((KONT_IDWR_EXPERT_SKETCH_BITS == KONT_IDWR_EXPERT_SKETCH_WORDS * 64u), "Expert Affinity Sketch must remain exactly 256 bits (4 x u64)");
_Static_assert((KONT_IDWR_GDN_BASE_MIB<KONT_IDWR_SLC_BUDGET_MIB), "Shared read-only GDN base (15 MiB) must fit strictly inside Apple Silicon 24 MiB SLC");
_Static_assert((KONT_IDWR_OS_SPAN_OUT_U64_WORDS == 7u), "Atomic OS span mmap output descriptor must remain exactly 7 u64 words");
_Static_assert((KONT_IDWR_OS_SPAN_OP_UNMAP == 4u), "Atomic OS span sidecar opcode table must remain 0..4");
_Static_assert((KONT_IDWR_SIDECAR_DOMAIN_ARM64_SIMD_NEON == 4u), "Native sidecar capability domains must remain strictly bounded to 4 OS/HW domains");
_Static_assert((KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS == 8u), "Generic native sidecar capability query output must remain exactly 8 u64 words");
_Static_assert((KONT_IDWR_CAP_OP_SIGNAL_RELOAD_CONSUME == 11u), "Capability sidecar query opcode table must cover ops 1..11 cleanly");
_Static_assert((KONT_IDWR_EMMU_DEFFI_ABI_VERSION == 1u), "REQ-IDWR-110 complete EMMU FFI eradication ABI version must equal 1");
_Static_assert((KONT_IDWR_MAX_HARDWARE_ONLY_FFI_TOTAL <= 60u), "Hardware-only native sidecar FFI ceiling must stay <= 60 bindings");
_Static_assert((KONT_IDWR_ZERO_C_GGUF_PARSER_ABI_VERSION == 1u), "REQ-IDWR-111 zero-C-GGUF-parser ABI version must equal 1");
_Static_assert((KONT_IDWR_MAX_WAVE6_FFI_TOTAL <= 56u), "Wave-6 hardware-only native sidecar FFI ceiling must stay <= 56 bindings");
_Static_assert((KONT_IDWR_SCHEME_BPE_ABI_VERSION == 1u), "REQ-IDWR-112 pure-Scheme Gerbil-stdlib GGUF BPE tokenizer ABI version must equal 1");
_Static_assert((KONT_IDWR_MAX_WAVE7_FFI_TOTAL <= 50u), "Wave-7 hardware-only native sidecar FFI ceiling must stay strictly <= 50 bindings");
_Static_assert((KONT_IDWR_COMPONENT_SHELL_ABI_VERSION == 1u), "REQ-IDWR-113 Wave-8 component C shell excision ABI version must equal 1");
_Static_assert((KONT_IDWR_MAX_WAVE8_FFI_TOTAL <= 42u), "Wave-8 hardware-only native sidecar FFI ceiling must stay strictly <= 42 bindings");
_Static_assert((KONT_IDWR_STATELESS_NEON_ABI_VERSION == 1u), "REQ-IDWR-114 Wave-9 stateless Domain-4 ARM64 NEON sidecar ABI version must equal 1");
_Static_assert((KONT_IDWR_MAX_WAVE9_FFI_TOTAL <= 18u), "Wave-9 pure-system & hardware native sidecar FFI ceiling must stay strictly <= 18 bindings");
_Static_assert((KONT_IDWR_MAX_WAVE9_OPAQUE_PTRS <= 3u), "Wave-9 opaque OS/Metal C ptr-types must stay strictly <= 3 (zero in Domain 4)");
#endif

#endif /* KONT_IDWR_SCHEME_ABI_GEN_H */
