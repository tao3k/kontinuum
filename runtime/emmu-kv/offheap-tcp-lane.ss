;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme True-SMP Striped TCP + OpenSSL 3 Encrypt-then-MAC AEAD Data Plane
;;; (`runtime/emmu-kv/offheap-tcp-lane.ss`, ADR-0188).
;;;
;;; Zero custom C networking or dlopen crypto: uses Gerbil's native `:std/io`
;;; TCP sockets, True-SMP OS threads, and OpenSSL 3 `:std/crypto/cipher`
;;; (`AES-256-CTR`) + `:std/crypto/hmac` (`HMAC-SHA256`) with constant-time
;;; tag verification and `Audit0ULP` Castagnoli CRC32C-64 integrity checks.

(import :std/io
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/crypto/cipher
        :std/crypto/hmac
        :std/crypto/libcrypto
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine)

(export tcp-aead-available?
        tcp-aead-version-num
        (struct-out tcp-data-server)
        open-tcp-data-server!
        tcp-server-ports
        tcp-server-wait-recv!
        tcp-server-stats
        close-tcp-data-server!
        (struct-out tcp-data-client)
        connect-tcp-data-client!
        tcp-client-send-batch!
        tcp-client-flush!
        tcp-client-stats
        close-tcp-data-client!)

