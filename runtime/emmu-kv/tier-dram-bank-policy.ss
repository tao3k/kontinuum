;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sliced Offload/Restore Ownership Exclusion Predicates & Tracked CLOS-MOP
;;; Regime Specialization for `runtime/emmu-kv/tier-dram-bank.ss`
;;; (`runtime/emmu-kv/tier-dram-bank-policy.ss`).
;;;
;;; Extracted per Vyzo `26.02` modular style while preserving 100% export and
;;; `.o1` binary struct ABI stability in `tier-dram-bank.ss`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble)

(export
  emmu-dram-slice-state-active?
  emmu-dram-slice-ownership-exclusive?
  emmu-dram-slice-can-begin-offload?
  emmu-dram-slice-can-begin-restore?
  emmu-dram-slice-cursor-advance
  EmmuKvTierDramBankEngine.)

;; Authoritative sliced offload/restore ownership exclusion and bounded cursor progress.
(def (emmu-dram-slice-state-active? (st : :fixnum)) => :boolean
  (or (fx= st 1) (fx= st 4)))

(def (emmu-dram-slice-ownership-exclusive? (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (not (and (emmu-dram-slice-state-active? off-st)
            (emmu-dram-slice-state-active? pf-st))))

(def (emmu-dram-slice-can-begin-offload? (closed? : :boolean) (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (cond
    ((or closed? (delc-kv-transfer-closed?)) #f)
    ((emmu-dram-slice-state-active? pf-st) (delc-record-slice-overlap-block!) #f)
    (else (fx= off-st 0))))

(def (emmu-dram-slice-can-begin-restore? (closed? : :boolean) (off-st : :fixnum) (pf-st : :fixnum)) => :boolean
  (cond
    ((or closed? (delc-kv-transfer-closed?)) #f)
    ((emmu-dram-slice-state-active? off-st) (delc-record-slice-overlap-block!) #f)
    (else (fx= pf-st 0))))

(def (emmu-dram-slice-cursor-advance (cursor : :fixnum) (count : :fixnum) (total : :fixnum)) => :fixnum
  (let ((t (fxmax 0 total))
        (c (fxmax 0 cursor))
        (d (fxmax 0 count)))
    (fxmin t (fx+ (fxmin c t) d))))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (EmmuKvTierDramBankEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-tier-dram-bank
  implementation-name: 'pure-scheme-emmu-kv-tier-dram-bank-cow-sliced
  zero-ffi?: #t
  zero-ulp-exact?: #t
  default-max-free-blocks: 256)

(def (%dram-bank-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EmmuKvTierDramBankEngine.)) ctx)
  (qualifier contract-and)
  (let ((bpb     (%dram-bank-ctx-get ctx 'bytes-per-block 4096))
        (maxfree (%dram-bank-ctx-get ctx 'max-free-blocks 256))
        (open?   (%dram-bank-ctx-get ctx 'arena-open? #t))
        (pin?    (%dram-bank-ctx-get ctx 'pin-safe-slices? #t)))
    (and (fixnum? bpb) (fx> bpb 0)
         (fixnum? maxfree) (fx>= maxfree 0)
         (boolean? open?) open?
         (boolean? pin?) pin?)))

(defmethod/tracked (engine-capabilities (eng (prototype EmmuKvTierDramBankEngine.)))
  (qualifier policy-append)
  '(single-bank-serialized-init
    exact-once-atomic-offload-destroy
    refcount-pinned-sliced-restore
    o-const-pool-buffer-conservation
    zombie-free-cow-mirror-rotation
    origin-arena-reconverge-isolation
    canonical-sliced-status-contracts))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDramBankEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . cow-dedup-reconvergent-dram-bank)
    (sliced-transfer? . #t)
    (pin-safe-slices? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDramBankEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . reusable-slab-pool-dram-bank)
    (sliced-transfer? . #t)
    (pin-safe-slices? . #t)))
