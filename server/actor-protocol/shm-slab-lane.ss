;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Same-Host Zero-Copy POSIX `mmap`/SHM Off-Heap Slab Lane
;;; (`server/actor-protocol/shm-slab-lane.ss`, Lever H5).
;;;
;;; Combines `csrc/core/shm_slab_ring.c` (via minimal domain FFI `csrc/ffi-shm.ss`)
;;; with Bit-30 40-byte `SHM_SLAB_DESC` notification over mTLS (`fast-rpc-codec.ss`),
;;; bypassing Gambit GC heap allocation and AES-GCM payload encryption for
;;; same-host multi-process disaggregated P/D KV handoff (`> 20-100+ GB/s`).
;;; Grounded in `ActorFastRpcAndShmArenaSafety.lean` (Thms 5-9) and CBMC 6.11.0.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-codec
        :tao3k/kontinuum/server/actor-protocol/ensemble-host)

(export +shm-state-free+
        +shm-state-writing+
        +shm-state-sealed+
        +shm-state-retired+
        +shm-unpin-only+
        +shm-unpin-retire+
        +shm-unpin-recycle+
        shm-slab-ring
        shm-slab-ring?
        shm-slab-ring-path
        shm-slab-ring-region-id
        shm-slab-ring-n-slots
        shm-slab-ring-slot-bytes
        open-shm-slab-ring!
        close-shm-slab-ring!
        shm-ring-slot-file-offset
        shm-ring-slot-ptr-addr
        shm-ring-slot-word-parts
        shm-ring-acquire-write!
        shm-ring-abort-write!
        shm-ring-publish-bytes!
        shm-ring-publish-pattern!
        shm-ring-publish-and-notify!
        shm-ring-publish-pattern-and-notify!
        shm-ring-seal-raw-and-notify!
        shm-ring-try-pin!
        shm-ring-unpin!
        shm-ring-try-recycle!
        shm-ring-reclaim-unpinned!
        shm-ring-verify-fnv64?
        shm-ring-read-copy!
        shm-ring-with-pinned-desc
        shm-ring-fnv64-u8
        shm-ring-stats)

(def +shm-state-free+    0)
(def +shm-state-writing+ 1)
(def +shm-state-sealed+  2)
(def +shm-state-retired+ 3)

(def +shm-unpin-only+    0)
(def +shm-unpin-retire+  1)
(def +shm-unpin-recycle+ 2)

