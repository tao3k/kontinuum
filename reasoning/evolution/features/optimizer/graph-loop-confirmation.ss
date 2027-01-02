;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum `Reasoning.Evolution` Multi-Metric Incumbent Matrix Evaluation,
;;; Two-Window Ambiguity-Band Confirmation & Safe Fallback Selection
;;; (`reasoning/evolution/features/optimizer/graph-loop-confirmation.ss`).
;;;
;;; Formal Verification:
;;;   - `EpistemicLoop/FactorConeAndBudget.lean` Theorem 22
;;;   - `Reasoning/EfficiencyCeilingHalting/FrontierAndConfirmation.lean` Theorem 39
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .call .ref .slot?)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        "types.ss"
        "causal-context.ss"
        "constraint-revision.ss"
        "halt-target-envelope.ss")

(export
  glp-correctness-clean?
  glp-report-clean?
  glp-report->metric-snapshot
  opt-evaluate-metric-matrix
  glp-confirm-incumbent-matrix!
  glp-sync-confirmed-incumbent!
  glp-maybe-confirm-ceiling-snapshot!
  glp-select-safe-historical-report
  graph-loop-confirmation-sealed?)

(def (glp-correctness-clean? (rep : OperatorEvalReport)) => :boolean
  (let ((lat (OperatorEvalReport-latency-us rep)))
    (if (and (OperatorEvalReport-compile-ok? rep)
             (OperatorEvalReport-parity-ok? rep)
             (fx= (OperatorEvalReport-nan-inf-count rep) 0)
             (real? lat) (finite? lat)
             (fl> (exact->inexact lat) 0.0))
      #t #f)))

(def (glp-report-clean? (rep : OperatorEvalReport)) => :boolean
  (and (glp-correctness-clean? rep)
       (OperatorEvalReport-audit-ok? rep)))

(def (glp-report->metric-snapshot spec (rep : OperatorEvalReport) (baseline-rep : OperatorEvalReport)
                                  (p50 : :flonum) (p95 : :flonum) (p99 : :flonum)
                                  (max-err : :flonum) (bad-n : :fixnum)
                                  (disch-n : :fixnum) (total-n : :fixnum))
  (let* ((base-us (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us baseline-rep))))
         (base-m  (max 1 (OperatorEvalReport-memory-bytes baseline-rep)))
         (cand-m  (OperatorEvalReport-memory-bytes rep))
         (hbm-cut (fl* 100.0 (fl/ (exact->inexact (- base-m cand-m)) (exact->inexact base-m))))
         (peak-bw (flmax 1e-6 (exact->inexact (.@ spec peak-bandwidth-gb-s))))
         (peak-l2 (flmax peak-bw (exact->inexact (.@ spec peak-cache-bandwidth-gb-s))))
         (peak-tf (flmax 1e-6 (exact->inexact (.@ spec peak-tflops))))
         (flops   (.@ spec workload-flops))
         (unf-b   (let ((u (.@ spec logical-unfused-bytes)))
                    (if (and (integer? u) (> u 0)) u base-m)))
         (h-floor (let ((h (.@ spec entropy-floor-bytes)))
                    (if (and (integer? h) (> h 0)) h cand-m)))
         (b-ref   (exact->inexact (.@ spec logical-bits-per-elem)))
         (b-eff   (exact->inexact (.call spec .config-bits-per-elem (OperatorEvalReport-config-alist rep))))
         (rd-bud  (exact->inexact (.@ spec max-abs-err-budget)))
         (max-jr  (exact->inexact (.@ spec max-tail-jitter-ratio)))
         (tgt-jr  (exact->inexact (.@ spec target-tail-jitter-ratio)))
         (max-ws  (.@ spec max-working-set-bytes))
         (tgt-ws  (let ((raw (.@ spec target-working-set-bytes)))
                    (if (and (> h-floor 0) (< h-floor max-ws))
                      (max h-floor raw)
                      raw)))
         (max-bub (exact->inexact (.@ spec max-pipe-bubble-pct)))
         (tgt-bub (exact->inexact (.@ spec target-pipe-bubble-pct)))
         (res-b   (ge.make-resource-envelope-bound
                   working-set-bytes: cand-m
                   max-working-set-bytes: max-ws
                   target-working-set-bytes: tgt-ws
                   pipe-bubble-pct: (OperatorEvalReport-pipe-bubble-pct rep)
                   max-pipe-bubble-pct: max-bub
                   target-pipe-bubble-pct: tgt-bub))
         (p99-eff (flmax p99 (exact->inexact (OperatorEvalReport-tail-latency-us rep))))
         (gb-s    (if (fl> p50 1e-6)
                    (fl/ (exact->inexact cand-m) (fl* p50 1000.0))
                    (exact->inexact (OperatorEvalReport-achieved-gb-s rep))))
         (eff-gb  (flmax gb-s (exact->inexact (OperatorEvalReport-achieved-gb-s rep))))
         (util    (fl* 100.0 (fl/ eff-gb peak-bw)))
         (sp      (if (fl> p50 1e-6) (fl/ base-us p50) 0.0)))
    (ge.make-epistemic-metric-snapshot
     p50-us: p50 p95-us: p95 p99-us: p99-eff
     speedup-vs-base: sp
     achieved-gb-s: eff-gb
     roofline-util-pct: util
     memory-bytes: cand-m
     hbm-reduction-pct: hbm-cut
     launch-count: (OperatorEvalReport-launch-count rep)
     max-abs-err: max-err
     nan-inf-count: bad-n
     pipe-bubble-pct: (OperatorEvalReport-pipe-bubble-pct rep)
     sfu-op-count: (OperatorEvalReport-sfu-op-count rep)
     reg-reread-count: (OperatorEvalReport-reg-reread-count rep)
     discharged-obligations: disch-n
     total-obligations: total-n
     flops: flops
     logical-unfused-bytes: unf-b
     entropy-floor-bytes: h-floor
     bits-per-elem: b-eff
     logical-bits-per-elem: b-ref
     peak-dram-bw-gb-s: peak-bw
     peak-l2-bw-gb-s: peak-l2
     cache-capacity-bytes: (if (.slot? spec 'cache-capacity-bytes) (.@ spec cache-capacity-bytes) #f)
     peak-tflops: peak-tf
     distortion-budget: rd-bud
     max-tail-jitter-ratio: max-jr
     target-tail-jitter-ratio: tgt-jr
     extra-bounds: (list res-b))))

;; Multi-Sample Production Metric Matrix Evaluator (`ge.EpistemicMetricSnapshot.`):
(def (opt-evaluate-metric-matrix
       spec (cfg : :list) (baseline-rep : OperatorEvalReport)
       samples: (samples : :fixnum := 3)
       discharged-obligations: (disch-n : :fixnum := 0)
       total-obligations: (total-n : :fixnum := 6))
  (let* ((reps    (let lp ((k (fxmax 1 samples)) (acc '()))
                    (if (fx<= k 0)
                      (reverse acc)
                      (lp (fx- k 1) (cons (evaluate-operator-candidate spec cfg) acc)))))
         (lats    (opt-sort-flonums (map (lambda (r) (exact->inexact (OperatorEvalReport-latency-us r))) reps)))
         (p50     (opt-nearest-rank-percentile lats 0.50))
         (p95     (opt-nearest-rank-percentile lats 0.95))
         (p99     (opt-nearest-rank-percentile lats 0.99))
         (rep0    (car reps))
         (max-err (let lp ((xs reps) (m 0.0))
                    (if (null? xs) m
                      (lp (cdr xs) (flmax m (exact->inexact (OperatorEvalReport-max-abs-err (car xs))))))))
         (bad-n   (let lp ((xs reps) (s 0))
                    (if (null? xs) s
                      (lp (cdr xs) (fx+ s (OperatorEvalReport-nan-inf-count (car xs))))))))
    (glp-report->metric-snapshot spec rep0 baseline-rep p50 p95 p99 max-err bad-n disch-n total-n)))

;; Confirmed Nearest-Rank Multi-Sample Incumbent Matrix with Unified Multi-Metric
;; Ambiguity-Band Two-Window Verification (`FactorConeAndBudget.lean` Thm 22 &
;; `FrontierAndConfirmation.lean` Thm 39).
(def (glp-confirm-incumbent-matrix!
       (sess : opt-session) confirm-ht
       (max-tail-jr : :t := #f) (target-sp : :t := #f) (target-sg : :t := #f) (target-rf : :t := #f))
  (let* ((spec    (opt-session-spec sess)) (base-r (opt-session-baseline-report sess))
         (inc-cfg (opt-session-incumbent-config sess)) (inc-rep (opt-session-incumbent-report sess))
         (lim-jr  (cond ((real? max-tail-jr) (exact->inexact max-tail-jr))
                        ((eq? max-tail-jr #t) (exact->inexact (.@ spec max-tail-jitter-ratio)))
                        (else #f)))
         (crev    (causal-opt-constraint-rev sess))
         (rd-bud  (exact->inexact (.@ spec max-abs-err-budget)))
         (max-ws  (if (.slot? spec 'max-working-set-bytes) (.@ spec max-working-set-bytes) 0))
         (max-bub (if (.slot? spec 'max-pipe-bubble-pct) (exact->inexact (.@ spec max-pipe-bubble-pct)) 0.0))
         (cdig    (string-append (causal-opt-cfg-digest inc-cfg) ":r"
                                 (number->string crev) ":"
                                 (number->string rd-bud) ":"
                                 (number->string max-ws) ":"
                                 (number->string max-bub) ":"
                                 (if lim-jr (number->string lim-jr) "-") ":"
                                 (if (real? target-sp) (number->string target-sp) "-") ":"
                                 (if (real? target-sg) (number->string target-sg) "-") ":"
                                 (if (real? target-rf) (number->string target-rf) "-")))
         (cached  (hash-get confirm-ht cdig)))
    (or cached
        (let* ((m1  (opt-evaluate-metric-matrix spec inc-cfg base-r samples: 3 discharged-obligations: 0 total-obligations: 7))
               (jr1 (exact->inexact (.ref m1 'tail-jitter-ratio)))
               (sp1 (exact->inexact (.ref m1 'speedup-vs-base)))
               (sg1 (exact->inexact (.ref m1 'shannon-super-roofline-mult)))
               (rf1 (exact->inexact (.ref m1 'hierarchical-roofline-pct)))
               (m   (if (ge.multi-metric-ambiguity-band-triggered?
                         jr1: jr1 max-jr: lim-jr sp1: sp1 target-speedup: target-sp
                         sigma1: sg1 target-super-roofline-mult: target-sg
                         hier1: rf1 target-roofline-pct: target-rf)
                      (let* ((m2   (opt-evaluate-metric-matrix spec inc-cfg base-r samples: 3 discharged-obligations: 0 total-obligations: 7))
                             (jr2  (exact->inexact (.ref m2 'tail-jitter-ratio)))
                             (p50  (flmax (exact->inexact (.ref m1 'p50-us)) (exact->inexact (.ref m2 'p50-us))))
                             (p95  (flmax (exact->inexact (.ref m1 'p95-us)) (exact->inexact (.ref m2 'p95-us))))
                             (p99  (flmax (flmax (exact->inexact (.ref m1 'p99-us)) (exact->inexact (.ref m2 'p99-us)))
                                          (fl* p50 (flmax jr1 jr2))))
                             (merr (flmax (exact->inexact (.ref m1 'max-abs-err)) (exact->inexact (.ref m2 'max-abs-err))))
                             (badn (fx+ (.ref m1 'nan-inf-count) (.ref m2 'nan-inf-count))))
                        (glp-report->metric-snapshot spec inc-rep base-r p50 p95 p99 merr badn 0 7))
                      m1)))
          (hash-put! confirm-ht cdig m)
          m))))

;; Atomically sync confirmed multi-sample metrics into BOTH `opt-session-incumbent-report`
;; AND `opt-session-eval-reports-rev` (`TransferAndEnvelopeSafety.lean` Thm 58):
;; prevents confirmed-inadmissible single-sample ghosts from leaking through Pareto,
;; Silicon-Law harvest, empirical factor-cone, or historical fallback!
(def (glp-sync-confirmed-incumbent! (sess : opt-session) (inc-rep : OperatorEvalReport) csnap)
  (let* ((spec  (opt-session-spec sess))
         (axes  (.@ spec factor-axes))
         (icfg  (operator-config-merge axes (OperatorEvalReport-config-alist inc-rep) '()))
         (p50   (flmax (exact->inexact (OperatorEvalReport-latency-us inc-rep))
                       (exact->inexact (.ref csnap 'p50-us))))
         (p99   (flmax (flmax p50 (exact->inexact (OperatorEvalReport-tail-latency-us inc-rep)))
                       (exact->inexact (.ref csnap 'p99-us))))
         (merr  (flmax (exact->inexact (OperatorEvalReport-max-abs-err inc-rep))
                       (exact->inexact (.ref csnap 'max-abs-err))))
         (badn  (fxmax (OperatorEvalReport-nan-inf-count inc-rep) (.ref csnap 'nan-inf-count)))
         (crep  (make-operator-eval-report
                 (OperatorEvalReport-operator-name inc-rep) (OperatorEvalReport-backend inc-rep)
                 (OperatorEvalReport-config-alist inc-rep)
                 compile-ok?: (OperatorEvalReport-compile-ok? inc-rep)
                 audit-ok?: (OperatorEvalReport-audit-ok? inc-rep)
                 parity-ok?: (and (OperatorEvalReport-parity-ok? inc-rep) (.ref csnap 'rate-distortion-admissible?))
                 max-abs-err: merr nan-inf-count: badn
                 latency-us: p50 tail-latency-us: p99 achieved-gb-s: (.ref csnap 'achieved-gb-s)
                 memory-bytes: (OperatorEvalReport-memory-bytes inc-rep)
                 launch-count: (OperatorEvalReport-launch-count inc-rep)
                 pipe-bubble-pct: (OperatorEvalReport-pipe-bubble-pct inc-rep)
                 sfu-op-count: (OperatorEvalReport-sfu-op-count inc-rep)
                 reg-reread-count: (OperatorEvalReport-reg-reread-count inc-rep)
                 diagnostics: (OperatorEvalReport-diagnostics inc-rep))))
    (set! (opt-session-incumbent-report sess) crep)
    (let lp ((rs (opt-session-eval-reports-rev sess)) (found? #f) (acc '()))
      (if (null? rs)
        (set! (opt-session-eval-reports-rev sess)
              (let ((out (reverse acc))) (if found? out (cons crep out))))
        (let* ((r    (car rs))
               (rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '())))
          (if (equal? rcfg icfg)
            (lp (cdr rs) #t (if found? acc (cons crep acc)))
            (lp (cdr rs) found? (cons r acc))))))))

;; Median-of-3 Near-Ceiling Confirmation (`EfficiencyCeilingHaltingSafety.lean` Theorem 19):
(def (glp-maybe-confirm-ceiling-snapshot!
       (sess : opt-session) snap confirm-ht ceil-eps enable-ceil?)
  (if (or (not enable-ceil?) (not (hash-table? confirm-ht))
          (fx<= (opt-session-iteration sess) 0))
    snap
    (let* ((ca (ge.assess-epistemic-ceilings snap headroom-eps-override: ceil-eps))
           (eps-v (exact->inexact (if (real? ceil-eps) ceil-eps 0.10)))
           (band  (flmax 0.28 (fl* 2.5 eps-v))))
      (if (and (.ref ca 'all-admissible?)
               (not (.ref ca 'all-saturated?))
               (eq? (.ref ca 'binding-bound-id) 'hierarchical-roofline)
               (fl<= (exact->inexact (.ref ca 'max-remaining-headroom)) band))
        (glp-confirm-incumbent-matrix! sess confirm-ht)
        snap))))

(def (%glp-tail-admissible? (rep : OperatorEvalReport) max-jr) => :boolean
  (if (not (and (real? max-jr) (fl> (exact->inexact max-jr) 1.0)))
    #t
    (let* ((p50  (exact->inexact (OperatorEvalReport-latency-us rep)))
           (t-in (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
           (p99  (if (fl> t-in 0.0) (flmax p50 t-in) p50))
           (jr   (if (fl> p50 1e-6) (fl/ p99 p50) 1.0)))
      (fl<= jr (exact->inexact max-jr)))))

;; Multi-Epoch Admissible & Quarantine-Disjoint Historical Fallback
;; (`MultiEpochAndQuarantineSafety.lean` Theorems 44 & 49):
;; Excludes latest quarantined config, ALL prior hardware-quarantined or
;; current-epoch banned configs, active-taboo configs, and prior-epoch
;; configs exceeding the current spec's Rate-Distortion or tail-jitter budget.
(def (glp-select-safe-historical-report (sess : opt-session) (quarantined-cfg : :list))
  (let* ((base-rep  (opt-session-baseline-report sess))
         (spec      (opt-session-spec sess))
         (axes      (.@ spec factor-axes))
         (rd-budget (exact->inexact (.@ spec max-abs-err-budget)))
         (max-jr    (and (.slot? spec 'max-tail-jitter-ratio) (.@ spec max-tail-jitter-ratio)))
         (q-canon   (operator-config-merge axes quarantined-cfg '()))
         (lsess     (opt-session-lineage-session sess))
         (bans      (and (causal-lineage-session? lsess)
                         (causal-lineage-session-immortal-bans lsess)))
         (crev      (causal-opt-constraint-rev sess)))
    (let lp ((rs (opt-session-eval-reports-rev sess)) (best #f) (best-us +inf.0))
      (if (null? rs)
        (or best base-rep)
        (let* ((r     (car rs))
               (rcfg  (operator-config-merge axes (OperatorEvalReport-config-alist r) '()))
               (lat   (exact->inexact (OperatorEvalReport-latency-us r)))
               (r-err (exact->inexact (OperatorEvalReport-max-abs-err r)))
               (br    (and bans (hash-get bans (causal-opt-cfg-fp60 rcfg crev))))
               (ban?  (and (string? br)
                           (not (string=? br "observed-promoted"))
                           (not (string=? br "revised-incumbent"))
                           (not (string=? br "observed-baseline"))
                           (not (string=? br "revised-baseline"))))
               (tab?  (let lp-a ((xs axes))
                        (and (pair? xs)
                             (let* ((ax (car xs))
                                    (nm (OperatorFactorAxis-name ax))
                                    (dv (OperatorFactorAxis-default-value ax)))
                               (or (causal-opt-axis-taboo? sess nm (operator-config-ref rcfg nm dv))
                                   (lp-a (cdr xs))))))))
          (if (and (operator-report-spec-admissible? r spec)
                   (not (equal? rcfg q-canon))
                   (not (causal-opt-hw-quarantined? sess rcfg))
                   (not ban?)
                   (not tab?)
                   (fl< lat best-us))
            (lp (cdr rs) r lat)
            (lp (cdr rs) best best-us)))))))

(def (graph-loop-confirmation-sealed?) => :boolean #t)
