;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;; Second-Wave Low-Memory Killer Architecture — Heterogeneous CPU-NEON/AMX vs.
;;; GPU Page-In Arbitrage, Hardened 5D `.kbp` Bit-Plane Streaming, Hadamard
;;; Sub-2-Bit / TurboQuant QJL Compression & Live Serving Integration
;;; (`REQ-DELC-34`, `RT-90..RT-96`).

(import :std/test
        :std/vector/u8vector
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/residency/hadamard-subbit-codec
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/pager
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache)

(export hybrid-offload-bitplane-and-hadamard-subbit-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%dot-f32 (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (s 0.0))
      (if (fx>= i n) s
          (lp (fx+ i 1) (fl+ s (fl* (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%l2-f32 (a : :f32vector))
  (flsqrt (%dot-f32 a a)))

(def (%max-abs-f32 (a : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (m 0.0))
      (if (fx>= i n) m
          (lp (fx+ i 1) (flmax m (flabs (f32vector-ref a i))))))))

;; Build a synthetic valid or intentionally overlapping `.kbp` file for header
;; validation tests (`RT-90`) without requiring a multi-GiB GGUF on disk.
(def (%write-synth-kbp! path n-rows n-cols p0-off p0-b p1-off p1-b total-sz)
  (let ((buf (make-u8vector total-sz 0)))
    (u8vector-u32-native-set! buf 0  #x3150424B) ; magic
    (u8vector-u32-native-set! buf 4  1)          ; version
    (u8vector-u64-native-set! buf 8  n-rows)
    (u8vector-u64-native-set! buf 16 n-cols)
    (u8vector-u64-native-set! buf 40 p0-off)
    (u8vector-u64-native-set! buf 48 p0-b)
    (u8vector-u64-native-set! buf 56 p1-off)
    (u8vector-u64-native-set! buf 64 p1-b)
    (call-with-output-file (list path: path create: 'maybe truncate: #t)
      (lambda (p) (write-subu8vector buf 0 total-sz p)))))

(def hybrid-offload-bitplane-and-hadamard-subbit-test
  (test-suite "hybrid-offload-bitplane-and-hadamard-subbit (REQ-DELC-34, RT-90..RT-96)"

    (test-case "RT-90: BitplanePager strict header non-overlap, OOB slice guards, and atomic close fence"
      (let* ((bad-overlap "/tmp/kont-rt90-overlap.kbp")
             (bad-size    "/tmp/kont-rt90-badsize.kbp")
             (good-kbp    "/tmp/kont-rt90-good.kbp")
             (n-rows 64)
             (n-cols 64)
             (nb-row (quotient n-cols 32))
             (p0-b   (* n-rows nb-row 10))
             (p1-b   (* n-rows nb-row 8)))
        (try
          ;; 1. Overlapping Plane-0 & Plane-1 offsets (`p0-off == p1-off`) MUST fail closed!
          (%write-synth-kbp! bad-overlap n-rows n-cols 16384 p0-b 16384 p1-b 49152)
          (check (%raises? (lambda () (open-bitplane-pager! bad-overlap))) => #t)
          ;; 2. Undersized `p0-b` header spoofing MUST fail closed!
          (%write-synth-kbp! bad-size n-rows n-cols 16384 (- p0-b 10) 32768 p1-b 49152)
          (check (%raises? (lambda () (open-bitplane-pager! bad-size))) => #t)
          ;; 3. Valid non-overlapping 16 KiB aligned `.kbp` opens cleanly and enforces OOB & close fences!
          (%write-synth-kbp! good-kbp n-rows n-cols 16384 p0-b 32768 p1-b 49152)
          (let ((bp (open-bitplane-pager! good-kbp))
                (x-ok (make-f32vector n-cols 0.5))
                (x-short (make-f32vector 16 0.5))
                (y-ok (make-f32vector n-rows 0.0)))
            ;; OOB row-start / row-count and short x-f32 MUST fail closed BEFORE NEON FFI!
            (check (%raises? (lambda () (bitplane-matmul-plane0! bp x-short 1 0 n-rows))) => #t)
            (check (%raises? (lambda () (bitplane-matmul-plane0! bp x-ok 1 -1 n-rows))) => #t)
            (check (%raises? (lambda () (bitplane-matmul-plane0! bp x-ok 1 32 64))) => #t)
            (check (%raises? (lambda () (bitplane-upgrade-plane1! bp x-short 1 1 0 n-rows y-ok))) => #t)
            ;; Real Plane-0 + DOUBLE Plane-1 upgrade on the SAME `y0` buffer MUST be idempotent!
            (let* ((p0 (bitplane-matmul-plane0! bp x-ok 1 0 n-rows))
                   (y0 (.@ p0 y0-f32))
                   (u1 (bitplane-upgrade-plane1! bp x-ok 1 1 0 n-rows y0))
                   (u2 (bitplane-upgrade-plane1! bp x-ok 1 1 0 n-rows y0)))
              (check (.@ p0 nan-inf) => 0)
              (check (.@ u1 dirty-slots) => 1)
              (check (.@ u1 plane0-recompute-ops) => 0)
              (check (> (.@ u1 plane1-bytes-streamed) 0) => #t)
              ;; Second identical upgrade on already-upgraded slot streams ZERO bytes (`0` dirty slots)!
              (check (.@ u2 dirty-slots) => 0)
              (check (.@ u2 plane1-bytes-streamed) => 0))
            ;; Atomic close latch MUST reject all post-close ops!
            (close-bitplane-pager! bp)
            (check (%raises? (lambda () (bitplane-matmul-plane0! bp x-ok 1 0 n-rows))) => #t)
            (check (%raises? (lambda () (bitplane-upgrade-plane1! bp x-ok 1 1 0 n-rows y-ok))) => #t))
          (finally
            (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                      (list bad-overlap bad-size good-kbp))))))

    (test-case "RT-91: PredictivePager upfront eids-u32 & bitplane-topk-refine OOB guards"
      (let* ((good-kbp "/tmp/kont-rt91-good.kbp")
             (n-rows 64)
             (n-cols 64)
             (p0-b (* n-rows 2 10))
             (p1-b (* n-rows 2 8)))
        (try
          ;; Short eids-u32 MUST be rejected upfront before mapping any OS span!
          (check (%raises? (lambda ()
                             (predictive-pager-benchmark! 'fake-pager (make-u32vector 4 0) 8 4 2)))
                 => #t)
          (%write-synth-kbp! good-kbp n-rows n-cols 16384 p0-b 32768 p1-b 49152)
          (let ((bp (open-bitplane-pager! good-kbp))
                (x-ok (make-f32vector n-cols 0.25))
                (x-short (make-f32vector 8 0.25)))
            (check (%raises? (lambda () (bitplane-topk-refine! bp x-short 1 0 n-rows 4))) => #t)
            (check (%raises? (lambda () (bitplane-topk-refine! bp x-ok 1 -1 n-rows 4))) => #t)
            (check (%raises? (lambda () (bitplane-topk-refine! bp x-ok 1 32 64 4))) => #t)
            (close-bitplane-pager! bp))
          (finally
            (when (file-exists? good-kbp) (delete-file good-kbp))))))

    (test-case "RT-93 & RT-95: Hybrid CPU-NEON vs GPU page-in crossover, prefill guard, lane cap & progressive bitplane ledger"
      (let* ((p0b 1600000) ; ~1.55 MiB Plane-0 (10B/32)
             (p1b 1280000) ; ~1.25 MiB Plane-1 (8B/32) -> Q4 = 2.88 MiB
             (bud (+ p0b p0b p1b)) ; exact budget for 2 Plane-0 + 1 Plane-1 (4.48 MiB)
             (rtr (make-hybrid-compute-offload-router 4 16 p0b p1b bud
                                                      cpu-lane-cap: 2 max-cpu-batch: 8)))
        ;; 1. Single-token cold decode beats GPU page-in -> CPU-NEON in-place (`zero-eviction? = #t`)!
        (let ((d1 (hybrid-router-decide-expert rtr 0 3 1 reuse-hits: 1 pressure: 0)))
          (check (.@ d1 route) => 'cpu-neon-in-place)
          (check (.@ d1 zero-eviction?) => #t)
          (check (<= (.@ d1 cpu-us) (.@ d1 gpu-pagein-us)) => #t)
          (check (>= (.@ d1 crossover-n) 1) => #t))
        ;; 2. Large prefill batch (`n=64 > max-cpu-batch=8`) MUST NEVER starve on CPU (`RT-93`)!
        (let ((dpf (hybrid-router-decide-expert rtr 0 4 64 reuse-hits: 1 pressure: 0)))
          (check (.@ dpf route) => 'gpu-promote-q4)
          (check (.@ dpf reason) => 'prefill-batch-gpu-guard))
        ;; 3. Admissible ExFold donor short-circuits with 0B I/O & 0 FLOP!
        (let ((dex (hybrid-router-decide-expert rtr 0 5 1 exfold-donor-ready?: #t)))
          (check (.@ dex route) => 'exfold-zero)
          (check (.@ dex zero-eviction?) => #t))
        ;; 4. Bounded CPU lane acquisition strictly enforces `cpu-inflight <= cpu-lane-cap`!
        (check (hybrid-router-acquire-cpu-lane! rtr) => #t)
        (check (hybrid-router-acquire-cpu-lane! rtr) => #t)
        (check (hybrid-router-acquire-cpu-lane! rtr) => #f)
        ;; With CPU lanes saturated, even 1-token cold decode fails over to GPU cleanly!
        (let ((dsat (hybrid-router-decide-expert rtr 0 6 1 reuse-hits: 1 pressure: 0)))
          (check (not (eq? (.@ dsat route) 'cpu-neon-in-place)) => #t))
        (check (hybrid-router-release-cpu-lane! rtr) => 1)
        (check (hybrid-router-release-cpu-lane! rtr) => 0)
        ;; 5. Progressive `.kbp` Plane-0 -> Plane-1 budget ledger (`RT-95`):
        ;;    Cannot upgrade a cold slot before Plane-0 is resident!
        (check (hybrid-router-upgrade-bitplane-p1! rtr 0 0) => 'plane0-not-resident)
        (check (hybrid-router-register-bitplane-p0! rtr 0 0) => 'admitted-plane0)
        (check (hybrid-router-register-bitplane-p0! rtr 0 1) => 'admitted-plane0)
        ;;    Third Plane-0 exceeds budget (`3 * p0b > 2*p0b + p1b`) -> fail closed!
        (check (hybrid-router-register-bitplane-p0! rtr 0 2) => 'budget-exceeded)
        ;;    Upgrade slot (0,0) to Plane-0+1 fits exact budget -> admitted!
        (check (hybrid-router-upgrade-bitplane-p1! rtr 0 0) => 'upgraded-plane1)
        ;;    Repeat upgrade is 100% idempotent (0 bytes added, never double-charged)!
        (check (hybrid-router-upgrade-bitplane-p1! rtr 0 0) => 'already-plane0+1)
        ;;    Upgrade slot (0,1) exceeds budget -> fail closed (zero silent overshoot)!
        (check (hybrid-router-upgrade-bitplane-p1! rtr 0 1) => 'budget-exceeded)
        ;;    In-place Plane-1 demotion frees exact `p1b` while keeping Plane-0 resident!
        (check (hybrid-router-demote-bitplane-p1! rtr 0 0) => p1b)
        (check (hybrid-router-bitplane-state rtr 0 0) => 'plane0)
        (let ((tel (hybrid-router-telemetry rtr)))
          (check (<= (hash-get tel "resident_bitplane_bytes") bud) => #t)
          (check (hash-get tel "p1_idempotent_hits") => 1)
          (check (>= (hash-get tel "p1_budget_rejects") 2) => #t))))

    (test-case "RT-94: Hadamard FWHT orthogonality, outlier crest collapse, 1.58-bit ternary, TurboQuant QJL & sink protection"
      (let* ((d 64)
             (seed 1337)
             ;; Outlier spike vector: massive 64.0 outlier at channel 0!
             (spike (make-f32vector d 0.0)))
        (f32vector-set! spike 0 64.0)
        ;; 1. Non-power-of-2 dimension MUST fail closed!
        (check (power-of-two-dim? 48) => #f)
        (let-values (((s1 r1) (pack-hadamard-ternary-slab (make-f32vector 48 1.0) seed)))
          (check s1 => #f)
          (check r1 => 'non-power-of-two-dim))
        ;; 2. Attention-sink KV positions (`pos < 4`) MUST be protected from sub-2-bit compression!
        (check (subbit-kv-anchor-protected? 0 4 #f) => #t)
        (check (subbit-kv-anchor-protected? 3 4 #f) => #t)
        (check (subbit-kv-anchor-protected? 10 4 #t) => #t)
        (check (subbit-kv-anchor-protected? 10 4 #f) => #f)
        (let-values (((s2 r2) (pack-hadamard-ternary-slab spike seed token-pos: 1 sink-count: 4)))
          (check s2 => #f)
          (check r2 => 'anchor-sink-protected))
        ;; 3. Orthogonal FWHT preserves exact L2 norm & collapses outlier crest factor by `sqrt(64) = 8x`!
        (let ((rot (make-f32vector d 0.0)))
          (f32vector-set! rot 0 64.0)
          (hadamard-rademacher-rotate! rot seed d)
          (check (< (flabs (fl- (%l2-f32 rot) 64.0)) 1e-3) => #t)
          (check (< (flabs (fl- (%max-abs-f32 rot) 8.0)) 1e-3) => #t) ; 64 / sqrt(64) == 8.0!
          (hadamard-rademacher-unrotate! rot seed d)
          (check (< (flabs (fl- (f32vector-ref rot 0) 64.0)) 1e-3) => #t))
        ;; 4. 1.58-bit Ternary slab achieves >= 9.8x payload compression vs FP16 and rejects wrong seed!
        (let ((kvec (make-f32vector d 0.0))
              (qvec (make-f32vector d 0.0)))
          (let lp ((i 0))
            (when (fx< i d)
              (f32vector-set! kvec i (flsin (exact->inexact (+ i 1))))
              (f32vector-set! qvec i (flcos (exact->inexact (+ (* i 2) 1))))
              (lp (fx+ i 1))))
          ;; Inject massive outlier channel into kvec!
          (f32vector-set! kvec 7 25.0)
          (let-values (((tslab tr) (pack-hadamard-ternary-slab kvec seed)))
            (check tr => 'ok)
            (check (verify-hadamard-subbit-slab tslab expected-seed: seed expected-dim: d) => #t)
            (check (verify-hadamard-subbit-slab tslab expected-seed: (+ seed 1)) => #f)
            ;; Payload is ceil(64/5) = 13 bytes vs 128 bytes FP16 => 98461 bps (9.84x!)
            (check (>= (subbit-compression-ratio-bps d (- (u8vector-length tslab) 24)) 90000) => #t)
            (let-values (((bad-u bad-r) (unpack-hadamard-ternary-slab tslab (+ seed 1))))
              (check bad-u => #f)
              (check bad-r => 'invalid-or-seed-mismatch))
            (let-values (((rec rr) (unpack-hadamard-ternary-slab tslab seed)))
              (check rr => 'ok)
              ;; High cosine alignment even with a 25.0 outlier channel crushed to 1.58 bits!
              (let ((cos-sim (fl/ (%dot-f32 kvec rec) (fl* (%l2-f32 kvec) (%l2-f32 rec)))))
                (check (> cos-sim 0.85) => #t))))
          ;; 5. TurboQuant 2-bit Lloyd-Max + 1-bit QJL unbiased inner product (5.33x vs FP16)!
          (let-values (((qslab qr) (pack-turboquant-qjl-slab kvec seed)))
            (check qr => 'ok)
            ;; Payload is 64/4 + 64/8 = 24 bytes vs 128 bytes FP16 => 53333 bps (5.33x!)
            (check (>= (subbit-compression-ratio-bps d (- (u8vector-length qslab) 28)) 53000) => #t)
            (let-values (((est er) (turboquant-qjl-inner-product qvec qslab seed)))
              (check er => 'ok)
              (let* ((exact-ip (%dot-f32 qvec kvec))
                     (scale    (fl* (%l2-f32 qvec) (%l2-f32 kvec)))
                     (rel-err  (fl/ (flabs (fl- est exact-ip)) (flmax 1.0 scale))))
                (check (< rel-err 0.12) => #t)))
            ;; Seed mismatch on inner product MUST fail closed!
            (let-values (((bad-ip bad-r) (turboquant-qjl-inner-product qvec qslab (+ seed 99))))
              (check bad-ip => #f)
              (check bad-r => 'invalid-or-seed-mismatch))))))

    (test-case "RT-92 & RT-96: Live moe-strata-cache wires MixedPrecisionExpertPool so Stage-3 pressure demotes Q4->Q2 BEFORE cold eviction"
      (let* ((q4b   (* 4 1048576))  ; 4 MiB per Q4 expert
             (bud   (* 32 1048576)) ; 32 MiB expert budget
             (mp    (make-mixed-precision-expert-pool 2 8 q4b bud))
             (arb   (make-cross-plane-memory-arbitrator (* 64 1048576) (* 16 1048576) (* 16 1048576) bud expert-pool: mp))
             (hr    (make-hybrid-compute-offload-router 2 8 (quotient (* q4b 10) 18) (- q4b (quotient (* q4b 10) 18)) bud)))
        (try
          ;; Fill all 8 Q4 experts (32 MiB / 32 MiB = 0 free bytes) in the live mixed-precision pool
          (let lp ((e 0))
            (when (fx< e 8)
              (.call mp .admit-expert! 0 e 10 9000)
              (lp (fx+ e 1))))
          (install-live-moe-strata-cache! 2 8 2 q4b)
          (moe-strata-attach-low-memory-stack! mp arb hr)
          ;; Trigger Stage-3 pressure shed of 4 MiB -> MUST reclaim via Stage-A Q4->Q2 demotion
          ;; FIRST, keeping ALL 8 experts resident (0 cold evictions!)
          (let* ((reclaimed-mib (moe-strata-live-shed-and-evict! 4))
                 (tel (moe-strata-live-telemetry #f))
                 (mp-snap (hash-get tel "mixed_precision_telemetry")))
            (check (>= reclaimed-mib 4) => #t)
            (check (hash-get tel "mixed_precision_attached") => #t)
            (check (hash-get tel "cross_plane_arbitrator_attached") => #t)
            (check (hash-get tel "hybrid_router_attached") => #t)
            (check (> (hash-get mp-snap "demotions_total") 0) => #t)
            (check (hash-get mp-snap "evictions_total") => 0)
            (check (hash-get mp-snap "resident_slots") => 8))
          (finally
            (shutdown-live-moe-strata-cache!)
            (.call arb .close!)
            (.call mp .close!)))))))
