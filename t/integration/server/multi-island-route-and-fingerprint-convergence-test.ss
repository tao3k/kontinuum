;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Loopback TCP & Policy E2E Verification for ADR-0135 (`REQ-CONV-1..5`):
;;;   - REQ-CONV-1: 38-entry 3-island manifest (7 + 23 + 8) incl. ADR-0132 & ADR-0133
;;;   - REQ-CONV-2: Island-3 probes/metrics (`GET /healthz`, `/readyz`, `/metrics`)
;;;                 + `REQ-IDWR-88..92` `/v1/8d/{packstore,diagnostics,admin}/*`
;;;                 with strict exact-match method guard (blocking F21 smuggling)
;;;   - REQ-CONV-3: Live Audit F20 fix on `POST /v1/8d/packstore/retract-lazy`
;;;                 (incl. `?query` smuggling) + Island-2 downstream HTTP 403 parity
;;;   - REQ-CONV-4: Native IEEE-754 `flonum->f32-bits` & zero-bignum split-limb
;;;                 `fnv64-f32vec-mix` bit-for-bit parity, 1-ULP sensitivity & speedup
;;;   - REQ-CONV-5: Unified `kontinuum mesh` CLI flag parity (11 flags) +
;;;                 permanent zero-digit repository modularity invariant gate

(import :std/test
        :std/misc/ports
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/runtime/residency/split-limb-seal-and-route-policy
        :tao3k/kontinuum/runtime/residency/multi-island-route-and-fingerprint-policy
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum)

(export multi-island-route-and-fingerprint-convergence-test)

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

