;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Lock Coalescing Binary Actor Wire, Wait-Free COW Topic Snapshots,
;;; Lock-Free SSE Egress, Zero-Mutex Scheduler Fast-Path & Async COW Tier-3
;;; NVMe Persist Overlap Verification (`actor-zero-bubble-mesh-test.ss`).
;;; Grounded in `dev/proofs/lean/ActorWireCoalescingAndOverlapSafety.lean`.
;;; Strictly zero `thread-sleep!`, pure Feature Name symbols.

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
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/kv-scope
        :tao3k/kontinuum/server/kv-slice-worker
        :tao3k/kontinuum/server/kv-disk-store
        :tao3k/kontinuum/server/moe-strata-cache
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/scheduler-credit
        :tao3k/kontinuum/server/scheduler-core
        :tao3k/kontinuum/server/metrics-routes
        :tao3k/kontinuum/server/actor-protocol/ensemble-host)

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
         (arena (c-kont-arena-create arena-blocks kv-b))
         (eng (c-kont-engine-create "cpu" m arena 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (bctx-pf (c-kont-batch-ctx-create m 32 64))
         (radix (c-kont-radix-create arena arena-blocks))
         (digit-tbl (build-digit-token-table tok vsz))
         (st (make-server-state
               "synth-zb-cpu" m tok digit-tbl arena eng bctx bctx-pf radix
               4 64 arena-blocks kv-b 4 32
               (make-hash-table) (make-hash-table)
               (make-live-fact-store) (create-graph-kv-store) #f
               (make-mutex 'zb-q) (make-condition-variable 'zb-q) '()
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
             (buf (coalesce-wire-payloads ps))
             (out (%decode-coalesced buf)))
        (check (equal? out ps) => #t)
        ;; Split homomorphism: coalesce(a ++ b) == coalesce(a) ++ coalesce(b)
        (let* ((ba (coalesce-wire-payloads (list (car ps) (cadr ps))))
               (bb (coalesce-wire-payloads (cddr ps)))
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
                        (ensemble-host-send-raw-slab! c-host a-did "raw-sink" "kv-delta" 99 i buf))
                      (lp (fx+ i 1))))
                  (parameterize ((current-actor-host c-ah))
                    (check (actor-call (Handle a-did "echo") (list 'ping 555) %proto-echo timeout: 10.0)
                           => '(pong a 555)))
                  (completion-wait! remote-done)
                  (check (atomic-fxbox-ref remote-ok (memory-order acquire)) => n-slabs)
                  (check (fx>= (%al (ensemble-host-stats c-host) 'tx-raw-slabs 0) (fx+ n-slabs 1)) => #t)
                  (check (fx>= (%al (ensemble-host-stats a-host) 'rx-raw-slabs 0) n-slabs) => #t))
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
      (let ((tbl (install-live-moe-strata-cache! 4 16 2 4096)))
        (let ((ev (moe-strata-live-begin-wave! tbl 3)))
          (moe-strata-live-end-wave! tbl ev #f))
        ;; FIFO 'stop barrier guarantees async 'prefetch-lookahead-notify has completed.
        (shutdown-live-moe-strata-cache!)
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
            (start-smp-post-worker! st)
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
                     (eg (smp-post-egress-metrics))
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
                (check (fx> (hash-ref eg "ascii_fastpath_hits" 0) 0) => #t))
              ;; 3. Async Tier-3 NVMe prefix hydrate prefetch: claim hit + discard zero-leak!
              (kv-disk-drain-all-persists!)
              (let ((scope-k (kv-scope-composite-scope-key (default-kv-scope "1:0:1:4")))
                    (pvec (vector 0 1 2 3 4 5)))
                (check (kv-disk-prefetch-prefix-async! "hyd-take" arena 16 pvec 6 scope-k) => #t)
                (let-values (((hseq hblks _hms hkind) (kv-disk-take-prefetched-prefix! "hyd-take")))
                  (check (or (eq? hkind 'zero-wait) (eq? hkind 'partial-wait)) => #t)
                  (check (and hseq (fx> hblks 0)) => #t)
                  (c-kont-seq-release-all hseq))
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
              (check (c-kont-arena-live-blocks arena) => 0)))
          (lambda ()
            (with-catch void (lambda () (shutdown-kv-disk-store!)))
            (with-catch void (lambda () (c-kont-radix-destroy radix)))
            (with-catch void (lambda () (c-kont-batch-ctx-destroy bctx)))
            (with-catch void (lambda () (c-kont-batch-ctx-destroy bctx-pf)))
            (with-catch void (lambda () (c-kont-engine-destroy eng)))
            (with-catch void (lambda () (c-kont-arena-destroy arena)))
            (with-catch void (lambda () (c-kont-model-destroy m)))
            (with-catch void (lambda () (c-kont-tok-destroy tok)))
            (%rm-rf-tmp disk-dir)
            (reset-server-shutdown!)))))))
