;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared formatting, timing, wave execution, OS-thread histogram, and host
;;; hardware topology helpers used across Kontinuum's SMP & Metal benchmarks.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi)

(export now-s
        fmt-fixed
        backend-name
        with-finally
        coalesced-wave-step!
        exec-wave!
        make-proc-hist
        current-proc-slot
        proc-hist-count-active
        probe-host-hardware
        hw-ref
        read-gc-stats)

(def (now-s) (##current-time-point))

(def (fmt-fixed x digits)
  (let* ((scale (expt 10 digits))
         (scaled (inexact->exact (round (* x scale))))
         (whole (quotient scaled scale))
         (frac (abs (remainder scaled scale)))
         (frac-str (number->string frac))
         (pad (make-string (max 0 (- digits (string-length frac-str))) #\0)))
    (string-append (number->string whole) "." pad frac-str)))

(def (backend-name code)
  (backend-name-of code))

;;; Suspension-transparent cleanup helper (does not fire on Fiber yield/perform).
(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

;;; Execute one coalesced AMX decode step across a vector of (seq . tok) pairs.
(def (coalesced-wave-step! model bctx seqs toks pos det-gemm)
  (let ((n (vector-length seqs)))
    (c-kont-batch-reset bctx)
    (let push ((i 0))
      (when (fx< i n)
        (c-kont-batch-push-unmasked bctx (vector-ref seqs i) pos (vector-ref toks i))
        (push (fx+ i 1))))
    (c-kont-batch-exec model bctx det-gemm)
    (let ((out (make-vector n 0)))
      (let pull ((i 0))
        (when (fx< i n)
          (vector-set! out i (c-kont-batch-result-token bctx i))
          (pull (fx+ i 1))))
      out)))

;;; Execute one coalesced wave on either the accelerator engine or CPU AMX.
(def (exec-wave! model engine bctx seqs toks pos use-accel? det-gemm)
  (let ((n (vector-length seqs)))
    (c-kont-batch-reset bctx)
    (let push ((i 0))
      (when (fx< i n)
        (c-kont-batch-push-unmasked bctx (vector-ref seqs i) pos (vector-ref toks i))
        (push (fx+ i 1))))
    (if use-accel?
      (let ((r (c-kont-engine-batch-exec engine bctx det-gemm 1)))
        (unless (fx= r n) (error "Engine batch exec failed" r n)))
      (let ((r (c-kont-batch-exec model bctx det-gemm)))
        (unless (fx= r n) (error "CPU batch exec failed" r n))))
    (let ((out (make-vector n 0)))
      (let pull ((i 0))
        (when (fx< i n)
          (vector-set! out i (c-kont-batch-result-token bctx i))
          (pull (fx+ i 1))))
      out)))

(def (make-proc-hist max-procs)
  (let ((v (make-vector max-procs #f)))
    (let loop ((i 0))
      (when (fx< i max-procs)
        (vector-set! v i (make-atomic-fxbox 0))
        (loop (fx+ i 1))))
    v))

(def (current-proc-slot max-p)
  (fxmodulo (eq?-hash (current-thread)) max-p))

(def (proc-hist-count-active hist-vec)
  (let ((n (vector-length hist-vec)))
    (let loop ((i 0) (active 0))
      (if (fx< i n)
        (loop (fx+ i 1)
              (if (fx> (atomic-fxbox-ref (vector-ref hist-vec i) (memory-order acquire)) 0)
                (fx+ active 1)
                active))
        active))))

;;; Probe live host hardware topology via native C11 sysctl/sysconf + Metal queries.
(def (probe-host-hardware)
  (let* ((p-cores (max 1 (host-hw-pcore-count)))
         (e-cores (max 0 (host-hw-ecore-count)))
         (total-cores (max p-cores (host-hw-total-cores)))
         (ram-mb (max 512 (host-hw-ram-mb)))
         (cacheline (max 32 (host-hw-cacheline-bytes)))
         (l2-kb (max 256 (host-hw-l2-cache-kb)))
         (vm-procs (##current-vm-processor-count))
         (gpu-mb (if (= (host-backend-kind) 1) (quotient (* ram-mb 3) 4) ram-mb)))
    `((p-cores . ,p-cores)
      (e-cores . ,e-cores)
      (total-cores . ,total-cores)
      (vm-procs . ,vm-procs)
      (ram-mb . ,ram-mb)
      (cacheline-bytes . ,cacheline)
      (l2-cache-kb . ,l2-kb)
      (gpu-working-set-mb . ,gpu-mb))))

(def (hw-ref hw key)
  (let ((p (assq key hw)))
    (if p (cdr p) 0)))

;;; Capture Gambit runtime statistics (user, sys, gc-real, nb-gc) for scaling diagnostics.
(def (read-gc-stats)
  (let ((st (##process-statistics)))
    (list (f64vector-ref st 0)   ;; user-s
          (f64vector-ref st 1)   ;; sys-s
          (f64vector-ref st 5)   ;; gc-real-s
          (inexact->exact (round (f64vector-ref st 6)))))) ;; nb-gc
