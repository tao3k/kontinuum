;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 E2E Closure Test for `runtime/wavefront/device-cps-annihilation-driver.ss`:
;;;   1) Chunked F-Streaming Persistent Multi-Layer `Q4_0` CPS FFN on live `gpu-program`
;;;      (`H=2048, F=2048, L=2`, 6->1 dispatch, literal `0-ULP` bit-exact parity,
;;;      dynamic accelerator core envelope, and fail-closed over-occupancy fallback).
;;;   2) GQA Super32 Directed-Affine IEEE-754 Machine-Epsilon Annihilation on live
;;;      `gpu-program` (`H_q=16, H_kv=4, N_kv=4096, D=64`, `> 90%` block skip,
;;;      literal `0-ULP` parity, KV write-epoch staleness guard catching injected
;;;      spike after `gpu-prog-set-pos!`, envelope rebuild restoration).
;;;   3) 5x Deterministic Repeatability on live Apple Silicon Metal 3.

(import :std/test
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :std/sync/atomic)

(export device-cps-annihilation-live-driver-test)

(def (%copy-f32-slice dst src n)
  (do ((i 0 (fx+ i 1))) ((fx>= i n) dst)
    (f32vector-set! dst i (f32vector-ref src i))))

(def device-cps-annihilation-live-driver-test
  (test-suite "Live device-program Chunked CPS FFN & GQA Super32 Annihilation Driver E2E"

    (test-case "1. Live device-program Chunked CPS FFN: 0-ULP parity, dynamic cores & over-occupancy fallback"
      (let* ((prog (gpu-prog-create #f 4096))
             (B 4) (H 2048) (F 2048) (L 2) (chunk-f 1024)
             (nblk-h (fxarithmetic-shift-right H 5))
             (nblk-f (fxarithmetic-shift-right F 5))
             (rng    (make-atomic-box #xC0DEC0DE))
             (x-init (crucible-seed-f32-vec (fx* B H) 0.25 rng))
             (w-norm (crucible-seed-f32-vec (fx* L H) 0.50 rng))
             (w-gate (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.08 rng))
             (w-up   (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.08 rng))
             (w-down (crucible-seed-q4-0-weights-u8 (fx* L H) F 0.06 rng))
             (drv    (device-cps-ffn-create! prog n-warps: 8 h-cap: H chunk-f: chunk-f))
             (b-xa   (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
             (b-xb   (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
             (b-xn   (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
             (b-h    (gpu-prog-alloc-raw-buf! prog (fx* B F 4) 0))
             (b-wn   (gpu-prog-alloc-raw-buf! prog (fx* L H 4) 0))
             (b-wg   (gpu-prog-alloc-raw-buf! prog (u8vector-length w-gate) 0))
             (b-wu   (gpu-prog-alloc-raw-buf! prog (u8vector-length w-up) 0))
             (b-wd   (gpu-prog-alloc-raw-buf! prog (u8vector-length w-down) 0))
             (out-ref (make-f32vector (fx* B H) 0.0))
             (out-cps (make-f32vector (fx* B H) 0.0))
             (out-fb  (make-f32vector (fx* B H) 0.0)))
        (unwind-protect
          (begin
            (gpu-prog-write-f32! prog b-wn 0 w-norm (fx* L H))
            (gpu-prog-write-u8!  prog b-wg 0 w-gate (u8vector-length w-gate))
            (gpu-prog-write-u8!  prog b-wu 0 w-up   (u8vector-length w-up))
            (gpu-prog-write-u8!  prog b-wd 0 w-down (u8vector-length w-down))

            ;; Check dynamic hardware envelope (zero hardcoded 19)
            (let* ((st (device-cps-ffn-stats drv))
                   (cores (cdr (assq 'gpu-cores st)))
                   (max-tgs (cdr (assq 'max-active-tgs st))))
              (check (> cores 0) => #t)
              (check (= cores (crucible-active-gpu-cores)) => #t)
              (check (device-cps-ffn-admit? B H F chunk-f L) => #t)
              ;; Over-occupancy strictly rejected (batch > max-active-tgs)
              (check (device-cps-ffn-admit? (fx+ max-tgs 1) H F chunk-f L) => #f)
              ;; SRAM overflow strictly rejected
              (check (device-cps-ffn-admit? B 4096 4096 1024 L h-cap: 4096 sram-budget: 32768) => #f))

            ;; 1a. Force sequential reference (`3*L = 6` dispatches)
            (gpu-prog-write-f32! prog b-xa 0 x-init (fx* B H))
            (let-values (((m-ref nd-ref ok-ref)
                          (device-cps-ffn-exec!
                            drv b-xa b-xb b-xn b-h b-wn b-wg b-wu b-wd
                            B H F L force-reference?: #t)))
              (check m-ref => 'sequential-reference)
              (check nd-ref => 6)
              (check ok-ref => #t)
              (gpu-prog-read-f32! prog b-xa 0 out-ref (fx* B H))
              (check (crucible-f32-all-finite-nonzero? out-ref (fx* B H)) => #t))

            ;; 1b. Persistent Chunked CPS Megakernel (`1` dispatch) -> literal `0-ULP` parity
            (gpu-prog-write-f32! prog b-xa 0 x-init (fx* B H))
            (let-values (((m-cps nd-cps ok-cps)
                          (device-cps-ffn-exec!
                            drv b-xa b-xb b-xn b-h b-wn b-wg b-wu b-wd
                            B H F L)))
              (check m-cps => 'cps-megakernel)
              (check nd-cps => 1)
              (check ok-cps => #t)
              (gpu-prog-read-f32! prog b-xa 0 out-cps (fx* B H))
              (check (crucible-f32-range-bit-equal? out-ref out-cps 0 (fx* B H)) => #t))

            ;; 1c. Fail-closed over-occupancy fallback on a restricted 1-core driver (`B=4 > 1*2`)
            (let ((drv-tiny (device-cps-ffn-create! prog n-warps: 8 h-cap: H chunk-f: chunk-f
                                                    gpu-cores: 1 k-res: 2)))
              (gpu-prog-write-f32! prog b-xa 0 x-init (fx* B H))
              (let-values (((m-fb nd-fb ok-fb)
                            (device-cps-ffn-exec!
                              drv-tiny b-xa b-xb b-xn b-h b-wn b-wg b-wu b-wd
                              B H F L)))
                (check m-fb => 'sequential-reference)
                (check nd-fb => 6)
                (check ok-fb => #t)
                (gpu-prog-read-f32! prog b-xa 0 out-fb (fx* B H))
                (check (crucible-f32-range-bit-equal? out-ref out-fb 0 (fx* B H)) => #t)))

            ;; 1d. 5x deterministic repeatability on live Metal 3
            (let ((tmp (make-f32vector (fx* B H) 0.0)))
              (do ((iter 0 (fx+ iter 1))) ((fx>= iter 5))
                (gpu-prog-write-f32! prog b-xa 0 x-init (fx* B H))
                (let-values (((m nd ok?)
                              (device-cps-ffn-exec!
                                drv b-xa b-xb b-xn b-h b-wn b-wg b-wu b-wd
                                B H F L)))
                  (check m => 'cps-megakernel)
                  (check nd => 1)
                  (check ok? => #t)
                  (gpu-prog-read-f32! prog b-xa 0 tmp (fx* B H))
                  (check (crucible-f32-range-bit-equal? out-ref tmp 0 (fx* B H)) => #t)))))
          (gpu-prog-close! prog))))

    (test-case "2. Live device-program GQA Super32 Annihilation: 0-ULP skip, KV epoch staleness guard & 5x repeatability"
      (let* ((prog  (gpu-prog-create #f 8192))
             (H-q 16) (H-kv 4) (N-kv 4096) (D 64)
             (N-blk (fxquotient N-kv 32))
             (rng   (make-atomic-box #xBEEF1234))
             (q-v   (make-f32vector (fx* H-q D) 0.0))
             (k-v   (make-f32vector (fx* H-kv N-kv D) 0.0))
             (v-v   (crucible-seed-f32-vec (fx* H-kv N-kv D) 0.35 rng))
             (drv   (device-gqa-super32-create! prog))
             (b-q   (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (b-k   (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-kv D 4) 0))
             (b-v   (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-kv D 4) 0))
             (b-kmn (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-blk D 4) 0))
             (b-kmx (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-blk D 4) 0))
             (b-o   (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (o-ref (make-f32vector (fx* H-q D) 0.0))
             (o-ann (make-f32vector (fx* H-q D) 0.0))
             (o-mut-ref (make-f32vector (fx* H-q D) 0.0))
             (o-stale   (make-f32vector (fx* H-q D) 0.0))
             (o-rebuilt (make-f32vector (fx* H-q D) 0.0)))
        ;; Construct realistic sink-dominant + low-norm far KV distribution
        (do ((h 0 (fx+ h 1))) ((fx>= h H-q))
          (do ((d 0 (fx+ d 1))) ((fx>= d D))
            (f32vector-set! q-v (fx+ (fx* h D) d) (if (fx< d 16) 4.0 0.05))))
        (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv H-kv))
          (let ((base (fx* hkv N-kv D)))
            (do ((t 0 (fx+ t 1))) ((fx>= t N-kv))
              (let ((sink? (or (fx< t 4) (fx>= t (fx- N-kv 4)))))
                (do ((d 0 (fx+ d 1))) ((fx>= d D))
                  (let* ((r (crucible-xorshift32! rng))
                         (u (- (* (/ (exact->inexact (bitwise-and r #xFFFF)) 65535.0) 2.0) 1.0))
                         (val (if sink?
                                (if (fx< d 16) 4.0 (* 0.05 u))
                                (* 0.02 u))))
                    (f32vector-set! k-v (fx+ base (fx+ (fx* t D) d)) val)))))))
        (unwind-protect
          (begin
            (gpu-prog-write-f32! prog b-q 0 q-v (fx* H-q D))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv N-kv D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv N-kv D))

            ;; Before building envelopes, bounds-epoch == 0 != emuu-kv-write-epoch == 1 -> must NOT annihilate!
            (let-values (((m0 sk0 ev0 ok0)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D)))
              (check m0 => 'full-reference-fallback)
              (check sk0 => 0)
              (check ok0 => #t)
              (gpu-prog-read-f32! prog b-o 0 o-ref (fx* H-q D))
              (check (crucible-f32-all-finite-nonzero? o-ref (fx* H-q D)) => #t))

            ;; Build fresh envelopes -> stamps bounds-epoch == emuu-kv-write-epoch
            (check (device-gqa-super32-rebuild-envelopes!
                     drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D) => #t)
            (check (cdr (assq 'bounds-fresh? (device-gqa-super32-stats drv))) => #t)

            ;; Fresh Super32 annihilation: > 90% blocks skipped + literal 0-ULP bit-exact parity!
            (let-values (((m1 sk1 ev1 ok1)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D)))
              (check m1 => 'super32-annihilation)
              (check ok1 => #t)
              (check (> (* sk1 100) (* (+ sk1 ev1) 90)) => #t)
              (gpu-prog-read-f32! prog b-o 0 o-ann (fx* H-q D))
              (check (crucible-f32-range-bit-equal? o-ref o-ann 0 (fx* H-q D)) => #t))

            ;; Adversarial Red-Team KV Mutation Test:
            ;; Inject a huge dominant spike into middle block (t = 1024, previously skipped!)
            ;; and advance `gpu-prog-set-pos!` (which bumps `emuu-kv-write-epoch`).
            ;; Without the epoch staleness guard, stale `K_min`/`K_max` would falsely skip t=1024!
            (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv H-kv))
              (let ((idx (fx+ (fx* hkv N-kv D) (fx* 1024 D))))
                (do ((d 0 (fx+ d 1))) ((fx>= d 16))
                  (f32vector-set! k-v (fx+ idx d) 4.5)
                  (f32vector-set! v-v (fx+ idx d) 7.25))))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv N-kv D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv N-kv D))
            (gpu-prog-set-pos! prog 1025)
            (check (cdr (assq 'bounds-fresh? (device-gqa-super32-stats drv))) => #f)

            ;; Compute ground-truth full reference after mutation
            (let-values (((mr _skr _evr okr)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D
                            force-reference?: #t)))
              (check mr => 'full-reference-fallback)
              (check okr => #t)
              (gpu-prog-read-f32! prog b-o 0 o-mut-ref (fx* H-q D))
              ;; Verify the spike actually changed the attention output vs pre-mutation
              (check (crucible-f32-range-bit-equal? o-ref o-mut-ref 0 (fx* H-q D)) => #f))

            ;; Stale dispatch (auto-rebuild?: #f) MUST fail-closed to full reference -> 0-ULP!
            (let-values (((ms sks _evs oks)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D)))
              (check ms => 'full-reference-fallback)
              (check sks => 0)
              (check oks => #t)
              (gpu-prog-read-f32! prog b-o 0 o-stale (fx* H-q D))
              (check (crucible-f32-range-bit-equal? o-mut-ref o-stale 0 (fx* H-q D)) => #t))

            ;; Auto-rebuild restores fresh bounds and preserves literal 0-ULP on mutated KV + 5x repeatability!
            (do ((iter 0 (fx+ iter 1))) ((fx>= iter 5))
              (let-values (((ma ska eva oka)
                            (device-gqa-super32-exec!
                              drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D
                              auto-rebuild?: #t)))
                (check ma => 'super32-annihilation)
                (check oka => #t)
                (check (> (* ska 100) (* (+ ska eva) 90)) => #t)
                (gpu-prog-read-f32! prog b-o 0 o-rebuilt (fx* H-q D))
                (check (crucible-f32-range-bit-equal? o-mut-ref o-rebuilt 0 (fx* H-q D)) => #t))))
          (gpu-prog-close! prog))))

    (test-case "3. Live Incremental O(1) Tail-Block Super32 + Compaction Guard + Joint MIMO/CPS Plan (5x)"
      (let* ((prog     (gpu-prog-create #f 4096))
             (cps-drv  (device-cps-ffn-create! prog h-cap: 2048 chunk-f: 1024))
             (drv      (device-gqa-super32-create! prog))
             (H-q      16)
             (H-kv     4)
             (kv-cap   4096)
             (cap-blks (fxquotient (fx+ kv-cap 31) 32))
             (D        64)
             (rng      (make-atomic-box #x13572468))
             (q-v      (make-f32vector (fx* H-q D) 0.0))
             (k-v      (make-f32vector (fx* H-kv kv-cap D) 0.0))
             (v-v      (crucible-seed-f32-vec (fx* H-kv kv-cap D) 0.35 rng))
             (b-q      (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (b-k      (gpu-prog-alloc-raw-buf! prog (fx* H-kv kv-cap D 4) 0))
             (b-v      (gpu-prog-alloc-raw-buf! prog (fx* H-kv kv-cap D 4) 0))
             (b-kmn    (gpu-prog-alloc-raw-buf! prog (fx* H-kv cap-blks D 4) 0))
             (b-kmx    (gpu-prog-alloc-raw-buf! prog (fx* H-kv cap-blks D 4) 0))
             (b-o      (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (o-ref    (make-f32vector (fx* H-q D) 0.0))
             (o-ann    (make-f32vector (fx* H-q D) 0.0)))
        (do ((h 0 (fx+ h 1))) ((fx>= h H-q))
          (do ((d 0 (fx+ d 1))) ((fx>= d D))
            (f32vector-set! q-v (fx+ (fx* h D) d) (if (fx< d 16) 4.0 0.05))))
        ;; Populate fixed-capacity strided multi-head KV buffer `[H_kv, kv_cap, D]`
        (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv H-kv))
          (let ((base (fx* hkv kv-cap D)))
            (do ((t 0 (fx+ t kv-cap))) ((fx>= t kv-cap))
              (let ((sink? (fx< t 4)))
                (do ((d 0 (fx+ d 1))) ((fx>= d D))
                  (let* ((r (crucible-xorshift32! rng))
                         (u (- (* (/ (exact->inexact (bitwise-and r #xFFFF)) 65535.0) 2.0) 1.0))
                         (val (if sink?
                                (if (fx< d 16) 4.0 (* 0.05 u))
                                (* 0.02 u))))
                    (f32vector-set! k-v (fx+ base (fx+ (fx* t D) d)) val)))))))
        (unwind-protect
          (begin
            (gpu-prog-write-f32! prog b-q 0 q-v (fx* H-q D))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv kv-cap D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv kv-cap D))

            ;; Initial full build at n_kv = 2048 (`64 * 4 = 256` blocks)
            (let-values (((k0 ok0)
                          (device-gqa-super32-sync-envelopes!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv 2048 D kv-cap: kv-cap)))
              (check k0 => 'full)
              (check ok0 => #t))
            (let ((st0 (device-gqa-super32-stats drv)))
              (check (cdr (assq 'full-rebuilds st0)) => 1)
              (check (cdr (assq 'incremental-rebuilds st0)) => 0)
              (check (cdr (assq 'blocks-rebuilt st0)) => (fx* 64 H-kv)))

            ;; Step 1..4: Monotonic decode appends across partial & full block boundaries:
            ;;   2048 -> 2060 (1 dirty block/head = 4 blocks total vs 65*4=260 full!)
            ;;   2060 -> 2096 (2 dirty blocks/head = 8 blocks — recomputes partial blk 64 + new blk 65!)
            ;;   2096 -> 2120 (2 dirty blocks/head = 8 blocks — recomputes partial blk 65 + new blk 66!)
            ;;   2120 -> 2144 (1 dirty block/head = 4 blocks — recomputes partial blk 66 to exact boundary!)
            ;; Inject a dominant tail spike at t=2058 (inside partial block 64) to prove
            ;; partial tail block recomputation is genuinely exact `0-ULP`!
            (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv H-kv))
              (let ((idx (fx+ (fx* hkv kv-cap D) (fx* 2058 D))))
                (do ((d 0 (fx+ d 1))) ((fx>= d 16))
                  (f32vector-set! k-v (fx+ idx d) 4.25)
                  (f32vector-set! v-v (fx+ idx d) 5.5))))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv kv-cap D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv kv-cap D))

            (for-each
              (lambda (pair)
                (let ((next-n   (car pair))
                      (exp-blks (cdr pair)))
                  (gpu-prog-bump-emuu-kv-write-epoch! prog)
                  ;; Joint MIMO + CPS + Super32 plan recommends `'incremental-tail`
                  (let ((plan (device-wave-cps-super32-admit-plan
                                cps-drv drv 4 128 256 kv-cap 2048 2048 2 H-q H-kv next-n D
                                kv-cap: kv-cap)))
                    (check (cdr (assq 'mimo-admitted? plan)) => #t)
                    (check (cdr (assq 'cps-ffn-admitted? plan)) => #t)
                    (check (cdr (assq 'super32-incremental-allowed? plan)) => #t)
                    (check (cdr (assq 'recommended-envelope-action plan)) => 'incremental-tail))
                  (let ((before-blks (cdr (assq 'blocks-rebuilt (device-gqa-super32-stats drv)))))
                    (let-values (((k-sync ok-sync)
                                  (device-gqa-super32-sync-envelopes!
                                    drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv next-n D kv-cap: kv-cap)))
                      (check k-sync => 'incremental)
                      (check ok-sync => #t))
                    (let ((after-blks (cdr (assq 'blocks-rebuilt (device-gqa-super32-stats drv)))))
                      (check (fx- after-blks before-blks) => (fx* exp-blks H-kv))))
                  ;; Verify literal 0-ULP parity vs full reference at every incremental step
                  (let-values (((mr _skr _evr okr)
                                (device-gqa-super32-exec!
                                  drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv next-n D
                                  kv-cap: kv-cap force-reference?: #t))
                               ((ma ska eva oka)
                                (device-gqa-super32-exec!
                                  drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv next-n D
                                  kv-cap: kv-cap)))
                    (check mr => 'full-reference-fallback)
                    (check ma => 'super32-annihilation)
                    (check (and okr oka) => #t)
                    (check (> (* ska 100) (* (+ ska eva) 85)) => #t)
                    (gpu-prog-read-f32! prog b-o 0 o-ann (fx* H-q D))
                    ;; Re-run ref to read o-ref (since both write b-o)
                    (device-gqa-super32-exec!
                      drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv next-n D
                      kv-cap: kv-cap force-reference?: #t)
                    (gpu-prog-read-f32! prog b-o 0 o-ref (fx* H-q D))
                    (check (crucible-f32-range-bit-equal? o-ref o-ann 0 (fx* H-q D)) => #t))))
              '((2060 . 1) (2096 . 2) (2120 . 2) (2144 . 1)))

            ;; Adversarial Red-Team Compaction Test:
            ;; Mutate an earlier block (t = 512) and bump compaction epoch (simulating KV compaction!).
            ;; Explicit incremental tail update MUST strictly return `#f` (fail-closed, Lean Theorem 32)!
            (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv H-kv))
              (let ((idx (fx+ (fx* hkv kv-cap D) (fx* 512 D))))
                (do ((d 0 (fx+ d 1))) ((fx>= d 16))
                  (f32vector-set! k-v (fx+ idx d) 4.6)
                  (f32vector-set! v-v (fx+ idx d) -6.25))))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv kv-cap D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv kv-cap D))
            (gpu-prog-bump-emuu-kv-write-epoch! prog)
            (gpu-prog-bump-emuu-kv-compaction-epoch! prog)

            (check (device-gqa-super32-update-tail-envelopes!
                     drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv 2144 D kv-cap: kv-cap) => #f)
            (let ((plan-c (device-wave-cps-super32-admit-plan
                            cps-drv drv 4 128 256 kv-cap 2048 2048 2 H-q H-kv 2144 D
                            kv-cap: kv-cap)))
              (check (cdr (assq 'super32-incremental-allowed? plan-c)) => #f)
              (check (cdr (assq 'recommended-envelope-action plan-c)) => 'full-rebuild))

            ;; Without auto-rebuild, exec MUST fall back to full reference (0-ULP on compacted KV!)
            (let-values (((mc skc _evc okc)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv 2144 D kv-cap: kv-cap)))
              (check mc => 'full-reference-fallback)
              (check skc => 0)
              (check okc => #t)
              (gpu-prog-read-f32! prog b-o 0 o-ref (fx* H-q D)))

            ;; `auto-rebuild?: #t` automatically detects compaction mismatch -> full rebuild -> 0-ULP + 5x!
            (do ((iter 0 (fx+ iter 1))) ((fx>= iter 5))
              (let-values (((ma ska eva oka)
                            (device-gqa-super32-exec!
                              drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv 2144 D
                              kv-cap: kv-cap auto-rebuild?: #t)))
                (check ma => 'super32-annihilation)
                (check oka => #t)
                (check (> (* ska 100) (* (+ ska eva) 85)) => #t)
                (gpu-prog-read-f32! prog b-o 0 o-ann (fx* H-q D))
                (check (crucible-f32-range-bit-equal? o-ref o-ann 0 (fx* H-q D)) => #t)))
            (let ((st-end (device-gqa-super32-stats drv)))
              (check (cdr (assq 'full-rebuilds st-end)) => 2)
              (check (cdr (assq 'incremental-rebuilds st-end)) => 4)))
          (gpu-prog-close! prog)))

    (test-case "4. Adversarial Live Metal 3 Sign-Cancelled o_d == 0 Floor Guard (Theorem 41)"
      (let* ((prog  (gpu-prog-create #f 2048))
             (H-q 4) (H-kv 1) (N-kv 512) (D 64)
             (N-blk (fxquotient N-kv 32))
             (q-v   (make-f32vector (fx* H-q D) 0.0))
             (k-v   (make-f32vector (fx* H-kv N-kv D) 0.0))
             (v-v   (make-f32vector (fx* H-kv N-kv D) 0.5))
             (drv   (device-gqa-super32-create! prog))
             (b-q   (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (b-k   (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-kv D 4) 0))
             (b-v   (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-kv D 4) 0))
             (b-kmn (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-blk D 4) 0))
             (b-kmx (gpu-prog-alloc-raw-buf! prog (fx* H-kv N-blk D 4) 0))
             (b-o   (gpu-prog-alloc-raw-buf! prog (fx* H-q D 4) 0))
             (o-ref (make-f32vector (fx* H-q D) 0.0))
             (o-ann (make-f32vector (fx* H-q D) 0.0)))
        ;; Strong sink tokens t=0..3 (`m_run = 32.0`) with EXACT sign cancellation on channel d=0:
        ;; `V[0,0]=+1.0, V[1,0]=-1.0, V[2,0]=+1.0, V[3,0]=-1.0` -> `o_d[0] == 0.0f`!
        (do ((h 0 (fx+ h 1))) ((fx>= h H-q))
          (do ((d 0 (fx+ d 1))) ((fx>= d 16))
            (f32vector-set! q-v (fx+ (fx* h D) d) 4.0)))
        (do ((t 0 (fx+ t 1))) ((fx>= t 4))
          (do ((d 0 (fx+ d 1))) ((fx>= d 16))
            (f32vector-set! k-v (fx+ (fx* t D) d) 4.0))
          (f32vector-set! v-v (fx* t D) (if (even? t) 1.0 -1.0)))
        ;; Middle blocks have zero K (`s_ub = 0 <= 32 - 18`) and non-zero V=0.5 on d=0:
        ;; without the adaptive `|o_d|` floor guard, skipping would corrupt `o_d[0]` away from ref!
        (unwind-protect
          (begin
            (gpu-prog-write-f32! prog b-q 0 q-v (fx* H-q D))
            (gpu-prog-write-f32! prog b-k 0 k-v (fx* H-kv N-kv D))
            (gpu-prog-write-f32! prog b-v 0 v-v (fx* H-kv N-kv D))
            (check (device-gqa-super32-rebuild-envelopes!
                     drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D) => #t)
            (let-values (((mr _skr _evr okr)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D
                            force-reference?: #t)))
              (check mr => 'full-reference-fallback)
              (check okr => #t)
              (gpu-prog-read-f32! prog b-o 0 o-ref (fx* H-q D)))
            (let-values (((ma ska eva oka)
                          (device-gqa-super32-exec!
                            drv b-q b-k b-v b-kmn b-kmx b-o H-q H-kv N-kv D)))
              (check ma => 'super32-annihilation)
              (check oka => #t)
              ;; Exact sign cancellation on d=0 (`o_d[0] == 0.0`) MUST block false skips fail-closed!
              (check ska => 0)
              (check (> eva 0) => #t)
              (gpu-prog-read-f32! prog b-o 0 o-ann (fx* H-q D))
              (check (crucible-f32-range-bit-equal? o-ref o-ann 0 (fx* H-q D)) => #t)))
          (gpu-prog-close! prog)))))))
