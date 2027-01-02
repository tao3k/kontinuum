;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Pillar 2: Heterogeneous State Unified Algebra
;;; (`runtime/emmu-kv/delc-right-affine-algebra.ss`, `REQ-DELC-2`):
;;;
;;;   1. Gated DeltaNet Right-Affine Associative Operator `(M_C, \Delta S_C)`:
;;;        Single step: `S_t = alpha_t * S_{t-1} * (I - beta_t k_t k_t^T) + beta_t v_t k_t^T`
;;;                          = `S_{t-1} * A_t + B_t`
;;;        Semigroup composition (independent of block length L!):
;;;          `(M_1, dS_1) o (M_2, dS_2) = (M_1 * M_2, dS_1 * M_2 + dS_2)`
;;;        Enforces exact Householder contraction stability (`0 < alpha <= 1`,
;;;        `0 <= beta * ||k||_2^2 <= 2`) fail-closed to prevent spectral blowup.
;;;   2. AST Def-Use Micro-Bridge Planner (`< 8%` Budget Gate):
;;;        Schedules cross-block bridge attention strictly on AST Def-Use boundary
;;;        symbols instead of blind 2K boundary windows; fails closed to
;;;        `'full-recompute-fallback` whenever `100 * N_bridge >= 8 * N_total`.
;;;   3. Segmented Equidistant Virtual RoPE Layout Allocator:
;;;        Assigns identical virtual RoPE start offset to commutative `PAR` sibling
;;;        blocks (zero artificial recency bias!) while strictly advancing causal strata.
;;;
;;; 100% pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, idiomatic POO + CLOS-MOP.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype))

