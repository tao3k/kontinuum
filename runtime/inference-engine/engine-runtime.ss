;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme Runtime Facade for Universal Model, Execution Engine, Formats,
;;; Plan Bytecode VM, Weight Binding Table & Kernel Dispatch Policy
;;; (`runtime/inference-engine/engine-runtime.ss`, ADR-0198).
;;;
;;; Replaces ALL 31 files of `csrc/core/`, ALL 20 files of `csrc/formats/`,
;;; ALL 9 files of `csrc/backends/cpu/`, ALL 2 files of `csrc/backends/linear/`,
;;; ALL legacy model-bound `csrc/backends/metal/` executors, plus
;;; `csrc/ffi-looped.ss` and `csrc/ffi-model-props.ss` with Kontinuum's
;;; admitted `std/` + `runtime/inference-engine/` POO runtime.

(import :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/model-formats
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
                 metal-resident-weight-dtype metal-resident-set-weight-dtype!)
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 make-substrate-engine-capability
                 register-substrate-engine-capability!)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 make-compiler-batch-exec-capability
                 register-compiler-batch-exec-capability!
                 make-compiler-metal-eval-capability
                 register-compiler-metal-eval-capability!))

(export (import: :tao3k/kontinuum/runtime/inference-engine/model-objects)
        (import: :tao3k/kontinuum/runtime/inference-engine/model-formats)
        (import: :tao3k/kontinuum/runtime/inference-engine/plan-policy)
        (import: :tao3k/kontinuum/runtime/inference-engine/device-evaluator)
        (import: :tao3k/kontinuum/runtime/inference-engine/execution-engine)
        (import: :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer)
        ;; Pure-Scheme BPE Tokenizer & UTF-8 codec bindings (ADR-0204)
        c-kont-tok-load
        c-kont-tok-create-synthetic-bpe
        c-kont-tok-destroy
        c-kont-tok-vocab-size
        c-kont-tok-eos-id
        c-kont-tok-special-ids-s32
        c-kont-tok-encode-into-s32
        c-kont-tok-encode-into-slice
        c-kont-tok-encode-into-s32-off
        c-kont-tok-encode-u8-into-s32-off
        c-kont-tok-encode-vector
        c-kont-tok-decode-piece-into-u8
        c-kont-tok-decode-piece-u8
        c-kont-tok-decode-piece
        c-kont-tok-filter-bitset-ban-substr
        c-kont-utf8-complete-prefix-len
        c-kont-utf8-decode-slice
        ;; Canonical `c-kont-*` interface bindings backed 100% by Scheme POO runtime
        c-kont-backend-available
        c-kont-metal-available
        c-kont-model-create
        c-kont-model-create-mla-moe
        c-kont-model-create-gqa-moe
        c-kont-model-create-hybrid-ssm
        c-kont-model-load
        c-kont-model-destroy
        c-kont-model-loaded-path
        c-kont-model-save-gguf
        c-kont-model-save-safetensors-dir
        c-kont-model-save-hybrid-ssm-safetensors-dir
        c-kont-model-kv-block-bytes
        c-kont-model-kv-dtype
        c-kont-model-set-kv-dtype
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
        c-kont-model-head-dim
        c-kont-model-vocab-size
        c-kont-model-weight-dtype
        c-kont-model-state-kind
        c-kont-model-has-qk-norm
        c-kont-model-arch-name
        c-kont-model-name
        c-kont-model-ffn-act-kind
        c-kont-model-set-ffn-act-kind
        c-kont-model-sliding-window
        c-kont-model-global-head-dim
        c-kont-model-attention-k-eq-v
        c-kont-model-configure-attn-geometry
        c-kont-model-enable-sandwich-norms
        c-kont-model-set-scalar-controls
        c-kont-model-embed-scale
        c-kont-model-attn-logit-softcap
        c-kont-model-final-logit-softcap
        c-kont-model-layer-kind
        c-kont-model-ssm-n-heads
        c-kont-model-ssm-head-k-dim
        c-kont-model-ssm-head-v-dim
        c-kont-model-ssm-conv-kernel
        c-kont-model-ssm-n-layers
        c-kont-model-ssm-snapshot-bytes
        c-kont-model-ssm-pool-slot-bytes
        c-kont-model-ssm-state-mode
        c-kont-model-ssm-decoupled
        c-kont-model-set-ssm-pool-config
        c-kont-model-weight-mem-mode
        c-kont-model-set-weight-mem-mode
        c-kont-model-mmap-bytes
        c-kont-model-logical-cache-slots
        c-kont-model-loop-passes
        c-kont-model-loop-max-passes
        c-kont-model-loop-core-start
        c-kont-model-loop-core-end
        c-kont-model-set-loop-passes
        c-kont-model-attach-synthetic-looped-adapter
        c-kont-model-load-looped-adapter
        c-kont-decode-ctx-create
        c-kont-decode-ctx-destroy
        c-kont-model-decode-step
        c-kont-batch-ctx-create
        c-kont-batch-ctx-destroy
        c-kont-batch-ctx-tpb
        c-kont-batch-reset
        c-kont-batch-push
        c-kont-batch-push-unmasked
        c-kont-batch-push-ex
        c-kont-batch-push-unmasked-ex
        c-kont-batch-exec
        c-kont-batch-result-token
        c-kont-batch-result-entropy-mbits
        c-kont-batch-lm-head-skips
        c-kont-batch-causal-chunk-waves
        c-kont-tiled-attn-telemetry-snapshot
        c-kont-tiled-attn-telemetry-reset!
        c-kont-metal-resident-telemetry-snapshot
        c-kont-metal-resident-telemetry-reset!
        c-kont-metal-resident-weight-dtype
        c-kont-metal-resident-set-weight-dtype!
        metal-resident-weight-dtype
        metal-resident-set-weight-dtype!
        c-kont-batch-spec-op-dispatches
        c-kont-batch-looped-prelude-skips
        c-kont-batch-set-layer-slice-plan
        c-kont-batch-ensure-spec-ssm-ring
        c-kont-batch-advise-spec-ssm-ring-idle
        c-kont-batch-set-spec-ssm-capture
        c-kont-hybrid-ssm-commit-spec-row
        c-kont-hybrid-ssm-commit-ring-slot
        c-kont-engine-create
        c-kont-engine-destroy
        c-kont-engine-model
        c-kont-engine-backend-name
        c-kont-engine-device-name
        c-kont-engine-supports-async-pipeline
        c-kont-engine-zero-copy-arena
        c-kont-engine-hotswap-plan
        c-kont-engine-install-scheme-dag
        c-kont-engine-install-plan-bytecode-u32
        c-kont-engine-active-dag-digest
        c-kont-engine-active-dag-flags
        c-kont-engine-active-dag-generation
        c-kont-engine-active-plan-id
        c-kont-engine-active-plan-refcount
        c-kont-engine-active-plan-digest
        c-kont-engine-active-plan-op-count
        c-kont-engine-active-plan-scheme-owned
        c-kont-engine-active-plan-ext-provider-ops
        c-kont-engine-active-plan-unrolled-layers
        c-kont-engine-active-plan-fused-saved-ops
        c-kont-engine-batch-exec
        c-kont-engine-batch-submit-async
        c-kont-engine-batch-await
        c-kont-engine-ticket-slot
        c-kont-engine-ticket-plan
        c-kont-engine-ticket-status
        c-kont-engine-inflight-slots
        c-kont-engine-set-wake-fd
        c-kont-engine-copy-batch-logits-f32
        c-kont-engine-batch-logits-fnv64
        c-kont-engine-gpu-timeline-reset
        c-kont-engine-gpu-cmd-count
        c-kont-engine-gpu-active-ms-total
        c-kont-engine-gpu-union-active-ms-total
        c-kont-engine-gpu-overlap-ms-total
        c-kont-engine-gpu-window-ms-total
        c-kont-engine-gpu-gap-ms-total
        c-kont-engine-gpu-host-wait-ms-total
        c-kont-engine-lineage-gqa-batches
        c-kont-engine-lineage-slabs-saved
        c-kont-engine-lineage-kv-bytes-saved
        c-kont-engine-reclaim-idle-gpu-mem
        c-kont-engine-q2t-mmap-bytes
        c-kont-engine-mmap-resident-kb
        c-kont-engine-mmap-extent-kb
        c-kont-engine-mmap-resident-bounded-kb
        c-kont-engine-advise-cold-weights
        c-kont-engine-looped-zero-copy-bytes
        c-kont-mincore-last-chunks-probed
        c-kont-mincore-last-chunks-total
        c-kont-weight-binding-install-u8
        c-kont-weight-binding-active-digest
        c-kont-weight-binding-active-generation
        c-kont-weight-binding-active-entry-count
        c-kont-weight-binding-active-meta-flags
        c-kont-weight-binding-reset
        c-kont-kernel-dispatch-install-u32
        c-kont-kernel-dispatch-active-select
        c-kont-kernel-dispatch-active-digest
        c-kont-kernel-dispatch-active-generation
        c-kont-kernel-dispatch-active-rule-count
        c-kont-kernel-dispatch-reset
        c-kont-linear-active-provider-name
        c-kont-linear-active-is-0ulp
        c-kont-linear-mps-register-external
        c-kont-linear-mps-dispatch-count
        c-kont-linear-mps-fallback-count
        c-kont-attn-active-provider-name
        c-kont-metal-eval-reset-worker
        c-kont-metal-eval-is-healthy
        c-kont-metal-eval-last-compile-us
        c-kont-metal-eval-last-baseline-us
        c-kont-metal-eval-last-candidate-us
        c-kont-metal-verify-msl-compiles
        c-kont-metal-eval-candidate-0ulp
        c-kont-metal-promote-certified-pso
        c-kont-metal-pso-generation
        c-kont-metal-rollback-psos
        c-kont-metal-generated-shader-digest
        c-kont-mtl-cap-compile-pso
        c-kont-mtl-cap-buf-alloc
        c-kont-mtl-cap-buf-xfer
        c-kont-mtl-cap-cb-dispatch-batch
        c-kont-mtl-cap-release)

