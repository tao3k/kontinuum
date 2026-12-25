;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV Yuanxu `Benchmarks.decision-head` Objects:
;;; Hardware-agnostic DecisionHead benchmark scenarios composed with ANY
;;; `Profiles.platforms` hardware profile (`AppleSiliconProProfile.`,
;;; `AppleSiliconMaxProfile.`, `CudaAdaProfile.`, `CudaHopperProfile.`, or
;;; portable CPU) via `.mix` (0 C/FFI).

(import (only-in :clan/poo/object .@ .def .mix .o)
        (only-in :clan/poo/type element? Object)
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        "types.ss")

(export
  PortableCpuHardwareProfile.
  DecisionHeadScenarioBase.
  DecisionHeadPrefixEscalationScenario.
  DecisionHeadColdStartHydrationScenario.
  derive-decision-head-scenario
  bind-decision-head-hardware-profile
  list-decision-head-scenarios
  filter-decision-head-scenarios-by-category
  filter-decision-head-scenarios-by-backend
  run-decision-head-cold-start-hydration-benchmark
  DecisionHeadBenchmarkSuite.)

(def (%now-us)
  (* (time->seconds (current-time)) 1e6))

(.def PortableCpuHardwareProfile.
  id: 'portable-cpu-ref
  backend: 'portable-cpu
  silicon-target: 'generic-cpu
  max-sram-bytes: 32768
  ram-mib: 16384
  ssm-pool-mib: 1024
  ssm-ring-max-mib: 256
  tier-disk-mib: 4096
  host-workers: 4)

(.def DecisionHeadScenarioBase.
  scenario-id: 'decision-head-base
  category: 'decision-head-throughput
  hardware-profile: PortableCpuHardwareProfile.
  excluded-from-prod-build?: #t
  auto-escalate?: #f
  escalation-max-tokens: 48
  cold-start-packstore?: #f
  option-count: 4
  fact-labels: '("node_a_offline" "node_b_healthy")
  description: "Hardware-agnostic base scenario for DecisionHead benchmarks; mix any Profiles.platforms hardware profile.")

(def (derive-decision-head-scenario base (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides base)))
    (unless (element? DecisionHeadScenarioContract derived)
      (error "derive-decision-head-scenario: derived scenario violates sealed contract" derived))
    derived))

;; Extend any DecisionHead scenario with any machine/accelerator hardware profile via `.mix`
;; (e.g. `(.@ AppleSiliconProProfile. hardware)`, `(.@ CudaAdaProfile. hardware)`).
(def (bind-decision-head-hardware-profile scenario hw-profile)
  (unless (element? PlatformHardwareProfileContract hw-profile)
    (error "bind-decision-head-hardware-profile: invalid PlatformHardwareProfileContract" hw-profile))
  (derive-decision-head-scenario scenario (.o hardware-profile: hw-profile)))

(def DecisionHeadPrefixEscalationScenario.
  (derive-decision-head-scenario
    DecisionHeadScenarioBase.
    (.o scenario-id: 'decision-head-l1-l2-prefix-escalation
        category: 'l1-l2-escalation-e2e
        auto-escalate?: #t
        escalation-max-tokens: 64
        description: "Profile-driven DecisionHead + Wave-15 M29c prefix-anchored L1->L2 escalation.")))

(def DecisionHeadColdStartHydrationScenario.
  (derive-decision-head-scenario
    DecisionHeadScenarioBase.
    (.o scenario-id: 'decision-head-cold-start-ab-packstore-hydration
        category: 'cold-start-packstore-hydration
        cold-start-packstore?: #t
        description: "Alternating A/B CRC32C PackStore cold-start hydration enabling 0-GPU Request #1.")))

(def %registered-decision-head-scenarios
  (list DecisionHeadPrefixEscalationScenario.
        DecisionHeadColdStartHydrationScenario.))

(def (list-decision-head-scenarios)
  %registered-decision-head-scenarios)

(def (filter-decision-head-scenarios-by-category category)
  (filter (lambda (sc) (eq? (.@ sc category) category))
          %registered-decision-head-scenarios))

(def (filter-decision-head-scenarios-by-backend backend-sym)
  (filter (lambda (sc) (eq? (.@ (.@ sc hardware-profile) backend) backend-sym))
          %registered-decision-head-scenarios))

