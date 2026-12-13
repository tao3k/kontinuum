;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 36 Production Integration Suite (`heterogeneous-federated-utility-e2e-test.ss`):
;;;   1. Pure Bayesian conservative utility shrinkage & hardware-scale-invariant
;;;      projection (`Lean 4 Theorem 17`).
;;;   2. Bidirectional Heterogeneous-Silicon Federated Evolution over Live Encrypted mTLS:
;;;      - Slow edge node (100 tok/s) discovers a +30% breakthrough (`u=130, n=8`),
;;;        gossips sealed FNV-64 proposal to Fast flagship node (400 tok/s) -> Fast
;;;        node projects shrunk gain > 400 and ADOPTS slow node's strategy!
;;;      - Fast flagship node (400 tok/s) sends a -15% degrading strategy (`u=85, n=4`)
;;;        to Slow edge node (100 tok/s) -> Slow node projects shrunk ratio < 100 and
;;;        REJECTS it fail-closed WITHOUT promotion or rollback!
;;;      - Single-bit tamper of `empirical_utility_x100` or `evidence_count` fails FNV-64
;;;        verification and quarantines immediately.
;;;   3. Physical `'lookahead-ring` Async Prefetch Slice Budget Actuator (`Lean 4 Thm 18`):
;;;      - Workload-feedback `'lookahead-prefetch-stall-boost` reacts to `kv_pf_partial_waits`
;;;        and dynamically scales live `kv-slice-slabs-config` + Prometheus gauge;
;;;      - Collapses immediately to `min-slabs` under `host-pressure = 2`.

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
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/bridge
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble)

