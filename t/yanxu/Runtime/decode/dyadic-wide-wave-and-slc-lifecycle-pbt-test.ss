;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon PBT Verification Suite for 100% Dyadic Wide-Wave Tape
;;; Caching, Hardware-Parametric Split-K Occupancy, Stage-Slot Disjointness,
;;; and Closed-Loop Zero-Bleed SLC Co-Router Lifecycle
;;; (`t/yanxu/Runtime/decode/dyadic-wide-wave-and-slc-lifecycle-pbt-test.ss`).
;;;
;;; Grounded in Lean 4 `DyadicWideWaveAndSlcLifecycleSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + 18 theorems + `[RED-NEG-DW-1..6]`):
;;;   1. `Q4_0_GPU` (`gpu-weight-arena.ss`) 100% dyadic tape caching across
;;;      `B = 8 -> 7 -> 6 -> 5` and `B = 4 -> 3` (`0` extra misses, exact patched
;;;      `B_imm` / `gx` / `gy` bytes in compiled tape, `[RED-NEG-DW-1]`).
;;;   2. `mimo-normalize-gdn-mask` bit-preservation & trailing-compaction
;;;      invariance (`#xFF` across `eff-K = 8..1` while preserving interior frozen
;;;      lane bits, `[RED-NEG-DW-2]`).
;;;   3. `stage-slot` (`toks-buf` vs `toks-buf-alt`) tape-cache key disjointness
;;;      in `graph-dispatch-encoder.ss` (`[RED-NEG-DW-3..4]`).
;;;   4. Hardware-parametric `mimo-sparse-topm-select-splits` power-of-2 bounds,
;;;      4K core saturation (`P = 8` on 19-core `base-tgs = 16`), and short-seq
;;;      clamping (`[RED-NEG-DW-5]`).
;;;   5. `C4RewriterStack.` closed-loop `c4-rewriter-stack-on-turn-reset!`
;;;      zero-bleed SLC ring clear & `c4-rewriter-stack-sync-hologram-after-prefill!`
;;;      Plane 0 coordinate upload (`[RED-NEG-DW-6]`).

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u32-le)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        :tao3k/kontinuum/runtime/wavefront/mimo-sparse-topm-driver
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack)

(export dyadic-wide-wave-and-slc-lifecycle-pbt-test)

