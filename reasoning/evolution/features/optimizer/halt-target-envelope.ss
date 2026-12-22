;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum `Reasoning.Evolution` Physical Target-Envelope, Median-of-3
;;; Baseline Calibration, Dynamic Causal Factor-Cone Infeasibility & Binding-
;;; Bound Deterministic Selector (`reasoning/evolution/features/optimizer/halt-target-envelope.ss`).
;;;
;;; Bridges Kontinuum's `OperatorSpec.` + `OperatorEvalReport` + causal frontier
;;; directly into `agentic-ai-lab`'s `ge.assess-physical-target-infeasibility` and
;;; `ge.assess-causal-factor-cone-infeasibility` (`EfficiencyCeilingHaltingSafety.lean`
;;; Theorems 27–30).
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .ref .slot?)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/testing/operator-bench
        "types.ss"
        "causal-context.ss")

(export
  opt-assess-target-infeasibility
  opt-assess-causal-factor-cone-infeasibility
  opt-calibrate-baseline-report
  opt-select-det-move
  opt-frontier-max-voi
  opt-sort-flonums
  opt-nearest-rank-percentile
  halt-target-envelope-sealed?)

(def (opt-sort-flonums (xs : :list))
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      (reverse acc)
      (let pick ((ys (cdr rem)) (m (car rem)))
        (if (null? ys)
          (lp (let rm ((zs rem) (out '()) (done? #f))
                (cond ((null? zs) (reverse out))
                      ((and (not done?) (fl= (car zs) m)) (rm (cdr zs) out #t))
                      (else (rm (cdr zs) (cons (car zs) out) done?))))
              (cons m acc))
          (pick (cdr ys) (if (fl< (car ys) m) (car ys) m)))))))

;; Nearest-Rank Percentile (`EfficiencyCeilingHaltingSafety.lean` Theorem 19d):
;; For `n = 3`, `pct = 0.50 -> idx 1` (`median3`) and `pct = 0.99 -> idx 2` (`max3`).
(def (opt-nearest-rank-percentile (sorted : :list) (pct : :flonum))
  (let ((n (length sorted)))
    (if (fx= n 0)
      0.0
      (let ((idx (fxmin (fx- n 1)
                        (fxmax 0 (fx- (inexact->exact (ceiling (fl* pct (exact->inexact n)))) 1)))))
        (list-ref sorted idx)))))

;;; Median-of-3 Baseline Calibration (`BaselineAndFactorCone.lean` Attack 20 & Theorem 29):
;;; Evaluates `samples` baseline probes (default `3`), taking Nearest-Rank `median3`
;;; latency so a single cold-start or post-GPU thermal spike NEVER inflates baseline
;;; latency, `speedup-vs-base`, or static `U_speedup`!
(def (opt-calibrate-baseline-report spec samples: (samples : :fixnum := 3)) => OperatorEvalReport
  (let* ((n    (fxmax 1 samples))
         (reps (let lp ((k n) (acc '()))
                 (if (fx<= k 0)
                   (reverse acc)
                   (lp (fx- k 1) (cons (evaluate-operator-candidate spec '()) acc)))))
         (rep0 (car reps)))
    (if (fx= n 1)
      rep0
      (let* ((lats  (opt-sort-flonums (map (lambda (r) (exact->inexact (OperatorEvalReport-latency-us r))) reps)))
             (p50   (opt-nearest-rank-percentile lats 0.50))
             (p99   (flmax (opt-nearest-rank-percentile lats 0.99)
                           (let lp ((xs reps) (m 0.0))
                             (if (null? xs) m
                               (lp (cdr xs) (flmax m (exact->inexact (OperatorEvalReport-tail-latency-us (car xs)))))))))
             (merr  (let lp ((xs reps) (m 0.0))
                      (if (null? xs) m
                        (lp (cdr xs) (flmax m (exact->inexact (OperatorEvalReport-max-abs-err (car xs))))))))
             (badn  (let lp ((xs reps) (s 0))
                      (if (null? xs) s
                        (lp (cdr xs) (fx+ s (OperatorEvalReport-nan-inf-count (car xs)))))))
             (mem-b (OperatorEvalReport-memory-bytes rep0))
             (gb-s  (if (and (fl> p50 1e-6) (> mem-b 0))
                      (fl/ (exact->inexact mem-b) (fl* p50 1000.0))
                      (exact->inexact (OperatorEvalReport-achieved-gb-s rep0)))))
        (make-operator-eval-report
         (OperatorEvalReport-operator-name rep0)
         (OperatorEvalReport-backend rep0)
         (OperatorEvalReport-config-alist rep0)
         compile-ok?: (OperatorEvalReport-compile-ok? rep0)
         audit-ok?: (OperatorEvalReport-audit-ok? rep0)
         parity-ok?: (OperatorEvalReport-parity-ok? rep0)
         max-abs-err: merr
         nan-inf-count: badn
         latency-us: p50
         tail-latency-us: p99
         achieved-gb-s: gb-s
         memory-bytes: mem-b
         launch-count: (OperatorEvalReport-launch-count rep0)
         pipe-bubble-pct: (OperatorEvalReport-pipe-bubble-pct rep0)
         sfu-op-count: (OperatorEvalReport-sfu-op-count rep0)
         reg-reread-count: (OperatorEvalReport-reg-reread-count rep0)
         diagnostics: (OperatorEvalReport-diagnostics rep0))))))

;;; Compute conservative Entropy-Floor Reachable-Tier Physical x Shannon Target
;;; Infeasibility Certificate for an optimization session (`Lean` Theorem 27):
(def (opt-assess-target-infeasibility
       spec
       (baseline-rep : OperatorEvalReport)
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       target-shannon-gain: (target-shan-gain : :t := #f)
       target-super-roofline-mult: (target-super-rf : :t := #f)
       boost-factor: (boost-factor : :real := 1.08))
  (let* ((base-us (exact->inexact (OperatorEvalReport-latency-us baseline-rep)))
         (base-m  (max 1 (OperatorEvalReport-memory-bytes baseline-rep)))
         (peak-bw (flmax 1e-6 (exact->inexact (.@ spec peak-bandwidth-gb-s))))
         (peak-l2 (flmax peak-bw (exact->inexact (.@ spec peak-cache-bandwidth-gb-s))))
         (peak-tf (flmax 1e-6 (exact->inexact (.@ spec peak-tflops))))
         (flops   (.@ spec workload-flops))
         (unf-b   (let ((u (.@ spec logical-unfused-bytes)))
                    (if (and (integer? u) (> u 0)) u base-m)))
         (h-floor (let ((h (.@ spec entropy-floor-bytes)))
                    (if (and (integer? h) (> h 0)) h 0)))
         (cap-b   (if (.slot? spec 'cache-capacity-bytes) (.@ spec cache-capacity-bytes) #f)))
    (ge.assess-physical-target-infeasibility
     baseline-latency-us: base-us
     entropy-floor-bytes: h-floor
     logical-unfused-bytes: unf-b
     flops: flops
     peak-dram-bw-gb-s: peak-bw
     peak-l2-bw-gb-s: peak-l2
     cache-capacity-bytes: cap-b
     peak-tflops: peak-tf
     boost-factor: boost-factor
     target-speedup: target-speedup
     target-roofline-pct: target-roofline-pct
     target-shannon-gain: target-shan-gain
     target-super-roofline-mult: target-super-rf)))

(def (%hte-axis-prior-mult kind)
  (case kind
    ((transcendental pipeline-sync) 3.5)
    ((tiling memory-caching)        2.0)
    (else                           1.5)))

;;; Dynamic Shannon-Guarded Causal Factor-Cone Infeasibility Assessor
;;; (`FactorConeAndBudget.lean` Attack 15 & Theorem 19):
;;; Computes `U_causal = sp_inc * (100 / eta_shan) * prod_{open non-Shannon a} M_rem(a) * boost`.
;;; Exhausted axes contribute 1.0; already-activated axes contribute conservative
;;; refinement factor 1.35 (avoiding double-counting); Shannon/fusion axes are
;;; bounded EXACTLY by `100 / eta_shan` so synergistic Shannon leaps are NEVER pruned!
(def (opt-assess-causal-factor-cone-infeasibility
       spec
       (sess : opt-session)
       snap
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       boost-factor: (boost-factor : :real := 1.08))
  (let* ((axes    (.@ spec factor-axes))
         (inc-cfg (opt-session-incumbent-config sess))
         (sp-inc  (exact->inexact (.ref snap 'speedup-vs-base)))
         (eta-pct (exact->inexact (.ref snap 'shannon-channel-efficiency-pct))))
    (let lp ((as axes) (prod 1.0) (unprobed-structural? #f))
      (if (null? as)
        (if unprobed-structural?
          ;; Never certify early causal-cone infeasibility while a major structural
          ;; axis (`transcendental`, `pipeline-sync`, `fusion`, `shannon-coding`)
          ;; still has untried values and has NEVER been probed off baseline!
          (ge.assess-causal-factor-cone-infeasibility
           incumbent-speedup: sp-inc
           shannon-efficiency-pct: eta-pct
           remaining-non-shannon-mult: +inf.0
           boost-factor: boost-factor
           target-speedup: target-speedup
           target-roofline-pct: target-roofline-pct)
          (ge.assess-causal-factor-cone-infeasibility
           incumbent-speedup: sp-inc
           shannon-efficiency-pct: eta-pct
           remaining-non-shannon-mult: prod
           boost-factor: boost-factor
           target-speedup: target-speedup
           target-roofline-pct: target-roofline-pct))
        (let* ((ax   (car as))
               (nm   (OperatorFactorAxis-name ax))
               (kind (OperatorFactorAxis-kind ax))
               (defv (OperatorFactorAxis-default-value ax))
               (cur  (operator-config-ref inc-cfg nm defv))
               (dom  (OperatorFactorAxis-domain ax))
               (struct? (memq kind '(transcendental pipeline-sync fusion shannon-coding))))
          (let loop-dom ((vs dom) (has-untried? #f) (probed-non-def? (not (equal? cur defv))))
            (if (null? vs)
              (let ((unp? (or unprobed-structural? (and struct? has-untried? (not probed-non-def?)))))
                (cond
                 ((or (eq? kind 'shannon-coding) (eq? kind 'fusion))
                  (lp (cdr as) prod unp?))
                 ((not has-untried?)
                  (lp (cdr as) prod unp?))
                 (else
                  (let ((m (if probed-non-def? 1.30 (%hte-axis-prior-mult kind))))
                    (lp (cdr as) (fl* prod m) unp?)))))
              (let* ((v (car vs))
                     (tried-v? (or (equal? v cur)
                                   (causal-opt-axis-taboo? sess nm v)
                                   (causal-opt-config-tried?
                                    sess (operator-config-merge axes inc-cfg (list (cons nm v)))))))
                (loop-dom (cdr vs)
                          (or has-untried? (not tried-v?))
                          (or probed-non-def? (and tried-v? (not (equal? v defv)))))))))))))

(def (%hte-move-touches-shannon? spec mv) => :boolean
  (let ((axes (.@ spec factor-axes))
        (ovs  (causal-frontier-move-overrides mv)))
    (if (let lp ((xs ovs) (adv? #f) (downgrade? #f))
          (if (null? xs)
            (and adv? (not downgrade?))
            (let* ((nm (caar xs))
                   (v  (cdar xs))
                   (ax (let find-ax ((as axes))
                         (cond ((null? as) #f)
                               ((eq? (OperatorFactorAxis-name (car as)) nm) (car as))
                               (else (find-ax (cdr as)))))))
              (if (and ax (memq (OperatorFactorAxis-kind ax) '(shannon-coding fusion)))
                (if (equal? v (OperatorFactorAxis-default-value ax))
                  (lp (cdr xs) adv? #t)
                  (lp (cdr xs) #t downgrade?))
                (lp (cdr xs) adv? downgrade?)))))
      #t #f)))

;;; Binding-Bound-Aligned Deterministic Move Selector (Theorem 30):
;;; Priority: 1. Quarantine saddle-escape -> 2. Silicon-law transfer ->
;;; 3. Binding Shannon/fusion attribution move (when `binding = shannon-channel`
;;; and `shannon-headroom > 0.15`) -> 4. First attribution-synthesized move.
(def (opt-select-det-move spec (frontier : :list) snap)
  (let* ((bind-id (and snap (.ref snap 'binding-bound-id)))
         (shan-hr (if snap (exact->inexact (.ref snap 'shannon-headroom)) 0.0))
         (prefer-shan? (and (eq? bind-id 'shannon-channel) (fl> shan-hr 0.15))))
    (or (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'quarantine-saddle-escape) (car ms))
                (else (lp (cdr ms)))))
        (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'silicon-law-transfer) (car ms))
                (else (lp (cdr ms)))))
        (and prefer-shan?
             (let lp ((ms frontier))
               (cond ((null? ms) #f)
                     ((and (eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized)
                           (%hte-move-touches-shannon? spec (car ms)))
                      (car ms))
                     (else (lp (cdr ms))))))
        (and prefer-shan?
             (let lp ((ms frontier))
               (cond ((null? ms) #f)
                     ((%hte-move-touches-shannon? spec (car ms)) (car ms))
                     (else (lp (cdr ms))))))
        (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized) (car ms))
                (else (lp (cdr ms))))))))

;;; Compute upper-bound Value of Information (`max-frontier-voi`) across all
;;; remaining untried moves in the closed-set causal frontier (`[0.0, 1.0]`).
(def (opt-frontier-max-voi (frontier : :list) (max-factor-headroom : :flonum := 0.0)) => :flonum
  (let lp ((ms frontier) (best (flmax 0.0 max-factor-headroom)))
    (if (null? ms)
      (flmin 1.0 best)
      (let* ((mv (car ms))
             (sc (causal-frontier-move-headroom-score mv))
             (v  (if (real? sc) (flmin 1.0 (flmax 0.0 (exact->inexact sc))) 0.0)))
        (lp (cdr ms) (flmax best v))))))

(def (halt-target-envelope-sealed?) => :boolean #t)
