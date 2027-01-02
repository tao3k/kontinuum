;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0179: Native Scheme Atomic Profile Bundle Validator, Ticket-Pinned
;;; Double-Buffer Registry & O(1) Rollback.
;;; Replaces `csrc/core/profile_bundle.c` (333L) & `kont_profile_bundle.h` (114L)
;;; (-9 FFI in `csrc/ffi-looped.ss`). Pushes ONLY the underlying hardware kernel
;;; dispatch table (`kdt-install-u32!`) across FFI when committing
;;; or rolling back.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate call-with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +u64-mask+ +u32-mask+ fnv64-mix-u32)
        (only-in :tao3k/kontinuum/std/contracts/profile-bundle-kdt-capability
                 make-profile-bundle-kdt-installer-capability
                 register-profile-bundle-kdt-installer-capability!
                 unregister-profile-bundle-kdt-installer-capability!
                 invoke-profile-bundle-kdt-install-cap!)
        (only-in :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
                 make-profile-bundle-port-capability
                 register-profile-bundle-port-capability!))

(export register-profile-bundle-kdt-installer!
        profile-bundle-install-atomic-u32!
        profile-bundle-rollback!
        profile-bundle-acquire-ticket!
        profile-bundle-release-ticket!
        profile-bundle-active-digest
        profile-bundle-active-policy-digest
        profile-bundle-active-generation
        profile-bundle-rollback-count
        profile-bundle-ticket-count
        profile-bundle-reset!)