(export
  +delc-ast-bridge-max-bps+
  (struct-out delc-gdn-step)
  (struct-out delc-affine-operator)
  (struct-out delc-bridge-plan)
  (struct-out delc-defuse-cone-plan)
  (struct-out delc-rope-span)
  delc-gdn-step-stable?
  delc-affine-operator-valid?
  delc-bridge-plan-valid?
  delc-rope-layout-valid?
  delc-right-affine-engine-sealed?
  delc-gdn-step->operator
  delc-affine-identity
  delc-affine-compose
  delc-affine-fold-block
  delc-affine-apply
  delc-gdn-step-apply-direct
  delc-affine-max-abs-diff
  delc-plan-ast-defuse-bridge
  delc-plan-defuse-cone-refresh
  delc-record-defuse-cone-refresh!
  delc-defuse-cone-refresh-stats
  delc-reset-defuse-cone-refresh-stats!
  delc-assign-equidistant-rope-layout
  compose-affine-blocks
  plan-ast-defuse-bridge
  plan-defuse-cone-refresh
  assign-equidistant-rope-layout
  DelcRightAffineEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(def +delc-ast-bridge-max-bps+ 800) ;; strictly < 8.00% (`REQ-DELC-2`)

(defstruct delc-gdn-step
  ((alpha : :flonum)
   (beta  : :flonum)
   (k-vec : :f64vector) ;; length dk
   (v-vec : :f64vector)) ;; length dv
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-gdn-step)

(defstruct delc-affine-operator
  ((block-id         : :string)
   (dk               : :fixnum)
   (dv               : :fixnum)
   (token-len        : :fixnum)
   (m-f64            : :f64vector) ;; dk * dk row-major
   (ds-f64           : :f64vector) ;; dv * dk row-major
   (max-spectral-rho : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-affine-operator)

(defstruct delc-bridge-plan
  ((admitted?       : :boolean)
   (mode            : :symbol)   ;; 'ast-micro-bridge | 'full-recompute-fallback
   (total-tokens    : :fixnum)
   (bridge-tokens   : :fixnum)
   (bridge-bps      : :fixnum)
   (anchor-symbols  : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-bridge-plan)

(defstruct delc-defuse-cone-plan
  ((action            : :symbol) ;; 'invalid-input | 'zero-refresh | 'selective-refresh | 'full-rebase
   (total-nodes       : :fixnum)
   (invalidated-nodes : :fixnum)
   (preserved-nodes   : :fixnum)
   (refresh-bps       : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-defuse-cone-plan)

(defstruct delc-rope-span
  ((block-id      : :string)
   (stratum       : :symbol)  ;; 'spine | 'scope | 'par-sibling | 'frontier
   (virtual-start : :fixnum)
   (token-len     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-rope-span)

(def (%finite-fl? (x : :flonum)) => :boolean
  (and (not (flnan? x)) (not (flinfinite? x))))

(def (%f64vec-finite? (v : :f64vector)) => :boolean
  (let ((n (f64vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((not (%finite-fl? (f64vector-ref v i))) #f)
            (else (lp (fx+ i 1)))))))

(def (%vec-norm-sq (v : :f64vector)) => :flonum
  (let ((n (f64vector-length v)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        acc
        (let ((x (f64vector-ref v i)))
          (lp (fx+ i 1) (fl+ acc (fl* x x))))))))

;; Exact Householder contraction stability check:
;;   `0 < alpha <= 1` AND `0 <= beta` AND `beta * ||k||_2^2 <= 2.0 + 1e-9`
;; guarantees spectral radius `rho(alpha * (I - beta k k^T)) <= alpha <= 1.0`.
(def (delc-gdn-step-stable? (st : delc-gdn-step)) => :boolean
  (let ((a (delc-gdn-step-alpha st))
        (b (delc-gdn-step-beta st))
        (k (delc-gdn-step-k-vec st))
        (v (delc-gdn-step-v-vec st)))
    (and (%finite-fl? a) (%finite-fl? b)
         (fx> (f64vector-length k) 0)
         (fx> (f64vector-length v) 0)
         (%f64vec-finite? k) (%f64vec-finite? v)
         (fl> a 0.0) (fl<= a 1.0)
         (fl>= b 0.0)
         (fl<= (fl* b (%vec-norm-sq k)) 2.000000001))))

;; Fail-closed operator structural, finiteness, and Householder contraction validator.
(def (delc-affine-operator-valid? op) => :boolean
  (and (delc-affine-operator? op)
       (let ((bid (delc-affine-operator-block-id op))
             (dk  (delc-affine-operator-dk op))
             (dv  (delc-affine-operator-dv op))
             (tl  (delc-affine-operator-token-len op))
             (m   (delc-affine-operator-m-f64 op))
             (ds  (delc-affine-operator-ds-f64 op))
             (rho (delc-affine-operator-max-spectral-rho op)))
         (and (string? bid) (fx> (string-length bid) 0)
              (fx> dk 0) (fx> dv 0) (fx>= tl 0)
              (fx= (f64vector-length m) (fx* dk dk))
              (fx= (f64vector-length ds) (fx* dv dk))
              (%f64vec-finite? m) (%f64vec-finite? ds)
              (%finite-fl? rho) (fl>= rho 0.0) (fl<= rho 1.000001)))))

(def (delc-affine-identity (block-id : :string) (dk : :fixnum) (dv : :fixnum))
  (if (or (fx= (string-length block-id) 0) (fx<= dk 0) (fx<= dv 0))
    #f
    (let ((m  (make-f64vector (fx* dk dk) 0.0))
          (ds (make-f64vector (fx* dv dk) 0.0))
          (stride (fx+ dk 1)))
      (let lp ((i 0) (diag-idx 0))
        (when (fx< i dk)
          (f64vector-set! m diag-idx 1.0)
          (lp (fx+ i 1) (fx+ diag-idx stride))))
      (make-delc-affine-operator block-id dk dv 0 m ds 1.0))))

;; Convert one verified GDN step into its exact right-affine operator `(A_t, B_t)`.
;; Returns `#f` fail-closed if Householder contraction stability is violated!
(def (delc-gdn-step->operator (block-id : :string) (st : delc-gdn-step))
  (if (or (fx= (string-length block-id) 0) (not (delc-gdn-step-stable? st)))
    #f
    (let* ((a  (delc-gdn-step-alpha st))
           (b  (delc-gdn-step-beta st))
           (ab (fl* a b))
           (k  (delc-gdn-step-k-vec st))
           (v  (delc-gdn-step-v-vec st))
           (dk (f64vector-length k))
           (dv (f64vector-length v))
           (m  (make-f64vector (fx* dk dk) 0.0))
           (ds (make-f64vector (fx* dv dk) 0.0)))
      ;; A_t[i,j] = alpha * delta_ij - (alpha * beta * k[i]) * k[j]
      (let ilp ((i 0) (ro 0))
        (when (fx< i dk)
          (let ((ab-ki (fl* ab (f64vector-ref k i))))
            (let jlp ((j 0))
              (when (fx< j dk)
                (let* ((kj   (f64vector-ref k j))
                       (base (if (fx= i j) a 0.0))
                       (val  (fl- base (fl* ab-ki kj))))
                  (f64vector-set! m (fx+ ro j) val)
                  (jlp (fx+ j 1))))))
          (ilp (fx+ i 1) (fx+ ro dk))))
      ;; B_t[r,j] = (beta * v[r]) * k[j]
      (let rlp ((r 0) (ro 0))
        (when (fx< r dv)
          (let ((b-vr (fl* b (f64vector-ref v r))))
            (let jlp ((j 0))
              (when (fx< j dk)
                (f64vector-set! ds (fx+ ro j) (fl* b-vr (f64vector-ref k j)))
                (jlp (fx+ j 1)))))
          (rlp (fx+ r 1) (fx+ ro dk))))
      (make-delc-affine-operator block-id dk dv 1 m ds a))))

;; Cache-friendly `(i, p, j)` row-major matrix multiply:
;; `C[rows, cols] = A[rows, inner] * B[inner, cols]` with zero-skip fast path.
(def (%matmul-f64 (a : :f64vector) (b : :f64vector)
                  (rows : :fixnum) (inner : :fixnum) (cols : :fixnum))
  (let ((out (make-f64vector (fx* rows cols) 0.0)))
    (let ilp ((i 0) (ao 0) (co 0))
      (when (fx< i rows)
        (let plp ((p 0) (bo 0))
          (when (fx< p inner)
            (let ((aip (f64vector-ref a (fx+ ao p))))
              (unless (fl= aip 0.0)
                (let jlp ((j 0))
                  (when (fx< j cols)
                    (let ((idx (fx+ co j)))
                      (f64vector-set! out idx
                        (fl+ (f64vector-ref out idx)
                             (fl* aip (f64vector-ref b (fx+ bo j)))))
                      (jlp (fx+ j 1)))))))
            (plp (fx+ p 1) (fx+ bo cols))))
        (ilp (fx+ i 1) (fx+ ao inner) (fx+ co cols))))
    out))

(def (%affine-compose-raw (bid : :string) (op1 : delc-affine-operator) (op2 : delc-affine-operator))
  (let* ((dk1  (delc-affine-operator-dk op1))
         (dv1  (delc-affine-operator-dv op1))
         (m12  (%matmul-f64 (delc-affine-operator-m-f64 op1)
                            (delc-affine-operator-m-f64 op2)
                            dk1 dk1 dk1))
         (ds1m (%matmul-f64 (delc-affine-operator-ds-f64 op1)
                            (delc-affine-operator-m-f64 op2)
                            dv1 dk1 dk1))
         (ds2  (delc-affine-operator-ds-f64 op2))
         (n    (fx* dv1 dk1)))
    (let lp ((i 0))
      (when (fx< i n)
        (f64vector-set! ds1m i (fl+ (f64vector-ref ds1m i) (f64vector-ref ds2 i)))
        (lp (fx+ i 1))))
    (if (or (not (%f64vec-finite? m12)) (not (%f64vec-finite? ds1m)))
      #f
      (make-delc-affine-operator
        bid dk1 dv1
        (fx+ (delc-affine-operator-token-len op1) (delc-affine-operator-token-len op2))
        m12 ds1m
        (fl* (delc-affine-operator-max-spectral-rho op1)
             (delc-affine-operator-max-spectral-rho op2))))))

;; Associative semigroup composition: `(M1, dS1) o (M2, dS2) = (M1 * M2, dS1 * M2 + dS2)`.
;; Fail-closed on invalid/non-finite/non-contractive operators or dimension mismatch!
(def (delc-affine-compose (op1 : delc-affine-operator) (op2 : delc-affine-operator))
  (if (or (not (delc-affine-operator-valid? op1))
          (not (delc-affine-operator-valid? op2)))
    #f
    (let ((dk1 (delc-affine-operator-dk op1))
          (dv1 (delc-affine-operator-dv op1))
          (dk2 (delc-affine-operator-dk op2))
          (dv2 (delc-affine-operator-dv op2)))
      (if (or (not (fx= dk1 dk2)) (not (fx= dv1 dv2)))
        #f
        (%affine-compose-raw
          (string-append (delc-affine-operator-block-id op1) "+" (delc-affine-operator-block-id op2))
          op1 op2)))))

;; Offline-collapse a sequence of GDN steps into a single O(1)-size `(M_C, \Delta S_C)`.
;; Zero intermediate `string-append` churn; fails closed if ANY step violates
;; Householder contraction stability or `(dk, dv)` dimensions!
(def (delc-affine-fold-block (block-id : :string) (dk : :fixnum) (dv : :fixnum) (steps : :list))
  (let ((init (delc-affine-identity block-id dk dv)))
    (if (not init)
      #f
      (let lp ((xs steps) (acc init))
        (if (null? xs)
          acc
          (let ((st (car xs)))
            (if (not (delc-gdn-step? st))
              #f
              (let ((op (delc-gdn-step->operator block-id st)))
                (if (or (not op)
                        (not (fx= (delc-affine-operator-dk op) dk))
                        (not (fx= (delc-affine-operator-dv op) dv)))
                  #f
                  (let ((nxt (%affine-compose-raw block-id acc op)))
                    (if (not nxt) #f (lp (cdr xs) nxt))))))))))))

;; Apply right-affine operator: `S_out = S_in * M_C + \Delta S_C`.
;; Fail-closed on invalid operator, mismatched state length, or non-finite state!
(def (delc-affine-apply (state-f64 : :f64vector) (op : delc-affine-operator))
  (if (not (delc-affine-operator-valid? op))
    #f
    (let* ((dk  (delc-affine-operator-dk op))
           (dv  (delc-affine-operator-dv op))
           (n   (fx* dv dk)))
      (if (or (not (fx= (f64vector-length state-f64) n))
              (not (%f64vec-finite? state-f64)))
        #f
        (let ((sm (%matmul-f64 state-f64 (delc-affine-operator-m-f64 op) dv dk dk))
              (ds (delc-affine-operator-ds-f64 op)))
          (let lp ((i 0))
            (when (fx< i n)
              (f64vector-set! sm i (fl+ (f64vector-ref sm i) (f64vector-ref ds i)))
              (lp (fx+ i 1))))
          (if (%f64vec-finite? sm) sm #f))))))

;; Reference sequential recurrence for exactness oracle testing:
;; `S_t = alpha_t * (S_{t-1} - beta_t * (S_{t-1} k_t) k_t^T) + beta_t * v_t k_t^T`.
;; Hardened fail-closed on invalid dims/state/step stability; uses ping-pong scratch
;; buffers (`O(1)` allocations across arbitrary step sequence length).
(def (delc-gdn-step-apply-direct (state-f64 : :f64vector) (dk : :fixnum) (dv : :fixnum) (steps : :list))
  (let ((n (fx* dv dk)))
    (if (or (fx<= dk 0) (fx<= dv 0)
            (not (fx= (f64vector-length state-f64) n))
            (not (%f64vec-finite? state-f64)))
      #f
      (let ((cur (f64vector-copy state-f64)))
        (if (null? steps)
          cur
          (let ((buf (make-f64vector n 0.0)))
            (let lp ((xs steps) (s cur) (nxt buf))
              (if (null? xs)
                (if (%f64vec-finite? s) s #f)
                (let ((st (car xs)))
                  (if (or (not (delc-gdn-step? st))
                          (not (delc-gdn-step-stable? st))
                          (not (fx= (f64vector-length (delc-gdn-step-k-vec st)) dk))
                          (not (fx= (f64vector-length (delc-gdn-step-v-vec st)) dv)))
                    #f
                    (let ((a (delc-gdn-step-alpha st))
                          (b (delc-gdn-step-beta st))
                          (k (delc-gdn-step-k-vec st))
                          (v (delc-gdn-step-v-vec st)))
                      (let rlp ((r 0) (ro 0))
                        (when (fx< r dv)
                          (let* ((vr (f64vector-ref v r))
                                 (sk (let dlp ((j 0) (acc 0.0))
                                       (if (fx>= j dk)
                                         acc
                                         (dlp (fx+ j 1)
                                              (fl+ acc (fl* (f64vector-ref s (fx+ ro j))
                                                            (f64vector-ref k j)))))))
                                 (c-k (fl* b (fl- vr (fl* a sk)))))
                            (let jlp ((j 0))
                              (when (fx< j dk)
                                (let* ((idx (fx+ ro j))
                                       (val (fl+ (fl* a (f64vector-ref s idx))
                                                 (fl* c-k (f64vector-ref k j)))))
                                  (f64vector-set! nxt idx val)
                                  (jlp (fx+ j 1))))))
                          (rlp (fx+ r 1) (fx+ ro dk))))
                      (lp (cdr xs) nxt s))))))))))))

(def (delc-affine-max-abs-diff (a : :f64vector) (b : :f64vector)) => :flonum
  (let ((n (fxmin (f64vector-length a) (f64vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f64vector-ref a i) (f64vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

;; ============================================================================
;; AST Def-Use Micro-Bridge Planner (`< 8%` Budget Gate, `REQ-DELC-2`)
;; ============================================================================
;; `blocks`: list of `(block-id . token-len)` pairs.
;; `def-use-edges`: list of `(src-block dst-block sym-name anchor-tokens)`.
;; Deduplicates strictly on the full `(src dst sym)` edge triple (NEVER
;; under-counting shared symbols across distinct consumer blocks!) and fails
;; closed if any edge references an unknown block or negative block length.
(def (delc-plan-ast-defuse-bridge (blocks : :list) (def-use-edges : :list))
  (let ((valid-blks (make-hash-table size: (fxmax 8 (length blocks))))
        (tot-toks   0)
        (invalid?   #f)
        (seen       (make-hash-table size: (fxmax 8 (length def-use-edges))))
        (br-toks    0)
        (anchors    '()))
    (for-each
      (lambda (b)
        (if (and (pair? b) (fixnum? (cdr b)) (fx>= (cdr b) 0))
          (begin
            (hash-put! valid-blks (car b) #t)
            (set! tot-toks (fx+ tot-toks (cdr b))))
          (set! invalid? #t)))
      blocks)
    (for-each
      (lambda (e)
        (if (not (and (pair? e)
                      (pair? (cdr e))
                      (pair? (cddr e))
                      (pair? (cdddr e))))
          (set! invalid? #t)
          (let* ((src (car e))
                 (r1  (cdr e))
                 (dst (car r1))
                 (r2  (cdr r1))
                 (sym (car r2))
                 (at  (cadr r2)))
            (if (or (not (hash-get valid-blks src))
                    (not (hash-get valid-blks dst))
                    (not (fixnum? at))
                    (fx< at 0))
              (set! invalid? #t)
              (when (not (equal? src dst))
                (let ((ekey (list src dst sym))
                      (eff-at (fxmax 1 at)))
                  (unless (hash-get seen ekey)
                    (hash-put! seen ekey #t)
                    (set! br-toks (fx+ br-toks eff-at))
                    (set! anchors (cons sym anchors)))))))))
      def-use-edges)
    (let* ((bps (if (fx> tot-toks 0)
                  (quotient (* br-toks 10000) tot-toks)
                  10000))
           (ok? (and (not invalid?) (fx> tot-toks 0) (fx< bps +delc-ast-bridge-max-bps+))))
      (make-delc-bridge-plan
        ok?
        (if ok? 'ast-micro-bridge 'full-recompute-fallback)
        tot-toks br-toks bps (reverse anchors)))))

(def (delc-bridge-plan-valid? plan) => :boolean
  (and (delc-bridge-plan? plan)
       (let ((admitted (delc-bridge-plan-admitted? plan))
             (mode     (delc-bridge-plan-mode plan))
             (tot      (delc-bridge-plan-total-tokens plan))
             (br       (delc-bridge-plan-bridge-tokens plan))
             (bps      (delc-bridge-plan-bridge-bps plan)))
         (and (fx>= tot 0) (fx>= br 0) (fx>= bps 0)
              (if admitted
                (and (eq? mode 'ast-micro-bridge)
                     (fx> tot 0)
                     (fx< bps +delc-ast-bridge-max-bps+))
                (eq? mode 'full-recompute-fallback))))))

;; Exact integer Def-Use cone refresh gate strictly below `+delc-ast-bridge-max-bps+` (800 bps = 8%).
(def (delc-plan-defuse-cone-refresh (total-nodes : :fixnum) (invalidated-nodes : :fixnum))
  => delc-defuse-cone-plan
  (cond
    ((or (fx<= total-nodes 0) (fx< invalidated-nodes 0) (fx> invalidated-nodes total-nodes))
     (make-delc-defuse-cone-plan 'invalid-input total-nodes invalidated-nodes 0 0))
    ((fx= invalidated-nodes 0)
     (make-delc-defuse-cone-plan 'zero-refresh total-nodes 0 total-nodes 0))
    ((< (* invalidated-nodes 10000) (* total-nodes +delc-ast-bridge-max-bps+))
     (let ((bps (fxquotient (* invalidated-nodes 10000) total-nodes)))
       (make-delc-defuse-cone-plan 'selective-refresh
                                   total-nodes
                                   invalidated-nodes
                                   (fx- total-nodes invalidated-nodes)
                                   bps)))
    (else
     (let ((bps (fxquotient (* invalidated-nodes 10000) total-nodes)))
       (make-delc-defuse-cone-plan 'full-rebase total-nodes invalidated-nodes 0 bps)))))

(def %delc-du-zero-hits      (make-atomic-fxbox 0))
(def %delc-du-selective-hits (make-atomic-fxbox 0))
(def %delc-du-full-rebases   (make-atomic-fxbox 0))
(def %delc-du-preserved      (make-atomic-fxbox 0))

(def (delc-record-defuse-cone-refresh! (total-nodes : :fixnum) (invalidated-nodes : :fixnum))
  => delc-defuse-cone-plan
  (let ((plan (delc-plan-defuse-cone-refresh total-nodes invalidated-nodes)))
    (using (p plan :- delc-defuse-cone-plan)
      (cond
        ((eq? p.action 'zero-refresh)
         (atomic-fxbox-fetch-add! %delc-du-zero-hits 1 (memory-order relaxed))
         (atomic-fxbox-fetch-add! %delc-du-preserved p.preserved-nodes (memory-order relaxed)))
        ((eq? p.action 'selective-refresh)
         (atomic-fxbox-fetch-add! %delc-du-selective-hits 1 (memory-order relaxed))
         (atomic-fxbox-fetch-add! %delc-du-preserved p.preserved-nodes (memory-order relaxed)))
        ((eq? p.action 'full-rebase)
         (atomic-fxbox-fetch-add! %delc-du-full-rebases 1 (memory-order relaxed)))))
    plan))

(def (delc-defuse-cone-refresh-stats)
  (hash ("zero_refresh_hits" (atomic-fxbox-ref %delc-du-zero-hits (memory-order acquire)))
        ("selective_refresh_hits" (atomic-fxbox-ref %delc-du-selective-hits (memory-order acquire)))
        ("full_rebase_escalations" (atomic-fxbox-ref %delc-du-full-rebases (memory-order acquire)))
        ("nodes_preserved" (atomic-fxbox-ref %delc-du-preserved (memory-order acquire)))
        ("ceiling_bps" +delc-ast-bridge-max-bps+)))

(def (delc-reset-defuse-cone-refresh-stats!) => :void
  (atomic-fxbox-set! %delc-du-zero-hits 0 (memory-order release))
  (atomic-fxbox-set! %delc-du-selective-hits 0 (memory-order release))
  (atomic-fxbox-set! %delc-du-full-rebases 0 (memory-order release))
  (atomic-fxbox-set! %delc-du-preserved 0 (memory-order release))
  (void))

;; ============================================================================
;; Segmented Equidistant Virtual RoPE Layout (`REQ-DELC-1`, `REQ-DELC-2`)
;; ============================================================================
;; Assigns identical virtual RoPE offset to ALL commutative `PAR` sibling blocks
;; so unordered evidence blocks have ZERO artificial recency bias!
(def (delc-assign-equidistant-rope-layout (spine-len : :fixnum)
                                          (scope-len : :fixnum)
                                          (par-blocks : :list) ;; list of `(id . len)`
                                          (frontier-len : :fixnum))
  (let* ((par-start (fx+ (fxmax 0 spine-len) (fxmax 0 scope-len)))
         (max-par   (let lp ((bs par-blocks) (mx 0))
                      (if (null? bs) mx (lp (cdr bs) (fxmax mx (fxmax 0 (cdr (car bs))))))))
         (fr-start  (fx+ par-start max-par))
         (sp-span   (make-delc-rope-span "spine" 'spine 0 (fxmax 0 spine-len)))
         (sc-span   (make-delc-rope-span "scope" 'scope (fxmax 0 spine-len) (fxmax 0 scope-len)))
         (p-spans   (map (lambda (b)
                           (make-delc-rope-span (car b) 'par-sibling par-start (fxmax 0 (cdr b))))
                         par-blocks))
         (fr-span   (make-delc-rope-span "frontier" 'frontier fr-start (fxmax 0 frontier-len))))
    (append (list sp-span sc-span) p-spans (list fr-span))))

(def (delc-rope-layout-valid? spans) => :boolean
  (if (not (and (list? spans) (fx>= (length spans) 3)))
    #f
    (let ((sp (car spans))
          (sc (cadr spans)))
      (and (delc-rope-span? sp) (delc-rope-span? sc)
           (eq? (delc-rope-span-stratum sp) 'spine)
           (eq? (delc-rope-span-stratum sc) 'scope)
           (fx= (delc-rope-span-virtual-start sp) 0)
           (fx>= (delc-rope-span-token-len sp) 0)
           (fx>= (delc-rope-span-token-len sc) 0)
           (fx= (delc-rope-span-virtual-start sc) (delc-rope-span-token-len sp))
           (let ((par-start (fx+ (delc-rope-span-token-len sp) (delc-rope-span-token-len sc))))
             (:- (let lp ((xs (cddr spans)) (max-par 0))
                   (cond
                     ((null? xs) #f)
                     ((null? (cdr xs))
                      (let ((fr (car xs)))
                        (and (delc-rope-span? fr)
                             (eq? (delc-rope-span-stratum fr) 'frontier)
                             (fx>= (delc-rope-span-token-len fr) 0)
                             (fx= (delc-rope-span-virtual-start fr) (fx+ par-start max-par)))))
                     (else
                      (let ((p (car xs)))
                        (and (delc-rope-span? p)
                             (eq? (delc-rope-span-stratum p) 'par-sibling)
                             (fx= (delc-rope-span-virtual-start p) par-start)
                             (fx>= (delc-rope-span-token-len p) 0)
                             (lp (cdr xs) (fxmax max-par (delc-rope-span-token-len p))))))))
                 :boolean))))))

(.defgeneric compose-affine-blocks (engine op1 op2))
(.defgeneric plan-ast-defuse-bridge (engine blocks def-use-edges))
(.defgeneric plan-defuse-cone-refresh (engine total-nodes invalidated-nodes))
(.defgeneric assign-equidistant-rope-layout (engine spine-len scope-len par-blocks frontier-len))

(.def (DelcRightAffineEngine. self)
  feature-name:        'delc-heterogeneous-right-affine-algebra
  implementation-name: 'gdn-right-affine-semigroup-ast-micro-bridge-equidistant-rope
  bridge-max-bps:      +delc-ast-bridge-max-bps+)

;; Eagerly materialize concrete engine prototype at load time for lock-free multicore reads.
(force-object DelcRightAffineEngine.)

(def (delc-right-affine-engine-sealed?) => :boolean
  (and (eq? (.@ DelcRightAffineEngine. feature-name) 'delc-heterogeneous-right-affine-algebra)
       (eq? (.@ DelcRightAffineEngine. implementation-name)
            'gdn-right-affine-semigroup-ast-micro-bridge-equidistant-rope)
       (fx= (.@ DelcRightAffineEngine. bridge-max-bps) +delc-ast-bridge-max-bps+)))

(without-observation
  (lambda ()
(.defmethod (compose-affine-blocks (engine (prototype DelcRightAffineEngine.)) op1 op2)
  (delc-affine-compose op1 op2))

(.defmethod (plan-ast-defuse-bridge (engine (prototype DelcRightAffineEngine.)) blocks def-use-edges)
  (delc-plan-ast-defuse-bridge blocks def-use-edges))

(.defmethod (plan-defuse-cone-refresh (engine (prototype DelcRightAffineEngine.)) total-nodes invalidated-nodes)
  (delc-plan-defuse-cone-refresh total-nodes invalidated-nodes))

(.defmethod (assign-equidistant-rope-layout (engine (prototype DelcRightAffineEngine.))
                                            spine-len scope-len par-blocks frontier-len)
  (delc-assign-equidistant-rope-layout spine-len scope-len par-blocks frontier-len))
))
