;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; EMMU-KV Blueprint Residency Budget Admission & Explicit Tier-Migration
;;; Governance (`runtime/emmu-kv/blueprint-residency-admission.ss`).
;;;
;;; Consumes the model-agnostic per-tier byte ledger (`tier-bytes-alist`) and
;;; explicit migration schedule emitted by `CompiledModelPlan` without importing
;;; `kernel/` or `csrc/ffi`:
;;;   - Fail-closed admission against per-tier physical ceilings
;;;     (`hot-gpu`, `warm-uma`, `cold-bitplane`, `packstore`).
;;;   - Explicit migration effect whitelist validation (zero silent copies).
;;;   - Static `:std/interface` (`EmmuBlueprintAdmissionIface`) for zero-POO
;;;     runtime consumption.
;;;
;;; Strictly ZERO `kernel/` imports, ZERO `server/` imports, ZERO `csrc/ffi`,
;;; ZERO raw mutexes.

(import :std/interface
        (only-in :std/sync/atomic
                 make-atomic-fxbox atomic-fxbox-ref atomic-fxbox-fetch-add!
                 memory-order))

(export
  (struct-out emmu-tier-budget)
  (struct-out emmu-blueprint-admission-receipt)
  (interface-out EmmuBlueprintAdmissionIface)
  +emmu-allowed-migration-effects+
  make-default-emmu-tier-budget
  emmu-migration-effect-valid?
  admit-blueprint-residency-budget
  make-emmu-blueprint-admission-iface
  emmu-blueprint-admission-stats)

(def +emmu-allowed-migration-effects+
  '(no-migration-needed
    emmu/stream-bitplane-unpack
    emmu/zero-copy-uma-map
    emmu/async-mmap-page-in
    emmu/explicit-staged-transfer))

(def *emmu-bp-admitted-cnt* (make-atomic-fxbox 0))
(def *emmu-bp-rejected-cnt* (make-atomic-fxbox 0))
(def *emmu-bp-migrations-scheduled* (make-atomic-fxbox 0))

