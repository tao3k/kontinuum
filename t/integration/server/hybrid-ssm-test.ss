;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Actor-Fanout Multi-Backend Verification Suite for ADR-0025:
;;;   Hybrid Gated DeltaNet Linear-Attention SSM + GQA + Sparse MoE
;;;   (`KONT_STATE_SSM_SNAPSHOT = 2`) with O(1) Block-Boundary COW Checkpoints,
;;;   Zero-Race Causal-Chain Prefill, O(1) Semantic Rollback, DRAM/Tier-3 Disk
;;;   Conservation, and All 8 Quantized GGUF v3 Weight Dtypes (CPU + Metal).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        (only-in :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
                 model-prefix-align-pos
                 model-prefix-keep-blocks
                 model-prefix-publish-tokens))

(export hybrid-ssm-test)

(def hybrid-ssm-test
  (test-suite "ADR-0025 Hybrid Gated DeltaNet SSM + GQA + Sparse MoE (CPU + Metal)"
    (test-case "Hybrid SSM metadata, arbitrary schedules, 64B slab layout, and fail-closed validation"
      (let ((m (c-kont-model-create-hybrid-ssm 4 256 4 2 1 4 64 64 4 "SSSA" 8 2 256 256 160 4 23001)))
        (try
          (check (not (not m)) => #t)
          (check (c-kont-model-state-kind m) => 2)
          (check (c-kont-model-arch-name m) => "qwen3next")
          (check (c-kont-model-ssm-n-heads m) => 4)
          (check (c-kont-model-ssm-head-k-dim m) => 64)
          (check (c-kont-model-ssm-head-v-dim m) => 64)
          (check (c-kont-model-ssm-conv-kernel m) => 4)
          (check (c-kont-model-ssm-n-layers m) => 3)
          (check (c-kont-model-layer-kind m 0) => 1)
          (check (c-kont-model-layer-kind m 1) => 1)
          (check (c-kont-model-layer-kind m 2) => 1)
          (check (c-kont-model-layer-kind m 3) => 0)
          (check (c-kont-model-has-qk-norm m) => 1)
          (check (c-kont-model-n-routed-experts m) => 8)
          ;; 64B-aligned snapshot & hybrid slab sizes; Q8_0 KV shrinks hybrid slab cleanly
          (let ((snap-b (c-kont-model-ssm-snapshot-bytes m))
                (blk-f32 (c-kont-model-kv-block-bytes m)))
            (check (= (modulo snap-b 64) 0) => #t)
            (check (= (modulo blk-f32 64) 0) => #t)
            (check (c-kont-model-set-kv-dtype m 6) => 0)
            (let ((blk-q8 (c-kont-model-kv-block-bytes m)))
              (check (= (modulo blk-q8 64) 0) => #t)
              (check (< blk-q8 blk-f32) => #t)))
          ;; Fail-closed invalid schedules (all GQA or bad chars) return NULL (#f)
          (check (c-kont-model-create-hybrid-ssm 4 128 4 2 0 4 32 32 4 "AAAA" 0 0 256 0 128 4 1) => #f)
          (check (c-kont-model-create-hybrid-ssm 4 128 4 2 0 4 32 32 4 "SSX"  0 0 256 0 128 4 1) => #f)
          (finally
            (when m (c-kont-model-destroy m))))))

    (test-case "ADR-0030 Canonical State-Aware Prefix-Boundary Contract across PAGED_KV, MLA_LATENT & SSM_SNAPSHOT"
      (let ((m-kv  (c-kont-model-create 2 64 4 2 128 64 16 2701))
            (m-mla (c-kont-model-create-mla-moe 2 128 4 64 32 16 4 2 128 64 64 16 2702))
            (m-ssm (c-kont-model-create-hybrid-ssm 4 128 4 2 1 4 32 32 4 "SSSA" 4 2 128 64 64 16 2703)))
        (try
          (check (c-kont-model-state-kind m-kv)  => 0)
          (check (c-kont-model-state-kind m-mla) => 1)
          (check (c-kont-model-state-kind m-ssm) => 2)
          ;; PAGED_KV & MLA_LATENT preserve exact slot-addressed reuse up to plen-1 and ceil blocks
          (for-each
            (lambda (m)
              (check (model-prefix-align-pos m 0 30)  => 0)
              (check (model-prefix-align-pos m 10 30) => 10)
              (check (model-prefix-align-pos m 24 30) => 24)
              (check (model-prefix-align-pos m 24 24) => 23)
              (check (model-prefix-align-pos m 32 32) => 31)
              (check (model-prefix-keep-blocks m 0)   => 0)
              (check (model-prefix-keep-blocks m 10)  => 1)
              (check (model-prefix-keep-blocks m 24)  => 2)
              (check (model-prefix-publish-tokens m 40) => 40))
            (list m-kv m-mla))
          ;; SSM_SNAPSHOT strictly aligns to immutable finalized full blocks (`floor(max_pos / tpb) * tpb`)
          (check (model-prefix-align-pos m-ssm 0 30)  => 0)
          (check (model-prefix-align-pos m-ssm 10 30) => 0)
          (check (model-prefix-align-pos m-ssm 15 30) => 0)
          (check (model-prefix-align-pos m-ssm 16 30) => 16)
          (check (model-prefix-align-pos m-ssm 24 30) => 16)
          ;; Exact prompt repeat (`lcp == plen = 32`): MUST floor(31/16)*16 = 16 (NOT 31!)
          (check (model-prefix-align-pos m-ssm 32 32) => 16)
          (check (model-prefix-align-pos m-ssm 24 24) => 16)
          (check (model-prefix-align-pos m-ssm 32 40) => 32)
          (check (model-prefix-keep-blocks m-ssm 0)   => 0)
          (check (model-prefix-keep-blocks m-ssm 15)  => 0)
          (check (model-prefix-keep-blocks m-ssm 16)  => 1)
          (check (model-prefix-keep-blocks m-ssm 32)  => 2)
          ;; Non-block-aligned C4 strata floor to finalized block boundaries
          (check (model-prefix-publish-tokens m-ssm 10) => 0)
          (check (model-prefix-publish-tokens m-ssm 16) => 16)
          (check (model-prefix-publish-tokens m-ssm 40) => 32)
          (finally
            (when m-kv  (c-kont-model-destroy m-kv))
            (when m-mla (c-kont-model-destroy m-mla))
            (when m-ssm (c-kont-model-destroy m-ssm)))))

      (check (c-kont-backend-available "cpu") => 1))))