(defstruct shm-slab-ring
  ((ptr        : :t)
   (path       : :string)
   (region-id  : :fixnum)
   (n-slots    : :fixnum)
   (slot-bytes : :fixnum)
   (owner?     : :boolean)
   (closed-b   : :t))
  final: #t)

(def (%assert-open-ring (r : shm-slab-ring))
  (when (fx= (atomic-fxbox-ref r.closed-b (memory-order acquire)) 1)
    (error "shm-slab-ring already closed" r.path))
  r.ptr)

(def (open-shm-slab-ring! (path : :string)
                          region-id: (region-id : :fixnum := 1)
                          n-slots: (n-slots : :fixnum := 256)
                          slot-bytes: (slot-bytes : :fixnum := 65536)
                          create?: (create? : :boolean := #t))
  => shm-slab-ring
  (let ((ptr (if create?
               (c-kont-shm-ring-create path region-id n-slots slot-bytes)
               (c-kont-shm-ring-open path))))
    (unless ptr
      (error (if create? "kont_shm_ring_create failed" "kont_shm_ring_open failed")
             path region-id n-slots slot-bytes))
    (make-shm-slab-ring ptr path
                        (:- (c-kont-shm-ring-region-id ptr) :fixnum)
                        (:- (c-kont-shm-ring-n-slots ptr) :fixnum)
                        (:- (c-kont-shm-ring-slot-bytes ptr) :fixnum)
                        create?
                        (make-atomic-fxbox 0))))

(def (close-shm-slab-ring! (r : shm-slab-ring)
                           unlink?: (unlink? : :boolean := #f)) => :void
  (when (fx= (atomic-fxbox-swap! r.closed-b 1 (memory-order acquire-release)) 0)
    (c-kont-shm-ring-close r.ptr (if unlink? 1 0)))
  (void))

(def (shm-ring-slot-file-offset (r : shm-slab-ring) (slot-idx : :fixnum))
  (c-kont-shm-ring-slot-file-offset (%assert-open-ring r) slot-idx))

(def (shm-ring-slot-ptr-addr (r : shm-slab-ring) (slot-idx : :fixnum))
  (c-kont-shm-ring-slot-ptr-addr (%assert-open-ring r) slot-idx))

(def (shm-ring-slot-word-parts (r : shm-slab-ring) (slot-idx : :fixnum))
  (let ((w (c-kont-shm-ring-slot-word (%assert-open-ring r) slot-idx)))
    (values (:- (bitwise-and (arithmetic-shift w -62) #x3) :fixnum)
            (:- (bitwise-and (arithmetic-shift w -48) #x3fff) :fixnum)
            (bitwise-and w #xffffffffffff))))

(def (shm-ring-acquire-write! (r : shm-slab-ring) (scratch2 :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch2 (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 1)
      (values (:- (u64vector-ref out 0) :fixnum) (u64vector-ref out 1))
      (values #f 0))))

(def (shm-ring-abort-write! (r : shm-slab-ring) (slot-idx : :fixnum) epoch) => :boolean
  (fx= (c-kont-shm-ring-abort-write (%assert-open-ring r) slot-idx epoch) 1))

(def (shm-ring-publish-bytes! (r : shm-slab-ring) (src : :u8vector)
                              stream-id: (stream-id : :fixnum := 0)
                              block-idx: (block-idx : :fixnum := 0)
                              len: (len : :fixnum := -1)
                              audit-0ulp?: (audit-0ulp? : :boolean := #t)
                              scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (n   (if (fx< len 0) (u8vector-length src) len))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 0)
      #f
      (let ((sl (:- (u64vector-ref out 0) :fixnum))
            (ep (u64vector-ref out 1)))
        (if (fx= (c-kont-shm-ring-write-seal ptr sl ep src n stream-id block-idx
                                             (if audit-0ulp? 1 0) out) 1)
          (vector ep r.region-id sl 0 n (u64vector-ref out 0) stream-id block-idx)
          (begin
            (c-kont-shm-ring-abort-write ptr sl ep)
            #f))))))

;; Zero-Scheme-copy off-heap producer: fills pattern straight inside `MAP_SHARED` page.
(def (shm-ring-publish-pattern! (r : shm-slab-ring) (seed-byte : :fixnum) (len : :fixnum)
                                stream-id: (stream-id : :fixnum := 0)
                                block-idx: (block-idx : :fixnum := 0)
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-acquire-write ptr out) 0)
      #f
      (let ((sl (:- (u64vector-ref out 0) :fixnum))
            (ep (u64vector-ref out 1)))
        (if (fx= (c-kont-shm-ring-fill-seal ptr sl ep seed-byte len stream-id block-idx
                                            (if audit-0ulp? 1 0) out) 1)
          (vector ep r.region-id sl 0 len (u64vector-ref out 0) stream-id block-idx)
          (begin
            (c-kont-shm-ring-abort-write ptr sl ep)
            #f))))))

(def (%notify-desc! (ehost : ensemble-actor-host) (peer-did : :string)
                    (actor-name : :string) (desc : :vector) (seqno : :fixnum))
  (let ((item (encode-fast-rpc-shm-desc
                actor-name
                (shm-desc-epoch desc) (shm-desc-region-id desc)
                (shm-desc-slot-idx desc) (shm-desc-byte-off desc)
                (shm-desc-byte-len desc) (shm-desc-fnv64 desc)
                (shm-desc-stream-id desc) (shm-desc-block-idx desc)
                seqno +frpc-flag-oneway+)))
    (ensemble-host-send-fast-rpc! ehost peer-did item)
    desc))

(def (shm-ring-publish-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                   (peer-did : :string) (actor-name : :string)
                                   (src : :u8vector)
                                   stream-id: (stream-id : :fixnum := 0)
                                   block-idx: (block-idx : :fixnum := 0)
                                   len: (len : :fixnum := -1)
                                   audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                   seqno: (seqno : :fixnum := 0)
                                   scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-bytes! r src stream-id: stream-id block-idx: block-idx
                                       len: len audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

(def (shm-ring-publish-pattern-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                           (peer-did : :string) (actor-name : :string)
                                           (seed-byte : :fixnum) (len : :fixnum)
                                           stream-id: (stream-id : :fixnum := 0)
                                           block-idx: (block-idx : :fixnum := 0)
                                           audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                           seqno: (seqno : :fixnum := 0)
                                           scratch: (scratch :? :t := #f))
  (let ((desc (shm-ring-publish-pattern! r seed-byte len stream-id: stream-id block-idx: block-idx
                                         audit-0ulp?: audit-0ulp? scratch: scratch)))
    (and desc (%notify-desc! ehost peer-did actor-name (:- desc :vector) seqno))))

;; Seal an already-populated off-heap `MAP_SHARED` slot (zero byte copy: e.g. written
;; in-place by C11 KV arena / Metal DMA) and send its 40B Bit-30 descriptor over mTLS.
(def (shm-ring-seal-raw-and-notify! (r : shm-slab-ring) (ehost : ensemble-actor-host)
                                    (peer-did : :string) (actor-name : :string)
                                    (slot-idx : :fixnum) epoch (len : :fixnum)
                                    stream-id: (stream-id : :fixnum := 0)
                                    block-idx: (block-idx : :fixnum := 0)
                                    audit-0ulp?: (audit-0ulp? : :boolean := #f)
                                    seqno: (seqno : :fixnum := 0)
                                    scratch: (scratch :? :t := #f))
  (let* ((ptr (%assert-open-ring r))
         (out (or scratch (make-u64vector 2))))
    (if (fx= (c-kont-shm-ring-seal-raw ptr slot-idx epoch len stream-id block-idx
                                       (if audit-0ulp? 1 0) out) 1)
      (%notify-desc! ehost peer-did actor-name
                     (vector epoch r.region-id slot-idx 0 len (u64vector-ref out 0) stream-id block-idx)
                     seqno)
      (begin (c-kont-shm-ring-abort-write ptr slot-idx epoch) #f))))

(def (shm-ring-try-pin! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch) => :boolean
  (fx= (c-kont-shm-ring-try-pin (%assert-open-ring r) slot-idx want-epoch) 1))

(def (shm-ring-unpin! (r : shm-slab-ring) (slot-idx : :fixnum)
                      (mode : :fixnum := +shm-unpin-only+)) => :boolean
  (fx= (c-kont-shm-ring-unpin (%assert-open-ring r) slot-idx mode) 1))

(def (shm-ring-try-recycle! (r : shm-slab-ring) (slot-idx : :fixnum)) => :boolean
  (fx= (c-kont-shm-ring-try-recycle (%assert-open-ring r) slot-idx) 1))

(def (shm-ring-reclaim-unpinned! (r : shm-slab-ring)) => :fixnum
  (:- (c-kont-shm-ring-reclaim-unpinned (%assert-open-ring r)) :fixnum))

(def (shm-ring-verify-fnv64? (r : shm-slab-ring) (slot-idx : :fixnum)
                             want-epoch want-fnv64
                             (require-0ulp? : :boolean := #t)) => :boolean
  (fx= (c-kont-shm-ring-verify-fnv64 (%assert-open-ring r) slot-idx want-epoch
                                     want-fnv64 (if require-0ulp? 1 0)) 1))

(def (shm-ring-read-copy! (r : shm-slab-ring) (slot-idx : :fixnum) want-epoch
                          (dst : :u8vector) (max-len : :fixnum := -1)) => :fixnum
  (let ((cap (if (fx< max-len 0) (u8vector-length dst) max-len)))
    (:- (c-kont-shm-ring-read-copy (%assert-open-ring r) slot-idx want-epoch dst cap) :fixnum)))

;; Scoped consumer pin helper: validates region-id, pins with exact 48-bit epoch
;; (No-ABA), optionally verifies `FNV-64` in C off-heap (`Audit0ULP`), executes
;; `(thunk r slot-idx epoch byte-len)`, and guarantees unpin/recycle via `dynamic-wind`.
(def (shm-ring-with-pinned-desc (r : shm-slab-ring) (desc : :vector) thunk
                                audit-0ulp?: (audit-0ulp? : :boolean := #t)
                                auto-recycle?: (auto-recycle? : :boolean := #t))
  (let ((rid  (shm-desc-region-id desc))
        (sl   (shm-desc-slot-idx desc))
        (ep   (shm-desc-epoch desc))
        (blen (shm-desc-byte-len desc))
        (dig  (shm-desc-fnv64 desc)))
    (cond
     ((not (fx= rid r.region-id)) (values #f 'region-mismatch))
     ((not (shm-ring-try-pin! r sl ep)) (values #f 'stale-or-unsealed))
     (else
      (let ((unpin-mode (if auto-recycle? +shm-unpin-recycle+ +shm-unpin-only+)))
        (dynamic-wind void
          (lambda ()
            (if (and audit-0ulp? (not (shm-ring-verify-fnv64? r sl ep dig #t)))
              (values #f 'digest-mismatch)
              (values #t (thunk r sl ep blen))))
          (lambda () (shm-ring-unpin! r sl unpin-mode))))))))

(def (shm-ring-fnv64-u8 (src : :u8vector) (len : :fixnum := -1))
  (c-kont-shm-fnv64-u8 src (if (fx< len 0) (u8vector-length src) len)))

(def (shm-ring-stats (r : shm-slab-ring)) => :list
  (let ((out (make-u64vector 6)))
    (c-kont-shm-ring-stats (%assert-open-ring r) out)
    `((region-id . ,r.region-id)
      (n-slots . ,(u64vector-ref out 0))
      (slot-bytes . ,(u64vector-ref out 1))
      (published . ,(u64vector-ref out 2))
      (recycled . ,(u64vector-ref out 3))
      (active-sealed . ,(u64vector-ref out 4))
      (total-pins . ,(u64vector-ref out 5)))))
