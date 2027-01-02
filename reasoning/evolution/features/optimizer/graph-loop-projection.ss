;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum `Reasoning.Evolution` Epistemic Graph-Loop Projection
;;; (`reasoning/evolution/features/optimizer/graph-loop-projection.ss`).
;;;
;;; Consumes `tao3k/agentic-ai-lab/modules/graph-engine/interface` via ONE single
;;; uniform prefix import (`ge.`), replacing hardcoded `max-iters` loops with
;;; ASCENT obligation-discharge, Kleene frontier fixed-point, verified zero-headroom
;;; Lyapunov plateau, state-digest oscillation detection, and bitemporal causal-cone
;;; selective re-opening (`EpistemicGraphLoopHaltingSafety.lean` Theorems 1–4).
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .call .ref .slot?)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        (prefix-in :tao3k/agentic-ai-lab/modules/temporal-causality/interface tc.)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/reasoning/temporal-causality/unified-loop-graph-governor
        "types.ss"
        "causal-context.ss"
        "provenance-chain.ss"
        "causal-frontier.ss"
        "silicon-law-transfer.ss"
        "constraint-revision.ss"
        "halt-target-envelope.ss"
        "turn-telemetry.ss"
        "graph-loop-confirmation.ss"
        "objects.ss")

(export
  (import: "halt-target-envelope.ss")
  (import: "graph-loop-confirmation.ss")
  (import: "provenance-chain.ss")
  opt-session->obligation-graph
  opt-session->lab-turn-packet
  opt-run-epistemic-graph-loop!
  opt-reopen-graph-loop-on-perturbation!
  opt-reopen-on-contract-tightening!
  opt-reopen-graph-loop-on-circuit-breaker!
  opt-evaluate-unified-halt-and-quorum
  graph-loop-projection-sealed?)

(def (%glp-max-headroom (attrs : :list))
  (let lp ((xs attrs) (m 0.0))
    (if (null? xs)
      m
      (let* ((a  (car xs))
             (sc (OperatorFactorAttribution-headroom-score a))
             (v  (if (real? sc) (exact->inexact sc) 0.0)))
        (lp (cdr xs) (flmax m v))))))

(def (%glp-lyapunov-measure (rep : OperatorEvalReport))
  (cons (exact->inexact (OperatorEvalReport-latency-us rep))
        (+ (OperatorEvalReport-memory-bytes rep)
           (OperatorEvalReport-launch-count rep))))

(def +opt-goal-obligation-ids+
  '("ob-correctness-0ulp"
    "ob-sram-pipe-envelope"
    "ob-hbm-compression"
    "ob-roofline-sla"
    "ob-shannon-super-roofline"
    "ob-tail-stability-sla"
    "ob-apex-release"))

