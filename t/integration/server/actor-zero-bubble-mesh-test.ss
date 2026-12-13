;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Lock Coalescing Binary Actor Wire, Wait-Free COW Topic Snapshots,
;;; Lock-Free SSE Egress, Zero-Mutex Scheduler Fast-Path & Async COW Tier-3
;;; NVMe Persist Overlap Verification (`actor-zero-bubble-mesh-test.ss`).
;;; Grounded in `dev/proofs/lean/ActorWireCoalescingAndOverlapSafety.lean`.
;;; Strictly zero `thread-sleep!`, pure Feature Name symbols.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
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
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/decode/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/cluster-router
        :tao3k/kontinuum/server/actor-protocol/pd-handoff)

(export actor-zero-bubble-mesh-test)

(def %pass (string->utf8 "kont-zero-bubble-mesh-pass"))
(def %proto-echo "/tao3k/kontinuum/zero-bubble-echo/v1")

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

(def (%decode-coalesced (buf : :u8vector))
  (let ((tot (u8vector-length buf)))
    (let lp ((off 0) (acc '()))
      (if (fx>= off tot)
        (reverse acc)
        (let* ((len (fxior (fxarithmetic-shift-left (u8vector-ref buf off) 24)
                           (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 16)
                           (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 8)
                           (u8vector-ref buf (fx+ off 3))))
               (p (make-u8vector len)))
          (subu8vector-move! buf (fx+ off 4) (fx+ off 4 len) p 0)
          (lp (fx+ off 4 len) (cons p acc)))))))

(def (%rm-rf-tmp dir)
  (when (file-exists? dir)
    (with-catch void
      (lambda ()
        (let walk ((p dir))
          (if (eq? (file-type p) 'directory)
            (begin
              (for-each (lambda (e) (walk (path-expand e p))) (directory-files p))
              (delete-directory p))
            (delete-file p)))))))

(def (%mk-synth-server-env (arena-blocks : :fixnum := 64))
  (let* ((uid (string-append (number->string (getpid)) "-"
                             (number->string (inexact->exact (floor (* (now-s) 1000000))))))
         (tok-path (string-append "/tmp/kont-zb-tok-" uid ".json"))
         (disk-dir (string-append "/tmp/kont-zb-disk-" uid))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display "{\"added_tokens\":[{\"id\":63,\"content\":\"<|im_end|>\",\"special\":true}],\"model\":{\"type\":\"BPE\",\"vocab\":{" op)
                (display "\"a\":0,\"b\":1,\"c\":2,\"d\":3,\"e\":4,\"f\":5,\"g\":6" op)
                (let lp ((i 7))
                  (when (fx< i 63)
                    (display (string-append ",\"t" (number->string i) "\":" (number->string i)) op)
                    (lp (fx+ i 1))))
                (display ",\"<|im_end|>\":63},\"merges\":[]}}" op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (vsz (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create 2 64 4 2 vsz 64 4 9401))
         (kv-b (c-kont-model-kv-block-bytes m))
         (arena (emmu-arena-create arena-blocks kv-b))
         (eng (c-kont-engine-create "cpu" m arena 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (bctx-pf (c-kont-batch-ctx-create m 32 64))
         (radix (radix-create arena arena-blocks))
         (digit-tbl (build-digit-token-table tok vsz))
         (st (make-server-state
               "synth-zb-cpu" m tok digit-tbl arena eng bctx bctx-pf radix
               4 64 arena-blocks kv-b 4 32
               (make-hash-table) (make-hash-table)
               (make-live-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'zb-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "cpu-scalar" #t 1
               '() '() (make-atomic-fxbox 0) #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st m tok arena eng bctx bctx-pf radix disk-dir)))

(def actor-zero-bubble-mesh-test
  (test-suite "actor-zero-bubble-mesh"
    (test-case "zero-clone wire codec identity & coalescing FIFO bijection"
      (let* ((clean-list (list 'pd-handoff "req-1" (vector 1 2 3 4) '("b0" "b1")))
             (enc-clean  (wire-encode-value clean-list))
             (dec-clean  (wire-decode-value clean-list)))
        ;; Zero allocation fast path preserves exact pointer identity!
        (check (eq? enc-clean clean-list) => #t)
        (check (eq? dec-clean clean-list) => #t))
      (let* ((dirty `((status . ok) (nested . ((a . 1) (b . #(10 (c . 20))))) (imp 1 2 . 3)))
             (enc   (wire-encode-value dirty))
             (dec   (wire-decode-value enc)))
        (check (equal? dec dirty) => #t))
      (let* ((ps (list (u8vector 1 2 3) (u8vector 9) (u8vector 4 5 6 7 8) (u8vector 42 43)))
             (pack (lambda (xs) (let-values (((b _n _m) (coalesce-wire-payloads-into! xs #f))) b)))
             (buf (pack ps))
             (out (%decode-coalesced buf)))
        (check (equal? out ps) => #t)
        ;; Split homomorphism: coalesce(a ++ b) == coalesce(a) ++ coalesce(b)
        (let* ((ba (pack (list (car ps) (cadr ps))))
               (bb (pack (cddr ps)))
               (cat (u8vector-append ba bb)))
          (check (equal? buf cat) => #t))))

    (test-case "live mTLS LFQueue TX burst coalescing & per-peer crash isolation"
      (let* ((expire (+ (current-time-seconds) 3600))
             (root-ks (make-memory-keystore %pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks)))
        (let-values (((_kc _cc c-did c-host) (%make-node-host root-cap root-did expire))
                     ((_ka _ca a-did a-host) (%make-node-host root-cap root-did expire))
                     ((_kb _cb b-did b-host) (%make-node-host root-cap root-did expire)))
          (let ((c-ah (ensemble-host-actor-host c-host))
                (a-ah (ensemble-host-actor-host a-host))
                (b-ah (ensemble-host-actor-host b-host))
                (a-addr (ensemble-host-listen! a-host (InetAddress localhost4 0)))
                (b-addr (ensemble-host-listen! b-host (InetAddress localhost4 0)))
                (a-ready (make-completion 'a-rdy))
                (b-ready (make-completion 'b-rdy))
                (a-held (make-atomic-fxbox 0))
                (a-all-held (make-completion 'a-held)))
            (dynamic-wind
              void
              (lambda ()
                (spawn/name 'zb-echo-a
                  (lambda ()
                    (parameterize ((current-actor-host a-ah))
                      (ActorHost-register! a-ah "echo")
                      (completion-try-post! a-ready #t)
                      (let lp ()
                        (<- protocol: %proto-echo
                            (['ping idx] (--> (list 'pong 'a idx)) (lp))
                            (['hold _i]
                             ;; Intentionally withhold reply to hold waiter across abrupt close.
                             (when (fx= (fx+ (atomic-fxbox-fetch-add! a-held 1 (memory-order acquire-release)) 1) 8)
                               (completion-try-post! a-all-held #t))
                             (lp))
                            ('stop (--> 'bye)))))))
                (spawn/name 'zb-echo-b
                  (lambda ()
                    (parameterize ((current-actor-host b-ah))
                      (ActorHost-register! b-ah "echo")
                      (completion-try-post! b-ready #t)
                      (let lp ()
                        (<- protocol: %proto-echo
                            (['ping idx] (--> (list 'pong 'b idx)) (lp))
                            ('stop (--> 'bye)))))))
                (completion-wait! a-ready)
                (completion-wait! b-ready)
                (ensemble-host-connect! c-host a-did (list a-addr))
                (ensemble-host-connect! c-host b-did (list b-addr))
                ;; 1. Fire 96 concurrent binary calls onto peer-A to exercise lock-free dispatch & coalescing
                (let* ((n 96)
                       (ok-b (make-atomic-fxbox 0))
                       (start-gate (make-completion 'burst-go))
                       (ths (map (lambda (i)
                                   (spawn/name (list 'burst i)
                                     (lambda ()
                                       (completion-wait! start-gate)
                                       (parameterize ((current-actor-host c-ah))
                                         (let ((r (actor-call (Handle a-did "echo") (list 'ping i)
                                                              %proto-echo timeout: 10.0)))
                                           (when (equal? r (list 'pong 'a i))
                                             (atomic-fxbox-fetch-add! ok-b 1 (memory-order relaxed))))))))
                                 (iota n))))
                  (completion-try-post! start-gate #t)
                  (for-each thread-join! ths)
                  (check (atomic-fxbox-ref ok-b (memory-order acquire)) => n))
                (let ((st (ensemble-host-stats c-host))
                      (ast (ensemble-host-stats a-host)))
                  (check (fx>= (%al st 'tx-flushed-frames 0) 96) => #t)
                  (check (fx> (%al st 'wire-fastpath-skips 0) 96) => #t)
                  (check (fx< (%al st 'tx-batches 999) (%al st 'tx-flushed-frames 0)) => #t)
                  ;; Symmetric 64 KiB buffered RX coalescing: fewer TLS Reader-read calls than frames!
                  (check (fx> (%al ast 'rx-reads 0) 0) => #t)
                  (check (fx< (%al ast 'rx-reads 9999) (%al ast 'frames-recv 0)) => #t))
                ;; 1b. Bit-31 Zero-Serde Raw Binary KV-Slab fast lane: local zero-copy + live mTLS remote
                (let* ((local-got (make-completion 'local-raw))
                       (remote-cnt (make-atomic-fxbox 0))
                       (remote-ok (make-atomic-fxbox 0))
                       (remote-done (make-completion 'remote-raw))
                       (slab-rdy (make-completion 'slab-rdy))
                       (local-rdy (make-completion 'local-rdy))
                       (n-slabs 8)
                       (slab-sz 65536)
                       (local-buf (make-u8vector 1024 77)))
                  (spawn/name 'zb-raw-local
                    (lambda ()
                      (parameterize ((current-actor-host c-ah))
                        (ActorHost-register! c-ah "raw-local")
                        (completion-try-post! local-rdy #t)
                        (let ((msg (thread-receive)))
                          (completion-try-post!
                            local-got
                            (and (raw-slab-message? msg)
                                 (equal? (raw-slab-tag msg) "kv-delta")
                                 (fx= (raw-slab-stream-id msg) 7)
                                 (fx= (raw-slab-block-idx msg) 3)
                                 (eq? (raw-slab-bytes msg) local-buf)))))))
                  (spawn/name 'zb-raw-remote
                    (lambda ()
                      (parameterize ((current-actor-host a-ah))
                        (ActorHost-register! a-ah "raw-sink")
                        (completion-try-post! slab-rdy #t)
                        (let lp ()
                          (let ((msg (thread-receive)))
                            (when (raw-slab-message? msg)
                              (let* ((bi (raw-slab-block-idx msg))
                                     (bs (raw-slab-bytes msg))
                                     (ok? (and (equal? (raw-slab-tag msg) "kv-delta")
                                               (fx= (raw-slab-stream-id msg) 99)
                                               (fx= (u8vector-length bs) slab-sz)
                                               (fx= (u8vector-ref bs 0) (fxand (fx* bi 17) 255))
                                               (fx= (u8vector-ref bs (fx- slab-sz 1)) (fxand (fx+ bi 91) 255)))))
                                (when ok? (atomic-fxbox-fetch-add! remote-ok 1 (memory-order relaxed)))
                                (if (fx= (fx+ (atomic-fxbox-fetch-add! remote-cnt 1 (memory-order acquire-release)) 1) n-slabs)
                                  (completion-try-post! remote-done #t)
                                  (lp)))))))))
                  (completion-wait! local-rdy)
                  (completion-wait! slab-rdy)
                  (ensemble-host-send-raw-slab! c-host c-did "raw-local" "kv-delta" 7 3 local-buf)
                  (check (completion-wait! local-got) => #t)
                  ;; Interleave raw 64 KiB KV slabs with live `:std/actor` envelope RPC on SAME mTLS stream!
                  (let lp ((i 0))
                    (when (fx< i n-slabs)
                      (let ((buf (make-u8vector slab-sz (fxand i 255))))
                        (u8vector-set! buf 0 (fxand (fx* i 17) 255))
                        (u8vector-set! buf (fx- slab-sz 1) (fxand (fx+ i 91) 255))
                        (ensemble-host-send-raw-slab! c-host a-did "raw-sink" "kv-delta" 99 i buf
                                                      zero-copy?: (even? i)))
                      (lp (fx+ i 1))))
                  (parameterize ((current-actor-host c-ah))
                    (check (actor-call (Handle a-did "echo") (list 'ping 555) %proto-echo timeout: 10.0)
                           => '(pong a 555)))
                  (completion-wait! remote-done)
                  (check (atomic-fxbox-ref remote-ok (memory-order acquire)) => n-slabs)
                  (let ((cst2 (ensemble-host-stats c-host))
                        (ast2 (ensemble-host-stats a-host)))
                    (check (fx>= (%al cst2 'tx-raw-slabs 0) (fx+ n-slabs 1)) => #t)
                    (check (fx> (fx+ (%al cst2 'tx-scratch-reuses 0) (%al cst2 'tx-direct-writes 0)) 0) => #t)
                    (check (fx>= (%al ast2 'rx-raw-slabs 0) n-slabs) => #t)
                    (check (fx>= (%al ast2 'rx-raw-direct 0) n-slabs) => #t)))
                ;; 2. Hold 8 blocked RPCs on peer-A, abruptly close peer-A, verify peer-B unaffected!
                (let* ((disc-b (make-atomic-fxbox 0))
                       (hold-ths (map (lambda (i)
                                        (spawn/name (list 'hold i)
                                          (lambda ()
                                            (parameterize ((current-actor-host c-ah))
                                              (let ((r (with-catch
                                                         (lambda (_e) (list '__kont_peer_disconnected a-did))
                                                         (lambda ()
                                                           (actor-call (Handle a-did "echo") (list 'hold i)
                                                                       %proto-echo timeout: 10.0)))))
                                                (when (and (peer-disconnected-reply? r)
                                                           (equal? (peer-disconnected-did r) a-did))
                                                  (atomic-fxbox-fetch-add! disc-b 1 (memory-order relaxed))))))))
                                      (iota 8))))
                  (completion-wait! a-all-held)
                  (ensemble-host-close! a-host)
                  (for-each thread-join! hold-ths)
                  (check (atomic-fxbox-ref disc-b (memory-order acquire)) => 8)
                  ;; Healthy peer-B continues serving cleanly with zero spurious failure
                  (parameterize ((current-actor-host c-ah))
                    (check (actor-call (Handle b-did "echo") (list 'ping 777) %proto-echo timeout: 5.0)
                           => '(pong b 777)))))
              (lambda ()
                (with-catch void (lambda () (ensemble-host-close! c-host)))
                (with-catch void (lambda () (ensemble-host-close! a-host)))
                (with-catch void (lambda () (ensemble-host-close! b-host)))))))))

    (test-case "zero-GC slab pool, striped 4-lane mTLS, pipelined P/D Delta-KV & disconnect purge"
      ;; 0. Lock-free `slab-buffer-pool` cap/conservation & atomic one-shot `slab-lease`
      (let ((pool (make-slab-pool 256 2)))
        (let-values (((b1 p1?) (slab-pool-acquire! pool 128))
                     ((b2 p2?) (slab-pool-acquire! pool 256))
                     ((b3 p3?) (slab-pool-acquire! pool 256))
                     ((bo po?) (slab-pool-acquire! pool 512)))
          (check (and p1? p2? p3? (not po?)) => #t)
          (check (u8vector-length bo) => 512)
          (check (slab-pool-release! pool b1) => #t)
          (let ((ls (new-slab-lease pool b2 256)))
            (check (slab-lease-release! ls) => #t)
            ;; One-shot CAS rejects double-release!
            (check (slab-lease-release! ls) => #f))
          ;; Third release exceeds cap=2 and drops cleanly
          (check (slab-pool-release! pool b3) => #f)
          (let ((pst (slab-pool-stats pool)))
            (check (%al pst 'pooled -1) => 2)
            (check (%al pst 'inflight -1) => 0)
            (check (%al pst 'drops -1) => 1))
          (let-values (((bh ph?) (slab-pool-acquire! pool 256 exact?: #t)))
            (check ph? => #t)
            (check (or (eq? bh b1) (eq? bh b2)) => #t)
            (check (%al (slab-pool-stats pool) 'hits 0) => 1)
            (slab-pool-release! pool bh))))
      ;; 1. `coalesce-wire-payloads-into!` scratch reuse with stale tail, pooled-framed direct & raw-parts equiv
      (let* ((pay (make-u8vector 128 #x3c))
             (framed (encode-raw-slab-framed "eng/kv" "delta-kv" 42 3 pay))
             (hdr (encode-raw-slab-header "eng/kv" "delta-kv" 42 3 128))
             (txp (make-slab-pool 512 4))
             (scratch (make-u8vector 4096 #xee)))
        (let-values (((pitem plen) (encode-raw-slab-framed-into! "eng/kv" "delta-kv" 42 3 pay txp)))
          (check plen => (u8vector-length framed))
          (let-values (((dbuf dtot dmode) (coalesce-wire-payloads-into! (list pitem) scratch)))
            (check dmode => 'direct)
            (check dtot => plen)
            (check (equal? (subu8vector dbuf 0 dtot) framed) => #t))
          (recycle-tx-item! pitem)
          (check (%al (slab-pool-stats txp) 'pooled 0) => 1))
        (let-values (((dbuf dtot dmode) (coalesce-wire-payloads-into! (list (cons 'framed framed)) scratch)))
          (check dmode => 'direct)
          (check (eq? dbuf framed) => #t)
          (check dtot => (u8vector-length framed)))
        (let-values (((sbuf stot smode)
                      (coalesce-wire-payloads-into!
                        (list (vector 'raw-parts hdr pay) (cons 'framed framed))
                        scratch)))
          (check smode => 'scratch)
          (check (eq? sbuf scratch) => #t)
          (check stot => (fx* 2 (u8vector-length framed)))
          (check (equal? (subu8vector sbuf 0 (u8vector-length framed)) framed) => #t)
          (check (equal? (subu8vector sbuf (u8vector-length framed) stot) framed) => #t)
          (check (u8vector-ref sbuf stot) => #xee))
        (let-values (((abuf atot amode)
                      (coalesce-wire-payloads-into! (list (vector 'raw-parts hdr pay)) (make-u8vector 16 0))))
          (check amode => 'alloc)
          (check atot => (u8vector-length framed))
          (check (equal? abuf framed) => #t)))
      ;; 2. Live 2-node dual-plane 4-lane striped mTLS + pooled RX + pipelined P/D + disconnect purge
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass))
             (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks)))
        (let-values (((_pk _pc p-did p-host) (%make-node-host rcap rdid expire))
                     ((_dk _dc d-did d-host) (%make-node-host rcap rdid expire))
                     ((st-p mp tp ap ep bp1 bp2 rp dp) (%mk-synth-server-env 16))
                     ((st-d md td ad ed bd1 bd2 rd dd) (%mk-synth-server-env 16)))
          (let* ((p-ah (ensemble-host-actor-host p-host))
                 (d-ah (ensemble-host-actor-host d-host))
                 (d-addr (ensemble-host-listen! d-host (InetAddress localhost4 0)))
                 (purged-done (make-completion 'pd-purge-done))
                 (shm-path (string-append "/tmp/kont-zb-pd-" (number->string (getpid)) "-"
                                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))
                                          ".ring"))
                 (shm-prod (open-shm-slab-ring! shm-path region-id: 11 n-slots: 16 slot-bytes: 65536 create?: #t))
                 (shm-cons (open-shm-slab-ring! shm-path create?: #f))
                 (exp-dir  (new-expert-mesh-directory "node-d"))
                 (eng-p #f)
                 (eng-d #f))
            (dynamic-wind
              void
              (lambda ()
                (ensemble-host-set-disconnect-hook! d-host
                  (lambda (dead-did)
                    (let ((n (pd-slab-stage-purge-peer! dead-did)))
                      (completion-try-post! purged-done n))))
                (set! eng-p (start-engine-actor! st-p actor-host: p-ah actor-name: "eng-p"
                                                 rx-pool: (ensemble-host-rx-pool p-host)
                                                 ensemble-host: p-host))
                (set! eng-d (start-engine-actor! st-d actor-host: d-ah actor-name: "eng-d"
                                                 rx-pool: (ensemble-host-rx-pool d-host)
                                                 shm-ring: shm-cons
                                                 expert-dir: exp-dir
                                                 ensemble-host: d-host))
                (ensemble-host-connect! p-host d-did (list d-addr))
                (let ((data-addrs (ensemble-host-listen-data! d-host (InetAddress localhost4 0) 4)))
                  (check (length data-addrs) => 4)
                  (ensemble-host-connect-data! p-host d-did data-addrs))
                (let* ((w-p (make-cluster-worker "node-p" p-did eng-p "fast" #f
                              (make-atomic-fxbox 1) (make-atomic-fxbox 1) (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                       (w-d (make-cluster-worker "node-d" d-did (Handle d-did "eng-d") "fast" #f
                              (make-atomic-fxbox 1) (make-atomic-fxbox 1) (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                       (cs (make-cluster-state p-host p-ah #f (make-mutex 'pd-raw-cs)
                             (list w-p w-d) (make-hash-table) (make-atomic-fxbox 1)
                             (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                             (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                             (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                             (make-atomic-fxbox 0)))
                       (s1 (make-u8vector 65536 #x11))
                       (s2 (make-u8vector 65536 #x22))
                       (s3 (make-u8vector 65536 #x33))
                       (base-purged (%al (pd-slab-stage-stats) 'purged-total 0)))
                  (cluster-set-worker-role! cs "node-p" 'prefill)
                  (cluster-set-worker-role! cs "node-d" 'decode)
                  (cluster-set-worker-warm-blocks! cs "node-d" '("blk-0"))
                  (let* ((res (thread-join!
                                (spawn/name 'zb-pd-raw-client
                                  (lambda ()
                                    (dispatch-pd-handoff! cs "pd-raw-1"
                                      '("blk-0" "blk-1" "blk-2" "blk-3")
                                      '((hbm . 1)) '((hbm . 1)) 4
                                      delta-slabs: `(("blk-1" . ,s1) ("blk-2" . ,s2) ("blk-3" . ,s3)))))))
                         (drep (%al res 'decode-reply '()))
                         (pst (cluster-pd-stats cs))
                         (sst (pd-slab-stage-stats)))
                    (check (if (eq? (%al res 'status #f) 'ok) 'ok res) => 'ok)
                    (check (%al res 'raw-slabs-streamed 0) => 3)
                    (check (%al res 'raw-slab-bytes-streamed 0) => 196608)
                    (check (%al drep 'raw-slabs-received 0) => 3)
                    (check (%al drep 'raw-slab-bytes 0) => 196608)
                    (check (%al pst 'raw-slabs-streamed 0) => 3)
                    (check (%al pst 'raw-slab-bytes-streamed 0) => 196608)
                    (check (%al sst 'live-slabs -1) => 0)
                    (check (%al sst 'live-bytes -1) => 0)
                    (check (fx>= (%al (ensemble-host-stats d-host) 'rx-raw-direct 0) 3) => #t)
                    (check (fx>= (%al (ensemble-host-stats p-host) 'data-lane-sends 0) 3) => #t)
                    (check (fx>= (%al sst 'recycled-total 0) 3) => #t))
                  ;; 2b. Pipelined chunk-overlap P/D handoff (8 x 64 KiB across 4 parallel TLS 1.3 data lanes,
                  ;; mixing mutation-safe pooled TX + zero-copy TX, plus concurrent Lane-0 control health RPC!)
                  (let* ((pres (thread-join!
                                 (spawn/name 'zb-pd-pipe-client
                                   (lambda ()
                                     (dispatch-pd-pipelined-handoff! cs "pd-pipe-1"
                                       '("p0" "p1" "p2" "p3" "p4" "p5" "p6" "p7")
                                       '((hbm . 1)) 4
                                       (lambda (emit!)
                                         (let lp ((i 0))
                                           (when (fx< i 8)
                                             (emit! i s1 (even? i))
                                             (lp (fx+ i 1))))))))))
                         (pdrep (%al pres 'decode-reply '()))
                         (pst-rx (%al (ensemble-host-stats d-host) 'rx-pool '())))
                    (check (if (eq? (%al pres 'status #f) 'ok) 'ok pres) => 'ok)
                    (check (%al pres 'raw-slabs-streamed 0) => 8)
                    (check (%al pdrep 'raw-slabs-received 0) => 8)
                    (check (%al pdrep 'raw-slab-bytes 0) => 524288)
                    (check (fx>= (%al (ensemble-host-stats p-host) 'data-lane-sends 0) 11) => #t)
                    (check (fx> (%al pst-rx 'hits 0) 0) => #t)
                    (check (%al (pd-slab-stage-stats) 'live-slabs -1) => 0))
                  ;; 2c. Pipelined stream abort purges & recycles staged slabs with zero leak
                  (let ((ab-ds (open-pd-delta-stream! cs w-d)))
                    (pd-slab-stage-put! (string-append d-did "/eng-d") p-did
                                        (%al (pd-delta-stream-descriptor ab-ds '()) 'delta-stream-id 0)
                                        0 (make-u8vector 65536 #x77))
                    (check (pd-delta-stream-abort! ab-ds) => 1)
                    (check (pd-delta-stream-push-chunk! ab-ds 1 s1) => #f)
                    (check (%al (pd-slab-stage-stats) 'live-slabs -1) => 0))
                  ;; 2d. H5c live same-host P/D SHM auto-upgrade + oversized Bit-31 hybrid fallback + zero pin leak
                  (cluster-register-peer-shm-ring! cs d-did shm-prod)
                  (let* ((sres (thread-join!
                                 (spawn/name 'zb-pd-shm-client
                                   (lambda ()
                                     (dispatch-pd-pipelined-handoff! cs "pd-shm-1"
                                       '("sb-0" "sb-1" "sb-2" "sb-3")
                                       '((hbm . 1)) 4
                                       (lambda (emit!)
                                         (let lp ((i 0))
                                           (when (fx< i 8) (emit! i s1 #t) (lp (fx+ i 1))))))))))
                         (sdrep (%al sres 'decode-reply '()))
                         (shm-st (shm-ring-stats shm-prod)))
                    (check (%al sres 'status #f) => 'ok)
                    (check (%al sres 'transport #f) => 'shm-zero-copy)
                    (check (%al sres 'shm-slabs-streamed 0) => 8)
                    (check (%al sdrep 'raw-slabs-received 0) => 8)
                    (check (%al sdrep 'raw-slab-bytes 0) => 524288)
                    (check (%al shm-st 'published 0) => 8)
                    (check (%al shm-st 'recycled 0) => 8)
                    (check (%al shm-st 'total-pins -1) => 0))
                  ;; Oversized 70 KiB chunk (> 64 KiB slot) falls back cleanly to Bit-31 mTLS (0 drops!)
                  (let* ((big (make-u8vector 70000 #x44))
                         (hres (thread-join!
                                 (spawn/name 'zb-pd-hyb-client
                                   (lambda ()
                                     (dispatch-pd-pipelined-handoff! cs "pd-hyb-1"
                                       '("hb-0" "hb-1") '((hbm . 1)) 2
                                       (lambda (emit!) (emit! 0 s1 #t) (emit! 1 big #t)))))))
                         (hdrep (%al hres 'decode-reply '())))
                    (check (%al hres 'transport #f) => 'hybrid-shm-mtls)
                    (check (%al hres 'shm-slabs-streamed 0) => 1)
                    (check (%al hdrep 'raw-slabs-received 0) => 2)
                    (check (%al (shm-ring-stats shm-prod) 'total-pins -1) => 0))
                  (cluster-register-peer-shm-ring! cs d-did #f)
                  ;; 2e. H4b live Bit-30 `<aname>/ctrl` fast-lane RPCs on real `EngineActor`
                  (check (fast-rpc-payload (engine-actor-fast-health! p-host d-did "eng-d")) => 1)
                  (check (fast-rpc-payload
                           (engine-actor-fast-cancel-race! p-host d-did "race-fast-1" 5 actor-name: "eng-d" sync?: #t))
                         => 1)
                  (check (fast-rpc-payload
                           (engine-actor-fast-fact-retract! p-host d-did '("no-such-fact") #f actor-name: "eng-d" sync?: #t))
                         => 0)
                  (check (fast-rpc-payload
                           (engine-actor-fast-watch-probe! p-host d-did "no-such-fact" actor-name: "eng-d"))
                         => 0)
                  (check (fast-rpc-payload
                           (engine-actor-fast-expert-hint! p-host d-did "Qwen4-35B-A3B" 3 19
                                                           +adr74-exported-warm+ 7 "node-p"
                                                           actor-name: "eng-d" sync?: #t))
                         => 1)
                  (check (length (expert-mesh-find-warm-peers exp-dir "Qwen4-35B-A3B" 3 19)) => 1)
                  (cluster-set-fast-ctrl! cs #t)
                  (check (cluster-fast-ctrl? cs) => #t)
                  ;; Stage 2 orphan slabs mid-stream, drop peer connection, verify 0 leaked bytes + RX pool recycle!
                  (ensemble-host-send-raw-slab! p-host d-did "eng-d/kv" "delta-kv" 7777 0 s1 zero-copy?: #t)
                  (ensemble-host-send-raw-slab! p-host d-did "eng-d/kv" "delta-kv" 7777 1 s2 zero-copy?: #t)
                  ;; FIFO barrier via health RPC guarantees both raw slabs crossed TLS ahead of close
                  (check (thread-join!
                           (spawn/name 'zb-pd-health
                             (lambda ()
                               (parameterize ((current-actor-host p-ah))
                                 (%al (engine-actor-call (Handle d-did "eng-d") ['health] timeout: 5.0) 'status #f)))))
                         => "ok")
                  ;; Yield until companion sink thread stages both slabs (no thread-sleep!)
                  (let wait-lp ((k 0))
                    (when (and (fx< (%al (pd-slab-stage-stats) 'live-slabs 0) 2) (fx< k 100000))
                      (thread-yield!)
                      (wait-lp (fx+ k 1))))
                  (check (%al (pd-slab-stage-stats) 'live-slabs 0) => 2)
                  (ensemble-host-close! p-host)
                  (let ((pn (completion-wait! purged-done))
                        (sst2 (pd-slab-stage-stats)))
                    (check pn => 2)
                    (check (%al sst2 'live-slabs -1) => 0)
                    (check (%al sst2 'live-bytes -1) => 0)
                    (check (fx>= (%al sst2 'purged-total 0) (fx+ base-purged 2)) => #t))
                  ;; Verify `takeover-disconnected-node!` purges staged peer slabs too
                  (pd-slab-stage-put! "test-stage" d-did 8888 0 s3)
                  (let ((tk (takeover-disconnected-node! cs "node-d")))
                    (check (%al tk 'purged-raw-slabs 0) => 1)
                    (check (%al (pd-slab-stage-stats) 'live-slabs -1) => 0))))
              (lambda ()
                (when eng-p (with-catch void (lambda () (engine-actor-call eng-p 'stop timeout: 2.0))))
                (when eng-d (with-catch void (lambda () (engine-actor-call eng-d 'stop timeout: 2.0))))
                (with-catch void (lambda () (close-shm-slab-ring! shm-cons unlink?: #f)))
                (with-catch void (lambda () (close-shm-slab-ring! shm-prod unlink?: #t)))
                (with-catch void (lambda () (ensemble-host-close! p-host)))
                (with-catch void (lambda () (ensemble-host-close! d-host)))
                (for-each (lambda (x)
                            (with-catch void (lambda () (radix-destroy! (list-ref x 0))))
                            (with-catch void (lambda () (c-kont-batch-ctx-destroy (list-ref x 1))))
                            (with-catch void (lambda () (c-kont-batch-ctx-destroy (list-ref x 2))))
                            (with-catch void (lambda () (c-kont-engine-destroy (list-ref x 3))))
                            (with-catch void (lambda () (emmu-arena-destroy! (list-ref x 4))))
                            (with-catch void (lambda () (c-kont-model-destroy (list-ref x 5))))
                            (with-catch void (lambda () (c-kont-tok-destroy (list-ref x 6))))
                            (%rm-rf-tmp (list-ref x 7)))
                          (list (list rp bp1 bp2 ep ap mp tp dp)
                                (list rd bd1 bd2 ed ad md td dd)))))))))

    (test-case "wait-free COW topic-directory-targets under concurrent writes"
      (let* ((td (new-topic-directory 128))
             (miss-b (make-atomic-fxbox 0))
             (stop-b (make-atomic-fxbox 0)))
        (topic-directory-subscribe! td "anchor-node" '("fact-hot") #f)
        (topic-directory-subscribe! td "opaque-node" '() #t)
        (let* ((writers
                (map (lambda (w)
                       (spawn/name (list 'td-w w)
                         (lambda ()
                           (let ((nid (string-append "dyn-" (number->string w))))
                             (let lp ((i 0))
                               (when (fx< i 300)
                                 (topic-directory-subscribe! td nid '("fact-hot" "fact-aux") #f)
                                 (topic-directory-unsubscribe! td nid '("fact-hot" "fact-aux") #f)
                                 (lp (fx+ i 1))))))))
                     (iota 4)))
               (readers
                (map (lambda (r)
                       (spawn/name (list 'td-r r)
                         (lambda ()
                           (let lp ()
                             (when (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                               (let ((ts (topic-directory-targets td '("fact-hot"))))
                                 (unless (and (member "anchor-node" ts) (member "opaque-node" ts))
                                   (atomic-fxbox-fetch-add! miss-b 1 (memory-order relaxed))))
                               (lp))))))
                     (iota 4))))
          (for-each thread-join! writers)
          (atomic-fxbox-set! stop-b 1 (memory-order release))
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref miss-b (memory-order acquire)) => 0)
          (topic-directory-unsubscribe! td "opaque-node" '() #t)
          ;; Single-key fast path without opaque nodes
          (check (topic-directory-targets td '("fact-hot")) => '("anchor-node")))))

    (test-case "lock-free SSE egress, fire-and-forget MoE lookahead, scheduler fastpath & async Tier-3 KV"
      ;; 1. Fire-and-forget Lane-B MoE warm promotion runs concurrently and leaves pinned_hot == 0
      (let ((tbl (install-moe-strata-cache! 4 16 2 4096)))
        (let ((ev (moe-strata-begin-wave! tbl 3)))
          (moe-strata-end-wave! tbl ev #f))
        ;; FIFO 'stop barrier guarantees async 'prefetch-lookahead-notify has completed.
        (shutdown-moe-strata-cache!)
        (let ((st (moe-strata-stats tbl)))
          (check (fx>= (hash-ref st "actor_prefetches" 0) 1) => #t)
          (check (hash-ref st "pinned_hot" -1) => 0)))
      ;; 2. Live synthetic scheduler + cached kv env + lock-free SSE egress + async Tier-3 disk persist
      (refresh-kv-tiering-env-cache!)
      (scheduler-fastpath-reset!)
      (reset-server-shutdown!)
      (let-values (((st m tok arena eng bctx bctx-pf radix disk-dir) (%mk-synth-server-env 64)))
        (dynamic-wind
          void
          (lambda ()
            (configure-kv-disk-store! st disk-dir 16 #f)
            (start-fanout-post-worker! st)
            (let ((sched-th (spawn/name 'zb-sched (lambda () (scheduler-loop! st)))))
              ;; Submit streaming request with >= 4 tokens so Tier-3 async COW persist fires!
              (let-values (((req _plen)
                            (build-gen-req st "zb-req-1" "abcdef" 12 #t #f #f #f 5000
                                           #f #f "1:0:1:4" 0 1 0 #f #f #f #f '() #f 0
                                           (default-kv-scope "1:0:1:4") #f)))
                (enqueue-request! st req 'peer)
                (let ((toks 0) (done-ev #f))
                  (let lp ()
                    (let ((ev (req-pop-event-timeout! req 10.0)))
                      (cond
                       ((not ev) (void))
                       ((eq? (car ev) 'token) (set! toks (fx+ toks 1)) (lp))
                       ((eq? (car ev) 'done) (set! done-ev (cdr ev)))
                       (else (error "unexpected req event" ev)))))
                  (check (pair? done-ev) => #t)
                  (check (fx> toks 0) => #t)
                  ;; Verify EOF after done
                  (check (req-pop-event! req) => #f)))
              (let* ((fp (scheduler-fastpath-metrics))
                     (dm (kv-disk-store-metrics))
                     (eg (fanout-post-egress-metrics))
                     (mhash (build-metrics-payload st)))
                (check (hash-table? (hash-ref mhash "scheduler_fastpath" #f)) => #t)
                (check (hash-table? (hash-ref mhash "sse_egress" #f)) => #t)
                (check (fx> (hash-ref fp "q_mutex_skipped" 0) 0) => #t)
                (check (fx> (hash-ref fp "plain_decode_fast_waves" 0) 0) => #t)
                (check (fx> (hash-ref fp "dag_sync_skipped" 0) 0) => #t)
                (check (fx> (hash-ref fp "tuner_ticks_skipped" 0) 0) => #t)
                (check (real? (hash-ref fp "avg_decode_host_step_us" #f)) => #t)
                (check (fx> (hash-ref dm "async_persists_submitted" 0) 0) => #t)
                (check (fx= (hash-ref dm "async_snaps_released" 0)
                            (hash-ref dm "async_persists_submitted" -1)) => #t)
                (check (fx> (hash-ref eg "ascii_fastpath_hits" 0) 0) => #t)
                (check (fx> (hash-ref eg "batched_flushes" 0) 0) => #t))
              ;; 2b. Direct wave-batched `nosig` enqueue + single Dekker `flush-signal!` zero lost wakeup
              (let-values (((breq _bplen)
                            (build-gen-req st "zb-batch-sig" "ab" 16 #t #f #f #f 5000
                                           #f #f "1:0:1:4" 0 1 0 #f #f #f #f '() #f 0
                                           (default-kv-scope "1:0:1:4") #f)))
                (let ((bf0 (hash-ref (fanout-post-egress-metrics) "batched_flushes" 0)))
                  (let lp ((i 0))
                    (when (fx< i 16)
                      (fanout-post-emit-token-nosig! st breq 0)
                      (lp (fx+ i 1))))
                  (fanout-post-egress-flush-signal! st)
                  (let lp ((got 0))
                    (when (fx< got 16)
                      (let ((ev (req-pop-event-timeout! breq 5.0)))
                        (check (and (pair? ev) (eq? (car ev) 'token)) => #t)
                        (lp (fx+ got 1)))))
                  (check (fx> (hash-ref (fanout-post-egress-metrics) "batched_flushes" 0) bf0) => #t)))
              ;; 3. Async Tier-3 NVMe prefix hydrate prefetch: claim hit + discard zero-leak!
              (kv-disk-drain-all-persists!)
              (let ((scope-k (kv-scope-composite-scope-key (default-kv-scope "1:0:1:4")))
                    (pvec (vector 0 1 2 3 4 5)))
                (check (kv-disk-prefetch-prefix-async! "hyd-take" arena 16 pvec 6 scope-k) => #t)
                (let-values (((hseq hblks _hms hkind) (kv-disk-take-prefetched-prefix! "hyd-take")))
                  (check (or (eq? hkind 'zero-wait) (eq? hkind 'partial-wait)) => #t)
                  (check (and hseq (fx> hblks 0)) => #t)
                  (emmu-seq-release-all! hseq))
                ;; Second take is strictly one-shot ('none)
                (let-values (((hseq2 _hb2 _hm2 hkind2) (kv-disk-take-prefetched-prefix! "hyd-take")))
                  (check hseq2 => #f)
                  (check hkind2 => 'none))
                ;; Speculative prefetch discarded on cancel/HBM-hit releases all arena blocks
                (check (kv-disk-prefetch-prefix-async! "hyd-disc" arena 16 pvec 6 scope-k) => #t)
                (kv-disk-discard-prefetched-prefix! "hyd-disc")
                (let ((dm2 (kv-disk-store-metrics)))
                  (check (fx>= (hash-ref dm2 "async_hydrates_submitted" 0) 2) => #t)
                  (check (fx>= (hash-ref dm2 "async_hydrates_discarded" 0) 1) => #t)))
              (request-server-shutdown! st)
              (thread-join! sched-th)
              (sweep-expired-sessions! st #t)
              (check (emmu-arena-live-blocks arena) => 0)))
          (lambda ()
            (with-catch void (lambda () (shutdown-kv-disk-store!)))
            (with-catch void (lambda () (radix-destroy! radix)))
            (with-catch void (lambda () (c-kont-batch-ctx-destroy bctx)))
            (with-catch void (lambda () (c-kont-batch-ctx-destroy bctx-pf)))
            (with-catch void (lambda () (c-kont-engine-destroy eng)))
            (with-catch void (lambda () (emmu-arena-destroy! arena)))
            (with-catch void (lambda () (c-kont-model-destroy m)))
            (with-catch void (lambda () (c-kont-tok-destroy tok)))
            (%rm-rf-tmp disk-dir)
            (reset-server-shutdown!)))))))
