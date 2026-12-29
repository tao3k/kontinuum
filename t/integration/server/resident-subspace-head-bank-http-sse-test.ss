;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Resident I8MM Q6_K Head-Handle Bank,
;;; JSON-String-Aware SSE Finite-Float Sanitizer & Hardened Live Loopback
;;; HTTP/1.1 + SSE Unified Serving Listener (`ADR-0127`, `REQ-BANK-1..5`, Phase 80).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/bank
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/scorer
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export resident-subspace-head-bank-http-sse-test)

(def +dom-a+       42)
(def +dom-b+       77)
(def +dom-c+       99)
(def +dom-u32-mod+ 4294967296)
(def +dom-collide+ (+ 4294967296 42))
(def +pol-80+      "policy-bank-80-v1")
(def +src-model+   "qwen4-35b-a3b")
(def +dst-model+   "gemma4-27b")

(def (%now-ms-f64)
  (* (time->seconds (current-time)) 1000.0))

(def (%f32-seal (v : :f32vector))
  (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 v)))

(def (%str-contains? (hay : :string) (needle : :string))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx= nn 0)
      #t
      (let lp ((i 0))
        (cond
         ((fx> (fx+ i nn) hn) #f)
         ((string=? (substring hay i (fx+ i nn)) needle) #t)
         (else (lp (fx+ i 1))))))))

