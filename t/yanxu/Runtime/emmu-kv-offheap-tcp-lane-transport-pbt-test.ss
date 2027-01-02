;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/yanxu/Runtime/emmu-kv-offheap-tcp-lane-transport-pbt-test`
;;; File: `t/yanxu/Runtime/emmu-kv-offheap-tcp-lane-transport-pbt-test.ss`
;;;
;;; Feature Scope — Declarative `Std.Testing` Property, Complexity, Benchmark &
;;; Adversarial Red-Team/Blue-Team Verification Suite for
;;; `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane`:
;;;   1. Per-session random 32-bit salt + zero initial AES-CTR block counter
;;;      uniqueness across reconnections & multi-lane AEAD + CRC32C-64 exactness.
;;;   2. Live raw-socket adversarial attacks against `tcp-data-server`:
;;;      - Exact wire replay of a previously accepted authenticated AEAD frame
;;;        (rejected fail-closed with `replay-rejects >= 1`, `auth-failures >= 1`);
;;;      - Non-zero header reserved word (`hdr[20..23] != 0`) and unknown flags;
;;;      - Non-zero AES-CTR counter tail (`iv[12..15] != 0`) and mismatched
;;;        `iv[6..11] != hdrSeq` even under a valid HMAC tag;
;;;      - Plaintext downgrade when `require-aead? = #t`;
;;;      - Corrupted CRC32C-64 digest inside a valid AEAD frame.
;;;   3. Atomic client `(closed-b, in-flight)` admission, genuine flush barrier,
;;;      idempotent close, partial-connect rollback, closed-ring rejection,
;;;      and tracked CLOS-MOP `OffheapTcpLaneEngine.` verification.
;;;   4. O(1) server/client telemetry snapshot complexity law and hot 4-lane
;;;      AEAD bulk slab transfer benchmark.

(import :std/test
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/crypto/cipher
        :std/crypto/hmac
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible? engine-capabilities engine-specialize
                 EpistemicServingRegime. ColdNoveltyServingRegime.)
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-4lane-digest64)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-be! u8-put-u64-be!)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane)

(export emmu-kv-offheap-tcp-lane-spec-pbt-test
        emmu-kv-offheap-tcp-lane-adversarial-test)

