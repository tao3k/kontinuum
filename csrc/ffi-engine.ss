;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Inference Engine, Model/Format/Backend Registry, Stateless BPE
;;; Tokenizer, Speculative COW Tree/Wave, Lineage Pool, and Deterministic
;;; Multi-Mode Sampler FFI bindings (ADR-0006, ADR-0008, ADR-0013 Stage 1B).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(export
  ;; Dtype, Format, Backend & 6-Tuple Kernel Registry
  c-kont-dtype-name c-kont-dtype-parse c-kont-dtype-is-quantized c-kont-dtype-supports-0ulp
  c-kont-format-probe c-kont-format-parse c-kont-format-name
  c-kont-backend-parse c-kont-backend-name-of c-kont-backend-available
  c-kont-backend-device-name c-kont-backend-has-unified-memory c-kont-backend-working-set-mb
  c-kont-backend-verify-0ulp c-kont-backend-bench-bitset-152k
  c-kont-registry-kernel-count c-kont-registry-lookup-name
  ;; Universal Model & Batch Staging
  c-kont-model-create c-kont-model-load c-kont-model-destroy
  c-kont-model-kv-block-bytes c-kont-kv-slot-bytes c-kont-mla-slot-bytes
  c-kont-model-kv-dtype c-kont-model-set-kv-dtype
  c-kont-model-create-mla-moe c-kont-model-create-gqa-moe
  c-kont-model-mla-latent-dim c-kont-model-mla-sparse-topk-blocks
  c-kont-model-set-mla-sparse-topk-blocks c-kont-model-moe-routing-kind
  c-kont-model-set-moe-routing-kind
  c-kont-model-n-routed-experts c-kont-model-n-experts-per-tok
  c-kont-model-tokens-per-block c-kont-model-n-layers
  c-kont-model-hidden-dim c-kont-model-vocab-size c-kont-model-weight-dtype
  c-kont-model-state-kind c-kont-model-prefix-align-pos
  c-kont-model-prefix-keep-blocks c-kont-model-prefix-publish-tokens
  c-kont-model-arch-name c-kont-model-name c-kont-model-has-qk-norm
  c-kont-model-save-safetensors c-kont-model-load-safetensors c-kont-verify-safetensors-roundtrip
  c-kont-model-save-gguf c-kont-verify-gguf-roundtrip c-kont-verify-qwen3-qk-norm-parity
  c-kont-verify-multiarch-qwen3-llama3-0ulp c-kont-verify-kv-quant-0ulp
  c-kont-verify-mla-moe-0ulp c-kont-verify-mla-moe-gguf-0ulp c-kont-model-save-safetensors-dir c-kont-verify-mla-moe-safetensors-0ulp
  c-kont-model-save-safetensors-fp8-block-dir c-kont-verify-fp8-block-scale-0ulp c-kont-bench-mla-moe-ms c-kont-emit-mla-moe-e2e-fixture c-kont-emit-multiarch-e2e-fixture
  c-kont-model-create-hybrid-ssm c-kont-model-ssm-n-heads c-kont-model-ssm-head-k-dim c-kont-model-ssm-head-v-dim c-kont-model-ssm-conv-kernel c-kont-model-ssm-n-layers
  c-kont-model-layer-kind c-kont-model-ssm-snapshot-bytes c-kont-verify-hybrid-ssm-0ulp c-kont-verify-hybrid-ssm-gguf-0ulp c-kont-verify-hybrid-ssm-spec-0ulp c-kont-verify-hybrid-ssm-safetensors-0ulp
  c-kont-model-save-hybrid-ssm-safetensors-dir c-kont-bench-hybrid-ssm-spec-ms c-kont-emit-hybrid-ssm-e2e-fixture c-kont-model-save-hybrid-ssm-fp8-block-dir c-kont-verify-hybrid-ssm-fp8-block-0ulp
  c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture c-kont-model-save-mxfp4-safetensors-dir c-kont-verify-mxfp4-e2e-0ulp c-kont-emit-mxfp4-e2e-fixture
  c-kont-decode-ctx-create c-kont-decode-ctx-destroy c-kont-model-decode-step
  c-kont-batch-ctx-create c-kont-batch-ctx-destroy c-kont-batch-reset
  c-kont-batch-push c-kont-batch-push-unmasked
  c-kont-batch-push-ex c-kont-batch-push-unmasked-ex
  c-kont-verify-selective-logits-0ulp c-kont-verify-dual-slot-logits-overlap-0ulp
  c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch c-kont-verify-two-tier-offload-0ulp
  c-kont-verify-async-prefetch-0ulp
  c-kont-batch-exec c-kont-batch-result-token c-kont-batch-size
  c-kont-verify-cow-tree-decode c-kont-verify-partial-block-cow-isolation
  ;; Unified Backend-Agnostic Inference Engine
  c-kont-engine-create c-kont-engine-destroy c-kont-engine-backend-id
  c-kont-engine-backend-name c-kont-engine-device-name
  c-kont-engine-has-unified-memory c-kont-engine-working-set-mb
  c-kont-engine-supports-async-pipeline c-kont-engine-zero-copy-arena
  c-kont-engine-hotswap-plan c-kont-engine-active-plan-id c-kont-engine-active-plan-refcount
  c-kont-engine-ticket-backend c-kont-engine-ticket-slot c-kont-engine-ticket-queue
  c-kont-engine-ticket-epoch c-kont-engine-ticket-plan
  c-kont-engine-batch-submit-async c-kont-engine-batch-await c-kont-engine-batch-exec
  c-kont-engine-set-wake-fd c-kont-engine-ticket-status
  c-kont-linear-resolve-det-flag c-kont-linear-active-provider-name
  c-kont-linear-active-is-0ulp c-kont-linear-backend-self-test
  c-kont-linear-mps-register-external c-kont-linear-mps-unregister-external
  c-kont-linear-mps-dispatch-count c-kont-linear-mps-fallback-count c-kont-linear-mps-reset-stats
  c-kont-linear-mps-verify-and-bench-f64 c-kont-linear-mps-bench-real-model-f64
  c-kont-model-spec-attn-kind c-kont-model-spec-ffn-kind
  c-kont-model-spec-layer-op-count c-kont-model-spec-model-digest
  c-kont-model-spec-model-summary c-kont-model-spec-self-test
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
  ;; Speculative COW Tree/Wave, Lineage Pool & Deterministic Multi-Mode Sampler
  c-kont-spec-propose-ngram-s32 c-kont-spec-propose-tree-s32
  c-kont-engine-spec-verify-s32 c-kont-engine-spec-tree-verify-s32
  c-kont-engine-spec-tree-verify-masked-s32
  c-kont-spec-wave-create c-kont-spec-wave-destroy c-kont-spec-wave-reset
  c-kont-spec-wave-push-s32 c-kont-spec-wave-push-masked-s32
  c-kont-spec-wave-push-off-s32 c-kont-spec-wave-push-off-masked-s32
  c-kont-spec-wave-push-coexec-s32
  c-kont-spec-wave-push-coexec-ex-s32
  c-kont-spec-wave-exec-s32 c-kont-spec-wave-exec-ex-s32
  c-kont-verify-coalesced-spec-batch-parity c-kont-verify-spec-coexec-dfa-sampling-0ulp
  c-kont-verify-speculative-cow-parity
  c-kont-verify-speculative-tree-cow-parity c-kont-verify-fused-swiglu-0ulp
  c-kont-verify-fused-qkv-0ulp c-kont-verify-q4-lm-head-vec4-0ulp
  c-kont-verify-ext-quant-tiled-0ulp
  c-kont-lineage-pool-create c-kont-lineage-pool-destroy c-kont-lineage-pool-clear-all
  c-kont-lineage-pool-evict c-kont-lineage-pool-append-s32
  c-kont-lineage-pool-propose-ex-s32 c-kont-lineage-pool-propose-ngram-s32
  c-kont-lineage-pool-propose-tree-s32 c-kont-lineage-pool-hits
  c-kont-lineage-pool-appends c-kont-lineage-pool-active-lineages
  c-kont-verify-lineage-pool-isolation-and-0ulp
  c-kont-sampler-uniform c-kont-sampler-choice-seed
  c-kont-sample-logits-f32 c-kont-engine-sample-row-s32 c-kont-engine-sample-row-ex-s32
  c-kont-metal-available)

