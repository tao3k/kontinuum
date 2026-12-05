;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Clone Binary Wire Codec, Symmetric 64 KiB RX Buffered Reader, TX Burst
;;; Frame Coalescer, and Bit-31 Zero-Serde Raw Binary Slab Framing
;;; (`server/actor-protocol/wire-frame-codec.ss`, split from `ensemble-host.ss`).
;;;
;;; Frame header layout (4-byte big-endian unsigned int32):
;;;   - Bit 31 == 0: standard `:std/actor/serde` `Envelope` bytes (`len <= 16 MiB`).
;;;   - Bit 31 == 1: raw zero-serde binary KV-slab / fast-lane frame:
;;;       `[2B actor-len][2B tag-len][4B stream-id][4B block-idx][actor-utf8][tag-utf8][raw-bytes]`
;;;     Bypasses `marshal-envelope` / `unmarshal-envelope` completely (`T_ipc` line-rate).
;;; Grounded in `dev/proofs/lean/ActorWireCoalescingAndOverlapSafety.lean`.

(import :std/io
        :std/string/utf8
        :std/sync/atomic)

(export max-wire-frame-bytes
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
        tx-item-framed-bytes
        coalesce-wire-payloads-into!
        coalesce-wire-payloads
        encode-raw-slab-header
        encode-raw-slab-framed
        encode-raw-slab-body
        decode-raw-slab-body
        rx-buf-reader
        make-rx-buf
        rx-buf-read-exact-or-eof!
        rx-read-raw-slab-direct!)

