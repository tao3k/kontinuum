;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Tail-Resumptive Effect Fast-Path,
;;; Opt-In Zero-Capture Wavefront Fork Mode, Subspace Head Scorer Split &
;;; Cross-Island Route Convergence (`ADR-0129`, `REQ-TAIL-1..5`, Phase 82).

(import :std/test
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-http
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/subspace-wavefront
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/subspace-head-bank
        :tao3k/kontinuum/server/delta-strata/subspace-head-scorer
        :tao3k/kontinuum/server/delta-strata/unified-http-listener)

(export tail-resumptive-wave-and-route-convergence-test)

(def +dom-tail+  42)
(def +pol-tail+  "policy-adr-0129")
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

(def (%make-cart cid diag bias)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 bias)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid +dom-tail+ +pol-tail+ 1 16 16 256 #f a b (list cid))))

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
                    12 8 +dom-tail+ +pol-tail+ +src-mod+
                    slack-budget-us: 50000)))
      (let-values (((_os _cs slab)
                    (pack-expert-q2-0-emmu 6 0 4 32 (make-f32vector 128 0.6)
                                           +dom-tail+ +pol-tail+ +src-mod+)))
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
                        4 2 12 16 8 4 wd wu +dom-tail+ +pol-tail+ +src-mod+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-82" +src-mod+ +dst-mod+ 8 12 4
                        +dom-tail+ +pol-tail+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-tail+ +pol-tail+ +src-mod+ +dst-mod+ cbank coord tbl)))
          (let ((wt (new-async-microkernel-wave-table env)))
            (values (new-unified-serving-gateway wt
                      emmu-dispatcher: emmu-disp
                      idwr-dispatcher: idwr-disp)
                    wt env cbank coord tbl probe adp)))))))

