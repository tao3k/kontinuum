;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 47 Production Integration Suite (`shadow-prestage-and-federated-markov-e2e-test.ss`):
;;;   1. Zero-Actuation Shadow Prediction Probe breaks `alpha=0` absorbing deadlock and
;;;      re-awakens pre-staging on the first periodic hit (`RegimeMemoryAgingAndAntiFlap Thms 10 & 12`).
;;;   2. FNV-64 `predicted_next_regime` tamper quarantine, multi-peer transition-hint plurality
;;;      voting, and anti-Sybil bounded `.seed-federated-transition!` (`Thm 11`).
;;;   3. Live 2-Node Encrypted mTLS Anti-Entropy transferring BOTH regime champions AND
;;;      bounded Markov transition hints to a cold node, rejecting degrading poisoned hints,
;;;      and exposing shadow-probe + federated-tx-seed Prometheus gauges.

(import :std/test
        :std/string/utf8
        :std/net/address
        :std/sync/atomic
        :std/time/time
        :std/actor
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .o .@ .call .mix)
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/evolution/workload-feedback-mutator
        :tao3k/kontinuum/runtime/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/residency-mesh-bridge)

(export shadow-prestage-and-federated-markov-e2e-test)

(def %p47-pass (string->utf8 "kont-p47-shadow-federated-markov"))

(def (%make-mtls-node root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p47-pass))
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

