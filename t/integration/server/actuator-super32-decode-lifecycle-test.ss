;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 End-to-End Test for Optional Decode-Actuator Super32 Wave Hook
;;; (`runtime/wavefront/device-wave-actuator.ss` + `super32-graph-rewriter.ss`).
;;;
;;; Grounded in Lean 4 Theorem 41 & Quint `actuator_unified_plane.qnt` (`[NEG 15..16]`):
;;;   1. Real `gpu-prog-append-op!` 2-layer mixed SWA (`swa=256`) + Global (`swa=0`)
;;;      graph discovered automatically via `make-metal-wave-actuator` `.enable-super32-annihilation!`.
;;;   2. Prior custom `op-rewriter` chaining & exact restoration on disable / exception unwind
;;;      (`with-actuator-super32-annihilation`).
;;;   3. Live Metal 3 command-buffer execution via `.submit-op-range!` + `.wait-ticket!`:
;;;      - Prefill / speculative verify (`B=4`) strictly bypasses Super32 (`spec-verify-bypasses++`,
;;;        zero Super32 rewrites) without mutating envelopes.
;;;      - `B=1` decode at `pos=223` (`seq_len=224 <= 256`) rewrites BOTH SWA & Global layers
;;;        with literal `0-ULP` match against full-reference Metal 3 execution.
;;;      - `B=1` decode at `pos=383` (`seq_len=384 > 256`) strictly fails closed on SWA Layer 0
;;;        while Global Layer 1 continues Super32 annihilation at literal `0-ULP`.
;;;      - Draft-rejection rollback via `(.call act .set-pos! 220)` bumps `emuu-kv-compaction-epoch`;
;;;        subsequent `B=1` decode triggers mandatory full rebuild and achieves literal `0-ULP`.
;;;      - 5x deterministic repeatability.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :std/sync/atomic)

(export actuator-super32-live-decode-lifecycle-test)

(def (%seed-layer! prog h-q h-kv kv-cap D rng)
  (let* ((q-v (make-f32vector (fx* h-q D) 0.0))
         (k-v (make-f32vector (fx* h-kv kv-cap D) 0.0))
         (v-v (crucible-seed-f32-vec (fx* h-kv kv-cap D) 0.35 rng))
         (b-q (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0))
         (b-k (gpu-prog-alloc-raw-buf! prog (fx* h-kv kv-cap D 4) 0))
         (b-v (gpu-prog-alloc-raw-buf! prog (fx* h-kv kv-cap D 4) 0))
         (b-o (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0)))
    (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
      (do ((d 0 (fx+ d 1))) ((fx>= d D))
        (f32vector-set! q-v (fx+ (fx* h D) d) (if (fx< d 16) 5.0 0.05))))
    (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv h-kv))
      (let ((base (fx* hkv kv-cap D)))
        (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
          (let ((sink? (fx< t 4)))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let* ((r (crucible-xorshift32! rng))
                     (u (- (* (/ (exact->inexact (bitwise-and r #xFFFF)) 65535.0) 2.0) 1.0))
                     (val (if sink?
                            (if (fx< d 16) 4.0 (* 0.05 u))
                            (* 0.02 u))))
                (f32vector-set! k-v (fx+ base (fx+ (fx* t D) d)) val)))))))
    (gpu-prog-write-f32! prog b-q 0 q-v (fx* h-q D))
    (gpu-prog-write-f32! prog b-k 0 k-v (fx* h-kv kv-cap D))
    (gpu-prog-write-f32! prog b-v 0 v-v (fx* h-kv kv-cap D))
    (vector b-q b-k b-v b-o)))

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%count-0ulp-mismatches (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (bad 0))
    (if (fx>= i n)
      bad
      (lp (fx+ i 1)
          (if (= (f32->u32-bits (f32vector-ref a i))
                 (f32->u32-bits (f32vector-ref b i)))
            bad
            (fx+ bad 1))))))

