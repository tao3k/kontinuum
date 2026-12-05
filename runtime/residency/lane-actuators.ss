;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Open Physical Lane Actuator Protocol
;;; (`runtime/residency/lane-actuators.ss`, ADR-0074 Phase 29).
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

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-arena)

(export LaneActuatorProto.
        compute-safe-kv-dram-cap-blocks
        compute-lane-dispatch-bytes
        dispatch-named-lane-actuators!
        make-kv-dram-lane-actuator)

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
                  (let* ((live-b  (:- (c-kont-arena-dram-live-blocks arena) :integer))
                         (eff-b   (if (fx>= host-pressure 2) 0 lane-bytes))
                         (new-cap (compute-safe-kv-dram-cap-blocks
                                    eff-b bytes-per-block min-blocks max-blocks live-b))
                         (prev    (atomic-fxbox-ref last-cap-b (memory-order acquire))))
                    (c-kont-arena-set-dram-pool-config arena 1 (:- new-cap :fixnum))
                    (atomic-fxbox-set! last-cap-b (:- new-cap :fixnum) (memory-order release))
                    (atomic-fxbox-fetch-add! updates-b 1 (memory-order relaxed))
                    (when (or (< new-cap prev) (fx>= host-pressure 1))
                      (c-kont-arena-trim-dram-pool arena)
                      (atomic-fxbox-fetch-add! trims-b 1 (memory-order relaxed)))
                    new-cap))
              .snapshot:
                (lambda ()
                  (hash ("lane_id"           (symbol->string target-lane-id))
                        ("dram_cap_blocks"   (atomic-fxbox-ref last-cap-b (memory-order acquire)))
                        ("dram_live_blocks"  (c-kont-arena-dram-live-blocks arena))
                        ("actuate_count"     (atomic-fxbox-ref updates-b (memory-order acquire)))
                        ("trim_count"        (atomic-fxbox-ref trims-b (memory-order acquire))))))
          LaneActuatorProto.)))
