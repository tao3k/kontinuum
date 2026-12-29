;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware E2E, Red-Team, 8-Thread Actor-Fanout Byte-Budget Stress &
;;; Permanent Zero-Digit Yuanxu Modularity Contract Test (`ADR-0128`, `REQ-GOV-1..5`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-sync
        :tao3k/kontinuum/runtime/residency/dram-tier-cascade-coordinator
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/bank
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/governor
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/lease/ledger
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/abi
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/grammar-frontends
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export head-bank-budget-and-modularity-test)

(def (%str-find hay needle (start 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx= nn 0)
      start
      (let lp ((i start))
        (cond
         ((fx> (fx+ i nn) hn) #f)
         ((string=? (substring hay i (fx+ i nn)) needle) i)
         (else (lp (fx+ i 1))))))))

(def (%str-trim-left s)
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (and (fx< i n)
               (let ((c (string-ref s i)))
                 (or (char=? c #\space) (char=? c #\tab))))
        (lp (fx+ i 1))
        (substring s i n)))))

(def (%read-port-bytes-as-string p)
  (let ((buf (make-u8vector 4096 0)))
    (let lp ((chunks '()))
      (let ((k (read-subu8vector buf 0 4096 p)))
        (if (or (not (integer? k)) (fx<= k 0))
          (bytes->string (apply u8vector-append (reverse chunks)))
          (lp (cons (subu8vector buf 0 k) chunks)))))))

(def (%parse-status-code stline)
  (let ((sp1 (%str-find stline " " 0)))
    (if (not sp1)
      0
      (let* ((s (fx+ sp1 1))
             (sp2 (or (%str-find stline " " s) (string-length stline))))
        (or (string->number (substring stline s sp2)) 0)))))

(def (%tcp-http-roundtrip port method target (body ""))
  (let* ((body-bytes (string->bytes body))
         (req-str (string-append
                    method " " target " HTTP/1.1\r\n"
                    "Host: 127.0.0.1\r\n"
                    "Connection: close\r\n"
                    (if (fx> (u8vector-length body-bytes) 0)
                      (string-append "Content-Type: application/json\r\n"
                                     "Content-Length: " (number->string (u8vector-length body-bytes)) "\r\n")
                      "")
                    "\r\n"))
         (req-bytes (string->bytes req-str))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector req-bytes 0 (u8vector-length req-bytes) p)
      (when (fx> (u8vector-length body-bytes) 0)
        (write-subu8vector body-bytes 0 (u8vector-length body-bytes) p))
      (force-output p)
      (let* ((raw (%read-port-bytes-as-string p))
             (sep (%str-find raw "\r\n\r\n" 0)))
        (if (not sep)
          (values 0 raw)
          (let* ((hdr (substring raw 0 sep))
                 (resp-body (substring raw (fx+ sep 4) (string-length raw)))
                 (eol (or (%str-find hdr "\r\n" 0) (string-length hdr)))
                 (stline (substring hdr 0 eol)))
            (values (%parse-status-code stline) resp-body))))
      (finally (close-port p)))))

(def (%make-test-gateway idwr-disp)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-gov" "src-model"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-gov" "src-model" "dst-model" cbank coord tbl)))
        (let ((wt (new-async-microkernel-wave-table env)))
          (new-unified-serving-gateway wt idwr-dispatcher: idwr-disp))))))

(def (%count-lines path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (let ((ln (read-line p)))
          (if (eof-object? ln) n (lp (fx+ n 1))))))))

(def (%str-has-pfx? pfx s)
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (string=? (substring s 0 pn) pfx))))

(def (%str-has-sfx? sfx s)
  (let ((sn (string-length sfx))
        (n  (string-length s)))
    (and (fx>= n sn)
         (string=? (substring s (fx- n sn) n) sfx))))

