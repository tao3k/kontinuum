;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Generic Persistent Lineage
;;; Registry, SRFI-226 Verified Generation Rollback & Online Telemetry-Triggered
;;; Auto-Evolution (`runtime/evolution/lineage-registry.ss`).
;;;
;;; Architecture:
;;;   Standalone, domain-agnostic top-level `Runtime.evolution` component with
;;;   ZERO server/HTTP/MESH/FFI coupling. Any subsystem (MESH, Scheduler,
;;;   Residency, Profiles) instantiates `(make-lineage-registry ...)` over any
;;;   `Evolvable.` POO + `json-proto` contract to obtain:
;;;     1. 3rd Independent Declarative `Evolvable.` Domain:
;;;          `EvolvableTelemetryGuard.` (`:: @ [TelemetryGuard. Evolvable.]`)
;;;          exposes tunable trigger thresholds (`window_size`,
;;;          `min_speedup_milli`, `min_accept_pct`) while sealing invariants
;;;          (`max_drift_ppm`, `max_phys_mb`, `require_parity_pct`).
;;;     2. Append-Only Persistent Lineage Ledger (`LineageRegistryManifest`) &
;;;          Cross-Session Cold-Restart Hydration (`lineage-registry-hydrate!`).
;;;     3. One-Click SRFI-226 Verified Generation Rollback (`0`-byte abort on
;;;          invalid or invariant-violating targets, historical entries immutable).
;;;     4. Sliding-Window Online Telemetry Observer & Closed-Loop Auto-Evolution
;;;          Controller (`lineage-registry-run-auto-evolve!`).

(export TelemetryGuardSpec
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
        make-lineage-registry
        lineage-registry-manifest-path
        lineage-registry-promotions-total
        lineage-registry-reset!
        lineage-registry-active-proto
        lineage-registry-active-generation
        lineage-registry-active-guard
        lineage-registry-set-guard!
        lineage-registry-run-guard-evolution!
        lineage-registry-manifest-snapshot
        lineage-registry-record-promotion!
        lineage-registry-save-manifest!
        lineage-registry-hydrate!
        lineage-registry-rollback!
        lineage-registry-observe-telemetry!
        lineage-registry-telemetry-status
        lineage-registry-run-auto-evolve! lineage-registry-fault-count reset-lineage-registry-fault-count!)

(def *lineage-registry-fault-count* (make-atomic-fxbox 0))
(def (lineage-registry-fault-count) => :fixnum (atomic-fxbox-ref *lineage-registry-fault-count* (memory-order acquire)))
(def (reset-lineage-registry-fault-count!) => :void (atomic-fxbox-set! *lineage-registry-fault-count* 0 (memory-order release)) (void))
(def (%lineage-registry-record-fault! _e) (atomic-fxbox-fetch-add! *lineage-registry-fault-count* 1 (memory-order relaxed)) (void))

