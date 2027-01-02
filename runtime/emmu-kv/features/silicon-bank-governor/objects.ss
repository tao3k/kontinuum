;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuous 1-Lipschitz Silicon-Bank Governor & Lock-Free Atomic Counters (`REQ-DELC-71`).
;;; Replaces hardcoded 2048 MiB floor and 64-slot cap with smooth hardware-adaptive
;;; formulas proven in `UnifiedSiliconBankAndNamingHygieneSafety.lean`:
;;;   - `silicon-bank-floor-mib(H) = min(4096, H / 8)` (1-Lipschitz per MiB, zero edge deadlock)
;;;   - `silicon-bank-max-slots(H) = clamp(2 + H / 1024, 2, 256)` (1-Lipschitz per GiB)

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o object?))

(export SiliconBankGovernorPolicy.
        +silicon-bank-max-slots-ceiling+
        +silicon-bank-floor-cap-mib+
        silicon-bank-floor-mib
        silicon-bank-max-slots
        (struct-out silicon-bank-atomic-metrics)
        create-silicon-bank-atomic-metrics
        sbm-inc-reject-tenant!
        sbm-inc-reject-capacity!
        sbm-inc-hits!
        sbm-inc-misses!
        sbm-inc-opened!
        sbm-inc-closed!
        sbm-inc-evictions!
        sbm-inc-pressure-evictions!
        sbm-inc-open-errors!
        sbm-snapshot
        SiliconBankGovernorExports
        EnableSiliconBankGovernor)

(declare (block) (standard-bindings) (extended-bindings))

(def +silicon-bank-max-slots-ceiling+ 256)
(def +silicon-bank-floor-cap-mib+     4096)

(.def (SiliconBankGovernorPolicy. self)
  feature-name:           'silicon-bank-governor
  continuous-1-lipschitz?: #t
  max-slots-ceiling:       +silicon-bank-max-slots-ceiling+
  floor-cap-mib:           +silicon-bank-floor-cap-mib+
  stateless-atomic-counters?: #t)

;; Continuous 1-Lipschitz memory floor: `min(4096, H / 8)`.
;; Scales smoothly from edge (512 MiB -> 64 MiB) through 16 GiB (2048 MiB) to 32+ GiB (4096 MiB).
(def (silicon-bank-floor-mib (host-mib : :fixnum)) => :fixnum
  (let ((h (fxmax 0 host-mib)))
    (fxmin +silicon-bank-floor-cap-mib+ (fxquotient h 8))))

;; Continuous 1-Lipschitz slot ceiling: `clamp(2 + H / 1024, 2, 256)`.
(def (silicon-bank-max-slots (host-mib : :fixnum)) => :fixnum
  (let ((h (fxmax 0 host-mib)))
    (fxmin +silicon-bank-max-slots-ceiling+
           (fxmax 2 (fx+ 2 (fxquotient h 1024))))))

;; Lock-free atomic counter bundle: stateless rejections and telemetry reads NEVER take `bk.mu`.
(defstruct silicon-bank-atomic-metrics
  ((opened-b             : :t)
   (closed-b             : :t)
   (hits-b               : :t)
   (misses-b             : :t)
   (evictions-b          : :t)
   (pressure-evictions-b : :t)
   (reject-tenant-b      : :t)
   (reject-capacity-b    : :t)
   (open-errors-b        : :t))
  final: #t)

(def (create-silicon-bank-atomic-metrics) => silicon-bank-atomic-metrics
  (make-silicon-bank-atomic-metrics
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (sbm-inc-reject-tenant! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-reject-tenant-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-reject-capacity! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-reject-capacity-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-hits! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-hits-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-misses! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-misses-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-opened! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-opened-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-closed! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-closed-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-evictions! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-evictions-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-pressure-evictions! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-pressure-evictions-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-inc-open-errors! (m : silicon-bank-atomic-metrics)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (silicon-bank-atomic-metrics-open-errors-b m) 1 (memory-order relaxed)) :fixnum) 1))

(def (sbm-snapshot (m : silicon-bank-atomic-metrics)) => :list
  `((opened             . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-opened-b m) (memory-order acquire)))
    (closed             . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-closed-b m) (memory-order acquire)))
    (hits               . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-hits-b m) (memory-order acquire)))
    (misses             . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-misses-b m) (memory-order acquire)))
    (evictions          . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-evictions-b m) (memory-order acquire)))
    (pressure-evictions . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-pressure-evictions-b m) (memory-order acquire)))
    (reject-tenant      . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-reject-tenant-b m) (memory-order acquire)))
    (reject-capacity    . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-reject-capacity-b m) (memory-order acquire)))
    (open-errors        . ,(atomic-fxbox-ref (silicon-bank-atomic-metrics-open-errors-b m) (memory-order acquire)))))

(def SiliconBankGovernorExports
  (.o (feature := 'emmu-silicon-bank-governor)
      (implementation := 'continuous-1-lipschitz-silicon-bank-governor-and-atomic-counters)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/silicon-bank-governor/interface)
      (policy := SiliconBankGovernorPolicy.)
      (floor-mib := silicon-bank-floor-mib)
      (max-slots := silicon-bank-max-slots)
      (create-metrics := create-silicon-bank-atomic-metrics)
      (snapshot-metrics := sbm-snapshot)))

(def (EnableSiliconBankGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (silicon-bank-governor := SiliconBankGovernorExports)))
