;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/model-spec-contracts.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/profiles/inference/model-spec-contracts)

(include "conformance-funflow-runner.ss")

(def (%mk-wbe r-sym lf tf flgs gp sp)
  (.o role: r-sym layer-filter: lf transform: tf flags: flgs
      gguf-pattern: gp safetensors-pattern: sp))

(def (%mk-wbe-list n)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1)
          (cons (%mk-wbe (string->symbol (string-append "role-" (number->string i)))
                         'all-layers 'identity '(required)
                         (string-append "blk.%d.w" (number->string i)) "")
                acc)))))

(.def (ProfilesInferenceModelSpecContractsSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-model-spec-contracts-safety"
  source-path:          "profiles/inference/model-spec-contracts.ss"
  boundary-probe-id:    "profiles-inference-model-spec-contracts-safety:bounds"
  concurrency-probe-id: "profiles-inference-model-spec-contracts-safety:p8-storm"
  attack-probe-id:      "profiles-inference-model-spec-contracts-safety:attack:bad-gqa-moe-or-dup-bind"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nh   (cf-jint (cf-jref st "nHeads")))
           (nkv  (cf-jint (cf-jref st "nKvHeads")))
           (nre  (cf-jint (cf-jref st "nRoutedExperts")))
           (nept (cf-jint (cf-jref st "nExpertsPerTok")))
           (moe? (cf-jbool (cf-jref st "isMoe")))
           (dw   (cf-jint (cf-jref st "defaultWin")))
           (xw   (cf-jint (cf-jref st "maxWin")))
           (mw   (cf-jint (cf-jref st "maxW")))
           (ub   (cf-jint (cf-jref st "uniqueBindings")))
           (spec (.mix (.o n-heads: nh n-kv-heads: nkv
                           ffn-kind: (if moe? 'sparse-moe 'dense-swiglu)
                           n-routed-experts: nre n-experts-per-tok: nept)
                       Gemma4Moe26BModelProfile.))
           (pol  (.mix (.o max-w: mw default-window: dw max-window: xw
                           w-candidates: (list dw))
                       Gemma4SpecProfile.))
           (idx  (index-weight-binding-entries (%mk-wbe-list ub))))
      (cf-assert-true! "replay-spec-ok" (model-family-spec-coherent? spec))
      (cf-assert-true! "replay-pol-ok" (spec-policy-coherent? pol))
      (cf-assert-eq! "replay-idx-len" (hash-length idx) ub)))

  boundary-check!:
  (lambda ()
    (let ((empty-sym (string->symbol "")))
      ;; 1. O(1) eq? domain sets
      (for-each (lambda (s) (cf-assert-true! "sk-ok" (model-spec-state-kind-valid? s)))
                '(paged-kv mla-latent ssm-snapshot))
      (cf-assert-false! "sk-bad" (model-spec-state-kind-valid? 'disk-kv))
      (cf-assert-false! "sk-nonsym" (model-spec-state-kind-valid? "paged-kv"))
      (for-each (lambda (d) (cf-assert-true! "wd-ok" (model-spec-weight-dtype-valid? d)))
                '(fp8_e4m3 q4_0 mxfp4 f16 ptq1_0 q2t f32 bf16))
      (cf-assert-false! "wd-bad" (model-spec-weight-dtype-valid? 'int3))
      (cf-assert-false! "wd-nonsym" (model-spec-weight-dtype-valid? "q4_0"))

      ;; 2. Live profiles + optional-slot defaults + boundary corners
      (cf-assert-true! "live-moe-ok" (model-family-spec-coherent? Gemma4Moe26BModelProfile.))
      (cf-assert-true! "live-dense-ok" (model-family-spec-coherent? Gemma4Dense31BModelProfile.))
      (cf-assert-true! "live-spec-pol-ok" (spec-policy-coherent? Gemma4SpecProfile.))
      (cf-assert-true! "min-spec-defaults-ok"
        (model-family-spec-coherent?
          (.o profile-id: 'min-p state-kind: 'paged-kv weight-dtype: 'q4_0
              attention-kind: 'gqa ffn-kind: 'dense-swiglu
              n-layers: 1 hidden-dim: 64 n-heads: 4 n-kv-heads: 4
              head-dim: 16 vocab-size: 100 kv-block-bytes: 1024)))
      (cf-assert-true! "ssm-spec-ok"
        (model-family-spec-coherent?
          (.mix (.o state-kind: 'ssm-snapshot ssm-slot-bytes: 4096
                    attention-kind: 'hybrid-deltanet
                    qsa-block-budget: 36 qsa-sink-blocks: 4 qsa-local-blocks: 32)
                Gemma4Dense31BModelProfile.)))
      (cf-assert-true! "moe-nept-eq-nre-ok"
        (model-family-spec-coherent?
          (.mix (.o n-routed-experts: 8 n-experts-per-tok: 8) Gemma4Moe26BModelProfile.)))

      ;; 3. Fail-closed ModelFamilySpecContract rejections
      (cf-assert-false! "spec-nonobj" (model-family-spec-coherent? 'bad))
      (cf-assert-false! "spec-missing" (model-family-spec-coherent? (.o profile-id: 'x)))
      (cf-assert-false! "spec-empty-pid" (model-family-spec-coherent? (.mix (.o profile-id: empty-sym) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-bad-sk" (model-family-spec-coherent? (.mix (.o state-kind: 'bad) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-bad-wd" (model-family-spec-coherent? (.mix (.o weight-dtype: 'bad) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-bad-ak" (model-family-spec-coherent? (.mix (.o attention-kind: 'bad) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-bad-fk" (model-family-spec-coherent? (.mix (.o ffn-kind: 'bad) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-nl0" (model-family-spec-coherent? (.mix (.o n-layers: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-hd0" (model-family-spec-coherent? (.mix (.o hidden-dim: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-nh0" (model-family-spec-coherent? (.mix (.o n-heads: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-nkv0" (model-family-spec-coherent? (.mix (.o n-kv-heads: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-nkv-gt-nh" (model-family-spec-coherent? (.mix (.o n-heads: 8 n-kv-heads: 16) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-nh-indivisible" (model-family-spec-coherent? (.mix (.o n-heads: 16 n-kv-heads: 5) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-hdim0" (model-family-spec-coherent? (.mix (.o head-dim: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-hdim-odd" (model-family-spec-coherent? (.mix (.o head-dim: 127) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-vs0" (model-family-spec-coherent? (.mix (.o vocab-size: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-kvb0" (model-family-spec-coherent? (.mix (.o kv-block-bytes: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-ssm-neg" (model-family-spec-coherent? (.mix (.o ssm-slot-bytes: -1) Gemma4Dense31BModelProfile.)))
      (cf-assert-false! "spec-ssm-zero" (model-family-spec-coherent? (.mix (.o state-kind: 'ssm-snapshot ssm-slot-bytes: 0) Gemma4Dense31BModelProfile.)))
      (cf-assert-false! "spec-moe-nre0" (model-family-spec-coherent? (.mix (.o n-routed-experts: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-moe-nept0" (model-family-spec-coherent? (.mix (.o n-experts-per-tok: 0) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-moe-nept-gt-nre" (model-family-spec-coherent? (.mix (.o n-routed-experts: 4 n-experts-per-tok: 8) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-dense-nre-nz" (model-family-spec-coherent? (.mix (.o n-routed-experts: 4) Gemma4Dense31BModelProfile.)))
      (cf-assert-false! "spec-qsa-neg-sink" (model-family-spec-coherent? (.mix (.o qsa-sink-blocks: -1) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-qsa-neg-loc" (model-family-spec-coherent? (.mix (.o qsa-local-blocks: -1) Gemma4Moe26BModelProfile.)))
      (cf-assert-false! "spec-qsa-over-budget" (model-family-spec-coherent? (.mix (.o qsa-block-budget: 32 qsa-sink-blocks: 4 qsa-local-blocks: 29) Gemma4Moe26BModelProfile.)))

      ;; 4. SpecPolicyContract coherence & boundaries
      (cf-assert-true! "pol-min-ok"
        (spec-policy-coherent?
          (.o profile-id: 'min-sp max-w: 4 default-window: 2 max-window: 4
              max-verify-rows: 16 moe-unique-expert-cap: 8)))
      (cf-assert-true! "pol-srm0-empty-wc"
        (spec-policy-coherent?
          (.mix (.o ssm-ring-max-mib: 0 w-candidates: '()) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-nonobj" (spec-policy-coherent? 'bad))
      (cf-assert-false! "pol-missing" (spec-policy-coherent? (.o profile-id: 'x)))
      (cf-assert-false! "pol-mw0" (spec-policy-coherent? (.mix (.o max-w: 0 default-window: 0 max-window: 0) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-dw0" (spec-policy-coherent? (.mix (.o default-window: 0) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-dw-gt-xw" (spec-policy-coherent? (.mix (.o default-window: 5 max-window: 4 max-w: 6) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-xw-gt-mw" (spec-policy-coherent? (.mix (.o default-window: 4 max-window: 7 max-w: 6) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-mvr0" (spec-policy-coherent? (.mix (.o max-verify-rows: 0) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-mec0" (spec-policy-coherent? (.mix (.o moe-unique-expert-cap: 0) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-srm-neg" (spec-policy-coherent? (.mix (.o ssm-ring-max-mib: -1) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-wc-dup" (spec-policy-coherent? (.mix (.o w-candidates: '(2 2 6)) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-wc-zero" (spec-policy-coherent? (.mix (.o w-candidates: '(0 2)) Gemma4SpecProfile.)))
      (cf-assert-false! "pol-wc-gt-mw" (spec-policy-coherent? (.mix (.o w-candidates: '(2 4 7)) Gemma4SpecProfile.)))

      ;; 5. WeightBindingEntry & O(N) single-pass indexer
      (let ((e-gguf (%mk-wbe 'tok-embed 'global 'identity '(required tie-embed) "token_embd.weight" ""))
            (e-st   (%mk-wbe 'attn-q 'all-layers 'expert-3d-or-per-exp '(optional force-f32 vector alias) "" "layers.%d.q")))
        (cf-assert-true! "wbe-gguf-ok" (weight-binding-entry-coherent? e-gguf))
        (cf-assert-true! "wbe-st-ok" (weight-binding-entry-coherent? e-st))
        (cf-assert-false! "wbe-nonobj" (weight-binding-entry-coherent? 'bad))
        (cf-assert-false! "wbe-missing" (weight-binding-entry-coherent? (.o role: 'tok-embed)))
        (cf-assert-false! "wbe-empty-role" (weight-binding-entry-coherent? (%mk-wbe empty-sym 'global 'identity '() "a" "")))
        (cf-assert-false! "wbe-bad-lf" (weight-binding-entry-coherent? (%mk-wbe 'x 'bad-lf 'identity '() "a" "")))
        (cf-assert-false! "wbe-bad-tf" (weight-binding-entry-coherent? (%mk-wbe 'x 'global 'bad-tf '() "a" "")))
        (cf-assert-false! "wbe-both-empty" (weight-binding-entry-coherent? (%mk-wbe 'x 'global 'identity '() "" "")))
        (cf-assert-false! "wbe-bad-flag" (weight-binding-entry-coherent? (%mk-wbe 'x 'global 'identity '(bad-flag) "a" "")))
        (let ((idx (index-weight-binding-entries (list e-gguf e-st))))
          (cf-assert-eq! "idx-size" (hash-length idx) 2)
          (cf-assert-true! "idx-hit" (eq? (hash-get idx '(tok-embed . global)) e-gguf)))
        (cf-assert-true! "idx-dup-throws"
          (cf-rejects-error? (lambda () (index-weight-binding-entries (list e-gguf e-gguf)))))
        (cf-assert-true! "idx-bad-entry-throws"
          (cf-rejects-error? (lambda () (index-weight-binding-entries (list (%mk-wbe 'x 'global 'identity '() "" "")))))))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let ((idx (index-weight-binding-entries (%mk-wbe-list 3))))
      (cf-assert-true! "w-spec" (model-family-spec-coherent? Gemma4Moe26BModelProfile.))
      (cf-assert-true! "w-pol" (spec-policy-coherent? Gemma4SpecProfile.))
      (cf-assert-eq! "w-idx" (hash-length idx) 3)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nh   (cf-jint (cf-jref final-st "nHeads")))
           (nkv  (cf-jint (cf-jref final-st "nKvHeads")))
           (nre  (cf-jint (cf-jref final-st "nRoutedExperts")))
           (nept (cf-jint (cf-jref final-st "nExpertsPerTok")))
           (dw   (cf-jint (cf-jref final-st "defaultWin")))
           (xw   (cf-jint (cf-jref final-st "maxWin")))
           (mw   (cf-jint (cf-jref final-st "maxW")))
           (bad-spec (.mix (.o n-heads: nh n-kv-heads: nkv ffn-kind: 'sparse-moe
                               n-routed-experts: nre n-experts-per-tok: nept)
                           Gemma4Moe26BModelProfile.))
           (bad-pol  (.mix (.o default-window: dw max-window: xw max-w: mw)
                           Gemma4SpecProfile.))
           (dup-e    (%mk-wbe 'dup-role 'all-layers 'identity '(required) "blk.%d.dup" "")))
      (cf-assert-false! "attack-bad-spec" (model-family-spec-coherent? bad-spec))
      (cf-assert-false! "attack-bad-pol" (spec-policy-coherent? bad-pol))
      (cf-assert-true! "attack-dup-throws"
        (cf-rejects-error? (lambda () (index-weight-binding-entries (list dup-e dup-e))))))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceModelSpecContractsSpec. args))
