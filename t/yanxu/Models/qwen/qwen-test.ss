;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Yuanxu test suite for `Models.qwen` covering Qwen2/Qwen2.5, Qwen3,
;;; Qwen3.5/3.8 Hybrid-GDN, and Qwen4 `json-proto` POO prototypes.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/runtime/inference-engine/weight-binding-core
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode)
(export models-qwen-test)

(def models-qwen-test
  (test-suite "Models.qwen unified family POO + json-proto suite (Qwen2/3/3.5/4)"
    (test-case "Qwen2.5-3B preset matches exact dimensions, QKV bias, and FP16 KV slab bytes"
      (let* ((spec-mod (.get Models spec))
             (q-mod    (.get Models qwen))
             (kv-bytes (.get spec-mod model-spec-kv-block-bytes))
             (resolve  (.get spec-mod model-spec-resolve-tensor-name))
             (c3b      ((.get q-mod qwen25-3b-config))))
        (check (model-arch-config-family c3b) => 'qwen2)
        (check (model-arch-config-n-layers c3b) => 36)
        (check (model-arch-config-head-dim c3b) => 128)
        (check (model-arch-config-has-qkv-bias? c3b) => #t)
        (check (model-arch-config-has-qk-norm? c3b) => #f)
        (check (kv-bytes c3b 16 'f16) => 589824)
        (check (resolve c3b 'gguf 'bq 3) => "blk.3.attn_q.bias")
        (check (resolve c3b 'safetensors 'bq 3) => "model.layers.3.self_attn.q_proj.bias")))

    (test-case "Qwen3 inherits NeoX RoPE from Qwen2Spec., drops QKV bias, enables QK-RMSNorm"
      (let* ((spec-mod (.get Models spec))
             (q-mod    (.get Models qwen))
             (resolve  (.get spec-mod model-spec-resolve-tensor-name))
             (c8b      ((.get q-mod qwen3-8b-config))))
        (check (model-arch-config-family c8b) => 'qwen3)
        (check (model-arch-config-rope-style c8b) => 'neox)
        (check (model-arch-config-norm-kind c8b) => 'rmsnorm-qk)
        (check (model-arch-config-has-qkv-bias? c8b) => #f)
        (check (model-arch-config-has-qk-norm? c8b) => #t)
        (check (model-arch-config-head-dim c8b) => 128)
        (check (resolve c8b 'safetensors 'q-norm 5) => "model.layers.5.self_attn.q_norm.weight")
        (check (resolve c8b 'gguf 'q-norm 5) => "blk.5.attn_q_norm.weight")
        (check (resolve c8b 'gguf 'k-norm 5) => "blk.5.attn_k_norm.weight")))

    (test-case "Qwen35Profile. lowers binding table & 64L unrolled Hybrid-SSM Plan Bytecode"
      (let* ((qmod   (.get Models qwen))
             (pmod   (.get Models profile))
             (prof   (.get qmod Qwen35Profile.))
             (tbl    ((.get qmod qwen35-weight-binding-table)))
             (lplan  (.get pmod lower-model-plan))
             (plan   (lplan prof 64 'apple-metal #t 'mixed 1))
             (packed (pack-weight-binding-entries-u8 (compiled-weight-binding-table-entries tbl))))
        (check (.@ prof profile-id) => 'qwen35-27b-ptq1)
        (check (.@ prof n-layers) => 64)
        (check (.@ prof hidden-dim) => 5120)
        (check (.@ prof ssm-slot-bytes) => 44826624)
        (check (validate-compiled-weight-binding-table tbl) => '())
        (check (u8vector-length packed) => (* (length (compiled-weight-binding-table-entries tbl))
                                              +wbt-wire-entry-size+))
        (check (compiled-plan-n-layers plan) => 64)
        (check (compiled-plan-unrolled? plan) => #t)
        (check (compiled-plan-audit-0ulp? plan) => #t)))

    (test-case "Qwen2/3/4 json-proto profiles compose over QwenBase."
      (let* ((qmod (.get Models qwen))
             (p2   (.get qmod Qwen2Profile.))
             (p3   (.get qmod Qwen3Profile.))
             (p4   (.get qmod Qwen4Profile.)))
        (check (.@ p2 family) => "qwen")
        (check (.@ p2 arch) => "qwen2")
        (check (.@ p3 family) => "qwen")
        (check (.@ p3 arch) => "qwen3")
        (check (.@ p4 family) => "qwen")
        (check (.@ p4 arch) => "qwen4exp")
        (check (.@ p4 residual-mode) => "hc-4stream")
        (check (.@ p4 ple-enabled) => #t)))))
