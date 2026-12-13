;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Red-Blue Adversarial Falsification & HTTP Control-Plane Test Suite
;;; for Three-Horizon Shannon Boundary Laws (`t/yanxu/Kernel/tile-crucible/shannon-wave-boundary-adversarial-test.ss`).
;;;
;;; Verifies 1-to-1 correspondence between:
;;;   - Lean 4 `ShannonBoundaryCapacityAndAntiHackingSafety.lean` (10 zero-`sorry` theorems)
;;;   - Quint `shannon_boundary_open_tuning.qnt` (10 invariants + 12 traces)
;;;   - Executable pure-Scheme `Kernel.tile-crucible` (`wave-boundary.ss`, `wave-schedule-solver.ss`, `llm-feedback.ss`)
;;;   - HTTP/1.1 `POST /v1/tile-crucible/verify-boundary` & `POST /v1/tile-crucible/adapt`

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .@ .cc .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export shannon-wave-boundary-adversarial-test)

(def %test-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%valid-edge-hash)
  (hash ("sync_mode"                 "tile-lamport-overlap")
        ("prod_tier"                 "warm-uma")
        ("cons_tier"                 "hot-gpu")
        ("residency_migration"       "emmu/zero-copy-uma-map")
        ("sufficient_stat"           "closed-set-shortlist")
        ("prod_cow"                  #f)
        ("cons_cow"                  #f)
        ("combined_sram_bytes"       16384)
        ("combined_icache_ops"       20)
        ("raw_bytes"                 65536)
        ("projected_bytes"           1024)
        ("epistemic_min_bytes"       1024)
        ("preserved_epistemic_bytes" 1024)
        ("num_tiles"                 8)
        ("per_tile_us"               4.0)
        ("sm_contention_us"          0.0)))

(def (%valid-distortion-hash)
  (hash ("batch_ulp_diff"      0)
        ("cow_ulp_diff"        0)
        ("ln_z_drift_milli"    8)
        ("risk_milli_nats"     64)
        ("ttft_regression_bps" 10050)
        ("vsync_slice_us"      1250)
        ("inflight_cmdbufs"    2)
        ("host_jitter_pct"     5)))

(def (%valid-epistemic-hash)
  (hash ("schema"                "dsl/epistemic-cut-envelope")
        ("marlin_cut_matched"    #t)
        ("marlin_grant_active"   #t)
        ("donor_rows_adopted"    256)
        ("m_cone_parallel_holes" 4)
        ("m_cone_overlap_count"  0)
        ("gqa_fold_ratio"        8)
        ("verified_entropy_bits" 320.0)
        ("elapsed_ms"            2.0)
        ("nsr_zero_dram_pct"     91.5)
        ("l3_ecm_wakeups"        1)))

(def (%make-wave-spec edges dist epist)
  (hash ("schema"              "dsl/wave-boundary-spec")
        ("boundary_edges"      edges)
        ("distortion_envelope" dist)
        ("epistemic_envelope"  epist)))

(def shannon-wave-boundary-adversarial-test
  (test-suite "Three-Horizon Shannon Boundary Laws & Red-Blue Adversarial Falsification"

    (test-case "1. Positive Blue-Team Admission: 4-State Cut Alphabet, Sufficient Statistic & GQA M-Cone Knee"
      (let* ((e-fus (hash ("sync_mode"                 "fused-in-register")
                          ("prod_tier"                 "hot-gpu")
                          ("cons_tier"                 "hot-gpu")
                          ("residency_migration"       "no-migration-needed")
                          ("sufficient_stat"           "zero-bit-elided")
                          ("prod_cow"                  #f)
                          ("cons_cow"                  #t)
                          ("combined_sram_bytes"       24576)
                          ("combined_icache_ops"       32)
                          ("raw_bytes"                 32768)
                          ("projected_bytes"           0)
                          ("epistemic_min_bytes"       512)
                          ("preserved_epistemic_bytes" 512)
                          ("num_tiles"                 4)
                          ("per_tile_us"               5.0)
                          ("sm_contention_us"          0.0)))
             (e-lap (%valid-edge-hash))
             (e-apd (let ((h (hash-copy (%valid-edge-hash))))
                      (hash-put! h "sync_mode" "anti-preempt-delayed")
                      (hash-put! h "sm_contention_us" 9.0)
                      h))
             (spec  (%make-wave-spec (list e-fus e-lap e-apd)
                                     (%valid-distortion-hash)
                                     (%valid-epistemic-hash)))
             (rcpt  (validate-and-price-wave-boundary-spec spec))
             (bled  (.@ rcpt boundary-ledger))
             (eled  (.@ rcpt epistemic-ledger)))
        (check (element? WaveBoundaryValidationReceiptContract rcpt) => #t)
        (check (.@ rcpt admitted?) => #t)
        (check (.@ rcpt reason) => 'admitted)
        (check (.@ bled edge-count) => 3)
        (check (.@ bled fused-zero-bit-edges) => 1)
        (check (.@ bled explicit-migration-edges) => 2)
        (check (.@ bled silent-cross-tier-edges) => 0)
        ;; Fused edge contributes 0 materialized bytes; remaining two project 65536B -> 1024B each
        (check (.@ bled materialized-bytes) => 2048)
        (check (.@ bled sm-contention-us) => 0.0)
        (check (> (.@ bled saved-boundary-us) 50.0) => #t)
        ;; GQA 8 x 4 holes = 32 effective rows >= 16 matrix knee!
        (check (.@ eled m-cone-effective-rows) => 32)
        (check (.@ eled matrix-knee-crossed?) => #t)
        (check (.@ eled interior-donor-hit-rows) => 256)
        (check (.@ eled vcv-bits-per-ms) => 160.0)))

    (test-case "2. Red-Team Structural Attacks: Silent Cross-Tier, CoW-x-CoW Fusion, Megakernel Overflow & Info Drop"
      ;; Attack A: Cross-tier fused-in-register -> blocked!
      (let* ((bad-xt (let ((h (hash-copy (%valid-edge-hash))))
                       (hash-put! h "sync_mode" "fused-in-register")
                       h))
             (r-xt   (validate-and-price-wave-boundary-spec
                       (%make-wave-spec (list bad-xt) (%valid-distortion-hash) #f))))
        (check (.@ r-xt admitted?) => #f)
        (check (.@ r-xt reason) => 'silent-cross-tier-edge-forbidden)
        (check (.@ (.@ r-xt boundary-ledger) silent-cross-tier-edges) => 1))

      ;; Attack B: Cross-tier without explicit emmu/* migration -> blocked!
      (let* ((bad-mig (let ((h (hash-copy (%valid-edge-hash))))
                        (hash-put! h "residency_migration" "no-migration-needed")
                        h))
             (r-mig   (validate-and-price-wave-boundary-spec
                        (%make-wave-spec (list bad-mig) (%valid-distortion-hash) #f))))
        (check (.@ r-mig admitted?) => #f)
        (check (.@ r-mig reason) => 'silent-cross-tier-edge-forbidden))

      ;; Attack C: Stateful CoW x CoW destructive fused-in-register -> blocked!
      (let* ((bad-cow (let ((h (hash-copy (%valid-edge-hash))))
                        (hash-put! h "sync_mode" "fused-in-register")
                        (hash-put! h "prod_tier" "hot-gpu")
                        (hash-put! h "cons_tier" "hot-gpu")
                        (hash-put! h "residency_migration" "no-migration-needed")
                        (hash-put! h "prod_cow" #t)
                        (hash-put! h "cons_cow" #t)
                        h))
             (r-cow   (validate-and-price-wave-boundary-spec
                        (%make-wave-spec (list bad-cow) (%valid-distortion-hash) #f))))
        (check (.@ r-cow admitted?) => #f)
        (check (.@ r-cow reason) => 'destructive-stateful-cow-fusion-forbidden))

      ;; Attack D: Megakernel SRAM (49152 > 32768) or I-cache (96 > 64) overflow -> blocked!
      (let* ((bad-mega (let ((h (hash-copy (%valid-edge-hash))))
                         (hash-put! h "sync_mode" "fused-in-register")
                         (hash-put! h "prod_tier" "hot-gpu")
                         (hash-put! h "cons_tier" "hot-gpu")
                         (hash-put! h "residency_migration" "no-migration-needed")
                         (hash-put! h "combined_sram_bytes" 49152)
                         (hash-put! h "combined_icache_ops" 96)
                         h))
             (r-mega   (validate-and-price-wave-boundary-spec
                         (%make-wave-spec (list bad-mega) (%valid-distortion-hash) #f))))
        (check (.@ r-mega admitted?) => #f)
        (check (.@ r-mega reason) => 'megakernel-codebook-ceiling-exceeded))

      ;; Attack E: Lossy truncation dropping downstream mutual information -> blocked!
      (let* ((bad-loss (let ((h (hash-copy (%valid-edge-hash))))
                         (hash-put! h "preserved_epistemic_bytes" 512)
                         h))
             (r-loss   (validate-and-price-wave-boundary-spec
                         (%make-wave-spec (list bad-loss) (%valid-distortion-hash) #f))))
        (check (.@ r-loss admitted?) => #f)
        (check (.@ r-loss reason) => 'lossy-boundary-mutual-info-dropped))

      ;; Attack F: Unmitigated concurrent SM contention without anti-preempt-delayed -> blocked!
      (let* ((bad-sm (let ((h (hash-copy (%valid-edge-hash))))
                       (hash-put! h "sm_contention_us" 7.5)
                       h))
             (r-sm   (validate-and-price-wave-boundary-spec
                       (%make-wave-spec (list bad-sm) (%valid-distortion-hash) #f))))
        (check (.@ r-sm admitted?) => #f)
        (check (.@ r-sm reason) => 'unmitigated-concurrent-sm-contention)))

    (test-case "3. Red-Team 4D Anti-Reward-Hacking & Cross-Layer Marlin / M-Cone Attacks"
      (let ((cases
              (list
                (list "batch_ulp_diff"      1     'batch-0ulp-invariance-violated)
                (list "cow_ulp_diff"        2     'cow-rollback-0ulp-violated)
                (list "ln_z_drift_milli"    25    'softcap-partition-drift-exceeded)
                (list "risk_milli_nats"     120   'conformal-risk-ceiling-exceeded)
                (list "ttft_regression_bps" 10450 'ttft-regression-sla-violated)
                (list "vsync_slice_us"      1800  'vsync-microquantum-budget-violated)
                (list "inflight_cmdbufs"    3     'vsync-microquantum-budget-violated)
                (list "host_jitter_pct"     19    'host-jitter-threshold-exceeded))))
        (for-each
          (lambda (row)
            (let* ((d (hash-copy (%valid-distortion-hash)))
                   (_ (hash-put! d (car row) (cadr row)))
                   (r (validate-and-price-wave-boundary-spec
                        (%make-wave-spec (list (%valid-edge-hash)) d #f))))
              (check (.@ r admitted?) => #f)
              (check (.@ r reason) => (caddr row))))
          cases))

      ;; Attack G: Stale Marlin cut or revoked grant with donor_rows_adopted > 0 -> blocked!
      (let* ((bad-marlin (let ((e (hash-copy (%valid-epistemic-hash))))
                           (hash-put! e "marlin_grant_active" #f)
                           e))
             (r-marlin   (validate-and-price-wave-boundary-spec
                           (%make-wave-spec (list (%valid-edge-hash))
                                            (%valid-distortion-hash)
                                            bad-marlin))))
        (check (.@ r-marlin admitted?) => #f)
        (check (.@ r-marlin reason) => 'unauthorized-or-stale-marlin-donor))

      ;; Attack H: Overlapping M-Cone causal wave -> blocked!
      (let* ((bad-mcone (let ((e (hash-copy (%valid-epistemic-hash))))
                          (hash-put! e "m_cone_overlap_count" 1)
                          e))
             (r-mcone   (validate-and-price-wave-boundary-spec
                          (%make-wave-spec (list (%valid-edge-hash))
                                           (%valid-distortion-hash)
                                           bad-mcone))))
        (check (.@ r-mcone admitted?) => #f)
        (check (.@ r-mcone reason) => 'overlapping-m-cone-causal-race))

      ;; Law 2 / Thm 5: Non-converging exhaust (verified_entropy_bits == 0) yields VCV == 0.0!
      (let* ((zero-ep (let ((e (hash-copy (%valid-epistemic-hash))))
                        (hash-put! e "verified_entropy_bits" 0.0)
                        e))
             (r-zero  (validate-and-price-wave-boundary-spec
                        (%make-wave-spec (list (%valid-edge-hash))
                                         (%valid-distortion-hash)
                                         zero-ep))))
        (check (.@ r-zero admitted?) => #t)
        (check (.@ (.@ r-zero epistemic-ledger) vcv-bits-per-ms) => 0.0)))

    (test-case "4. Closed-Loop Unified `crucible/llm-feedback` & HTTP `/v1/tile-crucible/verify-boundary` Integration"
      (let* ((coord    (make-quiescent-catalog-coordinator
                         initial-machine: (load-machine-profile 'macos-apple-pro)
                         publish-process-wide?: #f))
             (ok-spec  (%make-wave-spec (list (%valid-edge-hash))
                                        (%valid-distortion-hash)
                                        (%valid-epistemic-hash)))
             (bad-spec (let ((d (hash-copy (%valid-distortion-hash))))
                         (hash-put! d "ln_z_drift_milli" 35)
                         (%make-wave-spec (list (%valid-edge-hash)) d (%valid-epistemic-hash)))))
        ;; 4a. HTTP verify-boundary returns 200 on valid spec and 422 on reward-hacking spec
        (let-values (((c-ok ct-ok b-ok)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string ok-spec)
                        coordinator: coord))
                     ((c-bad _ct-bad b-bad)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string bad-spec)
                        coordinator: coord)))
          (check c-ok => 200)
          (check (string=? ct-ok "application/json") => #t)
          (let ((j-ok (string->json b-ok %test-json-opts)))
            (check (hash-get j-ok "ok") => #t)
            (check (hash-get j-ok "admitted") => #t)
            (check (hash-table? (hash-get j-ok "boundary_ledger")) => #t)
            (check (hash-table? (hash-get j-ok "epistemic_ledger")) => #t))
          (check c-bad => 422)
          (let ((j-bad (string->json b-bad %test-json-opts)))
            (check (hash-get j-bad "ok") => #f)
            (check (string=? (hash-get j-bad "reason") "softcap-partition-drift-exceeded") => #t)))

        ;; 4b. HTTP adapt rejects reward-hacking wave_boundary_spec before hotswap (422),
        ;; and admits valid wave_boundary_spec with unified `"crucible/llm-feedback"` (200)!
        (let-values (((c-rej _ct1 _b1)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/adapt"
                        (json->string (hash ("preset" "fused-rope-shortlist")
                                            ("actuator_mode" "mock")
                                            ("wave_boundary_spec" bad-spec)))
                        coordinator: coord))
                     ((c-adm _ct2 b-adm)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/adapt"
                        (json->string (hash ("preset" "fused-rope-shortlist")
                                            ("actuator_mode" "mock")
                                            ("wave_boundary_spec" ok-spec)))
                        coordinator: coord)))
          (check c-rej => 422)
          (check c-adm => 200)
          (let* ((j-adm (string->json b-adm %test-json-opts))
                 (fb-ht (hash-get j-adm "llm_feedback")))
            (check (string=? (hash-get fb-ht "schema") "crucible/llm-feedback") => #t)
            (check (hash-table? (hash-get fb-ht "boundary_ledger")) => #t)
            (check (hash-table? (hash-get fb-ht "epistemic_ledger")) => #t)
            (check (hash-get (hash-get fb-ht "epistemic_ledger") "interior_donor_hit_rows") => 256)))))

    (test-case "5. WaveScheduleSolver. Finite-Choice Co-Scheduling, 4 MiB SLC Spill & 6.5 us SM Thrash Crossover"
      ;; 5a. Linear DPS concurrency disjointness (shared `x_in` read-only permitted; overlapping write blocked)
      (check (wave-dps-ranges-hazard-free?
               '((0 . 8192) (8192 . 65536)) '((81920 . 4096))
               '((0 . 8192) (86016 . 16384)) '((102400 . 2048)))
             => #t)
      (check (wave-dps-ranges-hazard-free?
               '((0 . 8192)) '((81920 . 4096))
               '((0 . 8192)) '((83968 . 2048)))
             => #f)

      ;; 5b. 512-dim DefaultDecodeSubgraphWaveSpec.: fused-direct wins; tiny DRAM-bound aux (< 6.5 us)
      ;; chooses serial-aux (2.4 us launch < 6.5 us SM contention), whereas compute-overlapped / >4 MiB
      ;; SLC wave (B=64, shortlist-k=2048) hides Aux DRAM fetch under TensorCore compute & deduplicates
      ;; `x_in` cold-DRAM re-read, switching deterministically to co-schedule-aux!
      (let* ((p-small (.call WaveScheduleSolver. .solve-wave-plan DefaultDecodeSubgraphWaveSpec.))
             (heavy-w (.cc DefaultDecodeSubgraphWaveSpec.
                        batch-m: 64 dim-in: 4096 dim-mid: 4096 dim-out: 16384
                        shortlist-k: 2048 aux-dim-out: 512))
             (p-heavy (.call WaveScheduleSolver. .solve-wave-plan heavy-w)))
        (check (element? WaveSchedulePlanContract p-small) => #t)
        (check (.@ p-small admitted?) => #t)
        (check (.@ p-small winner-main-topology) => 'fused-direct)
        (check (.@ p-small winner-aux-schedule) => 'serial-aux)
        (check (.@ p-small slc-spilled?) => #f)
        (check (< (.@ p-small winner-wave-us) (.@ p-small split-serial-baseline-us)) => #t)
        (check (element? WaveSchedulePlanContract p-heavy) => #t)
        (check (.@ p-heavy winner-main-topology) => 'fused-direct)
        (check (.@ p-heavy winner-aux-schedule) => 'co-schedule-aux)
        (check (> (.@ p-heavy co-schedule-net-gain-us) 0.0) => #t))

      ;; 5c. 4096-dim / 152K-vocab unfused 2-stage wave crosses 4 MiB SLC relay spill threshold
      (let* ((mega-w (.cc DefaultDecodeSubgraphWaveSpec.
                       fused-op: #f batch-m: 512 dim-in: 4096 dim-mid: 4096
                       dim-out: 152064 shortlist-k: 64 slc-bytes: 4194304))
             (p-mega (solve-wave-schedule-plan mega-w fused-algebraically-valid?: #f)))
        (check (.@ p-mega admitted?) => #t)
        (check (.@ p-mega winner-main-topology) => 'split-2stage)
        (check (.@ p-mega slc-spilled?) => #t))

      ;; 5d. SparseMoeGateUpDownWaveSpec. (> 32 KiB SRAM & cross-tier) & RecurrentGdnCowEvolutionWaveSpec. (CoW x CoW)
      ;; reject destructive fused-direct & co-schedule-aux fail-closed!
      (let ((p-moe (solve-wave-schedule-plan SparseMoeGateUpDownWaveSpec.))
            (p-gdn (solve-wave-schedule-plan RecurrentGdnCowEvolutionWaveSpec.)))
        (check (.@ p-moe winner-main-topology) => 'split-2stage)
        (check (.@ p-moe winner-aux-schedule) => 'serial-aux)
        (check (.@ p-gdn winner-main-topology) => 'split-2stage)
        (check (.@ p-gdn winner-aux-schedule) => 'serial-aux)
        (let ((gdn-fus (list-ref (.@ p-gdn candidates) 2)))
          (check (.@ gdn-fus admitted?) => #f)
          (check (.@ gdn-fus reason) => 'destructive-stateful-cow-fusion-forbidden))))

    (test-case "6. Second-Order Red-Blue Closures: R2-2 Cross-Node Failover & R2-5 DVFS-Normalized Roofline Drift"
      ;; R2-2: Homogeneous Audit0ULP `memcmp == 0` vs. Heterogeneous Tier-C Margin-Witness + 4D Envelope
      (let ((r-homo-ok  (validate-cross-node-failover-witness
                          (hash ("same_silicon_backend" #t)
                                ("replayed_tail_tokens" 9)
                                ("memcmp_diff_bytes"    0))))
            (r-homo-bad (validate-cross-node-failover-witness
                          (hash ("same_silicon_backend" #t)
                                ("replayed_tail_tokens" 9)
                                ("memcmp_diff_bytes"    4))))
            (r-het-ok   (validate-cross-node-failover-witness
                          (hash ("same_silicon_backend" #f)
                                ("replayed_tail_tokens" 11)
                                ("memcmp_diff_bytes"    16)
                                ("logit_margin_milli"   35)
                                ("hw_eps_milli"         8)
                                ("ln_z_drift_milli"     12)
                                ("risk_milli_nats"      72))))
            (r-het-tie  (validate-cross-node-failover-witness
                          (hash ("same_silicon_backend" #f)
                                ("replayed_tail_tokens" 11)
                                ("memcmp_diff_bytes"    16)
                                ("logit_margin_milli"   10)
                                ("hw_eps_milli"         8)
                                ("tie_reanchored"       #f)
                                ("ln_z_drift_milli"     12)
                                ("risk_milli_nats"      72)))))
        (check (element? CrossNodeFailoverReceiptContract r-homo-ok) => #t)
        (check (.@ r-homo-ok admitted?) => #t)
        (check (.@ r-homo-ok consistency-tier) => 'homogeneous-audit-0ulp)
        (check (.@ r-homo-ok bitwise-exact?) => #t)
        (check (.@ r-homo-bad admitted?) => #f)
        (check (.@ r-homo-bad reason) => 'homogeneous-memcmp-0ulp-violated)
        (check (.@ r-het-ok admitted?) => #t)
        (check (.@ r-het-ok consistency-tier) => 'heterogeneous-tier-c-envelope)
        (check (.@ r-het-tie admitted?) => #f)
        (check (.@ r-het-tie reason) => 'heterogeneous-unanchored-tie-margin-flip))

      ;; R2-5: Pure SoC DVFS `0.75x` clock throttle (`400 us` vs `300 us` at `7500 bps` clock)
      ;; normalizes to `10000 bps < 11500 bps` (0 false positive!), while structural `1.25x`
      ;; slowdown (`500 us` at `7500 bps` clock) scores `12500 bps >= 11500 bps`!
      (check (compute-normalized-roofline-drift-bps 400 300 clock-ratio-bps: 7500) => 10000)
      (check (compute-normalized-roofline-drift-bps 500 300 clock-ratio-bps: 7500) => 12500))))
