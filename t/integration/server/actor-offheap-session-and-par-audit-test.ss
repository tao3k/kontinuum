;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Security Tests for:
;;;   - Lever H8b: RFC 5869 `HKDF-SHA256` session-key derivation, OS CSPRNG,
;;;     Bit-30 opcode-11 (`OFFHEAP_LANE_HELLO`) 1-RTT Lane-0 negotiation,
;;;     monotonic `rekey-epoch` replay rejection, plaintext downgrade rejection,
;;;     live key rotation, zero-GC raw off-heap address streaming, and 3-tier
;;;     `pd-handoff.ss` routing (`SHM > H8 AEAD > Bit-31 mTLS`).
;;;   - Lever H5b-par: Persistent multi-core C11 worker pool parallel batch fill
;;;     & hardware `CRC32C-64` `Audit0ULP` parity vs serial + tamper fail-closed.
;;;
;;; Grounded in `ActorOffheapSessionAndParallelAuditSafety.lean` (10/10) and
;;; CBMC `offheap-session-and-par-batch-c11/harness.c` (`0/59`, `7/7` mutants).

(import :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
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
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/session
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff)

(export actor-offheap-session-and-par-audit-test)

(def %pass (string->utf8 "kont-oh-sess-test-pass"))

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%tmp-ring prefix)
  (string-append "/tmp/" prefix "-" (number->string (getpid)) "-"
                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))
                 ".ring"))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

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

