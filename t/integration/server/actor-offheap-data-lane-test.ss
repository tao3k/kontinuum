;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Fail-Closed Security Tests for:
;;;   - Lever H10a: Batched Bit-30 `SHM_SLAB_DESC_BATCH` (opcode 10) + C11
;;;     single-crossing batch SHM ops with atomic partial-acquire rollback.
;;;   - Lever H8: Direct C11 off-heap striped TCP + OpenSSL 3 `AES-256-GCM`
;;;     AEAD data lanes (zero Gambit GC heap exposure, wrong-key fail-closed
;;;     rejection, real 2-OS-process 4-lane transfer, and raw TCP mode).
;;;
;;; Grounded in `dev/proofs/lean/ActorOffheapBioAndShmBatchSafety.lean` (8/8)
;;; and `dev/proofs/cbmc/shm-offheap-io-c11/harness.c` (`0/113`, `3/3` mutants).

(import :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        :tao3k/kontinuum/server/actor-protocol/engine-direct-lanes
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane)

(export actor-offheap-data-lane-test)

(def %pass (string->utf8 "kont-oh-lane-test-pass"))

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%tmp-tag prefix)
  (string-append "/tmp/" prefix "-" (number->string (getpid)) "-"
                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-type path) 'directory)
      (begin
        (for-each (lambda (f) (%rm-rf! (string-append path "/" f)))
                  (directory-files path))
        (with-catch void (lambda () (delete-directory path))))
      (with-catch void (lambda () (delete-file path))))))

