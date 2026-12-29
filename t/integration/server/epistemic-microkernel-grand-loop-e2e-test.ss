;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for the Unified Stateful Epistemic
;;; Microkernel Grand-Loop, Upstream Co-Governance (ADR-0111 x REQ-IDWR-67..68)
;;; & Post-Rebase Audit Remediation (`ADR-0124`, `REQ-MICRO-1..5`, Phase 77).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
        :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel)

(export epistemic-microkernel-grand-loop-e2e-test)

(def +dom-good+    42)
(def +dom-collide+ (+ 4294967296 42))
(def +pol-good+    "policy-micro-77-v1")
(def +src-model+   "qwen4-35b-a3b")
(def +dst-model+   "gemma4-27b")

(def (%f32-seal (v : :f32vector)) => :string
  (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 v)))

(def (%make-affine-cart cid dtag pseal nh dk dv tcnt diag-val bias-val)
  (let ((a (make-f32vector (fx* nh (fx* dk dk)) 0.0))
        (b (make-f32vector (fx* nh (fx* dk dv)) bias-val)))
    (let h-lp ((h 0))
      (when (fx< h nh)
        (let i-lp ((i 0))
          (when (fx< i dk)
            (f32vector-set! a (fx+ (fx* h (fx* dk dk)) (fx+ (fx* i dk) i)) diag-val)
            (i-lp (fx+ i 1))))
        (h-lp (fx+ h 1))))
    (make-sealed-gdn-cartridge cid dtag pseal nh dk dv tcnt #f a b (list cid))))

(def (%make-fixture)
  (let* ((bank (make-gdn-cartridge-bank max-composed: 16))
         (c-sys (%make-affine-cart "sys"   +dom-good+ +pol-good+ 1 16 16 512 0.90 0.10))
         (c-a   (%make-affine-cart "doc-a" +dom-good+ +pol-good+ 1 16 16 256 0.85 0.25))
         (c-b   (%make-affine-cart "doc-b" +dom-good+ +pol-good+ 1 16 16 384 0.80 -0.15))
         (tbl   (make-empty-trap-syscall-table)))
    (for-each
      (lambda (c)
        (let-values (((rok _rc _rr) (bank-register-cartridge! bank c)))
          (check rok => #t)))
      (list c-sys c-a c-b))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 +dom-good+ +pol-good+ +src-model+
                    local-node-id: "m2pro-host"
                    slack-budget-us: 50000)))
      ;; Register real Cold-Q2_0_EMMU slabs for layer 6 (experts 0, 1, 2).
      (for-each
        (lambda (eid)
          (let ((w (make-f32vector 128 0.0)))
            (let lp ((i 0))
              (when (fx< i 128)
                (f32vector-set! w i (* 0.8 (sin (* 0.23 (exact->inexact (+ i eid 1))))))
                (lp (fx+ i 1))))
            (let-values (((_os _cs slab)
                          (pack-expert-q2-0-emmu 6 eid 4 32 w +dom-good+ +pol-good+ +src-model+)))
              (lookahead-register-cold-slab! coord slab))))
        '(0 1 2))
      (let* ((wd (make-f32vector (fx* 4 16) 0.25))
             (wu (make-f32vector (fx* 8 4) 0.0))
             (vs (make-f32vector (fx* 4 8) 0.25))
             (sc (make-f32vector 4 1.0))
             (ud (make-f32vector (fx* 12 4) 0.3)))
        (f32vector-set! wu 0 4.0) (f32vector-set! wu 4 3.0) (f32vector-set! wu 8 2.0)
        (let-values (((_op _cp probe)
                      (make-sealed-lookahead-probe
                        4 2 12 16 8 4 wd wu +dom-good+ +pol-good+ +src-model+))
                     ((_oa _ca adp)
                      (make-sealed-latent-graft-adapter
                        "adp-qwen4-gemma4" +src-model+ +dst-model+ 8 12 4
                        +dom-good+ +pol-good+ vs sc ud))
                     ((_oe _ce env)
                      (new-epistemic-microkernel-env
                        +dom-good+ +pol-good+ +src-model+ +dst-model+ bank coord tbl)))
          (values env probe adp coord tbl))))))

(def (%expect-3vals-json thunk)
  (call-with-values
    thunk
    (lambda vals
      (check (length vals) => 3)
      (let* ((st (list-ref vals 0))
             (ct (list-ref vals 1))
             (bd (list-ref vals 2))
             (j  (tl-parse-json bd)))
        (check ct => "application/json")
        (check (hash-table? j) => #t)
        (check (boolean? (hash-get j "ok")) => #t)
        (values st j)))))

(def epistemic-microkernel-grand-loop-e2e-test
  (test-suite "ADR-0124 Unified Stateful Epistemic Microkernel Grand-Loop (REQ-MICRO-1..5)"

    (test-case "REQ-MICRO-1/4: 11 disjoint effects, extracted Q2 codec & upstream co-governance"
      (check (length +microkernel-effect-tags+) => 7)
      (check (length +pressure-policy-effect-tags+) => 4)
      (check (microkernel-effects-disjoint?) => #t)
      ;; Live read-only capability query into upstream ADR-0111 tiered-pyramid-ring.
      (let ((tpr (probe-tiered-pyramid-ring-caps)))
        (check (boolean? (hash-get tpr "available")) => #t)
        (check (integer? (hash-get tpr "caps_mask")) => #t))
      ;; Extracted `q2-emmu-slab-codec.ss` (Audit F4) matches transparent re-export seamlessly.
      (let-values (((ok _c slab)
                    (pack-expert-q2-0-emmu 1 0 2 32 (make-f32vector 64 0.5)
                                           +dom-good+ +pol-good+ +src-model+)))
        (check ok => #t)
        (check (q2-0-emmu-slab? slab) => #t)
        (check (u8vector-length (q2-0-emmu-slab-bytes-u8 slab)) => 20))
      ;; 16 KiB OS page ceiling (REQ-IDWR-68 `.kbp`).
      (check (kbp-aligned-16k-pages 0) => 0)
      (check (kbp-aligned-16k-pages 1) => 1)
      (check (kbp-aligned-16k-pages 16384) => 1)
      (check (kbp-aligned-16k-pages 16385) => 2)
      ;; Co-governance matrix:
      (let-values (((o1 _c1 g-nom)
                    (plan-microkernel-co-governance
                      pressure-level: 0 req-ring-banks: 4 cbf-headroom-mb: 4096
                      lyapunov-contracting?: #t req-wavefront-width: 8 kbp-tensor-bytes: 50000))
                   ((o2 _c2 g-aud)
                    (plan-microkernel-co-governance
                      audit-exact?: #t cbf-headroom-mb: 512 kbp-available?: #t))
                   ((o3 _c3 g-prs)
                    (plan-microkernel-co-governance
                      pressure-level: 2 req-ring-banks: 4))
                   ((o4 _c4 g-cbf)
                    (plan-microkernel-co-governance
                      audit-exact?: #f cbf-headroom-mb: 1024 cbf-floor-mb: 2048 kbp-available?: #t))
                   ((o5 _c5 g-lya)
                    (plan-microkernel-co-governance
                      lyapunov-contracting?: #f req-wavefront-width: 8))
                   ((ob cb _gb)
                    (plan-microkernel-co-governance pressure-level: 9)))
        (check o1 => #t)
        (check (hash-get g-nom "precision_mode") => "tiered-q4k-q2")
        (check (hash-get g-nom "effective_ring_banks") => 4)
        (check (hash-get g-nom "spec_lookahead_admitted") => #t)
        (check (hash-get g-nom "kbp_plane_pages") => 4)
        (check (>= (hash-get g-nom "kbp_covered_bytes") 50000) => #t)
        ;; ADR-0111 audit_exact overrides even low CBF to lock full-q4k-flat!
        (check o2 => #t)
        (check (hash-get g-aud "precision_mode") => "full-q4k-flat")
        (check (hash-get g-aud "kbp_zero_recompute_upgrade_eligible") => #f)
        ;; ADR-0111 plvl >= 2 degrades open N-bank ring to 1 and disables speculative warmup.
        (check o3 => #t)
        (check (hash-get g-prs "effective_ring_banks") => 1)
        (check (hash-get g-prs "spec_lookahead_admitted") => #f)
        ;; REQ-IDWR-67 CBF breach falls back to REQ-IDWR-68 kbp-plane0-stream & pauses warmup.
        (check o4 => #t)
        (check (hash-get g-cbf "precision_mode") => "kbp-plane0-stream")
        (check (hash-get g-cbf "cbf_breathe_active") => #t)
        (check (hash-get g-cbf "spec_lookahead_admitted") => #f)
        ;; REQ-IDWR-67 Lyapunov divergence clamps wavefront branch width strictly to 1!
        (check o5 => #t)
        (check (hash-get g-lya "effective_wavefront_width") => 1)
        (check (hash-get g-lya "spec_lookahead_admitted") => #f)
        ;; Invalid pressure level fails closed with 400.
        (check ob => #f) (check cb => 400)))

    (test-case "REQ-MICRO-2: unified single-wave grand-loop across all 5 directions via perform!"
      (let-values (((env probe adp coord _tbl) (%make-fixture)))
        (let* ((s0      (make-f32vector 256 1.0))
               (s0-seal (%f32-seal s0))
               (h-res   (make-f32vector 16 1.0))
               (rlogits (let ((v (make-f32vector 8 -1.0)))
                          (f32vector-set! v 0 5.0) (f32vector-set! v 1 4.0) v))
               (h-src   (make-f32vector 8 0.75))
               (h-base  (make-f32vector 12 0.25))
               (h-out   (make-f32vector 12 0.0))
               (score-fn (lambda (tid _h) (* 1.0 (exact->inexact (- 100 tid)))))
               (oracles (list (cons "even-id" (lambda (b) (even? (hash-get b "token_id"))))
                              (cons "graft-ok" (lambda (b) (eq? (hash-get b "graft_applied") #t))))))
          (let-values (((_okc _cc cap-u8 _cmeta)
                        (pack-latent-capsule-u8
                          h-src 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
            (let ((m-before (hash-get (effect-handler-metrics) "effect_resumes")))
              ;; Wave 1: non-prefix order ("sys" "doc-a" "doc-b") with commit?: #t
              (let-values (((ok st rec)
                            (execute-epistemic-microkernel-wave!
                              env +dom-good+ +pol-good+ '("sys" "doc-a" "doc-b") s0
                              probe h-res 3 rlogits 2 adp cap-u8 h-base h-out
                              1024 '(10 11 12 13) score-fn oracles
                              req-wavefront-width: 4 deny-ids: '(13)
                              async-warmup?: #t commit?: #t)))
                (let ((m-after (hash-get (effect-handler-metrics) "effect_resumes")))
                  (check ok => #t) (check st => 200)
                  (check (hash-get rec "state_committed") => #t)
                  (check (not (equal? (%f32-seal s0) s0-seal)) => #t)
                  ;; Winner among {10, 11, 12} passing `even-id` is 10 (highest score 90.0)!
                  (check (hash-get (hash-get (hash-get rec "wavefront") "winner") "token_id") => 10)
                  (check (hash-get rec "forked_k") => 3)
                  (check (hash-get rec "disposed_k") => 3)
                  (check (hash-get (hash-get rec "lookahead_reconcile") "semantic_divergences") => 0)
                  ;; At least 6 effect resumptions (mount + predict + dispatch + graft + narrow + 3 fork clones = 8!).
                  (check (>= (- m-after m-before) 8) => #t))))
            ;; Wave 2: non-prefix reordering ("sys" "doc-b" "doc-a") reuses atomic operators!
            (lookahead-start-next-wave! coord)
            (let ((s1 (make-f32vector 256 1.0)))
              (let-values (((ok2 st2 rec2)
                            (execute-epistemic-microkernel-wave!
                              env +dom-good+ +pol-good+ '("sys" "doc-b" "doc-a") s1
                              probe h-res 2 rlogits 2 adp cap-u8 h-base h-out
                              1024 '(10 12) score-fn oracles
                              req-wavefront-width: 2 async-warmup?: #f commit?: #t)))
                (check ok2 => #t) (check st2 => 200)
                (check (hash-get (hash-get rec2 "cartridge") "tokens_avoided_prefill") => 1152)))
            (let ((tel (epistemic-microkernel-telemetry env)))
              (check (hash-get tel "waves_committed") => 2)
              (check (hash-get tel "conservation_ok") => #t))))))

    (test-case "REQ-MICRO-2/4: adversarial 0-ULP rollback on 403/422/prune/commit=#f & throttling"
      (let-values (((env probe adp coord _tbl) (%make-fixture)))
        (let* ((s0      (make-f32vector 256 3.5))
               (s0-seal (%f32-seal s0))
               (h-out   (make-f32vector 12 -7.25))
               (h-seal  (%f32-seal h-out))
               (h-res   (make-f32vector 16 1.0))
               (rlogits (make-f32vector 8 1.0))
               (h-src   (make-f32vector 8 0.5))
               (h-base  (make-f32vector 12 0.25))
               (score-fn (lambda (tid _h) (exact->inexact tid)))
               (ok-orc   (list (cons "always" (lambda (_) #t))))
               (fail-orc (list (cons "never"  (lambda (_) #f)))))
          (let-values (((_okc _cc cap-u8 _cmeta)
                        (pack-latent-capsule-u8
                          h-src 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
            ;; (a) uint32_t domain collision (42 vs 2^32 + 42) -> 403, 0-ULP untouched!
            (let-values (((ok st _r)
                          (execute-epistemic-microkernel-wave!
                            env +dom-collide+ +pol-good+ '("sys") s0
                            probe h-res 2 rlogits 2 adp cap-u8 h-base h-out
                            256 '(1 2) score-fn ok-orc async-warmup?: #f commit?: #t)))
              (check ok => #f) (check st => 403)
              (check (%f32-seal s0) => s0-seal)
              (check (%f32-seal h-out) => h-seal))
            ;; (b) 1-bit tampered KLTC binary capsule -> 422 inside perform! 'emmu/graft-latent-capsule!
            (let ((bad-cap (make-u8vector (u8vector-length cap-u8) 0)))
              (subu8vector-move! cap-u8 0 (u8vector-length cap-u8) bad-cap 0)
              (u8vector-set! bad-cap 60 (fxxor (u8vector-ref bad-cap 60) 1))
              (lookahead-start-next-wave! coord)
              (let-values (((ok st rec)
                            (execute-epistemic-microkernel-wave!
                              env +dom-good+ +pol-good+ '("sys" "doc-a") s0
                              probe h-res 2 rlogits 2 adp bad-cap h-base h-out
                              256 '(1 2) score-fn ok-orc async-warmup?: #f commit?: #t)))
                (check ok => #f) (check st => 422)
                (check (hash-get rec "state_committed") => #f)
                (check (%f32-seal s0) => s0-seal)
                (check (%f32-seal h-out) => h-seal)))
            ;; (c) Total relational oracle prune -> 422, 0-ULP untouched, forked_k == disposed_k!
            (lookahead-start-next-wave! coord)
            (let-values (((ok st rec)
                          (execute-epistemic-microkernel-wave!
                            env +dom-good+ +pol-good+ '("sys") s0
                            probe h-res 2 rlogits 2 adp cap-u8 h-base h-out
                            256 '(1 2 3) score-fn fail-orc
                            req-wavefront-width: 3 async-warmup?: #f commit?: #t)))
              (check ok => #f) (check st => 422)
              (check (hash-get rec "forked_k") => 3)
              (check (hash-get rec "disposed_k") => 3)
              (check (%f32-seal s0) => s0-seal))
            ;; (d) commit?: #f readonly probe + Lyapunov divergence clamp (width 4 -> 1) + plvl 2 skip!
            (lookahead-start-next-wave! coord)
            (let-values (((ok st rec)
                          (execute-epistemic-microkernel-wave!
                            env +dom-good+ +pol-good+ '("sys") s0
                            probe h-res 2 rlogits 2 adp cap-u8 h-base h-out
                            256 '(1 2 3 4) score-fn ok-orc
                            req-wavefront-width: 4 pressure-level: 2
                            lyapunov-contracting?: #f async-warmup?: #f commit?: #f)))
              (check ok => #t) (check st => 200)
              (check (hash-get rec "state_committed") => #f)
              (check (hash-get rec "forked_k") => 1)
              (check (hash-get (hash-get rec "lookahead_dispatch") "skipped_by_governance") => #t)
              (check (%f32-seal s0) => s0-seal))
            (let ((tel (epistemic-microkernel-telemetry env)))
              (check (hash-get tel "waves_total") => 4)
              (check (hash-get tel "waves_committed") => 0)
              (check (hash-get tel "waves_aborted_0ulp") => 4)
              (check (hash-get tel "conservation_ok") => #t))))))

    (test-case "REQ-MICRO-1/5: 7th effect trap-suspend on worker thread & late-arrival cancel race"
      (let-values (((env _probe adp coord tbl) (%make-fixture)))
        ;; (a) 7th SRFI-226 effect `'emmu/trap-syscall-suspend` via unified `make-microkernel-effect-handlers`
        ;;     captured on a clean Gambit worker thread (zero unwind-protect barrier!).
        (let* ((handlers (make-microkernel-effect-handlers
                           env +dom-good+ +pol-good+ adp 128
                           (list (cons "ok" (lambda (_) #t)))))
               (cap-th (thread-start!
                         (make-thread
                           (lambda ()
                             (with-epistemic-microkernel-effects
                               handlers
                               (lambda ()
                                 (let ((resumed (perform! +emmu-effect-trap-suspend+
                                                          (hash ("tool" "graph-oracle")
                                                                ("expected_wait_ms" 25)
                                                                ("ttl_ticks" 10)))))
                                   (hash ("resumed_ok" #t) ("val" resumed))))
                               epoch: 7 trap-table: tbl))
                           'trap-capture-worker)))
               (trapped (thread-join! cap-th)))
          (check (hash-get trapped "status") => 'trapped)
          (check (hash-get trapped "pin_mode") => 'watch-only)
          (let-values (((_okc _cc cap-u8 _cmeta)
                        (pack-latent-capsule-u8
                          (make-f32vector 8 0.5) 1 8 +dom-good+ +src-model+ +dst-model+ +pol-good+)))
            ;; Resume on a second clean Gambit worker thread (true cross-thread fan-out migration!).
            (let* ((res-th (thread-start!
                             (make-thread
                               (lambda ()
                                 (let-values (((rok rst _rval)
                                               (trap-resume-with-capsule!
                                                 tbl (hash-get trapped "trap_id") adp cap-u8
                                                 (make-f32vector 12 0.25) (make-f32vector 12 0.0)
                                                 +dom-good+ +pol-good+)))
                                   (cons rok rst)))
                               'trap-resume-worker)))
                   (rpair  (thread-join! res-th)))
              (check (car rpair) => #t) (check (cdr rpair) => 200))))

        ;; (b) Explicit blocking-barrier LATE-ARRIVAL CANCELLATION RACE (Audit F5):
        ;;     background remote-EP worker enters `'inflight`, main thread reconciles layer 6
        ;;     cancelling it BEFORE worker finishes, then releases worker -> strict no-op!
        (let ((gdir     (new-cluster-capacity-directory "m2pro-host"))
              (entered  (make-atomic-fxbox 0))
              (release  (make-atomic-fxbox 0)))
          (cluster-capacity-update-raw! gdir "peer-slow" (* 512 1024 1024) 0 10)
          (let-values (((oks _cs rs)
                        (lookahead-submit-predictions!
                          coord 4 2 '(7) +dom-good+ +pol-good+ +src-model+
                          owner-fn: (lambda (_) "peer-slow")
                          gossip-dir: gdir now-epoch: 10 max-stale-epochs: 5
                          ep-prefetch-fn: (lambda (peer l eid _dt)
                                            (atomic-fxbox-set! entered 1 (memory-order release))
                                            (let spin ()
                                              (when (fx= (atomic-fxbox-ref release (memory-order acquire)) 0)
                                                (thread-yield!)
                                                (spin)))
                                            (hash ("peer" peer) ("layer" l) ("expert_id" eid)))
                          async?: #t)))
            (check oks => #t)
            (check (hash-get rs "dispatched") => 1)
            ;; Wait until worker is genuinely running mid-flight!
            (let wait-e ()
              (when (fx= (atomic-fxbox-ref entered (memory-order acquire)) 0)
                (thread-yield!)
                (wait-e)))
            ;; Early layer arrival reconciles BEFORE worker completes!
            (let-values (((rok _rc rr)
                          (lookahead-reconcile-exact-route!
                            coord 6 (make-f32vector 8 1.0) 2
                            +dom-good+ +pol-good+ +src-model+)))
              (check rok => #t)
              (check (hash-get rr "late_inflight_cancelled") => '(7))
              (check (hash-get rr "cancelled_count") => 1))
            ;; Release blocked worker so `%settle-worker-result!` fires LATE!
            (atomic-fxbox-set! release 1 (memory-order release))
            (lookahead-await-inflight! coord)
            (let ((tel (lookahead-coordinator-telemetry coord)))
              (check (hash-get tel "issued") => 1)
              (check (hash-get tel "inflight") => 0)
              (check (hash-get tel "ready") => 0)
              (check (hash-get tel "active_keys") => 0)
              (check (hash-get tel "cancelled") => 1)
              (check (hash-get tel "conservation_ok") => #t))))))

    (test-case "REQ-MICRO-3: normalized 3-value IoC HTTP gateway across all 5 prefixes (Audit F1)"
      (let-values (((env _probe _adp _coord _tbl) (%make-fixture)))
        (let-values (((s1 j1) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "GET" "/v1/microkernel/telemetry" ""))))
                     ((s2 j2) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "POST" "/v1/microkernel/governance-plan"
                                             "{\"pressure_level\":2,\"lyapunov_contracting\":false}"))))
                     ((s3 j3) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "POST" "/v1/microkernel/roi"
                                             "{\"cart_tokens_avoided\":2048,\"horizon_delta\":2}"))))
                     ((s4 j4) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "GET" "/v1/cartridges/telemetry" ""))))
                     ((s5 j5) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "POST" "/v1/wavefront/subspace-plan"
                                             "{\"vocab_size\":1024,\"hidden_dim\":256,\"syntax_ids\":[1,2,3]}"))))
                     ;; Legacy `(list ok? status body)` routers normalized to 3 values WITH `"ok"`!
                     ((s6 j6) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "GET" "/v1/traps/telemetry" ""))))
                     ((s7 j7) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "GET" "/v1/lookahead/telemetry" ""))))
                     ((sb jb) (%expect-3vals-json
                                (lambda () (dispatch-epistemic-microkernel-route
                                             env "POST" "/v1/microkernel/governance-plan" "{bad")))))
          (check s1 => 200) (check (hash-get j1 "ok") => #t) (check (hash-get j1 "conservation_ok") => #t)
          (check s2 => 200) (check (hash-get j2 "effective_ring_banks") => 1)
          (check (hash-get j2 "effective_wavefront_width") => 1)
          (check s3 => 200) (check (hash-get j3 "total_prefill_tokens_saved") => 3072)
          (check (hash-get j3 "ep_fully_folded") => #t)
          (check s4 => 200) (check (hash-get j4 "ok") => #t)
          (check s5 => 200) (check (hash-get j5 "ok") => #t)
          (check s6 => 200) (check (hash-get j6 "ok") => #t)
          (check s7 => 200) (check (hash-get j7 "ok") => #t)
          (check sb => 400) (check (hash-get jb "ok") => #f)
          (check (dispatch-epistemic-microkernel-route env "GET" "/v1/unknown" "") => #f)
          (displayln "PHASE77_E2E_OK adr0124_epistemic_microkernel_grand_loop=verified"))))))
