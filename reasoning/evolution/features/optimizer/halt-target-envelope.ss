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

(def (%hte-same-context-except? axes cfg1 cfg2 target-nm)
  (let lp ((as axes))
    (if (null? as)
      #t
      (let* ((ax   (car as))
             (nm   (OperatorFactorAxis-name ax))
             (defv (OperatorFactorAxis-default-value ax)))
        (if (eq? nm target-nm)
          (lp (cdr as))
          (if (equal? (operator-config-ref cfg1 nm defv)
                      (operator-config-ref cfg2 nm defv))
            (lp (cdr as))
            #f))))))

;; Joint Four-Bound Spec-Envelope & Hardware-Quarantine Eligibility (Theorems 55 & 57):
;; Rejects quarantined, RD-, tail-jitter-, and Bound-4 resource-envelope-violating reports so
;; dead or inadmissible ghosts can NEVER inflate empirical factor-cone bounds!
(def (%hte-report-admissible? spec (sess : opt-session) (r : OperatorEvalReport)) => :boolean
  (let* ((axes (.@ spec factor-axes))
         (rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '())))
    (if (and (operator-report-spec-admissible? r spec)
             (not (causal-opt-hw-quarantined? sess rcfg)))
      #t #f)))

;; Context-Scoped Empirical Ceteris-Paribus Axis Gain Ratio (`FrontierAndConfirmation.lean`
;; Thm 43, `TransferAndEnvelopeSafety.lean` Thm 55 & `CausalLineageAndFactorCalculus.lean` Thm 61):
;; Scans ONLY live non-quarantined, spec-envelope-admissible reports in `reports` that match
;; `inc-cfg` on ALL other axes (`same-context-except? axes c inc-cfg target-nm`), so stale
;; measurements from older structural regimes (e.g. `unfused`) NEVER shrink a tuning axis's
;; multiplier in the active (`fused`) regime!
(def (%hte-empirical-axis-gain spec (sess : opt-session) axes inc-cfg reports target-nm)
  (let ((adm (let lp ((rs reports) (acc '()))
               (if (null? rs)
                 acc
                 (let ((r (car rs)))
                   (if (and (OperatorEvalReport? r)
                            (%hte-report-admissible? spec sess r)
                            (%hte-same-context-except? axes (OperatorEvalReport-config-alist r) inc-cfg target-nm))
                     (lp (cdr rs) (cons r acc))
                     (lp (cdr rs) acc)))))))
    (let lp-i ((xs adm) (best #f))
      (if (null? xs)
        best
        (let* ((r1 (car xs))
               (c1 (OperatorEvalReport-config-alist r1))
               (v1 (operator-config-ref c1 target-nm #f))
               (l1 (exact->inexact (OperatorEvalReport-latency-us r1))))
          (let lp-j ((ys (cdr xs)) (cur-best best))
            (if (null? ys)
              (lp-i (cdr xs) cur-best)
              (let* ((r2 (car ys))
                     (c2 (OperatorEvalReport-config-alist r2))
                     (v2 (operator-config-ref c2 target-nm #f))
                     (l2 (exact->inexact (OperatorEvalReport-latency-us r2))))
                (if (not (equal? v1 v2))
                  (let ((g (fl/ (flmax l1 l2) (flmin l1 l2))))
                    (lp-j (cdr ys) (if cur-best (flmax cur-best g) g)))
                  (lp-j (cdr ys) cur-best))))))))))

;; Empirical Supermodular Interaction Factor `S_int >= 1.0` (Theorem 61):
;; Whenever any observed admissible multi-factor jump `(r1 -> r2)` differing on >= 2
;; axes outperforms the product of observed single-axis marginal ratios on those axes,
;; returns `min(2.5, max(1.0, g_joint / prod_marginal))` so supermodular synergy never
;; triggers false factor-cone infeasibility!
(def (%hte-supermodular-interaction-factor spec (sess : opt-session) axes reports) => :flonum
  (let* ((base-rep (opt-session-baseline-report sess))
         (base-cfg (operator-config-merge axes (OperatorEvalReport-config-alist base-rep) '()))
         (base-lat (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us base-rep))))
         (marg-ht  (make-hash-table-eq))
         (adm      (let lp ((rs reports) (acc '()))
                     (if (null? rs) acc
                       (let ((r (car rs)))
                         (if (and (OperatorEvalReport? r) (%hte-report-admissible? spec sess r))
                           (lp (cdr rs) (cons r acc))
                           (lp (cdr rs) acc)))))))
    ;; Collect 1-factor marginal gain vs baseline per axis
    (for-each
      (lambda (r)
        (let* ((rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '()))
               (diffs (let lp ((as axes) (d '()))
                        (if (null? as) d
                          (let* ((nm (OperatorFactorAxis-name (car as)))
                                 (dv (OperatorFactorAxis-default-value (car as))))
                            (lp (cdr as)
                                (if (equal? (operator-config-ref rcfg nm dv) (operator-config-ref base-cfg nm dv))
                                  d (cons nm d))))))))
          (when (and (pair? diffs) (null? (cdr diffs)))
            (let* ((nm (car diffs))
                   (g  (flmax 1.0 (fl/ base-lat (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us r))))))
                   (prev (hash-get marg-ht nm)))
              (when (or (not prev) (fl> g prev))
                (hash-put! marg-ht nm g))))))
      adm)
    ;; Check multi-factor admissible jumps against marginal product
    (let lp ((rs adm) (s-int 1.0))
      (if (null? rs)
        (flmin 2.5 (flmax 1.0 s-int))
        (let* ((r    (car rs))
               (rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '()))
               (diffs (let ld ((as axes) (d '()))
                        (if (null? as) d
                          (let* ((nm (OperatorFactorAxis-name (car as)))
                                 (dv (OperatorFactorAxis-default-value (car as))))
                            (ld (cdr as)
                                (if (equal? (operator-config-ref rcfg nm dv) (operator-config-ref base-cfg nm dv))
                                  d (cons nm d))))))))
          (if (and (pair? diffs) (pair? (cdr diffs)))
            (let* ((g-j (fl/ base-lat (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us r)))))
                   (m-p (let lm ((ds diffs) (p 1.0) (all-m? #t))
                          (cond ((null? ds) (if all-m? p #f))
                                (else
                                 (let ((mg (hash-get marg-ht (car ds))))
                                   (if (real? mg) (lm (cdr ds) (fl* p mg) all-m?) #f)))))))
              (if (and (real? m-p) (fl> m-p 1e-6) (fl> g-j m-p))
                (lp (cdr rs) (flmax s-int (fl/ g-j m-p)))
                (lp (cdr rs) s-int)))
            (lp (cdr rs) s-int)))))))

(def (%hte-probed-axis-mult spec (sess : opt-session) axes inc-cfg reports nm kind)
  (let ((g-obs (%hte-empirical-axis-gain spec sess axes inc-cfg reports nm)))
    (if (real? g-obs)
      (flmin (%hte-axis-prior-mult kind)
             (flmax 1.12 (fl* 1.08 (exact->inexact g-obs))))
      1.30)))

;;; Dynamic Baseline-Ghost-Free Causal Factor-Cone Infeasibility Assessor
;;; (`FactorConeAndBudget.lean` Thm 19 & `BaselineAndFactorCone.lean` Thms 32, 36):
;;; Computes `U_causal = sp_inc * (100 / eta_shan) * prod_{open non-Shannon a} M_rem(a) * boost`.
;;; Exhausted structural axes (`transcendental`/`pipeline-sync` with all non-default
;;; values active/tried/tabooed on an admissible incumbent) contribute exact 1.0
;;; (zero baseline-reversion ghost inflation!), while non-structural tuning axes
;;; (`occupancy`, `memory-caching`, `vectorization`, `tiling`) retain conservative
;;; 1.15x when only `defv` remains untried (preserving interior-default optima!).
(def (opt-assess-causal-factor-cone-infeasibility
       spec
       (sess : opt-session)
       snap
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       boost-factor: (boost-factor : :real := 1.08))
  (let* ((axes     (.@ spec factor-axes))
         (inc-cfg  (opt-session-incumbent-config sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (inc-adm? (%hte-report-admissible? spec sess inc-rep))
         (sp-inc   (exact->inexact (.ref snap 'speedup-vs-base)))
         (eta-pct  (exact->inexact (.ref snap 'shannon-channel-efficiency-pct))))
    (let* ((s-int (%hte-supermodular-interaction-factor spec sess axes (opt-session-eval-reports-rev sess))))
      (let lp ((as axes) (prod 1.0) (unprobed-structural? #f) (any-untried-nd? #f))
        (if (null? as)
          ;; Never certify causal-cone infeasibility from an unprobed structural axis
          ;; OR an inadmissible incumbent (RD/tail-jitter/quarantine breach, Theorem 55)!
          (if (or unprobed-structural? (not inc-adm?))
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
             remaining-non-shannon-mult: (if any-untried-nd? (fl* prod s-int) prod)
             boost-factor: boost-factor
             target-speedup: target-speedup
             target-roofline-pct: target-roofline-pct))
          (let* ((ax      (car as))
                 (nm      (OperatorFactorAxis-name ax))
                 (kind    (OperatorFactorAxis-kind ax))
                 (defv    (OperatorFactorAxis-default-value ax))
                 (cur     (operator-config-ref inc-cfg nm defv))
                 (dom     (OperatorFactorAxis-domain ax))
                 (struct-ns? (memq kind '(transcendental pipeline-sync)))
                 (struct?    (or struct-ns? (memq kind '(fusion shannon-coding)))))
            (let loop-dom ((vs dom)
                           (has-untried-nd? #f)
                           (has-untried-def? #f)
                           (probed-non-def? (not (equal? cur defv))))
              (if (null? vs)
                (let ((unp? (or unprobed-structural? (and struct? has-untried-nd? (not probed-non-def?))))
                      (and-u? (or any-untried-nd? has-untried-nd?)))
                  (cond
                   ((or (eq? kind 'shannon-coding) (eq? kind 'fusion))
                    (lp (cdr as) prod unp? and-u?))
                   (has-untried-nd?
                    (let ((m (if probed-non-def?
                               (if struct-ns?
                                 1.30
                                 (%hte-probed-axis-mult spec sess axes inc-cfg (opt-session-eval-reports-rev sess) nm kind))
                               (%hte-axis-prior-mult kind))))
                      (lp (cdr as) (fl* prod m) unp? and-u?)))
                   (has-untried-def?
                    (let ((m (if (and inc-adm? struct-ns?) 1.0 1.15)))
                      (lp (cdr as) (fl* prod m) unp? and-u?)))
                   (else
                    (lp (cdr as) prod unp? and-u?))))
                (let* ((v (car vs))
                       (is-def? (equal? v defv))
                       (tried-v? (or (equal? v cur)
                                     (causal-opt-axis-taboo? sess nm v)
                                     (causal-opt-config-tried?
                                      sess (operator-config-merge axes inc-cfg (list (cons nm v)))))))
                  (loop-dom (cdr vs)
                            (or has-untried-nd? (and (not tried-v?) (not is-def?)))
                            (or has-untried-def? (and (not tried-v?) is-def?))
                            (or probed-non-def? (and tried-v? (not is-def?)))))))))))))

(def (%hte-dom-index dom val)
  (let lp ((xs dom) (i 0))
    (cond ((null? xs) -1)
          ((equal? (car xs) val) i)
          (else (lp (cdr xs) (fx+ i 1))))))

;; Strict index-monotone Shannon advance detector (`BaselineAndFactorCone.lean` Thm 34):
;; When `inc-adm?` is `#t`, ONLY strictly higher compression rungs (`vi > cidx`) count as
;; Shannon advances (`int8 -> fp16` downgrades return `#f`!); when `not inc-adm?`, lower
;; rungs (`vi < cidx`) count as Shannon feasibility-recovery moves.
(def (%hte-move-touches-shannon? spec mv (inc-cfg : :list := '()) (inc-adm? : :boolean := #t)) => :boolean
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
              (cond
               ((and ax (eq? (OperatorFactorAxis-kind ax) 'shannon-coding))
                (let* ((dom  (OperatorFactorAxis-domain ax))
                       (defv (OperatorFactorAxis-default-value ax))
                       (cur  (if (pair? inc-cfg) (operator-config-ref inc-cfg nm defv) defv))
                       (cidx (%hte-dom-index dom cur))
                       (vi   (%hte-dom-index dom v)))
                  (if inc-adm?
                    (if (fx> vi cidx)
                      (lp (cdr xs) #t downgrade?)
                      (lp (cdr xs) adv? #t))
                    (if (fx< vi cidx)
                      (lp (cdr xs) #t downgrade?)
                      (lp (cdr xs) adv? downgrade?)))))
               ((and ax (eq? (OperatorFactorAxis-kind ax) 'fusion))
                (if (equal? v (OperatorFactorAxis-default-value ax))
                  (lp (cdr xs) adv? #t)
                  (lp (cdr xs) #t downgrade?)))
               (else
                (lp (cdr xs) adv? downgrade?))))))
      #t #f)))

;; Strict Shannon-Coding Backoff predicate (`vi < cidx` on `shannon-coding` axis only):
;; prevents Bound-4 / pipeline-bubble inadmissibility from letting lateral `'fusion`
;; switches (e.g. `persistent-colored -> persistent-flat`) hijack feasibility recovery!
(def (%hte-move-is-shannon-backoff? spec (mv : causal-frontier-move) (inc-cfg : :list)) => :boolean
  (let ((axes (.@ spec factor-axes)))
    (let lp ((xs (causal-frontier-move-overrides mv)))
      (and (pair? xs)
           (let* ((nm (caar xs))
                  (v  (cdar xs))
                  (ax (let fnd ((as axes))
                        (cond ((null? as) #f)
                              ((eq? (OperatorFactorAxis-name (car as)) nm) (car as))
                              (else (fnd (cdr as)))))))
             (if (and ax (eq? (OperatorFactorAxis-kind ax) 'shannon-coding))
               (let* ((dom  (OperatorFactorAxis-domain ax))
                      (defv (OperatorFactorAxis-default-value ax))
                      (cur  (if (pair? inc-cfg) (operator-config-ref inc-cfg nm defv) defv)))
                 (or (fx< (%hte-dom-index dom v) (%hte-dom-index dom cur))
                     (lp (cdr xs))))
               (lp (cdr xs))))))))

;;; Binding-Bound-Aligned Deterministic Move Selector (Theorems 30 & 34):
;;; Priority: 1. Quarantine saddle-escape -> 2. Silicon-law transfer ->
;;; 3. Binding Shannon/fusion attribution move (when `binding = shannon-channel`
;;; and `shannon-headroom > 0.15`) -> 4. First attribution-synthesized move.
(def (opt-select-det-move spec (frontier : :list) snap
                          inc-cfg: (inc-cfg : :list := '())
                          inc-admissible?: (inc-adm? : :boolean := #t))
  (let* ((bind-id (and snap (.ref snap 'binding-bound-id)))
         (shan-hr (if snap (exact->inexact (.ref snap 'shannon-headroom)) 0.0))
         (prefer-shan? (and (eq? bind-id 'shannon-channel) (fl> shan-hr 0.15))))
    (or (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'quarantine-saddle-escape) (car ms))
                (else (lp (cdr ms)))))
        ;; Feasibility-First Recovery (Thm 40): when incumbent is INADMISSIBLE,
        ;; strict Shannon-coding backoff MUST precede cross-operator transfer!
        (and (not inc-adm?)
             (let lp ((ms frontier))
               (cond ((null? ms) #f)
                     ((%hte-move-is-shannon-backoff? spec (car ms) inc-cfg) (car ms))
                     (else (lp (cdr ms))))))
        ;; Bottleneck-Aligned Transfer Priority (Theorem 42):
        ;; When `prefer-shan?` (`binding = shannon-channel ∧ shannon-headroom > 0.15`),
        ;; ONLY Shannon-touching transfer moves precede binding Shannon frontier moves!
        (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((and (eq? (causal-frontier-move-move-kind (car ms)) 'silicon-law-transfer)
                      (or (not prefer-shan?)
                          (%hte-move-touches-shannon? spec (car ms) inc-cfg inc-adm?)))
                 (car ms))
                (else (lp (cdr ms)))))
        (and prefer-shan?
             (let lp ((ms frontier))
               (cond ((null? ms) #f)
                     ((and (eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized)
                           (%hte-move-touches-shannon? spec (car ms) inc-cfg inc-adm?))
                      (car ms))
                     (else (lp (cdr ms))))))
        (and prefer-shan?
             (let lp ((ms frontier))
               (cond ((null? ms) #f)
                     ((%hte-move-touches-shannon? spec (car ms) inc-cfg inc-adm?) (car ms))
                     (else (lp (cdr ms))))))
        ;; Fallback to non-Shannon transfer moves only after Shannon-advancing moves are exhausted
        (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'silicon-law-transfer) (car ms))
                (else (lp (cdr ms)))))
        (let lp ((ms frontier))
          (cond ((null? ms) #f)
                ((eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized) (car ms))
                (else (lp (cdr ms))))))))

;;; Compute Calibrated Physical x Causal-Cone Upper-Bound Value of Information
;;; (`max-frontier-voi` in `[0.0, 1.0]`, `CausalLineageAndFactorCalculus.lean` Thm 62 &
;;; `HaltDecisionCalculus.lean` Thm 25):
;;; When `snap` is provided, delegates directly to `ge.assess-calibrated-frontier-voi`
;;; so `voi-frontier-dominated?` compares real remaining physical & causal-cone fractional
;;; gain against `voi-gain-threshold` (never static uncalibrated heuristic scores!).
(def (opt-frontier-max-voi (frontier : :list)
                           (max-factor-headroom : :flonum := 0.0)
                           snap: (snap : :t := #f)
                           cone-cert: (cone-cert : :t := #f)
                           inf-cert: (inf-cert : :t := #f)
                           all-admissible?: (all-adm? : :boolean := #t)
                           non-latency-slas-met?: (non-lat-ok? : :boolean := #t)) => :flonum
  (if (and snap (ge.epistemic-metric-snapshot? snap))
    (let* ((rf-hr (flmax 0.0 (flmin 1.0 (exact->inexact (.ref snap 'roofline-headroom)))))
           (sh-hr (flmax 0.0 (flmin 1.0 (exact->inexact (.ref snap 'shannon-headroom)))))
           (ts-hr (flmax 0.0 (flmin 1.0 (exact->inexact (.ref snap 'tail-stability-headroom)))))
           (inc-us (flmax 1e-6 (exact->inexact (.ref snap 'p50-us))))
           (lat-gap (if (and inf-cert (ge.target-infeasibility-certificate? inf-cert))
                      (let ((tmin (exact->inexact (.ref inf-cert 'min-achievable-latency-us))))
                        (if (fl> tmin 1e-9)
                          (flmax 0.0 (flmin 1.0 (fl- 1.0 (fl/ tmin inc-us))))
                          1.0))
                      1.0))
           (phys-hr (flmax (flmin rf-hr lat-gap) (flmax sh-hr ts-hr)))
           (sp-inc  (exact->inexact (.ref snap 'speedup-vs-base)))
           (cone-hr (if (and cone-cert (ge.target-infeasibility-certificate? cone-cert) (fl> sp-inc 1e-9))
                      (let ((uc (exact->inexact (.ref cone-cert 'speedup-upper-bound))))
                        (if (and (finite? uc) (fl> uc 1e-9))
                          (flmax 0.0 (flmin 1.0 (fl- 1.0 (fl/ sp-inc uc))))
                          1.0))
                      1.0)))
      (exact->inexact
       (ge.assess-calibrated-frontier-voi
        all-admissible?: (and all-adm? (.ref snap 'all-bounds-admissible?))
        non-latency-slas-met?: non-lat-ok?
        frontier-empty?: (null? frontier)
        physical-headroom: phys-hr
        causal-cone-headroom: cone-hr)))
    (if (null? frontier)
      0.0
      (let lp ((ms frontier) (best (flmax 0.0 max-factor-headroom)))
        (if (null? ms)
          (flmin 1.0 best)
          (let* ((mv (car ms))
                 (sc (causal-frontier-move-headroom-score mv))
                 (v  (if (real? sc) (flmin 1.0 (flmax 0.0 (exact->inexact sc))) 0.0)))
            (lp (cdr ms) (flmax best v))))))))

(def (halt-target-envelope-sealed?) => :boolean #t)
