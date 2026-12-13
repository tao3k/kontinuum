;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Team & Single-Machine Low-Memory Floor Residency E2E Suite
;;; (`t/integration/server/device-memory-floor-residency-redteam-e2e-test.ss`,
;;;  `RT-10..RT-14`, `REQ-DELC-11`):
;;;
;;;   Part A (Deterministic Adversarial Red-Team & 5 GiB Floor Co-Residency Gate):
;;;     - RT-10a: Untrusted `ctx` headroom-floor-vec spoofing & `exempt-critical?` blocked
;;;     - RT-10b: Zero-role `[0,0,mib]` ghost & `[1,1,mib]` hybrid allocations blocked;
;;;               live available RAM guard enforced
;;;     - RT-10c: Serialized `lease-ledger-bump-epoch!`
;;;     - RT-11a/b: Residency `hibernate!` preserves role mutex slots & rejects 0-reclaim
;;;     - RT-12a/b/c: `lazy-model-attach-ctx` fails closed on tight ceiling (no inflation),
;;;                   negative overclock delta rejected, lane-0 shed evicts `hot-pool-slabs`
;;;     - RT-13a/b: `apply-memory-envelope-policy!` clears stale cold credit & clamps watermarks
;;;     - RT-14: `UnifiedMemoryFloorGovernorEngine.` 5 GiB streaming floor, anti-pinning-deadlock
;;;              reserve, 4-stage reclamation ladder (DELC-KV condense -> overclock shed ->
;;;              cold layer-slice evict -> aux hibernate), safe streaming co-residency &
;;;              fail-closed unsafe 20 GiB rejection (ZERO OOM!)
;;;
;;;   Part B (Safe Single-Model Live Apple M2 Pro Metal OpenJEV-4B HTTP Verification):
;;;     - Boots ONLY single `OpenJEV-4B` Metal runtime (never unsafe dual-model!),
;;;       verifies live `delc_graph_kv` residency-floor telemetry (`5120 MiB`, `conserved=#t`).

(import :std/test
        :std/format
        :std/os/pid
        :std/net/http/server
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/live-suite-contract
        :tao3k/kontinuum/std/testing/live-suite-runner
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        (only-in :tao3k/kontinuum/std/lease/types
                 lease-decision-admitted?
                 lease-decision-reason
                 lease-decision-handle
                 lease-decision-diagnostics)
        (only-in :tao3k/kontinuum/std/lease/objects
                 lease-ledger-acquire!
                 lease-ledger-release!
                 lease-ledger-hibernate!
                 lease-ledger-rehydrate!
                 lease-ledger-bump-epoch!
                 lease-ledger-policy-epoch
                 lease-ledger-conserved?
                 lease-ledger-free-vector
                 lease-ledger-leased-vector
                 lease-ledger-close!)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/types
                 ResidencyGuardScopeType)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/interface
                 ResidencyGuard)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/objects
                 DesktopUnifiedMemoryPolicy.
                 make-residency-lease-ledger)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
                 SingleMachineFiveGigFloorPolicy.
                 SingleMachineCoResidencyFloorPolicy.
                 make-floor-model-spec
                 floor-admission-verdict-admitted?
                 floor-admission-verdict-reason
                 floor-admission-verdict-reclaimed-mib
                 floor-admission-verdict-reclaim-trace
                 make-memory-floor-governor
                 floor-governor-update-live-telemetry!
                 floor-governor-register-delc-slab!
                 floor-governor-register-overclock-pool!
                 floor-governor-admit-model!
                 floor-governor-release-model!
                 floor-governor-rehydrate-aux!
                 floor-governor-snapshot
                 floor-governor-close!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
                 lazy-overclock-create
                 lazy-alloc-overclock!
                 lazy-shed-overclock!
                 lazy-load-expert!
                 lazy-set-c4-rank!
                 lazy-overclock-ctx-hot-pool-slabs
                 lazy-overclock-ctx-hot-pool-slots-set!
                 lazy-overclock-ctx-hot-pool-bytes-set!
                 lazy-overclock-stat-field)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
                 lazy-model-attach-ctx)
        (only-in :tao3k/kontinuum/profiles/inference/concurrency-core
                 make-memory-envelope-desc)
        (only-in :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
                 reset-memory-governor!
                 apply-memory-envelope-policy!
                 memory-governor-rolling-cold-layers
                 memory-governor-reclaimable-cold-mb
                 memory-governor-record-reclaimable-cold-bytes!
                 evaluate-memory-pressure-level
                 memory-governor-hard-headroom-mb)
        (only-in :tao3k/kontinuum/server/http-plane/decision-head-adapter
                 start-live-decision-head-http-server!
                 live-decision-head-runtime-shutdown!))

