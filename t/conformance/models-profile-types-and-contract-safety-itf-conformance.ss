;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/profile/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/weight-binding-core
        :tao3k/kontinuum/models/profile/types)

(include "conformance-funflow-runner.ss")

(def (%mk-binding role gguf st (flags 1))
  (make-weight-binding-entry role 'all 'none flags gguf st))

(def (%mk-profile pid attn ffn st bindings)
  (.o profile-id: pid
      attention-kind: attn
      ffn-kind: ffn
      state-kind: st
      default-rope-neox?: #t
      ssm-q-scale-inv-sqrt?: #f
      force-q-gate?: #f
      explicit-rope-policy?: #t
      explicit-ssm-q-scale?: #f
      weight-bindings: bindings))

(def %valid-binding
  (%mk-binding 'attn-q "blk.%u.attn_q.weight" "model.layers.%u.self_attn.q_proj.weight" 1))

(def %shared-valid-profile
  (%mk-profile 'qwen3-4b 'gqa 'dense-swiglu 'paged-kv (list %valid-binding)))

(.def (ModelsProfileTypesContractSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-profile-types-and-contract-safety"
  source-path:          "models/profile/types.ss"
  boundary-probe-id:    "models-profile-types-and-contract-safety:enum-profile-id-weight-bindings-and-contract-bounds"
  concurrency-probe-id: "models-profile-types-and-contract-safety:concurrent-8thread-profile-contract-and-binding-storm"
  attack-probe-id:      "models-profile-types-and-contract-safety:attack:empty-profile-id-empty-bindings-or-traversal-pat-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bcnt (cf-jint (cf-jref st "bindingCount")))
           (ffn  (if (fx= (cf-jint (cf-jref st "ffnCode")) 1) 'dense-swiglu 'sparse-moe))
           (bk   (case (cf-jint (cf-jref st "backendCode")) ((1) 'cpu-portable) ((2) 'apple-metal) (else 'cuda-sm90)))
           (reg  (case (cf-jint (cf-jref st "regimeCode")) ((1) 'decode) ((2) 'prefill) (else 'mixed)))
           (bs   (let lp ((k 0) (acc '()))
                   (if (fx>= k bcnt) acc (lp (fx+ k 1) (cons %valid-binding acc)))))
           (prof (%mk-profile 'replay-profile 'gqa ffn 'paged-kv bs)))
      (cf-assert-true! "replay-ffn" (and (ffn-kind-symbol? ffn) (element? FfnKindSymbol ffn)))
      (cf-assert-true! "replay-bk" (and (plan-backend-symbol? bk) (element? PlanBackendSymbol bk)))
      (cf-assert-true! "replay-reg" (and (plan-regime-symbol? reg) (element? PlanRegimeSymbol reg)))
      (cf-assert-true! "replay-bindings" (weight-bindings-valid? bs))
      (cf-assert-true! "replay-profile-ok" (and (model-profile-config-valid? prof) (element? ModelProfileConfigType prof)))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed enums & non-empty profile ID
    (for-each (lambda (s) (cf-assert-true! "ffn-ok" (and (ffn-kind-symbol? s) (element? FfnKindSymbol s))))
              '(dense-swiglu sparse-moe))
    (cf-assert-false! "ffn-bad" (or (ffn-kind-symbol? 'dense-mlp) (element? FfnKindSymbol 'dense-mlp)))
    (for-each (lambda (s) (cf-assert-true! "bk-ok" (and (plan-backend-symbol? s) (element? PlanBackendSymbol s))))
              '(cpu-portable apple-metal cuda-sm90))
    (cf-assert-false! "bk-bad" (or (plan-backend-symbol? 'vulkan) (element? PlanBackendSymbol 'vulkan)))
    (for-each (lambda (s) (cf-assert-true! "reg-ok" (and (plan-regime-symbol? s) (element? PlanRegimeSymbol s))))
              '(decode prefill mixed))
    (cf-assert-false! "reg-bad" (or (plan-regime-symbol? 'train) (element? PlanRegimeSymbol 'train)))
    (cf-assert-true! "pid-ok" (and (non-empty-profile-id? 'qwen4) (element? NonEmptyProfileIdSymbol 'qwen4)))
    (cf-assert-false! "pid-empty" (or (non-empty-profile-id? '||) (element? NonEmptyProfileIdSymbol '||)))
    (cf-assert-false! "pid-str" (non-empty-profile-id? "qwen4"))

    ;; 2. Weight bindings structural & pattern safety
    (cf-assert-true! "univ-bindings-ok" (weight-bindings-valid? +universal-default-weight-bindings+))
    (cf-assert-false! "bindings-empty" (weight-bindings-valid? '()))
    (cf-assert-false! "bindings-improper" (weight-bindings-valid? (cons %valid-binding 'tail)))
    (cf-assert-false! "bindings-empty-role" (weight-bindings-valid? (list (%mk-binding '|| "blk.0.w" "m.0.w"))))
    (cf-assert-false! "bindings-neg-flags" (weight-bindings-valid? (list (%mk-binding 'attn-q "blk.0.w" "m.0.w" -1))))
    (cf-assert-false! "bindings-both-empty-pats" (weight-bindings-valid? (list (%mk-binding 'attn-q "" ""))))
    (cf-assert-true! "bindings-st-only-ok" (weight-bindings-valid? (list (%mk-binding 'attn-q "" "m.0.w"))))
    (cf-assert-false! "bindings-traversal-gguf" (weight-bindings-valid? (list (%mk-binding 'attn-q "../etc/passwd" "m.0.w"))))
    (cf-assert-false! "bindings-traversal-st" (weight-bindings-valid? (list (%mk-binding 'attn-q "blk.0.w" "../../secret"))))
    (cf-assert-false! "bindings-slash-gguf" (weight-bindings-valid? (list (%mk-binding 'attn-q "a/b.weight" "m.0.w"))))
    (cf-assert-false! "bindings-overflow-cap"
      (weight-bindings-valid?
        (let lp ((k 0) (acc '()))
          (if (fx>= k (fx+ +wbt-max-entries+ 1)) acc (lp (fx+ k 1) (cons %valid-binding acc))))))

    ;; 3. ModelProfileContract positive & hardened fail-closed rejections
    (cf-assert-true! "valid-profile-ok" (model-profile-config-valid? %shared-valid-profile))
    (cf-assert-false! "reject-missing-slot-obj" (model-profile-config-valid? (.o profile-id: 'only-id)))
    (cf-assert-false! "reject-empty-pid-profile"
      (model-profile-config-valid? (%mk-profile '|| 'gqa 'dense-swiglu 'paged-kv (list %valid-binding))))
    (cf-assert-false! "reject-empty-bindings-profile"
      (model-profile-config-valid? (%mk-profile 'p1 'gqa 'dense-swiglu 'paged-kv '())))
    (cf-assert-false! "reject-traversal-bindings-profile"
      (model-profile-config-valid? (%mk-profile 'p1 'gqa 'dense-swiglu 'paged-kv (list (%mk-binding 'attn-q "blk..bad" "m.0.w")))))
    (cf-assert-false! "reject-bad-ffn-profile"
      (model-profile-config-valid? (%mk-profile 'p1 'gqa 'bogus-ffn 'paged-kv (list %valid-binding))))
    (cf-assert-false! "reject-non-obj" (model-profile-config-valid? 'not-an-object)))

  worker-setup:
  (lambda ()
    (force-object %shared-valid-profile)
    #t)

  worker-step!:
  (lambda (_ctx _w _i)
    (cf-assert-true! "conc-valid" (model-profile-config-valid? %shared-valid-profile))
    (cf-assert-true! "conc-bindings" (weight-bindings-valid? +universal-default-weight-bindings+))
    (cf-assert-false! "conc-empty-pid-rej"
      (model-profile-config-valid? (%mk-profile '|| 'gqa 'dense-swiglu 'paged-kv (list %valid-binding)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((plen (cf-jint (cf-jref final-st "profileIdLen")))
          (bcnt (cf-jint (cf-jref final-st "bindingCount")))
          (psaf (cf-jbool (cf-jref final-st "patternsSafe")))
          (us   (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= plen 0) (fx<= bcnt 0) (not psaf))
        (cf-assert-false! "attack-empty-pid"
          (model-profile-config-valid? (%mk-profile '|| 'gqa 'dense-swiglu 'paged-kv (list %valid-binding))))
        (cf-assert-false! "attack-empty-bindings"
          (model-profile-config-valid? (%mk-profile 'bad 'gqa 'dense-swiglu 'paged-kv '())))
        (cf-assert-false! "attack-traversal-pattern"
          (model-profile-config-valid? (%mk-profile 'bad 'gqa 'dense-swiglu 'paged-kv (list (%mk-binding 'attn-q "../leak" "m.0")))))))))

(def (main . args)
  (conformance-funflow-main! ModelsProfileTypesContractSpec. args))
