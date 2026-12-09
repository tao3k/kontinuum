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
        (only-in :clan/poo/object .def .@)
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

;; RT-21: Fail-closed operator structural, finiteness, and Householder contraction validator.
(def (delc-affine-operator-valid? op) => :boolean
  (and (delc-affine-operator? op)
       (let ((dk  (delc-affine-operator-dk op))
             (dv  (delc-affine-operator-dv op))
             (tl  (delc-affine-operator-token-len op))
             (m   (delc-affine-operator-m-f64 op))
             (ds  (delc-affine-operator-ds-f64 op))
             (rho (delc-affine-operator-max-spectral-rho op)))
         (and (fx> dk 0) (fx> dv 0) (fx>= tl 0)
              (fx= (f64vector-length m) (fx* dk dk))
              (fx= (f64vector-length ds) (fx* dv dk))
              (%f64vec-finite? m) (%f64vec-finite? ds)
              (%finite-fl? rho) (fl>= rho 0.0) (fl<= rho 1.000001)))))

(def (delc-affine-identity (block-id : :string) (dk : :fixnum) (dv : :fixnum))
  (if (or (fx<= dk 0) (fx<= dv 0))
    #f
    (let ((m  (make-f64vector (fx* dk dk) 0.0))
          (ds (make-f64vector (fx* dv dk) 0.0)))
      (let lp ((i 0))
        (when (fx< i dk)
          (f64vector-set! m (fx+ (fx* i dk) i) 1.0)
          (lp (fx+ i 1))))
      (make-delc-affine-operator block-id dk dv 0 m ds 1.0))))

;; Convert one verified GDN step into its exact right-affine operator `(A_t, B_t)`.
;; Returns `#f` fail-closed if Householder contraction stability is violated!
(def (delc-gdn-step->operator (block-id : :string) (st : delc-gdn-step))
  (if (not (delc-gdn-step-stable? st))
    #f
    (let* ((a  (delc-gdn-step-alpha st))
           (b  (delc-gdn-step-beta st))
           (k  (delc-gdn-step-k-vec st))
           (v  (delc-gdn-step-v-vec st))
           (dk (f64vector-length k))
           (dv (f64vector-length v))
           (m  (make-f64vector (fx* dk dk) 0.0))
           (ds (make-f64vector (fx* dv dk) 0.0)))
      ;; A_t[i,j] = alpha * (delta_ij - beta * k[i] * k[j])
      (let ilp ((i 0))
        (when (fx< i dk)
          (let ((ki (f64vector-ref k i))
                (ro (fx* i dk)))
            (let jlp ((j 0))
              (when (fx< j dk)
                (let* ((kj (f64vector-ref k j))
                       (diag (if (fx= i j) 1.0 0.0))
                       (val  (fl* a (fl- diag (fl* b (fl* ki kj))))))
                  (f64vector-set! m (fx+ ro j) val)
                  (jlp (fx+ j 1))))))
          (ilp (fx+ i 1))))
      ;; B_t[r,j] = beta * v[r] * k[j]
      (let rlp ((r 0))
        (when (fx< r dv)
          (let ((vr (f64vector-ref v r))
                (ro (fx* r dk)))
            (let jlp ((j 0))
              (when (fx< j dk)
                (f64vector-set! ds (fx+ ro j) (fl* b (fl* vr (f64vector-ref k j))))
                (jlp (fx+ j 1)))))
          (rlp (fx+ r 1))))
      (make-delc-affine-operator block-id dk dv 1 m ds a))))

;; Exact matrix multiply: `C[rows, cols] = A[rows, inner] * B[inner, cols]`.
(def (%matmul-f64 (a : :f64vector) (b : :f64vector)
                  (rows : :fixnum) (inner : :fixnum) (cols : :fixnum))
  (let ((out (make-f64vector (fx* rows cols) 0.0)))
    (let ilp ((i 0))
      (when (fx< i rows)
        (let ((ao (fx* i inner))
              (co (fx* i cols)))
          (let jlp ((j 0))
            (when (fx< j cols)
              (let klp ((p 0) (acc 0.0))
                (if (fx>= p inner)
                  (begin
                    (f64vector-set! out (fx+ co j) acc)
                    (jlp (fx+ j 1)))
                  (klp (fx+ p 1)
                       (fl+ acc (fl* (f64vector-ref a (fx+ ao p))
                                     (f64vector-ref b (fx+ (fx* p cols) j))))))))))
        (ilp (fx+ i 1))))
    out))

;; Associative semigroup composition: `(M1, dS1) o (M2, dS2) = (M1 * M2, dS1 * M2 + dS2)`.
;; RT-21: Fail-closed on invalid/non-finite/non-contractive operators or dimension mismatch!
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
        (let* ((m12  (%matmul-f64 (delc-affine-operator-m-f64 op1)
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
              (string-append (delc-affine-operator-block-id op1) "+" (delc-affine-operator-block-id op2))
              dk1 dv1
              (fx+ (delc-affine-operator-token-len op1) (delc-affine-operator-token-len op2))
              m12 ds1m
              (fl* (delc-affine-operator-max-spectral-rho op1)
                   (delc-affine-operator-max-spectral-rho op2)))))))))

