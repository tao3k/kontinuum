;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(epistemic-plane +bucket-zero-gossip)` (`48.04`).
;;;
;;; Strictly in `server/epistemic-plane/` (zero gossip protocol bloat in `std/`):
;;;   - Projects Super-Byzantine CRDT bitset deltas into Bucket-0 4 KiB fixed
;;;     staging frames (`<= 4032 B` payload, 64B `KWAV` header).
;;;   - Enforces Law-3 Fail-Closed ingress firewall (`magic == KWAV`, FNV-1a-64,
;;;     `risk_lcb_mnats <= 105`, 100% `peer-votes` ignored) BEFORE touching Plane A.
;;;   - Monotonic lock-free bitwise-OR join into the local `u32vector` CRDT state
;;;     (idempotent, commutative, associative; zero consensus rounds).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+
                 +staging-kind-probe-256b+
                 +staging-law3-risk-cap-mnats+
                 staging-bucket-frame-bytes
                 staging-bucket-max-payload
                 staging-compute-payload-fnv64
                 staging-pack-capsule-header!
                 staging-unpack-capsule-header
                 staging-verify-capsule-frame
                 staging-capsule-hdr
                 staging-capsule-hdr-bucket-class
                 staging-capsule-hdr-payload-bytes))

(export
  +b0-gossip-wire-version+
  +b0-gossip-hdr-bytes+
  +b0-gossip-max-words+
  (struct-out bucket-zero-gossip-state)
  create-bucket-zero-gossip-state
  bucket-zero-advance-revocation-epoch!
  bucket-zero-pack-crdt-frame!
  bucket-zero-admit-crdt-frame!
  bucket-zero-gossip-stats
  BucketZeroGossipExports
  EnableBucketZeroGossip)

(def +b0-gossip-wire-version+ 1)
(def +b0-gossip-hdr-bytes+    16)  ; version(4) + rev-epoch(4) + word-count(4) + votes-ignored(4)
(def +b0-gossip-max-words+    512) ; 512 x 4 B = 2048 B (+ 16 B = 2064 B <= 4032 B Bucket-0 cap)

(defstruct bucket-zero-gossip-state
  ((bitset-u32       : :u32vector)  ; `##still-copy` local CRDT bitset (Plane A)
   (word-count       : :fixnum)
   (rev-epoch-af     : AtomicFxBox)
   (admitted-af      : AtomicFxBox)
   (rejected-law3-af : AtomicFxBox)
   (rejected-bad-af  : AtomicFxBox)
   (votes-ignored-af : AtomicFxBox))
  id: tao3k/kontinuum#bucket-zero-gossip-state
  final: #t)