;; Send raw HTTP/1.1 bytes over loopback TCP and return `(values status hdrs-str body-str)`.
(def (%tcp-raw-exchange (port : :fixnum) (raw-req : :string))
  (let ((conn (open-tcp-client (list server-address: "127.0.0.1"
                                     port-number: port))))
    (unwind-protect
      (begin
        (input-port-timeout-set! conn 5.0)
        (let ((rb (string->bytes raw-req)))
          (write-subu8vector rb 0 (u8vector-length rb) conn)
          (force-output conn))
        (let ((chunks '())
              (buf (make-u8vector 4096 0)))
          (let lp ()
            (let ((n (read-subu8vector buf 0 4096 conn)))
              (when (and (integer? n) (> n 0))
                (set! chunks (cons (subu8vector buf 0 n) chunks))
                (lp))))
          (let* ((all-u8 (apply u8vector-append (reverse chunks)))
                 (full   (bytes->string all-u8))
                 (fn     (string-length full))
                 (sep    (let lp ((i 0))
                           (cond
                            ((fx> (fx+ i 4) fn) #f)
                            ((string=? (substring full i (fx+ i 4)) "\r\n\r\n") i)
                            (else (lp (fx+ i 1)))))))
            (if (not sep)
              (values -1 full "")
              (let* ((hstr (substring full 0 sep))
                     (bstr (substring full (fx+ sep 4) fn))
                     (eol  (let lp ((i 0))
                             (cond ((fx>= i (string-length hstr)) i)
                                   ((char=? (string-ref hstr i) #\return) i)
                                   ((char=? (string-ref hstr i) #\newline) i)
                                   (else (lp (fx+ i 1))))))
                     (line (substring hstr 0 eol))
                     (sp1  (let lp ((i 0))
                             (cond ((fx>= i eol) #f)
                                   ((char=? (string-ref line i) #\space) i)
                                   (else (lp (fx+ i 1))))))
                     (code (if (and sp1 (fx<= (fx+ sp1 4) eol))
                             (or (string->number (substring line (fx+ sp1 1) (fx+ sp1 4))) -1)
                             -1)))
                (values code hstr bstr))))))
      (with-catch void (lambda () (close-port conn))))))

(def (%tcp-http-req (port : :fixnum) (method : :string) (target : :string) (body : :string := ""))
  (let* ((bb  (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length bb)) "\r\n"
                "Connection: close\r\n\r\n"
                body)))
    (%tcp-raw-exchange port req)))

(def (%make-cart cid diag bias)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 bias)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid +dom-a+ +pol-80+ 1 16 16 256 #f a b (list cid))))

(def (%make-wave-fixture emmu-disp: (emmu-disp #f) idwr-disp: (idwr-disp #f))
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
                    12 8 +dom-a+ +pol-80+ +src-model+
                    slack-budget-us: 50000)))
      (let-values (((_os _cs slab)
                    (pack-expert-q2-0-emmu 6 0 4 32 (make-f32vector 128 0.6)
                                           +dom-a+ +pol-80+ +src-model+)))
        (lookahead-register-cold-slab! coord slab))
      (let ((wd (make-f32vector 64 0.25))
            (wu (make-f32vector 32 0.0))
            (vs (make-f32vector 32 0.25))
            (sc (make-f32vector 4 1.0))
            (ud (make-f32vector 48 0.30)))
        (f32vector-set! wu 0 4.0) (f32vector-set! wu 4 2.5)
        (let-values (((_op _cp probe)
                      (make-sealed-lookahead-probe
                        4 2 12 16 8 4 wd wu +dom-a+ +pol-80+ +src-model+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-80" +src-model+ +dst-model+ 8 12 4
                        +dom-a+ +pol-80+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-a+ +pol-80+ +src-model+ +dst-model+ cbank coord tbl)))
          (let ((wt (new-async-microkernel-wave-table env)))
            (values (new-unified-serving-gateway wt
                      emmu-dispatcher: emmu-disp
                      idwr-dispatcher: idwr-disp)
                    wt env probe adp)))))))

(def resident-subspace-head-bank-http-sse-test
  (test-suite "ADR-0127 resident I8MM head-handle bank, JSON-aware SSE & live HTTP/1.1"

    (test-case "REQ-BANK-1: u32 tenant seal, shape limits (hidden<=8192) & Q6_K size"
      (for-each
        (lambda (bad-t)
          (let-values (((ok c _m) (validate-i8mm-head-request bad-t 512 256 1 8)))
            (check ok => #f)
            (check c => 403)))
        (list 0 -7 +dom-u32-mod+ +dom-collide+ 42.5 "42" #f))
      (check (valid-i8mm-head-shape? 512 256 1 8) => #t)
      (check (valid-i8mm-head-shape? 262144 8192 256 4096) => #t)
      (check (valid-i8mm-head-shape? 512 128 1 8) => #f)
      (check (valid-i8mm-head-shape? 512 300 1 8) => #f)
      (check (valid-i8mm-head-shape? 512 8448 1 8) => #f)
      (check (valid-i8mm-head-shape? 0 256 1 1) => #f)
      (check (valid-i8mm-head-shape? 8 256 1 16) => #f)
      (check (estimate-q6k-head-bytes 512 256) => (* 512 1 210))
      (check (estimate-q6k-head-bytes 1024 512) => (* 1024 2 210))
      ;; Cross-tenant reuse strictly forbidden!
      (check (head-slot-covers-request? 'idle +dom-a+ 512 256 2 16
                                        +dom-b+ 512 256 1 8) => #f)
      (check (head-slot-covers-request? 'idle +dom-a+ 512 256 2 16
                                        +dom-a+ 512 256 1 8) => #t)
      (check (head-slot-covers-request? 'active +dom-a+ 512 256 2 16
                                        +dom-a+ 512 256 1 8) => #f))

    (test-case "REQ-BANK-2: exclusive lease, LRU eviction, TTL reap, double-release, open-fail & drain"
      (let* ((clk (box 100))
             (nxt (box 1000))
             (closed-hs (box '()))
             (fail-next? (box #f))
             (bk (new-i8mm-head-bank
                   max-slots: 2
                   idle-ttl-ms: 1000
                   clock-fn: (lambda () (unbox clk))
                   open-fn: (lambda (_v _hd _mr _mc)
                              (if (unbox fail-next?)
                                (begin (set-box! fail-next? #f) 0)
                                (let ((h (unbox nxt)))
                                  (set-box! nxt (+ h 1))
                                  h)))
                   close-fn: (lambda (h)
                               (set-box! closed-hs (cons h (unbox closed-hs)))))))
        ;; Bad tenant fails closed 403 without opening any handle
        (let-values (((ok c _e) (i8mm-head-bank-acquire! bk +dom-collide+ 512 256 1 8)))
          (check ok => #f) (check c => 403))
        ;; Tenant A opens handle 1000 at t=100; Tenant B opens handle 1001 at t=200 (zero cross-tenant sharing!)
        (let-values (((ok1 c1 l1) (i8mm-head-bank-acquire! bk +dom-a+ 512 256 1 8)))
          (check ok1 => #t) (check c1 => 200) (check (i8mm-head-lease-cache-hit? l1) => #f)
          (set-box! clk 200)
          (let-values (((ok2 c2 l2) (i8mm-head-bank-acquire! bk +dom-b+ 512 256 1 8)))
            (check ok2 => #t) (check c2 => 200) (check (i8mm-head-lease-cache-hit? l2) => #f)
            (check (not (= (i8mm-head-lease-handle l1) (i8mm-head-lease-handle l2))) => #t)
            ;; All 2/2 active -> 3rd acquire returns 503 (never evicts active slot!)
            (let-values (((ok3 c3 e3) (i8mm-head-bank-acquire! bk +dom-c+ 512 256 1 8)))
              (check ok3 => #f) (check c3 => 503) (check e3 => "head-bank-all-slots-active"))
            ;; Reap at huge clock while both active -> reaps 0!
            (check (i8mm-head-bank-reap-idle! bk now-ms: 999999) => 0)
            ;; Release l1 at t=250, l2 at t=300; double-release l1 is idempotent (#f)
            (set-box! clk 250)
            (check (i8mm-head-bank-release! bk l1) => #t)
            (check (i8mm-head-bank-release! bk l1) => #f)
            (set-box! clk 300)
            (check (i8mm-head-bank-release! bk l2) => #t)
            ;; Acquire tenant C at t=350 -> evicts LRU l1 (handle 1000, last=250), keeps l2 (handle 1001, last=300)
            (set-box! clk 350)
            (let-values (((ok4 c4 l4) (i8mm-head-bank-acquire! bk +dom-c+ 512 256 1 8)))
              (check ok4 => #t) (check c4 => 200)
              (check (unbox closed-hs) => '(1000))
              ;; Tenant B still hits warm handle 1001!
              (let-values (((ok5 _c5 l5) (i8mm-head-bank-acquire! bk +dom-b+ 512 256 1 8)))
                (check ok5 => #t)
                (check (i8mm-head-lease-cache-hit? l5) => #t)
                (check (i8mm-head-lease-handle l5) => 1001)
                (check (i8mm-head-bank-release! bk l5) => #t))
              ;; TTL reap at t=1350 reaps idle handle 1001 (last=350, age=1000 >= 1000), keeps active l4 (1002)
              (set-box! clk 1350)
              (check (i8mm-head-bank-reap-idle! bk) => 1)
              (check (member 1001 (unbox closed-hs)) ? pair?)
              ;; Open-failure rollback leaves slot cleanly 'empty & conservation_ok=#t
              (set-box! fail-next? #t)
              (let-values (((okf cf _ef) (i8mm-head-bank-acquire! bk +dom-a+ 512 256 1 8)))
                (check okf => #f) (check cf => 503))
              (let ((tf (i8mm-head-bank-telemetry bk)))
                (check (hash-get tf "open_errors") => 1)
                (check (hash-get tf "empty_slots") => 1)
                (check (hash-get tf "conservation_ok") => #t))
              ;; Open tenant A (1003), release so 1 idle (1003) + 1 active (1002), then start graceful drain!
              (let-values (((ok6 _c6 l6) (i8mm-head-bank-acquire! bk +dom-a+ 512 256 1 8)))
                (check ok6 => #t)
                (check (i8mm-head-bank-release! bk l6) => #t))
              (let-values (((closed-now rem-act) (i8mm-head-bank-drain! bk)))
                (check closed-now => 1)
                (check rem-act => 1))
              ;; During drain, new acquire fails 503
              (let-values (((okd cd ed) (i8mm-head-bank-acquire! bk +dom-a+ 512 256 1 8)))
                (check okd => #f) (check cd => 503) (check ed => "head-bank-draining"))
              ;; Releasing last active handle auto-closes it!
              (check (i8mm-head-bank-release! bk l4) => #t)
              (let ((td (i8mm-head-bank-telemetry bk)))
                (check (hash-get td "drained") => #t)
                (check (hash-get td "active_slots") => 0)
                (check (hash-get td "idle_slots") => 0)
                (check (hash-get td "opened") => (hash-get td "closed"))
                (check (hash-get td "leaked_handles") => 0)
                (check (hash-get td "conservation_ok") => #t)
                (check (length (unbox closed-hs)) => (hash-get td "opened"))))))))

    (test-case "REQ-BANK-3 (F16-v2): JSON-string-aware SSE sanitizer preserves quoted Scheme tokens"
      (let* ((raw (string-append
                    "data: {\"token\":\"+nan.0\",\"note\":\"escaped \\\"+inf.0\\\"\","
                    "\"bs\":\"\\\\\",\"score\":+nan.0,\"x\":-inf.0,\"arr\":[+inf.0,-nan.0]}\n\n"
                    "data: {\"id\":foo+nan.0bar}\n\n"
                    "data: {\"unclosed\":\"oops\n"
                    "data: {\"next\":+nan.0,\"keep\":\"-inf.0\"}\n\n"))
             (exp (string-append
                    "data: {\"token\":\"+nan.0\",\"note\":\"escaped \\\"+inf.0\\\"\","
                    "\"bs\":\"\\\\\",\"score\":null,\"x\":null,\"arr\":[null,null]}\n\n"
                    "data: {\"id\":foo+nan.0bar}\n\n"
                    "data: {\"unclosed\":\"oops\n"
                    "data: {\"next\":null,\"keep\":\"-inf.0\"}\n\n")))
        (let-values (((clean? san bare-cnt q-cnt) (sanitize-json-aware-sse-payload raw)))
          (check clean? => #f)
          (check san => exp)
          (check bare-cnt => 5)
          (check q-cnt => 3))
        ;; Purely quoted payload is already clean (bare=0, quoted=2)
        (let-values (((c2 s2 b2 q2)
                      (sanitize-json-aware-sse-payload
                        "data: {\"tok\":\"+nan.0\",\"alt\":\"-inf.0\"}\n\n")))
          (check c2 => #t)
          (check b2 => 0)
          (check q2 => 2)
          (check (%str-contains? s2 "\"+nan.0\"") => #t)
          (check (%str-contains? s2 "\"-inf.0\"") => #t))
        ;; Upgraded Phase 79 3-value `sanitize-sse-payload` matches verbatim
        (let-values (((c3 s3 b3) (sanitize-sse-payload raw)))
          (check c3 => #f)
          (check s3 => exp)
          (check b3 => 5))))

    (test-case "REQ-BANK-5a: 4 live resumed async waves reuse 1 resident C11 I8MM Q6_K head"
      (let-values (((_gw wt _env probe adp) (%make-wave-fixture)))
        (let* ((hbk      (new-i8mm-head-bank max-slots: 4 idle-ttl-ms: 60000))
               (cands-8  (u32vector 10 11 12 13 14 15 16 17))
               (cands-12 (u32vector 10 11 12 13 14 15 16 17 18 19 20 21))
               (syn-8    '(10 11 12 13 14 15 16 17))
               (syn-12   '(10 11 12 13 14 15 16 17 18 19 20 21))
               (h-res    (make-f32vector 16 1.0))
               (h-base   (make-f32vector 12 0.25))
               (rlogits  (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
               (oracles  (list (cons "ge-10" (lambda (b) (>= (hash-get b "token_id") 10)))))
               (cold-ms  0.0)
               (warm-ms  0.0))
          (unwind-protect
            (begin
              (let lp ((w 1))
                (when (<= w 4)
                  (let* ((wide?  (= w 3))
                         (exact? (= w 4))
                         (cvec   (if wide? cands-12 cands-8))
                         (slist  (if wide? syn-12 syn-8))
                         (s0     (make-f32vector 256 (* 0.25 w)))
                         (h-out  (make-f32vector 12 -1.0))
                         (s0-sig (%f32-seal s0)))
                    (let-values (((mok mc sfn stfn)
                                  (make-resident-wavefront-scorer
                                    hbk 2048 256 cvec +dom-a+
                                    k-top: 2
                                    margin-tau-milli: (if exact? 250 0)
                                    audit-exact?: exact?
                                    verify-ids-u32: (if exact? (u32vector 12) #f)
                                    verify-scores-f32: (if exact? (f32vector 9.5) #f)
                                    alloc-max-reqs: 1
                                    alloc-max-cands: 16)))
                      (check mok => #t) (check mc => 200)
                      (let-values (((sok sc srec)
                                    (start-resumable-microkernel-wave!
                                      wt +dom-a+ +pol-80+ '("sys" "ctx") s0 probe h-res 2 adp h-out
                                      2048 slist sfn oracles
                                      req-wavefront-width: 4 expected-wait-ms: 25 ttl-ticks: 10))
                                   ((_oc _cc cap-u8 _cm)
                                    (pack-latent-capsule-u8
                                      (make-f32vector 8 0.6) 1 8 +dom-a+ +src-model+ +dst-model+ +pol-80+)))
                        (check sok => #t) (check sc => 202)
                        (check (%f32-seal s0) => s0-sig)
                        (let ((t0 (%now-ms-f64)))
                          (let-values (((rok rc rrec)
                                        (resume-microkernel-wave!
                                          wt (hash-get srec "wave_id") cap-u8 h-base rlogits 1
                                          +dom-a+ +pol-80+)))
                            (let* ((dt   (- (%now-ms-f64) t0))
                                   (snap (hash-get (stfn) "snapshot")))
                              (if (= w 1)
                                (set! cold-ms dt)
                                (set! warm-ms (+ warm-ms dt)))
                              (check rok => #t) (check rc => 200)
                              (check (hash-get rrec "state_committed") => #t)
                              (check (hash-get snap "cache_hit") => (> w 1))
                              (check (hash-get snap "nan_count") => 0)
                              (when exact?
                                (check (hash-get snap "final_top1_id") => 12)
                                (check (hash-get snap "cegar_replaced_dirty") => 1))))))))
                  (lp (+ w 1))))
              (let ((tel (i8mm-head-bank-telemetry hbk)))
                (check (hash-get tel "opened") => 1)
                (check (hash-get tel "misses") => 1)
                (check (hash-get tel "hits") => 3)
                (check (hash-get tel "idle_slots") => 1)
                (check (hash-get tel "active_slots") => 0)
                (check (hash-get tel "leaked_handles") => 0)
                (check (hash-get tel "conservation_ok") => #t)
                (displayln "PHASE80_I8MM_BANK_REUSE opened=1 hits=3 cold_ms="
                           cold-ms " warm_avg_ms=" (/ warm-ms 3.0))))
            (let-values (((_cn rem) (i8mm-head-bank-drain! hbk)))
              (check rem => 0)
              (let ((dtel (i8mm-head-bank-telemetry hbk)))
                (check (hash-get dtel "drained") => #t)
                (check (hash-get dtel "closed") => 1)
                (check (hash-get dtel "leaked_handles") => 0)))))))

    (test-case "REQ-BANK-5b: 8-thread Actor-Fanout spin-barrier contention on max_slots=2 (live C11)"
      (let* ((n-thr   8)
             (rounds  6)
             (hbk     (new-i8mm-head-bank max-slots: 2 idle-ttl-ms: 60000))
             (ready   (make-atomic-fxbox 0))
             (go      (make-atomic-fxbox 0))
             (ok-cnt  (make-atomic-fxbox 0))
             (rej-cnt (make-atomic-fxbox 0))
             (err-cnt (make-atomic-fxbox 0))
             (dbl-cnt (make-atomic-fxbox 0))
             (slot-busy (vector (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (cands   (u32vector 2 4 6 8 10 12 14 16))
             (y-f32   (make-f32vector 256 0.35)))
        (unwind-protect
          (let ((thrs
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i n-thr)
                      acc
                      (let* ((dom  (if (even? i) +dom-a+ +dom-b+))
                             (doms (u32vector dom)))
                        (lp (fx+ i 1)
                            (cons
                              (thread-start!
                                (make-thread
                                  (lambda ()
                                    (atomic-fxbox-fetch-add! ready 1 (memory-order release))
                                    (let wait ()
                                      (when (= (atomic-fxbox-ref go (memory-order acquire)) 0)
                                        (thread-yield!)
                                        (wait)))
                                    (let rlp ((r 0))
                                      (when (fx< r rounds)
                                        (let-values (((aok ac lease-or-err)
                                                      (i8mm-head-bank-acquire! hbk dom 512 256 1 8)))
                                          (cond
                                           (aok
                                            (let* ((sid (i8mm-head-lease-slot-id lease-or-err))
                                                   (bx  (vector-ref slot-busy sid))
                                                   (prev (atomic-fxbox-fetch-add! bx 1 (memory-order acquire))))
                                              (when (not (= prev 0))
                                                (atomic-fxbox-fetch-add! dbl-cnt 1 (memory-order relaxed)))
                                              ;; Exercise real C11 release + separate step check
                                              (thread-yield!)
                                              (atomic-fxbox-fetch-add! bx -1 (memory-order release))
                                              (i8mm-head-bank-release! hbk lease-or-err)
                                              ;; Also run full live C11 projection path
                                              (let-values (((rok rc _rep)
                                                            (run-resident-sparse-q6k-cegar-step!
                                                              hbk 512 256 y-f32 doms cands 1 1 dom k-top: 2)))
                                                (cond
                                                 (rok (atomic-fxbox-fetch-add! ok-cnt 1 (memory-order relaxed)))
                                                 ((= rc 503) (atomic-fxbox-fetch-add! rej-cnt 1 (memory-order relaxed)))
                                                 (else (atomic-fxbox-fetch-add! err-cnt 1 (memory-order relaxed)))))))
                                           ((= ac 503)
                                            (atomic-fxbox-fetch-add! rej-cnt 1 (memory-order relaxed)))
                                           (else
                                            (atomic-fxbox-fetch-add! err-cnt 1 (memory-order relaxed)))))
                                        (rlp (fx+ r 1)))))))
                              acc)))))))
            (let spin ()
              (when (< (atomic-fxbox-ref ready (memory-order acquire)) n-thr)
                (thread-yield!)
                (spin)))
            (atomic-fxbox-set! go 1 (memory-order release))
            (for-each thread-join! thrs)
            (check (atomic-fxbox-ref dbl-cnt (memory-order acquire)) => 0)
            (check (atomic-fxbox-ref err-cnt (memory-order acquire)) => 0)
            (check (+ (atomic-fxbox-ref ok-cnt (memory-order acquire))
                      (atomic-fxbox-ref rej-cnt (memory-order acquire))) => (* n-thr rounds))
            (check (> (atomic-fxbox-ref ok-cnt (memory-order acquire)) 0) => #t)
            (let ((tel (i8mm-head-bank-telemetry hbk)))
              (check (<= (+ (hash-get tel "active_slots") (hash-get tel "idle_slots")) 2) => #t)
              (check (hash-get tel "active_slots") => 0)
              (check (hash-get tel "leaked_handles") => 0)
              (check (hash-get tel "conservation_ok") => #t)))
          (let-values (((_cn rem) (i8mm-head-bank-drain! hbk)))
            (check rem => 0)
            (let ((dt (i8mm-head-bank-telemetry hbk)))
              (check (hash-get dt "drained") => #t)
              (check (hash-get dt "opened") => (hash-get dt "closed"))
              (check (hash-get dt "leaked_handles") => 0))))))

    (test-case "REQ-BANK-4: live loopback TCP/HTTP1.1 + SSE, RFC 9112 smuggling & 8-client burst"
      (let* ((emmu-stub
               (lambda (m p _b)
                 (if (string=? p "/v1/emmu/unified-wave/stream")
                   (values 200 "text/event-stream"
                     (string-append
                       "data: {\"token\":\"+nan.0\",\"note\":\"escaped \\\"+inf.0\\\"\","
                       "\"score\":+nan.0,\"x\":-inf.0}\n\n"
                       "data: [DONE]\n\n"))
                   (values 200 "application/json" "{\"ok\":true,\"mode\":\"inline\"}"))))
             (idwr-stub
               (lambda (_m p _b)
                 (values 200 "application/json"
                   (tl-to-json (hash ("ok" #t) ("route" p)))))))
        (let-values (((gw _wt _env _probe _adp)
                      (%make-wave-fixture emmu-disp: emmu-stub idwr-disp: idwr-stub)))
          (let* ((hbk (new-i8mm-head-bank max-slots: 4 idle-ttl-ms: 60000))
                 (lst (start-unified-serving-http-listener!
                        gw head-bank: hbk max-body-bytes: 4096 read-timeout-sec: 3.0))
                 (p   (unified-serving-http-listener-port lst)))
            (check (> p 0) => #t)
            (unwind-protect
              (begin
                ;; 1) Route manifest + head-bank telemetry + reap
                (let-values (((c1 _h1 b1) (%tcp-http-req p "GET" "/v1/serving/route-manifest")))
                  (check c1 => 200)
                  (let ((j (tl-parse-json b1)))
                    (check (hash-get j "ok") => #t)
                    (check (hash-get (hash-get j "verification") "disjoint") => #t)))
                (let-values (((c2 _h2 b2) (%tcp-http-req p "GET" "/v1/serving/head-bank/telemetry")))
                  (check c2 => 200)
                  (check (hash-get (tl-parse-json b2) "conservation_ok") => #t))
                (let-values (((c3 _h3 b3) (%tcp-http-req p "POST" "/v1/serving/head-bank/reap" "{\"ttl_ms\":0}")))
                  (check c3 => 200)
                  (check (hash-get (tl-parse-json b3) "reaped_now") => 0))
                ;; 2) F12 tenant seal over real TCP (403 on 2^32 + 42, 200 on 42)
                (let-values (((c4 _h4 b4)
                              (%tcp-http-req p "POST" "/v1/emmu/unified-wave"
                                (string-append "{\"tenant_domain\":" (number->string +dom-collide+) "}"))))
                  (check c4 => 403)
                  (check (hash-get (tl-parse-json b4) "guard") => "adr-0126-f12-u32-seal"))
                (let-values (((c5 _h5 b5)
                              (%tcp-http-req p "POST" "/v1/emmu/unified-wave" "{\"tenant_domain\":42}")))
                  (check c5 => 200)
                  (check (hash-get (tl-parse-json b5) "ok") => #t))
                ;; 3) Live SSE stream with JSON-string-aware sanitization + Cache-Control header
                (let-values (((c6 h6 b6)
                              (%tcp-http-req p "POST" "/v1/emmu/unified-wave/stream" "{\"tenant_domain\":42}")))
                  (check c6 => 200)
                  (check (%str-contains? h6 "Content-Type: text/event-stream") => #t)
                  (check (%str-contains? h6 "Cache-Control: no-cache") => #t)
                  (check (%str-contains? b6 "data: [DONE]") => #t)
                  (let* ((nl (let lp ((i 0))
                               (if (or (fx>= i (string-length b6))
                                       (char=? (string-ref b6 i) #\newline))
                                 i (lp (fx+ i 1)))))
                         (payload (substring b6 6 nl))
                         (j (tl-parse-json payload)))
                    (check (hash-get j "token") => "+nan.0")
                    (check (hash-get j "note") => "escaped \"+inf.0\"")
                    (check (void? (hash-get j "score")) => #t)
                    (check (void? (hash-get j "x")) => #t)))
                ;; 4) Island-3 REQ-IDWR-75 route: missing tenant -> 403; valid -> 200; suffix smuggle -> 404!
                (let-values (((c7 _h7 b7)
                              (%tcp-http-req p "POST" "/v1/8d/emmu/escape" "{\"session_id\":\"s1\"}")))
                  (check c7 => 403)
                  (check (hash-get (tl-parse-json b7) "guard") => "adr-0126-f12-no-default-1001"))
                (let-values (((c8 _h8 b8)
                              (%tcp-http-req p "POST" "/v1/8d/emmu/escape" "{\"tenant_domain\":42}")))
                  (check c8 => 200)
                  (check (hash-get (tl-parse-json b8) "route") => "/v1/8d/emmu/escape"))
                (let-values (((c9 _h9 b9)
                              (%tcp-http-req p "POST" "/v1/8d/emmu/escape-evil" "{\"tenant_domain\":42}")))
                  (check c9 => 404)
                  (check (hash-get (tl-parse-json b9) "guard") => "adr-0127-f13-exact-allowlist"))
                (let-values (((c10 _h10 _b10)
                              (%tcp-http-req p "POST" "/v1/emmu/unified-wave-evil" "{\"tenant_domain\":42}")))
                  (check c10 => 404))
                ;; 5) Path traversal, encoded dotdot, disallowed method, malformed line, RFC 9112 CL/TE, 413
                (let-values (((ct1 _ht1 _bt1) (%tcp-http-req p "GET" "/v1/../../etc/passwd"))
                             ((ct2 _ht2 _bt2) (%tcp-http-req p "GET" "/v1/serving/%2e%2e/secret"))
                             ((ct3 _ht3 _bt3) (%tcp-http-req p "TRACE" "/v1/serving/telemetry"))
                             ((ct4 _ht4 _bt4) (%tcp-raw-exchange p "GARBAGE\r\n\r\n"))
                             ((ct5 _ht5 _bt5)
                              (%tcp-raw-exchange p
                                "POST /v1/serving/head-plan HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\n{}"))
                             ((ct6 _ht6 _bt6)
                              (%tcp-raw-exchange p
                                "POST /v1/serving/head-plan HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n"))
                             ((ct7 _ht7 _bt7)
                              (%tcp-raw-exchange p
                                "POST /v1/serving/head-plan HTTP/1.1\r\nContent-Length: 8192\r\n\r\n")))
                  (check ct1 => 400)
                  (check ct2 => 400)
                  (check ct3 => 400)
                  (check ct4 => 400)
                  (check ct5 => 400)
                  (check ct6 => 400)
                  (check ct7 => 413))
                ;; 6) 8 concurrent TCP clients across loopback
                (let* ((n-cli 8)
                       (ok-b  (make-atomic-fxbox 0))
                       (cthrs (let lp ((i 0) (acc '()))
                                (if (fx>= i n-cli) acc
                                  (lp (fx+ i 1)
                                      (cons (thread-start!
                                              (make-thread
                                                (lambda ()
                                                  (let-values (((cc _hh bb)
                                                                (%tcp-http-req p "GET" "/v1/serving/telemetry")))
                                                    (when (and (= cc 200)
                                                               (hash-get (tl-parse-json bb) "ok"))
                                                      (atomic-fxbox-fetch-add! ok-b 1 (memory-order relaxed)))))))
                                            acc))))))
                  (for-each thread-join! cthrs)
                  (check (atomic-fxbox-ref ok-b (memory-order acquire)) => n-cli))
                ;; Check listener telemetry counts
                (let ((lt (unified-serving-http-listener-telemetry lst)))
                  (check (hash-get lt "smuggle_blocked_404") => 1)
                  (check (hash-get lt "sse_quoted_preserved") => 2)
                  (check (hash-get lt "sse_bare_sanitized") => 2)))
              (let ((sr (stop-unified-serving-http-listener! lst drain-bank?: #t)))
                (check (hash-get sr "stopped") => #t)
                (check (hash-get (i8mm-head-bank-telemetry hbk) "drained") => #t))))
          ;; 7) Strict SSE mode (`strict-sse?: #t`): bare +nan.0 -> 502; purely quoted -> 200!
          (let-values (((gw-s _wt2 _e2 _p2 _a2)
                        (%make-wave-fixture
                          emmu-disp: (lambda (_m _p b)
                                       (if (%str-contains? b "\"bare\":true")
                                         (values 200 "text/event-stream" "data: {\"s\":+nan.0}\n\n")
                                         (values 200 "text/event-stream" "data: {\"tok\":\"+nan.0\"}\n\n"))))))
            (let* ((lst2 (start-unified-serving-http-listener! gw-s strict-sse?: #t))
                   (p2   (unified-serving-http-listener-port lst2)))
              (unwind-protect
                (begin
                  (let-values (((cs1 _hs1 bs1)
                                (%tcp-http-req p2 "POST" "/v1/emmu/unified-wave/stream"
                                  "{\"tenant_domain\":42,\"bare\":true}")))
                    (check cs1 => 502)
                    (check (hash-get (tl-parse-json bs1) "guard") => "adr-0127-strict-sse"))
                  (let-values (((cs2 _hs2 bs2)
                                (%tcp-http-req p2 "POST" "/v1/emmu/unified-wave/stream"
                                  "{\"tenant_domain\":42,\"bare\":false}")))
                    (check cs2 => 200)
                    (check (%str-contains? bs2 "\"+nan.0\"") => #t)))
                (stop-unified-serving-http-listener! lst2 drain-bank?: #f)))))))))
