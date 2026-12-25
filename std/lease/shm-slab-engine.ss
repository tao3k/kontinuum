;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme MAP_SHARED Slab Ring State Machine & Atomic Batch Engine
;;; (Tier-1 SSOT `std/lease/shm-slab-engine.ss`, ADR-0188).
;;;
;;; Zero direct FFI imports: operates over an injected 5-primitive OS `mmap`
;;; descriptor (`shm-mmap-ops`) for cross-process `MAP_SHARED` physical page
;;; visibility and 4096-byte page-aligned virtual addresses. Reuses
;;; `crc32c-4lane-digest64` from `:tao3k/kontinuum/std/ops/hash-ops`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/hash-ops)

(export +shm-state-free+
        +shm-state-writing+
        +shm-state-sealed+
        +shm-state-retired+
        +shm-unpin-only+
        +shm-unpin-retire+
        +shm-unpin-recycle+
        (struct-out shm-mmap-ops)
        (struct-out shm-ring-handle)
        shm-engine-open!
        shm-engine-close!
        shm-engine-region-id
        shm-engine-n-slots
        shm-engine-slot-bytes
        shm-engine-slot-file-offset
        shm-engine-slot-ptr-addr
        shm-engine-slot-word
        shm-engine-acquire-write!
        shm-engine-abort-write!
        shm-engine-write-seal!
        shm-engine-fill-seal!
        shm-engine-seal-raw!
        shm-engine-copy-from-addr-seal!
        shm-engine-copy-to-addr!
        shm-engine-try-pin!
        shm-engine-unpin!
        shm-engine-try-recycle!
        shm-engine-reclaim-unpinned!
        shm-engine-read-copy!
        shm-engine-verify-digest64?
        shm-engine-stats
        shm-engine-seal-raw-batch!
        shm-engine-fill-batch!
        shm-engine-consume-batch!)

