;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Conserved Multi-Dimensional Resource Lease Ledger, CAS-Guarded Tri-State
;;; Lifecycle (`active` / `hibernated` / `released`), Open CLOS-MOP Admission
;;; Policies (`contract-and` / `policy-append`), Compiled 128B `still`-Slab
;;; Telemetry & Hygienic `define-lease-domain` Compiler (`std/lease/ledger.ss`).
;;;
;;; Strictly ZERO C/FFI imports; ZERO unsafe `Any`.

(import :std/interface
        :std/iter
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate
                 call-with-completion-fifo-gate
                 with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .cc .mix .@ .call .ref .slot? object?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :tao3k/kontinuum/std/types/still-slab
                 define-still-slab-schema
                 with-seqlock-write-nothrow!
                 with-seqlock-read
                 +still-slab-default-retry-cap+)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 contract-and policy-append)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/protocols/types clos-epoch-box-for)
        (only-in :tao3k/kontinuum/std/telemetry/types make-metric-entry)
        (only-in :tao3k/kontinuum/std/telemetry/collector
                 TelemetryCollectorBase.
                 telemetry-collect telemetry-collect$clos-generic)
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  ;; Compiled 128B `still`-slab lease stat schema
  make-lease-stat-slot
  lease-stat-slot?
  lease-stat-slot-admitted
  lease-stat-slot-deferred
  lease-stat-slot-released
  lease-stat-slot-hibernated
  lease-stat-slot-rehydrated
  lease-stat-slot-epoch-bumps
  lease-stat-slot-admitted-add!
  lease-stat-slot-deferred-add!
  lease-stat-slot-released-add!
  lease-stat-slot-hibernated-add!
  lease-stat-slot-rehydrated-add!
  lease-stat-slot-epoch-bumps-add!

  ;; Open CLOS-MOP generics (+ `$clos-generic` for downstream `.defmethod` extension)
  lease-admissible?     lease-admissible?$clos-generic
  lease-diagnostics     lease-diagnostics$clos-generic
  lease-reclaim-vector  lease-reclaim-vector$clos-generic
  lease-on-release!     lease-on-release!$clos-generic

  ;; Built-in extensible POO policy prototypes
  LeasePolicyBase.
  HeadroomProtectedLeasePolicy.
  EpochFencedLeasePolicy.
  SinglePrimaryMutexLeasePolicy.

  ;; Sealed conserved ledger struct & operations
  resource-lease-ledger
  resource-lease-ledger?
  make-lease-ledger
  lease-handle-state
  lease-handle-active?
  lease-handle-hibernated?
  lease-handle-released?
  lease-ledger-dims
  lease-ledger-closed?
  lease-ledger-total-vector
  lease-ledger-free-vector
  lease-ledger-leased-vector
  lease-ledger-active-count
  lease-ledger-policy-epoch
  lease-ledger-bump-epoch!
  lease-ledger-conserved?
  lease-ledger-conserved-fast?
  lease-ledger-acquire!
  lease-ledger-release!
  lease-ledger-hibernate!
  lease-ledger-rehydrate!
  lease-ledger-close!
  lease-ledger-stats
  lease-ledger-live-handles

  ;; POO domain engine, telemetry collector & hygienic compiler macro
  BoundedLeaseLedgerBase.
  LeaseTelemetryCollector.
  make-lease-telemetry-collector
  define-lease-domain)

;; ============================================================================
;; 1. Compiled 128B Cache-Line-Isolated `still` Stat Slab (0 GC, 0 False Sharing)
;; ============================================================================

