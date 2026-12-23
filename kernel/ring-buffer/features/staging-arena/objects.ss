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
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le
                 u8-put-u16-le! u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-u8vector-range fnv64-u8vector-range-limbs
                 fnv64-u8vector-striped4 +fnv64-offset+))

(export
  +staging-arena-total-bytes+ +staging-ctrl-base+ +staging-b0-base+ +staging-b1-base+
  +staging-b2-base+ +staging-b3-base+ +staging-b3-slot0-off+ +staging-b3-slot1-off+
  +staging-envelope-bytes+ +staging-kwav-magic+ +staging-kind-probe-256b+
  +staging-kind-pd-capsule+ +staging-kind-sigma-cut+ +staging-kind-exfold+
  +staging-kind-cancel+ +staging-law3-risk-cap-mnats+
  (struct-out staging-capsule-hdr) (struct-out staging-arena-geometry)
  staging-select-bucket-class staging-bucket-frame-bytes staging-bucket-max-payload
  staging-bucket-tx-offset staging-bucket-rx-offset staging-bucket3-pingpong-offset
  staging-offset-valid? staging-encode-epoch-seq staging-epoch-seq-epoch staging-epoch-seq-seq
  staging-compute-payload-fnv64 staging-compute-payload-fnv64-limbs
  staging-pack-capsule-header! staging-pack-capsule-header-limbs!
  staging-unpack-capsule-header staging-verify-capsule-frame
  create-staging-arena-geometry staging-arena-acquire-tx-offset!
  staging-arena-release-tx-offset! staging-arena-inflight-count
  staging-arena-bucket3-try-acquire-write! staging-arena-bucket3-release-write!
  staging-arena-bucket3-next-write-slot staging-arena-bucket3-commit-slot!
  staging-arena-bucket3-sync-recovered! StagingArenaExports EnableStagingArena)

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

