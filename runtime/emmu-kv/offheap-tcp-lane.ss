;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane`
;;; File: `runtime/emmu-kv/offheap-tcp-lane.ss`
;;;
;;; Feature Scope — Pure-Scheme True-SMP Striped TCP + OpenSSL 3
;;; Encrypt-then-MAC AEAD Bulk KV-Slab Data Plane (ADR-0188 / ADR-0203):
;;;   1. Per-session cryptographic random 32-bit salt + 16-bit lane ID +
;;;      48-bit strictly monotonic sequence + clean 32-bit zero initial
;;;      AES-256-CTR block counter (zero cross-session IV reuse, zero
;;;      block-counter carry into nonce bytes, explicit `< 2^48` ceiling).
;;;   2. Fail-closed server RX wire gate enforcing frame magic (`"KOH1"`),
;;;      zero reserved word (`hdr[20..23] == 0`), known flag mask (`<= 3`),
;;;      payload length ceiling (`0 <= plen <= slot-cap`), per-connection
;;;      strictly monotonic sequence anti-replay (`seq >= expected-min-seq`),
;;;      IV counter-zero & sequence binding, constant-time HMAC-SHA256
;;;      verification before decryption, and optional CRC32C-64 audit.
;;;   3. Exact-once atomic server close (`closed-b`) synchronized with accept
;;;      socket registration via `sock-mu` (zero accept-vs-close socket leaks,
;;;      zero post-close SHM ring seals) and partial-open/connect rollback.
;;;   4. Atomic client `(closed-b, in-flight)` batch admission under `fl-mu`,
;;;      genuine `tcp-client-flush!` drain barrier, drain-safe close, masked
;;;      non-negative round-robin lane selection, per-lane serialized wire
;;;      sequencing, and `unwind-protect` SHM pin/unpin conservation.
;;;   5. Exception-safe `unwind-protect` condition-variable waits, zero-closure
;;;      `with-tcp-mutex` locking, Zero-FFI, Zero-`Any`, and tracked CLOS-MOP
;;;      prototype `OffheapTcpLaneEngine.` inheriting `[AlgorithmEngineBase.]`.

(import :std/io
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/crypto/cipher
        :std/crypto/hmac
        :std/crypto/libcrypto
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/ops/hash-ops
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-be! u8-ref-u32-be u8-put-u64-be! u8-ref-u64-be)
        :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine)

(export tcp-aead-available?
        tcp-aead-version-num
        (struct-out tcp-data-server)
        open-tcp-data-server!
        tcp-data-server-closed?
        tcp-server-ports
        tcp-server-wait-recv!
        tcp-server-stats
        close-tcp-data-server!
        (struct-out tcp-data-client)
        connect-tcp-data-client!
        tcp-data-client-closed?
        tcp-client-in-flight
        tcp-client-send-batch!
        tcp-client-flush!
        tcp-client-stats
        close-tcp-data-client!
        OffheapTcpLaneEngine.)

(def +tcp-frame-magic+   #x4B4F4831)
(def +tcp-hdr-bytes+     40)
(def +tcp-iv-bytes+      16)
(def +tcp-tag-bytes+     32)
(def +tcp-flag-aead+     1)
(def +tcp-flag-digest64+ 2)
(def +tcp-known-flags+   3)
(def +tcp-max-seq+       (arithmetic-shift 1 48))
(def +tcp-enc-domain+    (string->utf8 "kont-offheap-tcp-enc-v1"))
(def +tcp-mac-domain+    (string->utf8 "kont-offheap-tcp-mac-v1"))

(defrules with-tcp-mutex ()
  ((_ mu body ...)
   (let ((m mu))
     (mutex-lock! m)
     (unwind-protect
       (begin body ...)
       (mutex-unlock! m)))))

(def (tcp-aead-available?) => :boolean
  (and (not (not (EVP_aes_256_ctr)))
       (not (not (EVP_sha256)))))

(def (tcp-aead-version-num)
  (if (tcp-aead-available?) #x30000000 0))

(def (%put-u32-be! (buf : :u8vector) (off : :fixnum) val) (u8-put-u32-be! buf off val))
(def (%get-u32-be  (buf : :u8vector) (off : :fixnum))     (u8-ref-u32-be buf off))
(def (%put-u64-be! (buf : :u8vector) (off : :fixnum) val) (u8-put-u64-be! buf off val))
(def (%get-u64-be  (buf : :u8vector) (off : :fixnum))     (u8-ref-u64-be buf off))

(def (%ct-u8-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0) (diff 0))
           (if (fx>= i n)
             (fx= diff 0)
             (lp (fx+ i 1)
                 (fxior diff (fxxor (u8vector-ref a i) (u8vector-ref b i)))))))))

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

;; 16-byte AES-256-CTR IV layout:
;;   [0..3]   random 32-bit per-session salt
;;   [4..5]   16-bit big-endian lane ID
;;   [6..11]  48-bit big-endian monotonic per-lane sequence
;;   [12..15] 32-bit zero initial AES-CTR block counter (0 carry into nonce)
(def (%make-frame-iv (salt4 : :u8vector) (lane-id : :fixnum) seq) => :u8vector
  (let ((iv (make-u8vector +tcp-iv-bytes+ 0)))
    (subu8vector-move! salt4 0 4 iv 0)
    (u8vector-set! iv 4 (fxand (fxarithmetic-shift lane-id -8) #xff))
    (u8vector-set! iv 5 (fxand lane-id #xff))
    (u8vector-set! iv 6  (:- (bitwise-and (arithmetic-shift seq -40) #xff) :fixnum))
    (u8vector-set! iv 7  (:- (bitwise-and (arithmetic-shift seq -32) #xff) :fixnum))
    (u8vector-set! iv 8  (:- (bitwise-and (arithmetic-shift seq -24) #xff) :fixnum))
    (u8vector-set! iv 9  (:- (bitwise-and (arithmetic-shift seq -16) #xff) :fixnum))
    (u8vector-set! iv 10 (:- (bitwise-and (arithmetic-shift seq -8)  #xff) :fixnum))
    (u8vector-set! iv 11 (:- (bitwise-and seq #xff) :fixnum))
    ;; iv[12..15] remain 0 (clean initial block counter)
    iv))

(def (%iv-seq48 (iv : :u8vector))
  (bitwise-ior
    (arithmetic-shift (u8vector-ref iv 6) 40)
    (arithmetic-shift (u8vector-ref iv 7) 32)
    (arithmetic-shift (u8vector-ref iv 8) 24)
    (arithmetic-shift (u8vector-ref iv 9) 16)
    (arithmetic-shift (u8vector-ref iv 10) 8)
    (u8vector-ref iv 11)))

(def (%iv-ctr32 (iv : :u8vector))
  (%get-u32-be iv 12))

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

(def (%ring-open-valid? ring) => :boolean
  (and (shm-ring-handle? ring)
       (fx= (atomic-fxbox-ref (shm-ring-handle-closed-b ring) (memory-order acquire)) 0)
       (fx> (shm-engine-slot-bytes ring) 0)))

(def (%close-vector-prefix! (vec : :vector) (count : :fixnum)) => :void
  (let lp ((i 0))
    (when (fx< i count)
      (let ((sk (vector-ref vec i)))
        (when sk
          (vector-set! vec i #f)
          (with-catch void (lambda () (Closer-close sk)))))
      (lp (fx+ i 1))))
  (void))

;; --- Striped TCP + AEAD Server ---

(defstruct tcp-data-server
  ((dst-ring       : shm-ring-handle)
   (n-lanes        : :fixnum)
   (ports          : :list)
   (aead?          : :boolean)
   (require-0ulp?  : :boolean)
   (auto-rec?      : :boolean)
   (k-enc          :? :u8vector)
   (k-mac          :? :u8vector)
   (listeners      : :vector)
   (active-socks   : :vector)
   (threads        : :vector)
   (closed-b       : :t)
   (sock-mu        : :t)
   (rx-mu          : :t)
   (rx-cv          : :t)
   (recv-slabs     : :t)
   (recv-bytes     : :t)
   (auth-fails     : :t)
   (replay-rejects : :t)
   (digest-fails   : :t)
   (io-errors      : :t))
  final: #t)

(def (tcp-data-server-closed? s) => :boolean
  (or (not (tcp-data-server? s))
      (not (fx= (atomic-fxbox-ref (tcp-data-server-closed-b s) (memory-order acquire)) 0))))

(def (%server-seal-slab! (s : tcp-data-server) (pt : :u8vector) (plen : :fixnum)
                         (sid : :fixnum) (bidx : :fixnum)) => :boolean
  (if (not (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))
    #f
    (let-values (((sl ep) (shm-engine-acquire-write! s.dst-ring)))
      (if (not sl)
        (begin
          (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
          #f)
        (let ((dig (shm-engine-write-seal! s.dst-ring sl ep pt plen sid bidx s.require-0ulp?)))
          (if (not dig)
            (begin
              (shm-engine-abort-write! s.dst-ring sl ep)
              (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
              #f)
            (begin
              (when s.auto-rec?
                (shm-engine-try-recycle! s.dst-ring sl))
              (with-tcp-mutex s.rx-mu
                (atomic-fxbox-fetch-add! s.recv-slabs 1 (memory-order release))
                (atomic-fxbox-fetch-add! s.recv-bytes plen (memory-order release))
                (condition-variable-broadcast! s.rx-cv))
              #t)))))))

(def (%server-handle-conn! (s : tcp-data-server) sock) => :void
  (let* ((rd (StreamSocket-reader sock))
         (hdr (make-u8vector +tcp-hdr-bytes+ 0))
         (iv  (make-u8vector +tcp-iv-bytes+ 0))
         (tag (make-u8vector +tcp-tag-bytes+ 0))
         (slot-cap (shm-engine-slot-bytes s.dst-ring)))
    (let lp ((expected-min-seq 0))
      (when (and (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
                 (%read-exact! rd hdr +tcp-hdr-bytes+))
        (let* ((magic (%get-u32-be hdr 0))
               (flags (%get-u32-be hdr 4))
               (sid   (%get-u32-be hdr 8))
               (bidx  (%get-u32-be hdr 12))
               (plen  (%get-u32-be hdr 16))
               (rsvd  (%get-u32-be hdr 20))
               (dig   (%get-u64-be hdr 24))
               (seq   (%get-u64-be hdr 32))
               (is-aead? (not (= (bitwise-and flags +tcp-flag-aead+) 0)))
               (bad-flags? (not (= (bitwise-and flags (bitwise-not +tcp-known-flags+)) 0))))
          (cond
            ((or (not (= magic +tcp-frame-magic+))
                 (not (= rsvd 0))
                 bad-flags?
                 (< plen 0)
                 (> plen slot-cap)
                 (>= seq +tcp-max-seq+))
             (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed)))
            ((< seq expected-min-seq)
             (atomic-fxbox-fetch-add! s.replay-rejects 1 (memory-order relaxed))
             (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed)))
            ((and s.aead? (not is-aead?))
             (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed)))
            (is-aead?
             (if (or (not s.k-mac) (not s.k-enc))
               (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed))
               (let ((ct (make-u8vector plen 0)))
                 (if (not (and (%read-exact! rd iv +tcp-iv-bytes+)
                               (or (fx= plen 0) (%read-exact! rd ct plen))
                               (%read-exact! rd tag +tcp-tag-bytes+)))
                   (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
                   (if (or (not (= (%iv-ctr32 iv) 0))
                           (not (= (%iv-seq48 iv) seq))
                           (not (%ct-u8-equal? (%compute-frame-tag s.k-mac hdr iv ct) tag)))
                     (atomic-fxbox-fetch-add! s.auth-fails 1 (memory-order relaxed))
                     (let* ((pt (if (fx= plen 0) ct
                                  (decrypt (make-Cipher::aes-256-ctr) s.k-enc iv ct)))
                            (ok-dig? (or (not s.require-0ulp?)
                                         (= (crc32c-4lane-digest64 pt plen) dig))))
                       (if (not ok-dig?)
                         (atomic-fxbox-fetch-add! s.digest-fails 1 (memory-order relaxed))
                         (when (%server-seal-slab! s pt plen sid bidx)
                           (lp (+ seq 1))))))))))
            (else
             (let ((pt (make-u8vector plen 0)))
               (if (not (or (fx= plen 0) (%read-exact! rd pt plen)))
                 (atomic-fxbox-fetch-add! s.io-errors 1 (memory-order relaxed))
                 (let ((ok-dig? (or (not s.require-0ulp?)
                                    (= (crc32c-4lane-digest64 pt plen) dig))))
                   (if (not ok-dig?)
                     (atomic-fxbox-fetch-add! s.digest-fails 1 (memory-order relaxed))
                     (when (%server-seal-slab! s pt plen sid bidx)
                       (lp (+ seq 1)))))))))))))
  (void))

(def (open-tcp-data-server! (dst-ring : shm-ring-handle)
                            (bind-ip : :string) (n-lanes : :fixnum)
                            (key32 : :u8vector) (req-aead? : :boolean)
                            (req-0ulp? : :boolean) (auto-rec? : :boolean))
  => tcp-data-server
  (unless (%ring-open-valid? dst-ring)
    (error "offheap server requires an open valid shm-ring-handle"))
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
           (opened 0)
           (ports
            (with-exception-catcher
              (lambda (e)
                (%close-vector-prefix! listeners opened)
                (raise e))
              (lambda ()
                (let lp ((i 0) (acc '()))
                  (if (fx>= i n-lanes)
                    (reverse acc)
                    (let* ((ls (tcp-listen (InetAddress ip-addr 0)))
                           (pt (InetAddress-port (ServerSocket-address ls))))
                      (vector-set! listeners i ls)
                      (set! opened (fx+ i 1))
                      (lp (fx+ i 1) (cons pt acc))))))))
           (s (make-tcp-data-server
                dst-ring n-lanes ports req-aead? req-0ulp? auto-rec?
                ke km listeners active threads
                (make-atomic-fxbox 0)
                (make-mutex 'kont-tcp-srv-sock)
                (make-mutex 'kont-tcp-srv-rx)
                (make-condition-variable 'kont-tcp-srv-cv)
                (make-atomic-fxbox 0)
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
                          (let ((admitted?
                                 (with-tcp-mutex (tcp-data-server-sock-mu s)
                                   (if (fx= (atomic-fxbox-ref (tcp-data-server-closed-b s) (memory-order acquire)) 0)
                                     (begin
                                       (vector-set! active i cli)
                                       #t)
                                     #f))))
                            (if (not admitted?)
                              (with-catch void (lambda () (Closer-close cli)))
                              (begin
                                (unwind-protect
                                  (with-catch void (lambda () (%server-handle-conn! s cli)))
                                  (begin
                                    (with-tcp-mutex (tcp-data-server-sock-mu s)
                                      (when (eq? (vector-ref active i) cli)
                                        (vector-set! active i #f)))
                                    (with-catch void (lambda () (Closer-close cli)))))
                                (accept-lp))))))))))))
          (lp (fx+ i 1))))
      s)))

(def (tcp-server-ports (s : tcp-data-server)) => :list s.ports)

(def (tcp-server-wait-recv! (s : tcp-data-server) target-count (timeout-ms : :fixnum)) => :boolean
  (cond
    ((tcp-data-server-closed? s) #f)
    ((<= target-count 0) #t)
    (else
     (let* ((eff-ms (fxmax 0 timeout-ms))
            (dl (+ (exact->inexact (time->seconds (current-time)))
                   (/ (exact->inexact eff-ms) 1000.0)))
            (mu s.rx-mu)
            (locked? #f))
       (unwind-protect
         (begin
           (mutex-lock! mu)
           (set! locked? #t)
           (let lp ()
             (let ((cur (atomic-fxbox-ref s.recv-slabs (memory-order acquire))))
               (cond
                 ((>= cur target-count) #t)
                 ((not (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)) #f)
                 (else
                  (let ((rem (- dl (exact->inexact (time->seconds (current-time))))))
                    (if (<= rem 0.0)
                      #f
                      (begin
                        (set! locked? #f)
                        (mutex-unlock! mu s.rx-cv
                          (seconds->time (+ (time->seconds (current-time)) (min rem 0.05))))
                        (mutex-lock! mu)
                        (set! locked? #t)
                        (lp)))))))))
         (when locked?
           (set! locked? #f)
           (mutex-unlock! mu)))))))

(def (tcp-server-stats (s : tcp-data-server)) => :list
  `((n-lanes . ,s.n-lanes)
    (aead . ,s.aead?)
    (closed . ,(tcp-data-server-closed? s))
    (recv-slabs . ,(atomic-fxbox-ref s.recv-slabs (memory-order acquire)))
    (recv-bytes . ,(atomic-fxbox-ref s.recv-bytes (memory-order acquire)))
    (auth-failures . ,(atomic-fxbox-ref s.auth-fails (memory-order acquire)))
    (replay-rejects . ,(atomic-fxbox-ref s.replay-rejects (memory-order acquire)))
    (digest-failures . ,(atomic-fxbox-ref s.digest-fails (memory-order acquire)))
    (io-errors . ,(atomic-fxbox-ref s.io-errors (memory-order acquire)))))

