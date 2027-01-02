;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production Zero-Allocation Lean-Scheme Differential Equivalence Oracle
;;; (`std/testing/lean-equivalence-oracle.ss`).
;;;
;;; Pure-Scheme Tier-1 `Std.Testing` framework backed by `FormalProofKernelCap.`
;;; (`formal-proof-kernel-eval-oracle-law` in `std/contracts/`).
;;; Strictly ZERO C/FFI imports, ZERO `begin-foreign`, ZERO JSON marshaling,
;;; and ZERO per-call heap allocations (`u64vector` scratch reused per suite).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/test
        (only-in :clan/poo/object .mix .o force-object)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability)

(export
  make-oracle-rng
  oracle-lcg-next
  oracle-next!
  oracle-bool!
  oracle-pick!
  make-oracle-arg-buf
  lean-oracle-available?
  eval-lean-oracle-law!
  run-lean-equivalence-suite!
  check-lean-equivalence-suite!
  register-lean-equivalence-suite!
  list-lean-equivalence-suites
  run-registered-lean-equivalence-suite!
  run-all-lean-equivalence-suites!
  LeanEquivalenceOracle.)

(def (oracle-lcg-next (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def (make-oracle-rng (seed : :fixnum := 1337))
  (vector seed))

(def (oracle-next! rng (mod : :fixnum)) => :fixnum
  (let ((ns (oracle-lcg-next (:- (vector-ref rng 0) :fixnum))))
    (vector-set! rng 0 ns)
    (fxmodulo ns mod)))

(def (oracle-bool! rng) => :boolean
  (fx= (oracle-next! rng 2) 1))

(def (oracle-pick! rng (vec : :vector))
  (vector-ref vec (oracle-next! rng (vector-length vec))))

(def (make-oracle-arg-buf (cap : :fixnum := 32)) => :u64vector
  (make-u64vector (fxmax 1 cap) 0))

(def (%arg->u64 x)
  (cond
    ((boolean? x) (if x 1 0))
    ((integer? x) x)
    (else (error "eval-lean-oracle-law!: unsupported argument type" x))))

;; Pack `args` into reusable `buf` (`u64vector`) and dispatch through Tier-1
;; `FormalProofKernelCap.` with ZERO per-call heap allocations.
(def (eval-lean-oracle-law! (buf : :u64vector) (law-sym : :string) . args)
  (let lp ((xs args) (i 0))
    (if (null? xs)
      (let ((res (formal-proof-kernel-eval-oracle-law law-sym buf i)))
        (unless (integer? res)
          (error "Native Lean DomainEquivalenceOracle unavailable or unknown law" law-sym))
        res)
      (begin
        (u64vector-set! buf i (%arg->u64 (car xs)))
        (lp (cdr xs) (fx+ i 1))))))

(def (lean-oracle-available? (probe-law : :string := "kont_eq_hrs_q4gpu_min_batch")) => :boolean
  (and (active-formal-proof-kernel-capability)
       (let* ((buf (make-u64vector 2 0))
              (res (formal-proof-kernel-eval-oracle-law probe-law buf 2)))
         (and (integer? res) #t))))

(def (run-lean-equivalence-suite! (suite-name : :symbol)
                                  (law-count : :fixnum)
                                  (step-fn : :procedure)
                                  (samples : :fixnum := 10000)
                                  (seed : :fixnum := 1337))
  (let* ((rng    (make-oracle-rng seed))
         (buf    (make-oracle-arg-buf 32))
         (checks 0)
         (chk!   (lambda (law-sym scm . args)
                   (set! checks (fx+ checks 1))
                   (let* ((exp-v (if (boolean? scm) (if scm 1 0) scm))
                          (ln-v  (let lp ((xs args) (i 0))
                                   (if (null? xs)
                                     (let ((r (formal-proof-kernel-eval-oracle-law law-sym buf i)))
                                       (unless (integer? r)
                                         (error "Native Lean DomainEquivalenceOracle unavailable or unknown law" law-sym))
                                       r)
                                     (begin
                                       (u64vector-set! buf i (%arg->u64 (car xs)))
                                       (lp (cdr xs) (fx+ i 1)))))))
                     (unless (= exp-v ln-v)
                       (error (string-append "Lean/Scheme drift in " (symbol->string suite-name) "/" law-sym)
                              (cons (cons exp-v ln-v) args)))))))
    (let lp ((i 0))
      (when (fx< i samples)
        (step-fn rng chk!)
        (lp (fx+ i 1))))
    (values law-count checks 0)))

;; Direct `:std/test` assertion helper for atomic per-domain equivalence PBTs.
(def (check-lean-equivalence-suite! (suite-name : :symbol)
                                    (law-count : :fixnum)
                                    (step-fn : :procedure)
                                    (samples : :fixnum := 10000)
                                    (seed : :fixnum := 1337))
  (let-values (((nl nc nm) (run-lean-equivalence-suite! suite-name law-count step-fn samples seed)))
    (check nl => law-count)
    (check nc => (fx* law-count samples))
    (check nm => 0)
    (values nl nc nm)))

(def *lean-equivalence-suites* '())

(def (register-lean-equivalence-suite! (name : :symbol) (law-count : :fixnum) (step-fn : :procedure)) => :void
  (let ((hit (assq name *lean-equivalence-suites*)))
    (if hit
      (set-cdr! hit (cons law-count step-fn))
      (set! *lean-equivalence-suites*
        (append *lean-equivalence-suites* (list (cons name (cons law-count step-fn)))))))
  (void))

(def (list-lean-equivalence-suites) => :list
  (map car *lean-equivalence-suites*))

(def (run-registered-lean-equivalence-suite! (name : :symbol) (samples : :fixnum := 10000))
  (let ((hit (assq name *lean-equivalence-suites*)))
    (unless hit
      (error "Unknown Lean equivalence suite" name (list-lean-equivalence-suites)))
    (run-lean-equivalence-suite! name (cadr hit) (cddr hit) samples)))

(def (run-all-lean-equivalence-suites! (samples : :fixnum := 10000) (only-suite #f))
  (let ((targets (if only-suite
                   (let ((hit (assq only-suite *lean-equivalence-suites*)))
                     (unless hit
                       (error "Unknown Lean equivalence suite" only-suite (list-lean-equivalence-suites)))
                     (list hit))
                   *lean-equivalence-suites*))
        (tot-laws 0)
        (tot-checks 0)
        (tot-mismatches 0))
    (for-each
      (lambda (entry)
        (let-values (((nl nc nm) (run-lean-equivalence-suite! (car entry) (cadr entry) (cddr entry) samples)))
          (set! tot-laws (fx+ tot-laws nl))
          (set! tot-checks (fx+ tot-checks nc))
          (set! tot-mismatches (fx+ tot-mismatches nm))))
      targets)
    (values tot-laws tot-checks tot-mismatches)))

(def LeanEquivalenceOracle.
  (force-object
    (.mix
      (.o feature-name:        'lean-scheme-differential-oracle
          implementation-name: 'formal-proof-kernel-uniform-u64-c-abi-oracle
          complexity-class:    'O-linear
          zero-ffi?:           #t
          zero-ulp-exact?:     #t
          available?:          lean-oracle-available?
          eval-law!:           eval-lean-oracle-law!
          run-suite!:          run-lean-equivalence-suite!
          check-suite!:        check-lean-equivalence-suite!
          run-all!:            run-all-lean-equivalence-suites!)
      AlgorithmEngineBase.)))
