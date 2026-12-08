#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme S-Expr -> C11 AST Zero-String ABI Header Emitter
;;; (`dev/codegen/idwr-scheme-abi-gen.ss`, `REQ-IDWR-102`).
;;;
;;; Uses `:tao3k/kontinuum/compiler/abi/c-ast` (`c-header->c-tree` + `render-c-ast`)
;;; so ALL pure-numeric Scheme<->C wire layouts (OpenJev-4B 30-tensor slot indices,
;;; GGUF sparse-pager / dense-router / embd-head tensor wire strides, Qwen4 config
;;; wire layout, and compile-time `_Static_assert` guards) are synthesized from ONE
;;; canonical Scheme table with ZERO hand-written C ABI drift.
;;;
;;; Usage:
;;;   gxi dev/codegen/idwr-scheme-abi-gen.ss --write
;;;   gxi dev/codegen/idwr-scheme-abi-gen.ss --check

(import "../../compiler/abi/c-ast.ss")

(export +idwr-scheme-abi-constants+
        idwr-scheme-abi-c-ast
        main)

;; Canonical pure-numeric ABI constants shared identically by Scheme & C11.
;; Format: `(c-macro value comment)`
(def +idwr-scheme-abi-constants+
  '(;; 1. OpenJev-4B 30-tensor safetensors zero-string slot table (Wave 1.1)
    ("KONT_IDWR_OJ_SLOT_Q_PROJ_W"      0  "question_projection.weight [512, 2560]")
    ("KONT_IDWR_OJ_SLOT_Q_PROJ_B"      1  "question_projection.bias [512]")
    ("KONT_IDWR_OJ_SLOT_O_PROJ_W"      2  "option_projection.weight [512, 2560]")
    ("KONT_IDWR_OJ_SLOT_O_PROJ_B"      3  "option_projection.bias [512]")
    ("KONT_IDWR_OJ_SLOT_Q_COMPAT_W"    4  "question_compatibility.weight [512, 512]")
    ("KONT_IDWR_OJ_SLOT_O_COMPAT_W"    5  "option_compatibility.weight [512, 512]")
    ("KONT_IDWR_OJ_BASE_TENSORS"       6  "Fixed global projection/compat tensors before set blocks")
    ("KONT_IDWR_OJ_BLOCK_TENSORS"     12  "Tensors per OpenJev set-interactor transformer block")
    ("KONT_IDWR_OJ_TENSOR_COUNT"      30  "Total OpenJev-4B decision_head tensors (6 + 2 * 12)")
    ("KONT_IDWR_OJ_SPAN_WORDS"         2  "u64 words per tensor span: (byte_off, byte_len)")

    ;; 2. GGUF Sparse Pager flat u64 tensor wire row (Wave 1.2)
    ("KONT_IDWR_GGUF_STRATUM_SPINE"    0  "Always-resident or dense spine tensor stratum")
    ("KONT_IDWR_GGUF_STRATUM_EXPERT"   1  "Sparse routed MoE expert tensor stratum")
    ("KONT_IDWR_GGUF_STRATUM_PLE"      2  "Cold per-layer token embedding (PLE) stratum")
    ("KONT_IDWR_GGUF_ROLE_OTHER"       0  "Non-expert or general dense tensor role")
    ("KONT_IDWR_GGUF_ROLE_GATE"        1  "Routed MoE gate projection tensor")
    ("KONT_IDWR_GGUF_ROLE_UP"          2  "Routed MoE up projection tensor")
    ("KONT_IDWR_GGUF_ROLE_DOWN"        3  "Routed MoE down projection tensor")
    ("KONT_IDWR_GGUF_ROLE_GATE_UP"     4  "Fused routed MoE gate+up projection tensor")
    ("KONT_IDWR_GGUF_ROW_U64_WORDS"    6  "Packed u64 words per GGUF tensor row in Scheme->C ABI")

    ;; 3. Zero-Copy Dense Router per-layer wire layout (Wave 1.2)
    ("KONT_IDWR_ZDR_TLOC_U64_WORDS"    4  "u64 words per tensor loc: (off, len, d0|d1<<32, dt|pres<<32)")
    ("KONT_IDWR_ZDR_LAYER_U64_WORDS"  17  "u64 words per layer: 4 tlocs (16) + layer_dense_bytes (1)")

    ;; 4. Zero-Copy Embd + LM-Head pair wire layout (Wave 1.2)
    ("KONT_IDWR_ZCH_PAIR_U64_WORDS"   10  "u64 words: embd(off,d0,d1,dt,pres) + head(off,d0,d1,dt,pres)")

    ;; 5. Spectral Basis pair wire layout (Wave 1.2)
    ("KONT_IDWR_SB_META_U64_WORDS"    10  "u64 words: router(off,d0,d1,dt,0) + exp(off,d0,d1,d2,dt)")

    ;; 6. Qwen4 config.json Scheme->C pure-numeric wire layout (Wave 2)
    ("KONT_IDWR_QWEN4_WIRE_U32_WORDS"   25  "Pure u32 config fields validated from Scheme Record Contract")
    ("KONT_IDWR_SCHEME_ABI_VERSION"      1  "REQ-IDWR-102 zero-string Scheme->C numeric ABI version")

    ;; 7. Pre-Planned Scheme->C MoE Wavefront ABI layout (REQ-IDWR-103..106)
    ("KONT_IDWR_PREPLAN_MAX_SPINE"       4  "Max Tier-0 persistent spine slots per layer in pre-plan")
    ("KONT_IDWR_PREPLAN_MAX_COLD"       16  "Max Tier-1 cold expert IDs per layer in pre-plan (<= 48 strata)")
    ("KONT_IDWR_PREPLAN_HDR_WORDS"       3  "Header u32 words per layer: (k_disp, n_spine, n_cold)")
    ("KONT_IDWR_PREPLAN_LAYER_WORDS"    23  "Total u32 words per layer: 3 hdr + 4 spine slots + 16 cold eids")
    ("KONT_IDWR_PREPLAN_RANGE_CFG_WORDS" 9  "u32 cfg words: (active_tok, k_max, start_l, end_l, min_exit, allow_exit, init_act, in_par, rel_cold)")
    ("KONT_IDWR_PREPLAN_ABI_VERSION"     2  "REQ-IDWR-103..106 Scheme-planned MoE wavefront ABI version")

    ;; 8. PLAS Actor-Native EpistemicHandle + SLC GDN WY Delta-Log + 256-bit Expert Sketch (REQ-IDWR-105)
    ("KONT_IDWR_EPISTEMIC_HANDLE_WORDS"  8  "Unboxed u64 words in 64-byte Actor EpistemicHandle capability descriptor")
    ("KONT_IDWR_EPISTEMIC_HANDLE_BYTES" 64  "Exact byte size of cache-line-aligned Actor EpistemicHandle")
    ("KONT_IDWR_EXPERT_SKETCH_WORDS"     4  "u64 words in 256-bit per-Actor Expert Affinity Sketch (32 bytes)")
    ("KONT_IDWR_EXPERT_SKETCH_BITS"    256  "Total expert bits tracked in inline Actor Expert Affinity Sketch")
    ("KONT_IDWR_GDN_BASE_MIB"           15  "Shared read-only 30-layer Q8_0 GDN base footprint (MiB, commit=0)")
    ("KONT_IDWR_SLC_BUDGET_MIB"         24  "Apple Silicon M2 Pro on-chip SLC capacity budget (MiB)")
    ("KONT_IDWR_GDN_WY_MAX_RANK"        16  "Max low-rank Chunked-WY delta-log depth before atomic trunk commit")
    ("KONT_IDWR_PLAS_ABI_VERSION"            1  "REQ-IDWR-105 PLAS Actor-Native Epistemic-Merkle-Affinity ABI version")
    ("KONT_IDWR_PLAS_LIVE_METAL_ABI_VERSION" 1  "REQ-IDWR-106 PLAS Actor-Native live Metal 3 AMX serving ABI version")
    ("KONT_IDWR_OS_SPAN_OP_PREFETCH"         0  "Atomic OS sidecar op: F_RDADVISE + MADV_WILLNEED + prime touch")
    ("KONT_IDWR_OS_SPAN_OP_MINCORE"          1  "Atomic OS sidecar op: XNU/POSIX mincore() resident page count")
    ("KONT_IDWR_OS_SPAN_OP_TOUCH"            2  "Atomic OS sidecar op: foreground page-stride demand touch")
    ("KONT_IDWR_OS_SPAN_OP_EVICT"            3  "Atomic OS sidecar op: proactive MADV_FREE + MADV_DONTNEED eviction")
    ("KONT_IDWR_OS_SPAN_OP_UNMAP"            4  "Atomic OS sidecar op: munmap span cleanly")
    ("KONT_IDWR_OS_SPAN_OUT_U64_WORDS"       7  "u64 output words from atomic kont_idwr_os_span_mmap")
    ("KONT_IDWR_PLAS_WAVE3_DECODE_ABI_VERSION" 1 "REQ-IDWR-107 Scheme-foundation Wave-3 excision & E2E decode ABI version")

    ;; 9. Capability-Oriented Native Sidecar ABI (REQ-IDWR-108: 4 Native OS/HW Domains ONLY)
    ("KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM"    1 "macOS Mach task_info/host_statistics64/sysctl & POSIX signals/flock")
    ("KONT_IDWR_SIDECAR_DOMAIN_POSIX_ZEROCOPY_IO" 2 "POSIX mmap/F_RDADVISE/madvise/mincore/munmap/off-heap slab")
    ("KONT_IDWR_SIDECAR_DOMAIN_METAL_OBJC_GPU"    3 "macOS Objective-C Metal 3 AMX MTLDevice/bytesNoCopy/1-CB dispatch")
    ("KONT_IDWR_SIDECAR_DOMAIN_ARM64_SIMD_NEON"   4 "ARM64 NEON SIMD quantized LM-Head/router/bitplane/SVD kernels")
    ("KONT_IDWR_CAP_OP_DARWIN_VM_PROBE"           1 "Query Darwin Mach/sysctl VM headroom & memorystatus pressure")
    ("KONT_IDWR_CAP_OP_PHYS_FOOTPRINT_KB"         2 "Query Darwin Mach task_info TASK_VM_INFO phys_footprint (KiB)")
    ("KONT_IDWR_CAP_OP_PAGE_SIZE"                 3 "Query OS virtual memory page size in bytes")
    ("KONT_IDWR_CAP_OP_METAL_ALLOC_BYTES"         4 "Query Objective-C MTLDevice currentAllocatedSize in bytes")
    ("KONT_IDWR_CAP_OP_PACK_LOCK_RELEASE"         5 "POSIX flock(LOCK_UN) + close(fd) on packstore lock fd")
    ("KONT_IDWR_CAP_OP_SIGNAL_INSTALL_STOP"       6 "Install POSIX SIGTERM/SIGINT graceful-stop handlers")
    ("KONT_IDWR_CAP_OP_SIGNAL_STOP_REQUESTED"     7 "Read atomic POSIX stop-signal flag")
    ("KONT_IDWR_CAP_OP_SIGNAL_RESET"              8 "Clear atomic POSIX stop-signal flag")
    ("KONT_IDWR_CAP_OP_SIGNAL_RAISE_SELF"         9 "Send POSIX signal arg0 to current process via kill(getpid(), arg0)")
    ("KONT_IDWR_CAP_OP_SIGNAL_INSTALL_RELOAD"    10 "Install POSIX SIGHUP live-reload handler")
    ("KONT_IDWR_CAP_OP_SIGNAL_RELOAD_CONSUME"    11 "Atomically read and clear POSIX SIGHUP reload flag")
    ("KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS"        8 "Fixed u64 output vector width for kont_idwr_sidecar_cap_query")
    ("KONT_IDWR_SIDECAR_CAP_ABI_VERSION"          1 "REQ-IDWR-108 capability-oriented native sidecar ABI version")
    ("KONT_IDWR_FFI_CONVERGENCE_ABI_VERSION"      1 "REQ-IDWR-109 zero-admitted-FFI pure-Scheme convergence ABI version")
    ("KONT_IDWR_EMMU_DEFFI_ABI_VERSION"           1 "REQ-IDWR-110 complete EMMU/ref/legacy FFI eradication ABI version")
    ("KONT_IDWR_MAX_HARDWARE_ONLY_FFI_TOTAL"     60 "Strict ceiling on hardware-only 4-domain native sidecar FFI bindings")
    ("KONT_IDWR_ZERO_C_GGUF_PARSER_ABI_VERSION"   1 "REQ-IDWR-111 zero-C-GGUF-parser & pure-Scheme Jacobi/Gate ABI version")
    ("KONT_IDWR_MAX_WAVE6_FFI_TOTAL"             56 "Strict Wave-6 ceiling on hardware-only native sidecar FFI bindings")
    ("KONT_IDWR_SCHEME_BPE_ABI_VERSION"           1 "REQ-IDWR-112 Wave-7 pure-Scheme Gerbil-stdlib GGUF BPE tokenizer ABI version")
    ("KONT_IDWR_MAX_WAVE7_FFI_TOTAL"             50 "Strict Wave-7 sub-50 ceiling on hardware-only 4-domain native sidecar FFI bindings")
    ("KONT_IDWR_COMPONENT_SHELL_ABI_VERSION"      1 "REQ-IDWR-113 Wave-8 component C shell excision ABI version")
    ("KONT_IDWR_MAX_WAVE8_FFI_TOTAL"             42 "Strict Wave-8 ceiling on 4-domain hardware-only native sidecar FFI bindings")
    ("KONT_IDWR_STATELESS_NEON_ABI_VERSION"       1 "REQ-IDWR-114 Wave-9 pure-system 18-primitive native sidecar ABI version")
    ("KONT_IDWR_MAX_WAVE9_FFI_TOTAL"             18 "Strict Wave-9 ceiling on pure-system & hardware 4-domain sidecar FFI bindings")
    ("KONT_IDWR_MAX_WAVE9_OPAQUE_PTRS"            3 "Strict Wave-9 ceiling on opaque OS/Metal C ptr-types (0 in Domain 4)")
    ("KONT_IDWR_PLAS_STREAM_DECODE_ABI_VERSION"   1 "REQ-IDWR-115 Wave-10 multi-step self-speculative streaming PLAS decode ABI version")
    ("KONT_IDWR_MAX_WAVE10_FFI_TOTAL"            18 "Strict Wave-10 zero-growth ceiling on 4-domain hardware sidecar FFI bindings")
    ("KONT_IDWR_WAVE10_NEW_FFI_MAX"               0 "Zero new C FFI bindings permitted for Wave-10 streaming decode")
    ("KONT_IDWR_WAVE10_MIN_STREAM_STEPS"          8 "Minimum multi-step autoregressive decode horizon for Wave-10 verification")
    ("KONT_IDWR_POLICY_EVOLUTION_ABI_VERSION"     1 "REQ-IDWR-116 Wave-11 live-evolution autonomous policy optimizer ABI version")
    ("KONT_IDWR_MAX_WAVE11_FFI_TOTAL"            18 "Strict Wave-11 zero-growth ceiling on 4-domain hardware sidecar FFI bindings")
    ("KONT_IDWR_WAVE11_NEW_FFI_MAX"               0 "Zero new C FFI bindings permitted for Wave-11 live-evolution optimizer")
    ("KONT_IDWR_WAVE11_MIN_GENERATIONS"           2 "Minimum multi-generation POO prototype evolution depth for Wave-11")
    ("KONT_IDWR_LINEAGE_AUTOEVOLVE_ABI_VERSION"   1 "REQ-IDWR-117 Wave-12 top-level Runtime.evolution lineage registry and online auto-evolution ABI version")
    ("KONT_IDWR_MAX_WAVE12_FFI_TOTAL"            18 "Strict Wave-12 zero-growth ceiling on 4-domain hardware sidecar FFI bindings")
    ("KONT_IDWR_WAVE12_NEW_FFI_MAX"               0 "Zero new C FFI bindings permitted for Wave-12 persistent lineage and online auto-evolution")
    ("KONT_IDWR_WAVE12_MIN_DOMAINS"               3 "Minimum independent POO Evolvable domains proven over top-level Runtime.evolution")
    ("KONT_IDWR_FEDERATED_LINEAGE_ABI_VERSION"    1 "REQ-IDWR-118 Wave-13 top-level Runtime.evolution federated multi-peer lineage gossip ABI version")
    ("KONT_IDWR_MAX_WAVE13_FFI_TOTAL"            18 "Strict Wave-13 zero-growth ceiling on 4-domain hardware sidecar FFI bindings")
    ("KONT_IDWR_WAVE13_NEW_FFI_MAX"               0 "Zero new C FFI bindings permitted for Wave-13 federated lineage gossip and 3-stage import gate")
    ("KONT_IDWR_WAVE13_MIN_DOMAINS"               4 "Minimum independent POO Evolvable domains proven over top-level Runtime.evolution")
    ("KONT_IDWR_ENSEMBLE_FEDERATION_ABI_VERSION"  1 "REQ-IDWR-119 Wave-14 top-level Runtime.evolution Ensemble overlay sub-cluster federation and defederation ABI version")
    ("KONT_IDWR_MAX_WAVE14_FFI_TOTAL"            18 "Strict Wave-14 zero-growth ceiling on 4-domain hardware sidecar FFI bindings")
    ("KONT_IDWR_WAVE14_NEW_FFI_MAX"               0 "Zero new C FFI bindings permitted for Wave-14 Ensemble network overlay and dynamic federation")
    ("KONT_IDWR_WAVE14_MIN_DOMAINS"               5 "Minimum independent POO Evolvable domains proven over top-level Runtime.evolution")))

