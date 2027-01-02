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
  emmu-tier-budget-valid?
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

;; Load-time immutable O(1) eq? hash set for zero-scan migration whitelist checks.
(def +emmu-allowed-migration-effect-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (eff) (hash-put! ht eff #t)) +emmu-allowed-migration-effects+)
    ht))

(def +emmu-max-budget-mib+ 1048576)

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

(def (emmu-tier-budget-valid? budget) => :boolean
  (and (emmu-tier-budget? budget)
       (using (b budget :- emmu-tier-budget)
         (and (fx>= b.hot-gpu-cap-bytes 0)
              (fx>= b.warm-uma-cap-bytes 0)
              (fx>= b.cold-bitplane-cap-bytes 0)
              (fx>= b.packstore-cap-bytes 0)))))

(def (make-default-emmu-tier-budget
       (hot-gpu-mib       : :fixnum := 4096)
       (warm-uma-mib      : :fixnum := 8192)
       (cold-bitplane-mib : :fixnum := 16384)
       (packstore-mib     : :fixnum := 32768))
  => emmu-tier-budget
  (when (or (fx< hot-gpu-mib 0) (fx> hot-gpu-mib +emmu-max-budget-mib+)
            (fx< warm-uma-mib 0) (fx> warm-uma-mib +emmu-max-budget-mib+)
            (fx< cold-bitplane-mib 0) (fx> cold-bitplane-mib +emmu-max-budget-mib+)
            (fx< packstore-mib 0) (fx> packstore-mib +emmu-max-budget-mib+))
    (error "make-default-emmu-tier-budget: MiB budget out of valid range"
           hot-gpu-mib warm-uma-mib cold-bitplane-mib packstore-mib))
  (let ((mib 1048576))
    (make-emmu-tier-budget
      (fx* hot-gpu-mib mib)
      (fx* warm-uma-mib mib)
      (fx* cold-bitplane-mib mib)
      (fx* packstore-mib mib))))

(def (emmu-migration-effect-valid? eff) => :boolean
  (and (symbol? eff)
       (if (hash-get +emmu-allowed-migration-effect-set+ eff) #t #f)))

;; Single-pass zero-allocation tier-bytes scanner: extracts all 5 tier fields in
;; one traversal and fails closed on malformed pairs or non-fixnum values.
(def (%scan-tier-bytes-alist al)
  (let lp ((xs al) (hot 0) (warm 0) (cold 0) (pack 0) (tot 0) (ok? #t))
    (cond
      ((null? xs) (values ok? hot warm cold pack tot))
      ((not (pair? xs)) (values #f hot warm cold pack tot))
      (else
       (let ((entry (car xs)))
         (if (and (pair? entry) (symbol? (car entry)) (fixnum? (cdr entry)))
           (let ((k (car entry))
                 (v (:- (cdr entry) :fixnum)))
             (cond
               ((eq? k 'hot-gpu)       (lp (cdr xs) v warm cold pack tot ok?))
               ((eq? k 'warm-uma)      (lp (cdr xs) hot v cold pack tot ok?))
               ((eq? k 'cold-bitplane) (lp (cdr xs) hot warm v pack tot ok?))
               ((eq? k 'packstore)     (lp (cdr xs) hot warm cold v tot ok?))
               ((eq? k 'total)         (lp (cdr xs) hot warm cold pack v ok?))
               (else                   (lp (cdr xs) hot warm cold pack tot #f))))
           (values #f hot warm cold pack tot)))))))

;; Single-pass fused migration-effect validator and counter (returns -1 on invalid).
(def (%count-valid-migration-effects effects) => :fixnum
  (fx+ 0
    (let lp ((es effects) (n 0))
      (cond
        ((null? es) n)
        ((not (pair? es)) -1)
        ((emmu-migration-effect-valid? (car es)) (lp (cdr es) (fx+ n 1)))
        (else -1)))))

(def (admit-blueprint-residency-budget (budget : emmu-tier-budget)
                                       (tier-bytes-alist : :list)
                                       (migration-effects : :list := '()))
  => emmu-blueprint-admission-receipt
  (using (b budget :- emmu-tier-budget)
    (let-values (((alist-ok? hot-req warm-req cold-req pack-req tot-req)
                  (%scan-tier-bytes-alist tier-bytes-alist)))
      (let* ((budget-ok? (emmu-tier-budget-valid? budget))
             (sum-req    (fx+ hot-req (fx+ warm-req (fx+ cold-req pack-req))))
             (hot-hr     (fx- b.hot-gpu-cap-bytes hot-req))
             (warm-hr    (fx- b.warm-uma-cap-bytes warm-req))
             (cold-hr    (fx- b.cold-bitplane-cap-bytes cold-req))
             (pack-hr    (fx- b.packstore-cap-bytes pack-req))
             (mig-res    (%count-valid-migration-effects migration-effects))
             (migs-ok?   (fx>= mig-res 0))
             (mig-n      (if migs-ok? mig-res 0))
             (reason
               (cond
                 ((not budget-ok?)
                  'invalid-tier-budget)
                 ((not alist-ok?)
                  'malformed-tier-bytes)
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
             (ok? (eq? reason 'admitted)))
        (if ok?
          (begin
            (atomic-fxbox-fetch-add! *emmu-bp-admitted-cnt* 1 (memory-order relaxed))
            (when (fx> mig-n 0)
              (atomic-fxbox-fetch-add! *emmu-bp-migrations-scheduled* mig-n (memory-order relaxed))))
          (atomic-fxbox-fetch-add! *emmu-bp-rejected-cnt* 1 (memory-order relaxed)))
        (make-emmu-blueprint-admission-receipt
          ok? reason hot-hr warm-hr cold-hr pack-hr tot-req mig-n)))))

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