(def (%layer-stat stats-alist lidx key)
  (let ((layers (cdr (assq 'layers stats-alist))))
    (cdr (assq key (list-ref layers lidx)))))

(def actuator-super32-live-decode-lifecycle-test
  (test-suite "Live Metal 3 Decode-Actuator Super32 Wave Hook Lifecycle E2E"

    (test-case "1. Live Multi-Layer Actuator Hook, Spec-Bypass, SWA Fail-Closed, Rollback & Exception Unwind (5x)"
      (let* ((prog     (gpu-prog-create #f 2048))
             (ref-drv  (device-gqa-super32-create! prog))
             (D        64)
             (h-q      8)
             (h-kv     2)
             (out-n    (fx* h-q D))
             (scale-fl (/ 1.0 (sqrt (exact->inexact D))))
             (sc-u32   (f32->u32-bits scale-fl))
             (rng      (make-atomic-box #xAC705321))
             ;; Layer 0: SWA (kv_cap=512, swa=256), Layer 1: Global (kv_cap=1024, swa=0)
             (l0       (%seed-layer! prog h-q h-kv 512  D rng))
             (l1       (%seed-layer! prog h-q h-kv 1024 D rng))
             (_op0     (gpu-prog-append-op! prog +mg-op-gqa-attn+
                         (list (vector-ref l0 0) (vector-ref l0 1) (vector-ref l0 2) (vector-ref l0 3))
                         '() (list h-q h-kv D 512 0 256) (list scale-fl)))
             (_op1     (gpu-prog-append-op! prog +mg-op-gqa-attn+
                         (list (vector-ref l1 0) (vector-ref l1 1) (vector-ref l1 2) (vector-ref l1 3))
                         '() (list h-q h-kv D 1024 0 0) (list scale-fl)))
             (act      (make-metal-wave-actuator prog))
             (tenc     (.@ act tape-encoder))
             (cur-seq  (make-atomic-box 224))
             (ref-hits (make-atomic-box 0))
             ;; Prior custom op-rewriter emitting exact native reference Metal 3 GQA
             ;; whenever Super32 is disabled, bypassed (B>1), or fails closed (SWA wrap).
             (prior-fn
               (lambda (i op _B emit-tg! _rem)
                 (if (not (fx= (u32vector-ref op 0) +mg-op-gqa-attn+))
                   0
                   (let* ((kv-cap (u32vector-ref op 28))
                          (seq    (fxmin (atomic-box-ref cur-seq) kv-cap))
                          (n-blks (fxquotient (fx+ seq 31) 32))
                          (c-blks (fxquotient (fx+ kv-cap 31) 32))
                          (pack   (fxior (fxarithmetic-shift-left 2 16) 2))
                          (bufs   `((0 ,(%h-dev (u32vector-ref op 1)))
                                    (1 ,(%h-dev (u32vector-ref op 2)))
                                    (2 ,(%h-dev (u32vector-ref op 3)))
                                    (3 ,(%h-dev (u32vector-ref op 2)))
                                    (4 ,(%h-dev (u32vector-ref op 2)))
                                    (5 ,(%h-dev (u32vector-ref op 4)))
                                    (6 ,(%h-dev (device-gqa-super32-driver-stats-buf-id ref-drv))))))
                     (atomic-box-set! ref-hits (fx+ (atomic-box-ref ref-hits) 1))
                     (emit-tg!
                       (device-gqa-super32-driver-p-ref-strided ref-drv)
                       h-q 1 1 128 1 1 bufs
                       `((7  ,h-q)
                         (8  ,h-kv)
                         (9  ,seq)
                         (10 ,D)
                         (11 ,n-blks)
                         (12 ,sc-u32)
                         (13 ,(f32->u32-bits +default-super32-cutoff-f32+))
                         (14 ,kv-cap ,c-blks 0 ,pack)))
                     1))))
             (dispatch-wave!
               (lambda (bn bp epoch)
                 (atomic-box-set! cur-seq (fx+ bp 1))
                 (let* ((tk (.call act .submit-op-range! 0 2 bn bp 0 0 epoch))
                        (rc (.call act .wait-ticket! tk epoch)))
                   (.call act .release-tickets!)
                   (check rc => 0))))
             (read-outputs
               (lambda ()
                 (let ((o0 (make-f32vector out-n 0.0))
                       (o1 (make-f32vector out-n 0.0)))
                   (gpu-prog-read-f32! prog (vector-ref l0 3) 0 o0 out-n)
                   (gpu-prog-read-f32! prog (vector-ref l1 3) 0 o1 out-n)
                   (values o0 o1)))))
        (try
          (graph-tape-set-op-rewriter! tenc 'prior-ref-rewriter prior-fn)
          (check (.call act .super32-stats) => #f)

          ;; Compute baseline exact reference outputs at seq=224 and seq=384 with Super32 disabled
          (dispatch-wave! 1 223 1)
          (let-values (((ref224-l0 ref224-l1) (read-outputs)))
            (graph-tape-invalidate-tapes! tenc)
            (dispatch-wave! 1 383 2)
            (let-values (((ref384-l0 ref384-l1) (read-outputs)))
              ;; 1. Verify scoped exception unwind restores prior custom rewriter cleanly (Theorem 41d / [NEG 16])
              (let ((caught? #f))
                (with-catch
                  (lambda (_e) (set! caught? #t))
                  (lambda ()
                    (with-actuator-super32-annihilation act
                      (lambda (enabled?)
                        (check enabled? => #t)
                        (check (cdr (assq 'rewriter-installed? (.call act .super32-stats))) => #t)
                        (error "intentional-actuator-super32-unwind")))))
                (check caught? => #t)
                (check (cdr (assq 'enabled? (.call act .super32-stats))) => #f)
                (check (cdr (assq 'rewriter-installed? (.call act .super32-stats))) => #f)
                (check (car (graph-tape-encoder-op-rewriter tenc)) => 'prior-ref-rewriter))

              ;; 2. 5x deterministic repeatability of full live Metal 3 actuator lifecycle
              (do ((run 0 (fx+ run 1))) ((fx>= run 5))
                (with-actuator-super32-annihilation act
                  (lambda (enabled?)
                    (check enabled? => #t)
                    ;; (a) Prefill / speculative verify (`B=4`) strictly bypasses Super32 without mutating envelopes
                    (let ((bp0 (cdr (assq 'spec-verify-bypasses (.call act .super32-stats))))
                          (rw0-l0 (%layer-stat (.call act .super32-stats) 0 'rewritten-waves))
                          (rw0-l1 (%layer-stat (.call act .super32-stats) 1 'rewritten-waves)))
                      (dispatch-wave! 4 223 (+ 10 (* run 10)))
                      (let ((st (.call act .super32-stats)))
                        (check (cdr (assq 'spec-verify-bypasses st)) => (fx+ bp0 1))
                        (check (%layer-stat st 0 'rewritten-waves) => rw0-l0)
                        (check (%layer-stat st 1 'rewritten-waves) => rw0-l1)))

                    ;; (b) B=1 decode at pos=223 (seq=224 <= 256): BOTH SWA + Global rewritten at literal 0-ULP
                    (let ((rw0-l0 (%layer-stat (.call act .super32-stats) 0 'rewritten-waves))
                          (rw0-l1 (%layer-stat (.call act .super32-stats) 1 'rewritten-waves)))
                      (dispatch-wave! 1 223 (+ 11 (* run 10)))
                      (let-values (((ann224-l0 ann224-l1) (read-outputs)))
                        (check (%count-0ulp-mismatches ref224-l0 ann224-l0 out-n) => 0)
                        (check (%count-0ulp-mismatches ref224-l1 ann224-l1 out-n) => 0))
                      (let ((st (.call act .super32-stats)))
                        (check (%layer-stat st 0 'rewritten-waves) => (fx+ rw0-l0 1))
                        (check (%layer-stat st 1 'rewritten-waves) => (fx+ rw0-l1 1))))

                    ;; (c) B=1 decode at pos=383 (seq=384 > swa=256):
                    ;;     Layer 0 SWA fails closed to exact prior reference; Layer 1 Global rewrites at 0-ULP!
                    (let ((swa0 (%layer-stat (.call act .super32-stats) 0 'swa-wrap-skips))
                          (fb0  (%layer-stat (.call act .super32-stats) 0 'fallback-waves))
                          (rw1  (%layer-stat (.call act .super32-stats) 1 'rewritten-waves)))
                      (dispatch-wave! 1 383 (+ 12 (* run 10)))
                      (let-values (((mix384-l0 mix384-l1) (read-outputs)))
                        (check (%count-0ulp-mismatches ref384-l0 mix384-l0 out-n) => 0)
                        (check (%count-0ulp-mismatches ref384-l1 mix384-l1 out-n) => 0))
                      (let ((st (.call act .super32-stats)))
                        (check (fx> (%layer-stat st 0 'swa-wrap-skips) swa0) => #t)
                        (check (%layer-stat st 0 'fallback-waves) => (fx+ fb0 1))
                        (check (%layer-stat st 1 'rewritten-waves) => (fx+ rw1 1))))

                    ;; (d) Draft-rejection rollback via `.set-pos!` bumps compaction epoch ->
                    ;;     subsequent B=1 decode triggers mandatory full rebuild at literal 0-ULP!
                    (let ((fr0-l1 (%layer-stat (.call act .super32-stats) 1 'full-rebuilds)))
                      (.call act .set-pos! 223)
                      (dispatch-wave! 1 223 (+ 13 (* run 10)))
                      (let-values (((rb224-l0 rb224-l1) (read-outputs)))
                        (check (%count-0ulp-mismatches ref224-l0 rb224-l0 out-n) => 0)
                        (check (%count-0ulp-mismatches ref224-l1 rb224-l1 out-n) => 0))
                      (let ((st (.call act .super32-stats)))
                        (check (%layer-stat st 1 'full-rebuilds) => (fx+ fr0-l1 1))))))

                ;; After scoped block exits, prior rewriter is restored every single time
                (check (car (graph-tape-encoder-op-rewriter tenc)) => 'prior-ref-rewriter)
                (check (cdr (assq 'rewriter-installed? (.call act .super32-stats))) => #f))

              ;; 3. Clean teardown via `.free-super32-annihilation!`
              (.call act .free-super32-annihilation!)
              (check (.call act .super32-stats) => #f)
              (check (car (graph-tape-encoder-op-rewriter tenc)) => 'prior-ref-rewriter)))
          (finally
            (.call act .free-super32-annihilation!)
            (device-gqa-super32-free! ref-drv)
            (gpu-prog-close! prog)))))))