(def (%flip-file-byte! (path : :string) offset (mask : :fixnum))
  (let ((p (open-file [path: path direction: 'input-output create: #f truncate: #f])))
    (dynamic-wind void
      (lambda ()
        (input-port-byte-position p offset)
        (let ((b (read-u8 p)))
          (output-port-byte-position p offset)
          (write-u8 (fxxor (:- b :fixnum) mask) p)
          (force-output p)))
      (lambda () (close-port p)))))

(def (%resolve-gxi)
  (let ((gh (getenv "GERBIL_HOME" #f)))
    (if (and gh (file-exists? (string-append gh "/bin/gxi")))
      (string-append gh "/bin/gxi")
      (car (command-line)))))

(def (%wait-until pred (timeout-s 3.0))
  (let ((dl (+ (exact->inexact (time->seconds (current-time))) timeout-s)))
    (let lp ()
      (cond
       ((pred) #t)
       ((>= (exact->inexact (time->seconds (current-time))) dl) #f)
       (else (thread-sleep! 0.005) (lp))))))

(def actor-offheap-data-lane-test
  (test-suite "H10a Batched SHM Descriptors & H8 Direct C11 Off-Heap AES-256-GCM Data Lanes"

    (test-case "H10a opcode-10 roundtrip (k=1, k=64, u64>2^60), mTLS batch consume & rollback"
      ;; 1. Codec roundtrip for k=1 and k=64 (verifies strict wire savings & bignum u64 digest)
      (for-each
        (lambda (cnt)
          (let ((u64 (make-u64vector (fx* cnt 4)))
                (big-dig #xFEDCBA9876543211)
                (big-ep  #x0000123456780000))
            (let lp ((i 0))
              (when (fx< i cnt)
                (let ((k (fx* i 4)))
                  (u64vector-set! u64 k (+ big-ep i))
                  (u64vector-set! u64 (fx+ k 1) (bitwise-ior (arithmetic-shift i 32) (+ 4096 i)))
                  (u64vector-set! u64 (fx+ k 2) (bitwise-xor big-dig (* i #x1010101)))
                  (u64vector-set! u64 (fx+ k 3) (+ 100 i)))
                (lp (fx+ i 1))))
            (let* ((framed (encode-fast-rpc-shm-desc-batch "kv-b" 77 9 cnt u64 42 +frpc-flag-oneway+))
                   (buf (cdr framed))
                   (hdr (decode-u32-be buf 0))
                   (blen (fxand hdr +wire-len-mask+))
                   (want-plen (fx+ +shm-batch-hdr-bytes+ (fx* cnt +shm-batch-entry-bytes+))))
              (check (not (fx= (fxand hdr +wire-fast-rpc-flag+) 0)) => #t)
              (check (fx= (fxand hdr +wire-raw-flag+) 0) => #t)
              (check blen => (fx+ +frpc-hdr-bytes+ 4 want-plen))
              (when (fx> cnt 1)
                (check (< want-plen (fx* cnt +shm-slab-desc-bytes+)) => #t))
              (let-values (((aname msg) (decode-fast-rpc-body "did:peer:1" buf blen 4)))
                (check aname => "kv-b")
                (check (fast-rpc-opcode msg) => +frpc-op-shm-slab-desc-batch+)
                (let ((pl (fast-rpc-payload msg)))
                  (check (shm-batch-region-id pl) => 77)
                  (check (shm-batch-stream-id pl) => 9)
                  (check (shm-batch-count pl) => cnt)
                  (let ((du (shm-batch-u64 pl)))
                    (check (u64vector-ref du 0) => big-ep)
                    (check (u64vector-ref du 2) => big-dig)
                    (let ((lk (fx* (fx- cnt 1) 4)))
                      (check (u64vector-ref du lk) => (+ big-ep (fx- cnt 1)))
                      (check (u64vector-ref du (fx+ lk 2))
                             => (bitwise-xor big-dig (* (fx- cnt 1) #x1010101)))
                      (check (u64vector-ref du (fx+ lk 3)) => (+ 100 (fx- cnt 1))))))))))
        '(1 64))

      ;; 2. Partial-acquire rollback: 4-slot ring requesting batch of 5 leaves 0 stuck WRITING slots!
      (let* ((p-small (string-append (%tmp-tag "kont-h10a-rb") ".ring"))
             (sr (open-shm-slab-ring! p-small region-id: 11 n-slots: 4 slot-bytes: 4096 create?: #t)))
        (dynamic-wind void
          (lambda ()
            (check (shm-ring-acquire-seal-raw-batch! sr 5 4096 stream-id: 1) => #f)
            (check (shm-ring-fill-seal-batch! sr 5 #x22 4096 stream-id: 1 audit-0ulp?: #t) => #f)
            (let lp ((i 0))
              (when (fx< i 4)
                (let-values (((st pins _ep) (shm-ring-slot-word-parts sr i)))
                  (check st => +shm-state-free+)
                  (check pins => 0))
                (lp (fx+ i 1))))
            ;; All 4 slots remain immediately acquirable as a single batch of 4!
            (let ((out (shm-ring-fill-seal-batch! sr 4 #x33 4096 stream-id: 1 audit-0ulp?: #t)))
              (check (u64vector? out) => #t)
              (check (shm-ring-consume-batch! sr (vector 11 1 4 out) audit-0ulp?: #t auto-recycle?: #t) => 4)
              (let ((st (shm-ring-stats sr)))
                (check (%al st 'total-pins -1) => 0)
                (check (%al st 'recycled -1) => 4))))
          (lambda () (close-shm-slab-ring! sr unlink?: #t))))

      ;; 3. Live mTLS opcode-10 delivery (64 x 16 KiB = 1 MiB in ONE Bit-30 frame)
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass))
             (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (spath (string-append (%tmp-tag "kont-h10a-live") ".ring"))
             (pring (open-shm-slab-ring! spath region-id: 12 n-slots: 64 slot-bytes: 16384 create?: #t))
             (cring (open-shm-slab-ring! spath create?: #f)))
        (let-values (((_ck _cc _cdid chost) (%make-node-host rcap rdid expire))
                     ((_wk _wc wdid whost) (%make-node-host rcap rdid expire)))
          (let* ((wah (ensemble-host-actor-host whost))
                 (waddr (ensemble-host-listen! whost (InetAddress localhost4 0)))
                 (rdy (make-completion 'h10a-rdy))
                 (done (make-completion 'h10a-done)))
            (dynamic-wind void
              (lambda ()
                (spawn/name 'h10a-sink
                  (lambda ()
                    (parameterize ((current-actor-host wah))
                      (ActorHost-register! wah "b-sink")
                      (completion-try-post! rdy #t)
                      (let ((m (thread-receive)))
                        (if (and (fast-rpc-message? m)
                                 (fx= (fast-rpc-opcode m) +frpc-op-shm-slab-desc-batch+))
                          (completion-try-post!
                            done (shm-ring-consume-batch! cring (fast-rpc-payload m)
                                                          audit-0ulp?: #t auto-recycle?: #t))
                          (completion-try-post! done -1))))))
                (completion-wait! rdy)
                (ensemble-host-connect! chost wdid (list waddr))
                (let ((out (shm-ring-fill-batch-and-notify!
                             pring chost wdid "b-sink" 64 #x10 16384
                             stream-id: 3 base-block-idx: 0 audit-0ulp?: #t)))
                  (check (u64vector? out) => #t))
                (check (completion-wait! done) => 64)
                (let ((st (shm-ring-stats pring)))
                  (check (%al st 'total-pins -1) => 0)
                  (check (%al st 'recycled -1) => 64)))
              (lambda ()
                (with-catch void (lambda () (ensemble-host-close! chost)))
                (with-catch void (lambda () (ensemble-host-close! whost)))
                (with-catch void (lambda () (close-shm-slab-ring! cring unlink?: #f)))
                (with-catch void (lambda () (close-shm-slab-ring! pring unlink?: #t)))))))))

    (test-case "H10a <aname>/kv batch staging + single tampered slot fail-closed reject"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass))
             (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (spath (string-append (%tmp-tag "kont-h10a-kv") ".ring"))
             (ring (open-shm-slab-ring! spath region-id: 19 n-slots: 16 slot-bytes: 4096 create?: #t))
             (stage-id (string-append "h10a-stg-" (number->string (getpid)))))
        (let-values (((_ck _cc _cdid chost) (%make-node-host rcap rdid expire))
                     ((_wk _wc wdid whost) (%make-node-host rcap rdid expire)))
          (let* ((wah (ensemble-host-actor-host whost))
                 (waddr (ensemble-host-listen! whost (InetAddress localhost4 0)))
                 (kv-th (spawn-engine-kv-sink! wah "eng-b" stage-id #t ring)))
            (dynamic-wind void
              (lambda ()
                (ensemble-host-connect! chost wdid (list waddr))
                ;; 8 clean slots staged via 1 opcode-10 frame, then released cleanly
                (let ((u64 (shm-ring-fill-seal-batch! ring 8 #x40 4096 stream-id: 51 audit-0ulp?: #t)))
                  (check (u64vector? u64) => #t)
                  (ensemble-host-send-fast-rpc!
                    chost wdid (encode-fast-rpc-shm-desc-batch "eng-b/kv" 19 51 8 u64)))
                (let-values (((sl cnt bts) (pd-slab-stage-take! stage-id 51 8 timeout-s: 5.0)))
                  (check cnt => 8)
                  (check bts => (fx* 8 4096))
                  (check (%al (shm-ring-stats ring) 'total-pins -1) => 8)
                  (pd-slab-stage-release-slabs! stage-id sl)
                  (check (%al (shm-ring-stats ring) 'total-pins -1) => 0))
                ;; 4 slots with 1 byte flipped in slot #2 -> 3 staged, 1 fail-closed rejected, 0 leaked pins!
                (let* ((rej0 (engine-shm-audit-rejects))
                       (u64 (shm-ring-fill-seal-batch! ring 4 #x80 4096 stream-id: 52 audit-0ulp?: #t))
                       (bad-sl (:- (bitwise-and (arithmetic-shift (u64vector-ref u64 9) -32) #xffffffff) :fixnum))
                       (foff (shm-ring-slot-file-offset ring bad-sl)))
                  (%flip-file-byte! spath (+ foff 77) #x80)
                  (ensemble-host-send-fast-rpc!
                    chost wdid (encode-fast-rpc-shm-desc-batch "eng-b/kv" 19 52 4 u64))
                  (let-values (((sl cnt _bts) (pd-slab-stage-take! stage-id 52 3 timeout-s: 5.0)))
                    (check cnt => 3)
                    (check (%wait-until (lambda () (fx>= (engine-shm-audit-rejects) (fx+ rej0 1)))) => #t)
                    (pd-slab-stage-release-slabs! stage-id sl)
                    (let ((st (shm-ring-stats ring)))
                      (check (%al st 'total-pins -1) => 0)
                      (check (%al st 'active-sealed -1) => 0)))))
              (lambda ()
                (stop-engine-companion-thread! kv-th)
                (pd-slab-stage-purge-stage! stage-id)
                (pd-slab-stage-bind-release-hook! stage-id #f)
                (with-catch void (lambda () (ensemble-host-close! chost)))
                (with-catch void (lambda () (ensemble-host-close! whost)))
                (with-catch void (lambda () (close-shm-slab-ring! ring unlink?: #t)))))))))

    (test-case "H8 4-lane off-heap AES-256-GCM AEAD (4 MiB byte-exact) + wrong-key fail-closed"
      (check (offheap-aead-available?) => #t)
      (check (>= (offheap-aead-version-num) #x30000000) => #t)
      (let* ((src-p (string-append (%tmp-tag "kont-h8-src") ".ring"))
             (dst-p (string-append (%tmp-tag "kont-h8-dst") ".ring"))
             (n-slabs 64)
             (slab-sz 65536)
             (key-ok (make-offheap-session-key #x5a))
             (key-bad (make-offheap-session-key #x99))
             (sring (open-shm-slab-ring! src-p region-id: 21 n-slots: 64 slot-bytes: slab-sz create?: #t))
             (dring (open-shm-slab-ring! dst-p region-id: 22 n-slots: 64 slot-bytes: slab-sz create?: #t))
             (srv #f) (cli #f) (bad-cli #f))
        (dynamic-wind void
          (lambda ()
            ;; Fail-closed server creation when require-aead?: #t and key32 is empty
            (check-exception (open-offheap-data-server! dring lanes: 4 key32: (make-u8vector 0) require-aead?: #t)
                             true)
            (set! srv (open-offheap-data-server! dring lanes: 4 key32: key-ok
                                                 require-aead?: #t require-0ulp?: #t auto-recycle-rx?: #f))
            (let ((ports (offheap-server-ports srv)))
              (check (length ports) => 4)
              (set! cli (connect-offheap-data-client! sring ports key32: key-ok
                                                      use-aead?: #t compute-0ulp?: #t))
              (let ((u64 (shm-ring-fill-seal-batch! sring n-slabs #x10 slab-sz stream-id: 7 audit-0ulp?: #t)))
                (check (u64vector? u64) => #t)
                (check (offheap-client-send-batch! cli n-slabs u64 stream-id: 7 auto-recycle?: #t) => n-slabs)
                (check (offheap-client-flush! cli timeout-ms: 10000) => #t))
              (check (offheap-server-wait-recv! srv n-slabs timeout-ms: 10000) => #t)
              (let ((ss (offheap-server-stats srv))
                    (cs (offheap-client-stats cli)))
                (check (%al ss 'recv-slabs -1) => n-slabs)
                (check (%al ss 'recv-bytes -1) => (fx* n-slabs slab-sz))
                (check (%al ss 'auth-failures -1) => 0)
                (check (%al ss 'digest-failures -1) => 0)
                (check (%al cs 'sent-slabs -1) => n-slabs)
                (check (%al cs 'tx-errors -1) => 0)
                (check (%al cs 'unpinned-slabs -1) => n-slabs)
                (check (%al (shm-ring-stats sring) 'total-pins -1) => 0)
                (check (%al (shm-ring-stats dring) 'total-pins -1) => 0))
              ;; Verify all 64 received slabs are byte-exact bijection of #x10..#x4f
              (let ((seen (make-vector 256 #f))
                    (tmp (make-u8vector slab-sz 0)))
                (let lp ((sl 0))
                  (when (fx< sl n-slabs)
                    (let-values (((st pins ep) (shm-ring-slot-word-parts dring sl)))
                      (check st => +shm-state-sealed+)
                      (check pins => 0)
                      (check (shm-ring-try-pin! dring sl ep) => #t)
                      (check (shm-ring-read-copy! dring sl ep tmp slab-sz) => slab-sz)
                      (let* ((seed (u8vector-ref tmp 1))
                             (bidx (fx- seed #x10)))
                        (check (and (fx>= seed #x10) (fx< seed (+ #x10 n-slabs))) => #t)
                        (check (vector-ref seen bidx) => #f)
                        (vector-set! seen bidx #t)
                        (check (u8vector-ref tmp 0) => (fxand (fxxor seed bidx) #xff))
                        (check (u8vector-ref tmp 12345) => seed)
                        (check (u8vector-ref tmp (fx- slab-sz 1)) => (fxand (+ seed 7 bidx) #xff)))
                      (check (shm-ring-unpin! dring sl +shm-unpin-recycle+) => #t))
                    (lp (fx+ sl 1)))))
              ;; Close valid client so RX lanes accept the wrong-key attacker connection
              (close-offheap-data-client! cli)
              (set! cli #f)
              (set! bad-cli (connect-offheap-data-client! sring ports key32: key-bad
                                                          use-aead?: #t compute-0ulp?: #t))
              (let ((bu (shm-ring-fill-seal-batch! sring 4 #xaa slab-sz stream-id: 8 audit-0ulp?: #t)))
                (check (offheap-client-send-batch! bad-cli 4 bu stream-id: 8 auto-recycle?: #t) => 4)
                (check (offheap-client-flush! bad-cli timeout-ms: 5000) => #t))
              (check (%wait-until (lambda () (>= (%al (offheap-server-stats srv) 'auth-failures 0) 1))) => #t)
              (let ((ss2 (offheap-server-stats srv)))
                (check (%al ss2 'recv-slabs -1) => n-slabs) ;; NEVER sealed bad AEAD frame!
                (check (%al (shm-ring-stats sring) 'total-pins -1) => 0)
                (check (%al (shm-ring-stats dring) 'total-pins -1) => 0)
                (check (%al (shm-ring-stats dring) 'active-sealed -1) => 0))))
          (lambda ()
            (when bad-cli (with-catch void (lambda () (close-offheap-data-client! bad-cli))))
            (when cli (with-catch void (lambda () (close-offheap-data-client! cli))))
            (when srv (with-catch void (lambda () (close-offheap-data-server! srv))))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (test-case "H8 real 2-OS-process 4-lane TCP AES-256-GCM transfer (4 MiB Audit0ULP)"
      (let* ((tdir (%tmp-tag "kont-h8-xproc"))
             (dst-p (string-append tdir "/dst.ring"))
             (src-p (string-append tdir "/src.ring"))
             (cscript (string-append tdir "/child.ss"))
             (n-slabs 64)
             (slab-sz 65536)
             (key (make-offheap-session-key #x3c)))
        (create-directory [path: tdir permissions: #o700])
        (dynamic-wind void
          (lambda ()
            (let* ((dring (open-shm-slab-ring! dst-p region-id: 31 n-slots: 64 slot-bytes: slab-sz create?: #t))
                   (srv (open-offheap-data-server! dring lanes: 4 key32: key
                                                   require-aead?: #t require-0ulp?: #t auto-recycle-rx?: #t))
                   (ports (offheap-server-ports srv)))
              (dynamic-wind void
                (lambda ()
                  (call-with-output-file cscript
                    (lambda (out)
                      (for-each (lambda (form) (write form out) (newline out))
                        `((import :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
                                  :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane)
                          (def (run-child!)
                            ;; Regression: standalone gxi WITHOUT :std/ensemble preloading OpenSSL 3!
                            ;; Must isolate OpenSSL 3 (never libboringssl.dylib via RTLD_DEFAULT).
                            (let* ((raw-r (open-shm-slab-ring! ,(string-append tdir "/raw-smoke.ring")
                                                               region-id: 33 n-slots: 4 slot-bytes: 4096 create?: #t))
                                   (raw-s (open-offheap-data-server! raw-r lanes: 2 require-aead?: #f
                                                                     require-0ulp?: #t auto-recycle-rx?: #t)))
                              (close-offheap-data-server! raw-s)
                              (close-shm-slab-ring! raw-r unlink?: #t))
                            (unless (and (offheap-aead-available?) (>= (offheap-aead-version-num) #x30000000))
                              (error "child failed OpenSSL 3 ABI provenance gate" (offheap-aead-version-num)))
                            (let* ((sr (open-shm-slab-ring! ,src-p region-id: 32 n-slots: ,n-slabs
                                                            slot-bytes: ,slab-sz create?: #t))
                                   (k (make-offheap-session-key #x3c))
                                   (c (connect-offheap-data-client! sr ',ports key32: k
                                                                    use-aead?: #t compute-0ulp?: #t)))
                              (let ((u64 (shm-ring-fill-seal-batch! sr ,n-slabs #x20 ,slab-sz
                                                                    stream-id: 9 audit-0ulp?: #t)))
                                (unless (and u64 (= (offheap-client-send-batch! c ,n-slabs u64
                                                                               stream-id: 9 auto-recycle?: #t)
                                                    ,n-slabs))
                                  (error "child send-batch failed"))
                                (unless (offheap-client-flush! c timeout-ms: 10000)
                                  (error "child flush failed")))
                              (let ((st (shm-ring-stats sr)))
                                (unless (= (cdr (assq 'total-pins st)) 0)
                                  (error "child leaked pins" st)))
                              (close-offheap-data-client! c)
                              (close-shm-slab-ring! sr unlink?: #t)
                              (displayln "XPROC_H8_AEAD_OK")))
                          (run-child!)))))
                  (let* ((proc (open-process [path: (%resolve-gxi)
                                              arguments: (list "-:p2,max-heap=2G,debug=q" cscript)
                                              stdin-redirection: #t
                                              stdout-redirection: #t
                                              stderr-redirection: #t]))
                         (_ (close-output-port proc))
                         (watch-th (spawn/name 'h8-xp-watch
                                     (lambda ()
                                       (let* ((s (read-line proc #f))
                                              (rc (process-status proc)))
                                         (close-port proc)
                                         (cons rc (or s "")))))))
                    (let ((res (thread-join! watch-th 20.0 'child-timeout)))
                      (check (pair? res) => #t)
                      (unless (and (pair? res) (fx= (car res) 0))
                        (displayln "H8_CHILD_DEBUG: " res))
                      (check (car res) => 0)
                      (check (not (not (string-contains (cdr res) "XPROC_H8_AEAD_OK"))) => #t))
                    (check (offheap-server-wait-recv! srv n-slabs timeout-ms: 10000) => #t)
                    (let ((ss (offheap-server-stats srv)))
                      (check (%al ss 'recv-slabs -1) => n-slabs)
                      (check (%al ss 'recv-bytes -1) => (fx* n-slabs slab-sz))
                      (check (%al ss 'auth-failures -1) => 0)
                      (check (%al ss 'digest-failures -1) => 0)
                      (check (%al (shm-ring-stats dring) 'total-pins -1) => 0))))
                (lambda ()
                  (with-catch void (lambda () (close-offheap-data-server! srv)))
                  (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))
          (lambda () (%rm-rf! tdir)))))

    (test-case "H8 4-lane raw unencrypted mode with Audit0ULP (2 MiB)"
      (let* ((src-p (string-append (%tmp-tag "kont-h8-rsrc") ".ring"))
             (dst-p (string-append (%tmp-tag "kont-h8-rdst") ".ring"))
             (n-slabs 32)
             (slab-sz 65536)
             (sring (open-shm-slab-ring! src-p region-id: 41 n-slots: 32 slot-bytes: slab-sz create?: #t))
             (dring (open-shm-slab-ring! dst-p region-id: 42 n-slots: 32 slot-bytes: slab-sz create?: #t))
             (srv (open-offheap-data-server! dring lanes: 4 require-aead?: #f
                                             require-0ulp?: #t auto-recycle-rx?: #t))
             (cli #f))
        (dynamic-wind void
          (lambda ()
            (set! cli (connect-offheap-data-client! sring (offheap-server-ports srv)
                                                    use-aead?: #f compute-0ulp?: #t))
            (let ((u64 (shm-ring-fill-seal-batch! sring n-slabs #x60 slab-sz stream-id: 11 audit-0ulp?: #t)))
              (check (offheap-client-send-batch! cli n-slabs u64 stream-id: 11 auto-recycle?: #t) => n-slabs)
              (check (offheap-client-flush! cli timeout-ms: 10000) => #t)
              (check (offheap-server-wait-recv! srv n-slabs timeout-ms: 10000) => #t)
              (let ((ss (offheap-server-stats srv)))
                (check (%al ss 'recv-slabs -1) => n-slabs)
                (check (%al ss 'digest-failures -1) => 0)
                (check (%al (shm-ring-stats sring) 'total-pins -1) => 0)
                (check (%al (shm-ring-stats dring) 'total-pins -1) => 0))))
          (lambda ()
            (when cli (with-catch void (lambda () (close-offheap-data-client! cli))))
            (with-catch void (lambda () (close-offheap-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))))
