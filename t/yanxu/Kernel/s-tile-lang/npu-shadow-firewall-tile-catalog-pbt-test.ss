;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for:
;;;   1. `AscendCubeMachine.` (`ascend-discrete-cube`, `DiscreteCubeProfile.`)
;;;      registration, sealing, and `tile-catalog` platform-aware SRAM bounds;
;;;   2. `STileLang.` NPU Shadow Firewall (`.admit-npu-shadow-candidate`),
;;;      structural CANN 9.2 / Bare-CCE hygiene gate (0ULL UB base, blkStride=8
;;;      bank conflict, hot-path aclrtMemcpy, vnchwconv sync, reserved flag 9);
;;;   3. Zero-byte fractal layout equivalence `nZ(R, C) == zN(C, R)`;
;;;   4. Drift-cancelled 4-arm `ABBA` (`steady6_med`) timing & memcpy gate;
;;;   5. Condition-scoped append-only belief-revisable hardware knowledge ledger;
;;;   6. Constitutional Law `R2-2` GPU <-> NPU federated `tile-catalog` capsule
;;;      isolation, homogeneous NPU quiescent promotion (`0` tears, `0` reloads),
;;;      and HTTP `/v1/tile-crucible/verify-boundary` + `/federated-capsule` E2E.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .call .cc .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export npu-shadow-firewall-tile-catalog-pbt-test)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json s)
  (string->json s %json-opts))