(import (only-in :clan/poo/object .def .o .@ .ref .slot?)
        :std/encoding/json
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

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

(def (make-lineage-registry registry-id contract seed-targets
                            manifest-path: (mpath (runtime-scratch-path "runtime_evolution_lineage_manifest.json"))
                            on-activate: (on-act #f))
  (let ((tbl (make-hash-table))
        (order (map car seed-targets)))
    (for-each
      (lambda (pair)
        (hash-put! tbl (car pair) (%make-seed-target-box contract (car pair) (cdr pair))))
      seed-targets)
    (let ((reg (make-hash-table)))
      (hash-put! reg 'id registry-id)
      (hash-put! reg 'contract contract)
      (hash-put! reg 'seeds seed-targets)
      (hash-put! reg 'order order)
      (hash-put! reg 'mtx (make-completion-fifo-gate (string->symbol (string-append "lineage-" registry-id))))
      (hash-put! reg 'manifest-path (make-atomic-box mpath))
      (hash-put! reg 'guard (make-atomic-box EvolvableTelemetryGuard.))
      (hash-put! reg 'targets (make-atomic-box tbl))
      (hash-put! reg 'promotions-total (make-atomic-box 0))
      (hash-put! reg 'on-activate on-act)
      reg)))

(def (lineage-registry-manifest-path reg)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (atomic-box-ref (hash-get reg 'manifest-path))))

(def (lineage-registry-promotions-total reg)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (atomic-box-ref (hash-get reg 'promotions-total))))

(def (%target-box-locked reg tid)
  (let* ((tbl (atomic-box-ref (hash-get reg 'targets)))
         (st  (hash-get tbl tid)))
    (unless st (error "lineage-registry: unknown target_id" tid))
    st))

(def (%build-target-state-locked st)
  (let ((ents (hash-get st 'entries)))
    (validate LineageTargetState
              (.o target_id:         (hash-get st 'target-id)
                  active_generation: (hash-get st 'active-gen)
                  total_generations: (length ents)
                  promotions:        (hash-get st 'promotions)
                  rollbacks:         (hash-get st 'rollbacks)
                  auto_triggers:     (hash-get st 'auto-triggers)
                  entries:           ents))))

(def (%build-manifest-locked reg)
  (let ((tbl (atomic-box-ref (hash-get reg 'targets))))
    (validate LineageRegistryManifest
              (.o schema_version: 1
                  registry_id:    (hash-get reg 'id)
                  manifest_path:  (atomic-box-ref (hash-get reg 'manifest-path))
                  targets:        (map (lambda (tid)
                                         (%build-target-state-locked (hash-get tbl tid)))
                                       (hash-get reg 'order))))))

(def %manifest-tmp-seq-b (make-atomic-fxbox 0))

(def (%next-manifest-tmp-path path)
  (let ((seq (fx+ (atomic-fxbox-fetch-add! %manifest-tmp-seq-b 1) 1)))
    (string-append path ".lin."
                   (number->string (host-process-current-pid)) "."
                   (number->string seq) ".tmp")))

(def (%write-manifest-file! manifest path)
  ;; Atomic fan-out-safe persistence (`ADR-0177`, `REQ-JPROTO-92`):
  ;; PID + mutex-atomic sequence temp file + atomic `rename-file` + cleanup.
  (let ((tmp (%next-manifest-tmp-path path))
        (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (p) (write-json p (proto->json-hash LineageRegistryManifest manifest))))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      path
      (finally
        (when (and (not renamed?) (host-storage-file-exists? tmp))
          (with-catch %lineage-registry-record-fault! (lambda () (host-storage-delete-file tmp))))))))

(def (%notify-activate reg tid proto)
  (let ((fn (hash-get reg 'on-activate)))
    (when fn (fn tid proto))))

(def (lineage-registry-reset! reg manifest-path: (mpath #f))
  (let ((mtx (hash-get reg 'mtx))
        (contract (hash-get reg 'contract))
        (seeds (hash-get reg 'seeds)))
    (let ((pending-acts
           (with-completion-fifo-gate mtx
             
               (when (and (string? mpath) (> (string-length mpath) 0))
                 (atomic-box-set! (hash-get reg 'manifest-path) mpath))
               (atomic-box-set! (hash-get reg 'guard) EvolvableTelemetryGuard.)
               (atomic-box-set! (hash-get reg 'promotions-total) 0)
               (let ((tbl (make-hash-table))
                     (acts '()))
                 (for-each
                   (lambda (pair)
                     (let ((st (%make-seed-target-box contract (car pair) (cdr pair))))
                       (hash-put! tbl (car pair) st)
                       (set! acts (cons (cons (car pair) (hash-get st 'active-proto)) acts))))
                   seeds)
                 (atomic-box-set! (hash-get reg 'targets) tbl)
                 (reverse acts)))))
      ;; Invoke `on-activate` callbacks strictly OUTSIDE `mtx` (zero reentrant deadlock).
      (for-each (lambda (p) (%notify-activate reg (car p) (cdr p))) pending-acts)
      #t)))

(def (lineage-registry-active-proto reg tid)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (hash-get (%target-box-locked reg tid) 'active-proto)))

(def (lineage-registry-active-generation reg tid)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (hash-get (%target-box-locked reg tid) 'active-gen)))

(def (lineage-registry-active-guard reg)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (atomic-box-ref (hash-get reg 'guard))))

(def (lineage-registry-set-guard! reg guard)
  (let ((vguard (validate TelemetryGuardSpec guard)))
    (with-completion-fifo-gate (hash-get reg 'mtx)
      
        (atomic-box-set! (hash-get reg 'guard) vguard)
        vguard)))

(def (lineage-registry-manifest-snapshot reg)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (%build-manifest-locked reg)))

(def (lineage-registry-save-manifest! reg path: (mpath #f))
  (with-completion-fifo-gate (hash-get reg 'mtx)
    
      (let* ((target-p (if (and (string? mpath) (> (string-length mpath) 0))
                         mpath
                         (atomic-box-ref (hash-get reg 'manifest-path))))
             (prev-p (atomic-box-ref (hash-get reg 'manifest-path))))
        (atomic-box-set! (hash-get reg 'manifest-path) target-p)
        (let ((m (%build-manifest-locked reg)))
          (with-catch
            (lambda (e)
              (atomic-box-set! (hash-get reg 'manifest-path) prev-p)
              (raise e))
            (lambda ()
              (%write-manifest-file! m target-p)
              m))))))

;; ============================================================================
;; Domain 3 Driver: Evolve `EvolvableTelemetryGuard.` via `run-evolution-engine!`
;; ============================================================================
(def (lineage-registry-run-guard-evolution!
       reg snapshot-path: (snap-path (runtime-scratch-path "runtime_evolved_telemetry_guard.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((ws   (.@ cand window_size))
                  (mspd (.@ cand min_speedup_milli))
                  (macc (.@ cand min_accept_pct))
                  (mdr  (.@ cand max_drift_ppm))
                  (mphy (.@ cand max_phys_mb))
                  (rpar (.@ cand require_parity_pct))
                  (sens (+ 1550 (* (- 5 ws) 120)
                           (quotient (- mspd 1400) 2)
                           (* (- macc 72) 15))))
             (.o score_milli: (+ sens 400) speedup_milli: sens
                 accept_pct: (min 100 (+ 82 (* (- 5 ws) 3)))
                 parity_pct: rpar drift_ppm: mdr
                 peak_phys_mb: (min mphy 256) peak_mtl_mb: 64 nan_inf: 0
                 extra_ok: (and (= mdr 0) (<= mphy 512) (= rpar 100))
                 extra_reason: "ok")))))
    (run-evolution-engine!
      EvolvableTelemetryGuard. oracle!
      tag-prefix: "tel-guard"
      snapshot-path: snap-path
      promote-fn: (lambda (champ) (lineage-registry-set-guard! reg champ) #t))))

;; ============================================================================
;; Append-Only Promotion Recording & Cross-Session Cold-Restart Hydration
;; ============================================================================
(def (lineage-registry-record-promotion!
       reg tid champ-proto
       speedup-milli: (spd-m 1500) accept-pct: (acc 85)
       parity-pct: (par 100) drift-ppm: (drift 0)
       origin: (orig-tag "manual-evolve") snapshot-path: (snap "")
       manifest-path: (mpath #f))
  (let ((mtx (hash-get reg 'mtx))
        (contract (hash-get reg 'contract)))
    (let-values (((entry epol)
                  (with-completion-fifo-gate mtx
                    
                      (let* ((prev-mpath (atomic-box-ref (hash-get reg 'manifest-path)))
                             (eff-mpath  (if (and (string? mpath) (> (string-length mpath) 0))
                                           mpath prev-mpath))
                             (st         (%target-box-locked reg tid))
                             (base       (hash-get st 'base-proto))
                             (epol       (%rebind-proto contract base champ-proto))
                             (ents       (hash-get st 'entries))
                             (prev-id    (hash-get st 'active-gen))
                             (prev-proto (hash-get st 'active-proto))
                             (prev-prom  (hash-get st 'promotions))
                             (prev-tot   (atomic-box-ref (hash-get reg 'promotions-total)))
                             (prev-auto  (hash-get st 'auto-triggers))
                             (prev-tel   (hash-get st 'telemetry))
                             (prev-e     (let lp ((xs ents))
                                           (cond ((null? xs) (car ents))
                                                 ((= (.@ (car xs) generation) prev-id) (car xs))
                                                 (else (lp (cdr xs))))))
                             (next-g     (length ents))
                             (entry      (validate LineageGenerationEntry
                                                   (.o generation: next-g target_id: tid
                                                       policy_name: (%proto-name epol)
                                                       parent_policy_name: (.@ prev-e policy_name)
                                                       origin: orig-tag speedup_milli: spd-m
                                                       accept_pct: acc parity_pct: par drift_ppm: drift
                                                       snapshot_path: snap
                                                       policy_json: (%proto->json-str contract epol)))))
                        ;; Stage update, persist manifest atomically, and roll back live state on I/O error!
                        (atomic-box-set! (hash-get reg 'manifest-path) eff-mpath)
                        (hash-put! st 'entries (append ents (list entry)))
                        (hash-put! st 'active-gen next-g)
                        (hash-put! st 'active-proto epol)
                        (hash-put! st 'promotions (+ prev-prom 1))
                        (atomic-box-set! (hash-get reg 'promotions-total) (+ prev-tot 1))
                        (when (string=? orig-tag "auto-evolve")
                          (hash-put! st 'auto-triggers (+ prev-auto 1))
                          (hash-put! st 'telemetry '()))
                        (with-catch
                          (lambda (e)
                            (atomic-box-set! (hash-get reg 'manifest-path) prev-mpath)
                            (hash-put! st 'entries ents)
                            (hash-put! st 'active-gen prev-id)
                            (hash-put! st 'active-proto prev-proto)
                            (hash-put! st 'promotions prev-prom)
                            (atomic-box-set! (hash-get reg 'promotions-total) prev-tot)
                            (hash-put! st 'auto-triggers prev-auto)
                            (hash-put! st 'telemetry prev-tel)
                            (raise e))
                          (lambda ()
                            (let ((manifest (%build-manifest-locked reg)))
                              (%write-manifest-file! manifest eff-mpath)
                              (values entry epol))))))))
      ;; Notify activation callback strictly OUTSIDE `mtx` (zero reentrant deadlock).
      (%notify-activate reg tid epol)
      entry)))

(def (lineage-registry-hydrate! reg path)
  ;; Fail-closed cold-restart hydration (`ADR-0177`, `REQ-JPROTO-92`):
  ;; decode, validate every generation against `contract` + `base`, and prove
  ;; lineage DAG acyclicity / root-connectivity / active-generation validity via
  ;; `:gerbil-ascent` (`ascent-verify-lineage-dag`) BEFORE mutating live `reg`!
  (unless (and (string? path) (> (string-length path) 0) (host-storage-file-exists? path))
    (error "lineage-registry-hydrate!: missing or invalid manifest path" path))
  (let* ((contract (hash-get reg 'contract))
         (seeds    (hash-get reg 'seeds))
         (mtx      (hash-get reg 'mtx))
         (manifest (validate LineageRegistryManifest
                             (json-proto-decode LineageRegistryManifest path file?: #t)))
         (tstates  (.@ manifest targets)))
    (when (null? tstates)
      (error "lineage-registry-hydrate!: empty targets list in manifest" path))
    (let ((tbl        (make-hash-table))
          (activated  '())
          (total-gens 0)
          (tot-prom   0))
      ;; Pre-seed defaults so any omitted target still has a valid root box.
      (for-each
        (lambda (pair)
          (hash-put! tbl (car pair) (%make-seed-target-box contract (car pair) (cdr pair))))
        seeds)
      ;; Validate & verify EVERY target off-lock before touching live registry state.
      (for-each
        (lambda (ts)
          (let* ((tid     (.@ ts target_id))
                 (spair   (assoc tid seeds))
                 (base    (if spair (cdr spair) (error "hydrate: unknown target" tid)))
                 (act-gen (.@ ts active_generation))
                 (ents    (.@ ts entries)))
            (when (null? ents)
              (error "hydrate: empty lineage entries" tid))
            (let ((aver (ascent-verify-lineage-dag ents act-gen)))
              (unless (cdr (assq 'valid? aver))
                (error "hydrate: Ascent lineage DAG verification failed (fail-closed)"
                       tid (cdr (assq 'reason aver)) aver)))
            (let* ((act-e   (let lp ((xs ents))
                              (cond ((null? xs)
                                     (error "hydrate: active_generation missing" tid act-gen))
                                    ((= (.@ (car xs) generation) act-gen) (car xs))
                                    (else (lp (cdr xs))))))
                   (act-pol (%hydrate-proto contract base (.@ act-e policy_json)))
                   (st      (make-hash-table)))
              ;; Validate every generation's JSON payload against `contract` + `base`.
              (for-each (lambda (e) (%hydrate-proto contract base (.@ e policy_json))) ents)
              (set! total-gens (+ total-gens (length ents)))
              (set! tot-prom (+ tot-prom (.@ ts promotions)))
              (hash-put! st 'target-id tid)
              (hash-put! st 'base-proto base)
              (hash-put! st 'active-proto act-pol)
              (hash-put! st 'active-gen act-gen)
              (hash-put! st 'promotions (.@ ts promotions))
              (hash-put! st 'rollbacks (.@ ts rollbacks))
              (hash-put! st 'auto-triggers (.@ ts auto_triggers))
              (hash-put! st 'entries ents)
              (hash-put! st 'telemetry '())
              (hash-put! tbl tid st)
              (set! activated (cons (cons tid act-pol) activated)))))
        tstates)
      ;; All validations & Ascent proofs succeeded -> atomic swap under lock, notify off-lock!
      (let ((rep
             (with-completion-fifo-gate mtx
               
                 (atomic-box-set! (hash-get reg 'manifest-path) path)
                 (atomic-box-set! (hash-get reg 'guard) EvolvableTelemetryGuard.)
                 (atomic-box-set! (hash-get reg 'targets) tbl)
                 (atomic-box-set! (hash-get reg 'promotions-total) tot-prom)
                 (validate LineageHydrationReport
                           (.o registry_id:          (.@ manifest registry_id)
                               manifest_path:        path
                               targets_hydrated:     (length tstates)
                               generations_restored: total-gens
                               hydrated_ok:          (and (>= (length tstates) 1)
                                                          (>= total-gens (length tstates))))))))
        (for-each (lambda (p) (%notify-activate reg (car p) (cdr p)))
                  (reverse activated))
        rep))))

;; ============================================================================
;; One-Click SRFI-226 Verified Generation Rollback (`0`-Byte Abort on Invalid)
;; ============================================================================
(def (lineage-registry-rollback! reg tid target-gen manifest-path: (mpath #f))
  (let ((mtx (hash-get reg 'mtx))
        (contract (hash-get reg 'contract)))
    (let-values (((res act-proto)
                  (with-completion-fifo-gate mtx
                    
                      (let* ((prev-mpath (atomic-box-ref (hash-get reg 'manifest-path)))
                             (eff-mpath  (if (and (string? mpath) (> (string-length mpath) 0))
                                           mpath prev-mpath))
                             (st         (%target-box-locked reg tid))
                             (base       (hash-get st 'base-proto))
                             (ents       (hash-get st 'entries))
                             (prev-g     (hash-get st 'active-gen))
                             (cur-p      (hash-get st 'active-proto))
                             (prev-rbs   (hash-get st 'rollbacks))
                             (prev-tel   (hash-get st 'telemetry)))
                        (call-with-control-prompt
                          +rollback-prompt-tag+
                          (lambda ()
                            (unless (and (integer? target-gen) (>= target-gen 0))
                              (abort-to-control-prompt +rollback-prompt-tag+ "invalid-negative-generation"))
                            (let ((found (let lp ((xs ents))
                                           (cond ((null? xs) #f)
                                                 ((= (.@ (car xs) generation) target-gen) (car xs))
                                                 (else (lp (cdr xs)))))))
                              (unless found
                                (abort-to-control-prompt +rollback-prompt-tag+ "generation-not-found"))
                              (unless (and (= (.@ found parity_pct) 100) (= (.@ found drift_ppm) 0))
                                (abort-to-control-prompt +rollback-prompt-tag+ "generation-failed-parity-invariant"))
                              ;; Ascent Stratified Datalog rollback eligibility cross-oracle (`ADR-0177`, `REQ-JPROTO-92`)
                              (let ((aver (ascent-verify-lineage-dag ents prev-g rollback-target: target-gen)))
                                (unless (cdr (assq 'valid? aver))
                                  (abort-to-control-prompt +rollback-prompt-tag+ (cdr (assq 'reason aver)))))
                              (let ((epol (%hydrate-proto contract base (.@ found policy_json))))
                                (atomic-box-set! (hash-get reg 'manifest-path) eff-mpath)
                                (hash-put! st 'active-gen target-gen)
                                (hash-put! st 'active-proto epol)
                                (hash-put! st 'rollbacks (+ prev-rbs 1))
                                (hash-put! st 'telemetry '())
                                (with-catch
                                  (lambda (e)
                                    (atomic-box-set! (hash-get reg 'manifest-path) prev-mpath)
                                    (hash-put! st 'active-gen prev-g)
                                    (hash-put! st 'active-proto cur-p)
                                    (hash-put! st 'rollbacks prev-rbs)
                                    (hash-put! st 'telemetry prev-tel)
                                    (raise e))
                                  (lambda ()
                                    (let ((manifest (%build-manifest-locked reg)))
                                      (%write-manifest-file! manifest eff-mpath)
                                      (values
                                        (validate LineageRollbackReport
                                                  (.o target_id: tid status: "rolled-back"
                                                      previous_generation: prev-g restored_generation: target-gen
                                                      restored_policy_name: (%proto-name epol)
                                                      srfi_rollback_bytes: 0 rollback_ok: #t
                                                      manifest_path: eff-mpath
                                                      restored_policy_json: (.@ found policy_json)))
                                        epol)))))))
                          (lambda (reason)
                            (values
                              (validate LineageRollbackReport
                                        (.o target_id: tid status: (string-append "srfi-rejected:" reason)
                                            previous_generation: prev-g restored_generation: prev-g
                                            restored_policy_name: (%proto-name cur-p)
                                            srfi_rollback_bytes: 0 rollback_ok: #f
                                            manifest_path: prev-mpath
                                            restored_policy_json: (%proto->json-str contract cur-p)))
                              #f)))))))
      (when act-proto
        (%notify-activate reg tid act-proto))
      res)))

;; ============================================================================
;; Sliding-Window Online Telemetry Observer & Closed-Loop Auto-Evolution
;; ============================================================================
(def (%evaluate-telemetry-status-locked reg tid)
  (let* ((st    (%target-box-locked reg tid))
         (guard (atomic-box-ref (hash-get reg 'guard)))
         (obs   (hash-get st 'telemetry))
         (cnt   (length obs)))
    (if (= cnt 0)
      (validate OnlineTelemetryStatus
                (.o target_id: tid guard_name: (.@ guard guard_name)
                    observations_count: 0 mean_speedup_milli: 0 mean_accept_pct: 0
                    max_drift_ppm: 0 min_parity_pct: 100 breached: #f
                    breach_reason: "no-observations"
                    auto_triggers: (hash-get st 'auto-triggers)))
      (let* ((sum-spd (apply + (map (lambda (o) (.@ o speedup_milli)) obs)))
             (sum-acc (apply + (map (lambda (o) (.@ o accept_pct)) obs)))
             (m-spd   (quotient sum-spd cnt))
             (m-acc   (quotient sum-acc cnt))
             (max-dr  (apply max (map (lambda (o) (.@ o drift_ppm)) obs)))
             (min-par (apply min (map (lambda (o) (.@ o parity_pct)) obs)))
             (min-w   (.@ guard window_size))
             (reason
              (cond
               ((> max-dr (.@ guard max_drift_ppm)) "drift-breach")
               ((< min-par (.@ guard require_parity_pct)) "parity-breach")
               ((and (>= cnt min-w) (< m-acc (.@ guard min_accept_pct))) "accept-below-guard")
               ((and (>= cnt min-w) (< m-spd (.@ guard min_speedup_milli))) "speedup-below-guard")
               (else "healthy"))))
        (validate OnlineTelemetryStatus
                  (.o target_id: tid guard_name: (.@ guard guard_name)
                      observations_count: cnt mean_speedup_milli: m-spd mean_accept_pct: m-acc
                      max_drift_ppm: max-dr min_parity_pct: min-par
                      breached: (not (string=? reason "healthy"))
                      breach_reason: reason
                      auto_triggers: (hash-get st 'auto-triggers)))))))

(def (lineage-registry-observe-telemetry!
       reg tid policy-name speedup-milli accept-pct parity-pct drift-ppm peak-phys-mb)
  (let ((obs (validate TelemetryObservation
                       (.o target_id: tid policy_name: policy-name
                           speedup_milli: speedup-milli accept_pct: accept-pct
                           parity_pct: parity-pct drift_ppm: drift-ppm
                           peak_phys_mb: peak-phys-mb))))
    (with-completion-fifo-gate (hash-get reg 'mtx)
      
        (let* ((st    (%target-box-locked reg tid))
               (guard (atomic-box-ref (hash-get reg 'guard)))
               (wcap  (max 1 (.@ guard window_size)))
               (nxt   (%take-first-n (cons obs (hash-get st 'telemetry)) wcap)))
          (hash-put! st 'telemetry nxt)
          (%evaluate-telemetry-status-locked reg tid)))))

(def (lineage-registry-telemetry-status reg tid)
  (with-completion-fifo-gate (hash-get reg 'mtx)
    (%evaluate-telemetry-status-locked reg tid)))

;; Closed-Loop Auto-Evolution Driver:
;;   `evolve-fn` is a caller-supplied 0-arg thunk returning a POO object with:
;;     `champion_policy`, `champion_speedup_milli`, `champion_accept_pct`,
;;     `champion_parity_pct`, `champion_drift_ppm`, `snapshot_path`,
;;     `peak_phys_mb`, `peak_mtl_mb`, `nan_inf`.
(def (lineage-registry-run-auto-evolve!
       reg tid evolve-fn
       force?: (force? #f) manifest-path: (mpath #f) fallback-phys-mb: (fb-phys 0))
  (let* ((status (lineage-registry-telemetry-status reg tid))
         (guard  (lineage-registry-active-guard reg))
         (st-bef (lineage-registry-active-generation reg tid))
         (trig?  (or force? (.@ status breached)))
         (reason (cond ((.@ status breached) (.@ status breach_reason))
                       (force? "forced-auto-evolve")
                       (else "healthy-no-trigger"))))
    (if (not trig?)
      (let ((cur-p (lineage-registry-active-proto reg tid)))
        (validate OnlineAutoEvolveReport
                  (.o target_id: tid guard_name: (.@ guard guard_name)
                      triggered: #f trigger_reason: reason
                      before_generation: st-bef after_generation: st-bef
                      before_mean_speedup_milli: (.@ status mean_speedup_milli)
                      before_mean_accept_pct: (.@ status mean_accept_pct)
                      champion_speedup_milli: (.@ status mean_speedup_milli)
                      champion_accept_pct: (.@ status mean_accept_pct)
                      champion_parity_pct: (.@ status min_parity_pct)
                      champion_drift_ppm: (.@ status max_drift_ppm)
                      champion_policy_name: (%proto-name cur-p)
                      manifest_path: (or mpath (lineage-registry-manifest-path reg))
                      peak_phys_mb: fb-phys peak_mtl_mb: 0 nan_inf: 0)))
      (let* ((ev-rep  (evolve-fn))
             (c-par   (.@ ev-rep champion_parity_pct))
             (c-drift (.@ ev-rep champion_drift_ppm))
             (c-nan   (.@ ev-rep nan_inf))
             (c-phys  (.@ ev-rep peak_phys_mb))
             (inv-ok? (and (>= c-par (.@ guard require_parity_pct))
                           (<= c-drift (.@ guard max_drift_ppm))
                           (= c-nan 0)
                           (<= c-phys (.@ guard max_phys_mb)))))
        (if (not inv-ok?)
          (let ((cur-p (lineage-registry-active-proto reg tid)))
            (validate OnlineAutoEvolveReport
                      (.o target_id: tid guard_name: (.@ guard guard_name)
                          triggered: #f trigger_reason: "champion-invariant-rejected"
                          before_generation: st-bef after_generation: st-bef
                          before_mean_speedup_milli: (.@ status mean_speedup_milli)
                          before_mean_accept_pct: (.@ status mean_accept_pct)
                          champion_speedup_milli: (.@ ev-rep champion_speedup_milli)
                          champion_accept_pct: (.@ ev-rep champion_accept_pct)
                          champion_parity_pct: c-par
                          champion_drift_ppm: c-drift
                          champion_policy_name: (%proto-name cur-p)
                          manifest_path: (or mpath (lineage-registry-manifest-path reg))
                          peak_phys_mb: c-phys peak_mtl_mb: (.@ ev-rep peak_mtl_mb) nan_inf: c-nan)))
          (let ((entry (lineage-registry-record-promotion!
                         reg tid (.@ ev-rep champion_policy)
                         speedup-milli: (.@ ev-rep champion_speedup_milli)
                         accept-pct:    (.@ ev-rep champion_accept_pct)
                         parity-pct:    c-par
                         drift-ppm:     c-drift
                         origin:        "auto-evolve"
                         snapshot-path: (.@ ev-rep snapshot_path)
                         manifest-path: mpath)))
            (validate OnlineAutoEvolveReport
                      (.o target_id: tid guard_name: (.@ guard guard_name)
                          triggered: #t trigger_reason: reason
                          before_generation: st-bef after_generation: (.@ entry generation)
                          before_mean_speedup_milli: (.@ status mean_speedup_milli)
                          before_mean_accept_pct: (.@ status mean_accept_pct)
                          champion_speedup_milli: (.@ ev-rep champion_speedup_milli)
                          champion_accept_pct: (.@ ev-rep champion_accept_pct)
                          champion_parity_pct: c-par
                          champion_drift_ppm: c-drift
                          champion_policy_name: (.@ entry policy_name)
                          manifest_path: (lineage-registry-manifest-path reg)
                          peak_phys_mb: c-phys
                          peak_mtl_mb: (.@ ev-rep peak_mtl_mb)
                          nan_inf: c-nan))))))))
