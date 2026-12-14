;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Open Physical Lane Actuator Protocol
;;; (`runtime/residency/lane-actuators.ss`, ADR-0074 ).
;;;
;;; Pure domain module (ZERO `server/` imports):
;;;   - Defines open `:clan/poo/object` `LaneActuatorProto.` so ANY C11 physical
;;;     overclock lane (`amx-pretrans`, `spec-tree`, `cow-prefix`, `lookahead-ring`,
;;;     `kv-paged`, `federated-slab`, `ssm-ring`, ...) directly drives its target
;;;     physical subsystem with zero hardcoded subsystem dispatch!
;;;   - Built-in `make-kv-dram-lane-actuator` couples an extended C11 lane (default
;;;     `'kv-paged`) directly to the live C11 KV Arena DRAM pool (`c-kont-arena-set-dram-pool-config`
;;;     + `c-kont-arena-trim-dram-pool`) with zero-div safety and non-truncation of
;;;     live pinned DRAM blocks (`FederatedEvolutionShadowSafety.lean` Theorem 6).

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/sync/atomic
        :std/time/time
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/composable-residency-mesh
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export LaneActuatorProto.
        compute-safe-kv-dram-cap-blocks
        compute-safe-radix-entry-cap
        compute-safe-spec-window-cap
        compute-safe-lookahead-prefetch-cap
        compute-safe-amx-prefill-chunk-cap
        compute-safe-emmu-vm-budget-bytes
        compute-lane-dispatch-bytes
        dispatch-named-lane-actuators!
        make-kv-dram-lane-actuator
        make-cow-prefix-radix-actuator
        make-spec-tree-budget-actuator
        make-lookahead-prefetch-actuator
        make-amx-prefill-chunk-actuator
        make-emmu-expert-vm-budget-actuator)

(.def (LaneActuatorProto. self [])
  lane-id: 'unnamed-lane
  ;; Signature: `(lane-bytes host-pressure-level) -> result`
  .actuate!: (lambda (_lane-bytes _host-pressure) (void))
  .snapshot: (lambda () (hash ("lane_id" (symbol->string (:- (.@ self lane-id) :symbol))))))

;; Pure zero-div-safe, non-truncating DRAM KV block cap calculation
;; (`FederatedEvolutionShadowSafety.lean` Theorem 6):
;;   `live_dram_blocks <= result <= max_blocks` whenever `min_blocks <= max_blocks`
;;   and `live_dram_blocks <= max_blocks`.
(def (compute-safe-kv-dram-cap-blocks (lane-bytes : :integer)
                                      (bytes-per-block : :integer)
                                      (min-blocks : :integer)
                                      (max-blocks : :integer)
                                      (live-dram-blocks : :integer))
  => :integer
  (let* ((lo-cap  (if (> min-blocks 0) min-blocks 0))
         (hi-cap  (if (>= max-blocks lo-cap) max-blocks lo-cap))
         (raw-blk (if (or (<= lane-bytes 0) (<= bytes-per-block 0))
                    0
                    (quotient lane-bytes bytes-per-block)))
         (clamped (let ((up (if (> raw-blk lo-cap) raw-blk lo-cap)))
                    (if (< up hi-cap) up hi-cap))))
    (if (> live-dram-blocks clamped)
      live-dram-blocks
      clamped)))

;; Pure N-lane physical byte share calculation (`FederatedEvolutionShadowSafety.lean` Thm 7):
;;   - Returns `0` immediately on critical host pressure (`host-pressure >= 2`) or non-positive inputs.
;;   - Clamps `weight-pct <= 100` so per-lane share never exceeds `safe-headroom-bytes`.
(def (compute-lane-dispatch-bytes (safe-headroom-bytes : :integer)
                                  (weight-pct : :integer)
                                  (host-pressure : :fixnum))
  => :integer
  (if (or (fx>= host-pressure 2) (<= safe-headroom-bytes 0) (<= weight-pct 0))
    0
    (let ((w (if (> weight-pct 100) 100 weight-pct)))
      (quotient (* safe-headroom-bytes w) 100))))

