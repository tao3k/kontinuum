;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-wire`
;;; Feature:   ActorOffheapLanePipelineProtocol
;;;
;;; Pure-Scheme wire framing, OpenSSL 3 Encrypt-then-MAC AEAD/HMAC/IV helpers,
;;; IPv4 address parsing, exact stream I/O loops, and SHM ring validation
;;; supporting `runtime/emmu-kv/offheap-tcp-lane.ss`.

(import 
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-transport-localhost4 host-transport-ip4-address host-transport-socket-close! host-transport-reader-read host-transport-writer-write)
        :std/string/utf8
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-aead-available? host-crypto-hmac-sha256)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-be! u8-ref-u32-be u8-put-u64-be! u8-ref-u64-be)
        :tao3k/kontinuum/std/lease/shm-slab-engine
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-loopback-address?))

(export +tcp-frame-magic+
        +tcp-hdr-bytes+
        +tcp-iv-bytes+
        +tcp-tag-bytes+
        +tcp-flag-aead+
        +tcp-flag-digest+
        +tcp-known-flags+
        +tcp-max-seq+
        +tcp-wait-timeout+
        tcp-aead-available?
        tcp-aead-version-num
        tcp-put-word-be!
        tcp-get-word-be
        tcp-put-wide-be!
        tcp-get-wide-be
        tcp-ct-equal?
        tcp-derive-subkeys
        tcp-compute-frame-tag
        tcp-make-frame-iv
        tcp-iv-seq
        tcp-iv-ctr
        tcp-parse-ipv-addr
        tcp-read-exact!
        tcp-write-all!
        tcp-ring-open-valid?
        tcp-close-vector-prefix! offheap-tcp-wire-fault-count reset-offheap-tcp-wire-fault-count!)

(def *offheap-tcp-wire-fault-count* (make-atomic-fxbox 0))
(def (offheap-tcp-wire-fault-count) => :fixnum (atomic-fxbox-ref *offheap-tcp-wire-fault-count* (memory-order acquire)))
(def (reset-offheap-tcp-wire-fault-count!) => :void (atomic-fxbox-set! *offheap-tcp-wire-fault-count* 0 (memory-order release)) (void))
(def (%offheap-tcp-wire-record-fault! _e) (atomic-fxbox-fetch-add! *offheap-tcp-wire-fault-count* 1 (memory-order relaxed)) (void))

(def +tcp-frame-magic+  #x4B4F4831)
(def +tcp-hdr-bytes+    40)
(def +tcp-iv-bytes+     16)
(def +tcp-tag-bytes+    32)
(def +tcp-flag-aead+    1)
(def +tcp-flag-digest+  2)
(def +tcp-known-flags+  3)
(def +tcp-max-seq+      (arithmetic-shift 1 48))
(def +tcp-enc-domain+   (string->utf8 "kont-offheap-tcp-enc-v1"))
(def +tcp-mac-domain+   (string->utf8 "kont-offheap-tcp-mac-v1"))
(def +tcp-wait-timeout+ (gensym 'offheap-tcp-wait-timeout))

(def (tcp-aead-available?) => :boolean
  (host-crypto-aead-available?))

(def (tcp-aead-version-num)
  (if (tcp-aead-available?) #x30000000 0))

(def (tcp-put-word-be! (buf : :u8vector) (off : :fixnum) val) (u8-put-u32-be! buf off val))
(def (tcp-get-word-be  (buf : :u8vector) (off : :fixnum))     (u8-ref-u32-be buf off))
(def (tcp-put-wide-be! (buf : :u8vector) (off : :fixnum) val) (u8-put-u64-be! buf off val))
(def (tcp-get-wide-be  (buf : :u8vector) (off : :fixnum))     (u8-ref-u64-be buf off))

(def (tcp-ct-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0) (diff 0))
           (if (fx>= i n)
             (fx= diff 0)
             (lp (fx+ i 1)
                 (fxior diff (fxxor (u8vector-ref a i) (u8vector-ref b i)))))))))

(def (tcp-derive-subkeys (key : :u8vector))
  (values (host-crypto-hmac-sha256 key +tcp-enc-domain+)
          (host-crypto-hmac-sha256 key +tcp-mac-domain+)))

(def (tcp-compute-frame-tag (k-mac : :u8vector) (hdr : :u8vector)
                            (iv : :u8vector) (ct : :u8vector)) => :u8vector
  (let* ((hlen (u8vector-length hdr))
         (ilen (u8vector-length iv))
         (clen (u8vector-length ct))
         (msg  (make-u8vector (fx+ hlen ilen clen))))
    (subu8vector-move! hdr 0 hlen msg 0)
    (subu8vector-move! iv 0 ilen msg hlen)
    (subu8vector-move! ct 0 clen msg (fx+ hlen ilen))
    (host-crypto-hmac-sha256 k-mac msg)))

;; 16-byte AES-256-CTR IV layout:
;;   [0..3]   random 32-bit per-session salt
;;   [4..5]   16-bit big-endian lane ID
;;   [6..11]  48-bit big-endian monotonic per-lane sequence
;;   [12..15] 32-bit zero initial AES-CTR block counter (0 carry into nonce)
(def (tcp-make-frame-iv (salt : :u8vector) (lane-id : :fixnum) seq) => :u8vector
  (let ((iv (make-u8vector +tcp-iv-bytes+ 0)))
    (subu8vector-move! salt 0 4 iv 0)
    (u8vector-set! iv 4 (fxand (fxarithmetic-shift lane-id -8) #xff))
    (u8vector-set! iv 5 (fxand lane-id #xff))
    (u8vector-set! iv 6  (:- (bitwise-and (arithmetic-shift seq -40) #xff) :fixnum))
    (u8vector-set! iv 7  (:- (bitwise-and (arithmetic-shift seq -32) #xff) :fixnum))
    (u8vector-set! iv 8  (:- (bitwise-and (arithmetic-shift seq -24) #xff) :fixnum))
    (u8vector-set! iv 9  (:- (bitwise-and (arithmetic-shift seq -16) #xff) :fixnum))
    (u8vector-set! iv 10 (:- (bitwise-and (arithmetic-shift seq -8)  #xff) :fixnum))
    (u8vector-set! iv 11 (:- (bitwise-and seq #xff) :fixnum))
    iv))

(def (tcp-iv-seq (iv : :u8vector))
  (bitwise-ior
    (arithmetic-shift (u8vector-ref iv 6) 40)
    (arithmetic-shift (u8vector-ref iv 7) 32)
    (arithmetic-shift (u8vector-ref iv 8) 24)
    (arithmetic-shift (u8vector-ref iv 9) 16)
    (arithmetic-shift (u8vector-ref iv 10) 8)
    (u8vector-ref iv 11)))

(def (tcp-iv-ctr (iv : :u8vector))
  (tcp-get-word-be iv 12))

(def (tcp-parse-ipv-addr (ip-str : :string))
  (if (host-loopback-address? ip-str)
    host-transport-localhost4
    (let ((parts (string-split ip-str #\.)))
      (unless (fx= (length parts) 4)
        (error "invalid ipv4 address" ip-str))
      (let ((u8 (make-u8vector 4 0)))
        (let lp ((i 0) (xs parts))
          (unless (null? xs)
            (let ((n (string->number (car xs))))
              (unless (and (fixnum? n) (fx>= n 0) (fx<= n 255))
                (error "invalid ipv4 octet" ip-str))
              (u8vector-set! u8 i n)
              (lp (fx+ i 1) (cdr xs)))))
        (host-transport-ip4-address u8)))))

(def (tcp-read-exact! reader (buf : :u8vector) (n : :fixnum)) => :boolean
  (let lp ((off 0))
    (if (fx>= off n)
      #t
      (let ((got (host-transport-reader-read reader buf off n)))
        (if (fx<= got 0)
          #f
          (lp (fx+ off got)))))))

(def (tcp-write-all! writer (buf : :u8vector) (n : :fixnum)) => :void
  (let lp ((off 0))
    (when (fx< off n)
      (let ((put (host-transport-writer-write writer buf off n)))
        (when (fx<= put 0) (error "tcp-data-lane short write"))
        (lp (fx+ off put))))))

(def (tcp-ring-open-valid? ring) => :boolean
  (and (shm-ring-handle? ring)
       (fx= (atomic-fxbox-ref (shm-ring-handle-closed-b ring) (memory-order acquire)) 0)
       (fx> (shm-engine-slot-bytes ring) 0)))

(def (tcp-close-vector-prefix! (vec : :vector) (count : :fixnum)) => :void
  (let lp ((i 0))
    (when (fx< i count)
      (let ((sk (vector-ref vec i)))
        (when sk
          (vector-set! vec i #f)
          (with-catch %offheap-tcp-wire-record-fault! (lambda () (host-transport-socket-close! sk)))))
      (lp (fx+ i 1))))
  (void))
