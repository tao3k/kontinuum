;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Clone Binary Wire Codec, Symmetric Buffered RX Reader, Pooled Zero-GC
;;; TX Burst Frame Coalescer, and Bit-31 Direct Raw Binary Slab Framing
;;; (`server/actor-protocol/wire-frame-codec.ss`).
;;;
;;; Frame header layout (4-byte big-endian unsigned int32, 3-way disjoint bits [31:30]):
;;;   - `00` (bits 31:30 = 0): standard `:std/actor/serde` `Envelope` (`len <= 16 MiB`).
;;;   - `01` (bit 30 = 1, `#x40000000`): typed binary fast-lane control RPC (`fast-rpc-codec.ss`).
;;;   - `10` (bit 31 = 1, `#x80000000`): raw zero-serde binary KV-slab frame:
;;;       `[2B actor-len][2B tag-len][4B stream-id][4B block-idx][actor-utf8][tag-utf8][raw-bytes]`
;;;     Legacy two-copy `(cons 'raw ...)` / `encode-raw-slab-body` /
;;;     `decode-raw-slab-body` paths have been removed.
;;; Grounded in `ActorWireCoalescingAndOverlapSafety.lean`,
;;; `ActorZeroGcPoolAndStripedMeshSafety.lean`, and
;;; `ActorFastRpcAndShmArenaSafety.lean`.

(import :std/io
        :std/string/utf8
        :std/sync/atomic
        :tao3k/kontinuum/server/actor-protocol/slab-buffer-pool)

(export max-wire-frame-bytes
        +wire-fast-rpc-flag+
        +wire-raw-flag+
        +wire-len-mask+
        wire-clean-for-encode?
        wire-clean-for-decode?
        wire-encode-slow
        wire-decode-slow
        wire-encode-value
        wire-decode-value
        write-u16-be!
        decode-u16-be
        write-u32-be!
        decode-u32-be
        write-u64-be!
        decode-u64-be
        tx-item-framed-bytes
        coalesce-wire-payloads-into!
        recycle-tx-item!
        recycle-tx-batch-items!
        encode-raw-slab-header
        encode-raw-slab-framed
        encode-raw-slab-framed-into!
        rx-buf-reader
        make-rx-buf
        rx-buf-read-exact-or-eof!
        rx-read-raw-slab-direct!)