(def (%tcp-roundtrip port method target (body ""))
  (let* ((body-bytes (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length body-bytes)) "\r\n"
                "Connection: close\r\n\r\n"
                body))
         (conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (let ((rb (string->bytes req)))
          (write-subu8vector rb 0 (u8vector-length rb) conn)
          (force-output conn))
        (let* ((raw (bytes->string (%read-u8-all conn)))
               (sep (let lp ((i 0) (n (string-length raw)))
                      (cond
                       ((> (+ i 4) n) #f)
                       ((string=? (substring raw i (+ i 4)) "\r\n\r\n") i)
                       (else (lp (+ i 1) n)))))
               (hdr (if sep (substring raw 0 sep) raw))
               (bdy (if sep (substring raw (+ sep 4) (string-length raw)) ""))
               (sp1 (let lp ((i 0))
                      (cond ((>= i (string-length hdr)) #f)
                            ((char=? (string-ref hdr i) #\space) i)
                            (else (lp (+ i 1))))))
               (code (if (and sp1 (<= (+ sp1 4) (string-length hdr)))
                       (or (string->number (substring hdr (+ sp1 1) (+ sp1 4))) 0)
                       0)))
          (values code hdr bdy)))
      (with-catch void (lambda () (close-port conn))))))

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0135" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0135" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((= nn 0) #t)
     ((> nn hn) #f)
     (else
      (let lp ((i 0))
        (cond
         ((> (+ i nn) hn) #f)
         ((string=? (substring hay i (+ i nn)) needle) #t)
         (else (lp (+ i 1)))))))))

;; Reference legacy bignum FNV-1a-64 + IEEE-754 single-precision bit reference
(def (%legacy-flonum->f32-bits v)
  (cond
   ((flnan? v) #x7FC00000)
   ((fl= v 0.0) (if (fl< (fl/ 1.0 v) 0.0) #x80000000 0))
   ((flinfinite? v) (if (fl< v 0.0) #xFF800000 #x7F800000))
   (else
    (let* ((neg? (fl< v 0.0))
           (av   (flabs v))
           (sbit (if neg? #x80000000 0))
           (e    (inexact->exact (flfloor (fl/ (fllog av) (fllog 2.0))))))
      (cond
       ((< e -126)
        (let ((frac (min #x7FFFFF (max 0 (inexact->exact (flround (fl* av (expt 2.0 149.0))))))))
          (bitwise-ior sbit frac)))
       ((> e 127)
        (bitwise-ior sbit #x7F800000))
       (else
        (let* ((mant (fl/ av (expt 2.0 (exact->inexact e))))
               (raw  (inexact->exact (flround (fl* (fl- mant 1.0) 8388608.0)))))
          (if (>= raw #x800000)
            (bitwise-ior sbit (arithmetic-shift (+ e 128) 23))
            (bitwise-ior sbit (arithmetic-shift (+ e 127) 23) (max 0 raw))))))))))

(def (%legacy-fnv64-f32vec-mix h0 vec)
  (let ((n (f32vector-length vec))
        (prime #x100000001B3)
        (mask  #xFFFFFFFFFFFFFFFF))
    (let lp ((i 0) (h h0))
      (if (fx>= i n)
        h
        (let* ((w  (%legacy-flonum->f32-bits (f32vector-ref vec i)))
               (h1 (bitwise-and (* (bitwise-xor h  (bitwise-and w #xFF)) prime) mask))
               (h2 (bitwise-and (* (bitwise-xor h1 (bitwise-and (arithmetic-shift w -8) #xFF)) prime) mask))
               (h3 (bitwise-and (* (bitwise-xor h2 (bitwise-and (arithmetic-shift w -16) #xFF)) prime) mask))
               (h4 (bitwise-and (* (bitwise-xor h3 (bitwise-and (arithmetic-shift w -24) #xFF)) prime) mask)))
          (lp (fx+ i 1) h4))))))

(def (%run-shell-trimmed cmd)
  (let* ((full (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
         (p (open-process (list path: "/bin/sh" arguments: (list "-c" full))))
         (out (read-all-as-string p)))
    (process-status p)
    (close-port p)
    (let ((n (string-length out)))
      (let lp ((k n))
        (if (and (> k 0)
                 (let ((c (string-ref out (- k 1))))
                   (or (char=? c #\newline) (char=? c #\return) (char=? c #\space))))
          (lp (- k 1))
          (substring out 0 k))))))

(def multi-island-route-and-fingerprint-convergence-test
  (test-suite "ADR-0135 Multi-Island Route Convergence, Audit F20 & Zero-Bignum Fingerprint"

    (test-case "REQ-CONV-1: Converged manifest parity & intra-island strict ordering"
      (let ((rep (verify-converged-manifest-invariants)))
        (check (hash-get rep "ok") => #t)
        (check (hash-get rep "disjoint") => #t)
        (check (hash-get rep "async_before_micro") => #t)
        (check (hash-get rep "healthz_before_health") => #t)
        (check (hash-get rep "island_one") => +conv-island-one-manifest-count+)
        (check (hash-get rep "island_two") => +conv-island-two-manifest-count+)
        (check (hash-get rep "island_three") => +conv-island-three-manifest-count+)
        (check (hash-get rep "total_manifest") => +conv-total-manifest-count+)
        (check (hash-get rep "island_two_tenant_post") => +conv-island-two-tenant-post-count+)
        (check (hash-get rep "island_two_reaper_post") => +conv-island-two-reaper-post-count+)
        (check (hash-get rep "island_two_get") => +conv-island-two-exact-get-count+)
        (check (hash-get rep "island_two_sse") => +conv-island-two-sse-stream-count+)
        (check (hash-get rep "island_three_emmu_post") => +conv-island-three-emmu-post-count+)
        (check (hash-get rep "island_three_prefix_post") => +conv-island-three-prefix-post-count+)
        (check (hash-get rep "island_three_prefix_get") => +conv-island-three-prefix-get-count+)
        (check (hash-get rep "island_three_live_total") => +conv-island-three-total-live-routes+))
      ;; Island-2 ADR-0132 & ADR-0133 allowlist + SSE classification
      (check (length (island-two-durable-checkpoint-routes)) => 4)
      (check (length (island-two-graceful-drain-routes)) => 4)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/durable-stream/start") => #t)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/durable-stream/resume") => #t)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/durable-stream/rehydrate") => #f)
      (check (island-two-route-sse-sanitized? "POST" "/v1/emmu/sessions/durable-stream/drain/begin") => #f)
      (for-each
        (lambda (p)
          (check (strict-island-two-route-allowed? "POST" p) => #t)
          (check (strict-island-two-route-allowed? "GET" p) => #f)
          (check (island-two-route-requires-tenant-seal? "POST" p) => #t))
        '("/v1/emmu/sessions/durable-stream/start"
          "/v1/emmu/sessions/durable-stream/resume"
          "/v1/emmu/sessions/durable-stream/rehydrate"
          "/v1/emmu/sessions/durable-stream/drain/begin"
          "/v1/emmu/sessions/durable-stream/drain/handoff"
          "/v1/emmu/sessions/durable-stream/drain/admit"))
      (check (strict-island-two-route-allowed? "GET" "/v1/emmu/sessions/durable-stream/telemetry") => #t)
      (check (strict-island-two-route-allowed? "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry") => #t)
      ;; Island-3 role classifier & query-aware F20 predicate
      (check (island-three-route-class "GET" "/healthz") => 'probe-get)
      (check (island-three-route-class "GET" "/readyz") => 'probe-get)
      (check (island-three-route-class "GET" "/metrics") => 'probe-get)
      (check (island-three-route-class "POST" "/healthz") => 'rejected)
      (check (island-three-route-class "GET" "/healthz/evil") => 'rejected)
      (check (island-three-route-class "POST" "/v1/8d/packstore/retract-lazy") => 'tenant-packstore-post)
      (check (island-three-route-class "POST" "/v1/8d/packstore/auto-compact") => 'operator-post)
      (check (island-three-route-class "POST" "/v1/8d/admin/reload-policy") => 'admin-bearer-post)
      (check (island-three-route-class "GET" "/v1/8d/admin/audit-tail") => 'admin-bearer-get)
      (check (island-three-route-class "GET" "/v1/8d/admin/audit-verify") => 'admin-bearer-get)
      (check (island-three-route-class "GET" "/v1/8d/diagnostics") => 'telemetry-get)
      (check (island-three-post-requires-tenant-seal? "POST" "/v1/8d/packstore/retract-lazy") => #t)
      (check (island-three-post-requires-tenant-seal? "POST" "/v1/8d/packstore/retract-lazy?bypass=1") => #t)
      (check (island-three-post-requires-tenant-seal? "POST" "/v1/8d/packstore/auto-compact") => #f)
      (check (island-three-post-requires-tenant-seal? "POST" "/v1/8d/admin/reload-policy") => #f))

    (test-case "REQ-CONV-2 & REQ-CONV-3: Live loopback TCP ADR-0132..0133, probes, Audit F20 & downstream 403"
      (let* ((env (%make-test-env))
             (wt  (new-async-microkernel-wave-table env))
             (emmu-disp
              (lambda (m p b)
                (cond
                 ((and (string=? m "POST")
                       (or (string=? p "/v1/emmu/sessions/durable-stream/start")
                           (string=? p "/v1/emmu/sessions/durable-stream/resume")))
                  (let ((j (tl-parse-json b)))
                    (if (and (hash-table? j) (equal? (hash-get j "tenant_domain") 999))
                      (values 403 "application/json"
                              (tl-to-json (hash ("ok" #f) ("error" "cross-tenant-resume-denied"))))
                      (values 200 "text/event-stream"
                              "data: {\"score\":+nan.0,\"bound\":-inf.0,\"literal\":\"+nan.0\"}\n\n"))))
                 (else
                  (values 200 "application/json"
                          (tl-to-json (hash ("ok" #t) ("island" "emmu") ("route" p))))))))
             (idwr-disp
              (lambda (m p _b)
                (if (string=? p "/metrics")
                  (values 200 "text/plain; version=0.0.4" "kontinuum_up 1\n")
                  (values 200 "application/json"
                          (tl-to-json (hash ("ok" #t) ("island" "idwr") ("method" m) ("route" p)))))))
             (gw  (new-unified-serving-gateway wt emmu-dispatcher: emmu-disp idwr-dispatcher: idwr-disp))
             (lst (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          ;; 1. Live `/v1/serving/route-manifest` reports 38 disjoint entries + both orderings
          (let-values (((c _h b) (%tcp-roundtrip port "GET" "/v1/serving/route-manifest")))
            (check c => 200)
            (let* ((j (tl-parse-json b))
                   (v (hash-get j "verification")))
              (check (hash-get v "disjoint") => #t)
              (check (hash-get v "async_before_micro") => #t)
              (check (hash-get v "healthz_before_health") => #t)
              (check (hash-get v "entry_count") => +conv-total-manifest-count+)))

          ;; 2. Island-2 ADR-0132 & ADR-0133 GET telemetry + POST F12 seal + wrong method 404
          (for-each
            (lambda (p)
              (let-values (((c _h _b) (%tcp-roundtrip port "GET" p))
                           ((cw _hw _bw) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":42}")))
                (check c => 200)
                (check cw => 404)))
            '("/v1/emmu/sessions/durable-stream/telemetry"
              "/v1/emmu/sessions/durable-stream/drain/telemetry"))

          (for-each
            (lambda (p)
              (let-values (((cm _hm _bm) (%tcp-roundtrip port "POST" p "{}"))
                           ((cz _hz _bz) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":0}"))
                           ((co _ho _bo) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":4294967296}"))
                           ((cg _hg _bg) (%tcp-roundtrip port "GET" p))
                           ((cs _hs _bs) (%tcp-roundtrip port "POST" (string-append p "-evil") "{\"tenant_domain\":42}"))
                           ((ck _hk _bk) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":42}")))
                (check cm => 403)
                (check cz => 403)
                (check co => 403)
                (check cg => 404)
                (check cs => 404)
                (check ck => 200)))
            '("/v1/emmu/sessions/durable-stream/rehydrate"
              "/v1/emmu/sessions/durable-stream/drain/begin"
              "/v1/emmu/sessions/durable-stream/drain/handoff"
              "/v1/emmu/sessions/durable-stream/drain/admit"))

          ;; 3. ADR-0132 SSE sanitization over live TCP (bare +nan.0/-inf.0 -> null, quoted "+nan.0" preserved)
          (for-each
            (lambda (p)
              (let-values (((cm _hm _bm) (%tcp-roundtrip port "POST" p "{}"))
                           ((ck _hk bk) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":42}")))
                (check cm => 403)
                (check ck => 200)
                (check (%str-contains? bk "\"score\":null") => #t)
                (check (%str-contains? bk "\"bound\":null") => #t)
                (check (%str-contains? bk "\"literal\":\"+nan.0\"") => #t)))
            '("/v1/emmu/sessions/durable-stream/start"
              "/v1/emmu/sessions/durable-stream/resume"))

          ;; 4. Downstream HTTP 403 on Island-2 POST bumps auth_403_blocked WITHOUT double-counting total_requests
          (let* ((before (unified-serving-gateway-telemetry gw))
                 (tot0   (hash-get before "total_requests"))
                 (a0     (hash-get before "auth_403_blocked"))
                 (e0     (hash-get before "emmu_hits")))
            (let-values (((cd _hd _bd)
                          (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/resume"
                                          "{\"tenant_domain\":999}")))
              (check cd => 403))
            (let ((after (unified-serving-gateway-telemetry gw)))
              (check (hash-get after "total_requests") => (+ tot0 1))
              (check (hash-get after "emmu_hits") => (+ e0 1))
              (check (hash-get after "auth_403_blocked") => (+ a0 1))))

          ;; 5. Direct gateway call exercises gateway-level F16 SSE sanitizer counter
          (let-values (((c ct body)
                        (dispatch-unified-microkernel-serving-route
                          gw "POST" "/v1/emmu/sessions/durable-stream/start"
                          "{\"tenant_domain\":42}")))
            (check c => 200)
            (check ct => "text/event-stream")
            (check (%str-contains? body "\"score\":null") => #t)
            (check (%str-contains? body "\"bound\":null") => #t)
            (check (%str-contains? body "\"literal\":\"+nan.0\"") => #t)
            (check (>= (hash-get (unified-serving-gateway-telemetry gw) "sse_sanitized_tokens") 2) => #t))

          ;; 6. Island-3 probes & metrics (`GET /healthz`, `/readyz`, `/metrics`) + smuggling/method 404
          (for-each
            (lambda (p)
              (let-values (((cg _hg _bg) (%tcp-roundtrip port "GET" p))
                           ((cp _hp _bp) (%tcp-roundtrip port "POST" p "{}"))
                           ((cd _hd _bd) (%tcp-roundtrip port "DELETE" p))
                           ((cs1 _h1 _b1) (%tcp-roundtrip port "GET" (string-append p "/evil")))
                           ((cs2 _h2 _b2) (%tcp-roundtrip port "GET" (string-append p "-evil"))))
                (check cg => 200)
                (check cp => 404)
                (check cd => 404)
                (check cs1 => 404)
                (check cs2 => 404)))
            '("/healthz" "/readyz" "/metrics" "/health" "/v1/models"))

          ;; 7. Live Audit F20 fix: `POST /v1/8d/packstore/retract-lazy` (+ `?query` smuggling!)
          (for-each
            (lambda (target)
              (let-values (((cm _hm bm) (%tcp-roundtrip port "POST" target "{}"))
                           ((cz _hz _bz) (%tcp-roundtrip port "POST" target "{\"tenant_domain\":0}"))
                           ((cn _hn _bn) (%tcp-roundtrip port "POST" target "{\"tenant_domain\":-7}"))
                           ((co _ho _bo) (%tcp-roundtrip port "POST" target "{\"tenant_domain\":4294967296}"))
                           ((ck _hk _bk) (%tcp-roundtrip port "POST" target "{\"tenant_domain\":77}")))
                (check cm => 403)
                (check (%str-contains? bm "adr-0126-f12-no-default-1001") => #t)
                (check cz => 403)
                (check cn => 403)
                (check co => 403)
                (check ck => 200)))
            '("/v1/8d/packstore/retract-lazy"
              "/v1/8d/packstore/retract-lazy?bypass=1"))
          (let-values (((cs _hs _bs)
                        (%tcp-roundtrip port "POST" "/v1/8d/packstore/retract-lazy-evil"
                                        "{\"tenant_domain\":77}")))
            (check cs => 404))

          ;; 8. Operator / admin / diagnostics `REQ-IDWR-88..92` routes pass cleanly + reject wrong method
          (for-each
            (lambda (p)
              (let-values (((cp _hp _bp) (%tcp-roundtrip port "POST" p "{}"))
                           ((cg _hg _bg) (%tcp-roundtrip port "GET" p))
                           ((cs _hs _bs) (%tcp-roundtrip port "POST" (string-append p "-evil") "{}")))
                (check cp => 200)
                (check cg => 404)
                (check cs => 404)))
            '("/v1/8d/packstore/auto-compact"
              "/v1/8d/admin/reload-policy"))
          (for-each
            (lambda (p)
              (let-values (((cg _hg _bg) (%tcp-roundtrip port "GET" p))
                           ((cp _hp _bp) (%tcp-roundtrip port "POST" p "{}"))
                           ((cs _hs _bs) (%tcp-roundtrip port "GET" (string-append p "-evil"))))
                (check cg => 200)
                (check cp => 404)
                (check cs => 404)))
            '("/v1/8d/diagnostics"
              "/v1/8d/admin/audit-tail"
              "/v1/8d/admin/audit-verify"))
          (let-values (((cgq _hgq _bgq) (%tcp-roundtrip port "GET" "/v1/8d/admin/audit-tail?limit=25"))
                       ((cpq _hpq _bpq) (%tcp-roundtrip port "POST" "/v1/8d/admin/audit-tail?limit=25" "{}")))
            (check cgq => 200)
            (check cpq => 404))
          (finally (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-CONV-4: Native IEEE-754 flonum->f32-bits & split-limb fnv64-f32vec-mix parity + speedup"
      ;; Exact IEEE-754 edge words
      (check (flonum->f32-bits 0.0) => 0)
      (check (flonum->f32-bits -0.0) => #x80000000)
      (check (flonum->f32-bits +inf.0) => #x7F800000)
      (check (flonum->f32-bits -inf.0) => #xFF800000)
      (check (flonum->f32-bits +nan.0) => #x7FC00000)
      (check (flonum->f32-bits -nan.0) => #x7FC00000)
      (check (flonum->f32-bits 1.0) => #x3F800000)
      (check (flonum->f32-bits -2.0) => #xC0000000)
      (check (flonum->f32-bits 1.5) => #x3FC00000)
      (check (flonum->f32-bits (expt 2.0 -149.0)) => 1)
      (check (flonum->f32-bits (expt 2.0 -126.0)) => #x00800000)
      ;; Bit-for-bit parity against legacy bignum reference on f32vector (all values exact in binary32)
      (let* ((n 1024)
             (v (make-f32vector n 0.0)))
        (let lp ((i 0))
          (when (< i n)
            (f32vector-set! v i
              (cond
               ((= i 0) 0.0)
               ((= i 1) -0.0)
               ((= i 2) +nan.0)
               ((= i 3) +inf.0)
               ((= i 4) -inf.0)
               ((= i 5) (expt 2.0 -149.0))
               (else (exact->inexact (* (if (odd? i) -1 1) (/ (+ i 13) 128.0))))))
            (lp (+ i 1))))
        (for-each
          (lambda (seed)
            (check (fnv64-f32vec-mix seed v) => (%legacy-fnv64-f32vec-mix seed v)))
          '(#xCBF29CE484222325 0 #xFFFFFFFFFFFFFFFF #x0123456789ABCDEF))
        ;; 1-ULP sensitivity check
        (let* ((h-orig (fnv64-f32vec-mix #xCBF29CE484222325 v))
               (v2 (f32vector-copy v)))
          (f32vector-set! v2 100 (+ (f32vector-ref v2 100) (expt 2.0 -20.0)))
          (check (not (= h-orig (fnv64-f32vec-mix #xCBF29CE484222325 v2))) => #t))
        ;; Allocation accounting summary
        (let ((sav (summarize-fingerprint-propagation-savings n 7)))
          (check (hash-get sav "legacy_loop_bignums") => (* 12 n))
          (check (hash-get sav "split_limb_loop_bignums") => 0)
          (check (hash-get sav "legacy_transcendentals_per_vec") => (* 2 n))
          (check (hash-get sav "split_limb_transcendentals") => 0)
          (check (hash-get sav "shared_callers") => 7))
        ;; Measured wall-time comparison (100 iterations x 1024 floats)
        (let* ((iters 100)
               (t0 (time->seconds (current-time)))
               (_r1 (let lp ((k 0) (acc 0))
                      (if (= k iters) acc
                        (lp (+ k 1) (%legacy-fnv64-f32vec-mix #xCBF29CE484222325 v)))))
               (t1 (time->seconds (current-time)))
               (_r2 (let lp ((k 0) (acc 0))
                      (if (= k iters) acc
                        (lp (+ k 1) (fnv64-f32vec-mix #xCBF29CE484222325 v)))))
               (t2 (time->seconds (current-time)))
               (leg-ms (* 1000.0 (/ (- t1 t0) iters)))
               (new-ms (* 1000.0 (/ (- t2 t1) iters)))
               (spd (if (> new-ms 0.0) (/ leg-ms new-ms) 0.0)))
          (displayln "ADR-0135-FINGERPRINT-BENCH | n=1024 | legacy_ms=" leg-ms
                     " | split_limb_ms=" new-ms " | speedup_x=" spd)
          (check (< new-ms leg-ms) => #t))))

    (test-case "REQ-CONV-5: Unified kontinuum mesh CLI flags & permanent zero-digit modularity gate"
      (let ((usage (kontinuum-usage-string)))
        (check (mesh-usage-flags-complete? usage) => #t))
      (let-values (((mode rest)
                    (parse-kontinuum-cli-command
                      '("mesh" "--port" "19480" "--auto-rehydrate"
                        "--auto-compact-retracted-threshold" "64"
                        "--max-clusters-per-tenant" "8"
                        "--tenant-policy-file" "/tmp/policy.json"
                        "--audit-log-path" "/tmp/audit.jsonl"
                        "--audit-max-bytes" "1048576"))))
        (check mode => 'mesh)
        (check (length rest) => 13))
      ;; Live repository zero-digit & single-binary modularity gate
      (let* ((exec-digits (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss . compiler kernel models profiles reasoning runtime scenarios server; fd -e ss -d 1 . csrc; } | { grep -E '[0-9]' || true; } | wc -l")))
             (top-srv-ss  (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss -d 1 . server || true; } | wc -l")))
             (top-bin     (string->number
                            (%run-shell-trimmed "test -d bin && echo 1 || echo 0")))
             (exe-slots   (string->number
                            (%run-shell-trimmed
                              "{ rg -n '\\(exe:' server/*/build.ss || true; } | wc -l")))
             (rt-srv      (string->number
                            (%run-shell-trimmed
                              "{ rg -n 'tao3k/kontinuum/server' runtime/ || true; } | wc -l")))
             (max-loc     (string->number
                            (%run-shell-trimmed
                              "fd -e ss . server -X wc -l | awk '$2 != \"total\" {print $1}' | sort -rn | head -n 1"))))
        (displayln "ADR-0135-MODULARITY-GATE | exec_digits=" exec-digits
                   " | top_srv_ss=" top-srv-ss " | top_bin=" top-bin
                   " | exe_slots=" exe-slots " | rt_srv=" rt-srv
                   " | max_server_loc=" max-loc)
        (check (structural-zero-digit-hygiene-ok?
                 exec-digits top-srv-ss top-bin exe-slots rt-srv max-loc 0)
               => #t)))))
