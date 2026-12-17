;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/qwen/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/qwen/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (QwenModelFamilyPrototypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "qwen-model-family-poo-prototypes-and-gqa-invariants-safety"
  source-path:          "models/qwen/objects.ss"
  boundary-probe-id:    "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:bounds"
  concurrency-probe-id: "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:p8-storm"
  attack-probe-id:      "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:attack:gqa-or-qknorm-clash"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((idx  (cf-jint (cf-jref st "modelIdx")))
           (hdim (cf-jint (cf-jref st "hiddenDim")))
           (nh   (cf-jint (cf-jref st "nHeads")))
           (nkv  (cf-jint (cf-jref st "nKvHeads")))
           (hd   (cf-jint (cf-jref st "headDim")))
           (bias (cf-jbool (cf-jref st "hasQkvBias")))
           (qkn  (cf-jbool (cf-jref st "hasQkNorm")))
           (cfg  (cond ((fx= idx 0) (qwen25-3b-config))
                       ((fx= idx 1) (qwen3-4b-config))
                       ((fx= idx 2) (qwen3-8b-config))
                       (else (error "unknown modelIdx" idx)))))
      (cf-assert-true! "replay-cfg-valid" (qwen-arch-config-valid? cfg))
      (cf-assert-eq! "replay-hdim" (model-arch-config-hidden-dim cfg) hdim)
      (cf-assert-eq! "replay-nh" (model-arch-config-n-heads cfg) nh)
      (cf-assert-eq! "replay-nkv" (model-arch-config-n-kv-heads cfg) nkv)
      (cf-assert-eq! "replay-hd" (model-arch-config-head-dim cfg) hd)
      (cf-assert-eq! "replay-bias" (model-arch-config-has-qkv-bias? cfg) bias)
      (cf-assert-eq! "replay-qkn" (model-arch-config-has-qk-norm? cfg) qkn)))

  boundary-check!:
  (lambda ()
    ;; 1. All 6 built-in Qwen POO prototypes valid and eagerly materialized
    (cf-assert-eq! "proto-count" (length (qwen-family-prototypes)) 6)
    (cf-assert-true! "assert-protos-ok" (assert-qwen-prototypes-valid!))
    (cf-assert-true! "qwen25-valid" (qwen-arch-config-valid? (qwen25-3b-config)))
    (cf-assert-true! "qwen3-4b-valid" (qwen-arch-config-valid? (qwen3-4b-config)))
    (cf-assert-true! "qwen3-8b-valid" (qwen-arch-config-valid? (qwen3-8b-config)))
    (cf-assert-true! "qwen35-hybrid-valid" (qwen-hybrid-profile-valid? Qwen35Profile.))
    (cf-assert-true! "qwen35-binding-table-ok" (and (qwen35-weight-binding-table) #t))

    ;; 2. Structural & family-exclusivity rejections on mutated model-arch-config
    (let ((mk-cfg (lambda (fam hdim nh nkv hd rope norm bias qkn eps rth)
                    (make-model-arch-config fam "test-qwen" 36 hdim nh nkv hd 4096 151936
                                            'gqa rope norm 'swiglu 'paged-kv bias qkn #t eps rth))))
      (cf-assert-false! "cfg-non-struct" (qwen-arch-config-valid? 'not-cfg))
      (cf-assert-false! "cfg-non-qwen-family"
        (qwen-arch-config-valid? (mk-cfg 'llama 2048 16 2 128 'neox 'rmsnorm #t #f 1e-6 1e6)))
      (cf-assert-false! "cfg-indivisible-gqa"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 3 128 'neox 'rmsnorm #t #f 1e-6 1e6)))
      (cf-assert-false! "cfg-hdim-mismatch"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 2 64 'neox 'rmsnorm #t #f 1e-6 1e6)))
      (cf-assert-false! "cfg-non-neox-rope"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 2 128 'interleaved 'rmsnorm #t #f 1e-6 1e6)))
      (cf-assert-false! "cfg-qwen2-qknorm-clash"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 2 128 'neox 'rmsnorm #t #t 1e-6 1e6)))
      (cf-assert-false! "cfg-qwen3-qkvbias-clash"
        (qwen-arch-config-valid? (mk-cfg 'qwen3 2560 32 8 80 'neox 'rmsnorm-qk #t #t 1e-6 1e6)))
      (cf-assert-false! "cfg-qwen3-wrong-norm"
        (qwen-arch-config-valid? (mk-cfg 'qwen3 2560 32 8 80 'neox 'rmsnorm #f #t 1e-6 1e6)))
      (cf-assert-false! "cfg-nonfinite-eps"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 2 128 'neox 'rmsnorm #t #f +inf.0 1e6)))
      (cf-assert-false! "cfg-zero-theta"
        (qwen-arch-config-valid? (mk-cfg 'qwen2 2048 16 2 128 'neox 'rmsnorm #t #f 1e-6 0.0)))
      (cf-assert-rejects! "validate-arch-rejects"
        (lambda () (validate-qwen-arch-config! (mk-cfg 'qwen2 2048 16 3 128 'neox 'rmsnorm #t #f 1e-6 1e6)))))

    ;; 3. Hybrid Qwen3.5 SSM profile boundary rejections
    (cf-assert-false! "hybrid-non-obj" (qwen-hybrid-profile-valid? #f))
    (cf-assert-false! "hybrid-zero-ssm-bytes"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. ssm-slot-bytes: 0)))
    (cf-assert-false! "hybrid-zero-kv-bytes"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. kv-block-bytes: 0)))
    (cf-assert-false! "hybrid-coupled-ssm"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. decoupled-ssm?: #f)))
    (cf-assert-false! "hybrid-implicit-rope"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. explicit-rope-policy?: #f)))
    (cf-assert-false! "hybrid-implicit-scale"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. explicit-ssm-q-scale?: #f)))
    (cf-assert-false! "hybrid-indivisible-heads"
      (qwen-hybrid-profile-valid? (.cc Qwen35Profile. n-heads: 24 n-kv-heads: 5)))
    (cf-assert-rejects! "validate-hybrid-rejects"
      (lambda () (validate-qwen-hybrid-profile! (.cc Qwen35Profile. ssm-slot-bytes: 0)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let ((k (fxmodulo (fx+ tid iter) 4)))
      (cond
        ((fx= k 0) (cf-assert-true! "w-q25" (qwen-arch-config-valid? (qwen25-3b-config))))
        ((fx= k 1) (cf-assert-true! "w-q34" (qwen-arch-config-valid? (qwen3-4b-config))))
        ((fx= k 2) (cf-assert-true! "w-q38" (qwen-arch-config-valid? (qwen3-8b-config))))
        (else      (cf-assert-true! "w-q35" (qwen-hybrid-profile-valid? Qwen35Profile.))))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((hdim (cf-jint (cf-jref final-st "hiddenDim")))
           (nh   (cf-jint (cf-jref final-st "nHeads")))
           (nkv  (cf-jint (cf-jref final-st "nKvHeads")))
           (hd   (cf-jint (cf-jref final-st "headDim")))
           (bias (cf-jbool (cf-jref final-st "hasQkvBias")))
           (qkn  (cf-jbool (cf-jref final-st "hasQkNorm")))
           (bad  (make-model-arch-config 'qwen2 "attack" 36 hdim nh nkv hd 4096 151936
                                         'gqa 'neox 'rmsnorm 'swiglu 'paged-kv bias qkn #t 1e-6 1e6)))
      (cf-assert-false! "attack-cfg-invalid" (qwen-arch-config-valid? bad))
      (cf-assert-rejects! "attack-validate-rejects" (lambda () (validate-qwen-arch-config! bad))))))

(def (main . args)
  (conformance-funflow-main! QwenModelFamilyPrototypesSpec. args))