;; Deterministic cold-start A/B PackStore hydration + cross-plane cone retraction
;; + uncertain L2 non-sealing benchmark parameterized by `scenario` (incl. bound
;; `hardware-profile` metadata) returning a sealed `DecisionHeadReceiptContract`.
(def (run-decision-head-cold-start-hydration-benchmark scenario
                                                       (store-dir : :string)
                                                       (iters : :fixnum := 200))
  (unless (element? DecisionHeadScenarioContract scenario)
    (error "run-decision-head-cold-start-hydration-benchmark: invalid scenario" scenario))
  (let* ((hw         (.@ scenario hardware-profile))
         (hw-id      (.@ hw id))
         (hw-backend (.@ hw backend))
         (hw-target  (.@ hw silicon-target))
         (dc-warm (epistemic-decision-collapse-create 64 0.75))
         (opts-a  '("Drain Node A" "Keep Node A"))
         (opts-b  '("Hold Storage B" "Rebalance Storage B"))
         (key-a   (decision-collapse-canonical-key "cluster" "dA" "Node A action?" opts-a "profile-model" "option-set-interactor-bilinear" 1))
         (key-b   (decision-collapse-canonical-key "cluster" "dB" "Storage B action?" opts-b "profile-model" "option-set-interactor-bilinear" 1))
         (key-esc (decision-collapse-canonical-key "cluster" "dE" "Ambiguous?" opts-a "profile-model" "option-set-interactor-bilinear" 1))
         (cone-a  (decision-collapse-fact-labels->cone-mask '("node_a_offline")))
         (cone-b  (decision-collapse-fact-labels->cone-mask '("node_b_healthy"))))
    (epistemic-decision-collapse-seal! dc-warm key-a cone-a 1 1 0 0.91 "Drain Node A" #f #f)
    (epistemic-decision-collapse-seal! dc-warm key-b cone-b 1 1 0 0.94 "Hold Storage B" #f #f)
    (let* ((l2-sealed? (epistemic-decision-collapse-seal! dc-warm key-esc cone-a 1 1 0 0.52 "Drain Node A" #f #f))
           (c-rec      (decision-packstore-commit! store-dir dc-warm "profile-model" "option-set-interactor-bilinear"))
           (dc-cold    (epistemic-decision-collapse-create 64 0.75))
           (h-rec      (decision-packstore-hydrate! store-dir dc-cold "profile-model" "option-set-interactor-bilinear")))
      (let-values (((r1-hit? _r1-st _r1-w _r1-p _r1-t _r1-lv _r1-c _r1-we _r1-pe)
                    (epistemic-decision-collapse-lookup! dc-cold key-a 0.75 #f)))
        (let* ((n  (fxmax 10 iters))
               (t0 (%now-us)))
          (let lp ((i 0))
            (when (fx< i n)
              (epistemic-decision-collapse-lookup! dc-cold key-a 0.75 #f)
              (lp (fx+ i 1))))
          (let* ((l0-us (/ (- (%now-us) t0) (exact->inexact n))))
            (epistemic-decision-collapse-retract-facts! dc-cold cone-a)
            (let-values (((a-after? _as _aw _ap _at _al _ac _awe _ape)
                          (epistemic-decision-collapse-lookup! dc-cold key-a 0.75 #f))
                         ((b-after? _bs _bw _bp _bt _bl _bc _bwe _bpe)
                          (epistemic-decision-collapse-lookup! dc-cold key-b 0.75 #f)))
              (let* ((tel (epistemic-decision-collapse-telemetry dc-cold))
                     (rec (.o scenario-id: (.@ scenario scenario-id)
                              hardware-profile-id: hw-id
                              backend: hw-backend
                              silicon-target: hw-target
                              cold-start-hydrated-entries: (decision-packstore-hydrate-receipt-hydrated-count h-rec)
                              cold-start-req-one-l0-hit?: r1-hit?
                              cold-start-req-one-gpu-invoked?: (not r1-hit?)
                              l1-to-l2-auto-escalated?: (not l2-sealed?)
                              l2-sealed-to-l0?: l2-sealed?
                              cross-plane-retract-blocked?: (not a-after?)
                              disjoint-cone-preserved?: b-after?
                              stale-serves: (cdr (assq 'stale-serves tel))
                              cold-start-l0-us: l0-us
                              packstore-commit-gen: (decision-packstore-commit-receipt-generation c-rec)
                              telemetry: tel)))
                (unless (element? DecisionHeadReceiptContract rec)
                  (error "run-decision-head-cold-start-hydration-benchmark: receipt violates sealed contract" rec))
                rec))))))))

(.def DecisionHeadBenchmarkSuite.
  suite-id: 'kontinuum-decision-head-benchmarks
  mount-owner: 'Benchmarks.decision-head
  excluded-from-prod-build?: #t
  zero-ffi?: #t
  scenarios: %registered-decision-head-scenarios
  list-scenarios: list-decision-head-scenarios
  filter-by-category: filter-decision-head-scenarios-by-category
  filter-by-backend: filter-decision-head-scenarios-by-backend
  bind-hardware-profile: bind-decision-head-hardware-profile
  derive-scenario: derive-decision-head-scenario
  run-cold-start-hydration-bench: run-decision-head-cold-start-hydration-benchmark)