;; Fail-closed budget-conserving dispatcher over ANY open list of `LaneActuatorProto.`:
;; tracks residual `remaining` headroom so total dispatched bytes across ALL N actuators
;; strictly obeys `sum(dispatched_bytes) <= max(0, safe-headroom-bytes)` even with
;; arbitrary user-registered actuators or duplicate lane bindings.
(def (dispatch-named-lane-actuators! (actuators : :list)
                                     (lane-weights : :list)
                                     (safe-headroom-bytes : :integer)
                                     (host-pressure : :fixnum))
  (let ((res-map   (make-hash-table))
        (remaining (if (or (fx>= host-pressure 2) (<= safe-headroom-bytes 0))
                     0
                     safe-headroom-bytes)))
    (for-each
      (lambda (act)
        (let* ((lid  (:- (.@ act lane-id) :symbol))
               (p    (and (list? lane-weights) (assq lid lane-weights)))
               (pct  (if (and p (integer? (cdr p))) (:- (cdr p) :integer) 0))
               (want (compute-lane-dispatch-bytes safe-headroom-bytes pct host-pressure))
               (give (if (< want remaining) want remaining))
               (out  (.call act .actuate! give host-pressure)))
          (set! remaining (- remaining give))
          (hash-put! res-map (symbol->string lid) out)))
      actuators)
    res-map))

;; Physical C11 KV DRAM Pool Lane Actuator:
;; Expands `c-kont-arena-set-dram-pool-config` when C11 `lane-id` headroom grows,
;; and shrinks + trims idle DRAM blocks via `c-kont-arena-trim-dram-pool` when C11
;; reverse-priority shedding reclaims the lane or host pressure rises.
(def (make-kv-dram-lane-actuator arena
                                 (bytes-per-block : :integer)
                                 (min-blocks : :integer := 4)
                                 (max-blocks : :integer := 4096)
                                 (target-lane-id : :symbol := 'kv-paged))
  (let ((last-cap-b  (make-atomic-fxbox (if (fixnum? min-blocks) min-blocks 4)))
        (updates-b   (make-atomic-fxbox 0))
        (trims-b     (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((live-b  (:- (emmu-arena-dram-live-blocks arena) :integer))
                         (eff-b   (if (fx>= host-pressure 2) 0 lane-bytes))
                         (new-cap (compute-safe-kv-dram-cap-blocks
                                    eff-b bytes-per-block min-blocks max-blocks live-b))
                         (prev    (atomic-fxbox-ref last-cap-b (memory-order acquire))))
                    ;; Pass `(max-free-blocks prewarm)` in exact pure-Scheme order (NOT legacy `(1 cap)`).
                    (emmu-arena-dram-set-pool-config! arena (:- new-cap :fixnum) 0)
                    (atomic-fxbox-set! last-cap-b (:- new-cap :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (or (< new-cap prev) (fx>= host-pressure 1))
                      (emmu-arena-dram-trim-pool! arena)
                      (atomic-fxbox-fetch-add! trims-b 1 (memory-order relaxed)))
                    new-cap))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"           (symbol->string target-lane-id))
                        ("dram_cap_blocks"   (atomic-fxbox-ref last-cap-b (memory-order acquire)))
                        ("dram_live_blocks"  (emmu-arena-dram-live-blocks arena))
                        ("actuate_count"     (atomic-fxbox-ref updates-b (memory-order acquire)))
                        ("trim_count"        (atomic-fxbox-ref trims-b (memory-order acquire))))))
          LaneActuatorProto.)))