(def (idwr-scheme-abi-c-ast)
  (let ((defs (map (lambda (sp) `(c-define-u32 ,(car sp) ,(cadr sp) ,(caddr sp)))
                   +idwr-scheme-abi-constants+)))
    `(c-header KONT_IDWR_SCHEME_ABI_GEN_H
       ("AUTO-GENERATED via S-expr C-AST (`dev/codegen/idwr-scheme-abi-gen.ss`) — DO NOT HAND-EDIT."
        "Single-source REQ-IDWR-102..105 Zero-String Pure-Numeric Scheme<->C ABI & `_Static_assert` proofs.")
       (c-comment "Pure-numeric Scheme->C ABI slot indices, wire strides, and taxonomy enum IDs.")
       ,@defs
       (c-blank)
       (c-static-assert-block
         ((== KONT_IDWR_OJ_TENSOR_COUNT (+ KONT_IDWR_OJ_BASE_TENSORS (* 2 KONT_IDWR_OJ_BLOCK_TENSORS)))
          "OpenJev tensor count must equal 6 base + 2 * 12 block tensors")
         ((== KONT_IDWR_ZDR_LAYER_U64_WORDS (+ (* 4 KONT_IDWR_ZDR_TLOC_U64_WORDS) 1))
          "Dense router layer wire stride must equal 4 tensor locs + 1 dense_bytes word")
         ((== KONT_IDWR_GGUF_ROW_U64_WORDS 6)
          "GGUF sparse-pager wire row must remain exactly 6 u64 words (48 bytes)")
         ((== KONT_IDWR_ZCH_PAIR_U64_WORDS 10)
          "Zero-copy embd+head pair wire must remain exactly 10 u64 words")
         ((== KONT_IDWR_SB_META_U64_WORDS 10)
          "Spectral basis pair wire must remain exactly 10 u64 words")
         ((== KONT_IDWR_QWEN4_WIRE_U32_WORDS 25)
          "Qwen4 config wire vector must remain exactly 25 u32 words")
         ((== KONT_IDWR_PREPLAN_LAYER_WORDS (+ KONT_IDWR_PREPLAN_HDR_WORDS (+ KONT_IDWR_PREPLAN_MAX_SPINE KONT_IDWR_PREPLAN_MAX_COLD)))
          "Pre-planned MoE layer metadata stride must equal 3 header + 4 spine + 6 cold u32 words")
         ((== KONT_IDWR_PREPLAN_RANGE_CFG_WORDS 9)
          "Pre-planned MoE range actuator cfg vector must remain exactly 9 u32 words")
         ((== KONT_IDWR_EPISTEMIC_HANDLE_BYTES (* KONT_IDWR_EPISTEMIC_HANDLE_WORDS 8))
          "EpistemicHandle must remain exactly 64 bytes (8 x u64 cache-line aligned)")
         ((== KONT_IDWR_EXPERT_SKETCH_BITS (* KONT_IDWR_EXPERT_SKETCH_WORDS 64))
          "Expert Affinity Sketch must remain exactly 256 bits (4 x u64)")
         ((< KONT_IDWR_GDN_BASE_MIB KONT_IDWR_SLC_BUDGET_MIB)
          "Shared read-only GDN base (15 MiB) must fit strictly inside Apple Silicon 24 MiB SLC")
         ((== KONT_IDWR_OS_SPAN_OUT_U64_WORDS 7)
          "Atomic OS span mmap output descriptor must remain exactly 7 u64 words")
         ((== KONT_IDWR_OS_SPAN_OP_UNMAP 4)
          "Atomic OS span sidecar opcode table must remain 0..4")
         ((== KONT_IDWR_SIDECAR_DOMAIN_ARM64_SIMD_NEON 4)
          "Native sidecar capability domains must remain strictly bounded to 4 OS/HW domains")
         ((== KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS 8)
          "Generic native sidecar capability query output must remain exactly 8 u64 words")
         ((== KONT_IDWR_CAP_OP_SIGNAL_RELOAD_CONSUME 11)
          "Capability sidecar query opcode table must cover ops 1..11 cleanly")
         ((== KONT_IDWR_EMMU_DEFFI_ABI_VERSION 1)
          "REQ-IDWR-110 complete EMMU FFI eradication ABI version must equal 1")
         ((<= KONT_IDWR_MAX_HARDWARE_ONLY_FFI_TOTAL 60)
          "Hardware-only native sidecar FFI ceiling must stay <= 60 bindings")
         ((== KONT_IDWR_ZERO_C_GGUF_PARSER_ABI_VERSION 1)
          "REQ-IDWR-111 zero-C-GGUF-parser ABI version must equal 1")
         ((<= KONT_IDWR_MAX_WAVE6_FFI_TOTAL 56)
          "Wave-6 hardware-only native sidecar FFI ceiling must stay <= 56 bindings")
         ((== KONT_IDWR_SCHEME_BPE_ABI_VERSION 1)
          "REQ-IDWR-112 pure-Scheme Gerbil-stdlib GGUF BPE tokenizer ABI version must equal 1")
         ((<= KONT_IDWR_MAX_WAVE7_FFI_TOTAL 50)
          "Wave-7 hardware-only native sidecar FFI ceiling must stay strictly <= 50 bindings")
         ((== KONT_IDWR_COMPONENT_SHELL_ABI_VERSION 1)
          "REQ-IDWR-113 Wave-8 component C shell excision ABI version must equal 1")
         ((<= KONT_IDWR_MAX_WAVE8_FFI_TOTAL 42)
          "Wave-8 hardware-only native sidecar FFI ceiling must stay strictly <= 42 bindings")
         ((== KONT_IDWR_STATELESS_NEON_ABI_VERSION 1)
          "REQ-IDWR-114 Wave-9 stateless Domain-4 ARM64 NEON sidecar ABI version must equal 1")
         ((<= KONT_IDWR_MAX_WAVE9_FFI_TOTAL 18)
          "Wave-9 pure-system & hardware native sidecar FFI ceiling must stay strictly <= 18 bindings")
         ((<= KONT_IDWR_MAX_WAVE9_OPAQUE_PTRS 3)
          "Wave-9 opaque OS/Metal C ptr-types must stay strictly <= 3 (zero in Domain 4)")))))

(def +repo-root+
  (path-normalize (path-expand "../.." (path-directory (this-source-file)))))

(def +target-header+
  (path-expand "csrc/include/kont_idwr_scheme_abi_gen.h" +repo-root+))

(def (render-header-text)
  (render-c-ast (c-header->c-tree (idwr-scheme-abi-c-ast))))

(def (main . args)
  (let* ((mode (if (pair? args) (car args) "--check"))
         (want (render-header-text)))
    (cond
     ((string=? mode "--write")
      (call-with-output-file +target-header+ (lambda (p) (display want p)))
      (displayln "[idwr-scheme-abi-gen] wrote " +target-header+
                 " (" (string-length want) " bytes)"))
     ((string=? mode "--check")
      (let ((cur (and (file-exists? +target-header+)
                      (call-with-input-file +target-header+ (lambda (p) (read-line p #f))))))
        (unless (and (string? cur) (string=? cur want))
          (displayln "[idwr-scheme-abi-gen] DRIFT DETECTED in " +target-header+)
          (exit 1))
        (displayln "[idwr-scheme-abi-gen] CHECK OK (" (string-length want) " bytes)")))
     (else
      (displayln "Usage: gxi dev/codegen/idwr-scheme-abi-gen.ss [--write|--check]")
      (exit 2)))))
