;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/config/governed-reload.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/governed-reload)

(include "conformance-funflow-runner.ss")

(.def (RuntimeConfigGovernedReloadSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-config-governed-reload-safety"
  source-path:          "runtime/config/governed-reload.ss"
  boundary-probe-id:    "runtime-config-governed-reload-safety:bounds"
  concurrency-probe-id: "runtime-config-governed-reload-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing & coordinator capabilities/specialization
    (cf-assert-true!  "sealed"    (governed-reload-sealed?))
    (cf-assert-true!  "coord-obj" (object? ConfigGovernanceCoordinator.))
    (cf-assert-true!  "zero-ulp"  (.@ ConfigGovernanceCoordinator. zero-ulp-exact?))
    (cf-assert-true!  "caps-pair" (pair? (engine-capabilities ConfigGovernanceCoordinator.)))
    (let ((sp-cold (engine-specialize ConfigGovernanceCoordinator. ColdNoveltyServingRegime.))
          (sp-rec  (engine-specialize ConfigGovernanceCoordinator. RecurrentBarrierServingRegime.)))
      (cf-assert-eq!   "sp-cold-k" (cdr (assq 'regime-key sp-cold)) 'cold-novelty)
      (cf-assert-true! "sp-cold-l" (cdr (assq 'strict-cold-slot-lock? sp-cold)))
      (cf-assert-eq!   "sp-rec-k"  (cdr (assq 'regime-key sp-rec))  'recurrent-barrier)
      (cf-assert-true! "sp-rec-l"  (cdr (assq 'strict-cold-slot-lock? sp-rec))))

    ;; 2. Pure admissibility predicate boundaries & fail-closed rejections
    (cf-assert-true!  "lock-cold" (config-coordinator-strict-cold-lock? 'cold-novelty #f))
    (cf-assert-true!  "lock-expl" (config-coordinator-strict-cold-lock? 'custom-regime #t))
    (cf-assert-false! "lock-off"  (config-coordinator-strict-cold-lock? 'custom-regime #f))
    (cf-assert-true!  "adm-ok"    (config-governed-reload-admissible? 'cold-novelty #f 1 1 0 0 0))
    (cf-assert-true!  "adm-adv"   (config-governed-reload-admissible? 'cold-novelty #t 1 3 0 0 0))
    (cf-assert-false! "adm-b0"    (config-governed-reload-admissible? 'cold-novelty #t 0 1 0 0 0))
    (cf-assert-false! "adm-reg"   (config-governed-reload-admissible? 'cold-novelty #t 3 2 0 0 0))
    (cf-assert-false! "adm-wr"    (config-governed-reload-admissible? 'cold-novelty #t 1 2 1 0 0))
    (cf-assert-false! "adm-tr"    (config-governed-reload-admissible? 'cold-novelty #t 1 2 0 1 0))
    (cf-assert-false! "adm-ba"    (config-governed-reload-admissible? 'cold-novelty #t 1 2 0 0 1))
    (cf-assert-false! "adm-nolk"  (config-governed-reload-admissible? 'custom-regime #f 1 2 0 0 0))

    ;; 3. Live DynamicConfigRuntime governed reload, shadow promotion, pin, rollback & telemetry
    (let ((rt (make-dynamic-config-runtime)))
      (cf-assert-true!  "adm-empty" (engine-contract-admissible? ConfigGovernanceCoordinator. '()))
      (cf-assert-false! "adm-badc"  (engine-contract-admissible? ConfigGovernanceCoordinator. 42))
      (cf-assert-true!  "adm-rt"    (engine-contract-admissible?
                                      ConfigGovernanceCoordinator.
                                      (list (cons 'runtime rt) (cons 'domain 'serving))))
      (cf-assert-false! "adm-miss"  (engine-contract-admissible?
                                      ConfigGovernanceCoordinator.
                                      (list (cons 'runtime rt) (cons 'domain 'no-such-domain))))
      (let ((tel0 (config-coordinator-telemetry rt 'serving)))
        (cf-assert-eq! "gen-init" (cdr (assq 'active-gen tel0)) 1)
        (cf-assert-eq! "torn-0"   (cdr (assq 'torn-reads tel0)) 0))
      ;; Reload empty JSON overlay & Scheme overlay under strict cold-lock
      (config-coordinator-reload-json! rt 'serving "{}" 'cold-novelty #t)
      (let ((tel1 (config-coordinator-telemetry rt 'serving)))
        (cf-assert-true! "gen-adv1" (fx>= (cdr (assq 'active-gen tel1)) 2)))
      (config-coordinator-reload-scheme! rt 'serving "(poo-overlay)" 'cold-novelty #t)
      (let* ((tel2 (config-coordinator-telemetry rt 'serving))
             (g2   (cdr (assq 'active-gen tel2))))
        (cf-assert-true! "gen-adv2" (fx>= g2 3))
        (let-values (((sh-ok? sh-base sh) (config-coordinator-eval-shadow rt 'serving "{}" #f)))
          (cf-assert-true! "sh-ok" sh-ok?)
          (cf-assert-eq!   "sh-bg" sh-base g2)
          ;; Forged shadow snapshot must fail closed
          (let-values (((f-ok? _fg _fn) (config-coordinator-promote-shadow! rt 'serving g2 '#(forged))))
            (cf-assert-false! "sh-forged-rej" f-ok?))
          (let-values (((p-ok? p-gen _pn) (config-coordinator-promote-shadow! rt 'serving g2 sh)))
            (cf-assert-true! "prom-ok"  p-ok?)
            (cf-assert-true! "gen-prom" (fx> p-gen g2))))
        ;; Pinning wave must read tear-free snapshot and unwind cleanly
        (let ((pinned-ok? (config-coordinator-with-pinned rt 'serving (lambda (_gen _proto _desc) #t))))
          (cf-assert-true! "pin-ok" pinned-ok?))
        (cf-assert-eq! "pins-0" (cdr (assq 'pinned-waves (config-coordinator-telemetry rt 'serving))) 0)
        ;; Monotonic non-resurrecting rollback
        (config-coordinator-rollback! rt 'serving)
        (cf-assert-true! "adm-post" (engine-contract-admissible?
                                      ConfigGovernanceCoordinator.
                                      (list (cons 'runtime rt) (cons 'domain 'serving)))))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true!  "p8-seal" (governed-reload-sealed?))
    (cf-assert-true!  "p8-adm"  (config-governed-reload-admissible? 'cold-novelty #t 1 (fx+ wid 1) 0 0 0))
    (cf-assert-false! "p8-rej"  (config-governed-reload-admissible? 'cold-novelty #t (fx+ wid 2) (fx+ wid 1) 0 0 0)))

  check-state!:
  (lambda (st tag)
    (let ((gen    (cf-st-get st "activeGen" 0))
          (hlen   (cf-st-get st "historyLen" 0))
          (coldl  (cf-st-get st "coldLocked" #f))
          (torn   (cf-st-get st "tornReads" 1))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":gen-lo") (and (fixnum? gen) (fx>= gen 1)))
      (cf-assert-true!  (string-append tag ":gen-hi") (fx<= gen 6))
      (cf-assert-true!  (string-append tag ":hlen")   (and (fixnum? hlen) (fx>= hlen 1)))
      (cf-assert-true!  (string-append tag ":cold")   coldl)
      (cf-assert-eq!    (string-append tag ":torn")   torn 0)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeConfigGovernedReloadSafetySpec. args))
