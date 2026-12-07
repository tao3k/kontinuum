;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Explicit-Frame Zero-Capture Async
;;; Wave Suspension, True-SMP Concurrency Races & ADR-0118 / REQ-IDWR-86
;;; Cross-Island Route Convergence (`ADR-0130`, `REQ-FRAME-1..5`, Phase 83).

(import :std/test
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/subspace-head-bank
        :tao3k/kontinuum/server/delta-strata/subspace-head-scorer
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum)

(export explicit-frame-async-wave-and-route-convergence-test)

(def +dom-frame+ 42)
(def +pol-frame+ "policy-explicit-frame")
(def +src-mod+   "gemma-base")
(def +dst-mod+   "qwen-target")

(def (%now-ms)
  (* 1000.0 (time->seconds (current-time))))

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
          (values code bstr)))
      (with-catch void (lambda () (close-port conn))))))

(def (%count-file-lines (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (let ((ln (read-line p)))
          (if (eof-object? ln) n (lp (fx+ n 1))))))))

(def (%seal-f32 v)
  (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 v)))

(def (%make-cart cid diag bias)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 bias)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid +dom-frame+ +pol-frame+ 1 16 16 256 #f a b (list cid))))

(def (%make-fixture emmu-disp: (emmu-disp #f) idwr-disp: (idwr-disp #f))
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
                    12 8 +dom-frame+ +pol-frame+ +src-mod+
                    slack-budget-us: 50000)))
      (let-values (((_os _cs slab)
                    (pack-expert-q2-0-emmu 6 0 4 32 (make-f32vector 128 0.6)
                                           +dom-frame+ +pol-frame+ +src-mod+)))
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
                        4 2 12 16 8 4 wd wu +dom-frame+ +pol-frame+ +src-mod+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-frame" +src-mod+ +dst-mod+ 8 12 4
                        +dom-frame+ +pol-frame+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-frame+ +pol-frame+ +src-mod+ +dst-mod+ cbank coord tbl)))
          (let ((wt (new-async-microkernel-wave-table env)))
            (values (new-unified-serving-gateway wt
                      emmu-dispatcher: emmu-disp
                      idwr-dispatcher: idwr-disp)
                    wt env cbank coord tbl probe adp)))))))

