;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/config/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ProfilesConfigDomainSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-config-domain-validation-and-alias-resolution-safety"
  source-path:          "profiles/config/objects.ss"
  boundary-probe-id:    "profiles-config-domain-validation-and-alias-resolution-safety:bounds"
  concurrency-probe-id: "profiles-config-domain-validation-and-alias-resolution-safety:p8-storm"
  attack-probe-id:      "profiles-config-domain-validation-and-alias-resolution-safety:attack:budget-or-cyclic-alias"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sl   (cf-jint (cf-jref st "sliceUs")))
           (hs   (cf-jint (cf-jref st "hostSharePct")))
           (tmb  (cf-jint (cf-jref st "thinkMinBudget")))
           (tmx  (cf-jint (cf-jref st "thinkingMaxTokens")))
           (jp   (cf-jint (cf-jref st "jitterPct")))
           (py   (cf-jint (cf-jref st "pacedYieldUs")))
           (hops (cf-jint (cf-jref st "aliasHops")))
           (p    (.cc HostSymbioticServingProfile.
                      slice-us: sl
                      host-share-pct: hs
                      vsync-yield-us: 200
                      enable-thinking: #t
                      think-min-budget: tmb
                      thinking-max-tokens: tmx))
           (desc (host-symbiotic-serving-proto->desc p))
           (got-py ((.@ p compute-wave-pacing) p jp)))
      (cf-assert-eq! "replay-slice" (host-symbiotic-serving-desc-slice-us desc) sl)
      (cf-assert-eq! "replay-paced-yield" got-py py)
      (let-values (((kind canon _entry notes)
                    (resolve-config-domain-entry DefaultConfigInterface.
                                                 (if (fx= hops 0) 'serving 'serving-policy))))
        (cf-assert-eq! "replay-domain-kind" kind 'active)
        (cf-assert-eq! "replay-domain-canon" canon 'serving)
        (cf-assert-eq! "replay-alias-hops" (length notes) hops))))

  boundary-check!:
  (lambda ()
    ;; 1. Exported scalar predicates
    (cf-assert-true! "think-mode-exact" (certified-thinking-mode? 'exact-lossless))
    (cf-assert-true! "think-mode-short" (certified-thinking-mode? 'certified-shortcircuit))
    (cf-assert-false! "think-mode-bad" (certified-thinking-mode? 'unchecked))
    (cf-assert-true! "fact-mode-dfa" (certified-fact-projection-mode? 'dfa-constrained))
    (cf-assert-false! "fact-mode-bad" (certified-fact-projection-mode? 'raw))
    (cf-assert-true! "safe-id-ok" (safe-model-catalog-id-str? "qwen4-35b-a3b-moe"))
    (cf-assert-false! "safe-id-empty" (safe-model-catalog-id-str? ""))
    (cf-assert-false! "safe-id-ctrl" (safe-model-catalog-id-str? "bad\nid"))
    (cf-assert-false! "safe-id-del" (safe-model-catalog-id-str? (string #\a (integer->char 127))))
    (cf-assert-true! "uniq-ids-ok" (profile-id-list-unique? '(a b c)))
    (cf-assert-false! "uniq-ids-dup" (profile-id-list-unique? '(a b a)))

    ;; 2. HostSymbioticServing validation boundaries + think-min-budget <= thinking-max-tokens
    (cf-assert-true! "default-serving-ok" (host-symbiotic-serving-desc? (host-symbiotic-serving-proto->desc HostSymbioticServingProfile.)))
    (cf-assert-rejects! "serving-slice-low"
      (lambda () (validate-host-symbiotic-serving-proto! (.cc HostSymbioticServingProfile. slice-us: 99))))
    (cf-assert-rejects! "serving-slice-high"
      (lambda () (validate-host-symbiotic-serving-proto! (.cc HostSymbioticServingProfile. slice-us: 1501))))
    (cf-assert-rejects! "serving-policy-nonzero"
      (lambda () (validate-host-symbiotic-serving-proto! (.cc HostSymbioticServingProfile. policy-bits: 1))))
    (cf-assert-rejects! "serving-role-boundary-false"
      (lambda () (validate-host-symbiotic-serving-proto! (.cc HostSymbioticServingProfile. rewind-role-boundary: #f))))
    (cf-assert-rejects! "serving-inverted-think-budget"
      (lambda () (validate-host-symbiotic-serving-proto!
                   (.cc HostSymbioticServingProfile. enable-thinking: #t think-min-budget: 512 thinking-max-tokens: 256))))
    ;; Equal boundary think-min-budget == thinking-max-tokens == 64 is admitted
    (cf-assert-true! "serving-equal-think-budget"
      (host-symbiotic-serving-desc?
        (host-symbiotic-serving-proto->desc
          (.cc HostSymbioticServingProfile. enable-thinking: #t think-min-budget: 64 thinking-max-tokens: 64))))

    ;; 3. Wave pacing guard & slice-ms alias finite guard
    (let ((pf (.@ HostSymbioticServingProfile. compute-wave-pacing))
          (ms-fn (cddr (assq 'slice-ms (.@ ServingConfigDomain. slot-aliases)))))
      (cf-assert-eq! "pacing-normal" (pf HostSymbioticServingProfile. 0) 200)
      (cf-assert-eq! "pacing-high-jitter" (pf HostSymbioticServingProfile. 16) 1000)
      (cf-assert-eq! "pacing-low-share"
        (pf (.cc HostSymbioticServingProfile. host-share-pct: 50) 5) 500)
      (cf-assert-rejects! "pacing-neg-jitter"
        (lambda () (pf HostSymbioticServingProfile. -1)))
      (cf-assert-eq! "slice-ms-valid" (ms-fn 1.2) 1200)
      (cf-assert-true! "slice-ms-inf-passthrough" (infinite? (ms-fn +inf.0))))

    ;; 4. ModelCatalog & ConfigDomainAlias resolution + cycle / non-symbol rejections
    (cf-assert-true! "default-model-cat-ok" (model-catalog-desc? (model-catalog-proto->desc ModelCatalogProfile.)))
    (cf-assert-rejects! "model-cat-dup-active"
      (lambda () (validate-model-catalog-proto!
                   (.cc ModelCatalogProfile. active-profile-ids: '(qwen4-35b-a3b-moe qwen4-35b-a3b-moe)))))
    (cf-assert-true! "domain-ids-nonempty" (fx>= (length (config-interface-domain-ids)) 10))
    (let-values (((k1 c1 _e1 _n1) (resolve-config-domain-entry DefaultConfigInterface. 'static-beam))
                 ((k2 _c2 _e2 _n2) (resolve-config-domain-entry DefaultConfigInterface. 'no-such-domain)))
      (cf-assert-eq! "retired-kind" k1 'retired)
      (cf-assert-eq! "retired-id" c1 'static-beam)
      (cf-assert-eq! "unknown-kind" k2 'unknown))
    (let ((cyclic-iface (.o a: (make-config-domain-alias 'b "loop-ab")
                            b: (make-config-domain-alias 'a "loop-ba"))))
      (cf-assert-rejects! "cyclic-alias-rejected"
        (lambda () (resolve-config-domain-entry cyclic-iface 'a))))
    (cf-assert-rejects! "non-obj-iface-rejected"
      (lambda () (resolve-config-domain-entry 'bad-iface 'serving)))
    (cf-assert-rejects! "non-sym-domain-rejected"
      (lambda () (resolve-config-domain-entry DefaultConfigInterface. "serving"))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((jp (if (fx= (fxmodulo (fx+ tid iter) 2) 0) 20 5))
           (py ((.@ HostSymbioticServingProfile. compute-wave-pacing) HostSymbioticServingProfile. jp)))
      (cf-assert-eq! "worker-pacing" py (if (fx> jp 15) 1000 200))
      (let-values (((k c _e _n) (resolve-config-domain-entry DefaultConfigInterface. 'model-catalog)))
        (cf-assert-eq! "worker-alias-kind" k 'active)
        (cf-assert-eq! "worker-alias-canon" c 'models))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sl  (cf-jint (cf-jref final-st "sliceUs")))
          (tmb (cf-jint (cf-jref final-st "thinkMinBudget")))
          (tmx (cf-jint (cf-jref final-st "thinkingMaxTokens")))
          (jp  (cf-jint (cf-jref final-st "jitterPct"))))
      (cf-assert-rejects! "attack-bad-serving"
        (lambda () (validate-host-symbiotic-serving-proto!
                     (.cc HostSymbioticServingProfile.
                          slice-us: sl
                          enable-thinking: #t
                          think-min-budget: tmb
                          thinking-max-tokens: tmx))))
      (cf-assert-rejects! "attack-neg-jitter"
        (lambda () ((.@ HostSymbioticServingProfile. compute-wave-pacing) HostSymbioticServingProfile. jp)))
      (let ((cyc (.o x: (make-config-domain-alias 'x "self-loop"))))
        (cf-assert-rejects! "attack-self-cycle-alias"
          (lambda () (resolve-config-domain-entry cyc 'x)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesConfigDomainSpec. args))
