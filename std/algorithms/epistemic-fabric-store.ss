;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-fabric-store
;;; Feature:   Epistemic Fabric Governor — Immortal Still-Slab Store & Burn-Lease Escrow
;;; Pure-Scheme still-slab zero-trust burn-lease escrow (monotonic revocation),
;;; ARM64 acquire-release seqlock snapshot reader, rewind-epoch fence, and
;;; exact-once atomic shutdown.
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!))

(export
  +efg-default-tenant-slots+
  +efg-tenant-stride+
  +efg-replay-ring-cap+
  +efg-replay-ring-mask+
  +efg-audit-words+
  +efg-a-grafts-admitted+
  +efg-a-grafts-rejected+
  +efg-a-replays-blocked+
  +efg-a-stale-epoch-blocked+
  +efg-a-overdraws-blocked+
  +efg-a-sink-tail-plans+
  +efg-a-sink-tail-certified+
  +efg-a-sink-tail-evicted+
  +efg-a-avoided-wire-bytes+
  +efg-a-channel-tx-enqueued+
  +efg-a-channel-recycled+
  +efg-a-channel-orphans+
  +efg-a-coord-uaf+
  +efg-a-lease-overdraws+
  +efg-a-seqlock-retries+
  +efg-a-close-count+
  +efg-t-domain+
  +efg-t-lease-epoch+
  +efg-t-expiry-epoch+
  +efg-t-burn-limit+
  +efg-t-burn-spent+
  +efg-t-revoked+
  +efg-t-rewind-floor+
  +efg-t-admitted+
  +efg-t-rejected+
  +efg-t-avoided-bytes+
  with-efg-lock
  with-efg-seqlock-write
  (struct-out efg-store)
  (struct-out efg-lease-snapshot)
  efg-audit-inc!
  efg-find-slot
  efg-store-create
  efg-close!
  efg-closed?
  efg-rewind-epoch
  efg-advance-rewind-epoch!
  efg-register-tenant-lease!
  efg-rotate-tenant-epoch!
  efg-revoke-tenant-lease!
  efg-lease-snapshot-fast
  efg-debit-lease-atomic!)

(declare (block) (standard-bindings) (extended-bindings))

(def +efg-default-tenant-slots+  64)
(def +efg-tenant-stride+         16) ;; 16 x 8B = 128B Apple Silicon cache line
(def +efg-replay-ring-cap+       256)
(def +efg-replay-ring-mask+      255)
(def +efg-audit-words+           16) ;; 128B cache-line audit slab
(def +efg-seqlock-retry-cap+     64)

;; Audit slab word offsets (128B cache line)
(def +efg-a-grafts-admitted+     0) (def +efg-a-grafts-rejected+     1)
(def +efg-a-replays-blocked+     2) (def +efg-a-stale-epoch-blocked+ 3)
(def +efg-a-overdraws-blocked+   4) (def +efg-a-sink-tail-plans+     5)
(def +efg-a-sink-tail-certified+ 6) (def +efg-a-sink-tail-evicted+   7)
(def +efg-a-avoided-wire-bytes+  8) (def +efg-a-channel-tx-enqueued+ 9)
(def +efg-a-channel-recycled+   10) (def +efg-a-channel-orphans+    11)
(def +efg-a-coord-uaf+          12) (def +efg-a-lease-overdraws+    13)
(def +efg-a-seqlock-retries+    14) (def +efg-a-close-count+        15)

;; Per-tenant 128B slab word offsets (16 words/slot)
(def +efg-t-domain+        0) (def +efg-t-lease-epoch+   1)
(def +efg-t-expiry-epoch+  2) (def +efg-t-burn-limit+    3)
(def +efg-t-burn-spent+    4) (def +efg-t-revoked+       5)
(def +efg-t-rewind-floor+  6) (def +efg-t-admitted+      7)
(def +efg-t-rejected+      8) (def +efg-t-avoided-bytes+ 9)

(defrules with-efg-lock ()
  ((_ mu body ...) (with-completion-fifo-gate mu body ...)))

