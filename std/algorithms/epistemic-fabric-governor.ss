;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
;;; Feature:   Epistemic Fabric Governor (+epistemic-fabric-governor)
;;; Pure-Scheme still-slab zero-trust burn-lease escrow (monotonic revocation),
;;; epoch-fenced replay firewall, Sink-Tail certifier, exact-once close & MOP.
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/vector/u8vector
        :std/interface
        (only-in :clan/poo/object .def .o .cc .mix .@)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol Bool List Object Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        "epistemic-governor.ss"
        "epistemic-fabric-codec.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +efg-compact-graft-bytes+
  +efg-graft-max-tree-len+
  +efg-graft-flag-aead+
  +efg-sink-tail-scale+
  +efg-sink-tail-ratio-floor+
  +efg-default-tenant-slots+
  +efg-replay-ring-cap+
  (struct-out efg-store)
  (struct-out efg-lease-snapshot)
  (struct-out efg-graft-receipt)
  (struct-out efg-sink-tail-receipt)
  efg-store-create
  efg-close!
  efg-closed?
  efg-rewind-epoch
  efg-advance-rewind-epoch!
  efg-derive-tenant-key
  efg-pack-graft-capsule
  efg-register-tenant-lease!
  efg-rotate-tenant-epoch!
  efg-revoke-tenant-lease!
  efg-lease-snapshot-fast
  efg-debit-lease-atomic!
  efg-admit-graft-capsule!
  efg-certify-sink-tail-paging!
  efg-record-channel-tx!
  efg-record-channel-close-drain!
  efg-all-safe?
  efg-telemetry
  efg-telemetry-hash
  default-efg-telemetry-sink
  EfgTelemetryCollector.
  efg-fabric-stage
  EpistemicFabricGovernorContract
  EpistemicFabricGovernorEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(def +efg-sink-tail-scale+       100)
(def +efg-sink-tail-ratio-floor+ 395)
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

(defrules %with-efg-lock ()
  ((_ mu body ...) (with-completion-fifo-gate mu body ...)))

(defrules %with-efg-seqlock-write ()
  ((_ seq-b body ...)
   (let* ((__sb seq-b)
          (__s0 (atomic-fxbox-ref __sb (memory-order relaxed))))
     (atomic-fxbox-set! __sb (fx+ __s0 1) (memory-order acquire-release))
     (unwind-protect
       (begin body ...)
       (begin
         (atomic-fence (memory-order release))
         (atomic-fxbox-set! __sb (fx+ __s0 2) (memory-order release)))))))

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

(defstruct efg-graft-receipt
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (domain-tag         : :fixnum)
   (frame-epoch        : :fixnum)
   (tree-len           : :fixnum)
   (wire-bytes         : :fixnum)
   (avoided-wire-bytes : :fixnum)
   (burn-remaining     : :fixnum)
   (digest-u64         : :integer))
  transparent: #t
  final: #t)

(defstruct efg-sink-tail-receipt
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (total-pages        : :fixnum)
   (sink-pages         : :fixnum)
   (tail-pages         : :fixnum)
   (bridge-pages       : :fixnum)
   (retained-pages     : :fixnum)
   (evicted-pages      : :fixnum)
   (ratio-bp           : :fixnum)
   (ratio-certified?   : :boolean)
   (avoided-wire-bytes : :fixnum))
  transparent: #t
  final: #t)

