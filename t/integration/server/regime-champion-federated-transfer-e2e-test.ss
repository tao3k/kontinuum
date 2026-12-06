;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 42 Production Integration Suite (`regime-champion-federated-transfer-e2e-test.ss`):
;;;   1. Rollback Self-Invalidation breaks stale Regime Champion lock-in (`Lean 4 Consensus Thm 15`).
;;;   2. Atomic JSON Cross-Restart Regime Memory durability + stricter-host fail-closed filtering
;;;      (`Lean 4 Consensus Thm 16`).
;;;   3. FNV-64 `regime_signature` tamper quarantine & disjoint cross-regime LCB pooling.
;;;   4. Live 2-Node Encrypted mTLS Zero-Shot Cross-Node Contextual Regime Transfer (`Lean 4 Thm 17`):
;;;      - Node A gossips a Regime A champion (`kv-dram-pressure-boost`) to Node B while Node B is
;;;        serving Regime B (`amx-prefill-clamp-boost`) -> Node B pre-warms Regime A fail-closed
;;;        WITHOUT disturbing active Regime B, rejects degrading fast-host poison (`u=85 <= 100`),
;;;        and executes O(1) ZERO-SHOT instant recall on Wave #1 when Regime A first arrives!

(import :std/test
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
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/evolution/workload-feedback-mutator
        :tao3k/kontinuum/runtime/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/hw-calibration
        :tao3k/kontinuum/server/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/residency-mesh-bridge
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble)

(export regime-champion-federated-transfer-e2e-test)

