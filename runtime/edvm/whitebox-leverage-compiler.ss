;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; White-Box Open-Weight Multiplicative Leverage Compiler (`< 380 LOC`, zero C/FFI):
;;;   - Norm-preserving white-box orthogonal dead-basin repulsion on recurrent+KV rewind
;;;   - Router-subspace intent task-circuit compilation & UMA resident budget enforcement
;;;   - Compound 105-mnat conformal thinking gate (exact-answer fence + DFA-bound L0)
;;;   - DFA-bound L0 verified symbolic oracle short-circuit & single-wave batch planner
;;;   - Orthogonal micro-adapter (`:clan/poo` Gram-Schmidt) composition & DynamicConfig synthesis

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32)
        :tao3k/kontinuum/std/telemetry/objects
        "./open-weight-leverage.ss")

(export
  WhiteBoxLeverageCompilerProto. (struct-out whitebox-task-circuit-plan)
  (struct-out whitebox-l0-dfa-emission) whitebox-leverage-metrics reset-whitebox-leverage-metrics!
  edvm-extract-dead-basin-direction! edvm-apply-orthogonal-repulsion!
  edvm-measure-router-subspace-collinearity edvm-compile-intent-task-circuit
  edvm-evaluate-compound-thinking-gate edvm-plan-single-wave-batch-leverage
  edvm-try-l0-dfa-shortcircuit edvm-compose-orthogonal-micro-adapters!
  edvm-synthesize-whitebox-dynamic-config edvm-recertify-whitebox-dynamic-config!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open-Recursive `:clan/poo` White-Box DynamicConfig Prototype ─────────────

(.def (WhiteBoxLeverageCompilerProto. self
       [OpenWeightLeverageProto. ShannonSourceChannelContractMixin. RateDistortionContractMixin.])
  feature-name:               'edvm-whitebox-open-weight-leverage-compiler
  implementation-name:        'orthogonal-repulsion-router-circuit-dfa-l0-compiler
  repulsion-alpha:            1.5
  repulsion-renormalize?:     #t
  uma-circuit-budget-mib:     4608
  circuit-mass-target:        0.90
  quotient-risk-ceiling-mnats: 105
  l0-dfa-bound-only?:         #t
  adapter-footprint-ratio-cap: 0.01
  mcone-batch-width:          8
  whitebox-circuit-plan:      #f
  whitebox-config-digest:     0)

(force-object WhiteBoxLeverageCompilerProto.)

;; ── Zero-Mutex `still` Telemetry Sink ────────────────────────────────────────
;; 0=repulsions-ok  1=repulsions-rejected  2=circuits-compiled  3=uma-clamped
;; 4=gates-admitted 5=gates-rejected       6=l0-dfa-hits        7=adapters-composed

(def default-whitebox-leverage-telemetry-sink
  (make-still-telemetry-sink
    8 '(wbl-repulsions-ok wbl-repulsions-rejected wbl-circuits-compiled wbl-uma-clamped
        wbl-gates-admitted wbl-gates-rejected wbl-l0-dfa-hits wbl-adapters-composed)))

(def (%wbl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-whitebox-leverage-telemetry-sink slot delta))
  (void))

(def (%wbl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-whitebox-leverage-telemetry-sink slot)))
    s))

(def (reset-whitebox-leverage-metrics!) => :void
  (telemetry-sink-reset! default-whitebox-leverage-telemetry-sink) (void))

(def (whitebox-leverage-metrics) => :list
  (list (cons 'repulsions-ok (%wbl-tel-ref 0)) (cons 'repulsions-rejected (%wbl-tel-ref 1))
        (cons 'circuits-compiled (%wbl-tel-ref 2)) (cons 'uma-clamped (%wbl-tel-ref 3))
        (cons 'gates-admitted (%wbl-tel-ref 4)) (cons 'gates-rejected (%wbl-tel-ref 5))
        (cons 'l0-dfa-hits (%wbl-tel-ref 6)) (cons 'adapters-composed (%wbl-tel-ref 7))))

