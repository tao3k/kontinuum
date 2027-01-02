;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Blue Adversarial Closure Fixture for UnifiedSiliconBankAndNamingHygiene (`REQ-DELC-71`).

(import :tao3k/kontinuum/runtime/emmu-kv/features/silicon-bank-governor/objects
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank)

(def (assert! cond msg)
  (unless cond (error "ASSERTION FAILED" msg)))

;; 1. Red-Team Edge-Device Deadlock & Server-Ceiling Continuity Sweep (64 MiB .. 512 GiB)
(let lp ((h 64) (prev-f (silicon-bank-floor-mib 64)) (prev-s (silicon-bank-max-slots 64)))
  (when (fx<= h 524288)
    (let ((f (silicon-bank-floor-mib h))
          (s (silicon-bank-max-slots h)))
      (assert! (and (fx>= f 0) (fx<= f 4096) (fx< f h)) "floor strictly < host RAM (zero edge deadlock)")
      (assert! (fx>= f prev-f) "floor monotone non-decreasing")
      (assert! (and (fx>= s 2) (fx<= s 256)) "max-slots within [2, 256]")
      (assert! (fx>= s prev-s) "max-slots monotone non-decreasing")
      (lp (fx+ h 1024) f s))))

;; Check exact 1-Lipschitz step on 1 MiB and 1 GiB increments
(let lp ((h 0))
  (when (fx< h 40000)
    (let ((f0 (silicon-bank-floor-mib h))
          (f1 (silicon-bank-floor-mib (fx+ h 1))))
      (assert! (and (fx<= f0 f1) (fx<= (fx- f1 f0) 1)) "floor 1-Lipschitz per MiB"))
    (lp (fx+ h 37))))

(assert! (fx= (silicon-bank-floor-mib 512) 64) "512 MiB edge device -> 64 MiB floor (NOT 2048!)")
(assert! (fx= (silicon-bank-floor-mib 16384) 2048) "16 GiB -> 2048 MiB floor")
(assert! (fx= (silicon-bank-floor-mib 32768) 4096) "32 GiB -> 4096 MiB floor")
(assert! (fx> (silicon-bank-max-slots 131072) 64) "128 GiB server breaks old 64-slot static cap")

;; 2. Red-Team DualSiliconBank: lock-free stateless tenant rejections + slot conservation + drain fence
(let* ((next-h 100)
       (bk (make-dual-silicon-bank
             max-slots: 4
             open-pair-fn: (lambda _args
                             (set! next-h (fx+ next-h 2))
                             (values next-h (fx+ next-h 1)))
             close-pair-fn: (lambda (_r _h) (void)))))
  ;; Flood 500 invalid-tenant rejections (lock-free atomic counter path!)
  (let lp ((i 0))
    (when (fx< i 500)
      (let-values (((ok? code _msg)
                    (dual-silicon-bank-acquire! bk 0 8 4 256 512 512 1024 2 32000 1 2)))
        (assert! (and (not ok?) (fx= code 403)) "invalid tenant 0 rejected 403"))
      (lp (fx+ i 1))))
  ;; Acquire & release valid tenant leases
  (let-values (((ok1 c1 l1) (dual-silicon-bank-acquire! bk 1 8 4 256 512 512 1024 2 32000 1 2)))
    (assert! (and ok1 (fx= c1 200) (DualSiliconLease? l1)) "tenant 1 acquire succeeds")
    (assert! (dual-silicon-bank-release! bk l1) "tenant 1 release succeeds")
    ;; Same tenant hits idle slot
    (let-values (((ok2 c2 l2) (dual-silicon-bank-acquire! bk 1 8 4 256 512 512 1024 2 32000 1 2)))
      (assert! (and ok2 (fx= c2 200) (DualSiliconLease-cache-hit? l2)) "same-tenant idle hit")
      ;; Drain bank while l2 is active -> subsequent acquires fail closed 503
      (dual-silicon-bank-drain! bk)
      (let-values (((ok3 c3 _m3) (dual-silicon-bank-acquire! bk 2 8 4 256 512 512 1024 2 32000 1 2)))
        (assert! (and (not ok3) (fx= c3 503)) "post-drain acquire fail-closed 503"))
      (dual-silicon-bank-release! bk l2)
      (let ((tel (dual-silicon-bank-telemetry bk)))
        (assert! (cdr (assq 'conservation-ok? tel)) "slot conservation exact")
        (assert! (fx= (cdr (assq 'reject-tenant tel)) 500) "atomic reject-tenant == 500")
        (assert! (fx= (cdr (assq 'active-slots tel)) 0) "all slots drained to 0 active")
        (assert! (fx= (cdr (assq 'idle-slots tel)) 0) "all slots drained to 0 idle")))))

(displayln "UNIFIED_SILICON_BANK_AND_NAMING_HYGIENE_ADVERSARIAL_OK")
