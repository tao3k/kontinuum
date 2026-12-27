;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real E2E & Property-Based Test Suite for OS-Coexistent Ultra-Low-Memory
;;; Elastic Precision MoE Governor (`OCM-1..4`):
;;;   1. POO/CLOS-MOP Shannon Contract Admissibility (`OsCoexistentElasticMoeProto.`);
;;;   2. `OCM-1`: Proactive Foreground-App Headroom Floor & Zero-Swapout Early Yield
;;;      on 35B-class MacBook 24 GiB UMA + Chrome/Browser burst telemetry;
;;;   3. `OCM-2`: Four-Tier Shannon Elastic Precision Lattice (`hot-resident ->
;;;      q2-eora -> q2-warm -> cold-unloaded`), monotonic byte reduction with zero
;;;      SSD reload stall, Base-Core & inflight-pin quiescent deferred demotion,
;;;      and strict `0-ULP` fail-closed parity under `exact-lossless?` & grammar;
;;;   4. `OCM-3`: Page-Cache-Neutral Bounded Direct Streaming (`F_NOCACHE`) with
;;;      strictly zero `file-backed-delta` and constant `active-ring-bytes <= cap`;
;;;   5. `OCM-4`: Semantic-Priority Elastic Contraction preserving active `<think>`
;;;      clause experts ahead of inactive/background slots + 64-trial randomized fuzzing
;;;      + real 4-layer GQA-MoE `forward-row-step!` E2E verification.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible? engine-capabilities)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry
                 host-os-set-detailed-probe-override!)
        (only-in :tao3k/kontinuum/runtime/edvm/interface Edvm)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/manifold-state
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-kv-block-bytes)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-kernels
                 forward-row-step!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena)

(export edvm-os-coexistent-elastic-moe-pbt-test)