(def *tmp-ring-seq* (make-atomic-fxbox 0))
(def *registered-rings* '())

(def (%mk-ring-path (tag : :string))
  (let ((n (atomic-fxbox-fetch-add! *tmp-ring-seq* 1 (memory-order relaxed))))
    (string-append "/tmp/kont-tcp-lane-pbt-" tag "-"
                   (number->string (getpid)) "-" (number->string n) ".ring")))

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-key32 (seed : :fixnum))
  (let ((k (make-u8vector 32 0)))
    (let lp ((i 0))
      (when (fx< i 32)
        (u8vector-set! k i (fxand (fx+ (fx* i 53) (fxxor seed (fx* i 17))) #xff))
        (lp (fx+ i 1))))
    k))

(def (%wait-until pred (timeout-s 3.0))
  (let ((dl (+ (exact->inexact (time->seconds (current-time))) timeout-s)))
    (let lp ()
      (cond
        ((pred) #t)
        ((>= (exact->inexact (time->seconds (current-time))) dl) #f)
        (else (thread-sleep! 0.005) (lp))))))

(def (%write-all-u8! wr (buf : :u8vector))
  (let ((n (u8vector-length buf)))
    (let lp ((off 0))
      (when (fx< off n)
        (let ((put (Writer-write wr buf off n)))
          (when (fx<= put 0) (error "short write"))
          (lp (fx+ off put)))))))

;; Build a raw wire frame directly with configurable attack mutations.
(def (%build-raw-frame (key32 : :u8vector) (payload : :u8vector)
                       (seq : :fixnum)
                       magic: (magic : :fixnum := #x4B4F4831)
                       flags: (flags : :fixnum := 3)
                       reserved: (reserved : :fixnum := 0)
                       iv-seq-override: (iv-seq-override #f)
                       iv-ctr-tail: (iv-ctr-tail : :fixnum := 0)
                       corrupt-digest?: (corrupt-digest? : :boolean := #f)
                       aead-wire?: (aead-wire? : :boolean := #t))
  (let* ((k-enc (hmac-sha256 key32 (string->utf8 "kont-offheap-tcp-enc-v1")))
         (k-mac (hmac-sha256 key32 (string->utf8 "kont-offheap-tcp-mac-v1")))
         (plen (u8vector-length payload))
         (dig0 (crc32c-4lane-digest64 payload plen))
         (dig  (if corrupt-digest? (bitwise-xor dig0 1) dig0))
         (hdr  (make-u8vector 40 0)))
    (u8-put-u32-be! hdr 0 magic)
    (u8-put-u32-be! hdr 4 flags)
    (u8-put-u32-be! hdr 8 1)
    (u8-put-u32-be! hdr 12 0)
    (u8-put-u32-be! hdr 16 plen)
    (u8-put-u32-be! hdr 20 reserved)
    (u8-put-u64-be! hdr 24 dig)
    (u8-put-u64-be! hdr 32 seq)
    (if (not aead-wire?)
      (let ((frame (make-u8vector (fx+ 40 plen) 0)))
        (subu8vector-move! hdr 0 40 frame 0)
        (when (fx> plen 0) (subu8vector-move! payload 0 plen frame 40))
        frame)
      (let* ((iv (make-u8vector 16 0))
             (eff-iv-seq (if iv-seq-override iv-seq-override seq)))
        (u8-put-u32-be! iv 0 #x11223344)
        (u8vector-set! iv 4 0)
        (u8vector-set! iv 5 0)
        (u8vector-set! iv 6  (:- (bitwise-and (arithmetic-shift eff-iv-seq -40) #xff) :fixnum))
        (u8vector-set! iv 7  (:- (bitwise-and (arithmetic-shift eff-iv-seq -32) #xff) :fixnum))
        (u8vector-set! iv 8  (:- (bitwise-and (arithmetic-shift eff-iv-seq -24) #xff) :fixnum))
        (u8vector-set! iv 9  (:- (bitwise-and (arithmetic-shift eff-iv-seq -16) #xff) :fixnum))
        (u8vector-set! iv 10 (:- (bitwise-and (arithmetic-shift eff-iv-seq -8)  #xff) :fixnum))
        (u8vector-set! iv 11 (:- (bitwise-and eff-iv-seq #xff) :fixnum))
        (u8-put-u32-be! iv 12 iv-ctr-tail)
        (let* ((ct (if (fx= plen 0) payload
                     (encrypt (make-Cipher::aes-256-ctr) k-enc iv payload)))
               (msg (make-u8vector (fx+ 40 16 plen) 0)))
          (subu8vector-move! hdr 0 40 msg 0)
          (subu8vector-move! iv 0 16 msg 40)
          (when (fx> plen 0) (subu8vector-move! ct 0 plen msg 56))
          (let* ((tag (hmac-sha256 k-mac msg))
                 (frame (make-u8vector (fx+ 40 16 plen 32) 0)))
            (subu8vector-move! msg 0 (u8vector-length msg) frame 0)
            (subu8vector-move! tag 0 32 frame (u8vector-length msg))
            frame))))))

(def (%cleanup-registered-rings!)
  (for-each
    (lambda (rec)
      (when (vector-ref rec 0) (with-catch void (lambda () (close-tcp-data-client! (vector-ref rec 0)))))
      (when (vector-ref rec 1) (with-catch void (lambda () (close-tcp-data-server! (vector-ref rec 1)))))
      (when (vector-ref rec 2) (with-catch void (lambda () (close-shm-slab-ring! (vector-ref rec 2) unlink?: #t))))
      (when (vector-ref rec 3) (with-catch void (lambda () (close-shm-slab-ring! (vector-ref rec 3) unlink?: #t)))))
    *registered-rings*)
  (set! *registered-rings* '()))

;; --- Declarative Std.Testing Specification ---

(define-algorithm-spec OffheapTcpLaneTransportSpec. [AlgorithmVerificationSpec.]
  (engine: OffheapTcpLaneEngine.)
  (feature: 'emmu-kv-offheap-tcp-lane)

  (properties
    (property "salted-aead-reconnect-uniqueness-and-exact-roundtrip" (spec)
      (trials: 6)
      (seed: 44001)
      ((lanes (gen-fixnum-range 1 4))
       (nslabs (gen-fixnum-range 2 8))
       (seed (gen-fixnum-range 1 120)))
      (let* ((sp (%mk-ring-path "prop-src"))
             (dp (%mk-ring-path "prop-dst"))
             (slab-sz 4096)
             (key (%make-key32 seed))
             (sring (open-shm-slab-ring! sp region-id: 101 n-slots: 16 slot-bytes: slab-sz create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 102 n-slots: 32 slot-bytes: slab-sz create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" lanes key #t #t #t))
             (cli1 #f)
             (cli2 #f))
        (unwind-protect
          (let ((ports (tcp-server-ports srv)))
            (set! cli1 (connect-tcp-data-client! (shm-slab-ring-ptr sring) ports "127.0.0.1" key #t #t))
            (let* ((salt1 (tcp-data-client-session-salt cli1))
                   (u64-a (shm-ring-fill-seal-batch! sring nslabs seed slab-sz stream-id: 1 audit-0ulp?: #t))
                   (sent1 (tcp-client-send-batch! cli1 nslabs u64-a 1 +shm-unpin-recycle+))
                   (fl1   (tcp-client-flush! cli1 5000))
                   (ok1   (tcp-server-wait-recv! srv nslabs 5000)))
              (close-tcp-data-client! cli1)
              (set! cli2 (connect-tcp-data-client! (shm-slab-ring-ptr sring) ports "127.0.0.1" key #t #t))
              (let* ((salt2 (tcp-data-client-session-salt cli2))
                     (u64-b (shm-ring-fill-seal-batch! sring nslabs (fx+ seed 1) slab-sz stream-id: 2 audit-0ulp?: #t))
                     (sent2 (tcp-client-send-batch! cli2 nslabs u64-b 2 +shm-unpin-recycle+))
                     (fl2   (tcp-client-flush! cli2 5000))
                     (ok2   (tcp-server-wait-recv! srv (fx* 2 nslabs) 5000))
                     (ss    (tcp-server-stats srv)))
                (and (fx= (u8vector-length salt1) 4)
                     (fx= (u8vector-length salt2) 4)
                     (not (equal? salt1 salt2))
                     (fx= sent1 nslabs) fl1 ok1
                     (fx= sent2 nslabs) fl2 ok2
                     (fx= (%al ss 'recv-slabs -1) (fx* 2 nslabs))
                     (fx= (%al ss 'auth-failures -1) 0)
                     (fx= (%al ss 'replay-rejects -1) 0)
                     (fx= (%al ss 'digest-failures -1) 0)
                     (fx= (%al (shm-ring-stats sring) 'total-pins -1) 0)
                     (fx= (%al (shm-ring-stats dring) 'total-pins -1) 0)))))
          (begin
            (when cli1 (with-catch void (lambda () (close-tcp-data-client! cli1))))
            (when cli2 (with-catch void (lambda () (close-tcp-data-client! cli2))))
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (property "post-close-denial-and-idempotent-teardown" (spec)
      (trials: 6)
      (seed: 44002)
      ((lanes (gen-fixnum-range 1 4)))
      (let* ((sp (%mk-ring-path "prop-cls-src"))
             (dp (%mk-ring-path "prop-cls-dst"))
             (key (%make-key32 77))
             (sring (open-shm-slab-ring! sp region-id: 103 n-slots: 4 slot-bytes: 4096 create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 104 n-slots: 4 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" lanes key #t #t #t))
             (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
        (unwind-protect
          (let ((u64 (shm-ring-fill-seal-batch! sring 2 5 4096 stream-id: 3 audit-0ulp?: #t)))
            (close-tcp-data-client! cli)
            (close-tcp-data-client! cli)
            (close-tcp-data-server! srv)
            (close-tcp-data-server! srv)
            (let ((post-send (tcp-client-send-batch! cli 2 u64 3 +shm-unpin-recycle+))
                  (post-fl   (tcp-client-flush! cli 50))
                  (post-wait (tcp-server-wait-recv! srv 1 50)))
              (and (tcp-data-client-closed? cli)
                   (tcp-data-server-closed? srv)
                   (fx= (tcp-client-in-flight cli) 0)
                   (fx= post-send 0)
                   (not post-fl)
                   (not post-wait)
                   (fx= (%al (shm-ring-stats sring) 'total-pins -1) 0))))
          (begin
            (with-catch void (lambda () (close-tcp-data-client! cli)))
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t))))))))

  (complexity
    (law "server-and-client-telemetry-snapshot-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let* ((dp (%mk-ring-path "cplx"))
               (key (%make-key32 33))
               (dring (open-shm-slab-ring! dp region-id: 105 n-slots: 4 slot-bytes: 4096 create?: #t))
               (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 2 key #t #t #t)))
          (set! *registered-rings* (cons (vector #f srv #f dring) *registered-rings*))
          ;; Mutate inline atomic counter proportional to n to confirm stats read stays O(1).
          (let lp ((i 0))
            (when (fx< i n)
              (let retry ()
                (let* ((cur  (:- (struct-atomic-ref tcp-data-server srv recv-slabs relaxed) :fixnum))
                       (prev (:- (struct-atomic-cas! tcp-data-server srv recv-slabs cur (fx+ cur 1) relaxed) :fixnum)))
                  (unless (fx= prev cur) (retry))))
              (lp (fx+ i 1))))
          srv))
      (op: (srv _n)
        (let lp ((k 0) (acc 0))
          (if (fx>= k 200)
            acc
            (let ((st (tcp-server-stats srv)))
              (lp (fx+ k 1) (fx+ acc (cdr (assq 'recv-slabs st))))))))))

  (benchmarks
    (benchmark "striped-four-lane-aead-bulk-slab-roundtrip-hot" (spec)
      (iters: 10)
      (warmup: 2)
      (samples: 3)
      (setup: ()
        (let* ((sp (%mk-ring-path "bench-src"))
               (dp (%mk-ring-path "bench-dst"))
               (slab-sz 16384)
               (key (%make-key32 88))
               (sring (open-shm-slab-ring! sp region-id: 106 n-slots: 8 slot-bytes: slab-sz create?: #t))
               (dring (open-shm-slab-ring! dp region-id: 107 n-slots: 8 slot-bytes: slab-sz create?: #t))
               (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 4 key #t #t #t))
               (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
          (set! *registered-rings* (cons (vector cli srv sring dring) *registered-rings*))
          (vector sring dring srv cli (box 0))))
      (op: (env)
        (let* ((sring (vector-ref env 0))
               (srv   (vector-ref env 2))
               (cli   (vector-ref env 3))
               (tot-b (vector-ref env 4))
               (u64   (shm-ring-fill-seal-batch! sring 4 19 16384 stream-id: 5 audit-0ulp?: #t)))
          (tcp-client-send-batch! cli 4 u64 5 +shm-unpin-recycle+)
          (tcp-client-flush! cli 5000)
          (set-box! tot-b (fx+ (unbox tot-b) 4))
          (tcp-server-wait-recv! srv (unbox tot-b) 5000))))))

(define-algorithm-test-suite emmu-kv-offheap-tcp-lane-spec-pbt-test
  "EMMU KV Off-Heap Striped TCP AEAD Transport Declarative PBT/Complexity/Bench Suite"
  OffheapTcpLaneTransportSpec.)

;; --- Adversarial Red-Team Wire Attack & Lifecycle Verification Suite ---

(def emmu-kv-offheap-tcp-lane-adversarial-test
  (test-suite "EMMU KV Off-Heap Striped TCP AEAD Adversarial Red-Team Suite"

    (test-case "raw-socket replay attack, reserved word, unknown flags, IV-binding & digest firewall"
      (let* ((dp (%mk-ring-path "adv-wire"))
             (key (%make-key32 #x5a))
             (dring (open-shm-slab-ring! dp region-id: 110 n-slots: 16 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 1 key #t #t #t))
             (port (car (tcp-server-ports srv)))
             (payload (make-u8vector 256 #x42)))
        (unwind-protect
          (begin
            ;; 1. Attack A: Send valid frame seq=0 (accepted), then REPLAY exact same frame on same conn!
            (let ((sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let* ((wr (StreamSocket-writer sk))
                       (f0 (%build-raw-frame key payload 0)))
                  (%write-all-u8! wr f0)
                  (check (tcp-server-wait-recv! srv 1 3000) => #t)
                  ;; Replay exact captured bytes -> MUST fail closed with replay-rejects >= 1!
                  (with-catch void (lambda () (%write-all-u8! wr f0)))
                  (check (%wait-until (lambda () (>= (%al (tcp-server-stats srv) 'replay-rejects 0) 1))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1)
                  (check (>= (%al (tcp-server-stats srv) 'auth-failures 0) 1) => #t))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 2. Attack B: Non-zero reserved word (hdr[20..23] = 7) -> rejected as io-error
            (let ((io0 (%al (tcp-server-stats srv) 'io-errors 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 reserved: 7)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'io-errors 0) io0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 3. Attack C: Unknown flag bit (flags = 7) -> rejected as io-error
            (let ((io0 (%al (tcp-server-stats srv) 'io-errors 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 flags: 7)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'io-errors 0) io0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 4. Attack D: Non-zero AES-CTR counter tail (iv[12..15] = #xFFFFFFFF) with valid HMAC
            (let ((af0 (%al (tcp-server-stats srv) 'auth-failures 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 iv-ctr-tail: #xFFFFFFFF)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'auth-failures 0) af0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 5. Attack E: Mismatched IV sequence (iv[6..11] = 99 != hdrSeq = 0) with valid HMAC
            (let ((af0 (%al (tcp-server-stats srv) 'auth-failures 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 iv-seq-override: 99)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'auth-failures 0) af0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 6. Attack F: Plaintext downgrade when require-aead? is #t
            (let ((af0 (%al (tcp-server-stats srv) 'auth-failures 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 flags: 2 aead-wire?: #f)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'auth-failures 0) af0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            ;; 7. Attack G: Corrupted CRC32C-64 digest inside valid AEAD frame -> digest-failures++
            (let ((df0 (%al (tcp-server-stats srv) 'digest-failures 0))
                  (sk (tcp-connect (InetAddress localhost4 port))))
              (unwind-protect
                (let ((f-bad (%build-raw-frame key payload 0 corrupt-digest?: #t)))
                  (with-catch void (lambda () (%write-all-u8! (StreamSocket-writer sk) f-bad)))
                  (check (%wait-until (lambda () (> (%al (tcp-server-stats srv) 'digest-failures 0) df0))) => #t)
                  (check (%al (tcp-server-stats srv) 'recv-slabs -1) => 1))
                (with-catch void (lambda () (Closer-close sk)))))

            (check (%al (shm-ring-stats dring) 'total-pins -1) => 0))
          (begin
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (test-case "partial-connect rollback, closed-ring rejection & tracked CLOS-MOP engine"
      (let* ((sp (%mk-ring-path "adv-lc-src"))
             (dp (%mk-ring-path "adv-lc-dst"))
             (key (%make-key32 #x2b))
             (sring (open-shm-slab-ring! sp region-id: 111 n-slots: 4 slot-bytes: 4096 create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 112 n-slots: 4 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 1 key #t #t #t))
             (good-port (car (tcp-server-ports srv))))
        (unwind-protect
          (begin
            ;; Invalid port in list rejected before connect
            (check-exception
              (connect-tcp-data-client! (shm-slab-ring-ptr sring) (list good-port 0) "127.0.0.1" key #t #t)
              true)
            ;; Partial-connect failure (lane 0 connects to good-port, lane 1 fails on closed port) rolls back lane 0
            (let* ((tmp-ls (tcp-listen (InetAddress localhost4 0)))
                   (dead-port (InetAddress-port (ServerSocket-address tmp-ls))))
              (Closer-close tmp-ls)
              (check-exception
                (connect-tcp-data-client! (shm-slab-ring-ptr sring) (list good-port dead-port) "127.0.0.1" key #t #t)
                true))
            ;; Tracked CLOS-MOP OffheapTcpLaneEngine. checks
            (check (engine-contract-admissible? OffheapTcpLaneEngine.
                     '((lanes . 4) (require-aead? . #t) (key-bytes . 32) (ring-open? . #t) (anti-replay? . #t)))
                   => #t)
            (check (engine-contract-admissible? OffheapTcpLaneEngine.
                     '((lanes . 4) (require-aead? . #t) (key-bytes . 0) (ring-open? . #t) (anti-replay? . #t)))
                   => #f)
            (check (engine-contract-admissible? OffheapTcpLaneEngine.
                     '((lanes . 4) (require-aead? . #t) (key-bytes . 32) (ring-open? . #t) (anti-replay? . #f)))
                   => #f)
            (check (not (not (memq 'per-connection-monotonic-anti-replay
                                   (engine-capabilities OffheapTcpLaneEngine.))))
                   => #t)
            (let ((sp-pb (engine-specialize OffheapTcpLaneEngine. EpistemicServingRegime.))
                  (sp-cn (engine-specialize OffheapTcpLaneEngine. ColdNoveltyServingRegime.)))
              (check (cdr (assq 'anti-replay? sp-pb)) => #t)
              (check (cdr (assq 'audit-crc32c? sp-cn)) => #t)))
          (begin
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))
        ;; Closed shm-ring-handle MUST be rejected by open-tcp-data-server! and connect-tcp-data-client!
        (let* ((cp (%mk-ring-path "adv-closed-ring"))
               (cring (open-shm-slab-ring! cp region-id: 113 n-slots: 4 slot-bytes: 4096 create?: #t))
               (raw-h (shm-slab-ring-ptr cring)))
          (close-shm-slab-ring! cring unlink?: #t)
          (check-exception (open-tcp-data-server! raw-h "127.0.0.1" 1 key #t #t #t) true)
          (check-exception (connect-tcp-data-client! raw-h '(12345) "127.0.0.1" key #t #t) true))
        (%cleanup-registered-rings!)))))