(def tail-resumptive-wave-and-route-convergence-test
  (test-suite "ADR-0129 Tail-Resumptive Wave Fast-Path, Scorer Split & Route Convergence"

    (test-case "REQ-TAIL-1: All 5 tail-resumptive handlers use Koka tail-effect-handler"
      (let-values (((_gw _wt _env cbank coord tbl _probe adp) (%make-fixture)))
        (let ((h-cart (make-cartridge-mount-effect-handler cbank))
              (h-pred (make-lookahead-predict-effect-handler))
              (h-disp (make-lookahead-dispatch-effect-handler coord))
              (h-grft (make-latent-graft-effect-handler adp +dom-tail+ +pol-tail+))
              (h-narr (make-subspace-narrow-effect-handler 2048))
              (h-trap (make-trap-suspend-effect-handler tbl +dom-tail+ +pol-tail+ +src-mod+ +dst-mod+))
              (h-ms   (make-multishot-wavefront-fork-handler
                        (list (cons "ok" (lambda (_) #t)))))
              (h-td   (make-tail-wavefront-fork-handler
                        (list (cons "ok" (lambda (_) #t))))))
          (check (tail-effect-handler? (cdr h-cart)) => #t)
          (check (tail-effect-handler? (cdr h-pred)) => #t)
          (check (tail-effect-handler? (cdr h-disp)) => #t)
          (check (tail-effect-handler? (cdr h-grft)) => #t)
          (check (tail-effect-handler? (cdr h-narr)) => #t)
          (check (tail-effect-handler? (cdr h-trap)) => #f)
          (check (procedure? (cdr h-trap)) => #t)
          (check (tail-effect-handler? (cdr h-ms)) => #f)
          (check (tail-effect-handler? (cdr h-td)) => #t))
        ;; Pure Plane-2 capture accounting policy
        (check (length +microkernel-tail-effect-tags+) => 5)
        (for-each
          (lambda (tag)
            (check (classify-microkernel-effect-tag tag 'multishot) => 'tail)
            (check (effect-tag-tail-resumptive? tag 'tail-direct) => #t))
          +microkernel-tail-effect-tags+)
        (check (classify-microkernel-effect-tag 'emmu/trap-syscall-suspend 'tail-direct) => 'suspend)
        (check (classify-microkernel-effect-tag 'emmu/fork-wavefront-branches 'multishot) => 'multishot)
        (check (classify-microkernel-effect-tag 'emmu/fork-wavefront-branches 'tail-direct) => 'tail)
        (let ((s-ms (summarize-wave-capture-reduction #t 4 'multishot))
              (s-td (summarize-wave-capture-reduction #t 4 'tail-direct)))
          (check (hash-get s-ms "sync_legacy_ops") => 10)
          (check (hash-get s-ms "sync_optimized_ops") => 5)
          (check (hash-get s-td "sync_optimized_ops") => 0)
          (check (hash-get s-ms "async_start_legacy_ops") => 4)
          (check (hash-get s-ms "async_start_optimized_ops") => 1)
          (check (hash-get s-ms "async_resume_legacy_ops") => 7)
          (check (hash-get s-ms "async_resume_optimized_ops") => 6)
          (check (hash-get s-td "async_resume_optimized_ops") => 1))))

    (test-case "REQ-TAIL-2: Sync & async waves show exact observational equivalence and fast tail-direct speedup"
      (let-values (((_gw wt env _cb _co _tb probe adp) (%make-fixture))
                   ((_ok _c cap _m)
                    (pack-latent-capsule-u8
                      (make-f32vector 8 0.6) 1 8 +dom-tail+ +src-mod+ +dst-mod+ +pol-tail+)))
        (let* ((hbk     (new-i8mm-head-bank max-slots: 4))
               (cands   (u32vector 10 11 12 13 14 15 16 17))
               (slist   '(10 11 12 13 14 15 16 17))
               (h-res   (make-f32vector 16 1.0))
               (h-base  (make-f32vector 12 0.25))
               (rlogits (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
               (oracles (list (cons "ge-11" (lambda (b) (>= (hash-get b "token_id") 11)))))
               (s-ms    (make-f32vector 256 0.25))
               (h-ms    (make-f32vector 12 -1.0))
               (s-td    (make-f32vector 256 0.25))
               (h-td    (make-f32vector 12 -1.0)))
          (unwind-protect
            (begin
              ;; Fail-closed invalid dispatch mode -> HTTP 400
              (let-values (((bad-ok bad-c bad-r)
                            (execute-epistemic-microkernel-wave!
                              env +dom-tail+ +pol-tail+ '("sys") s-ms probe h-res 2 rlogits 1
                              adp cap h-base h-ms 2048 slist (lambda (tid _h) (* 1.0 tid)) oracles
                              wavefront-dispatch: 'bogus)))
                (check bad-ok => #f)
                (check bad-c => 400)
                (check (hash-get bad-r "error") => "invalid-wavefront-dispatch-mode"))
              (let-values (((bad-ok2 bad-c2 _bad-r2)
                            (start-resumable-microkernel-wave!
                              wt +dom-tail+ +pol-tail+ '("sys") s-ms probe h-res 2 adp h-ms
                              2048 slist (lambda (tid _h) (* 1.0 tid)) oracles
                              wavefront-dispatch: 'bogus)))
                (check bad-ok2 => #f)
                (check bad-c2 => 400))

              ;; Warm up the resident C11 I8MM Q6_K head first so sync wave times reflect pure orchestration
              (let-values (((_s1 _s2 warm-fn _s3)
                            (make-resident-adr0113-wavefront-scorer
                              hbk 2048 256 cands +dom-tail+ alloc-max-reqs: 1 alloc-max-cands: 16)))
                (warm-fn 10 h-base))

              ;; Sync wave: `'multishot` vs `'tail-direct` (fresh `env`/`coord` per wave, shared warm `hbk`)
              (let-values (((_g2 _w2 env-td _cb2 _co2 _tb2 probe-td adp-td) (%make-fixture))
                           ((_a1 _a2 fn-ms _a3)
                            (make-resident-adr0113-wavefront-scorer
                              hbk 2048 256 cands +dom-tail+ alloc-max-reqs: 1 alloc-max-cands: 16))
                           ((_b1 _b2 fn-td _b3)
                            (make-resident-adr0113-wavefront-scorer
                              hbk 2048 256 cands +dom-tail+ alloc-max-reqs: 1 alloc-max-cands: 16)))
                (let* ((res-before (hash-get (effect-handler-metrics) "effect_resumes"))
                       (t0 (%now-ms)))
                  (let-values (((ok-m c-m rec-m)
                                (execute-epistemic-microkernel-wave!
                                  env +dom-tail+ +pol-tail+ '("sys" "ctx") s-ms probe h-res 2
                                  rlogits 1 adp cap h-base h-ms 2048 slist fn-ms oracles
                                  req-wavefront-width: 4 wavefront-dispatch: 'multishot)))
                    (let* ((dt-ms (- (%now-ms) t0))
                           (t1 (%now-ms)))
                      (let-values (((ok-t c-t rec-t)
                                    (execute-epistemic-microkernel-wave!
                                      env-td +dom-tail+ +pol-tail+ '("sys" "ctx") s-td probe-td h-res 2
                                      rlogits 1 adp-td cap h-base h-td 2048 slist fn-td oracles
                                      req-wavefront-width: 4 wavefront-dispatch: 'tail-direct)))
                        (let* ((dt-td (- (%now-ms) t1))
                               (res-after (hash-get (effect-handler-metrics) "effect_resumes"))
                               (wf-m (hash-get rec-m "wavefront"))
                               (wf-t (hash-get rec-t "wavefront")))
                          (check ok-m => #t) (check c-m => 200)
                          (check ok-t => #t) (check c-t => 200)
                          (check (hash-get rec-m "forked_k") => 4)
                          (check (hash-get rec-m "disposed_k") => 4)
                          (check (hash-get rec-t "forked_k") => 0)
                          (check (hash-get rec-t "disposed_k") => 0)
                          (check (hash-get wf-m "dispatch_mode") => "multishot")
                          (check (hash-get wf-t "dispatch_mode") => "tail-direct")
                          (check (hash-get wf-t "branches_evaluated") => 4)
                          ;; Bit-identical winner & state seal!
                          (check (wavefront-winner-equiv? wf-m wf-t) => #t)
                          (check (hash-get rec-m "s_seal_hex") => (hash-get rec-t "s_seal_hex"))
                          ;; Monotonic effect_resumes preserved for tail handlers!
                          (check (> (- res-after res-before) 10) => #t)
                          ;; Tail-direct sync wave should complete dramatically faster than multishot
                          (check (< dt-td dt-ms) => #t)
                          (displayln "PHASE82_SYNC_WAVE multishot_ms=" dt-ms
                                     " tail_direct_ms=" dt-td
                                     " speedup_x=" (if (> dt-td 0.0) (/ dt-ms dt-td) 0.0))))))))

                ;; Total prune 422 observational equivalence (`0-ULP` untouched)
                (let-values (((_gp1 _wp1 env-p1 _cbp1 _cop1 _tbp1 pr-p1 adp-p1) (%make-fixture))
                             ((_gp2 _wp2 env-p2 _cbp2 _cop2 _tbp2 pr-p2 adp-p2) (%make-fixture)))
                  (let* ((s-p1 (make-f32vector 256 0.5))
                         (s-p2 (make-f32vector 256 0.5))
                         (deny-oracles (list (cons "never" (lambda (_) #f)))))
                    (let-values (((op1 cp1 rp1)
                                  (execute-epistemic-microkernel-wave!
                                    env-p1 +dom-tail+ +pol-tail+ '("sys") s-p1 pr-p1 h-res 2 rlogits 1
                                    adp-p1 cap h-base (make-f32vector 12 -1.0) 2048 slist
                                    (lambda (tid _h) (* 1.0 tid)) deny-oracles
                                    req-wavefront-width: 3 wavefront-dispatch: 'multishot))
                                 ((op2 cp2 rp2)
                                  (execute-epistemic-microkernel-wave!
                                    env-p2 +dom-tail+ +pol-tail+ '("sys") s-p2 pr-p2 h-res 2 rlogits 1
                                    adp-p2 cap h-base (make-f32vector 12 -1.0) 2048 slist
                                    (lambda (tid _h) (* 1.0 tid)) deny-oracles
                                    req-wavefront-width: 3 wavefront-dispatch: 'tail-direct)))
                      (check op1 => #f) (check cp1 => 422)
                      (check op2 => #f) (check cp2 => 422)
                      (check (wavefront-winner-equiv? (hash-get rp1 "wavefront")
                                                      (hash-get rp2 "wavefront")) => #t)
                      (check (hash-get rp1 "s_seal_hex") => (hash-get rp2 "s_seal_hex")))))

                ;; Async wave Phase A + Phase B timing: `'multishot` vs `'tail-direct`
                (let-values (((_ga1 wt-a1 _ea1 _cba1 _coa1 _tba1 pr-a1 adp-a1) (%make-fixture))
                             ((_ga2 wt-a2 _ea2 _cba2 _coa2 _tba2 pr-a2 adp-a2) (%make-fixture)))
                  (let ((ts1 (%now-ms)))
                    (let-values (((_k1 _k2 srec-m)
                                  (start-resumable-microkernel-wave!
                                    wt-a1 +dom-tail+ +pol-tail+ '("sys") (make-f32vector 256 0.25)
                                    pr-a1 h-res 2 adp-a1 (make-f32vector 12 -1.0) 2048 slist
                                    (lambda (tid _h) (* 1.0 tid)) oracles
                                    req-wavefront-width: 4 wavefront-dispatch: 'multishot)))
                      (let ((tr1 (%now-ms)))
                        (let-values (((rm-ok rm-c rm-rec)
                                      (resume-microkernel-wave!
                                        wt-a1 (hash-get srec-m "wave_id") cap h-base rlogits 1
                                        +dom-tail+ +pol-tail+)))
                          (let* ((as-ms (- tr1 ts1))
                                 (ar-ms (- (%now-ms) tr1))
                                 (ts2 (%now-ms)))
                            (let-values (((_k3 _k4 srec-t)
                                          (start-resumable-microkernel-wave!
                                            wt-a2 +dom-tail+ +pol-tail+ '("sys") (make-f32vector 256 0.25)
                                            pr-a2 h-res 2 adp-a2 (make-f32vector 12 -1.0) 2048 slist
                                            (lambda (tid _h) (* 1.0 tid)) oracles
                                            req-wavefront-width: 4 wavefront-dispatch: 'tail-direct)))
                              (let ((tr2 (%now-ms)))
                                (let-values (((rt-ok rt-c rt-rec)
                                              (resume-microkernel-wave!
                                                wt-a2 (hash-get srec-t "wave_id") cap h-base rlogits 1
                                                +dom-tail+ +pol-tail+)))
                                  (let ((as-td (- tr2 ts2))
                                        (ar-td (- (%now-ms) tr2)))
                                    (check rm-ok => #t) (check rm-c => 200)
                                    (check rt-ok => #t) (check rt-c => 200)
                                    (check (wavefront-winner-equiv?
                                             (hash-get rm-rec "wavefront")
                                             (hash-get rt-rec "wavefront")) => #t)
                                    (check (< ar-td ar-ms) => #t)
                                    (displayln "PHASE82_ASYNC_WAVE start_ms=" as-ms
                                               " resume_ms_multishot=" ar-ms
                                               " start_td=" as-td
                                               " resume_ms_tail_direct=" ar-td
                                               " resume_speedup_x=" (if (> ar-td 0.0) (/ ar-ms ar-td) 0.0)))))))))))))
            (i8mm-head-bank-drain! hbk)))))

    (test-case "REQ-TAIL-3: Extracted subspace-head-scorer enforces budget-bytes: & slims core bank < 600L"
      (let ((bank-loc (%count-file-lines "server/delta-strata/subspace-head-bank.ss"))
            (scr-loc  (%count-file-lines "server/delta-strata/subspace-head-scorer.ss")))
        (check (< bank-loc +head-bank-core-loc-ceiling+) => #t)
        (check (< scr-loc 400) => #t)
        (displayln "PHASE82_SPLIT_LOC bank_loc=" bank-loc " scorer_loc=" scr-loc))
      (let ((hbk (new-i8mm-head-bank max-slots: 2))
            (y   (make-f32vector 256 0.25))
            (dom (u32vector +dom-tail+))
            (cnd (u32vector 10 11 12 13)))
        (unwind-protect
          (begin
            ;; Tiny budget -> fail-closed 503 via extracted scorer passthrough
            (let-values (((ok1 c1 _r1)
                          (run-resident-adr0113-sparse-q6k-cegar-step!
                            hbk 2048 256 y dom cnd 1 1 +dom-tail+ budget-bytes: 1024)))
              (check ok1 => #f)
              (check c1 => 503))
            ;; Negative budget on scorer builder -> 400
            (let-values (((ok2 c2 _r2)
                          (make-resident-adr0113-wavefront-scorer
                            hbk 2048 256 cnd +dom-tail+ budget-bytes: -5)))
              (check ok2 => #f)
              (check c2 => 400))
            ;; Sufficient budget -> 200 live ARM64 I8MM hit/miss + zero leaks
            (let ((need (estimate-head-handle-total-bytes 2048 256 1 4)))
              (let-values (((ok3 c3 r3)
                            (run-resident-adr0113-sparse-q6k-cegar-step!
                              hbk 2048 256 y dom cnd 1 1 +dom-tail+ budget-bytes: need)))
                (check ok3 => #t)
                (check c3 => 200)
                (check (hash-get r3 "nan_count") => 0))))
          (let-values (((_cl rem) (i8mm-head-bank-drain! hbk)))
            (check rem => 0)))))

    (test-case "REQ-TAIL-4: Live TCP verification of ADR-0117 (2) & REQ-IDWR-81..84 (4) routes + F12/F13 seals"
      (let ((disj (verify-route-islands-disjoint)))
        (check (hash-get disj "disjoint") => #t)
        (check (hash-get disj "entry_count") => +total-manifest-count+))
      (check (length (strict-island-three-post-routes)) => +island-three-exact-post-count+)
      (check (length (strict-island-three-get-routes)) => +island-three-exact-get-count+)
      (let-values (((gw _wt _env _cb _co _tb _pr _adp)
                    (%make-fixture
                      emmu-disp: (lambda (_m p _b)
                                   (values 200 "application/json"
                                           (tl-to-json (hash ("ok" #t) ("island" 2) ("path" p)))))
                      idwr-disp: (lambda (m p _b)
                                   (values 200 "application/json"
                                           (tl-to-json (hash ("ok" #t) ("island" 3) ("method" m) ("path" p))))))))
        (let ((srv (start-unified-serving-http-listener! gw port: 0)))
          (unwind-protect
            (let ((port (unified-serving-http-listener-port srv)))
              ;; 1) ADR-0117 Island-2 routes: valid tenant -> 200, invalid/missing -> 403
              (for-each
                (lambda (p)
                  (let-values (((c-bad _b1) (%tcp-req port "POST" p "{}"))
                               ((c-ok  _b2) (%tcp-req port "POST" p "{\"tenant_domain\":42}")))
                    (check c-bad => 403)
                    (check c-ok => 200)))
                '("/v1/emmu/sessions/firewall"
                  "/v1/emmu/sessions/escape-residency-wave"))
              ;; 2) REQ-IDWR-81..84 Island-3 POST paged-bank routes: F12 tenant seal 403, valid 200, wrong method 404, smuggle 404
              (for-each
                (lambda (p)
                  (let-values (((c-miss _b1) (%tcp-req port "POST" p "{}"))
                               ((c-ovf  _b2) (%tcp-req port "POST" p "{\"tenant_domain\":4294967296}"))
                               ((c-ok   _b3) (%tcp-req port "POST" p "{\"tenant_domain\":7}"))
                               ((c-get  _b4) (%tcp-req port "GET" p ""))
                               ((c-smug _b5) (%tcp-req port "POST" (string-append p "-evil") "{\"tenant_domain\":7}")))
                    (check c-miss => 403)
                    (check c-ovf => 403)
                    (check c-ok => 200)
                    (check c-get => 404)
                    (check c-smug => 404)))
                '("/v1/mesh/emmu/paged-bank/checkpoint"
                  "/v1/mesh/emmu/paged-bank/rehydrate"
                  "/v1/mesh/emmu/paged-bank/compact"))
              ;; 3) REQ-IDWR-81..84 Island-3 GET /v1/mesh/emmu/paged-bank: GET -> 200, POST -> 404, suffix smuggle -> 404
              (let-values (((cg-ok   _b1) (%tcp-req port "GET" "/v1/mesh/emmu/paged-bank"))
                           ((cg-post _b2) (%tcp-req port "POST" "/v1/mesh/emmu/paged-bank" "{\"tenant_domain\":7}"))
                           ((cg-smug _b3) (%tcp-req port "GET" "/v1/mesh/emmu/paged-bank-evil")))
                (check cg-ok => 200)
                (check cg-post => 404)
                (check cg-smug => 404)))
            (stop-unified-serving-http-listener! srv)))))))
