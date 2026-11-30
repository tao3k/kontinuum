;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Direct zero-overhead Gambit-C <-> C11 Unified Engine ABI FFI bindings
;;; (ADR-0002 & ADR-0006). Compiled via `gxc -O` into `:tao3k/kontinuum/csrc/ffi`.
;;; Strictly backend-agnostic, format-agnostic, and lock-free stateless on BPE.

(import :tao3k/kontinuum/csrc/ffi-platform)
(export (import: :tao3k/kontinuum/csrc/ffi-platform)
        c-kont-backend-kind c-kont-os-thread-bucket
        c-kont-hw-pcore-count c-kont-hw-ecore-count c-kont-hw-total-cores
        c-kont-hw-ram-mb c-kont-hw-cacheline-bytes c-kont-hw-l2-cache-kb
        c-kont-process-rss-kb c-kont-process-peak-rss-kb
        ;; Dtype & Format Registry
        c-kont-dtype-name c-kont-dtype-parse c-kont-dtype-is-quantized c-kont-dtype-supports-0ulp
        c-kont-format-probe c-kont-format-parse c-kont-format-name
        ;; Backend & 6-Tuple Kernel Registry
        c-kont-backend-parse c-kont-backend-name-of c-kont-backend-available
        c-kont-backend-device-name c-kont-backend-has-unified-memory c-kont-backend-working-set-mb
        c-kont-backend-verify-0ulp c-kont-backend-bench-bitset-152k
        c-kont-registry-kernel-count c-kont-registry-lookup-name
        ;; Off-Heap COW Arena & Sequences
        c-kont-arena-create c-kont-arena-destroy c-kont-slab-alloc c-kont-slab-retain
        c-kont-slab-release c-kont-slab-refcount c-kont-slab-set-tier c-kont-slab-get-tier
        c-kont-slab-set-state-kind c-kont-slab-get-state-kind
        c-kont-arena-live-blocks c-kont-arena-peak-live-blocks
        c-kont-arena-cow-copy-blocks c-kont-arena-cow-copy-bytes
        c-kont-arena-reset-stats c-kont-arena-bench-cow-ops
        c-kont-seq-create c-kont-seq-fork c-kont-seq-fork-prefix c-kont-seq-clone-eager
        c-kont-seq-append-new-block c-kont-seq-ensure-writable-block
        c-kont-seq-block-count c-kont-seq-block-at c-kont-seq-release-all
        c-kont-seq-offload-to-dram c-kont-seq-reserve-for-restore
        c-kont-seq-copy-dram-into-reserved c-kont-seq-restore-from-dram
        c-kont-offload-seq-destroy c-kont-offload-seq-block-count
        c-kont-arena-dram-live-blocks c-kont-arena-offloaded-blocks c-kont-arena-restored-blocks
        c-kont-arena-set-dram-pool-config c-kont-arena-trim-dram-pool
        c-kont-arena-dram-pool-alloc-blocks c-kont-arena-dram-pool-free-blocks
        c-kont-arena-dram-pool-hits c-kont-arena-dram-pool-misses
        c-kont-verify-dram-pool-reuse-0ulp c-kont-bench-dram-pool-cycles
        ;; Lock-Free SPSC Ring, Bitset & Byte-Level DFA
        c-kont-dfa-create c-kont-dfa-destroy c-kont-dfa-num-states c-kont-dfa-start-state
        c-kont-dfa-cached-masks c-kont-dfa-set-accept c-kont-dfa-set-trans
        c-kont-dfa-set-trans-range c-kont-dfa-is-accept c-kont-dfa-match-utf8
        c-kont-dfa-step-token c-kont-dfa-get-state-mask
        c-kont-ring-create c-kont-ring-destroy c-kont-ring-enqueue c-kont-ring-dequeue-checksum
        c-kont-ring-fence-epoch c-kont-ring-current-epoch c-kont-ring-bench-c
        c-kont-verify-batch-invariance-f32 c-kont-verify-batch-gemm-invariance-f32
        c-kont-bitset-create c-kont-bitset-destroy c-kont-bitset-clear-all c-kont-bitset-set-all
        c-kont-bitset-allow c-kont-bitset-ban c-kont-bitset-intersect
        c-kont-bitset-popcount c-kont-bitset-bench-152k
        ;; Universal Model & Batch Staging
        c-kont-model-create c-kont-model-load c-kont-model-destroy
        c-kont-model-kv-block-bytes c-kont-model-tokens-per-block c-kont-model-n-layers
        c-kont-model-hidden-dim c-kont-model-vocab-size c-kont-model-weight-dtype
        c-kont-model-state-kind c-kont-model-arch-name c-kont-model-has-qk-norm
        c-kont-model-save-safetensors c-kont-model-load-safetensors c-kont-verify-safetensors-roundtrip
        c-kont-model-save-gguf c-kont-verify-gguf-roundtrip c-kont-verify-qwen3-qk-norm-parity
        c-kont-decode-ctx-create c-kont-decode-ctx-destroy c-kont-model-decode-step
        c-kont-batch-ctx-create c-kont-batch-ctx-destroy c-kont-batch-reset
        c-kont-batch-push c-kont-batch-push-unmasked
        c-kont-batch-push-ex c-kont-batch-push-unmasked-ex
        c-kont-verify-selective-logits-0ulp c-kont-verify-dual-slot-logits-overlap-0ulp
        c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch c-kont-verify-two-tier-offload-0ulp
        c-kont-verify-async-prefetch-0ulp
        c-kont-batch-exec c-kont-batch-result-token c-kont-batch-size
        c-kont-verify-cow-tree-decode c-kont-verify-partial-block-cow-isolation
        ;; RadixTree & PLAS
        c-kont-radix-create c-kont-radix-destroy c-kont-radix-insert c-kont-radix-lookup
        c-kont-radix-pin-ttl c-kont-radix-release c-kont-radix-evict-lru c-kont-radix-live-entries
        c-kont-plas-create c-kont-plas-destroy c-kont-plas-submit c-kont-plas-step
        c-kont-plas-last-picked-count c-kont-plas-last-picked-at c-kont-plas-bench-vs-fifo-x100
        ;; Unified Backend-Agnostic Inference Engine
        c-kont-engine-create c-kont-engine-destroy c-kont-engine-backend-id
        c-kont-engine-backend-name c-kont-engine-device-name
        c-kont-engine-has-unified-memory c-kont-engine-working-set-mb
        c-kont-engine-supports-async-pipeline c-kont-engine-zero-copy-arena
        c-kont-engine-hotswap-plan c-kont-engine-active-plan-id c-kont-engine-active-plan-refcount
        c-kont-engine-ticket-backend c-kont-engine-ticket-slot c-kont-engine-ticket-queue
        c-kont-engine-ticket-epoch c-kont-engine-ticket-plan
        c-kont-engine-batch-submit-async c-kont-engine-batch-await c-kont-engine-batch-exec
        c-kont-engine-inflight-slots c-kont-engine-batch-logits-fnv64 c-kont-engine-batch-logits-equal
        c-kont-engine-gpu-timeline-reset c-kont-engine-gpu-cmd-count
        c-kont-engine-gpu-active-ms-total c-kont-engine-gpu-union-active-ms-total
        c-kont-engine-gpu-overlap-ms-total c-kont-engine-gpu-window-ms-total
        c-kont-engine-gpu-gap-ms-total c-kont-engine-gpu-host-wait-ms-total
        c-kont-engine-gpu-last-active-ms c-kont-engine-gpu-last-gap-ms
        c-kont-engine-lineage-gqa-batches c-kont-engine-lineage-slabs-saved
        c-kont-engine-lineage-kv-bytes-saved c-kont-verify-lineage-gqa-0ulp
        ;; Lock-Free Stateless Tokenizer
        c-kont-tok-load c-kont-tok-destroy c-kont-tok-vocab-size c-kont-tok-eos-id
        c-kont-tok-encode-into-s32 c-kont-tok-encode-vector c-kont-tok-decode-piece
        c-kont-tok-filter-bitset-ban-substr c-kont-tok-filter-bitset-allow-ascii-sql
        ;; Step C & D / ADR-0008: Graph-Guided Speculative COW Tree & Fused P3/P3b Oracles
        c-kont-spec-propose-ngram-s32 c-kont-spec-propose-tree-s32
        c-kont-engine-spec-verify-s32 c-kont-engine-spec-tree-verify-s32
        c-kont-engine-spec-tree-verify-masked-s32
        c-kont-spec-wave-create c-kont-spec-wave-destroy c-kont-spec-wave-reset
        c-kont-spec-wave-push-s32 c-kont-spec-wave-push-masked-s32
        c-kont-spec-wave-push-off-s32 c-kont-spec-wave-push-off-masked-s32
        c-kont-spec-wave-exec-s32
        c-kont-verify-coalesced-spec-batch-parity c-kont-verify-speculative-cow-parity
        c-kont-verify-speculative-tree-cow-parity c-kont-verify-fused-swiglu-0ulp
        c-kont-verify-fused-qkv-0ulp c-kont-verify-q4-lm-head-vec4-0ulp
        ;; Phase H2: O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool
        c-kont-lineage-pool-create c-kont-lineage-pool-destroy c-kont-lineage-pool-clear-all
        c-kont-lineage-pool-evict c-kont-lineage-pool-append-s32
        c-kont-lineage-pool-propose-ex-s32 c-kont-lineage-pool-propose-ngram-s32
        c-kont-lineage-pool-propose-tree-s32 c-kont-lineage-pool-hits
        c-kont-lineage-pool-appends c-kont-lineage-pool-active-lineages
        c-kont-verify-lineage-pool-isolation-and-0ulp
        c-kont-sampler-uniform c-kont-sample-logits-f32 c-kont-engine-sample-row-s32
        ;; Isolated Live-Evolution Metal PSO 0-ULP Qualification & Fail-Closed Latch
        c-kont-metal-available)

