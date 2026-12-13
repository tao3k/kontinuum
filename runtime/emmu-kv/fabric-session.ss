;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU-KV Fabric Session Coordinator
;;; (`runtime/emmu-kv/fabric-session.ss`).
;;;
;;; Unifies tear-free DELC session telemetry, ownership-verified exact-once
;;; still-arena close, monotonic high-water non-resurrecting profile-bundle
;;; swaps, serialized no-follow monotonic epoch-ledger persistence, wait-free
;;; exact-once memo/ring teardown with bounds-checked forced-token compaction,
;;; and owned-mutex condition-variable striped AEAD transport natively on
;;; Gerbil Actor and `:std/sync` under Yuanxu Feature `(emmu-kv +fabric-session)`.
;;; Enforces strict `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, strict
;;; typed slots, and zero raw unguarded mutexes across `runtime/emmu-kv/`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        "./delc-graph-session.ss"
        "./still-arena-ops.ss"
        :tao3k/kontinuum/runtime/substrate-bridge/profile-bundle
        "./container-lineage-ops.ss"
        "./spec-memo-index.ss"
        "./epoch-continuation-ring.ss"
        "./offheap-tcp-lane.ss"
        "./delc-zero-trust-ensemble.ss"
        "./epistemic-arena.ss"
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-storage
        "./tier-disk-store.ss"
        "./branch-steal-table.ss")

(export EmmuKvFabricSessionCoordinator.
        fabric-session-regime-owned-guards?
        fabric-session-telemetry-hash
        fabric-session-arena-open
        fabric-session-arena-close!
        fabric-session-bundle-install!
        fabric-session-bundle-rollback!
        fabric-session-bundle-generation
        fabric-session-epoch-read
        fabric-session-epoch-persist!
        fabric-session-memo-create
        fabric-session-memo-destroy!
        fabric-session-memo-closed?
        fabric-session-ring-create
        fabric-session-ring-destroy!
        fabric-session-ring-destroyed?)

;; Both serving regimes require owned-mutex guards and wait-free close fences.
(def (fabric-session-regime-owned-guards? (regime-sym : :symbol)) => :boolean
  (or (eq? regime-sym 'cold-novelty)
      (eq? regime-sym 'recurrent-barrier)))

;; Tear-free locked session telemetry hash projection.
(def (fabric-session-telemetry-hash (proj : delc-turn-projection))
  (delc-projection-telemetry-hash proj))

;; Ownership-tracked still-arena open & exact-once close.
(def (fabric-session-arena-open (path : :string) total-bytes (mode : :fixnum) (out-u64 : :u64vector))
  => :fixnum
  (still-arena-open path total-bytes mode out-u64))

(def (fabric-session-arena-close! addr total-bytes (path : :string) (do-unlink : :fixnum))
  => :void
  (still-arena-close addr total-bytes path do-unlink))

;; Strictly monotonic high-water profile-bundle install & non-resurrecting rollback.
(def (fabric-session-bundle-install! kdt-u32 (kdt-rule-count : :fixnum)
                                     (max-sram-bytes : :fixnum)
                                     pol-u32 (pol-word-count : :fixnum)
                                     (require-0ulp : :fixnum)
                                     (generation : :fixnum)
                                     wbt-digest plan-digest
                                     kdt-digest pol-digest bun-digest)
  (profile-bundle-install-atomic-u32!
    kdt-u32 kdt-rule-count max-sram-bytes pol-u32 pol-word-count
    require-0ulp generation wbt-digest plan-digest kdt-digest pol-digest bun-digest))

(def (fabric-session-bundle-rollback!)
  (profile-bundle-rollback!))

(def (fabric-session-bundle-generation)
  (profile-bundle-active-generation))

;; Serialized monotonic no-follow epoch-ledger read & persist.
(def (fabric-session-epoch-read (path : :string))
  (epoch-ledger-read path))

(def (fabric-session-epoch-persist! (path : :string) new-epoch)
  (epoch-ledger-persist! path new-epoch))

;; Wait-free exact-once close speculative memo index & epoch continuation ring.
(def (fabric-session-memo-create (cap-traces : :fixnum) (max-trace-len : :fixnum))
  (smt-create-native cap-traces max-trace-len))

(def (fabric-session-memo-destroy! idx) => :void
  (smt-destroy-native! idx))

(def (fabric-session-memo-closed? idx) => :boolean
  (smt-closed-native? idx))

(def (fabric-session-ring-create (capacity-pow2 : :fixnum))
  (epoch-ring-create capacity-pow2))

(def (fabric-session-ring-destroy! r) => :void
  (epoch-ring-destroy! r))

(def (fabric-session-ring-destroyed? r) => :boolean
  (epoch-ring-destroyed? r))

;;; =========================================================================
;;; Tracked CLOS-MOP Single-Authority EMMU-KV Fabric Session Coordinator
;;; =========================================================================

(.def (EmmuKvFabricSessionCoordinator. self [AlgorithmEngineBase.])
  feature-name:                  'emmu-kv-single-authority-fabric-session
  implementation-name:           'emmu-kv-native-sync-fabric-session
  zero-ulp-exact?:               #t
  regime-owned-guards?:          fabric-session-regime-owned-guards?
  telemetry-hash:                fabric-session-telemetry-hash
  arena-open:                    fabric-session-arena-open
  arena-close!:                  fabric-session-arena-close!
  arena-live-count:              still-arena-live-count
  bundle-install!:               fabric-session-bundle-install!
  bundle-rollback!:              fabric-session-bundle-rollback!
  bundle-generation:             fabric-session-bundle-generation
  bundle-acquire-ticket!:        profile-bundle-acquire-ticket!
  bundle-release-ticket!:        profile-bundle-release-ticket!
  bundle-reset!:                 profile-bundle-reset!
  epoch-read:                    fabric-session-epoch-read
  epoch-persist!:                fabric-session-epoch-persist!
  memo-create:                   fabric-session-memo-create
  memo-destroy!:                 fabric-session-memo-destroy!
  memo-closed?:                  fabric-session-memo-closed?
  memo-record!:                  smt-record-native!
  memo-compact-batch!:           smt-h21-compact-batch-native!
  ring-create:                   fabric-session-ring-create
  ring-destroy!:                 fabric-session-ring-destroy!
  ring-destroyed?:               fabric-session-ring-destroyed?
  ring-fence-epoch!:             epoch-ring-fence-epoch!
  open-tcp-server!:              open-tcp-data-server!
  close-tcp-server!:             close-tcp-data-server!
  connect-tcp-client!:           connect-tcp-data-client!
  close-tcp-client!:             close-tcp-data-client!
  lease-create:                  delc-lease-create
  epistemic-arena-create:        emmu-arena-create-native
  slab-arena-create:             emmu-arena-create
  disk-store-create:             emmu-disk-store-create
  branch-steal-create:           bs-table-create)

(defmethod/tracked (engine-contract-admissible?
                     (coord (prototype EmmuKvFabricSessionCoordinator.))
                     ctx)
  (qualifier contract-and)
  (let* ((memo-pair (and (list? ctx) (assq 'memo-index ctx)))
         (ring-pair (and (list? ctx) (assq 'epoch-ring ctx)))
         (memo      (and memo-pair (cdr memo-pair)))
         (ring      (and ring-pair (cdr ring-pair))))
    (and (or (not memo) (and (smt-native-index? memo) (not (smt-closed-native? memo))))
         (or (not ring) (and (epoch-ring? ring) (not (epoch-ring-destroyed? ring)))))))

(defmethod/tracked (engine-capabilities (coord (prototype EmmuKvFabricSessionCoordinator.)))
  (qualifier policy-append)
  '(zero-raw-mutex-emmu-kv-plane
    locked-tear-free-session-telemetry
    ownership-verified-exact-once-arena-unlink
    monotonic-high-water-non-resurrecting-profile-bundle
    serialized-no-follow-monotonic-epoch-ledger
    wait-free-exact-once-memo-and-ring-close
    bounds-checked-forced-token-compaction
    owned-mutex-condvar-striped-aead-transport))

(defmethod/tracked (engine-specialize
                     (coord (prototype EmmuKvFabricSessionCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'strict-owned-guard-fabric-session)
        (cons 'regime-key 'cold-novelty)
        (cons 'require-owned-mutex-guards? #t)
        (cons 'strict-monotonic-bundle-gen? #t)
        (cons 'non-resurrecting-bundle-rollback? #t)
        (cons 'ownership-verified-arena-unlink? #t)
        (cons 'serialized-no-follow-epoch-ledger? #t)))

(defmethod/tracked (engine-specialize
                     (coord (prototype EmmuKvFabricSessionCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-atomic-fabric-session)
        (cons 'regime-key 'recurrent-barrier)
        (cons 'require-owned-mutex-guards? #t)
        (cons 'strict-monotonic-bundle-gen? #t)
        (cons 'non-resurrecting-bundle-rollback? #t)
        (cons 'ownership-verified-arena-unlink? #t)
        (cons 'serialized-no-follow-epoch-ledger? #t)))
