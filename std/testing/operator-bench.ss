;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative GPU/NPU Operator Verification, Non-Regression Gate &
;;; Roofline Factor-Attribution Engine (`std/testing/operator-bench.ss`).
;;;
;;; Extends `Std.Testing` alongside `AlgorithmVerificationSpec.` with
;;; first-class operator/kernel testing primitives inspired by Mirage
;;; (multi-level equivalence), KernelBench (`fast_p` non-regression), and
;;; roofline factor attribution:
;;;   1. `OperatorVerificationSpec.` — composable `:clan/poo` operator test
;;;      specification declaring typed `OperatorFactorAxis` optimization knobs,
;;;      accuracy/audit tolerances, and hardware roofline ceilings.
;;;   2. `check-operator-non-regression` — fail-closed compile + CST audit +
;;;      IEEE-754 parity + strict latency/throughput non-regression gate.
;;;   3. `diagnose-operator-factors` — ceteris-paribus empirical ablation &
;;;      roofline headroom attribution discovering WHICH factors have remaining
;;;      optimization headroom and WHICH factor values regressed (taboo).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes,
;;; ZERO ASCII digits in exported `Std.*` symbols.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/test
        :std/test/base
        (only-in :clan/poo/object .def .o .@ .call .slot? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Bool Symbol List element?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 RooflineContractMixin.
                 RateDistortionContractMixin.
                 TailStabilityContractMixin.
                 ResourceEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln))

(export
  ;; Sealed POO contracts & facade
  OperatorFactorKindSymbol
  OperatorVerificationSpecContract
  OperatorVerificationSpec.
  OperatorBenchEngine.
  operator-bench-sealed?
  operator-bench-fault-count
  reset-operator-bench-fault-count!
  ;; Core operator testing records
  (struct-out OperatorFactorAxis)
  (struct-out OperatorEvalReport)
  (struct-out OperatorNonRegressionVerdict)
  (struct-out OperatorFactorAttribution)
  make-operator-factor-axis
  make-operator-eval-report
  ;; Config validation & merging
  operator-factor-kind-known?
  operator-config-valid?
  operator-config-merge
  operator-config-ref
  ;; Evaluation, non-regression gate & factor attribution
  classify-operator-bottleneck
  classify-operator-ceiling-regime
  operator-spec-two-stage?
  prepare-operator-candidate
  measure-operator-candidate
  evaluate-operator-candidate
  operator-report-resource-envelope-admissible?
  operator-report-spec-admissible?
  check-operator-non-regression
  diagnose-operator-factors
  format-operator-diagnostic-report
  verify-operator-spec-in-test-suite!)

;; -------------------------------------------------------------------------
;; 1. Fault Accounting & Sealed Contracts (Zero `Any`, Zero ASCII Digits)
;; -------------------------------------------------------------------------

(def *operator-bench-fault-count* (make-atomic-fxbox 0))
(def (operator-bench-fault-count) => :fixnum
  (atomic-fxbox-ref *operator-bench-fault-count* (memory-order acquire)))
(def (reset-operator-bench-fault-count!) => :void
  (atomic-fxbox-set! *operator-bench-fault-count* 0 (memory-order release))
  (void))

(def +operator-factor-kind-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (k) (hash-put! ht k #t))
              '(fusion transcendental memory-caching vectorization
                occupancy pipeline-sync tiling shannon-coding))
    ht))

