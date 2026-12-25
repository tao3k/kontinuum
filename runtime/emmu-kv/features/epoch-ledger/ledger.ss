;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Crash-Safe POSIX Atomic Monotonic Coordinator Epoch Ledger
;;; (`runtime/emmu-kv/features/epoch-ledger/ledger.ss`).
;;;
;;; Guarantees across coordinator OS-process `SIGKILL` and restart:
;;;   1. Strict monotonicity: booting against an existing ledger with persisted
;;;      epoch `E` immediately advances & atomically fsync-persists `E + 1`
;;;      BEFORE admitting any worker or serving any RPC.
;;;   2. Fail-closed corruption detection: torn or tampered ledger files raise
;;;      an error instead of silently resetting `cluster-epoch` back to `1`.
;;;   3. Zero polling sleeps: all persistence uses synchronous POSIX
;;;      `write + fsync + atomic rename + parent-dir fsync`.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        "./types.ss")

(export (import: "./types.ss")
        (struct-out coordinator-epoch-ledger)
        epoch-ledger-open-and-advance!
        epoch-ledger-commit!
        epoch-ledger-current
        make-epoch-ledger-iface)

(defstruct coordinator-epoch-ledger
  ((path        : :string)
   (boot-epoch  : :fixnum)
   (last-saved  : AtomicFxBox)
   (writes-b    : AtomicFxBox))
  final: #t)

;; Open an existing or fresh coordinator epoch ledger and atomically advance it
;; by +1 (`0 -> 1` on fresh boot, `E -> E + 1` on restart after crash/SIGKILL).
;; Fails closed if the on-disk ledger header/complement integrity check fails.
(def (epoch-ledger-open-and-advance! (path : :string))
  => coordinator-epoch-ledger
  (let ((prev (epoch-ledger-read path)))
    (when (fx< prev 0)
      (error "Coordinator epoch ledger corrupt or unreadable (fail-closed)" path prev))
    (let* ((boot-ep (fx+ prev 1))
           (rc (epoch-ledger-persist! path boot-ep)))
      (unless (fx= rc boot-ep)
        (error "Failed to atomically persist coordinator boot epoch" path boot-ep rc))
      (make-coordinator-epoch-ledger
        path
        boot-ep
        (make-atomic-fxbox boot-ep)
        (make-atomic-fxbox 1)))))

;; Atomically persist a strictly higher monotonic cluster-epoch to disk.
(def (epoch-ledger-commit! (ledger : coordinator-epoch-ledger) (new-epoch : :fixnum))
  => :fixnum
  (using (el ledger :- coordinator-epoch-ledger)
    (let ((rc (epoch-ledger-persist! el.path new-epoch)))
      (unless (fx= rc new-epoch)
        (error "Monotonic coordinator epoch persist rejected or failed" el.path new-epoch rc))
      (atomic-fxbox-set! el.last-saved new-epoch (memory-order release))
      (atomic-fxbox-fetch-add! el.writes-b 1 (memory-order relaxed))
      new-epoch)))

(def (epoch-ledger-current (ledger : coordinator-epoch-ledger))
  => :fixnum
  (atomic-fxbox-ref (coordinator-epoch-ledger-last-saved ledger) (memory-order acquire)))

(defstruct epoch-ledger-adapter () final: #t)

(defmethod {open-and-advance! epoch-ledger-adapter}
  (lambda (_self path) (epoch-ledger-open-and-advance! path)))

(defmethod {commit! epoch-ledger-adapter}
  (lambda (_self ledger new-epoch) (epoch-ledger-commit! ledger new-epoch)))

(defmethod {current epoch-ledger-adapter}
  (lambda (_self ledger) (epoch-ledger-current ledger)))

(def (make-epoch-ledger-iface)
  (EpochLedgerIface (make-epoch-ledger-adapter)))
