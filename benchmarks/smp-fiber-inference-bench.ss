;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kontinuum Phase-1B True-SMP Multi-Core Fiber / Actor / SRFI-226 / C11+Accelerate
;;; Executable Benchmark & Verification Suite.
;;;
;;; Compiled AOT (`gxc -O -exe`) with true-SMP Gerbil and executed with `-:p12`
;;; across Apple Silicon / multi-core hosts:
;;;   1. 100,000 Structured Inference Fibers + C11 Atomic COW KV Slabs + Zero-Leak Cancel
;;;   2. Native SRFI-226 Delimited Continuation Multi-Shot Fork + Lexa O(1) Capabilities
;;;   3. Zero-Bridge-Thread Sharded Fiber <-> Actor Non-Blocking Tool-Call RPC Storm
;;;   4. 12-Core Parallel Lock-Free Per-Worker C11 SPSC Command Ring FFI Throughput
;;;   5. 12-Core Parallel Multi-Layer Transformer Decode over Shared COW KV Slabs
;;;      (Apple Accelerate AMX BLAS + Zero-Copy Grammar Bitmasking + 0 ULP Invariance)

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :std/actor
        :kontinuum-native/kontinuum-ffi)
(export main)

(def proto:/kont-tool-rpc "/tao3k/kontinuum/tool-rpc/v1")

