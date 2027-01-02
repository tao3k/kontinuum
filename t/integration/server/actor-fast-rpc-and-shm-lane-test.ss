;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bit-30 Typed Binary Fast-Lane Control RPC (Lever H4), Same-Host Zero-Copy
;;; POSIX `mmap`/SHM Off-Heap Slab Ring (Lever H5, incl. real 2-OS-process
;;; `MAP_SHARED` + mTLS descriptor exchange), and Distributed `ADR-0074` P2P
;;; Cold-Expert Residency Directory (Lever H6 prep).
;;; Grounded in `dev/proofs/lean/ActorFastRpcAndShmArenaSafety.lean` (10/10)
;;; and `dev/proofs/cbmc/shm-slab-ring-c11/harness.c`.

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
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory)

(export actor-fast-rpc-and-shm-lane-test)

(def %pass (string->utf8 "kont-frpc-shm-test-pass"))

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

(def actor-fast-rpc-and-shm-lane-test
  (test-suite "Bit-30 Fast-Lane RPC, POSIX mmap/SHM Slab Ring & ADR-0074 Expert Directory"

    (test-case "3-way disjoint frame header & all 9 Bit-30 opcode roundtrips (full u64 FNV-64)"
      (let ((big-fnv #xFEDCBA9876543219) ;; > 2^60 (tests unsigned 64-bit bignum path)
            (big-ep  #x0000123456789ABC)) ;; 48-bit monotonic epoch (unboxed fixnum)
        ;; Header disjointness: bit 30 vs bit 31 vs envelope (`00`).
        (check (fxand +wire-fast-rpc-flag+ +wire-raw-flag+) => 0)
        (check (fxand +wire-fast-rpc-flag+ +wire-len-mask+) => 0)
        (check (fxand +wire-raw-flag+ +wire-len-mask+) => 0)
        (check (< max-wire-frame-bytes +wire-len-mask+) => #t)

        ;; Decode helper verifying outer Bit-30 tag bit and exact body length.
        (let ((rt (lambda (item)
                    (let* ((u8 (cdr item))
                           (hdr (decode-u32-be u8 0))
                           (blen (fxand hdr +wire-len-mask+)))
                      (check (not (fx= (fxand hdr +wire-fast-rpc-flag+) 0)) => #t)
                      (check (fx= (fxand hdr +wire-raw-flag+) 0) => #t)
                      (check (fx+ 4 blen) => (u8vector-length u8))
                      (decode-fast-rpc-body "did:peer" u8 blen 4)))))
          ;; 1. HEALTH
          (let-values (((a m) (rt (encode-fast-rpc-health "eng" 11 +frpc-flag-req+))))
            (check a => "eng")
            (check (fast-rpc-message? m) => #t)
            (check (fast-rpc-opcode m) => +frpc-op-health+)
            (check (fast-rpc-seqno m) => 11)
            (check (fast-rpc-payload m) => #f))
          ;; 2. CANCEL_RACE_EPOCH
          (let-values (((a m) (rt (encode-fast-rpc-cancel-race "coord" big-ep "race-99" 12))))
            (check a => "coord")
            (check (fast-rpc-opcode m) => +frpc-op-cancel-race-epoch+)
            (check (fast-rpc-payload m) => (vector big-ep "race-99")))
          ;; 3. FACT_RETRACT
          (let-values (((a m) (rt (encode-fast-rpc-fact-retract "reg" #t '("f-a" "f-b" "") 13))))
            (check a => "reg")
            (check (fast-rpc-opcode m) => +frpc-op-fact-retract+)
            (check (fast-rpc-payload m) => (vector #t '("f-a" "f-b" ""))))
          ;; 4. WATCH_PROBE
          (let-values (((a m) (rt (encode-fast-rpc-watch-probe "reg" "fact:k1" 14))))
            (check a => "reg")
            (check (fast-rpc-payload m) => "fact:k1"))
          ;; 5. STEP_PING
          (let-values (((a m) (rt (encode-fast-rpc-step-ping "sched" 1 big-ep big-fnv 15))))
            (check a => "sched")
            (check (fast-rpc-payload m) => (vector 1 big-ep big-fnv)))
          ;; 6. SHM_SLAB_DESC — exact 40-byte payload!
          (let* ((it (encode-fast-rpc-shm-desc "kv" big-ep 7 42 0 16777216 big-fnv 3 19 16))
                 (u8 (cdr it)))
            (check (fx- (u8vector-length u8) (+ 4 +frpc-hdr-bytes+ 2)) => 40)
            (let-values (((a m) (rt it)))
              (check a => "kv")
              (let ((d (fast-rpc-payload m)))
                (check (shm-desc-epoch d) => big-ep)
                (check (shm-desc-region-id d) => 7)
                (check (shm-desc-slot-idx d) => 42)
                (check (shm-desc-byte-off d) => 0)
                (check (shm-desc-byte-len d) => 16777216)
                (check (shm-desc-digest64 d) => big-fnv)
                (check (shm-desc-stream-id d) => 3)
                (check (shm-desc-block-idx d) => 19))))
          ;; 7. EXPERT_HINT
          (let-values (((a m) (rt (encode-fast-rpc-expert-hint "dir" "Qwen4-35B-A3B" 12 103
                                                               +adr74-exported-warm+ big-ep "node-b" 17))))
            (check a => "dir")
            (check (fast-rpc-payload m) => (vector "Qwen4-35B-A3B" 12 103 +adr74-exported-warm+ big-ep "node-b")))
          ;; 8. REPLY_OK & 9. REPLY_ERR
          (let-values (((_ m) (rt (encode-fast-rpc-reply-ok 18 big-fnv))))
            (check (fast-rpc-flags m) => +frpc-flag-reply+)
            (check (fast-rpc-payload m) => big-fnv))
          (let-values (((_ m) (rt (encode-fast-rpc-reply-err 19 404 "stale-epoch"))))
            (check (fast-rpc-flags m) => +frpc-flag-reply+)
            (check (fast-rpc-payload m) => (vector 404 "stale-epoch"))))))

    (test-case "Live mTLS Bit-30 burst, sync request/reply & disconnect waiter wakeup"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass))
             (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks)))
        (let-values (((_ck _cc _cd c-host) (%make-node-host rcap rdid expire))
                     ((_wk _wc w-did w-host) (%make-node-host rcap rdid expire)))
          (let* ((w-ah (ensemble-host-actor-host w-host))
                 (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
                 (rdy (make-completion 'frpc-rdy))
                 (burst-n 256)
                 (burst-done (make-completion 'frpc-burst))
                 (stall-seen (make-completion 'frpc-stall)))
            (dynamic-wind void
              (lambda ()
                (spawn/name 'frpc-echo-srv
                  (lambda ()
                    (parameterize ((current-actor-host w-ah))
                      (ActorHost-register! w-ah "frpc-srv")
                      (completion-try-post! rdy #t)
                      (let lp ((seen 0))
                        (let ((m (thread-receive)))
                          (when (fast-rpc-message? m)
                            (let ((op (fast-rpc-opcode m))
                                  (sq (fast-rpc-seqno m)))
                              (cond
                               ((fx= op +frpc-op-step-ping+)
                                (let ((s1 (fx+ seen 1)))
                                  (when (fx= s1 burst-n) (completion-try-post! burst-done #t))
                                  (lp s1)))
                               ((fx= op +frpc-op-health+)
                                (ensemble-host-reply-fast-rpc!
                                  w-host m (encode-fast-rpc-reply-ok sq 424242))
                                (lp seen))
                               ((fx= op +frpc-op-watch-probe+)
                                ;; Intentionally hold reply until peer disconnect triggers wakeup!
                                (completion-try-post! stall-seen #t)
                                (lp seen))
                               (else (lp seen))))))))))
                (completion-wait! rdy)
                (ensemble-host-connect! c-host w-did (list w-addr))
                ;; 1. Oneway coalesced burst (256 frames)
                (let lp ((i 0))
                  (when (fx< i burst-n)
                    (ensemble-host-send-fast-rpc!
                      c-host w-did (encode-fast-rpc-step-ping "frpc-srv" i (fx* i 2) (fx* i 3)))
                    (lp (fx+ i 1))))
                (completion-wait! burst-done)
                ;; 2. Sync Bit-30 request/reply
                (let ((rep (ensemble-host-call-fast-rpc!
                             c-host w-did
                             (lambda (seq) (encode-fast-rpc-health "frpc-srv" seq +frpc-flag-req+)))))
                  (check (fast-rpc-message? rep) => #t)
                  (check (fast-rpc-opcode rep) => +frpc-op-reply-ok+)
                  (check (fast-rpc-payload rep) => 424242))
                ;; 3. Local loopback shortcut
                (let ((lrep (ensemble-host-call-fast-rpc!
                              w-host w-did
                              (lambda (seq) (encode-fast-rpc-health "frpc-srv" seq +frpc-flag-req+)))))
                  (check (fast-rpc-payload lrep) => 424242))
                ;; 4. Disconnect wakes blocked sync fast-RPC waiter immediately!
                (let ((waiter-th
                       (spawn/name 'frpc-blocked-caller
                         (lambda ()
                           (ensemble-host-call-fast-rpc!
                             c-host w-did
                             (lambda (seq) (encode-fast-rpc-watch-probe "frpc-srv" "hold" seq)))))))
                  (completion-wait! stall-seen)
                  (ensemble-host-disconnect-peer! c-host w-did)
                  (let ((drep (thread-join! waiter-th)))
                    (check (peer-disconnected-reply? drep) => #t)
                    (check (peer-disconnected-did drep) => w-did)))
                (let ((cst (ensemble-host-stats c-host))
                      (wst (ensemble-host-stats w-host)))
                  (check (>= (%al cst 'tx-fast-rpc 0) (+ burst-n 2)) => #t)
                  (check (>= (%al wst 'rx-fast-rpc 0) (+ burst-n 2)) => #t)))
              (lambda ()
                (with-catch void (lambda () (ensemble-host-close! c-host)))
                (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

    (test-case "POSIX mmap/SHM slab ring: No-UAF pin, No-ABA epoch bump, Audit0ULP tamper rejection"
      (let* ((shm-path (string-append "/tmp/kont-shm-unit-" (number->string (getpid)) "-"
                                      (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))
                                      ".ring"))
             (ring (open-shm-slab-ring! shm-path region-id: 9 n-slots: 4 slot-bytes: 4096 create?: #t)))
        (dynamic-wind void
          (lambda ()
            (let* ((src (make-u8vector 4096 #x3c))
                   (_ (u8vector-set! src 17 #xa5))
                   (d0 (shm-ring-publish-bytes! ring src stream-id: 5 block-idx: 2 audit-0ulp?: #t))
                   (sl (shm-desc-slot-idx d0))
                   (ep0 (shm-desc-epoch d0)))
              (check (vector? d0) => #t)
              (check ep0 => 1)
              ;; 4096-byte page alignment for zero-copy Metal `MTLBuffer(bytesNoCopy:)` compatibility
              (check (modulo (shm-ring-slot-file-offset ring sl) 4096) => 0)
              (check (modulo (shm-ring-slot-ptr-addr ring sl) 4096) => 0)
              ;; Pin blocks recycle (No-UAF)
              (check (shm-ring-try-pin! ring sl ep0) => #t)
              (check (shm-ring-try-recycle! ring sl) => #f)
              ;; Verify content & copy while pinned
              (check (shm-ring-verify-digest64? ring sl ep0 (shm-desc-digest64 d0) #t) => #t)
              (let ((dst (make-u8vector 4096 0)))
                (check (shm-ring-read-copy! ring sl ep0 dst) => 4096)
                (check (u8vector-ref dst 17) => #xa5))
              ;; Unpin -> recycle succeeds and strictly bumps epoch 1 -> 2
              (check (shm-ring-unpin! ring sl +shm-unpin-only+) => #t)
              (check (shm-ring-try-recycle! ring sl) => #t)
              (let-values (((st pins ep1) (shm-ring-slot-word-parts ring sl)))
                (check st => +shm-state-free+)
                (check pins => 0)
                (check ep1 => 2))
              ;; Stale descriptor (epoch 1) rejected after re-seal! (No-ABA)
              (check (shm-ring-try-pin! ring sl ep0) => #f)
              ;; Audit0ULP rejects single-bit tamper in backing `MAP_SHARED` file!
              (let* ((d1 (shm-ring-publish-pattern! ring #x71 4096 stream-id: 6 block-idx: 0 audit-0ulp?: #t))
                     (sl1 (shm-desc-slot-idx d1))
                     (foff (shm-ring-slot-file-offset ring sl1)))
                (%flip-file-byte! shm-path (+ foff 123) #x01)
                (let-values (((ok? why)
                              (shm-ring-with-pinned-desc ring d1 (lambda _ 'bad)
                                                         audit-0ulp?: #t auto-recycle?: #t)))
                  (check ok? => #f)
                  (check why => 'digest-mismatch)))
              (let ((st (shm-ring-stats ring)))
                (check (%al st 'total-pins -1) => 0)
                (check (%al st 'active-sealed -1) => 0))))
          (lambda () (close-shm-slab-ring! ring unlink?: #t)))))

    (test-case "Real 2-OS-process mmap(MAP_SHARED) + mTLS 40-byte Bit-30 SHM_SLAB_DESC (4 MiB Audit0ULP)"
      (let* ((tag (string-append (number->string (getpid)) "-"
                                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))))
             (tdir (string-append "/tmp/kont-shm-xproc-" tag))
             (shm-path (string-append tdir "/kv.ring"))
             (cks-dir (string-append tdir "/child-ks"))
             (cucan-db (string-append tdir "/child-ucan.db"))
             (cscript (string-append tdir "/child.ss"))
             (n-slabs 32)
             (slab-sz 65536)
             (expire (+ (current-time-seconds) 3600)))
        (create-directory [path: tdir permissions: #o700])
        (dynamic-wind void
          (lambda ()
            (let* ((rks (make-memory-keystore %pass))
                   (rdid (Keystore-generate-key! rks))
                   (rcap (open-capability-context ":memory:" rks))
                   ;; Provision persistent identity + UCAN delegation for separate child OS process
                   (cks (create-persistent-keystore cks-dir %pass))
               (cdid (Keystore-generate-key! cks))
               (ccap (open-capability-context cucan-db cks))
               (_ (begin
                    (CapabilityContext-add-root! ccap rdid)
                    (CapabilityContext-add-output-anchor!
                      ccap (CapabilityContext-grant! rcap DELEGATE rdid cdid "/" expire))
                    (CapabilityContext-close ccap)
                    (Closer-close cks)))
               (ring (open-shm-slab-ring! shm-path region-id: 42 n-slots: 64 slot-bytes: slab-sz create?: #t)))
          (let-values (((_pk _pc pdid phost) (%make-node-host rcap rdid expire)))
            (let* ((pah (ensemble-host-actor-host phost))
                   (paddr (ensemble-host-listen! phost (InetAddress localhost4 0)))
                   (paddr-str (address->string paddr))
                   (rdy (make-completion 'xp-rdy))
                   (child-up (make-completion 'xp-up))
                   (back-ok (make-atomic-fxbox 0))
                   (back-done (make-completion 'xp-back)))
              (dynamic-wind void
                (lambda ()
                  (spawn/name 'xp-parent-actor
                    (lambda ()
                      (parameterize ((current-actor-host pah))
                        (ActorHost-register! pah "p-kv")
                        (completion-try-post! rdy #t)
                        (let lp ((got 0))
                          (let ((m (thread-receive)))
                            (when (fast-rpc-message? m)
                              (let ((op (fast-rpc-opcode m)))
                                (cond
                                 ((fx= op +frpc-op-health+)
                                  (if (fx= (fast-rpc-flags m) +frpc-flag-req+)
                                    (begin
                                      (completion-wait! back-done)
                                      (ensemble-host-reply-fast-rpc!
                                        phost m (encode-fast-rpc-reply-ok (fast-rpc-seqno m)
                                                                          (atomic-fxbox-ref back-ok (memory-order acquire)))))
                                    (begin
                                      (completion-try-post! child-up 'up)
                                      (lp got))))
                                 ((fx= op +frpc-op-shm-slab-desc+)
                                  (let-values (((ok? _v)
                                                (shm-ring-with-pinned-desc
                                                  ring (fast-rpc-payload m)
                                                  (lambda (_r _sl _ep blen) blen)
                                                  audit-0ulp?: #t auto-recycle?: #t)))
                                    (when ok? (atomic-fxbox-fetch-add! back-ok 1 (memory-order relaxed))))
                                  (let ((g1 (fx+ got 1)))
                                    (when (fx= g1 n-slabs) (completion-try-post! back-done 'done))
                                    (lp g1)))
                                 (else (lp got))))))))))
                  (completion-wait! rdy)
                  ;; Write child OS process script (`run-child!`, never `main`, with `debug=q`)
                  (call-with-output-file cscript
                    (lambda (out)
                      (for-each (lambda (form) (write form out) (newline out))
                        `((import :std/actor :std/io :std/net/address :std/string/utf8
                                  :std/sync/completion :std/sync/threads
                                  :std/ensemble/keystore/interface :std/ensemble/keystore/persistent
                                  :std/ensemble/ucan/interface :std/ensemble/ucan/context
                                  :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
                                  :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
                                  :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane)
                          (def (run-child!)
                            (let* ((pass (string->utf8 "kont-frpc-shm-test-pass"))
                                   (ks (open-persistent-keystore ,cks-dir pass))
                                   (cdid (car (Keystore-list-keys ks)))
                                   (cap (open-capability-context ,cucan-db ks))
                                   (eh (open-ensemble-actor-host cdid cap))
                                   (ah (ensemble-host-actor-host eh))
                                   (ring (open-shm-slab-ring! ,shm-path create?: #f))
                                   (rdy (make-completion 'cr))
                                   (done (make-completion 'cd))
                                   (ok-n 0))
                              (spawn/name 'xp-child-kv
                                (lambda ()
                                  (parameterize ((current-actor-host ah))
                                    (ActorHost-register! ah "c-kv")
                                    (completion-try-post! rdy #t)
                                    (let lp ((k 0))
                                      (let ((m (thread-receive)))
                                        (when (and (fast-rpc-message? m)
                                                   (fx= (fast-rpc-opcode m) +frpc-op-shm-slab-desc+))
                                          (let-values (((ok? _v)
                                                        (shm-ring-with-pinned-desc
                                                          ring (fast-rpc-payload m)
                                                          (lambda (_r _sl _ep blen) blen)
                                                          audit-0ulp?: #t auto-recycle?: #t)))
                                            (when ok? (set! ok-n (fx+ ok-n 1))))
                                          (let ((k1 (fx+ k 1)))
                                            (if (fx= k1 ,n-slabs)
                                              (completion-try-post! done #t)
                                              (lp k1)))))))))
                              (completion-wait! rdy)
                              (ensemble-host-connect! eh ,pdid (list (string->address ,paddr-str)))
                              (ensemble-host-send-fast-rpc! eh ,pdid (encode-fast-rpc-health "p-kv" 1 +frpc-flag-oneway+))
                              (completion-wait! done)
                              (unless (fx= ok-n ,n-slabs) (error "child audit mismatch" ok-n))
                              ;; Reverse direction: child publishes 32 x 64 KiB back to parent!
                              (let lp ((i 0))
                                (when (fx< i ,n-slabs)
                                  (let ((d (shm-ring-publish-pattern-and-notify!
                                             ring eh ,pdid "p-kv" (fxand (+ #x80 i) #xff) ,slab-sz
                                             stream-id: 2 block-idx: i audit-0ulp?: #t)))
                                    (unless d (error "child ring full" i)))
                                  (lp (fx+ i 1))))
                              ;; Sync Bit-30 ack before closing mTLS socket (zero TCP RST race!)
                              (let ((ack (ensemble-host-call-fast-rpc!
                                           eh ,pdid
                                           (lambda (seq) (encode-fast-rpc-health "p-kv" seq +frpc-flag-req+)))))
                                (unless (and (fast-rpc-message? ack) (equal? (fast-rpc-payload ack) ,n-slabs))
                                  (error "child ack mismatch" ack)))
                              (ensemble-host-close! eh)
                              (close-shm-slab-ring! ring unlink?: #f)
                              (CapabilityContext-close cap)
                              (Closer-close ks)
                              (displayln "XPROC_SHM_CHILD_OK " ok-n)))
                          (run-child!)))))
                  (let* ((proc (open-process [path: (%resolve-gxi)
                                              arguments: (list "-:p2,max-heap=2G,debug=q" cscript)
                                              stdin-redirection: #t
                                              stdout-redirection: #t
                                              stderr-redirection: #t]))
                         (_ (close-output-port proc))
                         (watch-th
                          (spawn/name 'xp-child-watch
                            (lambda ()
                              (let* ((out-str (read-line proc #f))
                                     (status (process-status proc)))
                                (close-port proc)
                                (unless (fx= status 0)
                                  (completion-try-post! child-up (cons 'child-err (or out-str "")))
                                  (completion-try-post! back-done (cons 'child-err (or out-str ""))))
                                (cons status (or out-str "")))))))
                    (let ((up (completion-wait! child-up)))
                      (check up => 'up))
                    ;; Forward direction: parent publishes 32 x 64 KiB = 2 MiB off-heap + 40B Bit-30 mTLS desc
                    (let lp ((i 0))
                      (when (fx< i n-slabs)
                        (let ((d (shm-ring-publish-pattern-and-notify!
                                   ring phost cdid "c-kv" (fxand (+ #x20 i) #xff) slab-sz
                                   stream-id: 1 block-idx: i audit-0ulp?: #t)))
                          (check (vector? d) => #t))
                        (lp (fx+ i 1))))
                    (let ((bd (completion-wait! back-done)))
                      (check bd => 'done))
                    (let* ((res (thread-join! watch-th))
                           (status (car res))
                           (out-str (cdr res)))
                      (check status => 0)
                      (check (and (string? out-str) (not (not (string-contains out-str "XPROC_SHM_CHILD_OK")))) => #t)
                      (check (atomic-fxbox-ref back-ok (memory-order acquire)) => n-slabs)
                      ;; Total 64 x 64 KiB = 4 MiB published & 100% recycled across 2 OS processes!
                      (let ((st (shm-ring-stats ring)))
                        (check (%al st 'published 0) => (fx* 2 n-slabs))
                        (check (%al st 'recycled 0) => (fx* 2 n-slabs))
                        (check (%al st 'active-sealed -1) => 0)
                        (check (%al st 'total-pins -1) => 0)))))
                (lambda ()
                  (with-catch void (lambda () (ensemble-host-close! phost)))
                  (with-catch void (lambda () (close-shm-slab-ring! ring unlink?: #t)))))))))
          (lambda () (%rm-rf! tdir)))))

    (test-case "Distributed ADR-0074 expert-mesh-directory gossip & anti-negative-ROI pull gate"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass))
             (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (dir (new-expert-mesh-directory "node-local")))
        (let-values (((_ck _cc _cd c-host) (%make-node-host rcap rdid expire))
                     ((_wk _wc w-did w-host) (%make-node-host rcap rdid expire)))
          (let* ((w-ah (ensemble-host-actor-host w-host))
                 (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
                 (rdy (make-completion 'dir-rdy))
                 (done (make-completion 'dir-done)))
            (dynamic-wind void
              (lambda ()
                (spawn/name 'expert-dir-srv
                  (lambda ()
                    (parameterize ((current-actor-host w-ah))
                      (ActorHost-register! w-ah "exp-dir")
                      (completion-try-post! rdy #t)
                      (let lp ((k 0))
                        (let ((m (thread-receive)))
                          (when (and (fast-rpc-message? m)
                                     (fx= (fast-rpc-opcode m) +frpc-op-expert-hint+))
                            (expert-mesh-apply-hint! dir (fast-rpc-payload m))
                            (let ((k1 (fx+ k 1)))
                              (if (fx= k1 4)
                                (completion-try-post! done #t)
                                (lp k1)))))))))
                (completion-wait! rdy)
                (ensemble-host-connect! c-host w-did (list w-addr))
                (expert-mesh-publish-hint! c-host w-did "exp-dir" "Qwen4-35B-A3B" 4 17 +adr74-hot-resident+ 10 "node-a")
                (expert-mesh-publish-hint! c-host w-did "exp-dir" "Qwen4-35B-A3B" 4 17 +adr74-exported-warm+ 11 "node-b")
                ;; Stale epoch hint (epoch 5 < 10) MUST be ignored!
                (expert-mesh-publish-hint! c-host w-did "exp-dir" "Qwen4-35B-A3B" 4 17 +adr74-cold-mmap+ 5 "node-a")
                ;; Draining peer MUST NOT appear in pull-eligible warm list
                (expert-mesh-publish-hint! c-host w-did "exp-dir" "Qwen4-35B-A3B" 4 17 +adr74-draining+ 12 "node-c")
                (completion-wait! done)
                (let ((warm (expert-mesh-find-warm-peers dir "Qwen4-35B-A3B" 4 17)))
                  (check (length warm) => 2)
                  ;; `EXPORTED_WARM` (`node-b`) prioritized ahead of `HOT_RESIDENT` (`node-a`)
                  (check (vector-ref (car warm) 0) => "node-b")
                  (check (vector-ref (cadr warm) 0) => "node-a"))
                (let ((st (expert-mesh-stats dir)))
                  (check (%al st 'hints-applied 0) => 3)
                  (check (%al st 'hints-stale-ignored 0) => 1)
                  (check (%al st 'warm-replicas 0) => 2))
                ;; Anti-negative-ROI gate (Lean 4 Thm 10 exact constants):
                ;; 4 MB cold expert: 1GbE (125 MB/s, 50 us RTT) vs NVMe (4000 MB/s, 1000 us) -> #f!
                (check (should-pull-peer-expert-bytes? 4000000 125 50 4000 1000) => #f)
                ;; 4 MB cold expert: TB5 (8000 MB/s, 50 us RTT) vs NVMe (4000 MB/s, 2000 us) -> #t!
                (check (should-pull-peer-expert-bytes? 4000000 8000 50 4000 2000) => #t)
                (check (should-pull-peer-expert? 32000000 50000 1000000 1000000) => #f)
                (check (should-pull-peer-expert? 500000 50000 1000000 2000000) => #t))
              (lambda ()
                (with-catch void (lambda () (ensemble-host-close! c-host)))
                (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

    (test-case "H5b 4-lane hardware CRC32C-64 bit-exact scalar parity & 4-domain QSBR guard"
      (let ((buf (make-u8vector 280)))
        (let lp ((i 0))
          (when (fx< i 280)
            (u8vector-set! buf i (fxand (fx+ (fx* i 131) 17) #xff))
            (lp (fx+ i 1))))
        ;; Verify HW (__crc32cd / _mm_crc32_u64) == portable scalar Castagnoli ref across 0..280 bytes
        (let lp ((len 0))
          (when (fx<= len 280)
            (check (shm-ring-digest64-u8 buf len) => (shm-ring-digest64-scalar-u8 buf len))
            (lp (fx+ len 1))))
        ;; Single-bit flip sensitivity across all 4 interleaved lanes & tail
        (let ((base (shm-ring-digest64-u8 buf 277)))
          (for-each
            (lambda (pos)
              (let ((orig (u8vector-ref buf pos)))
                (u8vector-set! buf pos (fxxor orig 1))
                (check (not (equal? (shm-ring-digest64-u8 buf 277) base)) => #t)
                (u8vector-set! buf pos orig)))
            '(0 7 8 15 16 23 24 31 64 191 255 276)))
        ;; Cross-lane 8-byte word transposition sensitivity (distinct per-lane seeds)
        (let ((a (make-u8vector 32 0)) (b (make-u8vector 32 0)))
          (u8vector-set! a 0 #xaa) (u8vector-set! b 8 #xaa)
          (check (not (equal? (shm-ring-digest64-u8 a) (shm-ring-digest64-u8 b))) => #t)))
      ;; Unified 4-domain QSBR guard (CPU, GPU fence, parked BranchActor, SHM pin)
      (let* ((p (string-append "/tmp/kont-shm-qsbr-" (number->string (getpid)) ".ring"))
             (r (open-shm-slab-ring! p region-id: 5 n-slots: 2 slot-bytes: 4096 create?: #t)))
        (dynamic-wind void
          (lambda ()
            (let* ((d (shm-ring-publish-pattern! r #x11 4096 stream-id: 1 block-idx: 0 audit-0ulp?: #t))
                   (sl (shm-desc-slot-idx d)) (ep (shm-desc-epoch d)))
              (check (shm-ring-four-domain-reclaimable? r sl 10 11 11 11) => #t)
              (check (shm-ring-four-domain-reclaimable? r sl 10 10 11 11) => #f) ;; cpuSafe == retire
              (check (shm-ring-four-domain-reclaimable? r sl 10 11 10 11) => #f) ;; gpuFence == retire
              (check (shm-ring-four-domain-reclaimable? r sl 10 11 11 10) => #f) ;; minParked == retire
              (check (shm-ring-try-pin! r sl ep) => #t)
              (check (shm-ring-four-domain-reclaimable? r sl 10 99 99 99) => #f) ;; active SHM pin blocks!
              (check (shm-ring-unpin! r sl +shm-unpin-recycle+) => #t)
              (check (shm-ring-four-domain-reclaimable? r sl 10 11 11 11) => #t)))
          (lambda () (close-shm-slab-ring! r unlink?: #t)))))))
