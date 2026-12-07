;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Split-Limb Fixnum FNV-64 Hardware-Bit
;;; Sealing, Zero-Digit Async-Wave Modular Split & ADR-0119 / REQ-IDWR-87
;;; Streaming Silicon Route Convergence (`ADR-0131`, `REQ-SEAL-1..5`, Phase 84).

(import :std/test
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/runtime/residency/split-limb-seal-and-route-policy
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-wave-frame
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum)

(export split-limb-fnv-sealing-and-streaming-routes-test)

(def +dom-seal+ 42)
(def +pol-seal+ "policy-split-limb-seal")
(def +src-mod+  "gemma-base")
(def +dst-mod+  "qwen-target")
(def +fnv-off+  #xCBF29CE484222325)
(def +fnv-prm+  #x100000001B3)
(def +fnv-msk+  #xFFFFFFFFFFFFFFFF)

(def (%now-ms)
  (* 1000.0 (time->seconds (current-time))))

(def (%legacy-fnv64-f32 (h-init : :integer) (v : :f32vector))
  (let ((n (f32vector-length v)))
    (let lp ((i 0) (h h-init))
      (if (fx>= i n)
        h
        (let* ((w  (flonum->f32-bits (f32vector-ref v i)))
               (h0 (bitwise-and (* (bitwise-xor h  (bitwise-and w #xFF)) +fnv-prm+) +fnv-msk+))
               (h1 (bitwise-and (* (bitwise-xor h0 (bitwise-and (arithmetic-shift w -8) #xFF)) +fnv-prm+) +fnv-msk+))
               (h2 (bitwise-and (* (bitwise-xor h1 (bitwise-and (arithmetic-shift w -16) #xFF)) +fnv-prm+) +fnv-msk+))
               (h3 (bitwise-and (* (bitwise-xor h2 (bitwise-and (arithmetic-shift w -24) #xFF)) +fnv-prm+) +fnv-msk+)))
          (lp (fx+ i 1) h3))))))

(def (%legacy-fnv64-u8 (h-init : :integer) (v : :u8vector))
  (let ((n (u8vector-length v)))
    (let lp ((i 0) (h h-init))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref v i)) +fnv-prm+) +fnv-msk+))))))

(def (%read-u8-all port)
  (let ((buf (make-u8vector 4096 0)))
    (let lp ((chunks '()) (total 0))
      (let ((n (read-subu8vector buf 0 4096 port)))
        (if (or (not (fixnum? n)) (fx<= n 0))
          (let ((out (make-u8vector total 0)))
            (let clp ((cs (reverse chunks)) (off 0))
              (if (null? cs)
                out
                (let* ((c (car cs)) (k (u8vector-length c)))
                  (subu8vector-move! c 0 k out off)
                  (clp (cdr cs) (fx+ off k))))))
          (let ((slice (make-u8vector n 0)))
            (subu8vector-move! buf 0 n slice 0)
            (lp (cons slice chunks) (fx+ total n))))))))

(def (%find-sub (s : :string) (pat : :string) (start : :fixnum := 0))
  (let ((sn (string-length s))
        (pn (string-length pat)))
    (let lp ((i start))
      (cond
       ((fx> (fx+ i pn) sn) #f)
       ((string=? (substring s i (fx+ i pn)) pat) i)
       (else (lp (fx+ i 1)))))))

(def (%tcp-req (port : :fixnum) (method : :string) (target : :string) (body : :string := ""))
  (let* ((bb (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length bb)) "\r\n"
                "Connection: close\r\n\r\n"
                body))
         (conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (let ((rb (string->bytes req)))
          (write-subu8vector rb 0 (u8vector-length rb) conn)
          (force-output conn))
        (let* ((raw  (bytes->string (%read-u8-all conn)))
               (sep  (%find-sub raw "\r\n\r\n" 0))
               (hdr  (if sep (substring raw 0 sep) raw))
               (bstr (if sep (substring raw (fx+ sep 4) (string-length raw)) ""))
               (eol  (or (%find-sub hdr "\r\n" 0) (string-length hdr)))
               (line (substring hdr 0 eol))
               (sp1  (%find-sub line " " 0))
               (code (if (and sp1 (fx<= (fx+ sp1 4) eol))
                       (or (string->number (substring line (fx+ sp1 1) (fx+ sp1 4))) -1)
                       -1)))
          (values code hdr bstr)))
      (with-catch void (lambda () (close-port conn))))))

(def (%count-file-lines (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (let ((ln (read-line p)))
          (if (eof-object? ln) n (lp (fx+ n 1))))))))

(def (%make-cart cid diag bias)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 bias)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid +dom-seal+ +pol-seal+ 1 16 16 256 #f a b (list cid))))

(def (%make-fixture emmu-disp: (emmu-disp #f))
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 16))
         (tbl   (make-empty-trap-syscall-table)))
    (for-each
      (lambda (c)
        (let-values (((ok _c _r) (bank-register-cartridge! cbank c)))
          (check ok => #t)))
      (list (%make-cart "sys" 0.90 0.12)
            (%make-cart "ctx" 0.85 0.20)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 +dom-seal+ +pol-seal+ +src-mod+
                    slack-budget-us: 50000)))
      (let-values (((_os _cs slab)
                    (pack-expert-q2-0-emmu 6 0 4 32 (make-f32vector 128 0.6)
                                           +dom-seal+ +pol-seal+ +src-mod+)))
        (lookahead-register-cold-slab! coord slab))
      (let ((wd (make-f32vector 64 0.25))
            (wu (make-f32vector 32 0.0))
            (vs (make-f32vector 32 0.25))
            (sc (make-f32vector 4 1.0))
            (ud (make-f32vector 48 0.30)))
        (f32vector-set! wu 0 4.0)
        (f32vector-set! wu 4 2.5)
        (let-values (((_op _cp probe)
                      (make-sealed-lookahead-probe
                        4 2 12 16 8 4 wd wu +dom-seal+ +pol-seal+ +src-mod+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-seal" +src-mod+ +dst-mod+ 8 12 4
                        +dom-seal+ +pol-seal+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-seal+ +pol-seal+ +src-mod+ +dst-mod+ cbank coord tbl)))
          (let ((wt (new-async-microkernel-wave-table env)))
            (values (new-unified-serving-gateway wt emmu-dispatcher: emmu-disp)
                    wt env coord probe adp)))))))

(def split-limb-fnv-sealing-and-streaming-routes-test
  (test-suite "ADR-0131 Split-Limb Fixnum FNV-64 Sealing & Streaming Route Convergence"

    (test-case "REQ-SEAL-1: Pure Plane-2 split-limb policy, fixnum ceilings & route classifiers"
      (check (fnv-split-limb-join +fnv-offset-basis-hi+ +fnv-offset-basis-lo+) => +fnv-off+)
      (check (< +fnv-max-tlo+ +gambit-fixnum-safe-ceiling+) => #t)
      (check (< +fnv-max-thi+ +gambit-fixnum-safe-ceiling+) => #t)
      ;; Exhaustive edge pairs of `(hi, lo, byte)` including 0xFFFFFFFF saturation
      (for-each
        (lambda (hi)
          (for-each
            (lambda (lo)
              (for-each
                (lambda (b)
                  (check (fnv-split-limb-step-equiv? hi lo b) => #t)
                  (check (fnv-split-limb-fits-fixnum? hi lo b) => #t))
                '(0 1 17 97 127 128 254 255)))
            (list 0 1 #xFFFFFF #x1000000 #x84222325 #x7FFFFFFF #xFFFFFFFF)))
        (list 0 1 #xCBF29CE4 #x7FFFFFFF #xFFFFFFFF))
      ;; Canonical FNV-1a-64("a") = 0xAF63DC4C8601EC8C
      (let-values (((nh nl) (fnv-split-limb-byte-step +fnv-offset-basis-hi+ +fnv-offset-basis-lo+ 97)))
        (check (fnv-split-limb-join nh nl) => #xAF63DC4C8601EC8C))
      ;; Canonical NaN & finite float words
      (check (canonical-float-bits #x7FC00001 #t) => #x7FC00000)
      (check (canonical-float-bits #xFFC00000 #t) => #x7FC00000)
      (check (canonical-float-bits #x80000000 #f) => #x80000000)
      ;; Allocation reduction accounting
      (let ((s (summarize-seal-allocation-reduction 256)))
        (check (hash-get s "legacy_loop_bignums") => 3072)
        (check (hash-get s "split_limb_loop_bignums") => 0)
        (check (hash-get s "legacy_transcendentals") => 512)
        (check (hash-get s "split_limb_transcendentals") => 0)
        (check (hash-get s "exit_join_bignums_max") => 1))
      ;; Island-2 cardinality & classifiers (derived from L1 json-proto manifest)
      (check +seal-total-manifest-count+ => +total-manifest-count+)
      (check +frame-total-manifest-count+ => +total-manifest-count+)
      (check +seal-island-two-count+ => +frame-island-two-count+)
      (check +seal-island-two-tenant-post-count+ => +frame-island-two-tenant-post-count+)
      (check +seal-island-two-reaper-post-count+ => +frame-island-two-reaper-post-count+)
      (check +seal-island-two-exact-post-count+ => +frame-island-two-exact-post-count+)
      (check +seal-island-two-exact-get-count+ => +frame-island-two-exact-get-count+)
      (check +seal-island-two-sse-stream-count+ => (length (island-two-sse-stream-routes)))
      (check (length (island-two-sse-stream-routes)) => 5)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/resumable-wave/stream") => #t)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/resumable-wave/resume/stream") => #t)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/unified-wave/stream") => #t)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/resumable-wave") => #f)
      (check (island-two-route-sse-sanitized? "GET" "/v1/emmu/sessions/resumable-wave/stream") => #f)
      (check (island-two-route-requires-tenant-seal? "POST" "/v1/emmu/sessions/resumable-wave/stream") => #t)
      (check (island-two-route-requires-tenant-seal? "POST" "/v1/emmu/sessions/streaming-fabric/reap") => #f)
      (check (island-two-route-operator-reaper? "POST" "/v1/emmu/sessions/silicon-bank/reap") => #t)
      (check (island-two-route-operator-reaper? "POST" "/v1/emmu/sessions/streaming-fabric/reap") => #t)
      (check (island-two-route-operator-reaper? "GET" "/v1/emmu/sessions/streaming-fabric/reap") => #f))

    (test-case "REQ-SEAL-2: Bit-exact FNV-64 parity (f32 & u8) + live M2 Pro speedup proof"
      ;; Empty vector returns h-init verbatim
      (check (gdn-fnv64-f32vector +fnv-off+ (make-f32vector 0)) => +fnv-off+)
      (check (gdn-fnv64-u8vector +fnv-off+ (make-u8vector 0)) => +fnv-off+)
      ;; Adversarial IEEE-754 edge floats incl. -0.0, subnormals, inf, +nan.0, -nan.0
      (let ((edges (f32vector 0.0 -0.0 1.0 -1.0 0.5 -0.5 0.12 0.20 0.90 0.85
                              0.6 0.25 4.0 2.5 -123.456 1e-40 -1e-40 3.4e38
                              +inf.0 -inf.0 +nan.0 -nan.0)))
        (check (gdn-fnv64-f32vector +fnv-off+ edges)
               => (%legacy-fnv64-f32 +fnv-off+ edges))
        (check (gdn-hex64 (gdn-fnv64-f32vector +fnv-off+ edges))
               => (gdn-hex64 (%legacy-fnv64-f32 +fnv-off+ edges))))
      ;; Deterministic 1,024-float sweep covering wide dynamic range (skipping powers where fllog drifts? test exact parity!)
      (let ((fv (make-f32vector 1024 0.0)))
        (let lp ((i 0))
          (when (fx< i 1024)
            (let ((sgn (if (fx= (fxand i 1) 0) 1.0 -1.0))
                  (mag (fl* (exact->inexact (fx+ i 1)) 0.0371)))
              (f32vector-set! fv i (fl* sgn mag)))
            (lp (fx+ i 1))))
        (check (gdn-fnv64-f32vector +fnv-off+ fv)
               => (%legacy-fnv64-f32 +fnv-off+ fv)))
      ;; Deterministic 1,024-byte u8vector parity
      (let ((uv (make-u8vector 1024 0)))
        (let lp ((i 0))
          (when (fx< i 1024)
            (u8vector-set! uv i (fxand (fx+ (fx* i 73) 19) #xFF))
            (lp (fx+ i 1))))
        (check (gdn-fnv64-u8vector +fnv-off+ uv)
               => (%legacy-fnv64-u8 +fnv-off+ uv)))
      ;; Real-hardware micro-benchmark on 256-float vector (n=200)
      (let ((v256 (make-f32vector 256 0.375)))
        (%legacy-fnv64-f32 +fnv-off+ v256)
        (gdn-fnv64-f32vector +fnv-off+ v256)
        (let* ((t0 (%now-ms))
               (leg-h (let lp ((i 0) (acc 0))
                        (if (fx>= i 200) acc
                          (lp (fx+ i 1) (%legacy-fnv64-f32 +fnv-off+ v256)))))
               (t1 (%now-ms))
               (new-h (let lp ((i 0) (acc 0))
                        (if (fx>= i 200) acc
                          (lp (fx+ i 1) (gdn-fnv64-f32vector +fnv-off+ v256)))))
               (t2 (%now-ms))
               (leg-ms (fl/ (fl- t1 t0) 200.0))
               (new-ms (fl/ (fl- t2 t1) 200.0))
               (spd    (if (fl> new-ms 0.0) (fl/ leg-ms new-ms) 0.0)))
          (check new-h => leg-h)
          (displayln "PHASE84_SEAL_BENCH: legacy_ms=" leg-ms " split_limb_ms=" new-ms " speedup_x=" spd)
          (check (fl< new-ms leg-ms) => #t)))
      ;; Live end-to-end explicit-frame async wave Phase A + Phase B timing (20 runs)
      (let-values (((_gw wt _env coord probe adp) (%make-fixture)))
        (let-values (((cok _cc cap _cm)
                      (pack-latent-capsule-u8
                        (make-f32vector 8 0.6) 1 8 +dom-seal+ +src-mod+ +dst-mod+ +pol-seal+)))
          (check cok => #t)
          (let ((s0 (make-f32vector 256 0.5))
                (h0 (make-f32vector 12 0.0))
                (h-res (make-f32vector 16 0.5))
                (h-base (make-f32vector 12 0.25))
                (rlogits (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
                (score-fn (lambda (tid _h) (exact->inexact tid)))
                (oracles (list (cons "pos" (lambda (b) (> (hash-get b "token_id") 0))))))
            ;; Warmup 1 wave
            (let-values (((ok1 _c1 r1)
                          (start-resumable-microkernel-wave!
                            wt +dom-seal+ +pol-seal+ '("sys" "ctx") s0 probe h-res 2 adp h0
                            64 '(1 2 3 4) score-fn oracles
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (check ok1 => #t)
              (let-values (((ok2 _c2 _r2)
                            (resume-microkernel-wave!
                              wt (hash-get r1 "wave_id") cap h-base rlogits 2 +dom-seal+ +pol-seal+
                              commit?: #f)))
                (check ok2 => #t)))
            (let ((t-start-acc 0.0)
                  (t-res-acc   0.0))
              (let lp ((i 0))
                (when (fx< i 20)
                  (let ((ta (%now-ms)))
                    (let-values (((ok1 _c1 r1)
                                  (start-resumable-microkernel-wave!
                                    wt +dom-seal+ +pol-seal+ '("sys" "ctx") s0 probe h-res 2 adp h0
                                    64 '(1 2 3 4) score-fn oracles
                                    wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
                      (let ((tb (%now-ms)))
                        (check ok1 => #t)
                        (set! t-start-acc (fl+ t-start-acc (fl- tb ta)))
                        (let-values (((ok2 _c2 _r2)
                                      (resume-microkernel-wave!
                                        wt (hash-get r1 "wave_id") cap h-base rlogits 2 +dom-seal+ +pol-seal+
                                        commit?: #f)))
                          (let ((tc (%now-ms)))
                            (check ok2 => #t)
                            (set! t-res-acc (fl+ t-res-acc (fl- tc tb))))))))
                  (lp (fx+ i 1))))
              (lookahead-await-inflight! coord)
              (let ((avg-s (fl/ t-start-acc 20.0))
                    (avg-r (fl/ t-res-acc 20.0))
                    (tel   (async-wave-table-telemetry wt)))
                (displayln "PHASE84_ASYNC_WAVE_BENCH: start_avg_ms=" avg-s " resume_avg_ms=" avg-r " total_avg_ms=" (fl+ avg-s avg-r))
                (check (hash-get tel "explicit_leaked_frames") => 0)
                (check (hash-get tel "conservation_ok") => #t)))))))

    (test-case "REQ-SEAL-3: Zero-digit async-wave modular split (< 600L) & re-export parity"
      (let ((core-loc (%count-file-lines "server/delta-strata/async-microkernel-wave.ss"))
            (hlp-loc  (%count-file-lines "server/delta-strata/async-wave-frame.ss")))
        (displayln "PHASE84_SPLIT_LOC: core=" core-loc " frame_helper=" hlp-loc)
        (check (async-wave-module-split-budget-ok? core-loc hlp-loc) => #t))
      ;; Transparent re-export parity from `async-microkernel-wave.ss`
      (check (procedure? run-adr0113-sparse-q6k-cegar-step!) => #t)
      (check (procedure? make-async-wave-slot) => #t)
      (check (procedure? async-wave-slot?) => #t)
      (check (procedure? release-explicit-frame-slot!) => #t)
      (check (procedure? count-leaked-explicit-frames-in-table) => #t)
      (check (procedure? run-async-wave-stage-four) => #t)
      (check (procedure? resume-explicit-frame-capsule!) => #t)
      (check (file-exists? "bin") => #f))

    (test-case "REQ-SEAL-4: 27-entry manifest, REQ-IDWR-87 CLI & live TCP ADR-0119 streaming routes"
      (let ((disj (verify-route-islands-disjoint)))
        (check (hash-get disj "disjoint") => #t)
        (check (hash-get disj "collision_count") => 0)
        (check (hash-get disj "async_before_micro") => #t)
        (check (hash-get disj "entry_count") => +total-manifest-count+))
      ;; Verify single-binary `kontinuum mesh --checkpoint-interval-sec` passthrough (`REQ-IDWR-87`)
      (let-values (((mode rest)
                    (parse-kontinuum-cli-command
                      '("mesh" "--checkpoint-on-exit" "--checkpoint-interval-sec" "30" "--port" "19480"))))
        (check mode => 'mesh)
        (check rest => '("--checkpoint-on-exit" "--checkpoint-interval-sec" "30" "--port" "19480")))
      (check (and (%find-sub (kontinuum-usage-string) "--checkpoint-interval-sec" 0) #t) => #t)
      ;; Live loopback TCP test of all 4 ADR-0119 Island-2 routes incl. F12 403 + F16 SSE sanitizer
      (let-values (((gw _wt _env _co _pr _adp)
                    (%make-fixture
                      emmu-disp: (lambda (m p _b)
                                   (if (or (string=? p "/v1/emmu/sessions/resumable-wave/stream")
                                           (string=? p "/v1/emmu/sessions/resumable-wave/resume/stream"))
                                     (values 200 "text/event-stream"
                                             (string-append
                                               "event: delta\n"
                                               "data: {\"path\":\"" p "\",\"score\":+nan.0,\"bound\":-inf.0,\"literal\":\"+nan.0\"}\n\n"))
                                     (values 200 "application/json"
                                             (tl-to-json (hash ("ok" #t) ("method" m) ("path" p)))))))))
        (let ((srv (start-unified-serving-http-listener! gw port: 0)))
          (unwind-protect
            (let ((port (unified-serving-http-listener-port srv)))
              ;; Tenant-guarded ADR-0119 SSE POST routes: F12 403, valid 200 + F16 sanitization, GET/smuggle 404
              (for-each
                (lambda (p)
                  (let-values (((c-miss _h1 _b1) (%tcp-req port "POST" p "{}"))
                               ((c-zero _h2 _b2) (%tcp-req port "POST" p "{\"tenant_domain\":0}"))
                               ((c-ovf  _h3 _b3) (%tcp-req port "POST" p "{\"tenant_domain\":4294967296}"))
                               ((c-ok   h-ok b-ok) (%tcp-req port "POST" p "{\"tenant_domain\":42}"))
                               ((c-get  _h5 _b5) (%tcp-req port "GET" p ""))
                               ((c-smug _h6 _b6) (%tcp-req port "POST" (string-append p "-evil") "{\"tenant_domain\":42}"))
                               ((c-ext  _h7 _b7) (%tcp-req port "POST" (string-append p "/extra") "{\"tenant_domain\":42}")))
                    (check c-miss => 403)
                    (check c-zero => 403)
                    (check c-ovf => 403)
                    (check c-ok => 200)
                    (check (and (%find-sub h-ok "text/event-stream" 0) #t) => #t)
                    ;; Bare +nan.0 & -inf.0 sanitized to null; quoted "+nan.0" kept bit-exact!
                    (check (and (%find-sub b-ok "\"score\":null" 0) #t) => #t)
                    (check (and (%find-sub b-ok "\"bound\":null" 0) #t) => #t)
                    (check (and (%find-sub b-ok "\"literal\":\"+nan.0\"" 0) #t) => #t)
                    (check c-get => 404)
                    (check c-smug => 404)
                    (check c-ext => 404)))
                '("/v1/emmu/sessions/resumable-wave/stream"
                  "/v1/emmu/sessions/resumable-wave/resume/stream"))
              ;; Telemetry GET & Operator Reaper POST (Audit F18 extended)
              (let-values (((ct-ok   _h1 _1) (%tcp-req port "GET" "/v1/emmu/sessions/streaming-fabric/telemetry" ""))
                           ((ct-post _h2 _2) (%tcp-req port "POST" "/v1/emmu/sessions/streaming-fabric/telemetry" "{}"))
                           ((ct-smug _h3 _3) (%tcp-req port "GET" "/v1/emmu/sessions/streaming-fabric/telemetry/x" ""))
                           ((cr-ok   _h4 _4) (%tcp-req port "POST" "/v1/emmu/sessions/streaming-fabric/reap" "{\"force_evict_count\":1}"))
                           ((cr-get  _h5 _5) (%tcp-req port "GET" "/v1/emmu/sessions/streaming-fabric/reap" ""))
                           ((cr-smug _h6 _6) (%tcp-req port "POST" "/v1/emmu/sessions/streaming-fabric/reap-evil" "{}")))
                (check ct-ok => 200)
                (check ct-post => 404)
                (check ct-smug => 404)
                (check cr-ok => 200)
                (check cr-get => 404)
                (check cr-smug => 404))
              ;; Note `unified-http-listener.ss` passes `sanitize-sse?: #f` and sanitizes SSE once at the listener layer;
              ;; verify `gw` recorded all 6 `F12` 403 blocks over TCP, plus direct gateway dispatch `F16` telemetry (+2).
              (let-values (((dc dct dbody)
                            (dispatch-unified-microkernel-serving-route
                              gw "POST" "/v1/emmu/sessions/resumable-wave/stream" "{\"tenant_domain\":42}")))
                (check dc => 200)
                (check dct => "text/event-stream")
                (check (and (%find-sub dbody "\"score\":null" 0) #t) => #t)
                (check (and (%find-sub dbody "\"bound\":null" 0) #t) => #t)
                (check (and (%find-sub dbody "\"literal\":\"+nan.0\"" 0) #t) => #t))
              (let ((gt (unified-serving-gateway-telemetry gw)))
                (check (hash-get gt "auth_403_blocked") => 6)
                (check (hash-get gt "sse_sanitized_tokens") => 2)))
            (stop-unified-serving-http-listener! srv)))))))