(def +tcp-frame-magic+   #x4B4F4831)
(def +tcp-hdr-bytes+     40)
(def +tcp-iv-bytes+      16)
(def +tcp-tag-bytes+     32)
(def +tcp-flag-aead+     1)
(def +tcp-flag-digest64+ 2)
(def +tcp-enc-domain+    (string->utf8 "kont-offheap-tcp-enc-v1"))
(def +tcp-mac-domain+    (string->utf8 "kont-offheap-tcp-mac-v1"))

(def (tcp-aead-available?) => :boolean
  (and (not (not (EVP_aes_256_ctr)))
       (not (not (EVP_sha256)))))

(def (tcp-aead-version-num)
  (if (tcp-aead-available?) #x30000000 0))

(def (%put-u32-be! (buf : :u8vector) (off : :fixnum) val)
  (u8vector-set! buf off (:- (bitwise-and (arithmetic-shift val -24) #xff) :fixnum))
  (u8vector-set! buf (fx+ off 1) (:- (bitwise-and (arithmetic-shift val -16) #xff) :fixnum))
  (u8vector-set! buf (fx+ off 2) (:- (bitwise-and (arithmetic-shift val -8) #xff) :fixnum))
  (u8vector-set! buf (fx+ off 3) (:- (bitwise-and val #xff) :fixnum)))

(def (%get-u32-be (buf : :u8vector) (off : :fixnum))
  (bitwise-ior (arithmetic-shift (u8vector-ref buf off) 24)
               (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 16)
               (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 8)
               (u8vector-ref buf (fx+ off 3))))

(def (%put-u64-be! (buf : :u8vector) (off : :fixnum) val)
  (%put-u32-be! buf off (bitwise-and (arithmetic-shift val -32) #xffffffff))
  (%put-u32-be! buf (fx+ off 4) (bitwise-and val #xffffffff)))

(def (%get-u64-be (buf : :u8vector) (off : :fixnum))
  (bitwise-ior (arithmetic-shift (%get-u32-be buf off) 32)
               (%get-u32-be buf (fx+ off 4))))

(def (%ct-u8-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0) (diff 0))
           (if (fx>= i n)
             (fx= diff 0)
             (lp (fx+ i 1) (fxior diff (fxxor (u8vector-ref a i) (u8vector-ref b i)))))))))

(def (%derive-subkeys (key32 : :u8vector))
  (values (hmac-sha256 key32 +tcp-enc-domain+)
          (hmac-sha256 key32 +tcp-mac-domain+)))

(def (%compute-frame-tag (k-mac : :u8vector) (hdr : :u8vector)
                         (iv : :u8vector) (ct : :u8vector)) => :u8vector
  (let* ((hlen (u8vector-length hdr))
         (ilen (u8vector-length iv))
         (clen (u8vector-length ct))
         (msg  (make-u8vector (fx+ hlen ilen clen))))
    (subu8vector-move! hdr 0 hlen msg 0)
    (subu8vector-move! iv 0 ilen msg hlen)
    (subu8vector-move! ct 0 clen msg (fx+ hlen ilen))
    (hmac-sha256 k-mac msg)))

(def (%make-frame-iv (lane-id : :fixnum) seq) => :u8vector
  (let ((iv (make-u8vector +tcp-iv-bytes+ 0)))
    (%put-u32-be! iv 0 lane-id)
    (%put-u64-be! iv 4 seq)
    (%put-u32-be! iv 12 (fxand (fx+ (fx* lane-id 2654435761) (:- (bitwise-and seq #xffffffff) :fixnum)) #xffffffff))
    iv))

(def (%parse-ipv4 (ip-str : :string))
  (if (or (string=? ip-str "127.0.0.1") (string=? ip-str "localhost"))
    localhost4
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
        (IP4Address u8)))))

(def (%read-exact! reader (buf : :u8vector) (n : :fixnum)) => :boolean
  (let lp ((off 0))
    (if (fx>= off n)
      #t
      (let ((got (Reader-read reader buf off n)))
        (if (fx<= got 0)
          #f
          (lp (fx+ off got)))))))

(def (%write-all! writer (buf : :u8vector) (n : :fixnum)) => :void
  (let lp ((off 0))
    (when (fx< off n)
      (let ((put (Writer-write writer buf off n)))
        (when (fx<= put 0) (error "tcp-data-lane short write"))
        (lp (fx+ off put))))))

;; --- Striped TCP + AEAD Server ---

(defstruct tcp-data-server
  ((dst-ring      : shm-ring-handle)
   (n-lanes       : :fixnum)
   (ports         : :list)
   (aead?         : :boolean)
   (require-0ulp? : :boolean)
   (auto-rec?     : :boolean)
   (k-enc         : :t)
   (k-mac         : :t)
   (listeners     : :vector)
   (active-socks  : :vector)
   (threads       : :vector)
   (closed-b      : :t)
   (rx-mu         : :t)
   (rx-cv         : :t)
   (recv-slabs    : :t)
   (recv-bytes    : :t)
   (auth-fails    : :t)
   (digest-fails  : :t)
   (io-errors     : :t))
  final: #t)

(def (%server-handle-conn! (s : tcp-data-server) sock)
  (let* ((rd (StreamSocket-reader sock))
         (hdr (make-u8vector +tcp-hdr-bytes+ 0))
         (iv  (make-u8vector +tcp-iv-bytes+ 0))
         (tag (make-u8vector +tcp-tag-bytes+ 0))
         (slot-cap (shm-engine-slot-bytes s.dst-ring)))
    (let lp ()
      (when (and (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
                 (%read-exact! rd hdr +tcp-hdr-bytes+))
        (let* ((magic (%get-u32-be hdr 0))
               (flags (%get-u32-be hdr 4))
               (sid   (%get-u32-be hdr 8))
               (bidx  (%get-u32-be hdr 12))
               (plen  (%get-u32-be hdr 16))
               (dig   (%get-u64-be hdr 24))
               (is-aead? (not (fx= (fxand flags +tcp-flag-aead+) 0))))
          (cond
            ((or (not (= magic +tcp-frame-magic+)) (fx< plen 0) (fx> plen slot-cap))
             (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed)))
            ((and s.aead? (not is-aead?))
             (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed)))
            (is-aead?
             (let ((ct (make-u8vector plen 0)))
               (if (not (and (%read-exact! rd iv +tcp-iv-bytes+)
                             (or (fx= plen 0) (%read-exact! rd ct plen))
                             (%read-exact! rd tag +tcp-tag-bytes+)))
                 (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
                 (if (or (not s.k-mac) (not s.k-enc)
                         (not (%ct-u8-equal? (%compute-frame-tag s.k-mac hdr iv ct) tag)))
                   (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed))
                   (let* ((pt (if (fx= plen 0) ct
                                (decrypt (make-Cipher::aes-256-ctr) s.k-enc iv ct)))
                          (ok-dig? (or (not s.require-0ulp?)
                                       (= (crc32c-4lane-digest64 pt plen) dig))))
                     (if (not ok-dig?)
                       (begin
                         (atomic-fxbox-fetch-add! s.digest-fails 1 (memory-order relaxed))
                         (lp))
                       (begin
                         (%server-seal-slab! s pt plen sid bidx)
                         (lp))))))))
            (else
             (let ((pt (make-u8vector plen 0)))
               (if (not (or (fx= plen 0) (%read-exact! rd pt plen)))
                 (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
                 (let ((ok-dig? (or (not s.require-0ulp?)
                                    (= (crc32c-4lane-digest64 pt plen) dig))))
                   (if (not ok-dig?)
                     (begin
                       (atomic-fxbox-fetch-add! s.digest-fails 1 (memory-order relaxed))
                       (lp))
                     (begin
                       (%server-seal-slab! s pt plen sid bidx)
                       (lp)))))))))))))

(def (%server-seal-slab! (s : tcp-data-server) (pt : :u8vector) (plen : :fixnum)
                         (sid : :fixnum) (bidx : :fixnum))
  (let-values (((sl ep) (shm-engine-acquire-write! s.dst-ring)))
    (if (not sl)
      (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
      (let ((dig (shm-engine-write-seal! s.dst-ring sl ep pt plen sid bidx s.require-0ulp?)))
        (if (not dig)
          (begin
            (shm-engine-abort-write! s.dst-ring sl ep)
            (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed)))
          (begin
            (when s.auto-rec?
              (shm-engine-try-recycle! s.dst-ring sl))
            (mutex-lock! s.rx-mu)
            (atomic-fxbox-fetch-add! s.recv-slabs 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! s.recv-bytes plen (memory-order relaxed))
            (condition-variable-broadcast! s.rx-cv)
            (mutex-unlock! s.rx-mu)))))))

(def (open-tcp-data-server! (dst-ring : shm-ring-handle)
                            (bind-ip : :string) (n-lanes : :fixnum)
                            (key32 : :u8vector) (req-aead? : :boolean)
                            (req-0ulp? : :boolean) (auto-rec? : :boolean))
  => tcp-data-server
  (when (or (fx<= n-lanes 0) (fx> n-lanes 32))
    (error "invalid offheap server lanes" n-lanes))
  (when (and req-aead? (not (fx= (u8vector-length key32) 32)))
    (error "offheap server requires 32-byte key when require-aead? is #t" (u8vector-length key32)))
  (let-values (((ke km) (if (fx= (u8vector-length key32) 32)
                          (%derive-subkeys key32)
                          (values #f #f))))
    (let* ((ip-addr (%parse-ipv4 bind-ip))
           (listeners (make-vector n-lanes #f))
           (active (make-vector n-lanes #f))
           (threads (make-vector n-lanes #f))
           (ports
            (let lp ((i 0) (acc '()))
              (if (fx>= i n-lanes)
                (reverse acc)
                (let* ((ls (tcp-listen (InetAddress ip-addr 0)))
                       (pt (InetAddress-port (ServerSocket-address ls))))
                  (vector-set! listeners i ls)
                  (lp (fx+ i 1) (cons pt acc))))))
           (s (make-tcp-data-server
                dst-ring n-lanes ports req-aead? req-0ulp? auto-rec?
                ke km listeners active threads
                (make-atomic-fxbox 0)
                (make-mutex 'kont-tcp-srv-rx)
                (make-condition-variable 'kont-tcp-srv-cv)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0))))
      (let lp ((i 0))
        (when (fx< i n-lanes)
          (let ((ls (vector-ref listeners i)))
            (vector-set! threads i
              (spawn/name 'kont-tcp-rx-lane
                (lambda ()
                  (let accept-lp ()
                    (when (fx= (atomic-fxbox-ref (tcp-data-server-closed-b s) (memory-order acquire)) 0)
                      (let ((cli (with-catch (lambda (_) #f)
                                   (lambda () (ServerSocket-accept ls)))))
                        (when cli
                          (vector-set! active i cli)
                          (dynamic-wind void
                            (lambda ()
                              (with-catch void (lambda () (%server-handle-conn! s cli))))
                            (lambda ()
                              (vector-set! active i #f)
                              (with-catch void (lambda () (Closer-close cli)))))
                          (accept-lp)))))))))
          (lp (fx+ i 1))))
      s)))

(def (tcp-server-ports (s : tcp-data-server)) => :list s.ports)

(def (tcp-server-wait-recv! (s : tcp-data-server) target-count (timeout-ms : :fixnum)) => :boolean
  (let ((dl (+ (exact->inexact (time->seconds (current-time))) (/ (exact->inexact timeout-ms) 1000.0))))
    (mutex-lock! s.rx-mu)
    (let lp ()
      (let ((cur (atomic-fxbox-ref s.recv-slabs (memory-order acquire))))
        (cond
          ((>= cur target-count)
           (mutex-unlock! s.rx-mu)
           #t)
          ((fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 1)
           (mutex-unlock! s.rx-mu)
           #f)
          (else
           (let ((rem (- dl (exact->inexact (time->seconds (current-time))))))
             (if (<= rem 0.0)
               (begin (mutex-unlock! s.rx-mu) #f)
               (begin
                 (mutex-unlock! s.rx-mu s.rx-cv (seconds->time (+ (time->seconds (current-time)) (min rem 0.05))))
                 (mutex-lock! s.rx-mu)
                 (lp))))))))))

(def (tcp-server-stats (s : tcp-data-server)) => :list
  `((n-lanes . ,s.n-lanes)
    (aead . ,s.aead?)
    (recv-slabs . ,(atomic-fxbox-ref s.recv-slabs (memory-order acquire)))
    (recv-bytes . ,(atomic-fxbox-ref s.recv-bytes (memory-order acquire)))
    (auth-failures . ,(atomic-fxbox-ref s.auth-fails (memory-order acquire)))
    (digest-failures . ,(atomic-fxbox-ref s.digest-fails (memory-order acquire)))
    (io-errors . ,(atomic-fxbox-ref s.io-errors (memory-order acquire)))))

(def (close-tcp-data-server! (s : tcp-data-server)) => :void
  (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
    (mutex-lock! s.rx-mu)
    (condition-variable-broadcast! s.rx-cv)
    (mutex-unlock! s.rx-mu)
    (let lp ((i 0))
      (when (fx< i s.n-lanes)
        (let ((ls (vector-ref s.listeners i))
              (ac (vector-ref s.active-socks i)))
          (when ls (with-catch void (lambda () (Closer-close ls))))
          (when ac (with-catch void (lambda () (Closer-close ac)))))
        (lp (fx+ i 1))))
    (let lp ((i 0))
      (when (fx< i s.n-lanes)
        (let ((th (vector-ref s.threads i)))
          (when th (with-catch void (lambda () (thread-join! th 2.0)))))
        (lp (fx+ i 1)))))
  (void))

;; --- Striped TCP + AEAD Client ---

(defstruct tcp-data-client
  ((src-ring      : shm-ring-handle)
   (n-lanes       : :fixnum)
   (aead?         : :boolean)
   (compute-0ulp? : :boolean)
   (k-enc         : :t)
   (k-mac         : :t)
   (socks         : :vector)
   (lane-mus      : :vector)
   (lane-seqs     : :vector)
   (closed-b      : :t)
   (rr-cursor     : :t)
   (in-flight     : :t)
   (fl-mu         : :t)
   (fl-cv         : :t)
   (sent-slabs    : :t)
   (sent-bytes    : :t)
   (tx-errors     : :t)
   (unpinned      : :t))
  final: #t)

(def (connect-tcp-data-client! (src-ring : shm-ring-handle) (ports : :list)
                               (host-ip : :string) (key32 : :u8vector)
                               (use-aead? : :boolean) (cmp-0ulp? : :boolean))
  => tcp-data-client
  (let ((nl (length ports)))
    (when (or (fx<= nl 0) (fx> nl 32))
      (error "invalid offheap client lanes" nl))
    (when (and use-aead? (not (fx= (u8vector-length key32) 32)))
      (error "offheap client requires 32-byte key when use-aead? is #t" (u8vector-length key32)))
    (let-values (((ke km) (if (fx= (u8vector-length key32) 32)
                            (%derive-subkeys key32)
                            (values #f #f))))
      (let* ((ip-addr (%parse-ipv4 host-ip))
             (socks (make-vector nl #f))
             (mus (make-vector nl #f))
             (seqs (make-vector nl #f)))
        (let lp ((i 0) (ps ports))
          (unless (null? ps)
            (vector-set! socks i (tcp-connect (InetAddress ip-addr (:- (car ps) :fixnum))))
            (vector-set! mus i (make-mutex 'kont-tcp-tx-lane))
            (vector-set! seqs i (make-atomic-fxbox 0))
            (lp (fx+ i 1) (cdr ps))))
        (make-tcp-data-client
          src-ring nl use-aead? cmp-0ulp? ke km socks mus seqs
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-mutex 'kont-tcp-cli-fl)
          (make-condition-variable 'kont-tcp-cli-cv)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0)
          (make-atomic-fxbox 0))))))

(def (%client-send-one! (c : tcp-data-client) (lane : :fixnum)
                        ep (sl : :fixnum) (blen : :fixnum) dig
                        (stream-id : :fixnum) (bidx : :fixnum)
                        (unpin-mode : :fixnum))
  (let ((buf (make-u8vector blen 0))
        (got -1))
    (when (shm-engine-try-pin! c.src-ring sl ep)
      (dynamic-wind void
        (lambda ()
          (set! got (shm-engine-read-copy! c.src-ring sl ep buf blen)))
        (lambda ()
          (shm-engine-unpin! c.src-ring sl unpin-mode)
          (atomic-fxbox-fetch-add! c.unpinned 1 (memory-order relaxed)))))
    (if (fx< got 0)
      (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed))
      (let* ((payload (if (fx= got blen) buf (subu8vector buf 0 got)))
             (eff-dig (if (and c.compute-0ulp? (= dig 0))
                        (crc32c-4lane-digest64 payload got)
                        dig))
             (seq (atomic-fxbox-fetch-add! (vector-ref c.lane-seqs lane) 1 (memory-order relaxed)))
             (flags (fxior (if c.aead? +tcp-flag-aead+ 0)
                           (if c.compute-0ulp? +tcp-flag-digest64+ 0)))
             (hdr (make-u8vector +tcp-hdr-bytes+ 0)))
        (%put-u32-be! hdr 0 +tcp-frame-magic+)
        (%put-u32-be! hdr 4 flags)
        (%put-u32-be! hdr 8 stream-id)
        (%put-u32-be! hdr 12 bidx)
        (%put-u32-be! hdr 16 got)
        (%put-u32-be! hdr 20 0)
        (%put-u64-be! hdr 24 eff-dig)
        (%put-u64-be! hdr 32 seq)
        (let ((mu (vector-ref c.lane-mus lane))
              (wr (StreamSocket-writer (vector-ref c.socks lane))))
          (with-catch
            (lambda (_)
              (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed)))
            (lambda ()
              (if c.aead?
                (let* ((iv (%make-frame-iv lane seq))
                       (ct (if (fx= got 0) payload
                             (encrypt (make-Cipher::aes-256-ctr) c.k-enc iv payload)))
                       (tag (%compute-frame-tag c.k-mac hdr iv ct)))
                  (mutex-lock! mu)
                  (dynamic-wind void
                    (lambda ()
                      (%write-all! wr hdr +tcp-hdr-bytes+)
                      (%write-all! wr iv +tcp-iv-bytes+)
                      (when (fx> got 0) (%write-all! wr ct got))
                      (%write-all! wr tag +tcp-tag-bytes+))
                    (lambda () (mutex-unlock! mu))))
                (begin
                  (mutex-lock! mu)
                  (dynamic-wind void
                    (lambda ()
                      (%write-all! wr hdr +tcp-hdr-bytes+)
                      (when (fx> got 0) (%write-all! wr payload got)))
                    (lambda () (mutex-unlock! mu)))))
              (atomic-fxbox-fetch-add! c.sent-slabs 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! c.sent-bytes got (memory-order relaxed)))))))))

(def (tcp-client-send-batch! (c : tcp-data-client) (count : :fixnum) entries-u64
                             (stream-id : :fixnum) (unpin-mode : :fixnum)) => :fixnum
  (if (or (fx<= count 0) (< (u64vector-length entries-u64) (fx* count 4)))
    0
    (let* ((n-workers (fxmin c.n-lanes count))
           (base-lane (atomic-fxbox-fetch-add! c.rr-cursor count (memory-order relaxed)))
           (threads
            (let lp ((w 0) (acc '()))
              (if (fx>= w n-workers)
                acc
                (let ((lane (fxremainder (fx+ base-lane w) c.n-lanes)))
                  (lp (fx+ w 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let ilp ((i w))
                              (when (fx< i count)
                                (let* ((k (fx* i 4))
                                       (ep (u64vector-ref entries-u64 k))
                                       (slbl (u64vector-ref entries-u64 (fx+ k 1)))
                                       (sl (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                                       (blen (:- (bitwise-and slbl #xffffffff) :fixnum))
                                       (dig (u64vector-ref entries-u64 (fx+ k 2)))
                                       (bidx (:- (bitwise-and (u64vector-ref entries-u64 (fx+ k 3)) #xffffffff) :fixnum)))
                                  (%client-send-one! c lane ep sl blen dig stream-id bidx unpin-mode))
                                (ilp (fx+ i n-workers))))))
                        acc)))))))
      (for-each thread-join! threads)
      count)))

(def (tcp-client-flush! (c : tcp-data-client) (timeout-ms : :fixnum)) => :boolean
  (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))

(def (tcp-client-stats (c : tcp-data-client)) => :list
  `((n-lanes . ,c.n-lanes)
    (aead . ,c.aead?)
    (sent-slabs . ,(atomic-fxbox-ref c.sent-slabs (memory-order acquire)))
    (sent-bytes . ,(atomic-fxbox-ref c.sent-bytes (memory-order acquire)))
    (tx-errors . ,(atomic-fxbox-ref c.tx-errors (memory-order acquire)))
    (unpinned-slabs . ,(atomic-fxbox-ref c.unpinned (memory-order acquire)))))

(def (close-tcp-data-client! (c : tcp-data-client)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (let ((sk (vector-ref c.socks i)))
          (when sk (with-catch void (lambda () (Closer-close sk)))))
        (lp (fx+ i 1)))))
  (void))
