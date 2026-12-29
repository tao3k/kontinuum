;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Unified Multi-Island Serving Plane,
;;; Live C11 ADR-0113 ARM64 I8MM Q6_K Stage-4 Scorer, 8-Thread Actor-Fanout
;;; Concurrent Resume Spin-Barrier Race (`1x200 / 7x409`) & Fail-Closed u32
;;; Tenant Seal (`ADR-0126`, `REQ-SERV-1..5`, Phase 79).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving)

(export unified-serving-and-live-i8mm-async-wave-e2e-test)

(def +dom-good+    42)
(def +dom-other+   77)
(def +dom-u32-mod+ 4294967296)
(def +dom-collide+ (+ 4294967296 42))
(def +dom-u32-max+ 4294967295)
(def +pol-good+    "policy-serving-79-v1")
(def +src-model+   "qwen4-35b-a3b")
(def +dst-model+   "gemma4-27b")

(def (%f32-seal (v : :f32vector))
  (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 v)))

(def (%make-cart cid diag bias)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 bias)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid +dom-good+ +pol-good+ 1 16 16 256 #f a b (list cid))))

(def (%make-serving-fixture)
  (let* ((bank (make-gdn-cartridge-bank max-composed: 16))
         (tbl  (make-empty-trap-syscall-table)))
    (for-each
      (lambda (c)
        (let-values (((ok _c _r) (bank-register-cartridge! bank c)))
          (check ok => #t)))
      (list (%make-cart "sys" 0.90 0.12)
            (%make-cart "ctx" 0.85 0.20)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 +dom-good+ +pol-good+ +src-model+
                    slack-budget-us: 50000)))
      (let-values (((_os _cs slab)
                    (pack-expert-q2-0-emmu 6 0 4 32 (make-f32vector 128 0.6)
                                           +dom-good+ +pol-good+ +src-model+)))
        (lookahead-register-cold-slab! coord slab))
      (let ((wd (make-f32vector 64 0.25))
            (wu (make-f32vector 32 0.0))
            (vs (make-f32vector 32 0.25))
            (sc (make-f32vector 4 1.0))
            (ud (make-f32vector 48 0.30)))
        (f32vector-set! wu 0 4.0) (f32vector-set! wu 4 2.5)
        (let-values (((_op _cp probe)
                      (make-sealed-lookahead-probe
                        4 2 12 16 8 4 wd wu +dom-good+ +pol-good+ +src-model+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-79" +src-model+ +dst-model+ 8 12 4
                        +dom-good+ +pol-good+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-good+ +pol-good+ +src-model+ +dst-model+ bank coord tbl)))
          (let ((wt (new-async-microkernel-wave-table env)))
            (values (new-unified-serving-gateway wt) wt env probe adp coord tbl)))))))

(def (%expect-json-3vals thunk)
  (call-with-values
    thunk
    (lambda vals
      (check (length vals) => 3)
      (check (list-ref vals 1) => "application/json")
      (let ((j (tl-parse-json (list-ref vals 2))))
        (check (hash-table? j) => #t)
        (check (boolean? (hash-get j "ok")) => #t)
        (values (list-ref vals 0) j)))))

(def (%contains-sub? (hay : :string) (needle : :string))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring hay i (fx+ i nn)) needle) #t)
       (else (lp (fx+ i 1)))))))

