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
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/mesh-sync)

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
             (ex-d  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (win   (make-overclock-telemetry-window 100 0 0 0 0 0 65536 0 #t)))
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 145 4096 4)
        ;; Train strong periodic edge A -> B (20 obs so A->B stays >= 75% conf across 5 misses)
        (let lp ((i 0))
          (when (< i 20)
            (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
            (lp (+ i 1))))
        ;; Damp alpha 30 -> 15 -> 7 -> 3 -> 1 -> 0 via 5 unpredictable misses (alternating A->C / A->D
        ;; so 2nd-order branches stay below min-obs=3 and truly simulate non-periodic randomness!)
        (let lp ((i 0))
          (when (< i 5)
            (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
            (.call rm .propose st-a win 4096 1 (if (even? i) ex-c ex-d) (lambda _ (void)))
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
        ;; Anti-Sybil bounded `.seed-federated-transition!`: rejects empty/self-loop, caps weight <= 2,
        ;; AND enforces cross-epoch per-peer quota (`fed-tx-peer-cap = 2 < min-obs = 3`, Thms 13–14)!
        (let ((rm (make-regime-champion-memory
                    (:- (.@ (make-default-tri-subsystem-mutator) rules) :list)
                    'p47-sybil 64 8 30 3 75 32 2)))
          (check (.call rm .seed-federated-transition! "" "reg-b" 1 "p1") => #f)
          (check (.call rm .seed-federated-transition! "reg-a" "reg-a" 1 "p1") => #f)
          (check (.call rm .seed-federated-transition! "reg-a" "reg-b" 999 "sybil-peer") => #t)
          ;; Same peer retrying across 3 more epochs is strictly blocked at cumulative cap 2 < min-obs=3!
          (check (.call rm .seed-federated-transition! "reg-a" "reg-b" 1 "sybil-peer") => #f)
          (check (.call rm .seed-federated-transition! "reg-a" "reg-b" 2 "sybil-peer") => #f)
          (let-values (((pred _conf tot) (.call rm .predict-next-regime "reg-a" 3 75)))
            (check pred => #f)
            (check tot => 2))
          (check (hash-get (.call rm .snapshot) "fed_tx_sybil_blocks_total") => 2)
          ;; 2nd distinct honest peer immediately pushes tot -> 3 >= min-obs=3 (Thm 14 liveness)!
          (check (.call rm .seed-federated-transition! "reg-a" "reg-b" 1 "honest-peer-2") => #t)
          (let-values (((pred conf tot) (.call rm .predict-next-regime "reg-a" 3 75)))
            (check pred => "reg-b")
            (check conf => 100)
            (check tot => 3))
          (check (hash-get (.call rm .snapshot) "federated_tx_seeds_total") => 2))))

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
                      ;; Run 3 Anti-Entropy ticks from ONLY Node A across advancing epochs:
                      ;; per-peer cross-epoch Sybil quota caps Node A at 2 < min-obs=3 (Thm 13)!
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
                      ;; Verify single peer Node A was capped at tot=2 < 3 (Sybil-blocked on 3rd epoch)!
                      (let ((snapMid (.call rmB .snapshot)))
                        (check (hash-get snapMid "champions_count") => 2)
                        (check (>= (hash-get snapMid "fed_tx_sybil_blocks_total") 1) => #t)
                        (let-values (((pred0 _c0 tot0)
                                      (.call rmB .predict-next-regime "kv-dram-pressure-boost" 3 75)))
                          (check pred0 => #f)
                          (check tot0 => 2)))
                      ;; Now a 2nd distinct honest peer corroborates A->B (Thm 14): unlocks zero-shot pre-staging!
                      (set-box! ep-b 13)
                      (let ((peer2 (seal-federated-strategy-proposal
                                     "honest-peer-c" 13 st-a 180 142 6
                                     "kv-dram-pressure-boost" "amx-prefill-clamp-boost")))
                        (check (inbox-ingest-proposal! inbB peer2) => #t)
                        (.call shadB .propose st-b win 4096 1 ex-b (lambda _ (void))))
                      ;; Verify cold Node B inherited BOTH champions + corroborated A->B Markov edge, while rejecting poison!
                      (let ((snapB (.call rmB .snapshot)))
                        (check (hash-get snapB "champions_count") => 2)
                        (check (>= (hash-get snapB "federated_seeds_total") 2) => #t)
                        (check (>= (hash-get snapB "federated_tx_seeds_total") 3) => #t)
                        (check (>= (hash-get snapB "fed_tx_sybil_blocks_total") 1) => #t)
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
                        ;; Verify Prometheus exposition reports both federated_tx_seeds_total and fed_tx_sybil_blocks_total
                        (let ((prom (render-overclock-prometheus-text
                                      (hash ("self_evolution" (hash ("regime_memory" snapB)))))))
                          (check (%substr? prom "kontinuum_self_evolution_regime_federated_tx_seeds_total 3") => #t)
                          (check (%substr? prom "kontinuum_self_evolution_regime_fed_tx_sybil_blocks_total 1") => #t)))))
                  (lambda ()
                    (stop-federated-strategy-gossip-actor! gactB)))))
            (lambda ()
              (ensemble-host-close! hostA)
              (ensemble-host-close! hostB))))))

    (test-case "4. Branching 2nd-order -> 1st-order Markov backoff disambiguates A->B->C vs D->B->E & persists JSON v4"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             (rm    (make-regime-champion-memory rules 'p48-order2 64 8 30 3 75 32 2))
             (lw-a  '((kv-paged . 50) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 10) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 25) (cow-prefix . 20) (spec-tree . 20) (lookahead-ring . 15) (amx-pretrans . 20)))
             (lw-c  '((kv-paged . 15) (cow-prefix . 10) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 45)))
             (lw-d  '((kv-paged . 15) (cow-prefix . 15) (spec-tree . 45) (lookahead-ring . 15) (amx-pretrans . 10)))
             (lw-e  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (st-a  (%make-strat 'champ-a lw-a))
             (st-b  (%make-strat 'champ-b lw-b))
             (st-c  (%make-strat 'champ-c lw-c))
             (st-d  (%make-strat 'champ-d lw-d))
             (st-e  (%make-strat 'champ-e lw-e))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash))
             (ex-c  (hash ("prefill_chunk_clamped_waves" 5)))
             (ex-d  (hash ("spec_drafted_tokens" 10) ("spec_accepted_tokens" 9)))
             (ex-e  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        ;; Register champions for all 5 regimes A, B(steady), C, D, E
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 135 4096 4)
        (.call rm .record-confirmed! st-c ex-c 145 4096 4)
        (.call rm .record-confirmed! st-d ex-d 142 4096 4)
        (.call rm .record-confirmed! st-e ex-e 141 4096 4)
        ;; Train balanced branching workflows: 3x (A -> B -> C) and 3x (D -> B -> E)
        ;; 1st-order at B("steady") sees {C: 3, E: 3} -> 50% < 75% (completely BLIND!)
        (let lp ((i 0))
          (when (< i 3)
            (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
            (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
            (.call rm .propose st-c win 4096 1 ex-c (lambda _ (void)))
            (.call rm .propose st-d win 4096 1 ex-d (lambda _ (void)))
            (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
            (.call rm .propose st-e win 4096 1 ex-e (lambda _ (void)))
            (lp (+ i 1))))
        ;; Verify 1st-order at "steady" is 50/50 blind (#f), while 2nd-order resolves BOTH branches at 100%!
        (let-values (((p1 c1 t1) (.call rm .predict-next-regime "steady" 3 75)))
          (check p1 => #f)
          (check c1 => 50)
          (check t1 => 6))
        (let-values (((p2c c2c t2c) (.call rm .predict-next-regime "steady" 3 75 "kv-dram-pressure-boost")))
          (check p2c => "amx-prefill-clamp-boost")
          (check c2c => 100)
          (check t2c => 3))
        (let-values (((p2e c2e t2e) (.call rm .predict-next-regime "steady" 3 75 "spec-accept-boost")))
          (check p2e => "cow-prefix-reuse-boost")
          (check c2e => 100)
          (check t2e => 3))
        ;; Verify live `.propose` in B after A pre-stages toward C (amx-pretrans increases 20 -> >20)
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (let ((em-c '()))
          (.call rm .propose st-b win 4096 1 ex-b
                 (lambda (nm lw _cd _res _pt _ha) (set! em-c (cons (cons nm lw) em-c))))
          (check (length em-c) => 1)
          (check (caar em-c) => 'predictive-regime-prestage)
          (check (> (cdr (assq 'amx-pretrans (cdar em-c))) 20) => #t))
        ;; Complete branch A -> B -> C before entering branch D -> B -> E
        (.call rm .propose st-c win 4096 1 ex-c (lambda _ (void)))
        ;; Verify live `.propose` in B after D pre-stages toward E (cow-prefix increases 20 -> >20)
        (.call rm .propose st-d win 4096 1 ex-d (lambda _ (void)))
        (let ((em-e '()))
          (.call rm .propose st-b win 4096 1 ex-b
                 (lambda (nm lw _cd _res _pt _ha) (set! em-e (cons (cons nm lw) em-e))))
          (check (length em-e) => 1)
          (check (caar em-e) => 'predictive-regime-prestage)
          (check (> (cdr (assq 'cow-prefix (cdar em-e))) 20) => #t))
        (.call rm .propose st-e win 4096 1 ex-e (lambda _ (void)))
        ;; Verify 1st-order backoff when prev-reg is unseen (e.g. A -> B has 100% 1st-order confidence)
        (let-values (((pb cb tb) (.call rm .predict-next-regime "kv-dram-pressure-boost" 3 75 "unseen-prev")))
          (check pb => "steady")
          (check cb => 100)
          (check (>= tb 3) => #t))
        ;; Verify JSON v4 cross-restart round-trip preserves 2nd-order transitions & Prometheus gauge!
        (let* ((snap (.call rm .snapshot))
               (exp  (.call rm .export-hash))
               (rm2  (make-regime-champion-memory rules 'p48-restored 64 8 30 3 75 32 2)))
          (check (>= (hash-get snap "markov_order2_hits_total") 2) => #t)
          (check (hash-get exp "version") => 4)
          (check (>= (.call rm2 .restore-hash! exp 4096 1) 5) => #t)
          (let-values (((rp rc rt) (.call rm2 .predict-next-regime "steady" 3 75 "kv-dram-pressure-boost")))
            (check rp => "amx-prefill-clamp-boost")
            (check rc => 100)
            (check rt => 4))
          (let ((prom (render-overclock-prometheus-text
                        (hash ("self_evolution" (hash ("regime_memory" snap)))))))
            (check (%substr? prom "kontinuum_self_evolution_regime_markov_order2_hits_total ") => #t)))))

    (test-case "5. Confidence-modulated pre-staging alpha & bounded max-tx2-rows weakest-row eviction"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             ;; Strict max-tx2-rows = 2 cap so 3rd/4th weak branches MUST evict weakest rows!
             (rm    (make-regime-champion-memory rules 'p49-conf-evict 64 8 40 3 75 32 2 2))
             (lw-a  '((kv-paged . 60) (cow-prefix . 10) (spec-tree . 10) (lookahead-ring . 10) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 10) (cow-prefix . 10) (spec-tree . 10) (lookahead-ring . 10) (amx-pretrans . 60)))
             (st-a  (%make-strat 'conf-a lw-a))
             (st-b  (%make-strat 'conf-b lw-b))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash ("prefill_chunk_clamped_waves" 5)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        ;; Pure function checks for `scale-alpha-by-confidence-x100`
        (check (scale-alpha-by-confidence-x100 40 100) => 40)
        (check (scale-alpha-by-confidence-x100 40 75) => 30)
        (check (scale-alpha-by-confidence-x100 40 0) => 0)
        ;; Compare live pre-stage shift at 75% conf vs 100% conf on the exact same regime pair!
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 145 4096 4)
        ;; 3x A->B + 1x A->other => exact 75% confidence -> eff-alpha = 40 * 75 / 100 = 30
        (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
        (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
        (.call rm .record-transition! "kv-dram-pressure-boost" "amx-prefill-clamp-boost")
        (.call rm .record-transition! "kv-dram-pressure-boost" "steady")
        (let ((em75 '()))
          (.call rm .propose st-a win 4096 1 ex-a
                 (lambda (nm lw _cd _res _pt _ha) (set! em75 (cons (cons nm lw) em75))))
          (check (length em75) => 1)
          ;; At eff-alpha=30: amx-pretrans = 10 + (60-10)*30/100 = 25 (strictly < 30 at 100% conf!)
          (check (cdr (assq 'amx-pretrans (cdar em75))) => 25))
        ;; Now test deterministic weakest-row tx2 eviction under max-tx2-rows = 2 on a clean table:
        ;; Seed heavy backbone (h1->hub->t1, count=4) and (h2->hub->t2, count=4), then 2 weak noise rows (count=1)
        (let ((rm-ev (make-regime-champion-memory rules 'p49-evict 64 8 40 3 75 32 2 2)))
          (let lp ((i 0))
            (when (< i 4)
              (.call rm-ev .record-transition! "hub" "t1" "h1")
              (.call rm-ev .record-transition! "hub" "t2" "h2")
              (lp (+ i 1))))
          (.call rm-ev .record-transition! "hub" "t3" "weak1")
          (.call rm-ev .record-transition! "hub" "t4" "weak2")
          (let ((sn (.call rm-ev .snapshot)))
            (check (hash-get sn "tx2_rows_count") => 2)
            (check (hash-get sn "tx2_evictions_total") => 2)
            ;; Heavy backbone "h2->hub" (weight 4) MUST survive while weak1 (weight 1) was evicted for weak2!
            (let-values (((p2 c2 _t2) (.call rm-ev .predict-next-regime "hub" 3 75 "h2")))
              (check p2 => "t2")
              (check c2 => 100))
            (let ((prom (render-overclock-prometheus-text
                          (hash ("self_evolution" (hash ("regime_memory" sn)))))))
              (check (%substr? prom "kontinuum_self_evolution_regime_tx2_rows_count 2") => #t)
              (check (%substr? prom "kontinuum_self_evolution_regime_tx2_evictions_total 2") => #t))))))

    (test-case "6. Federated 2nd-order conditional hints (prev=>next) propagate branching topology zero-shot"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             (rmW   (make-regime-champion-memory rules 'p49-warm 64 8 30 3 75 32 2 16))
             (rmC   (make-regime-champion-memory rules 'p49-cold 64 8 30 3 75 32 2 16))
             (inbC  (new-federated-strategy-inbox "cold-node" 5))
             (lw-b  '((kv-paged . 25) (cow-prefix . 20) (spec-tree . 20) (lookahead-ring . 15) (amx-pretrans . 20)))
             (lw-c  '((kv-paged . 15) (cow-prefix . 10) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 45)))
             (lw-e  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (st-b  (%make-strat 'branch-b lw-b))
             (st-c  (%make-strat 'branch-c lw-c))
             (st-e  (%make-strat 'branch-e lw-e))
             (ex-b  (hash))
             (ex-c  (hash ("prefill_chunk_clamped_waves" 5)))
             (ex-e  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        ;; Warm node learns balanced branching A->B->C and D->B->E (1st-order at B="steady" is 50/50 blind!)
        (.call rmW .record-confirmed! st-b ex-b 135 4096 4)
        (.call rmW .record-confirmed! st-c ex-c 145 4096 4)
        (.call rmW .record-confirmed! st-e ex-e 142 4096 4)
        (let lp ((i 0))
          (when (< i 3)
            (.call rmW .record-transition! "steady" "amx-prefill-clamp-boost" "kv-dram-pressure-boost")
            (.call rmW .record-transition! "steady" "cow-prefix-reuse-boost" "spec-accept-boost")
            (lp (+ i 1))))
        ;; Warm node's round-robin gossip hint selector emits BOTH 2nd-order branches on consecutive calls!
        (let ((h1 (.call rmW .next-gossip-transition-hint "steady"))
              (h2 (.call rmW .next-gossip-transition-hint "steady")))
          (check h1 => "kv-dram-pressure-boost=>amx-prefill-clamp-boost")
          (check h2 => "spec-accept-boost=>cow-prefix-reuse-boost")
          ;; Degenerate 2nd-order hints fail closed
          (check (.call rmC .seed-federated-transition! "steady" "steady=>amx-prefill-clamp-boost" 1 "p1") => #f)
          (check (.call rmC .seed-federated-transition! "steady" "kv-dram-pressure-boost=>steady" 1 "p1") => #f)
          (check (.call rmC .seed-federated-transition! "steady" "a=>b=>c" 1 "p1") => #f)
          ;; FNV-64 tamper check on 2nd-order conditional hint
          (let* ((p-ok (seal-federated-strategy-proposal "warm-a" 20 st-b 160 138 6 "steady" h1))
                 (wh   (proposal->wire-hash p-ok)))
            (check (verify-federated-strategy-proposal? p-ok) => #t)
            (hash-put! wh "predicted_next_regime" "evil-prev=>amx-prefill-clamp-boost")
            (check (verify-federated-strategy-proposal? (wire-hash->proposal wh)) => #f))
          ;; Single peer warm-a sending h1 across 3 epochs is strictly Sybil-capped at tot=2 < 3 (Thm 3)!
          (let ((shadC (make-federated-shadow-mutator inbC (lambda () 22) 'p49-shad 4 16 50 rmC 2)))
            (for-each
              (lambda (ep)
                (let ((p (seal-federated-strategy-proposal "warm-a" ep st-b 160 138 6 "steady" h1)))
                  (check (inbox-ingest-proposal! inbC p) => #t)
                  (.call shadC .propose st-b win 4096 1 ex-b (lambda _ (void)))))
              '(20 21 22))
            (let-values (((p0 _c0 t0) (.call rmC .predict-next-regime "steady" 3 75 "kv-dram-pressure-boost")))
              (check p0 => #f)
              (check t0 => 2))
            (check (>= (hash-get (.call rmC .snapshot) "fed_tx_sybil_blocks_total") 1) => #t)
            ;; 2nd honest peer warm-b corroborating h1 immediately unlocks zero-shot 2nd-order prediction on cold node!
            (let ((p2 (seal-federated-strategy-proposal "warm-b" 22 st-b 162 140 6 "steady" h1)))
              (check (inbox-ingest-proposal! inbC p2) => #t)
              (.call shadC .propose st-b win 4096 1 ex-b (lambda _ (void))))
            (let-values (((p-ok c-ok t-ok) (.call rmC .predict-next-regime "steady" 3 75 "kv-dram-pressure-boost")))
              (check p-ok => "amx-prefill-clamp-boost")
              (check c-ok => 100)
              (check t-ok => 3))))))

    (test-case "7. LFU-LRU anti-thrash eviction, full O(1) memory closure & local-authority conflict shield"
      (let* ((rules (:- (.@ (make-default-tri-subsystem-mutator) rules) :list))
             ;; Strict bounds: max-tx2-rows=2, max-tx1-rows=2, max-champions=2, local-auth-min-obs=6
             (rm    (make-regime-champion-memory rules 'p50-closure 64 8 30 3 75 32 2 2 2 2 6))
             (lw-1  '((kv-paged . 50) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 10) (amx-pretrans . 10)))
             (lw-2  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (lw-3  '((kv-paged . 15) (cow-prefix . 15) (spec-tree . 45) (lookahead-ring . 15) (amx-pretrans . 10)))
             (lw-4  '((kv-paged . 15) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 10) (amx-pretrans . 45)))
             (st-1  (%make-strat 'c1 lw-1))
             (st-2  (%make-strat 'c2 lw-2))
             (st-3  (%make-strat 'c3 lw-3))
             (st-4  (%make-strat 'c4 lw-4))
             (ex-1  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-2  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (ex-3  (hash ("spec_drafted_tokens" 10) ("spec_accepted_tokens" 9)))
             (ex-4  (hash ("prefill_chunk_clamped_waves" 5))))
        ;; 1. LFU-LRU anti-thrashing: stale "z-old" (weight 1, older touch) vs fresh "a-new" (weight 1, newer touch,
        ;;    lexicographically BEFORE "z"!): inserting "b-newer" MUST evict STALE "z-old", NOT fresh "a-new"!
        (.call rm .record-transition! "hub" "t1" "z-old")
        (.call rm .record-transition! "hub" "t2" "a-new")
        (.call rm .record-transition! "hub" "t3" "b-newer")
        ;; Boost "a-new" to count 3 -> still present because stale "z-old" was evicted instead of "a-new"!
        (.call rm .record-transition! "hub" "t2" "a-new")
        (.call rm .record-transition! "hub" "t2" "a-new")
        (let-values (((pa ca ta) (.call rm .predict-next-regime "hub" 3 75 "a-new")))
          (check pa => "t2")
          (check ca => 100)
          (check ta => 3))
        ;; 2. Full O(1) memory closure across tx1, tx2, and champs (caps = 2 each)
        (.call rm .record-transition! "src1" "dst1")
        (.call rm .record-transition! "src2" "dst2")
        (.call rm .record-transition! "src3" "dst3")
        (.call rm .record-transition! "src4" "dst4")
        (.call rm .record-confirmed! st-1 ex-1 110 4096 2)
        (.call rm .record-confirmed! st-2 ex-2 155 4096 2)
        (.call rm .record-confirmed! st-3 ex-3 120 4096 2)
        (.call rm .record-confirmed! st-4 ex-4 160 4096 2)
        (let ((sn (.call rm .snapshot)))
          (check (hash-get sn "tx1_rows_count") => 2)
          (check (hash-get sn "tx2_rows_count") => 2)
          (check (hash-get sn "champions_count") => 2)
          (check (>= (hash-get sn "tx1_evictions_total") 2) => #t)
          (check (>= (hash-get sn "tx2_evictions_total") 1) => #t)
          (check (hash-get sn "champion_evictions_total") => 2))
        ;; 3. Local-Authority Heterogeneous Conflict Shield (Thm 6):
        ;;    Settle local 2nd-order branch `A->B->E` with 6 local observations (100% >= 80%, tot=6 >= 6).
        (let ((rmS (make-regime-champion-memory rules 'p50-shield 64 8 30 3 75 32 2 16 16 16 6)))
          (let lp ((i 0))
            (when (< i 6)
              (.call rmS .record-transition! "steady" "cow-prefix-reuse-boost" "kv-dram-pressure-boost")
              (lp (+ i 1))))
          ;; Contradicting remote 2nd-order hints from 2 distinct peers are BOTH blocked -> zero confidence dilution!
          (check (.call rmS .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 2 "peer-x") => #f)
          (check (.call rmS .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 2 "peer-y") => #f)
          (let-values (((ps cs ts) (.call rmS .predict-next-regime "steady" 3 75 "kv-dram-pressure-boost")))
            (check ps => "cow-prefix-reuse-boost")
            (check cs => 100)
            (check ts => 6))
          ;; Agreeing remote peer is NOT blocked!
          (check (.call rmS .seed-federated-transition! "steady" "kv-dram-pressure-boost=>cow-prefix-reuse-boost" 1 "peer-z") => #t)
          (let* ((snS  (.call rmS .snapshot))
                 (prom (render-overclock-prometheus-text
                         (hash ("self_evolution" (hash ("regime_memory" snS)))))))
            (check (hash-get snS "fed_conflict_blocks_total") => 2)
            (check (%substr? prom "kontinuum_self_evolution_regime_fed_conflict_blocks_total 2") => #t)
            (check (%substr? prom "kontinuum_self_evolution_regime_tx1_rows_count ") => #t)
            (check (%substr? prom "kontinuum_self_evolution_regime_champion_evictions_total ") => #t)))))

    (test-case "8. Drift-aware self-thawing conflict shield & EMMU Expert-VM eviction-thrash open coupling"
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ mut rules) :list))
             (rm    (make-regime-champion-memory rules 'p51-thaw 64 8 30 3 75 32 2 16 16 16 6))
             (lw-a  '((kv-paged . 50) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 10) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 25) (cow-prefix . 20) (spec-tree . 20) (lookahead-ring . 15) (amx-pretrans . 20)))
             (lw-e  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (st-a  (%make-strat 'p51-a lw-a))
             (st-b  (%make-strat 'p51-b lw-b))
             (st-e  (%make-strat 'p51-e lw-e))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash))
             (ex-e  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (ex-c  (hash ("prefill_chunk_clamped_waves" 5)))
             (ex-em (hash ("emmu_vm_evictions" 18) ("emmu_vm_prefetch_hits" 4)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        ;; 1. Settle local 2nd-order branch `A->B->E` with 6 observations (steady alpha == max-alpha == 30)
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 135 4096 4)
        (.call rm .record-confirmed! st-e ex-e 145 4096 4)
        (let lp ((i 0))
          (when (< i 6)
            (.call rm .record-transition! "steady" "cow-prefix-reuse-boost" "kv-dram-pressure-boost")
            (lp (+ i 1))))
        ;; Steady state (`cur-a == 30 == max-pa`): contradicting remote hint is strictly BLOCKED (0 thaws)!
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 1 "peer-1") => #f)
        (check (hash-get (.call rm .snapshot) "fed_conflict_blocks_total") => 1)
        (check (hash-get (.call rm .snapshot) "fed_shield_thaws_total") => 0)
        ;; Trigger 1 real local miss (`A -> B -> C` instead of predicted `E`) so adaptive alpha damps 30 -> 15 < 30!
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-c (lambda _ (void)))
        (check (< (hash-get (.call rm .snapshot) "effective_prestage_alpha_x100") 30) => #t)
        ;; Active local drift (`cur-a < max-pa`): shield SELF-THAWS, yet 1 peer is STILL Sybil-capped at <= 2!
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 2 "peer-1") => #t)
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 1 "peer-1") => #f)
        ;; 2nd honest peer corroborates under thawed shield!
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 2 "peer-2") => #t)
        (let* ((sn   (.call rm .snapshot))
               (prom (render-overclock-prometheus-text
                       (hash ("self_evolution" (hash ("regime_memory" sn)))))))
          (check (>= (hash-get sn "fed_shield_thaws_total") 1) => #t)
          (check (>= (hash-get sn "fed_tx_sybil_blocks_total") 1) => #t)
          (check (%substr? prom "kontinuum_self_evolution_regime_fed_shield_thaws_total ") => #t))
        ;; 2. EMMU 32 GiB Expert-VM eviction thrash Rule #8 (`emmu-expert-vm-thrash-boost`):
        ;;    Verify emergent regime fingerprint + multi-donor waterfill into `'lookahead-ring` (sum=100, floor>=5)!
        (check (.call rm .classify ex-em) => "emmu-expert-vm-thrash-boost")
        (let ((cands '()))
          (.call mut .propose st-a win 4096 1 ex-em
                 (lambda (nm lw _cd _res _pt _ha) (set! cands (cons (cons nm lw) cands))))
          (check (length cands) => 1)
          (check (caar cands) => 'emmu-expert-vm-thrash-boost)
          (let ((nlw (cdar cands)))
            (check (apply + (map cdr nlw)) => 100)
            (check (andmap (lambda (e) (>= (cdr e) 5)) nlw) => #t)
            (check (> (cdr (assq 'lookahead-ring nlw)) 10) => #t)))))

    (test-case "9. Phase 52: per-row-key drift isolation & 6th physical EMMU Expert-VM budget actuator"
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ mut rules) :list))
             (rm    (make-regime-champion-memory rules 'p52-row-iso 64 8 30 3 75 32 2 16 16 16 6))
             (lw-a  '((kv-paged . 45) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 25) (cow-prefix . 20) (spec-tree . 20) (lookahead-ring . 20) (amx-pretrans . 15)))
             (lw-e  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (st-a  (%make-strat 'p52-a lw-a))
             (st-b  (%make-strat 'p52-b lw-b))
             (st-e  (%make-strat 'p52-e lw-e))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash))
             (ex-e  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (ex-c  (hash ("prefill_chunk_clamped_waves" 5)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        ;; 1. Settle TWO coexisting 2nd-order branches on the SAME node:
        ;;    Branch 1: `A->B->E` (`kv-dram-pressure-boost->steady => cow-prefix-reuse-boost`)
        ;;    Branch 2: `D->B->C` (`spec-tree-reject-boost->steady => amx-prefill-clamp-boost`)
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 135 4096 4)
        (.call rm .record-confirmed! st-e ex-e 145 4096 4)
        (let lp ((i 0))
          (when (< i 6)
            (.call rm .record-transition! "steady" "cow-prefix-reuse-boost" "kv-dram-pressure-boost")
            (.call rm .record-transition! "steady" "amx-prefill-clamp-boost" "spec-tree-reject-boost")
            (lp (+ i 1))))
        (check (hash-get (.call rm .snapshot) "drifting_rows_count") => 0)
        ;; Trigger 1 real local miss ONLY on Branch 1 (`A -> B -> C` instead of `E`):
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-c (lambda _ (void)))
        (check (hash-get (.call rm .snapshot) "drifting_rows_count") => 1)
        ;; Drifting Branch 1 self-thaws for contradicting peer hint:
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 1 "peer-1") => #t)
        (check (>= (hash-get (.call rm .snapshot) "fed_shield_thaws_total") 1) => #t)
        ;; Unrelated settled Branch 2 stays 100% LOCKED despite global alpha damping!
        (check (.call rm .seed-federated-transition! "steady" "spec-tree-reject-boost=>cow-prefix-reuse-boost" 2 "peer-2") => #f)
        (check (>= (hash-get (.call rm .snapshot) "fed_conflict_blocks_total") 1) => #t)
        ;; Subsequent real prediction HIT on Branch 1 (`A -> B -> E`) clears row drift immediately (`drifting_rows_count == 0`),
        ;; and a 2nd confirming HIT restores local 80% majority (`8/10 = 80%`) to re-lock Branch 1!
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (.call rm .propose st-e win 4096 1 ex-e (lambda _ (void)))
        (check (hash-get (.call rm .snapshot) "drifting_rows_count") => 0)
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (.call rm .propose st-e win 4096 1 ex-e (lambda _ (void)))
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 1 "peer-3") => #f)
        ;; 2. 6th physical `LaneActuatorProto.` (`make-emmu-expert-vm-budget-actuator`):
        ;;    Zero hardcoded GiB floors, never truncates pinned backbone, collapses on CRIT >= 2!
        (let* ((gib    1073741824)
               (pin    (* 8 gib))
               (lo     (* 4 gib))
               (hi     (* 24 gib))
               (events '())
               (emv    (make-emmu-expert-vm-budget-actuator
                         (lambda () pin)
                         (lambda (bgt pr) (set! events (cons (cons bgt pr) events)))
                         lo hi)))
          (check (.call emv .actuate! (* 16 gib) 0) => (* 16 gib))
          (check (.call emv .actuate! (* 2 gib) 0) => pin)
          (check (.call emv .actuate! (* 32 gib) 0) => hi)
          (check (.call emv .actuate! (* 16 gib) 2) => pin)
          (let* ((es   (.call emv .snapshot))
                 (prom (render-overclock-prometheus-text
                         (hash ("self_evolution" (hash ("regime_memory" (.call rm .snapshot))))
                               ("lane_actuators" (hash ("emmu-vm" es)))))))
            (check (hash-get es "lane_id") => "emmu-vm")
            (check (hash-get es "target_budget_bytes") => pin)
            (check (hash-get es "pinned_backbone_bytes") => pin)
            (check (hash-get es "crit_yields_total") => 1)
            (check (hash-get es "actuate_count") => 4)
            (check (caar events) => pin)
            (check (cdar events) => 2)
            (check (%substr? prom "kontinuum_self_evolution_regime_drifting_rows_count 0") => #t)
            (check (%substr? prom (string-append "kontinuum_lane_emmu_vm_target_budget_bytes "
                                                 (number->string pin))) => #t)))))))
