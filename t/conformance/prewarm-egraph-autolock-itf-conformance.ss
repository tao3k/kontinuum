;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt`
;;; directly to the REAL production Gerbil module:
;;;   - `runtime/wavefront/prewarm-egraph-autolock.ss`
;;;
;;; Replays every Quint-generated ITF trace against the live in-process
;;; Ordered-Spine `0-ULP` E-Graph planner (`persistent-megakernel-egraph-plan`)
;;; and 3D candidate lattice canonicalizer
;;; (`persistent-megakernel-canonicalize-candidates`), verifying exact hardware
;;; occupancy, register/SRAM ceilings, zero-ULP rewrite filtering, bounded Top-K
;;; candidate selection, and fail-closed rejection of overflow or malformed specs;
;;; plus executes live red-team boundary & fault probes emitting `[REFUTE-PROBE]`.

(import (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@)
        :std/misc/ports
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jbool v)
  (cond
   ((boolean? v) v)
   ((string? v) (string=? v "true"))
   (else (and v #t))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (aref alist key)
  (let ((p (assq key alist)))
    (if p (cdr p) #f)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((prev-tested 0)
          (prev-active #f))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st        (car xs))
                 (q-wd      (jint (jref st "weightDigest")))
                 (q-iwd     (jint (jref st "initWeightDigest")))
                 (q-pos     (jint (jref st "progPos")))
                 (q-ipos    (jint (jref st "initProgPos")))
                 (q-rw      (jbool (jref st "rewriterInstalled")))
                 (q-locked  (jbool (jref st "locked")))
                 (q-k       (jint (jref st "lockedKRes")))
                 (q-lus     (jint (jref st "lockedUs")))
                 (q-zulp    (jbool (jref st "lockedZeroUlp")))
                 (q-bus     (jint (jref st "baseUs")))
                 (q-tested  (jint (jref st "testedCount")))
                 (q-elapsed (jint (jref st "elapsedMs")))
                 (q-active  (jbool (jref st "prewarmActive"))))
            (assert-eq! 'zero-weight-mutation q-wd q-iwd)
            (assert-eq! 'prog-pos-preserved q-pos q-ipos)
            (assert-eq! 'tested-le-max-k (fx<= q-tested +prewarm-autolock-max-candidates+) #t)
            (assert-eq! 'elapsed-le-budget (fx<= q-elapsed 3000) #t)
            (when (not q-active)
              (assert-eq! 'no-leaked-rewriter q-rw q-locked))
            (when (and (fx> idx 0) prev-active q-active)
              (let ((d-t (fx- q-tested prev-tested)))
                (assert-eq! 'tested-step-bound (and (fx>= d-t 0) (fx<= d-t 1)) #t)))
            (when q-locked
              (assert-eq! 'locked-zero-ulp q-zulp #t)
              (assert-eq! 'locked-strictly-faster (and (fx> q-lus 0) (fx< q-lus q-bus)) #t)
              ;; Cross-check locked kRes directly against the REAL E-Graph planner & canonicalizer!
              (let* ((plan (persistent-megakernel-egraph-plan (list q-k 8) +prewarm-autolock-max-candidates+))
                     (ks   (aref plan 'candidate-k-list))
                     (cu   (aref plan 'compute-units))
                     (mtgs (aref plan 'max-resident-tgs))
                     (cand (persistent-megakernel-canonicalize-candidates
                             (list (list 'direct-proj 256 q-k)
                                   (list 'direct-proj 256 8))
                             +prewarm-autolock-max-candidates+
                             +prewarm-autolock-kernel-sram-bytes+)))
                (assert-eq! 'real-plan-fused (aref plan 'egraph-fused-plan?) #t)
                (assert-eq! 'real-plan-cps (aref plan 'cps-plan-admitted?) #t)
                (assert-eq! 'real-plan-admits-locked-k ks (list q-k))
                (assert-eq! 'real-plan-occ-bound (fx<= (fx* q-k cu) mtgs) #t)
                (assert-eq! 'real-canon-rejects-overflow-k8 cand (list (list 'direct-proj 256 q-k)))))
            (set! prev-tested q-tested)
            (set! prev-active q-active)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Exercises occupancy overflow rejection (direct-proj & full-pvm), SRAM ceiling
;; rejection, duplicate k deduplication, and malformed/legacy candidate rejection.
(def (run-occupancy-overflow-sram-ceiling-and-dedup-probe!)
  ;; 1. E-Graph planner filters out occupancy overflow (k=6, k=8, k=99), non-positive k,
  ;;    and deduplicates repeated valid k values while preserving order.
  (let* ((plan (persistent-megakernel-egraph-plan '(2 2 0 -1 3 8 99 3 4 5) 3))
         (cu   (aref plan 'compute-units))
         (mtgs (aref plan 'max-resident-tgs))
         (mreg (aref plan 'max-regs))
         (msrm (aref plan 'max-sram-bytes)))
    (assert-eq! 'cu-positive (fx> cu 0) #t)
    (assert-eq! 'cu-matches-profile cu (:- (.@ (active-accelerator-profile) compute-units) :fixnum))
    (assert-eq! 'mtgs-eq-5cu mtgs (fx* cu 5))
    (assert-eq! 'regs-admitted (fx<= +prewarm-autolock-kernel-regs+ mreg) #t)
    (assert-eq! 'sram-admitted (fx<= +prewarm-autolock-kernel-sram-bytes+ msrm) #t)
    (assert-eq! 'dedup-top3 (aref plan 'candidate-k-list) '(2 3 4)))
  ;; 2. Canonicalizer rejects direct-proj occupancy overflow (k=6, k=99), malformed specs,
  ;;    non-positive sram, and oversized sram (> max-sram), while admitting valid 3-tuples.
  (let ((ok-cands (persistent-megakernel-canonicalize-candidates
                    '((direct-proj 256 99)
                      (direct-proj 256 6)
                      (direct-proj 128 4)
                      (direct-proj 256 4)
                      (full-pvm 128 3)
                      (full-pvm 256 2)
                      (128 . 2)
                      (bogus 128 2)
                      (full-pvm 0 2)
                      (full-pvm 128 0))
                    3
                    +prewarm-autolock-kernel-sram-bytes+)))
    (assert-eq! 'canon-count (length ok-cands) 3)
    (assert-eq! 'canon-first (car ok-cands) '(direct-proj 256 4)))
  ;; Pure occupancy-overflow direct-proj candidates fail closed to empty list!
  (assert-eq! 'overflow-only-rejected
    (persistent-megakernel-canonicalize-candidates
      '((direct-proj 256 6) (direct-proj 256 8) (direct-proj 256 99))
      3
      +prewarm-autolock-kernel-sram-bytes+)
    '())
  ;; Oversized or zero SRAM for full-pvm fails closed!
  (assert-eq! 'oversize-sram-rejected
    (persistent-megakernel-canonicalize-candidates
      '((full-pvm 128 2) (full-pvm 256 2))
      3
      131072)
    '())
  (assert-eq! 'zero-sram-rejected
    (persistent-megakernel-canonicalize-candidates
      '((full-pvm 128 2))
      3
      0)
    '())
  (displayln "[REFUTE-PROBE] kind=boundary id=prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup"))

;; Live Red-Team Fault Probe:
;; Verifies 0-ULP non-associative rewrite firewall (rejecting fp-reassociate-reduction
;; and unguarded-fma-contraction) and strict max-candidates truncation (0 and 1).
(def (run-zero-ulp-rewrite-rejection-and-hardware-envelope-probe!)
  (let* ((plan0 (persistent-megakernel-egraph-plan '(2 3 4) 0))
         (plan1 (persistent-megakernel-egraph-plan '(2 3 4) 1))
         (adm   (aref plan1 'egraph-admitted))
         (rej   (aref plan1 'egraph-rejected)))
    (assert-eq! 'max-cands-0 (aref plan0 'candidate-k-list) '())
    (assert-eq! 'max-cands-1 (aref plan1 'candidate-k-list) '(2))
    (assert-eq! 'fused-plan (aref plan1 'egraph-fused-plan?) #t)
    (assert-eq! 'cps-admitted (aref plan1 'cps-plan-admitted?) #t)
    (assert-eq! 'admit-soa (and (memq 'soa-coalesced-load adm) #t) #t)
    (assert-eq! 'admit-fuse (and (memq 'fuse-rmsnorm-into-ordered-mma adm) #t) #t)
    (assert-eq! 'reject-fp-reassoc (and (memq 'fp-reassociate-reduction rej) #t) #t)
    (assert-eq! 'reject-unguarded-fma (and (memq 'unguarded-fma-contraction rej) #t) #t)
    (assert-eq! 'canon-max-0
      (persistent-megakernel-canonicalize-candidates '((direct-proj 256 4)) 0 8260) '())
    (assert-eq! 'canon-max-1
      (persistent-megakernel-canonicalize-candidates '((direct-proj 256 4) (full-pvm 128 2)) 1 8260)
      '((direct-proj 256 4)))
    (assert-eq! 'winner-better-faster
      (persistent-megakernel-winner-better? #t 4.0 8.0) #t)
    (assert-eq! 'winner-better-slower
      (persistent-megakernel-winner-better? #t 9.0 8.0) #f)
    (assert-eq! 'speedup-winner-positive
      (fl> (persistent-megakernel-compute-speedup 2 10.0 5.0) 1.5) #t)
    (assert-eq! 'speedup-no-winner-unity
      (fl= (persistent-megakernel-compute-speedup #f 10.0 5.0) 1.0) #t))
  (displayln "[REFUTE-PROBE] kind=fault id=prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope"))

(def (main . args)
  (when (null? args)
    (fail! "usage: prewarm-egraph-autolock-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-occupancy-overflow-sram-ceiling-and-dedup-probe!)
  (run-zero-ulp-rewrite-rejection-and-hardware-envelope-probe!)
  (displayln "CONFORMANCE-OK"))
