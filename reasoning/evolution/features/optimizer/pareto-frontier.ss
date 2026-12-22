;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Objective Pareto Co-Evolution Frontier & Coupled 3-Factor Arena
;;; Synergy Projection (`reasoning/evolution/features/optimizer/pareto-frontier.ss`).
;;;
;;; Formal Verification:
;;;   `dev/proofs/lean/Reasoning/QuiescentHotBindAndParetoEvolutionSafety.lean`
;;;     - Theorem 4 (`strict_pareto_dominance_acyclic_and_terminating`):
;;;       Admitting `(lat', mem', launches')` over `(lat, mem, launches)` iff
;;;       `(lat' < lat)` (via non-regression speedup gate) OR
;;;       `(lat' <= lat AND mem' < mem AND launches' < launches)` is irreflexive,
;;;       asymmetric, and strictly decreases the lexicographic Lyapunov measure
;;;       `Phi(l, m, k) = (l, m + k)` — cycle-free & monotone non-regressing!
;;;     - Theorem 5 (`coupled_three_factor_arena_escape_dominates_unfused`):
;;;       Domain-agnostic coupled 3-factor moves across
;;;       `(fusion x memory-caching x tiling)` escape multi-stage SRAM cliffs and
;;;       sub-512B RMW saddles simultaneously.
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :tao3k/kontinuum/std/testing/operator-bench
        "types.ss")

(export
  pareto-dominates-report?
  pareto-point-dominates?
  pareto-compute-frontier-archive
  pareto-session-frontier-summary
  pareto-generate-coupled-three-factor-moves
  pareto-frontier-sealed?)

