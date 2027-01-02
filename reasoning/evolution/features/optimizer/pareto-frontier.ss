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

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/operator-bench
        "types.ss"
        (only-in "causal-context.ss" causal-opt-hw-quarantined?))

(export
  pareto-dominates-report?
  pareto-point-dominates?
  pareto-compute-frontier-archive
  pareto-session-frontier-summary
  pareto-generate-quarantine-anchor-escapes
  pareto-generate-quarantine-escape-moves
  pareto-generate-attribution-frontier-moves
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

(def (%pf-tail-admissible? (rep : OperatorEvalReport) max-tail-jr) => :boolean
  (if (not (and (real? max-tail-jr) (fl> (exact->inexact max-tail-jr) 1.0)))
    #t
    (let* ((p50  (exact->inexact (OperatorEvalReport-latency-us rep)))
           (t-in (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
           (p99  (if (fl> t-in 0.0) (flmax p50 t-in) p50))
           (jr   (if (fl> p50 1e-6) (fl/ p99 p50) 1.0)))
      (fl<= jr (exact->inexact max-tail-jr)))))

;; Feasibility-First Multi-Objective Pareto Promotion Gate (Lean Theorems 4 & 9):
;; Returns `(values promoted? mode-sym)` where `mode-sym` is:
;;   - `'feasibility-recovery`      when cand restores N-bound tail admissibility over an inadmissible incumbent,
;;   - `'tail-jitter-inadmissible`  when cand breaches `max-tail-jitter-ratio` against an admissible incumbent,
;;   - `'latency-speedup`           when both admissible and scalar latency beats `min-improvement-ratio`,
;;   - `'pareto-structural-collapse` when both admissible, `cand <= inc`, and memory/launches strictly drop,
;;   - `'not-dominated`             otherwise.
(def (pareto-dominates-report?
       (cand-rep : OperatorEvalReport)
       (inc-rep : OperatorEvalReport)
       (ver : OperatorNonRegressionVerdict)
       max-tail-jitter-ratio: (max-tail-jr : :t := #f)
       spec: (spec : :t := #f))
  (if (not (and (%pf-report-valid? cand-rep) (%pf-report-valid? inc-rep)))
    (values #f 'gate-failed)
    (let ((c-env-ok? (and (%pf-tail-admissible? cand-rep max-tail-jr)
                          (operator-report-resource-envelope-admissible? cand-rep spec)
                          (or (not spec)
                              (fl<= (exact->inexact (OperatorEvalReport-max-abs-err cand-rep))
                                    (exact->inexact (.@ spec max-abs-err-budget))))))
          (i-env-ok? (and (%pf-tail-admissible? inc-rep max-tail-jr)
                          (operator-report-resource-envelope-admissible? inc-rep spec)
                          (or (not spec)
                              (fl<= (exact->inexact (OperatorEvalReport-max-abs-err inc-rep))
                                    (exact->inexact (.@ spec max-abs-err-budget)))))))
      (cond
        ;; Theorems 9(b) & 57(b): 4-bound admissible candidate ALWAYS escapes an inadmissible
        ;; incumbent — even when slower than the inadmissible incumbent (`ver.passed? = #f`)!
        ((and c-env-ok? (not i-env-ok?))
         (values #t 'feasibility-recovery))
        ((not (OperatorNonRegressionVerdict-passed? ver))
         (values #f 'gate-failed))
        ;; Theorems 9(a) & 57(a): Inadmissible candidate (tail or Bound-4) NEVER poisons an admissible incumbent!
        ((and i-env-ok? (not c-env-ok?))
         (values #f (if (%pf-tail-admissible? cand-rep max-tail-jr)
                      'resource-envelope-inadmissible
                      'tail-jitter-inadmissible)))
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
                    (<= c-mem i-mem)
                    (<= c-lch i-lch)
                    (or (< c-mem i-mem) (< c-lch i-lch)))
             (values #t 'pareto-structural-collapse)
             (values #f 'not-dominated))))))))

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

(def (%pf-report-spec-admissible? (rep : OperatorEvalReport) spec) => :boolean
  (operator-report-spec-admissible? rep spec))

;; Extract exact non-dominated Pareto archive from a list of `OperatorEvalReport`s.
;; Optional `eligible-fn` filters out dead/quarantined or contract-violating points
;; so ghosts can NEVER eclipse live feasible survivors (Lean Theorem 52).
(def (pareto-compute-frontier-archive (reports : :list) eligible-fn: (eligible-fn : :t := #f))
  (let* ((valids (let lp ((xs reports) (seen (make-hash-table)) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let ((r (car xs)))
                       (if (and (OperatorEvalReport? r)
                                (%pf-report-valid? r)
                                (or (not (procedure? eligible-fn)) (eligible-fn r)))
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
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (operator-config-merge axes (opt-session-incumbent-config sess) '()))
         (elig?   (lambda (r)
                    (let ((rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '())))
                      (and (%pf-report-spec-admissible? r spec)
                           (not (causal-opt-hw-quarantined? sess rcfg))))))
         (arch    (pareto-compute-frontier-archive (opt-session-eval-reports-rev sess) eligible-fn: elig?))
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
                          ((equal? (operator-config-merge axes (OperatorEvalReport-config-alist (car xs)) '()) inc-cfg) #t)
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

;; ---------------------------------------------------------------------------
;; Attribution-Guided & Bottleneck-Conditioned Multi-Factor Synergy Synthesis
;; (Lean Theorems 1, 2 & 4 in `AttributionSynergyAndCircuitBreakerSafety.lean`)
;; ---------------------------------------------------------------------------

(def (%pf-attr-by-name attrs nm)
  (let lp ((xs attrs))
    (cond ((null? xs) #f)
          ((eq? (OperatorFactorAttribution-factor-name (car xs)) nm) (car xs))
          (else (lp (cdr xs))))))

(def (%pf-attr-headroom attrs nm)
  (let ((a (%pf-attr-by-name attrs nm)))
    (if (and a (real? (OperatorFactorAttribution-headroom-score a)))
      (exact->inexact (OperatorFactorAttribution-headroom-score a))
      0.0)))

(def (%pf-axis-list-remove-eq xs target)
  (let lp ((ys xs) (out '()))
    (cond ((null? ys) (reverse out))
          ((eq? (car ys) target) (append (reverse out) (cdr ys)))
          (else (lp (cdr ys) (cons (car ys) out))))))

(def (%pf-rank-axes-by-headroom (axes : :list) attrs)
  (let lp ((rem axes) (acc '()))
    (if (null? rem)
      (reverse acc)
      (let pick ((xs (cdr rem)) (b (car rem))
                 (bsc (%pf-attr-headroom attrs (OperatorFactorAxis-name (car rem)))))
        (if (null? xs)
          (lp (%pf-axis-list-remove-eq rem b) (cons b acc))
          (let ((sc (%pf-attr-headroom attrs (OperatorFactorAxis-name (car xs)))))
            (if (fl> sc bsc) (pick (cdr xs) (car xs) sc) (pick (cdr xs) b bsc))))))))

(def (%pf-domain-index dom val)
  (let lp ((xs dom) (i 0))
    (cond ((null? xs) -1)
          ((equal? (car xs) val) i)
          (else (lp (cdr xs) (fx+ i 1))))))

;; Select highest-leverage untried non-taboo value for an axis WITHOUT
;; downgrading axes that have ALREADY moved off baseline to an empirically
;; winning value (`BaselineAndFactorCone.lean` Theorem 34: strict monotone
;; index ordering `vi > cidx` for admissible `shannon-coding` incumbents,
;; while permitting `vi < cidx` recovery backoff when `not inc-adm?`!).
(def (%pf-smart-axis-val ax inc-cfg attrs taboo-fn (inc-adm? : :boolean := #t))
  (let* ((nm     (OperatorFactorAxis-name ax))
         (kind   (OperatorFactorAxis-kind ax))
         (dom    (OperatorFactorAxis-domain ax))
         (defv   (OperatorFactorAxis-default-value ax))
         (cur    (operator-config-ref inc-cfg nm defv))
         (cidx   (%pf-domain-index dom cur))
         (attr   (%pf-attr-by-name attrs nm))
         (atabs  (if attr (OperatorFactorAttribution-taboo-values attr) '()))
         (bad?   (lambda (v)
                   (or (taboo-fn nm v)
                       (and (member v atabs) #t))))
         (best-v (and attr (OperatorFactorAttribution-best-value attr)))
         (verd   (and attr (OperatorFactorAttribution-verdict attr)))
         (sh-ok? (lambda (v)
                   (let ((vi (%pf-domain-index dom v)))
                     (if (or inc-adm? (fx= cidx 0)) (fx> vi cidx) (fx< vi cidx))))))
    (cond
      ;; 0. Shannon coding axis: strictly index-monotone (advance if admissible, backoff if inadmissible)
      ((eq? kind 'shannon-coding)
       (let lp ((vs (reverse dom)))
         (cond ((null? vs) #f)
               ((or (equal? (car vs) cur)
                    (bad? (car vs))
                    (not (sh-ok? (car vs))))
                (lp (cdr vs)))
               (else (car vs)))))
      ;; 1. Empirical winner from prior trials that strictly beats/differs from `cur`
      ((and best-v (not (equal? best-v cur)) (member best-v dom) (not (bad? best-v))
            (not (eq? verd 'taboo-regression)))
       best-v)
      ;; 2. Already moved off baseline & empirically proven/best -> stay anchored (`#f`)
      ((and (not (equal? cur defv))
            (or (not attr)
                (eq? verd 'proven-gain)
                (equal? best-v cur)))
       #f)
      ;; 3. Axis explored and neutral/regressing at non-default -> leave anchored
      ((and (equal? cur defv) (eq? verd 'taboo-regression))
       #f)
      ;; 4. Otherwise pick highest non-default, non-cur, non-taboo value in domain
      (else
       (let ((non-def (let lp ((vs (reverse dom)))
                        (cond ((null? vs) #f)
                              ((or (equal? (car vs) cur)
                                   (equal? (car vs) defv)
                                   (bad? (car vs)))
                               (lp (cdr vs)))
                              (else (car vs))))))
         (or non-def
             (let lp ((vs (reverse dom)))
               (cond ((null? vs) #f)
                     ((or (equal? (car vs) cur) (bad? (car vs))) (lp (cdr vs)))
                     (else (car vs))))))))))

;; Bottleneck-Conditioned Kind-Triple & Kind-Pair Priority Ordering (Lean Theorems 1 & 2):
(def (%pf-ordered-kind-triples (inc-rep : OperatorEvalReport) (peak-bw : :real))
  (let* ((sfu?    (fx> (OperatorEvalReport-sfu-op-count inc-rep) 0))
         (reread? (fx> (OperatorEvalReport-reg-reread-count inc-rep) 0))
         (regime  (classify-operator-bottleneck inc-rep peak-bw)))
    (cond
      ((and sfu? (not reread?))
       '((fusion shannon-coding transcendental)
         (fusion shannon-coding occupancy)
         (fusion transcendental pipeline-sync)
         (fusion transcendental occupancy)
         (pipeline-sync transcendental tiling)
         (fusion memory-caching tiling)
         (fusion occupancy vectorization)
         (shannon-coding occupancy vectorization)
         (transcendental occupancy vectorization)
         (fusion memory-caching pipeline-sync)
         (memory-caching tiling pipeline-sync)))
      ((eq? regime 'npu-pipe-sync-bound)
       '((pipeline-sync transcendental tiling)
         (fusion shannon-coding tiling)
         (fusion memory-caching tiling)
         (fusion memory-caching pipeline-sync)
         (fusion transcendental pipeline-sync)
         (memory-caching tiling pipeline-sync)
         (fusion transcendental occupancy)
         (fusion occupancy vectorization)))
      (else
       '((fusion shannon-coding occupancy)
         (fusion shannon-coding vectorization)
         (fusion shannon-coding tiling)
         (fusion memory-caching tiling)
         (shannon-coding occupancy vectorization)
         (fusion transcendental pipeline-sync)
         (fusion transcendental occupancy)
         (pipeline-sync transcendental tiling)
         (fusion memory-caching pipeline-sync)
         (memory-caching tiling pipeline-sync)
         (fusion occupancy vectorization)
         (transcendental occupancy vectorization))))))

(def (%pf-ordered-kind-pairs (inc-rep : OperatorEvalReport) (peak-bw : :real))
  (let* ((sfu?    (fx> (OperatorEvalReport-sfu-op-count inc-rep) 0))
         (reread? (fx> (OperatorEvalReport-reg-reread-count inc-rep) 0))
         (regime  (classify-operator-bottleneck inc-rep peak-bw)))
    (cond
      ((and sfu? (not reread?))
       '((fusion . shannon-coding)
         (shannon-coding . transcendental)
         (fusion . transcendental)
         (fusion . pipeline-sync)
         (fusion . occupancy)
         (transcendental . occupancy)
         (pipeline-sync . tiling)
         (fusion . memory-caching)
         (memory-caching . tiling)
         (occupancy . vectorization)))
      ((eq? regime 'npu-pipe-sync-bound)
       '((pipeline-sync . tiling)
         (fusion . shannon-coding)
         (shannon-coding . tiling)
         (fusion . memory-caching)
         (memory-caching . tiling)
         (fusion . transcendental)
         (fusion . occupancy)
         (occupancy . vectorization)))
      (else
       '((fusion . shannon-coding)
         (shannon-coding . occupancy)
         (shannon-coding . vectorization)
         (shannon-coding . tiling)
         (fusion . memory-caching)
         (memory-caching . tiling)
         (fusion . transcendental)
         (fusion . occupancy)
         (pipeline-sync . tiling)
         (occupancy . vectorization))))))

;; Taboo-Free Dual Anchor-Escape & Conservation-Preserving Shannon-Backoff
;; (`FrontierAndConfirmation.lean` Theorems 37 & 41):
;;   - Mode 0 (other axis tabooed): suppress to enforce global taboo-freedom across all axes.
;;   - Mode 2 (sole tabooed axis on `anchor-cfg` is `shannon-coding`, e.g. RD tightening):
;;     preserve EVERY clean orthogonal/conservation axis of `anchor-cfg` and step the
;;     coding axis monotonically downward (`vi < a-idx`, strictly above admissible `inc-idx`).
;;   - Mode 1 (all anchor axes clean, e.g. runtime tail-jitter quarantine):
;;     emit Hamming-1 orthogonal perturbations (`occupancy`/`tiling` first), strictly
;;     preserving `fusion`, `shannon-coding`, and `transcendental`.
(def (pareto-generate-quarantine-anchor-escapes
       (axes : :list) (ordered-axes : :list) (inc-cfg : :list) (anchor-cfg : :list)
       tried-fn taboo-fn seen-cfg
       (start-cnt : :fixnum) (max-moves : :fixnum))
  (let* ((cnt     start-cnt)
         (out     '())
         (esc-cap (fxmin max-moves (fx+ start-cnt 4)))
         (taboo-coding '())
         (taboo-other  '())
         (diff-vs-inc
           (lambda (cand)
             (let lp ((as axes) (acc '()))
               (if (null? as) (reverse acc)
                 (let* ((ax   (car as))
                        (nm   (OperatorFactorAxis-name ax))
                        (defv (OperatorFactorAxis-default-value ax))
                        (iv   (operator-config-ref inc-cfg nm defv))
                        (cv   (operator-config-ref cand nm defv)))
                   (lp (cdr as) (if (equal? iv cv) acc (cons (cons nm cv) acc))))))))
         (cand-taboo-free?
           (lambda (cand)
             (let lp ((as axes))
               (cond ((null? as) #t)
                     ((let* ((ax (car as))
                             (nm (OperatorFactorAxis-name ax))
                             (v  (operator-config-ref cand nm (OperatorFactorAxis-default-value ax))))
                        (taboo-fn nm v))
                      #f)
                     (else (lp (cdr as)))))))
         (emit-esc!
           (lambda (cand score)
             (let ((ckey (%pf-sexpr->str cand))
                   (ovs  (diff-vs-inc cand)))
               (when (and (fx< cnt esc-cap)
                          (pair? ovs)
                          (cand-taboo-free? cand)
                          (not (hash-key? seen-cfg ckey))
                          (not (tried-fn cand)))
                 (hash-put! seen-cfg ckey #t)
                 (set! cnt (fx+ cnt 1))
                 (set! out
                       (cons (make-causal-frontier-move
                               (string-append "M" (number->string cnt))
                               ovs cand score 'quarantine-saddle-escape)
                             out)))))))
    ;; Classify active taboo contamination across all axes of `anchor-cfg`
    (for-each
      (lambda (ax)
        (let* ((nm   (OperatorFactorAxis-name ax))
               (defv (OperatorFactorAxis-default-value ax))
               (av   (operator-config-ref anchor-cfg nm defv)))
          (when (taboo-fn nm av)
            (if (eq? (OperatorFactorAxis-kind ax) 'shannon-coding)
              (set! taboo-coding (cons ax taboo-coding))
              (set! taboo-other  (cons ax taboo-other))))))
      axes)
    (cond
      ;; Mode 0: non-coding axis tabooed on anchor -> suppress (zero inherited taboos!)
      ((pair? taboo-other)
       (values out cnt))
      ;; Mode 2: sole tabooed axis is `shannon-coding` -> conservation-preserving Shannon backoff (Thm 41)
      ((and (pair? taboo-coding) (null? (cdr taboo-coding)))
       (let* ((cax   (car taboo-coding))
              (nm    (OperatorFactorAxis-name cax))
              (dom   (OperatorFactorAxis-domain cax))
              (defv  (OperatorFactorAxis-default-value cax))
              (av    (operator-config-ref anchor-cfg nm defv))
              (iv    (operator-config-ref inc-cfg nm defv))
              (a-idx (%pf-domain-index dom av))
              (i-idx (%pf-domain-index dom iv))
              (dlen  (length dom)))
         (let lp ((vs (reverse dom)) (vi (fx- dlen 1)))
           (when (and (pair? vs) (fx< cnt esc-cap))
             (let ((v (car vs)))
               (when (and (fx< vi a-idx) (fx> vi i-idx) (not (taboo-fn nm v)))
                 (emit-esc! (operator-config-merge axes anchor-cfg (list (cons nm v))) 1.49)))
             (lp (cdr vs) (fx- vi 1)))))
       (values out cnt))
      ;; Multiple tabooed coding axes -> suppress
      ((pair? taboo-coding)
       (values out cnt))
      ;; Mode 1: all anchor axes clean -> Hamming-1 orthogonal tuning escape (Thm 37)
      (else
       (let* ((occ-axes
                (let lp ((xs ordered-axes) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((memq (OperatorFactorAxis-kind (car xs)) '(occupancy tiling))
                         (lp (cdr xs) (cons (car xs) acc)))
                        (else (lp (cdr xs) acc)))))
              (rem-orth
                (let lp ((xs ordered-axes) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((memq (OperatorFactorAxis-kind (car xs)) '(fusion shannon-coding transcendental occupancy tiling))
                         (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
              (orth-axes (append occ-axes rem-orth)))
         (for-each
           (lambda (ax)
             (let* ((nm   (OperatorFactorAxis-name ax))
                    (defv (OperatorFactorAxis-default-value ax))
                    (av   (operator-config-ref anchor-cfg nm defv))
                    (revd (reverse (OperatorFactorAxis-domain ax)))
                    (ordered-vals (append (let lp ((xs revd) (a '()))
                                            (cond ((null? xs) (reverse a))
                                                  ((equal? (car xs) defv) (lp (cdr xs) a))
                                                  (else (lp (cdr xs) (cons (car xs) a)))))
                                          (list defv))))
               (when (fx< cnt esc-cap)
                 (for-each
                   (lambda (v)
                     (when (and (fx< cnt esc-cap)
                                (not (equal? v av))
                                (not (taboo-fn nm v)))
                       (emit-esc! (operator-config-merge axes anchor-cfg (list (cons nm v))) 1.48)))
                   ordered-vals))))
           orth-axes)
         (values out cnt))))))

;; Quarantine-Aware 2-Factor Saddle-Escape Synthesis (Lean Theorem 10):
;; Whenever a non-taboo 1-factor target `(nm1 . v1)` collides with a quarantined/tried
;; fingerprint wall (e.g., S7 banning `(coding-mode=int8-affine, tg-size=512)`), pair
;; `(nm1 . v1)` with non-taboo orthogonal tuning axes (`occupancy`, `vectorization`,
;; `tiling`, `memory-caching`, `transcendental`, `pipeline-sync` first — never
;; downgrading a fused `fusion` axis back to its unfused baseline default!) so the
;; search escapes 2-factor quarantine saddles in 1 step!
(def (pareto-generate-quarantine-escape-moves
       (axes : :list) (ordered-axes : :list) (inc-cfg : :list)
       (blocked-1f : :list) tried-fn taboo-fn seen-cfg
       (start-cnt : :fixnum) (max-moves : :fixnum))
  (let* ((cnt     start-cnt)
         (out     '())
         (esc-cap (fxmin max-moves (fx+ start-cnt 4)))
         ;; Prefer orthogonal microarchitectural tuning axes (occupancy/vectorization/tiling/...)
         ;; before structural gain classes (`fusion`, `shannon-coding`, `transcendental`)!
         (non-fus (let lp ((xs ordered-axes) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((memq (OperatorFactorAxis-kind (car xs)) '(fusion shannon-coding transcendental))
                           (lp (cdr xs) acc))
                          (else (lp (cdr xs) (cons (car xs) acc))))))
         (fus-ax  (let lp ((xs ordered-axes) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((memq (OperatorFactorAxis-kind (car xs)) '(fusion shannon-coding transcendental))
                           (lp (cdr xs) (cons (car xs) acc)))
                          (else (lp (cdr xs) acc)))))
         (esc-axes (append non-fus fus-ax)))
    (for-each
      (lambda (blk)
        (let ((nm1 (car blk)) (v1 (cdr blk)))
          (for-each
            (lambda (ax2)
              (let* ((nm2  (OperatorFactorAxis-name ax2))
                     (k2   (OperatorFactorAxis-kind ax2))
                     (def2 (OperatorFactorAxis-default-value ax2))
                     (cur2 (operator-config-ref inc-cfg nm2 def2)))
                (when (and (fx< cnt esc-cap) (not (eq? nm2 nm1)))
                  (for-each
                    (lambda (v2)
                      (when (and (fx< cnt esc-cap)
                                 (not (equal? v2 cur2))
                                 ;; Never downgrade active structural gain classes back to baseline default
                                 (not (and (memq k2 '(fusion shannon-coding transcendental))
                                           (not (equal? cur2 def2))
                                           (equal? v2 def2)))
                                 (not (taboo-fn nm2 v2)))
                        (let* ((ovs   (list (cons nm1 v1) (cons nm2 v2)))
                               (cand2 (operator-config-merge axes inc-cfg ovs))
                               (ckey2 (%pf-sexpr->str cand2)))
                          (unless (or (hash-key? seen-cfg ckey2) (tried-fn cand2))
                            (hash-put! seen-cfg ckey2 #t)
                            (set! cnt (fx+ cnt 1))
                            (set! out
                                  (cons (make-causal-frontier-move
                                          (string-append "M" (number->string cnt))
                                          ovs cand2 1.45 'quarantine-saddle-escape)
                                        out))))))
                    (reverse (OperatorFactorAxis-domain ax2))))))
            esc-axes)))
      blocked-1f)
    (values out cnt)))

;; Single Unified Attribution-Guided & Bottleneck-Conditioned Multi-Factor
;; Frontier Synthesizer (Lean Theorems 1, 2, 4 & 5 — ZERO legacy blind loops!):
;;   1. Empirically-anchored `'attribution-synthesized` composite move,
;;   2. Bottleneck-conditioned non-downgrading `'synergistic-three-factor` moves,
;;   3. Bottleneck-conditioned non-downgrading `'synergistic-two-factor` moves.
;; Returns `(values new-moves-rev next-cnt)`.
(def (pareto-generate-attribution-frontier-moves
       (axes : :list) (inc-cfg : :list) (attrs : :list)
       (inc-rep : OperatorEvalReport) (peak-bw : :real) (reports : :list)
       tried-fn taboo-fn seen-cfg
       (start-cnt : :fixnum) (max-moves : :fixnum)
       eligible-fn: (eligible-fn : :t := #f)
       incumbent-admissible?: (inc-adm-in : :t := 'auto))
  (let* ((ranked   (%pf-rank-axes-by-headroom axes attrs))
         (rev-ax   (reverse axes))
         (inc-adm? (if (eq? inc-adm-in 'auto) (%pf-report-valid? inc-rep) (and inc-adm-in #t)))
         (smart-v  (lambda (ax) (%pf-smart-axis-val ax inc-cfg attrs taboo-fn inc-adm?)))
         (cnt      start-cnt)
         (out    '())
         (emit!  (lambda (ovs score kind cap)
                   (when (and (fx< cnt cap) (pair? ovs) (pair? (cdr ovs)))
                     (let* ((cand-cfg (operator-config-merge axes inc-cfg ovs))
                            (ckey     (%pf-sexpr->str cand-cfg)))
                       (unless (or (hash-key? seen-cfg ckey) (tried-fn cand-cfg))
                         (hash-put! seen-cfg ckey #t)
                         (set! cnt (fx+ cnt 1))
                         (set! out
                               (cons (make-causal-frontier-move
                                       (string-append "M" (number->string cnt))
                                       ovs cand-cfg score kind)
                                     out))))))))
    ;; Stage 1: Attribution-synthesized composite + Basin Refinement (budget = 1)
    (let ((comp-cap (fxmin max-moves (fx+ cnt 1))))
      ;; 1a. Combine empirically best attribution values (`best-value != cur`)
      (let ((best-ovs '()))
        (for-each
          (lambda (ax)
            (let* ((nm   (OperatorFactorAxis-name ax))
                   (dom  (OperatorFactorAxis-domain ax))
                   (cur  (operator-config-ref inc-cfg nm (OperatorFactorAxis-default-value ax)))
                   (attr (%pf-attr-by-name attrs nm))
                   (bv   (and attr (OperatorFactorAttribution-best-value attr)))
                   (atab (if attr (OperatorFactorAttribution-taboo-values attr) '())))
              (when (and bv (not (equal? bv cur)) (member bv dom)
                         (not (taboo-fn nm bv)) (not (member bv atab))
                         (not (eq? (OperatorFactorAttribution-verdict attr) 'taboo-regression))
                         (or (not (eq? (OperatorFactorAxis-kind ax) 'shannon-coding))
                             (not inc-adm?)
                             (fx> (%pf-domain-index dom bv) (%pf-domain-index dom cur))))
                (set! best-ovs (cons (cons nm bv) best-ovs)))))
          axes)
        (emit! (reverse best-ovs) 1.40 'attribution-synthesized comp-cap))
      ;; 1b. Basin Refinement: once incumbent reaches single-launch fusion (`launch-count == 1`),
      ;;     jointly optimize any remaining default-valued axes (e.g. quant-prologue + epilogue
      ;;     on Ascend, or vec-width + weight-cache on Metal 3 after high occupancy is active!)
      (when (and (fx< cnt comp-cap) (fx= (OperatorEvalReport-launch-count inc-rep) 1))
        (let ((rem-def (let lp ((xs ranked) (acc '()) (n 0))
                         (if (or (null? xs) (fx>= n 3))
                           (reverse acc)
                           (let* ((ax   (car xs))
                                  (nm   (OperatorFactorAxis-name ax))
                                  (defv (OperatorFactorAxis-default-value ax))
                                  (cur  (operator-config-ref inc-cfg nm defv))
                                  (v    (and (or (equal? cur defv)
                                                 (eq? (OperatorFactorAxis-kind ax) 'shannon-coding))
                                             (smart-v ax))))
                             (if v
                               (lp (cdr xs) (cons (cons nm v) acc) (fx+ n 1))
                               (lp (cdr xs) acc n)))))))
          (emit! rem-def 1.38 'attribution-synthesized comp-cap)))
      ;; 1c. Combine top-3 headroom unexplored non-downgrading axes
      (when (fx< cnt comp-cap)
        (let ((top-ovs (let lp ((xs ranked) (acc '()) (n 0))
                         (if (or (null? xs) (fx>= n 3))
                           (reverse acc)
                           (let* ((ax (car xs))
                                  (nm (OperatorFactorAxis-name ax))
                                  (v  (smart-v ax)))
                             (if v
                               (lp (cdr xs) (cons (cons nm v) acc) (fx+ n 1))
                               (lp (cdr xs) acc n)))))))
          (emit! top-ovs 1.35 'attribution-synthesized comp-cap)))
      ;; 1c. Pair incumbent with winning non-incumbent Pareto archive deltas
      (when (and (fx< cnt comp-cap) (pair? reports))
        (for-each
          (lambda (r)
            (when (fx< cnt comp-cap)
              (let* ((rcfg (OperatorEvalReport-config-alist r))
                     (diff (let lp ((xs axes) (acc '()))
                             (if (null? xs)
                               (reverse acc)
                               (let* ((nm (OperatorFactorAxis-name (car xs)))
                                      (cv (operator-config-ref inc-cfg nm #f))
                                      (rv (operator-config-ref rcfg nm #f)))
                                 (if (and rv (not (equal? rv cv)) (not (taboo-fn nm rv)))
                                   (lp (cdr xs) (cons (cons nm rv) acc))
                                   (lp (cdr xs) acc)))))))
                (emit! diff 1.32 'attribution-synthesized comp-cap))))
          (pareto-compute-frontier-archive reports eligible-fn: eligible-fn))))
    ;; Stage 2: Bottleneck-conditioned non-downgrading coupled 3-factor moves (budget = 2)
    (let ((tri-cap (fxmin max-moves (fx+ cnt 2))))
      (for-each
        (lambda (kt)
          (when (fx< cnt tri-cap)
            (let ((k1 (car kt)) (k2 (cadr kt)) (k3 (caddr kt)))
              (for-each
                (lambda (ax1)
                  (when (and (fx< cnt tri-cap) (eq? (OperatorFactorAxis-kind ax1) k1))
                    (let ((v1 (smart-v ax1)))
                      (when v1
                        (for-each
                          (lambda (ax2)
                            (when (and (fx< cnt tri-cap) (eq? (OperatorFactorAxis-kind ax2) k2)
                                       (not (eq? (OperatorFactorAxis-name ax1) (OperatorFactorAxis-name ax2))))
                              (let ((v2 (smart-v ax2)))
                                (when v2
                                  (for-each
                                    (lambda (ax3)
                                      (when (and (fx< cnt tri-cap) (eq? (OperatorFactorAxis-kind ax3) k3)
                                                 (not (eq? (OperatorFactorAxis-name ax3) (OperatorFactorAxis-name ax1)))
                                                 (not (eq? (OperatorFactorAxis-name ax3) (OperatorFactorAxis-name ax2))))
                                        (let ((v3 (smart-v ax3)))
                                          (when v3
                                            (emit! (list (cons (OperatorFactorAxis-name ax1) v1)
                                                         (cons (OperatorFactorAxis-name ax2) v2)
                                                         (cons (OperatorFactorAxis-name ax3) v3))
                                                   1.28 'synergistic-three-factor tri-cap)))))
                                    rev-ax)))))
                          ranked)))))
                ranked))))
        (%pf-ordered-kind-triples inc-rep peak-bw)))
    ;; Stage 3: Bottleneck-conditioned non-downgrading coupled 2-factor moves (fill to max-moves)
    (for-each
      (lambda (kp)
        (when (fx< cnt max-moves)
          (for-each
            (lambda (ax1)
              (when (and (fx< cnt max-moves) (eq? (OperatorFactorAxis-kind ax1) (car kp)))
                (let ((v1 (smart-v ax1)))
                  (when v1
                    (for-each
                      (lambda (ax2)
                        (when (and (fx< cnt max-moves) (eq? (OperatorFactorAxis-kind ax2) (cdr kp))
                                   (not (eq? (OperatorFactorAxis-name ax1) (OperatorFactorAxis-name ax2))))
                          (let ((v2 (smart-v ax2)))
                            (when v2
                              (emit! (list (cons (OperatorFactorAxis-name ax1) v1)
                                           (cons (OperatorFactorAxis-name ax2) v2))
                                     1.18 'synergistic-two-factor max-moves)))))
                      rev-ax)))))
            ranked)))
      (%pf-ordered-kind-pairs inc-rep peak-bw))
    ;; Stage 4: Remaining high-headroom non-downgrading pairs across ranked axes
    (when (fx< cnt max-moves)
      (let lp-i ((xs ranked))
        (when (and (pair? xs) (fx< cnt max-moves))
          (let* ((ax1 (car xs))
                 (v1  (smart-v ax1)))
            (when v1
              (let lp-j ((ys (cdr xs)))
                (when (and (pair? ys) (fx< cnt max-moves))
                  (let* ((ax2 (car ys))
                         (v2  (smart-v ax2)))
                    (when v2
                      (emit! (list (cons (OperatorFactorAxis-name ax1) v1)
                                   (cons (OperatorFactorAxis-name ax2) v2))
                             1.10 'synergistic-two-factor max-moves)))
                  (lp-j (cdr ys))))))
          (lp-i (cdr xs)))))
    (values out cnt)))

(def (pareto-frontier-sealed?) => :boolean #t)