(def (create-bucket-zero-gossip-state (word-count : :fixnum := 64)
                                      (initial-epoch : :fixnum := 1))
  => bucket-zero-gossip-state
  (unless (and (fx> word-count 0) (fx<= word-count +b0-gossip-max-words+))
    (error "bucket-zero-gossip word-count out of bounds" word-count))
  (make-bucket-zero-gossip-state
    (##still-copy (make-u32vector word-count 0))
    word-count
    (make-atomic-fxbox initial-epoch)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (bucket-zero-advance-revocation-epoch!
       (st : bucket-zero-gossip-state)
       (new-epoch : :fixnum)) => :fixnum
  (using (s st :- bucket-zero-gossip-state)
    (let lp ()
      (let ((cur (atomic-fxbox-ref s.rev-epoch-af (memory-order acquire))))
        (if (fx<= new-epoch cur)
          cur
          (if (fx= (atomic-fxbox-compare-and-swap!
                     s.rev-epoch-af cur new-epoch (memory-order acquire-release))
                   cur)
            new-epoch
            (lp)))))))

;; Pack local CRDT bitset snapshot into a 4 KiB Bucket-0 staging frame (`out-u8[base..base+4095]`).
(def (bucket-zero-pack-crdt-frame!
       (out-u8 : :u8vector) (base : :fixnum)
       (bitset : :u32vector) (word-count : :fixnum)
       (rev-epoch : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer)
       (risk-mnats : :integer)
       (peer-votes-field : :fixnum := 0)
       (merkle-spine-lo : :integer := 0)
       (merkle-dirty-lo : :integer := 0)) => :fixnum
  (let* ((pay-len (fx+ +b0-gossip-hdr-bytes+ (fx* word-count 4)))
         (pay-off (fx+ base +staging-envelope-bytes+)))
    (if (or (fx<= word-count 0)
            (fx> word-count +b0-gossip-max-words+)
            (fx> word-count (u32vector-length bitset))
            (fx> pay-len (staging-bucket-max-payload 0))
            (fx> (fx+ base (staging-bucket-frame-bytes 0)) (u8vector-length out-u8)))
      -1
      (begin
        (u8-put-u32-le! out-u8 pay-off +b0-gossip-wire-version+)
        (u8-put-u32-le! out-u8 (fx+ pay-off 4) (bitwise-and rev-epoch #xFFFFFFFF))
        (u8-put-u32-le! out-u8 (fx+ pay-off 8) word-count)
        (u8-put-u32-le! out-u8 (fx+ pay-off 12) (bitwise-and peer-votes-field #xFFFFFFFF))
        (let lp ((i 0))
          (when (fx< i word-count)
            (u8-put-u32-le! out-u8 (fx+ pay-off +b0-gossip-hdr-bytes+ (fx* i 4))
                            (u32vector-ref bitset i))
            (lp (fx+ i 1))))
        (let ((fnv (staging-compute-payload-fnv64 out-u8 pay-off pay-len)))
          (if (staging-pack-capsule-header!
                out-u8 base 0 +staging-kind-probe-256b+ peer-slot pay-len
                ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv 0)
            pay-len
            -1))))))

;; Fail-Closed Law-3 ingress admission & monotonic CRDT bitwise-OR join.
;; Guarantees 0 bytes touched in `st.bitset-u32` on any rejection.
(def (bucket-zero-admit-crdt-frame!
       (st : bucket-zero-gossip-state)
       (frame-u8 : :u8vector) (base : :fixnum)
       (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)) => :symbol
  (using (s st :- bucket-zero-gossip-state)
    (let ((vrc (staging-verify-capsule-frame frame-u8 base risk-cap-mnats)))
      (cond
        ((eq? vrc 'law3-risk-exceeded)
         (atomic-fxbox-fetch-add! s.rejected-law3-af 1 (memory-order relaxed))
         'law3-risk-exceeded)
        ((not (eq? vrc 'ok))
         (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
         vrc)
        (else
         (let ((hdr (staging-unpack-capsule-header frame-u8 base)))
           (if (or (not hdr)
                   (not (fx= (staging-capsule-hdr-bucket-class hdr) 0)))
             (begin
               (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
               'wrong-bucket-class)
             (let* ((pay-off (fx+ base +staging-envelope-bytes+))
                    (pay-len (staging-capsule-hdr-payload-bytes hdr)))
               (if (fx< pay-len +b0-gossip-hdr-bytes+)
                 (begin
                   (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
                   'truncated-gossip)
                 (let* ((ver     (u8-ref-u32-le frame-u8 pay-off))
                        (rem-ep  (u8-ref-u32-le frame-u8 (fx+ pay-off 4)))
                        (wc      (u8-ref-u32-le frame-u8 (fx+ pay-off 8)))
                        (pvotes  (u8-ref-u32-le frame-u8 (fx+ pay-off 12)))
                        (cur-ep  (atomic-fxbox-ref s.rev-epoch-af (memory-order acquire))))
                   (cond
                     ((not (= ver +b0-gossip-wire-version+))
                      (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
                      'bad-gossip-version)
                     ((< rem-ep cur-ep)
                      (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
                      'revoked-epoch)
                     ((or (<= wc 0)
                          (> wc s.word-count)
                          (not (= pay-len (+ +b0-gossip-hdr-bytes+ (* wc 4)))))
                      (atomic-fxbox-fetch-add! s.rejected-bad-af 1 (memory-order relaxed))
                      'bad-word-count)
                     (else
                      ;; Super-Byzantine zero-authority rule: ignore `peer-votes` 100%.
                      (when (> pvotes 0)
                        (atomic-fxbox-fetch-add! s.votes-ignored-af 1 (memory-order relaxed)))
                      ;; Monotonic bitwise-OR CRDT join directly into local Plane A bitset.
                      (let ((bs s.bitset-u32))
                        (let lp ((i 0))
                          (when (fx< i wc)
                            (let ((w (u8-ref-u32-le frame-u8 (fx+ pay-off +b0-gossip-hdr-bytes+ (fx* i 4)))))
                              (u32vector-set! bs i (bitwise-ior (u32vector-ref bs i) w)))
                            (lp (fx+ i 1)))))
                      (atomic-fxbox-fetch-add! s.admitted-af 1 (memory-order release))
                      'admitted))))))))))))

(def (bucket-zero-gossip-stats (st : bucket-zero-gossip-state)) => :list
  (using (s st :- bucket-zero-gossip-state)
    `((word-count . ,s.word-count)
      (revocation-epoch . ,(atomic-fxbox-ref s.rev-epoch-af (memory-order acquire)))
      (admitted . ,(atomic-fxbox-ref s.admitted-af (memory-order acquire)))
      (rejected-law3 . ,(atomic-fxbox-ref s.rejected-law3-af (memory-order acquire)))
      (rejected-bad . ,(atomic-fxbox-ref s.rejected-bad-af (memory-order acquire)))
      (votes-ignored . ,(atomic-fxbox-ref s.votes-ignored-af (memory-order acquire))))))

(def BucketZeroGossipExports
  (.o (feature := 'bucket-zero-gossip)
      (bucket-class := 0)
      (max-payload-bytes := 4032)
      (law3-risk-cap-mnats := +staging-law3-risk-cap-mnats+)
      (bucket-zero-pack-crdt-frame! := bucket-zero-pack-crdt-frame!)
      (bucket-zero-admit-crdt-frame! := bucket-zero-admit-crdt-frame!)
      (bucket-zero-gossip-stats := bucket-zero-gossip-stats)))

(force-object BucketZeroGossipExports)

(def (EnableBucketZeroGossip (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (bucket-zero-gossip := BucketZeroGossipExports))))
    (force-object obj)
    obj))