(def (%make-strat (nm : :symbol) (lw : :list) (cd : :fixnum := 2) (res : :integer := 4096))
  (.mix (.o name: nm
            lane-weights: lw
            cooldown-epochs: cd
            host-reserve-bytes: res
            predicted-tok-s: 120
            predicted-host-avail-bytes: 65536
            ulp0-clean?: #t)
        OverclockStrategyCandidate.))

(def shadow-prestage-and-federated-markov-e2e-test
  (test-suite "Phase 47: Zero-Actuation Shadow Probe Recovery & Federated Markov Hints"

    (test-case "1. Zero-actuation shadow probe breaks alpha=0 deadlock & re-awakens on 1st periodic hit"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             (rm    (make-regime-champion-memory rules 'p47-shadow 64 8 30 3 75 32))
             (lw-a  '((kv-paged . 55) (cow-prefix . 15) (spec-tree . 10) (lookahead-ring . 10) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 15) (cow-prefix . 15) (spec-tree . 10) (lookahead-ring . 15) (amx-pretrans . 45)))
             (st-a  (%make-strat 'champ-a lw-a))
             (st-b  (%make-strat 'champ-b lw-b))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash ("prefill_chunk_clamped_waves" 5)))
             (ex-c  (hash ("spec_drafted_tokens" 20) ("spec_accepted_tokens" 18)))
             (win   (make-overclock-telemetry-window 100 0 0 0 0 0 65536 0 #t)))
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 145 4096 4)
        ;; Train strong periodic edge A -> B (20 obs so A->B stays >= 75% conf across 5 misses)
        (let lp ((i 0))
          (when (< i 20)
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (lp (+ i 1))))
        ;; Damp alpha 30 -> 15 -> 7 -> 3 -> 1 -> 0 via 5 consecutive prediction misses (A -> C)
        (let lp ((i 0))
          (when (< i 5)
            (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
            (.call rm .propose st-a win 4096 1 ex-c (lambda _ (void)))
            (lp (+ i 1))))
        (let ((s-damped (.call rm .snapshot)))
          (check (hash-get s-damped "effective_prestage_alpha_x100") => 0)
          (check (>= (hash-get s-damped "prestage_misses_total") 5) => #t))
        ;; Now at A champion with alpha == 0: shadow probe MUST emit 0 candidates (zero actuation!)
        ;; while arming pend-pred-b and incrementing shadow_probes_total exactly once across repeated ticks!
        (let ((emitted1 '()) (emitted2 '())
              (sp-before (hash-get (.call rm .snapshot) "shadow_probes_total")))
          (.call rm .propose st-a win 4096 1 ex-a
                 (lambda (nm lw _cd _res _pt _ha) (set! emitted1 (cons (cons nm lw) emitted1))))
          (.call rm .propose st-a win 4096 1 ex-a
                 (lambda (nm lw _cd _res _pt _ha) (set! emitted2 (cons (cons nm lw) emitted2))))
          (check (null? emitted1) => #t)
          (check (null? emitted2) => #t)
          (let ((s-sh (.call rm .snapshot)))
            (check (hash-get s-sh "effective_prestage_alpha_x100") => 0)
            (check (hash-get s-sh "shadow_probes_total") => (+ sp-before 1))))
        ;; Now workload returns to periodic A -> B! Shadow probe HITS -> re-awakens alpha 0 -> 7!
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (let ((s-awake (.call rm .snapshot)))
          (check (hash-get s-awake "effective_prestage_alpha_x100") => 7)
          (check (>= (hash-get s-awake "prestage_hits_total") 1) => #t))
        ;; Back in A with re-awakened alpha == 7: proactive pre-staging resumes emitting!
        (let ((emitted3 '()))
          (.call rm .propose st-a win 4096 1 ex-a
                 (lambda (nm lw _cd _res _pt _ha) (set! emitted3 (cons (cons nm lw) emitted3))))
          (check (length emitted3) => 1)
          (check (caar emitted3) => 'predictive-regime-prestage)
          ;; Prometheus exposition includes new Phase 47 gauges
          (let* ((snap (.call rm .snapshot))
                 (prom (render-overclock-prometheus-text
                         (hash ("self_evolution" (hash ("regime_memory" snap)))))))
            (check (%substr? prom
                             (string-append "kontinuum_self_evolution_regime_shadow_probes_total "
                                            (number->string (hash-get snap "shadow_probes_total"))))
                   => #t)
            (check (%substr? prom "kontinuum_self_evolution_regime_prestage_alpha_x100 7") => #t)))))

    (test-case "2. FNV-64 predicted_next_regime tamper quarantine, plurality vote & anti-Sybil seed"
      (let* ((lw   '((kv-paged . 50) (cow-prefix . 20) (spec-tree . 15) (lookahead-ring . 15)))
             (st   (%make-strat 'fed-tx-strat lw))
             (p1   (seal-federated-strategy-proposal
                     "node-1" 10 st 180 135 5 "kv-dram-pressure-boost" "amx-prefill-clamp-boost"))
             (wh   (proposal->wire-hash p1))
             (rt   (wire-hash->proposal wh))
             (inb  (new-federated-strategy-inbox "local-node" 5)))
        ;; Valid sealed wire round-trip preserves predicted_next_regime & verifies FNV-64
        (check (verify-federated-strategy-proposal? p1) => #t)
        (check (federated-strategy-proposal-predicted-next-regime rt) => "amx-prefill-clamp-boost")
        (check (verify-federated-strategy-proposal? rt) => #t)
        ;; Tampering 1 char in predicted_next_regime breaks FNV-64 & quarantines strategy!
        (hash-put! wh "predicted_next_regime" "amx-prefill-clamp-boosX")
        (let ((bad (wire-hash->proposal wh)))
          (check (verify-federated-strategy-proposal? bad) => #f)
          (check (inbox-ingest-proposal! inb bad) => #f)
          (check (>= (hash-get (inbox-stats inb) "quarantine_count") 1) => #t))
        ;; Multi-peer plurality vote: 2 honest peers vote "reg-b", 1 rogue votes "reg-rogue" -> "reg-b" wins!
        (let* ((pa (seal-federated-strategy-proposal "peer-a" 11 st 180 130 4 "reg-a" "reg-b"))
               (pb (seal-federated-strategy-proposal "peer-b" 11 st 182 132 4 "reg-a" "reg-b"))
               (pc (seal-federated-strategy-proposal "peer-c" 11 st 179 128 4 "reg-a" "reg-rogue"))
               (pooled (pool-admissible-proposals (list pa pb pc) 16 50)))
          (check (length pooled) => 1)
          (check (federated-strategy-proposal-predicted-next-regime (car pooled)) => "reg-b"))
        ;; Anti-Sybil bounded `.seed-federated-transition!`: rejects empty/self-loop & caps weight <= 2
        (let ((rm (make-regime-champion-memory
                    (:- (.@ (make-default-tri-subsystem-mutator) rules) :list)
                    'p47-sybil 64 8 30 3 75 32)))
          (check (.call rm .seed-federated-transition! "" "reg-b" 1) => #f)
          (check (.call rm .seed-federated-transition! "reg-a" "reg-a" 1) => #f)
          (check (.call rm .seed-federated-transition! "reg-a" "reg-b" 999) => #t)
          ;; Single call clamped to weight 2 -> below min-obs=3, so 1 Sybil peer CANNOT alone trigger prediction!
          (let-values (((pred _conf tot) (.call rm .predict-next-regime "reg-a" 3 75)))
            (check pred => #f)
            (check tot => 2))
          (check (hash-get (.call rm .snapshot) "federated_tx_seeds_total") => 1))))

    (test-case "3. Live 2-node encrypted mTLS Anti-Entropy transfers champions + Markov transition hints"
      (let* ((root-ks  (make-memory-keystore %p47-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (current-time-seconds) 3600)))
        (CapabilityContext-add-root! root-cap root-did)
        (let-values (((_ksA _capA didA hostA) (%make-mtls-node root-cap root-did expire))
                     ((_ksB _capB didB hostB) (%make-mtls-node root-cap root-did expire)))
          (dynamic-wind
            void
            (lambda ()
              (let* ((addr-a (ensemble-host-listen! hostA (InetAddress localhost4 0)))
                     (addr-b (ensemble-host-listen! hostB (InetAddress localhost4 0)))
                     (rules  (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
                     (rmA    (make-regime-champion-memory rules 'p47-rmA 64 8 30 3 75 32))
                     (rmB    (make-regime-champion-memory rules 'p47-rmB 64 8 30 3 75 32))
                     (inbB   (new-federated-strategy-inbox didB 5))
                     (deliv  (make-atomic-fxbox 0))
                     (lw-a   '((kv-paged . 55) (cow-prefix . 15) (spec-tree . 10) (lookahead-ring . 10) (amx-pretrans . 10)))
                     (lw-b   '((kv-paged . 15) (cow-prefix . 15) (spec-tree . 10) (lookahead-ring . 15) (amx-pretrans . 45)))
                     (st-a   (%make-strat 'ae-champ-a lw-a))
                     (st-b   (%make-strat 'ae-champ-b lw-b))
                     (ex-a   (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
                     (ex-b   (hash ("prefill_chunk_clamped_waves" 5)))
                     (win    (make-overclock-telemetry-window 100 0 0 0 0 0 65536 0 #t))
                     (ctrlA  (new-self-evolution-controller st-a 4096 1 '() '()))
                     (gactB  (spawn-federated-strategy-gossip-actor!
                               hostB "fed-strategy-gossip" inbB
                               (lambda (_prop ok?)
                                 (when ok?
                                   (atomic-fxbox-fetch-add! deliv 1 (memory-order release)))))))
                (dynamic-wind
                  void
                  (lambda ()
                    (ensemble-host-connect! hostA didB (list addr-b))
                    (ensemble-host-connect! hostB didA (list addr-a))
                    ;; Warm Node A with BOTH champions + high-confidence Markov edge A -> B
                    (.call rmA .record-confirmed! st-a ex-a 145 4096 6)
                    (.call rmA .record-confirmed! st-b ex-b 142 4096 6)
                    (let lp ((i 0))
                      (when (< i 5)
                        (.call rmA .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
                        (lp (+ i 1))))
                    ;; Node A Anti-Entropy stage broadcasts over live encrypted mTLS to Node B
                    (let* ((ep-b (box 10))
                           (gossA (make-federated-gossip-stage
                                    ctrlA didA
                                    (lambda (prop)
                                      (publish-federated-strategy-over-mesh!
                                        hostA (list didB) "fed-strategy-gossip" prop))
                                    (lambda () (unbox ep-b))
                                    1 'p47-gossip #f #f rmA 2))
                           (shadB (make-federated-shadow-mutator
                                    inbB (lambda () (unbox ep-b)) 'p47-shadow-mut 4 16 50 rmB 2)))
                      ;; Run 3 Anti-Entropy ticks across advancing epochs so cold Node B receives
                      ;; both champions AND 3 corroborated Markov transition edge hints (reaches min-obs=3)!
                      (let lp ((tick 0))
                        (when (< tick 3)
                          (set-box! ep-b (+ 10 tick))
                          (.call gossA .on-fire! #f)
                          (let wait ((w 0))
                            (when (and (< (atomic-fxbox-ref deliv (memory-order acquire)) (* (+ tick 1) 2))
                                       (< w 100))
                              (thread-sleep! 0.02)
                              (wait (+ w 1))))
                          ;; Inject degrading poison proposal (u=70 <= 100) with distinct rogue strategy carrying poisoned next-regime
                          (when (= tick 0)
                            (let* ((st-p (%make-strat 'rogue-poison-a lw-a))
                                   (pois (seal-federated-strategy-proposal
                                           "rogue-node" (+ 10 tick) st-p 999 70 4
                                           "kv-dram-pressure-boost" "poison-next-regime")))
                              (inbox-ingest-proposal! inbB pois)))
                          (.call shadB .propose st-b win 4096 1 ex-b (lambda _ (void)))
                          (lp (+ tick 1))))
                      ;; Verify cold Node B inherited BOTH champions + A->B Markov edge, while rejecting poison!
                      (let ((snapB (.call rmB .snapshot)))
                        (check (hash-get snapB "champions_count") => 2)
                        (check (>= (hash-get snapB "federated_seeds_total") 2) => #t)
                        (check (>= (hash-get snapB "federated_tx_seeds_total") 3) => #t)
                        (let-values (((pred conf tot)
                                      (.call rmB .predict-next-regime "kv-dram-pressure-boost" 3 75)))
                          (check pred => "amx-prefill-clamp-boost")
                          (check conf => 100)
                          (check (>= tot 3) => #t))
                        ;; Cold Node B immediately emits proactive convex-blend pre-stage on first A visit!
                        (let ((emitted '()))
                          (.call rmB .propose st-a win 4096 1 ex-a
                                 (lambda (nm lw _cd _res _pt _ha) (set! emitted (cons (cons nm lw) emitted))))
                          (check (length emitted) => 1)
                          (check (caar emitted) => 'predictive-regime-prestage))
                        ;; Verify Prometheus exposition reports federated_tx_seeds_total
                        (let ((prom (render-overclock-prometheus-text
                                      (hash ("self_evolution" (hash ("regime_memory" snapB)))))))
                          (check (%substr? prom "kontinuum_self_evolution_regime_federated_tx_seeds_total 3") => #t)))))
                  (lambda ()
                    (stop-federated-strategy-gossip-actor! gactB)))))
            (lambda ()
              (ensemble-host-close! hostA)
              (ensemble-host-close! hostB))))))))