(define-still-slab-schema lease-stat-slot
  (feature: 'still-lease-stat-slot-slab)
  (implementation: 'cacheline-isolated-six-word-unboxed-lease-telemetry-slab)
  (cacheline-bytes: 128)
  (fields:
    (admitted    60)
    (deferred    60)
    (released    60)
    (hibernated  60)
    (rehydrated  60)
    (epoch-bumps 60)))

(def (make-lease-stat-slot) (make-lease-stat-slot-slab 1))
(def (lease-stat-slot? x) (lease-stat-slot-slab? x))

(defrules %define-lease-stat-field ()
  ((_ reader adder raw-ref raw-set!)
   (begin
     (def (reader (slab : lease-stat-slot-slab)) => :fixnum
       (let ((vec  (lease-stat-slot-slab-vec slab))
             (base (lease-stat-slot-slot-base (lease-stat-slot-slab-pad slab) 0)))
         (with-seqlock-read ((lease-stat-slot-slab-seqlock slab) +still-slab-default-retry-cap+ 0)
           (raw-ref vec base))))
     (def (adder (slab : lease-stat-slot-slab) (delta : :fixnum)) => :void
       (let ((vec  (lease-stat-slot-slab-vec slab))
             (base (lease-stat-slot-slot-base (lease-stat-slot-slab-pad slab) 0)))
         (with-seqlock-write-nothrow! ((lease-stat-slot-slab-seqlock slab))
           (raw-set! vec base (##fx+ (raw-ref vec base) delta))))
       (void)))))

(%define-lease-stat-field lease-stat-slot-admitted    lease-stat-slot-admitted-add!    lease-stat-slot-admitted-ref    lease-stat-slot-admitted-set!)
(%define-lease-stat-field lease-stat-slot-deferred    lease-stat-slot-deferred-add!    lease-stat-slot-deferred-ref    lease-stat-slot-deferred-set!)
(%define-lease-stat-field lease-stat-slot-released    lease-stat-slot-released-add!    lease-stat-slot-released-ref    lease-stat-slot-released-set!)
(%define-lease-stat-field lease-stat-slot-hibernated  lease-stat-slot-hibernated-add!  lease-stat-slot-hibernated-ref  lease-stat-slot-hibernated-set!)
(%define-lease-stat-field lease-stat-slot-rehydrated  lease-stat-slot-rehydrated-add!  lease-stat-slot-rehydrated-ref  lease-stat-slot-rehydrated-set!)
(%define-lease-stat-field lease-stat-slot-epoch-bumps lease-stat-slot-epoch-bumps-add! lease-stat-slot-epoch-bumps-ref lease-stat-slot-epoch-bumps-set!)

(def +lease-state-active+     0)
(def +lease-state-hibernated+ 1)
(def +lease-state-released+   2)

;; ============================================================================
;; 2. Unboxed Resource-Vector Helpers (Non-Negative Exact Conservation Math)
;; ============================================================================

(def (%s64vec-valid-nonneg? (v : :s64vector) expected-dims) => :boolean
  (let ((n (s64vector-length v)))
    (and (or (not expected-dims) (fx= n expected-dims))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((< (s64vector-ref v i) 0) #f)
                 (else (lp (fx+ i 1))))))))

(def (%try-normalize-resource-vec v expected-dims)
  (cond
    ((s64vector? v)
     (and (%s64vec-valid-nonneg? v expected-dims) (%copy-s64vector v)))
    ((list? v)
     (let ((n (length v)))
       (and (or (not expected-dims) (fx= n expected-dims))
            (let ((out (make-s64vector n 0)))
              (let lp ((xs v) (i 0))
                (cond ((null? xs) out)
                      ((not (and (exact-integer? (car xs)) (>= (car xs) 0))) #f)
                      (else (s64vector-set! out i (car xs)) (lp (cdr xs) (fx+ i 1)))))))))
    (else #f)))

(def (%normalize-resource-vec v)
  (or (%try-normalize-resource-vec v #f)
      (error "Std.Lease expected non-negative s64vector or integer list" v)))

(def (%copy-s64vector (v : :s64vector))
  (let* ((n (s64vector-length v)) (out (make-s64vector n 0)))
    (let lp ((i 0))
      (when (fx< i n) (s64vector-set! out i (s64vector-ref v i)) (lp (fx+ i 1))))
    out))

(def (%s64vec-fits? (req : :s64vector) (free : :s64vector)) => :boolean
  (let ((n (s64vector-length req)))
    (and (fx= n (s64vector-length free))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((> (s64vector-ref req i) (s64vector-ref free i)) #f)
                 (else (lp (fx+ i 1))))))))

(def (%s64vec-fits-with-floor? (req : :s64vector) (free : :s64vector) floor-v) => :boolean
  (let ((n (s64vector-length req)))
    (and (fx= n (s64vector-length free))
         (let ((fl (and floor-v (%try-normalize-resource-vec floor-v n))))
           (if (not fl) (%s64vec-fits? req free)
             (let lp ((i 0))
               (cond ((fx>= i n) #t)
                     ((< (- (s64vector-ref free i) (s64vector-ref req i)) (s64vector-ref fl i)) #f)
                     (else (lp (fx+ i 1))))))))))

(def (%s64vec-add! (dst : :s64vector) (delta : :s64vector))
  (let ((n (s64vector-length dst)))
    (let lp ((i 0)) (when (fx< i n) (s64vector-set! dst i (+ (s64vector-ref dst i) (s64vector-ref delta i))) (lp (fx+ i 1))))))
(def (%s64vec-sub! (dst : :s64vector) (delta : :s64vector))
  (let ((n (s64vector-length dst)))
    (let lp ((i 0)) (when (fx< i n) (s64vector-set! dst i (- (s64vector-ref dst i) (s64vector-ref delta i))) (lp (fx+ i 1))))))
(def (%s64vec-zero! (dst : :s64vector))
  (let ((n (s64vector-length dst)))
    (let lp ((i 0)) (when (fx< i n) (s64vector-set! dst i 0) (lp (fx+ i 1))))))
(def (%s64vec-clamp (req : :s64vector) (cap : :s64vector))
  (let* ((n (s64vector-length cap)) (out (make-s64vector n 0)))
    (let lp ((i 0)) (when (fx< i n) (s64vector-set! out i (max 0 (min (s64vector-ref req i) (s64vector-ref cap i)))) (lp (fx+ i 1))))
    out))
(def (%s64vec-nonzero? (v : :s64vector)) => :boolean
  (let ((n (s64vector-length v)))
    (let lp ((i 0)) (cond ((fx>= i n) #f) ((> (s64vector-ref v i) 0) #t) (else (lp (fx+ i 1)))))))
(def (%s64vec-max-floor pol-v ctx-v dims)
  (let ((pf (and pol-v (%try-normalize-resource-vec pol-v dims)))
        (cf (and ctx-v (%try-normalize-resource-vec ctx-v dims))))
    (cond ((and pf cf)
           (let ((out (make-s64vector dims 0)))
             (let lp ((i 0)) (when (fx< i dims) (s64vector-set! out i (max (s64vector-ref pf i) (s64vector-ref cf i))) (lp (fx+ i 1))))
             out))
          (pf pf) (cf cf) (else #f))))

(def (%ctx-ref ctx key default)
  (cond ((object? ctx) (if (.slot? ctx key) (.ref ctx key) default))
        ((hash-table? ctx) (hash-ref ctx key default))
        ((list? ctx) (let ((p (assq key ctx))) (if p (cdr p) default)))
        (else default)))

;; ============================================================================
;; 3. Sealed Conserved Resource Lease Ledger Struct (`final: #t`)
;; ============================================================================

(defstruct resource-lease-ledger
  ((domain-name :- :symbol)
   (dims        :- :fixnum)
   (total-vec   :- :s64vector)
   (free-vec    :- :s64vector)
   (leased-vec  :- :s64vector)
   policy
   on-release-hook
   (live-table  :- :table)
   epoch-box
   next-id-box
   closed-box
   mu
   seq-box
   stat-slab)
  final: #t)

;; Single-writer seqlock bracket helpers (invoked while holding the CLH FIFO gate)
;; so lock-free readers (`lease-ledger-conserved-fast?`) observe 0-B/op consistent snapshots.
(def (%ledger-seq-begin! (lg : resource-lease-ledger)) => :fixnum
  (let* ((sb (resource-lease-ledger-seq-box lg)) (v0 (atomic-fxbox-ref sb (memory-order relaxed))))
    (atomic-fxbox-set! sb (##fx+ v0 1) (memory-order release)) v0))
(def (%ledger-seq-end! (lg : resource-lease-ledger) (v0 : :fixnum)) => :void
  (atomic-fxbox-set! (resource-lease-ledger-seq-box lg) (##fx+ v0 2) (memory-order release)) (void))

(def (lease-handle-state (h : lease-handle)) => :symbol
  (let ((s (atomic-fxbox-ref (lease-handle-state-box h) (memory-order acquire))))
    (cond ((fx= s +lease-state-active+) 'active)
          ((fx= s +lease-state-hibernated+) 'hibernated)
          (else 'released))))

(def (lease-handle-active? (h : lease-handle)) => :boolean
  (fx= (atomic-fxbox-ref (lease-handle-state-box h) (memory-order acquire)) +lease-state-active+))
(def (lease-handle-hibernated? (h : lease-handle)) => :boolean
  (fx= (atomic-fxbox-ref (lease-handle-state-box h) (memory-order acquire)) +lease-state-hibernated+))
(def (lease-handle-released? (h : lease-handle)) => :boolean
  (fx= (atomic-fxbox-ref (lease-handle-state-box h) (memory-order acquire)) +lease-state-released+))

;; ============================================================================
;; 4. Open CLOS-MOP Generics & Method Combinations (`contract-and` / `policy-append`)
;; ============================================================================

;; Fail-closed conjunction across all matching policy layers.
(.defgeneric lease-admissible? (policy ledger req-vec ctx)
  (method-combination contract-and))

;; Structured diagnostic list aggregated across all matching policy layers.
(.defgeneric lease-diagnostics (policy ledger req-vec ctx)
  (method-combination policy-append))

;; Default reclaim vector when hibernating a lease (reclaims all dims > 0 unless specialized).
(.defgeneric lease-reclaim-vector (policy handle))

;; Deterministic single-shot release hook invoked outside the ledger FIFO gate.
(.defgeneric lease-on-release! (policy handle))

;; ============================================================================
;; 5. Built-In Extensible POO Lease Admission Policies
;; ============================================================================

(.def (LeasePolicyBase. self [AlgorithmEngineBase.])
  feature-name: 'conserved-resource-lease-policy
  implementation-name: 'clos-mop-conserved-quota-policy-base
  complexity-class: 'O-const
  zero-ffi?: #t
  zero-ulp-exact?: #t
  policy-name: 'conserved-quota-base
  max-dims: 16
  require-epoch-match?: #f
  reject-critical-pressure?: #f
  headroom-floor-vec: #f
  primary-dim-index: 0
  max-primaries: 1)

(.defmethod (lease-admissible? (policy (prototype LeasePolicyBase.)) ledger req-vec _ctx)
  (qualifier (contract-and))
  (and (resource-lease-ledger? ledger)
       (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box ledger) (memory-order acquire)) 0)
       (let* ((dims (resource-lease-ledger-dims ledger))
              (rv   (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims))))
         (and rv
              (fx= (s64vector-length rv) dims)
              (fx<= dims (.@ policy max-dims))
              (%s64vec-fits? rv (resource-lease-ledger-free-vec ledger))))))

(.defmethod (lease-diagnostics (policy (prototype LeasePolicyBase.)) ledger req-vec _ctx)
  (qualifier policy-append)
  (let* ((dims (resource-lease-ledger-dims ledger))
         (rv   (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims)))
         (closed? (not (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box ledger) (memory-order acquire)) 0))))
    (cond
      (closed? (list (cons 'ledger-closed (.@ policy policy-name))))
      ((not rv) (list (cons 'invalid-resource-vector dims)))
      ((not (%s64vec-fits? rv (resource-lease-ledger-free-vec ledger)))
       (list (cons 'insufficient-free-quota (.@ policy policy-name))))
      (else '()))))

(.defmethod (lease-reclaim-vector (_policy (prototype LeasePolicyBase.)) handle)
  (let* ((held (lease-handle-held-vec handle))
         (n    (s64vector-length held))
         (out  (make-s64vector n 0)))
    ;; By default reclaim auxiliary dimensions [1..n-1] while retaining host dim 0
    ;; (or dim 0 if 1D), generalizing 4D COLD-HIBERNATED tier offload.
    (if (fx<= n 1)
      (when (fx= n 1) (s64vector-set! out 0 (s64vector-ref held 0)))
      (let lp ((i 1))
        (when (fx< i n)
          (s64vector-set! out i (s64vector-ref held i))
          (lp (fx+ i 1)))))
    out))

(.defmethod (lease-on-release! (_policy (prototype LeasePolicyBase.)) _handle)
  (void))

;; Headroom + OS Memory Pressure Circuit-Breaker Policy
(.def (HeadroomProtectedLeasePolicy. self [LeasePolicyBase.])
  feature-name: 'headroom-protected-lease-policy
  implementation-name: 'os-headroom-and-pressure-circuit-breaker-policy
  policy-name: 'headroom-protected
  reject-critical-pressure?: #t
  allow-critical-exempt?: #f
  headroom-floor-vec: #f)

(.defmethod (lease-admissible? (policy (prototype HeadroomProtectedLeasePolicy.)) ledger req-vec ctx)
  (qualifier (contract-and))
  (let* ((pressure (%ctx-ref ctx 'pressure-level 'nominal))
         (exempt?  (and (.@ policy allow-critical-exempt?)
                        (%ctx-ref ctx 'exempt-critical? #f)))
         (dims     (resource-lease-ledger-dims ledger))
         (floor-v  (%s64vec-max-floor (.@ policy headroom-floor-vec)
                                      (%ctx-ref ctx 'headroom-floor-vec #f)
                                      dims))
         (rv       (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims))))
    (and rv
         (or (not (.@ policy reject-critical-pressure?))
             exempt?
             (not (eq? pressure 'critical)))
         (%s64vec-fits-with-floor? rv (resource-lease-ledger-free-vec ledger) floor-v))))

(.defmethod (lease-diagnostics (policy (prototype HeadroomProtectedLeasePolicy.)) ledger req-vec ctx)
  (qualifier policy-append)
  (let* ((pressure (%ctx-ref ctx 'pressure-level 'nominal))
         (exempt?  (and (.@ policy allow-critical-exempt?)
                        (%ctx-ref ctx 'exempt-critical? #f)))
         (dims     (resource-lease-ledger-dims ledger))
         (floor-v  (%s64vec-max-floor (.@ policy headroom-floor-vec)
                                      (%ctx-ref ctx 'headroom-floor-vec #f)
                                      dims))
         (rv       (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims)))
         (out      '()))
    (when (and (.@ policy reject-critical-pressure?)
               (not exempt?)
               (eq? pressure 'critical))
      (set! out (cons (cons 'os-pressure-critical pressure) out)))
    (when (and rv (not (%s64vec-fits-with-floor? rv (resource-lease-ledger-free-vec ledger) floor-v)))
      (set! out (cons (cons 'os-headroom-floor-breached (.@ policy policy-name)) out)))
    out))

;; Strict Causal Epoch-Fenced Lease Policy
(.def (EpochFencedLeasePolicy. self [LeasePolicyBase.])
  feature-name: 'epoch-fenced-lease-policy
  implementation-name: 'monotonic-causal-epoch-fence-lease-policy
  policy-name: 'epoch-fenced
  require-epoch-match?: #t)

(.defmethod (lease-admissible? (policy (prototype EpochFencedLeasePolicy.)) ledger _req-vec ctx)
  (qualifier (contract-and))
  (let ((req-ep (%ctx-ref ctx 'epoch #f))
        (cur-ep (atomic-fxbox-ref (resource-lease-ledger-epoch-box ledger) (memory-order acquire))))
    (or (not (.@ policy require-epoch-match?))
        (and (exact-integer? req-ep) (fx= req-ep cur-ep)))))

(.defmethod (lease-diagnostics (policy (prototype EpochFencedLeasePolicy.)) ledger _req-vec ctx)
  (qualifier policy-append)
  (let ((req-ep (%ctx-ref ctx 'epoch #f))
        (cur-ep (atomic-fxbox-ref (resource-lease-ledger-epoch-box ledger) (memory-order acquire))))
    (if (and (.@ policy require-epoch-match?)
             (not (and (exact-integer? req-ep) (fx= req-ep cur-ep))))
      (list (cons 'stale-policy-epoch cur-ep))
      '())))

;; Single-Primary Mutual Exclusion Lease Policy (composed with Headroom protection!)
(.def (SinglePrimaryMutexLeasePolicy. self [HeadroomProtectedLeasePolicy.])
  feature-name: 'single-primary-mutex-lease-policy
  implementation-name: 'single-primary-mutual-exclusion-headroom-policy
  policy-name: 'single-primary-mutex
  primary-dim-index: 0
  max-primaries: 1)

(.defmethod (lease-admissible? (policy (prototype SinglePrimaryMutexLeasePolicy.)) ledger req-vec _ctx)
  (qualifier (contract-and))
  (let* ((pidx   (.@ policy primary-dim-index))
         (max-p  (.@ policy max-primaries))
         (dims   (resource-lease-ledger-dims ledger))
         (rv     (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims))))
    (and rv
         (if (and (fx>= pidx 0) (fx< pidx dims))
           (<= (+ (s64vector-ref (resource-lease-ledger-leased-vec ledger) pidx)
                  (s64vector-ref rv pidx))
               max-p)
           #t))))

(.defmethod (lease-diagnostics (policy (prototype SinglePrimaryMutexLeasePolicy.)) ledger req-vec _ctx)
  (qualifier policy-append)
  (let* ((pidx  (.@ policy primary-dim-index))
         (max-p (.@ policy max-primaries))
         (dims  (resource-lease-ledger-dims ledger))
         (rv    (if (s64vector? req-vec) req-vec (%try-normalize-resource-vec req-vec dims))))
    (if (and rv (fx>= pidx 0) (fx< pidx dims)
             (> (+ (s64vector-ref (resource-lease-ledger-leased-vec ledger) pidx)
                   (s64vector-ref rv pidx))
                max-p))
      (list (cons 'single-primary-mutex-exceeded max-p))
      '())))

;; ============================================================================
;; 6. Ledger Construction & Atomic Conservation Operations
;; ============================================================================

(def (make-lease-ledger total-vec (policy LeasePolicyBase.) (on-release-hook #f) (domain-name 'std-lease-domain))
  (let* ((tv (%normalize-resource-vec total-vec)) (dims (s64vector-length tv)))
    (when (fx<= dims 0) (error "Std.Lease total-vec must have at least 1 dimension" total-vec))
    (make-resource-lease-ledger domain-name dims tv (%copy-s64vector tv) (make-s64vector dims 0)
      policy on-release-hook (make-hash-table) (make-atomic-fxbox 1) (make-atomic-fxbox 1)
      (make-atomic-fxbox 0) (make-completion-fifo-gate 'lease-ledger) (make-atomic-fxbox 0) (make-lease-stat-slot))))

(def (lease-ledger-dims (lg : resource-lease-ledger)) => :fixnum
  (resource-lease-ledger-dims lg))
(def (lease-ledger-closed? (lg : resource-lease-ledger)) => :boolean
  (not (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box lg) (memory-order acquire)) 0)))
(def (lease-ledger-total-vector (lg : resource-lease-ledger))
  (%copy-s64vector (resource-lease-ledger-total-vec lg)))
(def (lease-ledger-free-vector (lg : resource-lease-ledger))
  (with-completion-fifo-gate (resource-lease-ledger-mu lg) (%copy-s64vector (resource-lease-ledger-free-vec lg))))
(def (lease-ledger-leased-vector (lg : resource-lease-ledger))
  (with-completion-fifo-gate (resource-lease-ledger-mu lg) (%copy-s64vector (resource-lease-ledger-leased-vec lg))))
(def (lease-ledger-active-count (lg : resource-lease-ledger)) => :fixnum
  (with-completion-fifo-gate (resource-lease-ledger-mu lg) (hash-length (resource-lease-ledger-live-table lg))))
(def (lease-ledger-live-handles (lg : resource-lease-ledger)) => :list
  (with-completion-fifo-gate (resource-lease-ledger-mu lg) (hash-values (resource-lease-ledger-live-table lg))))
(def (lease-ledger-policy-epoch (lg : resource-lease-ledger)) => :fixnum
  (atomic-fxbox-ref (resource-lease-ledger-epoch-box lg) (memory-order acquire)))

(def (lease-ledger-bump-epoch! (lg : resource-lease-ledger)) => :fixnum
  (with-completion-fifo-gate (resource-lease-ledger-mu lg)
    (let ((next (fx+ (atomic-fxbox-fetch-add! (resource-lease-ledger-epoch-box lg)
                                              1 (memory-order acquire-release))
                     1)))
      (lease-stat-slot-epoch-bumps-add! (resource-lease-ledger-stat-slab lg) 1)
      next)))

(def (%ledger-conserved-vectors-ok? (lg : resource-lease-ledger)) => :boolean
  (let ((dims   (resource-lease-ledger-dims lg)) (total  (resource-lease-ledger-total-vec lg))
        (free   (resource-lease-ledger-free-vec lg)) (leased (resource-lease-ledger-leased-vec lg)))
    (let lp ((i 0))
      (if (##fx>= i dims) #t
        (let ((t (##s64vector-ref total i)) (f (##s64vector-ref free i)) (l (##s64vector-ref leased i)))
          (if (and (>= f 0) (>= l 0) (= (+ f l) t)) (lp (##fx+ i 1)) #f))))))

;; Lock-free O(dims) = O(4), 0 B/op SRFI-230 seqlock conservation check (falls back
;; to CLH FIFO gate only if retry cap exhausts under extreme concurrent write storms).
(def (lease-ledger-conserved-fast? (lg : resource-lease-ledger)) => :boolean
  (let ((sb (resource-lease-ledger-seq-box lg)))
    (let lp ((tries 0))
      (if (##fx>= tries 128)
        (with-completion-fifo-gate (resource-lease-ledger-mu lg) (%ledger-conserved-vectors-ok? lg))
        (let ((v0 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (##fx= (##fxand v0 1) 1)
            (begin (host-thread-yield!) (lp (##fx+ tries 1)))
            (let ((ok? (%ledger-conserved-vectors-ok? lg)))
              (if (##fx= (atomic-fxbox-ref sb (memory-order acquire)) v0) ok? (lp (##fx+ tries 1))))))))))

(def (%ledger-conserved-unlocked? (lg : resource-lease-ledger)) => :boolean
  (let* ((dims   (resource-lease-ledger-dims lg))
         (total  (resource-lease-ledger-total-vec lg))
         (free   (resource-lease-ledger-free-vec lg))
         (leased (resource-lease-ledger-leased-vec lg))
         (sum-h  (make-s64vector dims 0)))
    (hash-for-each
      (lambda (_id h) (%s64vec-add! sum-h (lease-handle-held-vec h)))
      (resource-lease-ledger-live-table lg))
    (let lp ((i 0))
      (if (fx>= i dims)
        #t
        (let ((t (s64vector-ref total i)) (f (s64vector-ref free i))
              (l (s64vector-ref leased i)) (s (s64vector-ref sum-h i)))
          (if (and (>= f 0) (>= l 0) (= (+ f l) t) (= s l)) (lp (fx+ i 1)) #f))))))

(def (lease-ledger-conserved? (lg : resource-lease-ledger)) => :boolean
  (with-completion-fifo-gate (resource-lease-ledger-mu lg) (%ledger-conserved-unlocked? lg)))

(def (%augment-ctx-epoch ctx epoch)
  (if (not epoch)
    ctx
    (cond
      ((list? ctx) (cons (cons 'epoch epoch) ctx))
      ((object? ctx) (.cc ctx epoch: epoch))
      ((hash-table? ctx)
       (let ((h (hash-copy ctx)))
         (hash-put! h 'epoch epoch)
         h))
      (else (list (cons 'epoch epoch))))))

;; Lock-free atomic CLOS epoch fast-path for `LeasePolicyBase.` (`Std.Protocols`).
;; Steady-state base policy checks a single `atomic-fxbox-ref` (< 10 ns, 0 B/op)
;; instead of POO reflection, while any subclass / `.mix` policy or tracked epoch
;; bump automatically dispatches full CLOS-MOP `contract-and`.
(def %lease-adm-epoch-box (clos-epoch-box-for 'lease-admissible?))
(def %lease-rel-epoch-box (clos-epoch-box-for 'lease-on-release!))
(def %base-adm-ep0        (atomic-fxbox-ref %lease-adm-epoch-box (memory-order acquire)))
(def %base-rel-ep0        (atomic-fxbox-ref %lease-rel-epoch-box (memory-order acquire)))

(def (%policy-is-base-fast? pol) => :boolean
  (and (eq? pol LeasePolicyBase.)
       (##fx= (atomic-fxbox-ref %lease-adm-epoch-box (memory-order acquire)) %base-adm-ep0)))

(def (%policy-admissible-fast? pol lg rv ctx) => :boolean
  (if (%policy-is-base-fast? pol)
    (and (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box lg) (memory-order acquire)) 0)
         (fx<= (resource-lease-ledger-dims lg) 16)
         (%s64vec-fits? rv (resource-lease-ledger-free-vec lg)))
    (and (lease-admissible? pol lg rv ctx) #t)))

(def (%policy-on-release-fast! pol h)
  (unless (and (eq? pol LeasePolicyBase.)
               (##fx= (atomic-fxbox-ref %lease-rel-epoch-box (memory-order acquire)) %base-rel-ep0))
    (lease-on-release! pol h)))

(def (%commit-acquire-unlocked! (lg : resource-lease-ledger) holder-id (dims : :fixnum)
                                (rv : :s64vector) scope slab)
  (let* ((cur-ep (atomic-fxbox-ref (resource-lease-ledger-epoch-box lg) (memory-order acquire)))
         (id     (atomic-fxbox-fetch-add! (resource-lease-ledger-next-id-box lg) 1 (memory-order relaxed)))
         (h      (make-lease-handle
                   id holder-id scope cur-ep
                   (make-atomic-fxbox +lease-state-active+)
                   (%copy-s64vector rv)
                   (%copy-s64vector rv)
                   (make-s64vector dims 0))))
    (let ((v0 (%ledger-seq-begin! lg)))
      (%s64vec-sub! (resource-lease-ledger-free-vec lg) rv)
      (%s64vec-add! (resource-lease-ledger-leased-vec lg) rv)
      (%ledger-seq-end! lg v0))
    (hash-put! (resource-lease-ledger-live-table lg) id h)
    (lease-stat-slot-admitted-add! slab 1)
    (make-lease-decision #t 'admitted h (%copy-s64vector (resource-lease-ledger-free-vec lg)) '())))

(def (lease-ledger-acquire! (lg : resource-lease-ledger)
                            holder-id
                            req-vec
                            (epoch #f)
                            (policy-ctx '()))
  (let* ((dims   (resource-lease-ledger-dims lg))
         (pol    (resource-lease-ledger-policy lg))
         (slab   (resource-lease-ledger-stat-slab lg))
         ;; Zero-copy validation when caller passes an already-valid s64vector!
         (rv     (if (and (s64vector? req-vec) (%s64vec-valid-nonneg? req-vec dims))
                   req-vec
                   (%try-normalize-resource-vec req-vec dims))))
    (if (and (%policy-is-base-fast? pol) rv)
      (let ((scope (if (null? policy-ctx) 'default (%ctx-ref policy-ctx 'scope-id 'default))))
        (with-completion-fifo-gate (resource-lease-ledger-mu lg)
          (if (and (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box lg) (memory-order acquire)) 0)
                   (fx<= dims 16)
                   (%s64vec-fits? rv (resource-lease-ledger-free-vec lg)))
            (%commit-acquire-unlocked! lg holder-id dims rv scope slab)
            (let ((rsn (if (not (fx= (atomic-fxbox-ref (resource-lease-ledger-closed-box lg) (memory-order acquire)) 0))
                         'ledger-closed 'insufficient-free-quota)))
              (lease-stat-slot-deferred-add! slab 1)
              (make-lease-decision #f rsn #f (%copy-s64vector (resource-lease-ledger-free-vec lg))
                                   (list (cons rsn 'conserved-quota-base)))))))
      (let ((ctx (%augment-ctx-epoch policy-ctx epoch)))
        (call-with-completion-fifo-gate (resource-lease-ledger-mu lg)
          (lambda ()
            (if (and rv (%policy-admissible-fast? pol lg rv ctx))
              (%commit-acquire-unlocked! lg holder-id dims rv (%ctx-ref ctx 'scope-id 'default) slab)
              (let ((diags (lease-diagnostics pol lg (or rv req-vec) ctx)))
                (lease-stat-slot-deferred-add! slab 1)
                (make-lease-decision
                  #f (if (pair? diags) (caar diags) 'lease-rejected) #f
                  (%copy-s64vector (resource-lease-ledger-free-vec lg)) diags)))))))))

;; Atomic single-shot release (idempotent across active OR hibernated handles).
(def (%cas-release-handle! (h : lease-handle)) => :boolean
  (let ((sb (lease-handle-state-box h)))
    (or (fx= (atomic-fxbox-compare-and-swap!
               sb +lease-state-active+ +lease-state-released+ (memory-order acquire-release))
             +lease-state-active+)
        (fx= (atomic-fxbox-compare-and-swap!
               sb +lease-state-hibernated+ +lease-state-released+ (memory-order acquire-release))
             +lease-state-hibernated+))))

(def (%release-handle-unlocked! (lg : resource-lease-ledger) (h : lease-handle)) => :boolean
  (let ((id (lease-handle-id h)))
    (if (and (hash-key? (resource-lease-ledger-live-table lg) id)
             (%cas-release-handle! h))
      (let ((held (lease-handle-held-vec h)) (v0 (%ledger-seq-begin! lg)))
        (%s64vec-add! (resource-lease-ledger-free-vec lg) held)
        (%s64vec-sub! (resource-lease-ledger-leased-vec lg) held)
        (%ledger-seq-end! lg v0)
        (%s64vec-zero! held)
        (%s64vec-zero! (lease-handle-reclaim-vec h))
        (hash-remove! (resource-lease-ledger-live-table lg) id)
        (lease-stat-slot-released-add! (resource-lease-ledger-stat-slab lg) 1)
        #t)
      #f)))

(def (lease-ledger-release! (lg : resource-lease-ledger) (h : lease-handle)) => :boolean
  (let ((released?
         (with-completion-fifo-gate (resource-lease-ledger-mu lg)
           (%release-handle-unlocked! lg h))))
    (when released?
      (%policy-on-release-fast! (resource-lease-ledger-policy lg) h)
      (let ((hook (resource-lease-ledger-on-release-hook lg)))
        (when (procedure? hook) (hook h))))
    released?))

(def (lease-ledger-hibernate! (lg : resource-lease-ledger) (h : lease-handle) (reclaim-vec #f)) => :boolean
  (let ((dims (resource-lease-ledger-dims lg)) (pol (resource-lease-ledger-policy lg)))
    (call-with-completion-fifo-gate (resource-lease-ledger-mu lg)
      (lambda ()
        (if (not (hash-key? (resource-lease-ledger-live-table lg) (lease-handle-id h)))
          #f
          (let* ((raw-r (or (and reclaim-vec (%try-normalize-resource-vec reclaim-vec dims))
                            (and (not reclaim-vec) (lease-reclaim-vector pol h))))
                 (clamped (and raw-r (%s64vec-clamp raw-r (lease-handle-held-vec h)))))
            (if (and clamped (%s64vec-nonzero? clamped)
                     (fx= (atomic-fxbox-compare-and-swap! (lease-handle-state-box h)
                            +lease-state-active+ +lease-state-hibernated+ (memory-order acquire-release))
                          +lease-state-active+))
              (let ((v0 (%ledger-seq-begin! lg)))
                (%s64vec-sub! (lease-handle-held-vec h) clamped)
                (%s64vec-sub! (resource-lease-ledger-leased-vec lg) clamped)
                (%s64vec-add! (resource-lease-ledger-free-vec lg) clamped)
                (%ledger-seq-end! lg v0)
                (let ((rv (lease-handle-reclaim-vec h)))
                  (let lp ((i 0))
                    (when (fx< i dims) (s64vector-set! rv i (s64vector-ref clamped i)) (lp (fx+ i 1)))))
                (lease-stat-slot-hibernated-add! (resource-lease-ledger-stat-slab lg) 1)
                #t)
              #f)))))))

(def (lease-ledger-rehydrate! (lg : resource-lease-ledger) (h : lease-handle) (policy-ctx '())) => :boolean
  (let ((pol (resource-lease-ledger-policy lg)))
    (call-with-completion-fifo-gate (resource-lease-ledger-mu lg)
      (lambda ()
        (if (not (and (hash-key? (resource-lease-ledger-live-table lg) (lease-handle-id h))
                      (lease-handle-hibernated? h)))
          #f
          (let* ((need (lease-handle-reclaim-vec h))
                 (ctx0 (%augment-ctx-epoch policy-ctx (lease-handle-epoch h)))
                 (ctx  (if (list? ctx0) (cons (cons 'rehydrate-handle h) ctx0) (list (cons 'rehydrate-handle h)))))
            (if (and (%policy-admissible-fast? pol lg need ctx)
                     (fx= (atomic-fxbox-compare-and-swap! (lease-handle-state-box h)
                            +lease-state-hibernated+ +lease-state-active+ (memory-order acquire-release))
                          +lease-state-hibernated+))
              (let ((v0 (%ledger-seq-begin! lg)))
                (%s64vec-sub! (resource-lease-ledger-free-vec lg) need)
                (%s64vec-add! (resource-lease-ledger-leased-vec lg) need)
                (%ledger-seq-end! lg v0)
                (%s64vec-add! (lease-handle-held-vec h) need)
                (%s64vec-zero! need)
                (lease-stat-slot-rehydrated-add! (resource-lease-ledger-stat-slab lg) 1)
                #t)
              #f)))))))

(def (lease-ledger-close! (lg : resource-lease-ledger)) => :fixnum
  (let ((drained
         (with-completion-fifo-gate (resource-lease-ledger-mu lg)
           (atomic-fxbox-swap! (resource-lease-ledger-closed-box lg) 1 (memory-order acquire-release))
           (let ((released '()))
             (for-each (lambda (h) (when (%release-handle-unlocked! lg h) (set! released (cons h released))))
                       (hash-values (resource-lease-ledger-live-table lg)))
             released))))
    (let ((pol (resource-lease-ledger-policy lg)) (hook (resource-lease-ledger-on-release-hook lg)))
      (for-each (lambda (h) (%policy-on-release-fast! pol h) (when (procedure? hook) (hook h))) drained))
    (length drained)))

(def (lease-ledger-stats (lg : resource-lease-ledger)) => :list
  (let ((slab (resource-lease-ledger-stat-slab lg)))
    (list (cons 'admitted    (lease-stat-slot-admitted slab))
          (cons 'deferred    (lease-stat-slot-deferred slab))
          (cons 'released    (lease-stat-slot-released slab))
          (cons 'hibernated  (lease-stat-slot-hibernated slab))
          (cons 'rehydrated  (lease-stat-slot-rehydrated slab))
          (cons 'epoch-bumps (lease-stat-slot-epoch-bumps slab))
          (cons 'active      (lease-ledger-active-count lg))
          (cons 'epoch       (lease-ledger-policy-epoch lg)))))

;; ============================================================================
;; 7. Native `:std/interface` & `:std/iter` `Iterable` Bindings
;; ============================================================================

(defmethod {acquire! resource-lease-ledger} (lambda (s hid rv ep ctx) (lease-ledger-acquire! s hid rv ep ctx)))
(defmethod {release! resource-lease-ledger} (lambda (s h) (lease-ledger-release! s h)))
(defmethod {hibernate! resource-lease-ledger} (lambda (s h rv) (lease-ledger-hibernate! s h rv)))
(defmethod {rehydrate! resource-lease-ledger} (lambda (s h) (lease-ledger-rehydrate! s h)))
(defmethod {conserved? resource-lease-ledger} (lambda (s) (lease-ledger-conserved? s)))
(defmethod {total-vector resource-lease-ledger} (lambda (s) (lease-ledger-total-vector s)))
(defmethod {free-vector resource-lease-ledger} (lambda (s) (lease-ledger-free-vector s)))
(defmethod {leased-vector resource-lease-ledger} (lambda (s) (lease-ledger-leased-vector s)))
(defmethod {active-count resource-lease-ledger} (lambda (s) (lease-ledger-active-count s)))
(defmethod {policy-epoch resource-lease-ledger} (lambda (s) (lease-ledger-policy-epoch s)))
(defmethod {bump-epoch! resource-lease-ledger} (lambda (s) (lease-ledger-bump-epoch! s)))
(defmethod {close! resource-lease-ledger} (lambda (s) (lease-ledger-close! s)))
(def (%ledger-iter (s : resource-lease-ledger)) (in-list (lease-ledger-live-handles s)))
(implement Iterable resource-lease-ledger (iter %ledger-iter))

;; ============================================================================
;; 8. POO Domain Engine, `Std.Telemetry` Collector & Hygienic Compiler Macro
;; ============================================================================

(.def (BoundedLeaseLedgerBase. self [AlgorithmEngineBase.])
  feature-name: 'conserved-resource-lease-ledger
  implementation-name: 'cas-tristate-still-slab-conserved-lease-ledger
  complexity-class: 'O-const
  zero-ffi?: #t
  zero-ulp-exact?: #t
  domain-name: 'std-lease-domain
  default-dims: 4
  default-policy: LeasePolicyBase.
  make-ledger: (lambda (total-vec (policy #f) (on-release #f))
                 (make-lease-ledger
                   total-vec
                   (or policy (.@ self default-policy))
                   on-release
                   (.@ self domain-name))))

(.def (LeaseTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'lease-ledger-telemetry-collector
  implementation-name: 'still-slab-lease-telemetry-collector
  collector-name: 'std-lease
  metric-prefix: "kontinuum_std_lease_"
  lease-ledger: #f)

(.defmethod (telemetry-collect (c (prototype LeaseTelemetryCollector.)))
  (qualifier policy-append)
  (let ((lg (and (.slot? c 'lease-ledger) (.ref c 'lease-ledger)))
        (cn (symbol->string (if (.slot? c 'collector-name) (.ref c 'collector-name) 'std-lease))))
    (if (resource-lease-ledger? lg)
      (map (lambda (kv)
             (let ((v (cdr kv)))
               (make-metric-entry
                 (string->symbol (string-append "lease_" cn "_" (symbol->string (car kv))))
                 1 v v v)))
           (lease-ledger-stats lg))
      '())))

(def (make-lease-telemetry-collector (name : :symbol)
                                     (lg : resource-lease-ledger))
  (.mix (.o collector-name: name
            lease-ledger: lg)
        LeaseTelemetryCollector.))

;; Hygienic declarative compiler macro for domain-specific conserved lease ledgers.
(defrules define-lease-domain ()
  ((_ domain-id (policy: p) (total: t) (on-release: r))
   (def domain-id (make-lease-ledger t p r 'domain-id)))
  ((_ domain-id (policy: p) (total: t))
   (def domain-id (make-lease-ledger t p #f 'domain-id))))
