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
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/kv-slice-worker
        :tao3k/kontinuum/server/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/residency-mesh-bridge
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble)

(export heterogeneous-federated-utility-e2e-test)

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
                  (make-mutex 'hfed-q) (make-condition-variable 'hfed-q) '()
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
              (c-kont-radix-destroy radix)
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-engine-destroy eng)
              (c-kont-arena-destroy arena)
              (c-kont-model-destroy m))))))))