(def (operator-factor-kind-known? k) => :boolean
  (if (and (symbol? k) (hash-get +operator-factor-kind-lut+ k)) #t #f))

(define-type (OperatorFactorKindSymbol @ Type.)
  identity: 'kontinuum.std.operator-factor-kind-symbol
  .element?: operator-factor-kind-known?)

(define-type (OperatorAxisRecordType @ Type.)
  identity: 'kontinuum.std.operator-axis-record
  .element?: (lambda (x) (OperatorFactorAxis? x)))

(define-type OperatorVerificationSpecContract
  (Record operator-name: [Symbol]
          backend: [Symbol]
          factor-axes: [(List OperatorAxisRecordType)]))

;; -------------------------------------------------------------------------
;; 2. Declarative Operator Records
;; -------------------------------------------------------------------------

(defstruct OperatorFactorAxis
  (name           ;; symbol, e.g. 'fusion-mode, 'exp-mode, 'vec-width, 'tg-size
   domain         ;; non-empty list of legal discrete values
   default-value  ;; baseline value (member of domain)
   kind           ;; OperatorFactorKindSymbol
   description)   ;; concise English description for User & LLM Agent
  transparent: #t)

(defstruct OperatorEvalReport
  (operator-name    ;; symbol
   backend          ;; symbol ('apple-metal | 'ascend-npu | 'cuda | 'cpu-ref)
   config-alist     ;; canonical alist ((factor-sym . val) ...)
   compile-ok?      ;; boolean
   audit-ok?        ;; boolean
   parity-ok?       ;; boolean
   max-abs-err      ;; flonum
   nan-inf-count    ;; fixnum
   latency-us       ;; flonum (median wall-clock GPU or CST-model us)
   tail-latency-us  ;; flonum (high-percentile tail wall-clock us, >= latency-us)
   achieved-gb-s    ;; flonum (effective memory bandwidth GB/s)
   memory-bytes     ;; fixnum/integer (total HBM/UMA bytes moved)
   launch-count     ;; fixnum (number of kernel launches)
   sfu-op-count     ;; fixnum (transcendental / slow-SFU op count in CST)
   reg-reread-count ;; fixnum (redundant global reads eliminable via reg cache)
   pipe-bubble-pct  ;; flonum (NPU WaitFlag / barrier bubble %, 0.0 on GPU)
   diagnostics)     ;; string (compile/audit/silicon notes)
  transparent: #t)

(defstruct OperatorNonRegressionVerdict
  (passed?              ;; boolean (all hard gates + non-regression satisfied)
   beats-incumbent?     ;; boolean (strict improvement over incumbent)
   speedup-vs-baseline  ;; flonum (baseline-us / candidate-us)
   speedup-vs-incumbent ;; flonum (incumbent-us / candidate-us)
   fast-one?            ;; boolean (KernelBench fast_1.0: correct & >= 1.0x)
   fast-twenty?         ;; boolean (KernelBench fast_1.2: correct & >= 1.2x)
   fast-fifty?          ;; boolean (KernelBench fast_1.5: correct & >= 1.5x)
   roofline-util-pct    ;; flonum (achieved-gb-s / peak-bandwidth-gb-s * 100)
   bottleneck-regime    ;; symbol
   failed-gates         ;; list of symbol failure codes
   message)             ;; concise summary string
  transparent: #t)

(defstruct OperatorFactorAttribution
  (factor-name    ;; symbol
   factor-kind    ;; OperatorFactorKindSymbol
   best-value     ;; value achieving lowest latency (or default if untried)
   worst-value    ;; value achieving highest latency (or #f)
   best-us        ;; flonum
   worst-us       ;; flonum
   delta-pct      ;; flonum (positive = speedup gain %, negative = regression %)
   headroom-score ;; flonum in [-1.0, 1.0] (higher = more remaining opt leverage)
   verdict        ;; symbol: 'high-headroom | 'proven-gain | 'taboo-regression | 'neutral-explored
   taboo-values   ;; list of values that failed gates or strictly regressed
   rationale)     ;; concise English diagnostic for User & Agent
  transparent: #t)

(def (make-operator-factor-axis name domain default-value kind description)
  (unless (symbol? name)
    (error "OperatorFactorAxis name must be a symbol" name))
  (unless (and (pair? domain) (member default-value domain))
    (error "OperatorFactorAxis default-value must belong to non-empty domain" name default-value domain))
  (unless (operator-factor-kind-known? kind)
    (error "Unknown OperatorFactorAxis kind" kind))
  (OperatorFactorAxis name domain default-value kind (if (string? description) description "")))

(def (make-operator-eval-report operator-name backend config-alist
                                compile-ok?: (compile-ok? #t)
                                audit-ok?: (audit-ok? #t)
                                parity-ok?: (parity-ok? #t)
                                max-abs-err: (max-abs-err 0.0)
                                nan-inf-count: (nan-inf-count 0)
                                latency-us: (latency-us 0.0)
                                tail-latency-us: (tail-latency-us #f)
                                achieved-gb-s: (achieved-gb-s 0.0)
                                memory-bytes: (memory-bytes 0)
                                launch-count: (launch-count 1)
                                sfu-op-count: (sfu-op-count 0)
                                reg-reread-count: (reg-reread-count 0)
                                pipe-bubble-pct: (pipe-bubble-pct 0.0)
                                diagnostics: (diagnostics "ok"))
  (let* ((lat  (exact->inexact latency-us))
         (tail (if (and (real? tail-latency-us) (fl> (exact->inexact tail-latency-us) 0.0))
                 (flmax lat (exact->inexact tail-latency-us))
                 lat)))
    (OperatorEvalReport
      operator-name backend config-alist
      (and compile-ok? #t) (and audit-ok? #t) (and parity-ok? #t)
      (exact->inexact max-abs-err) (if (fixnum? nan-inf-count) nan-inf-count 0)
      lat tail (exact->inexact achieved-gb-s)
      (if (integer? memory-bytes) memory-bytes 0)
      (if (fixnum? launch-count) launch-count 1)
      (if (fixnum? sfu-op-count) sfu-op-count 0)
      (if (fixnum? reg-reread-count) reg-reread-count 0)
      (exact->inexact pipe-bubble-pct)
      (if (string? diagnostics) diagnostics ""))))

;; -------------------------------------------------------------------------
;; 3. Config Validation & Canonical Merging
;; -------------------------------------------------------------------------

(def (operator-config-ref cfg key (default #f))
  (let ((p (and (list? cfg) (assq key cfg))))
    (if p (cdr p) default)))

(def (%axis-by-name axes name)
  (let lp ((xs axes))
    (cond
      ((null? xs) #f)
      ((eq? (OperatorFactorAxis-name (car xs)) name) (car xs))
      (else (lp (cdr xs))))))

;; Fail-closed validation: every key in `cfg` must be a declared axis and its
;; value must belong to that axis's finite domain.
(def (operator-config-valid? axes cfg) => :boolean
  (if (not (list? cfg))
    #f
    (if (let lp ((xs cfg))
          (cond
            ((null? xs) #t)
            ((not (pair? (car xs))) #f)
            (else
             (let* ((k  (caar xs))
                    (v  (cdar xs))
                    (ax (%axis-by-name axes k)))
               (if (and ax (member v (OperatorFactorAxis-domain ax)))
                 (lp (cdr xs))
                 #f)))))
      #t
      #f)))

;; Produces canonical config alist ordered by `axes`, overriding `base-cfg`
;; with `overrides` (rejects unknown keys or out-of-domain values fail-closed).
(def (operator-config-merge axes base-cfg overrides)
  (unless (operator-config-valid? axes overrides)
    (error "Invalid operator factor overrides outside declared domain" overrides))
  (map (lambda (ax)
         (let* ((nm (OperatorFactorAxis-name ax))
                (ov (and (list? overrides) (assq nm overrides)))
                (bv (and (list? base-cfg) (assq nm base-cfg)))
                (val (cond (ov (cdr ov))
                           (bv (cdr bv))
                           (else (OperatorFactorAxis-default-value ax)))))
           (cons nm val)))
       axes))

;; -------------------------------------------------------------------------
;; 4. Roofline Bottleneck Classifier & Fail-Closed Non-Regression Gate
;; -------------------------------------------------------------------------

(def (%fmt-dec x)
  (if (not (and (real? x) (finite? x)))
    "NaN"
    (let* ((v (exact->inexact x))
           (s (inexact->exact (round (fl* v 100.0))))
           (neg? (< s 0))
           (a (abs s))
           (w (quotient a 100))
           (f (remainder a 100)))
      (string-append (if neg? "-" "")
                     (number->string w) "."
                     (if (< f 10) "0" "")
                     (number->string f)))))

(def (classify-operator-bottleneck report (peak-bw-gb-s 150.0))
  (let* ((launches (OperatorEvalReport-launch-count report))
         (sfu      (OperatorEvalReport-sfu-op-count report))
         (rereads  (OperatorEvalReport-reg-reread-count report))
         (bubble   (OperatorEvalReport-pipe-bubble-pct report))
         (gb-s     (OperatorEvalReport-achieved-gb-s report))
         (bw-ratio (if (fl> (exact->inexact peak-bw-gb-s) 1e-6)
                     (fl/ gb-s (exact->inexact peak-bw-gb-s))
                     0.0)))
    (cond
      ((fx> launches 1)     'launch-fusion-bound)
      ((fl>= bubble 20.0)   'npu-pipe-sync-bound)
      ((fx> sfu 0)          'sfu-transcendental-bound)
      ((fx> rereads 0)      'register-reread-bound)
      ((fl>= bw-ratio 0.70) 'memory-bandwidth-bound)
      (else                 'compute-or-latency-bound))))

;; Composable Theoretical Ceiling Bottleneck Classifier
;; (`EfficiencyCeilingHaltingSafety.lean` Theorems 1-6):
;; Delegates directly to `spec`'s inherited `Std.Contracts` POO mixins
;; (`RooflineContractMixin.` + `RateDistortionContractMixin.` +
;; `TailStabilityContractMixin.`) — zero duplicated math and open to future
;; POO contract mixins!
(def (classify-operator-ceiling-regime spec report)
  (let* ((peak-bw  (flmax 1e-6 (exact->inexact (.@ spec peak-bandwidth-gb-s))))
         (flops    (.@ spec workload-flops))
         (h-floor  (.@ spec entropy-floor-bytes))
         (phys-b   (max 1 (OperatorEvalReport-memory-bytes report)))
         (lat-us   (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us report))))
         (tail-us  (flmax lat-us (exact->inexact (OperatorEvalReport-tail-latency-us report))))
         (gb-s     (exact->inexact (OperatorEvalReport-achieved-gb-s report)))
         (tier     (.call spec roofline-tier flops phys-b gb-s))
         (rf-hr    (.call spec roofline-headroom flops phys-b lat-us gb-s))
         (sh-hr    (.call spec shannon-headroom h-floor phys-b))
         (ts-adm?  (.call spec tail-stability-admissible? lat-us tail-us))
         (ts-hr    (.call spec tail-stability-headroom lat-us tail-us))
         (rf-eps   (exact->inexact (.@ spec roofline-headroom-eps)))
         (sh-eps   (exact->inexact (.@ spec shannon-headroom-eps)))
         (ts-eps   (exact->inexact (.@ spec tail-stability-headroom-eps)))
         (base-reg (classify-operator-bottleneck report peak-bw)))
    (cond
      ((not ts-adm?)
       'tail-jitter-violation)
      ((memq base-reg '(launch-fusion-bound npu-pipe-sync-bound sfu-transcendental-bound register-reread-bound))
       base-reg)
      ((and (fl<= rf-hr (flmax rf-eps 0.20)) (fl> sh-hr sh-eps))
       'dram-wall-shannon-headroom)
      ((and (fl<= rf-hr rf-eps) (fl<= sh-hr sh-eps) (fl<= ts-hr ts-eps))
       'theoretical-ceiling-saturated)
      ((and (fl<= rf-hr rf-eps) (fl<= sh-hr sh-eps) (fl> ts-hr ts-eps))
       'tail-stability-headroom)
      ((eq? tier 'compute-ridge)
       'compute-ridge-bound)
      ((eq? tier 'l2-cache-super-dram)
       'l2-cache-super-roofline)
      ((fl<= rf-hr 0.30)
       'memory-bandwidth-bound)
      (else
       'compute-or-latency-bound))))

(def (check-operator-non-regression spec baseline-rep incumbent-rep cand-rep)
  (let* ((max-err-lim (exact->inexact (.@ spec max-abs-err-budget)))
         (min-nr      (exact->inexact (.@ spec min-non-regression-ratio)))
         (min-imp     (exact->inexact (.@ spec min-improvement-ratio)))
         (peak-bw     (exact->inexact (.@ spec peak-bandwidth-gb-s)))
         (base-us     (flmax 1e-6 (OperatorEvalReport-latency-us baseline-rep)))
         (inc-us      (flmax 1e-6 (OperatorEvalReport-latency-us incumbent-rep)))
         (cand-us     (OperatorEvalReport-latency-us cand-rep))
         (valid-lat?  (and (finite? cand-us) (fl> cand-us 0.0)))
         (sp-base     (if valid-lat? (fl/ base-us cand-us) 0.0))
         (sp-inc      (if valid-lat? (fl/ inc-us cand-us) 0.0))
         (comp-ok?    (OperatorEvalReport-compile-ok? cand-rep))
         (aud-ok?     (OperatorEvalReport-audit-ok? cand-rep))
         (par-ok?     (and (OperatorEvalReport-parity-ok? cand-rep)
                           (fx= (OperatorEvalReport-nan-inf-count cand-rep) 0)
                           (finite? (OperatorEvalReport-max-abs-err cand-rep))
                           (fl<= (OperatorEvalReport-max-abs-err cand-rep) max-err-lim)))
         (nr-ok?      (and valid-lat? (fl>= sp-base min-nr)))
         (inc-nr-ok?  (and valid-lat? (fl>= sp-inc min-nr)))
         (beats?      (and comp-ok? aud-ok? par-ok? valid-lat? (fl>= sp-inc min-imp)))
         (failed      (let ((fs '()))
                        (unless comp-ok?   (set! fs (cons 'compile-failed fs)))
                        (unless aud-ok?    (set! fs (cons 'cst-audit-failed fs)))
                        (unless par-ok?    (set! fs (cons 'numerical-parity-failed fs)))
                        (unless valid-lat? (set! fs (cons 'invalid-latency fs)))
                        (unless nr-ok?     (set! fs (cons 'baseline-latency-regression fs)))
                        (unless inc-nr-ok? (set! fs (cons 'incumbent-latency-regression fs)))
                        (reverse fs)))
         (correct?    (and comp-ok? aud-ok? par-ok? valid-lat?))
         (passed?     (and correct? nr-ok?))
         (util-pct    (if (fl> peak-bw 1e-6)
                        (fl* 100.0 (fl/ (OperatorEvalReport-achieved-gb-s cand-rep) peak-bw))
                        0.0))
         (regime      (classify-operator-bottleneck cand-rep peak-bw))
         (msg         (if passed?
                        (string-append
                          (if beats? "PROMOTED" "NON-REGRESSING")
                          " speedup_vs_base=" (%fmt-dec sp-base) "x"
                          " speedup_vs_inc=" (%fmt-dec sp-inc) "x"
                          " lat=" (%fmt-dec cand-us) "us"
                          " bw=" (%fmt-dec (OperatorEvalReport-achieved-gb-s cand-rep)) "GB/s"
                          " util=" (%fmt-dec util-pct) "%"
                          " regime=" (symbol->string regime))
                        (string-append
                          "REJECTED gates=" (call-with-output-string (lambda (p) (write failed p)))
                          " lat=" (%fmt-dec cand-us) "us"
                          " err=" (%fmt-dec (OperatorEvalReport-max-abs-err cand-rep))))))
    (OperatorNonRegressionVerdict
      passed? beats? sp-base sp-inc
      (and correct? (fl>= sp-base 1.0))
      (and correct? (fl>= sp-base 1.2))
      (and correct? (fl>= sp-base 1.5))
      util-pct regime failed msg)))

;; -------------------------------------------------------------------------
;; 5. Empirical Factor Attribution & Optimization Headroom Discovery
;; -------------------------------------------------------------------------

(def (%same-except-factor? cfg-a cfg-b skip-key)
  (let lp ((xs cfg-a))
    (cond
      ((null? xs) #t)
      ((eq? (caar xs) skip-key) (lp (cdr xs)))
      (else
       (let ((pb (assq (caar xs) cfg-b)))
         (and pb (equal? (cdar xs) (cdr pb))
              (lp (cdr xs))))))))

(def (%regime-matches-kind? regime kind)
  (case regime
    ((launch-fusion-bound)        (eq? kind 'fusion))
    ((sfu-transcendental-bound)   (eq? kind 'transcendental))
    ((register-reread-bound)      (or (eq? kind 'memory-caching) (eq? kind 'fusion)))
    ((npu-pipe-sync-bound)        (or (eq? kind 'pipeline-sync) (eq? kind 'tiling)))
    ((dram-wall-shannon-headroom) (or (eq? kind 'shannon-coding) (eq? kind 'memory-caching) (eq? kind 'fusion)))
    ((compute-ridge-bound)        (or (eq? kind 'tiling) (eq? kind 'transcendental) (eq? kind 'shannon-coding)))
    ((l2-cache-super-roofline)    (or (eq? kind 'shannon-coding) (eq? kind 'vectorization) (eq? kind 'occupancy)))
    ((memory-bandwidth-bound)     (or (eq? kind 'shannon-coding) (eq? kind 'memory-caching) (eq? kind 'vectorization) (eq? kind 'fusion)))
    (else                         (or (eq? kind 'occupancy) (eq? kind 'tiling)))))

;; Analyzes all observed `OperatorEvalReport` trials relative to `incumbent-rep`
;; and `spec`'s declared `factor-axes`. Returns a list of `OperatorFactorAttribution`
;; records sorted by descending optimization headroom.
(def (diagnose-operator-factors spec incumbent-rep history-reports)
  (let* ((axes    (.@ spec factor-axes))
         (err-lim (exact->inexact (.@ spec max-abs-err-budget)))
         (regime  (classify-operator-ceiling-regime spec incumbent-rep))
         (inc-cfg (OperatorEvalReport-config-alist incumbent-rep))
         (inc-us  (flmax 1e-6 (OperatorEvalReport-latency-us incumbent-rep)))
         (all-reps (cons incumbent-rep history-reports)))
    (let ((attrs
           (map
             (lambda (ax)
               (let* ((nm     (OperatorFactorAxis-name ax))
                      (kind   (OperatorFactorAxis-kind ax))
                      (dom    (OperatorFactorAxis-domain ax))
                      (cur-v  (operator-config-ref inc-cfg nm (OperatorFactorAxis-default-value ax)))
                      ;; Prefer ceteris-paribus pairs matching incumbent on all other axes;
                      ;; fall back to all valid reports when multi-factor jumps occurred.
                      (cp-reps (filter (lambda (r) (%same-except-factor? (OperatorEvalReport-config-alist r) inc-cfg nm))
                                       all-reps))
                      (pool    (if (pair? (cdr cp-reps)) cp-reps all-reps))
                      (val-best-ht (make-hash-table))
                      (taboo   '())
                      (tried   '()))
                 (for-each
                   (lambda (r)
                     (let* ((v   (operator-config-ref (OperatorEvalReport-config-alist r) nm #f))
                            (ok? (and (OperatorEvalReport-compile-ok? r)
                                      (OperatorEvalReport-audit-ok? r)
                                      (OperatorEvalReport-parity-ok? r)
                                      (fx= (OperatorEvalReport-nan-inf-count r) 0)
                                      (fl<= (OperatorEvalReport-max-abs-err r) err-lim)
                                      (fl> (OperatorEvalReport-latency-us r) 0.0)))
                            (us  (OperatorEvalReport-latency-us r)))
                       (when (member v dom)
                         (unless (member v tried) (set! tried (cons v tried)))
                         (if (not ok?)
                           (unless (member v taboo) (set! taboo (cons v taboo)))
                           (let ((prev (hash-get val-best-ht v)))
                             (when (or (not prev) (fl< us prev))
                               (hash-put! val-best-ht v us)))))))
                   pool)
                 ;; Determine best/worst observed values & regression taboos
                 (let* ((pairs (hash->list val-best-ht))
                        (best-p (if (pair? pairs)
                                  (foldl (lambda (p acc) (if (fl< (cdr p) (cdr acc)) p acc))
                                         (car pairs) (cdr pairs))
                                  (cons cur-v inc-us)))
                        (worst-p (if (pair? pairs)
                                   (foldl (lambda (p acc) (if (fl> (cdr p) (cdr acc)) p acc))
                                          (car pairs) (cdr pairs))
                                   (cons cur-v inc-us)))
                        (best-v  (car best-p))
                        (best-us (cdr best-p))
                        (worst-v (car worst-p))
                        (worst-us (cdr worst-p))
                        (cur-us  (or (hash-get val-best-ht cur-v) inc-us)))
                   ;; Mark any value > 5% slower than best observed as regressed taboo
                   (for-each
                     (lambda (p)
                       (when (and (not (equal? (car p) best-v))
                                  (fl> (cdr p) (fl* best-us 1.05)))
                         (unless (member (car p) taboo)
                           (set! taboo (cons (car p) taboo)))))
                     pairs)
                   (let* ((untried   (filter (lambda (v) (not (member v tried))) dom))
                          (delta-pct (if (fl> worst-us 1e-6)
                                       (fl* 100.0 (fl/ (fl- worst-us best-us) worst-us))
                                       0.0))
                          (aligned?  (%regime-matches-kind? regime kind))
                          (has-untried? (pair? untried))
                          (headroom
                            (cond
                              ((and has-untried? aligned?) 0.90)
                              (has-untried?                0.55)
                              ((and (pair? taboo) (fl>= delta-pct 8.0) (equal? cur-v best-v))
                               0.15)
                              ((fl< cur-us best-us)        0.10)
                              ((and (not (equal? cur-v best-v)) (fl> cur-us (fl* best-us 1.03)))
                               0.80)
                              ((pair? taboo)              -0.20)
                              (else                        0.05)))
                          (verdict
                            (cond
                              ((and has-untried? aligned?) 'high-headroom)
                              ((and (pair? taboo) (not has-untried?) (fl>= delta-pct 8.0)
                                    (not (equal? worst-v cur-v)))
                               'proven-gain)
                              ((and (pair? taboo) (not has-untried?))
                               'taboo-regression)
                              (has-untried?                'high-headroom)
                              ((fl>= delta-pct 5.0)        'proven-gain)
                              (else                        'neutral-explored)))
                          (rat
                            (string-append
                              (symbol->string nm) " (" (symbol->string kind) "): "
                              (if has-untried?
                                (string-append "untried=" (call-with-output-string (lambda (p) (write untried p)))
                                               (if aligned? " [matches active bottleneck]" ""))
                                (string-append "best=" (call-with-output-string (lambda (p) (write best-v p)))
                                               "(" (%fmt-dec best-us) "us)"
                                               " delta=" (%fmt-dec delta-pct) "%"))
                              (if (pair? taboo)
                                (string-append " taboo=" (call-with-output-string (lambda (p) (write taboo p))))
                                ""))))
                     (OperatorFactorAttribution
                       nm kind best-v worst-v best-us worst-us delta-pct
                       headroom verdict taboo rat)))))
             axes)))
      (list-sort (lambda (a b)
                   (fl> (OperatorFactorAttribution-headroom-score a)
                        (OperatorFactorAttribution-headroom-score b)))
                 attrs))))

(def (format-operator-diagnostic-report spec baseline-rep incumbent-rep verdict attributions)
  (call-with-output-string
    (lambda (p)
      (display "Operator: " p) (display (.@ spec operator-name) p)
      (display " | Backend: " p) (display (.@ spec backend) p) (newline p)
      (display "Baseline: " p) (display (%fmt-dec (OperatorEvalReport-latency-us baseline-rep)) p)
      (display " us (" p) (display (%fmt-dec (OperatorEvalReport-achieved-gb-s baseline-rep)) p)
      (display " GB/s) | Incumbent: " p) (display (%fmt-dec (OperatorEvalReport-latency-us incumbent-rep)) p)
      (display " us (" p) (display (%fmt-dec (OperatorEvalReport-achieved-gb-s incumbent-rep)) p)
      (display " GB/s)" p) (newline p)
      (display "Verdict: " p) (display (OperatorNonRegressionVerdict-message verdict) p) (newline p)
      (display "Ranked Optimization Factors:" p) (newline p)
      (for-each
        (lambda (a)
          (display "  - [" p) (display (OperatorFactorAttribution-verdict a) p)
          (display " score=" p) (display (%fmt-dec (OperatorFactorAttribution-headroom-score a)) p)
          (display "] " p) (display (OperatorFactorAttribution-rationale a) p)
          (newline p))
        attributions))))

;; -------------------------------------------------------------------------
;; 6. POO `OperatorVerificationSpec.` Prototype & `:std/test` Integration
;; -------------------------------------------------------------------------

(def (operator-spec-two-stage? spec) => :boolean
  (if (and (object? spec)
           (procedure? (.@ spec .prepare-candidate))
           (procedure? (.@ spec .measure-candidate)))
    #t
    #f))

(def (prepare-operator-candidate spec overrides)
  (let* ((axes (.@ spec factor-axes))
         (cfg  (operator-config-merge axes (.@ spec baseline-config) overrides))
         (prep (.@ spec .prepare-candidate)))
    (if (not (procedure? prep))
      (cons 'unimplemented cfg)
      (with-catch
        (lambda (ex)
          (atomic-fxbox-fetch-add! *operator-bench-fault-count* 1 (memory-order relaxed))
          (cons 'prepare-error
                (call-with-output-string (lambda (p) (display "prepare-exception: " p) (display ex p)))))
        (lambda ()
          (cons 'ok (.call spec .prepare-candidate cfg)))))))

(def (measure-operator-candidate spec overrides prepared)
  (let* ((axes (.@ spec factor-axes))
         (cfg  (operator-config-merge axes (.@ spec baseline-config) overrides)))
    (cond
      ((and (pair? prepared) (eq? (car prepared) 'prepare-error))
       (make-operator-eval-report
         (.@ spec operator-name) (.@ spec backend) cfg
         compile-ok?: #f audit-ok?: #f parity-ok?: #f
         latency-us: 0.0
         diagnostics: (if (string? (cdr prepared)) (cdr prepared) "prepare-error")))
      ((and (pair? prepared) (eq? (car prepared) 'ok) (procedure? (.@ spec .measure-candidate)))
       (with-catch
         (lambda (ex)
           (atomic-fxbox-fetch-add! *operator-bench-fault-count* 1 (memory-order relaxed))
           (make-operator-eval-report
             (.@ spec operator-name) (.@ spec backend) cfg
             compile-ok?: #f audit-ok?: #f parity-ok?: #f
             latency-us: 0.0
             diagnostics: (call-with-output-string (lambda (p) (display "measure-exception: " p) (display ex p)))))
         (lambda ()
           (.call spec .measure-candidate cfg (cdr prepared)))))
      (else
       (evaluate-operator-candidate spec cfg)))))

(def (evaluate-operator-candidate spec overrides)
  (let* ((axes (.@ spec factor-axes))
         (cfg  (operator-config-merge axes (.@ spec baseline-config) overrides)))
    (with-catch
      (lambda (ex)
        (atomic-fxbox-fetch-add! *operator-bench-fault-count* 1 (memory-order relaxed))
        (make-operator-eval-report
          (.@ spec operator-name) (.@ spec backend) cfg
          compile-ok?: #f audit-ok?: #f parity-ok?: #f
          latency-us: 0.0
          diagnostics: (call-with-output-string (lambda (p) (display "exception: " p) (display ex p)))))
      (lambda ()
        (.call spec .evaluate-candidate cfg)))))

(.def (OperatorVerificationSpec. self [RooflineContractMixin. RateDistortionContractMixin. TailStabilityContractMixin. ResourceEnvelopeContractMixin.])
  operator-name: 'unspecified-operator
  backend: 'apple-metal
  baseline-config: '()
  factor-axes: '()
  max-abs-err-budget: 1e-4
  min-non-regression-ratio: 0.97
  min-improvement-ratio: 1.02
  .config-bits-per-elem: (lambda (_cfg) (.@ self logical-bits-per-elem))

  .prepare-candidate: #f
  .measure-candidate: #f

  .evaluate-candidate:
  (lambda (cfg)
    (let ((prep (.@ self .prepare-candidate))
          (meas (.@ self .measure-candidate)))
      (if (and (procedure? prep) (procedure? meas))
        (meas cfg (prep cfg))
        (make-operator-eval-report (.@ self operator-name) (.@ self backend) cfg
                                   compile-ok?: #f diagnostics: "unimplemented .evaluate-candidate")))))

(def (verify-operator-spec-in-test-suite! spec (candidate-overrides-list '()))
  (let ((oname (symbol->string (.@ spec operator-name))))
    (test-case-add!
      (TestCase (string-append oname " :: OperatorVerificationSpec Baseline & Non-Regression")
        (lambda ()
          (check (element? OperatorVerificationSpecContract spec) => #t)
          (let* ((base-rep (evaluate-operator-candidate spec '()))
                 (base-v   (check-operator-non-regression spec base-rep base-rep base-rep)))
            (check (OperatorEvalReport-compile-ok? base-rep) => #t)
            (check (OperatorEvalReport-audit-ok? base-rep) => #t)
            (check (OperatorEvalReport-parity-ok? base-rep) => #t)
            (check (OperatorNonRegressionVerdict-passed? base-v) => #t)
            (let lp ((rem candidate-overrides-list) (inc base-rep) (hist (list base-rep)))
              (if (null? rem)
                (let ((attrs (diagnose-operator-factors spec inc hist)))
                  (host-console-displayln
                    (format-operator-diagnostic-report
                      spec base-rep inc
                      (check-operator-non-regression spec base-rep base-rep inc)
                      attrs))
                  (check (pair? attrs) => #t))
                (let* ((cand-rep (evaluate-operator-candidate spec (car rem)))
                       (ver      (check-operator-non-regression spec base-rep inc cand-rep))
                       (next-inc (if (OperatorNonRegressionVerdict-beats-incumbent? ver) cand-rep inc)))
                  (check (OperatorEvalReport-compile-ok? cand-rep) => #t)
                  (check (OperatorEvalReport-parity-ok? cand-rep) => #t)
                  (lp (cdr rem) next-inc (cons cand-rep hist)))))))))))

(def (operator-report-resource-envelope-admissible? (rep : OperatorEvalReport) spec) => :boolean
  (if (not (object? spec))
    #t
    (let ((max-ws  (and (.slot? spec 'max-working-set-bytes) (.@ spec max-working-set-bytes)))
          (max-bub (and (.slot? spec 'max-pipe-bubble-pct) (.@ spec max-pipe-bubble-pct)))
          (mem-b   (OperatorEvalReport-memory-bytes rep))
          (bub-pct (exact->inexact (OperatorEvalReport-pipe-bubble-pct rep))))
      (if (and (or (not (and (integer? max-ws) (> max-ws 0)))
                   (<= mem-b max-ws))
               (or (not (and (real? max-bub) (fl> (exact->inexact max-bub) 0.0)))
                   (fl<= bub-pct (exact->inexact max-bub))))
        #t #f))))

(def (operator-report-spec-admissible?
       (rep : OperatorEvalReport)
       spec
       max-tail-jitter-ratio: (max-jr-override : :t := #f)) => :boolean
  (let ((lat (OperatorEvalReport-latency-us rep)))
    (if (not (and (OperatorEvalReport-compile-ok? rep)
                  (OperatorEvalReport-audit-ok? rep)
                  (OperatorEvalReport-parity-ok? rep)
                  (fx= (OperatorEvalReport-nan-inf-count rep) 0)
                  (real? lat) (finite? lat)
                  (fl> (exact->inexact lat) 0.0)))
      #f
      (if (not (object? spec))
        #t
        (let* ((rd-bud (exact->inexact (.@ spec max-abs-err-budget)))
               (max-jr (cond ((real? max-jr-override) (exact->inexact max-jr-override))
                             ((.slot? spec 'max-tail-jitter-ratio)
                              (exact->inexact (.@ spec max-tail-jitter-ratio)))
                             (else 1.0)))
               (p50    (exact->inexact lat))
               (t-in   (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
               (p99    (if (fl> t-in 0.0) (flmax p50 t-in) p50))
               (jr     (if (fl> p50 1e-6) (fl/ p99 p50) 1.0)))
          (if (and (fl<= (exact->inexact (OperatorEvalReport-max-abs-err rep)) rd-bud)
                   (or (fl<= max-jr 1.0) (fl<= jr max-jr))
                   (operator-report-resource-envelope-admissible? rep spec))
            #t #f))))))

(def OperatorBenchEngine.
  (force-object
    (.o two-stage?:             operator-spec-two-stage?
        prepare-candidate:      prepare-operator-candidate
        measure-candidate:      measure-operator-candidate
        evaluate-candidate:     evaluate-operator-candidate
        check-non-regression:   check-operator-non-regression
        diagnose-factors:       diagnose-operator-factors
        classify-bottleneck:    classify-operator-bottleneck
        classify-ceiling-regime: classify-operator-ceiling-regime
        format-report:          format-operator-diagnostic-report
        config-valid?:          operator-config-valid?
        config-merge:           operator-config-merge
        fault-count:            operator-bench-fault-count)))

(for-each force-object
          (list OperatorFactorKindSymbol
                OperatorAxisRecordType
                OperatorVerificationSpecContract
                OperatorVerificationSpec.))

(def (operator-bench-sealed?) => :boolean
  (if (and (object? OperatorBenchEngine.)
           (object? OperatorVerificationSpec.)
           (element? OperatorVerificationSpecContract OperatorVerificationSpec.))
    #t
    #f))
