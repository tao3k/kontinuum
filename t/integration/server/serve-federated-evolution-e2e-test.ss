;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 30 Production Integration Suite (`serve-federated-evolution-e2e-test.ss`):
;;;   1. Production `build-live-server-cadence-orchestrator` + Real C11 KV Arena:
;;;      - Dynamic `'kv-paged` DRAM cap scaling (`c-kont-arena-set-dram-pool-config`)
;;;        and idle trim (`c-kont-arena-trim-dram-pool`) from live host headroom.
;;;      - Immediate fail-closed emergency yield under `host-pressure = 2` and
;;;        total N-lane actuator budget conservation (`Lean 4 Theorems 6 & 7`).
;;;   2. Dual-Instance Encrypted mTLS Federated Convergence & Lineage Warm-Start:
;;;      - Two live `server-state` + `serve-ensemble-handle` nodes coupled over
;;;        real Ed25519/UCAN mTLS `ensemble-actor-host`s.
;;;      - Single-bit tampered Byzantine proposal rejected & quarantined fail-closed.
;;;      - Node A evolves & confirms a `'kv-paged = 40%` 5-lane strategy, saves
;;;        lineage JSON, and broadcasts sealed FNV-64 over mTLS to Node B.
;;;      - Node B shadow-evaluates & promotes Node A's strategy, automatically
;;;        doubling Node B's live C11 KV Arena DRAM cap (`51 -> 102` blocks)!
;;;      - Node A restart warm-starts cleanly from persisted JSON lineage.
;;;   3. Production `start-live-server-cadence-evolution!` + `live-pareto-kdt-observe-wave!`
;;;      + `/metrics` JSON exposition + idempotent zero-leak teardown (`Lean 4 Thm 4`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/string/utf8
        :std/net/address
        :std/sync/atomic
        :std/sync/completion
        :std/time/time
        :std/actor
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/speculative-plane/self-spec-core
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/bridge
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap)

(export live-serve-federated-evolution-e2e-test)

(def %p30-pass (string->utf8 "kontinuum-p30-live-serve-fed-pass"))

