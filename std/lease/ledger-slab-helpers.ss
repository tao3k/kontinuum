;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compiled 128B `still`-Slab Stat Schema & Unboxed `s64vector` Conservation
;;; Helpers for `Std.Lease` (`std/lease/ledger-slab-helpers.ss`).
;;;
;;; Vyzo 26.02 pure helper module extracted from `std/lease/ledger.ss` while
;;; keeping `resource-lease-ledger` strictly in-place for 100% `.o1` ABI parity.
;;; Strictly ZERO C/FFI imports; ZERO unsafe `Any`.

(import (only-in :clan/poo/object .slot? .ref object?)
        (only-in :tao3k/kontinuum/std/types/still-slab
                 define-still-slab-schema
                 with-seqlock-write-nothrow!
                 with-seqlock-read
                 +still-slab-default-retry-cap+))

(export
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
  +lease-state-active+
  +lease-state-hibernated+
  +lease-state-released+
  %s64vec-valid-nonneg?
  %try-normalize-resource-vec
  %normalize-resource-vec
  %copy-s64vector
  %s64vec-fits?
  %s64vec-fits-with-floor?
  %s64vec-add!
  %s64vec-sub!
  %s64vec-zero!
  %s64vec-clamp
  %s64vec-nonzero?
  %s64vec-max-floor
  %ctx-ref)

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
