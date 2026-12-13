;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Verification Suite for Autonomous Cadence Roofline-Drift Self-Evolution &
;;; Turn-Quiescent Tile-Crucible Hot-Swap Coupling
;;; (`t/yanxu/Server/crucible-cadence-evolution-test.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage)

(export crucible-cadence-evolution-test)

(def crucible-cadence-evolution-test
  (test-suite "Cadence Roofline-Drift Self-Evolution & Turn-Quiescent Crucible Coupling"

    (test-case "1. Batch-regime classification & steady-state zero false-positive triggers"
      (check (classify-wave-crucible-regime 1)  => 'recurrent-register-stream)
      (check (classify-wave-crucible-regime 4)  => 'recurrent-register-stream)
      (check (classify-wave-crucible-regime 8)  => 'sparse-moe-verify)
      (check (classify-wave-crucible-regime 32) => 'sparse-moe-verify)
      (check (classify-wave-crucible-regime 64) => 'mega-moe-prefill)
      (let* ((coord (make-quiescent-catalog-coordinator
                      initial-machine:       AppleSiliconProMachine.
                      publish-process-wide?: #f))
             (stage (make-crucible-roofline-cadence-stage
                      coordinator:         coord
                      cadence-events:      1
                      drift-threshold-bps: 11500
                      hysteresis-windows:  2
                      cooldown-windows:    3
                      expected-wave-us-fn: (lambda (_reg _tok _ewma) 100)
                      probe-fn:            (lambda () (values 8589934592 0))))
             (orch  (make-cadence-orchestrator #f (list stage) #f)))
        ;; Waves at 105 us (10500 bps < 11500 bps threshold) never trigger adaptation
        (.call orch .observe-wave! 8 105)
        (.call orch .observe-wave! 8 108)
        (.call orch .observe-wave! 8 104)
        (let ((snap (.call stage .snapshot)))
          (check (hash-get snap "windows_observed") => 3)
          (check (hash-get snap "adaptations_triggered") => 0)
          (check (hash-get snap "last_outcome") => "within-roofline-envelope"))
        (.call orch .shutdown!)))

    (test-case "2. Hysteresis + sustained Roofline drift triggers shadow adaptation with mid-turn deferral"
      (let* ((coord    (make-quiescent-catalog-coordinator
                         initial-machine:       AppleSiliconProMachine.
                         publish-process-wide?: #f))
             (press-v  0)
             (stage    (make-crucible-roofline-cadence-stage
                         coordinator:         coord
                         cadence-events:      1
                         drift-threshold-bps: 11500
                         hysteresis-windows:  2
                         cooldown-windows:    2
                         ewma-alpha-pct:      100
                         expected-wave-us-fn: (lambda (_reg _tok _ewma) 100)
                         probe-fn:            (lambda () (values 8589934592 press-v))))
             (orch     (make-cadence-orchestrator #f (list stage) #f))
             ;; Pin an active mid-turn `<think>` + tool span before drift arrives!
             (pinned   (quiescent-coord-open-turn! coord))
             (_tool    (quiescent-coord-stage-tool! coord 1)))
        ;; Under memory pressure (`press-v = 1`), background crucible sweep is suppressed
        (set! press-v 1)
        (.call orch .observe-wave! 16 140)
        (check (hash-get (.call stage .snapshot) "pressure_suppressed") => 1)
        (check (hash-get (.call stage .snapshot) "adaptations_triggered") => 0)
        ;; Clear memory pressure; window 1 accumulates hysteresis, window 2 fires shadow crucible!
        (set! press-v 0)
        (.call orch .observe-wave! 16 135)
        (check (hash-get (.call stage .snapshot) "last_outcome") => "hysteresis-accumulating")
        (check (hash-get (.call stage .snapshot) "adaptations_triggered") => 0)
        (.call orch .observe-wave! 16 140)
        (let ((mid-snap (.call stage .snapshot)))
          (check (hash-get mid-snap "adaptations_triggered") => 1)
          (check (hash-get mid-snap "quiescent_deferrals") => 1)
          (check (hash-get mid-snap "last_crucible_id") => "FusedSparseMoeGateUpCrucible.")
          (check (hash-get mid-snap "last_outcome") => "staged-awaiting-quiescence")
          ;; Active turn continues reading the exact pinned baseline catalog (`0` mid-turn tears!)
          (check (eq? (quiescent-coord-active-machine coord) (.@ pinned machine-profile)) => #t))
        ;; Close `<think>` and close turn -> staged MoE catalog promotes at quiescent boundary!
        (quiescent-coord-close-think! coord)
        (let* ((post-snap (quiescent-coord-close-turn! coord))
               (tel       (quiescent-coord-telemetry coord)))
          (check (fx> (.@ post-snap epoch-id) (.@ pinned epoch-id)) => #t)
          (check (.@ tel boundary-commits) => 1)
          (check (.@ tel weight-reloads) => 0)
          (check (.@ tel torn-reads) => 0))
        (.call orch .shutdown!)))

    (test-case "3. Bidirectional evolution rollback coupling reverts unconfirmed catalog epoch cleanly"
      (let* ((coord     (make-quiescent-catalog-coordinator
                          initial-machine:       AppleSiliconProMachine.
                          publish-process-wide?: #f))
             (base-ep   (.@ (quiescent-coord-active-snapshot coord) epoch-id))
             (stage     (make-crucible-roofline-cadence-stage
                          coordinator:         coord
                          cadence-events:      1
                          drift-threshold-bps: 11500
                          hysteresis-windows:  1
                          cooldown-windows:    1
                          ewma-alpha-pct:      100
                          expected-wave-us-fn: (lambda (_reg _tok _ewma) 80)
                          probe-fn:            (lambda () (values 8589934592 0))))
             (rb-hook-b (box #f))
             (mock-evo  (.o .set-on-rollback!:
                              (lambda (fn) (set-box! rb-hook-b fn)))))
        (bind-evolution-rollback-to-crucible! mock-evo stage)
        ;; Trigger B=1 GDN CoW adaptation while quiescent -> commits immediately to epoch 2
        (.call stage .on-fire! (hash ("tokens_decoded" 1) ("wave_us" 120)))
        (let ((s1 (.call stage .snapshot)))
          (check (hash-get s1 "immediate_promotions") => 1)
          (check (hash-get s1 "last_crucible_id") => "RecurrentGdnCowStateCrucible.")
          (check (fx> (hash-get s1 "active_epoch_id") base-ep) => #t))
        ;; Simulate `self-evolution` firing `.set-on-rollback!` due to wave SLA regression
        ((unbox rb-hook-b) 'regressed-strategy "recurrent-register-stream")
        (let ((s2  (.call stage .snapshot))
              (tel (quiescent-coord-telemetry coord)))
          (check (hash-get s2 "coordinated_rollbacks") => 1)
          (check (hash-get s2 "last_outcome") => "rolled-back")
          (check (.@ tel rollbacks) => 1)
          (check (eq? (quiescent-coord-active-machine coord) AppleSiliconProMachine.) => #t))))

    (test-case "4. R2-5 DVFS thermal clock throttling causes zero benchmark storm unless rank-inverted"
      (let* ((coord (make-quiescent-catalog-coordinator
                      initial-machine:       AppleSiliconProMachine.
                      publish-process-wide?: #f))
             (stage (make-crucible-roofline-cadence-stage
                      coordinator:         coord
                      cadence-events:      1
                      drift-threshold-bps: 11500
                      hysteresis-windows:  1
                      cooldown-windows:    1
                      ewma-alpha-pct:      100
                      expected-wave-us-fn: (lambda (_reg _tok _ewma) 100)
                      probe-fn:            (lambda () (values 8589934592 0)))))
        ;; 35% raw latency rise (135 us vs 100 us) under 0.70x thermal clock drop (7000 bps)
        ;; -> normalized drift = 135 * 7000 / 100 = 9450 bps < 11500 bps -> ZERO adaptation!
        (.call stage .on-fire!
          (hash ("tokens_decoded" 8) ("wave_us" 135) ("clock_ratio_bps" 7000)))
        (let ((s-therm (.call stage .snapshot)))
          (check (hash-get s-therm "last_drift_bps") => 9450)
          (check (hash-get s-therm "adaptations_triggered") => 0)
          (check (hash-get s-therm "last_outcome") => "within-roofline-envelope"))
        ;; Explicit candidate rank inversion overrides thermal masking and triggers re-crystallization
        (.call stage .on-fire!
          (hash ("tokens_decoded" 8)
                ("wave_us" 135)
                ("clock_ratio_bps" 7000)
                ("candidate_rank_inverted" #t)))
        (let ((s-inv (.call stage .snapshot)))
          (check (hash-get s-inv "adaptations_triggered") => 1))))))
