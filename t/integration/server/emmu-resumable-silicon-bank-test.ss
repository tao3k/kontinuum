;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Hardware E2E, Red-Team & 8x Actor-Fanout Stress Suite
;;; for ADR-0118 (Pressure-Resumable Resident Dual-Substrate Silicon Bank).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving)

(export emmu-resumable-silicon-bank-test)

(def (mk-rsb-inputs n-reqs seq-len hdim (tenant 7))
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs tenant))
         (seals (make-u64vector n-reqs 9001))
         (sw    (quotient (+ b-log 31) 32))
         (spine (make-u32vector sw 0))
         (surp  (make-f32vector b-log 0.14)))
    (let lp-r ((r 0))
      (when (< r n-reqs)
        (let ((base (* r seq-len)))
          (let lp-t ((t 0))
            (when (< t seq-len)
              (let ((idx (+ base t)))
                (u32vector-set! toks idx (if (< t 8) (+ 100 t) (+ 1000 idx)))
                (when (< t 2)
                  (let ((w (quotient idx 32))
                        (bit (bitwise-and idx 31)))
                    (u32vector-set! spine w (bitwise-ior (u32vector-ref spine w)
                                                         (arithmetic-shift 1 bit)))
                    (f32vector-set! surp idx 0.92)))
                (let lp-d ((d 0))
                  (when (< d hdim)
                    (f32vector-set! x (+ (* idx hdim) d)
                                    (* 0.01 (exact->inexact (+ 1 (modulo (+ idx d) 17)))))
                    (lp-d (+ d 1)))))
              (lp-t (+ t 1)))))
        (lp-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (mk-rsb-cands cc)
  (let ((v (make-u32vector cc 0)))
    (let lp ((i 0))
      (when (< i cc)
        (u32vector-set! v i (* i 4))
        (lp (+ i 1))))
    v))

(def (mk-test-gateway)
  (let* ((bank (make-gdn-cartridge-bank max-composed: 8))
         (tbl  (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord) (new-lookahead-prefetch-coordinator 12 8 42 "pol-9001" "src-m")))
      (let-values (((_oe _ce env) (new-epistemic-microkernel-env 42 "pol-9001" "src-m" "dst-m" bank coord tbl)))
        (let ((wt (new-async-microkernel-wave-table env)))
          (new-unified-serving-gateway wt))))))

(def emmu-resumable-silicon-bank-test
  (test-suite "ADR-0118 Pressure-Resumable Resident Dual-Substrate Silicon Bank"

    (test-case "1. Pure-C11 caps and live macOS Mach VM UMA probe"
      (check (emmu-has-resumable-silicon-bank?) => #t)
      (check (resumable-silicon-bank-caps) => +rsb-cap-all+)
      (let ((p (plan-wave-lifecycle 7))
            (pnom (plan-wave-lifecycle 7 override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
        (check (cdr (assq 'live-probe-ok? p)) => #t)
        (check (> (cdr (assq 'live-avail-mib p)) 0) => #t)
        (check (and (memq (cdr (assq 'wave-action p)) '(exec-accel park-pressure)) #t) => #t)
        (check (eq? (cdr (assq 'wave-action pnom)) 'exec-accel) => #t))
      (let ((pbad (plan-wave-lifecycle 0)))
        (check (eq? (cdr (assq 'wave-action pbad)) 'reject-tenant) => #t)
        (check (cdr (assq 'pinned-leases-required pbad)) => 0)))

    (test-case "2. Live Apple Silicon Metal 3 + ARM64 I8MM Resident Bank: Cold Miss -> Warm Hit -> Leak-Proof Drain"
      (let* ((bk (make-dual-silicon-bank max-slots: 4))
             (reg (make-resumable-wave-registry max-parked: 16))
             (n-layers 4) (n-experts 32) (hdim 512) (sffn 256) (shffn 256)
             (top-k 4) (vocab 4096) (n-reqs 4) (seq-len 32) (cc 128)
             (cands (mk-rsb-cands cc)))
        (let-values (((x toks doms seals spine surp) (mk-rsb-inputs n-reqs seq-len hdim)))
          ;; Wave 1: cold miss -> opens Metal 3 MoE ring + ARM64 I8MM head
          (let ((r1 (execute-resident-resumable-wave!
                      bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
                      x toks doms seals spine surp cands n-reqs seq-len 2
                      auto-tier-requested?: #t
                      override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
            (check (cdr (assq 'ok? r1)) => #t)
            (check (cdr (assq 'http-code r1)) => 200)
            (check (cdr (assq 'cache-hit? r1)) => #f)
            (check (cdr (assq 'prot-bypass r1)) => 0)
            (check (cdr (assq 'nan-count r1)) => 0)
            (check (cdr (assq 'q2-active-after? r1)) => #t)
            (check (> (cdr (assq 'escape-multiplier-x r1)) 1.0) => #t))
          ;; Wave 2: warm resident cache hit (0 Metal allocs, 0 Q6_K opens!)
          (let ((r2 (execute-resident-resumable-wave!
                      bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
                      x toks doms seals spine surp cands n-reqs seq-len 2
                      auto-tier-requested?: #t
                      override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
            (check (cdr (assq 'ok? r2)) => #t)
            (check (cdr (assq 'http-code r2)) => 200)
            (check (cdr (assq 'cache-hit? r2)) => #t)
            (check (cdr (assq 'prot-bypass r2)) => 0)
            (check (cdr (assq 'nan-count r2)) => 0))
          ;; Verify bank conservation before and after drain
          (let ((t1 (dual-silicon-bank-telemetry bk)))
            (check (cdr (assq 'conservation-ok? t1)) => #t)
            (check (cdr (assq 'opened-total t1)) => 1)
            (check (cdr (assq 'idle-slots t1)) => 1)
            (check (cdr (assq 'hits t1)) => 1)
            (check (cdr (assq 'misses t1)) => 1))
          (let ((drained (dual-silicon-bank-drain! bk))
                (t2 (dual-silicon-bank-telemetry bk)))
            (check drained => 1)
            (check (cdr (assq 'conservation-ok? t2)) => #t)
            (check (cdr (assq 'opened-total t2)) => (cdr (assq 'closed-total t2)))
            (check (cdr (assq 'idle-slots t2)) => 0)))))

    (test-case "3. Live UMA Pressure Auto-Park + Idle Drain + Cross-Thread Actor-Fanout Resume + Quarantine Resume"
      (let* ((bk (make-dual-silicon-bank max-slots: 4))
             (reg (make-resumable-wave-registry max-parked: 16))
             (n-layers 4) (n-experts 32) (hdim 512) (sffn 256) (shffn 256)
             (top-k 4) (vocab 4096) (n-reqs 4) (seq-len 32) (cc 128)
             (cands (mk-rsb-cands cc)))
        (let-values (((x toks doms seals spine surp) (mk-rsb-inputs n-reqs seq-len hdim 11)))
          ;; Seed 1 idle resident slot for tenant 11
          (let ((w0 (execute-resident-resumable-wave!
                      bk reg 11 n-layers n-experts hdim sffn shffn top-k vocab
                      x toks doms seals spine surp cands n-reqs seq-len 1
                      override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
            (check (cdr (assq 'ok? w0)) => #t))
          ;; Critical UMA pressure -> auto-park (202, pinned=0) + evict idle slot!
          (let* ((pk1 (execute-resident-resumable-wave!
                        bk reg 11 n-layers n-experts hdim sffn shffn top-k vocab
                        x toks doms seals spine surp cands n-reqs seq-len 2
                        override-uma?: #t override-avail-mib: 1536 override-pressure-level: 2
                        now-ms: 10000))
                 (cid1 (cdr (assq 'checkpoint-id pk1)))
                 (btel (dual-silicon-bank-telemetry bk)))
            (check (cdr (assq 'ok? pk1)) => #t)
            (check (cdr (assq 'http-code pk1)) => 202)
            (check (cdr (assq 'wave-action pk1)) => 'park-pressure)
            (check (cdr (assq 'pinned-leases pk1)) => 0)
            (check (cdr (assq 'evicted-idle-slots pk1)) => 1)
            (check (cdr (assq 'idle-slots btel)) => 0)
            (check (cdr (assq 'conservation-ok? btel)) => #t)
            ;; Cross-thread Actor-Fanout resume once pressure recovers
            (let* ((th (spawn
                         (lambda ()
                           (resume-parked-silicon-wave!
                             bk reg cid1 11
                             live-firewall-quarantined?: #f
                             override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                             now-ms: 12000))))
                   (res (thread-join! th)))
              (check (cdr (assq 'ok? res)) => #t)
              (check (cdr (assq 'http-code res)) => 200)
              (check (cdr (assq 'resume-decision res)) => 'resume-exec-accel)
              (check (cdr (assq 'prot-bypass res)) => 0)
              (check (cdr (assq 'nan-count res)) => 0)))
          ;; Park second wave, then trip Causal Firewall while parked -> forced 0-ULP quarantine resume!
          (let* ((pk2 (execute-resident-resumable-wave!
                        bk reg 11 n-layers n-experts hdim sffn shffn top-k vocab
                        x toks doms seals spine surp cands n-reqs seq-len 2
                        override-uma?: #t override-avail-mib: 1536 override-pressure-level: 2
                        now-ms: 20000))
                 (cid2 (cdr (assq 'checkpoint-id pk2)))
                 (qres (resume-parked-silicon-wave!
                         bk reg cid2 11
                         live-firewall-quarantined?: #t
                         override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                         now-ms: 21000)))
            (check (cdr (assq 'ok? qres)) => #t)
            (check (cdr (assq 'http-code qres)) => 200)
            (check (cdr (assq 'resume-decision qres)) => 'resume-exec-quarantine)
            (check (cdr (assq 'effective-audit-exact? qres)) => #t)
            (check (cdr (assq 'q2-active-after? qres)) => #f)
            (check (<= (abs (- (cdr (assq 'escape-multiplier-x qres)) 1.0)) 1e-6) => #t)
            (check (cdr (assq 'nan-count qres)) => 0)
            (check (cdr (assq 'prot-bypass qres)) => 0))
          (dual-silicon-bank-drain! bk)
          (let ((tf (dual-silicon-bank-telemetry bk)))
            (check (cdr (assq 'conservation-ok? tf)) => #t)
            (check (cdr (assq 'opened-total tf)) => (cdr (assq 'closed-total tf)))))))

    (test-case "4. Unified 3-Island Gateway HTTP/1.1 + Firewall-Tripped-While-Parked + Red-Team (403/409/410/202)"
      (reset-emmu-session-telemetry!)
      (let ((gw (mk-test-gateway)))
        ;; Red-Team F12 u32 tenant seal: 0 and 2^32 rejected 403
        (let-values (((c1 _ct1 _b1)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 0)))))
                     ((c2 _ct2 _b2)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 4294967296))))))
          (check c1 => 403)
          (check c2 => 403))
        ;; Warm resident bank: wave 1 miss -> wave 2 hit
        (let-values (((c1 _ct1 b1)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 42)
                                          ("override_uma" #t)
                                          ("override_avail_mib" 16384)
                                          ("override_pressure_level" 0)))))
                     ((c2 _ct2 b2)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 42)
                                          ("override_uma" #t)
                                          ("override_avail_mib" 16384)
                                          ("override_pressure_level" 0))))))
          (let ((j1 (tl-parse-json b1))
                (j2 (tl-parse-json b2)))
            (check c1 => 200)
            (check (hash-get j1 "cache_hit") => #f)
            (check c2 => 200)
            (check (hash-get j2 "cache_hit") => #t)))
        ;; Critical UMA pressure -> 202 auto-park + idle eviction
        (let-values (((cp _ctp bp)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 42)
                                          ("override_uma" #t)
                                          ("override_avail_mib" 1024)
                                          ("override_pressure_level" 2)
                                          ("ttl_ms" 5000)
                                          ("now_ms" 1000))))))
          (let* ((jp (tl-parse-json bp))
                 (cid (hash-get jp "checkpoint_id")))
            (check cp => 202)
            (check (hash-get jp "wave_action") => "park-pressure")
            (check (hash-get jp "pinned_leases") => 0)
            (check (hash-get jp "evicted_idle_slots") => 1)
            ;; Red-Team: cross-tenant hijack (tenant 99 != owner 42) -> 403
            (let-values (((ch _cth _bh)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/resumable-wave/resume"
                            (tl-to-json (hash ("tenant_domain" 99)
                                              ("checkpoint_id" cid)
                                              ("now_ms" 1500))))))
              (check ch => 403))
            ;; Still pressured -> 202 stay-parked-pressure
            (let-values (((cs _cts bs)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/resumable-wave/resume"
                            (tl-to-json (hash ("tenant_domain" 42)
                                              ("checkpoint_id" cid)
                                              ("override_uma" #t)
                                              ("override_avail_mib" 1024)
                                              ("override_pressure_level" 2)
                                              ("now_ms" 1500))))))
              (check cs => 202)
              (check (hash-get (tl-parse-json bs) "resume_decision") => "stay-parked-pressure"))
            ;; Trip Tenant 42's live Causal Firewall via ADR-0117 route while parked!
            (let-values (((cfw _ctfw _bfw)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/firewall"
                            (tl-to-json (hash ("tenant_domain" 42) ("action" "trip"))))))
              (check cfw => 200))
            ;; Resume after UMA recovery -> MUST force quarantine execution (escape disabled)!
            (let-values (((cr _ctr br)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/resumable-wave/resume"
                            (tl-to-json (hash ("tenant_domain" 42)
                                              ("checkpoint_id" cid)
                                              ("override_uma" #t)
                                              ("override_avail_mib" 16384)
                                              ("override_pressure_level" 0)
                                              ("now_ms" 2000))))))
              (let ((jr (tl-parse-json br)))
                (check cr => 200)
                (check (hash-get jr "resume_decision") => "resume-exec-quarantine")
                (check (hash-get jr "effective_audit_exact") => #t)
                (check (hash-get jr "allow_escape_compaction") => #f)
                (check (hash-get jr "escape_gain_bps") => 10000)))
            ;; Red-Team: double-resume of already-resumed checkpoint -> 409
            (let-values (((cd _ctd _bd)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/resumable-wave/resume"
                            (tl-to-json (hash ("tenant_domain" 42)
                                              ("checkpoint_id" cid)
                                              ("now_ms" 2500))))))
              (check cd => 409))))
        ;; Red-Team: expired TTL resume -> 410
        (let-values (((cp2 _ctp2 bp2)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/resumable-wave"
                        (tl-to-json (hash ("tenant_domain" 77)
                                          ("override_uma" #t)
                                          ("override_avail_mib" 1024)
                                          ("override_pressure_level" 2)
                                          ("ttl_ms" 1000)
                                          ("now_ms" 5000))))))
          (let ((cid2 (hash-get (tl-parse-json bp2) "checkpoint_id")))
            (check cp2 => 202)
            (let-values (((ce _cte _be)
                          (dispatch-unified-microkernel-serving-route
                            gw "POST" "/v1/emmu/sessions/resumable-wave/resume"
                            (tl-to-json (hash ("tenant_domain" 77)
                                              ("checkpoint_id" cid2)
                                              ("now_ms" 7000))))))
              (check ce => 410))))
        ;; Telemetry & reap routes
        (let-values (((ct _ctt bt)
                      (dispatch-unified-microkernel-serving-route
                        gw "GET" "/v1/emmu/sessions/silicon-bank/telemetry" ""))
                     ((crp _ctrp brp)
                      (dispatch-unified-microkernel-serving-route
                        gw "POST" "/v1/emmu/sessions/silicon-bank/reap"
                        (tl-to-json (hash ("force_evict_count" 4) ("now_ms" 9000))))))
          (check ct => 200)
          (check (hash-get (hash-get (tl-parse-json bt) "bank") "conservation_ok") => #t)
          (check crp => 200)
          (check (hash-get (hash-get (tl-parse-json brp) "bank") "conservation_ok") => #t))))

    (test-case "5. 8-Worker Actor-Fanout Multi-Tenant Concurrency & Conservation Stress"
      (reset-emmu-session-telemetry!)
      (let* ((gw (mk-test-gateway))
             (workers
              (let lp ((i 0) (acc '()))
                (if (>= i 8)
                    (reverse acc)
                    (let ((tid (+ 100 (modulo i 4))))
                      (lp (+ i 1)
                          (cons
                            (spawn
                              (lambda ()
                                (let loop ((step 0) (ok-cnt 0))
                                  (if (>= step 12)
                                      ok-cnt
                                      (let-values (((c _ct _b)
                                                    (dispatch-unified-microkernel-serving-route
                                                      gw "POST" "/v1/emmu/sessions/resumable-wave"
                                                      (tl-to-json
                                                        (hash ("tenant_domain" tid)
                                                              ("override_uma" #t)
                                                              ("override_avail_mib" (if (= (modulo step 5) 4) 1024 16384))
                                                              ("override_pressure_level" (if (= (modulo step 5) 4) 2 0)))))))
                                        (loop (+ step 1) (if (or (= c 200) (= c 202)) (+ ok-cnt 1) ok-cnt)))))))
                            acc))))))
             (results (map thread-join! workers)))
        (for-each (lambda (cnt) (check cnt => 12)) results)
        (let-values (((ct _ctt bt)
                      (dispatch-unified-microkernel-serving-route
                        gw "GET" "/v1/emmu/sessions/silicon-bank/telemetry" "")))
          (check ct => 200)
          (let ((bhash (hash-get (tl-parse-json bt) "bank")))
            (check (hash-get bhash "conservation_ok") => #t)
            (check (hash-get bhash "active_slots") => 0)))))))