(def (%mk-macbook-24g-tel avail-mib comp-mib swapout-ps decomp-ps burn-mib-ps pressure)
  (make-host-memory-telemetry
    24576 avail-mib avail-mib 3200 comp-mib 2048 6144
    8192 0 pressure (fxmax 0 (fxmin 100 (fxquotient (fx* avail-mib 100) 24576)))
    16384 swapout-ps 0 decomp-ps burn-mib-ps 12 8 4 #t))

(def (%mk-lcg seed)
  (let ((s seed))
    (lambda (bound)
      (set! s (modulo (+ (* s 1103515245) 12345) 2147483648))
      (modulo s bound))))

(def edvm-os-coexistent-elastic-moe-pbt-test
  (test-suite "Runtime.Edvm OS-Coexistent Elastic Precision MoE Governor (OCM-1..4)"

    (test-case "POO CLOS-MOP Shannon Contract & Interface Export"
      (check (engine-contract-admissible? OsCoexistentElasticMoeProto. #f) => #t)
      (let ((caps (engine-capabilities OsCoexistentElasticMoeProto.)))
        (check (and (memq 'proactive-foreground-headroom-conservation caps) #t) => #t)
        (check (and (memq 'four-tier-shannon-elastic-precision-demotion caps) #t) => #t)
        (check (and (memq 'page-cache-neutral-direct-io-ring caps) #t) => #t))
      (let ((exps (.@ (.@ Edvm core) exports)))
        (check (procedure? (.@ exps create-uma-coexistent-moe-governor)) => #t)
        (check (procedure? (.@ exps uma-coexist-sync-telemetry!)) => #t)
        (check (procedure? (.@ exps uma-coexist-stream-cold-direct!)) => #t)))

    (test-case "OCM-1: Proactive Early Yield BEFORE Swapout on 24 GiB MacBook + Browser Burst"
      (reset-uma-coexistent-moe-metrics!)
      ;; 35B-class MoE geometry: 48 layers, 64 experts, 8 MiB/expert Q4 (~24 GiB monolithic)
      ;; Base-Core = 2 experts/layer (768 MiB), Active cap = 10 experts/layer (3840 MiB max).
      (let* ((exp-b (* 8 1048576))
             (bank  (create-intent-moe-bank 48 64
                                            base-core-cap: 2
                                            cap-per-layer: 10
                                            expert-bytes: exp-b))
             (gov   (create-uma-coexistent-moe-governor)))
        (check (uma-coexist-precision-lattice-valid?
                 (intent-moe-bank-expert-bytes bank)
                 (intent-moe-bank-q2-bytes bank)
                 (intent-moe-bank-eora-bytes bank))
               => #t)
        (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
        ;; Populate intent (2,3,4,5) + active reasoning clause (6,7) across all 48 layers.
        (intent-moe-bind-user-intent! bank 10 'code-refactor '(2 3 4 5))
        (intent-moe-enter-reasoning-phase! bank 101 'think-clause '(6 7))
        (let ((bytes-before (uma-coexist-bank-resident-bytes bank)))
          ;; 1. Calm MacBook UMA (12 GiB avail, pressure=0, swapout=0, burn=0) -> 'nominal
          (let-values (((reg1 tgt1 rec1)
                        (uma-coexist-sync-telemetry!
                          gov bank telemetry: (%mk-macbook-24g-tel 12288 512 0 0 0 0))))
            (check reg1 => 'nominal)
            (check rec1 => 0)
            (check (intent-moe-bank-lookahead-horizon bank) => 3)
            (check (fx>= tgt1 768) => #t))
          ;; 2. Browser opens heavy tabs: avail-burn = 512 MiB/s while pressure=0, swapout=0!
          ;;    OCM-1 MUST proactively yield (`'coexist-trim`), freeze lookahead (`0`),
          ;;    and demote background warm experts IN-PLACE (`0` SSD unload!).
          (let-values (((reg2 _tgt2 rec2)
                        (uma-coexist-sync-telemetry!
                          gov bank telemetry: (%mk-macbook-24g-tel 7168 1024 0 50 512 0))))
            (check reg2 => 'coexist-trim)
            (check (intent-moe-bank-lookahead-horizon bank) => 0)
            (check (> rec2 0) => #t)
            (check (< (uma-coexist-bank-resident-bytes bank) bytes-before) => #t)
            (let ((st (uma-coexist-governor-stats gov)))
              (check (> (cdr (assq 'inplace-demotions st)) 0) => #t)
              ;; Zero cold eviction in early coexist-trim -> ZERO SSD stall!
              (check (cdr (assq 'pressure-unloads st)) => 0))
            ;; Active `<think>` clause (6,7) and Base-Core (0,1) MUST stay at full Q4 precision!
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 0)) => 'base-core)
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 6)) => 'hot-resident)
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 7)) => 'hot-resident))
          ;; 3. Sustained pressure (`pressure=1`, avail < fg-floor) -> contracts further!
          (let ((bytes-mid (uma-coexist-bank-resident-bytes bank)))
            (let-values (((reg3 _tgt3 rec3)
                          (uma-coexist-sync-telemetry!
                            gov bank telemetry: (%mk-macbook-24g-tel 4096 2800 0 400 256 1))))
              (check reg3 => 'pressure-contract)
              (check (> rec3 0) => #t)
              (check (< (uma-coexist-bank-resident-bytes bank) bytes-mid) => #t)))
          ;; 4. Critical survival (`pressure=2`) -> contracts to Base-Core floor, preserves Base-Core!
          (let-values (((reg4 tgt4 _rec4)
                        (uma-coexist-sync-telemetry!
                          gov bank telemetry: (%mk-macbook-24g-tel 2048 4500 12 1800 512 2))))
            (check reg4 => 'critical-survival)
            (check tgt4 => 768)
            (check (uma-coexist-bank-resident-bytes bank) => (* 48 2 exp-b))
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 0)) => 'base-core)
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 1)) => 'base-core))
          ;; 5. Calm recovery restores nominal lookahead horizon!
          (let-values (((reg5 _tgt5 _rec5)
                        (uma-coexist-sync-telemetry!
                          gov bank telemetry: (%mk-macbook-24g-tel 12288 512 0 0 0 0))))
            (check reg5 => 'nominal)
            (check (intent-moe-bank-lookahead-horizon bank) => 3)))))

    (test-case "OCM-2 & OCM-3: Quiescent Pin Safety, Deferred Demotion & Zero Page-Cache Pollution"
      (let* ((bank (create-intent-moe-bank 2 8 base-core-cap: 1 cap-per-layer: 5 expert-bytes: 18000))
             (gov  (create-uma-coexistent-moe-governor ring-cap-bytes: 32768 direct-no-cache?: #t)))
        (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
        (intent-moe-bind-user-intent! bank 1 'code-edit '(1 2 3))
        ;; Pin expert 2 across active GPU/CPU wave compute
        (check (intent-moe-pin-expert! bank 0 2) => #t)
        (let ((s2 (intent-moe-slot-ref bank 0 2)))
          ;; Attempting to demote pinned expert 2 MUST defer, NEVER mutate tier while pinned!
          (check (intent-moe-slot-demote-step! bank s2) => 0)
          (check (intent-moe-slot-tier s2) => 'hot-resident)
          (check (intent-moe-slot-deferred-demote? s2) => #t)
          ;; Final unpin completes deferred demotion cleanly (`hot-resident -> q2-eora`)!
          (check (intent-moe-unpin-expert! bank 0 2) => #t)
          (check (intent-moe-slot-tier s2) => 'q2-eora)
          (check (intent-moe-slot-deferred-demote? s2) => #f))
        ;; Base-Core (0) is strictly immutable under demotion
        (let ((s0 (intent-moe-slot-ref bank 0 0)))
          (check (intent-moe-slot-demote-step! bank s0) => 0)
          (check (intent-moe-slot-tier s0) => 'base-core))
        ;; `OCM-2c`: Strict fail-closed precision guard
        (check (uma-coexist-admit-lossy-precision? #t #f 'q2-eora) => #f)
        (check (uma-coexist-admit-lossy-precision? #f #t 'q2-warm) => #f)
        (check (uma-coexist-admit-lossy-precision? #f #f 'q2-warm) => #t)
        ;; `OCM-3`: Stream 200 cold experts via F_NOCACHE direct ring -> 0 OS page-cache pollution!
        (let lp ((i 0))
          (when (fx< i 200)
            (uma-coexist-stream-cold-direct! gov 65536)
            (lp (fx+ i 1))))
        (let ((st (uma-coexist-governor-stats gov)))
          (check (cdr (assq 'file-backed-delta st)) => 0)
          (check (<= (cdr (assq 'active-ring-bytes st)) 32768) => #t)
          ;; Includes both the 6 intent-bound hot-reloads (6 * 18000) and 200 cold streams!
          (check (= (cdr (assq 'total-streamed-bytes st)) (+ (* 6 18000) (* 200 65536))) => #t))))

    (test-case "Real 4-Layer GQA-MoE E2E: Live Probe Sync + 0-ULP Exact-Lossless Parity under Pressure"
      ;; Build real 4-layer 8-expert Top-2 GQA-MoE model:
      ;; `(nl hdim n-heads n-kv n-shared n-routed top-k moe-ffn shared-ffn vocab max-seq seed)`
      (let* ((m         (model-create-gqa-moe 4 16 4 2 1 8 2 16 16 64 48 42))
             (arena     (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (seq-ref   (emmu-seq-create arena 8))
             (seq-exact (emmu-seq-create arena 8))
             (seq-coex  (emmu-seq-create arena 8))
             (mf-exact  (create-edvm-seq-manifold 64 4))
             (mf-coex   (create-edvm-seq-manifold 64 4))
             (bk-exact  (create-intent-moe-bank 4 8 base-core-cap: 1 cap-per-layer: 4
                                                expert-bytes: 180000 exact-lossless?: #t))
             (bk-coex   (create-intent-moe-bank 4 8 base-core-cap: 1 cap-per-layer: 4
                                                expert-bytes: 180000 exact-lossless?: #f))
             (gov-exact (create-uma-coexistent-moe-governor ring-cap-bytes: 262144))
             (gov-coex  (create-uma-coexistent-moe-governor ring-cap-bytes: 262144)))
        (uma-coexist-attach-bank! gov-exact bk-exact auto-prewave-sync?: #t)
        (uma-coexist-attach-bank! gov-coex  bk-coex  auto-prewave-sync?: #t)
        (attach-edvm-manifold! seq-exact mf-exact)
        (attach-edvm-manifold! seq-coex  mf-coex)
        (edvm-manifold-set-moe-residency-bank! mf-exact bk-exact)
        (edvm-manifold-set-moe-residency-bank! mf-coex  bk-coex)
        (edvm-manifold-bind-intent! mf-exact 7 'code-gen '(1 2 3))
        (edvm-manifold-bind-intent! mf-coex  7 'code-gen '(1 2 3))
        ;; Inject live MacBook Browser pressure burst into HostOsProbePortCap!
        (host-os-set-detailed-probe-override!
          (lambda () (%mk-macbook-24g-tel 5120 2200 0 350 512 0)))
        (try
          (let lp ((pos 0) (tok 3))
            (when (fx< pos 6)
              (let-values (((t-ref _l1 fnv-ref) (forward-row-step! m seq-ref pos tok #f #t 0 4 #f)))
                (let-values (((t-ex _l2 fnv-ex) (forward-row-step! m seq-exact pos tok #f #t 0 4 #f)))
                  (let-values (((t-cx _l3 _fnv-cx) (forward-row-step! m seq-coex pos tok #f #f 0 4 #f)))
                    ;; Exact-lossless mode MUST achieve bit-exact `0-ULP` FNV64 parity even under pressure!
                    (check t-ex => t-ref)
                    (check fnv-ex => fnv-ref)
                    (check (and (fixnum? t-cx) (fx>= t-cx 0) (fx< t-cx 64)) => #t)
                    (lp (fx+ pos 1) t-ref))))))
          (finally
            (host-os-set-detailed-probe-override! #f)))
        ;; Verify live pre-wave coexistence hook fired automatically inside `forward-row-step!`
        (let ((st-cx (uma-coexist-governor-stats gov-coex)))
          (check (>= (cdr (assq 'sync-calls st-cx)) 6) => #t)
          (check (>= (cdr (assq 'proactive-yields st-cx)) 1) => #t)
          (check (cdr (assq 'file-backed-delta st-cx)) => 0)
          (check (<= (cdr (assq 'active-ring-bytes st-cx)) 262144) => #t))))

    (test-case "OCM-1..4 Randomized 64-Trial Fuzzing: Foreground Floor & Monotonic Contraction"
      (let ((rng (%mk-lcg 20261227)))
        (let lp ((trial 0))
          (when (fx< trial 64)
            (let* ((base-m (+ 512 (rng 1024)))
                   (cur-m  (+ base-m (rng 6144)))
                   (max-m  (+ cur-m (rng 4096)))
                   (fg-m   4096)
                   (avail  (+ fg-m (rng 16384)))
                   (burn   (rng 1024))
                   (decomp (rng 1500))
                   (comp   (rng 5000))
                   (swps   (if (= (rng 8) 0) (+ 1 (rng 20)) 0))
                   (prs    (rng 3))
                   (reg    (uma-coexist-classify-regime avail comp swps decomp burn prs fg-m))
                   (tgt    (uma-coexist-target-budget-mib base-m cur-m max-m fg-m avail reg)))
              ;; `OCM-1a`: Base-Core floor AND Foreground reserve floor ALWAYS hold!
              (check (fx>= tgt base-m) => #t)
              (check (fx<= (fx+ tgt fg-m) (fx+ avail cur-m)) => #t)
              ;; `OCM-1b`: Any positive burn velocity MUST yield (`rank >= 1`)!
              (when (fx> burn 0)
                (check (fx>= (uma-coexist-regime-rank reg) 1) => #t)))
            (lp (fx+ trial 1))))))))
