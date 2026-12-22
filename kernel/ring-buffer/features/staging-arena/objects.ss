;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(ring-buffer +staging-arena)` (`48.02`).
;;;
;;; 100% Pure-Scheme 32 MiB 4-Bucket Fixed-Frame Staging Arena Geometry &
;;; 64-Byte `KWAV` Idempotent Capsule Envelope Codec:
;;;   - Exact 32 MiB (`0x2000000`) static partition:
;;;       * `[0x0000000 .. 0x0100000)` Control & Ping-Pong Commit Directory (1 MiB)
;;;       * `[0x0100000 .. 0x0200000)` Bucket 0: 4 KiB  (128 TX + 128 RX = 1 MiB)
;;;       * `[0x0200000 .. 0x0A00000)` Bucket 1: 64 KiB (64 TX + 64 RX  = 8 MiB)
;;;       * `[0x0A00000 .. 0x1000000)` Bucket 2: 1 MiB  (3 TX + 3 RX    = 6 MiB)
;;;       * `[0x1000000 .. 0x2000000)` Bucket 3: 8 MiB  (2 Ping-Pong slots = 16 MiB)
;;;   - Zero raw virtual pointers serialized: strictly arena-relative offsets.
;;;   - Bucket-3 Ping-Pong dual-slot alternation prevents torn `SIGKILL` recovery.
;;;   - Strictly ZERO C/FFI, ZERO network protocol, ZERO gossip, ZERO mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le
                 u8-put-u16-le! u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-u8vector-range fnv64-mix-u64 +fnv64-offset+))

(export
  ;; Geometry constants
  +staging-arena-total-bytes+
  +staging-ctrl-base+
  +staging-b0-base+
  +staging-b1-base+
  +staging-b2-base+
  +staging-b3-base+
  +staging-b3-slot0-off+
  +staging-b3-slot1-off+
  +staging-envelope-bytes+
  +staging-kwav-magic+
  +staging-kind-probe-256b+
  +staging-kind-pd-capsule+
  +staging-kind-sigma-cut+
  +staging-kind-exfold+
  +staging-kind-cancel+
  +staging-law3-risk-cap-mnats+
  ;; Envelope & geometry structs
  (struct-out staging-capsule-hdr)
  (struct-out staging-arena-geometry)
  ;; Pure geometry & framing primitives
  staging-select-bucket-class
  staging-bucket-frame-bytes
  staging-bucket-max-payload
  staging-bucket-tx-offset
  staging-bucket-rx-offset
  staging-bucket3-pingpong-offset
  staging-offset-valid?
  staging-encode-epoch-seq
  staging-epoch-seq-epoch
  staging-epoch-seq-seq
  staging-compute-payload-fnv64
  staging-pack-capsule-header!
  staging-unpack-capsule-header
  staging-verify-capsule-frame
  create-staging-arena-geometry
  staging-arena-acquire-tx-offset!
  staging-arena-bucket3-next-write-slot
  staging-arena-bucket3-commit-slot!
  ;; Feature exports
  StagingArenaExports
  EnableStagingArena)

(def +staging-arena-total-bytes+  33554432)  ; 32 MiB (`0x2000000`)
(def +staging-ctrl-base+                 0)  ; `0x0000000` (1 MiB)
(def +staging-b0-base+             1048576)  ; `0x0100000` (1 MiB: 128 TX + 128 RX x 4 KiB)
(def +staging-b1-base+             2097152)  ; `0x0200000` (8 MiB: 64 TX + 64 RX x 64 KiB)
(def +staging-b2-base+            10485760)  ; `0x0A00000` (6 MiB: 3 TX + 3 RX x 1 MiB)
(def +staging-b3-base+            16777216)  ; `0x1000000` (16 MiB: 2 x 8 MiB Ping-Pong)
(def +staging-b3-slot0-off+       16777216)  ; `0x1000000`
(def +staging-b3-slot1-off+       25165824)  ; `0x1800000`
(def +staging-envelope-bytes+           64)  ; 64B cache-line & 16B SIMD aligned
(def +staging-kwav-magic+       #x4B574156)  ; 'KWAV'

;; Payload kinds (48.02).
(def +staging-kind-probe-256b+  0)
(def +staging-kind-pd-capsule+  1)
(def +staging-kind-sigma-cut+   2)
(def +staging-kind-exfold+      3)
(def +staging-kind-cancel+      4)

;; Constitutional Law-3 conformal risk envelope ceiling (105 milli-nats).
(def +staging-law3-risk-cap-mnats+ 105)

;; Bucket frame & max payload sizes (frame - 64B header).
(def +staging-b0-frame+    4096)
(def +staging-b1-frame+   65536)
(def +staging-b2-frame+ 1048576)
(def +staging-b3-frame+ 8388608)

(def +staging-b0-max-pay+    4032)
(def +staging-b1-max-pay+   65472)
(def +staging-b2-max-pay+ 1048512)
(def +staging-b3-max-pay+ 8388544)

;; Unpacked 64B `KWAV` idempotent capsule envelope.
(defstruct staging-capsule-hdr
  ((magic           : :integer)
   (bucket-class    : :fixnum)
   (payload-kind    : :fixnum)
   (peer-slot       : :fixnum)
   (payload-bytes   : :fixnum)
   (ucan-cap-slot   : :fixnum)
   (epoch-seq       : :integer)
   (risk-lcb-mnats  : :integer)
   (merkle-spine-lo : :integer)
   (merkle-dirty-lo : :integer)
   (fnv1a-64        : :integer)
   (commit-gen      : :integer))
  id: tao3k/kontinuum#staging-capsule-hdr
  final: #t)

;; Lock-free per-bucket slot allocation cursors + Bucket-3 Ping-Pong commit state.
(defstruct staging-arena-geometry
  ((b0-tx-cursor-af  : AtomicFxBox)
   (b1-tx-cursor-af  : AtomicFxBox)
   (b2-tx-cursor-af  : AtomicFxBox)
   (b3-active-slot-af : AtomicFxBox)  ; 0 or 1 (last committed Ping-Pong slot)
   (b3-commit-gen-af  : AtomicFxBox)) ; monotonic commit generation
  id: tao3k/kontinuum#staging-arena-geometry
  final: #t)

(def (staging-select-bucket-class (payload-bytes : :fixnum)) => :fixnum
  (cond
    ((fx< payload-bytes 0) -1)
    ((fx<= payload-bytes +staging-b0-max-pay+) 0)
    ((fx<= payload-bytes +staging-b1-max-pay+) 1)
    ((fx<= payload-bytes +staging-b2-max-pay+) 2)
    ((fx<= payload-bytes +staging-b3-max-pay+) 3)
    (else -1)))

(def (staging-bucket-frame-bytes (bucket-cls : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-cls 0) +staging-b0-frame+)
    ((fx= bucket-cls 1) +staging-b1-frame+)
    ((fx= bucket-cls 2) +staging-b2-frame+)
    ((fx= bucket-cls 3) +staging-b3-frame+)
    (else -1)))

(def (staging-bucket-max-payload (bucket-cls : :fixnum)) => :fixnum
  (let ((f (staging-bucket-frame-bytes bucket-cls)))
    (if (fx> f 0) (fx- f +staging-envelope-bytes+) -1)))

;; Pure relative arena offsets (ZERO virtual pointers, safe across processes).
(def (staging-bucket-tx-offset (bucket-cls : :fixnum) (slot-idx : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-cls 0) (fx+ +staging-b0-base+ (fx* (fxand slot-idx 127) +staging-b0-frame+)))
    ((fx= bucket-cls 1) (fx+ +staging-b1-base+ (fx* (fxand slot-idx 63)  +staging-b1-frame+)))
    ((fx= bucket-cls 2) (fx+ +staging-b2-base+ (fx* (fxmodulo (fxand slot-idx #x7FFFFFFF) 3) +staging-b2-frame+)))
    ((fx= bucket-cls 3) (if (fx= (fxand slot-idx 1) 0) +staging-b3-slot0-off+ +staging-b3-slot1-off+))
    (else -1)))

(def (staging-bucket-rx-offset (bucket-cls : :fixnum) (slot-idx : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-cls 0) (fx+ +staging-b0-base+ 524288 (fx* (fxand slot-idx 127) +staging-b0-frame+)))
    ((fx= bucket-cls 1) (fx+ +staging-b1-base+ 4194304 (fx* (fxand slot-idx 63) +staging-b1-frame+)))
    ((fx= bucket-cls 2) (fx+ +staging-b2-base+ 3145728 (fx* (fxmodulo (fxand slot-idx #x7FFFFFFF) 3) +staging-b2-frame+)))
    ((fx= bucket-cls 3) (if (fx= (fxand slot-idx 1) 0) +staging-b3-slot0-off+ +staging-b3-slot1-off+))
    (else -1)))

(def (staging-bucket3-pingpong-offset (slot-bit : :fixnum)) => :fixnum
  (if (fx= (fxand slot-bit 1) 0) +staging-b3-slot0-off+ +staging-b3-slot1-off+))

(def (staging-offset-valid? (bucket-cls : :fixnum) (arena-off : :fixnum)) => :boolean
  (let ((f (staging-bucket-frame-bytes bucket-cls)))
    (if (and (fx> f 0)
             (fx>= arena-off +staging-b0-base+)
             (fx<= (fx+ arena-off f) +staging-arena-total-bytes+)
             (fx= (fxand arena-off 63) 0))
      #t
      #f)))

;; High 24-bit epoch + low 40-bit monotonic sequence number.
(def (staging-encode-epoch-seq (epoch : :integer) (seq : :integer)) => :integer
  (bitwise-ior (arithmetic-shift (bitwise-and epoch #xFFFFFF) 40)
               (bitwise-and seq #xFFFFFFFFFF)))

(def (staging-epoch-seq-epoch (epoch-seq : :integer)) => :integer
  (bitwise-and (arithmetic-shift epoch-seq -40) #xFFFFFF))

(def (staging-epoch-seq-seq (epoch-seq : :integer)) => :integer
  (bitwise-and epoch-seq #xFFFFFFFFFF))

(def (staging-compute-payload-fnv64 (buf : :u8vector) (off : :fixnum) (len : :fixnum)) => :integer
  (if (fx= len 0)
    +fnv64-offset+
    (fnv64-u8vector-range buf off (fx+ off len))))

;; Pack 64B `KWAV` header directly into `buf[base .. base+63]` (0 heap alloc).
(def (staging-pack-capsule-header!
       (buf : :u8vector) (base : :fixnum)
       (bucket-cls : :fixnum) (payload-kind : :fixnum) (peer-slot : :fixnum)
       (payload-bytes : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (fnv64 : :integer) (commit-gen : :integer := 0)) => :boolean
  (let ((max-pay (staging-bucket-max-payload bucket-cls)))
    (if (or (fx< base 0)
            (fx> (fx+ base +staging-envelope-bytes+) (u8vector-length buf))
            (fx< max-pay 0)
            (fx< payload-bytes 0)
            (fx> payload-bytes max-pay)
            (fx< peer-slot 0)
            (fx> peer-slot 65535))
      #f
      (begin
        (u8-put-u32-le! buf base +staging-kwav-magic+)
        (u8vector-set! buf (fx+ base 4) (fxand bucket-cls 3))
        (u8vector-set! buf (fx+ base 5) (fxand payload-kind 255))
        (u8-put-u16-le! buf (fx+ base 6) peer-slot)
        (u8-put-u32-le! buf (fx+ base 8) payload-bytes)
        (u8-put-u32-le! buf (fx+ base 12) (bitwise-and ucan-slot #xFFFFFFFF))
        (u8-put-u64-le! buf (fx+ base 16) epoch-seq)
        (u8-put-u64-le! buf (fx+ base 24) risk-mnats)
        (u8-put-u64-le! buf (fx+ base 32) merkle-spine-lo)
        (u8-put-u64-le! buf (fx+ base 40) merkle-dirty-lo)
        (u8-put-u64-le! buf (fx+ base 48) fnv64)
        (u8-put-u64-le! buf (fx+ base 56) commit-gen)
        #t))))

(def (staging-unpack-capsule-header (buf : :u8vector) (base : :fixnum))
  (if (or (fx< base 0)
          (fx> (fx+ base +staging-envelope-bytes+) (u8vector-length buf)))
    #f
    (make-staging-capsule-hdr
      (u8-ref-u32-le buf base)
      (u8vector-ref buf (fx+ base 4))
      (u8vector-ref buf (fx+ base 5))
      (u8-ref-u16-le buf (fx+ base 6))
      (u8-ref-u32-le buf (fx+ base 8))
      (u8-ref-u32-le buf (fx+ base 12))
      (u8-ref-u64-le buf (fx+ base 16))
      (u8-ref-u64-le buf (fx+ base 24))
      (u8-ref-u64-le buf (fx+ base 32))
      (u8-ref-u64-le buf (fx+ base 40))
      (u8-ref-u64-le buf (fx+ base 48))
      (u8-ref-u64-le buf (fx+ base 56)))))

;; Fail-Closed frame verification: magic + bucket bounds + FNV-1a-64 + Law-3 risk gate.
(def (staging-verify-capsule-frame (buf : :u8vector) (base : :fixnum)
                                   (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)) => :symbol
  (let ((hdr (staging-unpack-capsule-header buf base)))
    (if (not hdr)
      'bad-bounds
      (using (h hdr :- staging-capsule-hdr)
        (let* ((max-pay (staging-bucket-max-payload h.bucket-class))
               (pay-off (fx+ base +staging-envelope-bytes+)))
          (cond
            ((not (= h.magic +staging-kwav-magic+)) 'bad-magic)
            ((or (fx< max-pay 0) (fx< h.payload-bytes 0) (fx> h.payload-bytes max-pay)) 'bad-length)
            ((fx> (fx+ pay-off h.payload-bytes) (u8vector-length buf)) 'truncated)
            ((> h.risk-lcb-mnats risk-cap-mnats) 'law3-risk-exceeded)
            ((not (= h.fnv1a-64 (staging-compute-payload-fnv64 buf pay-off h.payload-bytes))) 'bad-fnv64)
            (else 'ok)))))))

(def (create-staging-arena-geometry) => staging-arena-geometry
  (make-staging-arena-geometry
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (staging-arena-acquire-tx-offset! (geom : staging-arena-geometry) (bucket-cls : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (cond
      ((fx= bucket-cls 0)
       (staging-bucket-tx-offset 0 (atomic-fxbox-fetch-add! g.b0-tx-cursor-af 1 (memory-order relaxed))))
      ((fx= bucket-cls 1)
       (staging-bucket-tx-offset 1 (atomic-fxbox-fetch-add! g.b1-tx-cursor-af 1 (memory-order relaxed))))
      ((fx= bucket-cls 2)
       (staging-bucket-tx-offset 2 (atomic-fxbox-fetch-add! g.b2-tx-cursor-af 1 (memory-order relaxed))))
      ((fx= bucket-cls 3)
       ;; Always write to the INACTIVE Ping-Pong slot so SIGKILL never corrupts active slot.
       (staging-bucket3-pingpong-offset (fxxor (atomic-fxbox-ref g.b3-active-slot-af (memory-order acquire)) 1)))
      (else -1))))

(def (staging-arena-bucket3-next-write-slot (geom : staging-arena-geometry)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (fxxor (atomic-fxbox-ref g.b3-active-slot-af (memory-order acquire)) 1)))

(def (staging-arena-bucket3-commit-slot! (geom : staging-arena-geometry) (slot-bit : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (let ((gen (fx+ (atomic-fxbox-fetch-add! g.b3-commit-gen-af 1 (memory-order acquire-release)) 1)))
      (atomic-fxbox-set! g.b3-active-slot-af (fxand slot-bit 1) (memory-order release))
      gen)))

(def StagingArenaExports
  (.o (feature := 'staging-arena)
      (arena-total-bytes := +staging-arena-total-bytes+)
      (envelope-bytes := +staging-envelope-bytes+)
      (staging-select-bucket-class := staging-select-bucket-class)
      (staging-bucket-frame-bytes := staging-bucket-frame-bytes)
      (staging-bucket-max-payload := staging-bucket-max-payload)
      (staging-bucket-tx-offset := staging-bucket-tx-offset)
      (staging-bucket-rx-offset := staging-bucket-rx-offset)
      (staging-bucket3-pingpong-offset := staging-bucket3-pingpong-offset)
      (staging-offset-valid? := staging-offset-valid?)
      (staging-pack-capsule-header! := staging-pack-capsule-header!)
      (staging-unpack-capsule-header := staging-unpack-capsule-header)
      (staging-verify-capsule-frame := staging-verify-capsule-frame)
      (create-staging-arena-geometry := create-staging-arena-geometry)))

(force-object StagingArenaExports)

(def (EnableStagingArena (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (staging-arena := StagingArenaExports))))
    (force-object obj)
    obj))