(def max-wire-frame-bytes 16777216)  ;; 16 MiB safety cap per frame (< 2^30)
(def +wire-fast-rpc-flag+ #x40000000) ;; bit 30 = 1, bit 31 = 0 (typed binary control RPC)
(def +wire-raw-flag+      #x80000000) ;; bit 31 = 1, bit 30 = 0 (raw binary KV slab)
(def +wire-len-mask+      #x3fffffff) ;; lower 30 bits payload length

;; --- Single-pass zero-allocation dotted-pair codec ---

(def (%wire-pair-tag? v) => :boolean
  (and (pair? v) (eq? (car v) '__kont_pair)
       (pair? (cdr v)) (pair? (cddr v)) (null? (cdddr v))))

(def (wire-clean-for-encode? v) => :boolean
  (cond
   ((pair? v)
    (let lp ((cur v)) => :boolean
      (cond ((null? cur) #t)
            ((pair? cur) (and (wire-clean-for-encode? (car cur)) (lp (cdr cur))))
            (else #f))))
   ((vector? v)
    (let ((n (vector-length v)))
      (let lp ((i 0)) => :boolean
        (or (fx>= i n) (and (wire-clean-for-encode? (vector-ref v i)) (lp (fx+ i 1)))))))
   (else #t)))

(def (wire-clean-for-decode? v) => :boolean
  (cond
   ((pair? v)
    (and (not (%wire-pair-tag? v))
         (let lp ((cur v)) => :boolean
           (cond ((null? cur) #t)
                 ((pair? cur) (and (wire-clean-for-decode? (car cur)) (lp (cdr cur))))
                 (else (wire-clean-for-decode? cur))))))
   ((vector? v)
    (let ((n (vector-length v)))
      (let lp ((i 0)) => :boolean
        (or (fx>= i n) (and (wire-clean-for-decode? (vector-ref v i)) (lp (fx+ i 1)))))))
   (else #t)))

(def (%map-vec-sharing v clean? xform)
  (if (clean? v)
    v
    (let* ((n (vector-length v)) (out (make-vector n)))
      (let lp ((i 0))
        (when (fx< i n) (vector-set! out i (xform (vector-ref v i))) (lp (fx+ i 1))))
      out)))

(def (wire-encode-slow v)
  (cond
   ((pair? v)
    (if (wire-clean-for-encode? v)
      v
      (let lp ((cur v) (rev '()))
        (cond
         ((null? cur) (reverse rev))
         ((pair? cur) (lp (cdr cur) (cons (wire-encode-slow (car cur)) rev)))
         (else
          (let flp ((rs rev) (acc (wire-encode-slow cur)))
            (if (null? rs) acc (flp (cdr rs) (list '__kont_pair (car rs) acc)))))))))
   ((vector? v) (%map-vec-sharing v wire-clean-for-encode? wire-encode-slow))
   (else v)))

(def (wire-decode-slow v)
  (cond
   ((pair? v)
    (cond
     ((%wire-pair-tag? v) (cons (wire-decode-slow (cadr v)) (wire-decode-slow (caddr v))))
     ((wire-clean-for-decode? v) v)
     (else
      (let lp ((cur v) (rev '()))
        (cond
         ((null? cur) (reverse rev))
         ((pair? cur) (lp (cdr cur) (cons (wire-decode-slow (car cur)) rev)))
         (else
          (let flp ((rs rev) (acc (wire-decode-slow cur)))
            (if (null? rs) acc (flp (cdr rs) (cons (car rs) acc))))))))))
   ((vector? v) (%map-vec-sharing v wire-clean-for-decode? wire-decode-slow))
   (else v)))

(def (wire-encode-value v) (if (wire-clean-for-encode? v) v (wire-encode-slow v)))
(def (wire-decode-value v) (if (wire-clean-for-decode? v) v (wire-decode-slow v)))

;; --- Big-endian integer packing ---

(def (write-u16-be! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! buf off (fxand (fxarithmetic-shift-right v 8) #xff))
  (u8vector-set! buf (fx+ off 1) (fxand v #xff)))

(def (decode-u16-be (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (u8vector-ref buf off) 8)
         (u8vector-ref buf (fx+ off 1))))

(def (write-u32-be! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! buf off (fxand (fxarithmetic-shift-right v 24) #xff))
  (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right v 16) #xff))
  (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right v 8) #xff))
  (u8vector-set! buf (fx+ off 3) (fxand v #xff)))

(def (decode-u32-be (buf : :u8vector) (off : :fixnum := 0)) => :fixnum
  (fxior (fxarithmetic-shift-left (u8vector-ref buf off) 24)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 16)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 8)
         (u8vector-ref buf (fx+ off 3))))

;; Unsigned 64-bit big-endian packing safe across full `[0, 2^64 - 1]` range
;; (avoids Gambit 61-bit signed fixnum overflow for `fnv64` digests while keeping
;; 48-bit `epoch` values unboxed fixnums with zero bignum heap allocation).
(def (write-u64-be! (buf : :u8vector) (off : :fixnum) v) => :void
  (write-u32-be! buf off (:- (bitwise-and (arithmetic-shift v -32) #xffffffff) :fixnum))
  (write-u32-be! buf (fx+ off 4) (:- (bitwise-and v #xffffffff) :fixnum)))

(def (decode-u64-be (buf : :u8vector) (off : :fixnum := 0))
  (let ((hi (decode-u32-be buf off))
        (lo (decode-u32-be buf (fx+ off 4))))
    (if (fx= hi 0)
      lo
      (bitwise-ior (arithmetic-shift hi 32) lo))))

;; --- Canonical zero-legacy TX queue item variants ---
;;   - `:u8vector`                             -> envelope body (adds 4B len hdr, bit 31 = 0)
;;   - `(cons 'framed :u8vector)`              -> pre-framed oversized slab (zero-copy when cnt=1)
;;   - `#(pooled-framed buf used-len pool)`    -> pre-framed pooled slab (auto-recycled post-write)
;;   - `#(raw-parts hdr-u8 payload-u8)`        -> pre-framed header + immutable payload (single copy)

(def (tx-item-framed-bytes it) => :fixnum
  (cond
   ((pair? it) (u8vector-length (:- (cdr it) :u8vector)))
   ((vector? it)
    (let ((v (:- it :vector)))
      (if (eq? (vector-ref v 0) 'pooled-framed)
        (:- (vector-ref v 2) :fixnum)
        (fx+ (u8vector-length (:- (vector-ref v 1) :u8vector))
             (u8vector-length (:- (vector-ref v 2) :u8vector))))))
   (else (fx+ 4 (u8vector-length (:- it :u8vector))))))

(def (%copy-tx-item-into! (buf : :u8vector) (off : :fixnum) it) => :fixnum
  (cond
   ((pair? it)
    (let* ((p (:- (cdr it) :u8vector)) (len (u8vector-length p)))
      (when (fx> len 0) (subu8vector-move! p 0 len buf off))
      (fx+ off len)))
   ((vector? it)
    (let ((v (:- it :vector)))
      (if (eq? (vector-ref v 0) 'pooled-framed)
        (let ((p (:- (vector-ref v 1) :u8vector)) (len (:- (vector-ref v 2) :fixnum)))
          (when (fx> len 0) (subu8vector-move! p 0 len buf off))
          (fx+ off len))
        (let* ((hb (:- (vector-ref v 1) :u8vector))
               (pb (:- (vector-ref v 2) :u8vector))
               (hl (u8vector-length hb))
               (pl (u8vector-length pb)))
          (when (fx> hl 0) (subu8vector-move! hb 0 hl buf off))
          (when (fx> pl 0) (subu8vector-move! pb 0 pl buf (fx+ off hl)))
          (fx+ off hl pl)))))
   (else
    (let* ((p (:- it :u8vector)) (len (u8vector-length p)))
      (write-u32-be! buf off len)
      (when (fx> len 0) (subu8vector-move! p 0 len buf (fx+ off 4)))
      (fx+ off 4 len)))))

(def (recycle-tx-item! it) => :void
  (when (and (vector? it) (eq? (vector-ref (:- it :vector) 0) 'pooled-framed))
    (let ((v (:- it :vector)))
      (slab-pool-release! (:- (vector-ref v 3) slab-buffer-pool)
                          (:- (vector-ref v 1) :u8vector))))
  (void))

(def (recycle-tx-batch-items! (items : :list)) => :void
  (let lp ((xs items))
    (when (pair? xs)
      (recycle-tx-item! (car xs))
      (lp (cdr xs))))
  (void))

;; Pack `payloads` into caller-owned reusable `scratch` when it fits, or return a
;; single pre-framed `u8vector` directly with zero copy (`mode = 'direct | 'scratch | 'alloc`).
;; Only `[0..tot)` is valid; stale trailing bytes in `scratch` are never transmitted.
(def (coalesce-wire-payloads-into! (payloads : :list)
                                   (scratch :? :u8vector := #f)
                                   (total-bytes : :fixnum := -1))
  (cond
   ((and (pair? payloads) (null? (cdr payloads)) (pair? (car payloads)) (eq? (caar payloads) 'framed))
    (let ((u (:- (cdar payloads) :u8vector)))
      (values u (u8vector-length u) 'direct)))
   ((and (pair? payloads) (null? (cdr payloads)) (vector? (car payloads))
         (eq? (vector-ref (:- (car payloads) :vector) 0) 'pooled-framed))
    (let ((v (:- (car payloads) :vector)))
      (values (:- (vector-ref v 1) :u8vector) (:- (vector-ref v 2) :fixnum) 'direct)))
   (else
    (let* ((tot (if (fx>= total-bytes 0)
                  total-bytes
                  (let lp ((ps payloads) (acc 0))
                    (if (null? ps)
                      acc
                      (lp (cdr ps) (fx+ acc (tx-item-framed-bytes (car ps))))))))
           (use-scratch? (and scratch (fx<= tot (u8vector-length (:- scratch :u8vector)))))
           (buf (if use-scratch? (:- scratch :u8vector) (make-u8vector tot))))
      (let lp ((ps payloads) (off 0))
        (when (pair? ps)
          (lp (cdr ps) (%copy-tx-item-into! buf off (car ps)))))
      (values buf tot (if use-scratch? 'scratch 'alloc))))))

;; --- Zero-serde raw binary KV-slab codec (bit 31 = 1) ---

(def (%write-raw-slab-header-into! (dst : :u8vector) (ab : :u8vector) (al : :fixnum)
                                   (tb : :u8vector) (tl : :fixnum)
                                   (sid : :fixnum) (bidx : :fixnum) (body-len : :fixnum))
  => :void
  (write-u32-be! dst 0 (fxior +wire-raw-flag+ body-len))
  (write-u16-be! dst 4 al)
  (write-u16-be! dst 6 tl)
  (write-u32-be! dst 8 (fxand sid #xffffffff))
  (write-u32-be! dst 12 (fxand bidx #xffffffff))
  (when (fx> al 0) (subu8vector-move! ab 0 al dst 16))
  (when (fx> tl 0) (subu8vector-move! tb 0 tl dst (fx+ 16 al)))
  (void))

;; Pre-framed Bit-31 header `[4B bit31|body-len][2B al][2B tl][4B sid][4B bidx][actor][tag]`.
(def (encode-raw-slab-header (actor-name : :string) (tag : :string)
                             (stream-id : :fixnum) (block-idx : :fixnum)
                             (payload-len : :fixnum))
  => :u8vector
  (let* ((ab (string->utf8 actor-name)) (tb (string->utf8 tag))
         (al (u8vector-length ab)) (tl (u8vector-length tb))
         (body-len (fx+ 12 al tl payload-len)))
    (when (or (fx< payload-len 0) (fx> al 65535) (fx> tl 65535) (fx> body-len max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl payload-len))
    (let ((hdr (make-u8vector (fx+ 16 al tl))))
      (%write-raw-slab-header-into! hdr ab al tb tl stream-id block-idx body-len)
      hdr)))

;; Single-copy exact-sized pre-framed Bit-31 raw slab (includes 4B length header).
(def (encode-raw-slab-framed (actor-name : :string) (tag : :string)
                             (stream-id : :fixnum) (block-idx : :fixnum)
                             (raw-bytes : :u8vector))
  => :u8vector
  (let* ((ab (string->utf8 actor-name)) (tb (string->utf8 tag))
         (al (u8vector-length ab)) (tl (u8vector-length tb))
         (rl (u8vector-length raw-bytes))
         (body-len (fx+ 12 al tl rl)))
    (when (or (fx> al 65535) (fx> tl 65535) (fx> body-len max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl rl))
    (let ((out (make-u8vector (fx+ 4 body-len))))
      (%write-raw-slab-header-into! out ab al tb tl stream-id block-idx body-len)
      (when (fx> rl 0) (subu8vector-move! raw-bytes 0 rl out (fx+ 16 al tl)))
      out)))

;; Zero-GC mutation-safe pre-framed slab using `pool`; returns either
;; `#(pooled-framed buf used-len pool)` or `(cons 'framed u8)` when oversized.
(def (encode-raw-slab-framed-into! (actor-name : :string) (tag : :string)
                                   (stream-id : :fixnum) (block-idx : :fixnum)
                                   (raw-bytes : :u8vector) (pool : slab-buffer-pool))
  (let* ((ab (string->utf8 actor-name)) (tb (string->utf8 tag))
         (al (u8vector-length ab)) (tl (u8vector-length tb))
         (rl (u8vector-length raw-bytes))
         (body-len (fx+ 12 al tl rl))
         (framed-len (fx+ 4 body-len)))
    (when (or (fx> al 65535) (fx> tl 65535) (fx> body-len max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl rl))
    (let-values (((out pooled?) (slab-pool-acquire! pool framed-len)))
      (let ((bv (:- out :u8vector)))
        (%write-raw-slab-header-into! bv ab al tb tl stream-id block-idx body-len)
        (when (fx> rl 0) (subu8vector-move! raw-bytes 0 rl bv (fx+ 16 al tl)))
        (if pooled?
          (values (vector 'pooled-framed bv framed-len pool) framed-len)
          (values (cons 'framed bv) framed-len))))))

;; --- Symmetric buffered RX reader (drains coalesced TLS/mux bursts in 1 read!) ---

(defstruct rx-buf-reader
  ((reader  : Reader)
   (buf     : :u8vector)
   (cap     :- :fixnum)
   (pos     :- :fixnum)
   (end     :- :fixnum)
   (reads-b : :t))
  final: #t)

(def (make-rx-buf (reader : Reader) reads-box (cap : :fixnum := 524288))
  => rx-buf-reader
  (make-rx-buf-reader reader (make-u8vector cap) cap 0 0 reads-box))

(def (rx-buf-read-exact-or-eof! (br : rx-buf-reader) (dst : :u8vector) (len : :fixnum))
  => :boolean
  (let ((avail (fx- br.end br.pos)))
    (cond
     ((fx= len 0) #t)
     ((fx>= avail len)
      (subu8vector-move! br.buf br.pos (fx+ br.pos len) dst 0)
      (set! br.pos (fx+ br.pos len))
      #t)
     (else
      (let ((copied 0))
        (when (fx> avail 0)
          (subu8vector-move! br.buf br.pos br.end dst 0)
          (set! copied avail)
          (set! br.pos 0)
          (set! br.end 0))
        (let loop ((off copied :- :fixnum))
          => :boolean
          (let ((rem (fx- len off)))
            (cond
             ((fx<= rem 0) #t)
             ((fx>= rem br.cap)
              (let ((n (Reader-read br.reader dst off len 0)))
                (atomic-fxbox-fetch-add! br.reads-b 1 (memory-order relaxed))
                (if (fx= n 0)
                  (if (fx= off 0)
                    #f
                    (begin (error "unexpected EOF mid-frame" off len) #f))
                  (loop (fx+ off n)))))
             (else
              (let ((n (Reader-read br.reader br.buf 0 br.cap 0)))
                (atomic-fxbox-fetch-add! br.reads-b 1 (memory-order relaxed))
                (cond
                 ((fx= n 0)
                  (if (fx= off 0)
                    #f
                    (begin (error "unexpected EOF mid-frame" off len) #f)))
                 ((fx>= n rem)
                  (subu8vector-move! br.buf 0 rem dst off)
                  (set! br.pos rem)
                  (set! br.end n)
                  #t)
                 (else
                  (subu8vector-move! br.buf 0 n dst off)
                  (set! br.pos 0)
                  (set! br.end 0)
                  (loop (fx+ off n))))))))))))))

;; Direct two-stage pooled Bit-31 raw-slab RX decoder: reads fixed 12B header and
;; UTF-8 metadata into actor-private scratch, then acquires exact-size `payload`
;; from `rx-pool` when provided (zero 64 KiB GC alloc in steady state!).
(def (rx-read-raw-slab-direct! (br : rx-buf-reader)
                               (peer-did : :string)
                               (body-len : :fixnum)
                               (hdr12 : :u8vector)
                               (meta-scratch : :u8vector)
                               (rx-pool :? slab-buffer-pool := #f))
  (when (fx< body-len 12)
    (error "truncated raw slab frame header" body-len))
  (unless (rx-buf-read-exact-or-eof! br hdr12 12)
    (error "unexpected EOF in raw slab header" body-len))
  (let* ((al (decode-u16-be hdr12 0))
         (tl (decode-u16-be hdr12 2))
         (sid (decode-u32-be hdr12 4))
         (bidx (decode-u32-be hdr12 8))
         (mlen (fx+ al tl))
         (hdr-end (fx+ 12 mlen)))
    (when (fx> hdr-end body-len)
      (error "corrupt raw slab frame lengths" al tl body-len))
    (let ((mbuf (if (fx<= mlen (u8vector-length meta-scratch))
                  meta-scratch
                  (make-u8vector mlen))))
      (when (fx> mlen 0)
        (unless (rx-buf-read-exact-or-eof! br mbuf mlen)
          (error "unexpected EOF in raw slab metadata" mlen body-len)))
      (let ((actor-name (utf8->string mbuf 0 al))
            (tag        (utf8->string mbuf al mlen))
            (rl         (fx- body-len hdr-end)))
        (let-values (((payload from-pool?)
                      (if rx-pool
                        (slab-pool-acquire! (:- rx-pool slab-buffer-pool) rl exact?: #t)
                        (values (make-u8vector rl) #f))))
          (let ((pb (:- payload :u8vector)))
            (with-catch
              (lambda (e)
                (when (and from-pool? rx-pool)
                  (slab-pool-release! (:- rx-pool slab-buffer-pool) pb))
                (raise e))
              (lambda ()
                (when (fx> rl 0)
                  (unless (rx-buf-read-exact-or-eof! br pb rl)
                    (error "unexpected EOF in raw slab payload" rl body-len)))))
            (values actor-name (vector 'kont-raw-slab peer-did tag sid bidx pb))))))))
