;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/qwen/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/qwen/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%qwen-kv-dtype eb)
  (cond ((fx= eb 4) 'fp32)
        ((fx= eb 2) 'fp16)
        ((fx= eb 1) 'fp8)
        (else 'bad-kv)))

(.def (ModelsQwenTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-qwen-types-and-gqa-safety"
  source-path:          "models/qwen/types.ss"
  boundary-probe-id:    "models-qwen-types-and-gqa-safety:bounds"
  concurrency-probe-id: "models-qwen-types-and-gqa-safety:p8-storm"
  attack-probe-id:      "models-qwen-types-and-gqa-safety:attack:norm-or-gqa-drift"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((fg   (cf-jint (cf-jref st "familyGen")))
           (nl   (cf-jint (cf-jref st "nLayers")))
           (hdim (cf-jint (cf-jref st "hiddenDim")))
           (nh   (cf-jint (cf-jref st "nHeads")))
           (nk   (cf-jint (cf-jref st "nKvHeads")))
           (hd   (cf-jint (cf-jref st "headDim")))
           (grp  (cf-jint (cf-jref st "gqaGroup")))
           (eb   (cf-jint (cf-jref st "kvElemBytes")))
           (kvb  (cf-jint (cf-jref st "kvBytesPerTok")))
           (fam  (cond ((fx= fg 2) 'qwen2) ((fx= fg 3) 'qwen3) (else 'bogus-qwen)))
           (dt   (%qwen-kv-dtype eb)))
      (cf-assert-true! "replay-fam" (qwen-family-symbol? fam))
      (cf-assert-eq! "replay-hd" (qwen-head-dim hdim nh) hd)
      (cf-assert-eq! "replay-gqa" (qwen-gqa-group-size nh nk) grp)
      (cf-assert-eq! "replay-eb" (qwen-kv-elem-bytes dt) eb)
      (cf-assert-eq! "replay-kvb" (qwen-kv-bytes-per-token nl nk hd dt) kvb)))

  boundary-check!:
  (lambda ()
    ;; 1. O(1) eq-hash closed domain predicates & POO types
    (for-each (lambda (f)
                (cf-assert-true! "fam-ok" (qwen-family-symbol? f))
                (cf-assert-true! "fam-type-ok" (element? QwenFamilySymbol f)))
              '(qwen2 qwen2.5 qwen3 qwen3.5 qwen4))
    (cf-assert-false! "fam-bad" (qwen-family-symbol? 'llama3))
    (cf-assert-false! "fam-str" (qwen-family-symbol? "qwen3"))

    (cf-assert-true! "nk-rmsnorm" (element? QwenNormKindSymbol 'rmsnorm))
    (cf-assert-true! "nk-rmsnorm-qk" (element? QwenNormKindSymbol 'rmsnorm-qk))
    (cf-assert-false! "nk-bad" (qwen-norm-kind-symbol? 'layernorm))

    (cf-assert-true! "rope-neox" (element? QwenRopeStyleSymbol 'neox))
    (cf-assert-false! "rope-interleaved" (qwen-rope-style-symbol? 'interleaved))

    ;; 2. Qwen2 vs Qwen3/3.5/4 norm & QKV-bias/QK-norm exclusivity
    (cf-assert-true! "q2-ok" (qwen-family-norm-consistent? 'qwen2 #t #f 'rmsnorm))
    (cf-assert-true! "q25-ok" (qwen-family-norm-consistent? 'qwen2.5 #t #f 'rmsnorm))
    (cf-assert-false! "q2-qk-bad" (qwen-family-norm-consistent? 'qwen2 #t #t 'rmsnorm))
    (cf-assert-false! "q2-nobias-bad" (qwen-family-norm-consistent? 'qwen2 #f #f 'rmsnorm))
    (cf-assert-true! "q3-ok" (qwen-family-norm-consistent? 'qwen3 #f #t 'rmsnorm-qk))
    (cf-assert-true! "q35-ok" (qwen-family-norm-consistent? 'qwen3.5 #f #t 'rmsnorm-qk))
    (cf-assert-true! "q4-ok" (qwen-family-norm-consistent? 'qwen4 #f #t 'rmsnorm-qk))
    (cf-assert-false! "q3-bias-bad" (qwen-family-norm-consistent? 'qwen3 #t #t 'rmsnorm-qk))
    (cf-assert-false! "q3-norm-bad" (qwen-family-norm-consistent? 'qwen3 #f #t 'rmsnorm))
    (cf-assert-false! "unknown-fam-bad" (qwen-family-norm-consistent? 'llama #f #t 'rmsnorm-qk))

    ;; 3. Prototype contracts (QwenSpecProtoType, QwenConcreteModelProtoType, QwenGraphProfileProtoType)
    (let ((good-spec (.o family: 'qwen3 name: "Qwen3-Base" rope-style: 'neox
                         norm-kind: 'rmsnorm-qk has-qkv-bias?: #f has-qk-norm?: #t
                         rms-eps: 1e-6 rope-theta: 1000000.0 vocab-size: 151936))
          (good-model (.o family: 'qwen3 name: "Qwen3-8B" rope-style: 'neox
                          norm-kind: 'rmsnorm-qk has-qkv-bias?: #f has-qk-norm?: #t
                          rms-eps: 1e-6 rope-theta: 1000000.0 vocab-size: 151936
                          n-layers: 36 hidden-dim: 4096 n-heads: 32 n-kv-heads: 8 ffn-dim: 12288))
          (good-gp (.o family: 'qwen4)))
      (cf-assert-true! "spec-proto-ok" (element? QwenSpecProtoType good-spec))
      (cf-assert-true! "model-proto-ok" (element? QwenConcreteModelProtoType good-model))
      (cf-assert-true! "gp-proto-ok" (element? QwenGraphProfileProtoType good-gp)))

    (cf-assert-false! "spec-non-obj" (qwen-spec-proto-valid? 'not-obj))
    (cf-assert-false! "spec-empty-name"
      (qwen-spec-proto-valid? (.o family: 'qwen3 name: "" rope-style: 'neox
                                  norm-kind: 'rmsnorm-qk has-qkv-bias?: #f has-qk-norm?: #t
                                  rms-eps: 1e-6 rope-theta: 1000000.0 vocab-size: 151936)))
    (cf-assert-false! "spec-bad-eps"
      (qwen-spec-proto-valid? (.o family: 'qwen3 name: "Q" rope-style: 'neox
                                  norm-kind: 'rmsnorm-qk has-qkv-bias?: #f has-qk-norm?: #t
                                  rms-eps: 0.0 rope-theta: 1000000.0 vocab-size: 151936)))
    (cf-assert-false! "model-bad-gqa"
      (qwen-concrete-proto-valid? (.o family: 'qwen3 name: "Q" rope-style: 'neox
                                      norm-kind: 'rmsnorm-qk has-qkv-bias?: #f has-qk-norm?: #t
                                      rms-eps: 1e-6 rope-theta: 1000000.0 vocab-size: 151936
                                      n-layers: 36 hidden-dim: 4096 n-heads: 32 n-kv-heads: 6 ffn-dim: 12288)))
    (cf-assert-false! "gp-empty-fam" (qwen-graph-profile-proto-valid? (.o family: '||)))

    ;; 4. Head-dim, GQA group size, KV elem bytes, KV bytes per token & O(1) variant LUT
    (cf-assert-eq! "hd-4096-32" (qwen-head-dim 4096 32) 128)
    (cf-assert-rejects! "hd-nondiv" (lambda () (qwen-head-dim 4096 30)))
    (cf-assert-eq! "gqa-32-8" (qwen-gqa-group-size 32 8) 4)
    (cf-assert-rejects! "gqa-nondiv" (lambda () (qwen-gqa-group-size 32 6)))
    (cf-assert-eq! "eb-fp32" (qwen-kv-elem-bytes 'fp32) 4)
    (cf-assert-eq! "eb-bf16" (qwen-kv-elem-bytes 'bf16) 2)
    (cf-assert-eq! "eb-q8" (qwen-kv-elem-bytes 'q8_0) 1)
    (cf-assert-rejects! "eb-bad" (lambda () (qwen-kv-elem-bytes 'q4_0)))
    (cf-assert-eq! "kvb-q3-8b-fp8" (qwen-kv-bytes-per-token 36 8 128 'fp8) 73728)
    (cf-assert-rejects! "kvb-bad-nl" (lambda () (qwen-kv-bytes-per-token 0 8 128 'fp16)))

    (let ((v1 (qwen-canonical-variant-spec 'qwen3-8b))
          (v2 (qwen-canonical-variant-spec 'qwen3-8b)))
      (cf-assert-true! "lut-eq-cached" (eq? v1 v2))
      (cf-assert-eq! "lut-q3-8b-hd" (cdr (assq 'head-dim v1)) 128)
      (cf-assert-false! "lut-miss" (qwen-canonical-variant-spec 'nonexistent-qwen))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((vkey (if (fx= (fxmodulo (fx+ tid iter) 2) 0) 'qwen3-8b 'qwen25-3b-instruct))
           (spec (qwen-canonical-variant-spec vkey))
           (nl   (cdr (assq 'n-layers spec)))
           (nh   (cdr (assq 'n-heads spec)))
           (nk   (cdr (assq 'n-kv-heads spec)))
           (hd   (cdr (assq 'head-dim spec))))
      (cf-assert-eq! "w-gqa" (qwen-gqa-group-size nh nk) (fxquotient nh nk))
      (cf-assert-true! "w-kvb" (fx> (qwen-kv-bytes-per-token nl nk hd 'fp16) 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((fg (cf-jint (cf-jref final-st "familyGen")))
           (nh (cf-jint (cf-jref final-st "nHeads")))
           (nk (cf-jint (cf-jref final-st "nKvHeads")))
           (eb (cf-jint (cf-jref final-st "kvElemBytes")))
           (fam (cond ((fx= fg 2) 'qwen2) ((fx= fg 3) 'qwen3) (else 'bogus-qwen))))
      (cf-assert-false! "attack-bad-fam" (qwen-family-symbol? fam))
      (cf-assert-rejects! "attack-bad-gqa" (lambda () (qwen-gqa-group-size nh nk)))
      (cf-assert-rejects! "attack-bad-kv" (lambda () (qwen-kv-elem-bytes (%qwen-kv-dtype eb)))))))

(def (main . args)
  (conformance-funflow-main! ModelsQwenTypesSpec. args))