(def (%make-synth-moe-prog)
  (let* ((prog  (gpu-prog-create #f 512))
         (ne    128)
         (tk    8)
         (h     256)
         (b-in  (gpu-prog-alloc-raw-buf! prog (* 16 h 4) 0))
         (b-ids (gpu-prog-alloc-raw-buf! prog (* 16 tk 4) 0))
         (b-w   (gpu-prog-alloc-raw-buf! prog (* 16 tk 4) 0))
         (b-tmp (gpu-prog-alloc-raw-buf! prog (* 16 ne 4) 0)))
    (gpu-prog-append-op! prog +mg-op-router-topk+
      (list b-in b-ids b-w b-tmp) '()
      (list h ne tk 0 0 0 0 0)
      (list 0 0 0 0))
    prog))

(def (%make-synth-rmsnorm-prog)
  (let* ((prog (gpu-prog-create #f 256))
         (h    128)
         (x-b  (gpu-prog-alloc-raw-buf! prog (* 16 h 4) 0))
         (y-b  (gpu-prog-alloc-raw-buf! prog (* 16 h 4) 0)))
    (gpu-prog-append-op! prog 1 ;; RMSNORM
      (list x-b y-b) '()
      (list h 0 0 0 0 0 0 0)
      (list #x3727C5AC 0 0 0))
    prog))

(def (%make-synth-q4-linear-prog (K : :fixnum := 256))
  (let* ((prog  (gpu-prog-create #f 256))
         (N     256)
         (x-b   (gpu-prog-alloc-raw-buf! prog (* 16 K 4) 0))
         (y-b   (gpu-prog-alloc-raw-buf! prog (* 16 N 4) 0))
         (w-bid (gpu-prog-alloc-raw-buf! prog (* 8 (quotient K 64) +q4gpu-tile-bytes+) 0))
         (sk-b  (gpu-prog-alloc-raw-buf! prog 1048576 0))
         (wmap  (make-hash-table-eqv)))
    (vector-set! (gpu-program-weight-dtypes prog) 0 +q4gpu-wire-dtype+)
    (set! (gpu-program-n-weights prog) 1)
    (hash-put! wmap 0 w-bid)
    (gpu-prog-append-op! prog +mg-op-linear+
      (list x-b y-b)
      '(0)
      (list N K 0 1 0 0 0 0)
      '(0.0 0.0 0.0 0.0))
    (values
      prog
      (make-q4gpu-weight-arena
        prog wmap 1 (* 8 (quotient K 64) +q4gpu-tile-bytes+) 0.0
        1 2 3 4 5 6 7 8 9 10 11 sk-b
        12 13 14 15 16 17 18 19 20 21 22 23 24
        (make-vector 1 #f) 0 0 0 0 1))))

(def dyadic-wide-wave-and-slc-lifecycle-pbt-test
  (test-suite "dyadic-wide-wave-and-slc-lifecycle-pbt"

    (test-case "1. Q4_0_GPU 100% dyadic tape caching across direct & Split-K B=8->7->6->5 & B=4->3 ([RED-NEG-DW-1])"
      ;; 1a. Direct linear (`K = 256`, 1 dispatch/op)
      (let-values (((prog arena) (%make-synth-q4-linear-prog 256)))
        (let ((tenc (make-metal-tape-encoder prog)))
          (try
            (check (> (q4gpu-weight-arena-n-tensors arena) 0) => #t)
            (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
            ;; Compile dyadic class 8 at B=8 -> 1 miss, then B=7, 6, 5 MUST ALL HIT!
            (let-values (((t8 nd8 _s8) (graph-tape-compile-or-patch-range! tenc 0 1 8 0 #t 0)))
              (check nd8 => 1)
              (check (u8-ref-u32-le t8 184) => 8)
              (let ((m0 (graph-tape-encoder-cache-misses tenc))
                    (h0 (graph-tape-encoder-cache-hits tenc)))
                (for-each
                  (lambda (B)
                    (let-values (((tb ndb _sb) (graph-tape-compile-or-patch-range! tenc 0 1 B 0 #t 0)))
                      (check ndb => 1)
                      (check (u8-ref-u32-le tb 184) => B)))
                  '(7 6 5))
                (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
                (check (- (graph-tape-encoder-cache-hits tenc) h0) => 3)))
            ;; Compile dyadic class 4 at B=4 -> 1 miss, then B=3 MUST HIT!
            (let-values (((t4 nd4 _s4) (graph-tape-compile-or-patch-range! tenc 0 1 4 0 #t 0)))
              (check nd4 => 1)
              (check (u8-ref-u32-le t4 184) => 4)
              (let ((m0 (graph-tape-encoder-cache-misses tenc))
                    (h0 (graph-tape-encoder-cache-hits tenc)))
                (let-values (((t3 nd3 _s3) (graph-tape-compile-or-patch-range! tenc 0 1 3 0 #t 0)))
                  (check nd3 => 1)
                  (check (u8-ref-u32-le t3 184) => 3)
                  (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
                  (check (- (graph-tape-encoder-cache-hits tenc) h0) => 1))))
            (finally
              (gpu-prog-close! prog)))))
      ;; 1b. Split-K tall-K (`K = 4096, N = 256`, 2 dispatches: `sk-pso` + `p-sk-red`)
      (let-values (((prog arena) (%make-synth-q4-linear-prog 4096)))
        (let ((tenc (make-metal-tape-encoder prog)))
          (try
            (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
            (let-values (((t8 nd8 _s8) (graph-tape-compile-or-patch-range! tenc 0 1 8 0 #t 0)))
              (check nd8 => 2)
              (check (u8-ref-u32-le t8 184) => 8)
              (check (u8-ref-u32-le t8 (+ 256 8)) => 8)     ;; gx = ceil(8*256/256) = 8
              (check (u8-ref-u32-le t8 (+ 256 180)) => 8)   ;; imm[1] = eff-b
              (let ((m0 (graph-tape-encoder-cache-misses tenc))
                    (h0 (graph-tape-encoder-cache-hits tenc)))
                (for-each
                  (lambda (B)
                    (let-values (((tb ndb _sb) (graph-tape-compile-or-patch-range! tenc 0 1 B 0 #t 0)))
                      (check ndb => 2)
                      (check (u8-ref-u32-le tb 184) => B)
                      (check (u8-ref-u32-le tb (+ 256 8)) => B)
                      (check (u8-ref-u32-le tb (+ 256 180)) => B)))
                  '(7 6 5))
                (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
                (check (- (graph-tape-encoder-cache-hits tenc) h0) => 3)))
            (finally
              (gpu-prog-close! prog))))))

    (test-case "2. Banked GDN trailing-compaction mask invariance ([RED-NEG-DW-2])"
      ;; All interior-live trailing compactions eff-K = 8..1 normalize to #xFF identically!
      (do ((ek 1 (fx+ ek 1))) ((fx> ek 8))
        (let ((raw-m (fx- (fxarithmetic-shift-left 1 ek) 1)))
          (check (mimo-normalize-gdn-mask raw-m ek) => #xFF)))
      ;; Interior frozen lane bits b < eff-K are preserved bit-for-bit across all masks
      (do ((ek 1 (fx+ ek 1))) ((fx> ek 8))
        (for-each
          (lambda (amask)
            (let ((nm (mimo-normalize-gdn-mask amask ek)))
              (do ((b 0 (fx+ b 1))) ((fx>= b ek))
                (check (fxand (fxarithmetic-shift-right nm b) 1)
                       => (fxand (fxarithmetic-shift-right amask b) 1)))))
          '(0 1 5 42 123 170 255)))
      ;; Specific red-team check: lane 2 frozen at eff-K=7 (`0b0111_1011 = 123`) != #xFF
      (check (not (fx= (mimo-normalize-gdn-mask 123 7) #xFF)) => #t)
      (check (fxand (fxarithmetic-shift-right (mimo-normalize-gdn-mask 123 7) 2) 1) => 0))

    (test-case "3. Stage-slot (toks-buf vs toks-buf-alt) tape-cache key disjointness ([RED-NEG-DW-3..4])"
      (let* ((prog (%make-synth-rmsnorm-prog))
             (tenc (make-metal-tape-encoder prog)))
        (try
          (graph-tape-set-op-rewriter!
            tenc '(synth-slot-probe)
            (lambda (_i _op B emit-tg! _rem)
              (let ((b0 (emit-tg! 1 1 1 1 32 1 1 '() `((0 ,B)))))
                (tape-patch-record-batch-mul! (graph-tape-encoder-patch-col tenc) (fx+ b0 176) 1)
                1)))
          (gpu-prog-set-stage-slot! prog 0)
          (let-values (((_t0 nd0 _s0) (graph-tape-compile-or-patch-range! tenc 0 1 4 0 #f 0)))
            (check nd0 => 1)
            (let ((m0 (graph-tape-encoder-cache-misses tenc)))
              ;; Switching stage-slot to 1 MUST miss (disjoint tape for toks-buf-alt!)
              (gpu-prog-set-stage-slot! prog 1)
              (let-values (((_t1 nd1 _s1) (graph-tape-compile-or-patch-range! tenc 0 1 4 0 #f 0)))
                (check nd1 => 1)
                (check (- (graph-tape-encoder-cache-misses tenc) m0) => 1))
              ;; Returning to slot 0 and slot 1 MUST both HIT!
              (let ((h0 (graph-tape-encoder-cache-hits tenc)))
                (gpu-prog-set-stage-slot! prog 0)
                (graph-tape-compile-or-patch-range! tenc 0 1 4 0 #f 0)
                (gpu-prog-set-stage-slot! prog 1)
                (graph-tape-compile-or-patch-range! tenc 0 1 4 0 #f 0)
                (check (- (graph-tape-encoder-cache-hits tenc) h0) => 2))))
          (finally
            (gpu-prog-set-stage-slot! prog 0)
            (gpu-prog-close! prog)))))

    (test-case "4. Hardware-parametric Split-K power-of-2 occupancy scaling ([RED-NEG-DW-5])"
      ;; Exact matches to Lean 4 `red_neg_dw_5_hw_splits_saturates_4k_and_bounds_short`
      (check (mimo-sparse-topm-select-splits 4096 16 gpu-cores: 19 base-tgs: 16) => 8)
      (check (mimo-sparse-topm-select-splits 128  16 gpu-cores: 19 base-tgs: 16) => 2)
      (check (mimo-sparse-topm-select-splits 64   16 gpu-cores: 19 base-tgs: 16) => 1)
      ;; Larger accelerator (40 cores) saturates to P=16 at 8K
      (check (mimo-sparse-topm-select-splits 8192 16 gpu-cores: 40 base-tgs: 16) => 16)
      ;; Respects max-splits cap and is always a power of 2 in [1, min(16, max-splits)]
      (for-each
        (lambda (seq)
          (for-each
            (lambda (cap)
              (let ((p (mimo-sparse-topm-select-splits seq cap gpu-cores: 19 base-tgs: 16)))
                (check (and (memv p '(1 2 4 8 16))
                            (fx>= p 1)
                            (fx<= p (fxmin 16 cap))) => #t)))
            '(1 2 4 8 16)))
        '(32 64 128 256 1024 4096 32768)))

    (test-case "5. Closed-loop C4RewriterStack SLC ring reset & hologram sync ([RED-NEG-DW-6])"
      (let* ((prog (%make-synth-moe-prog))
             (tenc (make-metal-tape-encoder prog))
             (stk  (create-c4-rewriter-stack))
             (tbid (gpu-prog-alloc-raw-buf! prog 256 0))
             (lay0 (make-holographic-router-layer 0 0 1 128 8 0))
             (lmap (let ((h (make-hash-table))) (hash-put! h 0 lay0) h))
             (tap  (make-holographic-router-tap
                     prog #t 1 128 8 64 1 1 tbid 256 (make-u32vector 64 0)
                     (vector lay0) lmap 0 0 #f))
             (cr   (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.)))
        (try
          (check (c4-rewriter-stack-on-turn-reset! stk) => #f)
          (check (c4-rewriter-stack-sync-hologram-after-prefill! stk tenc) => 0)
          (c4-rewriter-stack-set-holographic-tap! stk tenc tap)
          (c4-rewriter-stack-set-holographic-moe-corouter! stk tenc cr)
          ;; Zero-bleed turn reset clears 2-wave rolling SLC ring cleanly
          (let ((c0 (holographic-moe-corouter-slc-ring-clears cr)))
            (check (c4-rewriter-stack-on-turn-reset! stk) => #t)
            (check (holographic-moe-corouter-slc-ring-clears cr) => (fx+ c0 1)))
          ;; Simulate live prefill tap writing valid top-8 expert IDs into tap GPU buffer
          (let ((eids (u32vector 5 12 27 41 53 67 89 101)))
            (gpu-prog-write-u32! prog tbid 0 eids 8))
          ;; Post-prefill hologram sync reads tap coordinates and uploads Plane 0 into co-router
          (let ((n-up (c4-rewriter-stack-sync-hologram-after-prefill! stk tenc)))
            (check n-up => 8)
            (check (holographic-moe-corouter-holo-active? cr) => #t))
          (finally
            (c4-rewriter-stack-set-holographic-moe-corouter! stk tenc #f)
            (c4-rewriter-stack-set-holographic-tap! stk tenc #f)
            (holographic-moe-corouter-free! cr)
            (holographic-router-tap-free! tap)
            (gpu-prog-close! prog)))))))
