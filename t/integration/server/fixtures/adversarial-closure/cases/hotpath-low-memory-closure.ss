;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Declarative Fixture:
;;; Live Hot-Path Low-Memory Serving Closure (`REQ-DELC-36`, `RT-97..RT-103`).
;;;
;;; Verifies end-to-end live hot-path wiring of BOTH mixed-precision MoE arbitrage
;;; AND hybrid CPU-NEON/bitplane/sub-bit compression across:
;;;   - `runtime/residency/cold-kv-subbit-compactor.ss`
;;;   - `runtime/residency/hybrid-compute-offload-router.ss`
;;;   - `runtime/residency/features/memory-governor/governor.ss`
;;;   - `runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss`
;;;   - `server/scheduler-plane/kbp-bilinear-decoder.ss`
;;;   - `server/http-plane/features/residency-bootstrap/bootstrap.ss`

(import :std/test
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/std/lease/host-os-probe
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/cold-kv-subbit-compactor
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/decoder
        :tao3k/kontinuum/server/http-plane/features/residency-bootstrap/bootstrap)

(export hotpath-low-memory-closure-test)

(def (%make-outlier-vec (dim : :fixnum) (seed-bias : :flonum))
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0))
      (when (fx< i dim)
        (f32vector-set! v i (fl* 0.15 (flsin (fl+ seed-bias (exact->inexact i)))))
        (lp (fx+ i 1))))
    (f32vector-set! v 3 40.0)
    (f32vector-set! v 19 -28.0)
    v))