(extern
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
  c-kont-model-create
  c-kont-model-load
  c-kont-model-destroy
  c-kont-model-kv-block-bytes
  c-kont-kv-slot-bytes
  c-kont-mla-slot-bytes
  c-kont-model-kv-dtype
  c-kont-model-set-kv-dtype
  c-kont-model-create-mla-moe
  c-kont-model-create-gqa-moe
  c-kont-model-mla-latent-dim
  c-kont-model-mla-sparse-topk-blocks
  c-kont-model-set-mla-sparse-topk-blocks
  c-kont-model-moe-routing-kind
  c-kont-model-set-moe-routing-kind
  c-kont-model-n-routed-experts
  c-kont-model-n-experts-per-tok
  c-kont-model-tokens-per-block
  c-kont-model-n-layers
  c-kont-model-hidden-dim
  c-kont-model-vocab-size
  c-kont-model-weight-dtype
  c-kont-model-state-kind
  c-kont-model-prefix-align-pos
  c-kont-model-prefix-keep-blocks
  c-kont-model-prefix-publish-tokens
  c-kont-model-arch-name
  c-kont-model-name
  c-kont-model-has-qk-norm
  c-kont-model-save-safetensors
  c-kont-model-load-safetensors
  c-kont-verify-safetensors-roundtrip
  c-kont-model-save-gguf
  c-kont-verify-gguf-roundtrip
  c-kont-verify-qwen3-qk-norm-parity
  c-kont-verify-multiarch-qwen3-llama3-0ulp
  c-kont-verify-kv-quant-0ulp
  c-kont-verify-mla-moe-0ulp
  c-kont-verify-mla-moe-gguf-0ulp
  c-kont-model-save-safetensors-dir
  c-kont-verify-mla-moe-safetensors-0ulp
  c-kont-model-save-safetensors-fp8-block-dir
  c-kont-verify-fp8-block-scale-0ulp
  c-kont-bench-mla-moe-ms
  c-kont-emit-mla-moe-e2e-fixture
  c-kont-emit-multiarch-e2e-fixture
  c-kont-model-create-hybrid-ssm
  c-kont-model-ssm-n-heads
  c-kont-model-ssm-head-k-dim
  c-kont-model-ssm-head-v-dim
  c-kont-model-ssm-conv-kernel
  c-kont-model-ssm-n-layers
  c-kont-model-layer-kind
  c-kont-model-ssm-snapshot-bytes
  c-kont-verify-hybrid-ssm-0ulp
  c-kont-verify-hybrid-ssm-gguf-0ulp
  c-kont-verify-hybrid-ssm-spec-0ulp
  c-kont-verify-hybrid-ssm-safetensors-0ulp
  c-kont-model-save-hybrid-ssm-safetensors-dir
  c-kont-bench-hybrid-ssm-spec-ms
  c-kont-emit-hybrid-ssm-e2e-fixture
  c-kont-model-save-hybrid-ssm-fp8-block-dir c-kont-verify-hybrid-ssm-fp8-block-0ulp
  c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture
  c-kont-model-save-mxfp4-safetensors-dir c-kont-verify-mxfp4-e2e-0ulp c-kont-emit-mxfp4-e2e-fixture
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
  c-kont-engine-set-wake-fd
  c-kont-engine-ticket-status
  c-kont-linear-resolve-det-flag
  c-kont-linear-active-provider-name
  c-kont-linear-active-is-0ulp
  c-kont-linear-backend-self-test
  c-kont-linear-mps-register-external
  c-kont-linear-mps-unregister-external
  c-kont-linear-mps-dispatch-count
  c-kont-linear-mps-fallback-count
  c-kont-linear-mps-reset-stats
  c-kont-linear-mps-verify-and-bench-f64
  c-kont-linear-mps-bench-real-model-f64
  c-kont-model-spec-attn-kind
  c-kont-model-spec-ffn-kind
  c-kont-model-spec-layer-op-count
  c-kont-model-spec-model-digest
  c-kont-model-spec-model-summary
  c-kont-model-spec-self-test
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
  c-kont-spec-wave-push-coexec-s32
  c-kont-spec-wave-push-coexec-ex-s32
  c-kont-spec-wave-exec-s32
  c-kont-spec-wave-exec-ex-s32
  c-kont-verify-coalesced-spec-batch-parity
  c-kont-verify-spec-coexec-dfa-sampling-0ulp
  c-kont-verify-speculative-cow-parity
  c-kont-verify-speculative-tree-cow-parity
  c-kont-verify-fused-swiglu-0ulp
  c-kont-verify-fused-qkv-0ulp
  c-kont-verify-q4-lm-head-vec4-0ulp
  c-kont-verify-ext-quant-tiled-0ulp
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
  c-kont-sampler-choice-seed
  c-kont-sample-logits-f32
  c-kont-engine-sample-row-s32
  c-kont-engine-sample-row-ex-s32)