(def (close-tcp-data-server! (s : tcp-data-server)) => :void
  (when (and (tcp-data-server? s)
             (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0))
    (with-tcp-mutex s.rx-mu
      (condition-variable-broadcast! s.rx-cv))
    (let ((to-close
           (with-tcp-mutex s.sock-mu
             (let lp ((i 0) (acc '()))
               (if (fx>= i s.n-lanes)
                 acc
                 (let ((ls (vector-ref s.listeners i))
                       (ac (vector-ref s.active-socks i)))
                   (vector-set! s.listeners i #f)
                   (vector-set! s.active-socks i #f)
                   (let* ((a1 (if ls (cons ls acc) acc))
                          (a2 (if ac (cons ac a1) a1)))
                     (lp (fx+ i 1) a2))))))))
      (for-each (lambda (sk) (with-catch void (lambda () (Closer-close sk))))
                to-close))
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
   (session-salt  : :u8vector)
   (k-enc         :? :u8vector)
   (k-mac         :? :u8vector)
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

(def (tcp-data-client-closed? c) => :boolean
  (or (not (tcp-data-client? c))
      (not (fx= (atomic-fxbox-ref (tcp-data-client-closed-b c) (memory-order acquire)) 0))))

(def (tcp-client-in-flight c) => :fixnum
  (if (not (tcp-data-client? c))
    0
    (atomic-fxbox-ref (tcp-data-client-in-flight c) (memory-order acquire))))

(def (connect-tcp-data-client! (src-ring : shm-ring-handle) (ports : :list)
                               (host-ip : :string) (key32 : :u8vector)
                               (use-aead? : :boolean) (cmp-0ulp? : :boolean))
  => tcp-data-client
  (unless (%ring-open-valid? src-ring)
    (error "offheap client requires an open valid shm-ring-handle"))
  (let ((nl (length ports)))
    (when (or (fx<= nl 0) (fx> nl 32))
      (error "invalid offheap client lanes" nl))
    (for-each
      (lambda (p)
        (unless (and (fixnum? p) (fx>= p 1) (fx<= p 65535))
          (error "invalid offheap client port" p)))
      ports)
    (when (and use-aead? (not (fx= (u8vector-length key32) 32)))
      (error "offheap client requires 32-byte key when use-aead? is #t" (u8vector-length key32)))
    (let-values (((ke km) (if (fx= (u8vector-length key32) 32)
                            (%derive-subkeys key32)
                            (values #f #f))))
      (let* ((ip-addr (%parse-ipv4 host-ip))
             (salt4 (random-bytes 4))
             (socks (make-vector nl #f))
             (mus (make-vector nl #f))
             (seqs (make-vector nl 0))
             (opened 0))
        (with-exception-catcher
          (lambda (e)
            (%close-vector-prefix! socks opened)
            (raise e))
          (lambda ()
            (let lp ((i 0) (ps ports))
              (unless (null? ps)
                (vector-set! socks i (tcp-connect (InetAddress ip-addr (:- (car ps) :fixnum))))
                (set! opened (fx+ i 1))
                (vector-set! mus i (make-mutex 'kont-tcp-tx-lane))
                (lp (fx+ i 1) (cdr ps))))))
        (make-tcp-data-client
          src-ring nl use-aead? cmp-0ulp? salt4 ke km socks mus seqs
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
                        (unpin-mode : :fixnum)) => :void
  (let ((slot-cap (shm-engine-slot-bytes c.src-ring)))
    (if (or (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
            (fx< blen 0)
            (fx> blen slot-cap))
      (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed))
      (let ((buf (make-u8vector blen 0))
            (got -1))
        (when (shm-engine-try-pin! c.src-ring sl ep)
          (unwind-protect
            (set! got (shm-engine-read-copy! c.src-ring sl ep buf blen))
            (begin
              (shm-engine-unpin! c.src-ring sl unpin-mode)
              (atomic-fxbox-fetch-add! c.unpinned 1 (memory-order relaxed)))))
        (if (fx< got 0)
          (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed))
          (let* ((payload (if (fx= got blen) buf (subu8vector buf 0 got)))
                 (eff-dig (if (and c.compute-0ulp? (= dig 0))
                            (crc32c-4lane-digest64 payload got)
                            dig))
                 (flags (fxior (if c.aead? +tcp-flag-aead+ 0)
                               (if c.compute-0ulp? +tcp-flag-digest64+ 0)))
                 (hdr (make-u8vector +tcp-hdr-bytes+ 0))
                 (mu (vector-ref c.lane-mus lane)))
            (%put-u32-be! hdr 0 +tcp-frame-magic+)
            (%put-u32-be! hdr 4 flags)
            (%put-u32-be! hdr 8 stream-id)
            (%put-u32-be! hdr 12 bidx)
            (%put-u32-be! hdr 16 got)
            (%put-u32-be! hdr 20 0)
            (%put-u64-be! hdr 24 eff-dig)
            (with-catch
              (lambda (_)
                (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed)))
              (lambda ()
                (with-tcp-mutex mu
                  (let ((sk (vector-ref c.socks lane))
                        (seq (vector-ref c.lane-seqs lane)))
                    (if (or (not sk)
                            (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
                            (>= seq +tcp-max-seq+))
                      (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed))
                      (let ((wr (StreamSocket-writer sk)))
                        (vector-set! c.lane-seqs lane (+ seq 1))
                        (%put-u64-be! hdr 32 seq)
                        (if c.aead?
                          (let* ((iv (%make-frame-iv c.session-salt lane seq))
                                 (ct (if (fx= got 0) payload
                                       (encrypt (make-Cipher::aes-256-ctr) c.k-enc iv payload)))
                                 (tag (%compute-frame-tag c.k-mac hdr iv ct)))
                            (%write-all! wr hdr +tcp-hdr-bytes+)
                            (%write-all! wr iv +tcp-iv-bytes+)
                            (when (fx> got 0) (%write-all! wr ct got))
                            (%write-all! wr tag +tcp-tag-bytes+))
                          (begin
                            (%write-all! wr hdr +tcp-hdr-bytes+)
                            (when (fx> got 0) (%write-all! wr payload got))))
                        (atomic-fxbox-fetch-add! c.sent-slabs 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! c.sent-bytes got (memory-order relaxed)))))))))))))
  (void))

(def (tcp-client-send-batch! (c : tcp-data-client) (count : :fixnum) entries-u64
                             (stream-id : :fixnum) (unpin-mode : :fixnum)) => :fixnum
  (if (or (not (tcp-data-client? c))
          (fx<= count 0)
          (not (u64vector? entries-u64))
          (< (u64vector-length entries-u64) (fx* count 4)))
    0
    (let ((admitted?
           (with-tcp-mutex c.fl-mu
             (if (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)
               (begin
                 (atomic-fxbox-fetch-add! c.in-flight 1 (memory-order acquire-release))
                 #t)
               #f))))
      (if (not admitted?)
        0
        (unwind-protect
          (let* ((n-workers (fxmin c.n-lanes count))
                 (base-lane (fxand (atomic-fxbox-fetch-add! c.rr-cursor count (memory-order relaxed))
                                   #x3FFFFFFF))
                 (threads
                  (let lp ((w 0) (acc '()))
                    (if (fx>= w n-workers)
                      acc
                      (let ((lane (fxmodulo (fx+ base-lane w) c.n-lanes)))
                        (lp (fx+ w 1)
                            (cons
                              (spawn
                                (lambda ()
                                  (let ilp ((i w))
                                    (when (fx< i count)
                                      (with-catch
                                        (lambda (_)
                                          (atomic-fxbox-fetch-add! c.tx-errors 1 (memory-order relaxed)))
                                        (lambda ()
                                          (let* ((k (fx* i 4))
                                                 (ep (u64vector-ref entries-u64 k))
                                                 (slbl (u64vector-ref entries-u64 (fx+ k 1)))
                                                 (sl (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                                                 (blen (:- (bitwise-and slbl #xffffffff) :fixnum))
                                                 (dig (u64vector-ref entries-u64 (fx+ k 2)))
                                                 (bidx (:- (bitwise-and (u64vector-ref entries-u64 (fx+ k 3)) #xffffffff) :fixnum)))
                                            (%client-send-one! c lane ep sl blen dig stream-id bidx unpin-mode))))
                                      (ilp (fx+ i n-workers))))))
                              acc)))))))
            (for-each (lambda (th) (with-catch void (lambda () (thread-join! th))))
                      threads)
            count)
          (with-tcp-mutex c.fl-mu
            (let ((prev (atomic-fxbox-fetch-add! c.in-flight -1 (memory-order acquire-release))))
              (when (fx<= prev 1)
                (condition-variable-broadcast! c.fl-cv)))))))))

(def (tcp-client-flush! (c : tcp-data-client) (timeout-ms : :fixnum)) => :boolean
  (if (tcp-data-client-closed? c)
    #f
    (let* ((eff-ms (fxmax 0 timeout-ms))
           (dl (+ (exact->inexact (time->seconds (current-time)))
                  (/ (exact->inexact eff-ms) 1000.0)))
           (mu c.fl-mu)
           (locked? #f))
      (unwind-protect
        (begin
          (mutex-lock! mu)
          (set! locked? #t)
          (let lp ()
            (cond
              ((not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)) #f)
              ((fx<= (atomic-fxbox-ref c.in-flight (memory-order acquire)) 0) #t)
              (else
               (let ((rem (- dl (exact->inexact (time->seconds (current-time))))))
                 (if (<= rem 0.0)
                   #f
                   (begin
                     (set! locked? #f)
                     (mutex-unlock! mu c.fl-cv
                       (seconds->time (+ (time->seconds (current-time)) (min rem 0.05))))
                     (mutex-lock! mu)
                     (set! locked? #t)
                     (lp))))))))
        (when locked?
          (set! locked? #f)
          (mutex-unlock! mu))))))

(def (tcp-client-stats (c : tcp-data-client)) => :list
  `((n-lanes . ,c.n-lanes)
    (aead . ,c.aead?)
    (closed . ,(tcp-data-client-closed? c))
    (in-flight . ,(atomic-fxbox-ref c.in-flight (memory-order acquire)))
    (sent-slabs . ,(atomic-fxbox-ref c.sent-slabs (memory-order acquire)))
    (sent-bytes . ,(atomic-fxbox-ref c.sent-bytes (memory-order acquire)))
    (tx-errors . ,(atomic-fxbox-ref c.tx-errors (memory-order acquire)))
    (unpinned-slabs . ,(atomic-fxbox-ref c.unpinned (memory-order acquire)))))

(def (close-tcp-data-client! (c : tcp-data-client)) => :void
  (when (and (tcp-data-client? c)
             (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0))
    ;; Wake any flush waiters immediately.
    (with-tcp-mutex c.fl-mu
      (condition-variable-broadcast! c.fl-cv))
    ;; Close sockets without holding lane-mus so any blocked write unblocks immediately.
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (let ((sk (vector-ref c.socks i)))
          (when sk (with-catch void (lambda () (Closer-close sk)))))
        (lp (fx+ i 1))))
    ;; Drain all in-flight batch workers (bounded) before clearing socket vector.
    (let* ((dl (+ (exact->inexact (time->seconds (current-time))) 2.0))
           (mu c.fl-mu)
           (locked? #f))
      (unwind-protect
        (begin
          (mutex-lock! mu)
          (set! locked? #t)
          (let wlp ()
            (when (fx> (atomic-fxbox-ref c.in-flight (memory-order acquire)) 0)
              (let ((rem (- dl (exact->inexact (time->seconds (current-time))))))
                (when (> rem 0.0)
                  (set! locked? #f)
                  (mutex-unlock! mu c.fl-cv
                    (seconds->time (+ (time->seconds (current-time)) (min rem 0.02))))
                  (mutex-lock! mu)
                  (set! locked? #t)
                  (wlp))))))
        (when locked?
          (set! locked? #f)
          (mutex-unlock! mu))))
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (with-tcp-mutex (vector-ref c.lane-mus i)
          (vector-set! c.socks i #f))
        (lp (fx+ i 1)))))
  (void))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (OffheapTcpLaneEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-offheap-tcp-lane
  implementation-name: 'pure-scheme-striped-tcp-aead-bulk-kv-transport
  zero-ffi?: #t
  zero-ulp-exact?: #t
  frame-magic: #x4B4F4831
  header-bytes: 40)

(def (%tcp-lane-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype OffheapTcpLaneEngine.)) ctx)
  (qualifier contract-and)
  (let ((lanes (%tcp-lane-ctx-get ctx 'lanes 4))
        (aead? (%tcp-lane-ctx-get ctx 'require-aead? #t))
        (klen  (%tcp-lane-ctx-get ctx 'key-bytes 32))
        (open? (%tcp-lane-ctx-get ctx 'ring-open? #t))
        (anti-replay? (%tcp-lane-ctx-get ctx 'anti-replay? #t)))
    (and (fixnum? lanes) (fx>= lanes 1) (fx<= lanes 32)
         (boolean? aead?)
         (or (not aead?) (and (fixnum? klen) (fx= klen 32)))
         (boolean? open?) open?
         (boolean? anti-replay?) anti-replay?)))

(defmethod/tracked (engine-capabilities (eng (prototype OffheapTcpLaneEngine.)))
  (qualifier policy-append)
  '(salted-zero-counter-aes-ctr-iv
    per-connection-monotonic-anti-replay
    constant-time-encrypt-then-mac-hmac-sha
    synchronized-accept-close-and-rollback
    atomic-client-admission-flush-and-pin-conservation
    zero-closure-unwind-protect-locking))

(defmethod/tracked (engine-specialize (eng (prototype OffheapTcpLaneEngine.))
                                      (regime (prototype PostBandwidthServingRegime.)))
  '((strategy . striped-aead-bulk-kv-transfer)
    (anti-replay? . #t)
    (audit-crc32c? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype OffheapTcpLaneEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . striped-aead-bulk-kv-transfer)
    (anti-replay? . #t)
    (audit-crc32c? . #t)))
