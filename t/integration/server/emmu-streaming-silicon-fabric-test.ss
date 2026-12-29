;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Apple Silicon + Real Loopback TCP/HTTP1.1 Strict SSE + Red-Team +
;;; 8-Thread Actor-Fanout Integration Test for ADR-0119:
;;;   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
;;;   (`Runtime.emmu +streaming-silicon-fabric`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-streaming-silicon-fabric-test)

(def (%str-find hay needle (start 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (= nn 0)
        start
        (let lp ((i start))
          (cond
           ((> (+ i nn) hn) #f)
           ((string=? (substring hay i (+ i nn)) needle) i)
           (else (lp (+ i 1))))))))

(def (%read-port-all-str p)
  (let ((buf (make-u8vector 4096 0)))
    (let lp ((chunks '()))
      (let ((k (read-subu8vector buf 0 4096 p)))
        (if (or (not (integer? k)) (<= k 0))
            (bytes->string (apply u8vector-append (reverse chunks)))
            (lp (cons (subu8vector buf 0 k) chunks)))))))

(def (%parse-status stline)
  (let ((sp1 (%str-find stline " " 0)))
    (if (not sp1)
        0
        (let* ((s (+ sp1 1))
               (sp2 (or (%str-find stline " " s) (string-length stline))))
          (or (string->number (substring stline s sp2)) 0)))))

(def (%tcp-roundtrip port method target (body ""))
  (let* ((bbytes (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Connection: close\r\n"
                (if (> (u8vector-length bbytes) 0)
                    (string-append "Content-Type: application/json\r\n"
                                   "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n")
                    "")
                "\r\n"))
         (rbytes (string->bytes req))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) p)
      (when (> (u8vector-length bbytes) 0)
        (write-subu8vector bbytes 0 (u8vector-length bbytes) p))
      (force-output p)
      (let* ((raw (%read-port-all-str p))
             (sep (%str-find raw "\r\n\r\n" 0)))
        (if (not sep)
            (values 0 "" raw)
            (let* ((hdr (substring raw 0 sep))
                   (rbody (substring raw (+ sep 4) (string-length raw)))
                   (eol (or (%str-find hdr "\r\n" 0) (string-length hdr)))
                   (stline (substring hdr 0 eol)))
              (values (%parse-status stline) hdr rbody))))
      (finally (close-port p)))))

;; Extract all parsed JSON objects from `data: {...}` lines in an SSE body.
(def (%parse-sse-data-objects (sse : :string))
  (let ((n (string-length sse)))
    (let lp ((pos 0) (acc '()))
      (let ((idx (%str-find sse "data: " pos)))
        (if (not idx)
            (reverse acc)
            (let* ((s (+ idx 6))
                   (e (or (%str-find sse "\n" s) n))
                   (payload (substring sse s e)))
              (if (string=? payload "[DONE]")
                  (lp (+ e 1) acc)
                  (let ((j (tl-parse-json payload)))
                    (lp (+ e 1) (if (hash-table? j) (cons j acc) acc))))))))))

(def (%make-test-gateway)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-ssf" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-ssf" "src-model" "dst-model" cbank coord tbl)))
        (let ((wt (new-async-microkernel-wave-table env)))
          (new-unified-serving-gateway wt))))))