(def c-kont-backend-available                      backend-available)
(def c-kont-metal-available                        metal-available)
(def c-kont-model-create                           model-create)
(def c-kont-model-create-mla-moe                   model-create-mla-moe)
(def c-kont-model-create-gqa-moe                   model-create-gqa-moe)
(def c-kont-model-create-hybrid-ssm                model-create-hybrid-ssm)
(def c-kont-model-load                             model-load)
(def c-kont-model-destroy                          model-destroy!)
(def c-kont-model-loaded-path                      model-loaded-path)
(def c-kont-model-save-gguf                        model-save-gguf)
(def c-kont-model-save-safetensors-dir             model-save-safetensors-dir)
(def c-kont-model-save-hybrid-ssm-safetensors-dir  model-save-hybrid-ssm-safetensors-dir)
(def c-kont-model-kv-block-bytes                   model-kv-block-bytes)
(def c-kont-model-kv-dtype                         model-kv-dtype)
(def c-kont-model-set-kv-dtype                     model-set-kv-dtype!)
(def c-kont-model-mla-latent-dim                   model-mla-latent-dim)
(def c-kont-model-mla-sparse-topk-blocks           model-mla-sparse-topk-blocks)
(def c-kont-model-set-mla-sparse-topk-blocks       model-set-mla-sparse-topk-blocks!)
(def c-kont-model-moe-routing-kind                 model-moe-routing-kind)
(def c-kont-model-set-moe-routing-kind             model-set-moe-routing-kind!)
(def c-kont-model-n-routed-experts                 model-n-routed-experts)
(def c-kont-model-n-experts-per-tok                model-n-experts-per-tok)
(def c-kont-model-tokens-per-block                 model-tokens-per-block)
(def c-kont-model-n-layers                         model-n-layers)
(def c-kont-model-hidden-dim                       model-hidden-dim)
(def c-kont-model-head-dim                         model-head-dim)
(def c-kont-model-vocab-size                       model-vocab-size)
(def c-kont-model-weight-dtype                     model-weight-dtype)
(def c-kont-model-state-kind                       model-state-kind)
(def c-kont-model-has-qk-norm                      model-has-qk-norm)
(def c-kont-model-arch-name                        model-arch-name)
(def c-kont-model-name                             model-name)
(def c-kont-model-ffn-act-kind                     model-ffn-act-kind)
(def c-kont-model-set-ffn-act-kind                 model-set-ffn-act-kind!)
(def c-kont-model-sliding-window                   model-sliding-window)
(def c-kont-model-global-head-dim                  model-global-head-dim)
(def c-kont-model-attention-k-eq-v                 model-attention-k-eq-v)
(def c-kont-model-configure-attn-geometry          model-configure-attn-geometry!)
(def c-kont-model-enable-sandwich-norms            model-enable-sandwich-norms!)
(def c-kont-model-set-scalar-controls              model-set-scalar-controls!)
(def c-kont-model-embed-scale                      model-embed-scale)
(def c-kont-model-attn-logit-softcap               model-attn-logit-softcap)
(def c-kont-model-final-logit-softcap              model-final-logit-softcap)
(def c-kont-model-layer-kind                       model-layer-kind)
(def c-kont-model-ssm-n-heads                      model-ssm-n-heads)
(def c-kont-model-ssm-head-k-dim                   model-ssm-head-k-dim)
(def c-kont-model-ssm-head-v-dim                   model-ssm-head-v-dim)
(def c-kont-model-ssm-conv-kernel                  model-ssm-conv-kernel)
(def c-kont-model-ssm-n-layers                     model-ssm-n-layers)
(def c-kont-model-ssm-snapshot-bytes               model-ssm-snapshot-bytes)
(def c-kont-model-ssm-pool-slot-bytes              model-ssm-pool-slot-bytes)
(def c-kont-model-ssm-state-mode                   model-ssm-state-mode)
(def c-kont-model-ssm-decoupled                    model-ssm-decoupled)
(def c-kont-model-set-ssm-pool-config              model-set-ssm-pool-config!)
(def c-kont-model-weight-mem-mode                  model-weight-mem-mode)
(def c-kont-model-set-weight-mem-mode              model-set-weight-mem-mode!)
(def c-kont-model-mmap-bytes                       model-mmap-bytes)
(def c-kont-model-logical-cache-slots              model-logical-cache-slots)
(def c-kont-model-loop-passes                      model-loop-passes)
(def c-kont-model-loop-max-passes                  model-loop-max-passes)
(def c-kont-model-loop-core-start                  model-loop-core-start)
(def c-kont-model-loop-core-end                    model-loop-core-end)
(def c-kont-model-set-loop-passes                  model-set-loop-passes!)
(def c-kont-model-attach-synthetic-looped-adapter  model-attach-synthetic-looped-adapter!)
(def c-kont-model-load-looped-adapter              model-load-looped-adapter!)
(def c-kont-decode-ctx-create                      decode-ctx-create)
(def c-kont-decode-ctx-destroy                     decode-ctx-destroy!)
(def c-kont-model-decode-step                      model-decode-step!)
(def c-kont-batch-ctx-create                       batch-ctx-create)
(def c-kont-batch-ctx-destroy                      batch-ctx-destroy!)
(def c-kont-batch-ctx-tpb                          batch-ctx-tpb)
(def c-kont-batch-reset                            batch-reset!)
(def c-kont-batch-push                             batch-push!)
(def c-kont-batch-push-unmasked                    batch-push-unmasked!)
(def c-kont-batch-push-ex                          batch-push-ex!)
(def c-kont-batch-push-unmasked-ex                 batch-push-unmasked-ex!)
(def c-kont-batch-exec                             batch-exec!)
(def c-kont-batch-result-token                     batch-result-token)
(def c-kont-batch-result-entropy-mbits             batch-result-entropy-mbits)
(def c-kont-batch-lm-head-skips                    batch-lm-head-skips)
(def c-kont-batch-causal-chunk-waves               batch-causal-chunk-waves)
(def c-kont-tiled-attn-telemetry-snapshot          tiled-attn-telemetry-snapshot)
(def c-kont-tiled-attn-telemetry-reset!            tiled-attn-telemetry-reset!)
(def c-kont-metal-resident-telemetry-snapshot      metal-resident-telemetry-snapshot)
(def c-kont-metal-resident-telemetry-reset!        metal-resident-telemetry-reset!)
(def c-kont-metal-resident-weight-dtype            metal-resident-weight-dtype)
(def c-kont-metal-resident-set-weight-dtype!       metal-resident-set-weight-dtype!)
(def c-kont-batch-spec-op-dispatches               batch-spec-op-dispatches)
(def c-kont-batch-looped-prelude-skips             batch-looped-prelude-skips)
(def c-kont-batch-set-layer-slice-plan             batch-set-layer-slice-plan!)
(def c-kont-batch-ensure-spec-ssm-ring             batch-ensure-spec-ssm-ring!)
(def c-kont-batch-advise-spec-ssm-ring-idle        batch-advise-spec-ssm-ring-idle!)
(def c-kont-batch-set-spec-ssm-capture             batch-set-spec-ssm-capture!)
(def c-kont-hybrid-ssm-commit-spec-row             hybrid-ssm-commit-spec-row!)
(def c-kont-hybrid-ssm-commit-ring-slot            hybrid-ssm-commit-ring-slot!)
(def c-kont-engine-create                          engine-create)
(def c-kont-engine-destroy                         engine-destroy!)
(def c-kont-engine-model                           engine-model)
(def c-kont-engine-backend-name                    engine-backend-name)
(def c-kont-engine-device-name                     engine-device-name)
(def c-kont-engine-supports-async-pipeline         engine-supports-async-pipeline)
(def c-kont-engine-zero-copy-arena                 engine-zero-copy-arena)
(def c-kont-engine-hotswap-plan                    engine-hotswap-plan!)
(def c-kont-engine-install-scheme-dag              engine-install-scheme-dag!)
(def c-kont-engine-install-plan-bytecode-u32       engine-install-plan-bytecode-u32!)
(def c-kont-engine-active-dag-digest               engine-active-dag-digest)
(def c-kont-engine-active-dag-flags                engine-active-dag-flags)
(def c-kont-engine-active-dag-generation           engine-active-dag-generation)
(def c-kont-engine-active-plan-id                  engine-active-plan-id)
(def c-kont-engine-active-plan-refcount            engine-active-plan-refcount)
(def c-kont-engine-active-plan-digest              engine-active-plan-digest)
(def c-kont-engine-active-plan-op-count            engine-active-plan-op-count)
(def c-kont-engine-active-plan-scheme-owned        engine-active-plan-scheme-owned)
(def c-kont-engine-active-plan-ext-provider-ops    engine-active-plan-ext-provider-ops)
(def c-kont-engine-active-plan-unrolled-layers     engine-active-plan-unrolled-layers)
(def c-kont-engine-active-plan-fused-saved-ops     engine-active-plan-fused-saved-ops)
(def c-kont-engine-batch-exec                      engine-batch-exec!)
(def c-kont-engine-batch-submit-async              engine-batch-submit-async!)
(def c-kont-engine-batch-await                     engine-batch-await!)
(def c-kont-engine-ticket-slot                     engine-ticket-slot)
(def c-kont-engine-ticket-plan                     engine-ticket-plan)
(def c-kont-engine-ticket-status                   engine-ticket-status)
(def c-kont-engine-inflight-slots                  engine-inflight-slots)
(def c-kont-engine-set-wake-fd                     engine-set-wake-fd!)
(def c-kont-engine-copy-batch-logits-f32           engine-copy-batch-logits-f32!)
(def c-kont-engine-batch-logits-fnv64              engine-batch-logits-fnv64)
(def c-kont-engine-gpu-timeline-reset              engine-gpu-timeline-reset!)
(def c-kont-engine-gpu-cmd-count                   engine-gpu-cmd-count)
(def c-kont-engine-gpu-active-ms-total             engine-gpu-active-ms-total)
(def c-kont-engine-gpu-union-active-ms-total       engine-gpu-union-active-ms-total)
(def c-kont-engine-gpu-overlap-ms-total            engine-gpu-overlap-ms-total)
(def c-kont-engine-gpu-window-ms-total             engine-gpu-window-ms-total)
(def c-kont-engine-gpu-gap-ms-total                engine-gpu-gap-ms-total)
(def c-kont-engine-gpu-host-wait-ms-total          engine-gpu-host-wait-ms-total)
(def c-kont-engine-lineage-gqa-batches             engine-lineage-gqa-batches)
(def c-kont-engine-lineage-slabs-saved             engine-lineage-slabs-saved)
(def c-kont-engine-lineage-kv-bytes-saved          engine-lineage-kv-bytes-saved)
(def c-kont-engine-reclaim-idle-gpu-mem            engine-reclaim-idle-gpu-mem!)
(def c-kont-engine-q2t-mmap-bytes                  engine-q2t-mmap-bytes)
(def c-kont-engine-mmap-resident-kb                engine-mmap-resident-kb)
(def c-kont-engine-mmap-extent-kb                  engine-mmap-extent-kb)
(def c-kont-engine-mmap-resident-bounded-kb        engine-mmap-resident-bounded-kb)
(def c-kont-engine-advise-cold-weights             engine-advise-cold-weights!)
(def c-kont-engine-looped-zero-copy-bytes          engine-looped-zero-copy-bytes)
(def c-kont-mincore-last-chunks-probed             mincore-last-chunks-probed)
(def c-kont-mincore-last-chunks-total              mincore-last-chunks-total)
(def c-kont-weight-binding-install-u8              wbt-install-u8!)
(def c-kont-weight-binding-active-digest           wbt-active-digest)
(def c-kont-weight-binding-active-generation       wbt-active-generation)
(def c-kont-weight-binding-active-entry-count      wbt-active-entry-count)
(def c-kont-weight-binding-active-meta-flags       wbt-active-meta-flags)
(def c-kont-weight-binding-reset                   wbt-reset!)
(def c-kont-kernel-dispatch-install-u32            kdt-install-u32!)
(def c-kont-kernel-dispatch-active-select          kdt-active-select)
(def c-kont-kernel-dispatch-active-digest          kdt-active-digest)
(def c-kont-kernel-dispatch-active-generation      kdt-active-generation)
(def c-kont-kernel-dispatch-active-rule-count      kdt-active-rule-count)
(def c-kont-kernel-dispatch-reset                  kdt-reset!)
(def c-kont-linear-active-provider-name            linear-active-provider-name)
(def c-kont-linear-active-is-0ulp                  linear-active-is-0ulp)
(def c-kont-linear-mps-register-external           linear-mps-register-external!)
(def c-kont-linear-mps-dispatch-count              linear-mps-dispatch-count)
(def c-kont-linear-mps-fallback-count              linear-mps-fallback-count)
(def c-kont-attn-active-provider-name              attn-active-provider-name)
(def c-kont-metal-eval-reset-worker                metal-eval-reset-worker!)
(def c-kont-metal-eval-is-healthy                  metal-eval-is-healthy)
(def c-kont-metal-eval-last-compile-us             metal-eval-last-compile-us)
(def c-kont-metal-eval-last-baseline-us            metal-eval-last-baseline-us)
(def c-kont-metal-eval-last-candidate-us           metal-eval-last-candidate-us)
(def c-kont-metal-verify-msl-compiles              metal-verify-msl-compiles)
(def c-kont-metal-eval-candidate-0ulp              metal-eval-candidate-0ulp)
(def c-kont-metal-promote-certified-pso            metal-promote-certified-pso!)
(def c-kont-metal-pso-generation                   metal-pso-generation)
(def c-kont-metal-rollback-psos                    metal-rollback-psos!)
(def c-kont-metal-generated-shader-digest          metal-generated-shader-digest)
(def c-kont-mtl-cap-compile-pso                    mtl-cap-compile-pso!)
(def c-kont-mtl-cap-buf-alloc                      mtl-cap-buf-alloc!)
(def c-kont-mtl-cap-buf-xfer                       mtl-cap-buf-xfer!)
(def c-kont-mtl-cap-cb-dispatch-batch              mtl-cap-cb-dispatch-batch!)
(def c-kont-mtl-cap-release                        mtl-cap-release!)
(def c-kont-tok-load                               tok-load)
(def c-kont-tok-create-synthetic-bpe               tok-create-synthetic-bpe)
(def c-kont-tok-destroy                            tok-destroy!)
(def c-kont-tok-vocab-size                         tok-vocab-size)
(def c-kont-tok-eos-id                             tok-eos-id)
(def c-kont-tok-special-ids-s32                    tok-special-ids-s32!)
(def c-kont-tok-encode-into-s32                    tok-encode-into-s32!)
(def c-kont-tok-encode-into-slice                  tok-encode-into-slice!)
(def c-kont-tok-encode-into-s32-off                tok-encode-into-s32-off!)
(def c-kont-tok-encode-u8-into-s32-off             tok-encode-u8-into-s32-off!)
(def c-kont-tok-encode-vector                      tok-encode-vector)
(def c-kont-tok-decode-piece-into-u8               tok-decode-piece-into-u8!)
(def c-kont-tok-decode-piece-u8                    tok-decode-piece-u8)
(def c-kont-tok-decode-piece                       tok-decode-piece)
(def c-kont-tok-filter-bitset-ban-substr           tok-filter-bitset-ban-substr!)
(def c-kont-utf8-complete-prefix-len               utf8-complete-prefix-len)
(def c-kont-utf8-decode-slice                      utf8-decode-slice)

