;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/llama/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/llama/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%kv-dtype-by-eb eb)
  (cond ((fx= eb 4) 'f32)
        ((fx= eb 2) 'f16)
        ((fx= eb 1) 'fp8_e4m3)
        (else 'bogus-kv)))

(.def (ModelsLlamaObjectsSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-llama-prototypes-and-gqa-safety"
  source-path:          "models/llama/objects.ss"
  boundary-probe-id:    "models-llama-prototypes-and-gqa-safety:bounds"
  concurrency-probe-id: "models-llama-prototypes-and-gqa-safety:p8-storm"
  attack-probe-id:      "models-llama-prototypes-and-gqa-safety:attack:bad-gqa-or-dtype"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((eb  (cf-jint (cf-jref st "kvElemBytes")))
           (kvb (cf-jint (cf-jref st "kvBytesPerTok")))
           (dt  (%kv-dtype-by-eb eb)))
      (cf-assert-true! "replay-llama-valid" (llama-spec-valid? Llama31-8B-Instruct.))
      (cf-assert-eq! "replay-hdim" (llama-head-dim Llama31-8B-Instruct.) (cf-jint (cf-jref st "headDim")))
      (cf-assert-eq! "replay-gqa" (llama-gqa-group-size Llama31-8B-Instruct.) (cf-jint (cf-jref st "gqaGroup")))
      (cf-assert-eq! "replay-eb" (llama-kv-elem-bytes dt) eb)
      (cf-assert-eq! "replay-kvb" (llama-kv-bytes-per-token Llama31-8B-Instruct. dt) kvb)))

  boundary-check!:
  (lambda ()
    ;; 1. Canonical prototypes & O(1) cached zero-allocation llama31-8b-config
    (cf-assert-true! "llama-base-valid" (llama-spec-valid? LlamaSpec.))
    (cf-assert-true! "llama31-valid" (validate-llama-spec! Llama31-8B-Instruct.))
    (let ((c1 (llama31-8b-config))
          (c2 (llama31-8b-config)))
      (cf-assert-true! "llama31-cached-eq" (eq? c1 c2))
      (cf-assert-eq! "llama31-family" (model-arch-config-family c1) 'llama)
      (cf-assert-eq! "llama31-layers" (model-arch-config-n-layers c1) 32)
      (cf-assert-eq! "llama31-hidden" (model-arch-config-hidden-dim c1) 4096)
      (cf-assert-eq! "llama31-heads" (model-arch-config-n-heads c1) 32)
      (cf-assert-eq! "llama31-kv-heads" (model-arch-config-n-kv-heads c1) 8)
      (cf-assert-eq! "llama31-hdim" (model-arch-config-head-dim c1) 128)
      (cf-assert-eq! "llama31-ffn" (model-arch-config-ffn-dim c1) 14336)
      (cf-assert-eq! "llama31-vocab" (model-arch-config-vocab-size c1) 128256))

    ;; 2. O(1) KV dtype elem-size dispatch & exact per-token KV cache bytes
    (cf-assert-eq! "eb-f32" (llama-kv-elem-bytes 'f32) 4)
    (cf-assert-eq! "eb-f16" (llama-kv-elem-bytes 'f16) 2)
    (cf-assert-eq! "eb-bf16" (llama-kv-elem-bytes 'bf16) 2)
    (cf-assert-eq! "eb-fp8-e4m3" (llama-kv-elem-bytes 'fp8_e4m3) 1)
    (cf-assert-eq! "eb-fp8-e5m2" (llama-kv-elem-bytes 'fp8_e5m2) 1)
    (cf-assert-false! "eb-bad" (llama-kv-elem-bytes 'q4_0))
    (cf-assert-true! "dt-supported-bf16" (llama-supported-kv-dtype? 'bf16))
    (cf-assert-false! "dt-unsupported" (llama-supported-kv-dtype? 'q4_0))
    (cf-assert-eq! "kvb-f32" (llama-kv-bytes-per-token Llama31-8B-Instruct. 'f32) 262144)
    (cf-assert-eq! "kvb-f16" (llama-kv-bytes-per-token Llama31-8B-Instruct. 'f16) 131072)
    (cf-assert-eq! "kvb-bf16" (llama-kv-bytes-per-token Llama31-8B-Instruct. 'bf16) 131072)
    (cf-assert-eq! "kvb-fp8" (llama-kv-bytes-per-token Llama31-8B-Instruct. 'fp8_e5m2) 65536)
    (cf-assert-rejects! "kvb-bad-dtype" (lambda () (llama-kv-bytes-per-token Llama31-8B-Instruct. 'q4_0)))

    ;; 3. Fail-closed invalid Llama spec variants
    (cf-assert-false! "bad-non-obj" (llama-spec-valid? 'not-an-object))
    (for-each
      (lambda (override)
        (let ((bad (.mix override Llama31-8B-Instruct.)))
          (cf-assert-false! "bad-spec-rejected" (llama-spec-valid? bad))
          (cf-assert-rejects! "bad-spec-throws" (lambda () (validate-llama-spec! bad)))))
      (list (.o family: 'qwen)
            (.o name: "")
            (.o attention-kind: 'mla)
            (.o rope-style: 'neox)
            (.o norm-kind: 'layernorm)
            (.o activation-kind: 'gelu)
            (.o state-kind: 'ssm-snapshot)
            (.o has-qkv-bias?: #t)
            (.o has-qk-norm?: #t)
            (.o n-layers: 0)
            (.o hidden-dim: 0)
            (.o n-heads: 0)
            (.o n-kv-heads: 0)
            (.o n-heads: 30)          ; hidden-dim 4096 not divisible by 30
            (.o n-kv-heads: 6)        ; n-heads 32 not divisible by 6
            (.o hidden-dim: 96 n-heads: 32 n-kv-heads: 8) ; head-dim = 3 (odd!)
            (.o ffn-dim: 4096)        ; ffn-dim must be > hidden-dim
            (.o vocab-size: 0)
            (.o rms-eps: 0.0)
            (.o rms-eps: +nan.0)
            (.o rope-theta: -1.0)
            (.o rope-theta: +inf.0))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((dt (cond ((fx= (fxmodulo (fx+ tid iter) 3) 0) 'f32)
                     ((fx= (fxmodulo (fx+ tid iter) 3) 1) 'bf16)
                     (else 'fp8_e4m3)))
           (c  (llama31-8b-config)))
      (cf-assert-true! "w-eq" (eq? c (llama31-8b-config)))
      (cf-assert-eq! "w-hdim" (llama-head-dim Llama31-8B-Instruct.) 128)
      (cf-assert-eq! "w-gqa" (llama-gqa-group-size Llama31-8B-Instruct.) 4)
      (cf-assert-true! "w-kvb" (fx> (llama-kv-bytes-per-token Llama31-8B-Instruct. dt) 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nh  (cf-jint (cf-jref final-st "nHeads")))
           (nk  (cf-jint (cf-jref final-st "nKvHeads")))
           (eb  (cf-jint (cf-jref final-st "kvElemBytes")))
           (bad (.mix (.o n-heads: nh n-kv-heads: nk) Llama31-8B-Instruct.)))
      (cf-assert-false! "attack-bad-llama" (llama-spec-valid? bad))
      (cf-assert-rejects! "attack-bad-validate" (lambda () (validate-llama-spec! bad)))
      (cf-assert-false! "attack-bad-dtype" (llama-supported-kv-dtype? (%kv-dtype-by-eb eb))))))

(def (main . args)
  (conformance-funflow-main! ModelsLlamaObjectsSpec. args))
