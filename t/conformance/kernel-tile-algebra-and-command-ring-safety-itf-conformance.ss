;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/kernel_tile_algebra_and_command_ring_safety_spec.qnt` and
;;; Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/kernel-tile-algebra-and-command-ring-safety-attack.json`
;;; directly to REAL production modules:
;;;   - `kernel/s-tile-lang/contract.ss`
;;;   - `kernel/ring-buffer/objects.ss`

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/kernel/s-tile-lang/contract
        :tao3k/kontinuum/kernel/ring-buffer/objects)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (replay-backward-attack-trace! root)
  (let* ((ring  (create-command-ring 4))
         (steps (jlist (jref root "steps")))
         (ov    0))
    (for-each
      (lambda (step)
        (let* ((st    (jref step "state"))
               (c-hd  (jint (jref st "ringHead")))
               (c-ov  (jint (jref st "ringOverflowViolations"))))
          (let lp ()
            (when (fx< (command-ring-head ring) c-hd)
              (let ((ok? (ring-enqueue! ring +op-decode-step+ 1 1)))
                (if ok?
                  (lp)
                  (void)))))
          (when (fx> (fx- (command-ring-head ring) (command-ring-tail ring)) 4)
            (set! ov (fx+ ov 1)))
          (assert-eq! 'attack-ring-head (command-ring-head ring) c-hd)
          (assert-eq! 'attack-ring-overflow ov c-ov)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((ring     (create-command-ring 4))
            (expected '())
            (deq-cnt  0)
            (tile-cnt 0)
            (states   (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (q-hd   (jint (jref st "ringHead")))
                  (q-tl   (jint (jref st "ringTail")))
                  (q-ep   (jint (jref st "epoch")))
                  (q-deq  (jint (jref st "dequeuedCount")))
                  (q-tile (jint (jref st "tileChecks")))
                  (q-ov   (jint (jref st "ringOverflowViolations")))
                  (q-uv   (jint (jref st "ringUnderflowViolations")))
                  (q-tb   (jint (jref st "tileBudgetViolations"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "ring-enqueue")
                (let* ((ep  (ring-current-epoch ring))
                       (ok? (ring-enqueue! ring +op-decode-step+ 10 20)))
                  (when ok?
                    (set! expected (append expected (list (+ +op-decode-step+ ep 10 20)))))))
               ((string=? act "ring-dequeue")
                (let ((cs (ring-dequeue-checksum! ring)))
                  (if (null? expected)
                    (assert-eq! 'itf-empty-deq cs -1)
                    (begin
                      (assert-eq! 'itf-fifo-checksum cs (car expected))
                      (set! expected (cdr expected))
                      (set! deq-cnt (fx+ deq-cnt 1))))))
               ((string=? act "ring-epoch-fence")
                (ring-epoch-fence! ring))
               ((string=? act "tile-check-fp32")
                (let ((sram (compute-tile-sram-bytes 'compact-sram-mma 32 32 32 4 1 2))
                      (live (compute-live-mma-accumulators 'compact-sram-mma 32 32 2 1 8 8 'fp32-zero-ulp)))
                  (assert-eq! 'itf-fp32-sram sram 4608)
                  (assert-eq! 'itf-fp32-live live 8)
                  (set! tile-cnt (fx+ tile-cnt 1))))
               ((string=? act "tile-check-fp16")
                (let ((sram (compute-tile-sram-bytes 'coalesced-narrow-mma 32 32 32 4 1 2))
                      (live (compute-live-mma-accumulators 'coalesced-narrow-mma 32 32 2 2 8 8 'fp16-high-throughput)))
                  (assert-eq! 'itf-fp16-sram sram 4608)
                  (assert-eq! 'itf-fp16-live live 8)
                  (set! tile-cnt (fx+ tile-cnt 1)))))
              (assert-eq! 'itf-head (command-ring-head ring) q-hd)
              (assert-eq! 'itf-tail (command-ring-tail ring) q-tl)
              (assert-eq! 'itf-epoch (ring-current-epoch ring) q-ep)
              (assert-eq! 'itf-deq deq-cnt q-deq)
              (assert-eq! 'itf-tile tile-cnt q-tile)
              (assert-eq! 'itf-zero-ov 0 q-ov)
              (assert-eq! 'itf-zero-uv 0 q-uv)
              (assert-eq! 'itf-zero-tb 0 q-tb)))
          states)))))

(def (probe-boundary-tile-and-ring!)
  ;; 1. Tile geometry algebra: all families, bank padding, staged weights, FP32 vs FP16 ceil
  (assert-eq! 'sram-compact-2w
              (compute-tile-sram-bytes 'compact-sram-mma 16 32 32 4 2 2)
              (fx* (fx+ 16 64) (fx* 36 2)))
  (assert-eq! 'sram-half-staging
              (compute-tile-sram-bytes 'bank-free-half-staging-simd 16 32 32 4 1 2)
              (fx* 16 (fx* 36 2)))
  (assert-eq! 'sram-ternary-lut
              (compute-tile-sram-bytes 'ternary-lut-simd 16 32 32 0 1 2)
              2560)
  (assert-eq! 'sram-register-gemv-zero
              (compute-tile-sram-bytes 'zero-shift-hoisted-gemv 16 32 32 0 1 2)
              0)

  ;; Live MMA accumulator ceil division: non-multiple tile-m/n & odd fp16 tiles
  (assert-eq! 'mma-ceil-nonmult
              (compute-live-mma-accumulators 'compact-sram-mma 9 9 3 1 8 8 'fp32-zero-ulp)
              2) ; ceil(9/8)=2, 2*2=4 tiles, ceil(4/3)=2
  (assert-eq! 'mma-fp16-odd-ceil
              (compute-live-mma-accumulators 'coalesced-narrow-mma 8 8 1 1 8 8 'fp16-high-throughput)
              1) ; raw=1 -> (1+1)/2 = 1
  (assert-eq! 'mma-fp16-3-tiles
              (compute-live-mma-accumulators 'compact-sram-mma 24 8 1 1 8 8 'fp16-high-throughput)
              2) ; raw=3 -> (3+1)/2 = 2
  (assert-eq! 'mma-non-mma-zero
              (compute-live-mma-accumulators 'ternary-lut-simd 32 32 4 1 8 8 'fp32-zero-ulp)
              0)

  ;; Algebraic smart constructor populates exact sram-bytes & live-mma-accumulators
  (let ((desc (make-algebraic-tile-descriptor
                'gemm 'compact-q4 'compact-sram-mma 'linear 'q4_0 "pso_q4"
                32 32 32 128 bank-pad: 4 staged-weights: 2 warps-per-tg: 4)))
    (assert-eq! 'desc-sram (tile-kernel-descriptor-sram-bytes desc) 6912)
    (assert-eq! 'desc-live (tile-kernel-descriptor-live-mma-accumulators desc) 8)
    (assert-true! 'desc-struct (tile-kernel-descriptor? desc))
    (assert-true! 'desc-coherent (tile-kernel-descriptor-coherent? desc))
    (assert-true! 'plan-coherent
                  (tile-dispatch-plan-coherent?
                    (make-tile-dispatch-plan 'gemm 'compact-q4 "pso_q4" 32 1 128 12.5 32 6912 8)))
    (assert-true! 'plan-neg-rejected
                  (not (tile-dispatch-plan-coherent?
                         (make-tile-dispatch-plan 'gemm 'compact-q4 "pso_q4" 32 1 128 -1.0 32 6912 8))))
    (assert-true! 'desc-contract
                  (element? TileKernelDescriptorContract
                            (.o feature-name: 'gemm
                                implementation-name: 'compact-q4
                                family: 'compact-sram-mma
                                op-kind: 'linear
                                weight-dtype: 'q4_0
                                pso-name: "pso_q4"
                                tile-m: 16
                                tile-n: 16
                                tile-k: 16
                                tg-threads: 64
                                sram-bytes: 0
                                live-mma-accumulators: 0
                                accumulator-precision: 'fp32-zero-ulp
                                batch-coverage-mode: 'exact-single-pass)))
    (assert-false! 'desc-contract-neg-sram-rejected
                   (element? TileKernelDescriptorContract
                             (.o feature-name: 'gemm
                                 implementation-name: 'compact-q4
                                 family: 'compact-sram-mma
                                 op-kind: 'linear
                                 weight-dtype: 'q4_0
                                 pso-name: "pso_q4"
                                 tile-m: 16
                                 tile-n: 16
                                 tile-k: 16
                                 tg-threads: 64
                                 sram-bytes: -1
                                 live-mma-accumulators: 0
                                 accumulator-precision: 'fp32-zero-ulp
                                 batch-coverage-mode: 'exact-single-pass)))
    (assert-false! 'desc-contract-zero-tile-m-rejected
                   (element? TileKernelDescriptorContract
                             (.o feature-name: 'gemm
                                 implementation-name: 'compact-q4
                                 family: 'compact-sram-mma
                                 op-kind: 'linear
                                 weight-dtype: 'q4_0
                                 pso-name: "pso_q4"
                                 tile-m: 0
                                 tile-n: 16
                                 tile-k: 16
                                 tg-threads: 64
                                 sram-bytes: 0
                                 live-mma-accumulators: 0
                                 accumulator-precision: 'fp32-zero-ulp
                                 batch-coverage-mode: 'exact-single-pass))))

  ;; 2. Command ring validation: non-pow2 rejected, invalid u64 rejected, wrap-around exact
  (for-each
    (lambda (bad-cap)
      (let ((raised? #f))
        (with-catch (lambda (_e) (set! raised? #t))
                    (lambda () (create-command-ring bad-cap)))
        (assert-true! 'ring-non-pow2-rejected raised?)))
    '(0 -4 3 6))

  (let ((r (create-command-ring 4)))
    (assert-true! 'ring-type (element? CommandRingType r))
    (assert-eq! 'ring-init-epoch (command-ring-epoch r) 1)
    (assert-eq! 'ring-empty-dequeue (ring-dequeue-checksum! r) -1)
    (assert-false! 'ring-neg-opcode-rejected (ring-enqueue! r -1 0 0))
    (assert-false! 'ring-neg-cont-rejected   (ring-enqueue! r 1 -1 0))
    (assert-false! 'ring-neg-block-rejected  (ring-enqueue! r 1 0 -1))
    (assert-false! 'ring-u64-over-rejected   (ring-enqueue! r (+ #xFFFFFFFFFFFFFFFF 1) 0 0))
    ;; Fill 4 slots, 5th fails
    (assert-true!  'enq-0 (ring-enqueue! r +op-decode-step+ 1 10))
    (assert-true!  'enq-1 (ring-enqueue! r +op-cow-fork+ 2 20))
    (assert-true!  'enq-2 (ring-enqueue! r +op-kv-offload+ 3 30))
    (assert-true!  'enq-3 (ring-enqueue! r +op-kv-prefetch+ 4 40))
    (assert-false! 'enq-full-rejected (ring-enqueue! r +op-decode-step+ 5 50))
    (assert-eq! 'fence-2 (ring-epoch-fence! r) 2)
    ;; Drain 2, enqueue 2 across power-of-two wrap boundary with new epoch=2
    (assert-eq! 'deq-0 (ring-dequeue-checksum! r) (+ 1 1 1 10))
    (assert-eq! 'deq-1 (ring-dequeue-checksum! r) (+ 2 1 2 20))
    (assert-true! 'enq-wrap-4 (ring-enqueue! r 1 5 50))
    (assert-true! 'enq-wrap-5 (ring-enqueue! r 2 6 60))
    (assert-eq! 'deq-2 (ring-dequeue-checksum! r) (+ 3 1 3 30))
    (assert-eq! 'deq-3 (ring-dequeue-checksum! r) (+ 4 1 4 40))
    (assert-eq! 'deq-4 (ring-dequeue-checksum! r) (+ 1 2 5 50))
    (assert-eq! 'deq-5 (ring-dequeue-checksum! r) (+ 2 2 6 60))
    (assert-eq! 'deq-empty-after (ring-dequeue-checksum! r) -1))

  ;; 3. Benchmark helper sanity
  (let ((b (benchmark-ring-throughput 200)))
    (assert-eq! 'bench-ops (cdr (assq 'ops b)) 200)
    (assert-true! 'bench-pos (cdr (assq 'checksum-positive? b)))))

(def (probe-concurrency-spsc-ring-storm!)
  (let* ((ring (create-command-ring 64))
         (n    1000)
         (expected-sum 0)
         (actual-sum   0))
    (let lp ((i 0))
      (when (fx< i n)
        (set! expected-sum (+ expected-sum (+ +op-decode-step+ 1 i (fx* i 3))))
        (lp (fx+ i 1))))
    (let ((prod (spawn
                  (lambda ()
                    (let lp ((i 0))
                      (when (fx< i n)
                        (if (ring-enqueue! ring +op-decode-step+ i (fx* i 3))
                          (lp (fx+ i 1))
                          (begin (thread-yield!) (lp i))))))))
          (cons-th (spawn
                     (lambda ()
                       (let lp ((seen 0) (acc 0))
                         (if (fx>= seen n)
                           (set! actual-sum acc)
                           (let ((v (ring-dequeue-checksum! ring)))
                             (if (fx= v -1)
                               (begin (thread-yield!) (lp seen acc))
                               (lp (fx+ seen 1) (+ acc v))))))))))
      (host-thread-join! prod)
      (host-thread-join! cons-th)
      (assert-eq! 'spsc-storm-exact-checksum-sum actual-sum expected-sum)
      (assert-eq! 'spsc-storm-head-eq-n (command-ring-head ring) n)
      (assert-eq! 'spsc-storm-tail-eq-n (command-ring-tail ring) n))))

(def (main . args)
  (when (null? args)
    (error "usage: gxi kernel-tile-algebra-and-command-ring-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-tile-and-ring!)
  (emit-refute-probe! "boundary" "kernel-tile-algebra-and-command-ring-safety:tile-sram-mma-and-ring-bounds")
  (probe-concurrency-spsc-ring-storm!)
  (emit-refute-probe! "concurrency" "kernel-tile-algebra-and-command-ring-safety:concurrent-spsc-ring-checksum-storm"))
