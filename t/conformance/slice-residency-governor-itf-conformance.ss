;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/slice_residency_governor_spec.qnt` directly to the REAL
;;; production Gerbil module:
;;;   - `std/lease/slice-residency-governor.ss`

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/lease/slice-residency-governor)

(include "itf-harness.ss")

(def (jbool st key)
  (if (jref st key) #t #f))

(def (expected-slice-mode admit-gpu? lvl mem-admit?)
  (cond
   ((or (not admit-gpu?) (not mem-admit?) (>= lvl 3)) 'fail-closed-deny)
   ((>= lvl 2) 'offload-reclaim-only)
   ((= lvl 1)  'pressure-contracted)
   (else       'adaptive-pareto)))

(def (replay-backward-attack-trace! root)
  (let ((steps (let ((s (jref root "steps"))) (if (vector? s) (vector->list s) s))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (lvl     (jint (jref st "pressureLevel")))
               (claimed (jint (jref st "sramBytes"))))
          (when (>= lvl 3)
            (assert-eq! 'backward-attack-critical-sram-zero-clamp
              (slice-residency-kv-slice-cap 32768 #t lvl #t) claimed))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (call-with-input-file path read-all-as-string))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (let ((s (jref root "states"))) (if (vector? s) (vector->list s) s))))
        (let lp ((rest states) (prev-slice-active #f) (idx 0))
          (when (pair? rest)
            (let* ((st        (car rest))
                   (b-open?   (jbool st "breakerOpen"))
                   (admit?    (not b-open?))
                   (lvl       (jint (jref st "pressureLevel")))
                   (mem?      (jbool st "memAdmit"))
                   (s-active? (jbool st "sliceActive"))
                   (seg-ok?   (slice-residency-segment-admissible? admit? lvl mem?)))
              (assert-eq! 'mode-match
                (classify-slice-residency-mode admit? lvl mem? #f)
                (expected-slice-mode admit? lvl mem?))
              (assert-eq! 'l0-mode-top
                (classify-slice-residency-mode admit? lvl mem? #t)
                'l0-zero-gpu-relief)
              (assert-eq! 'seg-admissible seg-ok? (and admit? mem? (< lvl 3)))
              (assert-eq! 'lookahead-admissible
                (slice-residency-lookahead-prefetch-admissible? admit? lvl mem?)
                (and admit? mem? (< lvl 2)))
              (assert-eq! 'kv-restore-admissible
                (slice-residency-kv-restore-admissible? admit? lvl mem?)
                (and admit? mem? (< lvl 3)))
              (assert-eq! 'kv-offload-always-open
                (slice-residency-kv-offload-admissible? admit? lvl mem?)
                #t)
              (assert-eq! 'kdt-sweep-admissible
                (slice-residency-kdt-sweep-admissible? admit? lvl mem?)
                (and admit? mem? (< lvl 2)))
              (assert-eq! 'credit-admissible
                (slice-residency-credit-admissible? admit? lvl mem?)
                (and admit? mem? (< lvl 3)))
              (assert-eq! 'bg-vsync-admissible
                (slice-residency-bg-vsync-admissible? admit? lvl mem? 0)
                (and admit? mem? (< lvl 2)))
              (assert-eq! 'l0-relief-always-open
                (slice-residency-l0-short-circuit-admissible? admit? lvl mem?)
                #t)
              (assert-eq! 'distill-admissible
                (slice-residency-distill-admissible? admit? lvl mem?)
                (and admit? mem? (< lvl 2)))
              ;; Starting a new slice MUST be gated by segment admissibility (kills Quint `if (true)` fault!)
              (when (and (not prev-slice-active) s-active?)
                (assert-eq! 'slice-start-gated seg-ok? #t))
              ;; Zero post-trip violation counters + credit conservation + 0-ULP custody
              (assert-eq! 'no-post-trip-slice (jint (jref st "postTripSliceExecs")) 0)
              (assert-eq! 'no-post-trip-lookahead (jint (jref st "postTripLookaheadExecs")) 0)
              (assert-eq! 'no-post-trip-restore (jint (jref st "postTripRestoreCopies")) 0)
              (assert-eq! 'no-post-trip-spec (jint (jref st "postTripSpecSubmits")) 0)
              (assert-eq! 'no-post-trip-kdt (jint (jref st "postTripKdtSweeps")) 0)
              (assert-eq! 'no-post-trip-credit (jint (jref st "postTripCreditAdmits")) 0)
              (assert-eq! 'no-post-trip-bg-vsync (jint (jref st "postTripBgVsyncGrants")) 0)
              (assert-eq! 'no-post-trip-distill (jint (jref st "postTripDistillRuns")) 0)
              (assert-eq! 'kdt-0ulp (jbool st "kdtAll0Ulp") #t)
              (assert-eq! 'credit-conservation
                (+ (jint (jref st "creditLeased")) (jint (jref st "creditFree")))
                4)
              (lp (cdr rest) s-active? (+ idx 1)))))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): active footprint positive guard, mode lattice, caps, and horizon probe
  (unwind-protect
    (begin
      (slice-residency-set-active-footprint-bytes! 40000000)
      (assert-eq! 'footprint-pos (slice-residency-active-footprint-bytes) 40000000)
      (slice-residency-set-active-footprint-bytes! 0)
      (assert-eq! 'footprint-zero-default (slice-residency-active-footprint-bytes) +srg-default-active-footprint-bytes+)
      (slice-residency-set-active-footprint-bytes! -10)
      (assert-eq! 'footprint-neg-default (slice-residency-active-footprint-bytes) +srg-default-active-footprint-bytes+)
      (assert-eq! 'avoided-dram-default (slice-residency-avoided-dram-bytes 0 100) (+ +srg-default-active-footprint-bytes+ 400))
      (assert-eq! 'avoided-dram-explicit (slice-residency-avoided-dram-bytes 2000000 100) 2000400)
      (assert-eq! 'kv-slice-cap-levels
        (list (slice-residency-kv-slice-cap 192 #t 0 #t)
              (slice-residency-kv-slice-cap 192 #t 1 #t)
              (slice-residency-kv-slice-cap 192 #t 2 #t)
              (slice-residency-kv-slice-cap 192 #t 3 #t))
        '(192 96 32 0))
      (assert-eq! 'kv-offload-cap-levels
        (list (slice-residency-kv-offload-cap 128 0)
              (slice-residency-kv-offload-cap 128 2))
        '(128 64))
      (assert-eq! 'victim-horizon-levels
        (list (slice-residency-victim-horizon-ms 2000 #t 0)
              (slice-residency-victim-horizon-ms 2000 #t 1)
              (slice-residency-victim-horizon-ms 2000 #t 2)
              (slice-residency-victim-horizon-ms 2000 #t 3))
        '(2000 3000 4000 5000))
      (assert-eq! 'spec-verify-cap-levels
        (list (slice-residency-spec-verify-cap 8 #t 0 #t)
              (slice-residency-spec-verify-cap 8 #t 1 #t)
              (slice-residency-spec-verify-cap 8 #t 2 #t)
              (slice-residency-spec-verify-cap 8 #t 3 #t))
        '(8 2 0 -1))
      (assert-eq! 'worker-fanout-levels
        (list (slice-residency-worker-fanout 8 #t 0 #t)
              (slice-residency-worker-fanout 8 #t 1 #t)
              (slice-residency-worker-fanout 8 #t 2 #t))
        '(8 2 1))
      (assert-eq! 'kdt-sram-levels
        (list (slice-residency-kdt-sram-ceiling 32768 #t 0 #t)
              (slice-residency-kdt-sram-ceiling 32768 #t 1 #t)
              (slice-residency-kdt-sram-ceiling 32768 #t 2 #t)
              (slice-residency-kdt-sram-ceiling 32768 #t 3 #t))
        '(32768 24576 16384 0))
      (assert-eq! 'bg-vsync-fg-blocks (slice-residency-bg-vsync-admissible? #t 0 #t 1) #f)
      ;; Horizon probe registration and fail-closed on exception
      (slice-residency-register-horizon-probe! (lambda () (values #t 2 #t)))
      (let-values (((a p m) (slice-residency-state)))
        (assert-eq! 'probe-live (list a p m) '(#t 2 #t)))
      (slice-residency-register-horizon-probe! (lambda () (error "probe-fault")))
      (let-values (((a p m) (slice-residency-state)))
        (assert-eq! 'probe-fail-closed (list a p m) '(#f 3 #f))))
    (begin
      (slice-residency-register-horizon-probe! #f)
      (slice-residency-set-active-footprint-bytes! +srg-default-active-footprint-bytes+)))
  (emit-refute-probe! "boundary" "slice-residency-governor:footprint-guard-mode-lattice-and-caps")

  ;; Probe 2 (concurrency): 4 concurrent threads hammering a fresh SliceResidencyGovernor's 9 counters
  (let* ((gov (make-slice-residency-governor))
         (ts  (map (lambda (_tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 50)
                             (.call gov record-slice-deny!)
                             (.call gov record-lookahead-skip!)
                             (.call gov record-kv-restore-deny!)
                             (.call gov record-spec-verify-deny!)
                             (.call gov record-kdt-sweep-deny!)
                             (.call gov record-credit-deny!)
                             (.call gov record-bg-vsync-deny!)
                             (.call gov record-distill-skip!)
                             (.call gov record-l0-relief-hit!)
                             (lp (+ i 1)))))))
                   '(0 1 2 3))))
    (assert-eq! 'gov-pred (slice-residency-governor? gov) #t)
    (for-each thread-join! ts)
    (let ((tel (.call gov snapshot-telemetry)))
      (for-each
        (lambda (k) (assert-eq! k (cdr (assq k tel)) 200))
        '(slice-denials lookahead-skips kv-restore-denials spec-verify-denials
          kdt-sweep-denials credit-denials bg-vsync-denials distill-skips l0-relief-hits)))
    (.call gov reset-telemetry!)
    (assert-eq! 'gov-reset-zero (cdr (assq 'slice-denials (.call gov snapshot-telemetry))) 0))
  (emit-refute-probe! "concurrency" "slice-residency-governor:concurrent-telemetry-and-horizon-probe-swap"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