;; Lock-free per-bucket slot occupancy bitmaps + Bucket-3 Ping-Pong commit state.
;; Eliminates naive `sq_tail % 3` in-flight DMA slot aliasing under N:M SMP.
(defstruct staging-arena-geometry
  ((b0-tx-cursor-af   : AtomicFxBox)
   (b1-tx-cursor-af   : AtomicFxBox)
   (b2-tx-cursor-af   : AtomicFxBox)
   (b0-inuse-masks    : :vector)      ; 4 x 32-bit AtomicFxBox (128 TX slots)
   (b1-inuse-masks    : :vector)      ; 2 x 32-bit AtomicFxBox (64 TX slots)
   (b2-inuse-mask-af  : AtomicFxBox)  ; 3-bit AtomicFxBox (3 TX slots)
   (b3-write-busy-af  : AtomicFxBox)  ; 0/1 lock-free single-writer Ping-Pong guard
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

;; Bucket 0/1/2 (`< 1 MiB`) uses bit-exact 8x-unrolled sequential FNV-1a-64;
;; Bucket 3 (`>= 1 MiB`, `Sigma_c` hot-takeover) uses processor-invariant 4-way SMP striped Merkle-FNV.
(def (staging-compute-payload-fnv64 (buf : :u8vector) (off : :fixnum) (len : :fixnum)) => :integer
  (cond
    ((fx= len 0) +fnv64-offset+)
    ((fx>= len +staging-b2-frame+) (fnv64-u8vector-striped4 buf off (fx+ off len)))
    (else (fnv64-u8vector-range buf off (fx+ off len)))))

;; Zero-bignum `(values hi32 lo32)` digest for Bucket 0/1/2 hot-path batch sealing.
(def (staging-compute-payload-fnv64-limbs (buf : :u8vector) (off : :fixnum) (len : :fixnum))
  (if (fx>= len +staging-b2-frame+)
    (let ((h (fnv64-u8vector-striped4 buf off (fx+ off len))))
      (values (:- (bitwise-and (arithmetic-shift h -32) #xFFFFFFFF) :fixnum)
              (:- (bitwise-and h #xFFFFFFFF) :fixnum)))
    (fnv64-u8vector-range-limbs buf off (fx+ off len))))

(def (%put-u16-le-fast! buf off v)
  (##u8vector-set! buf off (##fxand v #xFF))
  (##u8vector-set! buf (##fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF)))

(def (%put-u32-le-fast! buf off v)
  (let ((x (if (fixnum? v) v (:- (bitwise-and v #xFFFFFFFF) :fixnum))))
    (##u8vector-set! buf off (##fxand x #xFF))
    (##u8vector-set! buf (##fx+ off 1) (##fxand (##fxarithmetic-shift-right x 8) #xFF))
    (##u8vector-set! buf (##fx+ off 2) (##fxand (##fxarithmetic-shift-right x 16) #xFF))
    (##u8vector-set! buf (##fx+ off 3) (##fxand (##fxarithmetic-shift-right x 24) #xFF))))

(def (%put-u64-le-fast! buf off v)
  (if (fixnum? v)
    (begin
      (%put-u32-le-fast! buf off v)
      (%put-u32-le-fast! buf (##fx+ off 4) (##fxarithmetic-shift-right v 32)))
    (begin
      (%put-u32-le-fast! buf off (:- (bitwise-and v #xFFFFFFFF) :fixnum))
      (%put-u32-le-fast! buf (##fx+ off 4) (:- (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF) :fixnum)))))

;; Pack 64B `KWAV` header directly from unboxed `(fnv-hi32, fnv-lo32)` fixnums (0 bignum alloc).
(def (staging-pack-capsule-header-limbs!
       (buf : :u8vector) (base : :fixnum)
       (bucket-cls : :fixnum) (payload-kind : :fixnum) (peer-slot : :fixnum)
       (payload-bytes : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (fnv-hi : :fixnum) (fnv-lo : :fixnum) (commit-gen : :integer := 0)) => :boolean
  (let ((max-pay (staging-bucket-max-payload bucket-cls)))
    (if (or (##fx< base 0)
            (##fx> (##fx+ base +staging-envelope-bytes+) (##u8vector-length buf))
            (##fx< max-pay 0) (##fx< payload-bytes 0) (##fx> payload-bytes max-pay)
            (##fx< peer-slot 0) (##fx> peer-slot 65535))
      #f
      (begin
        (%put-u32-le-fast! buf base +staging-kwav-magic+)
        (##u8vector-set! buf (##fx+ base 4) (##fxand bucket-cls 3))
        (##u8vector-set! buf (##fx+ base 5) (##fxand payload-kind 255))
        (%put-u16-le-fast! buf (##fx+ base 6) peer-slot)
        (%put-u32-le-fast! buf (##fx+ base 8) payload-bytes)
        (%put-u32-le-fast! buf (##fx+ base 12) ucan-slot)
        (%put-u64-le-fast! buf (##fx+ base 16) epoch-seq)
        (%put-u64-le-fast! buf (##fx+ base 24) risk-mnats)
        (%put-u64-le-fast! buf (##fx+ base 32) merkle-spine-lo)
        (%put-u64-le-fast! buf (##fx+ base 40) merkle-dirty-lo)
        (%put-u32-le-fast! buf (##fx+ base 48) fnv-lo)
        (%put-u32-le-fast! buf (##fx+ base 52) fnv-hi)
        (%put-u64-le-fast! buf (##fx+ base 56) commit-gen)
        #t))))

(def (staging-pack-capsule-header!
       (buf : :u8vector) (base : :fixnum)
       (bucket-cls : :fixnum) (payload-kind : :fixnum) (peer-slot : :fixnum)
       (payload-bytes : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (fnv64 : :integer) (commit-gen : :integer := 0)) => :boolean
  (let ((lo (if (fixnum? fnv64) (##fxand fnv64 #xFFFFFFFF) (:- (bitwise-and fnv64 #xFFFFFFFF) :fixnum)))
        (hi (if (fixnum? fnv64) (##fxand (##fxarithmetic-shift-right fnv64 32) #xFFFFFFFF)
                (:- (bitwise-and (arithmetic-shift fnv64 -32) #xFFFFFFFF) :fixnum))))
    (staging-pack-capsule-header-limbs!
      buf base bucket-cls payload-kind peer-slot payload-bytes ucan-slot
      epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo hi lo commit-gen)))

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

(def (%make-padded-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (cell (##still-copy (make-vector clw init)))
         (b (##still-copy (make-atomic-fxbox init))))
    (##unchecked-structure-set! b cell 1 #f #f)
    (:- b AtomicFxBox)))

(def (%make-mask-vector (nwords : :fixnum)) => :vector
  (let ((v (make-vector nwords #f)))
    (let lp ((i 0))
      (when (fx< i nwords)
        (vector-set! v i (%make-padded-fxbox 0))
        (lp (fx+ i 1))))
    v))

(def (%try-claim-bit! (box : AtomicFxBox) (bit : :fixnum)) => :boolean
  (let lp ()
    (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
      (if (not (fx= (fxand cur bit) 0))
        #f
        (if (fx= (atomic-fxbox-compare-and-swap! box cur (fxior cur bit)
                   (memory-order acquire-release))
                 cur)
          #t
          (lp))))))

(def (%clear-bit! (box : AtomicFxBox) (bit : :fixnum)) => :boolean
  (let lp ()
    (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
      (if (fx= (fxand cur bit) 0)
        #f
        (if (fx= (atomic-fxbox-compare-and-swap! box cur (fxand cur (fxnot bit))
                   (memory-order acquire-release))
                 cur)
          #t
          (lp))))))

(def (%popcount-u32 (w : :fixnum)) => :fixnum
  (let lp ((x (fxand w #xFFFFFFFF)) (c 0))
    (if (fx= x 0)
      c
      (lp (fxand x (fx- x 1)) (fx+ c 1)))))

(def (create-staging-arena-geometry) => staging-arena-geometry
  (make-staging-arena-geometry
    (%make-padded-fxbox 0) (%make-padded-fxbox 0) (%make-padded-fxbox 0)
    (%make-mask-vector 4) (%make-mask-vector 2) (%make-padded-fxbox 0)
    (%make-padded-fxbox 0) (%make-padded-fxbox 0) (%make-padded-fxbox 0)))

;; Thread-hash-striped O(1) bitscan slot claim (`0` global cursor bounce, `0` linear occupied scan).
;; Primordial single-thread batches claim deterministically from word 0 (`0..15`), while spawned
;; N:M SMP worker threads stripe across all cache-line-isolated mask words.
(def (%acquire-pow2-bitmap-slot! (masks : :vector) (nwords : :fixnum) (wmask : :fixnum)) => :fixnum
  (let* ((ct (current-thread))
         (w0 (if (eq? ct ##primordial-thread) 0 (##fxand (:- (eq?-hash ct) :fixnum) wmask))))
    (let wlp ((wp 0))
      (if (##fx>= wp nwords)
        -1
        (let* ((widx (##fxand (##fx+ w0 wp) wmask))
               (box  (:- (##vector-ref masks widx) AtomicFxBox)))
          (let cas-lp ()
            (let* ((cur  (atomic-fxbox-ref box (memory-order acquire)))
                   (free (##fxand (##fxnot cur) #xFFFFFFFF)))
              (if (##fx= free 0)
                (wlp (##fx+ wp 1))
                (let ((bit (##fxand free (##fx- free))))
                  (if (##fx= (atomic-fxbox-compare-and-swap! box cur (##fxior cur bit)
                               (memory-order acquire-release))
                             cur)
                    (##fxior (##fxarithmetic-shift-left widx 5) (##fx- (##fxlength bit) 1))
                    (cas-lp)))))))))))

;; Lock-free bitmap-leased TX offset acquisition (returns `-1` when all slots for
;; `bucket-cls` are live in-flight, preventing DMA overwrite under N:M SMP).
(def (staging-arena-acquire-tx-offset! (geom : staging-arena-geometry) (bucket-cls : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (cond
      ((fx= bucket-cls 0)
       (let ((slot (%acquire-pow2-bitmap-slot! g.b0-inuse-masks 4 3)))
         (if (fx< slot 0) -1 (staging-bucket-tx-offset 0 slot))))
      ((fx= bucket-cls 1)
       (let ((slot (%acquire-pow2-bitmap-slot! g.b1-inuse-masks 2 1)))
         (if (fx< slot 0) -1 (staging-bucket-tx-offset 1 slot))))
      ((fx= bucket-cls 2)
       (let ((start (fxmodulo (fxand (:- (eq?-hash (current-thread)) :fixnum) #x7FFFFFFF) 3)))
         (let lp ((probe 0))
           (if (fx>= probe 3)
             -1
             (let* ((slot (fxmodulo (fx+ start probe) 3))
                    (bit  (fxarithmetic-shift-left 1 slot)))
               (if (%try-claim-bit! g.b2-inuse-mask-af bit)
                 (staging-bucket-tx-offset 2 slot)
                 (lp (fx+ probe 1))))))))
      ((fx= bucket-cls 3)
       ;; Always write to the INACTIVE Ping-Pong slot so SIGKILL never corrupts active slot.
       (staging-bucket3-pingpong-offset (fxxor (atomic-fxbox-ref g.b3-active-slot-af (memory-order acquire)) 1)))
      (else -1))))

;; Release a previously acquired TX slot back to the per-bucket occupancy bitmap.
(def (staging-arena-release-tx-offset!
       (geom : staging-arena-geometry) (bucket-cls : :fixnum) (arena-off : :fixnum)) => :boolean
  (using (g geom :- staging-arena-geometry)
    (cond
      ((fx= bucket-cls 0)
       (let ((delta (fx- arena-off +staging-b0-base+)))
         (if (or (fx< delta 0) (not (fx= (fxand delta 4095) 0)))
           #f
           (let ((slot (fxarithmetic-shift-right delta 12)))
             (if (fx>= slot 128)
               #f
               (%clear-bit! (:- (vector-ref g.b0-inuse-masks (fxarithmetic-shift-right slot 5)) AtomicFxBox)
                            (fxarithmetic-shift-left 1 (fxand slot 31))))))))
      ((fx= bucket-cls 1)
       (let ((delta (fx- arena-off +staging-b1-base+)))
         (if (or (fx< delta 0) (not (fx= (fxand delta 65535) 0)))
           #f
           (let ((slot (fxarithmetic-shift-right delta 16)))
             (if (fx>= slot 64)
               #f
               (%clear-bit! (:- (vector-ref g.b1-inuse-masks (fxarithmetic-shift-right slot 5)) AtomicFxBox)
                            (fxarithmetic-shift-left 1 (fxand slot 31))))))))
      ((fx= bucket-cls 2)
       (let ((delta (fx- arena-off +staging-b2-base+)))
         (if (or (fx< delta 0) (not (fx= (fxand delta 1048575) 0)))
           #f
           (let ((slot (fxarithmetic-shift-right delta 20)))
             (if (fx>= slot 3)
               #f
               (%clear-bit! g.b2-inuse-mask-af (fxarithmetic-shift-left 1 slot)))))))
      (else #f))))

(def (staging-arena-inflight-count (geom : staging-arena-geometry) (bucket-cls : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (cond
      ((fx= bucket-cls 0)
       (let lp ((i 0) (acc 0))
         (if (fx>= i 4) acc
           (lp (fx+ i 1)
               (fx+ acc (%popcount-u32 (atomic-fxbox-ref (:- (vector-ref g.b0-inuse-masks i) AtomicFxBox)
                                                         (memory-order acquire))))))))
      ((fx= bucket-cls 1)
       (fx+ (%popcount-u32 (atomic-fxbox-ref (:- (vector-ref g.b1-inuse-masks 0) AtomicFxBox)
                                             (memory-order acquire)))
            (%popcount-u32 (atomic-fxbox-ref (:- (vector-ref g.b1-inuse-masks 1) AtomicFxBox)
                                             (memory-order acquire)))))
      ((fx= bucket-cls 2)
       (%popcount-u32 (atomic-fxbox-ref g.b2-inuse-mask-af (memory-order acquire))))
      ((fx= bucket-cls 3)
       (atomic-fxbox-ref g.b3-write-busy-af (memory-order acquire)))
      (else 0))))

;; Lock-free single-writer CAS claim for the inactive Bucket-3 Ping-Pong 8 MiB slot.
(def (staging-arena-bucket3-try-acquire-write! (geom : staging-arena-geometry)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (if (fx= (atomic-fxbox-compare-and-swap! g.b3-write-busy-af 0 1 (memory-order acquire-release)) 0)
      (fxxor (atomic-fxbox-ref g.b3-active-slot-af (memory-order acquire)) 1)
      -1)))

(def (staging-arena-bucket3-release-write! (geom : staging-arena-geometry)) => :void
  (using (g geom :- staging-arena-geometry)
    (atomic-fxbox-set! g.b3-write-busy-af 0 (memory-order release)))
  (void))

(def (staging-arena-bucket3-next-write-slot (geom : staging-arena-geometry)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (fxxor (atomic-fxbox-ref g.b3-active-slot-af (memory-order acquire)) 1)))

(def (staging-arena-bucket3-commit-slot! (geom : staging-arena-geometry) (slot-bit : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (let ((gen (fx+ (atomic-fxbox-fetch-add! g.b3-commit-gen-af 1 (memory-order acquire-release)) 1)))
      (atomic-fxbox-set! g.b3-active-slot-af (fxand slot-bit 1) (memory-order release))
      gen)))

;; Synchronize Bucket-3 Ping-Pong active slot & monotonic commit generation after cross-process
;; `SIGKILL` recovery so standby takeover writes to `1 - active-slot` with strictly higher gen.
(def (staging-arena-bucket3-sync-recovered!
       (geom : staging-arena-geometry) (active-slot : :fixnum) (commit-gen : :fixnum)) => :fixnum
  (using (g geom :- staging-arena-geometry)
    (atomic-fxbox-set! g.b3-active-slot-af (fxand active-slot 1) (memory-order release))
    (let lp ()
      (let ((cur (atomic-fxbox-ref g.b3-commit-gen-af (memory-order acquire))))
        (if (fx>= cur commit-gen)
          cur
          (if (fx= (atomic-fxbox-compare-and-swap!
                     g.b3-commit-gen-af cur commit-gen (memory-order acquire-release))
                   cur)
            commit-gen
            (lp)))))))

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
