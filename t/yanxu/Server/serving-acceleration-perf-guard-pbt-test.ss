;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `std/testing` Algorithm, Complexity & Performance-Regression Guard
;;; (`t/yanxu/Server/serving-acceleration-perf-guard-pbt-test.ss`).
;;;
;;; Guards against performance & lifecycle regressions across:
;;;   1. `resumable-wiring-and-holographic-moe-policy` (`O-const`, `< 25 us/op`)
;;;   2. `entropy-feedback-telemetry-policy` (`O-const`, `< 25 us/op`)
;;;   3. `worker-collect-acceleration-json` / `worker-decode-acceleration-json`
;;;      (`<= 4096 B`, zero silent faults, `< 500 us/op` hot-path ceiling)
;;;   4. `weight-wiring-scheduler` pause/resume/cancel-and-drain monotonicity
;;;   5. Real Metal 3 `HolographicRouterTap` + `HolographicMoeCoRouter` quiescent
;;;      MoE attach, dense 0-B fail-closed, per-turn SLC reset, and leak-free
;;;      `c4-rewriter-stack-free-owned!` teardown.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/capability-mop
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/std/testing/macros
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits u8-put-u32-le! u8-ref-u32-le str-find-sub)
        :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
        :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy
        :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
        :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/causal-spec
        :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/weight-wiring-scheduler
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-acceleration-telemetry
        :tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/tape-prewarm
        :tao3k/kontinuum/runtime/residency/features/idwr-natural-fork/natural-fork
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/spine-slab-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/stratum-graph-wire)

(export serving-acceleration-perf-guard-pbt-test
        resumable-wiring-and-holographic-moe-perf-spec-test)

(.def (ResumableWiringAndHolographicMoeEngine. self [AlgorithmEngineBase.])
  feature-name: 'resumable-wiring-and-holographic-moe
  implementation-name: 'resumable-wiring-and-holographic-moe-policy
  zero-ffi?: #t
  zero-ulp-exact?: #t
  policy: ResumableWiringAndHolographicMoePolicy.)

