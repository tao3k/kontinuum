;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%tier-from-idx idx)
  (cond
    ((fx= idx 0) 'universal-fallback)
    ((fx= idx 1) 'dynamic-ai-adapted)
    ((fx= idx 2) 'profile-verified)
    (else 'forged-tier)))

(def (%mk-spec tier sc nf zf ef)
  (.o platform-id: 'test-platform
      adaptation-tier: tier
      models-ext-id: 'test-models
      ops-ext-id: 'test-ops
      gemma-default-softcap: sc
      coalesced-narrow-factor: nf
      zero-shift-factor: zf
      fp32-epilogue-factor: ef))

(.def (ProfilesPlatformsTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-platforms-catalog-and-factor-types-safety"
  source-path:          "profiles/platforms/types.ss"
  boundary-probe-id:    "profiles-platforms-catalog-and-factor-types-safety:bounds"
  concurrency-probe-id: "profiles-platforms-catalog-and-factor-types-safety:p8-storm"
  attack-probe-id:      "profiles-platforms-catalog-and-factor-types-safety:attack:dup-key-or-bad-fac"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((tier (%tier-from-idx (cf-jint (cf-jref st "tierIdx"))))
           (sc   (/ (exact->inexact (cf-jint (cf-jref st "softcapX100"))) 100.0))
           (nf   (/ (exact->inexact (cf-jint (cf-jref st "narrowX100"))) 100.0))
           (zf   (/ (exact->inexact (cf-jint (cf-jref st "zshiftX100"))) 100.0))
           (ef   (/ (exact->inexact (cf-jint (cf-jref st "fp32EpiX100"))) 100.0))
           (spec (%mk-spec tier sc nf zf ef)))
      (cf-assert-true! "replay-tier-ok" (platform-adaptation-tier-valid? tier))
      (cf-assert-true! "replay-spec-ok" (machine-profile-spec-valid? spec))
      (cf-assert-eq! "replay-validate-id" (validate-machine-profile-spec! spec) spec)))

  boundary-check!:
  (lambda ()
    ;; 1. Closed adaptation tier alphabet
    (for-each (lambda (t)
                (cf-assert-true! "tier-ok" (platform-adaptation-tier-valid? t))
                (cf-assert-true! "tier-type-ok" (element? AdaptationTierSymbol t)))
              '(profile-verified dynamic-ai-adapted universal-fallback))
    (cf-assert-false! "tier-bad" (platform-adaptation-tier-valid? 'unverified-hack))
    (cf-assert-false! "tier-type-bad" (element? AdaptationTierSymbol 'unverified-hack))

    ;; 2. Positive finite factor and non-negative finite softcap domains
    (for-each (lambda (x)
                (cf-assert-true! "pos-fac-ok" (platform-positive-finite-factor? x))
                (cf-assert-true! "pos-fac-type-ok" (element? PositiveFiniteFactorType x)))
              '(0.01 0.78 1.0 1.03 4.0))
    (for-each (lambda (x)
                (cf-assert-false! "pos-fac-bad" (platform-positive-finite-factor? x))
                (cf-assert-false! "pos-fac-type-bad" (element? PositiveFiniteFactorType x)))
              '(0.0 -0.01 -1.0 +inf.0 -inf.0 +nan.0 'sym))

    (for-each (lambda (x) (cf-assert-true! "nn-ok" (platform-nonneg-finite-real? x))) '(0.0 0.5 50.0))
    (for-each (lambda (x) (cf-assert-false! "nn-bad" (platform-nonneg-finite-real? x))) '(-0.01 -50.0 +inf.0 +nan.0 'sym))

    ;; 3. Hybrid O(N) model-catalog-keys-unique? across small (<=8) and hash (>8) regimes
    (let ((small-ok '((m1 . 1) (m2 . 2) (m3 . 3)))
          (small-dup '((m1 . 1) (m2 . 2) (m1 . 3)))
          (large-ok (list '(m0 . 0) '(m1 . 1) '(m2 . 2) '(m3 . 3) '(m4 . 4)
                          '(m5 . 5) '(m6 . 6) '(m7 . 7) '(m8 . 8) '(m9 . 9) '(m10 . 10)))
          (large-dup-early (list '(m0 . 0) '(m1 . 1) '(m2 . 2) '(m3 . 3) '(m4 . 4)
                                 '(m5 . 5) '(m6 . 6) '(m7 . 7) '(m8 . 8) '(m0 . 9)))
          (large-dup-late (list '(m0 . 0) '(m1 . 1) '(m2 . 2) '(m3 . 3) '(m4 . 4)
                                '(m5 . 5) '(m6 . 6) '(m7 . 7) '(m8 . 8) '(m9 . 9) '(m9 . 10))))
      (cf-assert-true! "solo-uniq-ok" (model-catalog-keys-unique? '((solo . 1))))
      (cf-assert-false! "solo-bad-key" (model-catalog-keys-unique? '(("str" . 1))))
      (cf-assert-true! "small-uniq-ok" (model-catalog-keys-unique? small-ok))
      (cf-assert-false! "small-dup-bad" (model-catalog-keys-unique? small-dup))
      (cf-assert-true! "large-uniq-ok" (model-catalog-keys-unique? large-ok))
      (cf-assert-false! "large-dup-early" (model-catalog-keys-unique? large-dup-early))
      (cf-assert-false! "large-dup-late" (model-catalog-keys-unique? large-dup-late))
      (cf-assert-false! "empty-cat-bad" (model-catalog-keys-unique? '()))
      (cf-assert-false! "malformed-pair" (model-catalog-keys-unique? '(bad-atom)))
      (cf-assert-false! "non-sym-key" (model-catalog-keys-unique? '(("str" . 1)))))

    ;; 4. MachineProfileSpec validation & single-field invalidation
    (let ((good (%mk-spec 'profile-verified 0.0 0.88 0.78 1.03)))
      (cf-assert-true! "spec-good" (machine-profile-spec-valid? good))
      (cf-assert-eq! "spec-validate-id" (validate-machine-profile-spec! good) good))
    (for-each (lambda (bad)
                (cf-assert-false! "bad-spec-pred" (machine-profile-spec-valid? bad))
                (cf-assert-rejects! "bad-spec-validate" (lambda () (validate-machine-profile-spec! bad))))
              (list
                'not-an-obj
                (.o platform-id: 'missing-slots)
                (%mk-spec 'bad-tier 0.0 1.0 0.78 1.03)
                (%mk-spec 'profile-verified -0.1 1.0 0.78 1.03)
                (%mk-spec 'profile-verified +nan.0 1.0 0.78 1.03)
                (%mk-spec 'profile-verified 0.0 0.0 0.78 1.03)
                (%mk-spec 'profile-verified 0.0 1.0 -0.5 1.03)
                (%mk-spec 'profile-verified 0.0 1.0 0.78 +inf.0))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k    (fxmodulo (fx+ tid iter) 3))
           (tier (%tier-from-idx k))
           (spec (%mk-spec tier 0.0 0.88 0.78 1.03)))
      (cf-assert-true! "w-spec-ok" (machine-profile-spec-valid? spec))
      (cf-assert-true! "w-uniq-ok" (model-catalog-keys-unique? '((a . 1) (b . 2) (c . 3))))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((tier (%tier-from-idx (cf-jint (cf-jref final-st "tierIdx"))))
           (sc   (/ (exact->inexact (cf-jint (cf-jref final-st "softcapX100"))) 100.0))
           (nf   (/ (exact->inexact (cf-jint (cf-jref final-st "narrowX100"))) 100.0))
           (zf   (/ (exact->inexact (cf-jint (cf-jref final-st "zshiftX100"))) 100.0))
           (ef   (/ (exact->inexact (cf-jint (cf-jref final-st "fp32EpiX100"))) 100.0))
           (bad  (%mk-spec tier sc nf zf ef)))
      (cf-assert-false! "attack-tier-bad" (platform-adaptation-tier-valid? tier))
      (cf-assert-false! "attack-fac-bad" (platform-positive-finite-factor? nf))
      (cf-assert-false! "attack-dup-bad" (model-catalog-keys-unique? '((dup . 1) (dup . 2))))
      (cf-assert-false! "attack-spec-bad" (machine-profile-spec-valid? bad))
      (cf-assert-rejects! "attack-spec-rejects" (lambda () (validate-machine-profile-spec! bad))))))

(def (main . args)
  (conformance-funflow-main! ProfilesPlatformsTypesSpec. args))