(extern
  c-kont-backend-kind
  c-kont-os-thread-bucket
  c-kont-hw-pcore-count
  c-kont-hw-ecore-count
  c-kont-hw-total-cores
  c-kont-hw-ram-mb
  c-kont-hw-cacheline-bytes
  c-kont-hw-l2-cache-kb
  c-kont-process-rss-kb
  c-kont-process-peak-rss-kb
  c-kont-dtype-name
  c-kont-dtype-parse
  c-kont-dtype-is-quantized
  c-kont-dtype-supports-0ulp
  c-kont-format-probe
  c-kont-format-parse
  c-kont-format-name
  c-kont-backend-parse
  c-kont-backend-name-of
  c-kont-backend-available
  c-kont-backend-device-name
  c-kont-backend-has-unified-memory
  c-kont-backend-working-set-mb
  c-kont-backend-verify-0ulp
  c-kont-backend-bench-bitset-152k
  c-kont-registry-kernel-count
  c-kont-registry-lookup-name
  c-kont-arena-create
  c-kont-arena-destroy
  c-kont-slab-alloc
  c-kont-slab-retain
  c-kont-slab-release
  c-kont-slab-refcount
  c-kont-slab-set-tier
  c-kont-slab-get-tier
  c-kont-slab-set-state-kind
  c-kont-slab-get-state-kind
  c-kont-arena-live-blocks
  c-kont-arena-peak-live-blocks
  c-kont-arena-cow-copy-blocks
  c-kont-arena-cow-copy-bytes
  c-kont-arena-reset-stats
  c-kont-arena-bench-cow-ops
  c-kont-seq-create
  c-kont-seq-fork
  c-kont-seq-fork-prefix
  c-kont-seq-clone-eager
  c-kont-seq-append-new-block
  c-kont-seq-ensure-writable-block
  c-kont-seq-block-count
  c-kont-seq-block-at
  c-kont-seq-release-all
  c-kont-seq-offload-to-dram
  c-kont-seq-reserve-for-restore
  c-kont-seq-copy-dram-into-reserved
  c-kont-seq-restore-from-dram
  c-kont-offload-seq-destroy
  c-kont-offload-seq-block-count
  c-kont-arena-dram-live-blocks
  c-kont-arena-offloaded-blocks
  c-kont-arena-restored-blocks
  c-kont-arena-set-dram-pool-config
  c-kont-arena-trim-dram-pool
  c-kont-arena-dram-pool-alloc-blocks
  c-kont-arena-dram-pool-free-blocks
  c-kont-arena-dram-pool-hits
  c-kont-arena-dram-pool-misses
  c-kont-verify-dram-pool-reuse-0ulp
  c-kont-bench-dram-pool-cycles
  c-kont-dfa-create
  c-kont-dfa-destroy
  c-kont-dfa-num-states
  c-kont-dfa-start-state
  c-kont-dfa-cached-masks
  c-kont-dfa-set-accept
  c-kont-dfa-set-trans
  c-kont-dfa-set-trans-range
  c-kont-dfa-is-accept
  c-kont-dfa-match-utf8
  c-kont-dfa-step-token
  c-kont-dfa-get-state-mask
  c-kont-ring-create
  c-kont-ring-destroy
  c-kont-ring-enqueue
  c-kont-ring-dequeue-checksum
  c-kont-ring-fence-epoch
  c-kont-ring-current-epoch
  c-kont-ring-bench-c
  c-kont-verify-batch-invariance-f32
  c-kont-verify-batch-gemm-invariance-f32
  c-kont-bitset-create
  c-kont-bitset-destroy
  c-kont-bitset-clear-all
  c-kont-bitset-set-all
  c-kont-bitset-allow
  c-kont-bitset-ban
  c-kont-bitset-intersect
  c-kont-bitset-popcount
  c-kont-bitset-bench-152k
  c-kont-model-create
  c-kont-model-load
  c-kont-model-destroy
  c-kont-model-kv-block-bytes
  c-kont-model-tokens-per-block
  c-kont-model-n-layers
  c-kont-model-hidden-dim
  c-kont-model-vocab-size
  c-kont-model-weight-dtype
  c-kont-model-state-kind
  c-kont-model-arch-name
  c-kont-model-has-qk-norm
  c-kont-model-save-safetensors
  c-kont-model-load-safetensors
  c-kont-verify-safetensors-roundtrip
  c-kont-model-save-gguf
  c-kont-verify-gguf-roundtrip
  c-kont-verify-qwen3-qk-norm-parity
  c-kont-decode-ctx-create
  c-kont-decode-ctx-destroy
  c-kont-model-decode-step
  c-kont-batch-ctx-create
  c-kont-batch-ctx-destroy
  c-kont-batch-reset
  c-kont-batch-push
  c-kont-batch-push-unmasked
  c-kont-batch-push-ex
  c-kont-batch-push-unmasked-ex
  c-kont-verify-selective-logits-0ulp
  c-kont-verify-dual-slot-logits-overlap-0ulp
  c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch
  c-kont-verify-two-tier-offload-0ulp
  c-kont-verify-async-prefetch-0ulp
  c-kont-batch-exec
  c-kont-batch-result-token
  c-kont-batch-size
  c-kont-verify-cow-tree-decode
  c-kont-verify-partial-block-cow-isolation
  c-kont-radix-create
  c-kont-radix-destroy
  c-kont-radix-insert
  c-kont-radix-lookup
  c-kont-radix-pin-ttl
  c-kont-radix-release
  c-kont-radix-evict-lru
  c-kont-radix-live-entries
  c-kont-plas-create
  c-kont-plas-destroy
  c-kont-plas-submit
  c-kont-plas-step
  c-kont-plas-last-picked-count
  c-kont-plas-last-picked-at
  c-kont-plas-bench-vs-fifo-x100
  c-kont-engine-create
  c-kont-engine-destroy
  c-kont-engine-backend-id
  c-kont-engine-backend-name
  c-kont-engine-device-name
  c-kont-engine-has-unified-memory
  c-kont-engine-working-set-mb
  c-kont-engine-supports-async-pipeline
  c-kont-engine-zero-copy-arena
  c-kont-engine-hotswap-plan
  c-kont-engine-active-plan-id
  c-kont-engine-active-plan-refcount
  c-kont-engine-ticket-backend
  c-kont-engine-ticket-slot
  c-kont-engine-ticket-queue
  c-kont-engine-ticket-epoch
  c-kont-engine-ticket-plan
  c-kont-engine-batch-submit-raw
  c-kont-engine-batch-await
  c-kont-engine-batch-exec
  c-kont-engine-inflight-slots
  c-kont-engine-batch-logits-fnv64
  c-kont-engine-batch-logits-equal
  c-kont-engine-gpu-timeline-reset
  c-kont-engine-gpu-cmd-count
  c-kont-engine-gpu-active-ms-total
  c-kont-engine-gpu-union-active-ms-total
  c-kont-engine-gpu-overlap-ms-total
  c-kont-engine-gpu-window-ms-total
  c-kont-engine-gpu-gap-ms-total
  c-kont-engine-gpu-host-wait-ms-total
  c-kont-engine-gpu-last-active-ms
  c-kont-engine-gpu-last-gap-ms
  c-kont-engine-lineage-gqa-batches
  c-kont-engine-lineage-slabs-saved
  c-kont-engine-lineage-kv-bytes-saved
  c-kont-verify-lineage-gqa-0ulp
  c-kont-tok-load
  c-kont-tok-destroy
  c-kont-tok-vocab-size
  c-kont-tok-eos-id
  c-kont-tok-encode-into-s32
  c-kont-tok-decode-piece
  c-kont-tok-filter-bitset-ban-substr
  c-kont-tok-filter-bitset-allow-ascii-sql
  c-kont-spec-propose-ngram-s32
  c-kont-spec-propose-tree-s32
  c-kont-engine-spec-verify-s32
  c-kont-engine-spec-tree-verify-s32
  c-kont-engine-spec-tree-verify-masked-s32
  c-kont-spec-wave-create
  c-kont-spec-wave-destroy
  c-kont-spec-wave-reset
  c-kont-spec-wave-push-s32
  c-kont-spec-wave-push-masked-s32
  c-kont-spec-wave-push-off-s32
  c-kont-spec-wave-push-off-masked-s32
  c-kont-spec-wave-exec-s32
  c-kont-verify-coalesced-spec-batch-parity
  c-kont-verify-speculative-cow-parity
  c-kont-verify-speculative-tree-cow-parity
  c-kont-verify-fused-swiglu-0ulp
  c-kont-verify-fused-qkv-0ulp
  c-kont-verify-q4-lm-head-vec4-0ulp
  c-kont-lineage-pool-create
  c-kont-lineage-pool-destroy
  c-kont-lineage-pool-clear-all
  c-kont-lineage-pool-evict
  c-kont-lineage-pool-append-s32
  c-kont-lineage-pool-propose-ex-s32
  c-kont-lineage-pool-propose-ngram-s32
  c-kont-lineage-pool-propose-tree-s32
  c-kont-lineage-pool-hits
  c-kont-lineage-pool-appends
  c-kont-lineage-pool-active-lineages
  c-kont-verify-lineage-pool-isolation-and-0ulp
  c-kont-sampler-uniform
  c-kont-sample-logits-f32
  c-kont-engine-sample-row-s32)

