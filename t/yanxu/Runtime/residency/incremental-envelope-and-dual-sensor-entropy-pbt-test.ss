;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Adversarial Metal 3 Silicon PBT for Law 1 x Law 4 x Law 7 x Law 8
;;; Prefix-Safe Incremental O(1) Super32 Envelope Sync & Zero-Blind-Spot
;;; Dual-Sensor Silicon Entropy Unification (`Theorems IE-0..IE-3c` &
;;; `[RED-NEG-IE-1..5]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-envelope-sync
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/residency/epistemic-chat-certified-holographic)

(export incremental-envelope-and-dual-sensor-entropy-pbt-test)

(def (%f16-from-f32-bits (x : :flonum)) => :fixnum
  (let* ((u  (f32->u32-bits x))
         (sg (bitwise-and (arithmetic-shift u -16) #x8000))
         (ex (- (bitwise-and (arithmetic-shift u -23) #xFF) 127))
         (mn (bitwise-and u #x7FFFFF)))
    (cond
      ((<= ex -15) sg)
      ((>= ex 16)  (bitwise-ior sg #x7C00))
      (else (bitwise-ior sg (arithmetic-shift (+ ex 15) 10) (arithmetic-shift mn -13))))))

(def (%fill-kv-pattern! prog k-bid n-toks h-kv dim seed-base)
  (let* ((stride (* h-kv dim))
         (u16    (make-u16vector (* n-toks stride) 0)))
    (do ((t 0 (+ t 1))) ((>= t n-toks))
      (do ((h 0 (+ h 1))) ((>= h h-kv))
        (do ((d 0 (+ d 1))) ((>= d dim))
          (let* ((val (* 0.05 (exact->inexact (- (modulo (+ (* t 17) (* h 31) (* d 7) seed-base) 29) 14))))
                 (idx (+ (* t stride) (* h dim) d)))
            (u16vector-set! u16 idx (%f16-from-f32-bits val))))))
    (let* ((nu  (u16vector-length u16))
           (u8  (make-u8vector (* nu 2) 0)))
      (do ((i 0 (+ i 1))) ((>= i nu))
        (let ((v (u16vector-ref u16 i)))
          (u8vector-set! u8 (* i 2) (bitwise-and v #xFF))
          (u8vector-set! u8 (+ (* i 2) 1) (bitwise-and (arithmetic-shift v -8) #xFF))))
      (gpu-prog-write-u8! prog k-bid 0 u8 (u8vector-length u8)))))

(def (%read-buf-u32 prog bid nbytes)
  (let* ((nw (quotient nbytes 4))
         (u32 (make-u32vector nw 0)))
    (gpu-prog-read-u32! prog bid 0 u32 nw)
    u32))

(def incremental-envelope-and-dual-sensor-entropy-pbt-test
  (test-suite "Law 1x4x7x8 Prefix-Safe Incremental O(1) Envelope Sync & Dual-Sensor Silicon Entropy"

    (test-case "IE-1a..1d & [RED-NEG-IE-1..2]: plan-incremental-env-sync exact state machine"
      ;; Uninitialized (`indexed = 0`) -> full-rebuild
      (check (plan-incremental-env-sync 0 2560 1 -1 1 -1 1 -1) => 'full-rebuild)
      ;; Already synced (`complete == hist`, epochs equal) -> noop
      (check (plan-incremental-env-sync 2560 2560 1 1 5 5 1 1) => 'noop)
      ;; Intra-block monotonic tail advance -> zero-dispatch-refresh (`0` GPU blocks!)
      (check (plan-incremental-env-sync 2560 2575 1 1 6 5 2 1) => 'zero-dispatch-refresh)
      ;; Cross-block monotonic tail advance -> O(1) incremental range `(80 . 81)`
      (check (plan-incremental-env-sync 2560 2595 1 1 7 6 2 2) => '(80 . 81))
      ;; [RED-NEG-IE-2]: Partial tail block (`3503 = 32*109 + 15`) MUST recompute block 109!
      (check (plan-incremental-env-sync 3503 3520 1 1 9 7 1 1) => '(109 . 110))
      ;; [RED-NEG-IE-1]: Equal-length prompt overwrite (`curPrefixEp = 2 != envPrefixEp = 1`) -> FAIL CLOSED!
      (check (plan-incremental-env-sync 2560 2560 2 1 8 7 1 1) => 'full-rebuild)
      ;; Non-monotonic rewind (`indexed = 2560 > pos0 = 2528`) -> FAIL CLOSED!
      (check (plan-incremental-env-sync 2560 2528 1 1 8 7 1 1) => 'full-rebuild)
      ;; Short context (`pos0 < 32`) -> noop
      (check (plan-incremental-env-sync 0 16 1 -1 1 -1 1 -1) => 'noop))

    (test-case "IE-2a..2c & [RED-NEG-IE-4]: exact-margin->conservative-entropy-bits fail-closed & antitone"
      ;; NaN, +Inf, -Inf, negative margin -> 16.0 bits (> 3.50 spike threshold!)
      (check (exact-margin->conservative-entropy-bits +nan.0) => 16.0)
      (check (exact-margin->conservative-entropy-bits +inf.0) => 16.0)
      (check (exact-margin->conservative-entropy-bits -inf.0) => 16.0)
      (check (exact-margin->conservative-entropy-bits -0.01)  => 16.0)
      ;; Exact tie (0.0 nats) -> 4.50 bits (> 3.50 spike threshold -> ZeroUlpExact!)
      (check (exact-margin->conservative-entropy-bits 0.0)    => 4.5)
      (check (> (exact-margin->conservative-entropy-bits 0.0) 3.5) => #t)
      ;; Moderate & confident margins strictly antitone
      (let ((h0 (exact-margin->conservative-entropy-bits 0.0))
            (h1 (exact-margin->conservative-entropy-bits 1.0))
            (h2 (exact-margin->conservative-entropy-bits 2.0))
            (h4 (exact-margin->conservative-entropy-bits 4.0))
            (h5 (exact-margin->conservative-entropy-bits 5.0))
            (h8 (exact-margin->conservative-entropy-bits 8.0)))
        (check (and (>= h0 h1) (>= h1 h2) (>= h2 h4) (>= h4 h5) (>= h5 h8)) => #t)
        (check (and (> h1 3.5) (<= h2 3.5) (> h2 1.0) (<= h5 1.0) (= h8 0.0)) => #t)))

    (test-case "IE-3a..3c & [RED-NEG-IE-5]: EntropyTreeGovernor live silicon cold-probe guard"
      (let ((g (create-entropy-tree-governor 2380000000.0 #f #f)))
        ;; Absent sensor: baseline admits match-len >= 3
        (check (entropy-governor-admit-cold-probe? g 3 4 #f #f) => #t)
        ;; Observe high-surprisal live silicon entropy (4.2 bits > 3.50)
        (check (fl> (entropy-governor-observe-silicon-entropy! g 4.2) 3.5) => #t)
        ;; [RED-NEG-IE-5]: Weak cold probes (`match-len <= 2`) blocked on high surprisal!
        (check (entropy-governor-admit-cold-probe? g 1 4 #f #f) => #f)
        (check (entropy-governor-admit-cold-probe? g 2 4 #f #f) => #f)
        ;; Exact verbatim trigram `match-len >= 3`, hot streak, R1 strong-cons, and B=1 ALWAYS admitted!
        (check (entropy-governor-admit-cold-probe? g 3 4 #f #f) => #t)
        (check (entropy-governor-admit-cold-probe? g 1 4 #t #f) => #t)
        (check (entropy-governor-admit-cold-probe? g 1 4 #f #t) => #t)
        (check (entropy-governor-admit-cold-probe? g 1 1 #f #f) => #t)
        ;; NaN input fails closed to 16.0 bits!
        (check (entropy-governor-observe-silicon-entropy! g +nan.0) => 16.0)
        (check (entropy-governor-admit-cold-probe? g 2 4 #f #f) => #f)
        ;; Telemetry reports throttles >= 3
        (let ((st (entropy-governor-stats g)))
          (check (cdr (assq 'live-h-valid? st)) => #t)
          (check (>= (cdr (assq 'live-h-throttles st)) 3) => #t))))

    (test-case "IE-1 & [RED-NEG-IE-1..2] Real Metal 3 Silicon: O(1) incremental range sync matches full rebuild bit-for-bit"
      (let* ((kv-cap 512)
             (h-q    8)
             (h-kv   2)
             (dim    128)
             (prog   (gpu-prog-create #f kv-cap)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((q-b (gpu-prog-alloc-raw-buf! prog (* 16 h-q dim 4) 0))
                   (k-b (gpu-prog-alloc-raw-buf! prog (* kv-cap h-kv dim 2) 0))
                   (v-b (gpu-prog-alloc-raw-buf! prog (* kv-cap h-kv dim 2) 0))
                   (o-b (gpu-prog-alloc-raw-buf! prog (* 16 h-q dim 4) 0)))
              (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list q-b k-b v-b o-b) '()
                                   (list h-q h-kv dim kv-cap 0 0) (list (/ 1.0 (sqrt 128.0))))
              (let* ((bank-inc (certified-super32-bank-discover! prog certificate: BoundedKlCert.))
                     (bank-ref (certified-super32-bank-discover! prog certificate: BoundedKlCert.)))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; 1. Populate initial 303 tokens (9 complete blocks = 288 + partial block 9 with 15 toks!)
                    (%fill-kv-pattern! prog k-b 303 h-kv dim 11)
                    (gpu-prog-set-pos! prog 303)
                    ;; Sync bank-inc at 303 (full build #1, partial block 9)
                    (check (certified-super32-bank-sync-full! bank-inc 303) => #t)
                    (let ((st1 (certified-super32-bank-stats bank-inc)))
                      (check (cdr (assq 'full-env-builds st1)) => 1)
                      (check (cdr (assq 'incr-env-updates st1)) => 0))
                    ;; 2. Monotonic tail append to 352 (11 complete blocks!):
                    ;;    bank-inc MUST run O(1) incremental range `[9 .. 11)` (2 blocks, full-env-builds STAYS 1!)
                    (%fill-kv-pattern! prog k-b 352 h-kv dim 11)
                    (gpu-prog-set-pos! prog 352)
                    (let* ((s0  (vector-ref (certified-super32-bank-layers bank-inc) 0))
                           (act (plan-incremental-env-sync
                                  (certified-super32-layer-slot-indexed-n-kv s0) 352
                                  (gpu-prog-emuu-kv-prefix-epoch prog)
                                  (certified-super32-layer-slot-env-prefix-epoch s0)
                                  (gpu-prog-emuu-kv-write-epoch prog)
                                  (certified-super32-layer-slot-env-epoch s0)
                                  (gpu-prog-emuu-kv-compaction-epoch prog)
                                  (certified-super32-layer-slot-env-compaction-epoch s0))))
                      (check act => '(9 . 11))
                      (check (certified-super32-bank-sync-range! bank-inc 9 11 352 #f) => #t))
                    ;; Reference bank runs full rebuild `[0 .. 11)`
                    (check (certified-super32-bank-sync-full! bank-ref 352) => #t)
                    ;; Bit-for-bit equality across ALL 11 blocks (K_mu + K_var + Crest)!
                    (let* ((si   (vector-ref (certified-super32-bank-layers bank-inc) 0))
                           (sr   (vector-ref (certified-super32-bank-layers bank-ref) 0))
                           (capb (certified-super32-layer-slot-cap-blocks si))
                           (mn-sz (* h-kv capb dim 2))
                           (mx-sz (+ mn-sz (* h-kv capb 2)))
                           (st2   (certified-super32-bank-stats bank-inc)))
                      (check (cdr (assq 'full-env-builds st2)) => 1)
                      (check (cdr (assq 'incr-env-updates st2)) => 1)
                      (check (equal? (%read-buf-u32 prog (certified-super32-layer-slot-kmin-bid si) mn-sz)
                                     (%read-buf-u32 prog (certified-super32-layer-slot-kmin-bid sr) mn-sz)) => #t)
                      (check (equal? (%read-buf-u32 prog (certified-super32-layer-slot-kmax-bid si) mx-sz)
                                     (%read-buf-u32 prog (certified-super32-layer-slot-kmax-bid sr) mx-sz)) => #t))
                    ;; 3. [RED-NEG-IE-1]: Equal-length prompt overwrite (`reset!` + refill to SAME 352!)
                    ;;    MUST bump `emuu-kv-prefix-epoch` and force `full-rebuild`!
                    (gpu-prog-reset! prog)
                    (%fill-kv-pattern! prog k-b 352 h-kv dim 97)
                    (gpu-prog-set-pos! prog 352)
                    (let* ((s0  (vector-ref (certified-super32-bank-layers bank-inc) 0))
                           (act (plan-incremental-env-sync
                                  (certified-super32-layer-slot-indexed-n-kv s0) 352
                                  (gpu-prog-emuu-kv-prefix-epoch prog)
                                  (certified-super32-layer-slot-env-prefix-epoch s0)
                                  (gpu-prog-emuu-kv-write-epoch prog)
                                  (certified-super32-layer-slot-env-epoch s0)
                                  (gpu-prog-emuu-kv-compaction-epoch prog)
                                  (certified-super32-layer-slot-env-compaction-epoch s0))))
                      (check act => 'full-rebuild))
                ;; 4. Per-dyadic-class Split-K tape stability: alternating B=1 <-> B=4 <-> B=8 <-> B=16
                ;;    at fixed long context MUST NOT invalidate cached tapes!
                (let ((bnd (certified-super32-bank-splitk-bundle bank-inc)))
                  ;; Initial activation crosses 1024 -> #t once
                  (check (certified-mimo-bundle-prepare-wave! bnd 1 2768 86 2 2 8 2 128) => #t)
                  ;; First wave of each new dyadic class compiles its own tape without wiping B=1!
                  (check (certified-mimo-bundle-prepare-wave! bnd 8 2768 86 2 2 8 2 128) => #f)
                  (check (certified-mimo-bundle-prepare-wave! bnd 16 2768 86 2 2 8 2 128) => #f)
                  ;; Returning to B=1, B=8, B=6 (same class as 8), B=16 MUST NEVER invalidate!
                  (check (certified-mimo-bundle-prepare-wave! bnd 1 2772 86 2 2 8 2 128) => #f)
                  (check (certified-mimo-bundle-prepare-wave! bnd 8 2776 86 2 2 8 2 128) => #f)
                  (check (certified-mimo-bundle-prepare-wave! bnd 6 2780 86 2 2 8 2 128) => #f)
                  (check (certified-mimo-bundle-prepare-wave! bnd 16 2784 86 2 2 8 2 128) => #f)))
                  (lambda ()
                    (certified-super32-bank-free! bank-inc)
                    (certified-super32-bank-free! bank-ref))))))
          (lambda ()
            (gpu-prog-close! prog)))))))