(def emmu-streaming-silicon-fabric-test
  (test-suite "ADR-0119 Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric"

    (test-case "Plane-1 C11 caps, exact dual-substrate byte estimate & UMA budget fail-closed"
      (check (streaming-silicon-fabric-caps) => 31)
      (check (emmu-has-streaming-silicon-fabric?) => #t)
      (let ((b (estimate-dual-substrate-slot-bytes 16 64 512 256 256 4096 4 256)))
        (check (> b 1000000) => #t))
      ;; Probe failure fails closed to min(static-cap, fallback)
      (let ((p-fail (plan-streaming-segment-start 1001
                      override-uma?: #t
                      override-avail-mib: 16384
                      override-pressure-level: 0
                      override-probe-ok?: #f
                      static-cap-bytes: 268435456
                      fallback-bytes: 67108864)))
        (check (cdr (assq 'effective-byte-budget p-fail)) => 67108864)
        (check (cdr (assq 'segment-action p-fail)) => 'park-pressure)
        (check (cdr (assq 'pinned-leases-required p-fail)) => 0))
      ;; UMA below reserve clamps effective-byte-budget to 0
      (let ((p-low (plan-streaming-segment-start 1001
                     override-uma?: #t
                     override-avail-mib: 256
                     override-pressure-level: 2
                     override-probe-ok?: #t
                     min-reserve-bytes: 536870912)))
        (check (cdr (assq 'effective-byte-budget p-low)) => 0)
        (check (cdr (assq 'segment-action p-low)) => 'park-pressure)
        (check (cdr (assq 'pinned-leases-required p-low)) => 0)))

    (test-case "Commit-barrier cursor monotonicity, bijective zero-duplicate partition & Red-Team attacks"
      (let* ((bk (make-dual-silicon-bank
                   max-slots: 4
                   open-pair-fn: (lambda _ (values 101 202))
                   close-pair-fn: (lambda (_r _h) (void))))
             (reg (make-streaming-silicon-fabric-registry max-sessions: 16))
             (all-seqs '()))
        (dynamic-wind
          void
          (lambda ()
            ;; Chunk 1: [0..16)
            (let-values (((ok1 c1 ct1 sse1 m1)
                          (start-streaming-silicon-wave!
                            bk reg 1001
                            total-tokens: 64 chunk-tokens: 16
                            override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                            now-ms: 1000)))
              (check ok1 => #t)
              (check c1 => 200)
              (check ct1 => "text/event-stream")
              (let ((cid (cdr (assq 'checkpoint-id m1)))
                    (objs1 (%parse-sse-data-objects sse1)))
                (check (= (length objs1) 1) => #t)
                (set! all-seqs (append all-seqs (hash-get (car objs1) "token_seqs")))
                ;; Red-Team 1: Cursor replay (0 < 16) -> 409, zero tokens
                (let-values (((ok-r cr _ct1 _b1 _m1)
                              (resume-streaming-silicon-wave!
                                bk reg cid 1001 0
                                override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                now-ms: 1100)))
                  (check ok-r => #f)
                  (check cr => 409))
                ;; Red-Team 2: Cursor ahead/gap (32 > 16) -> 409, zero tokens
                (let-values (((ok-a ca _ct2 _b2 _m2)
                              (resume-streaming-silicon-wave!
                                bk reg cid 1001 32
                                override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                now-ms: 1100)))
                  (check ok-a => #f)
                  (check ca => 409))
                ;; Red-Team 3: Cross-tenant hijack -> 403
                (let-values (((ok-t ct _ct3 _b3 _m3)
                              (resume-streaming-silicon-wave!
                                bk reg cid 9999 16
                                override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                now-ms: 1100)))
                  (check ok-t => #f)
                  (check ct => 403))
                ;; Chunk 2: [16..32), Chunk 3: [32..48), Chunk 4: [48..64)
                (for-each
                  (lambda (cur)
                    (let-values (((ok c ct sse _m)
                                  (resume-streaming-silicon-wave!
                                    bk reg cid 1001 cur
                                    override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                    now-ms: (+ 1200 cur))))
                      (check ok => #t)
                      (check c => 200)
                      (check ct => "text/event-stream")
                      (let ((objs (%parse-sse-data-objects sse)))
                        (set! all-seqs (append all-seqs (hash-get (car objs) "token_seqs"))))))
                  '(16 32 48))
                ;; Verify exact bijective partition [0..63] (zero duplicates, zero gaps!)
                (check (length all-seqs) => 64)
                (check all-seqs => (let lp ((i 0) (acc '()))
                                     (if (= i 64) (reverse acc) (lp (+ i 1) (cons i acc)))))
                ;; Idempotent post-completion resume at cursor 64 -> 200 [DONE], 0 emitted
                (let-values (((ok-d cd _ctd ssed _md)
                              (resume-streaming-silicon-wave!
                                bk reg cid 1001 64
                                override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                now-ms: 2000)))
                  (check ok-d => #t)
                  (check cd => 200)
                  (check (not (not (%str-find ssed "[DONE]"))) => #t))
                ;; Red-Team 4: TTL expiry -> 410 Gone
                (let-values (((ok-p _cp _ctp _bp mp)
                              (start-streaming-silicon-wave!
                                bk reg 1002 total-tokens: 32 chunk-tokens: 16
                                override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                ttl-ms: 5000 now-ms: 1000)))
                  (check ok-p => #t)
                  (let-values (((ok-e ce _cte _be _me)
                                (resume-streaming-silicon-wave!
                                  bk reg (cdr (assq 'checkpoint-id mp)) 1002 16
                                  override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                  now-ms: 9000)))
                    (check ok-e => #f)
                    (check ce => 410))))))
          (lambda ()
            (dual-silicon-bank-drain! bk)
            (let ((tel (dual-silicon-bank-telemetry bk)))
              (check (cdr (assq 'conservation-ok? tel)) => #t)
              (check (cdr (assq 'opened-total tel)) => (cdr (assq 'closed-total tel))))))))

    (test-case "Mid-stream UMA critical pressure park (zero-pin) + cross-thread Actor-Fanout resume + mid-park Firewall rollback"
      (let* ((bk (make-dual-silicon-bank
                   max-slots: 4
                   open-pair-fn: (lambda _ (values 101 202))
                   close-pair-fn: (lambda (_r _h) (void))))
             (reg (make-streaming-silicon-fabric-registry max-sessions: 16)))
        (dynamic-wind
          void
          (lambda ()
            ;; Warm 1 idle slot first so pressure park proves idle eviction
            (let-values (((aok _ l) (dual-silicon-bank-acquire! bk 2001 16 64 512 256 256 64 4 4096 4 256)))
              (check aok => #t)
              (dual-silicon-bank-release! bk l))
            ;; Start under critical UMA pressure -> event: pressure-parked, pinned=0, evicted_idle=1
            (let-values (((ok1 c1 _ sse1 m1)
                          (start-streaming-silicon-wave!
                            bk reg 2001 total-tokens: 32 chunk-tokens: 16
                            override-uma?: #t override-avail-mib: 2048 override-pressure-level: 2
                            now-ms: 1000)))
              (check ok1 => #t)
              (check c1 => 200)
              (check (not (not (%str-find sse1 "event: pressure-parked"))) => #t)
              (check (cdr (assq 'pinned-leases m1)) => 0)
              (check (cdr (assq 'evicted-idle-slots m1)) => 1)
              (let ((cid (cdr (assq 'checkpoint-id m1))))
                ;; Cross-thread Actor-Fanout resume chunk 1 [0..16) once UMA recovers
                (let* ((t1 (thread-start!
                             (make-thread
                               (lambda ()
                                 (call-with-values
                                   (lambda ()
                                     (resume-streaming-silicon-wave!
                                       bk reg cid 2001 0
                                       override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                       now-ms: 1500))
                                   list)))))
                       (r1 (thread-join! t1)))
                  (check (list-ref r1 0) => #t)
                  (check (list-ref r1 1) => 200)
                  (check (not (not (%str-find (list-ref r1 3) "event: token-chunk"))) => #t))
                ;; Cross-thread Actor-Fanout resume chunk 2 [16..32) with Causal Firewall tripped while parked!
                (let* ((t2 (thread-start!
                             (make-thread
                               (lambda ()
                                 (call-with-values
                                   (lambda ()
                                     (resume-streaming-silicon-wave!
                                       bk reg cid 2001 16
                                       live-firewall-quarantined?: #t
                                       override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                                       now-ms: 2000))
                                   list)))))
                       (r2 (thread-join! t2))
                       (sse2 (list-ref r2 3))
                       (m2 (list-ref r2 4)))
                  (check (list-ref r2 0) => #t)
                  (check (list-ref r2 1) => 200)
                  (check (not (not (%str-find sse2 "event: quarantine-rollback"))) => #t)
                  (check (not (not (%str-find sse2 "[DONE]"))) => #t)
                  (check (cdr (assq 'effective-audit-exact? m2)) => #t)
                  (check (cdr (assq 'force-full-restore? m2)) => #t)
                  (check (cdr (assq 'allow-escape-compaction? m2)) => #f)))))
          (lambda ()
            (dual-silicon-bank-drain! bk)
            (let ((tel (dual-silicon-bank-telemetry bk)))
              (check (cdr (assq 'conservation-ok? tel)) => #t)
              (check (cdr (assq 'opened-total tel)) => (cdr (assq 'closed-total tel))))))))

    (test-case "Live Loopback TCP/HTTP1.1 Strict SSE + Live Apple M2 Pro Metal 3 & I8MM DualSiliconBank"
      (let* ((live-bk (make-dual-silicon-bank max-slots: 4))
             (live-reg (make-streaming-silicon-fabric-registry max-sessions: 32))
             (gw (%make-test-gateway))
             (lst #f))
        (reset-emmu-session-telemetry!)
        (reset-emmu-resumable-silicon-serving! bank: live-bk)
        (reset-emmu-streaming-silicon-serving! registry: live-reg)
        (set! lst (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
        (let ((port (unified-serving-http-listener-port lst)))
          (dynamic-wind
            void
            (lambda ()
              ;; 1. Live TCP GET telemetry
              (let-values (((ct _ht bt) (%tcp-roundtrip port "GET" "/v1/emmu/sessions/streaming-fabric/telemetry")))
                (check ct => 200)
                (let ((jt (tl-parse-json bt)))
                  (check (hash-get jt "hardware_ssf_caps") => 31)
                  (check (hash-get jt "live_probe_ok") => #t)
                  (check (> (hash-get jt "effective_byte_budget") 0) => #t)))
              ;; 2. Live TCP POST /stream (opens REAL Metal 3 MoE Ring + ARM64 I8MM Q6_K handle!)
              (let* ((req1 (tl-to-json
                             (hash ("tenant_domain" 3001)
                                   ("total_tokens" 32)
                                   ("chunk_tokens" 16)
                                   ("n_layers" 4) ("n_experts" 16) ("hidden_dim" 256)
                                   ("sffn" 256) ("shffn" 256) ("b_logical" 16) ("top_k" 4)
                                   ("vocab_size" 4096) ("n_reqs" 4) ("cand_count" 128)
                                   ("override_uma" #t) ("override_avail_mib" 16384)
                                   ("override_pressure_level" 0))))
                     (_r1 #f))
                (let-values (((cs1 hs1 bs1)
                              (%tcp-roundtrip port "POST" "/v1/emmu/sessions/resumable-wave/stream" req1)))
                  (check cs1 => 200)
                  (check (not (not (%str-find hs1 "text/event-stream"))) => #t)
                  (let* ((objs1 (%parse-sse-data-objects bs1))
                         (j1 (car objs1))
                         (cid (hash-get j1 "checkpoint_id")))
                    (check (string? cid) => #t)
                    (check (hash-get j1 "emit_start") => 0)
                    (check (hash-get j1 "emit_end") => 16)
                    (check (hash-get j1 "cache_hit") => #f)
                    ;; 3. Live TCP POST /resume/stream -> warm resident bank HIT (cache_hit = #t)!
                    (let ((req2 (tl-to-json
                                  (hash ("tenant_domain" 3001)
                                        ("checkpoint_id" cid)
                                        ("resume_cursor" 16)
                                        ("override_uma" #t) ("override_avail_mib" 16384)
                                        ("override_pressure_level" 0)))))
                      (let-values (((cs2 hs2 bs2)
                                    (%tcp-roundtrip port "POST" "/v1/emmu/sessions/resumable-wave/resume/stream" req2)))
                        (check cs2 => 200)
                        (check (not (not (%str-find hs2 "text/event-stream"))) => #t)
                        (check (not (not (%str-find bs2 "[DONE]"))) => #t)
                        (let ((j2 (car (%parse-sse-data-objects bs2))))
                          (check (hash-get j2 "emit_start") => 16)
                          (check (hash-get j2 "emit_end") => 32)
                          (check (hash-get j2 "cache_hit") => #t))))
                    ;; 4. Live TCP Red-Team replay on completed cursor -> 409
                    (let ((req-rep (tl-to-json
                                     (hash ("tenant_domain" 3001)
                                           ("checkpoint_id" cid)
                                           ("resume_cursor" 0)
                                           ("override_uma" #t) ("override_avail_mib" 16384)
                                           ("override_pressure_level" 0)))))
                      (let-values (((cr _hr _br)
                                    (%tcp-roundtrip port "POST" "/v1/emmu/sessions/resumable-wave/resume/stream" req-rep)))
                        (check cr => 409)))
                    ;; 5. Live TCP Red-Team zero-tenant -> 403 (F12 u32 seal)
                    (let ((req-z (tl-to-json (hash ("tenant_domain" 0) ("total_tokens" 16)))))
                      (let-values (((cz _hz _bz)
                                    (%tcp-roundtrip port "POST" "/v1/emmu/sessions/resumable-wave/stream" req-z)))
                        (check cz => 403)))
                    ;; 6. Live TCP POST /reap
                    (let-values (((cp _hp bp)
                                  (%tcp-roundtrip port "POST" "/v1/emmu/sessions/streaming-fabric/reap"
                                                  "{\"override_uma\":true,\"override_avail_mib\":2048,\"override_pressure_level\":2}")))
                      (check cp => 200)
                      (check (>= (hash-get (tl-parse-json bp) "evicted_idle_slots") 1) => #t)))))
              ;; Verify strict-sse saw ZERO bare non-finite float tokens!
              (let ((ltel (unified-serving-http-listener-telemetry lst)))
                (check (hash-get ltel "sse_strict_502") => 0)
                (check (hash-get ltel "sse_bare_sanitized") => 0)
                (check (>= (hash-get ltel "sse_frames_out") 2) => #t)))
            (lambda ()
              (stop-unified-serving-http-listener! lst drain-bank?: #t)
              (dual-silicon-bank-drain! live-bk)
              (let ((btel (dual-silicon-bank-telemetry live-bk)))
                (check (cdr (assq 'conservation-ok? btel)) => #t)
                (check (cdr (assq 'opened-total btel)) => (cdr (assq 'closed-total btel)))
                (check (>= (cdr (assq 'hits btel)) 1) => #t))
              (reset-emmu-session-telemetry!))))))

    (test-case "8-Thread Actor-Fanout Concurrent Streaming Contention & Conservation Stress"
      (let* ((bk (make-dual-silicon-bank
                   max-slots: 8
                   open-pair-fn: (lambda _ (values 101 202))
                   close-pair-fn: (lambda (_r _h) (void))))
             (reg (make-streaming-silicon-fabric-registry
                    max-sessions: 128
                    static-cap-bytes: (* 1024 1024 1024))))
        (dynamic-wind
          void
          (lambda ()
            (let* ((threads
                    (let lp ((i 0) (acc '()))
                      (if (= i 8)
                          (reverse acc)
                          (let ((tid (+ 4001 (modulo i 4))))
                            (lp (+ i 1)
                                (cons
                                  (thread-start!
                                    (make-thread
                                      (lambda ()
                                        (let loop ((iter 0) (emitted 0))
                                          (if (= iter 6)
                                              emitted
                                              (let-values (((ok1 _c1 _ct1 _b1 m1)
                                                            (start-streaming-silicon-wave!
                                                              bk reg tid total-tokens: 32 chunk-tokens: 16
                                                              override-uma?: #t override-avail-mib: 16384
                                                              override-pressure-level: 0
                                                              now-ms: (+ 1000 (* iter 10)))))
                                                (unless ok1 (error "fanout-start-failed" tid iter))
                                                (let ((cid (cdr (assq 'checkpoint-id m1))))
                                                  ;; Replay probe must fail closed with 409
                                                  (let-values (((ok-rep c-rep _ctr _br _mr)
                                                                (resume-streaming-silicon-wave!
                                                                  bk reg cid tid 0
                                                                  override-uma?: #t override-avail-mib: 16384
                                                                  override-pressure-level: 0
                                                                  now-ms: (+ 1005 (* iter 10)))))
                                                    (unless (and (not ok-rep) (= c-rep 409))
                                                      (error "fanout-replay-not-blocked" c-rep)))
                                                  ;; Exact cursor resume completes [16..32)
                                                  (let-values (((ok2 _c2 _ct2 _b2 m2)
                                                                (resume-streaming-silicon-wave!
                                                                  bk reg cid tid 16
                                                                  override-uma?: #t override-avail-mib: 16384
                                                                  override-pressure-level: 0
                                                                  now-ms: (+ 1008 (* iter 10)))))
                                                    (unless (and ok2 (cdr (assq 'complete? m2)))
                                                      (error "fanout-resume-failed" tid iter))
                                                    (loop (+ iter 1) (+ emitted 32))))))))))
                                  acc))))))
                   (totals (map thread-join! threads))
                   (sum-emitted (apply + totals))
                   (stel (streaming-silicon-fabric-telemetry reg)))
              (check sum-emitted => (* 8 6 32))
              (check (cdr (assq 'emitted-tokens-total stel)) => (* 8 6 32))
              (check (cdr (assq 'replay-rejected-total stel)) => (* 8 6))
              (check (cdr (assq 'streams-completed stel)) => (* 8 6))))
          (lambda ()
            (dual-silicon-bank-drain! bk)
            (let ((btel (dual-silicon-bank-telemetry bk)))
              (check (cdr (assq 'conservation-ok? btel)) => #t)
              (check (cdr (assq 'opened-total btel)) => (cdr (assq 'closed-total btel))))))))))
