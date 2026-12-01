;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .@)
        (only-in "../../../../init.ss" Models)
        "../../../../models/mla-moe/types.ss")
(export models-mla-moe-test)

(def models-mla-moe-test
  (test-suite "Models.mla-moe Orthogonal Frontier Attention x FFN POO Mixins (ADR-0018)"
    (test-case "Orthogonal C4 mixins compose MLA, DSA Sparse-MLA, GQA+QK-Norm, and Sparse MoE without version presets"
      (let* ((mm (.get Models mla-moe))
             (mla-moe-proto (.get mm MLAMoESpec.))
             (sparse-mla-moe-proto (.get mm SparseMLAMoESpec.))
             (gqa-moe-proto (.get mm GQASparseMoESpec.)))
        (check (.@ mla-moe-proto attention-kind) => 'mla)
        (check (.@ mla-moe-proto state-kind) => 'mla-latent)
        (check (.@ mla-moe-proto moe-routing-kind) => 'sigmoid-bias)
        (check (.@ sparse-mla-moe-proto attention-kind) => 'sparse-mla)
        (check (.@ sparse-mla-moe-proto state-kind) => 'mla-latent)
        (check (.@ gqa-moe-proto attention-kind) => 'gqa)
        (check (.@ gqa-moe-proto state-kind) => 'paged-kv)
        (check (.@ gqa-moe-proto has-qk-norm?) => #t)
        (check (.@ gqa-moe-proto moe-routing-kind) => 'sigmoid-bias)))

    (test-case "Parametric builders validate fail-closed invariants and arbitrary 2026 frontier scales (E=512)"
      (let* ((mm (.get Models mla-moe))
             (mk-mla (.get mm build-mla-attention-config))
             (mk-moe (.get mm build-sparse-moe-config))
             (lat-dim (.get mm mla-latent-dim))
             (slot-bytes (.get mm mla-latent-slot-bytes))
             (comp-x100 (.get mm mla-compression-ratio-x100))
             ;; Parametric frontier geometry (no hardcoded preset)
             (mla-cfg (mk-mla 512 128 64 128 16))
             (moe-cfg (mk-moe 512 8 2048 4096 'sigmoid-bias)))
        (check (lat-dim mla-cfg) => 576)
        (check (mla-attention-config-sparse-topk-blocks mla-cfg) => 16)
        (check (sparse-moe-config-n-routed-experts moe-cfg) => 512)
        (check (sparse-moe-config-routing-kind moe-cfg) => 'sigmoid-bias)
        ;; Exact 17/32 Q8_0 latent KV ratio and fail-closed rejection when 32 !| latent-dim
        (let ((b-f16 (slot-bytes 576 'f16))
              (b-q8  (slot-bytes 576 'q8_0)))
          (check b-f16 => 1152)
          (check b-q8 => 612)
          (check (* b-q8 32) => (* b-f16 17))
          (check (slot-bytes 52 'q8_0) => 0))
        ;; Compression ratio vs 128-head d=128 MHA KV
        (check (> (comp-x100 128 128 576) 5000) => #t)
        ;; Fail-closed: DSA sparse-topk-blocks == 1 must raise an error
        (check-exception (mk-mla 512 128 64 128 1) true)
        ;; Fail-closed: K > E must raise an error
        (check-exception (mk-moe 8 16 128 0 'softmax) true)))))