(begin-foreign
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "#include \"kont_linear_backend.h\"")
  (c-declare "#include \"kont_model_spec.h\"")
  (c-declare "#include \"kont_dfa.h\"")
  (c-declare "#include \"kont_sampler.h\"")
  (c-declare "#include <string.h>")
  (c-declare "static char *kont_linear_active_provider_name_shim(const char *b, const char *m, uint32_t dt) { return (char *)kont_linear_active_provider_name(b, m, dt); }")
  (c-declare "static char *kont_model_spec_model_summary_shim(const kont_model_t *m) { return (char *)kont_model_spec_model_summary(m); }")
  (c-declare "static int32_t kont_linear_mps_verify_and_bench_f64_shim(uint32_t B, uint32_t H, uint32_t F, uint32_t iters, ___SCMOBJ out_f64) { double mps_ms = 0.0, audit_ms = 0.0; float max_d = 0.0f; int32_t ok = kont_linear_mps_verify_and_bench(B, H, F, iters, &mps_ms, &audit_ms, &max_d); double *o = ___CAST(double *, ___BODY_AS(out_f64, ___tF64VECTOR)); o[0] = mps_ms; o[1] = audit_ms; o[2] = (double)max_d; return ok; }")
  (c-declare "static int32_t kont_linear_mps_bench_real_model_f64_shim(const kont_model_t *m, uint32_t B, uint32_t iters, ___SCMOBJ out_f64) { double mps_ms = 0.0, audit_ms = 0.0; float max_d = 0.0f; uint64_t ext_n = 0ULL; int32_t ok = kont_linear_mps_bench_real_model(m, B, iters, &mps_ms, &audit_ms, &max_d, &ext_n); double *o = ___CAST(double *, ___BODY_AS(out_f64, ___tF64VECTOR)); o[0] = mps_ms; o[1] = audit_ms; o[2] = (double)max_d; o[3] = (double)ext_n; return ok; }")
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
  (c-declare "static char *kont_model_name_shim(const kont_model_t *m) { return (char *)kont_model_name(m); }")
  (c-declare "static int32_t kont_sample_logits_f32_shim(___SCMOBJ lg, uint32_t V, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { double clp = 0.0; int32_t tc = 0; int32_t r = kont_sample_logits_f32(___CAST(const float*,___BODY_AS(lg,___tF32VECTOR)), V, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, tn, &clp, tn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, tn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, &tc); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }")
  (c-declare "static int32_t kont_engine_sample_row_s32_shim(kont_engine_t *e, uint32_t bi, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { double clp = 0.0; int32_t tc = 0; int32_t r = kont_engine_sample_batch_row(e, bi, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, tn, &clp, tn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, tn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, &tc); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }")
  (c-declare "static int32_t kont_engine_sample_row_ex_s32_shim(kont_engine_t *e, uint32_t bi, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, ___SCMOBJ fp_f64, int32_t tk, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64, uint32_t blen, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) {
    const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
    kont_sampler_cfg_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.temperature = fp[0]; cfg.top_p = fp[1]; cfg.min_p = fp[2];
    cfg.repetition_penalty = fp[3]; cfg.presence_penalty = fp[4]; cfg.frequency_penalty = fp[5];
    cfg.top_k = tk; cfg.seed = sd; cfg.step = st; cfg.top_n = tn;
    cfg.bias_ids = (blen > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
    cfg.bias_vals = (blen > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
    cfg.bias_len = blen;
    double clp = 0.0; int32_t tc = 0;
    int32_t r = kont_engine_sample_batch_row_ex(e, bi, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, &cfg, &clp, tn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, tn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, &tc);
    double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r;
  }")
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
  (c-declare "static int32_t kont_spec_wave_push_coexec_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m, kont_dfa_t *dfa, kont_tokenizer_t *tk, ___SCMOBJ cfg_s32, ___SCMOBJ fp_f64, uint64_t sd, ___SCMOBJ hist_s32) {
    const int32_t *cfg = ___CAST(const int32_t *, ___BODY_AS(cfg_s32, ___tS32VECTOR));
    const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
    kont_spec_coexec_t cx;
    memset(&cx, 0, sizeof(cx));
    cx.dfa = dfa;
    cx.tok = tk;
    cx.dfa_state = cfg[0];
    cx.eos_id = cfg[1];
    cx.use_host_sampler = cfg[2];
    cx.top_k = cfg[3];
    cx.base_step = (uint32_t)cfg[4];
    cx.want_logprobs = cfg[5];
    cx.top_n = cfg[6];
    cx.hist_len = (uint32_t)cfg[7];
    cx.temperature = fp[0];
    cx.top_p = fp[1];
    cx.repetition_penalty = fp[2];
    cx.seed = sd;
    cx.hist_ids = (cx.hist_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)) : NULL;
    return kont_spec_wave_push_coexec(w, seq, pos, tok, dl > 0u ? (___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)) + off) : NULL, dl, m, &cx);
  }")
  (c-declare "static int32_t kont_spec_wave_push_coexec_ex_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m, kont_dfa_t *dfa, kont_tokenizer_t *tk, ___SCMOBJ cfg_s32, ___SCMOBJ fp_f64, uint64_t sd, ___SCMOBJ hist_s32, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64) {
    const int32_t *cfg = ___CAST(const int32_t *, ___BODY_AS(cfg_s32, ___tS32VECTOR));
    const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
    kont_spec_coexec_t cx;
    memset(&cx, 0, sizeof(cx));
    cx.dfa = dfa; cx.tok = tk;
    cx.dfa_state = cfg[0]; cx.eos_id = cfg[1]; cx.use_host_sampler = cfg[2];
    cx.top_k = cfg[3]; cx.base_step = (uint32_t)cfg[4];
    cx.want_logprobs = cfg[5]; cx.top_n = cfg[6];
    cx.hist_len = (uint32_t)cfg[7]; cx.bias_len = (uint32_t)cfg[8];
    cx.temperature = fp[0]; cx.top_p = fp[1]; cx.min_p = fp[2];
    cx.repetition_penalty = fp[3]; cx.presence_penalty = fp[4]; cx.frequency_penalty = fp[5];
    cx.seed = sd;
    cx.hist_ids = (cx.hist_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)) : NULL;
    cx.bias_ids = (cx.bias_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
    cx.bias_vals = (cx.bias_len > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
    return kont_spec_wave_push_coexec(w, seq, pos, tok, dl > 0u ? (___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)) + off) : NULL, dl, m, &cx);
  }")
  (c-declare "static int32_t kont_spec_wave_exec_ex_s32_shim(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc, int32_t det, int32_t ch, ___SCMOBJ t, ___SCMOBJ c, ___SCMOBJ ew, ___SCMOBJ h, ___SCMOBJ clp, ___SCMOBJ tcnt, ___SCMOBJ tids, ___SCMOBJ tlps) {
    return kont_spec_wave_exec_ex(w, eng, bc, det, ch,
      ___CAST(int32_t*,___BODY_AS(t,___tS32VECTOR)),
      ___CAST(uint32_t*,___BODY_AS(c,___tU32VECTOR)),
      ___CAST(uint32_t*,___BODY_AS(ew,___tU32VECTOR)),
      ___CAST(uint64_t*,___BODY_AS(h,___tU64VECTOR)),
      ___CAST(double*,___BODY_AS(clp,___tF64VECTOR)),
      ___CAST(int32_t*,___BODY_AS(tcnt,___tS32VECTOR)),
      ___CAST(int32_t*,___BODY_AS(tids,___tS32VECTOR)),
      ___CAST(double*,___BODY_AS(tlps,___tF64VECTOR)));
  }")
  (c-declare "static double kont_bench_hybrid_ssm_spec_ms_shim(const char *b, int32_t dt, uint32_t w, uint32_t ctx, uint32_t steps, ___SCMOBJ meta_s32) {
    int32_t *mp = ___CAST(int32_t *, ___BODY_AS(meta_s32, ___tS32VECTOR));
    int32_t acc = 0, pok = 0;
    double ms = kont_bench_hybrid_ssm_spec_ms(b, dt, w, ctx, steps, &acc, &pok);
    mp[0] = acc; mp[1] = pok;
    return ms;
  }")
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
  (c-define-type kont_model_t "kont_model_t")
  (c-define-type kont_model_t* (pointer kont_model_t))
  (c-define-type kont_decode_ctx_t "kont_decode_ctx_t")
  (c-define-type kont_decode_ctx_t* (pointer kont_decode_ctx_t))
  (c-define-type kont_bitset_t "kont_bitset_t")
  (c-define-type kont_bitset_t* (pointer kont_bitset_t))
  (c-define-type kont_dfa_t "kont_dfa_t")
  (c-define-type kont_dfa_t* (pointer kont_dfa_t))
  (c-define-type kont_batch_ctx_t "kont_batch_ctx_t")
  (c-define-type kont_batch_ctx_t* (pointer kont_batch_ctx_t))
  (c-define-type kont_exec_ticket (struct "kont_exec_ticket"))
  (c-define-type kont_engine_t "kont_engine_t")
  (c-define-type kont_engine_t* (pointer kont_engine_t))
  (c-define-type kont_tokenizer_t "kont_tokenizer_t")
  (c-define-type kont_tokenizer_t* (pointer kont_tokenizer_t))
  (c-define-type kont_spec_wave_t "kont_spec_wave_t")
  (c-define-type kont_spec_wave_t* (pointer kont_spec_wave_t))
  (c-define-type kont_lineage_pool_t "kont_lineage_pool_t")
  (c-define-type kont_lineage_pool_t* (pointer kont_lineage_pool_t))

  (namespace ("tao3k/kontinuum/csrc/ffi-engine#"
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
              c-kont-model-create
              c-kont-model-load
              c-kont-model-destroy
              c-kont-model-kv-block-bytes
              c-kont-kv-slot-bytes
              c-kont-mla-slot-bytes
              c-kont-model-kv-dtype
              c-kont-model-set-kv-dtype
              c-kont-model-create-mla-moe
              c-kont-model-create-gqa-moe
              c-kont-model-mla-latent-dim
              c-kont-model-mla-sparse-topk-blocks
              c-kont-model-set-mla-sparse-topk-blocks
              c-kont-model-moe-routing-kind
              c-kont-model-set-moe-routing-kind
              c-kont-model-n-routed-experts
              c-kont-model-n-experts-per-tok
              c-kont-model-tokens-per-block
              c-kont-model-n-layers
              c-kont-model-hidden-dim
              c-kont-model-vocab-size
              c-kont-model-weight-dtype
              c-kont-model-state-kind
              c-kont-model-prefix-align-pos
              c-kont-model-prefix-keep-blocks
              c-kont-model-prefix-publish-tokens
              c-kont-model-arch-name
              c-kont-model-name
              c-kont-model-has-qk-norm
              c-kont-model-save-safetensors
              c-kont-model-load-safetensors
              c-kont-verify-safetensors-roundtrip
              c-kont-model-save-gguf
              c-kont-verify-gguf-roundtrip
              c-kont-verify-qwen3-qk-norm-parity
              c-kont-verify-multiarch-qwen3-llama3-0ulp
              c-kont-verify-kv-quant-0ulp
              c-kont-verify-mla-moe-0ulp
              c-kont-verify-mla-moe-gguf-0ulp
              c-kont-model-save-safetensors-dir
              c-kont-verify-mla-moe-safetensors-0ulp
              c-kont-model-save-safetensors-fp8-block-dir
              c-kont-verify-fp8-block-scale-0ulp
              c-kont-bench-mla-moe-ms
              c-kont-emit-mla-moe-e2e-fixture
              c-kont-emit-multiarch-e2e-fixture
              c-kont-model-create-hybrid-ssm
              c-kont-model-ssm-n-heads
              c-kont-model-ssm-head-k-dim
              c-kont-model-ssm-head-v-dim
              c-kont-model-ssm-conv-kernel
              c-kont-model-ssm-n-layers
              c-kont-model-layer-kind
              c-kont-model-ssm-snapshot-bytes
              c-kont-verify-hybrid-ssm-0ulp
              c-kont-verify-hybrid-ssm-gguf-0ulp
              c-kont-verify-hybrid-ssm-spec-0ulp
              c-kont-verify-hybrid-ssm-safetensors-0ulp
              c-kont-model-save-hybrid-ssm-safetensors-dir
              c-kont-bench-hybrid-ssm-spec-ms
              c-kont-emit-hybrid-ssm-e2e-fixture
  c-kont-model-save-hybrid-ssm-fp8-block-dir c-kont-verify-hybrid-ssm-fp8-block-0ulp
  c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture
  c-kont-model-save-mxfp4-safetensors-dir c-kont-verify-mxfp4-e2e-0ulp c-kont-emit-mxfp4-e2e-fixture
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
              c-kont-engine-set-wake-fd
              c-kont-engine-ticket-status
              c-kont-linear-resolve-det-flag
              c-kont-linear-active-provider-name
              c-kont-linear-active-is-0ulp
              c-kont-linear-backend-self-test
              c-kont-linear-mps-register-external
              c-kont-linear-mps-unregister-external
              c-kont-linear-mps-dispatch-count
              c-kont-linear-mps-fallback-count
              c-kont-linear-mps-reset-stats
              c-kont-linear-mps-verify-and-bench-f64
              c-kont-linear-mps-bench-real-model-f64
              c-kont-model-spec-attn-kind
              c-kont-model-spec-ffn-kind
              c-kont-model-spec-layer-op-count
              c-kont-model-spec-model-digest
              c-kont-model-spec-model-summary
              c-kont-model-spec-self-test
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
              c-kont-spec-wave-push-coexec-s32
              c-kont-spec-wave-push-coexec-ex-s32
              c-kont-spec-wave-exec-s32
              c-kont-spec-wave-exec-ex-s32
              c-kont-verify-coalesced-spec-batch-parity
              c-kont-verify-spec-coexec-dfa-sampling-0ulp
              c-kont-verify-speculative-cow-parity
              c-kont-verify-speculative-tree-cow-parity
              c-kont-verify-fused-swiglu-0ulp
              c-kont-verify-fused-qkv-0ulp
              c-kont-verify-q4-lm-head-vec4-0ulp
              c-kont-verify-ext-quant-tiled-0ulp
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
              c-kont-sampler-choice-seed
              c-kont-sample-logits-f32
              c-kont-engine-sample-row-s32
              c-kont-engine-sample-row-ex-s32))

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

  (define c-kont-model-create
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64)
              kont_model_t* "kont_model_create"))
  (define c-kont-model-load
    (c-lambda (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32)
              kont_model_t* "kont_model_load"))
  (define c-kont-model-destroy (c-lambda (kont_model_t*) void "kont_model_destroy"))
  (define c-kont-model-kv-block-bytes (c-lambda (kont_model_t*) unsigned-int32 "kont_model_kv_block_bytes"))
  (define c-kont-kv-slot-bytes (c-lambda (unsigned-int32 unsigned-int32) unsigned-int32 "kont_kv_slot_bytes"))
  (define c-kont-mla-slot-bytes (c-lambda (unsigned-int32 unsigned-int32) unsigned-int32 "kont_mla_slot_bytes"))
  (define c-kont-model-kv-dtype (c-lambda (kont_model_t*) unsigned-int32 "kont_model_kv_dtype"))
  (define c-kont-model-set-kv-dtype (c-lambda (kont_model_t* int32) int32 "kont_model_set_kv_dtype"))
  (define c-kont-model-create-mla-moe
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64)
              kont_model_t* "kont_model_create_mla_moe"))
  (define c-kont-model-create-gqa-moe
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64)
              kont_model_t* "kont_model_create_gqa_moe"))
  (define c-kont-model-mla-latent-dim (c-lambda (kont_model_t*) unsigned-int32 "kont_model_mla_latent_dim"))
  (define c-kont-model-mla-sparse-topk-blocks (c-lambda (kont_model_t*) unsigned-int32 "kont_model_mla_sparse_topk_blocks"))
  (define c-kont-model-set-mla-sparse-topk-blocks (c-lambda (kont_model_t* unsigned-int32) int32 "kont_model_set_mla_sparse_topk_blocks"))
  (define c-kont-model-moe-routing-kind (c-lambda (kont_model_t*) unsigned-int32 "kont_model_moe_routing_kind"))
  (define c-kont-model-set-moe-routing-kind (c-lambda (kont_model_t* unsigned-int32) int32 "kont_model_set_moe_routing_kind"))
  (define c-kont-model-n-routed-experts (c-lambda (kont_model_t*) unsigned-int32 "kont_model_n_routed_experts"))
  (define c-kont-model-n-experts-per-tok (c-lambda (kont_model_t*) unsigned-int32 "kont_model_n_experts_per_tok"))
  (define c-kont-model-tokens-per-block (c-lambda (kont_model_t*) unsigned-int32 "kont_model_tokens_per_block"))
  (define c-kont-model-n-layers (c-lambda (kont_model_t*) unsigned-int32 "kont_model_n_layers"))
  (define c-kont-model-hidden-dim (c-lambda (kont_model_t*) unsigned-int32 "kont_model_hidden_dim"))
  (define c-kont-model-vocab-size (c-lambda (kont_model_t*) unsigned-int32 "kont_model_vocab_size"))
  (define c-kont-model-weight-dtype (c-lambda (kont_model_t*) unsigned-int32 "kont_model_weight_dtype"))
  (define c-kont-model-state-kind (c-lambda (kont_model_t*) unsigned-int32 "kont_model_state_kind"))
  (define c-kont-model-prefix-align-pos (c-lambda (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int32 "kont_model_prefix_align_pos"))
  (define c-kont-model-prefix-keep-blocks (c-lambda (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_prefix_keep_blocks"))
  (define c-kont-model-prefix-publish-tokens (c-lambda (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_prefix_publish_tokens"))
  (define c-kont-model-arch-name (c-lambda (kont_model_t*) nonnull-char-string "kont_model_arch_name_shim"))
  (define c-kont-model-name (c-lambda (kont_model_t*) nonnull-char-string "kont_model_name_shim"))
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
  (define c-kont-verify-multiarch-qwen3-llama3-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_multiarch_qwen3_llama3_0ulp"))
  (define c-kont-verify-kv-quant-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_kv_quant_0ulp"))
  (define c-kont-verify-mla-moe-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_0ulp"))
  (define c-kont-verify-mla-moe-gguf-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_gguf_0ulp"))
  (define c-kont-model-save-safetensors-dir (c-lambda (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_safetensors_dir"))
  (define c-kont-verify-mla-moe-safetensors-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_safetensors_0ulp"))
  (define c-kont-model-save-safetensors-fp8-block-dir (c-lambda (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_model_save_safetensors_fp8_block_dir"))
  (define c-kont-verify-fp8-block-scale-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_fp8_block_scale_0ulp"))
  (define c-kont-bench-mla-moe-ms (c-lambda (nonnull-char-string int32 int32 unsigned-int32) double "kont_bench_mla_moe_ms"))
  (define c-kont-emit-mla-moe-e2e-fixture (c-lambda (nonnull-char-string nonnull-char-string int32) int32 "kont_emit_mla_moe_e2e_fixture"))
  (define c-kont-emit-multiarch-e2e-fixture (c-lambda (nonnull-char-string nonnull-char-string int32) int32 "kont_emit_multiarch_e2e_fixture"))
  (define c-kont-model-create-hybrid-ssm
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 nonnull-char-string
               unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32
               unsigned-int32 unsigned-int32 unsigned-int64)
              kont_model_t* "kont_model_create_hybrid_ssm"))
  (define c-kont-model-ssm-n-heads (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_n_heads"))
  (define c-kont-model-ssm-head-k-dim (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_head_k_dim"))
  (define c-kont-model-ssm-head-v-dim (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_head_v_dim"))
  (define c-kont-model-ssm-conv-kernel (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_conv_kernel"))
  (define c-kont-model-ssm-n-layers (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_n_layers"))
  (define c-kont-model-layer-kind (c-lambda (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_layer_kind"))
  (define c-kont-model-ssm-snapshot-bytes (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_snapshot_bytes"))
  (define c-kont-verify-hybrid-ssm-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_0ulp"))
  (define c-kont-verify-hybrid-ssm-gguf-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_gguf_0ulp"))
  (define c-kont-verify-hybrid-ssm-spec-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_spec_0ulp"))
  (define c-kont-verify-hybrid-ssm-safetensors-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_safetensors_0ulp"))
  (define c-kont-model-save-hybrid-ssm-safetensors-dir (c-lambda (kont_model_t* nonnull-char-string int32 int32 int32) int32 "kont_model_save_hybrid_ssm_safetensors_dir"))
  (define c-kont-bench-hybrid-ssm-spec-ms (c-lambda (nonnull-char-string int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) double "kont_bench_hybrid_ssm_spec_ms_shim"))
  (define c-kont-emit-hybrid-ssm-e2e-fixture (c-lambda (nonnull-char-string int32) int32 "kont_emit_hybrid_ssm_e2e_fixture"))
  (define c-kont-model-save-hybrid-ssm-fp8-block-dir (c-lambda (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32 int32 int32) int32 "kont_model_save_hybrid_ssm_fp8_block_dir"))
  (define c-kont-verify-hybrid-ssm-fp8-block-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_fp8_block_0ulp"))
  (define c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture (c-lambda (nonnull-char-string unsigned-int32 unsigned-int32 int32 int32) int32 "kont_emit_hybrid_ssm_fp8_block_e2e_fixture"))
  (define c-kont-model-save-mxfp4-safetensors-dir (c-lambda (kont_model_t* nonnull-char-string) int32 "kont_model_save_mxfp4_safetensors_dir"))
  (define c-kont-verify-mxfp4-e2e-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mxfp4_e2e_0ulp"))
  (define c-kont-emit-mxfp4-e2e-fixture (c-lambda (nonnull-char-string int32) int32 "kont_emit_mxfp4_e2e_fixture"))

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
  (define c-kont-engine-set-wake-fd
    (c-lambda (kont_engine_t* int32) void "kont_engine_set_wake_fd"))
  (define c-kont-engine-ticket-status
    (c-lambda (kont_engine_t* kont_exec_ticket) int32 "kont_engine_ticket_status"))
  (define c-kont-linear-resolve-det-flag
    (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_resolve_det_flag"))
  (define c-kont-linear-active-provider-name
    (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32) nonnull-char-string "kont_linear_active_provider_name_shim"))
  (define c-kont-linear-active-is-0ulp
    (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_active_is_0ulp"))
  (define c-kont-linear-backend-self-test
    (c-lambda () int32 "kont_linear_backend_self_test"))
  (define c-kont-linear-mps-register-external
    (c-lambda () int32 "kont_linear_mps_register_external"))
  (define c-kont-linear-mps-unregister-external
    (c-lambda () int32 "kont_linear_mps_unregister_external"))
  (define c-kont-linear-mps-dispatch-count
    (c-lambda () unsigned-int64 "kont_linear_mps_dispatch_count"))
  (define c-kont-linear-mps-fallback-count
    (c-lambda () unsigned-int64 "kont_linear_mps_fallback_count"))
  (define c-kont-linear-mps-reset-stats
    (c-lambda () void "kont_linear_mps_reset_stats"))
  (define c-kont-linear-mps-verify-and-bench-f64
    (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_linear_mps_verify_and_bench_f64_shim"))
  (define c-kont-linear-mps-bench-real-model-f64
    (c-lambda (kont_model_t* unsigned-int32 unsigned-int32 scheme-object) int32 "kont_linear_mps_bench_real_model_f64_shim"))
  (define c-kont-model-spec-attn-kind
    (c-lambda (kont_model_t*) int32 "kont_model_spec_attn_kind"))
  (define c-kont-model-spec-ffn-kind
    (c-lambda (kont_model_t*) int32 "kont_model_spec_ffn_kind"))
  (define c-kont-model-spec-layer-op-count
    (c-lambda (kont_model_t*) unsigned-int32 "kont_model_spec_layer_op_count"))
  (define c-kont-model-spec-model-digest
    (c-lambda (kont_model_t*) unsigned-int64 "kont_model_spec_model_digest"))
  (define c-kont-model-spec-model-summary
    (c-lambda (kont_model_t*) nonnull-char-string "kont_model_spec_model_summary_shim"))
  (define c-kont-model-spec-self-test
    (c-lambda () int32 "kont_model_spec_self_test"))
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
  (define c-kont-spec-wave-push-coexec-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* kont_dfa_t* kont_tokenizer_t* scheme-object scheme-object unsigned-int64 scheme-object) int32 "kont_spec_wave_push_coexec_s32_shim"))
  (define c-kont-spec-wave-push-coexec-ex-s32 (c-lambda (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* kont_dfa_t* kont_tokenizer_t* scheme-object scheme-object unsigned-int64 scheme-object scheme-object scheme-object) int32 "kont_spec_wave_push_coexec_ex_s32_shim"))
  (define c-kont-spec-wave-exec-s32 (c-lambda (kont_spec_wave_t* kont_engine_t* kont_batch_ctx_t* int32 int32 scheme-object scheme-object scheme-object) int32 "kont_spec_wave_exec_s32_shim"))
  (define c-kont-spec-wave-exec-ex-s32 (c-lambda (kont_spec_wave_t* kont_engine_t* kont_batch_ctx_t* int32 int32 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object) int32 "kont_spec_wave_exec_ex_s32_shim"))
  (define c-kont-verify-coalesced-spec-batch-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_coalesced_spec_batch_parity"))
  (define c-kont-verify-spec-coexec-dfa-sampling-0ulp (c-lambda (nonnull-char-string int32) int32 "kont_verify_spec_coexec_dfa_sampling_0ulp"))
  (define c-kont-verify-speculative-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_cow_parity"))
  (define c-kont-verify-speculative-tree-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_tree_cow_parity"))
  (define c-kont-verify-fused-swiglu-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_swiglu_0ulp"))
  (define c-kont-verify-fused-qkv-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_qkv_0ulp"))
  (define c-kont-verify-q4-lm-head-vec4-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_q4_lm_head_vec4_0ulp"))
  (define c-kont-verify-ext-quant-tiled-0ulp (c-lambda () int32 "kont_verify_ext_quant_tiled_0ulp"))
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
  (define c-kont-sampler-choice-seed (c-lambda (unsigned-int64 unsigned-int32) unsigned-int64 "kont_sampler_choice_seed"))
  (define c-kont-sample-logits-f32 (c-lambda (scheme-object unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_sample_logits_f32_shim"))
  (define c-kont-engine-sample-row-s32 (c-lambda (kont_engine_t* unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_s32_shim"))
  (define c-kont-engine-sample-row-ex-s32 (c-lambda (kont_engine_t* unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 scheme-object int32 unsigned-int64 unsigned-int32 int32 scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_ex_s32_shim")))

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
