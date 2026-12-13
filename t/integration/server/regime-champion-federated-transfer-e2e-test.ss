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

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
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
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/bridge
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble)

(export regime-champion-federated-transfer-e2e-test)

(def (%make-min-server-state (name : :string) (blocks : :fixnum := 64) (bpb : :fixnum := 4096))
  (let* ((m     (c-kont-model-create 2 64 2 1 128 32 4 3030))
         (arena (emmu-arena-create blocks bpb))
         (eng   (c-kont-engine-create "cpu" m arena 4 64))
         (bctx  (c-kont-batch-ctx-create m 4 64))
         (radix (radix-create arena 16))
         (st    (make-server-state
                  name m m '#() arena eng bctx bctx radix
                  8 256 blocks bpb 16 64
                  (make-hash-table) (make-hash-table)
                  (make-live-fact-store) (create-graph-kv-store) #f
                  (make-completion-fifo-gate 'rcft-q) #f '()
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
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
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
                    (radix-destroy! radix) (c-kont-batch-ctx-destroy bctx)
                    (c-kont-engine-destroy eng) (emmu-arena-destroy! arena) (c-kont-model-destroy m)))))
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
                  (radix-destroy! radix) (c-kont-batch-ctx-destroy bctx)
                  (c-kont-engine-destroy eng) (emmu-arena-destroy! arena) (c-kont-model-destroy m))))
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
                              (radix-destroy! radix) (c-kont-batch-ctx-destroy bctx)
                              (c-kont-engine-destroy eng) (emmu-arena-destroy! arena) (c-kont-model-destroy m)))))))
                  (lambda ()
                    (stop-federated-strategy-gossip-actor! gact-b)))))
            (lambda ()
              (ensemble-host-close! host-a)
              (ensemble-host-close! host-b))))))

    (test-case "5. Bounded Anti-Entropy Regime Catalog Sync Warms Cold Node Across All Regimes (Lean 4 Thm 18)"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (ep    600)
             (tri   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ tri rules) :list))
             (rm-a  (make-regime-champion-memory rules))
             (rm-b  (make-regime-champion-memory rules))
             (s-kv  (.mix (.o name: 'atlas-kv-win
                              lane-weights: '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 45))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 130 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-amx (.mix (.o name: 'atlas-amx-win
                              lane-weights: '((amx-pretrans . 45) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 15))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 125 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-sp  (.mix (.o name: 'atlas-spec-win
                              lane-weights: '((amx-pretrans . 15) (spec-tree . 45) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 15))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 120 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (base  (.mix (.o name: 'steady-base lane-weights: default-live-server-lane-weights
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (ctrl-a (new-self-evolution-controller base min-r 1 '() '()))
             (inb-b  (new-federated-strategy-inbox "cold-node-b" 5))
             (sent-1 (box 0))
             (gstage (make-federated-gossip-stage
                       ctrl-a "veteran-node-a"
                       (lambda (prop)
                         (set-box! sent-1 (+ 1 (unbox sent-1)))
                         (inbox-ingest-proposal! inb-b prop))
                       (lambda () ep) 1 'federated-strategy-gossip #f #f rm-a 2)))
        ;; Populate 3 distinct confirmed regimes on Veteran Node A
        (check (.call rm-a .seed-federated-champion! "kv-dram-pressure-boost" s-kv 130 min-r 1) => #t)
        (check (.call rm-a .seed-federated-champion! "amx-prefill-clamp-boost" s-amx 125 min-r 1) => #t)
        (check (.call rm-a .seed-federated-champion! "spec-accept-boost" s-sp 120 min-r 1) => #t)
        (check (length (.call rm-a .list-champions)) => 3)
        ;; Tick 1 (budget = 2): emits EXACTLY 2 proposals (strictly <= budget!)
        (.call gstage .on-fire! (hash))
        (check (unbox sent-1) => 2)
        ;; Tick 2 (budget = 2): wraps around and emits remaining 3rd regime (+ wrap to 1st = 2 more)
        (.call gstage .on-fire! (hash))
        (check (unbox sent-1) => 4)
        (check (hash-get (.call gstage .snapshot) "anti_entropy_published") => 4)
        ;; Cold Node B drains inbox once on steady workload -> absorbs ALL 3 regimes zero-shot!
        (let ((fmut (make-federated-shadow-mutator inb-b (lambda () ep) 'fed-ae 4 16 50 rm-b 2))
              (win  (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t)))
          (.call fmut .propose base win min-r 1 (%regime-metrics 'steady) (lambda _ (void)))
          (let ((snb (.call rm-b .snapshot)))
            (check (hash-get snb "champions_count") => 3)
            (check (hash-get snb "federated_seeds_total") => 3)))))

    (test-case "6. Byzantine 1-Peer Non-Eviction vs >=2-Peer Quorum Negative-Evidence Suppression (Lean 4 Thms 19-20)"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (ep    700)
             (tri   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ tri rules) :list))
             (rm-c  (make-regime-champion-memory rules))
             (lw-a  '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                      (lookahead-ring . 10) (kv-paged . 45)))
             (s-a   (.mix (.o name: 'regime-a-champion lane-weights: lw-a
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 130 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-b   (.mix (.o name: 'regime-b-champion
                              lane-weights: '((amx-pretrans . 45) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 15))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 125 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (base  (.mix (.o name: 'steady-base lane-weights: default-live-server-lane-weights
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (inb-c (new-federated-strategy-inbox "honest-node-c" 5))
             (fmut  (make-federated-shadow-mutator inb-c (lambda () ep) 'fed-immune 4 16 50 rm-c 2))
             (win   (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t)))
        ;; Honest Node C holds confirmed champions for Regime A and Regime B
        (check (.call rm-c .record-confirmed! s-a (%regime-metrics 'regime-a) 130 min-r) => #t)
        (check (.call rm-c .record-confirmed! s-b (%regime-metrics 'regime-b) 125 min-r) => #t)
        (check (hash-get (.call rm-c .snapshot) "champions_count") => 2)
        ;; 6a. Lone Byzantine attacker (1 peer, u=50, n=16) CANNOT evict Regime A champion!
        (let ((p-byz (seal-federated-strategy-proposal "byzantine-peer-1" ep s-a 100 50 16 "kv-dram-pressure-boost")))
          (check (inbox-ingest-proposal! inb-c p-byz) => #t)
          (.call fmut .propose base win min-r 1 (%regime-metrics 'steady) (lambda _ (void)))
          (let ((sn1 (.call rm-c .snapshot)))
            (check (hash-get sn1 "champions_count") => 2)
            (check (hash-get sn1 "federated_suppressions_total") => 0)))
        ;; 6b. 2 distinct corroborating peers report regression rollback via `.enqueue-negative-evidence!` ->
        ;;     quorum >= 2 evicts ONLY matching Regime A champion, leaves Regime B untouched & exports Prometheus!
        (let* ((ctrl-1 (new-self-evolution-controller base min-r 1 '() '()))
               (ctrl-2 (new-self-evolution-controller base min-r 1 '() '()))
               (g1 (make-federated-gossip-stage
                     ctrl-1 "honest-peer-1" (lambda (p) (inbox-ingest-proposal! inb-c p)) (lambda () ep) 1))
               (g2 (make-federated-gossip-stage
                     ctrl-2 "honest-peer-2" (lambda (p) (inbox-ingest-proposal! inb-c p)) (lambda () ep) 1)))
          (.call g1 .enqueue-negative-evidence! s-a "kv-dram-pressure-boost" 70 4)
          (.call g2 .enqueue-negative-evidence! s-a "kv-dram-pressure-boost" 75 4)
          (.call g1 .on-fire! (hash))
          (.call g2 .on-fire! (hash))
          (check (hash-get (.call g1 .snapshot) "negative_evidence_published") => 1)
          (check (hash-get (.call g2 .snapshot) "negative_evidence_published") => 1)
          (.call fmut .propose base win min-r 1 (%regime-metrics 'steady) (lambda _ (void)))
          (let* ((sn2  (.call rm-c .snapshot))
                 (prom (render-overclock-prometheus-text
                         (hash ("self_evolution" (hash ("regime_memory" sn2)))))))
            (check (hash-get sn2 "federated_suppressions_total") => 1)
            (check (hash-get sn2 "champions_count") => 1)
            (check (hash-get sn2 "regimes") => '("amx-prefill-clamp-boost"))
            (check (%substr? prom "kontinuum_self_evolution_regime_federated_suppressions_total 1") => #t)))))

    (test-case "7. Neutral-Mean Utility Aging & Evidence-Weighted Anti-Entropy (Lean 4 Aging/AntiFlap Thms 1 & 3)"
      ;; Pure integer convex contraction & exact idempotence
      (check (age-utility-toward-neutral-x100 140 0 64) => 140)
      (check (age-utility-toward-neutral-x100 100 500 64) => 100)
      (check (age-utility-toward-neutral-x100 140 64 64) => 120)
      (check (age-utility-toward-neutral-x100 60 64 64) => 80)
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (ep    800)
             (tri   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ tri rules) :list))
             ;; Half-life = 10 gens so stale champions age rapidly toward 100
             (rm    (make-regime-champion-memory rules 'regime-aging-test 10 8))
             (s-old (.mix (.o name: 'stale-old-champ
                              lane-weights: '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 45))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 140 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-new (.mix (.o name: 'fresh-new-champ
                              lane-weights: '((amx-pretrans . 20) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 40))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 128 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (base  (.mix (.o name: 'steady-base lane-weights: default-live-server-lane-weights
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.)))
        ;; Record s-old repeatedly (accumulating evidence_count = 6) at u=140
        (check (.call rm .record-confirmed! s-old (%regime-metrics 'regime-a) 140 min-r 6) => #t)
        ;; Evidence-weighted Anti-Entropy emits true accumulated evidence_count = 6 (NOT hardcoded 2!)
        (let* ((ctrl (new-self-evolution-controller base min-r 1 '() '()))
               (cap  (box #f))
               (gs   (make-federated-gossip-stage
                       ctrl "vet-aging" (lambda (p) (set-box! cap p)) (lambda () ep) 1
                       'federated-strategy-gossip #f #f rm 1)))
          (.call gs .on-fire! (hash))
          (check (federated-strategy-proposal-evidence-count (unbox cap)) => 6)
          (check (federated-strategy-proposal-empirical-utility-x100 (unbox cap)) => 140))
        ;; Immediately (0 elapsed), lower-utility s-new (128 < 140) is REJECTED
        (check (.call rm .record-confirmed! s-new (%regime-metrics 'regime-a) 128 min-r 1) => #f)
        ;; Advance logical clock by 20 gens (2 half-lives -> aged utility of s-old drops to 100 + 40*10/30 = 113!)
        (.call rm .advance-gen! 20)
        ;; Now fresh s-new (u = 128 > aged 113) cleanly displaces stale s-old!
        (check (.call rm .record-confirmed! s-new (%regime-metrics 'regime-a) 128 min-r 2) => #t)
        (let ((ch (car (.call rm .list-champions))))
          (check (:- (.@ (cadr ch) name) :symbol) => 'fresh-new-champ))))

    (test-case "8. Anti-Flapping Suppression Cooldown Blocks Lagging Re-Seed, Persists & Recovers (Lean 4 Thm 2)"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (tri   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ tri rules) :list))
             ;; Suppression cooldown = 6 logical generations
             (rm    (make-regime-champion-memory rules 'regime-antiflap-test 64 6))
             (s-bad (.mix (.o name: 'flapping-champ
                              lane-weights: '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                                              (lookahead-ring . 10) (kv-paged . 45))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 135 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (jpath (string-append "/tmp/kont-p44-antiflap-" (number->string (current-time-seconds)) "-"
                                   (number->string (random-integer 100000)) ".regimes.json")))
        (dynamic-wind
          void
          (lambda ()
            ;; Seed s-bad, then quorum-suppress it (installs 6-gen anti-flap cooldown!)
            (check (.call rm .seed-federated-champion! "kv-dram-pressure-boost" s-bad 135 min-r 1 4) => #t)
            (check (.call rm .suppress-federated-champion! "kv-dram-pressure-boost" s-bad 70 2 2) => #t)
            ;; Lagging peer Anti-Entropy attempts immediate re-seed -> STRICTLY BLOCKED!
            (check (.call rm .seed-federated-champion! "kv-dram-pressure-boost" s-bad 140 min-r 1 4) => #f)
            (let* ((sn1  (.call rm .snapshot))
                   (prom (render-overclock-prometheus-text
                           (hash ("self_evolution" (hash ("regime_memory" sn1)))))))
              (check (hash-get sn1 "antiflap_blocks_total") => 1)
              (check (hash-get sn1 "active_suppression_cooldowns") => 1)
              (check (%substr? prom "kontinuum_self_evolution_regime_antiflap_blocks_total 1") => #t))
            ;; Cooldown survives cross-restart JSON persistence!
            (check (.call rm .save-json! jpath) => #t)
            (let ((rm2 (make-regime-champion-memory rules 'regime-antiflap-restored 64 6)))
              (.call rm2 .load-json! jpath min-r 1)
              ;; Still blocked on restored instance before cooldown expires!
              (check (.call rm2 .seed-federated-champion! "kv-dram-pressure-boost" s-bad 140 min-r 1 4) => #f)
              (check (hash-get (.call rm2 .snapshot) "antiflap_blocks_total") => 1)
              ;; Advance past 6-gen cooldown -> finite liveness: fresh seed succeeds cleanly!
              (.call rm2 .advance-gen! 6)
              (check (.call rm2 .seed-federated-champion! "kv-dram-pressure-boost" s-bad 140 min-r 1 4) => #t)
              (check (hash-get (.call rm2 .snapshot) "champions_count") => 1)))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? jpath) (delete-file jpath))))))))

    (test-case "9. Pure-Integer Exact-Sum Convex Lane-Weight Blend & Endpoint Exactness (Lean 4 Thms 4-5)"
      (let* ((lw-a '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15) (lookahead-ring . 10) (kv-paged . 45)))
             (lw-b '((amx-pretrans . 42) (spec-tree . 13) (cow-prefix . 18) (lookahead-ring . 11) (kv-paged . 16)))
             ;; Non-divisible alpha=33 tests exact rounding remainder distribution without drift!
             (bl33 (blend-lane-weights-convex lw-a lw-b 33))
             (bl0  (blend-lane-weights-convex lw-a lw-b 0))
             (bl100 (blend-lane-weights-convex lw-a lw-b 100)))
        (check bl0 => lw-a)
        (check bl100 => lw-b)
        ;; Exact sum conservation (= 100) AND strict per-lane convex hull [min, max]!
        (check (apply + (map cdr bl33)) => 100)
        (check (andmap (lambda (e)
                         (let* ((k  (car e))
                                (v  (cdr e))
                                (ca (cdr (assq k lw-a)))
                                (cb (cdr (assq k lw-b))))
                           (and (>= v (min ca cb)) (<= v (max ca cb)))))
                       bl33)
               => #t)))

    (test-case "10. Online Markov Regime Transition Prediction, Proactive Pre-Staging & JSON Persistence (Lean 4 Thm 6)"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (tri   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ tri rules) :list))
             ;; min-obs=3, min-conf=75%, prestage-alpha=30%
             (rm    (make-regime-champion-memory rules 'regime-markov-test 64 8 30 3 75))
             (lw-a  '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15) (lookahead-ring . 10) (kv-paged . 45)))
             (lw-b  '((amx-pretrans . 45) (spec-tree . 15) (cow-prefix . 15) (lookahead-ring . 10) (kv-paged . 15)))
             (s-a   (.mix (.o name: 'reg-a-champ lane-weights: lw-a
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 130 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-b   (.mix (.o name: 'reg-b-champ lane-weights: lw-b
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 135 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (win   (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t))
             (jpath (string-append "/tmp/kont-p45-markov-" (number->string (current-time-seconds)) "-"
                                   (number->string (random-integer 100000)) ".regimes.json")))
        (dynamic-wind
          void
          (lambda ()
            (check (.call rm .record-confirmed! s-a (%regime-metrics 'regime-a) 130 min-r 2) => #t)
            (check (.call rm .record-confirmed! s-b (%regime-metrics 'regime-b) 135 min-r 2) => #t)
            ;; Below min-obs (only 2 transitions A->B): predictor MUST fail closed (#f) & NOT pre-stage!
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (let-values (((p0 _c0 t0) (.call rm .predict-next-regime "kv-dram-pressure-boost")))
              (check p0 => #f)
              (check t0 => 2))
            ;; 3rd A->B transition crosses min-obs=3 with 100% confidence (>= 75%)!
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (let-values (((p1 c1 t1) (.call rm .predict-next-regime "kv-dram-pressure-boost")))
              (check p1 => "amx-prefill-clamp-boost")
              (check c1 => 100)
              (check t1 => 3))
            ;; When active incumbent ALREADY IS Regime A champion, `.propose` proactively emits
            ;; `predictive-regime-prestage` with exact 30% convex blend toward Regime B (`amx: 15->24, kv: 45->36`)!
            (let ((emitted '()))
              (.call rm .propose s-a win min-r 1 (%regime-metrics 'regime-a)
                     (lambda (nm lw . _) (set! emitted (cons (cons nm lw) emitted))))
              (check (length emitted) => 1)
              (check (caar emitted) => 'predictive-regime-prestage)
              (check (apply + (map cdr (cdar emitted))) => 100)
              (check (cdr (assq 'amx-pretrans (cdar emitted))) => 24)
              (check (cdr (assq 'kv-paged (cdar emitted))) => 36)
              (let* ((sn   (.call rm .snapshot))
                     (prom (render-overclock-prometheus-text
                             (hash ("self_evolution" (hash ("regime_memory" sn)))))))
                (check (hash-get sn "proactive_prestages_total") => 1)
                (check (%substr? prom "kontinuum_self_evolution_regime_proactive_prestages_total 1") => #t)))
            ;; Markov transition atlas survives atomic JSON v3 save/reload across restarts!
            (check (.call rm .save-json! jpath) => #t)
            (let ((rm2 (make-regime-champion-memory rules 'regime-markov-restored 64 8 30 3 75)))
              (.call rm2 .load-json! jpath min-r 1)
              (let-values (((p2 c2 t2) (.call rm2 .predict-next-regime "kv-dram-pressure-boost")))
                (check p2 => "amx-prefill-clamp-boost")
                (check c2 => 100)
                (check t2 => 3))))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? jpath) (delete-file jpath))))))))

    (test-case "11. Bounded Non-Stationary Markov Row Halving Adapts Quickly to Day->Night Drift (Lean 4 Thm 7)"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             ;; Row cap = 8 -> fast O(log 8) adaptation from daytime A->B to nighttime A->C!
             (rm    (make-regime-champion-memory rules 'regime-drift-test 64 8 30 3 75 8)))
        ;; Daytime: 20 transitions A->B (row stays bounded <= 9 via halving, NEVER grows to 20!)
        (let lp ((i 0))
          (when (< i 20)
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (lp (+ i 1))))
        (let-values (((p1 c1 t1) (.call rm .predict-next-regime "kv-dram-pressure-boost")))
          (check p1 => "amx-prefill-clamp-boost")
          (check c1 => 100)
          (check (<= t1 9) => #t))
        ;; Nighttime drift: just 12 transitions A->C overtake daytime A->B with >= 75% confidence!
        (let lp ((i 0))
          (when (< i 12)
            (.call rm .record-transition! "kv-dram-pressure-boost" "spec-accept-boost")
            (lp (+ i 1))))
        (let-values (((p2 c2 _t2) (.call rm .predict-next-regime "kv-dram-pressure-boost")))
          (check p2 => "spec-accept-boost")
          (check (>= c2 75) => #t))))

    (test-case "12. Closed-Loop Hit/Miss Adaptive Pre-Stage Alpha Damping & Zero-Overhead Shutdown (Lean 4 Thms 8-9)"
      ;; Pure finite-step damping: 7 consecutive misses drive any alpha <= 100 strictly to 0!
      (let lp ((k 0) (a 100))
        (if (= k 7)
          (check a => 0)
          (lp (+ k 1) (update-adaptive-prestage-alpha a 100 #f))))
      (check (update-adaptive-prestage-alpha 15 30 #t) => 22)
      ;; Live regime-memory closed-loop feedback: miss halves alpha (30->15), hit recovers (15->22) + Prometheus!
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             (rm    (make-regime-champion-memory rules 'regime-adapt-alpha 64 8 30 3 75 32))
             (s-a   (.mix (.o name: 'aa-a lane-weights: '((amx-pretrans . 15) (spec-tree . 15) (cow-prefix . 15)
                                                          (lookahead-ring . 10) (kv-paged . 45))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 130 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-b   (.mix (.o name: 'aa-b lane-weights: '((amx-pretrans . 45) (spec-tree . 15) (cow-prefix . 15)
                                                          (lookahead-ring . 10) (kv-paged . 15))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 135 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (win   (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t)))
        (.call rm .record-confirmed! s-a (%regime-metrics 'regime-a) 130 min-r 2)
        (.call rm .record-confirmed! s-b (%regime-metrics 'regime-b) 135 min-r 2)
        (let lp ((i 0))
          (when (< i 6)
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (lp (+ i 1))))
        ;; Pre-stage predicts Regime B while in Regime A -> actual next regime is 'steady (MISS -> alpha 30 -> 15!)
        (.call rm .propose s-a win min-r 1 (%regime-metrics 'regime-a) (lambda _ (void)))
        (.call rm .propose s-a win min-r 1 (%regime-metrics 'steady)   (lambda _ (void)))
        (let ((sn1 (.call rm .snapshot)))
          (check (hash-get sn1 "prestage_misses_total") => 1)
          (check (hash-get sn1 "effective_prestage_alpha_x100") => 15))
        ;; Return to Regime A, pre-stage predicts Regime B -> actual next regime IS Regime B (HIT -> alpha 15 -> 22!)
        (.call rm .propose s-a win min-r 1 (%regime-metrics 'regime-a) (lambda _ (void)))
        (.call rm .propose s-a win min-r 1 (%regime-metrics 'regime-b) (lambda _ (void)))
        (let* ((sn2  (.call rm .snapshot))
               (prom (render-overclock-prometheus-text
                       (hash ("self_evolution" (hash ("regime_memory" sn2)))))))
          (check (hash-get sn2 "prestage_hits_total") => 1)
          (check (hash-get sn2 "effective_prestage_alpha_x100") => 22)
          (check (%substr? prom "kontinuum_self_evolution_regime_prestage_hits_total 1") => #t)
          (check (%substr? prom "kontinuum_self_evolution_regime_prestage_misses_total 1") => #t)
          (check (%substr? prom "kontinuum_self_evolution_regime_prestage_alpha_x100 22") => #t))))))
