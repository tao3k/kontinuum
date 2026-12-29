;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lightweight Epistemic Mesh Bridge connecting `(epistemic-plane +bucket-zero-gossip)`
;;; (`48.04`) directly to `byzantine-epistemic-mesh` (`std/algorithms/byzantine-epistemic-mesh`)
;;; and 128B `still`-slab `Std.Telemetry` sinks (`server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane`).
;;;
;;; Strictly inside `server/actor-protocol/features/epistemic-control/` (zero gossip wire codec in `std/`),
;;; zero circular imports, zero heavyweight decoding/residency coupling:
;;;   - Snapshots a live `byzantine-epistemic-mesh`'s immortal `##still-copy`
;;;     `u32vector` CRDT bitset (`<= 512` words = `<= 2048 B`) + 44-bit revocation
;;;     epoch directly into a Bucket-0 4 KiB `KWAV` fixed frame (`<= 4032 B`).
;;;   - Admits incoming Bucket-0 frames through the Law-3 Fail-Closed ingress
;;;     firewall (`risk_lcb_mnats <= 105`, FNV-1a-64, revocation-epoch fence,
;;;     100% `peer-votes` ignored) BEFORE touching Plane A bitset words.
;;;   - Syncs monotonic bitwise-OR CRDT state into `bucket-zero-gossip-state`
;;;     AND optionally mirrors the live joined bits into a target `byzantine-epistemic-mesh`
;;;     while recording into any 8-slot `still`-slab `byzantine-gossip-plane` telemetry sink.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+)
        "./objects.ss")

(export
  bucket-zero-sync-mesh-revocation-epoch!
  bucket-zero-pack-mesh-bitset-frame!
  bucket-zero-admit-mesh-bitset-frame!
  bucket-zero-mesh-bridge-snapshot)

;; Telemetry sink slot indices matching `byzantine-gossip-plane.ss`:
;;   1=admit-rejected, 4=peer-votes-ignored, 6=crdt-sync-joins
(def +b0-sink-slot-rejected+      1)
(def +b0-sink-slot-votes-ignored+ 4)
(def +b0-sink-slot-crdt-joins+    6)

;; Advance `bucket-zero-gossip-state` revocation fence monotonically from `mesh`.
(def (bucket-zero-sync-mesh-revocation-epoch!
       (st : bucket-zero-gossip-state)
       (mesh : byzantine-epistemic-mesh)
       (min-epoch : :fixnum := 0)) => :fixnum
  (let ((eff (fxmax min-epoch (byzantine-mesh-revocation-epoch mesh))))
    (bucket-zero-advance-revocation-epoch! st eff)))

;; Pack a live `byzantine-epistemic-mesh`'s immortal `still` CRDT bitset + epoch
;; into a Bucket-0 4 KiB `KWAV` frame (`out-u8[base..base+4095]`).
(def (bucket-zero-pack-mesh-bitset-frame!
       (out-u8 : :u8vector) (base : :fixnum)
       (mesh : byzantine-epistemic-mesh)
       (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (min-epoch : :fixnum := 0)
       (peer-votes-field : :fixnum := 0)
       (merkle-spine-lo : :integer := 0)
       (merkle-dirty-lo : :integer := 0)) => :fixnum
  (let* ((bs (:- (byzantine-epistemic-mesh-bitset-u32 mesh) :u32vector))
         (wc (fxmin +b0-gossip-max-words+ (byzantine-epistemic-mesh-word-count mesh)))
         (ep (fxmax min-epoch (byzantine-mesh-revocation-epoch mesh))))
    (bucket-zero-pack-crdt-frame!
      out-u8 base bs wc ep peer-slot ucan-slot epoch-seq risk-mnats
      peer-votes-field merkle-spine-lo merkle-dirty-lo)))

;; Admit an incoming Bucket-0 4 KiB `KWAV` frame into `st` (and optionally join
;; verified bits into `target-mesh` + record metrics into 128B `still` `sink-opt`).
;; Guarantees 0 bytes mutated in `st` OR `target-mesh` on any rejection.
(def (bucket-zero-admit-mesh-bitset-frame!
       (st : bucket-zero-gossip-state)
       (frame-u8 : :u8vector) (base : :fixnum)
       (target-mesh-opt : :t := #f)
       (sink-opt : :t := #f)
       (min-epoch : :fixnum := 0)
       (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)) => :symbol
  (let* ((_sync (if (byzantine-epistemic-mesh? target-mesh-opt)
                  (bucket-zero-sync-mesh-revocation-epoch!
                    st (:- target-mesh-opt byzantine-epistemic-mesh) min-epoch)
                  (if (fx> min-epoch 0)
                    (bucket-zero-advance-revocation-epoch! st min-epoch)
                    0)))
         (v-before (atomic-fxbox-ref (bucket-zero-gossip-state-votes-ignored-af st)
                                     (memory-order acquire)))
         (rc (bucket-zero-admit-crdt-frame! st frame-u8 base risk-cap-mnats))
         (v-after (atomic-fxbox-ref (bucket-zero-gossip-state-votes-ignored-af st)
                                    (memory-order acquire))))
    (when (and (still-telemetry-sink? sink-opt) (fx> v-after v-before))
      (telemetry-sink-record-slot!
        (:- sink-opt still-telemetry-sink) +b0-sink-slot-votes-ignored+ (fx- v-after v-before)))
    (if (eq? rc 'admitted)
      (begin
        ;; Mirror admitted CRDT bits monotonically into `target-mesh` bitset if supplied.
        (when (byzantine-epistemic-mesh? target-mesh-opt)
          (let* ((m   (:- target-mesh-opt byzantine-epistemic-mesh))
                 (dbs (:- (byzantine-epistemic-mesh-bitset-u32 m) :u32vector))
                 (sbs (bucket-zero-gossip-state-bitset-u32 st))
                 (wc  (fxmin (bucket-zero-gossip-state-word-count st)
                             (byzantine-epistemic-mesh-word-count m))))
            (let lp ((i 0))
              (when (fx< i wc)
                (u32vector-set! dbs i (bitwise-ior (u32vector-ref dbs i) (u32vector-ref sbs i)))
                (lp (fx+ i 1))))))
        (when (still-telemetry-sink? sink-opt)
          (telemetry-sink-record-slot!
            (:- sink-opt still-telemetry-sink) +b0-sink-slot-crdt-joins+ 1)))
      (when (still-telemetry-sink? sink-opt)
        (telemetry-sink-record-slot!
          (:- sink-opt still-telemetry-sink) +b0-sink-slot-rejected+ 1)))
    rc))

(def (bucket-zero-mesh-bridge-snapshot
       (st : bucket-zero-gossip-state)
       (mesh-opt : :t := #f)) => :list
  (append (bucket-zero-gossip-stats st)
          (if (byzantine-epistemic-mesh? mesh-opt)
            (let ((m (:- mesh-opt byzantine-epistemic-mesh)))
              `((mesh-revocation-epoch . ,(byzantine-mesh-revocation-epoch m))
                (mesh-bitset-popcount  . ,(byzantine-mesh-popcount-fast m))))
            '())))
