;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 Speculative Decode Wave Isolation, Rollback Invalidation &
;;; Dynamic Cumulative `ln(N_kv)` Super32 Cutoff E2E Test
;;; (`runtime/wavefront/super32-graph-rewriter.ss` + `device-cps-annihilation-driver.ss`).
;;;
;;; Grounded in Lean 4 Theorems 38 & 39 and Quint `[NEG 13]`:
;;;   1. `super32-cumulative-cutoff` is strictly monotonic in `n-kv` and dominates
;;;      `+default-super32-cutoff-f32+ + +default-super32-value-margin-f32+`.
;;;   2. Live Metal 3 speculative decode session with default `cutoff: 18.0` and
;;;      `cumulative-cutoff?: #t` (zero manually tuned cutoff):
;;;      - Initial decode (`B=1`, `seq_len=384`): full rebuild + Super32 rewrite + literal `0-ULP`.
;;;      - Speculative verify (`B=4`): `super32-layer-bank-prepare-wave!` bypasses
;;;        without touching envelopes; `op-rewriter` falls through (`0` emitted).
;;;      - Monotonic accept (`B=1`, `384 -> 420`): O(1) incremental tail rebuild,
;;;        dynamic cutoff strictly tightens, literal `0-ULP`.
;;;      - Draft-rejection rollback via `gpu-prog-set-pos! prog 388`:
;;;        `emuu-kv-compaction-epoch` bump strictly blocks incremental update & rewrite until
;;;        `super32-layer-bank-prepare-wave!` executes `'full` rebuild; literal `0-ULP`.
;;;      - SWA overflow (`B=1`, `seq_len=1024 > swa=512`): SWA layer fails closed while
;;;        Global layer achieves `> 80%` Super32 skip at literal `0-ULP`.
;;;      - Scoped `with-super32-graph-rewriter` restores prior rewriter cleanly even on error.
;;;      - 5x deterministic repeatability.

(import :std/test
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        :std/sync/atomic)

(export super32-speculative-wave-cumulative-cutoff-test)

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

(def (%make-gqa-meta b-q b-k b-v b-o h-q h-kv D kv-cap swa-win scale-u32)
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! v 0 +mg-op-gqa-attn+)
    (u32vector-set! v 1 b-q)
    (u32vector-set! v 2 b-k)
    (u32vector-set! v 3 b-v)
    (u32vector-set! v 4 b-o)
    (u32vector-set! v 25 h-q)
    (u32vector-set! v 26 h-kv)
    (u32vector-set! v 27 D)
    (u32vector-set! v 28 kv-cap)
    (u32vector-set! v 30 swa-win)
    (u32vector-set! v 33 scale-u32)
    v))

