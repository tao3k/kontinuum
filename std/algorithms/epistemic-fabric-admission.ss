;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-fabric-admission
;;; Feature:   Epistemic Fabric Governor — Graft Admission, Replay Firewall & Sink-Tail Certifier
;;; Pure-Scheme 284B authenticated graft capsule admission, 256-slot epoch-fenced
;;; MAC digest replay firewall, exact integer Sink-Tail paging certification, and
;;; ensemble channel slab accounting.
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        :std/vector/u8vector
        "epistemic-fabric-codec.ss"
        "epistemic-fabric-store.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-hmac-sha256))

(export
  +efg-sink-tail-scale+
  +efg-sink-tail-ratio-floor+
  (struct-out efg-graft-receipt)
  (struct-out efg-sink-tail-receipt)
  efg-admit-graft-capsule!
  efg-certify-sink-tail-paging!
  efg-record-channel-tx!
  efg-record-channel-close-drain!)

(declare (block) (standard-bindings) (extended-bindings))

(def +efg-sink-tail-scale+       100)
(def +efg-sink-tail-ratio-floor+ 395)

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

;; ============================================================================
;; 1. Zero-Trust 284B Graft Capsule Admission & Replay Firewall
;; ============================================================================

;; Caller holds `efg-store-mu`. Canonicalize 0->1 & fence epoch on ring wrap.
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
       (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'fabric-closed 0 0 0))
      ((or (not (u8vector? frame)) (not (fx= (u8vector-length frame) +efg-compact-graft-bytes+)))
       (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'invalid-frame-length 0 0 0))
      ((not (and (fx= (u8vector-ref frame 0) 68) (fx= (u8vector-ref frame 1) 76)
                 (fx= (u8vector-ref frame 2) 71) (fx= (u8vector-ref frame 3) 54)))
       (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
       (reject-rcpt 'invalid-magic 0 0 0))
      ((or (not (u8vector? tenant-key)) (fx< (u8vector-length tenant-key) 32)
           (fx<= req-domain 0) (fx< step-cost 0))
       (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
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
            (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'mac-mismatch f-ep tlen dig))
           ((not (= f-dom req-domain))
            (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'domain-mismatch f-ep tlen dig))
           ((fx= (fxand flags +efg-graft-flag-aead+) 0)
            (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'aead-flag-missing f-ep tlen dig))
           ((or (fx< tlen 1) (fx> tlen +efg-graft-max-tree-len+)
                (not (efg-verify-parents-16b frame 204 tlen)))
            (with-efg-lock (efg-store-mu st) (efg-audit-inc! st +efg-a-grafts-rejected+ 1))
            (reject-rcpt 'cyclic-or-invalid-tree f-ep tlen dig))
           (else
            ;; Single atomic critical section: closed check + replay check + epoch fence + burn debit!
            (with-efg-lock (efg-store-mu st)
              (cond
                ((efg-closed? st)
                 (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                 (reject-rcpt 'fabric-closed f-ep tlen dig))
                ((%efg-replay-seen-locked? st dig)
                 (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                 (efg-audit-inc! st +efg-a-replays-blocked+ 1)
                 (reject-rcpt 'replay-detected f-ep tlen dig))
                (else
                 (let* ((slab (efg-store-lease-slab st))
                        (idx  (efg-find-slot slab (efg-store-tenant-cap st) req-domain)))
                   (if (fx< idx 0)
                     (begin
                       (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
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
                          (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'lease-revoked f-ep tlen dig))
                         ((or (fx< now-epoch lep) (fx> now-epoch exp-ep)
                              (not (= f-ep lep)) (< f-ep fl))
                          (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (efg-audit-inc! st +efg-a-stale-epoch-blocked+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'stale-or-rewound-epoch f-ep tlen dig))
                         ((> (+ spent step-cost) lim)
                          (efg-audit-inc! st +efg-a-grafts-rejected+ 1)
                          (efg-audit-inc! st +efg-a-overdraws-blocked+ 1)
                          (u64vector-set! slab (fx+ base +efg-t-rejected+)
                                          (+ (u64vector-ref slab (fx+ base +efg-t-rejected+)) 1))
                          (reject-rcpt 'burn-exhausted f-ep tlen dig))
                         (else
                          (let* ((new-spent (+ spent step-cost))
                                 (saved     (fxmax 0 (fx- raw-kv-bytes +efg-compact-graft-bytes+))))
                            (with-efg-seqlock-write (efg-store-seq-b st)
                              (u64vector-set! slab (fx+ base +efg-t-burn-spent+) new-spent)
                              (u64vector-set! slab (fx+ base +efg-t-admitted+)
                                              (+ (u64vector-ref slab (fx+ base +efg-t-admitted+)) 1))
                              (u64vector-set! slab (fx+ base +efg-t-avoided-bytes+)
                                              (+ (u64vector-ref slab (fx+ base +efg-t-avoided-bytes+)) saved))
                              (%efg-replay-record-locked! st dig f-ep)
                              (efg-audit-inc! st +efg-a-grafts-admitted+ 1)
                              (efg-audit-inc! st +efg-a-avoided-wire-bytes+ saved))
                            (make-efg-graft-receipt #t 'ok req-domain f-ep tlen
                                                    +efg-compact-graft-bytes+ saved
                                                    (- lim new-spent) dig)))))))))))))))))

;; ============================================================================
;; 2. Exact Integer Sink-Tail Paging Certification & Channel Accounting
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
       (with-efg-lock (efg-store-mu st)
         (if (efg-closed? st)
           (make-efg-sink-tail-receipt #f 'fabric-closed total-pages sk tl br ret ev rbp #f 0)
           (begin
             (with-efg-seqlock-write (efg-store-seq-b st)
               (efg-audit-inc! st +efg-a-sink-tail-plans+ 1)
               (when ok?
                 (efg-audit-inc! st +efg-a-sink-tail-certified+ 1)
                 (efg-audit-inc! st +efg-a-sink-tail-evicted+ ev)
                 (efg-audit-inc! st +efg-a-avoided-wire-bytes+ saved)))
             (make-efg-sink-tail-receipt
               ok? (if ok? 'sink-tail-certified 'ratio-below-floor)
               total-pages sk tl br ret ev rbp ok? saved))))))))

(def (efg-record-channel-tx! (st : efg-store) (avoided-bytes : :fixnum := 0)) => :void
  (unless (efg-closed? st)
    (with-efg-lock (efg-store-mu st)
      (unless (efg-closed? st)
        (efg-audit-inc! st +efg-a-channel-tx-enqueued+ 1)
        (when (fx> avoided-bytes 0)
          (efg-audit-inc! st +efg-a-avoided-wire-bytes+ avoided-bytes)))))
  (void))

(def (efg-record-channel-close-drain! (st : efg-store) (recycled-slabs : :fixnum)) => :void
  (when (fx> recycled-slabs 0)
    (with-efg-lock (efg-store-mu st)
      (efg-audit-inc! st +efg-a-channel-recycled+ recycled-slabs)))
  (void))
