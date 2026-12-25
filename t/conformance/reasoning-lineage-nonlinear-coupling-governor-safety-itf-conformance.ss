;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/lineage/nonlinear-coupling-governor.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/lineage/nonlinear-coupling-governor)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (ReasoningLineageNonlinearCouplingGovernorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-lineage-nonlinear-coupling-governor-safety"
  source-path:          "reasoning/lineage/nonlinear-coupling-governor.ss"
  boundary-probe-id:    "reasoning-lineage-nonlinear-coupling-governor-safety:bounds"
  concurrency-probe-id: "reasoning-lineage-nonlinear-coupling-governor-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing & overlay derivation
    (cf-assert-true! "sealed"  (nonlinear-coupling-governor-sealed?))
    (cf-assert-true! "gov-obj" (object? NonlinearCouplingGovernor.))
    (let ((der (derive-nonlinear-coupling-governor (.o governor-id: 'derived-nlcc))))
      (cf-assert-eq! "der-id" (.@ der governor-id) 'derived-nlcc))

    ;; 2. C5: Axiom-conditioned ban & surgical retraction
    (let* ((st   (create-axiom-ban-store))
           (slab (create-proto-slot-slab 64))
           (reg  (create-proto-rule-registry))
           (eid1 (proto-slab-upsert-entity! slab "ev:proto-1" 'protocol 'fact 3 1 10000 '())))
      (cf-assert-eq!    "prem-v1" (axiom-store-set-premise! st 'mem-cap 'small) 1)
      (cf-assert-eq!    "prem-v2" (axiom-store-set-premise! st 'other-ax 'fixed) 1)
      (cf-assert-eq!    "prem-g"  (axiom-store-get-premise st 'mem-cap #f) 'small)
      (cf-assert-eq!    "prem-d"  (axiom-store-get-premise st 'missing 'fb) 'fb)
      (axiom-store-ban-action! st 'act-1 'mem-cap "oom-on-small")
      (axiom-store-ban-action! st 'act-2 'other-ax "keep-banned")
      (axiom-store-register-dep-rule! st 'mem-cap "rule-nonexistent")
      (axiom-store-register-dep-entity! st 'mem-cap eid1)
      (cf-assert-true!  "ban-1"   (axiom-store-action-banned? st 'act-1))
      (cf-assert-true!  "ban-2"   (axiom-store-action-banned? st 'act-2))
      (let ((rep (axiom-store-retract-premise! st 'mem-cap 'large reg slab)))
        (cf-assert-eq!    "rep-ver"   (premise-retraction-report-new-version rep) 2)
        (cf-assert-false! "rehab-1"   (axiom-store-action-banned? st 'act-1))
        (cf-assert-true!  "keep-2"    (axiom-store-action-banned? st 'act-2))
        (cf-assert-true!  "rehab-lst" (pair? (premise-retraction-report-rehabilitated-actions rep)))
        (cf-assert-true!  "dem-eids"  (pair? (premise-retraction-report-demoted-entities rep))))

      ;; 3. C8: Protocol scale envelope & domain aliasing audit + cross-turn double-negation
      (let ((eid2 (proto-slab-upsert-entity! slab "ev:proto-2" 'protocol 'fact 3 2 10000 '())))
        (cf-assert-true!  "reg-env" (protocol-register-scale-envelope! slab eid2 16 1024))
        (let ((a-ok (protocol-check-domain-scale! slab eid2 512 2))
              (a-hi (protocol-check-domain-scale! slab eid2 4096 2))
              (a-lo (protocol-check-domain-scale! slab eid2 4 2)))
          (cf-assert-false! "dom-ok"   (protocol-domain-audit-domain-aliased? a-ok))
          (cf-assert-true!  "dom-hi"   (protocol-domain-audit-domain-aliased? a-hi))
          (cf-assert-eq!    "dom-rk0"  (protocol-domain-audit-effective-rank a-hi) 0)
          (cf-assert-true!  "dom-def"  (protocol-domain-audit-defeater-emitted? a-hi))
          (cf-assert-true!  "dom-lo"   (protocol-domain-audit-domain-aliased? a-lo))))
      (let ((g-in  (audit-cross-turn-double-negation 2000 4096 100 '((1 . fixed-stack)) 1))
            (g-out (audit-cross-turn-double-negation 8192 4096 100 '((1 . fixed-stack)) 9))
            (g-neg (audit-cross-turn-double-negation -5 4096 100 '() 1)))
        (cf-assert-true!  "ct-in"   (cross-turn-grounding-report-allow-fixed-stack? g-in))
        (cf-assert-eq!    "ct-bgt"  (cross-turn-grounding-report-budget-total-us g-in) 200)
        (cf-assert-eq!    "ct-ref"  (cross-turn-grounding-report-resolved-ref-scheme g-in) 'fixed-stack)
        (cf-assert-false! "ct-out"  (cross-turn-grounding-report-allow-fixed-stack? g-out))
        (cf-assert-eq!    "ct-unr"  (cross-turn-grounding-report-resolved-ref-scheme g-out) 'unresolved)
        (cf-assert-false! "ct-neg"  (cross-turn-grounding-report-allow-fixed-stack? g-neg))
        (cf-assert-true!  "ct-pol"  (cross-turn-grounding-report-polarity-preserved? g-out))))

    ;; 4. C6: XOR-parity combinatorial group testing & bounded switch count guard
    (cf-assert-true! "voi-1" (> (xor-evaluate-marginal-voi 1 5.0) 0.0))
    (cf-assert-true! "voi-3" (< (xor-evaluate-marginal-voi 3 5.0) 0.0))
    (%assert-throws! "xor-k0"  (lambda () (xor-synthesize-and-solve-group-probes '() (lambda (_) #f))))
    (%assert-throws! "xor-k13" (lambda () (xor-synthesize-and-solve-group-probes
                                            '(a b c d e f g h i j k l m) (lambda (_) #f))))
    (let ((xr (xor-synthesize-and-solve-group-probes
                '(sw-a sw-b sw-c)
                (lambda (al)
                  (let ((a (cdr (assq 'sw-a al)))
                        (c (cdr (assq 'sw-c al))))
                    (not (eq? a c)))))))
      (cf-assert-true! "xor-dl"   (xor-group-probe-report-single-var-deadlock? xr))
      (cf-assert-eq!   "xor-surv" (xor-group-probe-report-surviving-worlds xr) 1)
      (cf-assert-true! "xor-par"  (xor-group-probe-report-parity-target xr)))

    ;; 5. C7: Multi-wave transactional bridge envelope (canyon protection & conviction)
    (let ((env (open-bridge-envelope "canyon-1" 1000 3 '(scaff-a))))
      (let ((v0 (bridge-envelope-record-wave! env 0 1300 '(scaff-a)))
            (v1 (bridge-envelope-record-wave! env 1 700 '())))
        (cf-assert-eq!    "cyn-pend" (bridge-wave-verdict-outcome v0) 'scaffolding-pending)
        (cf-assert-false! "cyn-susp" (bridge-wave-verdict-allow-delta-witness? v0))
        (cf-assert-eq!    "cyn-win"  (bridge-wave-verdict-outcome v1) 'committed-breakthrough)
        (cf-assert-false! "cyn-now"  (bridge-wave-verdict-allow-delta-witness? v1)))
      (let ((v-bad (bridge-envelope-record-wave! env 3 1200 '(scaff-a)))
            (v-neg (bridge-envelope-record-wave! env 0 -10 '())))
        (cf-assert-eq!   "cyn-conv" (bridge-wave-verdict-outcome v-bad) 'convicted-regression)
        (cf-assert-true! "cyn-dw"   (bridge-wave-verdict-allow-delta-witness? v-bad))
        (cf-assert-eq!   "cyn-neg"  (bridge-wave-verdict-outcome v-neg) 'convicted-regression)))

    ;; 6. C9: CLOS-MOP Epistemic-Knowledge-Stratified Lexicographic Lyapunov
    (let ((s0 (epistemic-lyapunov-state 10 2 5 2))
          (s1 (epistemic-lyapunov-state 10 3 5 3))
          (s2 (epistemic-lyapunov-state 10 3 4 3))
          (s3 (epistemic-lyapunov-state 10 3 4 2))
          (s4 (epistemic-lyapunov-state 10 3 4 2)))
      (cf-assert-true!  "lyap-disc"  (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s0 s1))
      (cf-assert-true!  "lyap-hard"  (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s1 s2))
      (cf-assert-true!  "lyap-card"  (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s2 s3))
      (cf-assert-false! "lyap-stall" (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s3 s4))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (nonlinear-coupling-governor-sealed?))
    (let ((s0 (epistemic-lyapunov-state 16 (fxmin 14 wid) 4 3))
          (s1 (epistemic-lyapunov-state 16 (fx+ (fxmin 14 wid) 1) 4 4)))
      (cf-assert-true! "p8-lyap" (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s0 s1))))

  check-state!:
  (lambda (st tag)
    (let ((ver    (cf-st-get st "axiomVersion" 0))
          (stale  (cf-st-get st "staleBanLeaks" 1))
          (alias  (cf-st-get st "domainAliasBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":ver")    (and (fixnum? ver) (fx>= ver 1) (fx<= ver 6)))
      (cf-assert-eq!    (string-append tag ":stale")  stale 0)
      (cf-assert-false! (string-append tag ":alias")  alias)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! ReasoningLineageNonlinearCouplingGovernorSafetySpec. args))