(export heterogeneous-federated-utility-e2e-test)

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
                  (make-completion-fifo-gate 'hfed-q) #f '()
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

(def %p36-pass (string->utf8 "kont-p36-hetero-federated-test"))

(def (%make-mtls-node root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p36-pass))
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

(def heterogeneous-federated-utility-e2e-test
  (test-suite "Phase 36: Hardware-Normalized Federated Bayesian Utility & Lookahead Actuator"

    (test-case "1. Bayesian Conservative Utility Shrinkage & Scale-Invariant Projection (Lean 4 Thm 17)"
      (check (shrink-federated-utility-x100 130 0 4) => 100)
      (check (shrink-federated-utility-x100 125 1 4) => 105)
      (check (shrink-federated-utility-x100 125 12 4) => 118)
      (check (shrink-federated-utility-x100 80 4 4) => 90)
      ;; Slow-node breakthrough (+25%, n=12) projects > 400 onto 400 tok/s flagship
      (check (> (project-federated-tok-s 400 100 125 12 4) 400) => #t)
      ;; Fast-node regression (-20%, n=4) projects < 100 onto 100 tok/s edge node (blocks poisoning!)
      (check (< (project-federated-tok-s 100 400 80 4 4) 100) => #t)
      ;; Zero-evidence raw proposal preserves observed-tok-s cleanly
      (check (project-federated-tok-s 100 400 100 0 4) => 400))

    (test-case "2. Bidirectional Heterogeneous-Silicon mTLS Transfer & Utility Tamper Rejection"
      (let* ((mib    1048576)
             (min-r  (* 4 mib))
             (ep     200)
             (expire (+ (current-time-seconds) 3600))
             (rks    (make-memory-keystore %p36-pass))
             (rdid   (Keystore-generate-key! rks))
             (rcap   (open-capability-context ":memory:" rks)))
        (let-values (((_ks-s _cap-s did-slow host-slow) (%make-mtls-node rcap rdid expire))
                     ((_ks-f _cap-f did-fast host-fast) (%make-mtls-node rcap rdid expire)))
          (dynamic-wind
            void
            (lambda ()
              (let* ((addr-slow (ensemble-host-listen! host-slow (InetAddress localhost4 0)))
                     (addr-fast (ensemble-host-listen! host-fast (InetAddress localhost4 0)))
                     (inb-slow  (new-federated-strategy-inbox did-slow 5))
                     (inb-fast  (new-federated-strategy-inbox did-fast 5))
                     (rx-fast-c (make-completion 'rx-fast-win))
                     (rx-slow-c (make-completion 'rx-slow-deg))
                     (rx-tam-c  (make-completion 'rx-fast-tam))
                     (act-fast  (spawn-federated-strategy-gossip-actor!
                                  host-fast "fed-strategy-gossip" inb-fast
                                  (lambda (prop ok?)
                                    (cond
                                     ((and ok? (eq? (federated-strategy-proposal-strategy-name prop) 'slow-node-breakthrough))
                                      (completion-try-post! rx-fast-c #t))
                                     ((not ok?)
                                      (completion-try-post! rx-tam-c #t))))))
                     (act-slow  (spawn-federated-strategy-gossip-actor!
                                  host-slow "fed-strategy-gossip" inb-slow
                                  (lambda (prop ok?)
                                    (when (and ok? (eq? (federated-strategy-proposal-strategy-name prop) 'fast-host-loser))
                                      (completion-try-post! rx-slow-c #t)))))
                     (_c1       (ensemble-host-connect! host-slow did-fast (list addr-fast)))
                     (_c2       (ensemble-host-connect! host-fast did-slow (list addr-slow)))
                     (base-lw   default-live-server-lane-weights)
                     (fast-base (.mix (.o name: 'fast-base lane-weights: base-lw cooldown-epochs: 2
                                          host-reserve-bytes: min-r predicted-tok-s: 400
                                          predicted-host-avail-bytes: (* 8 mib))
                                      OverclockStrategyCandidate.))
                     (slow-base (.mix (.o name: 'slow-base lane-weights: base-lw cooldown-epochs: 2
                                          host-reserve-bytes: min-r predicted-tok-s: 100
                                          predicted-host-avail-bytes: (* 8 mib))
                                      OverclockStrategyCandidate.))
                     (ctrl-fast (new-self-evolution-controller fast-base min-r 1
                                  (list (make-federated-shadow-mutator inb-fast (lambda () ep) 'fed-fast 4)) '()))
                     (ctrl-slow (new-self-evolution-controller slow-base min-r 1
                                  (list (make-federated-shadow-mutator inb-slow (lambda () ep) 'fed-slow 4)) '()))
                     (win-strat (.mix (.o name: 'slow-node-breakthrough
                                          lane-weights: '((amx-pretrans . 20) (spec-tree . 25)
                                                          (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 25))
                                          cooldown-epochs: 2 host-reserve-bytes: min-r
                                          predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                                      OverclockStrategyCandidate.))
                     (bad-strat (.mix (.o name: 'fast-host-loser
                                          lane-weights: '((amx-pretrans . 50) (spec-tree . 10)
                                                          (cow-prefix . 15) (lookahead-ring . 5) (kv-paged . 20))
                                          cooldown-epochs: 2 host-reserve-bytes: min-r
                                          predicted-tok-s: 400 predicted-host-avail-bytes: (* 8 mib))
                                      OverclockStrategyCandidate.)))
                ;; (A) Slow node (100 tok/s) gossips a +30% breakthrough (u=130, n=8) to Fast node (400 tok/s)
                (let ((p-win (seal-federated-strategy-proposal did-slow ep win-strat 100 130 8)))
                  (publish-federated-strategy-over-mesh! host-slow (list did-fast) "fed-strategy-gossip" p-win)
                  (check (completion-wait! rx-fast-c) => #t)
                  ;; Fast node runs at 400 tok/s -> shrunk_u=(8*130+4*100)/12=120 -> projected=480 > 400 -> ADOPTED!
                  (let* ((w-fast (make-overclock-telemetry-window 400 0 0 0 0 0 (* 8 mib) 0 #t))
                         (rf     (self-evolution-step! ctrl-fast w-fast)))
                    (check (self-evolution-step-result-action rf) => 'pareto-promoted)
                    (check (self-evolution-step-result-active-name rf) => 'slow-node-breakthrough)))

                ;; (B) Fast node (400 tok/s) gossips a -15% degrading strategy (u=85, n=4) to Slow node (100 tok/s)
                (let ((p-deg (seal-federated-strategy-proposal did-fast ep bad-strat 400 85 4)))
                  (publish-federated-strategy-over-mesh! host-fast (list did-slow) "fed-strategy-gossip" p-deg)
                  (check (completion-wait! rx-slow-c) => #t)
                  ;; Slow node runs at 100 tok/s -> shrunk_u=(4*85+4*100)/8=92 -> projected=92 < 100 -> KEEP INCUMBENT!
                  (let* ((w-slow (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t))
                         (rs     (self-evolution-step! ctrl-slow w-slow)))
                    (check (self-evolution-step-result-action rs) => 'keep-incumbent)
                    (check (self-evolution-step-result-active-name rs) => 'slow-base)))

                ;; (C) Tampering `empirical_utility_x100` in transit breaks FNV-64 -> quarantined!
                (let* ((p-ok  (seal-federated-strategy-proposal did-slow ep bad-strat 100 85 4))
                       (p-tam (make-federated-strategy-proposal
                                did-slow ep 'tampered-utility-attack
                                (federated-strategy-proposal-lane-weights p-ok)
                                2 min-r 100 #t
                                (federated-strategy-proposal-payload-fnv64 p-ok)
                                200 99)))
                  (publish-federated-strategy-over-mesh! host-slow (list did-fast) "fed-strategy-gossip" p-tam)
                  (check (completion-wait! rx-tam-c) => #t)
                  (check (>= (hash-get (inbox-stats inb-fast) "quarantine_count") 1) => #t))))
            (lambda ()
              (ensemble-host-close! host-slow)
              (ensemble-host-close! host-fast))))))

    (test-case "3. Physical Lookahead-Ring Prefetch Actuator, Stall Boost & CRIT Yield (Lean 4 Thm 18)"
      (check (compute-safe-lookahead-prefetch-cap 327680 4096 8 256 0) => 80)
      (check (compute-safe-lookahead-prefetch-cap 327680 4096 8 256 2) => 8)
      (check (compute-safe-lookahead-prefetch-cap 9999999 4096 8 256 0) => 256)
      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p36-lookahead" 64 4096)))
        (let* ((mib   1048576)
               (pr-b  (box 0))
               (raw-b (box (hash ("kv_dram_hits" 10) ("kv_dram_misses" 0)
                                 ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                 ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
                                 ("causal_kv_invalidations" 0)
                                 ("kv_pf_partial_waits" 5) ("kv_pf_zero_stall_hits" 0)))))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              lookahead-bytes-per-slab: 4096
                              lookahead-min-slabs: 8
                              lookahead-max-slabs: 256
                              on-lookahead-slabs-update!: set-kv-slice-slabs-cap!
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) (unbox pr-b)))
                              extra-metrics-fn: (lambda () (unbox raw-b))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Wave 1: baseline `lookahead-ring = 10%` of 3 MiB = 314,572 B / 4096 = 76 slabs
                    (.call orch .observe-wave! 4 8000)
                    (check (kv-slice-slabs-config) => 76)
                    ;; Wave 2: `kv_pf_partial_waits = 5` fires `lookahead-prefetch-stall-boost` (10% -> 18%):
                    ;; `3 MiB * 18% / 4096 = 138` slabs!
                    (.call orch .observe-wave! 4 8000)
                    (let* ((snap (:- (.call orch .telemetry-snapshot) :t))
                           (prom (render-overclock-prometheus-text snap)))
                      (check (hash-get (hash-get (hash-get snap "self_evolution") "active_strategy") "name")
                             => "lookahead-prefetch-stall-boost")
                      (check (kv-slice-slabs-config) => 138)
                      (check (%substr? prom "kontinuum_lane_lookahead_prefetch_slabs_cap 138") => #t))
                    ;; Wave 3: CRIT host pressure (2) -> immediate collapse to `min-slabs = 8`!
                    (set-box! pr-b 2)
                    (.call orch .observe-wave! 4 8000)
                    (check (kv-slice-slabs-config) => 8))
                  (lambda ()
                    (.call orch .shutdown!)
                    (set-kv-slice-slabs-cap! 0)))))
            (lambda ()
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy m))))))

    (test-case "4. Multi-Peer Sybil-Capped Pooled Bayesian Consensus (Lean 4 Consensus Thms 1-2)"
      ;; 3 honest peers agreeing reinforce each other: (4*120 + 6*126 + 2*114) / 12 = 122
      (let-values (((pu pn) (pool-peer-evidence-x100 '((120 . 4) (126 . 6) (114 . 2)) 16)))
        (check pu => 122)
        (check pn => 12))
      ;; Sybil peer claiming n=99999 gets capped to 16 -> overruled by 2 honest peers reporting u=70!
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (lw    '((amx-pretrans . 25) (spec-tree . 15) (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 30)))
             (s-syb (.mix (.o name: 'sybil-strategy lane-weights: lw cooldown-epochs: 2
                              host-reserve-bytes: min-r predicted-tok-s: 300 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-con (.mix (.o name: 'honest-consensus lane-weights: lw cooldown-epochs: 3
                              host-reserve-bytes: (* 5 mib) predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (inb   (new-federated-strategy-inbox "local-node" 5)))
        ;; Sybil peer spams 5 proposals with u=150, n=99999 from the SAME origin -> deduplicated to 1 vote capped at 16!
        (for-each
          (lambda (ep)
            (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-sybil" ep s-syb 400 150 99999)))
          '(10 11 12 13 14))
        ;; 2 honest peers report u=70, n=16 -> pooled u = (16*150 + 16*70 + 16*70) / 48 = 96 < 100!
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-h1" 14 s-syb 400 70 16))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-h2" 14 s-syb 400 70 16))
        ;; 3 honest peers agree on 'honest-consensus (max reserve = 5 MiB, max cd = 3)
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-h1" 14 s-con 100 120 4))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-h2" 14 s-con 100 126 6))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "peer-h3" 14 s-con 100 114 2))
        (let* ((raw    (inbox-drain-admissible! inb 14 min-r 1))
               (pooled (pool-admissible-proposals raw 16 0))
               (p-syb  (find (lambda (p) (eq? (federated-strategy-proposal-strategy-name p) 'sybil-strategy)) pooled))
               (p-con  (find (lambda (p) (eq? (federated-strategy-proposal-strategy-name p) 'honest-consensus)) pooled)))
          (check (length pooled) => 2)
          (check (federated-strategy-proposal-evidence-count p-syb) => 48)
          (check (federated-strategy-proposal-empirical-utility-x100 p-syb) => 96)
          ;; Sybil strategy projects < 100 -> blocked from hijacking local 100 tok/s host!
          (check (< (project-federated-tok-s 100 400
                      (federated-strategy-proposal-empirical-utility-x100 p-syb)
                      (federated-strategy-proposal-evidence-count p-syb) 4)
                    100)
                 => #t)
          (check (federated-strategy-proposal-evidence-count p-con) => 12)
          (check (federated-strategy-proposal-empirical-utility-x100 p-con) => 122)
          (check (federated-strategy-proposal-cooldown-epochs p-con) => 3)
          (check (federated-strategy-proposal-host-reserve-bytes p-con) => (* 5 mib)))))

    (test-case "5. Adaptive Cadence Dilation, Zero-Lag Snap-Back & Wave-Latency SLA Guard (Lean 4 Thms 3-4)"
      (check (compute-adaptive-cadence-period 2 0 16) => 2)
      (check (compute-adaptive-cadence-period 2 1 16) => 4)
      (check (compute-adaptive-cadence-period 2 2 16) => 8)
      (check (compute-adaptive-cadence-period 2 9 16) => 16)
      (check (wave-latency-sla-allow? 15000 12000) => #t)
      (check (wave-latency-sla-allow? 15000 25000) => #f)
      (check (wave-latency-sla-allow? 0 99999) => #t)

      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p37-adapt-sla" 64 4096)))
        (let ((mib 1048576))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 2
                              adaptive-max-waves: 16
                              max-wave-us: 15000
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              usable-bytes-fn: (lambda () (* 48 mib))
                              floor-bytes-fn:  (lambda () (* 8 mib))
                              probe-fn:        (lambda () (values (* 7 mib) 0))
                              mutators:        '())))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Waves 1..2 with no candidates -> fires at wave 2 ('fail-closed-rollback -> non-steady),
                    ;; let's supply a candidate equal to incumbent so it returns 'keep-incumbent and dilates 2 -> 4!
                    (let ((same-c (.mix (.o name: 'same-speed-cand
                                            lane-weights: default-live-server-lane-weights
                                            cooldown-epochs: 2
                                            host-reserve-bytes: (* 4 mib)
                                            predicted-tok-s: 100
                                            predicted-host-avail-bytes: (* 7 mib))
                                        OverclockStrategyCandidate.))
                          (fast-c (.mix (.o name: 'fast-but-high-tail
                                            lane-weights: '((amx-pretrans . 25) (spec-tree . 25)
                                                            (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 20))
                                            cooldown-epochs: 2
                                            host-reserve-bytes: (* 4 mib)
                                            predicted-tok-s: 9000
                                            predicted-host-avail-bytes: (* 7 mib))
                                        OverclockStrategyCandidate.)))
                      (.call orch .observe-wave! 4 8000)
                      (.call orch .observe-wave! 4 8000 (list same-c))
                      (let* ((ev1 (hash-get (.call orch .telemetry-snapshot) "self_evolution"))
                             (ac1 (hash-get ev1 "adaptive_cadence")))
                        ;; Steady keep-incumbent dilated period 2 -> 4 (next fire at wave 6)!
                        (check (hash-get ev1 "generation") => 1)
                        (check (hash-get ac1 "current_period") => 4)
                        (check (hash-get ac1 "next_fire_seq") => 6))
                      ;; Waves 3, 4, 5 skipped cleanly (generation stays 1 -> 2x idle overhead saved!)
                      (.call orch .observe-wave! 4 8000)
                      (.call orch .observe-wave! 4 8000)
                      (.call orch .observe-wave! 4 8000)
                      (check (hash-get (hash-get (.call orch .telemetry-snapshot) "self_evolution") "generation") => 1)
                      ;; Wave 6 fires & promotes `fast-but-high-tail` -> adaptive cadence SNAPS BACK 4 -> 2 (next fire at wave 8)!
                      (.call orch .observe-wave! 4 8000 (list fast-c))
                      (let* ((ev2 (hash-get (.call orch .telemetry-snapshot) "self_evolution"))
                             (ac2 (hash-get ev2 "adaptive_cadence")))
                        (check (hash-get (hash-get ev2 "active_strategy") "name") => "fast-but-high-tail")
                        (check (hash-get ac2 "current_period") => 2)
                        (check (hash-get ac2 "next_fire_seq") => 8))
                      ;; Waves 7..8: throughput rises (32 tok / 25000 us = 1280 tok/s > 500 baseline!),
                      ;; BUT avg_wave_us = 25000 > max_wave_us (15000) -> SLA guard forces FAIL-CLOSED ROLLBACK!
                      (.call orch .observe-wave! 32 25000)
                      (.call orch .observe-wave! 32 25000)
                      (let ((ev3 (hash-get (.call orch .telemetry-snapshot) "self_evolution")))
                        (check (hash-get ev3 "rollbacks") => 1)
                        (check (hash-get (hash-get ev3 "active_strategy") "name") => "live-server-baseline"))))
                  (lambda () (.call orch .shutdown!)))))
            (lambda ()
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy m))))))

    (test-case "6. Content-Addressed Disjoint Consensus Pools & LCB Dispersion Rejection (Lean 4 Thms 5 & 7)"
      ;; Unanimous consensus has MAD=0 -> zero distortion
      (let-values (((u n m) (pool-peer-evidence-lcb-x100 '((120 . 4) (120 . 6)) 16 50)))
        (check u => 120) (check n => 10) (check m => 0))
      ;; Polarized disagreement (160 vs 70, naive mean=115, MAD=45) -> LCB=93 < 100 REJECTED!
      (let-values (((u n m) (pool-peer-evidence-lcb-x100 '((160 . 8) (70 . 8)) 16 50)))
        (check u => 93) (check n => 16) (check m => 45))
      ;; Same strategy name `'composite-workload-adapt` with DIFFERENT lane weights stay disjoint!
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (lw-a  '((amx-pretrans . 23) (spec-tree . 25) (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 22)))
             (lw-b  '((amx-pretrans . 5)  (spec-tree . 35) (cow-prefix . 10) (lookahead-ring . 5)  (kv-paged . 45)))
             (s-a   (.mix (.o name: 'composite-workload-adapt lane-weights: lw-a cooldown-epochs: 2
                              host-reserve-bytes: min-r predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (s-b   (.mix (.o name: 'composite-workload-adapt lane-weights: lw-b cooldown-epochs: 2
                              host-reserve-bytes: min-r predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (inb   (new-federated-strategy-inbox "local-lcb" 5)))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "p1" 20 s-a 200 128 8))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "p2" 20 s-a 200 128 8))
        ;; Polarized pair on lw-b (160 vs 70) -> separate pool penalized to LCB=93!
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "p3" 20 s-b 200 160 8))
        (inbox-ingest-proposal! inb (seal-federated-strategy-proposal "p4" 20 s-b 200 70 8))
        (let* ((raw    (inbox-drain-admissible! inb 20 min-r 1))
               (pooled (pool-admissible-proposals raw 16 50)))
          (check (length pooled) => 2)
          (let ((pa (find (lambda (p) (string=? (canonical-lane-weights-key (federated-strategy-proposal-lane-weights p))
                                                (canonical-lane-weights-key lw-a))) pooled))
                (pb (find (lambda (p) (string=? (canonical-lane-weights-key (federated-strategy-proposal-lane-weights p))
                                                (canonical-lane-weights-key lw-b))) pooled)))
            (check (federated-strategy-proposal-empirical-utility-x100 pa) => 128)
            (check (federated-strategy-proposal-empirical-utility-x100 pb) => 93)))))

    (test-case "7. 5th-Lane AMX Prefill Chunk Actuator (5/5 Production Lanes) & CRIT Yield (Lean 4 Thm 6)"
      (check (compute-safe-amx-prefill-chunk-cap 524288 4096 32 256 0) => 128)
      (check (compute-safe-amx-prefill-chunk-cap 524288 4096 32 256 2) => 32)
      (check (compute-safe-amx-prefill-chunk-cap 9999999 4096 32 256 0) => 256)
      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p38-amx5" 64 4096)))
        (let* ((mib  1048576)
               (pr-b (box 0)))
          (dynamic-wind
            void
            (lambda ()
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 4
                              actuator-every: 1
                              reserve-bytes: (* 4 mib)
                              amx-bytes-per-token: 8192
                              amx-min-chunk: 32
                              amx-max-chunk: 256
                              on-amx-chunk-update!: set-adaptive-prefill-chunk-cap!
                              usable-bytes-fn: (lambda () (* 48 mib))
                              floor-bytes-fn:  (lambda () (* 8 mib))
                              probe-fn:        (lambda () (values (* 7 mib) (unbox pr-b)))
                              mutators:        '())))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Baseline `amx-pretrans = 35%` of 3 MiB = 1,101,004 B / 8192 = 134 tokens!
                    (.call orch .observe-wave! 4 8000)
                    (check (adaptive-prefill-chunk-cap) => 134)
                    (let* ((snap (:- (.call orch .telemetry-snapshot) :t))
                           (prom (render-overclock-prometheus-text snap)))
                      (check (%substr? prom "kontinuum_lane_amx_prefill_chunk_cap 134") => #t))
                    ;; CRIT host pressure (2) -> immediate collapse to `min-chunk = 32`!
                    (set-box! pr-b 2)
                    (.call orch .observe-wave! 4 8000)
                    (check (adaptive-prefill-chunk-cap) => 32))
                  (lambda ()
                    (.call orch .shutdown!)
                    (set-adaptive-prefill-chunk-cap! 0)))))
            (lambda ()
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy m))))))

    (test-case "8. Adversarial Self-Evolution Daemon Exception Resilience (Zero Deadlock)"
      (let* ((mib    1048576)
             (min-r  (* 4 mib))
             (boom-b (box #t))
             (bad-m  (.mix (.o name: 'adversarial-boom-mutator
                               .propose:
                                 (lambda (_inc _win _mr _mc _ex _add!)
                                   (when (unbox boom-b)
                                     (error "simulated-third-party-mutator-crash"))))
                           EvolutionMutatorProto.))
             (base   (.mix (.o name: 'daemon-resil-base
                               lane-weights: default-live-server-lane-weights
                               cooldown-epochs: 2
                               host-reserve-bytes: min-r
                               predicted-tok-s: 100
                               predicted-host-avail-bytes: (* 8 mib))
                           OverclockStrategyCandidate.))
             (ctrl   (new-self-evolution-controller base min-r 1 (list bad-m) '()))
             (dm     (start-self-evolution-daemon! ctrl))
             (w-ok   (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t)))
        (dynamic-wind
          void
          (lambda ()
            ;; Tick 1: mutator throws -> MUST surface error immediately (NEVER hang completion-wait!)
            (let ((caught? (with-catch (lambda (_) #t)
                             (lambda ()
                               (trigger-self-evolution-tick! dm w-ok)
                               #f))))
              (check caught? => #t))
            ;; Tick 2: fault cleared -> SAME daemon thread is still alive and serves next tick cleanly!
            (set-box! boom-b #f)
            (let ((r2 (trigger-self-evolution-tick! dm w-ok)))
              (check (self-evolution-step-result-generation r2) => 1)))
          (lambda () (stop-self-evolution-daemon! dm)))))

    (test-case "9. Dynamic Richest-Donor Homeostasis & 5th-Lane Prefill-Clamp Recovery (Lean 4 Thms 8 & 10)"
      ;; Drained `amx-pretrans = 5%`, fat `kv-paged = 50%` -> `'auto` donor dynamically picks `'kv-paged`!
      (let* ((drained '((amx-pretrans . 5) (spec-tree . 15) (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 50)))
             (donor   (pick-richest-donor-lane drained 'amx-pretrans 5))
             (rebal   (shift-lane-weight-conserving drained 'auto 'amx-pretrans 10 5)))
        (check donor => 'kv-paged)
        (check (cdr (assq 'amx-pretrans rebal)) => 15)
        (check (cdr (assq 'kv-paged rebal)) => 40)
        (check (apply + (map cdr rebal)) => 100))
      ;; Live server orchestrator recovers drained `amx-pretrans` on `prefill_chunk_clamped_waves > 0`!
      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p39-homeostasis" 64 4096)))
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
                              amx-bytes-per-token: 8192
                              amx-min-chunk: 32
                              amx-max-chunk: 256
                              on-amx-chunk-update!: set-adaptive-prefill-chunk-cap!
                              usable-bytes-fn:  (lambda () (* 48 mib))
                              floor-bytes-fn:   (lambda () (* 8 mib))
                              probe-fn:         (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn: (lambda ()
                                                  (hash ("kv_dram_hits" 20) ("kv_dram_misses" 0)
                                                        ("radix_live_entries" 0) ("radix_evicted_total" 0)
                                                        ("spec_drafted_tokens" 0) ("spec_accepted_tokens" 0)
                                                        ("causal_kv_invalidations" 0)
                                                        ("kv_pf_partial_waits" 0) ("kv_pf_zero_stall_hits" 0)
                                                        ("prefill_chunk_clamped_waves" 6)))
                              mutators:         (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Wave 1: baseline `amx-pretrans = 35%` -> 134 tokens
                    (.call orch .observe-wave! 4 8000)
                    (check (adaptive-prefill-chunk-cap) => 134)
                    ;; Wave 2: `prefill_chunk_clamped_waves = 6` triggers `amx-prefill-clamp-boost`
                    ;; (`'auto` reclaims 10% from richest non-target lane `kv-paged` or `cow-prefix` -> `amx = 45%` = 172 tokens!)
                    (.call orch .observe-wave! 4 8000)
                    (let ((ev (hash-get (.call orch .telemetry-snapshot) "self_evolution")))
                      (check (hash-get (hash-get ev "active_strategy") "name") => "amx-prefill-clamp-boost")
                      (check (adaptive-prefill-chunk-cap) => 172)))
                  (lambda ()
                    (.call orch .shutdown!)
                    (set-adaptive-prefill-chunk-cap! 0)))))
            (lambda ()
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy m))))))

    (test-case "10. Content-Addressed Local Taboo & Empirical Utility Isolation (Lean 4 Thm 9)"
      (let* ((mib   1048576)
             (min-r (* 4 mib))
             (base  (.mix (.o name: 'p39-base lane-weights: default-live-server-lane-weights
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             ;; Same strategy name `'composite-workload-adapt`, TWO distinct weight vectors!
             (c-bad (.mix (.o name: 'composite-workload-adapt
                              lane-weights: '((amx-pretrans . 5) (spec-tree . 35) (cow-prefix . 10)
                                              (lookahead-ring . 5) (kv-paged . 45))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (c-ok  (.mix (.o name: 'composite-workload-adapt
                              lane-weights: '((amx-pretrans . 25) (spec-tree . 20) (cow-prefix . 20)
                                              (lookahead-ring . 10) (kv-paged . 25))
                              cooldown-epochs: 2 host-reserve-bytes: min-r
                              predicted-tok-s: 160 predicted-host-avail-bytes: (* 8 mib))
                          OverclockStrategyCandidate.))
             (ctrl  (new-self-evolution-controller base min-r 1 '() '() 4 64 40 #t))
             (w-ok  (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t))
             (w-bad (make-overclock-telemetry-window 60  0 0 0 0 0 (* 8 mib) 0 #t)))
        ;; Gen 1: promote c-bad
        (check (self-evolution-step-result-action (self-evolution-step! ctrl w-ok (list c-bad))) => 'pareto-promoted)
        ;; Gen 2: c-bad regresses -> rollback + taboo on `(composite-workload-adapt, W_bad)`!
        (check (self-evolution-step-result-action (self-evolution-step! ctrl w-bad '())) => 'regression-rollback)
        ;; Gen 3: re-offering exact c-bad is STRICTLY BLOCKED, while c-ok (same name, DIFFERENT weights!) PROMOTES!
        (let ((r3 (self-evolution-step! ctrl w-ok (list c-bad c-ok))))
          (check (self-evolution-step-result-action r3) => 'pareto-promoted)
          (check (canonical-lane-weights-key (strategy-lane-weights (self-evolution-step-result-active-strategy r3)))
                 => (canonical-lane-weights-key (strategy-lane-weights c-ok))))))

    (test-case "11. Full-Graph Multi-Donor Water-Filling When Primary Donor Exhausted (Lean 4 Thms 11-12)"
      ;; Primary donor `amx-pretrans` is at floor 5%, `spec-tree = 12` (surplus 7), `cow-prefix = 12` (surplus 7),
      ;; `lookahead-ring = 11` (surplus 6), `kv-paged = 60` -> requesting +12 for `kv-paged` water-fills 7 + 5 across 2 donors!
      (let* ((lw0 '((amx-pretrans . 5) (spec-tree . 12) (cow-prefix . 12) (lookahead-ring . 11) (kv-paged . 60)))
             (wf  (shift-lane-weight-waterfill lw0 'amx-pretrans 'kv-paged 12 5)))
        (check (cdr (assq 'kv-paged wf)) => 72)
        (check (cdr (assq 'amx-pretrans wf)) => 5)
        (check (apply + (map cdr wf)) => 100)
        (check (andmap (lambda (e) (>= (cdr e) 5)) wf) => #t))
      ;; Even requesting +99 saturates cleanly at every donor's floor (5%), transferring exact total surplus (20 -> 80)!
      (let* ((lw0 '((amx-pretrans . 5) (spec-tree . 12) (cow-prefix . 12) (lookahead-ring . 11) (kv-paged . 60)))
             (sat (shift-lane-weight-waterfill lw0 'amx-pretrans 'kv-paged 99 5)))
        (check (cdr (assq 'kv-paged sat)) => 80)
        (check (apply + (map cdr sat)) => 100)
        (check (andmap (lambda (e) (>= (cdr e) 5)) sat) => #t)))

    (test-case "12. Contextual Regime Champion Memory O(1) Recall, Fail-Closed Gate & Prometheus (Lean 4 Thms 13-14)"
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ mut rules) :list))
             (m-st  (hash ("kv_dram_hits" 20) ("kv_dram_misses" 0) ("prefill_chunk_clamped_waves" 0)))
             (m-a   (hash ("kv_dram_hits" 2)  ("kv_dram_misses" 12) ("prefill_chunk_clamped_waves" 0)))
             (m-b   (hash ("kv_dram_hits" 20) ("kv_dram_misses" 0) ("prefill_chunk_clamped_waves" 6)))
             (m-ab  (hash ("kv_dram_hits" 2)  ("kv_dram_misses" 12) ("prefill_chunk_clamped_waves" 6))))
        ;; 12a. Open rule-derived regime classification is deterministic & order-independent (zero hardcoded enums!)
        (check (classify-workload-regime rules m-st) => "steady")
        (check (classify-workload-regime rules m-a)  => "kv-dram-pressure-boost")
        (check (classify-workload-regime rules m-b)  => "amx-prefill-clamp-boost")
        (check (classify-workload-regime rules m-ab) => "amx-prefill-clamp-boost+kv-dram-pressure-boost")
        (check (classify-workload-regime (reverse rules) m-ab)
               => (classify-workload-regime rules m-ab))
        ;; 12b. Monotonic utility update & fail-closed admission on record + recall (Lean 4 Thms 13-14)
        (let* ((mib   1048576)
               (min-r (* 4 mib))
               (mem   (make-regime-champion-memory rules))
               (s-ok  (.mix (.o name: 'reg-a-champ-1
                                lane-weights: '((amx-pretrans . 23) (spec-tree . 15) (cow-prefix . 15)
                                                (lookahead-ring . 10) (kv-paged . 37))
                                cooldown-epochs: 2 host-reserve-bytes: min-r ulp0-clean?: #t
                                predicted-tok-s: 120 predicted-host-avail-bytes: (* 8 mib))
                            OverclockStrategyCandidate.))
               (s-hi  (.mix (.o name: 'reg-a-champ-2
                                lane-weights: '((amx-pretrans . 20) (spec-tree . 15) (cow-prefix . 15)
                                                (lookahead-ring . 10) (kv-paged . 40))
                                cooldown-epochs: 2 host-reserve-bytes: min-r ulp0-clean?: #t
                                predicted-tok-s: 130 predicted-host-avail-bytes: (* 8 mib))
                            OverclockStrategyCandidate.))
               (s-bad (.mix (.o name: 'reg-a-unsafe
                                lane-weights: '((amx-pretrans . 20) (spec-tree . 15) (cow-prefix . 15)
                                                (lookahead-ring . 10) (kv-paged . 40))
                                cooldown-epochs: 2 host-reserve-bytes: (* 2 mib) ulp0-clean?: #t
                                predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                            OverclockStrategyCandidate.))
               (s-ulp (.mix (.o name: 'reg-a-ulp-dirty
                                lane-weights: '((amx-pretrans . 20) (spec-tree . 15) (cow-prefix . 15)
                                                (lookahead-ring . 10) (kv-paged . 40))
                                cooldown-epochs: 2 host-reserve-bytes: min-r ulp0-clean?: #f
                                predicted-tok-s: 200 predicted-host-avail-bytes: (* 8 mib))
                            OverclockStrategyCandidate.))
               (inc   (.mix (.o name: 'base lane-weights: default-live-server-lane-weights
                                cooldown-epochs: 2 host-reserve-bytes: min-r ulp0-clean?: #t
                                predicted-tok-s: 100 predicted-host-avail-bytes: (* 8 mib))
                            OverclockStrategyCandidate.))
               (win   (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 mib) 0 #t))
               (emitted '()))
          ;; Unsafe reserve & dirty ULP rejected fail-closed
          (check (.call mem .record-confirmed! s-bad m-a 190 min-r) => #f)
          (check (.call mem .record-confirmed! s-ulp m-a 190 min-r) => #f)
          (check (hash-get (.call mem .snapshot) "champions_count") => 0)
          ;; Monotonic acceptance: 110 accepted, 95 ignored, 130 upgrades
          (check (.call mem .record-confirmed! s-ok m-a 110 min-r) => #t)
          (check (.call mem .record-confirmed! s-hi m-a 95  min-r) => #f)
          (check (.call mem .record-confirmed! s-hi m-a 130 min-r) => #t)
          ;; Fail-closed recall when current min-res rises above champion's reserve (`8 MiB > 4 MiB`)
          (.call mem .propose inc win (* 8 mib) 1 m-a (lambda (nm . _) (set! emitted (cons nm emitted))))
          (check (null? emitted) => #t)
          ;; Allowed recall when current min-res <= champion's reserve -> emits upgraded `'reg-a-champ-2`!
          (.call mem .propose inc win min-r 1 m-a (lambda (nm . _) (set! emitted (cons nm emitted))))
          (check emitted => '(reg-a-champ-2))
          (check (hash-get (.call mem .snapshot) "recalls_total") => 1)))
      ;; 12c. Live production orchestrator: learn Regime A -> confirm -> switch Regime B -> confirm ->
      ;;      return to Regime A -> O(1) instant recall of Regime A champion + Prometheus gauges!
      (let-values (((st arena eng bctx radix m) (%make-min-server-state "serve-p41-regime" 64 4096)))
        (let ((mib  1048576)
              (mode (box 'regime-a)))
          (dynamic-wind
            void
            (lambda ()
              (set-adaptive-prefill-chunk-cap! 0)
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves:      1
                              actuator-every:     1
                              reserve-bytes:      (* 4 mib)
                              adaptive-max-waves: 8
                              regime-memory?:     #t
                              usable-bytes-fn:    (lambda () (* 48 mib))
                              floor-bytes-fn:     (lambda () (* 8 mib))
                              probe-fn:           (lambda () (values (* 7 mib) 0))
                              extra-metrics-fn:   (lambda ()
                                                    (case (unbox mode)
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
                              mutators:           (list (make-default-tri-subsystem-mutator)))))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Wave 1 (Regime A): promote `kv-dram-pressure-boost` (`kv: 25 -> 37`, `amx: 35 -> 23`)
                    (.call orch .observe-wave! 4 8000)
                    ;; Wave 2 (Regime A): confirm -> records Regime A champion (`kv=37, amx=23`)!
                    (.call orch .observe-wave! 4 8000)
                    (let* ((ev1  (hash-get (.call orch .telemetry-snapshot) "self_evolution"))
                           (rm1  (hash-get ev1 "regime_memory"))
                           (reg-a-key (canonical-lane-weights-key
                                        (map (lambda (kv) (cons (string->symbol (car kv)) (cdr kv)))
                                             (hash->list (hash-get (hash-get ev1 "active_strategy") "lane_weights"))))))
                      (check (hash-get rm1 "champions_count") => 1)
                      ;; Switch to Regime B: Wave 3 promotes, Wave 4 confirms (`champions_count == 2`)
                      (set-box! mode 'regime-b)
                      (.call orch .observe-wave! 4 8000)
                      (.call orch .observe-wave! 4 8000)
                      (let* ((ev2 (hash-get (.call orch .telemetry-snapshot) "self_evolution"))
                             (rm2 (hash-get ev2 "regime_memory")))
                        (check (hash-get rm2 "champions_count") => 2)
                        (check (hash-get (hash-get ev2 "active_strategy") "name") => "amx-prefill-clamp-boost"))
                      ;; Switch BACK to Regime A: Wave 5 triggers O(1) contextual champion recall!
                      (set-box! mode 'regime-a)
                      (.call orch .observe-wave! 4 8000)
                      (let* ((snap (.call orch .telemetry-snapshot))
                             (ev3  (hash-get snap "self_evolution"))
                             (rm3  (hash-get ev3 "regime_memory"))
                             (lw3-key (canonical-lane-weights-key
                                        (map (lambda (kv) (cons (string->symbol (car kv)) (cdr kv)))
                                             (hash->list (hash-get (hash-get ev3 "active_strategy") "lane_weights")))))
                             (prom (render-overclock-prometheus-text snap)))
                        (check (>= (hash-get rm3 "recalls_total") 1) => #t)
                        ;; Restored EXACT Regime A champion weights in O(1), NOT incremental step!
                        (check lw3-key => reg-a-key)
                        ;; Prometheus exposition includes all Phase 41 adaptive & regime gauges!
                        (check (%substr? prom "kontinuum_self_evolution_adaptive_period_waves 1") => #t)
                        (check (%substr? prom "kontinuum_self_evolution_regime_champions_count 2") => #t)
                        (check (%substr? prom "kontinuum_self_evolution_regime_recalls_total 1") => #t))))
                  (lambda ()
                    (.call orch .shutdown!)
                    (set-adaptive-prefill-chunk-cap! 0)))))
            (lambda ()
              (radix-destroy! radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy m))))))))