(def (%make-valid-capsule)
  (let-values (((ok _c bv _m)
                (pack-latent-capsule-u8
                  (make-f32vector 8 0.6) 1 8 +dom-frame+ +src-mod+ +dst-mod+ +pol-frame+)))
    (check ok => #t)
    bv))

(def (%tamper-capsule (bv : :u8vector))
  (let* ((n (u8vector-length bv))
         (cp (make-u8vector n 0)))
    (subu8vector-move! bv 0 n cp 0)
    (let ((idx (fx- n 1)))
      (u8vector-set! cp idx (fxxor (u8vector-ref cp idx) #x5A)))
    cp))

(def explicit-frame-async-wave-and-route-convergence-test
  (test-suite "ADR-0130 Explicit-Frame Zero-Capture Async Wave & Route Convergence"

    (test-case "REQ-FRAME-1: Pure Plane-2 policy, capture accounting & Island-2 allowlist"
      (check (valid-async-suspend-mode? 'srfi226) => #t)
      (check (valid-async-suspend-mode? 'explicit-frame) => #t)
      (check (valid-async-suspend-mode? 'bogus) => #f)
      (check (valid-async-suspend-mode? "explicit-frame") => #f)
      (let-values (((ok c err) (validate-async-suspend-mode 'invalid)))
        (check ok => #f)
        (check c => 400)
        (check err => "invalid-async-suspend-mode"))
      ;; Pin detach boundary (`wait_ms > 10`)
      (check (compute-frame-pin-mode 0) => 'pinned)
      (check (compute-frame-pin-mode 10) => 'pinned)
      (check (compute-frame-pin-mode 11) => 'watch-only)
      (check (compute-frame-pin-mode 25) => 'watch-only)
      ;; Exact SRFI-226 op counts: ('explicit-frame, 'tail-direct) == 0!
      (check (count-async-start-srfi-ops 'srfi226) => 1)
      (check (count-async-start-srfi-ops 'explicit-frame) => 0)
      (check (count-async-resume-srfi-ops 'srfi226 'multishot 4) => 6)
      (check (count-async-resume-srfi-ops 'srfi226 'tail-direct 4) => 1)
      (check (count-async-resume-srfi-ops 'explicit-frame 'multishot 4) => 5)
      (check (count-async-resume-srfi-ops 'explicit-frame 'tail-direct 4) => 0)
      (check (count-async-total-srfi-ops 'explicit-frame 'tail-direct 4) => 0)
      (let ((s (summarize-explicit-frame-reduction #t 4 'explicit-frame 'tail-direct)))
        (check (hash-get s "legacy_total_ops") => 11)
        (check (hash-get s "srfi_total_ops") => 2)
        (check (hash-get s "current_total_ops") => 0)
        (check (hash-get s "saved_vs_legacy_ops") => 11)
        (check (hash-get s "saved_vs_srfi_ops") => 2)
        (check (hash-get s "zero_srfi_ops") => #t))
      ;; Conservation checks
      (check (explicit-frame-conservation-ok? 4 1 2 1 0 1 0 8 8 3 2 0) => #t)
      (check (explicit-frame-conservation-ok? 4 1 2 1 0 2 0 8 8 3 2 0) => #f)
      (check (explicit-frame-conservation-ok? 4 1 2 1 0 1 0 8 8 3 2 1) => #f)
      ;; Route allowlist cardinalities (derived from L1 json-proto manifest)
      (check +frame-total-manifest-count+ => +total-manifest-count+)
      (check +total-manifest-count+ => (length (serving-route-manifest)))
      (check +frame-island-two-count+ => +island-two-manifest-count+)
      (check (length (strict-island-two-tenant-guarded-post-routes)) => +frame-island-two-tenant-post-count+)
      (check (length (strict-island-two-operator-post-routes)) => +frame-island-two-reaper-post-count+)
      (check (length (strict-island-two-post-routes)) => +frame-island-two-exact-post-count+)
      (check (length (strict-island-two-get-routes)) => +frame-island-two-exact-get-count+)
      (check (+ +frame-island-two-exact-post-count+ +frame-island-two-exact-get-count+)
             => (+ +island-two-manifest-count+ 1))
      (check (strict-island-two-route-allowed? "POST" "/v1/emmu/sessions/resumable-wave") => #t)
      (check (strict-island-two-route-allowed? "POST" "/v1/emmu/sessions/resumable-wave/resume") => #t)
      (check (strict-island-two-route-allowed? "POST" "/v1/emmu/sessions/silicon-bank/reap") => #t)
      (check (strict-island-two-route-allowed? "GET" "/v1/emmu/sessions/silicon-bank/telemetry") => #t)
      (check (strict-island-two-route-allowed? "GET" "/v1/emmu/sessions/telemetry?tenant=42") => #t)
      (check (strict-island-two-route-allowed? "GET" "/v1/emmu/sessions/resumable-wave") => #f)
      (check (strict-island-two-route-allowed? "POST" "/v1/emmu/sessions/resumable-wave-evil") => #f)
      (check (strict-island-two-route-allowed? "DELETE" "/v1/emmu/sessions/silicon-bank/reap") => #f))

    (test-case "REQ-FRAME-2: 2x2 async matrix equivalence, fail-closed 400 & sub-ms speedup"
      (let* ((cap     (%make-valid-capsule))
             (hbk     (new-i8mm-head-bank max-slots: 4))
             (cands   (u32vector 10 11 12 13 14 15 16 17))
             (slist   '(10 11 12 13 14 15 16 17))
             (h-res   (make-f32vector 16 1.0))
             (h-base  (make-f32vector 12 0.25))
             (rlogits (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
             (oracles (list (cons "ge-11" (lambda (b) (>= (hash-get b "token_id") 11))))))
        (unwind-protect
          (begin
            ;; Fail-closed 400 on invalid suspend-mode before any mutation
            (let-values (((_gw wt _env _cb _co _tb probe adp) (%make-fixture)))
              (let ((s0 (make-f32vector 256 0.25))
                    (h0 (make-f32vector 12 -1.0)))
                (let-values (((ok c r)
                              (start-resumable-microkernel-wave!
                                wt +dom-frame+ +pol-frame+ '("sys") s0 probe h-res 2 adp h0
                                2048 slist (lambda (tid _h) (* 1.0 tid)) oracles
                                suspend-mode: 'invalid-mode)))
                  (check ok => #f)
                  (check c => 400)
                  (check (hash-get r "error") => "invalid-async-suspend-mode")
                  (check (hash-get (async-wave-table-telemetry wt) "issued") => 0))))
            ;; Warm resident ARM64 I8MM head-bank scorer once
            (let-values (((sc-ok? _sc-code scorer _sc-stats)
                          (make-resident-adr0113-wavefront-scorer hbk 2048 256 cands +dom-frame+)))
              (check sc-ok? => #t)
              (scorer 11 h-base)
              (let ((run-one
                      (lambda (smode wmode)
                        (let-values (((_gw wt _env _cb _co _tb probe adp) (%make-fixture)))
                          (let ((s (make-f32vector 256 0.25))
                                (h (make-f32vector 12 -1.0))
                                (t0 (%now-ms)))
                            (let-values (((sok sc srep)
                                          (start-resumable-microkernel-wave!
                                            wt +dom-frame+ +pol-frame+ '("sys" "ctx") s probe h-res 2 adp h
                                            2048 slist scorer oracles
                                            expected-wait-ms: 25 ttl-ticks: 10
                                            wavefront-dispatch: wmode
                                            suspend-mode: smode)))
                              (let ((t1 (%now-ms)))
                                (check sok => #t)
                                (check sc => 202)
                                (check (hash-get srep "suspend_mode") => (symbol->string smode))
                                (check (hash-get srep "pin_mode") => "watch-only")
                                (check (%seal-f32 s) => (%seal-f32 (make-f32vector 256 0.25)))
                                ;; Cross-thread True-SMP resume
                                (let* ((wid (hash-get srep "wave_id"))
                                       (t2 (%now-ms))
                                       (out (thread-join!
                                              (thread-start!
                                                (make-thread
                                                  (lambda ()
                                                    (let-values (((rok rc rrep)
                                                                  (resume-microkernel-wave!
                                                                    wt wid cap h-base rlogits 1
                                                                    +dom-frame+ +pol-frame+)))
                                                      (list rok rc rrep)))
                                                  'p83-cross-thread-resume))))
                                       (t3 (%now-ms))
                                       (rok  (list-ref out 0))
                                       (rc   (list-ref out 1))
                                       (rrep (list-ref out 2))
                                       (tel  (async-wave-table-telemetry wt)))
                                  (check rok => #t)
                                  (check rc => 200)
                                  (check (hash-get rrep "suspend_mode") => (symbol->string smode))
                                  (check (hash-get rrep "reattached_pin") => #t)
                                  (check (hash-get rrep "state_committed") => #t)
                                  (check (hash-get tel "conservation_ok") => #t)
                                  (check (hash-get tel "explicit_leaked_frames") => 0)
                                  (check (hash-get tel "leaked_k") => 0)
                                  (when (eq? smode 'explicit-frame)
                                    (check (hash-get srep "trap_id") => #f)
                                    (check (hash-get tel "explicit_issued") => 1)
                                    (check (hash-get tel "explicit_settled") => 1)
                                    (check (hash-get tel "explicit_active") => 0))
                                  (when (eq? wmode 'tail-direct)
                                    (check (hash-get rrep "forked_k") => 0)
                                    (check (hash-get rrep "disposed_k") => 0))
                                  (list rrep (- t1 t0) (- t3 t2))))))))))
                (let* ((r-sm (run-one 'srfi226 'multishot))
                       (r-st (run-one 'srfi226 'tail-direct))
                       (r-em (run-one 'explicit-frame 'multishot))
                       (r-et (run-one 'explicit-frame 'tail-direct))
                       (rec-sm (car r-sm))
                       (rec-st (car r-st))
                       (rec-em (car r-em))
                       (rec-et (car r-et)))
                  ;; Strict bit-identical observational equivalence across all 4 cells!
                  (check (async-wave-receipt-equiv? rec-sm rec-st) => #t)
                  (check (async-wave-receipt-equiv? rec-sm rec-em) => #t)
                  (check (async-wave-receipt-equiv? rec-sm rec-et) => #t)
                  ;; Warm 10-iteration average for ('explicit-frame, 'tail-direct)
                  (let ((sum-s 0.0) (sum-r 0.0))
                    (let lp ((i 0))
                      (when (fx< i 10)
                        (let ((rr (run-one 'explicit-frame 'tail-direct)))
                          (set! sum-s (+ sum-s (cadr rr)))
                          (set! sum-r (+ sum-r (caddr rr)))
                          (lp (fx+ i 1)))))
                    (let* ((avg-s (/ sum-s 10.0))
                           (avg-r (/ sum-r 10.0))
                           (st-r  (caddr r-st))
                           (sm-r  (caddr r-sm))
                           (sp-vs-st (if (> avg-r 0.0001) (/ st-r avg-r) 0.0))
                           (sp-vs-sm (if (> avg-r 0.0001) (/ sm-r avg-r) 0.0)))
                      (displayln "PHASE83_ASYNC_MATRIX "
                                 "srfi_ms_start=" (cadr r-sm)
                                 " srfi_ms_resume=" sm-r
                                 " srfi_td_start=" (cadr r-st)
                                 " srfi_td_resume=" st-r
                                 " frame_ms_start=" (cadr r-em)
                                 " frame_ms_resume=" (caddr r-em)
                                 " frame_td_start_1=" (cadr r-et)
                                 " frame_td_resume_1=" (caddr r-et)
                                 " frame_td_start_avg10=" avg-s
                                 " frame_td_resume_avg10=" avg-r
                                 " resume_speedup_vs_srfi_td=" sp-vs-st
                                 " resume_speedup_vs_srfi_ms=" sp-vs-sm)
                      (check (< avg-r st-r) => #t)))))))
          (let-values (((_cl rem) (i8mm-head-bank-drain! hbk)))
            (check rem => 0)))))

    (test-case "REQ-FRAME-2b: Explicit-frame security, anti-DoS, rollback, 8-thread race & lifecycle"
      (let* ((cap     (%make-valid-capsule))
             (bad-cap (%tamper-capsule cap))
             (slist   '(10 11 12 13))
             (h-res   (make-f32vector 16 1.0))
             (h-base  (make-f32vector 12 0.25))
             (rlogits (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
             (oracles (list (cons "ge-11" (lambda (b) (>= (hash-get b "token_id") 11)))))
             (score   (lambda (tid _h) (* 1.0 tid))))
        ;; 1) Anti-DoS non-owner 403 (incl. u32 high-word collision) + tamper 422 keep slot live!
        (let-values (((_gw wt _env _cb _co _tb probe adp) (%make-fixture)))
          (let* ((s (make-f32vector 256 0.25))
                 (h (make-f32vector 12 -1.0))
                 (s0-seal (%seal-f32 s)))
            (let-values (((sok sc srep)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist score oracles
                            expected-wait-ms: 5 ttl-ticks: 10
                            wavefront-dispatch: 'tail-direct
                            suspend-mode: 'explicit-frame)))
              (check sok => #t)
              (check sc => 202)
              (check (hash-get srep "pin_mode") => "pinned")
              (check (hash-get (async-wave-table-telemetry wt) "active_pins") => 1)
              (let ((wid (hash-get srep "wave_id")))
                ;; High-word u32 collision (42 + 2^32) -> 403, slot remains suspended
                (let-values (((ok1 c1 _r1)
                              (resume-microkernel-wave!
                                wt wid cap h-base rlogits 1 (+ +dom-frame+ 4294967296) +pol-frame+)))
                  (check ok1 => #f)
                  (check c1 => 403))
                ;; Tampered KLTC capsule with abort-on-error?: #f -> 422, slot remains suspended
                (let-values (((ok2 c2 r2)
                              (resume-microkernel-wave!
                                wt wid bad-cap h-base rlogits 1 +dom-frame+ +pol-frame+
                                abort-on-error?: #f)))
                  (check ok2 => #f)
                  (check c2 => 422)
                  (check (hash-get r2 "still_suspended") => #t))
                ;; Slot STILL suspended -> legitimate owner resumes with commit?: #f (0-ULP rollback!)
                (check (hash-get (async-wave-table-telemetry wt) "suspended") => 1)
                (let-values (((ok3 c3 r3)
                              (resume-microkernel-wave!
                                wt wid cap h-base rlogits 1 +dom-frame+ +pol-frame+
                                commit?: #f)))
                  (check ok3 => #t)
                  (check c3 => 200)
                  (check (hash-get r3 "state") => "aborted")
                  (check (hash-get r3 "state_committed") => #f)
                  (check (hash-get r3 "reattached_pin") => #f)
                  (check (%seal-f32 s) => s0-seal))
                ;; Replay after settle -> 409
                (let-values (((ok4 c4 _r4)
                              (resume-microkernel-wave!
                                wt wid cap h-base rlogits 1 +dom-frame+ +pol-frame+)))
                  (check ok4 => #f)
                  (check c4 => 409))
                (let ((tel (async-wave-table-telemetry wt)))
                  (check (hash-get tel "active_pins") => 0)
                  (check (hash-get tel "explicit_leaked_frames") => 0)
                  (check (hash-get tel "conservation_ok") => #t))))))

        ;; 2) Tamper 422 with abort-on-error?: #t, exception 500 settling, explicit abort, TTL reap
        (let-values (((_gw wt _env _cb _co tbl probe adp) (%make-fixture)))
          (let ((s (make-f32vector 256 0.25))
                (h (make-f32vector 12 -1.0)))
            ;; 2a) abort-on-error?: #t drops frame immediately
            (let-values (((_ok _c r1)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist score oracles
                            expected-wait-ms: 25 ttl-ticks: 10
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (let-values (((ok c rr)
                            (resume-microkernel-wave!
                              wt (hash-get r1 "wave_id") bad-cap h-base rlogits 1
                              +dom-frame+ +pol-frame+ abort-on-error?: #t)))
                (check ok => #f)
                (check c => 422)
                (check (hash-get rr "still_suspended") => #f)))
            ;; 2b) Stage-4 exception -> 500 settles consumed frame cleanly (zero leaks!)
            (let-values (((_ok _c r2)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist (lambda (_tid _h) (error "boom-stage-four")) oracles
                            expected-wait-ms: 5 ttl-ticks: 10
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (let-values (((ok c rr)
                            (resume-microkernel-wave!
                              wt (hash-get r2 "wave_id") cap h-base rlogits 1
                              +dom-frame+ +pol-frame+ abort-on-error?: #f)))
                (check ok => #f)
                (check c => 500)
                (check (hash-get rr "still_suspended") => #f)))
            ;; 2c) Explicit abort with trap_id=#f succeeds (200) and double-abort returns 409
            (let-values (((_ok _c r3)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist score oracles
                            expected-wait-ms: 5 ttl-ticks: 10
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (let ((w3 (hash-get r3 "wave_id")))
                (let-values (((aok ac _ar) (abort-resumable-microkernel-wave! wt w3))
                             ((aok2 ac2 _ar2) (abort-resumable-microkernel-wave! wt w3)))
                  (check aok => #t)
                  (check ac => 200)
                  (check aok2 => #f)
                  (check ac2 => 409))))
            ;; 2d) TTL expiry reap + resume after expiry -> 409
            (let-values (((_ok _c r4)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist score oracles
                            expected-wait-ms: 5 ttl-ticks: 3
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (trap-advance-tick! tbl 5)
              (let ((reap (reap-expired-microkernel-waves! wt)))
                (check (hash-get reap "reaped_count") => 1))
              (let-values (((ok c _rr)
                            (resume-microkernel-wave!
                              wt (hash-get r4 "wave_id") cap h-base rlogits 1
                              +dom-frame+ +pol-frame+)))
                (check ok => #f)
                (check c => 409)))
            (let ((tel (async-wave-table-telemetry wt)))
              (check (hash-get tel "explicit_issued") => 4)
              (check (hash-get tel "explicit_settled") => 4)
              (check (hash-get tel "explicit_active") => 0)
              (check (hash-get tel "explicit_leaked_frames") => 0)
              (check (hash-get tel "active_pins") => 0)
              (check (hash-get tel "conservation_ok") => #t))))

        ;; 3) 8-thread True-SMP concurrent resume race on ONE explicit-frame slot: strictly 1x200 + 7x409!
        (let-values (((_gw wt _env _cb _co _tb probe adp) (%make-fixture)))
          (let ((s (make-f32vector 256 0.25))
                (h (make-f32vector 12 -1.0)))
            (let-values (((ok _c srep)
                          (start-resumable-microkernel-wave!
                            wt +dom-frame+ +pol-frame+ '("sys") s probe h-res 2 adp h
                            2048 slist score oracles
                            expected-wait-ms: 25 ttl-ticks: 10
                            wavefront-dispatch: 'tail-direct suspend-mode: 'explicit-frame)))
              (check ok => #t)
              (let* ((wid (hash-get srep "wave_id"))
                     (ths (map (lambda (i)
                                 (thread-start!
                                   (make-thread
                                     (lambda ()
                                       (let-values (((_rok rc _rrep)
                                                     (resume-microkernel-wave!
                                                       wt wid cap h-base rlogits 1
                                                       +dom-frame+ +pol-frame+)))
                                         rc))
                                     i)))
                               '(0 1 2 3 4 5 6 7)))
                     (codes (map thread-join! ths))
                     (c200 (length (filter (lambda (x) (fx= x 200)) codes)))
                     (c409 (length (filter (lambda (x) (fx= x 409)) codes)))
                     (tel  (async-wave-table-telemetry wt)))
                (check c200 => 1)
                (check c409 => 7)
                (check (hash-get tel "explicit_leaked_frames") => 0)
                (check (hash-get tel "conservation_ok") => #t)))))))

    (test-case "REQ-FRAME-3 & 4: Live TCP ADR-0118 routes, 23-entry manifest, CLI passthrough & LOC gate"
      (let ((disj (verify-route-islands-disjoint)))
        (check (hash-get disj "disjoint") => #t)
        (check (hash-get disj "collision_count") => 0)
        (check (hash-get disj "async_before_micro") => #t)
        (check (hash-get disj "entry_count") => +total-manifest-count+))
      ;; Verify single-binary `kontinuum mesh --checkpoint-on-exit` passthrough (`REQ-IDWR-86`)
      (let-values (((mode rest)
                    (parse-kontinuum-cli-command '("mesh" "--checkpoint-on-exit" "--port" "19480"))))
        (check mode => 'mesh)
        (check rest => '("--checkpoint-on-exit" "--port" "19480")))
      (check (and (%find-sub (kontinuum-usage-string) "--checkpoint-on-exit" 0) #t) => #t)
      ;; LOC gate on modified server module (< 800L)
      (let ((aw-loc (%count-file-lines "server/delta-strata/async-microkernel-wave.ss")))
        (displayln "PHASE83_ASYNC_WAVE_LOC=" aw-loc)
        (check (< aw-loc 800) => #t))
      ;; Live loopback TCP test of all 4 ADR-0118 Island-2 routes
      (let-values (((gw _wt _env _cb _co _tb _pr _adp)
                    (%make-fixture
                      emmu-disp: (lambda (m p _b)
                                   (values 200 "application/json"
                                           (tl-to-json (hash ("ok" #t) ("method" m) ("path" p))))))))
        (let ((srv (start-unified-serving-http-listener! gw port: 0)))
          (unwind-protect
            (let ((port (unified-serving-http-listener-port srv)))
              ;; Tenant-guarded ADR-0118 POST routes: missing/overflow -> 403, valid -> 200, GET/smuggle -> 404
              (for-each
                (lambda (p)
                  (let-values (((c-miss _b1) (%tcp-req port "POST" p "{}"))
                               ((c-ovf  _b2) (%tcp-req port "POST" p "{\"tenant_domain\":4294967296}"))
                               ((c-zero _b3) (%tcp-req port "POST" p "{\"tenant_domain\":0}"))
                               ((c-ok   _b4) (%tcp-req port "POST" p "{\"tenant_domain\":42}"))
                               ((c-get  _b5) (%tcp-req port "GET" p ""))
                               ((c-smug _b6) (%tcp-req port "POST" (string-append p "-evil") "{\"tenant_domain\":42}")))
                    (check c-miss => 403)
                    (check c-ovf => 403)
                    (check c-zero => 403)
                    (check c-ok => 200)
                    (check c-get => 404)
                    (check c-smug => 404)))
                '("/v1/emmu/sessions/resumable-wave"
                  "/v1/emmu/sessions/resumable-wave/resume"))
              ;; Operator telemetry GET & reaper POST (`ADR-0118`, Audit F18)
              (let-values (((ct-ok   _1) (%tcp-req port "GET" "/v1/emmu/sessions/silicon-bank/telemetry" ""))
                           ((ct-post _2) (%tcp-req port "POST" "/v1/emmu/sessions/silicon-bank/telemetry" "{}"))
                           ((ct-smug _3) (%tcp-req port "GET" "/v1/emmu/sessions/silicon-bank/telemetry/x" ""))
                           ((cr-ok   _4) (%tcp-req port "POST" "/v1/emmu/sessions/silicon-bank/reap" "{\"force_evict_count\":2}"))
                           ((cr-get  _5) (%tcp-req port "GET" "/v1/emmu/sessions/silicon-bank/reap" ""))
                           ((cr-smug _6) (%tcp-req port "POST" "/v1/emmu/sessions/silicon-bank/reap-evil" "{}")))
                (check ct-ok => 200)
                (check ct-post => 404)
                (check ct-smug => 404)
                (check cr-ok => 200)
                (check cr-get => 404)
                (check cr-smug => 404)))
            (stop-unified-serving-http-listener! srv)))))))