(def super32-speculative-wave-cumulative-cutoff-test
  (test-suite "Live Metal 3 Speculative Wave Isolation & Dynamic Cumulative Super32 Cutoff E2E"

    (test-case "1. Dynamic Cumulative Cutoff Monotonicity & Cancellation Margin (Lean 4 Theorem 38)"
      (let ((c1    (super32-cumulative-cutoff 1))
            (c64   (super32-cumulative-cutoff 64))
            (c384  (super32-cumulative-cutoff 384))
            (c1024 (super32-cumulative-cutoff 1024))
            (c8192 (super32-cumulative-cutoff 8192)))
        (check (fl= c1 (fl+ +default-super32-cutoff-f32+ +default-super32-value-margin-f32+)) => #t)
        (check (fl< c1 c64) => #t)
        (check (fl< c64 c384) => #t)
        (check (fl< c384 c1024) => #t)
        (check (fl< c1024 c8192) => #t)
        ;; At 1024 tokens: 18 + 6 + ln(1024) = 30.931...
        (check (and (fl> c1024 30.9) (fl< c1024 31.0)) => #t)))

    (test-case "2. Live Metal 3 Speculative Verify Bypass, Rollback Invalidation & 5x 0-ULP Closure"
      (let* ((prog   (gpu-prog-create #f 4096))
             (drv    (device-gqa-super32-create! prog))
             (D      64)
             (sc-u32 (f32->u32-bits (/ 1.0 (sqrt (exact->inexact D)))))
             (rng    (make-atomic-box #xC0DEC532))
             ;; Layer 0: SWA (kv_cap=512, swa=512), Layer 1: Global (kv_cap=2048, swa=0)
             (l0     (%seed-layer! prog 8 2 512  D rng))
             (l1     (%seed-layer! prog 8 2 2048 D rng))
             (specs  (list (vector 10 (vector-ref l0 0) (vector-ref l0 1) (vector-ref l0 2) (vector-ref l0 3)
                                   8 2 D 512  512 sc-u32)
                           (vector 20 (vector-ref l1 0) (vector-ref l1 1) (vector-ref l1 2) (vector-ref l1 3)
                                   8 2 D 2048 0   sc-u32)))
             ;; Use default `cutoff: 18.0` with `cumulative-cutoff?: #t` (ZERO manual tuning!)
             (bank   (super32-layer-bank-create! prog drv specs))
             (op0    (%make-gqa-meta (vector-ref l0 0) (vector-ref l0 1) (vector-ref l0 2) (vector-ref l0 3)
                                     8 2 D 512  512 sc-u32))
             (op1    (%make-gqa-meta (vector-ref l1 0) (vector-ref l1 1) (vector-ref l1 2) (vector-ref l1 3)
                                     8 2 D 2048 0   sc-u32))
             (ops    (vector op0 op1))
             (tenc   (new-graph-tape-encoder
                       2
                       (lambda (i dst)
                         (let ((src (vector-ref ops i)))
                           (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
                             (u32vector-set! dst k (u32vector-ref src k)))))
                       (lambda (_slot _fn _sk _ht _tt _hb _b64)
                         (device-gqa-super32-driver-p-ref-strided drv))
                       (lambda (_tape _nd _flag) 0)
                       (lambda (ws)
                         (u32vector-set! ws 0 0) (u32vector-set! ws 1 0)
                         (u32vector-set! ws 2 0) (u32vector-set! ws 3 0))))
             (assert-0-ulp!
               (lambda (lidx n-kv)
                 (let* ((slot (vector-ref (super32-layer-bank-layers bank) lidx))
                        (out-n (fx* (super32-layer-slot-h-q slot) D))
                        (b-o   (super32-layer-slot-o-bid slot))
                        (ref-o (make-f32vector out-n 0.0))
                        (ann-o (make-f32vector out-n 0.0)))
                   (let-values (((m-ref _s0 _e0 ok-ref)
                                 (super32-layer-bank-exec-layer! bank lidx n-kv force-reference?: #t)))
                     (check ok-ref => #t)
                     (check m-ref => 'full-reference-fallback)
                     (gpu-prog-read-f32! prog b-o 0 ref-o out-n))
                   (let-values (((m-ann sk ev ok-ann)
                                 (super32-layer-bank-exec-layer! bank lidx n-kv)))
                     (check ok-ann => #t)
                     (gpu-prog-read-f32! prog b-o 0 ann-o out-n)
                     (let ((mism (let lp ((i 0) (bad 0))
                                   (if (fx>= i out-n) bad
                                     (lp (fx+ i 1)
                                         (if (= (f32->u32-bits (f32vector-ref ref-o i))
                                                (f32->u32-bits (f32vector-ref ann-o i)))
                                           bad (fx+ bad 1)))))))
                       (check mism => 0)
                       (values m-ann sk ev)))))))
        (try
          (check (graph-tape-encoder-op-rewriter tenc) => #f)
          ;; Scoped rewriter must restore cleanly even when body raises
          (let ((caught? #f))
            (with-catch
              (lambda (_e) (set! caught? #t))
              (lambda ()
                (with-super32-graph-rewriter tenc bank
                  (lambda ()
                    (check (pair? (graph-tape-encoder-op-rewriter tenc)) => #t)
                    (error "intentional-scoped-rewriter-unwind")))))
            (check caught? => #t)
            (check (graph-tape-encoder-op-rewriter tenc) => #f))

          (with-super32-graph-rewriter tenc bank
            (lambda ()
              (let ((rw-fn (cdr (graph-tape-encoder-op-rewriter tenc)))
                    (noop-emit (lambda (_p _gx _gy _gz _bx _by _bz _bufs _imms) (void))))

                ;; Initial decode: B=1 at seq_len=384 -> full rebuild + literal 0-ULP
                (let ((w1 (super32-layer-bank-prepare-wave! bank 384 1)))
                  (check (cdr (assq 'wave-mode w1)) => 'decode-super32-synced)
                  (check (cdr (assq 'layer-actions w1)) => '((0 . full) (1 . full)))
                  (let ((c384 (cdr (assq 'effective-cutoff w1))))
                    (check (fl> c384 29.9) => #t)
                    (let-values (((m0 sk0 ev0) (assert-0-ulp! 0 384))
                                 ((m1 sk1 ev1) (assert-0-ulp! 1 384)))
                      (check m0 => 'super32-annihilation)
                      (check m1 => 'super32-annihilation)
                      (check (fx> sk0 0) => #t)
                      (check (fx> sk1 0) => #t)
                      (check (rw-fn 10 op0 1 noop-emit 1) => 1)
                      (check (rw-fn 20 op1 1 noop-emit 1) => 1))))

                ;; Speculative verify: B=4 -> bypasses Super32 cleanly
                (let ((w2 (super32-layer-bank-prepare-wave! bank 388 4)))
                  (check (cdr (assq 'wave-mode w2)) => 'spec-verify-bypass)
                  (check (super32-layer-bank-spec-verify-bypasses bank) => 1)
                  (check (rw-fn 10 op0 4 noop-emit 1) => 0)
                  (check (rw-fn 20 op1 4 noop-emit 1) => 0))

                ;; Accepted draft tokens (384 -> 420) -> O(1) incremental + tighter cutoff + 0-ULP
                (gpu-prog-bump-emuu-kv-write-epoch! prog)
                (let ((w3 (super32-layer-bank-prepare-wave! bank 420 1)))
                  (check (cdr (assq 'wave-mode w3)) => 'decode-super32-synced)
                  (check (cdr (assq 'layer-actions w3)) => '((0 . incremental) (1 . incremental)))
                  (check (fl> (cdr (assq 'effective-cutoff w3))
                              (super32-layer-bank-effective-cutoff bank 384)) => #t)
                  (let-values (((m0 sk0 _ev0) (assert-0-ulp! 0 420))
                               ((m1 sk1 _ev1) (assert-0-ulp! 1 420)))
                    (check m0 => 'super32-annihilation)
                    (check m1 => 'super32-annihilation)
                    (check (fx> sk0 0) => #t)
                    (check (fx> sk1 0) => #t)))

                ;; Draft-rejection rollback via `gpu-prog-set-pos! prog 388`
                ;; (bumps BOTH write-epoch and compaction-epoch -> fail-closed until full rebuild!)
                (gpu-prog-set-pos! prog 388)
                (let ((cur-ep  (gpu-prog-emuu-kv-write-epoch prog))
                      (cur-cep (gpu-prog-emuu-kv-compaction-epoch prog))
                      (s0      (vector-ref (super32-layer-bank-layers bank) 0))
                      (s1      (vector-ref (super32-layer-bank-layers bank) 1)))
                  (check (super32-layer-incremental-admit? s0 cur-cep 388) => #f)
                  (check (super32-layer-incremental-admit? s1 cur-cep 388) => #f)
                  (check (super32-layer-rewrite-admit? s0 cur-ep cur-cep 388 1) => #f)
                  (check (super32-layer-rewrite-admit? s1 cur-ep cur-cep 388 1) => #f)
                  (check (rw-fn 10 op0 1 noop-emit 1) => 0)
                  (check (rw-fn 20 op1 1 noop-emit 1) => 0))
                ;; Now prepare-wave! performs mandatory full rebuild and restores 0-ULP Super32
                (let ((w4 (super32-layer-bank-prepare-wave! bank 388 1)))
                  (check (cdr (assq 'layer-actions w4)) => '((0 . full) (1 . full)))
                  (let-values (((m0 sk0 _ev0) (assert-0-ulp! 0 388))
                               ((m1 sk1 _ev1) (assert-0-ulp! 1 388)))
                    (check m0 => 'super32-annihilation)
                    (check m1 => 'super32-annihilation)
                    (check (fx> sk0 0) => #t)
                    (check (fx> sk1 0) => #t)))

                ;; SWA overflow (1024 > 512) -> Layer 0 fail-closed, Layer 1 incremental >80% skip & 0-ULP
                ;; Verified across 5x deterministic repeatability runs
                (gpu-prog-bump-emuu-kv-write-epoch! prog)
                (let ((w5 (super32-layer-bank-prepare-wave! bank 1024 1)))
                  (check (cdr (assq 'layer-actions w5)) => '((0 . swa-wrapped) (1 . incremental)))
                  (check (rw-fn 10 op0 1 noop-emit 1) => 0)
                  (check (rw-fn 20 op1 1 noop-emit 1) => 1)
                  (do ((rep 0 (fx+ rep 1))) ((fx>= rep 5))
                    (let-values (((m0 sk0 _ev0) (assert-0-ulp! 0 1024))
                                 ((m1 sk1 ev1)  (assert-0-ulp! 1 1024)))
                      (check m0 => 'full-reference-fallback)
                      (check sk0 => 0)
                      (check m1 => 'super32-annihilation)
                      (check (> (/ (exact->inexact sk1) (exact->inexact (fx+ sk1 ev1))) 0.80) => #t)))))))

          ;; Rewriter deterministically restored after `with-super32-graph-rewriter` exits
          (check (graph-tape-encoder-op-rewriter tenc) => #f)
          (finally
            (super32-layer-bank-free! bank)
            (gpu-prog-close! prog)))))))