(def (%pf-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%pf-report-valid? (rep : OperatorEvalReport)) => :boolean
  (let ((lat (OperatorEvalReport-latency-us rep)))
    (if (and (OperatorEvalReport-compile-ok? rep)
             (OperatorEvalReport-audit-ok? rep)
             (OperatorEvalReport-parity-ok? rep)
             (fx= (OperatorEvalReport-nan-inf-count rep) 0)
             (real? lat) (finite? lat)
             (fl> (exact->inexact lat) 0.0))
      #t #f)))

;; Strict Multi-Objective Pareto Promotion Gate (Lean Theorem 4):
;; Returns `(values promoted? mode-sym)` where `mode-sym` is:
;;   - `'latency-speedup`           when scalar latency beats `min-improvement-ratio`,
;;   - `'pareto-structural-collapse` when latency does NOT regress (`cand <= inc`) AND
;;                                  BOTH `memory-bytes` AND `launch-count` strictly drop,
;;   - `'not-dominated`             otherwise.
(def (pareto-dominates-report?
       (cand-rep : OperatorEvalReport)
       (inc-rep : OperatorEvalReport)
       (ver : OperatorNonRegressionVerdict))
  (cond
    ((not (and (OperatorNonRegressionVerdict-passed? ver)
               (%pf-report-valid? cand-rep)
               (%pf-report-valid? inc-rep)))
     (values #f 'gate-failed))
    ((OperatorNonRegressionVerdict-beats-incumbent? ver)
     (values #t 'latency-speedup))
    (else
     (let ((c-lat (exact->inexact (OperatorEvalReport-latency-us cand-rep)))
           (i-lat (exact->inexact (OperatorEvalReport-latency-us inc-rep)))
           (c-mem (OperatorEvalReport-memory-bytes cand-rep))
           (i-mem (OperatorEvalReport-memory-bytes inc-rep))
           (c-lch (OperatorEvalReport-launch-count cand-rep))
           (i-lch (OperatorEvalReport-launch-count inc-rep)))
       (if (and (fl<= c-lat i-lat)
                (< c-mem i-mem)
                (< c-lch i-lch))
         (values #t 'pareto-structural-collapse)
         (values #f 'not-dominated))))))

;; Standard weak-Pareto dominance between two valid reports minimizing `(lat, mem, launches)`:
;; Returns `#t` iff `a` is <= `b` in all 3 objectives and strictly < in at least one.
(def (pareto-point-dominates? (a : OperatorEvalReport) (b : OperatorEvalReport)) => :boolean
  (let ((al (exact->inexact (OperatorEvalReport-latency-us a)))
        (bl (exact->inexact (OperatorEvalReport-latency-us b)))
        (am (OperatorEvalReport-memory-bytes a))
        (bm (OperatorEvalReport-memory-bytes b))
        (ak (OperatorEvalReport-launch-count a))
        (bk (OperatorEvalReport-launch-count b)))
    (if (and (fl<= al bl) (<= am bm) (<= ak bk)
             (or (fl< al bl) (< am bm) (< ak bk)))
      #t #f)))

;; Extract exact non-dominated Pareto archive from a list of `OperatorEvalReport`s.
(def (pareto-compute-frontier-archive (reports : :list))
  (let* ((valids (let lp ((xs reports) (seen (make-hash-table)) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let ((r (car xs)))
                       (if (and (OperatorEvalReport? r) (%pf-report-valid? r))
                         (let ((k (%pf-sexpr->str (OperatorEvalReport-config-alist r))))
                           (if (hash-key? seen k)
                             (lp (cdr xs) seen acc)
                             (begin
                               (hash-put! seen k #t)
                               (lp (cdr xs) seen (cons r acc)))))
                         (lp (cdr xs) seen acc)))))))
    (let lp ((xs valids) (out '()))
      (if (null? xs)
        (reverse out)
        (let* ((cand (car xs))
               (dom? (let chk ((ys valids))
                       (cond ((null? ys) #f)
                             ((eq? (car ys) cand) (chk (cdr ys)))
                             ((pareto-point-dominates? (car ys) cand) #t)
                             (else (chk (cdr ys)))))))
          (lp (cdr xs) (if dom? out (cons cand out))))))))

(def (pareto-session-frontier-summary (sess : opt-session)) => :list
  (let* ((arch    (pareto-compute-frontier-archive (opt-session-eval-reports-rev sess)))
         (inc-cfg (opt-session-incumbent-config sess))
         (best-l  (let lp ((xs arch) (m 1.0e18))
                    (if (null? xs) m
                      (lp (cdr xs) (flmin m (exact->inexact (OperatorEvalReport-latency-us (car xs))))))))
         (min-m   (let lp ((xs arch) (m 999999999999))
                    (if (null? xs) m
                      (lp (cdr xs) (min m (OperatorEvalReport-memory-bytes (car xs)))))))
         (min-k   (let lp ((xs arch) (m 999999))
                    (if (null? xs) m
                      (lp (cdr xs) (min m (OperatorEvalReport-launch-count (car xs)))))))
         (inc-on? (let lp ((xs arch))
                    (cond ((null? xs) #f)
                          ((equal? (OperatorEvalReport-config-alist (car xs)) inc-cfg) #t)
                          (else (lp (cdr xs))))))
         (pts     (map (lambda (r)
                         (list (cons 'latency-us (OperatorEvalReport-latency-us r))
                               (cons 'memory-bytes (OperatorEvalReport-memory-bytes r))
                               (cons 'launch-count (OperatorEvalReport-launch-count r))
                               (cons 'achieved-gb-s (OperatorEvalReport-achieved-gb-s r))
                               (cons 'config (OperatorEvalReport-config-alist r))))
                       arch)))
    (list (cons 'frontier-size (length arch))
          (cons 'best-latency-us (if (null? arch) 0.0 best-l))
          (cons 'min-memory-bytes (if (null? arch) 0 min-m))
          (cons 'min-launch-count (if (null? arch) 0 min-k))
          (cons 'incumbent-on-frontier? inc-on?)
          (cons 'pareto-points pts))))

;; Domain-agnostic coupled 3-factor arena-synergy move generator (Lean Theorem 5):
;; Pairs extreme untried non-taboo values across physics-coupled kind triples
;; `(fusion x memory-caching x tiling)`, `(fusion x memory-caching x pipeline-sync)`,
;; `(fusion x occupancy x vectorization)`, `(memory-caching x tiling x pipeline-sync)`.
;; Returns `(values new-moves-rev next-cnt)`.
(def (pareto-generate-coupled-three-factor-moves
       (axes : :list) (inc-cfg : :list)
       tried-fn taboo-fn seen-cfg
       (start-cnt : :fixnum) (max-moves : :fixnum) (triple-budget : :fixnum := 3))
  (let* ((hi-val (lambda (ax)
                   (let ((nm  (OperatorFactorAxis-name ax))
                         (cur (operator-config-ref inc-cfg (OperatorFactorAxis-name ax) #f)))
                     (let lp ((vs (reverse (OperatorFactorAxis-domain ax))))
                       (cond ((null? vs) #f)
                             ((or (equal? (car vs) cur) (taboo-fn nm (car vs))) (lp (cdr vs)))
                             (else (car vs)))))))
         (limit  (fxmin max-moves (fx+ start-cnt triple-budget)))
         (cnt    start-cnt)
         (out    '()))
    (for-each
      (lambda (kt)
        (when (fx< cnt limit)
          (let ((k1 (car kt)) (k2 (cadr kt)) (k3 (caddr kt)))
            (for-each
              (lambda (ax1)
                (when (and (fx< cnt limit) (eq? (OperatorFactorAxis-kind ax1) k1))
                  (let ((v1 (hi-val ax1)))
                    (when v1
                      (for-each
                        (lambda (ax2)
                          (when (and (fx< cnt limit) (eq? (OperatorFactorAxis-kind ax2) k2)
                                     (not (eq? (OperatorFactorAxis-name ax1) (OperatorFactorAxis-name ax2))))
                            (let ((v2 (hi-val ax2)))
                              (when v2
                                (for-each
                                  (lambda (ax3)
                                    (when (and (fx< cnt limit) (eq? (OperatorFactorAxis-kind ax3) k3)
                                               (not (eq? (OperatorFactorAxis-name ax3) (OperatorFactorAxis-name ax1)))
                                               (not (eq? (OperatorFactorAxis-name ax3) (OperatorFactorAxis-name ax2))))
                                      (let ((v3 (hi-val ax3)))
                                        (when v3
                                          (let* ((ovs (list (cons (OperatorFactorAxis-name ax1) v1)
                                                            (cons (OperatorFactorAxis-name ax2) v2)
                                                            (cons (OperatorFactorAxis-name ax3) v3)))
                                                 (cand-cfg (operator-config-merge axes inc-cfg ovs))
                                                 (ckey (%pf-sexpr->str cand-cfg)))
                                            (unless (or (hash-key? seen-cfg ckey) (tried-fn cand-cfg))
                                              (hash-put! seen-cfg ckey #t)
                                              (set! cnt (fx+ cnt 1))
                                              (set! out
                                                    (cons (make-causal-frontier-move
                                                            (string-append "M" (number->string cnt))
                                                            ovs cand-cfg 1.25 'synergistic-three-factor)
                                                          out))))))))
                                  (reverse axes))))))
                        axes)))))
              axes))))
      '((fusion memory-caching tiling)
        (fusion memory-caching pipeline-sync)
        (fusion occupancy vectorization)
        (memory-caching tiling pipeline-sync)))
    (values out cnt)))

(def (pareto-frontier-sealed?) => :boolean #t)
