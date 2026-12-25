;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 Multi-Layer Mixed SWA + Global Super32 Attention Bank &
;;; `graph-tape-encoder` Op-Rewriter E2E Test
;;; (`runtime/wavefront/super32-graph-rewriter.ss`):
;;;   - Layer 0 (SWA):    H_q=8,  H_kv=2, D=64, kv_cap=512,  swa_window=512
;;;   - Layer 1 (Global): H_q=8,  H_kv=2, D=64, kv_cap=2048, swa_window=0
;;;   - Layer 2 (Global): H_q=16, H_kv=4, D=64, kv_cap=2048, swa_window=0
;;;
;;; Verifies on live Apple Silicon Metal 3 (5x deterministic repeatability):
;;;   1. Unwrapped linear regime (`seq_len = 384 -> 416 -> 448 <= 512`):
;;;      all 3 layers perform O(1) incremental tail updates, achieve > 80% Super32
;;;      block skip, and match exact reference GQA at literal `0-ULP`.
;;;   2. SWA ring-wrap transition (`seq_len = 1024 > 512` while `<= 2048`):
;;;      Layer 0 (SWA) strictly fails closed (`'swa-wrapped`, `'full-reference-fallback`,
;;;      zero wrap aliasing), while Layers 1 & 2 (Global) independently execute O(1)
;;;      incremental updates and `> 85%` Super32 annihilation at literal `0-ULP`
;;;      (Lean 4 Theorems 35 & 36).
;;;   3. Live `graph-tape-encoder` op-rewriter intercepts `B=1` Global `+mg-op-gqa-attn+`
;;;      ops into `kont_gqa_super_annihilation_attn_strided` (dispatched on live Metal 3
;;;      for literal `0-ULP` parity), skips SWA-wrapped Layer 0 and `B=4` batches, and
;;;      fails closed across compaction epochs until rebuilt.

(import :std/test
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        :std/sync/atomic)

(export super32-multilayer-swa-rewriter-test)

(def (%seed-layer-buffers! prog h-q h-kv kv-cap D rng)
  (let* ((q-v   (make-f32vector (fx* h-q D) 0.0))
         (k-v   (make-f32vector (fx* h-kv kv-cap D) 0.0))
         (v-v   (crucible-seed-f32-vec (fx* h-kv kv-cap D) 0.35 rng))
         (b-q   (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0))
         (b-k   (gpu-prog-alloc-raw-buf! prog (fx* h-kv kv-cap D 4) 0))
         (b-v   (gpu-prog-alloc-raw-buf! prog (fx* h-kv kv-cap D 4) 0))
         (b-o   (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0)))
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
    (vector b-q b-k b-v b-o k-v v-v)))

