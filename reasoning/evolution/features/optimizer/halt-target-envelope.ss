;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum `Reasoning.Evolution` Physical Target-Envelope & Frontier VOI
;;; Assessor (`reasoning/evolution/features/optimizer/halt-target-envelope.ss`).
;;;
;;; Bridges Kontinuum's `OperatorSpec.` + `OperatorEvalReport` + causal frontier
;;; directly into `agentic-ai-lab`'s `ge.assess-physical-target-infeasibility`
;;; (`EfficiencyCeilingHaltingSafety.lean` Wave 9 Theorems 27–28).
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .slot?)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/testing/operator-bench
        "types.ss")

(export
  opt-assess-target-infeasibility
  opt-frontier-max-voi
  opt-sort-flonums
  opt-nearest-rank-percentile
  halt-target-envelope-sealed?)

;;; Compute conservative Entropy-Floor Reachable-Tier Physical x Shannon Target
;;; Infeasibility Certificate for an optimization session (`Lean` Theorem 27):
;;;   - Evaluates BOTH traffic and reachable cache tier at `entropy-floor-bytes`
;;;     (never naive current bytes!),
;;;   - Respects the disjunctive `ob-roofline-sla` OR-gate when `target-roofline-pct <= 100`
;;;     is also specified,
;;;   - Applies conservative silicon boost factor `boost-factor >= 1.0` (default `1.08`).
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

;;; Compute upper-bound Value of Information (`max-frontier-voi`) across all
;;; remaining untried moves in the closed-set causal frontier (`[0.0, 1.0]`).
;;; Combines frontier move causal score and diagnosed factor headroom so VOI
;;; pruning never drops a genuinely high-headroom untried move!
(def (opt-frontier-max-voi (frontier : :list) (max-factor-headroom : :flonum := 0.0)) => :flonum
  (let lp ((ms frontier) (best (flmax 0.0 max-factor-headroom)))
    (if (null? ms)
      (flmin 1.0 best)
      (let* ((mv (car ms))
             (sc (causal-frontier-move-headroom-score mv))
             (v  (if (real? sc) (flmin 1.0 (flmax 0.0 (exact->inexact sc))) 0.0)))
        (lp (cdr ms) (flmax best v))))))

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

(def (halt-target-envelope-sealed?) => :boolean #t)