(def (%make-live-test-state name arena-blocks kv-bytes)
  (let* ((m     (c-kont-model-create 2 64 2 1 128 32 4 3030))
         (arena (emmu-arena-create arena-blocks kv-bytes))
         (eng   (c-kont-engine-create "cpu" m arena 4 64))
         (bctx  (c-kont-batch-ctx-create m 4 64))
         (radix (radix-create arena 16))
         (st    (make-server-state
                  name m m '#() arena eng bctx bctx radix
                  8 256 arena-blocks kv-bytes 16 64
                  (make-hash-table) (make-hash-table)
                  (make-live-fact-store) (create-graph-kv-store) #f
                  (make-completion-fifo-gate 'p30-q) #f '()
                  (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  "audit" "metal-native" #t 1
                  '() '() (make-atomic-fxbox 0) #f -1 #f
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st arena eng bctx radix m)))

(def (%destroy-live-test-state! arena eng bctx radix m)
  (check (emmu-arena-live-blocks arena) => 0)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! arena)
  (c-kont-model-destroy m))

(def (%make-mtls-node root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p30-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def live-serve-federated-evolution-e2e-test
  (test-suite "Phase 30: Production Serve Open-Cadence Evolution, KV-DRAM Scaling & mTLS Federation"
    (test-case "1. Real C11 KV Arena DRAM Cap Scaling, Critical-Pressure Yield & N-Lane Budget Conservation"
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "node-solo" 64 4096)))
        (let* ((mib     1048576)
               (h-avail (* 32 mib))
               (h-press 0))
          (dynamic-wind
            void
            (lambda ()
            ;; Verify pure N-lane actuator conservation even under over-100% duplicate requests (Lean Thm 7)
            (let* ((seen-bytes (box 0))
                   (mk-spy (lambda (lid)
                             (.mix (.o lane-id: lid
                                       .actuate!:
                                         (lambda ((b : :integer) _p)
                                           (set-box! seen-bytes (+ (unbox seen-bytes) b))
                                           b))
                                   LaneActuatorProto.)))
                   (lw '((lane-a . 70) (lane-b . 70))))
              (dispatch-named-lane-actuators!
                (list (mk-spy 'lane-a) (mk-spy 'lane-b)) lw 10000 0)
              (check (<= (unbox seen-bytes) 10000) => #t)
              (set-box! seen-bytes 0)
              (dispatch-named-lane-actuators!
                (list (mk-spy 'lane-a) (mk-spy 'lane-b)) lw 10000 2)
              (check (unbox seen-bytes) => 0))

            ;; Insert 4 real C11 COW blocks into `radix` and drop sequence ownership so ONLY `radix` retains them!
            (let ((seq (emmu-seq-create arena 8)))
              (let lp ((i 0))
                (when (fx< i 4)
                  (let ((bid (emmu-seq-append-new-block! seq)))
                    (check (fx>= bid 0) => #t)
                    (check (radix-insert! radix (+ 1001 i) bid 1000) => 1))
                  (lp (fx+ i 1))))
              (emmu-seq-release-all! seq))
            (check (radix-live-entries radix) => 4)
            (check (emmu-arena-live-blocks arena) => 4)

            ;; Live production bootstrap wired to ALL 3 real physical subsystems
            ;; (`kv-paged` C11 KV DRAM + `cow-prefix` C11 Radix LRU + `spec-tree` live window!)
            (let-values (((orch _ctrl)
                          (build-live-server-cadence-orchestrator
                            st #f
                            cadence-waves: 4
                            actuator-every: 1
                            reserve-bytes: (* 4 mib)
                            kv-min-blocks: 4
                            kv-max-blocks: 512
                            radix-bytes-per-entry: 16384
                            radix-min-entries: 0
                            radix-max-entries: 256
                            spec-bytes-per-token: 8192
                            spec-min-window: 1
                            spec-max-window: 15
                            on-spec-window-update!: set-self-spec-window-cap!
                            usable-bytes-fn: (lambda () (* 48 mib))
                            floor-bytes-fn:  (lambda () (* 8 mib))
                            probe-fn:        (lambda () (values h-avail h-press)))))
              (dynamic-wind
                void
                (lambda ()
                  ;; Abundant headroom (28 MiB -> kv-paged=512, cow-prefix retains all 4, spec-tree=15!)
                  (.call orch .observe-wave! 4 8000)
                  (let* ((snap (hash-get (hash-get (.call orch .telemetry-snapshot) "stages")
                                         "host-lane-actuators"))
                         (acts (hash-get snap "actuators"))
                         (kv   (hash-get acts "kv-paged"))
                         (rx   (hash-get acts "cow-prefix"))
                         (sp   (hash-get acts "spec-tree")))
                    (check (hash-get snap "safe_headroom_bytes") => (* 28 mib))
                    (check (hash-get kv "dram_cap_blocks") => 512)
                    (check (>= (hash-get kv "actuate_count") 1) => #t)
                    (check (>= (hash-get rx "target_entries") 4) => #t)
                    (check (radix-live-entries radix) => 4)
                    (check (hash-get sp "spec_window_cap") => 15)
                    (check (self-spec-window) => 15))
                  ;; Tight headroom (h-avail=5 MiB, reserve=4 MiB -> safe=1 MiB -> kv-paged=51 blocks)
                  (set! h-avail (* 5 mib))
                  (.call orch .observe-wave! 4 8000)
                  (let* ((snap (hash-get (hash-get (.call orch .telemetry-snapshot) "stages")
                                         "host-lane-actuators"))
                         (kv   (hash-get (hash-get snap "actuators") "kv-paged")))
                    (check (hash-get snap "safe_headroom_bytes") => (* 1 mib))
                    (check (hash-get kv "dram_cap_blocks") => 51)
                    (check (>= (hash-get kv "trim_count") 1) => #t))
                  ;; Critical host pressure (level=2) -> ALL 3 physical actuators yield simultaneously:
                  ;; `kv-paged` -> 4 blocks + trim, `cow-prefix` -> evicts all 4 C11 Radix blocks back to arena,
                  ;; `spec-tree` -> collapses live `self-spec-window` to 1!
                  (set! h-press 2)
                  (.call orch .observe-wave! 4 8000)
                  (let* ((snap (hash-get (hash-get (.call orch .telemetry-snapshot) "stages")
                                         "host-lane-actuators"))
                         (acts (hash-get snap "actuators"))
                         (kv   (hash-get acts "kv-paged"))
                         (rx   (hash-get acts "cow-prefix"))
                         (sp   (hash-get acts "spec-tree")))
                    (check (hash-get snap "safe_headroom_bytes") => 0)
                    (check (hash-get kv "dram_cap_blocks") => 4)
                    (check (>= (hash-get kv "trim_count") 2) => #t)
                    (check (hash-get rx "target_entries") => 0)
                    (check (hash-get rx "evicted_total") => 4)
                    (check (radix-live-entries radix) => 0)
                    (check (emmu-arena-live-blocks arena) => 0)
                    (check (hash-get sp "spec_window_cap") => 1)
                    (check (self-spec-window) => 1)
                    (check (>= (hash-get sp "collapse_count") 1) => #t)))
                (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (%destroy-live-test-state! arena eng bctx radix m))))))

    (test-case "2. Dual-Instance Live Serve Encrypted mTLS Convergence, KV-Cap Doubling & Lineage Warm-Start"
      (let* ((tmp-dir (path-expand (string-append "kont-p30-e2e-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (lin-a   (path-expand "node-a-lineage.json" tmp-dir))
             (expire  (+ (current-time-seconds) 3600))
             (rks     (make-memory-keystore %p30-pass))
             (rdid    (Keystore-generate-key! rks))
             (rcap    (open-capability-context ":memory:" rks))
             (mib     1048576)
             (ep-now  100))
        (create-directory* tmp-dir)
        (let-values (((st-a arena-a eng-a bctx-a radix-a m-a) (%make-live-test-state "serve-a" 64 4096))
                     ((st-b arena-b eng-b bctx-b radix-b m-b) (%make-live-test-state "serve-b" 64 4096)))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((ks-a cap-a did-a host-a) (%make-mtls-node rcap rdid expire))
                           ((ks-b cap-b did-b host-b) (%make-mtls-node rcap rdid expire)))
                (let* ((addr-b   (ensemble-host-listen! host-b (InetAddress localhost4 0)))
                       (inbox-a  (new-federated-strategy-inbox did-a 5))
                       (inbox-b  (new-federated-strategy-inbox did-b 5))
                       (rx-win-c (make-completion 'p30-rx-win))
                       (rx-bad-c (make-completion 'p30-rx-bad))
                       (act-b    (spawn-federated-strategy-gossip-actor!
                                   host-b "fed-strategy-gossip" inbox-b
                                   (lambda (prop ok?)
                                     (cond
                                      ((and ok? (eq? (federated-strategy-proposal-strategy-name prop) 'kv-boost-40pct))
                                       (completion-try-post! rx-win-c #t))
                                      ((not ok?)
                                       (completion-try-post! rx-bad-c #t))))))
                       (_conn    (ensemble-host-connect! host-a did-b (list addr-b)))
                       (peer-d   (LocalActor (current-thread)))
                       (ens-a    (make-serve-ensemble-handle did-a "local-a" "engine-a" ks-a cap-a host-a peer-d inbox-a #f))
                       (ens-b    (make-serve-ensemble-handle did-b (address->string addr-b) "engine-b" ks-b cap-b host-b peer-d inbox-b act-b)))
                (let-values (((orch-a _ctrl-a)
                              (build-live-server-cadence-orchestrator
                                st-a ens-a
                                cadence-waves: 2
                                actuator-every: 1
                                lineage-path: lin-a
                                reserve-bytes: (* 4 mib)
                                kv-min-blocks: 4
                                kv-max-blocks: 512
                                usable-bytes-fn: (lambda () (* 48 mib))
                                floor-bytes-fn:  (lambda () (* 8 mib))
                                probe-fn:        (lambda () (values (* 7 mib) 0))
                                ;; ZERO static peer DIDs! Relies 100% on dynamic `ensemble-host-connected-peer-dids`!
                                peer-dids:       '()
                                epoch-fn:        (lambda () ep-now)
                                gossip-every:    1))
                             ((orch-b _ctrl-b)
                              (build-live-server-cadence-orchestrator
                                st-b ens-b
                                cadence-waves: 2
                                actuator-every: 1
                                reserve-bytes: (* 4 mib)
                                kv-min-blocks: 4
                                kv-max-blocks: 512
                                usable-bytes-fn: (lambda () (* 48 mib))
                                floor-bytes-fn:  (lambda () (* 8 mib))
                                probe-fn:        (lambda () (values (* 7 mib) 0))
                                mutators:        '()
                                epoch-fn:        (lambda () ep-now))))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; Dynamic zero-config connected-peer discovery automatically sees Node B!
                      (check (ensemble-host-connected-peer-dids host-a) => (list did-b))
                      ;; Both servers expose `federated-inbox-observer` & `federated-strategy-gossip`!
                      (check (not (not (.call orch-a .find-stage 'federated-inbox-observer))) => #t)
                      (check (not (not (.call orch-a .find-stage 'federated-strategy-gossip))) => #t)
                      (check (not (not (.call orch-b .find-stage 'federated-inbox-observer))) => #t)
                      (check (not (not (.call orch-b .find-stage 'federated-strategy-gossip))) => #t)

                      ;; Baseline on Node B: safe headroom = 7 - 4 = 3 MiB, kv-paged = 20% -> 614 KiB -> 153 blocks
                      (.call orch-b .observe-wave! 4 10000)
                      (let* ((sb0 (hash-get (hash-get (.call orch-b .telemetry-snapshot) "stages")
                                            "host-lane-actuators"))
                             (kb0 (hash-get (hash-get sb0 "actuators") "kv-paged")))
                        (check (hash-get kb0 "dram_cap_blocks") => 153))

                      ;; Inject a single-bit tampered Byzantine proposal over real mTLS -> MUST reject & quarantine!
                      (let* ((bad-s (.mix (.o name: 'byzantine-kv-poison
                                              lane-weights: '((amx-pretrans . 20) (spec-tree . 10)
                                                              (cow-prefix . 10) (lookahead-ring . 10)
                                                              (kv-paged . 50))
                                              cooldown-epochs: 4
                                              host-reserve-bytes: (* 5 mib)
                                              predicted-tok-s: 9999999
                                              predicted-host-avail-bytes: (* 7 mib)
                                              ulp0-clean?: #t)
                                          OverclockStrategyCandidate.))
                             (ok-p  (seal-federated-strategy-proposal did-a ep-now bad-s 9999999))
                             (tam-p (make-federated-strategy-proposal
                                      did-a ep-now 'byzantine-kv-poison
                                      (federated-strategy-proposal-lane-weights ok-p)
                                      4 (* 5 mib) 9999999 #t
                                      (bitwise-xor (federated-strategy-proposal-payload-fnv64 ok-p) 1))))
                        (publish-federated-strategy-over-mesh! host-a (list did-b) "fed-strategy-gossip" tam-p)
                        (check (completion-wait! rx-bad-c) => #t)
                        (check (hash-get (inbox-stats inbox-b) "quarantine_count") => 1))

                      ;; Node A evolves & confirms a 5-lane strategy boosting `kv-paged` 20% -> 40% (`reserve = 5 MiB`)!
                      (let ((win-a (.mix (.o name: 'kv-boost-40pct
                                             lane-weights: '((amx-pretrans . 25) (spec-tree . 10)
                                                             (cow-prefix . 15) (lookahead-ring . 10)
                                                             (kv-paged . 40))
                                             cooldown-epochs: 4
                                             host-reserve-bytes: (* 5 mib)
                                             predicted-tok-s: 999999
                                             predicted-host-avail-bytes: (* 7 mib)
                                             ulp0-clean?: #t)
                                         OverclockStrategyCandidate.)))
                        (.call orch-a .observe-wave! 4 8000)
                        (.call orch-a .observe-wave! 4 8000 (list win-a))
                        (.call orch-a .observe-wave! 4 8000)
                        (.call orch-a .observe-wave! 4 8000))
                      ;; Wait for authenticated encrypted mTLS delivery onto Node B's inbox!
                      (check (completion-wait! rx-win-c) => #t)
                      (check (file-exists? lin-a) => #t)

                      ;; Node B shadow-evaluates & promotes `kv-boost-40pct` (exact 40% preserved!):
                      ;; safe headroom is `7 - 5 = 2 MiB` -> `2 MiB * 40% / 4096 = 204` blocks (> 153 baseline)!
                      (.call orch-b .observe-wave! 4 10000)
                      (.call orch-b .observe-wave! 4 9000)
                      (let* ((st-b-snap (hash-get (.call orch-b .telemetry-snapshot) "stages"))
                             (evo-b     (hash-get st-b-snap "self-evolution"))
                             (act-b-sn  (hash-get st-b-snap "host-lane-actuators"))
                             (kv-b      (hash-get (hash-get act-b-sn "actuators") "kv-paged")))
                        (check (hash-get (hash-get evo-b "active_strategy") "name") => "kv-boost-40pct")
                        (check (hash-get kv-b "dram_cap_blocks") => 204))

                      ;; Simulate Node A restart: warm-start from `lin-a` restores `kv-boost-40pct` immediately!
                      (let-values (((orch-a2 _ctrl-a2)
                                    (build-live-server-cadence-orchestrator
                                      st-a #f
                                      cadence-waves: 2
                                      lineage-path: lin-a
                                      reserve-bytes: (* 4 mib)
                                      usable-bytes-fn: (lambda () (* 48 mib))
                                      floor-bytes-fn:  (lambda () (* 8 mib))
                                      probe-fn:        (lambda () (values (* 7 mib) 0)))))
                        (dynamic-wind
                          void
                          (lambda ()
                            (let ((evo-a2 (hash-get (hash-get (.call orch-a2 .telemetry-snapshot) "stages")
                                                    "self-evolution")))
                              (check (hash-get evo-a2 "warm_started") => #t)
                              (check (hash-get (hash-get evo-a2 "active_strategy") "name") => "kv-boost-40pct")))
                          (lambda () (.call orch-a2 .shutdown!)))))
                    (lambda ()
                      (.call orch-a .shutdown!)
                      (.call orch-b .shutdown!)
                      (stop-federated-strategy-gossip-actor! act-b)
                      (with-catch void (lambda () (ensemble-host-close! host-a)))
                      (with-catch void (lambda () (ensemble-host-close! host-b)))))))))
            (lambda ()
              (%destroy-live-test-state! arena-a eng-a bctx-a radix-a m-a)
              (%destroy-live-test-state! arena-b eng-b bctx-b radix-b m-b)
              (with-catch void (lambda () (when (file-exists? lin-a) (delete-file lin-a))))
              (with-catch void (lambda () (delete-directory tmp-dir))))))))

    (test-case "3. Production `start-live-server-cadence-evolution!` + Live `/metrics` + Idempotent Teardown"
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "serve-live-metrics" 64 4096)))
        (install-live-pareto-kdt-governor! "metal" #f)
        (dynamic-wind
          void
          (lambda ()
            (let ((orch (start-live-server-cadence-evolution! st #f)))
              (check (not (not orch)) => #t)
              (check (self-evolution-controller? (live-server-evolution-controller)) => #t)
              ;; Live decode wave ticks through `Pareto-KDT` -> `CadenceOrchestratorProto.` -> HTTP `/metrics`!
              (live-pareto-kdt-observe-wave! 4 8000)
              (live-pareto-kdt-observe-wave! 4 8000)
              (let* ((http-metrics (build-metrics-payload st))
                     (payload      (hash-get http-metrics "adr74_overclock"))
                     (stages       (hash-get payload "stages"))
                     (wm           (hash-get stages "wave-meter"))
                     (evo          (hash-get stages "self-evolution"))
                     (acts         (hash-get stages "host-lane-actuators"))
                     (act-map      (hash-get acts "actuators"))
                     (kv-act       (hash-get act-map "kv-paged"))
                     (rx-act       (hash-get act-map "cow-prefix"))
                     (sp-act       (hash-get act-map "spec-tree")))
                (check (hash-get payload "enabled") => #t)
                (check (hash-get payload "stage_count") => 3)
                (check (hash-get wm "total_waves") => 2)
                (check (hash-table? evo) => #t)
                (check (>= (hash-get acts "dispatch_count") 2) => #t)
                (check (>= (hash-get kv-act "actuate_count") 2) => #t)
                (check (>= (hash-get rx-act "actuate_count") 2) => #t)
                (check (>= (hash-get sp-act "actuate_count") 2) => #t)))
            ;; Double idempotent teardown leaves zero dangling hooks or controllers (Lean Thm 4)!
            (shutdown-live-server-cadence-evolution!)
            (shutdown-live-server-cadence-evolution!)
            (check (live-cadence-orchestrator) => #f)
            (check (live-server-evolution-controller) => #f)
            (check (hash-get (hash-get (build-metrics-payload st) "adr74_overclock") "enabled") => #f))
          (lambda ()
            (shutdown-live-server-cadence-evolution!)
            (shutdown-live-pareto-kdt-governor!)
            (%destroy-live-test-state! arena eng bctx radix m)))))

    (test-case "4. Workload-Adaptive Closed-Loop Tri-Subsystem Feedback Mutator (Lean 4 Thm 40)"
      ;; Pure sum-preserving & floor-preserving shift invariants
      (let* ((base '((amx-pretrans . 35) (spec-tree . 15) (cow-prefix . 20)
                     (lookahead-ring . 10) (kv-paged . 20)))
             (s1   (shift-lane-weight-conserving base 'amx-pretrans 'kv-paged 12 5))
             (s2   (shift-lane-weight-conserving '((a . 8) (b . 92)) 'a 'b 12 5))
             (s3   (shift-lane-weight-conserving '((a . 5) (b . 95)) 'a 'b 12 5)))
        (check (apply + (map cdr s1)) => 100)
        (check (cdr (assq 'amx-pretrans s1)) => 23)
        (check (cdr (assq 'kv-paged s1)) => 32)
        (check (cdr (assq 'a s2)) => 5)
        (check (cdr (assq 'b s2)) => 95)
        (check (equal? s3 '((a . 5) (b . 95))) => #t))

      ;; Live closed-loop self-evolution: real KV DRAM miss pressure automatically shifts
      ;; 12% into `'kv-paged` (`20% -> 32%`) and expands live C11 KV Arena DRAM cap (`153 -> 245` blocks)
      ;; with ZERO manual candidate injection!
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "serve-workload-fb" 64 4096)))
        (let* ((mib       1048576)
               (metrics-b (box (hash ("kv_dram_hits" 2) ("kv_dram_misses" 25)
                                     ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                     ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)))))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              kv-min-blocks: 4
                              kv-max-blocks: 512
                              spec-bytes-per-token: 32768
                              spec-min-window: 1
                              spec-max-window: 15
                              on-spec-window-update!: set-self-spec-window-cap!
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: (lambda () (unbox metrics-b))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Wave 1: baseline `kv-paged = 20%` of `3 MiB` -> `153` blocks
                    (.call orch .observe-wave! 4 8000)
                    (let* ((st1 (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (kv1 (hash-get (hash-get (hash-get st1 "host-lane-actuators") "actuators") "kv-paged")))
                      (check (hash-get kv1 "dram_cap_blocks") => 153))
                    ;; Wave 2: cadence fires -> `kv-dram-pressure-boost` promotes `kv-paged = 32%`
                    ;; -> `3 MiB * 32% / 4096 = 245` blocks automatically!
                    (.call orch .observe-wave! 4 8000)
                    (let* ((st2 (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (ev2 (hash-get st2 "self-evolution"))
                           (kv2 (hash-get (hash-get (hash-get st2 "host-lane-actuators") "actuators") "kv-paged")))
                      (check (hash-get (hash-get ev2 "active_strategy") "name") => "kv-dram-pressure-boost")
                      (check (hash-get kv2 "dram_cap_blocks") => 245))
                    ;; Confirm promotion and switch workload telemetry to high speculative acceptance (80%)
                    ;; -> `spec-accept-boost` automatically shifts +10% into `'spec-tree` (`15% -> 25%`)!
                    (set-box! metrics-b
                              (hash ("kv_dram_hits" 50) ("kv_dram_misses" 0)
                                    ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                    ("spec_drafted_tokens" 10) ("spec_accepted_tokens" 8)))
                    (.call orch .observe-wave! 4 7500)
                    (.call orch .observe-wave! 4 7500)
                    (.call orch .observe-wave! 4 7500)
                    (.call orch .observe-wave! 4 7500)
                    (let* ((st3 (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (ev3 (hash-get st3 "self-evolution"))
                           (sp3 (hash-get (hash-get (hash-get st3 "host-lane-actuators") "actuators") "spec-tree")))
                      (check (hash-get (hash-get ev3 "active_strategy") "name") => "spec-accept-boost")
                      (check (hash-get sp3 "spec_window_cap") => 15)))
                  (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (%destroy-live-test-state! arena eng bctx radix m))))))

    (test-case "5. Sliding-Window Delta Sampler: Zero Historical Dilution, Reset Safety & Causal Invalidation (Lean 4 Thm 41)"
      ;; Pure counter-reset safety, telescoping, and gauge pass-through
      (let* ((raw-b   (box (hash ("spec_drafted_tokens" 10000) ("spec_accepted_tokens" 9900)
                                 ("causal_kv_invalidations" 0) ("radix_live_entries" 12))))
             (sampler (make-delta-metrics-sampler
                        (lambda () (unbox raw-b))
                        '("spec_drafted_tokens" "spec_accepted_tokens" "causal_kv_invalidations")))
             (s0      (sampler)))
        (check (hash-get s0 "spec_drafted_tokens") => 10000)
        (check (hash-get s0 "radix_live_entries") => 12)
        ;; Counter reset (`0 < 10000`) fails closed to `0` without underflow!
        (set-box! raw-b (hash ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
                              ("causal_kv_invalidations" 0) ("radix_live_entries" 7)))
        (let ((s1 (sampler)))
          (check (hash-get s1 "spec_drafted_tokens") => 0)
          (check (hash-get s1 "radix_live_entries") => 7)))

      ;; Sudden regime shift despite 10,000 historical accepts (99% cumulative!):
      ;; next 10-token window has only 2 accepts (20% window delta!) -> immediately triggers
      ;; `spec-low-accept-reclaim` shifting 8% from `spec-tree` -> `kv-paged` (`153 -> 215` blocks)!
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "serve-delta-regime" 64 4096)))
        (let* ((mib   1048576)
               (raw-b (box (hash ("kv_dram_hits" 500) ("kv_dram_misses" 0)
                                 ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                 ("spec_drafted_tokens" 10000) ("spec_accepted_tokens" 9900)
                                 ("causal_kv_invalidations" 0))))
               (dsamp (make-delta-metrics-sampler
                        (lambda () (unbox raw-b))
                        '("kv_dram_hits" "kv_dram_misses" "radix_evicted_total"
                          "spec_drafted_tokens" "spec_accepted_tokens" "causal_kv_invalidations"))))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              kv-min-blocks: 4
                              kv-max-blocks: 512
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: dsamp
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Prime sampler baseline at 10,000 drafted / 9,900 accepted (high historical accept)
                    (dsamp)
                    ;; Wave 1: baseline `kv-paged = 20%` of 3 MiB -> 153 blocks
                    (.call orch .observe-wave! 4 8000)
                    ;; Sudden regime shift: +10 drafted, +2 accepted (20% window delta, while cumulative is still 98.9%!)
                    (set-box! raw-b
                              (hash ("kv_dram_hits" 500) ("kv_dram_misses" 0)
                                    ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                    ("spec_drafted_tokens" 10010) ("spec_accepted_tokens" 9902)
                                    ("causal_kv_invalidations" 0)))
                    ;; Wave 2: delta sampler exposes 20% window acceptance -> `spec-low-accept-reclaim` promotes!
                    ;; `kv-paged` shifts 20% -> 28% of 3 MiB -> `3 MiB * 28% / 4096 = 215` blocks!
                    (.call orch .observe-wave! 4 8000)
                    (let* ((st2 (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (ev2 (hash-get st2 "self-evolution"))
                           (kv2 (hash-get (hash-get (hash-get st2 "host-lane-actuators") "actuators") "kv-paged")))
                      (check (hash-get (hash-get ev2 "active_strategy") "name") => "spec-low-accept-reclaim")
                      (check (hash-get kv2 "dram_cap_blocks") => 215)))
                  (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (%destroy-live-test-state! arena eng bctx radix m))))))

    (test-case "6. Multi-Objective Composite Workload Mutation & EMA Hysteresis Filter (Lean 4 Thms 42-43)"
      ;; Pure EMA convex bounds, steady-state idempotence & zero-lag pass-through
      (check (ema-smooth-int 100 20 50) => 60)
      (check (ema-smooth-int 100 100 50) => 100)
      (check (ema-smooth-int 100 20 100) => 20)
      (let* ((raw-b (box (hash ("kv_dram_misses" 100) ("radix_live_entries" 9))))
             (flt   (make-ema-metrics-filter (lambda () (unbox raw-b)) 50 '("kv_dram_misses"))))
        (check (hash-get (flt) "kv_dram_misses") => 100)
        (set-box! raw-b (hash ("kv_dram_misses" 20) ("radix_live_entries" 3)))
        (let ((s1 (flt)))
          (check (hash-get s1 "kv_dram_misses") => 60)
          (check (hash-get s1 "radix_live_entries") => 3)))

      ;; Simultaneous KV-DRAM misses + 80% speculative acceptance -> ONE tick synthesizes & promotes
      ;; `composite-workload-adapt` shifting BOTH `kv-paged` (`20% -> 32%` = 245 blocks) AND
      ;; `spec-tree` (`15% -> 25%` -> spec_window_cap = 15) while preserving 100% total sum!
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "serve-composite-evo" 64 4096)))
        (let ((mib 1048576))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              kv-min-blocks: 4
                              kv-max-blocks: 512
                              spec-bytes-per-token: 52428
                              spec-min-window: 1
                              spec-max-window: 15
                              on-spec-window-update!: set-self-spec-window-cap!
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: (lambda ()
                                                  (hash ("kv_dram_hits" 1) ("kv_dram_misses" 20)
                                                        ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                                        ("spec_drafted_tokens" 10) ("spec_accepted_tokens" 8)
                                                        ("causal_kv_invalidations" 0)))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Wave 1: baseline `kv-paged=20%` (153 blks), `spec-tree=15%` (`3MiB*15%/52428 = 9` tokens)
                    (.call orch .observe-wave! 4 8000)
                    (let* ((st1  (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (acts (hash-get (hash-get st1 "host-lane-actuators") "actuators")))
                      (check (hash-get (hash-get acts "kv-paged") "dram_cap_blocks") => 153)
                      (check (hash-get (hash-get acts "spec-tree") "spec_window_cap") => 9))
                    ;; Wave 2: joint `composite-workload-adapt` fires & scales BOTH subsystems at once!
                    ;; `kv-paged=32%` -> 245 blocks, `spec-tree=25%` (`3MiB*25%/52428 = 15` tokens)!
                    (.call orch .observe-wave! 4 8000)
                    (let* ((st2  (hash-get (.call orch .telemetry-snapshot) "stages"))
                           (ev2  (hash-get st2 "self-evolution"))
                           (acts (hash-get (hash-get st2 "host-lane-actuators") "actuators")))
                      (check (hash-get (hash-get ev2 "active_strategy") "name") => "composite-workload-adapt")
                      (check (hash-get (hash-get acts "kv-paged") "dram_cap_blocks") => 245)
                      (check (hash-get (hash-get acts "spec-tree") "spec_window_cap") => 15)))
                  (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (%destroy-live-test-state! arena eng bctx radix m))))))

    (test-case "7. Closed-Loop Empirical Utility, Backoff Taboo Expiry & Unified /metrics Prometheus (Lean 4 Thms 44-46)"
      ;; 1. Pure exponential-backoff taboo TTL & bounded empirical utility math
      (check (compute-taboo-backoff-gens 4 1 64) => 4)
      (check (compute-taboo-backoff-gens 4 2 64) => 8)
      (check (compute-taboo-backoff-gens 4 5 64) => 64)
      (check (compute-taboo-backoff-gens 4 9 64) => 64)
      (check (compute-taboo-backoff-gens 0 1 64) => 0)
      (check (update-empirical-utility-x100 100 140 100 40) => 116)
      (check (update-empirical-utility-x100 100 70 100 40) => 88)
      (check (update-empirical-utility-x100 50 0 100 100) => 50)
      (check (update-empirical-utility-x100 200 9999 100 100) => 200)
      (check (calibrate-predicted-tok-s 250 100) => 250)
      (check (calibrate-predicted-tok-s 200 116) => 232)

      ;; 2. Controller closed-loop empirical utility learning + TTL taboo expiry + lineage persistence
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (base  (.mix (.o name: 'base-p35
                              lane-weights: default-live-server-lane-weights
                              cooldown-epochs: 2
                              host-reserve-bytes: min-r
                              predicted-tok-s: 100
                              predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (cand-a (.mix (.o name: 'cand-flaky
                               lane-weights: '((amx-pretrans . 25) (spec-tree . 15)
                                               (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 30))
                               cooldown-epochs: 2
                               host-reserve-bytes: min-r
                               predicted-tok-s: 180
                               predicted-host-avail-bytes: (* 8 mib))
                           OverclockStrategyCandidate.))
             (cand-b (.mix (.o name: 'cand-winner
                               lane-weights: '((amx-pretrans . 20) (spec-tree . 25)
                                               (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 25))
                               cooldown-epochs: 2
                               host-reserve-bytes: min-r
                               predicted-tok-s: 150
                               predicted-host-avail-bytes: (* 8 mib))
                           OverclockStrategyCandidate.))
             (ctrl  (new-self-evolution-controller base min-r 1 '() '() 2 16 40))
             (w-ok  (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t))
             (w-bad (make-overclock-telemetry-window 70  0 0 0 0 0 (* 8 mib) 0 #t))
             (w-win (make-overclock-telemetry-window 140 0 0 0 0 0 (* 8 mib) 0 #t)))
        ;; Gen 1: promote cand-flaky (180 > 100)
        (let ((r1 (self-evolution-step! ctrl w-ok (list cand-a))))
          (check (self-evolution-step-result-action r1) => 'pareto-promoted)
          (check (self-evolution-step-result-active-name r1) => 'cand-flaky))
        ;; Gen 2: cand-flaky regresses (70 < 100) -> rollback + taboo TTL=2 (expires at gen 4) + utility=88
        (let ((r2 (self-evolution-step! ctrl w-bad '())))
          (check (self-evolution-step-result-action r2) => 'regression-rollback)
          (check (self-evolution-step-result-taboo-count r2) => 1))
        ;; Gen 3: cur-gen=2 < 4 -> cand-flaky STILL blocked!
        (let ((r3 (self-evolution-step! ctrl w-ok (list cand-a))))
          (check (self-evolution-step-result-action r3) => 'fail-closed-rollback))
        ;; Gen 4: cur-gen=3 < 4 -> cand-flaky STILL blocked; cand-winner promotes!
        (let ((r4 (self-evolution-step! ctrl w-ok (list cand-a cand-b))))
          (check (self-evolution-step-result-active-name r4) => 'cand-winner))
        ;; Gen 5: cand-winner confirms with +40% real gain -> empirical_utility['cand-winner] = 116!
        (let* ((r5 (self-evolution-step! ctrl w-win '()))
               (sn (self-evolution-controller-snapshot ctrl))
               (um (hash-get sn "empirical_utility")))
          (check (self-evolution-step-result-action r5) => 'promotion-confirmed)
          (check (hash-get um "cand-flaky") => 88)
          (check (hash-get um "cand-winner") => 116)
          ;; At gen 5 >= expiry 4, cand-flaky's taboo has expired (zero deadlock!),
          ;; AND its calibrated score (180*88/100=158) is now BELOW cand-winner's calibrated score (150*116/100=174)!
          (check (hash-get sn "active_taboo_count") => 0)
          (check (hash-get sn "learned_strategies_count") => 2)
          ;; Save & restore lineage preserves empirical utility across restarts
          (let ((lpath (path-expand (string-append "kont-p35-lin-" (number->string (getpid)) ".json")
                                    (or (getenv "TMPDIR" #f) "/tmp"))))
            (dynamic-wind
              void
              (lambda ()
                (self-evolution-save-lineage! ctrl lpath)
                (let ((ctrl2 (new-self-evolution-controller base min-r 1 '() '())))
                  (check (self-evolution-restore-lineage! ctrl2 lpath) => #t)
                  (let ((um2 (hash-get (self-evolution-controller-snapshot ctrl2) "empirical_utility")))
                    (check (hash-get um2 "cand-winner") => 116)
                    (check (hash-get um2 "cand-flaky") => 88))))
              (lambda () (when (file-exists? lpath) (delete-file lpath)))))))

      ;; 3. Gov-less production `build-live-server-cadence-orchestrator` unified `/metrics` + Prometheus text!
      (let-values (((st arena eng bctx radix m) (%make-live-test-state "serve-p35-prom" 64 4096)))
        (let ((mib 1048576))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              kv-min-blocks: 4
                              kv-max-blocks: 512
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: (lambda ()
                                                  (hash ("kv_dram_hits" 1) ("kv_dram_misses" 20)
                                                        ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                                        ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
                                                        ("causal_kv_invalidations" 0)))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    (.call orch .observe-wave! 4 8000)
                    (.call orch .observe-wave! 4 8000)
                    (let* ((snap (:- (.call orch .telemetry-snapshot) :t))
                           (prom (render-overclock-prometheus-text snap))
                           (has? (lambda (needle)
                                   (let ((nlen (string-length needle))
                                         (hlen (string-length prom)))
                                     (let lp ((i 0))
                                       (cond
                                        ((> (+ i nlen) hlen) #f)
                                        ((string=? (substring prom i (+ i nlen)) needle) #t)
                                        (else (lp (+ i 1)))))))))
                      (check (> (hash-get snap "host_safe_headroom") 0) => #t)
                      (check (> (hash-get snap "usable_bytes") 0) => #t)
                      (check (hash-table? (hash-get snap "self_evolution")) => #t)
                      (check (hash-table? (hash-get snap "lane_actuators")) => #t)
                      (check (has? "kontinuum_overclock_host_safe_headroom_bytes 3145728") => #t)
                      (check (has? "kontinuum_self_evolution_generation 1") => #t)
                      (check (has? "kontinuum_lane_kv_dram_cap_blocks 245") => #t)))
                  (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (%destroy-live-test-state! arena eng bctx radix m))))))))