(def max-wire-frame-bytes 16777216) ;; 16 MiB safety cap per frame (< 2^31)
(def +wire-raw-flag+      #x80000000)
(def +wire-len-mask+      #x7fffffff)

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

;; Wire TX queue item variants:
;;   - `:u8vector`                        -> standard envelope body (adds 4B len hdr, bit 31 = 0)
;;   - `(cons 'raw :u8vector)`            -> raw slab body (adds 4B len hdr, bit 31 = 1)
;;   - `(cons 'framed :u8vector)`         -> pre-framed bytes including 4B hdr (zero-copy when cnt=1)
;;   - `#(raw-parts hdr-u8 payload-u8)`   -> pre-framed header + immutable payload (single copy!)
(def (tx-item-framed-bytes it) => :fixnum
  (cond
   ((pair? it)
    (let ((u (:- (cdr it) :u8vector)))
      (if (eq? (car it) 'framed)
        (u8vector-length u)
        (fx+ 4 (u8vector-length u)))))
   ((vector? it)
    (let ((v (:- it :vector)))
      (fx+ (u8vector-length (:- (vector-ref v 1) :u8vector))
           (u8vector-length (:- (vector-ref v 2) :u8vector)))))
   (else
    (fx+ 4 (u8vector-length (:- it :u8vector))))))

(def (%copy-tx-item-into! (buf : :u8vector) (off : :fixnum) it) => :fixnum
  (cond
   ((pair? it)
    (let* ((tag (car it))
           (p   (:- (cdr it) :u8vector))
           (len (u8vector-length p)))
      (if (eq? tag 'framed)
        (begin
          (when (fx> len 0) (subu8vector-move! p 0 len buf off))
          (fx+ off len))
        (let ((hdr (if (eq? tag 'raw) (fxior +wire-raw-flag+ len) len)))
          (write-u32-be! buf off hdr)
          (when (fx> len 0) (subu8vector-move! p 0 len buf (fx+ off 4)))
          (fx+ off 4 len)))))
   ((vector? it)
    (let* ((v  (:- it :vector))
           (hb (:- (vector-ref v 1) :u8vector))
           (pb (:- (vector-ref v 2) :u8vector))
           (hl (u8vector-length hb))
           (pl (u8vector-length pb)))
      (when (fx> hl 0) (subu8vector-move! hb 0 hl buf off))
      (when (fx> pl 0) (subu8vector-move! pb 0 pl buf (fx+ off hl)))
      (fx+ off hl pl)))
   (else
    (let* ((p   (:- it :u8vector))
           (len (u8vector-length p)))
      (write-u32-be! buf off len)
      (when (fx> len 0) (subu8vector-move! p 0 len buf (fx+ off 4)))
      (fx+ off 4 len)))))

;; Pack `payloads` into caller-owned reusable `scratch` when it fits, or return a
;; single pre-framed `u8vector` directly with zero copy (`mode = 'direct | 'scratch | 'alloc`).
;; Only `[0..tot)` is valid; stale trailing bytes in `scratch` are never transmitted.
(def (coalesce-wire-payloads-into! (payloads : :list)
                                   (scratch :? :u8vector := #f)
                                   (total-bytes : :fixnum := -1))
  (if (and (pair? payloads) (null? (cdr payloads))
           (pair? (car payloads)) (eq? (caar payloads) 'framed))
    (let ((u (:- (cdar payloads) :u8vector)))
      (values u (u8vector-length u) 'direct))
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
      (values buf tot (if use-scratch? 'scratch 'alloc)))))

;; Pack a list of payloads into ONE contiguous freshly-sized framed `u8vector`.
(def (coalesce-wire-payloads (payloads : :list) (total-bytes : :fixnum := -1))
  => :u8vector
  (let-values (((buf _tot _mode) (coalesce-wire-payloads-into! payloads #f total-bytes)))
    (:- buf :u8vector)))

;; --- Zero-serde raw binary KV-slab codec (bit 31 = 1) ---

;; Pre-framed Bit-31 header `[4B bit31|body-len][2B al][2B tl][4B sid][4B bidx][actor][tag]`.
(def (encode-raw-slab-header (actor-name : :string)
                             (tag : :string)
                             (stream-id : :fixnum)
                             (block-idx : :fixnum)
                             (payload-len : :fixnum))
  => :u8vector
  (let* ((ab (string->utf8 actor-name))
         (tb (string->utf8 tag))
         (al (u8vector-length ab))
         (tl (u8vector-length tb))
         (body-len (fx+ 12 al tl payload-len)))
    (when (or (fx< payload-len 0) (fx> al 65535) (fx> tl 65535) (fx> body-len max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl payload-len))
    (let ((hdr (make-u8vector (fx+ 16 al tl))))
      (write-u32-be! hdr 0 (fxior +wire-raw-flag+ body-len))
      (write-u16-be! hdr 4 al)
      (write-u16-be! hdr 6 tl)
      (write-u32-be! hdr 8 (fxand stream-id #xffffffff))
      (write-u32-be! hdr 12 (fxand block-idx #xffffffff))
      (when (fx> al 0) (subu8vector-move! ab 0 al hdr 16))
      (when (fx> tl 0) (subu8vector-move! tb 0 tl hdr (fx+ 16 al)))
      hdr)))

;; Single-copy mutation-safe pre-framed Bit-31 raw slab (includes 4B length header).
(def (encode-raw-slab-framed (actor-name : :string)
                             (tag : :string)
                             (stream-id : :fixnum)
                             (block-idx : :fixnum)
                             (raw-bytes : :u8vector))
  => :u8vector
  (let* ((ab (string->utf8 actor-name))
         (tb (string->utf8 tag))
         (al (u8vector-length ab))
         (tl (u8vector-length tb))
         (rl (u8vector-length raw-bytes))
         (body-len (fx+ 12 al tl rl)))
    (when (or (fx> al 65535) (fx> tl 65535) (fx> body-len max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl rl))
    (let ((out (make-u8vector (fx+ 4 body-len))))
      (write-u32-be! out 0 (fxior +wire-raw-flag+ body-len))
      (write-u16-be! out 4 al)
      (write-u16-be! out 6 tl)
      (write-u32-be! out 8 (fxand stream-id #xffffffff))
      (write-u32-be! out 12 (fxand block-idx #xffffffff))
      (when (fx> al 0) (subu8vector-move! ab 0 al out 16))
      (when (fx> tl 0) (subu8vector-move! tb 0 tl out (fx+ 16 al)))
      (when (fx> rl 0) (subu8vector-move! raw-bytes 0 rl out (fx+ 16 al tl)))
      out)))

(def (encode-raw-slab-body (actor-name : :string)
                           (tag : :string)
                           (stream-id : :fixnum)
                           (block-idx : :fixnum)
                           (raw-bytes : :u8vector))
  => :u8vector
  (let* ((ab (string->utf8 actor-name))
         (tb (string->utf8 tag))
         (al (u8vector-length ab))
         (tl (u8vector-length tb))
         (rl (u8vector-length raw-bytes))
         (tot (fx+ 12 al tl rl)))
    (when (or (fx> al 65535) (fx> tl 65535) (fx> tot max-wire-frame-bytes))
      (error "raw slab frame out of bounds" al tl rl))
    (let ((out (make-u8vector tot)))
      (write-u16-be! out 0 al)
      (write-u16-be! out 2 tl)
      (write-u32-be! out 4 (fxand stream-id #xffffffff))
      (write-u32-be! out 8 (fxand block-idx #xffffffff))
      (when (fx> al 0) (subu8vector-move! ab 0 al out 12))
      (when (fx> tl 0) (subu8vector-move! tb 0 tl out (fx+ 12 al)))
      (when (fx> rl 0) (subu8vector-move! raw-bytes 0 rl out (fx+ 12 al tl)))
      out)))

(def (decode-raw-slab-body (peer-did : :string) (body : :u8vector))
  (let ((blen (u8vector-length body)))
    (when (fx< blen 12)
      (error "truncated raw slab frame header" blen))
    (let* ((al (decode-u16-be body 0))
           (tl (decode-u16-be body 2))
           (sid (decode-u32-be body 4))
           (bidx (decode-u32-be body 8))
           (hdr-end (fx+ 12 al tl)))
      (when (fx> hdr-end blen)
        (error "corrupt raw slab frame lengths" al tl blen))
      (let* ((actor-name (utf8->string body 12 (fx+ 12 al)))
             (tag        (utf8->string body (fx+ 12 al) hdr-end))
             (rl         (fx- blen hdr-end))
             (payload    (make-u8vector rl)))
        (when (fx> rl 0)
          (subu8vector-move! body hdr-end blen payload 0))
        (values actor-name (vector 'kont-raw-slab peer-did tag sid bidx payload))))))

;; --- Symmetric 64 KiB buffered RX reader (drains coalesced TLS bursts in 1 read!) ---

(defstruct rx-buf-reader
  ((reader  : Reader)
   (buf     : :u8vector)
   (cap     :- :fixnum)
   (pos     :- :fixnum)
   (end     :- :fixnum)
   (reads-b : :t))
  final: #t)

(def (make-rx-buf (reader : Reader) reads-box (cap : :fixnum := 65536))
  => rx-buf-reader
  (make-rx-buf-reader reader (make-u8vector cap) cap 0 0 reads-box))

;; Read exact `len` bytes into `dst[0..len)`. Returns `#f` ONLY on clean EOF at byte 0;
;; raises on mid-frame EOF. Drains buffered coalesced bytes with 0 TLS syscalls.
(def (rx-buf-read-exact-or-eof! (br : rx-buf-reader) (dst : :u8vector) (len : :fixnum))
  => :boolean
  (let ((avail (fx- br.end br.pos)))
    (cond
     ((fx= len 0) #t)
     ((fx>= avail len)
      ;; Zero-syscall fast path: entire frame already sitting in RX buffer!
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
              ;; Large raw KV slab bypass: read directly into `dst` without double-copy!
              (let ((n (Reader-read br.reader dst off len 0)))
                (atomic-fxbox-fetch-add! br.reads-b 1 (memory-order relaxed))
                (if (fx= n 0)
                  (if (fx= off 0)
                    #f
                    (begin (error "unexpected EOF mid-frame" off len) #f))
                  (loop (fx+ off n)))))
             (else
              ;; Refill up to 64 KiB in ONE single TLS `Reader-read` call (`min=0` = zero delay!).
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

;; Direct two-stage Bit-31 raw-slab RX decoder: reads fixed 12B header and small
;; UTF-8 metadata into actor-private reusable scratch buffers, then reads the raw
;; payload straight into its final `u8vector` (zero intermediate full-frame copy!).
(def (rx-read-raw-slab-direct! (br : rx-buf-reader)
                               (peer-did : :string)
                               (body-len : :fixnum)
                               (hdr12 : :u8vector)
                               (meta-scratch : :u8vector))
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
      (let* ((actor-name (utf8->string mbuf 0 al))
             (tag        (utf8->string mbuf al mlen))
             (rl         (fx- body-len hdr-end))
             (payload    (make-u8vector rl)))
        (when (fx> rl 0)
          (unless (rx-buf-read-exact-or-eof! br payload rl)
            (error "unexpected EOF in raw slab payload" rl body-len)))
        (values actor-name (vector 'kont-raw-slab peer-did tag sid bidx payload))))))