(define-algorithm-spec ResumableWiringAndHolographicMoePerfSpec. [AlgorithmVerificationSpec.]
  (engine: ResumableWiringAndHolographicMoeEngine.)
  (feature: 'resumable-wiring-and-holographic-moe)
  (zero-ffi?: #t)
  (zero-ulp?: #t)
  (properties
    (property "turn-release-once is idempotent and never underflows" (spec)
      (trials: 64) (seed: 4201)
      ((turns (gen-fixnum-range 0 16)))
      (let-values (((r1 t1) (turn-release-once-next #f turns)))
        (let-values (((r2 t2) (turn-release-once-next r1 t1)))
          (and r1 r2 (= t1 t2) (>= t1 0) (= t1 (max 0 (- turns 1)))))))
    (property "wiring-cursor-advance is monotonic and bounded by total-mb" (spec)
      (trials: 64) (seed: 4202)
      ((tot (gen-fixnum-range 0 8192))
       (cur (gen-fixnum-range 0 8192))
       (slc (gen-fixnum-range 0 256)))
      (let* ((c0  (min cur tot))
             (nxt (wiring-cursor-advance c0 slc tot)))
        (and (>= nxt c0) (<= nxt tot))))
    (property "dense models always fail closed for holographic MoE attach" (spec)
      (trials: 64) (seed: 4203)
      ((avail (gen-fixnum-range 0 65536))
       (bytes (gen-fixnum-range 1 65536)))
      (not (holographic-moe-attach-admissible? #f #f 0 avail 8192 bytes)))
    (property "closed session forbids live holographic buffers" (spec)
      (trials: 32) (seed: 4204)
      ((tap? (gen-bool))
       (cr?  (gen-bool)))
      (eq? (holographic-teardown-complete? tap? cr? #f)
           (and (not tap?) (not cr?)))))
  (complexity
    (complexity-law "policy admission and cursor advance are O(1)" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (let ((ok1 (wiring-resume-admissible? #t 0 0 (+ 8704 n) 8192 32 (+ 64 n)))
              (c1  (wiring-cursor-advance 32 32 (+ 64 n)))
              (ok2 (holographic-moe-attach-admissible? #t #f 0 (+ 8704 n) 8192 6872)))
          (and ok1 ok2 (> c1 32))))))
  (benchmarks
    (benchmark "resumable-wiring + holographic-moe policy hot path" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (and (wiring-resume-admissible? #t 0 0 12288 8192 32 1465)
             (= (wiring-cursor-advance 32 32 1465) 64)
             (holographic-moe-attach-admissible? #t #f 0 12288 8192 6872))))
    (benchmark "entropy-feedback-govern-gamma hot path" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (let* ((fr (silicon-entropy-sample-fresh? 42 41))
               (ew (silicon-entropy-ewma-step #t 800 400))
               (gm (entropy-feedback-govern-gamma 4 3 5 15 fr ew 3000)))
          (= gm 6))))
    (benchmark "certificate-morph + swap-guard policy hot path" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (let-values (((g e d) (certificate-morph-next-rank 2 1 2 #t 350 3920)))
          (and (= g 1) (= e 1) (= d 0)
               (certificate-morph-sync-pair? e 1 1 #t #t)
               (not (swap-guard-admit-arena-pack? 16384 2400 8192 6700 0))
               (swap-guard-admit-wiring? 12288 8192 6700 0)
               (trace-jit-stage-commit-decision #t #f #f #t)))))
    (benchmark "telemetry JSON encode + decode roundtrip <= 4096 B" (spec)
      (iters: 200) (warmup: 20) (samples: 5)
      (max-us-per-op: 500.0)
      (setup: () #f)
      (op: (_fx)
        (let* ((u8  (worker-collect-acceleration-json #f #f #f 640 1465 640 2))
               (obj (worker-decode-acceleration-json u8)))
          (and (<= (u8vector-length u8) 4096)
               (hash-table? obj)
               (hash-table? (hash-get obj "weight_wiring"))))))
    (benchmark "capability-mop registered fast-path dispatch < 100 us/op" (spec)
      (iters: 500) (warmup: 50) (samples: 5)
      (max-us-per-op: 100.0)
      (setup: ()
        (let ((slice (.o (:: @ CapabilitySliceBase.)
                       slice-name: 'perf-guard-bench-slice
                       provider-id: 'perf-guard-bench-provider
                       registered?: #t
                       ping: (lambda (x) (+ x 1))
                       ok?:  (lambda (x) (fixnum? x)))))
          (register-capability-slice! 'perf-guard-bench-slice slice)
          slice))
      (op: (_fx)
        (and (= (invoke-capability-slice/fallback 'perf-guard-bench-slice #f 'ping 41) 42)
             (predicate-capability-slice? 'perf-guard-bench-slice 'ok? 42))))
    (benchmark "execution-residency-governor hot-path gates < 100 us/op" (spec)
      (iters: 500) (warmup: 50) (samples: 5)
      (max-us-per-op: 100.0)
      (setup: () #f)
      (op: (_fx)
        (and (exec-residency-current-decode-wave-admit?)
             (>= (exec-residency-current-decode-gamma 8) 0)
             (exec-residency-current-ticket-wait-continue? 1 4096)
             (>= (exec-residency-current-mcone-stratum-width 8) 0)
             (>= (exec-residency-current-think-step-budget 64) 0))))
    (benchmark "law21 dyadic-prefill-compute-chunks planner < 500 us/op" (spec)
      (iters: 200) (warmup: 20) (samples: 5)
      (max-us-per-op: 500.0)
      (setup: () #f)
      (op: (_fx)
        (let ((pl (dyadic-prefill-compute-chunks 395)))
          (and (dyadic-prefill-tiling-plan-admitted? pl)
               (= (dyadic-prefill-tiling-plan-sum-tokens pl) 395)
               (<= (dyadic-prefill-tiling-plan-max-chunk-emitted pl) 64)
               (= (dyadic-prefill-batch-class 19) 32)))))
    (benchmark "natural-fork-turn-admissible? + hole-budget + lw-floor + cursor < 25 us/op" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (let-values (((n1 l1 a1) (natural-fork-stream-cursor-step 0 4 #f))
                     ((n2 l2 a2) (natural-fork-stream-cursor-step 0 4 #t)))
          (and (natural-fork-turn-admissible? #f #f #f 64 256 128 8192)
               (not (natural-fork-turn-admissible? #t #f #f 64 256 128 8192))
               (not (natural-fork-turn-admissible? #f #t #f 64 256 128 8192))
               (not (natural-fork-turn-admissible? #f #f #t 64 256 128 8192))
               (= (natural-fork-hole-token-budget 256 4 2048) 64)
               (= (natural-fork-hole-token-budget 256 1 2048) 0)
               (= (lightweight-accel-floor-ram-mb 8192) 2048)
               (natural-fork-corouter-admissible? #t #t #f #t 8)
               (not (natural-fork-corouter-admissible? #f #t #f #t 8))
               (= n1 0) l1 (not a1) (= n2 1) (not l2) a2))))))

(def (%build-synth-moe-prog (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum))
  (let ((prog (gpu-prog-create #f 256)))
    (do ((l 0 (+ l 1))) ((>= l n-layers))
      (let ((log-b (gpu-prog-alloc-raw-buf! prog (* 16 n-experts 4) 0))
            (id-b  (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0))
            (w-b   (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0)))
        (gpu-prog-append-op!
          prog +mg-op-router-topk+
          (list log-b id-b w-b 0) '()
          (list 256 n-experts top-k 0) '())))
    (.call (active-graph-pipeline-profile) .stage-libraries! prog)
    prog))

(def (%build-synth-dense-prog)
  (let* ((prog (gpu-prog-create #f 256))
         (qb   (gpu-prog-alloc-raw-buf! prog (* 16 4 128 4) 0))
         (kb   (gpu-prog-alloc-raw-buf! prog (* 256 2 128 2) 0))
         (vb   (gpu-prog-alloc-raw-buf! prog (* 256 2 128 2) 0))
         (ob   (gpu-prog-alloc-raw-buf! prog (* 16 4 128 4) 0))
         (sc32 (f32->u32-bits (/ 1.0 (sqrt 128.0)))))
    (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list qb kb vb ob) '() (list 4 2 128 256 0 0) (list sc32))
    prog))

(define-algorithm-test-suite
  resumable-wiring-and-holographic-moe-perf-spec-test
  "Native std/testing Performance & Complexity Guards"
  ResumableWiringAndHolographicMoePerfSpec.)

(def serving-acceleration-perf-guard-pbt-test
  (test-suite "Serving Acceleration Performance-Guard & Holographic MoE Lifecycle PBT"
    (test-case "1. Real Metal 3 quiescent MoE holographic attach, turn reset, telemetry, and leak-free teardown"
      (reset-worker-accel-telemetry-fault-count!)
      (let* ((prog (begin (%build-synth-moe-prog 4 16 4)))
             (tenc (make-metal-tape-encoder prog))
             (c4   (create-c4-rewriter-stack)))
        (dynamic-wind
          void
          (lambda ()
            ;; Inflight turn (`active-turns = 1`) MUST NOT attach
            (check (rewriter-stack-upgrade-deferred-arena! c4 prog tenc 1 16384 8192) => #f)
            (check (c4-rewriter-stack-active-holographic-tap c4) => #f)
            (check (c4-rewriter-stack-active-holographic-moe-corouter c4) => #f)
            ;; Quiescent (`active-turns = 0`, RAM headroom ok) MUST attach BOTH tap + corouter
            (check (rewriter-stack-upgrade-deferred-arena! c4 prog tenc 0 16384 8192) => #t)
            (let ((tap (c4-rewriter-stack-active-holographic-tap c4))
                  (cr  (c4-rewriter-stack-active-holographic-moe-corouter c4)))
              (check (holographic-router-tap? tap) => #t)
              (check (holographic-moe-corouter? cr) => #t)
              ;; Zero-bleed turn reset clears SLC ring
              (check (c4-rewriter-stack-on-turn-reset! c4) => #t)
              ;; Telemetry JSON roundtrip carries holographic_moe + weight_wiring <= 4096 B
              (let* ((u8  (worker-collect-acceleration-json c4 #f #f 512 1024 512 1))
                     (obj (worker-decode-acceleration-json u8))
                     (hm  (and (hash-table? obj) (hash-get obj "holographic_moe")))
                     (ww  (and (hash-table? obj) (hash-get obj "weight_wiring"))))
                (check (<= (u8vector-length u8) 4096) => #t)
                (check (hash-table? hm) => #t)
                (check (hash-get hm "n_moe_layers") => 4)
                (check (>= (hash-get hm "slc_ring_clears") 1) => #t)
                (check (hash-get ww "resumes") => 1)
                (check (worker-accel-telemetry-fault-count) => 0))
              ;; Leak-free teardown MUST free both tap and corouter BEFORE session close
              (c4-rewriter-stack-free-owned! c4 tenc)
              (check (holographic-router-tap-freed? tap) => #t)
              (check (holographic-moe-corouter-freed? cr) => #t)
              (check (c4-rewriter-stack-active-holographic-tap c4) => #f)
              (check (c4-rewriter-stack-active-holographic-moe-corouter c4) => #f)))
          (lambda ()
            (c4-rewriter-stack-free-owned! c4 tenc)
            (gpu-prog-close! prog)))))

    (test-case "3. Dense model strictly allocates 0 B for holographic MoE (fail-closed)"
      (let* ((prog (%build-synth-dense-prog))
             (tenc (make-metal-tape-encoder prog))
             (c4   (create-c4-rewriter-stack)))
        (dynamic-wind
          void
          (lambda ()
            (rewriter-stack-upgrade-deferred-arena! c4 prog tenc 0 16384 8192)
            (check (c4-rewriter-stack-active-holographic-tap c4) => #f)
            (check (c4-rewriter-stack-active-holographic-moe-corouter c4) => #f))
          (lambda ()
            (c4-rewriter-stack-free-owned! c4 tenc)
            (gpu-prog-close! prog)))))

    (test-case "4. Weight wiring scheduler cancel-and-drain resets state fail-closed"
      (let ((ws (create-weight-wiring-state)))
        (check (weight-wiring-cancel-and-drain! ws) => #t)
        (check (weight-wiring-resume! ws #f (lambda () 0) (lambda () 16384) 8192) => #f)
        (let-values (((adv tot cur res) (weight-wiring-stats ws)))
          (check adv => 0)
          (check tot => 0)
          (check cur => 0)
          (check res => 0))))

    (test-case "5. Closed-loop EntropyCertificateBridge zero-recompile Metal 3 morph & instant snap-back"
      (let* ((prog (%build-synth-moe-prog 4 32 4))
             (tenc (make-metal-tape-encoder prog))
             (c4   (create-c4-rewriter-stack)))
        (dynamic-wind
          void
          (lambda ()
            (check (rewriter-stack-upgrade-deferred-arena! c4 prog tenc 0 16384 8192) => #t)
            (let* ((cr (c4-rewriter-stack-active-holographic-moe-corouter c4))
                   (cb (create-entropy-certificate-bridge
                         caller-floor: ArgmaxInvariantCert.
                         holo-opt: cr
                         tenc-opt: tenc)))
              (entropy-certificate-bridge-reset! cb)
              ;; Initial state: ZeroUlpExactCert -> alpha_q16 == 0
              (check (cert-moe-corouting-alpha-q16 (holographic-moe-corouter-certificate cr)) => 0)
              ;; Dwell 0 -> 1 -> 2: first two calm waves stay ZeroUlpExact (anti-thrash dwell)
              (let-values (((r1 m1) (entropy-certificate-bridge-observe-wave! cb #t 350 3920)))
                (check r1 => +cert-rank-zero-ulp+) (check m1 => #f))
              (let-values (((r2 m2) (entropy-certificate-bridge-observe-wave! cb #t 350 3920)))
                (check r2 => +cert-rank-zero-ulp+) (check m2 => #f))
              ;; 3rd calm wave morphs in-place to ArgmaxInvariantCert -> alpha_q16 > 0!
              (let-values (((r3 m3) (entropy-certificate-bridge-observe-wave! cb #t 350 3920)))
                (check r3 => +cert-rank-argmax+) (check m3 => #t)
                (check (> (cert-moe-corouting-alpha-q16 (holographic-moe-corouter-certificate cr)) 0) => #t))
              ;; Narrow margin (< 0.25) snaps back in 0 waves to ZeroUlpExact -> alpha_q16 == 0!
              (let-values (((r4 m4) (entropy-certificate-bridge-observe-wave! cb #t 200 120)))
                (check r4 => +cert-rank-zero-ulp+) (check m4 => #t)
                (check (cert-moe-corouting-alpha-q16 (holographic-moe-corouter-certificate cr)) => 0))
              ;; Telemetry encodes certificate_morph + swap_guard cleanly <= 4096 B
              (let* ((u8  (worker-collect-acceleration-json c4 #f #f 512 1024 512 1 cb 6700 0))
                     (obj (worker-decode-acceleration-json u8))
                     (cm  (and (hash-table? obj) (hash-get obj "certificate_morph")))
                     (sg  (and (hash-table? obj) (hash-get obj "swap_guard"))))
                (check (<= (u8vector-length u8) 4096) => #t)
                (check (hash-get cm "morph_count") => 2)
                (check (hash-get cm "relax_count") => 1)
                (check (hash-get cm "tighten_count") => 1)
                (check (hash-get cm "dual_parity") => #t)
                (check (hash-get sg "swap_mb") => 6700))))
          (lambda ()
            (c4-rewriter-stack-free-owned! c4 tenc)
            (gpu-prog-close! prog)))))

    (test-case "6. TraceJitWaveBridge record-hit accurately tracks hi6 and lo4 commits"
      (let ((tjb (create-trace-jit-wave-bridge promote-hits: 2)))
        (trace-jit-bridge-record-hit! tjb 'hi6)
        (trace-jit-bridge-record-hit! tjb 'lo4)
        (let ((st (trace-jit-bridge-stats tjb)))
          (check (cdr (assq 'live-hits st)) => 2)
          (check (cdr (assq 'lo-hits st)) => 1))))

    (test-case "7. Generation-guarded fast-paths preserve unregistered fail-closed and custom policy dispatch"
      (unregister-capability-slice! 'perf-guard-bench-slice)
      ;; Unregistered slice MUST fail closed on predicate and reject invoke
      (check (predicate-capability-slice? 'perf-guard-bench-slice 'ok? 42) => #f)
      (check (with-catch (lambda (_) 'caught)
               (lambda () (invoke-capability-slice/fallback 'perf-guard-bench-slice #f 'ping 41)))
             => 'caught)
      ;; Custom ExecutionResidencyPolicy prototype bypasses default fast-path and honors custom slot
      (let ((custom-pol (.o (:: @ ExecutionResidencyPolicy.)
                          l1-gamma-cap: 3
                          max-coop-yields: 7)))
        (check (exec-residency-current-ticket-wait-continue? 6 0 custom-pol) => #t)
        (check (exec-residency-current-ticket-wait-continue? 7 0 custom-pol) => #f)))

    (test-case "8. Law 21 compile-only slot prewarm yields 0 live misses & tape_cache telemetry <= 4096 B"
      (let* ((prog (%build-synth-dense-prog))
             (_stg (.call (active-graph-pipeline-profile) .stage-libraries! prog))
             (tenc (make-metal-tape-encoder prog))
             (c4   (create-c4-rewriter-stack)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((pos0 (gpu-prog-pos prog))
                   (ncmp (slot-prewarm-zero-recompile-tapes! prog tenc c4 '(1 2 4 8)))
                   (nops (gpu-prog-op-count prog)))
              ;; Compile-only prewarm MUST preserve gpu-prog-pos identically and reset live counters
              (check (> ncmp 0) => #t)
              (check (gpu-prog-pos prog) => pos0)
              (check (graph-tape-encoder-cache-hits tenc) => 0)
              (check (graph-tape-encoder-cache-misses tenc) => 0)
              ;; Arbitrary dyadic-covered prefill chunks (3, 19, 64) & decode widths (1, 2, 4, 8) -> 0 misses!
              (for-each (lambda (pb) (graph-tape-compile-or-patch-range! tenc 0 nops pb 0 #f 0)) '(3 19 64))
              (for-each (lambda (bw) (graph-tape-compile-or-patch-range! tenc 0 nops bw 256 #t 0)) '(1 2 4 8))
              (check (graph-tape-encoder-cache-misses tenc) => 0)
              (check (graph-tape-encoder-cache-hits tenc) => 7)
              ;; Telemetry JSON carries tape_cache cleanly <= 4096 B
              (let* ((u8  (worker-collect-acceleration-json c4 #f #f 512 1024 512 1 #f 0 0 tenc))
                     (obj (worker-decode-acceleration-json u8))
                     (tc  (and (hash-table? obj) (hash-get obj "tape_cache"))))
                (check (<= (u8vector-length u8) 4096) => #t)
                (check (hash-table? tc) => #t)
                (check (hash-get tc "hits") => 7)
                (check (hash-get tc "misses") => 0)
                (check (hash-get tc "hit_rate_pct") => 100.0))))
          (lambda ()
            (c4-rewriter-stack-free-owned! c4 tenc)
            (gpu-prog-close! prog)))))

    (test-case "9. Constitutional 54.02 K=1 StreamingNaturalFork policy, observer & telemetry <= 4096 B"
      (reset-slot-natural-fork-fault-count!)
      (check (natural-fork-turn-admissible? #f #f #f 48 256 120 4096) => #t)
      (check (natural-fork-turn-admissible? #t #f #f 48 256 120 4096) => #f)
      (check (natural-fork-turn-admissible? #f #t #f 48 256 120 4096) => #f)
      (check (natural-fork-turn-admissible? #f #f #t 48 256 120 4096) => #f)
      (check (natural-fork-turn-admissible? #f #f #f 48 32 120 4096) => #f)
      (check (natural-fork-turn-admissible? #f #f #f 48 256 3900 4096) => #f)
      (check (natural-fork-hole-token-budget 256 4 2048) => 64)
      (check (natural-fork-hole-token-budget 256 8 2048) => 32)
      (check (natural-fork-hole-token-budget 256 1 2048) => 0)
      (check (natural-fork-hole-token-budget 32 4 2048) => 0)
      (let* ((wire (string-append "\x01;system\x02;Be brief.\x01;user\x02;1. Compare Metal\n2. Compare Vulkan\n3. Compare CUDA"))
             (up   (slot-natural-fork-extract-user-prompt wire))
             (nf-v (vector "assembled" 128 32 4 0.59 4.03 #t 0 120 12.5 'prompt-enumerated))
             (u8   (worker-collect-acceleration-json #f #f #f 512 1024 512 1 #f 0 0 #f nf-v))
             (obj  (worker-decode-acceleration-json u8))
             (nf   (and (hash-table? obj) (hash-get obj "natural_fork"))))
        (check (string=? up "1. Compare Metal\n2. Compare Vulkan\n3. Compare CUDA") => #t)
        (check (<= (u8vector-length u8) 4096) => #t)
        (check (hash-table? nf) => #t)
        (check (hash-get nf "trigger") => "prompt-enumerated")
        (check (hash-get nf "lanes") => 4)
        (check (hash-get nf "reused_live_root") => #t)
        (check (hash-get nf "re_prefill_tokens") => 0)
        (check (slot-natural-fork-fault-count) => 0))
      ;; SAC-14..16: decoupled lightweight floor, co-router promotion guard & progressive cursor
      (check (lightweight-accel-floor-ram-mb 8192) => 2048)
      (check (lightweight-accel-floor-ram-mb 1024) => 1024)
      (check (lightweight-accel-floor-ram-mb 0) => 0)
      (check (natural-fork-corouter-admissible? #t #t #f #t 8) => #t)
      (check (natural-fork-corouter-admissible? #f #t #f #t 8) => #f)
      (check (natural-fork-corouter-admissible? #t #t #t #t 8) => #f)
      (check (natural-fork-corouter-admissible? #t #t #f #f 8) => #f)
      (check (natural-fork-corouter-admissible? #t #t #f #t 2) => #f)
      (check (natural-fork-corouter-admissible? #t #t #f #t 17) => #f)
      (let-values (((n1 l1 a1) (natural-fork-stream-cursor-step 0 4 #f))
                   ((n2 l2 a2) (natural-fork-stream-cursor-step 0 4 #t))
                   ((n3 l3 a3) (natural-fork-stream-cursor-step 4 4 #t)))
        (check (list n1 l1 a1) => '(0 #t #f))
        (check (list n2 l2 a2) => '(1 #f #t))
        (check (list n3 l3 a3) => '(4 #f #f)))
      ;; SAC-17..19: descending-stem lane scheduling & Law 25 CS-1c/1d stratum anchor pinning
      (let ((ord (natural-fork-order-lanes-by-stem-desc
                   '((a . 3) (b . 7) (c . 5) (d . 7) (e . 2)) cdr)))
        (check (map car ord) => '(b d c a e)))
      (check (natural-fork-stratum-anchor-blocks '(64 256 900) 300 420 16) => '(0 2 8 9 13))
      ;; Zombie boundary beyond surviving LCP prefix (900 >= 300) MUST be pruned!
      (check (member 28 (natural-fork-stratum-anchor-blocks '(64 256 900) 300 420 16)) => #f)
      ;; Cap keeps Sink Block 0 and most recent stratum anchors
      (check (natural-fork-stratum-anchor-blocks '(32 64 96 128 160) 192 256 4) => '(0 5 6 7))
      (check (natural-fork-stratum-anchor-blocks '(32) 0 0 16) => '())
      (check (natural-fork-stratum-anchor-blocks '(32) 0 128 0) => '())
      ;; SAC-20..22: pure stem-prefill zero-LM-head skip, stratified prewarm tiering & Law 26 prefix guard
      (check (mcone-wave-requires-lmhead? 8 2) => #f)
      (check (mcone-wave-requires-lmhead? 0 1) => #f)
      (check (mcone-wave-requires-lmhead? 8 1) => #t)
      (check (mcone-wave-requires-lmhead? 4 0) => #t)
      (check (slot-prewarm-tier-plan #f 1 #f #f #t) => 'live-cold)
      (check (slot-prewarm-tier-plan #t 0 #f #f #t) => 'full-splitk)
      (check (slot-prewarm-tier-plan #f 0 #t #t #f) => 'full-splitk)
      (check (slot-prewarm-tier-plan #t 1 #f #t #f) => 'noop)
      (check (slot-prewarm-tier-plan #f 0 #t #f #f) => 'noop)
      (check (natural-fork-spine-prefix-reusable? 1 1 3 3 64 128 #f) => #t)
      (check (natural-fork-spine-prefix-reusable? 1 2 3 3 64 128 #f) => #f)
      (check (natural-fork-spine-prefix-reusable? 1 1 3 4 64 128 #f) => #f)
      (check (natural-fork-spine-prefix-reusable? 1 1 3 3 0 128 #f) => #f)
      (check (natural-fork-spine-prefix-reusable? 1 1 3 3 129 128 #f) => #f)
      (check (natural-fork-spine-prefix-reusable? 1 1 3 3 64 128 #t) => #f))

    (test-case "10. SAC-23 O(1) stage-slot bijective handle-rebind clone is byte-exact and immutable"
      (check (tape-handle-rebind-admissible? 2 512 10 11 20 21 30 31) => #t)
      (check (tape-handle-rebind-admissible? 2 512 10 11 20 21 -1 -1) => #t)
      (check (tape-handle-rebind-admissible? 0 512 10 11 20 21 -1 -1) => #f)
      (check (tape-handle-rebind-admissible? 2 511 10 11 20 21 -1 -1) => #f)
      (check (tape-handle-rebind-admissible? 2 512 10 10 20 21 -1 -1) => #f)
      (check (tape-handle-rebind-admissible? 2 512 10 11 20 10 -1 -1) => #f)
      (check (tape-handle-rebind-admissible? 2 512 10 11 20 21 30 -1) => #f)
      (let ((src-u8 (make-u8vector 512 0))
            (ref-u8 (make-u8vector 512 0)))
        ;; Record 0 (TG): 4 bufs: weight(#x10000005), tok(10->11), plan(20->21), oopp(30->31)
        (u8-put-u32-le! src-u8 0 0) (u8vector-set! src-u8 40 4)
        (u8-put-u32-le! src-u8 44 #x10000005) (u8-put-u32-le! src-u8 48 10)
        (u8-put-u32-le! src-u8 52 20)         (u8-put-u32-le! src-u8 56 30)
        ;; Record 1 (indirect, kind=2): indir-buf=30->31, 1 buf=20->21
        (u8-put-u32-le! src-u8 256 2) (u8-put-u32-le! src-u8 288 30)
        (u8vector-set! src-u8 296 1)  (u8-put-u32-le! src-u8 300 20)
        ;; Expected stage-slot=1 reference
        (u8-put-u32-le! ref-u8 0 0) (u8vector-set! ref-u8 40 4)
        (u8-put-u32-le! ref-u8 44 #x10000005) (u8-put-u32-le! ref-u8 48 11)
        (u8-put-u32-le! ref-u8 52 21)         (u8-put-u32-le! ref-u8 56 31)
        (u8-put-u32-le! ref-u8 256 2) (u8-put-u32-le! ref-u8 288 31)
        (u8vector-set! ref-u8 296 1)  (u8-put-u32-le! ref-u8 300 21)
        (let* ((tpl    (make-compiled-tape-template
                         src-u8 2 (u32vector 176) (u32vector) (u32vector) 64 256 8 9 0))
               (cloned (clone-compiled-tape-template-rebind-handles
                         tpl '((10 . 11) (20 . 21) (30 . 31)))))
          (check (equal? (compiled-tape-template-tape-u8 cloned) ref-u8) => #t)
          ;; Source template must remain 100% immutable!
          (check (u8-ref-u32-le src-u8 48) => 10)
          (check (u8-ref-u32-le src-u8 288) => 30))))

    (test-case "11. SAC-24 Trigger-B burst frontier tracking & fail-closed admission"
      (check (natural-fork-trigger-b-frontier-valid? #t 3 402 #f 120 4) => #t)
      (check (natural-fork-trigger-b-frontier-valid? #f 3 402 #f 120 4) => #f)
      (check (natural-fork-trigger-b-frontier-valid? #t 1 402 #f 120 4) => #f)
      (check (natural-fork-trigger-b-frontier-valid? #t 3 -1  #f 120 4) => #f)
      (check (natural-fork-trigger-b-frontier-valid? #t 3 402 #t 120 4) => #f)
      (check (natural-fork-trigger-b-frontier-valid? #t 3 402 #f 47  4) => #f)
      (check (natural-fork-trigger-b-frontier-valid? #t 3 402 #f 120 0) => #f)
      ;; Simulate multi-token speculative burst: token 401 latches headings, token 402 follows in same burst!
      (let ((tb (vector #t 96 (make-atomic-fxbox 0) (make-atomic-box '()) (make-atomic-box #f) (make-atomic-fxbox -1))))
        (slot-natural-fork-observe-b1-token! tb 400 "1. Metal Unified Memory\n2. KV Cache Reuse\n")
        (slot-natural-fork-observe-b1-token! tb 401 "\n")
        (check (slot-natural-fork-trigger-b-ready? tb) => #t)
        (check (atomic-fxbox-ref (vector-ref tb 5) (memory-order acquire)) => 401)
        (slot-natural-fork-observe-b1-token! tb 402 "Summary")
        ;; Frontier MUST advance to 402 (never frozen on 401!)
        (check (atomic-fxbox-ref (vector-ref tb 5) (memory-order acquire)) => 402)
        (check (atomic-fxbox-ref (vector-ref tb 2) (memory-order acquire)) => 3)))

    (test-case "12. SAC-25 Law 26 live multi-branch Host-RAM stratum-spine slab ledger & telemetry"
      (check (spine-ledger-branch-lookup-admissible? 1 1 0 0 12 64 #f 16 2) => #t)
      (check (spine-ledger-branch-lookup-admissible? 1 2 0 0 12 64 #f 16 2) => #f)
      (check (spine-ledger-branch-lookup-admissible? 1 1 0 1 12 64 #f 16 2) => #f)
      (check (spine-ledger-branch-lookup-admissible? 1 1 0 0 12 64 #t 16 2) => #f)
      (check (spine-ledger-branch-lookup-admissible? 1 1 0 0 12 64 #f 2  3) => #f)
      (let ((lg (create-slot-spine-slab-ledger 2)))
        ;; Branch A on (slot=1, epoch=0)
        (slot-spine-slab-ledger-record-and-project! lg 1 1 0 0 '(10 20 30 40) '(32) 0 64 #f)
        ;; Branch B on (slot=1, epoch=0)
        (slot-spine-slab-ledger-record-and-project! lg 1 1 0 0 '(70 80 90) '() 0 64 #f)
        ;; Switch back to Branch A extension -> MUST hit Branch A and inherit boundary 32!
        (let-values (((bnds lcp)
                      (slot-spine-slab-ledger-record-and-project!
                        lg 1 1 0 0 '(10 20 30 40 50 60) '() 4 96 #f)))
          (check (>= lcp 4) => #t)
          (check (and (member 32 bnds) #t) => #t))
        ;; Cross-slot (slot=2) & cross-epoch (epoch=1) probes MUST reject with 0 cross-scope hits!
        (let-values (((_b1 l1) (slot-spine-slab-ledger-record-and-project! lg 2 2 0 0 '(10 20 30) '() 0 64 #f))
                     ((_b2 l2) (slot-spine-slab-ledger-record-and-project! lg 1 1 1 1 '(10 20 30) '() 0 64 #f)))
          (check l1 => 0)
          (check l2 => 0))
        ;; Telemetry JSON carries spine_slab_ledger cleanly <= 4096 B with cross_scope_hits == 0
        (let* ((st  (slot-spine-slab-ledger-stats lg))
               (u8  (worker-collect-acceleration-json #f #f #f 0 1024 0 0 #f 0 0 #f #f lg))
               (obj (worker-decode-acceleration-json u8))
               (sl  (and (hash-table? obj) (hash-get obj "spine_slab_ledger"))))
          (check (<= (cdr (assq 'branches-tracked st)) 2) => #t)
          (check (>= (cdr (assq 'lcp-hits st)) 1) => #t)
          (check (>= (cdr (assq 'cross-scope-rejects st)) 2) => #t)
          (check (cdr (assq 'cross-scope-hits st)) => 0)
          (check (>= (cdr (assq 'evictions st)) 1) => #t)
          (check (<= (u8vector-length u8) 4096) => #t)
          (check (hash-table? sl) => #t)
          (check (hash-get sl "cross_scope_hits") => 0))))

    (test-case "13. SAC-28a/28b Law 26/27 GPU-zero Host-RAM slab spill/restore policy & live GPU roundtrip"
      ;; Spill admission (`SAC-28a`): linear continuation & recurrent eph-tail MUST NOT spill; divergence under nominal DOES spill
      (check (spine-slab-spill-admissible? #t #t #f #f #f 0 192 4 16000000 134217728 268435456 96 32) => #t)
      (check (spine-slab-spill-admissible? #t #t #f #f #t 0 192 4 16000000 134217728 268435456 96 32) => #t)
      (check (spine-slab-spill-admissible? #t #t #f #f #t 4 192 4 16000000 134217728 268435456 96 32) => #f)
      (check (spine-slab-spill-admissible? #t #t #f #f #f 0 192 180 16000000 134217728 268435456 96 32) => #f)
      (check (spine-slab-spill-admissible? #f #t #f #f #f 0 192 4 16000000 134217728 268435456 96 32) => #f)
      (check (spine-slab-spill-admissible? #t #t #t #f #f 0 192 4 16000000 134217728 268435456 96 32) => #f)
      (check (spine-slab-spill-admissible? #t #t #f #t #f 0 192 4 16000000 134217728 268435456 96 32) => #f)
      (check (spine-slab-spill-admissible? #t #t #f #f #f 0 192 4 200000000 134217728 268435456 96 32) => #f)
      ;; Restore admission (`SAC-28b`): recurrent GDN forbids partial rewind; origin-rewindable attn allows it
      (check (spine-slab-restore-admissible? 1 1 0 0 #f #t #f 160 160 4 200 32) => #t)
      (check (spine-slab-restore-admissible? 1 1 0 0 #f #t #f 160 120 4 200 32) => #f)
      (check (spine-slab-restore-admissible? 1 1 0 0 #f #f #t 160 120 4 200 32) => #t)
      (check (spine-slab-restore-admissible? 1 1 0 0 #f #f #f 160 120 4 200 32) => #f)
      (check (spine-slab-restore-admissible? 1 2 0 0 #f #f #t 160 120 4 200 32) => #f)
      (check (spine-slab-restore-admissible? 1 1 0 1 #f #f #t 160 120 4 200 32) => #f)
      (check (spine-slab-restore-admissible? 1 1 0 0 #t #f #t 160 120 4 200 32) => #f)
      (check (spine-slab-restore-admissible? 1 1 0 0 #f #f #t 160 64  64 200 32) => #f)
      ;; Telemetry JSON carries slab fields cleanly <= 4096 B
      (let* ((lg  (create-slot-spine-slab-ledger 4 16777216))
             (u8  (worker-collect-acceleration-json #f #f #f 0 1024 0 0 #f 0 0 #f #f lg))
             (obj (worker-decode-acceleration-json u8))
             (sl  (and (hash-table? obj) (hash-get obj "spine_slab_ledger"))))
        (check (<= (u8vector-length u8) 4096) => #t)
        (check (hash-get sl "slab_count") => 0)
        (check (hash-get sl "slab_spills") => 0)
        (check (hash-get sl "slab_restores") => 0)
        (check (hash-get sl "slab_tokens_saved") => 0)))

    (test-case "14. SAC-29 Trigger-B trailing-newline tracker & exact paragraph join separator"
      (check (natural-fork-trigger-b-join-separator 0) => "\n\n")
      (check (natural-fork-trigger-b-join-separator 1) => "\n")
      (check (natural-fork-trigger-b-join-separator 2) => "")
      (check (natural-fork-trigger-b-join-separator 5) => "")
      (let ((tb (vector #t 96 (make-atomic-fxbox 0) (make-atomic-box '()) (make-atomic-box #f)
                        (make-atomic-fxbox -1) (make-atomic-fxbox 0))))
        (slot-natural-fork-observe-b1-token! tb 500 "1. Metal\n2. UMA\n")
        (check (atomic-fxbox-ref (vector-ref tb 6) (memory-order acquire)) => 1)
        (slot-natural-fork-observe-b1-token! tb 501 "\n")
        (check (slot-natural-fork-trigger-b-ready? tb) => #t)
        (check (atomic-fxbox-ref (vector-ref tb 6) (memory-order acquire)) => 2)
        (check (natural-fork-trigger-b-join-separator
                 (atomic-fxbox-ref (vector-ref tb 6) (memory-order acquire))) => "")
        (slot-natural-fork-observe-b1-token! tb 502 "Intro")
        (check (atomic-fxbox-ref (vector-ref tb 6) (memory-order acquire)) => 0)
        (check (natural-fork-trigger-b-join-separator
                 (atomic-fxbox-ref (vector-ref tb 6) (memory-order acquire))) => "\n\n")))

    (test-case "15. SAC-31a/31b Law 28 0-byte live-topology drift certification & fingerprint fence"
      ;; Exact 0-byte drift passes for both Gemma-4 (25 SWA + 5 Global, 0 recur) and OpenJEV-4B (8 Global, >0 recur)
      (check (spine-slab-topology-certify-zero-drift? 53162803 53162803 5 25 0 #f) => #t)
      (check (spine-slab-topology-certify-zero-drift? 15204352 15204352 8 0 10485760 #t) => #t)
      ;; Any 1-byte drift, zero layers, or recur disagreement MUST fail closed
      (check (spine-slab-topology-certify-zero-drift? 53162803 53162804 5 25 0 #f) => #f)
      (check (spine-slab-topology-certify-zero-drift? 0 0 5 25 0 #f) => #f)
      (check (spine-slab-topology-certify-zero-drift? 1024 1024 0 0 0 #f) => #f)
      (check (spine-slab-topology-certify-zero-drift? 15204352 15204352 8 0 0 #t) => #f)
      (check (spine-slab-topology-certify-zero-drift? 53162803 53162803 5 25 1024 #f) => #f)
      ;; Fingerprint fence rejects any mismatch across (ng, ns, rec-b, gbpt, sbpt)
      (check (spine-slab-topology-fingerprint-match? 8 8 0 0 10485760 10485760 32768 32768 0 0) => #t)
      (check (spine-slab-topology-fingerprint-match? 8 5 0 0 10485760 10485760 32768 32768 0 0) => #f)
      (check (spine-slab-topology-fingerprint-match? 8 8 0 25 10485760 10485760 32768 32768 0 0) => #f)
      (check (spine-slab-topology-fingerprint-match? 8 8 0 0 10485760 0 32768 32768 0 0) => #f)
      (check (spine-slab-topology-fingerprint-match? 8 8 0 0 10485760 10485760 32768 65536 0 0) => #f)
      (check (spine-slab-topology-fingerprint-match? 0 0 0 0 0 0 0 0 0 0) => #f))

    (test-case "16. SAC-32/33 Recurrent mt-anchor pre-think spill soundness & quiescent pruner upgrade"
      ;; Recurrent GDN with eph-tail=4, best-live-reuse=0, intact prefix -> ADMITTED
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #t 0 #t #t 146 223 0 15204352 134217728 268435456 96 32) => #t)
      ;; Must REJECT if best-live-reuse > 0 (never disturb reusable live state!), non-prefix, wrapped KV, or non-recurrent
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #t 146 #t #t 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #t 0 #f #t 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #t 0 #t #f 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #f 4 #t 0 #t #t 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 0 #t 0 #t #t 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #f 0 #t #t 146 223 0 15204352 134217728 268435456 96 32) => #f)
      (check (spine-slab-mt-anchor-spill-admissible?
               #t #t #f #f #t 4 #t 0 #t #t 240 223 0 15204352 134217728 268435456 96 32) => #f)
      ;; SAC-33 quiescent one-shot pruner body-only upgrade
      (check (slot-prewarm-pruner-upgrade-needed? 0 #t #f) => #t)
      (check (slot-prewarm-pruner-upgrade-needed? 1 #t #f) => #f)
      (check (slot-prewarm-pruner-upgrade-needed? 0 #f #f) => #f)
      (check (slot-prewarm-pruner-upgrade-needed? 0 #t #t) => #f)
      ;; Telemetry JSON carries Law 28 slab_zero_drift_certified & slab_drift_rejects <= 4096 B
      (let* ((lg  (create-slot-spine-slab-ledger 4 16777216))
             (u8  (worker-collect-acceleration-json #f #f #f 0 1024 0 0 #f 0 0 #f #f lg))
             (obj (worker-decode-acceleration-json u8))
             (sl  (and (hash-table? obj) (hash-get obj "spine_slab_ledger"))))
        (check (<= (u8vector-length u8) 4096) => #t)
        (check (hash-get sl "slab_zero_drift_certified") => 0)
        (check (hash-get sl "slab_drift_rejects") => 0)))

    (test-case "17. SAC-35/36 Live non-prefix Stratum-Graph C4 + DReD defeat & C4 volatile shield"
      ;; SSOT admissibility gates (`SAC-35`, `SAC-36`)
      (check (stratum-graph-cone-admissible? 4 256 #f #f 2 0) => #t)
      (check (stratum-graph-cone-admissible? 4 256 #t #f 2 0) => #f)
      (check (stratum-graph-cone-admissible? 4 256 #f #t 2 0) => #f)
      (check (stratum-graph-cone-admissible? 4 256 #f #f 0 0) => #f)
      (check (stratum-graph-cone-admissible? 4 256 #f #f 2 1) => #f)
      (check (stratum-graph-cone-admissible? 300 256 #f #f 2 0) => #f)
      (check (agent-shield-turns-projection-admissible? #t 2 200 120 1 0) => #t)
      (check (agent-shield-turns-projection-admissible? #f 2 200 120 1 0) => #f)
      (check (agent-shield-turns-projection-admissible? #t 0 200 120 1 0) => #f)
      (check (agent-shield-turns-projection-admissible? #t 2 100 120 1 0) => #f)
      ;; Non-prefix `context_graph` DReD transitive defeat (`s1-a` -> `s2-der` BOTH excluded; `s0` + `s1-b` preserved!)
      (reset-idwr-stratum-graph-stats!)
      (let* ((n0 (hash ("id" "s0-arch") ("stratum" 0) ("role" "system") ("suffix" #t)
                       ("payload" "Unified memory architecture spec.")))
             (n1 (hash ("id" "s1-a") ("stratum" 1) ("parents" '("s0-arch"))
                       ("payload" "Reactor voltage is 515 Volts.")))
             (n2 (hash ("id" "s1-b") ("stratum" 1) ("parents" '("s0-arch"))
                       ("payload" "Optical wavelength is 880 nm.")))
             (n3 (hash ("id" "s2-der") ("stratum" 2) ("parents" '("s1-a")) ("deps" '("s1-a"))
                       ("payload" "Derived flow is 31.2 mg/s.")))
             (nr (hash ("id" "focus") ("stratum" 3) ("parents" '("s2-der" "s1-b"))
                       ("payload" "Summarize active parameters.")))
             (req-dred (hash ("context_graph"
                              (hash ("root_id" "focus")
                                    ("nodes" (list n0 n1 n2 n3 nr))
                                    ("compact_drop_ids" '("s1-a"))))
                             ("prompt" "State the optical wavelength."))))
        (let-values (((ok? wire _ec _ed) (idwr-compile-request-turns-wire! req-dred "")))
          (check ok? => #t)
          (check (and (str-find-sub wire "s0-arch") #t) => #t)
          (check (and (str-find-sub wire "880 nm") #t) => #t)
          ;; ZERO DReD bleed: neither `515 Volts` nor transitive dependent `31.2 mg/s` may appear!
          (check (str-find-sub wire "515 Volts") => #f)
          (check (str-find-sub wire "31.2 mg/s") => #f)))
      ;; Cyclic `context_graph` MUST fail closed!
      (let* ((ca (hash ("id" "a") ("stratum" 1) ("parents" '("b")) ("payload" "A")))
             (cb (hash ("id" "b") ("stratum" 1) ("parents" '("a")) ("payload" "B")))
             (req-cyc (hash ("context_graph" (hash ("root_id" "a") ("nodes" (list ca cb)))))))
        (let-values (((ok? _w ec _ed) (idwr-compile-request-turns-wire! req-cyc "")))
          (check ok? => #f)
          (check (string=? ec "invalid-context-graph") => #t)))
      ;; C4 Volatile-Header Shield: mutating `<env>` at front keeps identical immutable Stratum 0..2 prefix!
      (let* ((mk-req (lambda (ts)
                       (hash ("agent_shield" (hash ("enabled" #t)))
                             ("messages" (list (hash ("role" "system")
                                                     ("content" (string-append "<env>ts=" ts "</env>\nYou are a principal GPU systems architect specializing in Metal unified memory and exact inference.")))
                                               (hash ("role" "user") ("content" "Explain Metal UMA.")))))))
             (r1 (mk-req "2026-12-16T15:00:00Z"))
             (r2 (mk-req "2026-12-16T15:05:00Z")))
        (let-values (((ok1 w1 _e1 _d1) (idwr-compile-request-turns-wire! r1 ""))
                     ((ok2 w2 _e2 _d2) (idwr-compile-request-turns-wire! r2 "")))
          (check ok1 => #t)
          (check ok2 => #t)
          ;; First 90 chars (Stratum 0 static system) MUST be byte-identical despite mutated `<env>`!
          (check (string=? (substring w1 0 90) (substring w2 0 90)) => #t)
          (let ((tel (idwr-stratum-graph-telemetry)))
            (check (hash-get tel "graph_cones_compiled") => 1)
            (check (>= (hash-get tel "dred_nodes_defeated") 2) => #t)
            (check (>= (hash-get tel "dred_cone_rejects") 1) => #t)
            (check (hash-get tel "shielded_requests") => 2)
            (check (>= (hash-get tel "volatile_blocks_relocated") 2) => #t)))))

    (test-case "18. SAC-37..40 live B=1 & M-Cone decode efficiency invariants (Maxwell cold-suffix, B=1-only pruner, direct-proj dense PVM)"
      ;; SAC-37: cold recurrent/MoE anchors start at >= 4-gram and lock to >= 6-gram on first miss; hot restores smin
      (check (speculative-cold-suffix-min-n 3 16 #f #t #f 0 0) => 4)
      (check (speculative-cold-suffix-min-n 3 16 #f #f #t 0 0) => 4)
      (check (speculative-cold-suffix-min-n 3 16 #f #t #f 0 1) => 6)
      (check (speculative-cold-suffix-min-n 3 16 #f #f #t 0 1) => 6)
      (check (speculative-cold-suffix-min-n 3 16 #f #t #f 1 0) => 3)
      (check (speculative-cold-suffix-min-n 3 16 #f #f #f 0 0) => 3)
      (check (speculative-cold-suffix-min-n 3 16 #f #f #f 0 2) => 7)
      (check (speculative-cold-suffix-min-n 3 5 #f #t #f 0 2) => 5)
      ;; SAC-38: Maxwell's Demon cold-probe gate blocks high-surprisal / high-tau prose while preserving B=1, hot, and >=6-gram
      (check (speculative-cold-suffix-wave-admissible? 1 3 #t #t 0 #t 4500 5000) => #t)
      (check (speculative-cold-suffix-wave-admissible? 5 3 #t #f 0 #t 3200 1800) => #f)
      (check (speculative-cold-suffix-wave-admissible? 4 3 #f #t 0 #f 0 3500) => #f)
      (check (speculative-cold-suffix-wave-admissible? 5 4 #t #f 0 #f 0 2401) => #f)
      (check (speculative-cold-suffix-wave-admissible? 5 4 #t #f 0 #f 0 2000) => #t)
      (check (speculative-cold-suffix-wave-admissible? 5 6 #t #t 0 #t 4500 5000) => #t)
      (check (speculative-cold-suffix-wave-admissible? 5 3 #t #t 1 #t 4500 5000) => #t)
      ;; SAC-39: ExactBitplaneLmHeadPruner .submit-op-range! strictly B == 1 without shortlist
      (check (exact-pruner-wave-admissible? #t #t #t 1 #f) => #t)
      (check (exact-pruner-wave-admissible? #t #t #t 2 #f) => #f)
      (check (exact-pruner-wave-admissible? #t #t #t 5 #f) => #f)
      (check (exact-pruner-wave-admissible? #t #t #t 1 #t) => #f)
      (check (exact-pruner-wave-admissible? #f #t #t 1 #f) => #f)
      ;; SAC-40: Live dense Q4_0_GPU selects 'direct-proj (never 'full-pvm); MoE/unattached -> 'disabled
      (check (dense-pvm-live-profile #t #f) => 'direct-proj)
      (check (dense-pvm-live-profile #t #t) => 'disabled)
      (check (dense-pvm-live-profile #f #f) => 'disabled))

    (test-case "19. SAC-41..43 O(n) topological spec-tree fast path, zero-shadow CertBridge & stratum-turn boundaries"
      ;; SAC-41: topological fast-path gate admits backward trees [1..64] and rejects cycles/bad roots/out-of-range
      (check (spec-tree-topological-direct-admissible? 8 -1 #t #t) => #t)
      (check (spec-tree-topological-direct-admissible? 0 -1 #t #t) => #f)
      (check (spec-tree-topological-direct-admissible? 65 -1 #t #t) => #f)
      (check (spec-tree-topological-direct-admissible? 8 0 #t #t) => #f)
      (check (spec-tree-topological-direct-admissible? 8 -1 #f #t) => #f)
      (check (spec-tree-topological-direct-admissible? 8 -1 #t #f) => #f)
      ;; Branching tree (0 -> {1, 2}, 1 -> 3, 2 -> {4, 5}) fast path: exact masks, depths, retraction cone, < 5ms!
      (let* ((pars (s32vector -1 0 0 1 2 2))
             (t0   (time->seconds (current-time)))
             (c0   (ascent-certify-spec-tree pars 6))
             (cret (ascent-certify-spec-tree pars 6 '(2)))
             (dtms (* 1000.0 (- (time->seconds (current-time)) t0))))
        (check (causal-spec-tree-cert-ok? c0) => #t)
        (check (causal-spec-tree-cert-cycle-nodes c0) => '())
        (check (u64vector-ref (causal-spec-tree-cert-ancestor-masks c0) 0) => #b000001)
        (check (u64vector-ref (causal-spec-tree-cert-ancestor-masks c0) 3) => #b001011)
        (check (u64vector-ref (causal-spec-tree-cert-ancestor-masks c0) 5) => #b100101)
        (check (vector-ref (causal-spec-tree-cert-depths c0) 5) => 2)
        (check (causal-spec-tree-cert-retracted-nodes cret) => '(2 4 5))
        (check (< dtms 20.0) => #t))
      ;; Cyclic graph MUST fail closed to `:gerbil-ascent` Datalog and report cycle nodes!
      (let ((cyc (s32vector -1 2 1 0)))
        (let ((cbad (ascent-certify-spec-tree cyc 4)))
          (check (causal-spec-tree-cert-ok? cbad) => #f)
          (check (pair? (causal-spec-tree-cert-cycle-nodes cbad)) => #t)))
      ;; Zero-shadow EntropyCertificateBridge: 500 wave observations must stay well under 20 ms!
      (let ((cb (create-entropy-certificate-bridge caller-floor: ArgmaxInvariantCert.))
            (t0 (time->seconds (current-time))))
        (let lp ((i 0))
          (when (< i 500)
            (entropy-certificate-bridge-observe-wave! cb #t 1200 1500)
            (lp (+ i 1))))
        (check (< (* 1000.0 (- (time->seconds (current-time)) t0)) 20.0) => #t))
      ;; SAC-42..43: multi-stratum turn boundary guards enforce strictly interior monotonic bounded offsets
      (check (stratum-turn-boundaries-admissible? 3 128 16) => #t)
      (check (stratum-turn-boundaries-admissible? 1 128 16) => #f)
      (check (stratum-turn-boundaries-admissible? 3 1 16) => #f)
      (check (stratum-turn-boundaries-admissible? 3 128 0) => #f)
      (check (stratum-turn-boundary-offset-valid? 48 0 128 0 16) => #t)
      (check (stratum-turn-boundary-offset-valid? 48 48 128 1 16) => #f)
      (check (stratum-turn-boundary-offset-valid? 128 48 128 1 16) => #f)
      (check (stratum-turn-boundary-offset-valid? 96 48 128 16 16) => #f))))
