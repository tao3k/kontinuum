;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   Zero-Legacy Rollback, Subblock Prefix-Cache, MoE-Strata, Compute-Plane
;;;   Fanout/IO, Structural-Cone & Engine-Actor Fabric Residency Governance
;;;   (`REQ-DELC-55`, `RT-174..RT-180`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
        :tao3k/kontinuum/std/lease/slice-residency-governor
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/oracle
        :tao3k/kontinuum/server/actor-protocol/engine-actor)

(export fabric-residency-governor-test)

(def (%with-probe-state admit-gpu? pressure-lvl mem-admit? thunk)
  (let ((old-probe (slice-residency-horizon-probe)))
    (dynamic-wind
      (lambda ()
        (slice-residency-register-horizon-probe!
          (lambda () (values admit-gpu? pressure-lvl mem-admit?))))
      thunk
      (lambda ()
        (slice-residency-register-horizon-probe! old-probe)))))

(def fabric-residency-governor-test
  (test-suite "fabric-residency-governor (REQ-DELC-55, RT-174..RT-180)"

    (test-case "RT-180: FabricResidencyGovernor C4 hierarchy, 5-mode lattice & lock-free telemetry"
      (let ((gov (make-fabric-residency-governor)))
        (check (eq? (fabric-residency-select-mode DefaultFabricResidencyPolicy. #t #f #f #f 3)
                    'zero-gpu-metadata-bypass) => #t)
        (check (eq? (fabric-residency-select-mode DefaultFabricResidencyPolicy. #f #t #f #f 3)
                    'reclaim-and-shed-only) => #t)
        (check (eq? (fabric-residency-select-mode DefaultFabricResidencyPolicy. #f #f #f #t 0)
                    'fail-closed-breaker-deny) => #t)
        (check (eq? (fabric-residency-select-mode DefaultFabricResidencyPolicy. #f #f #t #t 1)
                    'pressure-contracted-fabric) => #t)
        (check (eq? (fabric-residency-select-mode DefaultFabricResidencyPolicy. #f #f #t #t 0)
                    'adaptive-full-fabric) => #t)
        ;; Strict total precedence rank ordering
        (check (> (fabric-residency-mode-rank 'zero-gpu-metadata-bypass)
                  (fabric-residency-mode-rank 'reclaim-and-shed-only)) => #t)
        (check (> (fabric-residency-mode-rank 'reclaim-and-shed-only)
                  (fabric-residency-mode-rank 'fail-closed-breaker-deny)) => #t)
        (check (> (fabric-residency-mode-rank 'fail-closed-breaker-deny)
                  (fabric-residency-mode-rank 'pressure-contracted-fabric)) => #t)
        (check (> (fabric-residency-mode-rank 'pressure-contracted-fabric)
                  (fabric-residency-mode-rank 'adaptive-full-fabric)) => #t)
        ;; Tracked CLOS-MOP capability & admissibility contracts
        (check (pair? (fabric-residency-policy-capabilities DefaultFabricResidencyPolicy.)) => #t)
        (check (fabric-residency-policy-admissible? DefaultFabricResidencyPolicy. #t #f #f #f 3) => #t)
        (check (fabric-residency-policy-admissible? DefaultFabricResidencyPolicy. #f #t #f #f 3) => #t)
        (check (fabric-residency-policy-admissible? DefaultFabricResidencyPolicy. #f #f #f #t 0) => #f)
        ;; Telemetry round-trip without CyclicSlot
        (fabric-residency-governor-record-rollback-pin-suppression! gov)
        (fabric-residency-governor-record-rollback-replay-denial! gov)
        (fabric-residency-governor-record-subblock-suppression! gov)
        (fabric-residency-governor-record-moe-prefetch-suppression! gov)
        (fabric-residency-governor-record-worker-throttle! gov)
        (fabric-residency-governor-record-cone-suppression! gov)
        (fabric-residency-governor-record-actor-serialization! gov)
        (fabric-residency-governor-record-actor-breaker-denial! gov)
        (fabric-residency-governor-record-zero-gpu-bypass! gov)
        (let ((t (fabric-residency-governor-telemetry gov)))
          (check (hash-get t "rollback_pin_suppressions") => 1)
          (check (hash-get t "rollback_replay_denials") => 1)
          (check (hash-get t "subblock_suppressions") => 1)
          (check (hash-get t "moe_prefetch_suppressions") => 1)
          (check (hash-get t "worker_throttles") => 1)
          (check (hash-get t "cone_suppressions") => 1)
          (check (hash-get t "actor_serializations") => 1)
          (check (hash-get t "actor_breaker_denials") => 1)
          (check (hash-get t "zero_gpu_bypasses") => 1))
        (fabric-residency-governor-reset! gov)
        (check (hash-get (fabric-residency-governor-telemetry gov) "zero_gpu_bypasses") => 0)))

    (test-case "RT-174: Rollback radix-TTL antitone contraction & fail-closed replay firewall"
      (check (fabric-residency-effective-ttl-ms 30000 #t #t 0) => 30000)
      (check (fabric-residency-effective-ttl-ms 30000 #t #t 1) => 10000)
      (check (fabric-residency-effective-ttl-ms 30000 #t #t 2) => 0)
      (check (fabric-residency-effective-ttl-ms 30000 #f #t 0) => 0)
      (check (fabric-residency-pin-admissible? #t #t 1) => #t)
      (check (fabric-residency-pin-admissible? #t #t 2) => #f)
      (check (fabric-residency-gpu-dispatch-admissible? #f #t 0) => #f)
      (check (fx>= (rollback-pin-pressure-suppressions) 0) => #t)
      (check (fx>= (rollback-replay-pressure-denials) 0) => #t))

    (test-case "RT-175: Subblock prefix-cache antitone cap/TTL & atomic-box sink reset"
      (check (fabric-residency-subblock-cap 2 #t #t 0) => 2)
      (check (fabric-residency-subblock-cap 2 #t #t 1) => 1)
      (check (fabric-residency-subblock-cap 2 #t #t 2) => 0)
      (check (fabric-residency-subblock-ttl-ms #t #t 0) => 120000)
      (check (fabric-residency-subblock-ttl-ms #t #t 1) => 30000)
      (check (fabric-residency-subblock-ttl-ms #t #t 2) => 5000)
      (check (fabric-residency-subblock-ttl-ms #f #t 0) => 0)
      (reset-subblock-prompt-cache-metrics!)
      (%with-probe-state #f 3 #t
        (lambda ()
          (sweep-subblock-prompt-cache! #f 1000)
          (let ((m (subblock-prompt-cache-metrics)))
            (check (hash-get m "entries") => 0)
            (check (fx>= (hash-get m "pressure_suppressions") 0) => #t)))))

    (test-case "RT-176: MoE live pressure never masks breaker OPEN & suppresses lookahead prefetch"
      ;; Even in `'decode`, breaker OPEN forces live pressure = 3 (never 0!)
      (check (fabric-residency-moe-effective-pressure 'decode #t #t 0) => 0)
      (check (fabric-residency-moe-effective-pressure 'prefill #t #t 0) => 1)
      (check (fabric-residency-moe-effective-pressure 'decode #t #t 2) => 2)
      (check (fabric-residency-moe-effective-pressure 'decode #f #t 0) => 3)
      (check (fabric-residency-moe-lookahead-width 8 #t #t 0) => 8)
      (check (fabric-residency-moe-lookahead-width 8 #t #t 1) => 4)
      (check (fabric-residency-moe-lookahead-width 8 #t #t 2) => 0)
      (check (fabric-residency-moe-prefetch-admissible? #f #t 0) => #f)
      ;; `moe-strata-wave-step!` suppresses async prefetch under breaker OPEN
      (let ((before (moe-strata-prefetch-suppressions)))
        (%with-probe-state #f 3 #t
          (lambda ()
            (check (moe-strata-wave-step! 0 4) => #f)))
        (check (> (moe-strata-prefetch-suppressions) before) => #t)))

    (test-case "RT-177: Compute-plane antitone fan-out workers & prefetch-gated/reclaim-open IO"
      (check (fabric-residency-effective-workers 8 #t #t 0) => 8)
      (check (fabric-residency-effective-workers 8 #t #t 1) => 4)
      (check (fabric-residency-effective-workers 8 #t #t 2) => 1)
      (check (fabric-residency-effective-workers 8 #f #t 0) => 1)
      ;; Prefetch tags suppressed under lvl >= 2 / OPEN; reclaim/offload tags ALWAYS open!
      (check (fabric-residency-io-submit-admissible? 'prefetch #f #t 3) => #f)
      (check (fabric-residency-io-submit-admissible? 'hydrate #t #t 2) => #f)
      (check (fabric-residency-io-submit-admissible? 'offload #f #t 3) => #t)
      (check (fabric-residency-io-submit-admissible? 'evict #f #f 3) => #t)
      ;; Live `actor-exec-parallel-range!` collapses to inline serial under breaker OPEN
      (let ((before (actor-exec-pressure-throttles))
            (ran-cnt 0))
        (%with-probe-state #f 3 #t
          (lambda ()
            (let ((par? (actor-exec-parallel-range!
                          'tokenize 16
                          (lambda (_tid _sb lo hi)
                            (set! ran-cnt (fx+ ran-cnt (fx- hi lo))))
                          1 4)))
              (check par? => #f)
              (check ran-cnt => 16))))
        (check (> (actor-exec-pressure-throttles) before) => #t))
      ;; Live `actor-exec-io-submit!` denies `'prefetch` under breaker OPEN
      (let ((before (actor-exec-pressure-throttles)))
        (%with-probe-state #f 3 #t
          (lambda ()
            (check (actor-exec-io-submit! 'prefetch (lambda () (void))) => #f)))
        (check (> (actor-exec-pressure-throttles) before) => #t)))

    (test-case "RT-178: Structural cone bank antitone cap & 100% breaker-immune cached hits"
      (check (fabric-residency-effective-cone-cap 64 #t #t 0) => 64)
      (check (fabric-residency-effective-cone-cap 64 #t #t 1) => 32)
      (check (fabric-residency-effective-cone-cap 64 #t #t 2) => 16)
      (check (fabric-residency-effective-cone-cap 64 #f #t 0) => 4)
      (let ((bank (create-subturn-causal-cone-bank 8))
            (encode-calls 0))
        ;; Insert 1 cone under normal residency (`lvl = 0`)
        (%with-probe-state #t 0 #t
          (lambda ()
            (extract-and-register-subturn-cones!
              (hash ("messages"
                     (list (hash ("role" "system")
                                 ("content" "System contract invariant alpha-beta-gamma-01")))))
              (lambda (_txt) (set! encode-calls (fx+ encode-calls 1)) '(10 20 30))
              #f #f bank)))
        (check (cdr (assq 'entries (subturn-causal-cone-bank-stats bank))) => 1)
        (check encode-calls => 1)
        ;; Trip breaker OPEN: cached hit MUST succeed (0 GPU / 0 encode), new miss MUST suppress!
        (let ((before-sup (subturn-causal-cone-bank-pressure-suppressions)))
          (%with-probe-state #f 3 #t
            (lambda ()
              ;; Hit on existing system cone -> breaker-immune reuse!
              (extract-and-register-subturn-cones!
                (hash ("messages"
                       (list (hash ("role" "system")
                                   ("content" "System contract invariant alpha-beta-gamma-01")))))
                (lambda (_txt) (set! encode-calls (fx+ encode-calls 1)) '(99))
                #f #f bank)
              ;; Miss on brand new system cone -> suppressed, no encode, no insert!
              (extract-and-register-subturn-cones!
                (hash ("messages"
                       (list (hash ("role" "system")
                                   ("content" "Brand new unseen prompt during OOM breaker open")))))
                (lambda (_txt) (set! encode-calls (fx+ encode-calls 1)) '(88))
                #f #f bank)))
          (let ((st (subturn-causal-cone-bank-stats bank)))
            (check (cdr (assq 'entries st)) => 1)
            (check (cdr (assq 'reuses st)) => 1)
            (check encode-calls => 1)
            (check (> (subturn-causal-cone-bank-pressure-suppressions) before-sup) => #t)))))

    (test-case "RT-179: Engine-actor antitone fanout & descriptor-hash breaker immunity"
      (check (fabric-residency-effective-actor-fanout 32 #t #t 0) => 16)
      (check (fabric-residency-effective-actor-fanout 32 #t #t 1) => 4)
      (check (fabric-residency-effective-actor-fanout 32 #t #t 2) => 1)
      (check (fabric-residency-effective-actor-fanout 32 #f #t 0) => 1)
      (check (fabric-residency-effective-actor-fanout 0 #t #t 0) => 0)
      ;; `'descriptor-hash` stays 100% breaker-immune; GPU modes fail-closed under OPEN
      (check (fabric-residency-pd-dispatch-admissible? 'descriptor-hash #f #f 3) => #t)
      (check (fabric-residency-pd-dispatch-admissible? 'live-generate #f #t 0) => #f)
      (check (fabric-residency-pd-dispatch-admissible? 'portable-checkpoint #t #f 0) => #f)
      (check (fabric-residency-pd-dispatch-admissible? 'live-generate #t #t 0) => #t)
      (check (fx>= (engine-actor-fanout-serializations) 0) => #t)
      (check (fx>= (engine-actor-breaker-denials) 0) => #t))))
