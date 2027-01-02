;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/temporal-causality/features/declarative-operator/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ReasoningDeclarativeOperatorTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-declarative-operator-types-safety"
  source-path:          "reasoning/temporal-causality/features/declarative-operator/types.ss"
  boundary-probe-id:    "reasoning-declarative-operator-types-safety:bounds"
  concurrency-probe-id: "reasoning-declarative-operator-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Slot-kind O(1) membership & POO scope materialization
    (cf-assert-true!  "kind-enum"   (causal-slot-kind-valid? 'fact-enum))
    (cf-assert-true!  "kind-int"    (causal-slot-kind-valid? 'resource-int))
    (cf-assert-false! "kind-bad"    (causal-slot-kind-valid? 'unknown-kind))
    (cf-assert-false! "kind-nonstr" (causal-slot-kind-valid? "fact-enum"))
    (cf-assert-true!  "scope-obj"   (object? DeclarativeOperatorScopeType))

    ;; 2. causal-slot-spec coherence & fail-closed constructor
    (let* ((s-enum (make-checked-causal-slot-spec
                     "door_state" 'fact-enum 'door 'status '(("open" . open) ("closed" . closed))
                     0 0 #t 0 1))
           (s-int  (make-checked-causal-slot-spec
                     "fuel_level" 'resource-int 'tank 'fuel '()
                     0 100 #t 0 2)))
      (cf-assert-true! "slot-enum-ok" (causal-slot-spec-coherent? s-enum))
      (cf-assert-true! "slot-int-ok"  (causal-slot-spec-coherent? s-int))
      (cf-assert-false! "slot-non"    (causal-slot-spec-coherent? 'nope))
      (cf-assert-rejects! "slot-empty-key"
        (lambda () (make-checked-causal-slot-spec "" 'resource-int 'a 'b '() 0 1 #t 0 0)))
      (cf-assert-rejects! "slot-bad-kind"
        (lambda () (make-checked-causal-slot-spec "k" 'bogus 'a 'b '() 0 1 #t 0 0)))
      (cf-assert-rejects! "slot-empty-enum"
        (lambda () (make-checked-causal-slot-spec "k" 'fact-enum 'a 'b '() 0 0 #t 0 0)))
      (cf-assert-rejects! "slot-dup-enum"
        (lambda () (make-checked-causal-slot-spec "k" 'fact-enum 'a 'b '(("x" . a) ("x" . b)) 0 0 #t 0 0)))
      (cf-assert-rejects! "slot-inv-range"
        (lambda () (make-checked-causal-slot-spec "k" 'resource-int 'a 'b '() 10 5 #t 0 0)))
      (cf-assert-rejects! "slot-neg-win"
        (lambda () (make-checked-causal-slot-spec "k" 'resource-int 'a 'b '() 0 10 #t -1 0)))

      ;; 3. resource-delta-envelope coherence & fail-closed constructor
      (let ((e1 (make-checked-resource-delta-envelope 'fuel -5.0 5.0)))
        (cf-assert-true!  "env-ok"  (resource-delta-envelope-coherent? e1))
        (cf-assert-false! "env-non" (resource-delta-envelope-coherent? 'nope))
        (cf-assert-rejects! "env-inv"
          (lambda () (make-checked-resource-delta-envelope 'fuel 10.0 2.0)))
        (cf-assert-rejects! "env-nan"
          (lambda () (make-checked-resource-delta-envelope 'fuel +nan.0 1.0)))

        ;; 4. declarative-operator-schema coherence (unique wire-keys, unique envelopes, egress bounds)
        (let* ((sch-ok (make-declarative-operator-schema
                         'op1 "sha256:abc" '() (list s-enum s-int) (list e1)
                         '((door . status)) 0.0 10.0 'fallback "tmpl"))
               (sch-dup-slot (make-declarative-operator-schema
                               'op1 "sha256:abc" '() (list s-enum s-enum) (list e1)
                               '((door . status)) 0.0 10.0 'fallback "tmpl"))
               (sch-dup-env (make-declarative-operator-schema
                              'op1 "sha256:abc" '() (list s-enum) (list e1 e1)
                              '((door . status)) 0.0 10.0 'fallback "tmpl"))
               (sch-bad-egress (make-declarative-operator-schema
                                 'op1 "sha256:abc" '() (list s-enum) (list e1)
                                 '((door . status)) 10.0 2.0 'fallback "tmpl"))
               (sch-bad-pred (make-declarative-operator-schema
                               'op1 "sha256:abc" '() (list s-enum) (list e1)
                               '(("bad" . status)) 0.0 10.0 'fallback "tmpl")))
          (cf-assert-true!  "sch-ok"         (declarative-operator-schema-coherent? sch-ok))
          (cf-assert-false! "sch-dup-slot"   (declarative-operator-schema-coherent? sch-dup-slot))
          (cf-assert-false! "sch-dup-env"    (declarative-operator-schema-coherent? sch-dup-env))
          (cf-assert-false! "sch-bad-egress" (declarative-operator-schema-coherent? sch-bad-egress))
          (cf-assert-false! "sch-bad-pred"   (declarative-operator-schema-coherent? sch-bad-pred))
          (cf-assert-false! "sch-non"        (declarative-operator-schema-coherent? 'nope)))))

    ;; 5. declarative-lifter-outcome & render-invariant-verdict coherence
    (let* ((out-ok  (make-declarative-lifter-outcome '() '((fuel . 50)) '() '() '("door_state") 0))
           (out-neg (make-declarative-lifter-outcome '() '((fuel . 50)) '() '() '() -1))
           (out-res (make-declarative-lifter-outcome '() '(("bad" . 50)) '() '() '() 0))
           (out-amb (make-declarative-lifter-outcome '() '() '() '() '("") 0))
           (v-ok    (make-checked-render-invariant-verdict #t '()))
           (v-bad   (make-checked-render-invariant-verdict #f '("missing-step"))))
      (cf-assert-true!  "out-ok"  (declarative-lifter-outcome-coherent? out-ok))
      (cf-assert-false! "out-neg" (declarative-lifter-outcome-coherent? out-neg))
      (cf-assert-false! "out-res" (declarative-lifter-outcome-coherent? out-res))
      (cf-assert-false! "out-amb" (declarative-lifter-outcome-coherent? out-amb))
      (cf-assert-true!  "v-ok"    (render-invariant-verdict-coherent? v-ok))
      (cf-assert-true!  "v-bad"   (render-invariant-verdict-coherent? v-bad))
      (cf-assert-rejects! "v-true-with-viol"
        (lambda () (make-checked-render-invariant-verdict #t '("v1"))))
      (cf-assert-rejects! "v-false-no-viol"
        (lambda () (make-checked-render-invariant-verdict #f '())))))

  state-check!:
  (lambda (st _idx)
    (let* ((lo  (cf-jint  (cf-jref st "minDelta")))
           (hi  (cf-jint  (cf-jref st "maxDelta")))
           (vc  (cf-jint  (cf-jref st "violationCount")))
           (vv  (cf-jbool (cf-jref st "verdictValid")))
           (rej (cf-jint  (cf-jref st "rejectedTokens")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (env (make-checked-resource-delta-envelope 'res (exact->inexact lo) (exact->inexact hi)))
           (vs  (let lp ((k vc) (acc '())) (if (fx<= k 0) acc (lp (fx- k 1) (cons "v" acc)))))
           (vrd (make-checked-render-invariant-verdict vv vs))
           (out (make-declarative-lifter-outcome '() '((res . 1)) '() '() '() rej)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-env-coh"   (resource-delta-envelope-coherent? env))
      (cf-assert-true!  "st-vrd-coh"   (render-invariant-verdict-coherent? vrd))
      (cf-assert-true!  "st-out-coh"   (declarative-lifter-outcome-coherent? out))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((lo (fx- 0 (fx+ 1 (fxmodulo wid 5))))
           (hi (fx+ 1 (fxmodulo it 7)))
           (env (make-checked-resource-delta-envelope 'fuel (exact->inexact lo) (exact->inexact hi)))
           (vrd (make-checked-render-invariant-verdict #t '())))
      (cf-assert-true! "w-kind" (causal-slot-kind-valid? 'fact-enum))
      (cf-assert-true! "w-env"  (resource-delta-envelope-coherent? env))
      (cf-assert-true! "w-vrd"  (render-invariant-verdict-coherent? vrd))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((lo  (cf-jint  (cf-jref final-st "minDelta")))
          (hi  (cf-jint  (cf-jref final-st "maxDelta")))
          (vv  (cf-jbool (cf-jref final-st "verdictValid")))
          (rej (cf-jint  (cf-jref final-st "rejectedTokens"))))
      (cf-assert-false! "attack-inv-env-rejected"
        (resource-delta-envelope-coherent?
          (make-resource-delta-envelope 'fuel (exact->inexact lo) (exact->inexact hi))))
      (cf-assert-false! "attack-contradictory-verdict-rejected"
        (render-invariant-verdict-coherent?
          (make-render-invariant-verdict vv '("v1" "v2" "v3"))))
      (cf-assert-false! "attack-neg-rej-rejected"
        (declarative-lifter-outcome-coherent?
          (make-declarative-lifter-outcome '() '() '() '() '() rej))))))

(def (main . args)
  (conformance-funflow-main! ReasoningDeclarativeOperatorTypesSafetySpec. args))