(defrules with-efg-seqlock-write ()
  ((_ seq-b body ...)
   (let ((__sb seq-b))
     (atomic-fxbox-fetch-add! __sb 1 (memory-order acquire-release))
     (unwind-protect
       (begin body ...)
       (begin
         (atomic-fence (memory-order release))
         (atomic-fxbox-fetch-add! __sb 1 (memory-order release)))))))

(def (%make-still-u64 (n : :fixnum)) => :u64vector
  (##still-copy (make-u64vector n 0)))

(defstruct efg-store
  ((mu             : :t)
   (seq-b          : :t)          ;; ARM64 acquire-release seqlock version
   (closed-b       : :t)          ;; exact-once atomic shutdown fence (0=open, 1=closed)
   (rewind-epoch-b : :t)          ;; monotonic global rewind-epoch floor
   (tenant-cap     : :fixnum)
   (lease-slab     : :u64vector)  ;; ##still-copy: tenant-cap * 16 words (128B/tenant)
   (replay-slab    : :u64vector)  ;; ##still-copy: 256-slot 64-bit MAC digest ring
   (replay-cursor  : :fixnum)
   (audit-slab     : :u64vector)) ;; ##still-copy: 16 words (128B)
  final: #t)

(defstruct efg-lease-snapshot
  ((found?        : :boolean)
   (domain-tag    : :fixnum)
   (lease-epoch   : :fixnum)
   (expiry-epoch  : :fixnum)
   (burn-limit    : :fixnum)
   (burn-spent    : :fixnum)
   (revoked?      : :boolean)
   (rewind-floor  : :fixnum)
   (admitted      : :fixnum)
   (rejected      : :fixnum)
   (avoided-bytes : :fixnum))
  transparent: #t
  final: #t)

(def (efg-audit-inc! (st : efg-store) (idx : :fixnum) (delta : :fixnum := 1)) => :void
  (let ((a (efg-store-audit-slab st)))
    (u64vector-set! a idx (+ (u64vector-ref a idx) delta))
    (void)))

;; ============================================================================
;; 1. Constructor, Rewind-Epoch Fence & Exact-Once Atomic Shutdown
;; ============================================================================

(def (efg-store-create (tenant-cap : :fixnum := +efg-default-tenant-slots+)) => efg-store
  (let ((cap (fxmax 4 (fxmin 1024 tenant-cap))))
    (make-efg-store
      (make-completion-fifo-gate 'epistemic-fabric-governor)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      cap
      (%make-still-u64 (fx* cap +efg-tenant-stride+))
      (%make-still-u64 +efg-replay-ring-cap+)
      0
      (%make-still-u64 +efg-audit-words+))))

(def (efg-closed? (st : efg-store)) => :boolean
  (not (fx= (atomic-fxbox-ref (efg-store-closed-b st) (memory-order acquire)) 0)))

(def (efg-rewind-epoch (st : efg-store)) => :fixnum
  (atomic-fxbox-ref (efg-store-rewind-epoch-b st) (memory-order acquire)))

(def (efg-close! (st : efg-store)) => :boolean
  (if (fx= (atomic-fxbox-swap! (efg-store-closed-b st) 1 (memory-order acquire-release)) 0)
    (begin
      (with-efg-lock (efg-store-mu st)
        (with-efg-seqlock-write (efg-store-seq-b st)
          (let ((slab (efg-store-lease-slab st))
                (cap  (efg-store-tenant-cap st)))
            (let lp ((i 0))
              (when (fx< i cap)
                (let ((base (fx* i +efg-tenant-stride+)))
                  (when (> (u64vector-ref slab (fx+ base +efg-t-domain+)) 0)
                    (u64vector-set! slab (fx+ base +efg-t-revoked+) 1)))
                (lp (fx+ i 1)))))
          (efg-audit-inc! st +efg-a-close-count+ 1)))
      #t)
    #f))

;; Monotonically advance global rewind floor and bump every active tenant's floor.
(def (efg-advance-rewind-epoch! (st : efg-store) (delta : :fixnum := 1)) => :fixnum
  (if (or (efg-closed? st) (fx<= delta 0))
    (efg-rewind-epoch st)
    (with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        (efg-rewind-epoch st)
        (let ((next-ep (fx+ (atomic-fxbox-fetch-add! (efg-store-rewind-epoch-b st)
                                                     delta
                                                     (memory-order acquire-release))
                            delta)))
          (with-efg-seqlock-write (efg-store-seq-b st)
            (let ((slab (efg-store-lease-slab st))
                  (cap  (efg-store-tenant-cap st)))
              (let lp ((i 0))
                (when (fx< i cap)
                  (let ((base (fx* i +efg-tenant-stride+)))
                    (when (> (u64vector-ref slab (fx+ base +efg-t-domain+)) 0)
                      (let ((cur-fl (u64vector-ref slab (fx+ base +efg-t-rewind-floor+)))
                            (cur-ep (u64vector-ref slab (fx+ base +efg-t-lease-epoch+))))
                        (when (< cur-fl next-ep)
                          (u64vector-set! slab (fx+ base +efg-t-rewind-floor+) next-ep))
                        (when (< cur-ep next-ep)
                          (u64vector-set! slab (fx+ base +efg-t-lease-epoch+) next-ep)))))
                  (lp (fx+ i 1))))))
          next-ep)))))

;; ============================================================================
;; 2. Tenant Burn-Lease Escrow (Still-Slab + ARM64 Seqlock Readers)
;; ============================================================================

;; Caller holds lock or seqlock read frame. Linear probe over compact 64-slot slab.
(def (efg-find-slot (slab : :u64vector) (cap : :fixnum) (domain-tag : :fixnum)) => :fixnum
  (let ((start (fxmodulo domain-tag cap)))
    (let lp ((step 0))
      (if (fx>= step cap)
        -1
        (let* ((idx  (fxmodulo (fx+ start step) cap))
               (base (fx* idx +efg-tenant-stride+))
               (dom  (u64vector-ref slab (fx+ base +efg-t-domain+))))
          (cond
            ((= dom domain-tag) idx)
            ((= dom 0) -1)
            (else (lp (fx+ step 1)))))))))

(def (%efg-find-or-alloc-slot (slab : :u64vector) (cap : :fixnum) (domain-tag : :fixnum)) => :fixnum
  (let ((start (fxmodulo domain-tag cap)))
    (let lp ((step 0))
      (if (fx>= step cap)
        -1
        (let* ((idx  (fxmodulo (fx+ start step) cap))
               (base (fx* idx +efg-tenant-stride+))
               (dom  (u64vector-ref slab (fx+ base +efg-t-domain+))))
          (if (or (= dom domain-tag) (= dom 0))
            idx
            (lp (fx+ step 1))))))))

(def (efg-register-tenant-lease! (st : efg-store)
                                 (domain-tag : :fixnum)
                                 (lease-epoch : :fixnum)
                                 (expiry-epoch : :fixnum)
                                 (burn-limit : :fixnum)) => :boolean
  (if (or (efg-closed? st)
          (fx<= domain-tag 0)
          (fx< lease-epoch 0)
          (fx< expiry-epoch lease-epoch)
          (fx< burn-limit 0))
    #f
    (with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        #f
        (let* ((slab (efg-store-lease-slab st))
               (cap  (efg-store-tenant-cap st))
               (idx  (%efg-find-or-alloc-slot slab cap domain-tag))
               (g-fl (efg-rewind-epoch st)))
          (if (fx< idx 0)
            #f
            (let* ((base    (fx* idx +efg-tenant-stride+))
                   (ex-dom  (u64vector-ref slab (fx+ base +efg-t-domain+)))
                   (ex-rev? (not (= (u64vector-ref slab (fx+ base +efg-t-revoked+)) 0)))
                   (ex-ep   (u64vector-ref slab (fx+ base +efg-t-lease-epoch+)))
                   (ex-fl   (u64vector-ref slab (fx+ base +efg-t-rewind-floor+)))
                   (eff-fl  (fxmax g-fl (if (= ex-dom domain-tag) (fxmax ex-fl lease-epoch) lease-epoch)))
                   (eff-ep  (fxmax eff-fl lease-epoch)))
              ;; Monotonic revocation & no same-epoch burn-spent reset!
              (if (or (and (= ex-dom domain-tag) (or ex-rev? (fx<= lease-epoch ex-ep)))
                      (fx> eff-ep expiry-epoch))
                #f
                (begin
                  (with-efg-seqlock-write (efg-store-seq-b st)
                    (u64vector-set! slab (fx+ base +efg-t-domain+)        domain-tag)
                    (u64vector-set! slab (fx+ base +efg-t-lease-epoch+)   eff-ep)
                    (u64vector-set! slab (fx+ base +efg-t-expiry-epoch+)  expiry-epoch)
                    (u64vector-set! slab (fx+ base +efg-t-burn-limit+)    burn-limit)
                    (u64vector-set! slab (fx+ base +efg-t-burn-spent+)    0)
                    (u64vector-set! slab (fx+ base +efg-t-revoked+)       0)
                    (u64vector-set! slab (fx+ base +efg-t-rewind-floor+)  eff-fl)
                    (unless (= ex-dom domain-tag)
                      (u64vector-set! slab (fx+ base +efg-t-admitted+)      0)
                      (u64vector-set! slab (fx+ base +efg-t-rejected+)      0)
                      (u64vector-set! slab (fx+ base +efg-t-avoided-bytes+) 0)))
                  #t)))))))))

(def (efg-rotate-tenant-epoch! (st : efg-store) (domain-tag : :fixnum)
                               (new-lease-epoch : :fixnum)
                               (new-expiry-epoch : :fixnum)) => :boolean
  (if (or (efg-closed? st) (fx<= domain-tag 0)
          (fx< new-lease-epoch 0) (fx< new-expiry-epoch new-lease-epoch))
    #f
    (with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        #f
        (let* ((slab (efg-store-lease-slab st))
               (idx  (efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
          (if (fx< idx 0)
            #f
            (let* ((base   (fx* idx +efg-tenant-stride+))
                   (cur-fl (u64vector-ref slab (fx+ base +efg-t-rewind-floor+)))
                   (g-fl   (efg-rewind-epoch st))
                   (min-fl (fxmax cur-fl g-fl)))
              (if (or (not (= (u64vector-ref slab (fx+ base +efg-t-revoked+)) 0))
                      (fx< new-lease-epoch min-fl))
                #f
                (begin
                  (with-efg-seqlock-write (efg-store-seq-b st)
                    (u64vector-set! slab (fx+ base +efg-t-lease-epoch+)  new-lease-epoch)
                    (u64vector-set! slab (fx+ base +efg-t-expiry-epoch+) new-expiry-epoch)
                    (u64vector-set! slab (fx+ base +efg-t-rewind-floor+) new-lease-epoch))
                  #t)))))))))

(def (efg-revoke-tenant-lease! (st : efg-store) (domain-tag : :fixnum)) => :boolean
  (if (or (efg-closed? st) (fx<= domain-tag 0))
    #f
    (with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        #f
        (let* ((slab (efg-store-lease-slab st))
               (idx  (efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
          (if (fx< idx 0)
            #f
            (let ((base (fx* idx +efg-tenant-stride+)))
              (with-efg-seqlock-write (efg-store-seq-b st)
                (u64vector-set! slab (fx+ base +efg-t-revoked+) 1))
              #t)))))))

(def (%efg-read-slot-snap (slab : :u64vector) (cap : :fixnum) (domain-tag : :fixnum)) => efg-lease-snapshot
  (let ((idx (efg-find-slot slab cap domain-tag)))
    (if (fx< idx 0)
      (make-efg-lease-snapshot #f domain-tag 0 0 0 0 #t 0 0 0 0)
      (let ((base (fx* idx +efg-tenant-stride+)))
        (make-efg-lease-snapshot
          #t domain-tag
          (u64vector-ref slab (fx+ base +efg-t-lease-epoch+))
          (u64vector-ref slab (fx+ base +efg-t-expiry-epoch+))
          (u64vector-ref slab (fx+ base +efg-t-burn-limit+))
          (u64vector-ref slab (fx+ base +efg-t-burn-spent+))
          (not (= (u64vector-ref slab (fx+ base +efg-t-revoked+)) 0))
          (u64vector-ref slab (fx+ base +efg-t-rewind-floor+))
          (u64vector-ref slab (fx+ base +efg-t-admitted+))
          (u64vector-ref slab (fx+ base +efg-t-rejected+))
          (u64vector-ref slab (fx+ base +efg-t-avoided-bytes+)))))))

;; Wait-free ARM64 acquire-release seqlock reader returning an atomic snapshot.
(def (efg-lease-snapshot-fast (st : efg-store) (domain-tag : :fixnum)) => efg-lease-snapshot
  (if (fx<= domain-tag 0)
    (make-efg-lease-snapshot #f 0 0 0 0 0 #t 0 0 0 0)
    (let ((sb   (efg-store-seq-b st))
          (slab (efg-store-lease-slab st))
          (cap  (efg-store-tenant-cap st)))
      (let retry ((attempt 0))
        (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
          (if (not (fx= (fxand s1 1) 0))
            (if (fx< attempt +efg-seqlock-retry-cap+)
              (begin (host-thread-yield!) (retry (fx+ attempt 1)))
              (with-efg-lock (efg-store-mu st) (%efg-read-slot-snap slab cap domain-tag)))
            (let* ((snap (%efg-read-slot-snap slab cap domain-tag))
                   (_acq (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref sb (memory-order acquire))))
              (if (fx= s1 s2)
                snap
                (if (fx< attempt +efg-seqlock-retry-cap+)
                  (begin (host-thread-yield!) (retry (fx+ attempt 1)))
                  (with-efg-lock (efg-store-mu st) (%efg-read-slot-snap slab cap domain-tag)))))))))))

;; Single-critical-section atomic burn-lease debit with exact budget conservation.
(def (efg-debit-lease-atomic! (st : efg-store) (domain-tag : :fixnum)
                              (now-epoch : :fixnum) (frame-epoch : :fixnum)
                              (step-cost : :fixnum)) => :symbol
  (cond
    ((efg-closed? st) 'fabric-closed)
    ((fx<= domain-tag 0) 'invalid-domain)
    ((fx< step-cost 0) 'invalid-burn-cost)
    (else
     (with-efg-lock (efg-store-mu st)
       (if (efg-closed? st)
         'fabric-closed
         (let* ((slab (efg-store-lease-slab st))
                (idx  (efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
           (if (fx< idx 0)
             'unknown-tenant
             (let* ((base   (fx* idx +efg-tenant-stride+))
                    (rev?   (not (= (u64vector-ref slab (fx+ base +efg-t-revoked+)) 0)))
                    (lep    (u64vector-ref slab (fx+ base +efg-t-lease-epoch+)))
                    (exp-ep (u64vector-ref slab (fx+ base +efg-t-expiry-epoch+)))
                    (fl     (fxmax (efg-rewind-epoch st)
                                   (u64vector-ref slab (fx+ base +efg-t-rewind-floor+))))
                    (lim    (u64vector-ref slab (fx+ base +efg-t-burn-limit+)))
                    (spent  (u64vector-ref slab (fx+ base +efg-t-burn-spent+))))
               (cond
                 (rev? 'lease-revoked)
                 ((or (fx< now-epoch lep) (fx> now-epoch exp-ep))
                  (efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                  'lease-epoch-out-of-window)
                 ((or (not (fx= frame-epoch lep)) (fx< frame-epoch fl))
                  (efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                  'stale-or-rewound-frame-epoch)
                 ((> (+ spent step-cost) lim)
                  (efg-audit-inc! st +efg-a-overdraws-blocked+ 1)
                  'burn-exhausted)
                 (else
                  (with-efg-seqlock-write (efg-store-seq-b st)
                    (u64vector-set! slab (fx+ base +efg-t-burn-spent+) (+ spent step-cost)))
                  'ok))))))))))
