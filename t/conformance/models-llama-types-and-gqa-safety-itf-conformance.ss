;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/llama/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/llama/objects
        :tao3k/kontinuum/models/llama/types)

(include "conformance-funflow-runner.ss")

(def (%variant-for-idx idx)
  (cond
    ((fx= idx 0) 'llama32-1b)
    ((fx= idx 1) 'llama32-3b)
    ((fx= idx 2) 'llama31-8b)
    (else 'llama31-70b)))

(def (%dtype-for-eb eb)
  (cond
    ((fx= eb 4) 'f32)
    ((fx= eb 2) 'f16)
    (else 'fp8_e4m3)))

(def (%mk-llama-proto nl hd nh nk ffn vs qkvb qkn)
  (.mix (.o n-layers: nl
            hidden-dim: hd
            n-heads: nh
            n-kv-heads: nk
            ffn-dim: ffn
            vocab-size: vs
            has-qkv-bias?: qkvb
            has-qk-norm?: qkn)
        Llama31-8B-Instruct.))

(.def (ModelsLlamaTypesAndGqaSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-llama-types-and-gqa-safety"
  source-path:          "models/llama/types.ss"
  boundary-probe-id:    "models-llama-types-and-gqa-safety:bounds"
  concurrency-probe-id: "models-llama-types-and-gqa-safety:p8-storm"
  attack-probe-id:      "models-llama-types-and-gqa-safety:attack:bad-gqa-or-bias"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((midx (cf-jint (cf-jref st "modelIdx")))
           (nl   (cf-jint (cf-jref st "nLayers")))
           (hd   (cf-jint (cf-jref st "hiddenDim")))
           (nh   (cf-jint (cf-jref st "nHeads")))
           (nk   (cf-jint (cf-jref st "nKvHeads")))
           (eb   (cf-jint (cf-jref st "elemBytes")))
           (kvb  (cf-jint (cf-jref st "kvBytesPerTok")))
           (qkvb (cf-jbool (cf-jref st "hasQkvBias")))
           (qkn  (cf-jbool (cf-jref st "hasQkNorm")))
           (vid  (%variant-for-idx midx))
           (geo  (llama-canonical-variant-geometry vid))
           (dt   (%dtype-for-eb eb))
           (spec (%mk-llama-proto nl hd nh nk (vector-ref geo 4) (vector-ref geo 5) qkvb qkn)))
      (cf-assert-true! "replay-geo-hit" (vector? geo))
      (cf-assert-eq! "replay-geo-nl" (vector-ref geo 0) nl)
      (cf-assert-eq! "replay-geo-hd" (vector-ref geo 1) hd)
      (cf-assert-eq! "replay-eb" (llama-kv-dtype-elem-bytes dt) eb)
      (cf-assert-true! "replay-concrete-valid" (element? LlamaConcreteSpecProtoType spec))
      (cf-assert-eq! "replay-kv-bytes" (llama-geometry-kv-bytes-per-token spec dt) kvb)))

  boundary-check!:
  (lambda ()
    ;; 1. O(1) eq? KV dtype LUT & LlamaKvDtypeType
    (cf-assert-eq! "eb-f32" (llama-kv-dtype-elem-bytes 'f32) 4)
    (cf-assert-eq! "eb-f16" (llama-kv-dtype-elem-bytes 'f16) 2)
    (cf-assert-eq! "eb-bf16" (llama-kv-dtype-elem-bytes 'bf16) 2)
    (cf-assert-eq! "eb-fp8-e4m3" (llama-kv-dtype-elem-bytes 'fp8_e4m3) 1)
    (cf-assert-eq! "eb-fp8-e5m2" (llama-kv-dtype-elem-bytes 'fp8_e5m2) 1)
    (cf-assert-false! "eb-unknown" (llama-kv-dtype-elem-bytes 'q4_0))
    (cf-assert-false! "eb-nonsym" (llama-kv-dtype-elem-bytes "f16"))
    (cf-assert-true! "dt-type-ok" (element? LlamaKvDtypeType 'bf16))
    (cf-assert-false! "dt-type-bad" (llama-kv-dtype-valid? 'int4))
    (cf-assert-false! "dt-type-nonsym" (llama-kv-dtype-valid? 2))

    ;; 2. O(1) canonical variant geometry LUT
    (for-each (lambda (v)
                (let ((g (llama-canonical-variant-geometry v)))
                  (cf-assert-true! "geo-vec" (and (vector? g) (fx= (vector-length g) 6)))))
              '(llama32-1b llama32-3b llama31-8b llama31-70b))
    (cf-assert-false! "geo-unknown" (llama-canonical-variant-geometry 'llama-bogus))
    (cf-assert-false! "geo-nonsym" (llama-canonical-variant-geometry "llama31-8b"))

    ;; 3. Live LlamaSpec. & Llama31-8B-Instruct. prototypes
    (cf-assert-true! "live-base-valid" (element? LlamaSpecProtoType LlamaSpec.))
    (cf-assert-true! "live-8b-valid" (element? LlamaConcreteSpecProtoType Llama31-8B-Instruct.))
    (cf-assert-eq! "live-8b-f16-kv"
      (llama-geometry-kv-bytes-per-token Llama31-8B-Instruct. 'f16) 131072)
    (cf-assert-eq! "live-8b-fp8-kv"
      (llama-geometry-kv-bytes-per-token Llama31-8B-Instruct. 'fp8_e4m3) 65536)

    ;; 4. Fail-closed rejections across every architectural clause
    (cf-assert-false! "non-obj" (llama-spec-proto-valid? 'not-an-object))
    (cf-assert-false! "missing-slots" (llama-spec-proto-valid? (.o family: 'llama)))
    (cf-assert-false! "bad-family"
      (llama-spec-proto-valid? (.mix (.o family: 'qwen) Llama31-8B-Instruct.)))
    (cf-assert-false! "empty-name"
      (llama-spec-proto-valid? (.mix (.o name: "") Llama31-8B-Instruct.)))
    (cf-assert-false! "bad-att"
      (llama-spec-proto-valid? (.mix (.o attention-kind: 'mla) Llama31-8B-Instruct.)))
    (cf-assert-false! "bad-rope"
      (llama-spec-proto-valid? (.mix (.o rope-style: 'neox) Llama31-8B-Instruct.)))
    (cf-assert-false! "bad-norm"
      (llama-spec-proto-valid? (.mix (.o norm-kind: 'layernorm) Llama31-8B-Instruct.)))
    (cf-assert-false! "bad-act"
      (llama-spec-proto-valid? (.mix (.o activation-kind: 'gelu) Llama31-8B-Instruct.)))
    (cf-assert-false! "bad-state"
      (llama-spec-proto-valid? (.mix (.o state-kind: 'ssm-snapshot) Llama31-8B-Instruct.)))
    (cf-assert-false! "illegal-qkv-bias"
      (llama-spec-proto-valid? (.mix (.o has-qkv-bias?: #t) Llama31-8B-Instruct.)))
    (cf-assert-false! "illegal-qk-norm"
      (llama-spec-proto-valid? (.mix (.o has-qk-norm?: #t) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-layers"
      (llama-spec-proto-valid? (.mix (.o n-layers: 0) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-hd"
      (llama-spec-proto-valid? (.mix (.o hidden-dim: 0) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-nh"
      (llama-spec-proto-valid? (.mix (.o n-heads: 0) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-nk"
      (llama-spec-proto-valid? (.mix (.o n-kv-heads: 0) Llama31-8B-Instruct.)))
    (cf-assert-false! "indivisible-hd-nh"
      (llama-spec-proto-valid? (.mix (.o hidden-dim: 4097) Llama31-8B-Instruct.)))
    (cf-assert-false! "indivisible-nh-nk"
      (llama-spec-proto-valid? (.mix (.o n-kv-heads: 5) Llama31-8B-Instruct.)))
    (cf-assert-false! "odd-head-dim"
      (llama-spec-proto-valid? (.mix (.o hidden-dim: 24 n-heads: 8 n-kv-heads: 4 ffn-dim: 64) Llama31-8B-Instruct.)))
    (cf-assert-false! "ffn-le-hd"
      (llama-spec-proto-valid? (.mix (.o ffn-dim: 4096) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-vocab"
      (llama-spec-proto-valid? (.mix (.o vocab-size: 0) Llama31-8B-Instruct.)))
    (cf-assert-false! "zero-eps"
      (llama-spec-proto-valid? (.mix (.o rms-eps: 0.0) Llama31-8B-Instruct.)))
    (cf-assert-false! "neg-theta"
      (llama-spec-proto-valid? (.mix (.o rope-theta: -10.0) Llama31-8B-Instruct.)))

    ;; Concrete Llama prototype requires n-layers >= 8 and vocab-size >= 32000
    (cf-assert-false! "concrete-too-few-layers"
      (llama-concrete-spec-valid? (.mix (.o n-layers: 7) Llama31-8B-Instruct.)))
    (cf-assert-true! "concrete-min-layers"
      (llama-concrete-spec-valid? (.mix (.o n-layers: 8 vocab-size: 32000) Llama31-8B-Instruct.)))
    (cf-assert-false! "concrete-small-vocab"
      (llama-concrete-spec-valid? (.mix (.o vocab-size: 31999) Llama31-8B-Instruct.)))

    ;; Fail-closed errors on kv-bytes helper
    (cf-assert-true! "kv-bad-spec"
      (cf-rejects-error?
        (lambda () (llama-geometry-kv-bytes-per-token (.mix (.o has-qkv-bias?: #t) Llama31-8B-Instruct.) 'f16))))
    (cf-assert-true! "kv-bad-dtype"
      (cf-rejects-error? (lambda () (llama-geometry-kv-bytes-per-token Llama31-8B-Instruct. 'q4_0)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((vid (%variant-for-idx (fxmodulo (fx+ tid iter) 4)))
           (geo (llama-canonical-variant-geometry vid))
           (eb  (llama-kv-dtype-elem-bytes 'fp8_e4m3)))
      (cf-assert-true! "w-geo" (vector? geo))
      (cf-assert-eq! "w-eb" eb 1)
      (cf-assert-eq! "w-kv" (llama-geometry-kv-bytes-per-token Llama31-8B-Instruct. 'f16) 131072)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nl   (cf-jint (cf-jref final-st "nLayers")))
           (hd   (cf-jint (cf-jref final-st "hiddenDim")))
           (nh   (cf-jint (cf-jref final-st "nHeads")))
           (nk   (cf-jint (cf-jref final-st "nKvHeads")))
           (qkvb (cf-jbool (cf-jref final-st "hasQkvBias")))
           (qkn  (cf-jbool (cf-jref final-st "hasQkNorm")))
           (bad-spec (%mk-llama-proto nl hd nh nk 14336 128256 qkvb qkn)))
      (cf-assert-false! "attack-bad-spec" (llama-spec-proto-valid? bad-spec))
      (cf-assert-false! "attack-bad-concrete" (llama-concrete-spec-valid? bad-spec))
      (cf-assert-true! "attack-kv-throws"
        (cf-rejects-error? (lambda () (llama-geometry-kv-bytes-per-token bad-spec 'f16)))))))

(def (main . args)
  (conformance-funflow-main! ModelsLlamaTypesAndGqaSpec. args))
