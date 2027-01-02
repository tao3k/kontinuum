;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; L1 Declarative JSON-Prototype Contract for Workload-Agnostic Inference Wave
;;; Execution Governance (`profiles/inference/wave-execution-governor.ss`).
;;;
;;; Single source of truth for engine prewarm scratch bounds, sub-range tape-cache
;;; sizing, prefill phase classification, zero-load lazy module admission, and
;;; Sparse-MoE Maxwell's Demon speculative ROI bounds across all entrypoints
;;; (OpenAI chat, completions, agent tool loops, Hole-DAG, and direct SDK).
;;; Strictly `PROFILES_IMPORTS_HIGHER=0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy)

(export
  WaveExecutionGovernorContract
  WaveExecutionGovernorSpec.
  validate-wave-execution-governor-spec!)

(def WaveExecutionGovernorContract
  (ProtoRecord
    (list
      (list 'policy-id                        ProtoSymbol  'wave-execution-governor)
      (list 'prewarm-max-batch-prewired       ProtoInteger +weg-default-prewarm-max-batch-prewired+)
      (list 'prewarm-max-batch-monolithic     ProtoInteger +weg-default-prewarm-max-batch-monolithic+)
      (list 'tape-cache-min-entries           ProtoInteger +weg-default-tape-cache-min-entries+)
      (list 'tape-cache-entries-per-layer     ProtoInteger +weg-default-tape-cache-entries-per-layer+)
      (list 'stream-fork-probe-max-tokens     ProtoInteger +weg-default-stream-fork-probe-max-tokens+)
      (list 'prefill-corouted-max-batch       ProtoInteger +weg-default-prefill-corouted-max-batch+)
      (list 'moe-no-mtp-min-draft-len         ProtoInteger +weg-default-moe-no-mtp-min-draft-len+)
      (list 'moe-no-mtp-max-tau-milli         ProtoInteger +weg-default-moe-no-mtp-max-tau-milli+)
      (list 'envelope-clean-share-nominal-pct ProtoInteger +weg-default-envelope-clean-share-nominal-pct+)
      (list 'envelope-clean-share-warn-pct    ProtoInteger +weg-default-envelope-clean-share-warn-pct+)
      (list 'envelope-os-safety-floor-mib     ProtoInteger +weg-default-envelope-os-safety-floor-mib+)
      (list 'envelope-burst-normal            ProtoInteger +weg-default-envelope-burst-normal+)
      (list 'envelope-burst-warn              ProtoInteger +weg-default-envelope-burst-warn+)
      (list 'single-cb-mode-b-min-cap-pct     ProtoInteger +weg-default-single-cb-mode-b-min-cap-pct+)
      (list 'prefill-cold-union-max-slots     ProtoInteger +weg-default-prefill-cold-union-max-slots+)
      (list 'prefill-probation-reserve-slots  ProtoInteger +weg-default-prefill-probation-reserve-slots+)
      (list 'decode-hot-core-min-hyst         ProtoInteger +weg-default-decode-hot-core-min-hyst+)
      (list 'b1-max-promotes-per-wave         ProtoInteger +weg-default-b1-max-promotes-per-wave+)
      (list 'b1-promote-min-dwaves            ProtoInteger +weg-default-b1-promote-min-dwaves+)
      (list 'dense-arena-headroom-floor-mib   ProtoInteger +weg-default-dense-arena-headroom-floor-mib+)
      (list 'dense-arena-max-idle-swap-mib    ProtoInteger +weg-default-dense-arena-max-idle-swap-mib+)
      (list 'natural-fork-prewired-min-cap    ProtoInteger +weg-default-natural-fork-prewired-min-cap+)
      (list 'prewired-decode-min-cert-rank    ProtoInteger +weg-default-prewired-decode-min-cert-rank+)
      (list 'warm-hotcore-calib-tokens        ProtoInteger +weg-default-warm-hotcore-calib-tokens+))))

(def (validate-wave-execution-governor-spec! spec)
  (let ((pw-cap   (:- (.@ spec prewarm-max-batch-prewired) :fixnum))
        (mn-cap   (:- (.@ spec prewarm-max-batch-monolithic) :fixnum))
        (min-tc   (:- (.@ spec tape-cache-min-entries) :fixnum))
        (per-l    (:- (.@ spec tape-cache-entries-per-layer) :fixnum))
        (probe-m  (:- (.@ spec stream-fork-probe-max-tokens) :fixnum))
        (cor-max  (:- (.@ spec prefill-corouted-max-batch) :fixnum))
        (min-dl   (:- (.@ spec moe-no-mtp-min-draft-len) :fixnum))
        (max-tau  (:- (.@ spec moe-no-mtp-max-tau-milli) :fixnum))
        (nom-pct  (:- (.@ spec envelope-clean-share-nominal-pct) :fixnum))
        (wrn-pct  (:- (.@ spec envelope-clean-share-warn-pct) :fixnum))
        (os-flr   (:- (.@ spec envelope-os-safety-floor-mib) :fixnum))
        (bst-nom  (:- (.@ spec envelope-burst-normal) :fixnum))
        (bst-wrn  (:- (.@ spec envelope-burst-warn) :fixnum))
        (scb-pct  (:- (.@ spec single-cb-mode-b-min-cap-pct) :fixnum))
        (pf-u-max (:- (.@ spec prefill-cold-union-max-slots) :fixnum))
        (pf-rsv   (:- (.@ spec prefill-probation-reserve-slots) :fixnum))
        (hc-hyst  (:- (.@ spec decode-hot-core-min-hyst) :fixnum))
        (b1-pmax  (:- (.@ spec b1-max-promotes-per-wave) :fixnum))
        (b1-dmin  (:- (.@ spec b1-promote-min-dwaves) :fixnum))
        (da-flr   (:- (.@ spec dense-arena-headroom-floor-mib) :fixnum))
        (da-swp   (:- (.@ spec dense-arena-max-idle-swap-mib) :fixnum))
        (nf-cap   (:- (.@ spec natural-fork-prewired-min-cap) :fixnum))
        (pw-crk   (:- (.@ spec prewired-decode-min-cert-rank) :fixnum))
        (wh-cal   (:- (.@ spec warm-hotcore-calib-tokens) :fixnum)))
    (unless (and (wave-gov-spec-bounds-valid?
                   pw-cap mn-cap min-tc per-l probe-m cor-max min-dl max-tau)
                 (wave-gov-envelope-spec-bounds-valid?
                   nom-pct wrn-pct os-flr scb-pct pf-u-max hc-hyst)
                 (wave-gov-serving-accel-spec-bounds-valid?
                   da-flr da-swp nf-cap pw-crk)
                 (fx>= pf-rsv 1) (fx<= pf-rsv 8)
                 (fx>= b1-pmax 0) (fx<= b1-pmax 4)
                 (fx>= b1-dmin 2) (fx<= b1-dmin 8)
                 (fx>= bst-nom 4) (fx<= bst-nom 8)
                 (fx>= bst-wrn 2) (fx<= bst-wrn bst-nom)
                 (fx>= wh-cal 16) (fx<= wh-cal 64))
      (error "WaveExecutionGovernorContract violation"
             pw-cap mn-cap min-tc per-l probe-m cor-max min-dl max-tau
             nom-pct wrn-pct os-flr bst-nom bst-wrn scb-pct pf-u-max pf-rsv hc-hyst b1-pmax b1-dmin
             da-flr da-swp nf-cap pw-crk))
    spec))

(def WaveExecutionGovernorSpec.
  (let ((spec (json-proto WaveExecutionGovernorContract "./specs/wave-execution-governor-default.json")))
    (force-object spec)
    (validate-wave-execution-governor-spec! spec)))