(def +shm-ring-magic+        #x4B53484D52494E47)
(def +shm-ring-version+      2)
(def +shm-page-align+        4096)
(def +shm-max-slots+         65536)
(def +shm-max-slot-bytes+    16777216)

(def +shm-state-free+        0)
(def +shm-state-writing+     1)
(def +shm-state-sealed+      2)
(def +shm-state-retired+     3)

(def +shm-max-pins+          16383)
(def +shm-epoch-mask+        #x0000FFFFFFFFFFFF)
(def +shm-flag-has-digest+   1)

(def +shm-unpin-only+        0)
(def +shm-unpin-retire+      1)
(def +shm-unpin-recycle+     2)

(def +shm-hdr-bytes+         64)
(def +shm-slot-bytes-meta+   64)

(def +op-load+               0)
(def +op-store+              1)
(def +op-cas+                2)
(def +op-fetch-add+          3)

(def +dir-to-mmap+           0)
(def +dir-from-mmap+         1)

(defstruct shm-mmap-ops
  ((open-fn     : :t)
   (close-fn    : :t)
   (atomic-fn   : :t)
   (copy-u8-fn  : :t)
   (memcpy-fn   : :t))
  final: #t)

(defstruct shm-ring-handle
  ((ops         : shm-mmap-ops)
   (base-addr   : :t)
   (total-bytes : :t)
   (data-offset : :t)
   (path        : :string)
   (region-id   : :fixnum)
   (n-slots     : :fixnum)
   (slot-bytes  : :fixnum)
   (closed-b    : :t))
  final: #t)

(def (%pack-word (st : :fixnum) (pins : :fixnum) ep)
  (bitwise-ior (arithmetic-shift (fxand st 3) 62)
               (arithmetic-shift (fxand pins +shm-max-pins+) 48)
               (bitwise-and ep +shm-epoch-mask+)))

(def (%word-state w) => :fixnum
  (:- (bitwise-and (arithmetic-shift w -62) 3) :fixnum))

(def (%word-pins w) => :fixnum
  (:- (bitwise-and (arithmetic-shift w -48) +shm-max-pins+) :fixnum))

(def (%word-epoch w)
  (bitwise-and w +shm-epoch-mask+))

(def (%pack-u32-pair (lo : :fixnum) (hi : :fixnum))
  (bitwise-ior (arithmetic-shift (fxand hi #xFFFFFFFF) 32)
               (fxand lo #xFFFFFFFF)))

(def (%u64-lo w) => :fixnum
  (:- (bitwise-and w #xFFFFFFFF) :fixnum))

(def (%u64-hi w) => :fixnum
  (:- (bitwise-and (arithmetic-shift w -32) #xFFFFFFFF) :fixnum))

(def (%slot-meta-off (sl : :fixnum))
  (+ +shm-hdr-bytes+ (* sl +shm-slot-bytes-meta+)))

(def (%slot-data-off (h : shm-ring-handle) (sl : :fixnum))
  (+ h.data-offset (* sl h.slot-bytes)))

(def (%handle-open? (h : shm-ring-handle)) => :boolean
  (fx= (atomic-fxbox-ref h.closed-b (memory-order acquire)) 0))

(def (%copy-ok? r) => :boolean
  (and (fixnum? r) (fx= r 1)))

(def (%memcpy-ok? r) => :boolean
  (or (eq? r #t)
      (eq? r (void))
      (and (fixnum? r) (fx> r 0))))

(def (%load-u64 (h : shm-ring-handle) off)
  ((shm-mmap-ops-atomic-fn h.ops) h.base-addr off +op-load+ 0 0))

(def (%store-u64! (h : shm-ring-handle) off val)
  ((shm-mmap-ops-atomic-fn h.ops) h.base-addr off +op-store+ 0 val))

(def (%cas-u64! (h : shm-ring-handle) off expected desired)
  ((shm-mmap-ops-atomic-fn h.ops) h.base-addr off +op-cas+ expected desired))

(def (%fetch-add-u64! (h : shm-ring-handle) off delta)
  ((shm-mmap-ops-atomic-fn h.ops) h.base-addr off +op-fetch-add+ 0 delta))

(def (%align-up val align)
  (let ((rem (modulo val align)))
    (if (= rem 0) val (+ val (- align rem)))))

(def (shm-engine-open! (ops : shm-mmap-ops) (path : :string)
                       (region-id : :fixnum) (n-slots : :fixnum)
                       (slot-bytes : :fixnum) (create? : :boolean))
  (let ((out (make-u64vector 2 0)))
    (if create?
      (if (or (fx< region-id 0)
              (fx<= n-slots 0) (fx> n-slots +shm-max-slots+)
              (fx<= slot-bytes 0) (fx> slot-bytes +shm-max-slot-bytes+))
        #f
        (let* ((meta (+ +shm-hdr-bytes+ (* n-slots +shm-slot-bytes-meta+)))
               (doff (%align-up meta +shm-page-align+))
               (tot  (+ doff (* n-slots slot-bytes))))
          (if (not (fx= ((shm-mmap-ops-open-fn ops) path tot 1 out) 1))
            #f
            (let* ((base (u64vector-ref out 0))
                   (h (make-shm-ring-handle ops base tot doff path
                                            region-id n-slots slot-bytes
                                            (make-atomic-fxbox 0)))
                   (init-w (%pack-word +shm-state-free+ 0 1)))
              (let lp ((i 0))
                (when (fx< i n-slots)
                  (%store-u64! h (%slot-meta-off i) init-w)
                  (lp (fx+ i 1))))
              (%store-u64! h 8 (%pack-u32-pair +shm-ring-version+ region-id))
              (%store-u64! h 16 (%pack-u32-pair n-slots slot-bytes))
              (%store-u64! h 24 doff)
              (%store-u64! h 32 tot)
              (%store-u64! h 40 0)
              (%store-u64! h 48 0)
              (%store-u64! h 56 0)
              (%store-u64! h 0 +shm-ring-magic+)
              h))))
      (if (not (fx= ((shm-mmap-ops-open-fn ops) path 0 0 out) 1))
        #f
        (let* ((base (u64vector-ref out 0))
               (mapped (u64vector-ref out 1))
               (atom (shm-mmap-ops-atomic-fn ops)))
          (if (< mapped +shm-hdr-bytes+)
            (begin ((shm-mmap-ops-close-fn ops) base mapped path 0) #f)
            (let* ((magic (atom base 0 +op-load+ 0 0))
                   (vr    (atom base 8 +op-load+ 0 0))
                   (ns    (atom base 16 +op-load+ 0 0))
                   (doff  (atom base 24 +op-load+ 0 0))
                   (tot   (atom base 32 +op-load+ 0 0))
                   (ver   (%u64-lo vr))
                   (rid   (%u64-hi vr))
                   (nsl   (%u64-lo ns))
                   (sb    (%u64-hi ns)))
              (let ((min-meta (+ +shm-hdr-bytes+ (* nsl +shm-slot-bytes-meta+))))
                (if (or (not (= magic +shm-ring-magic+))
                        (not (fx= ver +shm-ring-version+))
                        (fx<= nsl 0) (fx> nsl +shm-max-slots+)
                        (fx<= sb 0) (fx> sb +shm-max-slot-bytes+)
                        (< doff min-meta)
                        (> (+ doff (* nsl sb)) mapped)
                        (> tot mapped))
                  (begin ((shm-mmap-ops-close-fn ops) base mapped path 0) #f)
                  (make-shm-ring-handle ops base mapped doff path
                                        rid nsl sb (make-atomic-fxbox 0)))))))))))

(def (shm-engine-close! (h : shm-ring-handle) (unlink? : :boolean)) => :void
  (when (fx= (atomic-fxbox-swap! h.closed-b 1 (memory-order acquire-release)) 0)
    ((shm-mmap-ops-close-fn h.ops) h.base-addr h.total-bytes h.path (if unlink? 1 0)))
  (void))

(def (shm-engine-region-id (h : shm-ring-handle)) => :fixnum h.region-id)
(def (shm-engine-n-slots (h : shm-ring-handle)) => :fixnum h.n-slots)
(def (shm-engine-slot-bytes (h : shm-ring-handle)) => :fixnum h.slot-bytes)

(def (shm-engine-slot-file-offset (h : shm-ring-handle) (sl : :fixnum))
  (if (or (fx< sl 0) (fx>= sl h.n-slots)) 0 (%slot-data-off h sl)))

(def (shm-engine-slot-ptr-addr (h : shm-ring-handle) (sl : :fixnum))
  (if (or (fx< sl 0) (fx>= sl h.n-slots)) 0 (+ h.base-addr (%slot-data-off h sl))))

(def (shm-engine-slot-word (h : shm-ring-handle) (sl : :fixnum))
  (if (or (not (%handle-open? h)) (fx< sl 0) (fx>= sl h.n-slots))
    0
    (%load-u64 h (%slot-meta-off sl))))

(def (shm-engine-acquire-write! (h : shm-ring-handle))
  (if (not (%handle-open? h))
    (values #f 0)
    (let ((start (:- (modulo (%fetch-add-u64! h 40 1) h.n-slots) :fixnum)))
      (let lp ((k 0))
        (if (fx>= k h.n-slots)
          (values #f 0)
          (let* ((sl (fxremainder (fx+ start k) h.n-slots))
                 (off (%slot-meta-off sl))
                 (w (%load-u64 h off))
                 (st (%word-state w))
                 (pins (%word-pins w))
                 (ep (%word-epoch w)))
            (if (and (fx= st +shm-state-free+) (fx= pins 0))
              (let* ((want (%pack-word +shm-state-writing+ 0 ep))
                     (prev (%cas-u64! h off w want)))
                (if (= prev w)
                  (values sl ep)
                  (lp (fx+ k 1))))
              (lp (fx+ k 1)))))))))

(def (shm-engine-abort-write! (h : shm-ring-handle) (sl : :fixnum) ep) => :boolean
  (if (or (not (%handle-open? h)) (fx< sl 0) (fx>= sl h.n-slots))
    #f
    (let* ((off (%slot-meta-off sl))
           (exp (%pack-word +shm-state-writing+ 0 ep))
           (des (%pack-word +shm-state-free+ 0 ep)))
      (= (%cas-u64! h off exp des) exp))))

(def (%seal-slot! (h : shm-ring-handle) (sl : :fixnum) ep (len : :fixnum)
                  (stream-id : :fixnum) (block-idx : :fixnum)
                  (has-dig? : :boolean) dig) => :boolean
  (let* ((off (%slot-meta-off sl))
         (exp (%pack-word +shm-state-writing+ 0 ep))
         (des (%pack-word +shm-state-sealed+ 0 ep)))
    (if (not (= (%load-u64 h off) exp))
      #f
      (begin
        (%store-u64! h (+ off 8) (%pack-u32-pair len stream-id))
        (%store-u64! h (+ off 16) (%pack-u32-pair block-idx (if has-dig? +shm-flag-has-digest+ 0)))
        (%store-u64! h (+ off 24) dig)
        (if (= (%cas-u64! h off exp des) exp)
          (begin
            (%fetch-add-u64! h 48 1)
            #t)
          #f)))))

(def (shm-engine-write-seal! (h : shm-ring-handle) (sl : :fixnum) ep
                             (src : :u8vector) (len : :fixnum)
                             (stream-id : :fixnum) (block-idx : :fixnum)
                             (audit? : :boolean))
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots)
          (fx< len 0) (fx> len h.slot-bytes) (fx> len (u8vector-length src)))
    #f
    (let ((exp (%pack-word +shm-state-writing+ 0 ep)))
      (if (not (= (%load-u64 h (%slot-meta-off sl)) exp))
        #f
        (let ((copy-ok? (if (fx> len 0)
                          (%copy-ok? ((shm-mmap-ops-copy-u8-fn h.ops)
                                      h.base-addr (%slot-data-off h sl)
                                      src 0 len +dir-to-mmap+))
                          #t)))
          (if (not copy-ok?)
            #f
            (let ((dig (if audit? (crc32c-4lane-digest64 src len) 0)))
              (and (%seal-slot! h sl ep len stream-id block-idx audit? dig) dig))))))))

(def (%build-pattern-u8 (seed-byte : :fixnum) (len : :fixnum)
                        (stream-id : :fixnum) (block-idx : :fixnum)) => :u8vector
  (let ((buf (make-u8vector len (fxand seed-byte #xff))))
    (when (fx> len 0)
      (u8vector-set! buf 0 (fxand (fxxor seed-byte block-idx) #xff))
      (when (fx> len 1)
        (u8vector-set! buf (fx- len 1) (fxand (fx+ seed-byte stream-id block-idx) #xff))))
    buf))

(def (shm-engine-fill-seal! (h : shm-ring-handle) (sl : :fixnum) ep
                            (seed-byte : :fixnum) (len : :fixnum)
                            (stream-id : :fixnum) (block-idx : :fixnum)
                            (audit? : :boolean))
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots) (fx< len 0) (fx> len h.slot-bytes))
    #f
    (let ((exp (%pack-word +shm-state-writing+ 0 ep)))
      (if (not (= (%load-u64 h (%slot-meta-off sl)) exp))
        #f
        (let* ((buf (%build-pattern-u8 seed-byte len stream-id block-idx))
               (copy-ok? (if (fx> len 0)
                           (%copy-ok? ((shm-mmap-ops-copy-u8-fn h.ops)
                                       h.base-addr (%slot-data-off h sl)
                                       buf 0 len +dir-to-mmap+))
                           #t)))
          (if (not copy-ok?)
            #f
            (let ((dig (if audit? (crc32c-4lane-digest64 buf len) 0)))
              (and (%seal-slot! h sl ep len stream-id block-idx audit? dig) dig))))))))

(def (shm-engine-seal-raw! (h : shm-ring-handle) (sl : :fixnum) ep (len : :fixnum)
                           (stream-id : :fixnum) (block-idx : :fixnum)
                           (audit? : :boolean))
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots) (fx< len 0) (fx> len h.slot-bytes))
    #f
    (let ((dig (if audit?
                 (let* ((tmp (make-u8vector len 0))
                        (ok? (if (fx> len 0)
                               (%copy-ok? ((shm-mmap-ops-copy-u8-fn h.ops)
                                           h.base-addr (%slot-data-off h sl)
                                           tmp 0 len +dir-from-mmap+))
                               #t)))
                   (and ok? (crc32c-4lane-digest64 tmp len)))
                 0)))
      (and dig (%seal-slot! h sl ep len stream-id block-idx audit? dig) dig))))

(def (shm-engine-copy-from-addr-seal! (h : shm-ring-handle) (sl : :fixnum) ep
                                      src-addr (len : :fixnum)
                                      (stream-id : :fixnum) (block-idx : :fixnum)
                                      (audit? : :boolean))
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots) (fx< len 0) (fx> len h.slot-bytes)
          (and (fx> len 0) (= src-addr 0)))
    #f
    (let ((exp (%pack-word +shm-state-writing+ 0 ep)))
      (if (not (= (%load-u64 h (%slot-meta-off sl)) exp))
        #f
        (let ((ok? (if (fx> len 0)
                     (%memcpy-ok? ((shm-mmap-ops-memcpy-fn h.ops)
                                   (+ h.base-addr (%slot-data-off h sl)) src-addr len))
                     #t)))
          (and ok? (shm-engine-seal-raw! h sl ep len stream-id block-idx audit?)))))))

(def (shm-engine-copy-to-addr! (h : shm-ring-handle) (sl : :fixnum) want-ep
                               dst-addr (max-len : :fixnum)) => :fixnum
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots) (= dst-addr 0) (fx< max-len 0))
    -1
    (let* ((off (%slot-meta-off sl))
           (w (%load-u64 h off)))
      (if (or (not (fx= (%word-state w) +shm-state-sealed+))
              (fx= (%word-pins w) 0)
              (not (= (%word-epoch w) want-ep)))
        -1
        (let ((plen (%u64-lo (%load-u64 h (+ off 8)))))
          (if (or (fx< plen 0) (fx> plen h.slot-bytes) (fx> plen max-len))
            -1
            (let ((ok? (if (fx> plen 0)
                         (%memcpy-ok? ((shm-mmap-ops-memcpy-fn h.ops)
                                       dst-addr (+ h.base-addr (%slot-data-off h sl)) plen))
                         #t)))
              (if ok? plen -1))))))))

(def (shm-engine-try-pin! (h : shm-ring-handle) (sl : :fixnum) want-ep) => :boolean
  (if (or (not (%handle-open? h)) (fx< sl 0) (fx>= sl h.n-slots))
    #f
    (let ((off (%slot-meta-off sl)))
      (let lp ((w (%load-u64 h off)))
        (let ((st (%word-state w))
              (pins (%word-pins w))
              (ep (%word-epoch w)))
          (if (or (not (fx= st +shm-state-sealed+))
                  (not (= ep want-ep))
                  (fx>= pins +shm-max-pins+))
            #f
            (let* ((des (%pack-word +shm-state-sealed+ (fx+ pins 1) ep))
                   (prev (%cas-u64! h off w des)))
              (if (= prev w) #t (lp prev)))))))))

(def (shm-engine-unpin! (h : shm-ring-handle) (sl : :fixnum) (mode : :fixnum)) => :boolean
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots)
          (fx< mode +shm-unpin-only+) (fx> mode +shm-unpin-recycle+))
    #f
    (let ((off (%slot-meta-off sl)))
      (let lp ((w (%load-u64 h off)))
        (let ((st (%word-state w))
              (pins (%word-pins w))
              (ep (%word-epoch w)))
          (if (fx= pins 0)
            #f
            (let-values (((des rec?)
                          (cond
                            ((and (fx= mode +shm-unpin-recycle+)
                                  (fx= pins 1)
                                  (or (fx= st +shm-state-sealed+) (fx= st +shm-state-retired+))
                                  (< ep +shm-epoch-mask+))
                             (values (%pack-word +shm-state-free+ 0 (+ ep 1)) #t))
                            ((and (fx= mode +shm-unpin-retire+)
                                  (fx= pins 1)
                                  (fx= st +shm-state-sealed+))
                             (values (%pack-word +shm-state-retired+ 0 ep) #f))
                            (else
                             (values (%pack-word st (fx- pins 1) ep) #f)))))
              (let ((prev (%cas-u64! h off w des)))
                (if (= prev w)
                  (begin
                    (when rec? (%fetch-add-u64! h 56 1))
                    #t)
                  (lp prev))))))))))

(def (shm-engine-try-recycle! (h : shm-ring-handle) (sl : :fixnum)) => :boolean
  (if (or (not (%handle-open? h)) (fx< sl 0) (fx>= sl h.n-slots))
    #f
    (let ((off (%slot-meta-off sl)))
      (let lp ((w (%load-u64 h off)))
        (let ((st (%word-state w))
              (pins (%word-pins w))
              (ep (%word-epoch w)))
          (if (or (and (not (fx= st +shm-state-sealed+)) (not (fx= st +shm-state-retired+)))
                  (not (fx= pins 0))
                  (>= ep +shm-epoch-mask+))
            #f
            (let* ((des (%pack-word +shm-state-free+ 0 (+ ep 1)))
                   (prev (%cas-u64! h off w des)))
              (if (= prev w)
                (begin (%fetch-add-u64! h 56 1) #t)
                (lp prev)))))))))

(def (shm-engine-reclaim-unpinned! (h : shm-ring-handle)) => :fixnum
  (if (not (%handle-open? h))
    0
    (let lp ((i 0) (acc 0))
      (if (fx>= i h.n-slots)
        acc
        (let ((w (%load-u64 h (%slot-meta-off i))))
          (lp (fx+ i 1)
              (if (and (fx= (%word-state w) +shm-state-retired+)
                       (fx= (%word-pins w) 0)
                       (shm-engine-try-recycle! h i))
                (fx+ acc 1)
                acc)))))))

(def (shm-engine-read-copy! (h : shm-ring-handle) (sl : :fixnum) want-ep
                            (dst : :u8vector) (max-len : :fixnum)) => :fixnum
  (if (or (not (%handle-open? h))
          (fx< sl 0) (fx>= sl h.n-slots) (fx< max-len 0) (fx> max-len (u8vector-length dst)))
    -1
    (let* ((off (%slot-meta-off sl))
           (w (%load-u64 h off)))
      (if (or (not (fx= (%word-state w) +shm-state-sealed+))
              (fx= (%word-pins w) 0)
              (not (= (%word-epoch w) want-ep)))
        -1
        (let ((plen (%u64-lo (%load-u64 h (+ off 8)))))
          (if (or (fx< plen 0) (fx> plen h.slot-bytes) (fx> plen max-len))
            -1
            (let ((ok? (if (fx> plen 0)
                         (%copy-ok? ((shm-mmap-ops-copy-u8-fn h.ops)
                                     h.base-addr (%slot-data-off h sl)
                                     dst 0 plen +dir-from-mmap+))
                         #t)))
              (if ok? plen -1))))))))

(def (shm-engine-verify-digest64? (h : shm-ring-handle) (sl : :fixnum)
                                  want-ep want-dig (require-0ulp? : :boolean)) => :boolean
  (if (or (not (%handle-open? h)) (fx< sl 0) (fx>= sl h.n-slots))
    #f
    (let* ((off (%slot-meta-off sl))
           (w (%load-u64 h off)))
      (if (or (not (fx= (%word-state w) +shm-state-sealed+))
              (fx= (%word-pins w) 0)
              (not (= (%word-epoch w) want-ep)))
        #f
        (if (not require-0ulp?)
          #t
          (let* ((plen (%u64-lo (%load-u64 h (+ off 8))))
                 (flags (%u64-hi (%load-u64 h (+ off 16))))
                 (stored-dig (%load-u64 h (+ off 24))))
            (if (or (fx< plen 0) (fx> plen h.slot-bytes)
                    (and (not (fx= (fxand flags +shm-flag-has-digest+) 0))
                         (not (= stored-dig want-dig))))
              #f
              (let* ((tmp (make-u8vector plen 0))
                     (ok? (if (fx> plen 0)
                            (%copy-ok? ((shm-mmap-ops-copy-u8-fn h.ops)
                                        h.base-addr (%slot-data-off h sl)
                                        tmp 0 plen +dir-from-mmap+))
                            #t)))
                (and ok? (= (crc32c-4lane-digest64 tmp plen) want-dig))))))))))

(def (shm-engine-stats (h : shm-ring-handle)) => :list
  (if (not (%handle-open? h))
    `((region-id . ,h.region-id)
      (n-slots . ,h.n-slots)
      (slot-bytes . ,h.slot-bytes)
      (published . 0)
      (recycled . 0)
      (active-sealed . 0)
      (total-pins . 0))
    (let lp ((i 0) (sealed 0) (pins 0))
      (if (fx>= i h.n-slots)
        `((region-id . ,h.region-id)
          (n-slots . ,h.n-slots)
          (slot-bytes . ,h.slot-bytes)
          (published . ,(%load-u64 h 48))
          (recycled . ,(%load-u64 h 56))
          (active-sealed . ,sealed)
          (total-pins . ,pins))
        (let ((w (%load-u64 h (%slot-meta-off i))))
          (lp (fx+ i 1)
              (if (fx= (%word-state w) +shm-state-sealed+) (fx+ sealed 1) sealed)
              (fx+ pins (%word-pins w))))))))

;; --- Atomic Batch Acquisition, Seal & Consume ---

(def (%abort-batch-range! (h : shm-ring-handle) slots epochs (from : :fixnum) (count : :fixnum)) => :void
  (let rb ((j from))
    (when (fx< j count)
      (shm-engine-abort-write! h (s32vector-ref slots j) (u64vector-ref epochs j))
      (rb (fx+ j 1))))
  (void))

(def (%acquire-batch-slots! (h : shm-ring-handle) (count : :fixnum))
  (let ((slots (make-s32vector count 0))
        (epochs (make-u64vector count 0)))
    (let lp ((i 0))
      (if (fx>= i count)
        (values slots epochs)
        (let-values (((sl ep) (shm-engine-acquire-write! h)))
          (if sl
            (begin
              (s32vector-set! slots i sl)
              (u64vector-set! epochs i ep)
              (lp (fx+ i 1)))
            (begin
              (%abort-batch-range! h slots epochs 0 i)
              (values #f #f))))))))

(def (%write-batch-entry! out-u64 (i : :fixnum) ep (sl : :fixnum) (blen : :fixnum) dig (bidx : :fixnum))
  (let ((k (fx* i 4)))
    (u64vector-set! out-u64 k ep)
    (u64vector-set! out-u64 (fx+ k 1) (%pack-u32-pair blen sl))
    (u64vector-set! out-u64 (fx+ k 2) dig)
    (u64vector-set! out-u64 (fx+ k 3) bidx)))

(def (shm-engine-seal-raw-batch! (h : shm-ring-handle) (count : :fixnum) (blen : :fixnum)
                                 (stream-id : :fixnum) (b0 : :fixnum)
                                 (audit? : :boolean) out-u64) => :boolean
  (if (or (not (%handle-open? h))
          (fx<= count 0) (fx< blen 0) (fx> blen h.slot-bytes)
          (< (u64vector-length out-u64) (fx* count 4)))
    #f
    (let-values (((slots epochs) (%acquire-batch-slots! h count)))
      (if (not slots)
        #f
        (let lp ((i 0))
          (if (fx>= i count)
            #t
            (let* ((sl (s32vector-ref slots i))
                   (ep (u64vector-ref epochs i))
                   (bidx (fx+ b0 i))
                   (dig (shm-engine-seal-raw! h sl ep blen stream-id bidx audit?)))
              (if dig
                (begin (%write-batch-entry! out-u64 i ep sl blen dig bidx) (lp (fx+ i 1)))
                (begin (%abort-batch-range! h slots epochs i count) #f)))))))))

(def (shm-engine-fill-batch! (h : shm-ring-handle) (count : :fixnum) (seed-base : :fixnum)
                             (blen : :fixnum) (stream-id : :fixnum) (b0 : :fixnum)
                             (audit? : :boolean) out-u64) => :boolean
  (if (or (not (%handle-open? h))
          (fx<= count 0) (fx< blen 0) (fx> blen h.slot-bytes)
          (< (u64vector-length out-u64) (fx* count 4)))
    #f
    (let-values (((slots epochs) (%acquire-batch-slots! h count)))
      (if (not slots)
        #f
        (let lp ((i 0))
          (if (fx>= i count)
            #t
            (let* ((sl (s32vector-ref slots i))
                   (ep (u64vector-ref epochs i))
                   (bidx (fx+ b0 i))
                   (seed (fxand (fx+ seed-base i) #xff))
                   (dig (shm-engine-fill-seal! h sl ep seed blen stream-id bidx audit?)))
              (if dig
                (begin (%write-batch-entry! out-u64 i ep sl blen dig bidx)
                       (lp (fx+ i 1)))
                (begin (%abort-batch-range! h slots epochs i count) #f)))))))))

(def (shm-engine-consume-batch! (h : shm-ring-handle) (count : :fixnum) entries-u64
                                (audit? : :boolean) (unpin-mode : :fixnum)) => :fixnum
  (if (or (not (%handle-open? h))
          (fx<= count 0)
          (fx< unpin-mode +shm-unpin-only+) (fx> unpin-mode +shm-unpin-recycle+)
          (< (u64vector-length entries-u64) (fx* count 4)))
    0
    (let lp ((i 0) (ok 0))
      (if (fx>= i count)
        ok
        (let* ((k (fx* i 4))
               (ep (u64vector-ref entries-u64 k))
               (sl (%u64-hi (u64vector-ref entries-u64 (fx+ k 1))))
               (dig (u64vector-ref entries-u64 (fx+ k 2))))
          (if (shm-engine-try-pin! h sl ep)
            (let ((vok? (if audit?
                          (shm-engine-verify-digest64? h sl ep dig #t)
                          #t)))
              (shm-engine-unpin! h sl unpin-mode)
              (lp (fx+ i 1) (if vok? (fx+ ok 1) ok)))
            (lp (fx+ i 1) ok)))))))