(defstruct emmu-tier-budget
  ((hot-gpu-cap-bytes       : :fixnum)
   (warm-uma-cap-bytes      : :fixnum)
   (cold-bitplane-cap-bytes : :fixnum)
   (packstore-cap-bytes     : :fixnum))
  id: tao3k/kontinuum/runtime/emmu-kv#emmu-tier-budget
  transparent: #t
  final: #t)

(defstruct emmu-blueprint-admission-receipt
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (hot-gpu-headroom        : :fixnum)
   (warm-uma-headroom       : :fixnum)
   (cold-bitplane-headroom  : :fixnum)
   (packstore-headroom      : :fixnum)
   (total-requested-bytes   : :fixnum)
   (explicit-migrations     : :fixnum))
  id: tao3k/kontinuum/runtime/emmu-kv#emmu-blueprint-admission-receipt
  transparent: #t
  final: #t)

(interface EmmuBlueprintAdmissionIface
  (admit-plan tier-bytes-alist migration-effects)
  (stats))

(def (make-default-emmu-tier-budget
       (hot-gpu-mib       : :fixnum := 4096)
       (warm-uma-mib      : :fixnum := 8192)
       (cold-bitplane-mib : :fixnum := 16384)
       (packstore-mib     : :fixnum := 32768))
  => emmu-tier-budget
  (let ((mib 1048576))
    (make-emmu-tier-budget
      (fx* hot-gpu-mib mib)
      (fx* warm-uma-mib mib)
      (fx* cold-bitplane-mib mib)
      (fx* packstore-mib mib))))

(def (emmu-migration-effect-valid? (eff : :symbol)) => :boolean
  (if (memq eff +emmu-allowed-migration-effects+) #t #f))

(def (%alist-fixnum (al : :list) (key : :symbol)) => :fixnum
  (let ((p (assq key al)))
    (if (and p (fixnum? (cdr p))) (:- (cdr p) :fixnum) 0)))

(def (admit-blueprint-residency-budget (budget : emmu-tier-budget)
                                       (tier-bytes-alist : :list)
                                       (migration-effects : :list := '()))
  => emmu-blueprint-admission-receipt
  (using (b budget :- emmu-tier-budget)
    (let* ((hot-req   (%alist-fixnum tier-bytes-alist 'hot-gpu))
           (warm-req  (%alist-fixnum tier-bytes-alist 'warm-uma))
           (cold-req  (%alist-fixnum tier-bytes-alist 'cold-bitplane))
           (pack-req  (%alist-fixnum tier-bytes-alist 'packstore))
           (tot-req   (%alist-fixnum tier-bytes-alist 'total))
           (sum-req   (fx+ hot-req (fx+ warm-req (fx+ cold-req pack-req))))
           (hot-hr    (fx- b.hot-gpu-cap-bytes hot-req))
           (warm-hr   (fx- b.warm-uma-cap-bytes warm-req))
           (cold-hr   (fx- b.cold-bitplane-cap-bytes cold-req))
           (pack-hr   (fx- b.packstore-cap-bytes pack-req))
           (migs-ok?  (let lp ((es migration-effects)) => :boolean
                        (cond
                          ((null? es) #t)
                          ((and (symbol? (car es)) (emmu-migration-effect-valid? (car es)))
                           (lp (cdr es)))
                          (else #f))))
           (reason
             (cond
               ((or (fx< hot-req 0) (fx< warm-req 0) (fx< cold-req 0) (fx< pack-req 0))
                'negative-tier-bytes)
               ((not (fx= sum-req tot-req))
                'tier-partition-mismatch)
               ((not migs-ok?)
                'unknown-migration-effect)
               ((fx< hot-hr 0)
                'hot-gpu-budget-exceeded)
               ((fx< warm-hr 0)
                'warm-uma-budget-exceeded)
               ((fx< cold-hr 0)
                'cold-bitplane-budget-exceeded)
               ((fx< pack-hr 0)
                'packstore-budget-exceeded)
               (else 'admitted)))
           (ok? (eq? reason 'admitted))
           (mig-n (length migration-effects)))
      (if ok?
        (begin
          (atomic-fxbox-fetch-add! *emmu-bp-admitted-cnt* 1 (memory-order relaxed))
          (when (fx> mig-n 0)
            (atomic-fxbox-fetch-add! *emmu-bp-migrations-scheduled* mig-n (memory-order relaxed))))
        (atomic-fxbox-fetch-add! *emmu-bp-rejected-cnt* 1 (memory-order relaxed)))
      (make-emmu-blueprint-admission-receipt
        ok? reason hot-hr warm-hr cold-hr pack-hr tot-req mig-n))))

(def (emmu-blueprint-admission-stats) => :list
  `((admitted            . ,(atomic-fxbox-ref *emmu-bp-admitted-cnt* (memory-order acquire)))
    (rejected            . ,(atomic-fxbox-ref *emmu-bp-rejected-cnt* (memory-order acquire)))
    (migrations-scheduled . ,(atomic-fxbox-ref *emmu-bp-migrations-scheduled* (memory-order acquire)))))

(defstruct %emmu-blueprint-admission-adapter
  ((budget : emmu-tier-budget))
  final: #t)

(defmethod {admit-plan %emmu-blueprint-admission-adapter}
  (lambda (self tier-bytes-alist migration-effects)
    (admit-blueprint-residency-budget
      (%emmu-blueprint-admission-adapter-budget self)
      tier-bytes-alist
      migration-effects)))

(defmethod {stats %emmu-blueprint-admission-adapter}
  (lambda (_self)
    (emmu-blueprint-admission-stats)))

(def (make-emmu-blueprint-admission-iface (budget : emmu-tier-budget))
  (EmmuBlueprintAdmissionIface (make-%emmu-blueprint-admission-adapter budget)))