;; Pure zero-div bounded COW Prefix Radix entry cap (`FederatedEvolutionShadowSafety.lean` Thm 8):
;;   `min_entries <= cap <= max_entries`, collapsing immediately to `min_entries` under `host-pressure >= 2`.
(def (compute-safe-radix-entry-cap (lane-bytes : :integer)
                                   (bytes-per-entry : :integer)
                                   (min-entries : :integer)
                                   (max-entries : :integer)
                                   (host-pressure : :fixnum))
  => :integer
  (let* ((lo  (if (> min-entries 0) min-entries 0))
         (hi  (if (>= max-entries lo) max-entries lo))
         (raw (if (or (fx>= host-pressure 2) (<= lane-bytes 0) (<= bytes-per-entry 0))
                0
                (quotient lane-bytes bytes-per-entry)))
         (up  (if (> raw lo) raw lo)))
    (if (< up hi) up hi)))

;; Physical C11 COW Prefix Radix LRU Cache Actuator (default lane `'cow-prefix`):
;; Proactively evicts excess LRU prefix entries via `radix-evict-lru!` when
;; C11 lane headroom contracts or host memory pressure rises.
(def (make-cow-prefix-radix-actuator radix
                                     (bytes-per-entry : :integer)
                                     (min-entries : :integer := 0)
                                     (max-entries : :integer := 256)
                                     (target-lane-id : :symbol := 'cow-prefix)
                                     (now-ms-fn #f))
  (let ((last-cap-b  (make-atomic-fxbox (if (fixnum? max-entries) max-entries 256)))
        (updates-b   (make-atomic-fxbox 0))
        (evicted-b   (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((cap   (compute-safe-radix-entry-cap
                                  lane-bytes bytes-per-entry min-entries max-entries host-pressure))
                         (live  (:- (radix-live-entries radix) :integer))
                         (now-m (if (procedure? now-ms-fn)
                                  (:- (now-ms-fn) :integer)
                                  (inexact->exact (floor (* (host-clock-now-s) 1000.0))))))
                    (atomic-fxbox-set! last-cap-b (:- cap :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (> live cap)
                      (let* ((need (:- (- live cap) :fixnum))
                             (ev   (:- (radix-evict-lru! radix now-m need) :fixnum)))
                        (when (fx> ev 0)
                          (atomic-fxbox-fetch-add! evicted-b ev (memory-order relaxed)))))
                    cap))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"        (symbol->string target-lane-id))
                        ("target_entries" (atomic-fxbox-ref last-cap-b (memory-order acquire)))
                        ("live_entries"   (radix-live-entries radix))
                        ("evicted_total"  (atomic-fxbox-ref evicted-b (memory-order acquire)))
                        ("actuate_count"  (atomic-fxbox-ref updates-b (memory-order acquire))))))
          LaneActuatorProto.)))

;; Pure zero-div bounded Speculative Tree Window depth (`FederatedEvolutionShadowSafety.lean` Thm 9):
;;   `max(1, min_win) <= win <= max_win`, collapsing immediately to `max(1, min_win)` under `host-pressure >= 2`.
(def (compute-safe-spec-window-cap (lane-bytes : :integer)
                                   (bytes-per-token : :integer)
                                   (min-window : :integer)
                                   (max-window : :integer)
                                   (host-pressure : :fixnum))
  => :integer
  (let* ((lo  (if (> min-window 1) min-window 1))
         (hi  (if (>= max-window lo) max-window lo))
         (raw (if (or (fx>= host-pressure 2) (<= lane-bytes 0) (<= bytes-per-token 0))
                0
                (quotient lane-bytes bytes-per-token)))
         (up  (if (> raw lo) raw lo)))
    (if (< up hi) up hi)))

;; Physical Speculative Decoding Tree Window Actuator (default lane `'spec-tree`):
;; Expands speculative draft window depth when `'spec-tree` lane headroom grows,
;; and collapses immediately to `min-window` under critical host pressure (`>= 2`)
;; via the injected `on-window-update!` callback (preserving `RUNTIME_IMPORTS_SERVER=0`).
(def (make-spec-tree-budget-actuator (bytes-per-token : :integer)
                                     (on-window-update! #f)
                                     (min-window : :integer := 1)
                                     (max-window : :integer := 15)
                                     (target-lane-id : :symbol := 'spec-tree))
  (let ((last-win-b (make-atomic-fxbox (if (fixnum? min-window) (fxmax 1 min-window) 1)))
        (updates-b  (make-atomic-fxbox 0))
        (collapses-b (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((win  (compute-safe-spec-window-cap
                                 lane-bytes bytes-per-token min-window max-window host-pressure))
                         (prev (atomic-fxbox-ref last-win-b (memory-order acquire))))
                    (atomic-fxbox-set! last-win-b (:- win :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (or (fx>= host-pressure 2) (< win prev))
                      (atomic-fxbox-fetch-add! collapses-b 1 (memory-order relaxed)))
                    (when (procedure? on-window-update!)
                      (on-window-update! (:- win :fixnum)))
                    win))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"         (symbol->string target-lane-id))
                        ("spec_window_cap" (atomic-fxbox-ref last-win-b (memory-order acquire)))
                        ("collapse_count"  (atomic-fxbox-ref collapses-b (memory-order acquire)))
                        ("actuate_count"   (atomic-fxbox-ref updates-b (memory-order acquire))))))
          LaneActuatorProto.)))

;; Pure zero-div bounded Lookahead Prefetch Slice Cap (`FederatedEvolutionShadowSafety.lean` Thm 18):
;;   `max(1, min_slabs) <= cap <= max_slabs`, collapsing immediately to `max(1, min_slabs)` under `host-pressure >= 2`.
(def (compute-safe-lookahead-prefetch-cap (lane-bytes : :integer)
                                          (bytes-per-slab : :integer)
                                          (min-slabs : :integer)
                                          (max-slabs : :integer)
                                          (host-pressure : :fixnum))
  => :integer
  (let* ((lo  (if (> min-slabs 1) min-slabs 1))
         (hi  (if (>= max-slabs lo) max-slabs lo))
         (raw (if (or (fx>= host-pressure 2) (<= lane-bytes 0) (<= bytes-per-slab 0))
                0
                (quotient lane-bytes bytes-per-slab)))
         (up  (if (> raw lo) raw lo)))
    (if (< up hi) up hi)))

;; Physical Lookahead Async Prefetch Slice Budget Actuator (default lane `'lookahead-ring`):
;; Scales background HBM<->DRAM slice-copy slabs per wave dynamically from `'lookahead-ring`
;; headroom and collapses immediately to `min-slabs` under `host-pressure >= 2` via the
;; injected `on-slabs-update!` callback (preserving `RUNTIME_IMPORTS_SERVER=0`).
(def (make-lookahead-prefetch-actuator (bytes-per-slab : :integer)
                                       (on-slabs-update! #f)
                                       (min-slabs : :integer := 8)
                                       (max-slabs : :integer := 256)
                                       (target-lane-id : :symbol := 'lookahead-ring))
  (let ((last-slabs-b (make-atomic-fxbox (if (fixnum? min-slabs) (fxmax 1 min-slabs) 8)))
        (updates-b    (make-atomic-fxbox 0))
        (collapses-b  (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((cap  (compute-safe-lookahead-prefetch-cap
                                 lane-bytes bytes-per-slab min-slabs max-slabs host-pressure))
                         (prev (atomic-fxbox-ref last-slabs-b (memory-order acquire))))
                    (atomic-fxbox-set! last-slabs-b (:- cap :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (or (fx>= host-pressure 2) (< cap prev))
                      (atomic-fxbox-fetch-add! collapses-b 1 (memory-order relaxed)))
                    (when (procedure? on-slabs-update!)
                      (on-slabs-update! (:- cap :fixnum)))
                    cap))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"             (symbol->string target-lane-id))
                        ("prefetch_slabs_cap"  (atomic-fxbox-ref last-slabs-b (memory-order acquire)))
                        ("collapse_count"      (atomic-fxbox-ref collapses-b (memory-order acquire)))
                        ("actuate_count"       (atomic-fxbox-ref updates-b (memory-order acquire))))))
          LaneActuatorProto.)))

;; Pure zero-div bounded AMX Prefill Chunk Ceiling (`FederatedConsensusAndAdaptiveCadence.lean` Thm 6):
;;   `max(32, min_chunk) <= cap <= max_chunk`, collapsing immediately to `max(32, min_chunk)` under `host-pressure >= 2`.
(def (compute-safe-amx-prefill-chunk-cap (lane-bytes : :integer)
                                         (bytes-per-token : :integer)
                                         (min-chunk : :integer)
                                         (max-chunk : :integer)
                                         (host-pressure : :fixnum))
  => :integer
  (let* ((lo  (if (> min-chunk 32) min-chunk 32))
         (hi  (if (>= max-chunk lo) max-chunk lo))
         (raw (if (or (fx>= host-pressure 2) (<= lane-bytes 0) (<= bytes-per-token 0))
                0
                (quotient lane-bytes bytes-per-token)))
         (up  (if (> raw lo) raw lo)))
    (if (< up hi) up hi)))

;; Physical Compute/AMX Prefill Chunk Ceiling Actuator (default lane `'amx-pretrans`):
;; Completes 5/5 production lane actuation by scaling the live adaptive prefill chunk
;; ceiling dynamically from `'amx-pretrans` headroom and collapsing immediately to
;; `min-chunk` under critical host pressure (`>= 2`) via `on-chunk-update!` (`RUNTIME_IMPORTS_SERVER=0`).
(def (make-amx-prefill-chunk-actuator (bytes-per-token : :integer)
                                      (on-chunk-update! #f)
                                      (min-chunk : :integer := 32)
                                      (max-chunk : :integer := 256)
                                      (target-lane-id : :symbol := 'amx-pretrans))
  (let ((last-chk-b  (make-atomic-fxbox (if (fixnum? min-chunk) (fxmax 32 min-chunk) 32)))
        (updates-b   (make-atomic-fxbox 0))
        (collapses-b (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((cap  (compute-safe-amx-prefill-chunk-cap
                                 lane-bytes bytes-per-token min-chunk max-chunk host-pressure))
                         (prev (atomic-fxbox-ref last-chk-b (memory-order acquire))))
                    (atomic-fxbox-set! last-chk-b (:- cap :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (or (fx>= host-pressure 2) (< cap prev))
                      (atomic-fxbox-fetch-add! collapses-b 1 (memory-order relaxed)))
                    (when (procedure? on-chunk-update!)
                      (on-chunk-update! (:- cap :fixnum)))
                    cap))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"           (symbol->string target-lane-id))
                        ("prefill_chunk_cap" (atomic-fxbox-ref last-chk-b (memory-order acquire)))
                        ("collapse_count"    (atomic-fxbox-ref collapses-b (memory-order acquire)))
                        ("actuate_count"     (atomic-fxbox-ref updates-b (memory-order acquire))))))
          LaneActuatorProto.)))

;; Pure non-truncating EMMU Expert-VM residency budget calculation (,
;; `ContextualMarkovFederatedBounds.lean` Theorem 12):
;;   - Zero hardcoded GiB floors; bounds come exclusively from caller-emergent physical budgets.
;;   - Never truncates `pinned-backbone-bytes` (`result >= max(min-budget, pinned-backbone)`).
;;   - Under critical host pressure (`>= 2`), immediately collapses to `max(min-budget, pinned-backbone)`.
(def (compute-safe-emmu-vm-budget-bytes (lane-bytes : :integer)
                                        (pinned-backbone-bytes : :integer)
                                        (min-budget-bytes : :integer)
                                        (max-budget-bytes : :integer)
                                        (host-pressure : :fixnum))
  => :integer
  (let* ((lo      (if (> min-budget-bytes 0) min-budget-bytes 0))
         (hi      (if (>= max-budget-bytes lo) max-budget-bytes lo))
         (pin     (if (> pinned-backbone-bytes 0) pinned-backbone-bytes 0))
         (floor   (if (> pin lo) pin lo))
         (safe-hi (if (>= hi floor) hi floor))
         (raw     (if (or (fx>= host-pressure 2) (<= lane-bytes 0))
                    floor
                    lane-bytes))
         (up      (if (> raw floor) raw floor)))
    (if (< up safe-hi) up safe-hi)))

;; Physical EMMU Expert-VM Residency Budget Actuator (6th open `LaneActuatorProto.`,
;; default lane `'emmu-vm`, ):
;;   - Dynamically scales the live EMMU Expert-VM slab residency budget from `'emmu-vm`
;;     overclock headroom without ever truncating pinned backbone weights.
;;   - Under critical host pressure (`>= 2`), collapses immediately to `max(min-budget, pinned)`
;;     and reports exact byte budgets via `on-budget-update!` (`RUNTIME_IMPORTS_SERVER=0`).
(def (make-emmu-expert-vm-budget-actuator (pinned-backbone-fn #f)
                                          (on-budget-update! #f)
                                          (min-budget-bytes : :integer := 0)
                                          (max-budget-bytes : :integer := 0)
                                          (target-lane-id : :symbol := 'emmu-vm)
                                          (base-stratum-min-bps : :integer := 2000)
                                          (on-stratum-threshold-update! #f))
  (let* ((init-lo    (if (> min-budget-bytes 0) min-budget-bytes 0))
         (init-bps   (max 0 (min 10000 base-stratum-min-bps)))
         (last-bgt-b (make-atomic-box init-lo))
         (last-pin-b (make-atomic-box 0))
         (last-bps-b (make-atomic-fxbox (:- init-bps :fixnum)))
         (updates-b  (make-atomic-fxbox 0))
         (yields-b   (make-atomic-fxbox 0)))
    (.mix (.o lane-id: target-lane-id
              .actuate!:
                (lambda ((lane-bytes : :integer) (host-pressure : :fixnum))
                  (let* ((pinned (let ((v (if (procedure? pinned-backbone-fn)
                                            (pinned-backbone-fn)
                                            0)))
                                   (if (and (integer? v) (> v 0)) v 0)))
                         (budget (compute-safe-emmu-vm-budget-bytes
                                   lane-bytes pinned min-budget-bytes max-budget-bytes host-pressure))
                         (hr-100 (cond
                                  ((<= max-budget-bytes 0) 100)
                                  ((>= budget max-budget-bytes) 100)
                                  ((<= budget 0) 0)
                                  (else (quotient (* budget 100) max-budget-bytes))))
                         (abps   (compute-pressure-adaptive-stratum-bps
                                   init-bps host-pressure hr-100)))
                    (atomic-box-set! last-pin-b pinned (memory-order release))
                    (atomic-box-set! last-bgt-b budget (memory-order release))
                    (atomic-fxbox-set! last-bps-b (:- abps :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (fx>= host-pressure 2)
                      (atomic-fxbox-fetch-add! yields-b 1 (memory-order relaxed)))
                    (when (procedure? on-budget-update!)
                      (on-budget-update! budget host-pressure))
                    (when (procedure? on-stratum-threshold-update!)
                      (on-stratum-threshold-update! abps host-pressure))
                    budget))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"                  (symbol->string target-lane-id))
                        ("target_budget_bytes"      (atomic-box-ref last-bgt-b (memory-order acquire)))
                        ("pinned_backbone_bytes"    (atomic-box-ref last-pin-b (memory-order acquire)))
                        ("adaptive_stratum_min_bps" (atomic-fxbox-ref last-bps-b (memory-order acquire)))
                        ("crit_yields_total"        (atomic-fxbox-ref yields-b (memory-order acquire)))
                        ("actuate_count"            (atomic-fxbox-ref updates-b (memory-order acquire))))))
          LaneActuatorProto.)))