;; Register inference-engine slice into Tier-1 blind substrate registry (Theorem 61).
(register-substrate-engine-capability!
  (make-substrate-engine-capability
    'runtime-inference-engine-engine-runtime
    c-kont-backend-available
    c-kont-model-create
    c-kont-model-destroy
    c-kont-model-kv-block-bytes
    c-kont-decode-ctx-create
    c-kont-decode-ctx-destroy
    c-kont-model-decode-step))

;; Register compiler batch-exec & metal-eval slices into Tier-1 registry (Theorem 63).
(register-compiler-batch-exec-capability!
  (make-compiler-batch-exec-capability
    'runtime-inference-engine-batch-exec
    c-kont-batch-ctx-create
    c-kont-batch-ctx-destroy
    c-kont-batch-reset
    c-kont-batch-push-unmasked
    c-kont-batch-push
    c-kont-batch-exec
    c-kont-batch-result-token))

(register-compiler-metal-eval-capability!
  (make-compiler-metal-eval-capability
    'runtime-inference-engine-metal-eval
    c-kont-metal-available
    c-kont-metal-eval-reset-worker
    c-kont-metal-eval-is-healthy
    c-kont-metal-eval-last-compile-us
    c-kont-metal-eval-last-baseline-us
    c-kont-metal-eval-last-candidate-us
    c-kont-metal-eval-candidate-0ulp))
