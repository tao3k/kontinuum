;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/spec/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .cc force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/spec/types)

(include "conformance-funflow-runner.ss")

(def (%mk-spec-proto
       fam nm nl hd nh nk ffn vs attn rope norm act st qkv? qkn? tie? eps theta)
  (.o family: fam name: nm n-layers: nl hidden-dim: hd n-heads: nh n-kv-heads: nk
      ffn-dim: ffn vocab-size: vs attention-kind: attn rope-style: rope
      norm-kind: norm activation-kind: act state-kind: st
      has-qkv-bias?: qkv? has-qk-norm?: qkn? tie-word-embeddings?: tie?
      rms-eps: eps rope-theta: theta))

(def %shared-valid-proto
  (%mk-spec-proto 'qwen3 "Qwen3-4B" 36 2560 32 8 9728 151936
                  'gqa 'neox 'rmsnorm-qk 'swiglu 'paged-kv #f #t #t 1e-6 1000000.0))

(def %shared-valid-cfg
  (model-arch-config 'qwen3 "Qwen3-4B" 36 2560 32 8 80 9728 151936
                     'gqa 'neox 'rmsnorm-qk 'swiglu 'paged-kv #f #t #t 1e-6 1000000.0))

(.def (ModelsSpecTypesContractSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-spec-types-and-contract-safety"
  source-path:          "models/spec/types.ss"
  boundary-probe-id:    "models-spec-types-and-contract-safety:enum-geometry-arch-config-binding-and-contract-bounds"
  concurrency-probe-id: "models-spec-types-and-contract-safety:concurrent-8thread-contract-and-config-validation-storm"
  attack-probe-id:      "models-spec-types-and-contract-safety:attack:zero-dim-empty-name-or-nan-rope-theta-contract-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nl   (cf-jint (cf-jref st "nLayers")))
           (nh   (cf-jint (cf-jref st "nHeads")))
           (nk   (cf-jint (cf-jref st "nKvHeads")))
           (hd   (cf-jint (cf-jref st "headDim")))
           (hdim (cf-jint (cf-jref st "hiddenDim")))
           (vs   (cf-jint (cf-jref st "vocabSize")))
           (cfg  (model-arch-config 'llama "trace-model" nl hdim nh nk hd (fx* hdim 2) vs
                                    'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0))
           (pr   (%mk-spec-proto 'llama "trace-model" nl hdim nh nk (fx* hdim 2) vs
                                 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
      (cf-assert-true! "trace-cfg-valid" (model-arch-config-valid? cfg))
      (cf-assert-true! "trace-cfg-type" (element? ModelArchConfigType cfg))
      (cf-assert-true! "trace-proto-contract" (element? ModelSpecContract pr))))

  boundary-check!:
  (lambda ()
    ;; 1. Every enum symbol predicate + POO enum type
    (for-each (lambda (s)
                (cf-assert-true! "attn-ok" (and (attention-kind? s) (element? AttentionKindSymbol s))))
              '(mha gqa mla sparse-mla deltanet hybrid-deltanet))
    (cf-assert-false! "attn-bad" (or (attention-kind? 'bogus) (element? AttentionKindSymbol 'bogus)))
    (for-each (lambda (s)
                (cf-assert-true! "rope-ok" (and (rope-style? s) (element? RopeStyleSymbol s))))
              '(neox interleaved yarn none))
    (cf-assert-false! "rope-bad" (rope-style? 'bad-rope))
    (for-each (lambda (s)
                (cf-assert-true! "norm-ok" (and (norm-kind? s) (element? NormKindSymbol s))))
              '(rmsnorm rmsnorm-qk layernorm))
    (cf-assert-false! "norm-bad" (norm-kind? 'batchnorm))
    (for-each (lambda (s)
                (cf-assert-true! "act-ok" (and (activation-kind? s) (element? ActivationKindSymbol s))))
              '(swiglu geglu gelu))
    (cf-assert-false! "act-bad" (activation-kind? 'relu))
    (for-each (lambda (s)
                (cf-assert-true! "state-ok" (and (state-kind-sym? s) (element? StateKindSymbol s))))
              '(paged-kv mla-latent ssm-snapshot))
    (cf-assert-false! "state-bad" (state-kind-sym? 'raw))
    (for-each (lambda (s)
                (cf-assert-true! "dtype-ok" (and (weight-dtype-sym? s) (element? WeightDtypeSymbol s))))
              '(f32 f16 bf16 fp8_e4m3 fp8_e5m2 q8_0 q4_0 q4_k_m q6_k awq_int4 mxfp4 ptq1_0))
    (cf-assert-false! "dtype-bad" (weight-dtype-sym? 'int1))
    (for-each (lambda (s)
                (cf-assert-true! "fmt-ok" (and (container-format-sym? s) (element? ContainerFormatSymbol s))))
              '(safetensors gguf))
    (cf-assert-false! "fmt-bad" (container-format-sym? 'onnx))
    (for-each (lambda (s)
                (cf-assert-true! "fam-ok" (and (model-family-sym? s) (element? ModelFamilySymbol s))))
              '(qwen2 qwen3 llama mla-moe gqa-moe hybrid-ssm))
    (cf-assert-false! "fam-bad" (model-family-sym? 'gpt0))

    ;; 2. ModelSpecContract positive & hardened fail-closed rejections
    (cf-assert-true! "valid-proto-ok" (element? ModelSpecContract %shared-valid-proto))
    (cf-assert-true! "valid-proto-type" (element? ModelSpecPrototypeType %shared-valid-proto))
    (cf-assert-false! "reject-empty-name"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "" 36 2560 32 8 9728 151936 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #t #t 1e-6 10000.0)))
    (cf-assert-false! "reject-zero-layers"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 0 2560 32 8 9728 151936 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #t #t 1e-6 10000.0)))
    (cf-assert-false! "reject-neg-hidden"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 -256 4 4 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    (cf-assert-false! "reject-zero-ffn"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 256 4 4 0 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    (cf-assert-false! "reject-zero-vocab"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 256 4 4 512 0 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    (cf-assert-false! "reject-neg-eps"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 256 4 4 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f -1e-6 10000.0)))
    (cf-assert-false! "reject-nan-theta"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 256 4 4 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 +nan.0)))
    (cf-assert-false! "reject-inf-theta"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 4 256 4 4 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 +inf.0)))

    ;; 3. model-arch-config-valid? & model-tensor-binding-valid?
    (cf-assert-true! "valid-cfg-ok" (model-arch-config-valid? %shared-valid-cfg))
    (cf-assert-false! "non-cfg-rej" (model-arch-config-valid? 42))
    ;; Mismatched hidden-dim != n-heads * head-dim
    (cf-assert-false! "cfg-bad-hdim-prod"
      (model-arch-config-valid?
        (model-arch-config 'llama "m" 4 256 4 4 32 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    ;; Non-divisible GQA n-heads % n-kv-heads != 0
    (cf-assert-false! "cfg-bad-gqa-div"
      (model-arch-config-valid?
        (model-arch-config 'llama "m" 4 256 4 3 64 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    ;; Odd head-dim rejected (RoPE requires even head-dim)
    (cf-assert-false! "cfg-odd-head-dim"
      (model-arch-config-valid?
        (model-arch-config 'llama "m" 4 252 4 4 63 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))
    ;; NaN eps in arch-config rejected
    (cf-assert-false! "cfg-nan-eps"
      (model-arch-config-valid?
        (model-arch-config 'llama "m" 4 256 4 4 64 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f +nan.0 10000.0)))
    ;; Tensor binding validation
    (let ((good-tb (model-tensor-binding 'wq "model.layers.0.self_attn.q_proj.weight" "blk.0.attn_q.weight" #f))
          (bad-tb1 (model-tensor-binding 'wq "" "blk.0.attn_q.weight" #f))
          (bad-tb2 (model-tensor-binding 'wq "model.layers.0.self_attn.q_proj.weight" "" #f)))
      (cf-assert-true! "tb-good" (and (model-tensor-binding-valid? good-tb) (element? ModelTensorBindingType good-tb)))
      (cf-assert-false! "tb-empty-hf" (element? ModelTensorBindingType bad-tb1))
      (cf-assert-false! "tb-empty-gguf" (element? ModelTensorBindingType bad-tb2))
      (cf-assert-false! "tb-non-struct" (model-tensor-binding-valid? 'bad))))

  worker-setup:
  (lambda ()
    (force-object %shared-valid-proto)
    #t)

  worker-step!:
  (lambda (_ctx _w _i)
    (cf-assert-true! "conc-proto-ok" (element? ModelSpecContract %shared-valid-proto))
    (cf-assert-true! "conc-cfg-ok" (element? ModelArchConfigType %shared-valid-cfg))
    (cf-assert-false! "conc-bad-dim-rej"
      (element? ModelSpecContract
        (%mk-spec-proto 'qwen3 "m" 0 256 4 4 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nl (cf-jint (cf-jref final-st "nLayers")))
          (nh (cf-jint (cf-jref final-st "nHeads")))
          (nk (cf-jint (cf-jref final-st "nKvHeads")))
          (hd (cf-jint (cf-jref final-st "headDim")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= nl 0) (not (fx= (fxremainder nh nk) 0)) (not (fx= (fxremainder hd 2) 0)))
        (cf-assert-false! "attack-zero-dim-empty-name-nan-theta"
          (element? ModelSpecContract
            (%mk-spec-proto 'qwen3 "" nl 1000 nh nk 0 0 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 0.0 +nan.0)))
        (cf-assert-false! "attack-bad-gqa-and-odd-headdim"
          (model-arch-config-valid?
            (model-arch-config 'qwen3 "bad" 1 (fx* nh hd) nh nk hd 512 32000 'gqa 'neox 'rmsnorm 'swiglu 'paged-kv #f #f #f 1e-6 10000.0)))))))

(def (main . args)
  (conformance-funflow-main! ModelsSpecTypesContractSpec. args))