(def (%scan-stale-flat-imports-in-file path valid-subpkgs)
  (let ((needle ":tao3k/kontinuum/server/")
        (nlen 24))
    (call-with-input-file path
      (lambda (p)
        (let lp ((hits 0))
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              hits
              (let ((trimmed (%str-trim-left ln)))
                (if (and (fx> (string-length trimmed) 0)
                         (char=? (string-ref trimmed 0) #\;))
                  (lp hits)
                  (let flp ((pos 0) (acc hits))
                    (let ((idx (%str-find ln needle pos)))
                      (if (not idx)
                        (lp acc)
                        (let* ((s (fx+ idx nlen))
                               (len (string-length ln))
                               (e (let elp ((j s))
                                    (if (or (fx>= j len)
                                            (let ((ch (string-ref ln j)))
                                              (or (char=? ch #\/) (char=? ch #\space)
                                                  (char=? ch #\)) (char=? ch #\")
                                                  (char=? ch #\') (char=? ch #\tab))))
                                      j
                                      (elp (fx+ j 1)))))
                               (seg (substring ln s e)))
                          (if (member seg valid-subpkgs)
                            (flp e acc)
                            (flp e (fx+ acc 1))))))))))))))))

(def head-bank-budget-and-modularity-test
  (test-suite "ADR-0128 Byte-Budgeted UMA Head Bank, Cross-Island Route Seal & Modularity"

    (test-case "REQ-GOV-1: Pure exact byte estimates, UMA clamping, and multi-victim LRU planning"
      (check (estimate-head-handle-total-bytes 32768 256 4 64) => 6889472)
      (check (estimate-head-handle-total-bytes 65536 256 4 64) => 13770752)
      (check (> (estimate-head-handle-total-bytes 65536 256 4 64)
                (estimate-head-handle-total-bytes 32768 256 4 64)) => #t)
      ;; Live UMA probe OK: clamp to static cap when plenty available
      (check (compute-effective-byte-budget 33554432 4294967296 2500 536870912 #t
                                            fallback-bytes: 16777216) => 33554432)
      ;; Tight UMA headroom: floor((600000000 - 536870912) * 2500 / 10000) = 15782272
      (check (compute-effective-byte-budget 33554432 600000000 2500 536870912 #t
                                            fallback-bytes: 16777216) => 15782272)
      ;; Below reserve -> 0 (fail-closed)
      (check (compute-effective-byte-budget 33554432 400000000 2500 536870912 #t
                                            fallback-bytes: 16777216) => 0)
      ;; Probe failure -> min(static, fallback)
      (check (compute-effective-byte-budget 33554432 4294967296 2500 536870912 #f
                                            fallback-bytes: 16777216) => 16777216)
      ;; Multi-victim LRU: evict oldest 2 idle (idx 2 ts=10, idx 0 ts=20) to fit 6 into cap 8
      (let-values (((st dst victims freed)
                    (plan-multi-lru-byte-eviction
                      '((0 idle 20 3) (1 empty 0 0) (2 idle 10 3) (3 active 30 2))
                      6 8)))
        (check st => 'ok)
        (check dst => 1)
        (check victims => '(2 0))
        (check freed => 6))
      ;; Active bytes + needed > budget -> fail-closed 'over-budget-active
      (let-values (((st _d _v _f)
                    (plan-multi-lru-byte-eviction
                      '((0 active 10 5) (1 idle 5 2) (2 empty 0 0))
                      4 8)))
        (check st => 'over-budget-active))
      ;; Single request > budget -> 'over-budget-single
      (let-values (((st _d _v _f)
                    (plan-multi-lru-byte-eviction '((0 empty 0 0)) 9 8)))
        (check st => 'over-budget-single)))

    (test-case "REQ-GOV-1: Multi-victim eviction, dynamic UMA shrinkage & active trim (mock handles)"
      (let* ((clk (box 100))
             (next-h (box 1))
             (closed-hs (box '()))
             (uma-mib (box 8192))
             (uma-ok? (box #t))
             (b32 (estimate-head-handle-total-bytes 32768 256 2 32))
             (b64 (estimate-head-handle-total-bytes 65536 256 2 32))
             ;; Static budget fits TWO 32k heads (2 * b32) OR ONE 64k head (b64), NOT 32k + 64k!
             (cap (+ (* 2 b32) 1024))
             (bk (new-i8mm-head-bank
                   max-slots: 4 idle-ttl-ms: 60000
                   open-fn: (lambda (_v _h _mr _mc)
                              (let ((id (unbox next-h)))
                                (set-box! next-h (fx+ id 1))
                                id))
                   close-fn: (lambda (h) (set-box! closed-hs (cons h (unbox closed-hs))))
                   clock-fn: (lambda ()
                               (let ((t (unbox clk)))
                                 (set-box! clk (fx+ t 10))
                                 t))))
             (gov (new-head-bank-governor
                    bank: bk
                    static-max-bytes: cap
                    fallback-bytes: b32
                    headroom-bps: 5000
                    min-reserve-bytes: 0
                    uma-probe-fn: (lambda ()
                                    (list (cons 'ok? (unbox uma-ok?))
                                          (cons 'live-avail-mib (unbox uma-mib))
                                          (cons 'total-ram-mib 32768)
                                          (cons 'os-pressure-level 0))))))
        ;; Admit two 32k heads (different tenants) and release both to idle
        (let-values (((ok1 _c1 l1) (head-bank-governor-acquire! gov 1 32768 256 2 32))
                     ((ok2 _c2 l2) (head-bank-governor-acquire! gov 2 32768 256 2 32)))
          (check ok1 => #t) (check ok2 => #t)
          ;; While both 32k heads are ACTIVE, a 64k head must fail closed with 503
          (let-values (((ok3 c3 _e3) (head-bank-governor-acquire! gov 3 65536 256 2 32)))
            (check ok3 => #f) (check c3 => 503))
          (check (head-bank-governor-release! gov l1) => #t)
          (check (head-bank-governor-release! gov l2) => #t))
        ;; Now admit ONE 64k head: MUST atomically evict BOTH 32k idle heads outside mutex!
        (let-values (((ok4 c4 l4) (head-bank-governor-acquire! gov 3 65536 256 2 32)))
          (check ok4 => #t) (check c4 => 200)
          (check (length (unbox closed-hs)) => 2)
          (let ((tel (head-bank-governor-telemetry gov)))
            (check (hash-get tel "active_bytes") => b64)
            (check (hash-get tel "idle_bytes") => 0)
            (check (hash-get tel "byte_conservation_ok") => #t))
          ;; Simulate UMA probe fault (fallback = b32 < b64): active l4 stays safe, trim touches 0
          (set-box! uma-ok? #f)
          (let-values (((tn _fb _tb) (head-bank-governor-trim! gov)))
            (check tn => 0))
          ;; Release l4 to idle, then trim under shrunk fallback budget -> closes l4!
          (check (head-bank-governor-release! gov l4) => #t)
          (let-values (((tn2 fb2 _tb2) (head-bank-governor-trim! gov)))
            (check tn2 => 1)
            (check fb2 => b64)))
        (head-bank-governor-drain! gov)
        (let ((st (i8mm-head-bank-telemetry bk)))
          (check (hash-get st "opened") => 3)
          (check (hash-get st "closed") => 3)
          (check (hash-get st "leaked_handles") => 0)
          (check (hash-get st "conservation_ok") => #t))))

    (test-case "REQ-GOV-1: 8-thread Actor-Fanout byte-budget contention (zero overshoot, zero leaks)"
      (let* ((b2k (estimate-head-handle-total-bytes 2048 256 2 16))
             (cap (* 2 b2k)) ;; strictly at most 2 handles committed (active+opening+idle)
             (next-h (make-atomic-fxbox 1))
             (overshoots (make-atomic-fxbox 0))
             (live-now (make-atomic-fxbox 0))
             (bk (new-i8mm-head-bank
                   max-slots: 4 idle-ttl-ms: 60000
                   open-fn: (lambda (_v _h _mr _mc)
                              (let ((cur (fx+ (atomic-fxbox-fetch-add! live-now 1 (memory-order relaxed)) 1)))
                                (when (fx> cur 2)
                                  (atomic-fxbox-fetch-add! overshoots 1 (memory-order relaxed)))
                                (thread-yield!)
                                (atomic-fxbox-fetch-add! next-h 1 (memory-order relaxed))))
                   close-fn: (lambda (_h)
                               (atomic-fxbox-fetch-add! live-now -1 (memory-order relaxed)))))
             (gov (new-head-bank-governor
                    bank: bk static-max-bytes: cap fallback-bytes: cap
                    uma-probe-fn: (lambda ()
                                    (list (cons 'ok? #t) (cons 'live-avail-mib 16384)
                                          (cons 'total-ram-mib 32768) (cons 'os-pressure-level 0)))))
             (threads
               (map (lambda (tid)
                      (spawn
                        (lambda ()
                          (let lp ((k 0))
                            (when (fx< k 16)
                              (let ((ten (fx+ 1 (modulo (fx+ tid k) 4))))
                                (let-values (((ok? code lease-or-err)
                                              (head-bank-governor-acquire! gov ten 2048 256 2 16)))
                                  (when ok?
                                    (thread-yield!)
                                    (head-bank-governor-release! gov lease-or-err))))
                              (lp (fx+ k 1)))))))
                    '(0 1 2 3 4 5 6 7))))
        (for-each thread-join! threads)
        (head-bank-governor-drain! gov)
        (let ((tel (head-bank-governor-telemetry gov))
              (bt  (i8mm-head-bank-telemetry bk)))
          (check (atomic-fxbox-ref overshoots (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref live-now (memory-order acquire)) => 0)
          (check (<= (hash-get tel "peak_committed_bytes") cap) => #t)
          (check (hash-get bt "leaked_handles") => 0)
          (check (hash-get bt "conservation_ok") => #t))))

    (test-case "REQ-GOV-2 & F17-new: 17-entry manifest, 14-route REQ-IDWR-73..80 seal & live TCP query propagation"
      ;; 17 disjoint manifest entries
      (let ((disj (verify-route-islands-disjoint)))
        (check (hash-get disj "disjoint") => #t)
        (check (hash-get disj "collision_count") => 0)
        (check (hash-get disj "async_before_micro") => #t)
        (check (hash-get disj "entry_count") => (length (serving-route-manifest))))
      (check (length (strict-island-three-post-routes)) => 20)
      (check (length (strict-idwr-emmu-exact-routes)) => 17)
      ;; Live loopback TCP test
      (let* ((idwr-seen (box '()))
             (idwr-disp (lambda (m p b)
                          (set-box! idwr-seen (cons (list m p b) (unbox idwr-seen)))
                          (values 200 "application/json"
                                  (tl-to-json (hash ("ok" #t) ("route" p) ("method" m))))))
             (gw  (%make-test-gateway idwr-disp))
             (gov (new-head-bank-governor max-slots: 2 static-max-bytes: 33554432))
             (lst (start-unified-serving-http-listener! gw budget-governor: gov port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          ;; All 5 new REQ-IDWR-76..80 routes: missing/0 tenant -> 403 fail-closed (closes F12-ext2!)
          (for-each
            (lambda (rt)
              (let-values (((c-miss _bm) (%tcp-http-roundtrip port "POST" rt "{}"))
                           ((c-zero _bz) (%tcp-http-roundtrip port "POST" rt "{\"tenant_domain\":0}"))
                           ((c-ok   bok) (%tcp-http-roundtrip port "POST" rt "{\"tenant_domain\":77}"))
                           ((c-smug _bs) (%tcp-http-roundtrip port "POST" (string-append rt "-evil") "{\"tenant_domain\":77}"))
                           ((c-get  _bg) (%tcp-http-roundtrip port "GET" rt "")))
                (check c-miss => 403)
                (check c-zero => 403)
                (check c-ok   => 200)
                (check (hash-get (tl-parse-json bok) "route") => rt)
                (check c-smug => 404)
                (check c-get  => 404)))
            '("/v1/8d/emmu/wormhole-route"
              "/v1/8d/emmu/predictive-prefetch"
              "/v1/8d/emmu/universal-transfer"
              "/v1/mesh/emmu/cross-model-transfer"
              "/v1/mesh/emmu/cluster-transfer"))
          ;; GET /v1/8d/telemetry exact vs suffix smuggling & wrong method
          (let-values (((ct1 _b1) (%tcp-http-roundtrip port "GET" "/v1/8d/telemetry"))
                       ((ct2 _b2) (%tcp-http-roundtrip port "GET" "/v1/8d/telemetry-evil"))
                       ((ct3 _b3) (%tcp-http-roundtrip port "POST" "/v1/8d/telemetry" "{}")))
            (check ct1 => 200) (check ct2 => 404) (check ct3 => 404))
          ;; F17-new & F13-new: query propagation on GET /v1/emmu/sessions/telemetry?tenant_domain=...
          (let-values (((ce-ok b-ok)   (%tcp-http-roundtrip port "GET" "/v1/emmu/sessions/telemetry?tenant_domain=7"))
                       ((ce-403 _b403) (%tcp-http-roundtrip port "GET" "/v1/emmu/sessions/telemetry?tenant_domain=0"))
                       ((ce-404 _b404) (%tcp-http-roundtrip port "GET" "/v1/emmu/sessions/telemetry-evil")))
            (check ce-ok  => 200)
            (check (hash-table? (tl-parse-json b-ok)) => #t)
            (check ce-403 => 403)
            (check ce-404 => 404))
          ;; New budget / trim / emmu-caps endpoints (`REQ-GOV-1,3`)
          (let-values (((cb bb) (%tcp-http-roundtrip port "GET" "/v1/serving/head-bank/budget"))
                       ((ct bt) (%tcp-http-roundtrip port "POST" "/v1/serving/head-bank/trim" "{}"))
                       ((cc bc) (%tcp-http-roundtrip port "GET" "/v1/serving/emmu-caps")))
            (check cb => 200)
            (check (hash-get (tl-parse-json bb) "byte_conservation_ok") => #t)
            (check ct => 200)
            (check (hash-get (tl-parse-json bt) "trimmed_slots") => 0)
            (check cc => 200)
            (let ((jc (tl-parse-json bc)))
              (check (hash-get jc "all_fixnum_typed") => #t)
              (check (hash-get jc "uma_probe_ok") => #t)
              (check (> (hash-get jc "uma_avail_mb") 0) => #t)))
          ;; Live ADR-0116 host UMA headroom route over TCP
          (let-values (((cu bu) (%tcp-http-roundtrip port "GET" "/v1/emmu/host/uma-headroom")))
            (check cu => 200)
            (check (hash-table? (tl-parse-json bu)) => #t))
          (finally
            (stop-unified-serving-http-listener! lst drain-bank?: #t)))))

    (test-case "REQ-GOV-4: Permanent Zero-Digit Yuanxu server/ Modularity Contract (0 root *.ss)"
      (let* ((root "server")
             (entries (directory-files root))
             (root-ss-files '())
             (subpkgs '())
             (incomplete 0)
             (digit-files '())
             (stale-imports 0)
             (max-loc 0))
        (for-each
          (lambda (name)
            (let ((p (path-expand name root)))
              (cond
               ((eq? (file-info-type (file-info p)) 'directory)
                (unless (char=? (string-ref name 0) #\.)
                  (set! subpkgs (cons name subpkgs))))
               ((%str-has-sfx? ".ss" name)
                (set! root-ss-files (cons p root-ss-files))
                (when (filename-has-ascii-digit? name)
                  (set! digit-files (cons p digit-files)))
                (set! max-loc (max max-loc (%count-lines p)))))))
          entries)
        (for-each
          (lambda (sp)
            (let* ((sp-dir (path-expand sp root))
                   (files (directory-files sp-dir)))
              (unless (subpackage-descriptor-complete? files)
                (set! incomplete (fx+ incomplete 1)))
              (let walk ((dir sp-dir))
                (for-each
                  (lambda (fn)
                    (unless (char=? (string-ref fn 0) #\.)
                      (let ((fp (path-expand fn dir)))
                        (cond
                         ((eq? (file-info-type (file-info fp)) 'directory)
                          (walk fp))
                         ((%str-has-sfx? ".ss" fn)
                          (when (filename-has-ascii-digit? fn)
                            (set! digit-files (cons fp digit-files)))
                          (set! max-loc (max max-loc (%count-lines fp)))
                          (set! stale-imports
                            (fx+ stale-imports
                                 (%scan-stale-flat-imports-in-file fp subpkgs))))))))
                  (directory-files dir)))))
          subpkgs)
        (let* ((bin-exists? (file-exists? "bin"))
               (res (evaluate-server-modularity-contract
                      (length root-ss-files) (length subpkgs) incomplete
                      (length digit-files) stale-imports max-loc
                      top-level-bin-exists?: bin-exists?)))
          (displayln "PHASE81_MODULARITY_AUDIT subpkgs=" (length subpkgs)
                     " root_ss_files=" (length root-ss-files)
                     " top_level_bin=" bin-exists?
                     " incomplete=" incomplete " digit_files=" (length digit-files)
                     " stale_imports=" stale-imports " max_loc=" max-loc)
          (check bin-exists? => #f)
          (check (file-exists? "server/http-plane/kontinuum-serve.ss") => #t)
          (check root-ss-files => '())
          (check digit-files => '())
          (check (hash-get res "ok") => #t))))

    (test-case "REQ-GOV-5: Live Apple Silicon ARM64 I8MM large-vocab (32768 & 65536) cold-vs-warm amortization"
      (let ((r32 (benchmark-resident-subspace-head-amortization! 32768 256 warm-iters: 5))
            (r64 (benchmark-resident-subspace-head-amortization! 65536 256 warm-iters: 5)))
        (displayln "PHASE81_AMORT_32K cold_ms=" (hash-get r32 "cold_ms")
                   " warm_avg_ms=" (hash-get r32 "warm_avg_ms")
                   " speedup_x=" (hash-get r32 "speedup_x")
                   " bytes=" (hash-get r32 "handle_total_bytes")
                   " top1=" (hash-get r32 "top1_id"))
        (displayln "PHASE81_AMORT_64K cold_ms=" (hash-get r64 "cold_ms")
                   " warm_avg_ms=" (hash-get r64 "warm_avg_ms")
                   " speedup_x=" (hash-get r64 "speedup_x")
                   " bytes=" (hash-get r64 "handle_total_bytes")
                   " top1=" (hash-get r64 "top1_id"))
        (check (hash-get r32 "ok") => #t)
        (check (integer? (hash-get r32 "top1_id")) => #t)
        (check (hash-get r32 "top1_deterministic") => #t)
        (check (hash-get r32 "opened") => 1)
        (check (hash-get r32 "hits") => 5)
        (check (hash-get r32 "leaked_handles") => 0)
        (check (hash-get r64 "ok") => #t)
        (check (integer? (hash-get r64 "top1_id")) => #t)
        (check (hash-get r64 "top1_deterministic") => #t)
        (check (hash-get r64 "opened") => 1)
        (check (hash-get r64 "hits") => 5)
        (check (hash-get r64 "leaked_handles") => 0)))

    (test-case "Red-team Wave C5b: head-bank close fault, shadow-anchor child teardown isolation, and eager POO materialization"
      ;; 1. Faulting close-fn in subspace-head-bank increments close fault counter without breaking drain.
      (reset-subspace-head-bank-close-fault-count!)
      (let* ((next-h (make-atomic-fxbox 100))
             (bk (new-i8mm-head-bank
                   max-slots: 2
                   open-fn: (lambda (_v _hd _mr _mc)
                              (atomic-fxbox-fetch-add! next-h 1 (memory-order relaxed)))
                   close-fn: (lambda (_h) (error "injected close-fn fault")))))
        (let-values (((ok? code lease) (i8mm-head-bank-acquire! bk 77 1024 256 2 8)))
          (check ok? => #t)
          (check code => 200)
          (check (i8mm-head-bank-release! bk lease) => #t))
        (i8mm-head-bank-drain! bk)
        (check (subspace-head-bank-close-fault-count) => 1))
      ;; 2. Faulting tier-cascade .close! inside shadow-anchor still closes comp-fabric and accounts +1 fault.
      (reset-metal-shadow-anchor-teardown-fault-count!)
      (let* ((comp-closed (make-atomic-fxbox 0))
             (bad-tc (.o .close!: (lambda () (error "injected tier-cascade close fault"))))
             (ok-cf  (.o .close!: (lambda () (atomic-fxbox-fetch-add! comp-closed 1 (memory-order relaxed)) (void))))
             (sa     (make-metal-shadow-anchor-coordinator floor-budget-bytes: (* 2 1048576)))
             (sa-red (.o (:: @ sa)
                       owns-children?: #t
                       closed-b: (make-atomic-fxbox 0)
                       tier-cascade: bad-tc
                       comp-fabric: ok-cf)))
        (check (metal-shadow-anchor-coordinator? sa) => #t)
        (check (integer? (.@ MetalShadowAnchorPolicy. max-seam-bps)) => #t)
        (check (integer? (.@ DramTierCascadePolicy. default-top-k)) => #t)
        (.call sa-red .close!)
        (check (atomic-fxbox-ref comp-closed (memory-order acquire)) => 1)
        (check (metal-shadow-anchor-teardown-fault-count) => 1)
        (check (cdr (assq 'teardown-faults (.call sa-red .snapshot))) => 1)
        (.call sa .close!))
      ;; 3. DRAM tier-cascade factory eagerly materializes and reports teardown_faults in .snapshot.
      (reset-dram-tier-cascade-teardown-fault-count!)
      (let ((tc (make-dram-tier-cascade-coordinator floor-budget-bytes: (* 2 1048576))))
        (check (dram-tier-cascade-coordinator? tc) => #t)
        (check (hash-get (.call tc .snapshot) "teardown_faults") => 0)
        (.call tc .close!)
        (check (dram-tier-cascade-teardown-fault-count) => 0)))

    (test-case "Red-team Wave C6: global fault accounting and cross-thread atomic handoff safety"
      ;; 1. host-os-port-capability atomic out-box capture with timeout-ms > 0 succeeds and reports clean fault counter.
      (reset-host-os-port-fault-count!)
      (let-values (((rc out timed-out?) (host-process-run-capture "/bin/echo" '("wave-c6-atomic-out") stdin-str: #f stderr-to-stdout?: #t timeout-ms: 2000)))
        (check rc => 0)
        (check timed-out? => #f)
        (check (and (string? out) (integer? (%str-find out "wave-c6-atomic-out" 0))) => #t))
      ;; Invalid thread argument to host-os-port-set-thread-priority! accounts +1 fault instead of silent void swallow.
      (host-os-port-set-thread-priority! 'not-a-thread 10)
      (check (host-os-port-fault-count) => 1)
      (reset-host-os-port-fault-count!)
      (check (host-os-port-fault-count) => 0)
      ;; 2. remote-moe-worker stop flips atomic run-box 1 -> 0 and accounts faulting listener close without raising.
      (reset-remote-moe-worker-fault-count!)
      (let* ((run-b (make-atomic-fxbox 1))
             (bad-srv 'not-a-port)
             (fake-handle (vector bad-srv run-b #f 0)))
        (stop-moe-fast-rpc-server! fake-handle)
        (check (atomic-fxbox-ref run-b (memory-order acquire)) => 0)
        (check (remote-moe-worker-fault-count) => 1))
      (reset-remote-moe-worker-fault-count!)
      (check (remote-moe-worker-fault-count) => 0)
      ;; 3. completion-gate fault counter starts clean and resets cleanly.
      (reset-completion-gate-fault-count!)
      (let ((g (make-completion-fifo-gate)))
        (check (with-completion-fifo-gate g (+ 20 22)) => 42)
        (check (completion-gate-fault-count) => 0)))

    (test-case "Red-team Wave C7: global exception-catcher accounting and cross-thread atomic box handoffs"
      ;; 1. Malformed JSON in packstore-manifest-parse-strict accounts +1 atomic fault and returns #f.
      (reset-packstore-integrity-guard-fault-count!)
      (check (packstore-manifest-parse-strict "{invalid-json") => #f)
      (check (packstore-integrity-guard-fault-count) => 1)
      (reset-packstore-integrity-guard-fault-count!)
      (check (packstore-integrity-guard-fault-count) => 0)
      ;; 2. cluster-health-rebalance watch-thread-box uses atomic-box acquire/release and accounts clean reset.
      (reset-cluster-health-rebalance-fault-count!)
      (let* ((hr (make-cluster-health-rebalance-state))
             (wb (.@ hr watch-thread-box)))
        (check (atomic-box-ref wb (memory-order acquire)) => #f)
        (atomic-box-set! wb 'sentinel-thread (memory-order release))
        (check (atomic-box-ref wb (memory-order acquire)) => 'sentinel-thread)
        (atomic-box-set! wb #f (memory-order release))
        (check (cluster-health-rebalance-fault-count) => 0)))

    (test-case "Red-team Wave C8: global runtime fallback with-catch atomic accounting (constant + multi-value)"
      ;; 1. Constant-shape fallback (#f): malformed JSON increments http-json-fault-count by +1; valid JSON adds 0.
      (reset-http-json-fault-count!)
      (check (strict-json-object-valid? "{\"ok\":true}") => #t)
      (check (http-json-fault-count) => 0)
      (check (strict-json-object-valid? "{broken-json") => #f)
      (check (http-json-fault-count) => 1)
      (reset-http-json-fault-count!)
      (check (http-json-fault-count) => 0)
      ;; 2. Multi-value fallback ((values #f 'invalid-json-schema #f)): preserves exact 3-value shape and accounts +1 fault.
      (reset-grammar-frontends-fault-count!)
      (let-values (((ok? err receipt) (compile-json-schema-r1-grammar! 'wave-c8-bad-schema "{broken-schema")))
        (check ok? => #f)
        (check err => 'invalid-json-schema)
        (check receipt => #f)
        (check (grammar-frontends-fault-count) => 1))
      (reset-grammar-frontends-fault-count!)
      (check (grammar-frontends-fault-count) => 0))

    (test-case "Red-team Wave C9: direct capability binding and universal try-catch / with-catch fault accounting"
      ;; 1. Direct native control runtime with zero cond-expand portable fallback.
      (check (control-runtime-kind) => 'native-control)
      ;; 2. try/catch fallback in tensor-abi preserves exact (values #f out6) shape and accounts +1 fault.
      (reset-tensor-abi-fault-count!)
      (let-values (((ok? out6) (qwen-config-validate-via-wire "{invalid-qwen-json")))
        (check ok? => #f)
        (check (u32vector? out6) => #t)
        (check (u32vector-length out6) => 6)
        (check (tensor-abi-fault-count) => 1))
      (reset-tensor-abi-fault-count!)
      (check (tensor-abi-fault-count) => 0)
      ;; 3. subspace-head-bank governor fault counter starts clean and resets cleanly.
      (reset-subspace-head-bank-fault-count!)
      (check (subspace-head-bank-fault-count) => 0))

    (test-case "Red-team global defstruct atomic cells and one-shot CAS guards"
      ;; 1. interval-pruner slab closed-box is atomic-fxbox and fails closed after close.
      (let ((slab (interval-pruner-create 4 8)))
        (check (atomic-fxbox? (interval-pruner-slab-closed-box slab)) => #t)
        (check (atomic-fxbox-ref (interval-pruner-slab-closed-box slab) (memory-order acquire)) => 0)
        (interval-pruner-close! slab)
        (check (atomic-fxbox-ref (interval-pruner-slab-closed-box slab) (memory-order acquire)) => 1)
        (check (interval-pruner-build-block! slab 0 (make-f32vector 8 1.0) 1 1 0) => 0))
      ;; 2. ngram-engram count-box is atomic-fxbox and tracks insert + reset accurately.
      (let ((tbl (make-engram-table-raw 32 4 2))
            (ctx (s32vector 1 2 3 4)))
        (check (atomic-fxbox? (engram-table-count-box tbl)) => #t)
        (check (engram-insert! tbl ctx 0 2 99 800 0) => #t)
        (check (atomic-fxbox-ref (engram-table-count-box tbl) (memory-order acquire)) => 1)
        (engram-reset! tbl)
        (check (atomic-fxbox-ref (engram-table-count-box tbl) (memory-order acquire)) => 0))
      ;; 3. resource-lease-ledger atomic closed-box transitions #f -> #t idempotently on close.
      (let ((lg (make-lease-ledger '(100 100))))
        (check (lease-ledger-closed? lg) => #f)
        (lease-ledger-close! lg)
        (check (lease-ledger-closed? lg) => #t)
        (check (lease-ledger-close! lg) => 0))
      ;; 4. i8mm-head-lease released-box is atomic-fxbox with strictly one-shot release CAS.
      (let* ((bk (new-i8mm-head-bank max-slots: 2 idle-ttl-ms: 60000
                                    open-fn: (lambda (_v _h _mr _mc) 101)
                                    close-fn: (lambda (_h) (void)))))
        (let-values (((ok? _c lease) (i8mm-head-bank-acquire! bk 1 2048 256 2 16)))
          (check ok? => #t)
          (check (atomic-fxbox? (i8mm-head-lease-released-box lease)) => #t)
          (check (i8mm-head-bank-release! bk lease) => #t)
          (check (i8mm-head-bank-release! bk lease) => #f))
        (i8mm-head-bank-drain! bk))
      ;; 5. memory-floor-gov telemetry and pressure boxes are atomic-fxbox / atomic-box.
      (let ((gov (make-memory-floor-governor 32768)))
        (check (atomic-fxbox? (memory-floor-gov-live-avail-box gov)) => #t)
        (check (atomic-box? (memory-floor-gov-pressure-box gov)) => #t)
        (check (floor-governor-update-telemetry! gov 24576 'nominal) => 'nominal)
        (check (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)) => 24576)
        (floor-governor-close! gov)))))
