;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 3 Telemetry Guard Prototypes, Strong-Typed `json-proto` Lineage
;;; Contracts & Pure Proto/Seed Helpers
;;; (`reasoning/lineage/lineage-registry-contracts.ss`).
;;;
;;; Modular companion to `reasoning/lineage/lineage-registry.ss`.

(export
  TelemetryGuardSpec
  TelemetryGuard.
  EvolvableTelemetryGuard.
  LineageGenerationEntry
  LineageTargetState
  LineageRegistryManifest
  TelemetryObservation
  OnlineTelemetryStatus
  LineageRollbackReport
  LineageHydrationReport
  LineageHistoryResponse
  OnlineAutoEvolveReport
  +rollback-prompt-tag+
  %proto-name
  %proto->json-str
  %hydrate-proto
  %rebind-proto
  %take-first-n
  %make-seed-entry
  %make-seed-target-box)

(import (only-in :clan/poo/object .def .o .@ .ref .slot?)
        :std/encoding/json
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; Domain 3: Declarative `EvolvableTelemetryGuard.` (`:: @ [TelemetryGuard. Evolvable.]`)
;; ============================================================================
(def TelemetryGuardSpec
  (Record
    guard_name:         [String]
    min_speedup_milli:  [Integer]
    min_accept_pct:     [Integer]
    window_size:        [Integer]
    cooldown_requests:  [Integer]
    max_drift_ppm:      [Integer]
    max_phys_mb:        [Integer]
    require_parity_pct: [Integer]))

(.def (TelemetryGuard. self)
  guard_name:         "base-telemetry-guard"
  min_speedup_milli:  1500
  min_accept_pct:     75
  window_size:        2
  cooldown_requests:  1
  max_drift_ppm:      0
  max_phys_mb:        512
  require_parity_pct: 100)

(def EvolvableTelemetryGuard.
  (.o (:: @ [TelemetryGuard. Evolvable.])
      evolvable_domain:    "runtime-evolution-telemetry-guard"
      evolvable_contract:  TelemetryGuardSpec
      evolvable_name_slot: 'guard_name
      evolvable_genes:
        (list (evolution-choice-gene "window_size" '(2 3 4))
              (evolution-int-gene    "min_speedup_milli" 1400 1900 1.08)
              (evolution-int-gene    "min_accept_pct"    72   88   1.05))
      frozen_slots: '("max_drift_ppm" "max_phys_mb" "require_parity_pct")
      base_lineage_depth: 1))

;; ============================================================================
;; Generic Strong-Typed `json-proto` Lineage & Online Telemetry Contracts
;; ============================================================================
(def LineageGenerationEntry
  (Record
    generation:         [Integer]
    target_id:          [String]
    policy_name:        [String]
    parent_policy_name: [String]
    origin:             [String]
    speedup_milli:      [Integer]
    accept_pct:         [Integer]
    parity_pct:         [Integer]
    drift_ppm:          [Integer]
    snapshot_path:      [String]
    policy_json:        [String]))

(def LineageTargetState
  (Record
    target_id:         [String]
    active_generation: [Integer]
    total_generations: [Integer]
    promotions:        [Integer]
    rollbacks:         [Integer]
    auto_triggers:     [Integer]
    entries:           [(List LineageGenerationEntry)]))

(def LineageRegistryManifest
  (Record
    schema_version: [Integer]
    registry_id:    [String]
    manifest_path:  [String]
    targets:        [(List LineageTargetState)]))

(def TelemetryObservation
  (Record
    target_id:     [String]
    policy_name:   [String]
    speedup_milli: [Integer]
    accept_pct:    [Integer]
    parity_pct:    [Integer]
    drift_ppm:     [Integer]
    peak_phys_mb:  [Integer]))

(def OnlineTelemetryStatus
  (Record
    target_id:          [String]
    guard_name:         [String]
    observations_count: [Integer]
    mean_speedup_milli: [Integer]
    mean_accept_pct:    [Integer]
    max_drift_ppm:      [Integer]
    min_parity_pct:     [Integer]
    breached:           [Bool]
    breach_reason:      [String]
    auto_triggers:      [Integer]))

(def LineageRollbackReport
  (Record
    target_id:            [String]
    status:               [String]
    previous_generation:  [Integer]
    restored_generation:  [Integer]
    restored_policy_name: [String]
    srfi_rollback_bytes:  [Integer]
    rollback_ok:          [Bool]
    manifest_path:        [String]
    restored_policy_json: [String]))

(def LineageHydrationReport
  (Record
    registry_id:          [String]
    manifest_path:        [String]
    targets_hydrated:     [Integer]
    generations_restored: [Integer]
    hydrated_ok:          [Bool]))

(def LineageHistoryResponse
  (Record
    manifest:  [LineageRegistryManifest]
    telemetry: [(List OnlineTelemetryStatus)]))

(def OnlineAutoEvolveReport
  (Record
    target_id:                 [String]
    guard_name:                [String]
    triggered:                 [Bool]
    trigger_reason:            [String]
    before_generation:         [Integer]
    after_generation:          [Integer]
    before_mean_speedup_milli: [Integer]
    before_mean_accept_pct:    [Integer]
    champion_speedup_milli:    [Integer]
    champion_accept_pct:       [Integer]
    champion_parity_pct:       [Integer]
    champion_drift_ppm:        [Integer]
    champion_policy_name:      [String]
    manifest_path:             [String]
    peak_phys_mb:              [Integer]
    peak_mtl_mb:               [Integer]
    nan_inf:                   [Integer]))

;; ============================================================================
;; Generic Registry Helpers (Zero Domain Hardcoding!)
;; ============================================================================
(def +rollback-prompt-tag+ (make-prompt-token 'runtime-evolution-rollback))

(def (%proto-name proto)
  (let ((nsym (.@ proto evolvable_name_slot)))
    (if (and (symbol? nsym) (.slot? proto nsym))
      (let ((v (.ref proto nsym))) (if (string? v) v "unnamed"))
      "unnamed")))

(def (%proto->json-str contract proto)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash contract proto)))))

(def (%hydrate-proto contract base-proto json-str)
  (validate contract (json-proto-decode contract json-str base: base-proto)))

(def (%rebind-proto contract base-proto proto)
  (%hydrate-proto contract base-proto (%proto->json-str contract proto)))

(def (%take-first-n xs n)
  (let lp ((rest xs) (k n) (acc '()))
    (if (or (null? rest) (<= k 0)) (reverse acc) (lp (cdr rest) (- k 1) (cons (car rest) acc)))))

(def (%make-seed-entry contract tid base-proto)
  (let ((vpol (validate contract base-proto)))
    (validate LineageGenerationEntry
              (.o generation: 0 target_id: tid
                  policy_name: (%proto-name vpol) parent_policy_name: "root"
                  origin: "seed" speedup_milli: 1500 accept_pct: 85
                  parity_pct: 100 drift_ppm: 0 snapshot_path: ""
                  policy_json: (%proto->json-str contract vpol)))))

(def (%make-seed-target-box contract tid base-proto)
  (let ((h (make-hash-table))
        (vpol (validate contract base-proto)))
    (hash-put! h 'target-id tid)
    (hash-put! h 'base-proto base-proto)
    (hash-put! h 'active-proto vpol)
    (hash-put! h 'active-gen 0)
    (hash-put! h 'promotions 0)
    (hash-put! h 'rollbacks 0)
    (hash-put! h 'auto-triggers 0)
    (hash-put! h 'entries (list (%make-seed-entry contract tid base-proto)))
    (hash-put! h 'telemetry '())
    h))