(def (now-s)
  (##current-time-point))

(def (fmt-fixed x digits)
  (let* ((scale (expt 10 digits))
         (scaled (inexact->exact (round (* x scale))))
         (whole (quotient scaled scale))
         (frac (abs (remainder scaled scale)))
         (frac-str (number->string frac))
         (pad (make-string (max 0 (- digits (string-length frac-str))) #\0)))
    (string-append (number->string whole) "." pad frac-str)))

(def (backend-name code)
  (case code
    ((0) "cpu-c11")
    ((1) "cpu-accelerate-amx")
    ((2) "metal")
    ((3) "cuda-vmm")
    (else "unknown")))

;;; Exception-safe cleanup helper that does NOT fire on delimited-continuation
;;; suspension (`fiber-yield` / `perform` / `fiber-actor-call`), avoiding the
;;; `dynamic-wind` double-free hazard when fibers suspend and resume.
(def (with-finally cleanup thunk)
  (let ((res
         (with-catch
           (lambda (e)
             (cleanup)
             (raise e))
           thunk)))
    (cleanup)
    res))

;;; -------------------------------------------------------------------------
;;; 1. 100,000 Structured Inference Fibers + C11 Atomic COW KV Arena + Cancel
;;; -------------------------------------------------------------------------
(def (bench-100k-cow-fibers workers)
  (let* ((nurseries 100)
         (per-nursery 1000)
         (total-fibers (* nurseries per-nursery))
         (arena (c-kont-arena-create 4096 256))
         (root (c-kont-seq-create arena 8))
         (completed (make-atomic-fxbox 0))
         (t0 (now-s)))
    (c-kont-seq-append-new-block root)
    (run-fibers
     (lambda ()
       (let nloop ((ni 0))
         (when (fx< ni nurseries)
           (with-nursery
            (lambda (n)
              (let floop ((fi 0))
                (when (fx< fi per-nursery)
                  (fiber-spawn
                   (lambda ()
                     (let ((seq (c-kont-seq-fork root)))
                       (with-finally
                         (lambda () (c-kont-seq-release-all seq))
                         (lambda ()
                           (c-kont-seq-append-new-block seq)
                           (fiber-yield)
                           (atomic-fxbox-fetch-add! completed 1 (memory-order relaxed))))))
                   n)
                  (floop (fx+ fi 1))))))
           (nloop (fx+ ni 1)))))
     workers: workers)
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (rate (/ (exact->inexact total-fibers) elapsed))
           (live-with-root (c-kont-arena-live-blocks arena)))
      ;; Cooperative nursery cancellation across 2,000 concurrent fibers
      (let ((cancel-seen (make-atomic-fxbox 0)))
        (run-fibers
         (lambda ()
           (with-nursery
            (lambda (n)
              (let cloop ((i 0))
                (when (fx< i 2000)
                  (let ((fid i))
                    (fiber-spawn
                     (lambda ()
                       (let ((seq (c-kont-seq-fork root)))
                         (with-finally
                           (lambda () (c-kont-seq-release-all seq))
                           (lambda ()
                             (when (fx= fid 50)
                               (nursery-cancel! n))
                             (fiber-yield)
                             (when (nursery-cancelled? n)
                               (atomic-fxbox-fetch-add! cancel-seen 1 (memory-order relaxed)))))))
                     n))
                  (cloop (fx+ i 1)))))))
         workers: workers)
        (c-kont-seq-release-all root)
        (let ((live-after (c-kont-arena-live-blocks arena))
              (done-count (atomic-fxbox-ref completed (memory-order acquire)))
              (cancel-count (atomic-fxbox-ref cancel-seen (memory-order acquire))))
          (c-kont-arena-destroy arena)
          (unless (and (fx= done-count total-fibers)
                       (fx= live-with-root 1)
                       (fx= live-after 0)
                       (fx> cancel-count 0))
            (error "Workload 1 invariant failed" done-count live-with-root live-after cancel-count))
          (displayln "  [1] 100k Structured COW Fibers (C11 arena):  "
                     (fmt-fixed (/ rate 1000.0) 1) " k fibers/sec ("
                     (fmt-fixed (* elapsed 1000.0) 1) " ms, cancel-reclaimed=" cancel-count
                     ", live-after=" live-after ", zero-leak=#t)"))))))

;;; -------------------------------------------------------------------------
;;; 2. Native SRFI-226 Multi-Shot Continuation Fork + Lexa O(1) Capability
;;; -------------------------------------------------------------------------
(def %eff-fork (make-effect 'kont-fork))

(def (bench-srfi226-and-lexa workers)
  ;; Part 2A: Native SRFI-226 multi-shot delimited continuation COW tree fork
  (let* ((arena (c-kont-arena-create 4096 256))
         (root (c-kont-seq-create arena 8))
         (trees 200)
         (leaf-count 0)
         (t0 (now-s)))
    (c-kont-seq-append-new-block root)
    (let tloop ((ti 0))
      (when (fx< ti trees)
        (let ((results
               (with-handler
                 (((%eff-fork k branches)
                   (apply append
                          (map (lambda (b)
                                 (let ((child (c-kont-seq-fork (car b))))
                                   (with-finally
                                     (lambda () (c-kont-seq-release-all child))
                                     (lambda ()
                                       (c-kont-seq-append-new-block child)
                                       (resume-multishot k (cons child (cdr b)))))))
                               branches)))
                  (return: (v) (list v)))
                 (let* ((b1 (perform %eff-fork (list (cons root 1) (cons root 2) (cons root 3) (cons root 4))))
                        (b2 (perform %eff-fork (list (cons (car b1) 10) (cons (car b1) 20)
                                                     (cons (car b1) 30) (cons (car b1) 40)))))
                   (fx+ (cdr b1) (cdr b2))))))
          (set! leaf-count (fx+ leaf-count (length results))))
        (tloop (fx+ ti 1))))
    (c-kont-seq-release-all root)
    (let* ((elapsed-tree (max 0.000001 (- (now-s) t0)))
           (live-after (c-kont-arena-live-blocks arena))
           (us-per-leaf (/ (* elapsed-tree 1000000.0) (exact->inexact leaf-count))))
      (c-kont-arena-destroy arena)
      ;; Part 2B: Multi-core Lexa O(1) tail capability token-dispatch fast path
      (let* ((ops-per-worker 500000)
             (total-cap-ops (* workers ops-per-worker))
             (cap-sum (make-atomic-fxbox 0))
             (t1 (now-s)))
        (run-fibers
         (lambda ()
           (with-nursery
            (lambda (n)
              (let wloop ((wi 0))
                (when (fx< wi workers)
                  (fiber-spawn
                   (lambda ()
                     (call-with-tail-capability
                       (lambda (tok) (fxand (fx+ tok 7) 63))
                       (lambda (dispatch-cap)
                         (let iloop ((i 0) (acc 0))
                           (if (fx< i ops-per-worker)
                             (iloop (fx+ i 1) (fx+ acc (perform-cap dispatch-cap i)))
                             (atomic-fxbox-fetch-add! cap-sum acc (memory-order relaxed)))))))
                   n)
                  (wloop (fx+ wi 1)))))))
         workers: workers)
        (let* ((elapsed-cap (max 0.000001 (- (now-s) t1)))
               (cap-mops (/ (/ (exact->inexact total-cap-ops) 1000000.0) elapsed-cap)))
          (unless (and (fx= leaf-count (* trees 16)) (fx= live-after 0)
                       (fx> (atomic-fxbox-ref cap-sum (memory-order acquire)) 0))
            (error "Workload 2 invariant failed" leaf-count live-after))
          (displayln "  [2] SRFI-226 Multi-Shot COW Tree (3,200 leaves): "
                     (fmt-fixed us-per-leaf 2) " us/leaf (zero-leak=#t); "
                     "Lexa O(1) Cap (" workers "c): " (fmt-fixed cap-mops 2) " M ops/sec"))))))

;;; -------------------------------------------------------------------------
;;; 3. Zero-Bridge-Thread Sharded Fiber <-> Actor Non-Blocking Tool-Call RPC
;;; -------------------------------------------------------------------------
(def (bench-fiber-actor-rpc workers)
  (let* ((nservers workers)
         (num-fibers (* workers 200))
         (t0 (now-s))
         (result
          (with-actor-nursery
           (lambda (an)
             (let ((servers (make-vector nservers #f)))
               (let sloop ((sid 0))
                 (when (fx< sid nservers)
                   (vector-set! servers sid
                     (nursery-spawn-actor/name an (list 'tool-actor sid)
                       (lambda ()
                         (let serve ()
                           (<- protocol: proto:/kont-tool-rpc
                               (['tool-eval fid step]
                                (--> (fx+ (fx* fid 3) step))
                                (serve))
                               ('stop
                                (--> 'ok)))))))
                   (sloop (fx+ sid 1))))
               (let ((res
                      (run-fibers
                       (lambda ()
                         (let ((ok-count (make-atomic-fxbox 0))
                               (ctx-count (make-atomic-fxbox 0)))
                           (with-nursery
                            (lambda (fn)
                              (let floop ((i 0))
                                (when (fx< i num-fibers)
                                  (let ((fid i)
                                        (srv (vector-ref servers (fxmodulo i nservers))))
                                    (fiber-spawn
                                     (lambda ()
                                       (with-actor-context (list (cons 'cont-id fid))
                                         (lambda ()
                                           (let ((rep (fiber-actor-call srv ['tool-eval fid 7]
                                                                        proto:/kont-tool-rpc timeout: 10)))
                                             (when (fx= rep (fx+ (fx* fid 3) 7))
                                               (atomic-fxbox-fetch-add! ok-count 1 (memory-order relaxed)))
                                             (when (eqv? (actor-context-ref 'cont-id) fid)
                                               (atomic-fxbox-fetch-add! ctx-count 1 (memory-order relaxed)))))))
                                     fn))
                                  (floop (fx+ i 1))))))
                           (cons (atomic-fxbox-ref ok-count (memory-order acquire))
                                 (atomic-fxbox-ref ctx-count (memory-order acquire)))))
                       workers: workers)))
                 (actor-nursery-cancel! an)
                 res))))))
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (ok (car result))
           (ctx-ok (cdr result))
           (krpc (/ (/ (exact->inexact num-fibers) 1000.0) elapsed)))
      (unless (and (fx= ok num-fibers) (fx= ctx-ok num-fibers))
        (error "Workload 3 invariant failed" ok ctx-ok num-fibers))
      (displayln "  [3] Sharded Fiber <-> Actor Tool RPC (" num-fibers " fibers): "
                 (fmt-fixed krpc 1) " k RPC/sec (" (fmt-fixed (* elapsed 1000.0) 1)
                 " ms, SRFI-226 context preserved=" ctx-ok "/" num-fibers ")"))))

;;; -------------------------------------------------------------------------
;;; 4. 12-Core Parallel Lock-Free Per-Worker C11 SPSC Command Ring FFI
;;; -------------------------------------------------------------------------
(def (bench-multicore-c11-rings workers)
  (let* ((ops-per-worker 500000)
         (total-ops (* workers ops-per-worker))
         (rings (make-vector workers #f))
         (done (make-atomic-fxbox 0)))
    (let rinit ((i 0))
      (when (fx< i workers)
        (vector-set! rings i (c-kont-ring-create 1024))
        (rinit (fx+ i 1))))
    (let ((t0 (now-s)))
      (run-fibers
       (lambda ()
         (with-nursery
          (lambda (n)
            (let wloop ((wi 0))
              (when (fx< wi workers)
                (let ((ring (vector-ref rings wi))
                      (wid wi))
                  (fiber-spawn
                   (lambda ()
                     (let iloop ((i 0) (acc 0))
                       (if (fx< i ops-per-worker)
                         (begin
                           (c-kont-ring-enqueue ring 1 wid i)
                           (iloop (fx+ i 1) (fx+ acc (c-kont-ring-dequeue-checksum ring))))
                         (when (fx> acc 0)
                           (atomic-fxbox-fetch-add! done 1 (memory-order relaxed))))))
                   n))
                (wloop (fx+ wi 1)))))))
       workers: workers)
      (let* ((elapsed (max 0.000001 (- (now-s) t0)))
             (mops (/ (/ (exact->inexact total-ops) 1000000.0) elapsed))
             (ns-eff (/ (* elapsed 1000000000.0) (exact->inexact total-ops))))
        (let rfree ((i 0))
          (when (fx< i workers)
            (c-kont-ring-destroy (vector-ref rings i))
            (rfree (fx+ i 1))))
        (unless (fx= (atomic-fxbox-ref done (memory-order acquire)) workers)
          (error "Workload 4 invariant failed"))
        (displayln "  [4] " workers "-Core Parallel C11 Atomic Ring FFI (" total-ops " ops): "
                   (fmt-fixed mops 2) " M ops/sec (effective " (fmt-fixed ns-eff 2) " ns/op)")))))

;;; -------------------------------------------------------------------------
;;; 5. 12-Core Parallel Multi-Layer Transformer Decode over Shared COW KV Slabs
;;;    (Apple Accelerate AMX BLAS + Zero-Copy Grammar Bitmask + 0 ULP Invariance)
;;; -------------------------------------------------------------------------
(def (bench-multicore-cow-transformer workers)
  (let* ((n-layers 4)
         (hidden-dim 128)
         (n-heads 4)
         (n-kv-heads 2)
         (ffn-dim 256)
         (vocab-size 64)
         (tokens-per-block 8)
         (prefix-len 8)
         (decode-steps 16)
         (branches (* workers 8))
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tokens-per-block 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create (+ (* branches 4) 16) kv-bytes))
         (prefill-ctx (c-kont-decode-ctx-create model 64))
         (root (c-kont-seq-create arena 16))
         (batch-inv-ok? (= (c-kont-verify-batch-invariance-f32 1024 64) 1))
         (mask-errors (make-atomic-fxbox 0))
         (tok-count (make-atomic-fxbox 0)))
    ;; Shared prompt prefill (8 tokens -> 1 COW physical KV block shared across all branches!)
    (let prefill ((p 0) (tok 1))
      (when (fx< p prefix-len)
        (let ((nt (c-kont-model-decode-step model prefill-ctx root p tok 0)))
          (prefill (fx+ p 1) nt))))
    (let ((t0 (now-s)))
      (run-fibers
       (lambda ()
         (with-nursery
          (lambda (n)
            (let bloop ((b 0))
              (when (fx< b branches)
                (let* ((bid b)
                       (lo-tok (fx+ 2 (fx* (fxmodulo bid 8) 4)))
                       (hi-tok (fx+ lo-tok 1))
                       (mask (fx+ (arithmetic-shift 1 lo-tok)
                                  (arithmetic-shift 1 hi-tok))))
                  (fiber-spawn
                   (lambda ()
                     (let ((ctx (c-kont-decode-ctx-create model 64))
                           (seq (c-kont-seq-fork root)))
                       (with-finally
                         (lambda ()
                           (c-kont-seq-release-all seq)
                           (c-kont-decode-ctx-destroy ctx))
                         (lambda ()
                           (let dloop ((s 0) (cur-tok 1))
                             (when (fx< s decode-steps)
                               (let ((nt (c-kont-model-decode-step
                                           model ctx seq (fx+ prefix-len s) cur-tok mask)))
                                 (atomic-fxbox-fetch-add! tok-count 1 (memory-order relaxed))
                                 (unless (or (fx= nt lo-tok) (fx= nt hi-tok))
                                   (atomic-fxbox-fetch-add! mask-errors 1 (memory-order relaxed)))
                                 (dloop (fx+ s 1) nt))))))))
                   n))
                (bloop (fx+ b 1)))))))
       workers: workers)
      (let* ((elapsed (max 0.000001 (- (now-s) t0)))
             (total-toks (atomic-fxbox-ref tok-count (memory-order acquire)))
             (m-errs (atomic-fxbox-ref mask-errors (memory-order acquire)))
             (tok-per-sec (/ (exact->inexact total-toks) elapsed)))
        (c-kont-seq-release-all root)
        (let ((live-after (c-kont-arena-live-blocks arena)))
          (c-kont-decode-ctx-destroy prefill-ctx)
          (c-kont-arena-destroy arena)
          (c-kont-model-destroy model)
          (unless (and (fx= total-toks (* branches decode-steps))
                       (fx= m-errs 0)
                       (fx= live-after 0)
                       batch-inv-ok?)
            (error "Workload 5 invariant failed" total-toks m-errs live-after batch-inv-ok?))
          (displayln "  [5] " workers "-Core COW Transformer Decode (4L/128d, "
                     branches " branches x " decode-steps " tok = " total-toks " tok): "
                     (fmt-fixed tok-per-sec 1) " tok/sec (" (fmt-fixed (* elapsed 1000.0) 1)
                     " ms, mask-compliant=#t, 0-ULP-batch-inv=#t, zero-leak=#t)"))))))

(def (main . _args)
  (let* ((env-w (getenv "KONTINUUM_WORKERS" #f))
         (workers (or (and env-w (string->number env-w))
                      (##current-vm-processor-count)))
         (procs (##current-vm-processor-count))
         (backend (backend-name (c-kont-backend-kind))))
    (displayln "=== Kontinuum Phase-1B True-SMP Fiber / Actor / SRFI-226 + C11/Accelerate Benchmark ===")
    (displayln "  VM processors: " procs " | Active Fiber workers: " workers " | Native backend: " backend)
    (bench-100k-cow-fibers workers)
    (bench-srfi226-and-lexa workers)
    (bench-fiber-actor-rpc workers)
    (bench-multicore-c11-rings workers)
    (bench-multicore-cow-transformer workers)
    (displayln "=== Phase-1B True-SMP Benchmark PASS ===")))