(def +pb-magic+                #x4B50424E) ; "KPBN"
(def +pb-version+              1)
(def +rp-magic+                #x4B52504C) ; "KRPL"
(def +rp-version+              1)
(def +rp-wire-words+           14)
(def +rp-flag-require-poo+     4)          ; (1 << 2)
(def +rp-flag-require-0ulp+    8)          ; (1 << 3)
(def +kdt-max-rules+           64)
(def +kdt-words-per-rule+      8)

(def +u32-max+ +u32-mask+)

;; Tier-1 POO CLOS-MOP docking facade for `ProfileBundleKdtInstallerCap.`
;; (registered by `runtime/inference-engine/plan-policy.ss` on load).
(def (register-profile-bundle-kdt-installer! fn)
  (if (procedure? fn)
    (register-profile-bundle-kdt-installer-capability!
      (make-profile-bundle-kdt-installer-capability 'plan-policy-kdt-installer fn))
    (unregister-profile-bundle-kdt-installer-capability!))
  (void))

(def (%pb-standalone-kdt-fallback words rule-count max-sram _req0 _gen _expected-digest)
  (if (and (u32vector? words) (> rule-count 0) (<= rule-count +kdt-max-rules+)
           (> max-sram 0) (>= (u32vector-length words) (* rule-count +kdt-words-per-rule+)))
    1 0))

(def (%pb-invoke-kdt-install! words rule-count max-sram req0 gen expected-digest)
  (invoke-profile-bundle-kdt-install-cap!
    words rule-count max-sram req0 gen expected-digest
    %pb-standalone-kdt-fallback))

(def (%pb-u64-exact? x) => :boolean
  (if (and (integer? x) (exact? x) (>= x 0) (<= x +u64-mask+)) #t #f))

(def (%pb-u32-exact? x) => :boolean
  (if (and (integer? x) (exact? x) (>= x 0) (<= x +u32-mask+)) #t #f))

(def (%fnv64-mix-u32 h v) (fnv64-mix-u32 h v))

(def (%fnv64-mix-u64 h v)
  (let* ((lo (bitwise-and v +u32-mask+))
         (hi (bitwise-and (arithmetic-shift v -32) +u32-mask+)))
    (fnv64-mix-u32 (fnv64-mix-u32 h lo) hi)))

(def (%runtime-policy-digest-fnv64 pol-u32)
  (let* ((h (%fnv64-mix-u32 (%fnv64-mix-u32 +fnv64-offset+ +rp-magic+) +rp-version+)))
    (let loop ((i 0) (acc h))
      (if (fx>= i +rp-wire-words+)
        (if (= acc 0) 1 acc)
        (loop (fx+ i 1) (%fnv64-mix-u32 acc (u32vector-ref pol-u32 i)))))))

(def (%runtime-policy-valid? pol-u32 expected-digest req-0ulp?)
  (let ((spec-win   (u32vector-ref pol-u32 4))
        (prefill-ch (u32vector-ref pol-u32 5))
        (soft-pct   (u32vector-ref pol-u32 7))
        (hard-pct   (u32vector-ref pol-u32 8))
        (crit-pct   (u32vector-ref pol-u32 9))
        (flags      (u32vector-ref pol-u32 11))
        (workers    (u32vector-ref pol-u32 12)))
    (and (fx<= spec-win 16)
         (fx>= prefill-ch 32) (fx<= prefill-ch 16384)
         (fx>= soft-pct 50) (fx< soft-pct hard-pct)
         (fx< hard-pct crit-pct) (fx<= crit-pct 100)
         (fx>= workers 1) (fx<= workers 64)
         (not (= (bitwise-and flags +rp-flag-require-poo+) 0))
         (or (not req-0ulp?) (not (= (bitwise-and flags +rp-flag-require-0ulp+) 0)))
         (not (= expected-digest 0))
         (= expected-digest (%runtime-policy-digest-fnv64 pol-u32)))))

(def (%bundle-digest-fnv64 wbt-d plan-d kdt-d pol-d req-0ulp?)
  (let* ((h (%fnv64-mix-u32 (%fnv64-mix-u32 +fnv64-offset+ +pb-magic+) +pb-version+))
         (h (%fnv64-mix-u64 h wbt-d))
         (h (%fnv64-mix-u64 h plan-d))
         (h (%fnv64-mix-u64 h kdt-d))
         (h (%fnv64-mix-u64 h pol-d))
         (h (%fnv64-mix-u32 h (if req-0ulp? 1 0))))
    (if (= h 0) 1 h)))

(defstruct pb-slot
  (generation
   require-0ulp?
   wbt-digest
   plan-digest
   kdt-digest
   policy-digest
   bundle-digest
   kdt-words       ; cloned u32vector snapshot for O(1) rollback reinstall
   kdt-rule-count
   max-sram-bytes
   policy-words)   ; cloned u32vector snapshot
  final: #t)

;; Immutable double-buffered registry state published via atomic-box so all
;; read-only telemetry/digest/generation/ticket observers are 100% wait-free,
;; while mutating installs/rollbacks/tickets serialize under `%pb-mu`.
(defstruct pb-registry-state
  (slot0 slot1 tickets0 tickets1 active-idx max-gen can-rollback? rollbacks)
  final: #t)

(def %pb-mu        (make-completion-fifo-gate 'profile-bundle-registry))
(def %pb-state-box (make-atomic-box (make-pb-registry-state #f #f 0 0 -1 0 #f 0)))

(def (%pb-state-ref) => pb-registry-state
  (:- (atomic-box-ref %pb-state-box (memory-order acquire)) pb-registry-state))

(def (%pb-slot-at (st : pb-registry-state) (idx : :fixnum))
  (cond ((fx= idx 0) (pb-registry-state-slot0 st))
        ((fx= idx 1) (pb-registry-state-slot1 st))
        (else #f)))

(def (%pb-tickets-at (st : pb-registry-state) (idx : :fixnum)) => :fixnum
  (cond ((fx= idx 0) (:- (pb-registry-state-tickets0 st) :fixnum))
        ((fx= idx 1) (:- (pb-registry-state-tickets1 st) :fixnum))
        (else 0)))

(defrule (%with-pb-lock thunk)
  (call-with-completion-fifo-gate %pb-mu thunk))

(def (%clone-u32 (v : :u32vector) (n : :fixnum))
  (let ((out (make-u32vector n 0)))
    (let loop ((i 0))
      (when (fx< i n)
        (u32vector-set! out i (u32vector-ref v i))
        (loop (fx+ i 1))))
    out))

(def (%bundle-slot-valid? (sl : pb-slot) floor-0ulp?)
  (let ((req0 (pb-slot-require-0ulp? sl)))
    (and (fx> (pb-slot-generation sl) 0)
         (or (not floor-0ulp?) req0)
         (%runtime-policy-valid? (pb-slot-policy-words sl)
                                 (pb-slot-policy-digest sl)
                                 req0)
         (not (= (pb-slot-bundle-digest sl) 0))
         (= (pb-slot-bundle-digest sl)
            (%bundle-digest-fnv64 (pb-slot-wbt-digest sl)
                                  (pb-slot-plan-digest sl)
                                  (pb-slot-kdt-digest sl)
                                  (pb-slot-policy-digest sl)
                                  req0)))))

(def (profile-bundle-install-atomic-u32! kdt-u32 (kdt-rule-count : :fixnum)
                                         (max-sram-bytes : :fixnum)
                                         pol-u32 (pol-word-count : :fixnum)
                                         (require-0ulp : :fixnum)
                                         (generation : :fixnum)
                                         wbt-digest plan-digest
                                         kdt-digest pol-digest bun-digest)
  (if (or (not (u32vector? kdt-u32))
          (fx<= kdt-rule-count 0) (fx> kdt-rule-count +kdt-max-rules+)
          (fx< (u32vector-length kdt-u32) (fx* kdt-rule-count +kdt-words-per-rule+))
          (fx<= max-sram-bytes 0)
          (not (%pb-u32-exact? max-sram-bytes))
          (not (u32vector? pol-u32))
          (not (fx= pol-word-count +rp-wire-words+))
          (fx< (u32vector-length pol-u32) +rp-wire-words+)
          (not (or (fx= require-0ulp 0) (fx= require-0ulp 1)))
          (fx<= generation 0)
          (not (%pb-u32-exact? generation))
          (not (%pb-u64-exact? wbt-digest))
          (not (%pb-u64-exact? plan-digest))
          (not (%pb-u64-exact? kdt-digest))
          (not (%pb-u64-exact? pol-digest))
          (not (%pb-u64-exact? bun-digest)))
    0
    (let* ((req0? (not (fx= require-0ulp 0)))
           (kdt-copy (%clone-u32 kdt-u32 (fx* kdt-rule-count +kdt-words-per-rule+)))
           (pol-copy (%clone-u32 pol-u32 +rp-wire-words+))
           (cand (make-pb-slot generation req0?
                               wbt-digest plan-digest kdt-digest pol-digest bun-digest
                               kdt-copy kdt-rule-count max-sram-bytes pol-copy)))
      (%with-pb-lock
        (lambda ()
          (let* ((st (%pb-state-ref))
                 (cur (:- (pb-registry-state-active-idx st) :fixnum))
                 (cur-sl (%pb-slot-at st cur))
                 (floor0? (and cur-sl (pb-slot-require-0ulp? cur-sl)))
                 (nxt (if (fx= cur 0) 1 0)))
            (cond
             ((<= generation (pb-registry-state-max-gen st)) 0)
             ((not (%bundle-slot-valid? cand floor0?)) 0)
             ;; Refuse overwriting inactive slot if a straggler wave still pins a ticket on it.
             ((not (fx= (%pb-tickets-at st nxt) 0)) 0)
             ((not (fx= (%pb-invoke-kdt-install!
                         kdt-copy kdt-rule-count max-sram-bytes
                         (if req0? 1 0) generation kdt-digest)
                        1))
              0)
             (else
              (atomic-box-set!
                %pb-state-box
                (make-pb-registry-state
                  (if (fx= nxt 0) cand (pb-registry-state-slot0 st))
                  (if (fx= nxt 1) cand (pb-registry-state-slot1 st))
                  (pb-registry-state-tickets0 st)
                  (pb-registry-state-tickets1 st)
                  nxt
                  generation
                  (if cur-sl #t #f)
                  (pb-registry-state-rollbacks st))
                (memory-order release))
              1))))))))

(def (profile-bundle-rollback!)
  (%with-pb-lock
    (lambda ()
      (let* ((st (%pb-state-ref))
             (cur (:- (pb-registry-state-active-idx st) :fixnum)))
        (if (or (not (pb-registry-state-can-rollback? st)) (fx< cur 0) (fx> cur 1))
          0
          (let* ((cur-sl (%pb-slot-at st cur))
                 (prev   (if (fx= cur 0) 1 0))
                 (prev-sl (%pb-slot-at st prev)))
            (cond
             ((not (and cur-sl prev-sl)) 0)
             ((not (%bundle-slot-valid? prev-sl (pb-slot-require-0ulp? cur-sl))) 0)
             ((not (fx= (%pb-invoke-kdt-install!
                         (pb-slot-kdt-words prev-sl)
                         (pb-slot-kdt-rule-count prev-sl)
                         (pb-slot-max-sram-bytes prev-sl)
                         (if (pb-slot-require-0ulp? prev-sl) 1 0)
                         (pb-slot-generation prev-sl)
                         (pb-slot-kdt-digest prev-sl))
                        1))
              0)
             (else
              (atomic-box-set!
                %pb-state-box
                (make-pb-registry-state
                  (pb-registry-state-slot0 st)
                  (pb-registry-state-slot1 st)
                  (pb-registry-state-tickets0 st)
                  (pb-registry-state-tickets1 st)
                  prev
                  (pb-registry-state-max-gen st)
                  #f
                  (fx+ (:- (pb-registry-state-rollbacks st) :fixnum) 1))
                (memory-order release))
              1))))))))

(def (profile-bundle-acquire-ticket!)
  (%with-pb-lock
    (lambda ()
      (let* ((st (%pb-state-ref))
             (idx (:- (pb-registry-state-active-idx st) :fixnum)))
        (if (or (fx< idx 0) (fx> idx 1))
          -1
          (let ((cur (%pb-tickets-at st idx)))
            (if (>= cur +u32-max+)
              -1
              (begin
                (atomic-box-set!
                  %pb-state-box
                  (make-pb-registry-state
                    (pb-registry-state-slot0 st)
                    (pb-registry-state-slot1 st)
                    (if (fx= idx 0) (+ cur 1) (pb-registry-state-tickets0 st))
                    (if (fx= idx 1) (+ cur 1) (pb-registry-state-tickets1 st))
                    idx
                    (pb-registry-state-max-gen st)
                    (pb-registry-state-can-rollback? st)
                    (pb-registry-state-rollbacks st))
                  (memory-order release))
                idx))))))))

(def (profile-bundle-release-ticket! (slot-idx : :fixnum))
  (when (and (fx>= slot-idx 0) (fx<= slot-idx 1))
    (%with-pb-lock
      (lambda ()
        (let* ((st (%pb-state-ref))
               (cur (%pb-tickets-at st slot-idx)))
          (when (fx> cur 0)
            (atomic-box-set!
              %pb-state-box
              (make-pb-registry-state
                (pb-registry-state-slot0 st)
                (pb-registry-state-slot1 st)
                (if (fx= slot-idx 0) (fx- cur 1) (pb-registry-state-tickets0 st))
                (if (fx= slot-idx 1) (fx- cur 1) (pb-registry-state-tickets1 st))
                (pb-registry-state-active-idx st)
                (pb-registry-state-max-gen st)
                (pb-registry-state-can-rollback? st)
                (pb-registry-state-rollbacks st))
              (memory-order release)))))))
  (void))

(def (profile-bundle-active-digest)
  (let* ((st (%pb-state-ref))
         (sl (%pb-slot-at st (:- (pb-registry-state-active-idx st) :fixnum))))
    (if sl (pb-slot-bundle-digest sl) 0)))

(def (profile-bundle-active-policy-digest)
  (let* ((st (%pb-state-ref))
         (sl (%pb-slot-at st (:- (pb-registry-state-active-idx st) :fixnum))))
    (if sl (pb-slot-policy-digest sl) 0)))

(def (profile-bundle-active-generation)
  (let* ((st (%pb-state-ref))
         (sl (%pb-slot-at st (:- (pb-registry-state-active-idx st) :fixnum))))
    (if sl (pb-slot-generation sl) 0)))

(def (profile-bundle-rollback-count)
  (pb-registry-state-rollbacks (%pb-state-ref)))

(def (profile-bundle-ticket-count (slot-idx : :fixnum))
  (if (or (fx< slot-idx 0) (fx> slot-idx 1))
    0
    (%pb-tickets-at (%pb-state-ref) slot-idx)))

(def (profile-bundle-reset!)
  (%with-pb-lock
    (lambda ()
      (atomic-box-set! %pb-state-box
        (make-pb-registry-state #f #f 0 0 -1 0 #f 0)
        (memory-order release))))
  (void))

(register-profile-bundle-port-capability!
  (make-profile-bundle-port-capability
    'native-profile-bundle-port
    profile-bundle-reset!
    profile-bundle-install-atomic-u32!
    profile-bundle-active-digest
    profile-bundle-active-policy-digest
    profile-bundle-active-generation
    profile-bundle-rollback!
    profile-bundle-rollback-count))