(def (%f32-exact-dot (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (fl+ acc (fl* (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%make-bilinear-tight-fixture)
  (let ((w-msb (f32vector 1.0  0.0  0.0  0.0
                          0.9  0.0  0.0  0.0
                          0.2  0.0  0.0  0.0
                          0.1  0.0  0.0  0.0))
        (w-lsb (f32vector -0.1 0.0  0.0  0.0
                           0.3 0.0  0.0  0.0
                           0.0 0.0  0.0  0.0
                           0.0 0.0  0.0  0.0))
        (x     (f32vector 1.0 0.0 0.0 0.0))
        (vocab (vector "alpha" "beta" "gamma" "delta")))
    (values w-msb w-lsb x vocab)))

(def hotpath-low-memory-closure-test
  (test-suite "hotpath-low-memory-closure (REQ-DELC-36, RT-97..RT-103)"

    (test-case "RT-97 & RT-100: Dense-model bootstrap wires live sink-protected ColdKvSubbitCompactor + verified rehydration"
      (reset-memory-governor!)
      (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
      (let ((bind (bootstrap-single-machine-residency! (* 2048 1048576) 256 32 4 4096 #f)))
        (try
          (check (single-machine-residency-binding-primary-admitted? bind) => #t)
          (check (and (memory-governor-arbitrator) #t) => #t)
          (check (and (memory-governor-kv-compactor) #t) => #t)
          (let* ((kvec (%make-outlier-vec 128 0.3))
                 (qvec (%make-outlier-vec 128 1.1))
                 (exact-dot (%f32-exact-dot qvec kvec)))
            ;; Attention sinks (pos 0..3) + explicit anchor MUST be strictly protected!
            (for-each
              (lambda (pos)
                (let ((r (memory-governor-compact-cold-kv!
                           (list 'sink pos) kvec pos 7 1337 pressure-level: 2)))
                  (check (.@ r compressed?) => #f)
                  (check (.@ r reason) => 'attention-sink-protected)
                  (check (.@ r freed-bytes) => 0)))
              '(0 1 2 3))
            (let ((r-anch (memory-governor-compact-cold-kv!
                            'explicit-anch kvec 42 7 1337 pressure-level: 2 explicit-anchor?: #t)))
              (check (.@ r-anch compressed?) => #f)
              (check (.@ r-anch reason) => 'attention-sink-protected))
            ;; Non-sink cold slab under soft pressure (lvl=1) -> 3.0-bit TurboQuant QJL!
            ;; (dim=128 includes 28B verified header: 256B -> 76B = 3.37x; dim=1024 amortizes to ~4.97x)
            (let ((r-tq (memory-governor-compact-cold-kv!
                          'cold-tq-1 kvec 16 7 1337 pressure-level: 1))
                  (r-tq-blk (memory-governor-compact-cold-kv!
                              'cold-tq-blk (%make-outlier-vec 1024 0.5) 20 7 1337 pressure-level: 1)))
              (check (.@ r-tq compressed?) => #t)
              (check (.@ r-tq mode) => 'turboquant-qjl)
              (check (fx> (.@ r-tq freed-bytes) 0) => #t)
              (check (fx>= (.@ r-tq ratio-bps) 32000) => #t)
              (check (.@ r-tq-blk compressed?) => #t)
              (check (fx>= (.@ r-tq-blk ratio-bps) 48000) => #t))
            ;; Non-sink cold slab under critical pressure (lvl=2) -> 1.58-bit Hadamard ternary!
            (let ((r-tern (memory-governor-compact-cold-kv!
                            'cold-tern-1 kvec 32 7 1337 pressure-level: 2)))
              (check (.@ r-tern compressed?) => #t)
              (check (.@ r-tern mode) => 'hadamard-ternary)
              (check (fx> (.@ r-tern freed-bytes) 0) => #t)
              (check (fx>= (.@ r-tern ratio-bps) 45000) => #t))
            ;; Verified rehydration: exact (epoch, seed) succeeds with accurate dot product!
            (let ((h-ok (memory-governor-rehydrate-cold-kv 'cold-tq-1 qvec 7 1337)))
              (check (.@ h-ok ok?) => #t)
              (check (.@ h-ok mode) => 'turboquant-qjl)
              (let ((rel-err (fl/ (flabs (fl- (.@ h-ok score) exact-dot))
                                  (flmax 1.0 (flabs exact-dot)))))
                (check (fl< rel-err 0.12) => #t)))
            ;; RT-100: Stale epoch, mismatched seed, and missing slab MUST fail closed!
            (let ((h-ep (memory-governor-rehydrate-cold-kv 'cold-tq-1 qvec 8 1337))
                  (h-sd (memory-governor-rehydrate-cold-kv 'cold-tq-1 qvec 7 9999))
                  (h-ms (memory-governor-rehydrate-cold-kv 'no-such-slab qvec 7 1337)))
              (check (.@ h-ep ok?) => #f)
              (check (.@ h-ep reason) => 'epoch-mismatch)
              (check (.@ h-sd ok?) => #f)
              (check (.@ h-sd reason) => 'seed-mismatch)
              (check (.@ h-ms ok?) => #f)
              (check (.@ h-ms reason) => 'missing-slab))
            ;; Telemetry confirms 5 sinks protected & 3 stale rejects!
            (let ((snap (.call (memory-governor-kv-compactor) .snapshot)))
              (check (hash-get snap "sinks_protected") => 5)
              (check (hash-get snap "turboquant_compressed") => 2)
              (check (hash-get snap "ternary_compressed") => 1)
              (check (hash-get snap "rehydrate_ok") => 1)
              (check (hash-get snap "stale_rejects") => 3)))
          (finally
            (shutdown-single-machine-residency! bind)
            (check (memory-governor-arbitrator) => #f)
            (check (memory-governor-kv-compactor) => #f)
            (reset-memory-governor!)
            (host-os-set-memory-probe-override! #f)))))

    (test-case "RT-98 & RT-103: Live MoE wave CPU-NEON leases release exact-once on end, unwind, duplicate end & shutdown"
      (let* ((tbl (install-moe-strata-cache! 4 8 2 1048576))
             (mp  (make-mixed-precision-expert-pool 4 8 (* 4 1048576) (* 32 1048576)))
             (arb (make-cross-plane-memory-arbitrator (* 64 1048576) (* 16 1048576) (* 16 1048576) (* 32 1048576)
                                                      expert-pool: mp))
             (hr  (make-hybrid-compute-offload-router 4 8 1592524 1274019 (* 32 1048576)
                                                      cpu-lane-cap: 4 max-cpu-batch: 8)))
        (try
          (moe-strata-attach-low-memory-stack! mp arb hr)
          ;; 1. Small decode wave (batch=1) acquires CPU-NEON lanes & records co-activation on end!
          (let ((r1 (moe-strata-begin-wave! tbl 1 1 'decode)))
            (let ((ht1 (hybrid-router-telemetry hr))
                  (mt1 (moe-strata-telemetry)))
              (check (fx> (hash-get ht1 "cpu_inflight") 0) => #t)
              (check (hash-get mt1 "active_wave_leases") => 1))
            (moe-strata-end-wave! tbl r1 #f)
            ;; Duplicate end MUST be idempotent (zero underflow)!
            (moe-strata-end-wave! tbl r1 #f)
            (let ((ht2 (hybrid-router-telemetry hr))
                  (mt2 (moe-strata-telemetry)))
              (check (hash-get ht2 "cpu_inflight") => 0)
              (check (hash-get mt2 "active_wave_leases") => 0)
              (check (fx> (hash-get mt2 "coactivation_edges_total") 0) => #t)))
          ;; 2. Aborted wave unwind MUST release ALL acquired CPU-NEON lanes!
          (let ((r2 (moe-strata-begin-wave! tbl 2 1 'decode)))
            (check (fx> (hash-get (hybrid-router-telemetry hr) "cpu_inflight") 0) => #t)
            (moe-strata-end-wave! tbl r2 #t)
            (check (hash-get (hybrid-router-telemetry hr) "cpu_inflight") => 0))
          ;; 3. Large prefill wave (batch=64 > max-cpu-batch=8) MUST trigger prefill GPU guard!
          (let ((r3 (moe-strata-begin-wave! tbl 3 64 'prefill)))
            (let ((ht3 (hybrid-router-telemetry hr)))
              (check (hash-get ht3 "cpu_inflight") => 0)
              (check (fx> (hash-get ht3 "prefill_gpu_guards") 0) => #t))
            (moe-strata-end-wave! tbl r3 #f))
          ;; 4. Shutdown while wave is STILL active MUST drain all CPU-NEON leases (`RT-103`)!
          (let ((_r4 (moe-strata-begin-wave! tbl 4 1 'decode)))
            (check (fx> (hash-get (hybrid-router-telemetry hr) "cpu_inflight") 0) => #t)
            (shutdown-moe-strata-cache!)
            (check (hash-get (hybrid-router-telemetry hr) "cpu_inflight") => 0))
          (finally
            (shutdown-moe-strata-cache!)
            (.call arb .close!)
            (.call mp .close!)))))

    (test-case "RT-99 & Stage-A2: Live .kbp decoder blocks cross-request y0 contamination, enforces floor budget & sheds Plane-1"
      (let-values (((w-msb w-lsb x vocab) (%make-bilinear-tight-fixture)))
        ;; Tight budget: allows Plane-0 (1600 B) ONLY, denies Plane-1 (+1280 B = 2880 > 2000)!
        (let* ((hr-tight (make-hybrid-compute-offload-router 2 4 1600 1280 2000)))
          (let-values (((dec-if dec-raw)
                        (make-bilinear-kbp-progressive-decoder-iface w-msb w-lsb x 4 4 vocab 1600 1280 cache-cap: 4)))
            (kbp-decoder-attach-hybrid-router! dec-raw hr-tight 0 1)
            (using (d dec-if :- ProgressiveBitPlaneIface)
              (let* ((prA (d.eval-msb-plane! "req-A" 0 101))
                     (lrA (make-lsb-upgrade-request "req-A" 0 prA 1))
                     (ups (d.upgrade-lsb-batch! (list lrA)))
                     (ur  (:- (car ups) lsb-upgrade-result)))
                ;; Plane-1 upgrade MUST fail closed when floor budget exhausted (`RT-99a`)!
                (check (lsb-upgrade-result-status ur) => 'budget-denied)
                (check (lsb-upgrade-result-lsb-bytes-read ur) => 0)
                (check (cdr (assq 'plane1-budget-denials (kbp-decoder-stats dec-raw))) => 1)
                (check (<= (hash-get (hybrid-router-telemetry hr-tight) "resident_bitplane_bytes") 2000) => #t)))))
        ;; Adequate budget: verifies RT-99b (no cross-request y0 fallback) + Stage-A2 Plane-1 shed!
        (let* ((tbl     (install-moe-strata-cache! 2 4 1 1048576))
               (hr-full (make-hybrid-compute-offload-router 2 4 (* 2 1048576) (* 2 1048576) (* 16 1048576))))
          (try
            (moe-strata-attach-low-memory-stack! #f #f hr-full)
            (let-values (((dec-if dec-raw)
                          (make-bilinear-kbp-progressive-decoder-iface
                            w-msb w-lsb x 4 4 vocab (* 2 1048576) (* 2 1048576) cache-cap: 4)))
              (kbp-decoder-attach-hybrid-router! dec-raw hr-full 0 2)
              (using (d dec-if :- ProgressiveBitPlaneIface)
                (let* ((prA   (d.eval-msb-plane! "req-A" 0 101))
                       ;; Attempt upgrade for UNKNOWN request ("req-X" . 99) -> MUST NOT fall back to req-A's y0!
                       (lrBad (make-lsb-upgrade-request "req-X" 99 prA 1))
                       (uBad  (:- (car (d.upgrade-lsb-batch! (list lrBad))) lsb-upgrade-result))
                       ;; Legitimate upgrade for ("req-A" . 0) succeeds with 0 Plane-0 recompute!
                       (lrOk  (make-lsb-upgrade-request "req-A" 0 prA 1))
                       (uOk   (:- (car (d.upgrade-lsb-batch! (list lrOk))) lsb-upgrade-result)))
                  (check (lsb-upgrade-result-status uBad) => 'cache-miss)
                  (check (lsb-upgrade-result-lsb-bytes-read uBad) => 0)
                  (check (lsb-upgrade-result-status uOk) => 'ok)
                  (check (lsb-upgrade-result-final-text uOk) => "beta")
                  (check (cdr (assq 'plane0-recompute-ops (kbp-decoder-stats dec-raw))) => 0)
                  (check (cdr (assq 'cache-misses (kbp-decoder-stats dec-raw))) => 1)
                  (check (hybrid-router-bitplane-state hr-full 0 2) => 'plane0+1)
                  ;; Stage-A2 live pressure shed demotes Plane-1 back to Plane-0 while preserving Plane-0!
                  (let ((reclaimed (moe-strata-shed-and-evict! 2)))
                    (check (fx>= reclaimed 2) => #t)
                    (check (hybrid-router-bitplane-state hr-full 0 2) => 'plane0)
                    (check (fx>= (hash-get (moe-strata-telemetry) "bitplane_p1_sheds_total") 1) => #t)))))
            (finally
              (shutdown-moe-strata-cache!))))))

    (test-case "RT-101 & RT-102: Live memory-governor arbitrage conserves floor across MiniCache fold + Split-Merkle VoI"
      (reset-memory-governor!)
      (let* ((fl-cap (* 64 1048576))
             (base-b (* 16 1048576))
             (kv-b   (* 24 1048576))
             (exp-b  (* 24 1048576))
             (mp     (make-mixed-precision-expert-pool 4 8 (* 4 1048576) exp-b))
             (arb    (make-cross-plane-memory-arbitrator fl-cap base-b kv-b exp-b expert-pool: mp))
             (cmp    (make-cold-kv-subbit-compactor arbitrator: arb sink-count: 4)))
        (try
          (memory-governor-attach-arbitrator! arb)
          (memory-governor-attach-kv-compactor! cmp)
          ;; Register one protected anchor span + one clean cheap-to-recompute span
          (check (.call arb .register-kv-span!
                        (make-kv-span-descriptor 'sp-anch (* 8 1048576) 400 #t #f #t))
                 => 'registered)
          (check (.call arb .register-kv-span!
                        (make-kv-span-descriptor 'sp-clean (* 8 1048576) 800 #f #f #t))
                 => 'registered)
          ;; Compute a valid MiniCache cross-layer KV fold on non-anchor layers (4, 5 of 16)
          (let* ((ka (f32vector 1.0 0.5 0.25 0.125))
                 (kb (f32vector 1.0 0.5 0.24 0.130))
                 (fr (evaluate-cross-layer-kv-fold 4 5 16 ka kb (* 8 1048576))))
            (check (kv-layer-pair-fold-result-admitted? fr) => #t)
            (let-values (((st freed)
                          (memory-governor-run-low-memory-arbitrage! (* 12 1048576) 5000 fold-result: fr)))
              (check st => 'transferred)
              (check (> freed 0) => #t))
            (let ((asnap (.call arb .snapshot))
                  (csnap (.call cmp .snapshot)))
              (check (hash-get asnap "conservation_ok") => #t)
              (check (<= (hash-get asnap "max_observed_allocated") fl-cap) => #t)
              (check (> (hash-get asnap "expert_quota_bytes") exp-b) => #t)
              (check (hash-get csnap "arbitrage_runs") => 1)
              (check (> (hash-get csnap "arbitrage_freed_bytes") 0) => #t)))
          (finally
            (memory-governor-attach-kv-compactor! #f)
            (memory-governor-attach-arbitrator! #f)
            (.call cmp .close!)
            (.call arb .close!)
            (.call mp .close!)
            (reset-memory-governor!)))))))