(def unified-serving-and-live-i8mm-async-wave-e2e-test
  (test-suite "ADR-0126 Unified Serving Plane & Live I8MM Async Wave (REQ-SERV-1..5)"

    (test-case "REQ-SERV-1 (F12 & F12-self): fail-closed 64-bit u32 tenant seal & zero fallback"
      (check (valid-u32-tenant-domain? 1) => #t)
      (check (valid-u32-tenant-domain? +dom-good+) => #t)
      (check (valid-u32-tenant-domain? +dom-u32-max+) => #t)
      (for-each
        (lambda (bad)
          (check (valid-u32-tenant-domain? bad) => #f)
          (let-values (((ok code _msg) (validate-u32-tenant-domain bad)))
            (check ok => #f)
            (check code => 403)))
        (list 0 -1 -999 42.5 "42" #f +dom-u32-mod+ +dom-collide+))
      ;; Cross-tenant u32 alias collision (42 vs 2^32 + 42) -> 403!
      (let-values (((ok1 c1 r1) (authorize-u32-tenant-match +dom-good+ +dom-collide+))
                   ((ok2 c2 _r2) (authorize-u32-tenant-match +dom-good+ 0))
                   ((ok3 c3 _r3) (authorize-u32-tenant-match +dom-good+ +dom-other+))
                   ((ok4 c4 _r4) (authorize-u32-tenant-match +dom-good+ +dom-good+)))
        (check ok1 => #f) (check c1 => 403) (check r1 => "tenant-u32-highword-overflow")
        (check ok2 => #f) (check c2 => 403)
        (check ok3 => #f) (check c3 => 403)
        (check ok4 => #t) (check c4 => 200))
      (check (tenant-pair-distinct-u32? +dom-good+ +dom-other+) => #t)
      (check (tenant-pair-distinct-u32? +dom-good+ +dom-collide+) => #f)
      ;; F12-self fix inside live C11 adapter `run-adr0113-sparse-q6k-cegar-step!`:
      (let ((y (make-f32vector 256 0.25))
            (d (u32vector 42))
            (c (u32vector 10 11 12 13)))
        (let-values (((o0 c0 _r0) (run-adr0113-sparse-q6k-cegar-step! 512 256 y d c 1 1 0))
                     ((oh ch _rh) (run-adr0113-sparse-q6k-cegar-step! 512 256 y d c 1 1 +dom-collide+)))
          (check o0 => #f) (check c0 => 403)
          (check oh => #f) (check ch => 403)))
      ;; Scorer factory rejects 0 and 2^32+42 with 403 before allocation:
      (let-values (((s0 sc0 _sr0) (make-adr0113-wavefront-scorer 512 256 (u32vector 10 11) 0))
                   ((sh sch _srh) (make-adr0113-wavefront-scorer 512 256 (u32vector 10 11) +dom-collide+)))
        (check s0 => #f) (check sc0 => 403)
        (check sh => #f) (check sch => 403)))

    (test-case "REQ-SERV-2: ADR-0114 dominant UMA head governor, CEGAR <= 1 & REQ-EMMU-80..81 ctx bounds"
      ;; Small subspace (150 us) -> inline (4060 us <= 5410 us)
      (let-values (((ok1 c1 p1) (select-uma-head-dispatch-plan 3910 150)))
        (check ok1 => #t) (check c1 => 200)
        (check (hash-get p1 "dispatch_mode") => "inline")
        (check (hash-get p1 "chosen_cost_us") => 4060)
        (check (hash-get p1 "dominates_both") => #t))
      ;; Wide subspace (3200 us) -> async-overlap (5410 us < 7110 us, saves 1700 us)
      (let-values (((ok2 c2 p2) (select-uma-head-dispatch-plan 3910 3200)))
        (check ok2 => #t) (check c2 => 200)
        (check (hash-get p2 "dispatch_mode") => "async-overlap")
        (check (hash-get p2 "chosen_cost_us") => 5410)
        (check (hash-get p2 "saved_vs_inline_us") => 1700)
        (check (hash-get p2 "dominates_both") => #t))
      ;; Audit-exact strictly locks inline even on wide subspace!
      (let-values (((ok3 c3 p3) (select-uma-head-dispatch-plan 3910 3200 audit-exact?: #t)))
        (check ok3 => #t) (check c3 => 200)
        (check (hash-get p3 "dispatch_mode") => "inline")
        (check (hash-get p3 "chosen_cost_us") => 7110))
      ;; Surgical CEGAR conservation & <= 1 round bound
      (let-values (((_a _b g0) (plan-surgical-cegar-round 32 0))
                   ((_c _d g5) (plan-surgical-cegar-round 32 5))
                   ((_e _f ga) (plan-surgical-cegar-round 32 5 audit-exact?: #t)))
        (check (hash-get g0 "surgical_rounds") => 0)
        (check (hash-get g0 "eff_clean_frozen") => 32)
        (check (hash-get g5 "surgical_rounds") => 1)
        (check (hash-get g5 "eff_clean_frozen") => 27)
        (check (hash-get g5 "require_q4k_lock") => #t)
        (check (hash-get ga "surgical_rounds") => 1)
        (check (hash-get ga "eff_dirty_count") => 32)
        (check (hash-get ga "eff_clean_frozen") => 0))
      ;; REQ-EMMU-80..81 context ceiling exact boundaries
      (let-values (((okb cb pb) (evaluate-ctx-ceiling-governor 262144 2048
                                  retention-bps: 2500 router-mass-bps: 5000))
                   ((o1 c1 _r1) (evaluate-ctx-ceiling-governor 262145 8192))
                   ((o2 c2 _r2) (evaluate-ctx-ceiling-governor 4096 2047))
                   ((o3 c3 _r3) (evaluate-ctx-ceiling-governor 4096 8192 os-pressure-level: 3))
                   ((o4 c4 _r4) (evaluate-ctx-ceiling-governor 4096 8192 retention-bps: 2499))
                   ((o5 c5 _r5) (evaluate-ctx-ceiling-governor 4096 8192 router-mass-bps: 4999)))
        (check okb => #t) (check cb => 200) (check (hash-get pb "active_tiles_64") => 4096)
        (check o1 => #f) (check c1 => 422)
        (check o2 => #f) (check c2 => 429)
        (check o3 => #f) (check c3 => 429)
        (check o4 => #f) (check c4 => 422)
        (check o5 => #f) (check c5 => 422))
      ;; Extended live caps probe (zero F7* violations)
      (let ((caps (probe-serving-plane-caps)))
        (check (hash-get caps "u32_tenant_guard_active") => #t)
        (check (hash-get caps "default_tenant_fallback_disabled") => #t)
        (check (hash-get caps "req_idwr_72_74_dual_model_gib_x100") => 4266)
        (check (hash-get (hash-get caps "route_islands") "disjoint") => #t)))

    (test-case "REQ-SERV-3: native EMMU Cache & closed-loop feedback gate (REQ-IDWR-73..74)"
      (let-values (((ok0 c0 r0) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+))
                   ((o1 c1 _r1) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-collide+))
                   ((o2 c2 _r2) (evaluate-emmu-cache-feedback-gate +dom-good+ 0))
                   ((o3 c3 _r3) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ native-only?: #f))
                   ((o4 c4 _r4) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ pack-restore-syscalls: 1))
                   ((o5 c5 _r5) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ rollback-restore-syscalls: 1))
                   ((o6 c6 _r6) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ model-reload-count: 1))
                   ((o7 c7 _r7) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ pack-retracted-after: 1))
                   ((o8 c8 _r8) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ peak-phys-mb: 513))
                   ((o9 c9 _r9) (evaluate-emmu-cache-feedback-gate +dom-good+ +dom-good+ darwin-headroom-mb: 4095)))
        (check ok0 => #t) (check c0 => 200) (check (hash-get r0 "dual_model_gib_x100") => 4266)
        (check o1 => #f) (check c1 => 403)
        (check o2 => #f) (check c2 => 403)
        (check o3 => #f) (check c3 => 422)
        (check o4 => #f) (check c4 => 422)
        (check o5 => #f) (check c5 => 422)
        (check o6 => #f) (check c6 => 422)
        (check o7 => #f) (check c7 => 422)
        (check o8 => #f) (check c8 => 429)
        (check o9 => #f) (check c9 => 429)))

    (test-case "REQ-SERV-4a (F15): live C11 ADR-0113 I8MM Q6_K + CEGAR inside resumed async wave Stage 4"
      (let-values (((_gw wt _env probe adp _coord _tbl) (%make-serving-fixture)))
        (let ((cands-u32 (u32vector 10 11 12 13 14 15 16 17))
              (syntax-ls '(10 11 12 13 14 15 16 17))
              (s0        (make-f32vector 256 1.0))
              (h-out     (make-f32vector 12 -2.0))
              (h-res     (make-f32vector 16 1.0))
              (h-base    (make-f32vector 12 0.25))
              (rlogits   (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 6.0) v))
              (oracles   (list (cons "ge-10" (lambda (b) (>= (hash-get b "token_id") 10))))))
          ;; 1) Audit-exact + CEGAR override (`verify-id=12`, `verify-score=9.25`)
          (let-values (((mok mc score-fn stats-fn)
                        (make-adr0113-wavefront-scorer
                          512 256 cands-u32 +dom-good+
                          k-top: 2 margin-tau-milli: 250 audit-exact?: #t
                          verify-ids-u32: (u32vector 12)
                          verify-scores-f32: (f32vector 9.25))))
            (check mok => #t) (check mc => 200)
            (let ((s0-seal (%f32-seal s0)))
              (let-values (((sok sc srec)
                            (start-resumable-microkernel-wave!
                              wt +dom-good+ +pol-good+ '("sys" "ctx") s0 probe h-res 2 adp h-out
                              512 syntax-ls score-fn oracles
                              req-wavefront-width: 4 expected-wait-ms: 25 ttl-ticks: 10)))
                (check sok => #t) (check sc => 202)
                (check (hash-get srec "pin_mode") => "watch-only")
                ;; While suspended: S_0 untouched AND live C11 scorer NOT called yet!
                (check (%f32-seal s0) => s0-seal)
                (check (hash-get (stats-fn) "c11_calls") => 0)
                (let-values (((_oc _cc cap-u8 _cm)
                              (pack-latent-capsule-u8
                                (make-f32vector 8 0.75) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
                  (let-values (((rok rc rrec)
                                (resume-microkernel-wave!
                                  wt (hash-get srec "wave_id") cap-u8 h-base rlogits 1
                                  +dom-good+ +pol-good+)))
                    (check rok => #t) (check rc => 200)
                    (check (hash-get rrec "state_committed") => #t)
                    (check (not (equal? (%f32-seal s0) s0-seal)) => #t)
                    ;; Prove REAL C11 I8MM Q6_K + CEGAR executed once inside Stage 4!
                    (let* ((st   (stats-fn))
                           (snap (hash-get st "snapshot")))
                      (check (hash-get st "c11_calls") => 1)
                      (check (hash-get st "tokens_scored") => 4)
                      (check (hash-get snap "nan_count") => 0)
                      (check (hash-get snap "dirty_count") => 1)
                      (check (hash-get snap "clean_count") => 0)
                      (check (hash-get snap "cegar_replaced_dirty") => 1)
                      (check (hash-get snap "final_top1_id") => 12)
                      (check (> (hash-get snap "bw_cut_x") 1.0) => #t)))))))
          ;; 2) Nominal fast path (`margin-tau-milli=0, audit-exact=#f`) -> 0-ULP clean freeze!
          (let-values (((mok2 _mc2 score-fn2 stats-fn2)
                        (make-adr0113-wavefront-scorer
                          512 256 cands-u32 +dom-good+
                          k-top: 2 margin-tau-milli: 0 audit-exact?: #f
                          verify-ids-u32: (u32vector 17)
                          verify-scores-f32: (f32vector 99.0))))
            (check mok2 => #t)
            (let ((s1 (make-f32vector 256 0.5))
                  (h1 (make-f32vector 12 0.3)))
              (let-values (((sok2 sc2 srec2)
                            (start-resumable-microkernel-wave!
                              wt +dom-good+ +pol-good+ '("sys") s1 probe h-res 2 adp h1
                              512 syntax-ls score-fn2 oracles
                              req-wavefront-width: 4 expected-wait-ms: 25 ttl-ticks: 10))
                           ((_oc2 _cc2 cap2 _cm2)
                            (pack-latent-capsule-u8
                              (make-f32vector 8 0.5) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
                (check sok2 => #t) (check sc2 => 202)
                (let-values (((rok2 rc2 _rrec2)
                              (resume-microkernel-wave!
                                wt (hash-get srec2 "wave_id") cap2 h-base rlogits 1
                                +dom-good+ +pol-good+)))
                  (check rok2 => #t) (check rc2 => 200)
                  (let* ((st2   (stats-fn2))
                         (snap2 (hash-get st2 "snapshot")))
                    (check (hash-get st2 "c11_calls") => 1)
                    (check (hash-get snap2 "clean_count") => 1)
                    (check (hash-get snap2 "dirty_count") => 0)
                    (check (hash-get snap2 "cegar_replaced_dirty") => 0)
                    (check (hash-get snap2 "nan_count") => 0)))))))))

    (test-case "REQ-SERV-4b (F15): 8-thread Actor-Fanout spin-barrier concurrent resume race (1x200 / 7x409)"
      (let-values (((_gw wt _env probe adp _coord _tbl) (%make-serving-fixture)))
        (let* ((n-workers 8)
               (cands-u32 (u32vector 10 11 12 13 14 15 16 17))
               (s0        (make-f32vector 256 1.25))
               (h-out     (make-f32vector 12 0.1))
               (h-res     (make-f32vector 16 1.0))
               (h-base    (make-f32vector 12 0.25))
               (rlogits   (let ((v (make-f32vector 8 -1.0))) (f32vector-set! v 0 5.0) v))
               (oracles   (list (cons "ge-10" (lambda (b) (>= (hash-get b "token_id") 10)))))
               (ready-box (make-atomic-fxbox 0))
               (go-box    (make-atomic-fxbox 0)))
          (let-values (((_mok _mc score-fn stats-fn)
                        (make-adr0113-wavefront-scorer
                          512 256 cands-u32 +dom-good+ k-top: 2 margin-tau-milli: 0))
                       ((_oc _cc cap-u8 _cm)
                        (pack-latent-capsule-u8
                          (make-f32vector 8 0.6) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
            ;; Use short wait 5 ms -> `'pinned` to stress active_pins 1 -> 0 release under 8-thread race!
            (let-values (((sok sc srec)
                          (start-resumable-microkernel-wave!
                            wt +dom-good+ +pol-good+ '("sys") s0 probe h-res 2 adp h-out
                            512 '(10 11 12 13) score-fn oracles
                            req-wavefront-width: 4 expected-wait-ms: 5 ttl-ticks: 20)))
              (check sok => #t) (check sc => 202)
              (check (hash-get srec "pin_mode") => "pinned")
              (check (hash-get (async-wave-table-telemetry wt) "active_pins") => 1)
              (let* ((wid (hash-get srec "wave_id"))
                     (threads
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i n-workers)
                           (reverse acc)
                           (lp (fx+ i 1)
                               (cons
                                 (thread-start!
                                   (make-thread
                                     (lambda ()
                                       (atomic-fxbox-fetch-add! ready-box 1 (memory-order release))
                                       (let spin ()
                                         (when (fx= (atomic-fxbox-ref go-box (memory-order acquire)) 0)
                                           (thread-yield!)
                                           (spin)))
                                       (let-values (((ok code rep)
                                                     (resume-microkernel-wave!
                                                       wt wid cap-u8 h-base rlogits 1
                                                       +dom-good+ +pol-good+)))
                                         (list ok code (and (hash-table? rep) (hash-get rep "state_committed")))))
                                     'fanout-race-worker))
                                 acc))))))
                ;; Wait until all 8 threads arrive at the barrier, then release simultaneously!
                (let wait-all ()
                  (when (fx< (atomic-fxbox-ref ready-box (memory-order acquire)) n-workers)
                    (thread-yield!)
                    (wait-all)))
                (atomic-fxbox-set! go-box 1 (memory-order release))
                (let* ((results (map thread-join! threads))
                       (n-200   (length (filter (lambda (r) (and (car r) (fx= (cadr r) 200) (caddr r))) results)))
                       (n-409   (length (filter (lambda (r) (and (not (car r)) (fx= (cadr r) 409))) results)))
                       (tel     (async-wave-table-telemetry wt)))
                  (check n-200 => 1)
                  (check n-409 => 7)
                  (check (hash-get (stats-fn) "c11_calls") => 1)
                  (check (hash-get tel "issued") => 1)
                  (check (hash-get tel "suspended") => 0)
                  (check (hash-get tel "committed") => 1)
                  (check (hash-get tel "active_pins") => 0)
                  (check (hash-get tel "leaked_k") => 0)
                  (check (>= (hash-get tel "replay_409") 7) => #t)
                  (check (hash-get tel "wf_forked") => (hash-get tel "wf_disposed"))
                  (check (hash-get tel "conservation_ok") => #t))))))))

    (test-case "REQ-SERV-5 (F12/F13/F14/F16): unified 3-island IoC HTTP/SSE gateway & adversarial guards"
      (let-values (((gw wt _env _probe _adp _coord _tbl) (%make-serving-fixture)))
        ;; 1) Route manifest certifies 0 collisions across 3 islands & async-before-micro
        (let-values (((cm jm) (%expect-json-3vals
                                (lambda () (dispatch-unified-microkernel-serving-route
                                             gw "GET" "/v1/serving/route-manifest" "")))))
          (check cm => 200) (check (hash-get jm "ok") => #t)
          (let ((v (hash-get jm "verification")))
            (check (hash-get v "disjoint") => #t)
            (check (hash-get v "collision_count") => 0)
            (check (hash-get v "async_before_micro") => #t)
            (check (hash-get v "island_count") => 3)
            (check (hash-get v "entry_count") => (length (serving-route-manifest)))))
        ;; 2) `/v1/serving/head-plan` & `/v1/serving/cache-gate` enforce fail-closed u32 seal
        (let-values (((ch1 jh1) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "POST" "/v1/serving/head-plan"
                                               "{\"tenant_domain\":4294967338,\"est_lmhead_us\":150}"))))
                     ((ch2 jh2) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "POST" "/v1/serving/head-plan"
                                               "{\"tenant_domain\":42,\"gpu_wave_us\":3910,\"est_lmhead_us\":3200}"))))
                     ((cg1 _jg1) (%expect-json-3vals
                                   (lambda () (dispatch-unified-microkernel-serving-route
                                                gw "POST" "/v1/serving/cache-gate"
                                                "{\"owner_tenant\":42,\"req_tenant\":0}"))))
                     ((cg2 jg2) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "POST" "/v1/serving/cache-gate"
                                               "{\"owner_tenant\":42,\"req_tenant\":42}")))))
          (check ch1 => 403) (check (hash-get jh1 "ok") => #f)
          (check ch2 => 200) (check (hash-get jh2 "dispatch_mode") => "async-overlap")
          (check cg1 => 403)
          (check cg2 => 200) (check (hash-get jg2 "admitted") => #t))
        ;; 3) Priority & sub-router unification across Island 1
        (for-each
          (lambda (p)
            (let-values (((code j) (%expect-json-3vals
                                     (lambda () (dispatch-unified-microkernel-serving-route gw "GET" p "")))))
              (check code => 200)
              (check (hash-get j "ok") => #t)))
          '("/v1/microkernel/async/telemetry"
            "/v1/microkernel/async/caps"
            "/v1/microkernel/telemetry"
            "/v1/cartridges/telemetry"
            "/v1/traps/telemetry"
            "/v1/lookahead/telemetry"))
        ;; 4) Island 2 live `ADR-0114` HTTP + SSE guarded against F12 high-word u32 collision!
        (let-values (((ce1 je1) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "POST" "/v1/emmu/unified-wave"
                                               "{\"tenant_domain\":4294967338,\"req_cand_lists\":[[1,2,3]]}"))))
                     ((ce2 _je2) (%expect-json-3vals
                                   (lambda () (dispatch-unified-microkernel-serving-route
                                                gw "POST" "/v1/emmu/unified-wave"
                                                "{\"tenant_domain\":4294967296,\"req_cand_lists\":[[1,2,3]]}"))))
                     ((ce3 je3) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "POST" "/v1/emmu/unified-wave"
                                               "{\"tenant_domain\":42,\"n_reqs\":2,\"seq_len\":8,\"vocab_size\":512,\"hidden_dim\":256,\"gpu_wave_us\":3910,\"est_lmhead_us\":150,\"req_cand_lists\":[[1,2],[2,3]]}")))))
          (check ce1 => 403) (check (hash-get je1 "guard") => "adr-0126-f12-u32-seal")
          (check ce2 => 403)
          (check ce3 => 200) (check (hash-get je3 "dispatch_mode") => "inline"))
        ;; Real `ADR-0114` SSE stream
        (call-with-values
          (lambda () (dispatch-unified-microkernel-serving-route
                       gw "POST" "/v1/emmu/unified-wave/stream"
                       "{\"tenant_domain\":42,\"n_reqs\":2,\"seq_len\":8,\"vocab_size\":512,\"hidden_dim\":256,\"req_cand_lists\":[[1,2],[2,3]]}"))
          (lambda (code ct body)
            (check code => 200)
            (check ct => "text/event-stream")
            (check (%contains-sub? body "data: [DONE]") => #t)))
        ;; 5) F13 path-suffix smuggling -> strictly `#f` (unmatched)!
        (check (dispatch-unified-microkernel-serving-route
                 gw "POST" "/v1/emmu/unified-wave-evil" "{\"tenant_domain\":42}") => #f)
        (check (dispatch-unified-microkernel-serving-route gw "GET" "/v1/unknown/path" "") => #f)
        ;; 6) F16 non-finite SSE sanitizer & Island 3 IoC fail-closed tenant guard
        (let ((gw2 (new-unified-serving-gateway
                     wt
                     emmu-dispatcher: (lambda (_m _p _b)
                                        (values 200 "text/event-stream"
                                                "data: {\"score\":+nan.0,\"b\":-inf.0}\n\ndata: [DONE]\n\n"))
                     idwr-dispatcher: (lambda (_m _p _b)
                                        (values 200 "application/json" "{\"ok\":true,\"island\":\"idwr\"}")))))
          (call-with-values
            (lambda () (dispatch-unified-microkernel-serving-route
                         gw2 "POST" "/v1/emmu/unified-wave/stream" "{\"tenant_domain\":42}"))
            (lambda (code ct body)
              (check code => 200) (check ct => "text/event-stream")
              (check (%contains-sub? body "+nan.0") => #f)
              (check (%contains-sub? body "-inf.0") => #f)
              (check (%contains-sub? body "\"score\":null") => #t)
              (check (%contains-sub? body "\"b\":null") => #t)))
          ;; Block Island 3 `/v1/8d/emmu/fork` when tenant missing or 0 (no default `1001`!)
          (let-values (((ci1 ji1) (%expect-json-3vals
                                    (lambda () (dispatch-unified-microkernel-serving-route
                                                 gw2 "POST" "/v1/8d/emmu/fork" "{}"))))
                       ((ci2 ji2) (%expect-json-3vals
                                    (lambda () (dispatch-unified-microkernel-serving-route
                                                 gw2 "POST" "/v1/8d/emmu/fork" "{\"tenant_domain\":42}")))))
            (check ci1 => 403) (check (hash-get ji1 "guard") => "adr-0126-f12-no-default-1001")
            (check ci2 => 200) (check (hash-get ji2 "island") => "idwr"))
          (let-values (((ct2 jt2) (%expect-json-3vals
                                    (lambda () (dispatch-unified-microkernel-serving-route
                                                 gw2 "GET" "/v1/serving/telemetry" "")))))
            (check ct2 => 200)
            (check (hash-get jt2 "sse_sanitized_tokens") => 2)
            (check (hash-get jt2 "auth_403_blocked") => 1)
            (check (hash-get jt2 "emmu_hits") => 1)
            (check (hash-get jt2 "idwr_hits") => 1)))
        ;; Verify telemetry on primary gateway
        (let-values (((ct1 jt1) (%expect-json-3vals
                                  (lambda () (dispatch-unified-microkernel-serving-route
                                               gw "GET" "/v1/serving/telemetry" "")))))
          (check ct1 => 200)
          (check (hash-get jt1 "route_islands_disjoint") => #t)
          (check (hash-get jt1 "async_before_micro") => #t)
          (check (hash-get jt1 "micro_async_hits") => 2)
          (check (hash-get jt1 "micro_core_hits") => 4)
          (check (hash-get jt1 "emmu_hits") => 2)
          (check (hash-get jt1 "auth_403_blocked") => 4))))))