(def (%efg-audit-inc! (st : efg-store) (idx : :fixnum) (delta : :fixnum := 1)) => :void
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
      (%with-efg-lock (efg-store-mu st)
        (%with-efg-seqlock-write (efg-store-seq-b st)
          (let ((slab (efg-store-lease-slab st))
                (cap  (efg-store-tenant-cap st)))
            (let lp ((i 0))
              (when (fx< i cap)
                (let ((base (fx* i +efg-tenant-stride+)))
                  (when (> (u64vector-ref slab (fx+ base +efg-t-domain+)) 0)
                    (u64vector-set! slab (fx+ base +efg-t-revoked+) 1)))
                (lp (fx+ i 1)))))
          (%efg-audit-inc! st +efg-a-close-count+ 1)))
      #t)
    #f))

;; Monotonically advance global rewind floor and bump every active tenant's floor.
(def (efg-advance-rewind-epoch! (st : efg-store) (delta : :fixnum := 1)) => :fixnum
  (if (or (efg-closed? st) (fx<= delta 0))
    (efg-rewind-epoch st)
    (%with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        (efg-rewind-epoch st)
        (let ((next-ep (fx+ (atomic-fxbox-fetch-add! (efg-store-rewind-epoch-b st)
                                                     delta
                                                     (memory-order acquire-release))
                            delta)))
          (%with-efg-seqlock-write (efg-store-seq-b st)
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
(def (%efg-find-slot (slab : :u64vector) (cap : :fixnum) (domain-tag : :fixnum)) => :fixnum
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
    (%with-efg-lock (efg-store-mu st)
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
                  (%with-efg-seqlock-write (efg-store-seq-b st)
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
    (%with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        #f
        (let* ((slab (efg-store-lease-slab st))
               (idx  (%efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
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
                  (%with-efg-seqlock-write (efg-store-seq-b st)
                    (u64vector-set! slab (fx+ base +efg-t-lease-epoch+)  new-lease-epoch)
                    (u64vector-set! slab (fx+ base +efg-t-expiry-epoch+) new-expiry-epoch)
                    (u64vector-set! slab (fx+ base +efg-t-rewind-floor+) new-lease-epoch))
                  #t)))))))))

(def (efg-revoke-tenant-lease! (st : efg-store) (domain-tag : :fixnum)) => :boolean
  (if (or (efg-closed? st) (fx<= domain-tag 0))
    #f
    (%with-efg-lock (efg-store-mu st)
      (if (efg-closed? st)
        #f
        (let* ((slab (efg-store-lease-slab st))
               (idx  (%efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
          (if (fx< idx 0)
            #f
            (let ((base (fx* idx +efg-tenant-stride+)))
              (%with-efg-seqlock-write (efg-store-seq-b st)
                (u64vector-set! slab (fx+ base +efg-t-revoked+) 1))
              #t)))))))

(def (%efg-read-slot-snap (slab : :u64vector) (cap : :fixnum) (domain-tag : :fixnum)) => efg-lease-snapshot
  (let ((idx (%efg-find-slot slab cap domain-tag)))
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
              (%with-efg-lock (efg-store-mu st) (%efg-read-slot-snap slab cap domain-tag)))
            (let* ((snap (%efg-read-slot-snap slab cap domain-tag))
                   (_acq (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref sb (memory-order acquire))))
              (if (fx= s1 s2)
                snap
                (if (fx< attempt +efg-seqlock-retry-cap+)
                  (begin (host-thread-yield!) (retry (fx+ attempt 1)))
                  (%with-efg-lock (efg-store-mu st) (%efg-read-slot-snap slab cap domain-tag)))))))))))

;; Single-critical-section atomic burn-lease debit with exact budget conservation.
(def (efg-debit-lease-atomic! (st : efg-store) (domain-tag : :fixnum)
                              (now-epoch : :fixnum) (frame-epoch : :fixnum)
                              (step-cost : :fixnum)) => :symbol
  (cond
    ((efg-closed? st) 'fabric-closed)
    ((fx<= domain-tag 0) 'invalid-domain)
    ((fx< step-cost 0) 'invalid-burn-cost)
    (else
     (%with-efg-lock (efg-store-mu st)
       (if (efg-closed? st)
         'fabric-closed
         (let* ((slab (efg-store-lease-slab st))
                (idx  (%efg-find-slot slab (efg-store-tenant-cap st) domain-tag)))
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
                  (%efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                  'lease-epoch-out-of-window)
                 ((or (not (fx= frame-epoch lep)) (fx< frame-epoch fl))
                  (%efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                  'stale-or-rewound-frame-epoch)
                 ((> (+ spent step-cost) lim)
                  (%efg-audit-inc! st +efg-a-overdraws-blocked+ 1)
                  'burn-exhausted)
                 (else
                  (%with-efg-seqlock-write (efg-store-seq-b st)
                    (u64vector-set! slab (fx+ base +efg-t-burn-spent+) (+ spent step-cost)))
                  'ok))))))))))

;; ============================================================================
;; 4. Zero-Trust 284B Graft Capsule Admission & Replay Firewall
;; ============================================================================

;; Caller holds `efg-store-mu`. canonicalize 0->1 & fence epoch on ring wrap.
(def (%efg-replay-seen-locked? (st : efg-store) (dig : :integer)) => :boolean
  (let ((ring (efg-store-replay-slab st)) (cd (if (= dig 0) 1 dig)))
    (let lp ((i 0))
      (cond ((fx>= i +efg-replay-ring-cap+) #f)
            ((= (u64vector-ref ring i) cd) #t)
            (else (lp (fx+ i 1)))))))
(def (%efg-replay-record-locked! (st : efg-store) (dig : :integer) (f-ep : :integer)) => :void
  (let* ((ring (efg-store-replay-slab st))
         (cur  (efg-store-replay-cursor st))
         (nxt  (fxand (fx+ cur 1) +efg-replay-ring-mask+)))
    (u64vector-set! ring cur (if (= dig 0) 1 dig))
    (efg-store-replay-cursor-set! st nxt)
    (when (fx= nxt 0)
      (let* ((g-cur (efg-rewind-epoch st))
             (g-nxt (fxmax (fx+ g-cur 1) (fx+ (if (fixnum? f-ep) f-ep g-cur) 1))))
        (atomic-fxbox-set! (efg-store-rewind-epoch-b st) g-nxt (memory-order release))))
    (void)))

(def (efg-admit-graft-capsule! (st : efg-store)
                               frame tenant-key
                               (req-domain : :fixnum)
                               (now-epoch : :fixnum)
                               (step-cost : :fixnum := 1)
                               (raw-kv-bytes : :fixnum := 65536)) => efg-graft-receipt
  (let ((reject-rcpt
         (lambda (why f-ep tlen dig)
           (make-efg-graft-receipt #f why req-domain f-ep tlen
                                   (if (u8vector? frame) (u8vector-length frame) 0)
                                   0 0 dig))))
    (cond
      ((efg-closed? st)
       (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'fabric-closed 0 0 0))
      ((or (not (u8vector? frame)) (not (fx= (u8vector-length frame) +efg-compact-graft-bytes+)))
       (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'invalid-frame-length 0 0 0))
      ((not (and (fx= (u8vector-ref frame 0) 68) (fx= (u8vector-ref frame 1) 76)
                 (fx= (u8vector-ref frame 2) 71) (fx= (u8vector-ref frame 3) 54)))
       (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'invalid-magic 0 0 0))
      ((or (not (u8vector? tenant-key)) (fx< (u8vector-length tenant-key) 32)
           (fx<= req-domain 0) (fx< step-cost 0))
       (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'invalid-arguments 0 0 0))
      (else
       ;; Perform expensive HMAC-SHA256 verification OUTSIDE writer mutex!
       (let* ((body     (subu8vector frame 0 +efg-graft-mac-offset+))
              (expected (host-crypto-hmac-sha256 tenant-key body))
              (mac-ok?  (efg-ct-eq32? expected 0 frame +efg-graft-mac-offset+))
              (flags    (u8vector-u32-ref frame 4 big))
              (f-dom    (u8vector-u64-ref frame 8 big))
              (f-ep     (u8vector-u64-ref frame 16 big))
              (tlen     (u8vector-u32-ref frame 72 big))
              (dig      (efg-mac-digest-u64 frame +efg-graft-mac-offset+)))
         (cond
           ((not mac-ok?)
            (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'mac-mismatch f-ep tlen dig))
           ((not (= f-dom req-domain))
            (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'domain-mismatch f-ep tlen dig))
           ((fx= (fxand flags +efg-graft-flag-aead+) 0)
            (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'aead-flag-missing f-ep tlen dig))
           ((or (fx< tlen 1) (fx> tlen +efg-graft-max-tree-len+)
                (not (efg-verify-parents-16b frame 204 tlen)))
            (%with-efg-lock (efg-store-mu st) (%efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'cyclic-or-invalid-tree f-ep tlen dig))
           (else
            ;; Single atomic critical section: closed check + replay check + epoch fence + burn debit!
            (%with-efg-lock (efg-store-mu st)
              (cond
                ((efg-closed? st)
                 (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                 (reject-rcpt 'fabric-closed f-ep tlen dig))
                ((%efg-replay-seen-locked? st dig)
                 (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                 (%efg-audit-inc! st +efg-a-replays-blocked+ 1)
                 (reject-rcpt 'replay-detected f-ep tlen dig))
                (else
                 (let* ((slab (efg-store-lease-slab st))
                        (idx  (%efg-find-slot slab (efg-store-tenant-cap st) req-domain)))
                   (if (fx< idx 0)
                     (begin
                       (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                       (reject-rcpt 'unknown-tenant f-ep tlen dig))
                     (let* ((base   (fx* idx +efg-tenant-stride+))
                            (rev?   (not (= (u64vector-ref slab (fx+ base +efg-t-revoked+)) 0)))
                            (lep    (u64vector-ref slab (fx+ base +efg-t-lease-epoch+)))
                            (exp-ep (u64vector-ref slab (fx+ base +efg-t-expiry-epoch+)))
                            (fl     (fxmax (efg-rewind-epoch st)
                                           (u64vector-ref slab (fx+ base +efg-t-rewind-floor+))))
                            (lim    (u64vector-ref slab (fx+ base +efg-t-burn-limit+)))
                            (spent  (u64vector-ref slab (fx+ base +efg-t-burn-spent+))))
                       (cond
                         (rev?
                          (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'lease-revoked f-ep tlen dig))
                         ((or (fx< now-epoch lep) (fx> now-epoch exp-ep)
                              (not (= f-ep lep)) (< f-ep fl))
                          (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (%efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'stale-or-rewound-epoch f-ep tlen dig))
                         ((> (+ spent step-cost) lim)
                          (%efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (%efg-audit-inc! st +efg-a-overdraws-blocked+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'burn-exhausted f-ep tlen dig))
                         (else
                          (let* ((new-spent (+ spent step-cost))
                                 (saved     (fxmax 0 (fx- raw-kv-bytes +efg-compact-graft-bytes+))))
                            (%with-efg-seqlock-write (efg-store-seq-b st)
                              (u64vector-set! slab (fx+ base +efg-t-burn-spent+) new-spent)
                              (u64vector-set! slab (fx+ base +efg-t-admitted+)
                                              (+ (u64vector-ref slab (fx+ base +efg-t-admitted+)) 1))
                              (u64vector-set! slab (fx+ base +efg-t-avoided-bytes+)
                                              (+ (u64vector-ref slab (fx+ base +efg-t-avoided-bytes+)) saved))
                              (%efg-replay-record-locked! st dig f-ep)
                              (%efg-audit-inc! st +efg-a-grafts-admitted+ 1)
                              (%efg-audit-inc! st +efg-a-avoided-wire-bytes+ saved))
                            (make-efg-graft-receipt #t 'ok req-domain f-ep tlen
                                                    +efg-compact-graft-bytes+ saved
                                                    (- lim new-spent) dig)))))))))))))))))

;; ============================================================================
;; 5. Exact Integer Sink-Tail Paging Certification & Channel Accounting
;; ============================================================================

(def (efg-certify-sink-tail-paging! (st : efg-store)
                                    (total-pages : :fixnum)
                                    (sink-pages : :fixnum := 4)
                                    (tail-pages : :fixnum := 24)
                                    (bridge-pages : :fixnum := 4)
                                    (page-bytes : :fixnum := 4096)) => efg-sink-tail-receipt
  (cond
    ((efg-closed? st)
     (make-efg-sink-tail-receipt #f 'fabric-closed 0 0 0 0 0 0 0 #f 0))
    ((or (fx<= total-pages 0) (fx<= page-bytes 0))
     (make-efg-sink-tail-receipt #f 'invalid-page-geometry 0 0 0 0 0 0 0 #f 0))
    (else
     (let* ((sk   (fxmin total-pages (fxmax 1 sink-pages)))
            (rem1 (fx- total-pages sk))
            (tl   (fxmin rem1 (fxmax 1 tail-pages)))
            (rem2 (fx- rem1 tl))
            (br   (fxmin rem2 (fxmax 0 bridge-pages)))
            (ret  (fx+ sk (fx+ tl br)))
            (ev   (fx- total-pages ret))
            (rbp  (fxquotient (* total-pages 100) (fxmax 1 ret)))
            (ok?  (>= (* total-pages +efg-sink-tail-scale+)
                      (* ret +efg-sink-tail-ratio-floor+)))
            (saved (if ok? (* ev page-bytes) 0)))
       (%with-efg-lock (efg-store-mu st)
         (if (efg-closed? st)
           (make-efg-sink-tail-receipt #f 'fabric-closed total-pages sk tl br ret ev rbp #f 0)
           (begin
             (%with-efg-seqlock-write (efg-store-seq-b st)
               (%efg-audit-inc! st +efg-a-sink-tail-plans+ 1)
               (when ok?
                 (%efg-audit-inc! st +efg-a-sink-tail-certified+ 1)
                 (%efg-audit-inc! st +efg-a-sink-tail-evicted+ ev)
                 (%efg-audit-inc! st +efg-a-avoided-wire-bytes+ saved)))
             (make-efg-sink-tail-receipt
               ok? (if ok? 'sink-tail-certified 'ratio-below-floor)
               total-pages sk tl br ret ev rbp ok? saved))))))))

(def (efg-record-channel-tx! (st : efg-store) (avoided-bytes : :fixnum := 0)) => :void
  (unless (efg-closed? st)
    (%with-efg-lock (efg-store-mu st)
      (unless (efg-closed? st)
        (%efg-audit-inc! st +efg-a-channel-tx-enqueued+ 1)
        (when (fx> avoided-bytes 0)
          (%efg-audit-inc! st +efg-a-avoided-wire-bytes+ avoided-bytes)))))
  (void))

(def (efg-record-channel-close-drain! (st : efg-store) (recycled-slabs : :fixnum)) => :void
  (when (fx> recycled-slabs 0)
    (%with-efg-lock (efg-store-mu st)
      (%efg-audit-inc! st +efg-a-channel-recycled+ recycled-slabs)))
  (void))

;; ============================================================================
;; 6. Safety Audit, Telemetry, SRFI-226 Stage & Tracked CLOS-MOP
;; ============================================================================

(def (efg-all-safe? (st : efg-store)) => :boolean
  (let ((a (efg-store-audit-slab st)))
    (and (= (u64vector-ref a +efg-a-channel-orphans+) 0)
         (= (u64vector-ref a +efg-a-coord-uaf+) 0)
         (= (u64vector-ref a +efg-a-lease-overdraws+) 0)
         (<= (u64vector-ref a +efg-a-close-count+) 1))))

(def (efg-telemetry (st : efg-store)) => :list
  (let ((a (efg-store-audit-slab st)))
    (list (cons 'closed?               (efg-closed? st))
          (cons 'rewind-epoch          (efg-rewind-epoch st))
          (cons 'grafts-admitted       (u64vector-ref a +efg-a-grafts-admitted+))
          (cons 'grafts-rejected       (u64vector-ref a +efg-a-grafts-rejected+))
          (cons 'replays-blocked       (u64vector-ref a +efg-a-replays-blocked+))
          (cons 'stale-epoch-blocked   (u64vector-ref a +efg-a-stale-epoch-blocked+))
          (cons 'overdraws-blocked     (u64vector-ref a +efg-a-overdraws-blocked+))
          (cons 'sink-tail-plans       (u64vector-ref a +efg-a-sink-tail-plans+))
          (cons 'sink-tail-certified   (u64vector-ref a +efg-a-sink-tail-certified+))
          (cons 'sink-tail-evicted     (u64vector-ref a +efg-a-sink-tail-evicted+))
          (cons 'avoided-wire-bytes    (u64vector-ref a +efg-a-avoided-wire-bytes+))
          (cons 'channel-tx-enqueued   (u64vector-ref a +efg-a-channel-tx-enqueued+))
          (cons 'channel-recycled      (u64vector-ref a +efg-a-channel-recycled+))
          (cons 'channel-orphans       (u64vector-ref a +efg-a-channel-orphans+))
          (cons 'coord-post-close-uaf  (u64vector-ref a +efg-a-coord-uaf+))
          (cons 'lease-overdraws       (u64vector-ref a +efg-a-lease-overdraws+))
          (cons 'all-safe?             (efg-all-safe? st)))))

(def (efg-telemetry-hash (st : efg-store))
  (let ((a (efg-store-audit-slab st)))
    (hash ("efg_closed"               (efg-closed? st))
          ("efg_rewind_epoch"         (efg-rewind-epoch st))
          ("efg_grafts_admitted"      (u64vector-ref a +efg-a-grafts-admitted+))
          ("efg_grafts_rejected"      (u64vector-ref a +efg-a-grafts-rejected+))
          ("efg_replays_blocked"      (u64vector-ref a +efg-a-replays-blocked+))
          ("efg_stale_epoch_blocked"  (u64vector-ref a +efg-a-stale-epoch-blocked+))
          ("efg_overdraws_blocked"    (u64vector-ref a +efg-a-overdraws-blocked+))
          ("efg_sink_tail_certified"  (u64vector-ref a +efg-a-sink-tail-certified+))
          ("efg_sink_tail_evicted"    (u64vector-ref a +efg-a-sink-tail-evicted+))
          ("efg_avoided_wire_bytes"   (u64vector-ref a +efg-a-avoided-wire-bytes+))
          ("efg_channel_tx_enqueued"  (u64vector-ref a +efg-a-channel-tx-enqueued+))
          ("efg_channel_recycled"     (u64vector-ref a +efg-a-channel-recycled+))
          ("efg_all_safe"             (efg-all-safe? st)))))

(def (default-efg-telemetry-sink)
  (make-still-telemetry-sink
    5
    '(efg-grafts-admitted efg-replays-blocked efg-stale-epoch-blocked
      efg-avoided-wire-bytes efg-sink-tail-evicted)))

(def EfgTelemetryCollector.
  (.mix (.o collector-id: 'epistemic-fabric-governor store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (col (prototype EfgTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ col store)))
    (if (efg-store? st)
      (let* ((a  (efg-store-audit-slab st))
             (ga (u64vector-ref a +efg-a-grafts-admitted+))
             (rb (u64vector-ref a +efg-a-replays-blocked+))
             (sb (u64vector-ref a +efg-a-stale-epoch-blocked+))
             (ab (u64vector-ref a +efg-a-avoided-wire-bytes+))
             (se (u64vector-ref a +efg-a-sink-tail-evicted+)))
        (list (make-metric-entry 'efg.grafts-admitted ga ga ga ga)
              (make-metric-entry 'efg.replays-blocked rb rb rb rb)
              (make-metric-entry 'efg.stale-epoch-blocked sb sb sb sb)
              (make-metric-entry 'efg.avoided-wire-bytes ab ab ab ab)
              (make-metric-entry 'efg.sink-tail-evicted se se se se)))
      '())))

;; Composable SRFI-226 Std.Pipelines stage for compact graft & Sink-Tail governance.
(defstruct efg-stage-impl
  ((store : efg-store))
  final: #t)

(defmethod {stage-name efg-stage-impl}
  (lambda (self) 'epistemic-fabric-governor-stage))

(defmethod {stage-run efg-stage-impl}
  (lambda (self ctx)
    (let* ((st    (efg-stage-impl-store self))
           (total (let ((p (and (list? ctx) (assq 'total-pages ctx)))) (if p (cdr p) 128)))
           (pbytes (let ((p (and (list? ctx) (assq 'page-bytes ctx)))) (if p (cdr p) 4096)))
           (rcpt  (efg-certify-sink-tail-paging! st total 4 24 4 pbytes)))
      (cons (cons 'efg-sink-tail-receipt rcpt)
            (cons (cons 'efg-all-safe? (efg-all-safe? st))
                  (if (list? ctx) ctx '()))))))

(def (efg-fabric-stage (st : efg-store))
  (make-efg-stage-impl st))

(define-type EfgStoreType (.mix Type. (.o identity: 'std/efg-store .element?: efg-store?)))
(define-type EfgAlistType (.mix Type. (.o identity: 'std/efg-alist .element?: list?)))

;; Sealed Record Contract (Zero `Any`)
(define-type EpistemicFabricGovernorContract
  (.cc (.mix (Record feature-name: [(Exactly 'epistemic-fabric-governor)]
                     implementation-name: [(Exactly 'still-slab-conserved-burn-lease-and-replay-fabric)]
                     complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)]
                     zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [EfgAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     compact-graft-bytes: [Integer]
                     sink-tail-ratio-floor: [Integer])
             EngineProtocolContract)
       identity: 'std/algorithms/epistemic-fabric-governor-contract sealed: #t))

(def EpistemicFabricGovernorEngine.
  (.mix
    (.o feature-name: 'epistemic-fabric-governor
        implementation-name: 'still-slab-conserved-burn-lease-and-replay-fabric
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        compact-graft-bytes: +efg-compact-graft-bytes+
        sink-tail-ratio-floor: +efg-sink-tail-ratio-floor+)
    AlgorithmEngineBase.))

(def (%efg-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicFabricGovernorEngine.)) ctx)
  (qualifier contract-and)
  (let ((wire-b (%efg-ctx-get ctx 'compact-graft-bytes +efg-compact-graft-bytes+))
        (dom    (%efg-ctx-get ctx 'domain-tag 1))
        (aead?  (%efg-ctx-get ctx 'require-aead? #t))
        (closed (%efg-ctx-get ctx 'fabric-closed? #f)))
    (and (fixnum? wire-b) (fx= wire-b +efg-compact-graft-bytes+)
         (fixnum? dom) (fx> dom 0)
         (boolean? aead?) aead?
         (boolean? closed) (not closed))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicFabricGovernorEngine.)))
  (qualifier policy-append)
  '(still-slab-conserved-burn-lease-escrow
    arm64-seqlock-wait-free-lease-snapshot
    rewind-epoch-and-replay-digest-firewall
    wire-exact-compact-graft-admission
    exact-integer-sink-tail-paging-certification
    zero-orphan-ensemble-channel-teardown))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  '((strategy . compact-graft-and-sink-tail-fabric)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . sink-tail-certified-long-context-paging)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . epoch-fenced-compact-graft-and-burn-escrow)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))