;; Offline-collapse a sequence of GDN steps into a single O(1)-size `(M_C, \Delta S_C)`.
;; Returns `#f` fail-closed if ANY step fails Householder stability!
(def (delc-affine-fold-block (block-id : :string) (dk : :fixnum) (dv : :fixnum) (steps : :list))
  (let ((init (delc-affine-identity block-id dk dv)))
    (if (not init)
      #f
      (let lp ((xs steps) (acc init))
        (if (null? xs)
          (make-delc-affine-operator
            block-id dk dv
            (delc-affine-operator-token-len acc)
            (delc-affine-operator-m-f64 acc)
            (delc-affine-operator-ds-f64 acc)
            (delc-affine-operator-max-spectral-rho acc))
          (let ((op (delc-gdn-step->operator block-id (car xs))))
            (if (not op)
              #f
              (let ((nxt (delc-affine-compose acc op)))
                (if (not nxt) #f (lp (cdr xs) nxt))))))))))

;; Apply right-affine operator: `S_out = S_in * M_C + \Delta S_C`.
;; RT-21: Fail-closed on invalid operator, mismatched state length, or non-finite state!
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
(def (delc-gdn-step-apply-direct (state-f64 : :f64vector) (dk : :fixnum) (dv : :fixnum) (steps : :list))
  (let ((cur (f64vector-copy state-f64)))
    (let lp ((xs steps) (s cur))
      (if (null? xs)
        s
        (let* ((st (car xs))
               (a  (delc-gdn-step-alpha st))
               (b  (delc-gdn-step-beta st))
               (k  (delc-gdn-step-k-vec st))
               (v  (delc-gdn-step-v-vec st))
               (nxt (make-f64vector (fx* dv dk) 0.0)))
          (let rlp ((r 0))
            (when (fx< r dv)
              (let* ((ro (fx* r dk))
                     (vr (f64vector-ref v r))
                     (sk (let dlp ((j 0) (acc 0.0))
                           (if (fx>= j dk)
                             acc
                             (dlp (fx+ j 1)
                                  (fl+ acc (fl* (f64vector-ref s (fx+ ro j))
                                                (f64vector-ref k j))))))))
                (let jlp ((j 0))
                  (when (fx< j dk)
                    (let* ((kj  (f64vector-ref k j))
                           (sij (f64vector-ref s (fx+ ro j)))
                           (val (fl+ (fl* a (fl- sij (fl* b (fl* sk kj))))
                                     (fl* b (fl* vr kj)))))
                      (f64vector-set! nxt (fx+ ro j) val)
                      (jlp (fx+ j 1))))))
              (rlp (fx+ r 1))))
          (lp (cdr xs) nxt))))))

(def (delc-affine-max-abs-diff (a : :f64vector) (b : :f64vector)) => :flonum
  (let ((n (fxmin (f64vector-length a) (f64vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f64vector-ref a i) (f64vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

;; ============================================================================
;; AST Def-Use Micro-Bridge Planner (`< 8%` Budget Gate, `REQ-DELC-2`, `RT-21`)
;; ============================================================================
;; `blocks`: list of `(block-id . token-len)` pairs.
;; `def-use-edges`: list of `(src-block dst-block sym-name anchor-tokens)`.
;; RT-21: Deduplicates strictly on the full `(src dst sym)` edge triple (NEVER
;; under-counting shared symbols across distinct consumer blocks!) and fails
;; closed if any edge references an unknown block or negative block length.
(def (delc-plan-ast-defuse-bridge (blocks : :list) (def-use-edges : :list))
  (let ((valid-blks (make-hash-table))
        (tot-toks   0)
        (invalid?   #f)
        (seen       (make-hash-table))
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
        (if (not (and (list? e) (fx>= (length e) 4)))
          (set! invalid? #t)
          (let ((src (list-ref e 0))
                (dst (list-ref e 1))
                (sym (list-ref e 2))
                (at  (list-ref e 3)))
            (if (or (not (hash-get valid-blks src))
                    (not (hash-get valid-blks dst))
                    (not (fixnum? at))
                    (fx< at 0))
              (set! invalid? #t)
              (let ((ekey (list src dst sym))
                    (eff-at (fxmax 1 at)))
                (when (and (not (equal? src dst)) (not (hash-get seen ekey)))
                  (hash-put! seen ekey #t)
                  (set! br-toks (fx+ br-toks eff-at))
                  (set! anchors (cons sym anchors))))))))
      def-use-edges)
    (let* ((bps (if (fx> tot-toks 0)
                  (quotient (* br-toks 10000) tot-toks)
                  10000))
           (ok? (and (not invalid?) (fx> tot-toks 0) (fx< bps +delc-ast-bridge-max-bps+))))
      (make-delc-bridge-plan
        ok?
        (if ok? 'ast-micro-bridge 'full-recompute-fallback)
        tot-toks br-toks bps (reverse anchors)))))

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

(.defgeneric compose-affine-blocks (engine op1 op2))
(.defgeneric plan-ast-defuse-bridge (engine blocks def-use-edges))
(.defgeneric plan-defuse-cone-refresh (engine total-nodes invalidated-nodes))
(.defgeneric assign-equidistant-rope-layout (engine spine-len scope-len par-blocks frontier-len))

(.def (DelcRightAffineEngine. self)
  feature-name:        'delc-heterogeneous-right-affine-algebra
  implementation-name: 'gdn-right-affine-semigroup-ast-micro-bridge-equidistant-rope
  bridge-max-bps:      +delc-ast-bridge-max-bps+)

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