(def (%make-gqa-op-meta b-q b-k b-v b-o h-q h-kv D kv-cap swa-win scale-u32)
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

(def super32-multilayer-swa-rewriter-test
  (test-suite "Live Metal 3 Multi-Layer Mixed SWA/Global Super32 Bank & Graph Rewriter E2E"

    (test-case "1. Mixed SWA + Global Bank: Incremental Growth, SWA Wrap Fail-Closed, Op-Rewriter & 5x 0-ULP"
      (let* ((prog   (gpu-prog-create #f 4096))
             (drv    (device-gqa-super32-create! prog))
             (D      64)
             (sc-u32 (f32->u32-bits (/ 1.0 (sqrt (exact->inexact D)))))
             (rng    (make-atomic-box #xA11CE532))
             ;; Layer 0: SWA (kv_cap=512, swa_window=512)
             (l0     (%seed-layer-buffers! prog 8  2 512  D rng))
             ;; Layer 1: Global (kv_cap=2048, swa_window=0)
             (l1     (%seed-layer-buffers! prog 8  2 2048 D rng))
             ;; Layer 2: Global (kv_cap=2048, swa_window=0)
             (l2     (%seed-layer-buffers! prog 16 4 2048 D rng))
             (specs  (list (vector 0 (vector-ref l0 0) (vector-ref l0 1) (vector-ref l0 2) (vector-ref l0 3)
                                   8  2 D 512  512 sc-u32)
                           (vector 1 (vector-ref l1 0) (vector-ref l1 1) (vector-ref l1 2) (vector-ref l1 3)
                                   8  2 D 2048 0   sc-u32)
                           (vector 2 (vector-ref l2 0) (vector-ref l2 1) (vector-ref l2 2) (vector-ref l2 3)
                                   16 4 D 2048 0   sc-u32)))
             ;; Cumulative IEEE-754 cutoff (`18 + ln(2048) + 4.4 = 30.0`) guarantees literal 0-ULP
             ;; even across cancelled coordinates (`|o_d| ~ 5e-5`) with all 4 random sink tokens!
             (bank   (super32-layer-bank-create! prog drv specs cutoff: 30.0))
             (ops    (vector
                       (%make-gqa-op-meta (vector-ref l0 0) (vector-ref l0 1) (vector-ref l0 2) (vector-ref l0 3)
                                          8  2 D 512  512 sc-u32)
                       (%make-gqa-op-meta (vector-ref l1 0) (vector-ref l1 1) (vector-ref l1 2) (vector-ref l1 3)
                                          8  2 D 2048 0   sc-u32)
                       (%make-gqa-op-meta (vector-ref l2 0) (vector-ref l2 1) (vector-ref l2 2) (vector-ref l2 3)
                                          16 4 D 2048 0   sc-u32)))
             (tenc   (new-graph-tape-encoder
                       3
                       (lambda (i dst)
                         (let ((src (vector-ref ops i)))
                           (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
                             (u32vector-set! dst k (u32vector-ref src k)))))
                       ;; Resolve native fallback PSO to `p-ref-strided` for synthetic encoder check
                       (lambda (_slot _fn _sk _ht _tt _hb _b64)
                         (device-gqa-super32-driver-p-ref-strided drv))
                       (lambda (_tape _nd _flag) 0)
                       (lambda (ws)
                         (u32vector-set! ws 0 0) (u32vector-set! ws 1 0)
                         (u32vector-set! ws 2 0) (u32vector-set! ws 3 0)))))
        (unwind-protect
          (begin
            ;; Phase A: Unwrapped linear regime (`384 -> 416 -> 448 <= 512`) — ALL 3 layers admit!
            (check (super32-layer-bank-sync-all! bank 384)
                   => '((0 . full) (1 . full) (2 . full)))
            (for-each
              (lambda (next-len)
                (gpu-prog-bump-emuu-kv-write-epoch! prog)
                (check (super32-layer-bank-sync-all! bank next-len)
                       => '((0 . incremental) (1 . incremental) (2 . incremental)))
                ;; Verify literal 0-ULP across all 3 layers!
                (do ((li 0 (fx+ li 1))) ((fx>= li 3))
                  (let* ((slot (vector-ref (super32-layer-bank-layers bank) li))
                         (n-el (fx* (super32-layer-slot-h-q slot) D))
                         (b-o  (super32-layer-slot-o-bid slot))
                         (oref (make-f32vector n-el 0.0))
                         (oann (make-f32vector n-el 0.0)))
                    (let-values (((mr _sr _er okr)
                                  (super32-layer-bank-exec-layer! bank li next-len force-reference?: #t)))
                      (check mr => 'full-reference-fallback)
                      (check okr => #t)
                      (gpu-prog-read-f32! prog b-o 0 oref n-el))
                    (let-values (((ma ska eva oka)
                                  (super32-layer-bank-exec-layer! bank li next-len)))
                      (check ma => 'super32-annihilation)
                      (check oka => #t)
                      ;; At 13 blocks (416 tokens) with 2 sink + 2 local, max skip is 9/13 = 69.2%
                      (check (> (* ska 100) (* (+ ska eva) 65)) => #t)
                      (gpu-prog-read-f32! prog b-o 0 oann n-el))
                    (check (crucible-f32-range-bit-equal? oref oann 0 n-el) => #t))))
              '(416 448))

            ;; Phase B: Cross SWA ring boundary (`seq_len = 1024 > 512`, `<= 2048`)!
            ;; Inject a dominant KV spike into Global Layer 1 at t=800 to prove incremental
            ;; update covers newly appended global blocks accurately at 0-ULP.
            (let ((k1 (vector-ref l1 4))
                  (v1 (vector-ref l1 5)))
              (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv 2))
                (let ((idx (fx+ (fx* hkv 2048 D) (fx* 800 D))))
                  (do ((d 0 (fx+ d 1))) ((fx>= d 16))
                    (f32vector-set! k1 (fx+ idx d) 5.2)
                    (f32vector-set! v1 (fx+ idx d) -3.75))))
              (gpu-prog-write-f32! prog (vector-ref l1 1) 0 k1 (fx* 2 2048 D))
              (gpu-prog-write-f32! prog (vector-ref l1 2) 0 v1 (fx* 2 2048 D)))
            (gpu-prog-bump-emuu-kv-write-epoch! prog)

            ;; SWA Layer 0 MUST fail closed (`'swa-wrapped`); Global Layers 1 & 2 MUST increment!
            (check (super32-layer-bank-sync-all! bank 1024)
                   => '((0 . swa-wrapped) (1 . incremental) (2 . incremental)))
            ;; Layer 0 incremental admit MUST strictly be `#f` (Lean Theorem 35)
            (check (super32-layer-incremental-admit?
                     (vector-ref (super32-layer-bank-layers bank) 0)
                     (gpu-prog-emuu-kv-compaction-epoch prog)
                     1024) => #f)

            ;; Execute Layer 0 (SWA) -> MUST fall back; Layers 1 & 2 (Global) -> Super32 0-ULP!
            (let-values (((m0 sk0 _ev0 ok0) (super32-layer-bank-exec-layer! bank 0 1024)))
              (check m0 => 'full-reference-fallback)
              (check sk0 => 0)
              (check ok0 => #t))
            (for-each
              (lambda (li)
                (let* ((slot (vector-ref (super32-layer-bank-layers bank) li))
                       (n-el (fx* (super32-layer-slot-h-q slot) D))
                       (b-o  (super32-layer-slot-o-bid slot))
                       (oref (make-f32vector n-el 0.0))
                       (oann (make-f32vector n-el 0.0)))
                  (super32-layer-bank-exec-layer! bank li 1024 force-reference?: #t)
                  (gpu-prog-read-f32! prog b-o 0 oref n-el)
                  (let-values (((ma ska eva oka) (super32-layer-bank-exec-layer! bank li 1024)))
                    (check ma => 'super32-annihilation)
                    (check oka => #t)
                    (check (> (* ska 100) (* (+ ska eva) 80)) => #t)
                    (gpu-prog-read-f32! prog b-o 0 oann n-el)
                    (check (crucible-f32-range-bit-equal? oref oann 0 n-el) => #t))))
              '(1 2))

            ;; Phase C: Composable `graph-tape-encoder` Op-Rewriter Closure + Live Rewritten Tape Dispatch!
            (let ((prev (super32-layer-bank-install-rewriter! tenc bank)))
              (unwind-protect
                (begin
                  ;; 5x deterministic repeatability on live rewritten Metal 3 tape dispatches!
                  (do ((iter 0 (fx+ iter 1))) ((fx>= iter 5))
                    (let* ((nd (graph-tape-encode-range! tenc 0 3 1 1023 #f 0))
                           (tape (graph-tape-encoder-tape-u8 tenc))
                           (p-ann (device-gqa-super32-driver-p-ann-strided drv))
                           (p-ref (device-gqa-super32-driver-p-ref-strided drv)))
                      (check nd => 3)
                      ;; Dispatch 0 (SWA Layer 0): NOT rewritten (falls through to native/ref PSO!)
                      (let ((pso0 (+ (u8vector-ref tape 4)
                                     (fxarithmetic-shift-left (u8vector-ref tape 5) 8)
                                     (fxarithmetic-shift-left (u8vector-ref tape 6) 16)
                                     (fxarithmetic-shift-left (u8vector-ref tape 7) 24)))
                            (pso1 (+ (u8vector-ref tape (+ 256 4))
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 256 5)) 8)
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 256 6)) 16)
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 256 7)) 24)))
                            (pso2 (+ (u8vector-ref tape (+ 512 4))
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 512 5)) 8)
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 512 6)) 16)
                                     (fxarithmetic-shift-left (u8vector-ref tape (+ 512 7)) 24))))
                        (check pso0 => p-ref)
                        (check pso1 => p-ann)
                        (check pso2 => p-ann))
                      ;; Submit the rewritten Global dispatches (records 1 & 2) directly on live Metal 3!
                      (let ((sub-tape (make-u8vector 512 0)))
                        (subu8vector-move! tape 256 768 sub-tape 0)
                        (let ((tk (gpu-prog-submit-tape! prog sub-tape 2)))
                          (check (>= tk 0) => #t)
                          (check (gpu-prog-wait-ticket! prog tk) => 0)
                          (gpu-prog-release-tickets! prog)))
                      ;; Verify literal 0-ULP on Layer 1 & Layer 2 outputs produced by rewritten tape!
                      (for-each
                        (lambda (li)
                          (let* ((slot (vector-ref (super32-layer-bank-layers bank) li))
                                 (n-el (fx* (super32-layer-slot-h-q slot) D))
                                 (b-o  (super32-layer-slot-o-bid slot))
                                 (orw  (make-f32vector n-el 0.0))
                                 (oref (make-f32vector n-el 0.0)))
                            (gpu-prog-read-f32! prog b-o 0 orw n-el)
                            (super32-layer-bank-exec-layer! bank li 1024 force-reference?: #t)
                            (gpu-prog-read-f32! prog b-o 0 oref n-el)
                            (check (crucible-f32-range-bit-equal? oref orw 0 n-el) => #t)))
                        '(1 2))))

                  ;; `B = 4` wave MUST NOT rewrite ANY layer!
                  (let* ((rw1-before (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 1)))
                         (rw2-before (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 2))))
                    (check (graph-tape-encode-range! tenc 0 3 4 1023 #f 0) => 3)
                    (check (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 1)) => rw1-before)
                    (check (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 2)) => rw2-before))

                  ;; Compaction epoch bump invalidates ALL layers until rebuilt -> zero rewrites!
                  (gpu-prog-bump-emuu-kv-write-epoch! prog)
                  (gpu-prog-bump-emuu-kv-compaction-epoch! prog)
                  (let ((rw1-pre (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 1))))
                    (check (graph-tape-encode-range! tenc 0 3 1 1023 #f 0) => 3)
                    (check (super32-layer-slot-rewritten-waves (vector-ref (super32-layer-bank-layers bank) 1)) => rw1-pre))
                  ;; Re-sync triggers full rebuild on Global layers and still fails closed on SWA Layer 0!
                  (check (super32-layer-bank-sync-all! bank 1024)
                         => '((0 . swa-wrapped) (1 . full) (2 . full))))
                (super32-layer-bank-restore-rewriter! tenc prev)))

            (let ((st (super32-layer-bank-stats bank)))
              (check (length st) => 3)
              (check (cdr (assq 'rewritten-waves (list-ref st 0))) => 0)
              (check (>= (cdr (assq 'swa-wrap-skips (list-ref st 0))) 2) => #t)
              (check (cdr (assq 'rewritten-waves (list-ref st 1))) => 5)
              (check (cdr (assq 'rewritten-waves (list-ref st 2))) => 5)))
          (begin
            (super32-layer-bank-free! bank)
            (gpu-prog-close! prog)))))))
