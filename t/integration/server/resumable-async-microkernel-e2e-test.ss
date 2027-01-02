;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Two-Phase Resumable Async Epistemic
;;; Microkernel Wave, 8D Endogenous Spectral-Paged Co-Governance
;;; (ADR-0112..0113 x REQ-IDWR-69..71 x REQ-EMMU-78..79) & Live C11 ARM64 I8MM
;;; Q6_K Sparse LM-Head / CEGAR Bridge (`ADR-0125`, `REQ-SUSP-1..5`, Phase 78).

(import :std/test
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/residency/microkernel-cogov-async-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave)

(export resumable-async-microkernel-e2e-test)

(def +dom-good+    42)
(def +dom-collide+ (+ 4294967296 42))
(def +pol-good+    "policy-async-78-v1")
(def +pol-bad+     "policy-async-78-stale")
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

(def (%make-async-fixture)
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
                        "adp-78" +src-model+ +dst-model+ 8 12 4
                        +dom-good+ +pol-good+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-good+ +pol-good+ +src-model+ +dst-model+ bank coord tbl)))
          (values (new-async-microkernel-wave-table env) env probe adp coord tbl))))))

(def (%expect-3vals thunk)
  (call-with-values
    thunk
    (lambda vals
      (check (length vals) => 3)
      (let ((j (tl-parse-json (list-ref vals 2))))
        (check (list-ref vals 1) => "application/json")
        (check (boolean? (hash-get j "ok")) => #t)
        (values (list-ref vals 0) j)))))

(def resumable-async-microkernel-e2e-test
  (test-suite "ADR-0125 Resumable Async Microkernel & 8D Co-Governance (REQ-SUSP-1..5)"

    (test-case "REQ-SUSP-3: live 3-engine upstream caps, leaf-tail math & 8D co-governance"
      ;; Direct Lever-E FFI probe of ADR-0111 + ADR-0112 + ADR-0113 (bypassing Audit F7*!).
      (let ((caps (probe-all-upstream-emmu-caps)))
        (check (hash-get caps "engine_count") => 3)
        (check (integer? (hash-get caps "adr0111_tpr_mask")) => #t)
        (check (integer? (hash-get caps "adr0112_czw_mask")) => #t)
        (check (integer? (hash-get caps "adr0113_e2e_mask")) => #t))

      ;; Exact causal leaf-tail extraction indices (ADR-0113).
      (let-values (((o0 _c0 t0) (causal-leaf-tail-index 0 64))
                   ((ol _cl tl) (causal-leaf-tail-index 15 64))
                   ((ob cb _tb) (causal-leaf-tail-index -1 64))
                   ((oc _cc cut) (compute-causal-leaf-tail-cut 16 64)))
        (check o0 => #t) (check t0 => 63)
        (check ol => #t) (check tl => 1023)
        (check ob => #f) (check cb => 400)
        (check oc => #t) (check (hash-get cut "reduction_factor_x") => 64))

      ;; 8D co-governance matrix: nominal, audit_exact, spectral escape, NaN/Inf, low mincore, low margin.
      (let-values (((o1 _c1 g-nom)
                    (plan-8d-endogenous-microkernel
                      req-k: 4 k-min: 2 k-max: 8 escape-milli: 120
                      endo-conf-milli: 820 margin-milli: 500 mincore-bps: 9600))
                   ((o2 _c2 g-aud)
                    (plan-8d-endogenous-microkernel
                      audit-exact?: #t req-conv-skip-tau-bps: 200 req-k: 2 k-max: 8
                      endo-conf-milli: 950 margin-milli: 900))
                   ((o3 _c3 g-esc)
                    (plan-8d-endogenous-microkernel
                      escape-milli: 520 escape-thresh-milli: 450 req-k: 2 k-max: 8
                      endo-conf-milli: 950 margin-milli: 900))
                   ((o4 _c4 g-nan)
                    (plan-8d-endogenous-microkernel
                      nan-inf-count: 1 req-conv-skip-tau-bps: 250 req-k: 2 k-max: 8))
                   ((o5 _c5 g-mc)
                    (plan-8d-endogenous-microkernel
                      mincore-bps: 6200 mincore-floor-bps: 8500 margin-milli: 120 margin-tau-milli: 250))
                   ((ob cb _gb)
                    (plan-8d-endogenous-microkernel k-min: 8 k-max: 2)))
        (check o1 => #t)
        (check (hash-get g-nom "effective_graded_k") => 4)
        (check (hash-get g-nom "early_exit_admitted") => #t)
        (check (hash-get g-nom "cegar_dirty") => #f)
        (check (hash-get g-nom "cegar_clean_slot_frozen_0ulp") => #t)
        (check (hash-get g-nom "kbp_predictive_prefetch") => #f)
        ;; audit_exact locks conv_skip=0, k=k_max, early_exit=#f, cegar_dirty=#t!
        (check o2 => #t)
        (check (hash-get g-aud "effective_conv_skip_tau_bps") => 0)
        (check (hash-get g-aud "effective_graded_k") => 8)
        (check (hash-get g-aud "early_exit_admitted") => #f)
        (check (hash-get g-aud "cegar_dirty") => #t)
        ;; 8D spectral orthogonal escape forces k_max, blocks early exit, marks dirty!
        (check o3 => #t)
        (check (hash-get g-esc "orthogonal_escape_upgrade") => #t)
        (check (hash-get g-esc "effective_graded_k") => 8)
        (check (hash-get g-esc "early_exit_admitted") => #f)
        (check (hash-get g-esc "cegar_dirty") => #t)
        ;; NaN/Inf fails closed across every gate!
        (check o4 => #t)
        (check (hash-get g-nan "effective_conv_skip_tau_bps") => 0)
        (check (hash-get g-nan "effective_graded_k") => 8)
        (check (hash-get g-nan "early_exit_admitted") => #f)
        (check (hash-get g-nan "cegar_dirty") => #t)
        (check (hash-get g-nan "spec_lookahead_admitted") => #f)
        ;; 7D mincore < floor triggers predictive .kbp prefetch & low margin marks dirty!
        (check o5 => #t)
        (check (hash-get g-mc "kbp_predictive_prefetch") => #t)
        (check (hash-get g-mc "cegar_dirty") => #t)
        (check ob => #f) (check cb => 400)))

    (test-case "REQ-SUSP-4: live C11 ADR-0113 ARM64 I8MM Q6_K sparse LM-Head & CEGAR merge"
      ;; Narrow legal candidates via our ADR-0121 plane (`u32vector`) and pass straight
      ;; into upstream ADR-0113's real C11 I8MM Q6_K sparse projection + CEGAR merge!
      (let-values (((nok _nc cands-u32 _nrep)
                    (narrow-active-vocab-subspace
                      512 '(4 12 19 27 44 63 88 101 120 255) deny-ids: '(19 101))))
        (check nok => #t)
        (check (u32vector? cands-u32) => #t)
        (let* ((n-reqs 4) (seq-len 8) (hdim 256)
               (y (make-f32vector (fx* n-reqs (fx* seq-len hdim)) 0.15))
               (doms (u32vector 42 42 42 42))
               (ver-ids (u32vector 44 44 44 44))
               (ver-s   (make-f32vector 4 9.5)))
          ;; (a) audit_exact = #t -> 100% dirty slots (all 4 requests marked dirty & merged!).
          (let-values (((ok1 c1 r1)
                        (run-adr0113-sparse-q6k-cegar-step!
                          512 hdim y doms cands-u32 n-reqs seq-len 42
                          k-top: 2 margin-tau-milli: 250 audit-exact?: #t
                          verify-ids-u32: ver-ids verify-scores-f32: ver-s)))
            (check ok1 => #t) (check c1 => 200)
            (check (hash-get r1 "dirty_count") => 4)
            (check (hash-get r1 "clean_count") => 0)
            (check (hash-get r1 "nan_count") => 0)
            (check (> (hash-get r1 "bw_cut_x") 1.0) => #t)
            (let ((mg (hash-get r1 "cegar_merge")))
              (check (hash-get mg "merge_rc") => 0)
              (check (hash-get mg "replaced_dirty") => 4)))
          ;; (b) margin_tau = 0, audit_exact = #f -> clean slots frozen 0-ULP!
          (let-values (((ok2 c2 r2)
                        (run-adr0113-sparse-q6k-cegar-step!
                          512 hdim y doms cands-u32 n-reqs seq-len 42
                          k-top: 2 margin-tau-milli: 0 audit-exact?: #f
                          verify-ids-u32: ver-ids verify-scores-f32: ver-s)))
            (check ok2 => #t) (check c2 => 200)
            (check (hash-get r2 "clean_count") => 4)
            (check (hash-get r2 "dirty_count") => 0)
            (let ((mg (hash-get r2 "cegar_merge")))
              (check (hash-get mg "merge_rc") => 0)
              (check (hash-get mg "replaced_dirty") => 0)
              (check (equal? (hash-get mg "out_ids_u32") (hash-get r2 "top1_ids_u32")) => #t)))
          ;; (c) Invalid hidden dim (not multiple of 256) rejected fail-closed with 400.
          (let-values (((ob cb _rb)
                        (run-adr0113-sparse-q6k-cegar-step!
                          512 100 y doms cands-u32 n-reqs seq-len 42)))
            (check ob => #f) (check cb => 400)))))

    (test-case "REQ-SUSP-1/2: two-phase suspend (WATCH-ONLY), anti-DoS 403/422, cross-thread commit & replay 409"
      (let-values (((wt _env probe adp _coord _tbl) (%make-async-fixture)))
        (let* ((s0      (make-f32vector 256 1.0))
               (s0-seal (%f32-seal s0))
               (h-out   (make-f32vector 12 -3.0))
               (h-seal  (%f32-seal h-out))
               (h-res   (make-f32vector 16 1.0))
               (h-base  (make-f32vector 12 0.25))
               (rlogits (let ((v (make-f32vector 8 -1.0)))
                          (f32vector-set! v 0 6.0) v))
               (score-fn (lambda (tid _h) (exact->inexact (- 100 tid))))
               (oracles  (list (cons "resumed-flag" (lambda (b) (eq? (hash-get b "resumed_from_trap") #t)))
                               (cons "even-id" (lambda (b) (even? (hash-get b "token_id")))))))
          ;; Phase A with u32 collision -> 403 immediately.
          (let-values (((aok ac _ar)
                        (start-resumable-microkernel-wave!
                          wt +dom-collide+ +pol-good+ '("sys") s0 probe h-res 2 adp h-out
                          512 '(10 11 12) score-fn oracles)))
            (check aok => #f) (check ac => 403))

          ;; Phase A (long wait 25 ms > 10 ms -> auto-detached WATCH-ONLY pin, S_0 untouched!).
          (let-values (((sok sc srec)
                        (start-resumable-microkernel-wave!
                          wt +dom-good+ +pol-good+ '("sys" "ctx") s0 probe h-res 2 adp h-out
                          512 '(10 11 12) score-fn oracles
                          expected-wait-ms: 25 ttl-ticks: 10 async-warmup?: #t)))
            (check sok => #t) (check sc => 202)
            (check (hash-get srec "status") => "suspended")
            (check (hash-get srec "pin_mode") => "watch-only")
            (check (hash-get srec "state_committed") => #f)
            ;; Caller S_0 & h_out MUST be bit-for-bit untouched during suspension!
            (check (%f32-seal s0) => s0-seal)
            (check (%f32-seal h-out) => h-seal)
            (let ((wid (hash-get srec "wave_id")))
              (let-values (((_oc _cc cap-u8 _cm)
                            (pack-latent-capsule-u8
                              (make-f32vector 8 0.75) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
                ;; Anti-DoS 1: u32 collision 403 leaves suspended wave LIVE!
                (let-values (((uok uc _ur)
                              (resume-microkernel-wave!
                                wt wid cap-u8 h-base rlogits 1 +dom-collide+ +pol-good+)))
                  (check uok => #f) (check uc => 403)
                  (check (hash-get (async-wave-table-telemetry wt) "suspended") => 1))
                ;; Anti-DoS 2: 1-bit tampered KLTC capsule 422 (abort-on-error?: #f) leaves wave LIVE!
                (let ((bad (make-u8vector (u8vector-length cap-u8) 0)))
                  (subu8vector-move! cap-u8 0 (u8vector-length cap-u8) bad 0)
                  (u8vector-set! bad 58 (fxxor (u8vector-ref bad 58) 1))
                  (let-values (((tok tc trec)
                                (resume-microkernel-wave!
                                  wt wid bad h-base rlogits 1 +dom-good+ +pol-good+
                                  abort-on-error?: #f)))
                    (check tok => #f) (check tc => 422)
                    (check (hash-get trec "still_suspended") => #t)
                    (check (%f32-seal s0) => s0-seal)))
                ;; Genuine Phase B cross-thread Actor-Fanout resume -> commits staged S_0 & h_out!
                (let-values (((rok rc rrec)
                              (resume-microkernel-wave!
                                wt wid cap-u8 h-base rlogits 1 +dom-good+ +pol-good+
                                commit?: #t)))
                  (check rok => #t) (check rc => 200)
                  (check (hash-get rrec "state") => "committed")
                  (check (hash-get rrec "state_committed") => #t)
                  (check (hash-get rrec "reattached_pin") => #t)
                  (check (hash-get (hash-get (hash-get rrec "wavefront") "winner") "token_id") => 10)
                  (check (not (equal? (%f32-seal s0) s0-seal)) => #t)
                  (check (not (equal? (%f32-seal h-out) h-seal)) => #t))
                ;; Replay after commit -> fail closed with 409!
                (let-values (((pok pc _pr)
                              (resume-microkernel-wave!
                                wt wid cap-u8 h-base rlogits 1 +dom-good+ +pol-good+)))
                  (check pok => #f) (check pc => 409))))))))

    (test-case "REQ-SUSP-1/2/5: Phase-B oracle prune 0-ULP rollback, abort, TTL reaper & HTTP routes"
      (let-values (((wt _env probe adp coord tbl) (%make-async-fixture)))
        (let* ((s0      (make-f32vector 256 2.5))
               (s0-seal (%f32-seal s0))
               (h-out   (make-f32vector 12 0.0))
               (h-res   (make-f32vector 16 1.0))
               (h-base  (make-f32vector 12 0.25))
               (rlogits (make-f32vector 8 1.0))
               (score-fn (lambda (tid _h) (exact->inexact tid)))
               (fail-orc (list (cons "never" (lambda (_) #f)))))
          (let-values (((_oc _cc cap-u8 _cm)
                        (pack-latent-capsule-u8
                          (make-f32vector 8 0.5) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
            ;; (a) Total oracle prune in Phase B -> 422, 0-ULP untouched S_0!
            (let-values (((_ok1 _c1 r1)
                          (start-resumable-microkernel-wave!
                            wt +dom-good+ +pol-good+ '("sys") s0 probe h-res 2 adp h-out
                            256 '(1 2) score-fn fail-orc expected-wait-ms: 2 ttl-ticks: 10
                            async-warmup?: #f)))
              (check (hash-get r1 "pin_mode") => "pinned")
              (check (hash-get (async-wave-table-telemetry wt) "active_pins") => 1)
              (let-values (((rok rc rrec)
                            (resume-microkernel-wave!
                              wt (hash-get r1 "wave_id") cap-u8 h-base rlogits 1
                              +dom-good+ +pol-good+ commit?: #t)))
                (check rok => #f) (check rc => 422)
                (check (hash-get rrec "state_committed") => #f)
                (check (%f32-seal s0) => s0-seal)))
            ;; (b) Explicit operator abort!
            (lookahead-start-next-wave! coord)
            (let-values (((_ok2 _c2 r2)
                          (start-resumable-microkernel-wave!
                            wt +dom-good+ +pol-good+ '("sys") s0 probe h-res 2 adp h-out
                            256 '(1) score-fn fail-orc expected-wait-ms: 3 ttl-ticks: 10
                            async-warmup?: #f)))
              (let-values (((abok abc _abr) (abort-resumable-microkernel-wave! wt (hash-get r2 "wave_id"))))
                (check abok => #t) (check abc => 200)))
            ;; (c) TTL expiry reaper via HTTP POST /v1/microkernel/async/reap!
            (lookahead-start-next-wave! coord)
            (let-values (((_ok3 _c3 r3)
                          (start-resumable-microkernel-wave!
                            wt +dom-good+ +pol-good+ '("sys") s0 probe h-res 2 adp h-out
                            256 '(1) score-fn fail-orc expected-wait-ms: 30 ttl-ticks: 5
                            async-warmup?: #f)))
              (trap-advance-tick! tbl 10)
              (let-values (((sr jr) (%expect-3vals
                                      (lambda () (dispatch-async-microkernel-route
                                                   wt "POST" "/v1/microkernel/async/reap" "{}"))))
                           ((sc jc) (%expect-3vals
                                      (lambda () (dispatch-async-microkernel-route
                                                   wt "GET" "/v1/microkernel/async/caps" ""))))
                           ((sp jp) (%expect-3vals
                                      (lambda () (dispatch-async-microkernel-route
                                                   wt "POST" "/v1/microkernel/async/plan-8d"
                                                   "{\"audit_exact\":true,\"escape_milli\":500,\"mincore_bps\":7000}"))))
                           ((st jt) (%expect-3vals
                                      (lambda () (dispatch-async-microkernel-route
                                                   wt "GET" "/v1/microkernel/async/telemetry" ""))))
                           ((sb jb) (%expect-3vals
                                      (lambda () (dispatch-async-microkernel-route
                                                   wt "POST" "/v1/microkernel/async/plan-8d" "{bad")))))
                (check sr => 200) (check (hash-get jr "reaped_count") => 1)
                (check sc => 200) (check (hash-get jc "engine_count") => 3)
                (check sp => 200) (check (hash-get jp "effective_conv_skip_tau_bps") => 0)
                (check (hash-get jp "orthogonal_escape_upgrade") => #t)
                (check (hash-get jp "kbp_predictive_prefetch") => #t)
                (check st => 200)
                (check (hash-get jt "issued") => 3)
                (check (hash-get jt "suspended") => 0)
                (check (hash-get jt "active_pins") => 0)
                (check (hash-get jt "leaked_k") => 0)
                (check (hash-get jt "conservation_ok") => #t)
                (check sb => 400) (check (hash-get jb "ok") => #f)
                ;; Trying to resume the reaped wave fails closed with 409!
                (let-values (((exok exc _exr)
                              (resume-microkernel-wave!
                                wt (hash-get r3 "wave_id") cap-u8 h-base rlogits 1
                                +dom-good+ +pol-good+)))
                  (check exok => #f) (check exc => 409))
                (check (dispatch-async-microkernel-route wt "GET" "/v1/other" "") => #f)
                (displayln "PHASE78_E2E_OK adr0125_resumable_async_microkernel=verified")))))))))