(defstruct whitebox-task-circuit-plan
  ((n-layers : :fixnum) (n-experts : :fixnum)
   (hot-experts-by-layer : :vector) (cold-cached-by-layer : :vector)
   (mean-hot-experts : :flonum) (mean-cold-cached : :flonum)
   (full-model-mib : :flonum) (active-resident-mib : :flonum)
   (uma-budget-mib : :flonum) (ram-collapse-ratio : :flonum)
   (base-core-evicted : :fixnum) (admissible? : :boolean))
  transparent: #t final: #t)

(defstruct whitebox-l0-dfa-emission
  ((motif-tag : :symbol) (verified-answer : :string) (proof-summary : :string)
   (dfa-forced-text : :string) (risk-mnats : :fixnum) (dfa-bound? : :boolean))
  transparent: #t final: #t)

(def (%fnv64-step (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFFFFFFFFFF)) 1099511628211)
               #xFFFFFFFFFFFFFFFF))

(def (%sort-desc-cdr (xs : :list)) => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((s xs) (f (cdr xs)) (l '()))
      (if (or (null? f) (null? (cdr f)))
        (let ((left  (%sort-desc-cdr (reverse (cons (car s) l))))
              (right (%sort-desc-cdr (cdr s))))
          (let combine ((a left) (b right) (acc '()))
            (cond
             ((null? a) (append (reverse acc) b))
             ((null? b) (append (reverse acc) a))
             ((>= (cdar a) (cdar b)) (combine (cdr a) b (cons (car a) acc)))
             (else (combine a (cdr b) (cons (car b) acc))))))
        (split (cdr s) (cddr f) (cons (car s) l))))))

;; ── Norm-Preserving White-Box Orthogonal Dead-Basin Repulsion ────────────────

(def (edvm-extract-dead-basin-direction! (h-root : :f32vector) (bad-samples : :vector)
                                         (out-unit : :f32vector)) => :flonum
  (let* ((d (fxmin (f32vector-length h-root) (f32vector-length out-unit)))
         (m (vector-length bad-samples)))
    (do ((i 0 (fx+ i 1))) ((fx>= i d)) (f32vector-set! out-unit i 0.0))
    (if (or (fx<= d 0) (fx<= m 0))
      0.0
      (let ((inv-m (fl/ 1.0 (exact->inexact m))))
        (do ((k 0 (fx+ k 1))) ((fx>= k m))
          (let ((hs (vector-ref bad-samples k)))
            (when (and (f32vector? hs) (fx>= (f32vector-length hs) d))
              (do ((i 0 (fx+ i 1))) ((fx>= i d))
                (f32vector-set! out-unit i
                  (fl+ (f32vector-ref out-unit i) (f32vector-ref hs i)))))))
        (do ((i 0 (fx+ i 1))) ((fx>= i d))
          (f32vector-set! out-unit i
            (fl- (fl* inv-m (f32vector-ref out-unit i)) (f32vector-ref h-root i))))
        (let ((raw-norm (flsqrt (flmax 0.0 (dot-f32 out-unit 0 out-unit 0 d)))))
          (when (fl> raw-norm 1e-12)
            (let ((inv-n (fl/ 1.0 raw-norm)))
              (do ((i 0 (fx+ i 1))) ((fx>= i d))
                (f32vector-set! out-unit i (fl* inv-n (f32vector-ref out-unit i))))))
          raw-norm)))))

;; In-place zero-allocation norm-preserving orthogonal dead-basin repulsion:
;;   h' = renorm(h - alpha * ((h . v) / ||v||^2) * v), enforcing alpha in [1.0, 3.0],
;;   ||v|| > 0, ||h|| > 0, renormalize? = #t, extra-prompt-toks = 0.
(def (edvm-apply-orthogonal-repulsion! (h-vec : :f32vector) (v-bad : :f32vector)
                                       (alpha : :flonum := 1.5)
                                       renormalize?: (renorm? : :boolean := #t)
                                       extra-prompt-toks: (extra-toks : :fixnum := 0))
  (let* ((d  (fxmin (f32vector-length h-vec) (f32vector-length v-bad)))
         (a  (exact->inexact alpha))
         (hn (if (fx> d 0) (flsqrt (flmax 0.0 (dot-f32 h-vec 0 h-vec 0 d))) 0.0))
         (vn (if (fx> d 0) (flsqrt (flmax 0.0 (dot-f32 v-bad 0 v-bad 0 d))) 0.0)))
    (if (or (fx<= d 0) (not renorm?) (not (fx= extra-toks 0))
            (fl< a 1.0) (fl> a 3.0) (fl<= hn 1e-12) (fl<= vn 1e-12))
      (begin
        (%wbl-tel! 1 1)
        (values #f 0.0 0.0 hn hn))
      (let* ((vn2  (fl* vn vn))
             (pre  (fl/ (dot-f32 h-vec 0 v-bad 0 d) vn))
             (step (fl* a (fl/ (dot-f32 h-vec 0 v-bad 0 d) vn2))))
        (do ((i 0 (fx+ i 1))) ((fx>= i d))
          (f32vector-set! h-vec i
            (fl- (f32vector-ref h-vec i) (fl* step (f32vector-ref v-bad i)))))
        (let* ((post-raw (flsqrt (flmax 0.0 (dot-f32 h-vec 0 h-vec 0 d)))))
          (if (fl<= post-raw 1e-12)
            (begin
              (%wbl-tel! 1 1)
              (values #f pre 0.0 hn 0.0))
            (let ((sc (fl/ hn post-raw)))
              (do ((i 0 (fx+ i 1))) ((fx>= i d))
                (f32vector-set! h-vec i (fl* sc (f32vector-ref h-vec i))))
              (let ((post-p (fl/ (dot-f32 h-vec 0 v-bad 0 d) vn))
                    (post-n (flsqrt (flmax 0.0 (dot-f32 h-vec 0 h-vec 0 d)))))
                (%wbl-tel! 0 1)
                (values #t pre post-p hn post-n)))))))))

;; ── Router-Subspace Collinearity & Intent Task-Circuit UMA Compiler ──────────

(def (edvm-measure-router-subspace-collinearity (w-router : :f32vector) (rows : :fixnum) (hdim : :fixnum))
  (let* ((r     (fxmax 0 rows))
         (d     (fxmax 0 hdim))
         (norms (make-f64vector r 0.0)))
    (if (or (fx< r 2) (fx<= d 0) (fx< (f32vector-length w-router) (fx* r d)))
      (values 0.0 0.0)
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i r))
          (f64vector-set! norms i
            (flsqrt (flmax 1e-30 (dot-f32 w-router (fx* i d) w-router (fx* i d) d)))))
        (let ((sum-ac 0.0) (max-ac 0.0) (np 0))
          (do ((i 0 (fx+ i 1))) ((fx>= i r))
            (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j r))
              (let* ((dot (dot-f32 w-router (fx* i d) w-router (fx* j d) d))
                     (ac  (flabs (fl/ dot (fl* (f64vector-ref norms i) (f64vector-ref norms j))))))
                (when (fl> ac max-ac) (set! max-ac ac))
                (set! sum-ac (fl+ sum-ac ac))
                (set! np (fx+ np 1)))))
          (values (fl/ sum-ac (exact->inexact (fxmax 1 np))) max-ac))))))

;; Compile per-layer `(eid . score)` topic sediment into a strictly UMA-bounded
;; Q4 hot-circuit + Q2+EoRA cold-cache plan (`active-resident-mib <= uma-budget-mib`).
(def (edvm-compile-intent-task-circuit (layer-topic-counts : :vector)
                                       (n-experts : :fixnum)
                                       (spine-mib : :flonum)
                                       (q4-expert-mib : :flonum)
                                       (q2-expert-mib : :flonum)
                                       uma-budget-mib: (uma-mib : :flonum := 4608.0)
                                       mass-target: (m-tgt : :flonum := 0.90))
  => whitebox-task-circuit-plan
  (let* ((nl      (vector-length layer-topic-counts))
         (ne      (fxmax 1 n-experts))
         (sp      (flmax 0.0 (exact->inexact spine-mib)))
         (q4      (flmax 1e-6 (exact->inexact q4-expert-mib)))
         (q2      (flmin q4 (flmax 1e-6 (exact->inexact q2-expert-mib))))
         (ub      (flmax 0.0 (exact->inexact uma-mib)))
         (mt      (flmax 0.10 (flmin 0.99 (exact->inexact m-tgt))))
         (full-m  (fl+ sp (fl* (exact->inexact (fx* nl ne)) q4)))
         (hot-v   (make-vector nl '()))
         (cold-v  (make-vector nl '()))
         (rem-mib (flmax 0.0 (fl- ub sp)))
         (per-l-b (if (fx> nl 0) (fl/ rem-mib (exact->inexact nl)) 0.0))
         (clamped? #f)
         (tot-hot 0)
         (tot-cold 0))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let* ((raw    (vector-ref layer-topic-counts l))
             (sorted (%sort-desc-cdr
                       (if (list? raw)
                         (filter (lambda (p) (and (pair? p) (fixnum? (car p))
                                                  (fx>= (car p) 0) (fx< (car p) ne)
                                                  (> (cdr p) 0)))
                                 raw)
                         '())))
             (tot-s  (let lp ((xs sorted) (a 0.0))
                       (if (null? xs) a (lp (cdr xs) (fl+ a (exact->inexact (cdar xs)))))))
             (need-h (if (fl<= tot-s 0.0)
                       '()
                       (let lp ((xs sorted) (acc 0.0) (out '()))
                         (if (or (null? xs) (fl>= (fl/ acc tot-s) mt))
                           (reverse out)
                           (lp (cdr xs) (fl+ acc (exact->inexact (cdar xs))) (cons (caar xs) out))))))
             ;; Strictly enforce per-layer UMA ceiling: admit hot experts in Q4 first,
             ;; then spill remaining mass-target experts into Q2+EoRA cold-cached tier!
             (max-q4 (inexact->exact (floor (fl/ per-l-b q4)))))
        (let loop ((ids need-h) (q4-acc '()) (q2-acc '()) (used 0.0))
          (if (null? ids)
            (begin
              (vector-set! hot-v l (reverse q4-acc))
              (vector-set! cold-v l (reverse q2-acc))
              (set! tot-hot (fx+ tot-hot (length q4-acc)))
              (set! tot-cold (fx+ tot-cold (length q2-acc))))
            (let ((eid (car ids)))
              (cond
               ((and (fx< (length q4-acc) max-q4) (fl<= (fl+ used q4) (fl+ per-l-b 1e-6)))
                (loop (cdr ids) (cons eid q4-acc) q2-acc (fl+ used q4)))
               ((fl<= (fl+ used q2) (fl+ per-l-b 1e-6))
                (set! clamped? #t)
                (loop (cdr ids) q4-acc (cons eid q2-acc) (fl+ used q2)))
               (else
                (set! clamped? #t)
                (loop (cdr ids) q4-acc q2-acc used))))))))
    (let* ((act-mib (fl+ sp (fl+ (fl* (exact->inexact tot-hot) q4)
                                 (fl* (exact->inexact tot-cold) q2))))
           (adm?    (and (fl<= act-mib (fl+ ub 1e-4)) (fl<= sp ub)))
           (m-hot   (if (fx> nl 0) (fl/ (exact->inexact tot-hot) (exact->inexact nl)) 0.0))
           (m-cold  (if (fx> nl 0) (fl/ (exact->inexact tot-cold) (exact->inexact nl)) 0.0))
           (ratio   (if (fl> act-mib 0.0) (fl/ full-m act-mib) 1.0)))
      (%wbl-tel! 2 1)
      (when clamped? (%wbl-tel! 3 1))
      (make-whitebox-task-circuit-plan
        nl ne hot-v cold-v m-hot m-cold full-m act-mib ub ratio 0 adm?))))

;; ── Compound 105-mnat Thinking Gate, Single-Wave Planner & DFA-Bound L0 ──────

(def (edvm-evaluate-compound-thinking-gate (in-thinking? : :boolean)
                                           (quotient-enabled? : :boolean)
                                           (l0-cert-valid? : :boolean)
                                           (dfa-bound? : :boolean)
                                           (quotient-risk-mnats : :fixnum)
                                           (circuit-risk-mnats : :fixnum)
                                           risk-ceiling-mnats: (ceil-mnats : :fixnum := 105))
  (let* ((qr    (if (and in-thinking? quotient-enabled?) (fxmax 0 quotient-risk-mnats) 0))
         (lr    (if (and l0-cert-valid? dfa-bound?) 0 (fxmax 0 circuit-risk-mnats)))
         (tot   (fx+ qr lr))
         (reason
          (cond
           ((fx> ceil-mnats 105) 'ceiling-exceeds-constitution)
           ((and quotient-enabled? (not in-thinking?)) 'quotient-forbidden-outside-think)
           ((and l0-cert-valid? (not dfa-bound?)) 'l0-requires-dfa-binding)
           ((fx> tot ceil-mnats) 'conformal-risk-exceeded)
           (else 'admitted))))
    (if (eq? reason 'admitted)
      (begin (%wbl-tel! 4 1) (values #t tot reason))
      (begin (%wbl-tel! 5 1) (values #f tot reason)))))

(def (edvm-plan-single-wave-batch-leverage (batch-width : :fixnum)
                                           (serial-wave-ms : :flonum)
                                           (batched-wave-ms : :flonum))
  (let* ((bw (fxmax 1 batch-width))
         (s1 (flmax 1e-6 (exact->inexact serial-wave-ms)))
         (sb (flmax 1e-6 (exact->inexact batched-wave-ms)))
         (mult (fl* (exact->inexact bw) (fl/ s1 sb)))
         (dom? (and (fx>= bw 2) (fl< sb (fl* (exact->inexact bw) s1)))))
    (values dom? mult)))

;; Pure-Scheme verified L0 symbolic short-circuit with mandatory DFA-bound output.
;; `oracle-fn` takes `(problem-spec)` and returns `(cons ans-str proof-str)` or `#f`.
(def (edvm-try-l0-dfa-shortcircuit (motif-tag : :symbol) problem-spec oracle-fn
                                   prefix-template: (pfx : :string := "FINAL_ANSWER: "))
  (let ((res (and (procedure? oracle-fn) (oracle-fn problem-spec))))
    (if (and (pair? res) (string? (car res)) (string? (cdr res))
             (fx> (string-length (car res)) 0))
      (begin
        (%wbl-tel! 6 1)
        (make-whitebox-l0-dfa-emission
          motif-tag (car res) (cdr res) (string-append pfx (car res)) 0 #t))
      #f)))

;; ── Orthogonal Micro-Adapter (`:clan/poo` Gram-Schmidt) Composition ──────────

(def (edvm-compose-orthogonal-micro-adapters! (a-base : :f32vector) (a-new : :f32vector)
                                              (base-model-bytes : :integer)
                                              (adapter-total-bytes : :integer)
                                              base-duplicated?: (base-dup? : :boolean := #f))
  (let ((n (fxmin (f32vector-length a-base) (f32vector-length a-new))))
    (if (or (fx<= n 0) (<= base-model-bytes 0) base-dup?
            (> (* adapter-total-bytes 100) base-model-bytes))
      (values #f 1.0 1.0 0.0)
      (let* ((n1-sq (dot-f32 a-base 0 a-base 0 n))
             (n2-sq (dot-f32 a-new 0 a-new 0 n)))
        (if (or (fl<= n1-sq 1e-24) (fl<= n2-sq 1e-24))
          (values #f 0.0 0.0 0.0)
          (let* ((dot12   (dot-f32 a-base 0 a-new 0 n))
                 (raw-cos (flabs (fl/ dot12 (fl* (flsqrt n1-sq) (flsqrt n2-sq)))))
                 (proj    (fl/ dot12 n1-sq)))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (f32vector-set! a-new i
                (fl- (f32vector-ref a-new i) (fl* proj (f32vector-ref a-base i)))))
            (let* ((n2o-sq  (dot-f32 a-new 0 a-new 0 n))
                   (ret-r   (flsqrt (fl/ (flmax 0.0 n2o-sq) n2-sq)))
                   (ort-cos (if (fl<= n2o-sq 1e-24) 0.0
                              (flabs (fl/ (dot-f32 a-base 0 a-new 0 n)
                                          (fl* (flsqrt n1-sq) (flsqrt n2o-sq)))))))
              (%wbl-tel! 7 1)
              (values (fl< ort-cos 1e-4) raw-cos ort-cos ret-r))))))))

;; ── Unified `:clan/poo` White-Box DynamicConfig Synthesis & Recertification ──

(def (edvm-synthesize-whitebox-dynamic-config (circuit : whitebox-task-circuit-plan)
                                              repulsion-alpha: (alpha : :flonum := 1.5)
                                              mcone-batch-width: (bw : :fixnum := 8)
                                              adapter-bytes: (ab : :integer := 0))
  (let* ((a-clamped (flmax 1.0 (flmin 3.0 (exact->inexact alpha))))
         (bw-safe   (fxmax 1 (fxmin 32 bw)))
         (h0 #xcbf29ce484222325)
         (h1 (%fnv64-step h0 (whitebox-task-circuit-plan-n-layers circuit)))
         (h2 (%fnv64-step h1 (whitebox-task-circuit-plan-n-experts circuit)))
         (h3 (%fnv64-step h2 (inexact->exact (round (fl* (whitebox-task-circuit-plan-active-resident-mib circuit) 100.0)))))
         (h4 (%fnv64-step h3 (inexact->exact (round (fl* a-clamped 1000.0)))))
         (h5 (%fnv64-step h4 bw-safe))
         (dig (%fnv64-step h5 ab)))
    (.mix (.o repulsion-alpha:         a-clamped
              repulsion-renormalize?:  #t
              uma-circuit-budget-mib:  (inexact->exact (round (whitebox-task-circuit-plan-uma-budget-mib circuit)))
              mcone-batch-width:       bw-safe
              l0-dfa-bound-only?:      #t
              whitebox-circuit-plan:   circuit
              whitebox-config-digest:  dig)
          WhiteBoxLeverageCompilerProto.)))

(def (edvm-recertify-whitebox-dynamic-config! old-cfg new-cfg)
  (let* ((od (.@ old-cfg whitebox-config-digest))
         (nd (.@ new-cfg whitebox-config-digest))
         (cp (.@ new-cfg whitebox-circuit-plan))
         (a  (.@ new-cfg repulsion-alpha))
         (rn (.@ new-cfg repulsion-renormalize?))
         (l0 (.@ new-cfg l0-dfa-bound-only?))
         (rc (.@ new-cfg quotient-risk-ceiling-mnats))
         (ok? (and (whitebox-task-circuit-plan? cp)
                   (whitebox-task-circuit-plan-admissible? cp)
                   (fl>= a 1.0) (fl<= a 3.0) rn l0 (fx<= rc 105))))
    (values ok?
            (not (= od nd))
            (if ok? '(whitebox-circuit-plan repulsion-alpha mcone-batch-width) '()))))