(export live-metal-memory-floor-residency-redteam-e2e-test)

(def live-metal-memory-floor-residency-redteam-e2e-test
  (test-suite "Single-Machine Low-Memory Floor Residency & RT-10..RT-14 E2E"

    (test-case "Part A1: RT-10 & RT-11 Std.Lease + ResidencyGuard Red-Team Hardening"
      ;; Sealed Zero-Any ResidencyGuard scope contract still passes with new floor exports
      (check (element? ResidencyGuardScopeType (.@ ResidencyGuard core exports)) => #t)

      (let ((lg (make-residency-lease-ledger 32768 DesktopUnifiedMemoryPolicy.)))
        ;; RT-10a: Untrusted ctx CANNOT zero out OS headroom floor or bypass critical pressure!
        (let ((d-spoof (lease-ledger-acquire!
                         lg 'evil-spoof '(1 0 30000) #f
                         '((pressure-level . critical)
                           (exempt-critical? . #t)
                           (headroom-floor-vec . (0 0 0))))))
          (check (lease-decision-admitted? d-spoof) => #f))

        ;; Even at nominal pressure, ctx floor '(0 0 0) CANNOT weaken policy 31% (10159 MiB) reserve!
        (let ((d-floor (lease-ledger-acquire!
                         lg 'floor-breach '(1 0 25000) #f
                         '((pressure-level . nominal)
                           (headroom-floor-vec . (0 0 0))))))
          (check (lease-decision-admitted? d-floor) => #f))

        ;; RT-10b: Zero-role ghost allocation [0,0,18000] & hybrid [1,1,2000] rejected fail-closed!
        (let ((d-ghost  (lease-ledger-acquire! lg 'ghost '(0 0 18000) #f '((pressure-level . nominal))))
              (d-hybrid (lease-ledger-acquire! lg 'hybrid '(1 1 2000) #f '((pressure-level . nominal))))
              (d-live   (lease-ledger-acquire! lg 'tight-ram '(1 0 8000) #f
                                               '((pressure-level . nominal) (live-avail-mib . 12000)))))
          (check (lease-decision-admitted? d-ghost) => #f)
          (check (pair? (assq 'unattributed-residency-role (lease-decision-diagnostics d-ghost))) => #t)
          (check (lease-decision-admitted? d-hybrid) => #f)
          (check (pair? (assq 'ambiguous-multi-role-request (lease-decision-diagnostics d-hybrid))) => #t)
          ;; 12000 - 8000 = 4000 < 10159 OS reserve -> live RAM gate blocks!
          (check (lease-decision-admitted? d-live) => #f)
          (check (pair? (assq 'live-ram-headroom-breached (lease-decision-diagnostics d-live))) => #t))

        ;; RT-11a/b: Hibernating aux reclaims ONLY MiB while retaining aux slot mutex; 0-reclaim rejected!
        (let* ((d-aux (lease-ledger-acquire! lg 'aux-1 '(0 1 2048) #f '((pressure-level . nominal))))
               (h-aux (lease-decision-handle d-aux)))
          (check (lease-decision-admitted? d-aux) => #t)
          ;; Zero-reclaim hibernate rejected fail-closed
          (check (lease-ledger-hibernate! lg h-aux '(0 0 0)) => #f)
          ;; Default PlatformHeadroomPolicy hibernate reclaims 2048 MiB ONLY (retains aux=1!)
          (check (lease-ledger-hibernate! lg h-aux #f) => #t)
          (check (s64vector-ref (lease-ledger-leased-vector lg) 1) => 1)
          (check (s64vector-ref (lease-ledger-leased-vector lg) 2) => 0)
          ;; Second aux model CANNOT hijack the hibernated aux slot!
          (let ((d-aux2 (lease-ledger-acquire! lg 'aux-hijack '(0 1 1024) #f '((pressure-level . nominal)))))
            (check (lease-decision-admitted? d-aux2) => #f))
          ;; Original aux rehydrates cleanly
          (check (lease-ledger-rehydrate! lg h-aux '((pressure-level . nominal))) => #t)
          (check (s64vector-ref (lease-ledger-leased-vector lg) 2) => 2048))

        ;; RT-10c: Serialized epoch bump
        (let ((ep1 (lease-ledger-policy-epoch lg)))
          (check (lease-ledger-bump-epoch! lg) => (+ ep1 1)))

        (check (lease-ledger-conserved? lg) => #t)
        (check (lease-ledger-close! lg) => 1)
        (check (lease-ledger-conserved? lg) => #t)))

    (test-case "Part A2: RT-12 Lazy-Model Floor & Hot-Pool Sync + RT-13 Non-Sticky Governor"
      ;; RT-12a: `lazy-model-attach-ctx` fails closed when usable-bytes < floor + eb (zero silent inflation!)
      (let ((ctx-tight (lazy-model-attach-ctx #f 32 4096 32000 8 2 65536 0 (* 100 1024 1024) 4 1 2)))
        (check ctx-tight => #f))

      ;; RT-12b/c: Negative floor/delta rejected; lane-0 shed synchronously evicts hot-pool-slabs!
      (check (lazy-overclock-create 2 4 1024 8192 -1 2) => #f)
      (let ((ctx (lazy-overclock-create 2 4 1024 8192 2048 2)))
        (check (not (not ctx)) => #t)
        (check (lazy-alloc-overclock! ctx 0 -512) => 0)
        (check (lazy-alloc-overclock! ctx 0 2048) => 1)
        (check (lazy-load-expert! ctx 0 0) => 1)
        (check (lazy-load-expert! ctx 0 1) => 1)
        (lazy-set-c4-rank! ctx 0 0 10)
        (lazy-set-c4-rank! ctx 0 1 200)
        ;; Simulate 2 promoted hot-pool slabs totaling 2048 bytes (equal to lane 0 = 2048)
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs ctx) 0 (make-u8vector 1024 1))
        (vector-set! (lazy-overclock-ctx-hot-pool-slabs ctx) 1 (make-u8vector 1024 2))
        (lazy-overclock-ctx-hot-pool-slots-set! ctx 2)
        (lazy-overclock-ctx-hot-pool-bytes-set! ctx 2048)
        ;; Shed 1024 bytes from lane 0 -> MUST evict leaf rank-200 slab so hot_pool_bytes <= lane0!
        (check (lazy-shed-overclock! ctx 1024) => 1024)
        (check (lazy-overclock-stat-field ctx 5) => 1024)
        (check (lazy-overclock-stat-field ctx 29) => 1)
        (check (lazy-overclock-stat-field ctx 30) => 1024)
        (check (<= (lazy-overclock-stat-field ctx 30) (lazy-overclock-stat-field ctx 5)) => #t)
        ;; Leaf slot 1 evicted, higher-priority slot 0 preserved!
        (check (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) 1) => #f)
        (check (u8vector? (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) 0)) => #t))

      ;; RT-13a/b: Non-sticky cold credit & clamped watermarks in `apply-memory-envelope-policy!`
      (reset-memory-governor!)
      (apply-memory-envelope-policy! (make-memory-envelope-desc 'test-5g-24 5120 40 70 150 50 #t 24))
      (check (memory-governor-rolling-cold-layers) => 24)
      (memory-governor-record-reclaimable-cold-bytes! (* 1800 1024 1024))
      (check (memory-governor-reclaimable-cold-mb) => 1800)
      ;; Shrinking rolling-cold-layers 24 -> 8 MUST clear stale 1800 MiB credit immediately!
      (apply-memory-envelope-policy! (make-memory-envelope-desc 'test-5g-8 5120 40 70 150 50 #t 8))
      (check (memory-governor-rolling-cold-layers) => 8)
      (check (memory-governor-reclaimable-cold-mb) => 0)
      ;; Hard watermark was clamped from 70 (soft clamped 40->50, hard 70, crit 150->100)
      (check (memory-governor-hard-headroom-mb) => (quotient (+ (* 5120 70) 99) 100))
      (reset-memory-governor!))

    (test-case "Part A3: RT-14 Unified 5 GiB Memory-Floor Governor & Safe Co-Residency Gate"
      ;; 32 GiB Desktop Unified Memory with hard 5 GiB (5120 MiB) streaming floor
      (let ((gov (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy.
                                             live-avail-mib: 22000)))
        ;; 1. Register pinned H_spine DELC-KV (256 MiB), cold liquid DELC-KV (1024 MiB), overclock (512 MiB)
        (check (floor-governor-register-delc-slab! gov 'h-spine-root 'crystalline 256 #t #t) => #t)
        (check (floor-governor-register-delc-slab! gov 'cold-kv-a 'liquid 512 #f #f) => #t)
        (check (floor-governor-register-delc-slab! gov 'cold-kv-b 'liquid 512 #f #f) => #t)
        (check (floor-governor-register-overclock-pool! gov 'oc-leaf-pool 512 220) => #t)

        ;; Anti-pinning-deadlock: oversized pinned slab exceeding max_pinned (3840) MUST fail closed!
        (check (floor-governor-register-delc-slab! gov 'evil-huge-pin 'crystalline 3700 #t #t) => #f)

        ;; 2. Admit aux-decision (OpenJEV-4B: 1800 spine + 400 slice + 128 scratch = 2328 MiB)
        (let* ((aux-spec (make-floor-model-spec 'openjev-4b 'aux-decision 1800 400 128 2500))
               (v-aux    (floor-governor-admit-model! gov aux-spec)))
          (check (floor-admission-verdict-admitted? v-aux) => #t))

        ;; 3. Attempt unsafe full-resident 20 GiB primary -> FAIL CLOSED (zero OOM!)
        (let* ((raw-20g (make-floor-model-spec 'qwen-35b-raw 'primary 18000 2000 480 20480))
               (v-raw   (floor-governor-admit-model! gov raw-20g)))
          (check (floor-admission-verdict-admitted? v-raw) => #f)
          (check (floor-admission-verdict-reason v-raw) => 'exceeds-hard-memory-floor))

        ;; 4. Admit streaming layer-sliced primary (2000 spine + 600 slice + 256 scratch = 2856 MiB):
        ;;    Automatically fires 4-stage reclamation ladder (DELC-KV condense -> OC shed ->
        ;;    cold layer-slice evict -> aux hibernate), strictly preserving pinned H_spine (256 MiB)!
        (let* ((stream-p (make-floor-model-spec 'qwen-35b-stream 'primary 2000 600 256 20480))
               (v-p      (floor-governor-admit-model! gov stream-p))
               (snap     (floor-governor-snapshot gov)))
          (check (floor-admission-verdict-admitted? v-p) => #t)
          (check (> (floor-admission-verdict-reclaimed-mib v-p) 0) => #t)
          (check (<= (hash-get snap "resident_total_mib") 5120) => #t)
          (check (<= (hash-get snap "pinned_mib") (hash-get snap "max_pinned_mib")) => #t)
          (check (hash-get snap "delc_kv_mib") => 256) ;; pinned H_spine preserved!
          (check (> (hash-get snap "reclaim_kv_condensed_mib") 0) => #t)
          (check (> (hash-get snap "reclaim_overclock_shed_mib") 0) => #t)
          (check (> (hash-get snap "reclaim_aux_hibernated_mib") 0) => #t)
          (check (hash-get snap "conserved") => #t))

        ;; 5. Second primary rejected by single-primary mutex!
        (let* ((p2 (make-floor-model-spec 'gemma-26b-stream 'primary 1000 200 128 15360))
               (v2 (floor-governor-admit-model! gov p2)))
          (check (floor-admission-verdict-admitted? v2) => #f))

        ;; 6. Release primary -> aux rehydrates cleanly!
        (check (floor-governor-release-model! gov 'qwen-35b-stream) => #t)
        (check (floor-governor-rehydrate-aux! gov 'openjev-4b) => #t)
        (check (hash-get (floor-governor-snapshot gov) "conserved") => #t)
        (floor-governor-close! gov)
        (check (hash-get (floor-governor-snapshot gov) "resident_total_mib") => 0)
        (check (hash-get (floor-governor-snapshot gov) "conserved") => #t))

      ;; Safe Co-Residency Floor (16 GiB floor on 32 GiB host):
      ;; Admits OpenJEV-4B + streaming generator ONLY when live OS RAM has >= 31% headroom!
      (let ((cgov (make-memory-floor-governor 32768 SingleMachineCoResidencyFloorPolicy.
                                              live-avail-mib: 12000)))
        (let ((v1 (floor-governor-admit-model!
                    cgov (make-floor-model-spec 'openjev-4b 'aux-decision 1800 400 128 2500))))
          (check (floor-admission-verdict-admitted? v1) => #f) ;; 12000 - 2328 < 10159 OS reserve!
          (check (floor-admission-verdict-reason v1) => 'live-ram-headroom-breached))
        ;; Once host frees RAM to 22 GiB available, safe streaming co-residency is admitted!
        (floor-governor-update-live-telemetry! cgov 22000)
        (let ((v-a (floor-governor-admit-model!
                     cgov (make-floor-model-spec 'openjev-4b 'aux-decision 1800 400 128 2500)))
              (v-p (floor-governor-admit-model!
                     cgov (make-floor-model-spec 'gemma-26b-stream 'primary 4200 800 256 15360))))
          (check (floor-admission-verdict-admitted? v-a) => #t)
          (check (floor-admission-verdict-admitted? v-p) => #t)
          (let ((s (floor-governor-snapshot cgov)))
            (check (hash-get s "active_primaries") => 1)
            (check (hash-get s "active_aux") => 1)
            (check (hash-get s "resident_total_mib") => 7584)
            (check (<= (hash-get s "resident_total_mib") 16384) => #t)
            (check (hash-get s "conserved") => #t)))
        (floor-governor-close! cgov))
      (displayln "PART_A_MEMORY_FLOOR_REDTEAM_RT10_TO_RT14_VERIFIED_OK"))

    (test-case "Part B: Safe Single-Model Live Metal OpenJEV-4B Residency-Floor Telemetry"
      (let ((model-dir (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)))
        (if (not (and (string? model-dir) (file-exists? model-dir)))
          (displayln "SKIP_LIVE_METAL_NO_MODEL_DIR")
          (let* ((port     (fx+ 19940 (fxmodulo (getpid) 20)))
                 (base-url (format "http://127.0.0.1:%a" port)))
            (let-values (((httpd rt) (start-live-decision-head-http-server! model-dir port "q4_0" 2048)))
              (unwind-protect
                (let ((target (make-default-live-server-target base-url: base-url)))
                  (let-values (((st body _ms)
                                (live-http-request-json
                                  target "POST" "/v1/chat/completions"
                                  (hash ("model" "openjev-4b")
                                        ("epistemic_chat" #t)
                                        ("semantic_router" #t)
                                        ("domain_tag" 7701)
                                        ("enable_thinking" #f)
                                        ("max_tokens" 32)
                                        ("messages"
                                         (list (hash ("role" "user")
                                                     ("content" "Verify single-machine 5 GiB floor telemetry."))))))))
                    (check st => 200)
                    (let* ((k    (and (hash-table? body) (hash-get body "kontinuum")))
                           (delc (and (hash-table? k) (hash-get k "delc_graph_kv"))))
                      (check (hash-table? delc) => #t)
                      (check (hash-get delc "uses_1d_radix_prefix") => #f)
                      (check (hash-get delc "residency_floor_effective_mib") => 5120)
                      (check (hash-get delc "residency_floor_conserved") => #t)
                      (check (hash-get delc "residency_floor_pressure") => "nominal")
                      (check (hash-get delc "pillar6_wire_bytes") => 284)
                      (displayln "PART_B_LIVE_SINGLE_MODEL_METAL_RESIDENCY_FLOOR_OK"))))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (with-catch void (lambda () (live-decision-head-runtime-shutdown! rt)))
                  (delc-session-reset! rt))))))))))