(def npu-shadow-firewall-tile-catalog-pbt-test
  (test-suite "NPU shadow firewall tile-catalog, CANN hygiene, fractal nZ==zN, ABBA & R2-2 isolation"

    (test-case "AscendCubeMachine registration, sealing and platform-aware tile-catalog SRAM bounds"
      (check (ascend-cube-machine-sealed?) => #t)
      (check (element? MachineProfileContract AscendCubeMachine.) => #t)
      (check (eq? (resolve-machine-profile 'ascend-discrete-cube) AscendCubeMachine.) => #t)
      (check (.@ (.@ AscendCubeMachine. hardware) device-class) => "npu")
      (check (.@ (.@ AscendCubeMachine. hardware) core-sram-bytes) => 262144)
      ;; NPU tile-catalog accepts 262144 (256 KiB) and 196608 (192 KiB UB) 256B-aligned ceilings
      (let* ((npu-p (.call TileCatalogProfile. .extend
                           (.o target-platform-id: 'ascend-discrete-cube
                               max-sram-ceiling-bytes: 262144)))
             (desc  (tile-catalog-proto->desc npu-p)))
        (check (tile-catalog-desc-target-platform-id desc) => 'ascend-discrete-cube)
        (check (tile-catalog-desc-max-sram-ceiling-bytes desc) => 262144))
      ;; GPU default tile-catalog STILL rejects > 65536 fail-closed!
      (check-exception
        (tile-catalog-proto->desc
          (.call TileCatalogProfile. .extend (.o max-sram-ceiling-bytes: 65792)))
        true)
      ;; NPU tile-catalog rejects > 524288 or non-256B-aligned SRAM
      (check-exception
        (tile-catalog-proto->desc
          (.call TileCatalogProfile. .extend
                 (.o target-platform-id: 'ascend-discrete-cube
                     max-sram-ceiling-bytes: 524544)))
        true))

    (test-case "zero-byte fractal layout equivalence nZ(R, C) == zN(C, R) across all coordinates"
      (for-each
        (lambda (rc)
          (let ((rows (car rc)) (cols (cdr rc)))
            (check (.call STileLang. .fractal-nz-zn-invariant? rows cols) => #t)
            (let lp-r ((r 0))
              (when (fx< r rows)
                (let lp-c ((c 0))
                  (when (fx< c cols)
                    (check (.call STileLang. .fractal-nz-offset r c rows)
                           => (.call STileLang. .fractal-zn-offset c r rows))
                    (lp-c (fx+ c 1))))
                (lp-r (fx+ r 1))))))
        '((16 . 16) (32 . 48) (64 . 32) (48 . 64)))
      ;; Non-multiple-of-16 dimensions fail closed
      (check (.call STileLang. .fractal-nz-zn-invariant? 24 32) => #f))

    (test-case "structural CANN 9.2 / Bare-CCE CST hygiene gate blocks real NPU traps"
      ;; Clean certified 3-stage ring passes hygiene cleanly
      (let* ((sched (.call STileLang. .compose-schedule
                           double-buffer: 2 topology: 'tri-core
                           quant-dtype: 'q4_0 epilogue-vec: 'silu))
             (ast   (.call sched .emit-kernel-ast AscendPipeTileLowering. 'hyg_clean 4 32 64 64 wave-tiles: 2))
             (cert  (.call STileLang. .certify-npu-kernel ast Ascend910BPhysics. 2 'q4_0)))
        (check (.@ cert admitted?) => #t)
        (check (.@ cert hygiene-clean?) => #t))
      ;; Trap 1: hot-path aclrtMemcpy / aclrtSynchronizeStream inside __aicore__
      (let* ((bad-api `(kernel bad_api ()
                         (call-stmt aclrtMemcpy dst src (int 1024))))
             (cst     (.call STileLang. .lower-cst "ascend" bad-api))
             (rep     (c-tree-audit-npu-hygiene-report cst)))
        (check (not (null? (assq 'npu-host-api-in-device-kernel rep))) => #t))
      ;; Trap 2: 0ULL UB base pointer hazard (< 512)
      (let* ((bad-ub `(kernel bad_ub ()
                        (decl (__ubuf__ float *) x (cast (__ubuf__ float *) (int 0)))))
             (cst    (.call STileLang. .lower-cst "ascend" bad-ub))
             (rep    (c-tree-audit-npu-hygiene-report cst)))
        (check (not (null? (assq 'npu-ub-zero-base-pointer-hazard rep))) => #t))
      ;; Trap 3: 8-way UB bank conflict (blkStride = 8) & half variable shadowing
      (let* ((bad-bk `(kernel bad_bank ()
                        (decl uint blkStride (int 8))
                        (decl uint half (int 1))))
             (cst    (.call STileLang. .lower-cst "ascend" bad-bk))
             (rep    (c-tree-audit-npu-hygiene-report cst)))
        (check (not (null? (assq 'npu-ub-8way-bank-conflict rep))) => #t)
        (check (not (null? (assq 'npu-half-type-shadowing rep))) => #t))
      ;; Trap 4: vnchwconv without PIPE_V -> PIPE_S sync & reserved barrier flag 9
      (let* ((bad-vn `(kernel bad_vn ()
                        (call-stmt vnchwconv dst src (int 1))
                        (call-stmt CrossCoreSetFlag (int 2) (int 9))))
             (cst    (.call STileLang. .lower-cst "ascend" bad-vn))
             (rep    (c-tree-audit-npu-hygiene-report cst)))
        (check (not (null? (assq 'npu-vnchwconv-missing-pipe-v-to-s-sync rep))) => #t)
        (check (not (null? (assq 'npu-reserved-barrier-flag-9 rep))) => #t)))

    (test-case "4-arm ABBA drift cancellation, DVFS droop warning, memcpy gate & scoped knowledge ledger"
      ;; Linear thermal drift (+0.5 us/arm) cancels cleanly: A_base=10.0, B_base=8.0 -> speedup=1.224x
      (let ((ok-r (.call STileLang. .evaluate-abba-gate
                         (hash ("a1" '(10.0 10.0 10.0 10.0 10.0 10.0))
                               ("b1" '(8.5  8.5  8.5  8.5  8.5  8.5))
                               ("b2" '(9.0  9.0  9.0  9.0  9.0  9.0))
                               ("a2" '(11.5 11.5 11.5 11.5 11.5 11.5))
                               ("min_speedup" 1.05)
                               ("max_drift_pct" 15.0)
                               ("aclrt_memcpy_count" 0)
                               ("require_clean_l2_eviction" #t)
                               ("clean_l2_eviction_mib" 192)))))
        (check (.@ ok-r admitted?) => #t)
        (check (> (.@ ok-r speedup) 1.2) => #t))
      ;; Regression (B slower than A) fails closed
      (let ((reg-r (.call STileLang. .evaluate-abba-gate
                          (hash ("a1" 10.0) ("b1" 12.0) ("b2" 12.0) ("a2" 10.0)))))
        (check (.@ reg-r admitted?) => #f)
        (check (.@ reg-r reason) => 'abba-speedup-regression))
      ;; Hot-path aclrtMemcpy > 5 fails closed
      (let ((mc-r (.call STileLang. .evaluate-abba-gate
                         (hash ("a1" 10.0) ("b1" 8.0) ("b2" 8.0) ("a2" 10.0)
                               ("aclrt_memcpy_count" 6)))))
        (check (.@ mc-r admitted?) => #f)
        (check (.@ mc-r reason) => 'abba-hotpath-aclrt-memcpy-exceeded))
      ;; Scoped knowledge ledger: active bans op, overturned lifts ban cleanly
      (let* ((e1 (hash ("id" "F-0001") ("operator" "gemm_q4") ("status" "active")
                       ("regime" "small_tile") ("supersedes_id" #f)))
             (e2 (hash ("id" "F-0002") ("operator" "gemm_q4") ("status" "overturned")
                       ("regime" "small_tile") ("supersedes_id" "F-0001"))))
        (check (npu-knowledge-ledger-blocked? (list e1) 'gemm_q4 'small_tile) => #t)
        (check (npu-knowledge-ledger-blocked? (list e1 e2) 'gemm_q4 'small_tile) => #f)
        (check (length (.call STileLang. .resolve-knowledge-ledger (list e1 e2))) => 1)))

    (test-case "R2-2 GPU <-> NPU federated tile-catalog firewall isolation & homogeneous NPU quiescent commit"
      (let* ((act       (make-deterministic-mock-tape-actuator))
             (npu-adpt  (run-crucible-platform-adaptation!
                          FusedSparseMoeGateUpCrucible.
                          platform-spec: 'ascend-discrete-cube
                          actuator: act warmup-iters: 0 timed-iters: 1))
             (gpu-adpt  (run-crucible-platform-adaptation!
                          FusedSparseMoeGateUpCrucible.
                          platform-spec: 'macos-apple-pro
                          actuator: act warmup-iters: 0 timed-iters: 1))
             (peer-did  "did:kontinuum:ascend-peer-beta")
             (local-did "did:kontinuum:ascend-node-alpha")
             (npu-cap   (export-federated-tile-catalog-capsule
                          npu-adpt
                          sender-did:         peer-did
                          pareto-speedup-bps: 12800
                          epoch-id:           2))
             (gpu-cap   (export-federated-tile-catalog-capsule
                          gpu-adpt
                          sender-did:         peer-did
                          pareto-speedup-bps: 13500
                          epoch-id:           2))
             (npu-coord (make-quiescent-catalog-coordinator
                          initial-machine:       (load-machine-profile 'ascend-discrete-cube)
                          publish-process-wide?: #f))
             (gpu-coord (make-quiescent-catalog-coordinator
                          initial-machine:       (load-machine-profile 'macos-apple-pro)
                          publish-process-wide?: #f)))
        ;; A. GPU capsule MUST be rejected on NPU node (`R2-2`)
        (let ((r1 (validate-and-admit-federated-tile-catalog-capsule!
                    gpu-cap
                    coordinator:       npu-coord
                    local-did:         local-did
                    trusted-peer-dids: (list peer-did))))
          (check (.@ r1 admitted?) => #f)
          (check (.@ r1 outcome) => 'heterogeneous-silicon-catalog-rejected))
        ;; B. NPU capsule MUST be rejected on GPU node (`R2-2`)
        (let ((r2 (validate-and-admit-federated-tile-catalog-capsule!
                    npu-cap
                    coordinator:       gpu-coord
                    local-did:         local-did
                    trusted-peer-dids: (list peer-did))))
          (check (.@ r2 admitted?) => #f)
          (check (.@ r2 outcome) => 'heterogeneous-silicon-catalog-rejected))
        ;; C. Homogeneous NPU capsule passes BOTH 5-backend AST & NPU shadow firewall with 0 tears/reloads!
        (let ((r3 (validate-and-admit-federated-tile-catalog-capsule!
                    npu-cap
                    coordinator:       npu-coord
                    local-did:         local-did
                    trusted-peer-dids: (list peer-did))))
          (check (.@ r3 admitted?) => #t)
          (check (.@ r3 outcome) => 'committed-quiescent)
          (check (.@ r3 local-platform-id) => 'ascend-discrete-cube)
          (check (.@ r3 local-sram-ceiling-bytes) => 262144)
          (check (.@ r3 weight-reloads) => 0)
          (check (.@ r3 torn-reads) => 0))
        ;; D. HTTP `/v1/tile-crucible/verify-boundary` exposes fail-closed `npu_shadow_firewall` & `npu_abba_gate`
        (let* ((valid-edges
                 (list (hash ("sync_mode" "aic-aiv-workspace-pingpong")
                             ("prod_tier" "cold-bitplane")
                             ("cons_tier" "hot-gpu")
                             ("residency_migration" "emmu/npu-simd-bitplane-unpack")
                             ("sufficient_stat" "full-tile")
                             ("prod_cow" #f) ("cons_cow" #f)
                             ("raw_bytes" 4096) ("projected_bytes" 4096)
                             ("epistemic_min_bytes" 256) ("preserved_epistemic_bytes" 256)
                             ("num_tiles" 4) ("per_tile_us" 4.0) ("sm_contention_us" 0.0))))
               (base-req
                 (hash ("schema" +wave-boundary-spec-schema-id+)
                       ("boundary_edges" valid-edges)
                       ("npu_shadow_firewall"
                        (hash ("target_platform_id"     "ascend-discrete-cube")
                              ("max_sram_ceiling_bytes" 262144)
                              ("double_buffer"          2)
                              ("topology"               "tri-core")
                              ("quant_dtype"            "q4_0")
                              ("epilogue_vec"           "silu")))
                       ("npu_abba_gate"
                        (hash ("a1" 10.0) ("b1" 8.0) ("b2" 8.2) ("a2" 10.2)
                              ("min_speedup" 1.1))))))
          (let-values (((code _ct body)
                        (dispatch-tile-crucible-http-route
                          "POST" "/v1/tile-crucible/verify-boundary"
                          (json->string base-req))))
            (let ((j (%parse-json body)))
              (check code => 200)
              (check (hash-get j "admitted") => #t)
              (check (hash-get (hash-get j "npu_shadow_firewall") "admitted") => #t)
              (check (hash-get (hash-get j "npu_shadow_firewall") "hygiene_clean") => #t)
              (check (hash-get (hash-get j "npu_abba_gate") "admitted") => #t)))
          ;; E. HTTP rejects GPU->NPU cross-silicon shadow firewall probe with 422!
          (let* ((bad-req
                   (hash ("schema" +wave-boundary-spec-schema-id+)
                         ("boundary_edges" valid-edges)
                         ("npu_shadow_firewall"
                          (hash ("target_platform_id"     "macos-apple-pro")
                                ("max_sram_ceiling_bytes" 32768))))))
            (let-values (((code _ct body)
                          (dispatch-tile-crucible-http-route
                            "POST" "/v1/tile-crucible/verify-boundary"
                            (json->string bad-req))))
              (let ((j (%parse-json body)))
                (check code => 422)
                (check (hash-get j "admitted") => #f)
                (check (hash-get (hash-get j "npu_shadow_firewall") "reason")
                       => "heterogeneous-silicon-catalog-rejected")))))))))