(def actor-offheap-session-and-par-audit-test
  (test-suite "H8b HKDF Session Negotiation, 3-Tier P/D Routing & H5b-par Multi-Core Audit0ULP"

    (test-case "RFC 5869 HKDF-SHA256 KAT, CSPRNG, concatenation injectivity & 3-tier selector"
      (check (offheap-hkdf-selftest?) => #t)
      (let* ((r1 (offheap-random-bytes 32))
             (r2 (offheap-random-bytes 32))
             (sec (offheap-random-bytes 32))
             (k1 (offheap-derive-session-key sec 1 "did:ab" "did:c" r1 r2))
             (k1b (offheap-derive-session-key sec 1 "did:ab" "did:c" r1 r2))
             ;; Concatenation ambiguity check: ("ab","c") vs ("a","bc") MUST differ!
             (ka (offheap-derive-session-key sec 1 "ab" "c" r1 r2))
             (kb (offheap-derive-session-key sec 1 "a" "bc" r1 r2))
             ;; Rekey epoch isolation: ep=1 vs ep=2 MUST differ!
             (k2 (offheap-derive-session-key sec 2 "did:ab" "did:c" r1 r2))
             ;; Role swap isolation: (c, s) vs (s, c) MUST differ!
             (ks (offheap-derive-session-key sec 1 "did:c" "did:ab" r1 r2)))
        (check (equal? r1 r2) => #f)
        (check (equal? k1 k1b) => #t)
        (check (equal? ka kb) => #f)
        (check (equal? k1 k2) => #f)
        (check (equal? k1 ks) => #f))
      ;; 3-tier CBMC-verified priority matrix
      (check (offheap-select-transport-tier #t #t #t #t #t 65536 1) => 'shm-batch)
      (check (offheap-select-transport-tier #f #t #t #t #t 65536 1) => 'offheap-aead)
      (check (offheap-select-transport-tier #f #t #t #t #t 4096 1)  => 'mtls-bit31) ;; < 16 KiB anti-neg-ROI
      (check (offheap-select-transport-tier #f #t #t #t #t 4096 2)  => 'offheap-aead) ;; multi-slab bulk
      (check (offheap-select-transport-tier #f #t #f #t #t 65536 1) => 'mtls-bit31) ;; no plaintext downgrade!
      (check (offheap-select-transport-tier #f #t #f #f #t 65536 1) => 'reject-no-aead)
      (check (offheap-select-transport-tier #f #t #f #t #f 65536 1) => 'offheap-raw))

    (test-case "Bit-30 opcode-11 OFFHEAP_LANE_HELLO REQ/REPLY codec roundtrip"
      (let* ((nc (offheap-random-bytes 32))
             (ports '(50100 50101 50102 50103 50104 50105 50106 50107))
             (big-ep #x0000123456789AB1)
             (fr (encode-fast-rpc-offheap-hello "oh/hello" big-ep 3 8 nc ports "127.0.0.1" 77 +frpc-flag-reply+))
             (buf (cdr fr))
             (hdr (decode-u32-be buf 0))
             (blen (fxand hdr +wire-len-mask+)))
        (check (not (fx= (fxand hdr +wire-fast-rpc-flag+) 0)) => #t)
        (let-values (((aname msg) (decode-fast-rpc-body "did:peer:s" buf blen 4)))
          (check aname => "oh/hello")
          (check (fast-rpc-opcode msg) => +frpc-op-offheap-lane-hello+)
          (check (fast-rpc-flags msg) => +frpc-flag-reply+)
          (check (fast-rpc-seqno msg) => 77)
          (let ((pl (fast-rpc-payload msg)))
            (check (oh-hello-epoch pl) => big-ep)
            (check (oh-hello-flags pl) => 3)
            (check (oh-hello-n-lanes pl) => 8)
            (check (equal? (oh-hello-nonce pl) nc) => #t)
            (check (oh-hello-ports pl) => ports)
            (check (oh-hello-host pl) => "127.0.0.1")))))

    (test-case "Live Lane-0 HKDF-SHA256 negotiation, zero-GC addr stream, replay reject & rekey"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (secret (offheap-random-bytes 32))
             (sp (%tmp-ring "kont-h8b-src")) (dp (%tmp-ring "kont-h8b-dst")) (ap (%tmp-ring "kont-h8b-aux"))
             (sr (open-shm-slab-ring! sp region-id: 61 n-slots: 64 slot-bytes: 65536 create?: #t))
             (dr (open-shm-slab-ring! dp region-id: 62 n-slots: 64 slot-bytes: 65536 create?: #t))
             ;; Auxiliary 1 MiB contiguous off-heap buffer simulating ADR-0074 (gate|up|down) expert slab!
             (ar (open-shm-slab-ring! ap region-id: 63 n-slots: 1 slot-bytes: 1048576 create?: #t))
             (acc #f) (sess #f))
        (let-values (((_ck _cc cdid chost) (%make-node-host rcap rdid expire))
                     ((_wk _wc wdid whost) (%make-node-host rcap rdid expire)))
          (dynamic-wind void
            (lambda ()
              (let ((waddr (ensemble-host-listen! whost (InetAddress localhost4 0))))
                (set! acc (spawn-offheap-session-acceptor!
                            whost dr secret actor-name: "oh/hello" max-lanes: 8
                            require-aead?: #t require-0ulp?: #t auto-recycle-rx?: #t))
                (ensemble-host-connect! chost wdid (list waddr))
                ;; 1. Negotiate epoch=1 4-lane AES-256-GCM session
                (set! sess (offheap-negotiate-peer-session!
                             chost wdid sr secret actor-name: "oh/hello" rekey-epoch: 1
                             lanes: 4 require-aead?: #t audit-0ulp?: #t))
                (check (offheap-session-epoch sess) => 1)
                (check (offheap-session-aead? sess) => #t)
                (check (offheap-acceptor-epoch acc cdid) => 1)
                ;; 2. Stream 8 x 64 KiB u8vector + 1 MiB (16 x 64 KiB) raw off-heap addr (0 B GC!)
                (let ((blob (make-u8vector 65536 #x5c)))
                  (do ((i 0 (fx+ i 1))) ((fx= i 8))
                    (check (offheap-session-send-u8! sess blob stream-id: 10 block-idx: i) => #t)))
                (let ((ad (shm-ring-publish-pattern! ar #x7a 1048576 stream-id: 11 block-idx: 0 audit-0ulp?: #f)))
                  (check (vector? ad) => #t)
                  (let ((addr (shm-ring-slot-ptr-addr ar (shm-desc-slot-idx ad))))
                    (check (offheap-session-send-addr! sess addr 1048576 stream-id: 11 base-block-idx: 0) => 16)))
                (check (offheap-session-flush! sess timeout-ms: 10000) => #t)
                (let ((srv1 (offheap-acceptor-server acc cdid)))
                  (check (offheap-server-wait-recv! srv1 24 timeout-ms: 10000) => #t)
                  (let ((st (offheap-server-stats srv1)))
                    (check (%al st 'recv-slabs -1) => 24)
                    (check (%al st 'auth-failures -1) => 0)
                    (check (%al st 'digest-failures -1) => 0)))
                ;; 3. Stale/replayed epoch=1 rejected (code 409) & plaintext downgrade rejected (code 403)
                (let ((rep-stale (ensemble-host-call-fast-rpc!
                                   chost wdid
                                   (lambda (sq)
                                     (encode-fast-rpc-offheap-hello "oh/hello" 1 3 4 (offheap-random-bytes 32)
                                                                    '() "" sq +frpc-flag-req+))))
                      (rep-plain (ensemble-host-call-fast-rpc!
                                   chost wdid
                                   (lambda (sq)
                                     (encode-fast-rpc-offheap-hello "oh/hello" 2 0 4 (offheap-random-bytes 32)
                                                                    '() "" sq +frpc-flag-req+)))))
                  (check (fast-rpc-opcode rep-stale) => +frpc-op-reply-err+)
                  (check (vector-ref (fast-rpc-payload rep-stale) 0) => 409)
                  (check (fast-rpc-opcode rep-plain) => +frpc-op-reply-err+)
                  (check (vector-ref (fast-rpc-payload rep-plain) 0) => 403))
                ;; 4. Live monotonic rekey epoch 1 -> 2 with fresh HKDF-derived AES-256-GCM key!
                (check (offheap-session-rekey! sess 2) => #t)
                (check (offheap-session-epoch sess) => 2)
                (check (offheap-acceptor-epoch acc cdid) => 2)
                (let ((blob2 (make-u8vector 65536 #xa3)))
                  (do ((i 0 (fx+ i 1))) ((fx= i 8))
                    (check (offheap-session-send-u8! sess blob2 stream-id: 12 block-idx: i) => #t)))
                (check (offheap-session-flush! sess timeout-ms: 10000) => #t)
                (let ((srv2 (offheap-acceptor-server acc cdid)))
                  (check (offheap-server-wait-recv! srv2 8 timeout-ms: 10000) => #t)
                  (let ((st2 (offheap-server-stats srv2))
                        (ast (offheap-acceptor-stats acc)))
                    (check (%al st2 'auth-failures -1) => 0)
                    (check (%al st2 'digest-failures -1) => 0)
                    (check (%al ast 'accepted -1) => 2)
                    (check (%al ast 'rejected -1) => 2)
                    (check (%al ast 'rekeys -1) => 1)))
                (check (%al (shm-ring-stats sr) 'total-pins -1) => 0)
                (check (%al (shm-ring-stats dr) 'total-pins -1) => 0)))
            (lambda ()
              (when sess (with-catch void (lambda () (close-offheap-peer-session! sess))))
              (when acc (with-catch void (lambda () (stop-offheap-session-acceptor! acc))))
              (with-catch void (lambda () (ensemble-host-close! chost)))
              (with-catch void (lambda () (ensemble-host-close! whost)))
              (with-catch void (lambda () (close-shm-slab-ring! ar unlink?: #t)))
              (with-catch void (lambda () (close-shm-slab-ring! sr unlink?: #t)))
              (with-catch void (lambda () (close-shm-slab-ring! dr unlink?: #t))))))))

    (test-case "pd-handoff.ss 3-tier auto-upgrade: small->Bit31, bulk->H8 AEAD, same-host->SHM"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (secret (offheap-random-bytes 32))
             (sp (%tmp-ring "kont-pd3-s")) (dp (%tmp-ring "kont-pd3-d")) (mp (%tmp-ring "kont-pd3-m"))
             (sr (open-shm-slab-ring! sp region-id: 71 n-slots: 16 slot-bytes: 65536 create?: #t))
             (dr (open-shm-slab-ring! dp region-id: 72 n-slots: 16 slot-bytes: 65536 create?: #t))
             (mr (open-shm-slab-ring! mp region-id: 73 n-slots: 16 slot-bytes: 65536 create?: #t))
             (acc #f) (sess #f))
        (let-values (((_ck _cc cdid chost) (%make-node-host rcap rdid expire))
                     ((_wk _wc wdid whost) (%make-node-host rcap rdid expire)))
          (dynamic-wind void
            (lambda ()
              (let* ((waddr (ensemble-host-listen! whost (InetAddress localhost4 0)))
                     (dw (make-cluster-worker "dec-1" wdid (Handle wdid "eng-d") "audit" #t
                           (make-atomic-fxbox 1) (make-atomic-fxbox 1) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                     (cs (make-cluster-state chost (ensemble-host-actor-host chost) #f (make-mutex 'pd3-cs)
                           (list dw) (make-hash-table) (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0))))
                (cluster-set-worker-role! cs "dec-1" 'decode)
                (set! acc (spawn-offheap-session-acceptor! whost dr secret actor-name: "pd/oh" max-lanes: 4))
                (ensemble-host-connect! chost wdid (list waddr))
                (set! sess (offheap-negotiate-peer-session! chost wdid sr secret actor-name: "pd/oh" lanes: 4))
                (cluster-register-peer-offheap-session! cs wdid sess)
                ;; 1. Small 4 KiB chunk stays on Bit-31 mTLS (anti-negative-ROI)
                (let ((ds1 (open-pd-delta-stream! cs dw)))
                  (check (pd-delta-stream-push-chunk! ds1 0 (make-u8vector 4096 #x11)) => #t)
                  (check (pd-delta-stream-offheap-count ds1) => 0)
                  (check (pd-delta-stream-transport ds1) => 'mtls-raw-slab))
                ;; 2. Bulk 32 KiB chunks auto-upgrade to H8 off-heap AES-256-GCM!
                (let ((ds2 (open-pd-delta-stream! cs dw)))
                  (do ((i 0 (fx+ i 1))) ((fx= i 4))
                    (check (pd-delta-stream-push-chunk! ds2 i (make-u8vector 32768 #x22)) => #t))
                  (check (pd-delta-stream-offheap-count ds2) => 4)
                  (check (pd-delta-stream-transport ds2) => 'offheap-aead-zero-gc))
                (check (offheap-session-flush! sess timeout-ms: 10000) => #t)
                (let ((srv (offheap-acceptor-server acc cdid)))
                  (check (offheap-server-wait-recv! srv 4 timeout-ms: 10000) => #t)
                  (check (%al (offheap-server-stats srv) 'auth-failures -1) => 0))
                ;; 3. Register same-host SHM ring -> Tier 0 SHM wins strictly over H8!
                (cluster-register-peer-shm-ring! cs wdid mr)
                (let ((ds3 (open-pd-delta-stream! cs dw)))
                  (check (pd-delta-stream-push-chunk! ds3 0 (make-u8vector 32768 #x33)) => #t)
                  (check (pd-delta-stream-shm-count ds3) => 1)
                  (check (pd-delta-stream-offheap-count ds3) => 0)
                  (check (pd-delta-stream-transport ds3) => 'shm-zero-copy))))
            (lambda ()
              (when sess (with-catch void (lambda () (close-offheap-peer-session! sess))))
              (when acc (with-catch void (lambda () (stop-offheap-session-acceptor! acc))))
              (with-catch void (lambda () (ensemble-host-close! chost)))
              (with-catch void (lambda () (ensemble-host-close! whost)))
              (with-catch void (lambda () (close-shm-slab-ring! mr unlink?: #t)))
              (with-catch void (lambda () (close-shm-slab-ring! sr unlink?: #t)))
              (with-catch void (lambda () (close-shm-slab-ring! dr unlink?: #t))))))))

    (test-case "H5b-par multi-core batch fill/consume bit-exact parity vs serial + tamper + rollback"
      (let* ((p (%tmp-ring "kont-h5par"))
             (cnt 64) (ssz 262144) ;; 16 MiB (> 1 MiB threshold -> parallel fan-out active!)
             (r (open-shm-slab-ring! p region-id: 81 n-slots: cnt slot-bytes: ssz create?: #t)))
        (dynamic-wind void
          (lambda ()
            (let ((u1 (shm-ring-fill-seal-batch-par! r cnt #x15 ssz stream-id: 7 audit-0ulp?: #t workers: 1)))
              (check (u64vector? u1) => #t)
              (check (shm-ring-consume-batch-par! r (vector 81 7 cnt u1) audit-0ulp?: #t auto-recycle?: #t workers: 1) => cnt)
              (for-each
                (lambda (nw)
                  (let ((up (shm-ring-fill-seal-batch-par! r cnt #x15 ssz stream-id: 7 audit-0ulp?: #t workers: nw)))
                    (check (u64vector? up) => #t)
                    ;; Every single slot's 64-bit hardware CRC32C-64 digest MUST equal serial!
                    (do ((i 0 (fx+ i 1))) ((fx= i cnt))
                      (check (u64vector-ref up (fx+ (fx* i 4) 2))
                             => (u64vector-ref u1 (fx+ (fx* i 4) 2))))
                    (check (shm-ring-consume-batch-par! r (vector 81 7 cnt up) audit-0ulp?: #t auto-recycle?: #t workers: nw) => cnt)))
                '(4 8))
              ;; Single-bit tamper in slot #19 rejected fail-closed under 8 workers, 0 leaked pins!
              (let* ((ut (shm-ring-fill-seal-batch-par! r cnt #x25 ssz stream-id: 8 audit-0ulp?: #t workers: 8))
                     (sl19 (:- (bitwise-and (arithmetic-shift (u64vector-ref ut (fx+ (fx* 19 4) 1)) -32) #xffffffff) :fixnum)))
                (%flip-file-byte! p (+ (shm-ring-slot-file-offset r sl19) 1021) #x04)
                (check (shm-ring-consume-batch-par! r (vector 81 8 cnt ut) audit-0ulp?: #t auto-recycle?: #t workers: 8) => (fx- cnt 1))
                (let ((st (shm-ring-stats r)))
                  (check (%al st 'total-pins -1) => 0)
                  (check (%al st 'active-sealed -1) => 0)))))
          (lambda () (close-shm-slab-ring! r unlink?: #t))))
      ;; Partial-acquire rollback under parallel threshold (4 slots x 512 KiB = 2 MiB, ask for 5)
      (let* ((ps (%tmp-ring "kont-h5par-rb"))
             (rs (open-shm-slab-ring! ps region-id: 82 n-slots: 4 slot-bytes: 524288 create?: #t)))
        (dynamic-wind void
          (lambda ()
            (check (shm-ring-fill-seal-batch-par! rs 5 #x44 524288 stream-id: 1 audit-0ulp?: #t workers: 4) => #f)
            (do ((i 0 (fx+ i 1))) ((fx= i 4))
              (let-values (((st pins _ep) (shm-ring-slot-word-parts rs i)))
                (check st => +shm-state-free+)
                (check pins => 0))))
          (lambda () (close-shm-slab-ring! rs unlink?: #t)))))))