(def (%make-min-server-state (name : :string) (blocks : :fixnum := 64) (bpb : :fixnum := 4096))
  (let* ((m     (c-kont-model-create 2 64 2 1 128 32 4 3030))
         (arena (c-kont-arena-create blocks bpb))
         (eng   (c-kont-engine-create "cpu" m arena 4 64))
         (bctx  (c-kont-batch-ctx-create m 4 64))
         (radix (c-kont-radix-create arena 16))
         (st    (make-server-state
                  name m m '#() arena eng bctx bctx radix
                  8 256 blocks bpb 16 64
                  (make-hash-table) (make-hash-table)
                  (make-live-fact-store) (create-graph-kv-store) #f
                  (make-mutex 'rcft-q) (make-condition-variable 'rcft-q) '()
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

(def %p42-pass (string->utf8 "kont-p42-regime-federated-transfer"))

(def (%make-mtls-node root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p42-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%substr? (hay : :string) (needle : :string)) => :boolean
  (let ((nlen (string-length needle))
        (hlen (string-length hay)))
    (let lp ((i 0))
      (cond
       ((> (+ i nlen) hlen) #f)
       ((string=? (substring hay i (+ i nlen)) needle) #t)
       (else (lp (+ i 1)))))))

(def (%regime-metrics mode)
  (case mode
    ((regime-a)
     (hash ("kv_dram_hits" 2) ("kv_dram_misses" 12)
           ("radix_live_entries" 0) ("radix_evicted_total" 0)
           ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
           ("causal_kv_invalidations" 0)
           ("kv_pf_partial_waits" 0) ("kv_pf_zero_stall_hits" 0)
           ("prefill_chunk_clamped_waves" 0)))
    ((regime-b)
     (hash ("kv_dram_hits" 20) ("kv_dram_misses" 0)
           ("radix_live_entries" 0) ("radix_evicted_total" 0)
           ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
           ("causal_kv_invalidations" 0)
           ("kv_pf_partial_waits" 0) ("kv_pf_zero_stall_hits" 0)
           ("prefill_chunk_clamped_waves" 6)))
    (else
     (hash ("kv_dram_hits" 20) ("kv_dram_misses" 0)
           ("prefill_chunk_clamped_waves" 0)))))

(def (%active-lw-key snap)
  (let* ((ev (hash-get snap "self_evolution"))
         (st (hash-get ev "active_strategy"))
         (lw (hash-get st "lane_weights")))
    (canonical-lane-weights-key
      (map (lambda (kv) (cons (string->symbol (car kv)) (cdr kv))) (hash->list lw)))))

(def regime-champion-federated-transfer-e2e-test
  (test-suite "Phase 42: Self-Invalidating Durable Regime Memory & Zero-Shot Federated Transfer"

    (test-case "1. Rollback Self-Invalidation Breaks Stale Champion Lock-In (Lean 4 Thm 15)"
      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p42-inval" 64 4096)))
        (let ((mib  1048576)
              (mode (box 'regime-a)))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves:    1
                              actuator-every:   1
                              reserve-bytes:    (* 4 mib)
                              max-wave-us:      15000
                              regime-memory?:   #t
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: (lambda () (%regime-metrics (unbox mode)))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Waves 1-2 (Regime A): learn & confirm Regime A champion (`champions_count == 1`)
                    (.call orch .observe-wave! 4 8000)
                    (.call orch .observe-wave! 4 8000)
                    ;; Waves 3-4 (Regime B): learn & confirm Regime B champion (`champions_count == 2`)
                    (set-box! mode 'regime-b)
                    (.call orch .observe-wave! 4 8000)
                    (.call orch .observe-wave! 4 8000)
                    (let ((rm0 (hash-get (hash-get (.call orch .telemetry-snapshot) "self_evolution") "regime_memory")))
                      (check (hash-get rm0 "champions_count") => 2))
                    ;; Wave 5 (Return to Regime A): O(1) instant recall promotes Regime A champion!
                    (set-box! mode 'regime-a)
                    (.call orch .observe-wave! 4 8000)
                    ;; Wave 6 (Regime A suffers wave-latency SLA breach: 30000us > 15000us):
                    ;; regression-rollback fires AND `.invalidate-on-rollback!` evicts stale Regime A champion!
                    (.call orch .observe-wave! 4 30000)
                    (let* ((snap (.call orch .telemetry-snapshot))
                           (rm   (hash-get (hash-get snap "self_evolution") "regime_memory"))
                           (prom (render-overclock-prometheus-text snap)))
                      (check (hash-get rm "invalidations_total") => 1)
                      (check (hash-get rm "champions_count") => 1)
                      (check (%substr? prom "kontinuum_self_evolution_regime_invalidations_total 1") => #t)))
                  (lambda ()
                    (.call orch .shutdown!)
                    (set-adaptive-prefill-chunk-cap! 0)))))
            (lambda ()
              (c-kont-radix-destroy radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (c-kont-arena-destroy arena)
              (c-kont-model-destroy m))))))

    (test-case "2. Atomic Cross-Restart Durability & Stricter-Host Fail-Closed Guard (Lean 4 Thm 16)"
      (let* ((mib   1048576)
             (basep (string-append "/tmp/kont-p42-lineage-" (number->string (current-time-seconds)) "-"
                                   (number->string (random-integer 100000)) ".json"))
             (regp  (string-append basep ".regimes.json"))
             (reg-a-key-b (box "")))
        (dynamic-wind
          void
          (lambda ()
            ;; Instance 1: learn Regime A & Regime B, persist atomically to disk on confirm + shutdown
            (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p42-inst1" 64 4096)))
              (let ((mode (box 'regime-a)))
                (dynamic-wind
                  void
                  (lambda ()
                    (let-values (((orch _ctrl)
                                  (build-live-server-cadence-orchestrator
                                    st #f
                                    cadence-waves:    1
                                    actuator-every:   1
                                    reserve-bytes:    (* 4 mib)
                                    lineage-path:     basep
                                    regime-memory?:   #t
                                    usable-bytes-fn:  (lambda () (* 48 mib))
                                    floor-bytes-fn:   (lambda () (* 8 mib))
                                    probe-fn:         (lambda () (values (* 16 mib) 0))
                                    extra-metrics-fn: (lambda () (%regime-metrics (unbox mode)))
                                    mutators:         (list (make-default-tri-subsystem-mutator)))))
                      (dynamic-wind
                        void
                        (lambda ()
                          (.call orch .observe-wave! 4 8000)
                          (.call orch .observe-wave! 4 8000)
                          (set-box! reg-a-key-b (%active-lw-key (.call orch .telemetry-snapshot)))
                          (set-box! mode 'regime-b)
                          (.call orch .observe-wave! 4 8000)
                          (.call orch .observe-wave! 4 8000))
                        (lambda () (.call orch .shutdown!)))))
                  (lambda ()
                    (c-kont-radix-destroy radix) (c-kont-batch-ctx-destroy bctx)
                    (c-kont-engine-destroy eng) (c-kont-arena-destroy arena) (c-kont-model-destroy m)))))
            (check (file-exists? regp) => #t)
            ;; Instance 2 (same-reserve host): restores BOTH champions on boot and O(1) recalls Regime A on Wave 1!
            (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p42-inst2" 64 4096)))
              (dynamic-wind
                void
                (lambda ()
                  (let-values (((orch _ctrl)
                                (build-live-server-cadence-orchestrator
                                  st #f
                                  cadence-waves:    1
                                  actuator-every:   1
                                  reserve-bytes:    (* 4 mib)
                                  lineage-path:     basep
                                  regime-memory?:   #t
                                  usable-bytes-fn:  (lambda () (* 48 mib))
                                  floor-bytes-fn:   (lambda () (* 8 mib))
                                  probe-fn:         (lambda () (values (* 16 mib) 0))
                                  extra-metrics-fn: (lambda () (%regime-metrics 'regime-a))
                                  mutators:         (list (make-default-tri-subsystem-mutator)))))
                    (dynamic-wind
                      void
                      (lambda ()
                        (let ((rm0 (hash-get (hash-get (.call orch .telemetry-snapshot) "self_evolution") "regime_memory")))
                          (check (hash-get rm0 "restored_total") => 2)
                          (check (hash-get rm0 "champions_count") => 2))
                        ;; Wave 1 immediately recalls Regime A champion across restart!
                        (.call orch .observe-wave! 4 8000)
                        (let* ((snap (.call orch .telemetry-snapshot))
                               (rm1  (hash-get (hash-get snap "self_evolution") "regime_memory")))
                          (check (>= (hash-get rm1 "recalls_total") 1) => #t)
                          (check (%active-lw-key snap) => (unbox reg-a-key-b))))
                      (lambda () (.call orch .shutdown!)))))
                (lambda ()
                  (c-kont-radix-destroy radix) (c-kont-batch-ctx-destroy bctx)
                  (c-kont-engine-destroy eng) (c-kont-arena-destroy arena) (c-kont-model-destroy m))))
            ;; Instance 3 (stricter host: min-reserve = 16 MiB > persisted 4 MiB): fail-closed rejects ALL under-reserved entries!
            (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
                   (rm3   (make-regime-champion-memory rules))
                   (cnt3  (.call rm3 .load-json! regp (* 16 mib) 1)))
              (check cnt3 => 0)
              (check (hash-get (.call rm3 .snapshot) "champions_count") => 0)))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? basep) (delete-file basep))))
            (with-catch void (lambda () (when (file-exists? regp) (delete-file regp))))))))

    (test-case "3. FNV-64 Regime-Signature Tamper Quarantine & Disjoint Regime LCB Pooling"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (lw    '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15) (lookahead-ring . 10) (kv-paged . 45)))
             (strat (.mix (.o name: 'reg-tagged-win lane-weights: lw
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 140 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (p-a   (seal-federated-strategy-proposal "node-a" 10 strat 120 135 8 "kv-dram-pressure-boost"))
             (p-b   (seal-federated-strategy-proposal "node-b" 10 strat 120 120 8 "amx-prefill-clamp-boost"))
             (wh    (proposal->wire-hash p-a))
             (p-rt  (wire-hash->proposal wh)))
        (check (verify-federated-strategy-proposal? p-a) => #t)
        (check (federated-strategy-proposal-regime-signature p-rt) => "kv-dram-pressure-boost")
        (check (verify-federated-strategy-proposal? p-rt) => #t)
        ;; Tampering regime_signature on the wire breaks FNV-64 verification & quarantines!
        (hash-put! wh "regime_signature" "amx-prefill-clamp-boost")
        (let* ((p-bad (wire-hash->proposal wh))
               (inb   (new-federated-strategy-inbox "node-local" 5)))
          (check (verify-federated-strategy-proposal? p-bad) => #f)
          (check (inbox-ingest-proposal! inb p-bad) => #f)
          (check (hash-get (inbox-stats inb) "quarantine_count") => 1))
        ;; Identical (name, weights) tagged for DIFFERENT regimes NEVER mix in LCB consensus pools!
        (let ((pooled (pool-admissible-proposals (list p-a p-b) 16 50)))
          (check (length pooled) => 2))))

    (test-case "4. Live 2-Node Encrypted mTLS Zero-Shot Cross-Node Contextual Regime Transfer (Lean 4 Thm 17)"
      (let* ((mib    1048576)
             (min-r  (* 4 mib))
             (ep     500)
             (expire (+ (current-time-seconds) 3600))
             (rks    (make-memory-keystore %p42-pass))
             (rdid   (Keystore-generate-key! rks))
             (rcap   (open-capability-context ":memory:" rks)))
        (let-values (((_ks-a _cap-a did-a host-a) (%make-mtls-node rcap rdid expire))
                     ((_ks-b _cap-b did-b host-b) (%make-mtls-node rcap rdid expire)))
          (dynamic-wind
            void
            (lambda ()
              (let* ((addr-a   (ensemble-host-listen! host-a (InetAddress localhost4 0)))
                     (addr-b   (ensemble-host-listen! host-b (InetAddress localhost4 0)))
                     (inb-b    (new-federated-strategy-inbox did-b 5))
                     (rx-win-c (make-completion 'p42-rx-win))
                     (rx-poi-c (make-completion 'p42-rx-poi))
                     (gact-b   (spawn-federated-strategy-gossip-actor!
                                 host-b "fed-strategy-gossip" inb-b
                                 (lambda (prop ok?)
                                   (when ok?
                                     (if (eq? (federated-strategy-proposal-strategy-name prop) 'edge-regime-a-champ)
                                       (completion-try-post! rx-win-c #t)
                                       (completion-try-post! rx-poi-c #t)))))))
                (dynamic-wind
                  void
                  (lambda ()
                    (ensemble-host-connect! host-a did-b (list addr-b))
                    (ensemble-host-connect! host-b did-a (list addr-a))
                    ;; Node A (slow edge) seals a +35% Regime A champion (`kv-paged=45, amx=15`)
                    ;; AND a degrading -15% fast-host poison (`u=85`) for `spec-accept-boost`!
                    (let* ((lw-win '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                                     (lookahead-ring . 10) (kv-paged . 45)))
                           (s-win  (.mix (.o name: 'edge-regime-a-champ lane-weights: lw-win
                                             cooldown-epochs: 2 host-reserve-bytes: min-r
                                             predicted-tok-s: 135 predicted-host-avail-bytes: (* 8 mib))
                                         OverclockStrategyCandidate.))
                           (s-poi  (.mix (.o name: 'fast-poison-spec lane-weights:
                                             '((amx-pretrans . 10) (spec-tree . 50) (cow-prefix . 15)
                                               (lookahead-ring . 10) (kv-paged . 15))
                                             cooldown-epochs: 2 host-reserve-bytes: min-r
                                             predicted-tok-s: 500 predicted-host-avail-bytes: (* 8 mib))
                                         OverclockStrategyCandidate.))
                           (p-win  (seal-federated-strategy-proposal did-a ep s-win 100 135 8 "kv-dram-pressure-boost"))
                           (p-poi  (seal-federated-strategy-proposal did-a ep s-poi 500 85  8 "spec-accept-boost")))
                      (publish-federated-strategy-over-mesh! host-a (list did-b) "fed-strategy-gossip" p-win)
                      (publish-federated-strategy-over-mesh! host-a (list did-b) "fed-strategy-gossip" p-poi)
                      (check (completion-wait! rx-win-c) => #t)
                      (check (completion-wait! rx-poi-c) => #t)
                      ;; Boot Node B currently serving Regime B (`amx-prefill-clamp-boost`) with federated mutator wired to its regime memory!
                      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p42-node-b" 64 4096)))
                        (let ((mode-b (box 'regime-b)))
                          (dynamic-wind
                            void
                            (lambda ()
                              (let* ((tri   (make-default-tri-subsystem-mutator))
                                     (rmem  (make-regime-champion-memory (:- (.@ tri rules) :list)))
                                     (fmut  (make-federated-shadow-mutator inb-b (lambda () ep) 'federated-shadow-eval 4 16 50 rmem)))
                                (let-values (((orch _ctrl)
                                              (build-live-server-cadence-orchestrator
                                                st #f
                                                cadence-waves:    1
                                                actuator-every:   1
                                                reserve-bytes:    min-r
                                                regime-memory?:   #f
                                                usable-bytes-fn:  (lambda () (* 48 mib))
                                                floor-bytes-fn:   (lambda () (* 8 mib))
                                                probe-fn:         (lambda () (values (* 16 mib) 0))
                                                extra-metrics-fn: (lambda () (%regime-metrics (unbox mode-b)))
                                                mutators:         (list tri rmem fmut))))
                                  (dynamic-wind
                                    void
                                    (lambda ()
                                      ;; Wave 1 (Node B is in Regime B): drains inbox -> pre-warms Regime A fail-closed,
                                      ;; REJECTS degrading poison (`u=85 -> su=90 <= 100`), and DOES NOT pollute active Regime B!
                                      (.call orch .observe-wave! 4 8000)
                                      (let* ((ev1 (hash-get (.call orch .telemetry-snapshot) "self_evolution"))
                                             (sn1 (.call rmem .snapshot)))
                                        (check (hash-get (hash-get ev1 "active_strategy") "name") => "amx-prefill-clamp-boost")
                                        (check (hash-get sn1 "federated_seeds_total") => 1)
                                        (check (hash-get sn1 "champions_count") => 1)
                                        (check (hash-get sn1 "regimes") => '("kv-dram-pressure-boost")))
                                      ;; Wave 2 (confirm Regime B so next step is open for promotion)
                                      (.call orch .observe-wave! 4 8000)
                                      ;; Wave 3: Node B encounters Regime A for the VERY FIRST TIME -> ZERO-SHOT O(1) INSTANT RECALL
                                      ;; of Node A's exact `(kv-paged=45, amx-pretrans=15)` champion!
                                      (set-box! mode-b 'regime-a)
                                      (.call orch .observe-wave! 4 8000)
                                      (let* ((snap3 (.call orch .telemetry-snapshot))
                                             (ev3   (hash-get snap3 "self_evolution"))
                                             (rm3   (.call rmem .snapshot)))
                                        (check (>= (hash-get rm3 "recalls_total") 1) => #t)
                                        (check (hash-get (hash-get ev3 "active_strategy") "name") => "edge-regime-a-champ")
                                        (check (%active-lw-key snap3) => (canonical-lane-weights-key lw-win))))
                                    (lambda ()
                                      (.call orch .shutdown!)
                                      (set-adaptive-prefill-chunk-cap! 0))))))
                            (lambda ()
                              (c-kont-radix-destroy radix) (c-kont-batch-ctx-destroy bctx)
                              (c-kont-engine-destroy eng) (c-kont-arena-destroy arena) (c-kont-model-destroy m)))))))
                  (lambda ()
                    (stop-federated-strategy-gossip-actor! gact-b)))))
            (lambda ()
              (ensemble-host-close! host-a)
              (ensemble-host-close! host-b))))))))