;; Internal 7-value projection returning `(values graph max-hr fcnt lyap det-mv snap fvoi)`
;; so `%glp-build-loop-state` computes `causal-optimizer-action-frontier` and
;; `silicon-law-augment-frontier` exactly ONCE per step!
(def (%glp-project-obligation-graph
       (sess : opt-session)
       target-speedup target-roofline-pct target-hbm-cut-pct
       target-super-rf target-shan-gain max-tail-jr max-launches max-pipe-bubble-pct
       force-open? det-first? max-moves law-reg confirm-ht)
  (let* ((spec     (opt-session-spec sess))
         (base-rep (opt-session-baseline-report sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (base-us  (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us base-rep))))
         (inc-us0  (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us inc-rep))))
         (inc-tail (flmax inc-us0 (exact->inexact (OperatorEvalReport-tail-latency-us inc-rep))))
         (base-m   (max 1 (OperatorEvalReport-memory-bytes base-rep)))
         (inc-m    (OperatorEvalReport-memory-bytes inc-rep))
         (hbm-cut  (fl* 100.0 (fl/ (exact->inexact (- base-m inc-m)) (exact->inexact base-m))))
         (snap0    (glp-report->metric-snapshot
                    spec inc-rep base-rep inc-us0 inc-tail inc-tail
                    (exact->inexact (OperatorEvalReport-max-abs-err inc-rep))
                    (OperatorEvalReport-nan-inf-count inc-rep) 0 7))
         (eval-gates
          (lambda (s)
            (let-values (((prov-ok? _prov-det) (opt-verify-incumbent-provenance-chain sess)))
              (let* ((sp-v    (exact->inexact (.ref s 'speedup-vs-base)))
                     (hp-v    (exact->inexact (.ref s 'hierarchical-roofline-pct)))
                     (sg-v    (exact->inexact (.ref s 'shannon-super-roofline-mult)))
                     (gs-v    (exact->inexact (.ref s 'shannon-compression-gain)))
                     (jr-v    (exact->inexact (.ref s 'tail-jitter-ratio)))
                     (c-ok?   (and (glp-correctness-clean? inc-rep)
                                   (fx= (.ref s 'nan-inf-count) 0)
                                   (.ref s 'rate-distortion-admissible?)))
                     (sr-ok?  (and c-ok? (OperatorEvalReport-audit-ok? inc-rep)
                                   (operator-report-resource-envelope-admissible? inc-rep spec)
                                   (if (real? max-pipe-bubble-pct)
                                     (fl<= (exact->inexact (OperatorEvalReport-pipe-bubble-pct inc-rep))
                                           (exact->inexact max-pipe-bubble-pct))
                                     #t)))
                     (cl-ok?  (and c-ok? sr-ok?))
                     (hb-ok?  (and cl-ok?
                                   (if (real? target-hbm-cut-pct) (fl>= hbm-cut (exact->inexact target-hbm-cut-pct)) #t)
                                   (if (fixnum? max-launches) (fx<= (OperatorEvalReport-launch-count inc-rep) max-launches) #t)))
                     (sl-ok?  (and cl-ok?
                                   (if (or (real? target-speedup) (real? target-roofline-pct))
                                     (or (and (real? target-speedup) (fl>= sp-v (exact->inexact target-speedup)))
                                         (and (real? target-roofline-pct) (fl>= hp-v (exact->inexact target-roofline-pct))))
                                     #t)))
                     (sh-ok?  (and cl-ok?
                                   (if (real? target-super-rf) (fl>= sg-v (exact->inexact target-super-rf)) #t)
                                   (if (real? target-shan-gain) (fl>= gs-v (exact->inexact target-shan-gain)) #t)))
                     (tl-ok?  (and cl-ok?
                                   (cond ((real? max-tail-jr) (fl<= jr-v (exact->inexact max-tail-jr)))
                                         ((eq? max-tail-jr #t) (.ref s 'tail-stability-admissible?))
                                         (else #t))))
                     ;; Proof-Carrying Provenance Chain Gate (Theorem 60): `ob-apex-release`
                     ;; CANNOT discharge without a live, untainted, epoch-bound Rank-3 seal
                     ;; and verified acyclic Ascent Lineage DAG!
                     (ap-ok?  (and (not force-open?) prov-ok? cl-ok? sr-ok? hb-ok? sl-ok? sh-ok? tl-ok?)))
                (values s sp-v hp-v sg-v gs-v jr-v c-ok? sr-ok? cl-ok? hb-ok? sl-ok? sh-ok? tl-ok? ap-ok?))))))
    (let-values (((s0 sp0 hp0 sg0 gs0 jr0 c0 sr0 cl0 hb0 sl0 sh0 tl0 ap0) (eval-gates snap0)))
      ;; Confirmed Nearest-Rank + Unified Multi-Metric Two-Window Apex Discharge (Thms 22, 24 & 39):
      (let-values (((snap sp hier-pct sigma g-shan tail-jr corr-ok? sram-ok? clean? hbm-ok? sla-ok? shan-ok? tail-ok? apex-ok?)
                    (if (and ap0 (hash-table? confirm-ht) (fx> (opt-session-iteration sess) 0)
                             (or (real? max-tail-jr) (eq? max-tail-jr #t)
                                 (real? target-speedup) (real? target-super-rf) (real? target-roofline-pct)))
                      (let ((csnap (glp-confirm-incumbent-matrix!
                                    sess confirm-ht max-tail-jr target-speedup target-super-rf target-roofline-pct)))
                        (let-values (((s1 sp1 hp1 sg1 gs1 jr1 c1 sr1 cl1 hb1 sl1 sh1 tl1 ap1) (eval-gates csnap)))
                          (glp-sync-confirmed-incumbent! sess inc-rep csnap)
                          (values s1 sp1 hp1 sg1 gs1 jr1 c1 sr1 cl1 hb1 sl1 sh1 tl1 ap1)))
                      (values s0 sp0 hp0 sg0 gs0 jr0 c0 sr0 cl0 hb0 sl0 sh0 tl0 ap0))))
        (let* ((inc-us   (exact->inexact (.ref snap 'p50-us)))
               (attrs    (diagnose-operator-factors spec (opt-session-incumbent-report sess) (opt-session-eval-reports-rev sess)))
               (max-hr   (%glp-max-headroom attrs))
               (raw-front (causal-optimizer-action-frontier sess max-moves: max-moves))
               (front     (silicon-law-augment-frontier law-reg sess raw-front max-moves))
               (f-cnt     (length front))
               (inc-adm?  (and clean? tail-ok?))
               (non-lat?  (and hbm-ok? tail-ok? sram-ok? shan-ok?))
               (f-voi     (opt-frontier-max-voi front max-hr
                            snap: snap all-admissible?: inc-adm? non-latency-slas-met?: non-lat?))
               (det-mv   (and det-first?
                              (opt-select-det-move spec front snap
                                inc-cfg: (opt-session-incumbent-config sess)
                                inc-admissible?: inc-adm?)))
               (iter     (opt-session-iteration sess))
               (mk-ev    (lambda (id pay)
                           (ge.make-evidence-fact id pay cut: (+ iter 1)
                                                  origin-tier: 'observed-fact endorsed?: #t)))
               (evs      (let ((acc (list (ge.make-evidence-fact
                                           (string-append "ev-inc-" (number->string iter))
                                           (list (cons 'latency-us inc-us) (cons 'speedup sp)
                                                 (cons 'hbm-cut hbm-cut) (cons 'sigma sigma))
                                           cut: (+ iter 1) origin-tier: 'observed-fact endorsed?: inc-adm?))))
                           (when corr-ok? (set! acc (cons (mk-ev "ev-correctness-0ulp" (list (cons 'err (.ref snap 'max-abs-err)))) acc)))
                           (when sram-ok? (set! acc (cons (mk-ev "ev-sram-pipe-ok" (list (cons 'bubble (OperatorEvalReport-pipe-bubble-pct inc-rep)))) acc)))
                           (when hbm-ok?  (set! acc (cons (mk-ev "ev-hbm-compressed" (list (cons 'hbm-cut hbm-cut) (cons 'launches (OperatorEvalReport-launch-count inc-rep)))) acc)))
                           (when sla-ok?  (set! acc (cons (mk-ev "ev-roofline-sla" (list (cons 'speedup sp) (cons 'hier-pct hier-pct))) acc)))
                           (when shan-ok? (set! acc (cons (mk-ev "ev-shannon-super-roofline" (list (cons 'sigma sigma) (cons 'g-shannon g-shan))) acc)))
                           (when tail-ok? (set! acc (cons (mk-ev "ev-tail-stability-sla" (list (cons 'tail-jitter-ratio tail-jr))) acc)))
                           (when apex-ok? (set! acc (cons (mk-ev "ev-goal-certified" (list (cons 'speedup sp) (cons 'hbm-cut hbm-cut) (cons 'sigma sigma) (cons 'tail-jr tail-jr))) acc)))
                           acc))
               (det-ts   (if (and det-mv (not apex-ok?))
                           (list (ge.make-deterministic-task-node
                                  (string-append "det-attr-" (number->string iter))
                                  "ob-apex-release" "ev-goal-certified"
                                  'attribution-composite-eval
                                  (causal-frontier-move-overrides det-mv) effect-class: 'pure-cas))
                           '()))
               (holes    (if (and (fx> f-cnt 0) (not apex-ok?))
                           (list (ge.make-synthesis-hole
                                  (string-append "hole-opt-" (number->string iter))
                                  "ob-apex-release" description: "Select next closed-set causal frontier move"))
                           '()))
               (graph    (ge.make-obligation-graph
                          (string-append "opt-graph:" (symbol->string (.@ spec operator-name)))
                          obligations:
                          (list (ge.make-obligation "ob-correctness-0ulp"
                                  title: "Compile, CST audit, Rate-Distortion parity, 0 NaN/Inf"
                                  required-evidence-ids: '("ev-correctness-0ulp"))
                                (ge.make-obligation "ob-sram-pipe-envelope"
                                  title: "Bounded SRAM pools and pipeline sync envelope"
                                  required-evidence-ids: '("ev-sram-pipe-ok"))
                                (ge.make-obligation "ob-hbm-compression"
                                  title: "HBM traffic compression & single-launch arena"
                                  required-evidence-ids: '("ev-hbm-compressed")
                                  depends-on: '("ob-correctness-0ulp" "ob-sram-pipe-envelope"))
                                (ge.make-obligation "ob-roofline-sla"
                                  title: "Hierarchical roofline / speedup SLA"
                                  required-evidence-ids: '("ev-roofline-sla")
                                  depends-on: '("ob-correctness-0ulp" "ob-sram-pipe-envelope"))
                                (ge.make-obligation "ob-shannon-super-roofline"
                                  title: "Shannon compression gain & Super-Roofline multiplier"
                                  required-evidence-ids: '("ev-shannon-super-roofline")
                                  depends-on: '("ob-correctness-0ulp" "ob-sram-pipe-envelope"))
                                (ge.make-obligation "ob-tail-stability-sla"
                                  title: "Tail-latency stability SLA (p99/p50 jitter envelope)"
                                  required-evidence-ids: '("ev-tail-stability-sla")
                                  depends-on: '("ob-correctness-0ulp" "ob-sram-pipe-envelope"))
                                (ge.make-obligation "ob-apex-release"
                                  title: "All production release obligations satisfied"
                                  required-evidence-ids: '("ev-goal-certified")
                                  depends-on: '("ob-hbm-compression" "ob-roofline-sla" "ob-shannon-super-roofline" "ob-tail-stability-sla")))
                          evidence: evs det-tasks: det-ts synthesis-holes: holes cut: (+ iter 1))))
          (values graph max-hr f-cnt (%glp-lyapunov-measure (opt-session-incumbent-report sess)) det-mv snap f-voi (and inc-adm? non-lat?)))))))

;; Public 6-value obligation-graph projection API:
(def (opt-session->obligation-graph
       (sess : opt-session)
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f)
       max-pipe-bubble-pct: (max-pipe-bubble-pct : :t := #f)
       force-open?: (force-open? : :boolean := #f)
       deterministic-first?: (det-first? : :boolean := #f)
       max-frontier-moves: (max-moves : :fixnum := 12)
       silicon-law-registry: (law-reg : :t := #f)
       confirm-ht: (confirm-ht : :t := #f))
  (let-values (((g hr fcnt lyap det-mv snap _fvoi _voi-elig?)
                (%glp-project-obligation-graph
                 sess target-speedup target-roofline-pct target-hbm-cut-pct
                 target-super-rf target-shan-gain max-tail-jr max-launches max-pipe-bubble-pct
                 force-open? det-first? max-moves law-reg confirm-ht)))
    (values g hr fcnt lyap det-mv snap)))

(def (%glp-build-loop-state
       (sess : opt-session)
       target-speedup target-roofline-pct target-hbm-cut-pct
       target-super-rf target-shan-gain max-tail-jr max-launches det-first? max-moves
       (prev-epoch : :fixnum := 0) (prev-reopens : :fixnum := 0)
       (law-reg : :t := #f)
       (confirm-ht : :t := #f)
       (ceil-eps : :t := #f)
       (enable-ceil? : :boolean := #f)
       (inf-cert : :t := #f)
       (inf-boost : :real := 1.08)
       (inf-mode : :symbol := 'after-basin)
       (bcut? : :boolean := #f))
  (let-values (((g hr fcnt lyap det-mv raw-snap fvoi voi-elig?)
                (%glp-project-obligation-graph
                 sess target-speedup target-roofline-pct target-hbm-cut-pct
                 target-super-rf target-shan-gain max-tail-jr max-launches #f
                 #f det-first? max-moves law-reg confirm-ht)))
    (let* ((snap (glp-maybe-confirm-ceiling-snapshot! sess raw-snap confirm-ht ceil-eps enable-ceil?))
           (cone-cert (and (not (eq? inf-mode 'disabled))
                           (real? target-speedup)
                           (opt-assess-causal-factor-cone-infeasibility
                            (opt-session-spec sess) sess snap
                            target-speedup: target-speedup
                            target-roofline-pct: target-roofline-pct
                            boost-factor: inf-boost)))
           (cal-voi (if (and voi-elig? snap (ge.epistemic-metric-snapshot? snap)
                             (.ref snap 'all-bounds-admissible?))
                      (let* ((sp-inc (exact->inexact (.ref snap 'speedup-vs-base)))
                             (cone-hr (if (and cone-cert (ge.target-infeasibility-certificate? cone-cert) (fl> sp-inc 1e-9))
                                        (let ((uc (exact->inexact (.ref cone-cert 'speedup-upper-bound))))
                                          (if (and (finite? uc) (fl> uc 1e-9))
                                            (flmax 0.0 (flmin 1.0 (fl- 1.0 (fl/ sp-inc uc))))
                                            1.0))
                                        1.0)))
                        (exact->inexact (flmin fvoi cone-hr)))
                      (if (and snap (ge.epistemic-metric-snapshot? snap) (not (.ref snap 'all-bounds-admissible?)))
                        1.0
                        fvoi))))
      (ge.make-epistemic-loop-state
       g payload: (cons sess det-mv) lyapunov-measure: lyap
       max-remaining-headroom: hr frontier-remaining-count: fcnt
       max-frontier-voi: cal-voi
       perturbation-epoch: prev-epoch reopen-count: prev-reopens
       metric-snapshot: snap target-infeasibility: inf-cert
       causal-cone-infeasibility: cone-cert
       epistemic-boundary-cut?: bcut?))))

(def (%glp-session-state-digest st)
  (let* ((pay  (.ref st 'payload))
         (sess (if (pair? pay) (car pay) pay)))
    (list 'opt-epistemic-state.v1
          (.ref st 'perturbation-epoch)
          (opt-session-incumbent-config sess)
          (hash-length (opt-session-tried-configs-ht sess))
          (hash-length (opt-session-taboo-ht sess))
          (.ref st 'frontier-remaining-count))))

(def (opt-run-epistemic-graph-loop!
       (sess : opt-session)
       proposer
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f)
       headroom-epsilon: (headroom-epsilon : :real := 0.02)
       gain-epsilon: (gain-epsilon : :real := 0.005)
       min-basin-steps: (min-basin-steps : :fixnum := 0)
       plateau-window: (plateau-window : :fixnum := 2)
       open-headroom-plateau-window: (open-headroom-plateau-window : :t := #f)
       ceiling-headroom-eps: (ceiling-eps : :t := #f)
       enable-ceiling-halt?: (enable-ceil? : :boolean := #f)
       infeasibility-mode: (inf-mode : :symbol := 'after-basin)
       infeasibility-boost-factor: (inf-boost : :real := 1.08)
       telescoping-min-window-gain: (tele-min-gain : :t := #f)
       voi-gain-threshold: (voi-thresh : :t := #f)
       safety-fuse-cap: (safety-fuse-cap : :fixnum := 32)
       max-det-non-improving: (max-det-non-improving : :fixnum := 1)
       max-det-consecutive: (max-det-consecutive : :fixnum := 3)
       max-stutter-steps: (max-stutter-steps : :fixnum := 2)
       deterministic-first?: (det-first? : :boolean := #f)
       max-frontier-moves: (max-moves : :fixnum := 12)
       silicon-law-registry: (law-reg : :t := #f)
       cedar-grant-live?: (cedar-grant-live? : :boolean := #t)
       initial-state: (explicit-state : :t := #f))
  (let* ((policy (ge.make-epistemic-loop-policy
                  goal-obligation-ids: +opt-goal-obligation-ids+
                  headroom-epsilon: headroom-epsilon
                  gain-epsilon: gain-epsilon
                  min-basin-steps: min-basin-steps
                  plateau-window: plateau-window
                  open-headroom-plateau-window: open-headroom-plateau-window
                  ceiling-headroom-eps: ceiling-eps
                  enable-ceiling-halt?: enable-ceil?
                  infeasibility-mode: inf-mode
                  infeasibility-boost-factor: inf-boost
                  telescoping-min-window-gain: tele-min-gain
                  voi-gain-threshold: voi-thresh
                  safety-fuse-cap: safety-fuse-cap
                  max-det-non-improving: max-det-non-improving
                  max-det-consecutive: max-det-consecutive
                  max-stutter-steps: max-stutter-steps))
         (inf-cert (and (not (eq? inf-mode 'disabled))
                        (opt-assess-target-infeasibility
                         (opt-session-spec sess) (opt-session-baseline-report sess)
                         target-speedup: target-speedup
                         target-roofline-pct: target-roofline-pct
                         target-shannon-gain: target-shan-gain
                         target-super-roofline-mult: target-super-rf
                         boost-factor: inf-boost)))
         (confirm-ht (and (or enable-ceil? (real? max-tail-jr) (eq? max-tail-jr #t))
                          (make-hash-table)))
         (st0    (if (not explicit-state)
                   (%glp-build-loop-state
                    sess target-speedup target-roofline-pct target-hbm-cut-pct
                    target-super-rf target-shan-gain max-tail-jr max-launches det-first? max-moves
                    0 0 law-reg confirm-ht ceiling-eps enable-ceil? inf-cert inf-boost inf-mode)
                   ;; Hydrate Rank-3 Silicon Law Transfer into Step-0 reopened frontier
                   ;; (`EfficiencyCeilingHaltingSafety.lean` Attack 16b & Theorem 25)!
                   (let ((epay (.ref explicit-state 'payload)))
                     (if (and det-first? (silicon-law-registry? law-reg)
                              (or (not (pair? epay)) (not (cdr epay))))
                       (let ((hyd (%glp-build-loop-state
                                   sess target-speedup target-roofline-pct target-hbm-cut-pct
                                   target-super-rf target-shan-gain max-tail-jr max-launches det-first? max-moves
                                   (.ref explicit-state 'perturbation-epoch)
                                   (.ref explicit-state 'reopen-count)
                                   law-reg confirm-ht ceiling-eps enable-ceil? inf-cert inf-boost inf-mode)))
                         (if (cdr (.ref hyd 'payload))
                           (ge.make-epistemic-loop-state
                            (.ref hyd 'obligation-graph)
                            payload: (.ref hyd 'payload)
                            lyapunov-measure: (.ref hyd 'lyapunov-measure)
                            max-remaining-headroom: (.ref hyd 'max-remaining-headroom)
                            frontier-remaining-count: (.ref hyd 'frontier-remaining-count)
                            max-frontier-voi: (.ref hyd 'max-frontier-voi)
                            visited-digests: (.ref explicit-state 'visited-digests)
                            steps-executed: (.ref explicit-state 'steps-executed)
                            epoch-steps-executed: (.ref explicit-state 'epoch-steps-executed)
                            deterministic-steps: (.ref explicit-state 'deterministic-steps)
                            oracle-steps: (.ref explicit-state 'oracle-steps)
                            perturbation-epoch: (.ref explicit-state 'perturbation-epoch)
                            reopen-count: (.ref explicit-state 'reopen-count)
                            metric-snapshot: (.ref hyd 'metric-snapshot)
                            target-infeasibility: inf-cert
                            causal-cone-infeasibility: (.ref hyd 'causal-cone-infeasibility))
                           explicit-state))
                       explicit-state))))
         (rcpt   (ge.run-epistemic-graph-loop!
                  st0 policy
                  state-digest-fn: %glp-session-state-digest
                  cedar-grant-live?: cedar-grant-live?
                  det-step-fn:
                  (lambda (st _frontier)
                    (let* ((pay    (.ref st 'payload))
                           (s      (car pay))
                           (det-mv (cdr pay))
                           (rec    (and det-mv
                                        (opt-step! s (make-opt-proposal
                                                      (if (eq? (causal-frontier-move-move-kind det-mv) 'silicon-law-transfer)
                                                        'epistemic-silicon-law-transfer
                                                        'epistemic-deterministic-attribution)
                                                      (causal-frontier-move-overrides det-mv)
                                                      (if (eq? (causal-frontier-move-move-kind det-mv) 'silicon-law-transfer)
                                                        "rank3-silicon-law-transfer-prior"
                                                        "deterministic-first-attribution-composite")
                                                      "" #t))))
                           (rd-cut? (and rec (not (opt-step-record-promoted? rec))
                                         (pair? (opt-step-record-tabooed-pairs rec))
                                         (not (OperatorEvalReport-parity-ok? (opt-step-record-report rec)))))
                           (nxt-st  (%glp-build-loop-state
                                     s target-speedup target-roofline-pct target-hbm-cut-pct
                                     target-super-rf target-shan-gain max-tail-jr max-launches det-first? max-moves
                                     (.ref st 'perturbation-epoch) (.ref st 'reopen-count) law-reg confirm-ht ceiling-eps enable-ceil? inf-cert inf-boost inf-mode
                                     (if rd-cut? #t #f))))
                      (when rec
                        (opt-observe-turn! s 'deterministic (.ref nxt-st 'perturbation-epoch)
                          (car (.ref nxt-st 'lyapunov-measure)) (.ref nxt-st 'frontier-remaining-count)
                          (.ref nxt-st 'max-frontier-voi) (opt-step-record-promoted? rec)))
                      nxt-st))
                  synth-step-fn:
                  (lambda (st _frontier)
                    (let* ((pay  (.ref st 'payload))
                           (s    (car pay))
                           (prop (optimizer-propose-next proposer s))
                           (rec  (and (opt-proposal? prop) (opt-step! s prop)))
                           (nxt-st (%glp-build-loop-state
                                    s target-speedup target-roofline-pct target-hbm-cut-pct
                                    target-super-rf target-shan-gain max-tail-jr max-launches det-first? max-moves
                                    (.ref st 'perturbation-epoch) (.ref st 'reopen-count) law-reg confirm-ht ceiling-eps enable-ceil? inf-cert inf-boost inf-mode)))
                      (when rec
                        (opt-observe-turn! s 'oracle (.ref nxt-st 'perturbation-epoch)
                          (car (.ref nxt-st 'lyapunov-measure)) (.ref nxt-st 'frontier-remaining-count)
                          (.ref nxt-st 'max-frontier-voi) (opt-step-record-promoted? rec)))
                      nxt-st)))))
    (values sess rcpt (opt-session-summary sess))))

;; Delegate Multi-Obligation Org-as-Context & Two-Zone KV-Prefix-Stable Turn Packet
;; directly to `agentic-ai-lab`'s official Orgize-AST Context System!
(def (opt-session->lab-turn-packet
       (sess : opt-session)
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f))
  (let* ((spec     (opt-session-spec sess))
         (op-s     (symbol->string (.@ spec operator-name)))
         (bk-s     (symbol->string (.@ spec backend)))
         (iter     (opt-session-iteration sess))
         (org-doc  (ge.make-multi-obligation-goal-org-document
                    (string-append "doc-opt-" op-s)
                    (string-append "Operator Evolution DAG " op-s " (" bk-s ")")
                    '(("ob-correctness-0ulp" "Rate-Distortion Parity & CST Audit" "ev-correctness-0ulp" ()
                       "Compile cleanly, pass CST/pipe/SRAM audit, 0 NaN/Inf, Rate-Distortion parity.")
                      ("ob-sram-pipe-envelope" "SRAM & Pipe Sync Envelope" "ev-sram-pipe-ok" ()
                       "Respect physical on-chip SRAM pool budgets and keep pipe bubbles bounded.")
                      ("ob-hbm-compression" "HBM Compression & Arena Fusion" "ev-hbm-compressed"
                       ("ob-correctness-0ulp" "ob-sram-pipe-envelope")
                       "Achieve required HBM byte reduction and single-launch persistent handoff.")
                      ("ob-roofline-sla" "Hierarchical Roofline SLA" "ev-roofline-sla"
                       ("ob-correctness-0ulp" "ob-sram-pipe-envelope")
                       "Achieve target speedup or hierarchical roofline utilization.")
                      ("ob-shannon-super-roofline" "Shannon Compression & Super-Roofline" "ev-shannon-super-roofline"
                       ("ob-correctness-0ulp" "ob-sram-pipe-envelope")
                       "Achieve Shannon compression gain and Super-Roofline effective bandwidth.")
                      ("ob-tail-stability-sla" "Tail-Latency Stability SLA" "ev-tail-stability-sla"
                       ("ob-correctness-0ulp" "ob-sram-pipe-envelope")
                       "Keep p99/p50 tail-latency jitter within composable TailStabilityContractMixin envelope.")
                      ("ob-apex-release" "Certified Production Release" "ev-goal-certified"
                       ("ob-hbm-compression" "ob-roofline-sla" "ob-shannon-super-roofline" "ob-tail-stability-sla")
                       "All coupled release obligations simultaneously satisfied."))
                    project-id: "kontinuum")))
    (let-values (((g _hr _fcnt _lyap _det _snap)
                  (opt-session->obligation-graph
                   sess
                   target-speedup: target-speedup
                   target-roofline-pct: target-roofline-pct
                   target-hbm-cut-pct: target-hbm-cut-pct
                   target-super-roofline-mult: target-super-rf
                   target-shannon-gain: target-shan-gain
                   max-tail-jitter-ratio: max-tail-jr
                   max-launches: max-launches)))
      (ge.make-epistemic-context-turn-packet
       (string-append op-s ".org")
       org-doc
       evidence: (.ref g 'evidence)
       cut: (+ iter 1)
       generation: (+ iter 1)))))

;; Selective Bitemporal Perturbation Re-Opening (Lean Theorem 4).
(def (opt-reopen-graph-loop-on-perturbation!
       prev-receipt
       (sess : opt-session)
       new-spec
       (dependency-subjects : :list)
       (mutation-subject : :string)
       (sealed-vt : :fixnum)
       (query-vt : :fixnum)
       constraint-label: (label : :string := "hardware-constraint-revised")
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f)
       deterministic-first?: (det-first? : :boolean := #f)
       max-frontier-moves: (max-moves : :fixnum := 12)
       silicon-law-registry: (law-reg : :t := #f))
  (let* ((prev-st  (.ref prev-receipt 'final-state))
         (mut      (ge.make-org-bitemporal-mutation
                    (string-append "mut:" mutation-subject ":" (number->string query-vt))
                    mutation-subject query-vt query-vt))
         (cone-id  (string-append "cone:" (symbol->string (.@ new-spec operator-name))))
         (all-subs (let ((base (if (member "ev-goal-certified" dependency-subjects)
                                 dependency-subjects
                                 (append dependency-subjects '("ev-goal-certified")))))
                     (if (member mutation-subject base) base (cons mutation-subject base))))
         (edges    (map (lambda (s) (list "ev-goal-certified" s 'depends-on))
                        dependency-subjects)))
    (let-values (((dirty? _raw-reop impact cone)
                  (ge.epistemic-loop-record-perturbation-impact
                   prev-st cone-id all-subs edges (list mutation-subject)
                   sealed-vt sealed-vt query-vt query-vt (list mut))))
      (if (not (and dirty? (member "ev-goal-certified" (.ref impact 'affected-node-ids))))
        (values #f prev-st cone)
        (begin
          (opt-session-revise-constraint! sess new-spec constraint-label: label)
          (let-values (((g hr fcnt lyap det-mv snap)
                        (opt-session->obligation-graph
                         sess
                         target-speedup: target-speedup target-roofline-pct: target-roofline-pct
                         target-hbm-cut-pct: target-hbm-cut-pct target-super-roofline-mult: target-super-rf
                         target-shannon-gain: target-shan-gain max-tail-jitter-ratio: max-tail-jr
                         max-launches: max-launches deterministic-first?: det-first?
                         max-frontier-moves: max-moves silicon-law-registry: law-reg)))
            (let-values (((reop? next-st _imp2 cone2)
                          (ge.epistemic-loop-record-perturbation-impact
                           prev-st cone-id all-subs edges (list mutation-subject)
                           sealed-vt sealed-vt query-vt query-vt (list mut)
                           retracted-evidence-ids: '("ev-goal-certified")
                           new-payload: (cons sess det-mv) new-graph: g new-headroom: hr
                           new-frontier-count: fcnt new-lyapunov: lyap new-metric-snapshot: snap)))
              (values reop? next-st cone2))))))))

;; Bitemporal Contract-Tightening Re-Opening (Lean Theorems 7 & 25).
(def (opt-reopen-on-contract-tightening!
       prev-receipt
       (sess : opt-session)
       tightened-spec
       (sealed-vt : :fixnum)
       (query-vt : :fixnum)
       contract-subject: (contract-subject : :string := "rate-distortion-contract")
       constraint-label: (label : :string := "contract-tightened")
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f)
       deterministic-first?: (det-first? : :boolean := #f)
       max-frontier-moves: (max-moves : :fixnum := 12)
       silicon-law-registry: (law-reg : :t := #f))
  (let* ((prev-st (.ref prev-receipt 'final-state))
         (cone-id (string-append "cone:" (symbol->string (.@ tightened-spec operator-name)))))
    (opt-session-revise-constraint! sess tightened-spec constraint-label: label)
    (let-values (((g hr fcnt lyap det-mv snap)
                  (opt-session->obligation-graph
                   sess
                   target-speedup: target-speedup target-roofline-pct: target-roofline-pct
                   target-hbm-cut-pct: target-hbm-cut-pct target-super-roofline-mult: target-super-rf
                   target-shannon-gain: target-shan-gain max-tail-jitter-ratio: max-tail-jr
                   max-launches: max-launches force-open?: #t deterministic-first?: det-first?
                   max-frontier-moves: max-moves silicon-law-registry: law-reg)))
      (let-values (((reop? next-st _impact cone)
                    (ge.epistemic-loop-reopen-on-contract-tightening
                     prev-st cone-id contract-subject sealed-vt query-vt
                     retracted-evidence-ids: '("ev-goal-certified")
                     new-payload: (cons sess det-mv) new-graph: g new-headroom: hr
                     new-frontier-count: fcnt new-lyapunov: lyap new-metric-snapshot: snap)))
        (values reop? next-st cone)))))

;; Autonomous Self-Healing on N-Bound Circuit-Breaker Trip (Lean Theorems 8 & 25).
(def (opt-reopen-graph-loop-on-circuit-breaker!
       prev-receipt
       (sess : opt-session)
       (quarantined-cfg : :list)
       (sealed-vt : :fixnum)
       (query-vt : :fixnum)
       fallback-report: (fallback-rep : :t := #f)
       quarantine-reason: (q-reason : :string := "runtime-circuit-breaker-quarantined")
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-hbm-cut-pct: (target-hbm-cut-pct : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       max-launches: (max-launches : :t := #f)
       deterministic-first?: (det-first? : :boolean := #f)
       max-frontier-moves: (max-moves : :fixnum := 12)
       silicon-law-registry: (law-reg : :t := #f))
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (q-canon (operator-config-merge axes quarantined-cfg '()))
         (prev-st (.ref prev-receipt 'final-state))
         (_mark!  (causal-opt-mark-hw-quarantine! sess q-canon q-reason))
         (_rev!   (when (silicon-law-registry? law-reg)
                    (silicon-law-registry-revoke-source-config! law-reg (.@ spec backend) q-canon)))
         (fb-rep  (or fallback-rep (glp-select-safe-historical-report sess q-canon)))
         (fb-cfg  (OperatorEvalReport-config-alist fb-rep))
         (cone-id (string-append "cone-cb:" (symbol->string (.@ spec operator-name)))))
    (set! (opt-session-incumbent-report sess) fb-rep)
    (set! (opt-session-incumbent-config sess) fb-cfg)
    (let ((lsess (opt-session-lineage-session sess)))
      (when (causal-lineage-session? lsess)
        (causal-lineage-record-generation!
          lsess 'circuit-breaker-rollback #t 10000
          metadata: (list (cons 'quarantined_digest (causal-opt-cfg-digest q-canon))
                          (cons 'fallback_digest (causal-opt-cfg-digest fb-cfg))))))
    (opt-ensure-incumbent-sealed! sess)
    (let-values (((g hr fcnt lyap det-mv snap)
                  (opt-session->obligation-graph
                   sess
                   target-speedup: target-speedup target-roofline-pct: target-roofline-pct
                   target-hbm-cut-pct: target-hbm-cut-pct target-super-roofline-mult: target-super-rf
                   target-shannon-gain: target-shan-gain max-tail-jitter-ratio: max-tail-jr
                   max-launches: max-launches force-open?: #t deterministic-first?: det-first?
                   max-frontier-moves: max-moves silicon-law-registry: law-reg)))
      (ge.epistemic-loop-reopen-on-circuit-breaker
       prev-st cone-id sealed-vt query-vt
       retracted-evidence-ids: '("ev-goal-certified")
       new-payload: (cons sess det-mv) new-graph: g new-headroom: hr
       new-frontier-count: fcnt new-lyapunov: lyap new-metric-snapshot: snap))))

;; Bridge Evolution graduation & stopping through the verified Layer-6
;; `unified-loop-graph-governor` 12-outcome lattice and AR01/AR05 quorum.
(def (opt-evaluate-unified-halt-and-quorum (halt-in : unified-halt-inputs)
                                           (approvers : :list))
  (values (decide-unified-epistemic-halt halt-in)
          (verifier-quorum-admitted? approvers)))

(def (graph-loop-projection-sealed?) => :boolean #t)