(begin-foreign
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "#include \"kont_dfa.h\"")
  (c-declare "#include \"kont_sampler.h\"")
  (c-declare "#include <string.h>")
  (c-declare "static int32_t kont_batch_push_unmasked_shim(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t tok) { return kont_batch_push(bc, seq, pos, tok, NULL); }")
  (c-declare "static char *kont_dtype_name_shim(int32_t dt) { return (char *)kont_dtype_name((kont_dtype_t)dt); }")
  (c-declare "static char *kont_format_name_shim(int32_t fk) { return (char *)kont_format_name((kont_format_kind_t)fk); }")
  (c-declare "static char *kont_backend_name_of_shim(int32_t bid) { return (char *)kont_backend_name_of((kont_backend_id_t)bid); }")
  (c-declare "static char *kont_backend_device_name_shim(const char *nm) { return (char *)kont_backend_device_name(nm); }")
  (c-declare "static char *kont_registry_lookup_name_shim(int32_t b, int32_t op, int32_t w, int32_t a, int32_t kv, int32_t det, uint32_t bs) { return (char *)kont_registry_lookup_name(b, op, w, a, kv, det, bs); }")
  (c-declare "static char *kont_engine_backend_name_shim(const kont_engine_t *e) { return (char *)kont_engine_backend_name(e); }")
  (c-declare "static char *kont_engine_device_name_shim(const kont_engine_t *e) { return (char *)kont_engine_device_name(e); }")
  (c-declare "static char *kont_tok_decode_piece_shim(const kont_tokenizer_t *t, int32_t id) { return (char *)kont_tok_decode_piece(t, id); }")
  (c-declare "static char *kont_model_arch_name_shim(const kont_model_t *m) { return (char *)kont_model_arch_name(m); }")
  (c-declare "static int32_t kont_sample_logits_f32_shim(___SCMOBJ lg, uint32_t V, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { double clp = 0.0; int32_t tc = 0; int32_t r = kont_sample_logits_f32(___CAST(const float*,___BODY_AS(lg,___tF32VECTOR)), V, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, tn, &clp, tn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, tn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, &tc); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }")
  (c-declare "static int32_t kont_engine_sample_row_s32_shim(kont_engine_t *e, uint32_t bi, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { double clp = 0.0; int32_t tc = 0; int32_t r = kont_engine_sample_batch_row(e, bi, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, tn, &clp, tn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, tn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, &tc); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }")
  (c-declare "static int32_t kont_tok_encode_s32vec_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, int32_t cap) {
    if (!tok || !text || cap <= 0) return 0;
    int32_t *ptr = ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR));
    return kont_tok_encode_into(tok, text, strlen(text), ptr, cap);
  }")
  (c-declare "static int32_t kont_spec_propose_s32_shim(___SCMOBJ hist_s32, uint32_t hist_len, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32) {
    const int32_t *hp = ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR));
    return kont_spec_propose_ngram(hp, hist_len, max_w, min_n, op);
  }")
  (c-declare "static int32_t kont_spec_propose_tree_s32_shim(___SCMOBJ hist_s32, uint32_t hist_len, uint32_t max_w, uint32_t min_n, uint32_t max_b, ___SCMOBJ out_toks_s32, ___SCMOBJ out_lens_u32) {
    const int32_t *hp = ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR));
    int32_t *tp = ___CAST(int32_t *, ___BODY_AS(out_toks_s32, ___tS32VECTOR));
    uint32_t *lp = ___CAST(uint32_t *, ___BODY_AS(out_lens_u32, ___tU32VECTOR));
    return kont_spec_propose_tree_branches(hp, hist_len, max_w, min_n, max_b, tp, lp);
  }")
  (c-declare "static int32_t kont_engine_spec_verify_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ drafts_s32, uint32_t draft_len, int32_t det, ___SCMOBJ out_s32) {
    const int32_t *dp = ___CAST(const int32_t *, ___BODY_AS(drafts_s32, ___tS32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR));
    return kont_engine_spec_verify_step(eng, bc, seq, cur_pos, cur_tok, dp, draft_len, NULL, det, op);
  }")
  (c-declare "static int32_t kont_engine_spec_tree_verify_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32, uint32_t nb, uint32_t stride, int32_t det, int32_t collect_h, ___SCMOBJ out_s32, ___SCMOBJ win_s32, ___SCMOBJ out_h_u64) {
    const int32_t *bp = ___CAST(const int32_t *, ___BODY_AS(btoks_s32, ___tS32VECTOR));
    const uint32_t *lp = ___CAST(const uint32_t *, ___BODY_AS(blens_u32, ___tU32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR));
    int32_t *wp = ___CAST(int32_t *, ___BODY_AS(win_s32, ___tS32VECTOR));
    uint64_t *hp = ___CAST(uint64_t *, ___BODY_AS(out_h_u64, ___tU64VECTOR));
    return kont_engine_spec_tree_verify_step(eng, bc, seq, cur_pos, cur_tok, bp, lp, nb, stride, NULL, det, collect_h, op, wp, hp);
  }")
  (c-declare "static int32_t kont_engine_spec_tree_verify_masked_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32, uint32_t nb, uint32_t stride, kont_bitset_t *mask, int32_t det, int32_t collect_h, ___SCMOBJ out_s32, ___SCMOBJ win_s32, ___SCMOBJ out_h_u64) {
    const int32_t *bp = ___CAST(const int32_t *, ___BODY_AS(btoks_s32, ___tS32VECTOR));
    const uint32_t *lp = ___CAST(const uint32_t *, ___BODY_AS(blens_u32, ___tU32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR));
    int32_t *wp = ___CAST(int32_t *, ___BODY_AS(win_s32, ___tS32VECTOR));
    uint64_t *hp = ___CAST(uint64_t *, ___BODY_AS(out_h_u64, ___tU64VECTOR));
    return kont_engine_spec_tree_verify_step(eng, bc, seq, cur_pos, cur_tok, bp, lp, nb, stride, mask, det, collect_h, op, wp, hp);
  }")

  (c-declare "static int32_t kont_spec_wave_push_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t dl) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)), dl, NULL); }")
  (c-declare "static int32_t kont_spec_wave_push_masked_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t dl, kont_bitset_t *m) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)), dl, m); }")
  (c-declare "static int32_t kont_spec_wave_exec_s32_shim(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc, int32_t det, int32_t ch, ___SCMOBJ t, ___SCMOBJ c, ___SCMOBJ h) { return kont_spec_wave_exec(w, eng, bc, det, ch, ___CAST(int32_t*,___BODY_AS(t,___tS32VECTOR)), ___CAST(uint32_t*,___BODY_AS(c,___tU32VECTOR)), ___CAST(uint64_t*,___BODY_AS(h,___tU64VECTOR))); }")
  (c-declare "static int32_t kont_spec_wave_push_off_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR))+off, dl, NULL); }")
  (c-declare "static int32_t kont_spec_wave_push_off_masked_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR))+off, dl, m); }")
  (c-declare "static int32_t kont_batch_push_unmasked_ex_shim(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t tok, int32_t wl) { return kont_batch_push_ex(bc, seq, pos, tok, NULL, wl); }")
  (c-declare "static int32_t kont_lineage_pool_propose_ex_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32, uint32_t out_off, ___SCMOBJ meta_s32) {
    const int32_t *hp = ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)) + out_off;
    int32_t *mp = ___CAST(int32_t *, ___BODY_AS(meta_s32, ___tS32VECTOR));
    uint32_t mlen = 0u;
    int32_t fp = 0;
    int32_t dl = kont_lineage_pool_propose_ex(p, key, hp, hlen, max_w, min_n, op, &mlen, &fp);
    mp[0] = (int32_t)mlen;
    mp[1] = fp;
    return dl;
  }")
  (c-declare "static int32_t kont_lineage_pool_append_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ toks_s32, uint32_t n_toks, int32_t sep) {
    const int32_t *tp = ___CAST(const int32_t *, ___BODY_AS(toks_s32, ___tS32VECTOR));
    return kont_lineage_pool_append(p, key, tp, n_toks, sep);
  }")
  (c-declare "static int32_t kont_lineage_pool_propose_ngram_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32) {
    const int32_t *hp = ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR));
    int32_t *op = ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR));
    return kont_lineage_pool_propose_ngram(p, key, hp, hlen, max_w, min_n, op, NULL);
  }")
  (c-declare "static int32_t kont_lineage_pool_propose_tree_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, uint32_t max_b, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32) {
    const int32_t *hp = ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR));
    int32_t *tp = ___CAST(int32_t *, ___BODY_AS(btoks_s32, ___tS32VECTOR));
    uint32_t *lp = ___CAST(uint32_t *, ___BODY_AS(blens_u32, ___tU32VECTOR));
    return kont_lineage_pool_propose_tree(p, key, hp, hlen, max_w, min_n, max_b, tp, lp, NULL);
  }")

  (c-define-type kont_arena_t "kont_arena_t")
  (c-define-type kont_arena_t* (pointer kont_arena_t))
  (c-define-type kont_seq_t "kont_seq_t")
  (c-define-type kont_seq_t* (pointer kont_seq_t))
  (c-define-type kont_offload_seq_t "kont_offload_seq_t")
  (c-define-type kont_offload_seq_t* (pointer kont_offload_seq_t))
  (c-define-type kont_dfa_t "kont_dfa_t")
  (c-define-type kont_dfa_t* (pointer kont_dfa_t))
  (c-define-type kont_ring_t "kont_ring_t")
  (c-define-type kont_ring_t* (pointer kont_ring_t))
  (c-define-type kont_model_t "kont_model_t")
  (c-define-type kont_model_t* (pointer kont_model_t))
  (c-define-type kont_decode_ctx_t "kont_decode_ctx_t")
  (c-define-type kont_decode_ctx_t* (pointer kont_decode_ctx_t))
  (c-define-type kont_bitset_t "kont_bitset_t")
  (c-define-type kont_bitset_t* (pointer kont_bitset_t))
  (c-define-type kont_batch_ctx_t "kont_batch_ctx_t")
  (c-define-type kont_batch_ctx_t* (pointer kont_batch_ctx_t))
  (c-define-type kont_radix_t "kont_radix_t")
  (c-define-type kont_radix_t* (pointer kont_radix_t))
  (c-define-type kont_plas_t "kont_plas_t")
  (c-define-type kont_plas_t* (pointer kont_plas_t))
  (c-define-type kont_exec_ticket (struct "kont_exec_ticket"))
  (c-define-type kont_engine_t "kont_engine_t")
  (c-define-type kont_engine_t* (pointer kont_engine_t))
  (c-define-type kont_tokenizer_t "kont_tokenizer_t")
  (c-define-type kont_tokenizer_t* (pointer kont_tokenizer_t))
  (c-define-type kont_spec_wave_t "kont_spec_wave_t")
  (c-define-type kont_spec_wave_t* (pointer kont_spec_wave_t))
  (c-define-type kont_lineage_pool_t "kont_lineage_pool_t")
  (c-define-type kont_lineage_pool_t* (pointer kont_lineage_pool_t))

  (namespace ("tao3k/kontinuum/csrc/ffi#"
              c-kont-backend-kind
              c-kont-os-thread-bucket
              c-kont-hw-pcore-count
              c-kont-hw-ecore-count
              c-kont-hw-total-cores
              c-kont-hw-ram-mb
              c-kont-hw-cacheline-bytes
              c-kont-hw-l2-cache-kb
              c-kont-process-rss-kb
              c-kont-process-peak-rss-kb
              c-kont-dtype-name
              c-kont-dtype-parse
              c-kont-dtype-is-quantized
              c-kont-dtype-supports-0ulp
              c-kont-format-probe
              c-kont-format-parse
              c-kont-format-name
              c-kont-backend-parse
              c-kont-backend-name-of
              c-kont-backend-available
              c-kont-backend-device-name
              c-kont-backend-has-unified-memory
              c-kont-backend-working-set-mb
              c-kont-backend-verify-0ulp
              c-kont-backend-bench-bitset-152k
              c-kont-registry-kernel-count
              c-kont-registry-lookup-name
              c-kont-arena-create
              c-kont-arena-destroy
              c-kont-slab-alloc
              c-kont-slab-retain
              c-kont-slab-release
              c-kont-slab-refcount
              c-kont-slab-set-tier
              c-kont-slab-get-tier
              c-kont-slab-set-state-kind
              c-kont-slab-get-state-kind
              c-kont-arena-live-blocks
              c-kont-arena-peak-live-blocks
              c-kont-arena-cow-copy-blocks
              c-kont-arena-cow-copy-bytes
              c-kont-arena-reset-stats
              c-kont-arena-bench-cow-ops
              c-kont-seq-create
              c-kont-seq-fork
              c-kont-seq-fork-prefix
              c-kont-seq-clone-eager
              c-kont-seq-append-new-block
              c-kont-seq-ensure-writable-block
              c-kont-seq-block-count
              c-kont-seq-block-at
              c-kont-seq-release-all
              c-kont-seq-offload-to-dram
              c-kont-seq-reserve-for-restore
              c-kont-seq-copy-dram-into-reserved
              c-kont-seq-restore-from-dram
              c-kont-offload-seq-destroy
              c-kont-offload-seq-block-count
              c-kont-arena-dram-live-blocks
              c-kont-arena-offloaded-blocks
              c-kont-arena-restored-blocks
              c-kont-arena-set-dram-pool-config
              c-kont-arena-trim-dram-pool
              c-kont-arena-dram-pool-alloc-blocks
              c-kont-arena-dram-pool-free-blocks
              c-kont-arena-dram-pool-hits
              c-kont-arena-dram-pool-misses
              c-kont-verify-dram-pool-reuse-0ulp
              c-kont-bench-dram-pool-cycles
              c-kont-dfa-create
              c-kont-dfa-destroy
              c-kont-dfa-num-states
              c-kont-dfa-start-state
              c-kont-dfa-cached-masks
              c-kont-dfa-set-accept
              c-kont-dfa-set-trans
              c-kont-dfa-set-trans-range
              c-kont-dfa-is-accept
              c-kont-dfa-match-utf8
              c-kont-dfa-step-token
              c-kont-dfa-get-state-mask
              c-kont-ring-create
              c-kont-ring-destroy
              c-kont-ring-enqueue
              c-kont-ring-dequeue-checksum
              c-kont-ring-fence-epoch
              c-kont-ring-current-epoch
              c-kont-ring-bench-c
              c-kont-verify-batch-invariance-f32
              c-kont-verify-batch-gemm-invariance-f32
              c-kont-bitset-create
              c-kont-bitset-destroy
              c-kont-bitset-clear-all
              c-kont-bitset-set-all
              c-kont-bitset-allow
              c-kont-bitset-ban
              c-kont-bitset-intersect
              c-kont-bitset-popcount
              c-kont-bitset-bench-152k
              c-kont-model-create
              c-kont-model-load
              c-kont-model-destroy
              c-kont-model-kv-block-bytes
              c-kont-model-tokens-per-block
              c-kont-model-n-layers
              c-kont-model-hidden-dim
              c-kont-model-vocab-size
              c-kont-model-weight-dtype
              c-kont-model-state-kind
              c-kont-model-arch-name
              c-kont-model-has-qk-norm
              c-kont-model-save-safetensors
              c-kont-model-load-safetensors
              c-kont-verify-safetensors-roundtrip
              c-kont-model-save-gguf
              c-kont-verify-gguf-roundtrip
              c-kont-verify-qwen3-qk-norm-parity
              c-kont-decode-ctx-create
              c-kont-decode-ctx-destroy
              c-kont-model-decode-step
              c-kont-batch-ctx-create
              c-kont-batch-ctx-destroy
              c-kont-batch-reset
              c-kont-batch-push
              c-kont-batch-push-unmasked
              c-kont-batch-push-ex
              c-kont-batch-push-unmasked-ex
              c-kont-verify-selective-logits-0ulp
              c-kont-verify-dual-slot-logits-overlap-0ulp
              c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch
              c-kont-verify-two-tier-offload-0ulp
              c-kont-verify-async-prefetch-0ulp
              c-kont-batch-exec
              c-kont-batch-result-token
              c-kont-batch-size
              c-kont-verify-cow-tree-decode
              c-kont-verify-partial-block-cow-isolation
              c-kont-radix-create
              c-kont-radix-destroy
              c-kont-radix-insert
              c-kont-radix-lookup
              c-kont-radix-pin-ttl
              c-kont-radix-release
              c-kont-radix-evict-lru
              c-kont-radix-live-entries
              c-kont-plas-create
              c-kont-plas-destroy
              c-kont-plas-submit
              c-kont-plas-step
              c-kont-plas-last-picked-count
              c-kont-plas-last-picked-at
              c-kont-plas-bench-vs-fifo-x100
              c-kont-engine-create
              c-kont-engine-destroy
              c-kont-engine-backend-id
              c-kont-engine-backend-name
              c-kont-engine-device-name
              c-kont-engine-has-unified-memory
              c-kont-engine-working-set-mb
              c-kont-engine-supports-async-pipeline
              c-kont-engine-zero-copy-arena
              c-kont-engine-hotswap-plan
              c-kont-engine-active-plan-id
              c-kont-engine-active-plan-refcount
              c-kont-engine-ticket-backend
              c-kont-engine-ticket-slot
              c-kont-engine-ticket-queue
              c-kont-engine-ticket-epoch
              c-kont-engine-ticket-plan
              c-kont-engine-batch-submit-raw
              c-kont-engine-batch-await
              c-kont-engine-batch-exec
              c-kont-engine-inflight-slots
              c-kont-engine-batch-logits-fnv64
              c-kont-engine-batch-logits-equal
              c-kont-engine-gpu-timeline-reset
              c-kont-engine-gpu-cmd-count
              c-kont-engine-gpu-active-ms-total
              c-kont-engine-gpu-union-active-ms-total
              c-kont-engine-gpu-overlap-ms-total
              c-kont-engine-gpu-window-ms-total
              c-kont-engine-gpu-gap-ms-total
              c-kont-engine-gpu-host-wait-ms-total
              c-kont-engine-gpu-last-active-ms
              c-kont-engine-gpu-last-gap-ms
              c-kont-engine-lineage-gqa-batches
              c-kont-engine-lineage-slabs-saved
              c-kont-engine-lineage-kv-bytes-saved
              c-kont-verify-lineage-gqa-0ulp
              c-kont-tok-load
              c-kont-tok-destroy
              c-kont-tok-vocab-size
              c-kont-tok-eos-id
              c-kont-tok-encode-into-s32
              c-kont-tok-decode-piece
              c-kont-tok-filter-bitset-ban-substr
              c-kont-tok-filter-bitset-allow-ascii-sql
              c-kont-spec-propose-ngram-s32
              c-kont-spec-propose-tree-s32
              c-kont-engine-spec-verify-s32
              c-kont-engine-spec-tree-verify-s32
              c-kont-engine-spec-tree-verify-masked-s32
              c-kont-spec-wave-create
              c-kont-spec-wave-destroy
              c-kont-spec-wave-reset
              c-kont-spec-wave-push-s32
              c-kont-spec-wave-push-masked-s32
              c-kont-spec-wave-push-off-s32
              c-kont-spec-wave-push-off-masked-s32
              c-kont-spec-wave-exec-s32
              c-kont-verify-coalesced-spec-batch-parity
              c-kont-verify-speculative-cow-parity
              c-kont-verify-speculative-tree-cow-parity
              c-kont-verify-fused-swiglu-0ulp
              c-kont-verify-fused-qkv-0ulp
              c-kont-verify-q4-lm-head-vec4-0ulp
              c-kont-lineage-pool-create
              c-kont-lineage-pool-destroy
              c-kont-lineage-pool-clear-all
              c-kont-lineage-pool-evict
              c-kont-lineage-pool-append-s32
              c-kont-lineage-pool-propose-ex-s32
              c-kont-lineage-pool-propose-ngram-s32
              c-kont-lineage-pool-propose-tree-s32
              c-kont-lineage-pool-hits
              c-kont-lineage-pool-appends
              c-kont-lineage-pool-active-lineages
              c-kont-verify-lineage-pool-isolation-and-0ulp
              c-kont-sampler-uniform
              c-kont-sample-logits-f32
              c-kont-engine-sample-row-s32))

  (define c-kont-backend-kind (c-lambda () int "kont_backend_kind"))
  (define c-kont-os-thread-bucket (c-lambda () unsigned-int32 "kont_os_thread_bucket"))
  (define c-kont-hw-pcore-count (c-lambda () unsigned-int32 "kont_hw_pcore_count"))
  (define c-kont-hw-ecore-count (c-lambda () unsigned-int32 "kont_hw_ecore_count"))
  (define c-kont-hw-total-cores (c-lambda () unsigned-int32 "kont_hw_total_cores"))
  (define c-kont-hw-ram-mb (c-lambda () unsigned-int32 "kont_hw_ram_mb"))
  (define c-kont-hw-cacheline-bytes (c-lambda () unsigned-int32 "kont_hw_cacheline_bytes"))
  (define c-kont-hw-l2-cache-kb (c-lambda () unsigned-int32 "kont_hw_l2_cache_kb"))
  (define c-kont-process-rss-kb (c-lambda () unsigned-int64 "kont_process_rss_kb"))
  (define c-kont-process-peak-rss-kb (c-lambda () unsigned-int64 "kont_process_peak_rss_kb"))

  (define c-kont-dtype-name (c-lambda (int32) nonnull-char-string "kont_dtype_name_shim"))
  (define c-kont-dtype-parse (c-lambda (nonnull-char-string) int32 "kont_dtype_parse"))
  (define c-kont-dtype-is-quantized (c-lambda (int32) int32 "kont_dtype_is_quantized"))
  (define c-kont-dtype-supports-0ulp (c-lambda (int32) int32 "kont_dtype_supports_0ulp"))
  (define c-kont-format-probe (c-lambda (nonnull-char-string) int32 "kont_format_probe"))
  (define c-kont-format-parse (c-lambda (nonnull-char-string) int32 "kont_format_parse"))
  (define c-kont-format-name (c-lambda (int32) nonnull-char-string "kont_format_name_shim"))

  (define c-kont-backend-parse (c-lambda (nonnull-char-string) int32 "kont_backend_parse"))
  (define c-kont-backend-name-of (c-lambda (int32) nonnull-char-string "kont_backend_name_of_shim"))
  (define c-kont-backend-available (c-lambda (nonnull-char-string) int32 "kont_backend_available"))
  (define c-kont-backend-device-name (c-lambda (nonnull-char-string) nonnull-char-string "kont_backend_device_name_shim"))
  (define c-kont-backend-has-unified-memory (c-lambda (nonnull-char-string) int32 "kont_backend_has_unified_memory"))
  (define c-kont-backend-working-set-mb (c-lambda (nonnull-char-string) unsigned-int32 "kont_backend_working_set_mb"))
  (define c-kont-backend-verify-0ulp (c-lambda (nonnull-char-string int32 int32 unsigned-int32 unsigned-int32) int32 "kont_backend_verify_0ulp"))
  (define c-kont-backend-bench-bitset-152k (c-lambda (nonnull-char-string unsigned-int32 unsigned-int32) unsigned-int64 "kont_backend_bench_bitset_152k"))
  (define c-kont-registry-kernel-count (c-lambda (int32) unsigned-int32 "kont_registry_kernel_count"))
  (define c-kont-registry-lookup-name (c-lambda (int32 int32 int32 int32 int32 int32 unsigned-int32) nonnull-char-string "kont_registry_lookup_name_shim"))

  (define c-kont-arena-create (c-lambda (unsigned-int32 unsigned-int32) kont_arena_t* "kont_arena_create"))
  (define c-kont-arena-destroy (c-lambda (kont_arena_t*) void "kont_arena_destroy"))
  (define c-kont-slab-alloc (c-lambda (kont_arena_t*) int32 "kont_slab_alloc"))
  (define c-kont-slab-retain (c-lambda (kont_arena_t* int32) int32 "kont_slab_retain"))
  (define c-kont-slab-release (c-lambda (kont_arena_t* int32) int32 "kont_slab_release"))
  (define c-kont-slab-refcount (c-lambda (kont_arena_t* int32) unsigned-int32 "kont_slab_refcount"))
  (define c-kont-slab-set-tier (c-lambda (kont_arena_t* int32 int32) int32 "kont_slab_set_tier"))
  (define c-kont-slab-get-tier (c-lambda (kont_arena_t* int32) int32 "kont_slab_get_tier"))
  (define c-kont-slab-set-state-kind (c-lambda (kont_arena_t* int32 int32) int32 "kont_slab_set_state_kind"))
  (define c-kont-slab-get-state-kind (c-lambda (kont_arena_t* int32) int32 "kont_slab_get_state_kind"))
  (define c-kont-arena-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_live_blocks"))
  (define c-kont-arena-peak-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_peak_live_blocks"))
  (define c-kont-arena-cow-copy-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_cow_copy_blocks"))
  (define c-kont-arena-cow-copy-bytes (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_cow_copy_bytes"))
  (define c-kont-arena-reset-stats (c-lambda (kont_arena_t*) void "kont_arena_reset_stats"))
  (define c-kont-arena-bench-cow-ops (c-lambda (unsigned-int32) unsigned-int64 "kont_arena_bench_cow_ops"))

  (define c-kont-seq-create (c-lambda (kont_arena_t* unsigned-int32) kont_seq_t* "kont_seq_create"))
  (define c-kont-seq-fork (c-lambda (kont_seq_t*) kont_seq_t* "kont_seq_fork"))
  (define c-kont-seq-fork-prefix (c-lambda (kont_seq_t* unsigned-int32) kont_seq_t* "kont_seq_fork_prefix"))
  (define c-kont-seq-clone-eager (c-lambda (kont_seq_t*) kont_seq_t* "kont_seq_clone_eager"))
  (define c-kont-seq-append-new-block (c-lambda (kont_seq_t*) int32 "kont_seq_append_new_block"))
  (define c-kont-seq-ensure-writable-block (c-lambda (kont_seq_t* unsigned-int32) int32 "kont_seq_ensure_writable_block"))
  (define c-kont-seq-block-count (c-lambda (kont_seq_t*) unsigned-int32 "kont_seq_block_count"))
  (define c-kont-seq-block-at (c-lambda (kont_seq_t* unsigned-int32) int32 "kont_seq_block_at"))
  (define c-kont-seq-release-all (c-lambda (kont_seq_t*) int32 "kont_seq_release_all"))
  (define c-kont-seq-offload-to-dram (c-lambda (kont_seq_t*) kont_offload_seq_t* "kont_seq_offload_to_dram"))
  (define c-kont-seq-reserve-for-restore (c-lambda (kont_arena_t* kont_offload_seq_t* unsigned-int32) kont_seq_t* "kont_seq_reserve_for_restore"))
  (define c-kont-seq-copy-dram-into-reserved (c-lambda (kont_seq_t* kont_offload_seq_t*) int32 "kont_seq_copy_dram_into_reserved"))
  (define c-kont-seq-restore-from-dram (c-lambda (kont_arena_t* kont_offload_seq_t* unsigned-int32) kont_seq_t* "kont_seq_restore_from_dram"))
  (define c-kont-offload-seq-destroy (c-lambda (kont_offload_seq_t*) void "kont_offload_seq_destroy"))
  (define c-kont-offload-seq-block-count (c-lambda (kont_offload_seq_t*) unsigned-int32 "kont_offload_seq_block_count"))
  (define c-kont-arena-dram-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_live_blocks"))
  (define c-kont-arena-offloaded-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_offloaded_blocks"))
  (define c-kont-arena-restored-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_restored_blocks"))
  (define c-kont-arena-set-dram-pool-config (c-lambda (kont_arena_t* int32 unsigned-int32) void "kont_arena_set_dram_pool_config"))
  (define c-kont-arena-trim-dram-pool (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_trim_dram_pool"))
  (define c-kont-arena-dram-pool-alloc-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_pool_alloc_blocks"))
  (define c-kont-arena-dram-pool-free-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_pool_free_blocks"))
  (define c-kont-arena-dram-pool-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_pool_hits"))
  (define c-kont-arena-dram-pool-misses (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_pool_misses"))
  (define c-kont-verify-dram-pool-reuse-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_dram_pool_reuse_0ulp"))
  (define c-kont-bench-dram-pool-cycles (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 int32) unsigned-int64 "kont_bench_dram_pool_cycles"))

  (define c-kont-dfa-create (c-lambda (unsigned-int32 int32) kont_dfa_t* "kont_dfa_create"))
  (define c-kont-dfa-destroy (c-lambda (kont_dfa_t*) void "kont_dfa_destroy"))
  (define c-kont-dfa-num-states (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_num_states"))
  (define c-kont-dfa-start-state (c-lambda (kont_dfa_t*) int32 "kont_dfa_start_state"))
  (define c-kont-dfa-cached-masks (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_cached_masks"))
  (define c-kont-dfa-set-accept (c-lambda (kont_dfa_t* int32 int32) void "kont_dfa_set_accept"))
  (define c-kont-dfa-set-trans (c-lambda (kont_dfa_t* int32 unsigned-int32 int32) void "kont_dfa_set_trans"))
  (define c-kont-dfa-set-trans-range (c-lambda (kont_dfa_t* int32 unsigned-int32 unsigned-int32 int32) void "kont_dfa_set_trans_range"))
  (define c-kont-dfa-is-accept (c-lambda (kont_dfa_t* int32) int32 "kont_dfa_is_accept"))
  (define c-kont-dfa-match-utf8 (c-lambda (kont_dfa_t* UTF-8-string) int32 "kont_dfa_match_utf8"))
  (define c-kont-dfa-step-token (c-lambda (kont_dfa_t* kont_tokenizer_t* int32 int32) int32 "kont_dfa_step_token"))
  (define c-kont-dfa-get-state-mask (c-lambda (kont_dfa_t* kont_tokenizer_t* unsigned-int32 int32) kont_bitset_t* "kont_dfa_get_state_mask"))

  (define c-kont-ring-create (c-lambda (unsigned-int32) kont_ring_t* "kont_ring_create"))
  (define c-kont-ring-destroy (c-lambda (kont_ring_t*) void "kont_ring_destroy"))
  (define c-kont-ring-enqueue (c-lambda (kont_ring_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_ring_enqueue"))
  (define c-kont-ring-dequeue-checksum (c-lambda (kont_ring_t*) int64 "kont_ring_dequeue_checksum"))
  (define c-kont-ring-fence-epoch (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_fence_epoch"))
  (define c-kont-ring-current-epoch (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_current_epoch"))
  (define c-kont-ring-bench-c (c-lambda (unsigned-int32) unsigned-int64 "kont_ring_bench_c"))

  (define c-kont-verify-batch-invariance-f32 (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_batch_invariance_f32"))
  (define c-kont-verify-batch-gemm-invariance-f32 (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_batch_gemm_invariance_f32"))

  (define c-kont-bitset-create (c-lambda (unsigned-int32) kont_bitset_t* "kont_bitset_create"))
  (define c-kont-bitset-destroy (c-lambda (kont_bitset_t*) void "kont_bitset_destroy"))
  (define c-kont-bitset-clear-all (c-lambda (kont_bitset_t*) void "kont_bitset_clear_all"))
  (define c-kont-bitset-set-all (c-lambda (kont_bitset_t*) void "kont_bitset_set_all"))
  (define c-kont-bitset-allow (c-lambda (kont_bitset_t* unsigned-int32) void "kont_bitset_allow"))
  (define c-kont-bitset-ban (c-lambda (kont_bitset_t* unsigned-int32) void "kont_bitset_ban"))
  (define c-kont-bitset-intersect (c-lambda (kont_bitset_t* kont_bitset_t* kont_bitset_t*) void "kont_bitset_intersect"))
  (define c-kont-bitset-popcount (c-lambda (kont_bitset_t*) unsigned-int32 "kont_bitset_popcount"))
  (define c-kont-bitset-bench-152k (c-lambda (unsigned-int32) unsigned-int64 "kont_bitset_bench_152k"))

  (define c-kont-model-create
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64)
              kont_model_t* "kont_model_create"))
  (define c-kont-model-load
    (c-lambda (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32)
              kont_model_t* "kont_model_load"))
  (define c-kont-model-destroy (c-lambda (kont_model_t*) void "kont_model_destroy"))
  (define c-kont-model-kv-block-bytes (c-lambda (kont_model_t*) unsigned-int32 "kont_model_kv_block_bytes"))
  (define c-kont-model-tokens-per-block (c-lambda (kont_model_t*) unsigned-int32 "kont_model_tokens_per_block"))
  (define c-kont-model-n-layers (c-lambda (kont_model_t*) unsigned-int32 "kont_model_n_layers"))
  (define c-kont-model-hidden-dim (c-lambda (kont_model_t*) unsigned-int32 "kont_model_hidden_dim"))
  (define c-kont-model-vocab-size (c-lambda (kont_model_t*) unsigned-int32 "kont_model_vocab_size"))
  (define c-kont-model-weight-dtype (c-lambda (kont_model_t*) unsigned-int32 "kont_model_weight_dtype"))
  (define c-kont-model-state-kind (c-lambda (kont_model_t*) unsigned-int32 "kont_model_state_kind"))
  (define c-kont-model-arch-name (c-lambda (kont_model_t*) nonnull-char-string "kont_model_arch_name_shim"))
  (define c-kont-model-has-qk-norm (c-lambda (kont_model_t*) unsigned-int32 "kont_model_has_qk_norm"))
  (define c-kont-model-save-safetensors (c-lambda (kont_model_t* nonnull-char-string) int32 "kont_model_save_safetensors"))
  (define c-kont-model-load-safetensors
    (c-lambda (nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
              kont_model_t* "kont_model_load_safetensors"))
  (define c-kont-verify-safetensors-roundtrip (c-lambda (nonnull-char-string) int32 "kont_verify_safetensors_roundtrip"))
  (define c-kont-model-save-gguf (c-lambda (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_gguf"))
  (define c-kont-verify-gguf-roundtrip (c-lambda (nonnull-char-string int32) int32 "kont_verify_gguf_roundtrip"))
  (define c-kont-verify-qwen3-qk-norm-parity (c-lambda (nonnull-char-string) int32 "kont_verify_qwen3_qk_norm_parity"))

  (define c-kont-decode-ctx-create (c-lambda (kont_model_t* unsigned-int32) kont_decode_ctx_t* "kont_decode_ctx_create"))
  (define c-kont-decode-ctx-destroy (c-lambda (kont_decode_ctx_t*) void "kont_decode_ctx_destroy"))
  (define c-kont-model-decode-step
    (c-lambda (kont_model_t* kont_decode_ctx_t* kont_seq_t*
               unsigned-int32 int32 unsigned-int64)
              int32 "kont_model_decode_step"))

  (define c-kont-batch-ctx-create (c-lambda (kont_model_t* unsigned-int32 unsigned-int32) kont_batch_ctx_t* "kont_batch_ctx_create"))
  (define c-kont-batch-ctx-destroy (c-lambda (kont_batch_ctx_t*) void "kont_batch_ctx_destroy"))
  (define c-kont-batch-reset (c-lambda (kont_batch_ctx_t*) void "kont_batch_reset"))
  (define c-kont-batch-push (c-lambda (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 kont_bitset_t*) int32 "kont_batch_push"))
  (define c-kont-batch-push-unmasked (c-lambda (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32) int32 "kont_batch_push_unmasked_shim"))
  (define c-kont-batch-push-ex (c-lambda (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 kont_bitset_t* int32) int32 "kont_batch_push_ex"))
  (define c-kont-batch-push-unmasked-ex (c-lambda (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 int32) int32 "kont_batch_push_unmasked_ex_shim"))
  (define c-kont-verify-selective-logits-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_selective_logits_0ulp"))
  (define c-kont-verify-dual-slot-logits-overlap-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_dual_slot_logits_overlap_0ulp"))
  (define c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch (c-lambda (nonnull-char-string) int32 "kont_verify_adaptive_chunk_0ulp_and_lazy_scratch"))
  (define c-kont-verify-two-tier-offload-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_two_tier_offload_0ulp"))
  (define c-kont-verify-async-prefetch-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_async_prefetch_0ulp"))
  (define c-kont-batch-exec (c-lambda (kont_model_t* kont_batch_ctx_t* int32) int32 "kont_batch_exec"))
  (define c-kont-batch-result-token (c-lambda (kont_batch_ctx_t* unsigned-int32) int32 "kont_batch_result_token"))
  (define c-kont-batch-size (c-lambda (kont_batch_ctx_t*) unsigned-int32 "kont_batch_size"))
  (define c-kont-verify-cow-tree-decode (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_cow_tree_decode"))
  (define c-kont-verify-partial-block-cow-isolation (c-lambda () int32 "kont_verify_partial_block_cow_isolation"))

  (define c-kont-radix-create (c-lambda (kont_arena_t* unsigned-int32) kont_radix_t* "kont_radix_create"))
  (define c-kont-radix-destroy (c-lambda (kont_radix_t*) void "kont_radix_destroy"))
  (define c-kont-radix-insert (c-lambda (kont_radix_t* unsigned-int64 int32 unsigned-int64) int32 "kont_radix_insert"))
  (define c-kont-radix-lookup (c-lambda (kont_radix_t* unsigned-int64 unsigned-int64) int32 "kont_radix_lookup"))
  (define c-kont-radix-pin-ttl (c-lambda (kont_radix_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_radix_pin_ttl"))
  (define c-kont-radix-release (c-lambda (kont_radix_t* unsigned-int64) int32 "kont_radix_release"))
  (define c-kont-radix-evict-lru (c-lambda (kont_radix_t* unsigned-int64 unsigned-int32) unsigned-int32 "kont_radix_evict_lru"))
  (define c-kont-radix-live-entries (c-lambda (kont_radix_t*) unsigned-int32 "kont_radix_live_entries"))

  (define c-kont-plas-create (c-lambda (unsigned-int32) kont_plas_t* "kont_plas_create"))
  (define c-kont-plas-destroy (c-lambda (kont_plas_t*) void "kont_plas_destroy"))
  (define c-kont-plas-submit (c-lambda (kont_plas_t* unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_plas_submit"))
  (define c-kont-plas-step (c-lambda (kont_plas_t* unsigned-int32 int32) int32 "kont_plas_step"))
  (define c-kont-plas-last-picked-count (c-lambda (kont_plas_t*) unsigned-int32 "kont_plas_last_picked_count"))
  (define c-kont-plas-last-picked-at (c-lambda (kont_plas_t* unsigned-int32) unsigned-int32 "kont_plas_last_picked_at"))
  (define c-kont-plas-bench-vs-fifo-x100 (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_plas_bench_vs_fifo_x100"))

  (define c-kont-engine-create
    (c-lambda (nonnull-char-string kont_model_t* kont_arena_t* unsigned-int32 unsigned-int32)
              kont_engine_t* "kont_engine_create"))
  (define c-kont-engine-destroy (c-lambda (kont_engine_t*) void "kont_engine_destroy"))
  (define c-kont-engine-backend-id (c-lambda (kont_engine_t*) int32 "kont_engine_backend_id"))
  (define c-kont-engine-backend-name (c-lambda (kont_engine_t*) nonnull-char-string "kont_engine_backend_name_shim"))
  (define c-kont-engine-device-name (c-lambda (kont_engine_t*) nonnull-char-string "kont_engine_device_name_shim"))
  (define c-kont-engine-has-unified-memory (c-lambda (kont_engine_t*) int32 "kont_engine_has_unified_memory"))
  (define c-kont-engine-working-set-mb (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_working_set_mb"))
  (define c-kont-engine-supports-async-pipeline (c-lambda (kont_engine_t*) int32 "kont_engine_supports_async_pipeline"))
  (define c-kont-engine-zero-copy-arena (c-lambda (kont_engine_t*) int32 "kont_engine_zero_copy_arena"))
  (define c-kont-engine-hotswap-plan (c-lambda (kont_engine_t* int32 int32) int32 "kont_engine_hotswap_plan"))
  (define c-kont-engine-active-plan-id (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_id"))
  (define c-kont-engine-active-plan-refcount (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_refcount"))
  (define c-kont-engine-ticket-backend (c-lambda (kont_exec_ticket) int32 "___return(___arg1.backend_id);"))
  (define c-kont-engine-ticket-slot (c-lambda (kont_exec_ticket) int32 "___return(___arg1.slot_id);"))
  (define c-kont-engine-ticket-queue (c-lambda (kont_exec_ticket) unsigned-int64 "___return(___arg1.queue_instance);"))
  (define c-kont-engine-ticket-epoch (c-lambda (kont_exec_ticket) unsigned-int64 "___return(___arg1.submit_epoch);"))
  (define c-kont-engine-ticket-plan (c-lambda (kont_exec_ticket) unsigned-int64 "___return(___arg1.plan_id);"))
  (define c-kont-engine-batch-submit-raw
    (c-lambda (kont_engine_t* kont_batch_ctx_t* int32 int32) kont_exec_ticket "kont_engine_submit_ticket"))
  (define c-kont-engine-batch-await
    (c-lambda (kont_engine_t* kont_exec_ticket kont_batch_ctx_t*) int32 "kont_engine_await_ticket"))
  (define c-kont-engine-batch-exec
    (c-lambda (kont_engine_t* kont_batch_ctx_t* int32 int32) int32 "kont_engine_batch_exec"))
  (define c-kont-engine-inflight-slots (c-lambda (kont_engine_t*) int32 "kont_engine_inflight_slots"))
  (define c-kont-engine-batch-logits-fnv64 (c-lambda (kont_engine_t* unsigned-int32) unsigned-int64 "kont_engine_batch_logits_fnv64"))
  (define c-kont-engine-batch-logits-equal (c-lambda (kont_engine_t* unsigned-int32 unsigned-int32) int32 "kont_engine_batch_logits_equal"))
  (define c-kont-engine-gpu-timeline-reset (c-lambda (kont_engine_t*) void "kont_engine_gpu_timeline_reset"))
  (define c-kont-engine-gpu-cmd-count (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_gpu_cmd_count"))
  (define c-kont-engine-gpu-active-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_active_ms_total"))
  (define c-kont-engine-gpu-union-active-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_union_active_ms_total"))
  (define c-kont-engine-gpu-overlap-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_overlap_ms_total"))
  (define c-kont-engine-gpu-window-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_window_ms_total"))
  (define c-kont-engine-gpu-gap-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_gap_ms_total"))
  (define c-kont-engine-gpu-host-wait-ms-total (c-lambda (kont_engine_t*) double "kont_engine_gpu_host_wait_ms_total"))
  (define c-kont-engine-gpu-last-active-ms (c-lambda (kont_engine_t*) double "kont_engine_gpu_last_active_ms"))
  (define c-kont-engine-gpu-last-gap-ms (c-lambda (kont_engine_t*) double "kont_engine_gpu_last_gap_ms"))
  (define c-kont-engine-lineage-gqa-batches (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_lineage_gqa_batches"))
  (define c-kont-engine-lineage-slabs-saved (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_lineage_slabs_saved"))
  (define c-kont-engine-lineage-kv-bytes-saved (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_lineage_kv_bytes_saved"))
  (define c-kont-verify-lineage-gqa-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_lineage_gqa_0ulp"))

  (define c-kont-tok-load (c-lambda (nonnull-char-string) kont_tokenizer_t* "kont_tok_load"))
  (define c-kont-tok-destroy (c-lambda (kont_tokenizer_t*) void "kont_tok_destroy"))
  (define c-kont-tok-vocab-size (c-lambda (kont_tokenizer_t*) unsigned-int32 "kont_tok_vocab_size"))
  (define c-kont-tok-eos-id (c-lambda (kont_tokenizer_t*) int32 "kont_tok_eos_id"))
  (define c-kont-tok-encode-into-s32 (c-lambda (kont_tokenizer_t* nonnull-char-string scheme-object int32) int32 "kont_tok_encode_s32vec_shim"))
  (define c-kont-tok-decode-piece (c-lambda (kont_tokenizer_t* int32) nonnull-char-string "kont_tok_decode_piece_shim"))
  (define c-kont-tok-filter-bitset-ban-substr (c-lambda (kont_tokenizer_t* kont_bitset_t* nonnull-char-string) unsigned-int32 "kont_tok_filter_bitset_ban_substr"))
  (define c-kont-tok-filter-bitset-allow-ascii-sql (c-lambda (kont_tokenizer_t* kont_bitset_t*) unsigned-int32 "kont_tok_filter_bitset_allow_ascii_sql"))
  (define c-kont-spec-propose-ngram-s32 (c-lambda (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_spec_propose_s32_shim"))
  (define c-kont-spec-propose-tree-s32 (c-lambda (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_spec_propose_tree_s32_shim"))
  (define c-kont-engine-spec-verify-s32 (c-lambda (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 int32 scheme-object) int32 "kont_engine_spec_verify_s32_shim"))
  (define c-kont-engine-spec-tree-verify-s32 (c-lambda (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object scheme-object unsigned-int32 unsigned-int32 int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_spec_tree_verify_s32_shim"))
  (define c-kont-engine-spec-tree-verify-masked-s32 (c-lambda (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_spec_tree_verify_masked_s32_shim"))
  (define c-kont-spec-wave-create (c-lambda (unsigned-int32 unsigned-int32) kont_spec_wave_t* "kont_spec_wave_create"))
  (define c-kont-spec-wave-destroy (c-lambda (kont_spec_wave_t*) void "kont_spec_wave_destroy"))
  (define c-kont-spec-wave-reset (c-lambda (kont_spec_wave_t*) void "kont_spec_wave_reset"))
  (define c-kont-spec-wave-push-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32) int32 "kont_spec_wave_push_s32_shim"))
  (define c-kont-spec-wave-push-masked-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 kont_bitset_t*) int32 "kont_spec_wave_push_masked_s32_shim"))
  (define c-kont-spec-wave-push-off-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32) int32 "kont_spec_wave_push_off_s32_shim"))
  (define c-kont-spec-wave-push-off-masked-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t*) int32 "kont_spec_wave_push_off_masked_s32_shim"))
  (define c-kont-spec-wave-exec-s32 (c-lambda (kont_spec_wave_t* kont_engine_t* kont_batch_ctx_t* int32 int32 scheme-object scheme-object scheme-object) int32 "kont_spec_wave_exec_s32_shim"))
  (define c-kont-verify-coalesced-spec-batch-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_coalesced_spec_batch_parity"))
  (define c-kont-verify-speculative-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_cow_parity"))
  (define c-kont-verify-speculative-tree-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_tree_cow_parity"))
  (define c-kont-verify-fused-swiglu-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_swiglu_0ulp"))
  (define c-kont-verify-fused-qkv-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_qkv_0ulp"))
  (define c-kont-verify-q4-lm-head-vec4-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_q4_lm_head_vec4_0ulp"))
  (define c-kont-lineage-pool-create (c-lambda (unsigned-int32 unsigned-int32) kont_lineage_pool_t* "kont_lineage_pool_create"))
  (define c-kont-lineage-pool-destroy (c-lambda (kont_lineage_pool_t*) void "kont_lineage_pool_destroy"))
  (define c-kont-lineage-pool-clear-all (c-lambda (kont_lineage_pool_t*) void "kont_lineage_pool_clear_all"))
  (define c-kont-lineage-pool-evict (c-lambda (kont_lineage_pool_t* unsigned-int64) void "kont_lineage_pool_evict"))
  (define c-kont-lineage-pool-append-s32 (c-lambda (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 int32) int32 "kont_lineage_pool_append_s32_shim"))
  (define c-kont-lineage-pool-propose-ex-s32 (c-lambda (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 scheme-object) int32 "kont_lineage_pool_propose_ex_s32_shim"))
  (define c-kont-lineage-pool-propose-ngram-s32 (c-lambda (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_lineage_pool_propose_ngram_s32_shim"))
  (define c-kont-lineage-pool-propose-tree-s32 (c-lambda (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_lineage_pool_propose_tree_s32_shim"))
  (define c-kont-lineage-pool-hits (c-lambda (kont_lineage_pool_t*) unsigned-int64 "kont_lineage_pool_hits"))
  (define c-kont-lineage-pool-appends (c-lambda (kont_lineage_pool_t*) unsigned-int64 "kont_lineage_pool_appends"))
  (define c-kont-lineage-pool-active-lineages (c-lambda (kont_lineage_pool_t*) unsigned-int32 "kont_lineage_pool_active_lineages"))
  (define c-kont-verify-lineage-pool-isolation-and-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_lineage_pool_isolation_and_0ulp"))
  (define c-kont-sampler-uniform (c-lambda (unsigned-int64 unsigned-int32) double "kont_sampler_uniform"))
  (define c-kont-sample-logits-f32 (c-lambda (scheme-object unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_sample_logits_f32_shim"))
  (define c-kont-engine-sample-row-s32 (c-lambda (kont_engine_t* unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_s32_shim")))

(def (c-kont-metal-available)
  (c-kont-backend-available "metal"))

;; On success Gambit owns a by-value ticket independent of the reusable backend slot.
(def (c-kont-engine-batch-submit-async engine batch deterministic logits)
  (let ((ticket (c-kont-engine-batch-submit-raw engine batch deterministic logits)))
    (and (>= (c-kont-engine-ticket-slot ticket) 0) ticket)))

;; Lock-free, thread-safe stateless BPE encode into a fresh Scheme vector (single C call).
(def (c-kont-tok-encode-vector tok text)
  (let* ((cap (max 256 (+ (* 4 (string-length text)) 32)))
         (buf (make-s32vector cap 0))
         (n (c-kont-tok-encode-into-s32 tok text buf cap))
         (out (make-vector n 0)))
    (let loop ((i 0))
      (when (fx< i n)
        (vector-set! out i (s32vector-ref buf i))
        (loop (fx+ i 1))))
    out))
