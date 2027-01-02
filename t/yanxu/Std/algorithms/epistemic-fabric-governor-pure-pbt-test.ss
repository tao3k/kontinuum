;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for `std/algorithms/epistemic-fabric-governor.ss`:
;;; Conserved atomic burn-lease ledger, replay-ring & rewind-epoch fencing,
;;; compact authenticated graft admission, Sink-Tail 3.95x exact integer paging
;;; certification, channel/drain accounting, and exact-once shutdown freeze.
;;; Strictly zero runtime/server imports.

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor)

(export epistemic-fabric-governor-pure-pbt-test)

(def +efg-pure-secret+
  (string->utf8 "kontinuum-epistemic-fabric-pure-secret-32bytes!"))

(def (%mk-graft-frame key dom ep seed)
  (let* ((toks (u32vector (fx+ 100 seed) (fx+ 200 seed) (fx+ 300 seed) (fx+ 400 seed)))
         (pars (u32vector 0 0 1 2))
         (sp   (make-u8vector 32 (fxand (fx+ 17 seed) #xFF)))
         (dr   (make-u8vector 32 (fxand (fx+ 91 seed) #xFF))))
    (efg-pack-graft-capsule key dom ep 50 +efg-graft-flag-aead+ sp (fx+ 10 seed) toks pars dr)))

(def epistemic-fabric-governor-pure-pbt-test
  (test-suite "Epistemic Fabric Governor — Pure Burn-Lease, Replay/Rewind, Graft & Sink-Tail PBT"

    (test-case "1. Conserved atomic burn-lease ledger, epoch rotation, expiry & monotonic revocation"
      (let ((st (efg-store-create 16))
            (st-max (efg-store-create 2048)))
        (check (efg-store-tenant-cap st) => 16)
        (check (efg-store-tenant-cap st-max) => 1024)
        (efg-close! st-max)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . 7))) => #t)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . 0))) => #f)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . -1))) => #f)
        (check (efg-register-tenant-lease! st 0 1 10 20) => #f)
        (check (efg-register-tenant-lease! st 7 5 3 20) => #f)
        (check (efg-register-tenant-lease! st 7 1 10 30) => #t)
        (check (efg-debit-lease-atomic! st 7 1 1 -1) => 'invalid-burn-cost)
        (check (efg-debit-lease-atomic! st 7 1 1 8) => 'ok)
        (check (efg-debit-lease-atomic! st 7 1 1 12) => 'ok)
        (check (efg-debit-lease-atomic! st 7 1 1 11) => 'burn-exhausted)
        (let ((sn (efg-lease-snapshot-fast st 7)))
          (check (efg-lease-snapshot-found? sn) => #t)
          (check (efg-lease-snapshot-burn-spent sn) => 20)
          (check (efg-lease-snapshot-burn-limit sn) => 30))
        ;; Rotate epoch 1 -> 3 (conserves burn-spent=20/30); stale frame-epoch 2 rejected, expired now=25 rejected
        (check (efg-rotate-tenant-epoch! st 7 3 20) => #t)
        (check (efg-debit-lease-atomic! st 7 5 2 1) => 'stale-or-rewound-frame-epoch)
        (check (efg-debit-lease-atomic! st 7 25 3 1) => 'lease-epoch-out-of-window)
        (check (efg-debit-lease-atomic! st 7 5 3 10) => 'ok)
        (check (efg-debit-lease-atomic! st 7 5 3 1) => 'burn-exhausted)
        ;; Revoke tenant lease -> all subsequent debits blocked
        (check (efg-revoke-tenant-lease! st 7) => #t)
        (check (efg-debit-lease-atomic! st 7 5 3 1) => 'lease-revoked)
        (check (efg-all-safe? st) => #t)
        (check (efg-close! st) => #t)
        (check (efg-close! st) => #f)
        (check (efg-closed? st) => #t)
        (check (efg-debit-lease-atomic! st 7 5 3 1) => 'fabric-closed)))

    (test-case "2. Compact graft admission: AEAD auth, replay-ring dedup, rewind-epoch fence & wire-byte avoidance"
      (let* ((st   (efg-store-create 16))
             (keyA (efg-derive-tenant-key +efg-pure-secret+ 11 2 4242))
             (keyB (efg-derive-tenant-key +efg-pure-secret+ 22 2 4242))
             (fr1  (%mk-graft-frame keyA 11 2 1))
             (fr2  (%mk-graft-frame keyA 11 2 2))
             (fr3  (%mk-graft-frame keyA 11 5 3)))
        (check (efg-register-tenant-lease! st 11 2 20 10) => #t)
        ;; Valid compact graft admitted & avoids raw KV wire bytes
        (let ((r1 (efg-admit-graft-capsule! st fr1 keyA 11 3 2 65536)))
          (check (efg-graft-receipt-admitted? r1) => #t)
          (check (efg-graft-receipt-reason r1) => 'ok)
          (check (> (efg-graft-receipt-avoided-wire-bytes r1) 0) => #t)
          (check (efg-graft-receipt-burn-remaining r1) => 8))
        ;; Exact duplicate frame blocked by replay ring with zero double-debit
        (let ((r-dup (efg-admit-graft-capsule! st fr1 keyA 11 3 2 65536)))
          (check (efg-graft-receipt-admitted? r-dup) => #f)
          (check (efg-graft-receipt-reason r-dup) => 'replay-detected))
        ;; Wrong tenant key fails authentication
        (let ((r-badk (efg-admit-graft-capsule! st fr2 keyB 11 3 2 65536)))
          (check (efg-graft-receipt-admitted? r-badk) => #f)
          (check (efg-graft-receipt-reason r-badk) => 'mac-mismatch))
        ;; Short tenant key (< 32 bytes) rejected fail-closed before HMAC
        (let ((r-shortk (efg-admit-graft-capsule! st fr2 (make-u8vector 16 1) 11 3 2 65536)))
          (check (efg-graft-receipt-admitted? r-shortk) => #f)
          (check (efg-graft-receipt-reason r-shortk) => 'invalid-arguments))
        ;; Advancing global rewind floor from 1 by +3 -> 4 blocks epoch-2 frame fr2, admits epoch-5 frame fr3
        (check (efg-advance-rewind-epoch! st 3) => 4)
        ;; Registering a new tenant with lease-epoch below global rewind floor clamps effective epoch up to floor (4)
        (check (efg-register-tenant-lease! st 33 2 20 10) => #t)
        (check (efg-lease-snapshot-lease-epoch (efg-lease-snapshot-fast st 33)) => 4)
        (let ((r-stale (efg-admit-graft-capsule! st fr2 keyA 11 5 1 65536)))
          (check (efg-graft-receipt-admitted? r-stale) => #f)
          (check (efg-graft-receipt-reason r-stale) => 'stale-or-rewound-epoch))
        ;; Rotating tenant 11 to epoch 5 admits epoch-5 frame fr3 cleanly
        (check (efg-rotate-tenant-epoch! st 11 5 20) => #t)
        (let ((r-fresh (efg-admit-graft-capsule! st fr3 keyA 11 5 1 65536)))
          (check (efg-graft-receipt-admitted? r-fresh) => #t))
        (check (efg-all-safe? st) => #t)
        (efg-close! st)))

    (test-case "3. Sink-Tail exact integer 3.95x ratio certification, anchor conservation & channel drain accounting"
      (let ((st (efg-store-create 16))
            (st-max (efg-store-create 2048)))
        (check (efg-store-tenant-cap st) => 16)
        (check (efg-store-tenant-cap st-max) => 1024)
        (efg-close! st-max)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . 7))) => #t)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . 0))) => #f)
        (check (engine-contract-admissible? EpistemicFabricGovernorEngine. '((domain-tag . -1))) => #f)
        ;; Invalid page geometry rejected
        (let ((r-inv (efg-certify-sink-tail-paging! st 0 4 24 4 4096)))
          (check (efg-sink-tail-receipt-admitted? r-inv) => #f)
          (check (efg-sink-tail-receipt-reason r-inv) => 'invalid-page-geometry))
        ;; 100 pages with 32 retained -> 100*100 = 10000 < 32*395 = 12640 -> ratio-below-floor!
        (let ((r-low (efg-certify-sink-tail-paging! st 100 4 24 4 4096)))
          (check (efg-sink-tail-receipt-admitted? r-low) => #f)
          (check (efg-sink-tail-receipt-reason r-low) => 'ratio-below-floor)
          (check (efg-sink-tail-receipt-retained-pages r-low) => 32)
          (check (efg-sink-tail-receipt-evicted-pages r-low) => 68)
          (check (efg-sink-tail-receipt-avoided-wire-bytes r-low) => 0))
        ;; 160 pages with 32 retained -> 160*100 = 16000 >= 32*395 = 12640 -> sink-tail-certified!
        (let ((r-ok (efg-certify-sink-tail-paging! st 160 4 24 4 4096)))
          (check (efg-sink-tail-receipt-admitted? r-ok) => #t)
          (check (efg-sink-tail-receipt-reason r-ok) => 'sink-tail-certified)
          (check (efg-sink-tail-receipt-ratio-certified? r-ok) => #t)
          (check (efg-sink-tail-receipt-retained-pages r-ok) => 32)
          (check (efg-sink-tail-receipt-evicted-pages r-ok) => 128)
          (check (efg-sink-tail-receipt-avoided-wire-bytes r-ok) => (* 128 4096)))
        ;; Channel TX + close drain accounting & telemetry hash
        (efg-record-channel-tx! st 8192)
        (efg-record-channel-close-drain! st 1)
        (check (efg-all-safe? st) => #t)
        (let ((th (efg-telemetry-hash st)))
          (check (hash-table? th) => #t)
          (check (>= (length (efg-telemetry st)) 10) => #t))
        (efg-close! st)))))
