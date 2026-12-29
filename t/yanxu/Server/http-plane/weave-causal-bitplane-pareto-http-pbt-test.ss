;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for `Server.HttpPlane`
;;; `weave-causal-bitplane-pareto-ingress` (`< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@ .call .o .mix)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/objects
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
        :tao3k/kontinuum/server/http-plane/weave-causal-bitplane-pareto-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export weave-causal-bitplane-pareto-http-pbt-test)

(def (%mk-peer wid tenant-id domain-u64 bpb)
  (let* ((arena (emmu-arena-create 64 bpb))
         (pool  (emuu-canonical-pool-create))
         (wn    (make-weave-worker-node
                  wid tenant-id domain-u64 'hybrid-ssm-moe 1
                  '() '() '#() (make-u64vector 4 0) 0 8 #t)))
    (make-weave-peer-handoff-endpoint wn arena pool #f #f #f #f)))

(def (%fill-seq! arena seq nblks bpb)
  (let lp ((b 0))
    (when (fx< b nblks)
      (when (fx<= (emmu-seq-block-count seq) b)
        (emmu-seq-append-new-block! seq))
      (let ((bid (emmu-seq-ensure-writable-block! seq b))
            (buf (make-u8vector bpb 0)))
        (let wlp ((w 0))
          (when (fx< (fx* w 4) bpb)
            (let ((off (fx* w 4)))
              (u8vector-set! buf off         (fxand (fx+ b w) #x3F))
              (u8vector-set! buf (fx+ off 1) #x01)
              (u8vector-set! buf (fx+ off 2) (fxior #x80 (fxand (fx+ b w) #x1F)))
              (u8vector-set! buf (fx+ off 3) #x3F))
            (wlp (fx+ w 1))))
        (emmu-slab-write-bytes! arena bid buf 0 bpb))
      (lp (fx+ b 1)))))

(def (%make-c3-and-5obl)
  (values
    (leanpoo-make-c3-graph
      '(("RouterQuiescentSuperwaveProto."
         "ShannonSourceChannelContractMixin."
         "ThermodynamicContinuumMixin."
         "EpistemicEnvelopeContractMixin.")
        ("ShannonSourceChannelContractMixin.")
        ("ThermodynamicContinuumMixin.")
        ("EpistemicEnvelopeContractMixin.")))
    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))

(def weave-causal-bitplane-pareto-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Causal-Clause Bitplane Cut, OOPP Super32 Prefetch & Hardware-Counter Pareto Superwave Ingress PBT"

    (test-case "HTTP weave_causal_bitplane_cut: 0-GPU probe, exact-lossless vs clause-filtered 4-tier wire dominance, inline OOPP Super32 prefetch & write-ahead tombstone fencing"
      (reset-http-weave-causal-bitplane-pareto-metrics!)
      (let* ((bpb 256)
             (s-arena (emmu-arena-create 64 bpb))
             (ep      (%mk-peer 'weave-peer-http-alpha "tenant-http" 88 bpb))
             (p-pool  (weave-peer-handoff-endpoint-canonical-pool ep))
             ;; Build SGPT page table for inline `(oopp +block-isolated-attention)` Super32 prefetch
             (dim 16)
             (tbl (sgpt-page-table-create dim ball-leaf-cap: 2))
             (mk-v (lambda (base a0 a1)
                     (let ((v (make-f32vector dim base)))
                       (f32vector-set! v 0 a0) (f32vector-set! v 1 a1) v)))
             (ins! (lambda (pid v z0? tier)
                     (let ((lo (make-f32vector dim 0.0)) (hi (make-f32vector dim 0.0)))
                       (let lp ((i 0))
                         (when (fx< i dim)
                           (f32vector-set! lo i (fl- (f32vector-ref v i) 0.02))
                           (f32vector-set! hi i (fl+ (f32vector-ref v i) 0.02))
                           (lp (fx+ i 1))))
                       (sgpt-page-table-insert-block! tbl pid lo hi zone0-anchor?: z0? tier: tier)
                       (cons pid v))))
             (p0 (ins! 0 (mk-v 0.10  0.50  0.20) #t 's0-pinned))
             (p1 (ins! 1 (mk-v -0.5 -0.40 -0.30) #f 's2-demoted))
             (p3 (ins! 3 (mk-v 0.05 -2.400090 7.0000) #f 's2-demoted))
             (p4 (ins! 4 (mk-v 0.05 -2.350000 7.0200) #f 's2-demoted))
             (p5 (ins! 5 (mk-v 0.50 -4.000000 9.0000) #f 's0-pinned))
             (alist (list p0 p1 p3 p4 p5))
             (_dred (begin (sgpt-page-table-dred-defeat! tbl 5)
                           (sgpt-page-table-rebuild-balls! tbl)))
             (q-tie (let ((q (make-f32vector dim 0.0)))
                      (f32vector-set! q 0 -0.40) (f32vector-set! q 1 1.00) q)))
        ;; 1. 0-GPU refuted premise short-circuit
        (let ((req-ref (hash ("session_id" "http-ccb-ref")
                             ("weave_causal_bitplane_cut" (hash ("premise_refuted" #t))))))
          (check (jepa-cluster-ingress-request-enabled? req-ref) => #t)
          (check (probe-http-jepa-cluster-zero-gpu-ready? req-ref) => #t)
          (let-values (((_t fin wakes _p _s meta) (execute-http-jepa-cluster-ingress! req-ref)))
            (check fin => "premise_refuted_short_circuit")
            (check wakes => 0)
            (check (hash-ref meta "premise_short_circuited") => #t)))
        ;; 2. Live HTTP `weave_causal_bitplane_cut` with session eviction tombstone + inline narrow-margin Super32 escalation
        (let* ((reg    (create-http-jepa-cluster-session-registry max-sessions: 1))
               (s1     (resolve-http-jepa-cluster-session! reg "http-ccb-s1" now-ms: 1000))
               (_cep1  (commit-http-jepa-cluster-session-epoch! s1 3))
               (_s2    (resolve-http-jepa-cluster-session! reg "http-ccb-s2" now-ms: 2000))
               (_ev    (evict-http-jepa-cluster-sessions! reg now-ms: 3000))
               (seq-cs (emmu-seq-create s-arena 16))
               (_fill  (%fill-seq! s-arena seq-cs 7 bpb))
               (mf-cs  (attach-edvm-manifold! seq-cs (create-edvm-seq-manifold 64 2)))
               (mbank  (create-intent-moe-bank 2 6 base-core-cap: 2 cap-per-layer: 5))
               (_bindm (edvm-manifold-set-moe-residency-bank! mf-cs mbank))
               (_seed0 (let ((b0 (make-u8vector bpb 0)))
                         (emmu-slab-read-bytes! s-arena (emmu-seq-block-at seq-cs 0) b0 0 bpb)
                         (emuu-canonical-pool-intern! p-pool 1 1 0 b0)))
               (req-cs (hash ("session_id" "http-ccb-s1")
                             ("weave_causal_bitplane_cut"
                              (hash ("weave_tenant_id" "tenant-http")
                                    ("weave_domain_u64" 88)
                                    ("thinking_mode" "certified-shortcircuit")
                                    ("tokens_per_block" 4)
                                    ("prompt_tokens" 4)
                                    ("isolated_fact_block_lens" '(4 4))
                                    ("dead_branch_tokens" 4)
                                    ("live_think_tokens" 8)
                                    ("answer_tokens" 4)
                                    ("min_think_budget" 3)
                                    ("goal_certified_at_step" 4)
                                    ("observed_coactive_experts" '(3 4))
                                    ("observed_margin" 5.0)
                                    ("tombstone_retracted_clauses" '(6))
                                    ("super32_prefetch"
                                     (hash ("sgpt_table" tbl)
                                           ("query_vec" q-tie)
                                           ("page_keys_alist" alist)
                                           ("tau_fault" 1.0)
                                           ("fault_blocks_cap" 3)
                                           ("delayed_needle_page_id" 3))))))))
          (let-values (((txt fin _w phys saved meta)
                        (execute-http-jepa-cluster-ingress!
                          req-cs cluster-registry: reg src-arena: s-arena
                          base-seq: seq-cs peer-endpoints: (list ep))))
            (check fin => "stop")
            (check txt => "weave-peer-http-alpha")
            (check (hash-ref meta "admitted") => #t)
            (check (hash-ref meta "oopp_fact_waves_planned") => 2)
            (check (> (hash-ref meta "moe_experts_unloaded") 0) => #t)
            (check (hash-ref meta "active_zero_bleed") => #t)
            (check (hash-ref meta "audit_view_exact_recall") => #t)
            (check (hash-ref meta "turn_next_reprefill_waves") => 0)
            (check (>= (hash-ref meta "elided_dead_or_folded_blocks") 2) => #t)
            (check (hash-ref meta "resurrected_dead_clauses") => 0)
            (check (< (hash-ref meta "clause_filtered_wire_bytes")
                      (hash-ref meta "unfiltered_progressive_wire_bytes")) => #t)
            (check (< (hash-ref meta "unfiltered_progressive_wire_bytes")
                      (hash-ref meta "split_merkle_full_wire_bytes")) => #t)
            (check (< (hash-ref meta "split_merkle_full_wire_bytes")
                      (hash-ref meta "monolithic_wire_bytes")) => #t)
            (check (> saved 0) => #t)
            (check (> phys 0) => #t)
            ;; Inline OOPP Super32 progressive bitplane prefetch assertions
            (check (hash-ref meta "super32_admitted") => #t)
            (check (hash-ref meta "super32_zone0_preserved") => #t)
            (check (hash-ref meta "super32_delayed_needle_recalled") => #t)
            (check (>= (hash-ref meta "super32_dred_zombies_blocked") 1) => #t)
            (check (hash-ref meta "super32_static_4bit_flipped") => #t)
            (check (>= (hash-ref meta "super32_lsb_escalated_pages") 2) => #t)
            (check (hash-ref meta "super32_zero_ulp_winner_parity") => #t))
          ;; Cross-tenant HTTP request rejected fail-closed
          (let ((req-xt (hash ("session_id" "http-ccb-xt")
                              ("weave_causal_bitplane_cut"
                               (hash ("weave_tenant_id" "tenant-rogue")
                                     ("weave_domain_u64" 88))))))
            (let-values (((_t fin _w _p _s meta)
                          (execute-http-jepa-cluster-ingress!
                            req-xt src-arena: s-arena base-seq: seq-cs peer-endpoints: (list ep))))
              (check fin => "causal_bitplane_cut_rejected")
              (check (hash-ref meta "admitted") => #f))))))

    (test-case "HTTP weave_counter_pareto_superwave: active zero-tear staging, quiescent drain promotion & circuit-breaker quarantine"
      (reset-http-weave-causal-bitplane-pareto-metrics!)
      (flush-superwave-dispatch-cache!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%make-c3-and-5obl)))
              (let* ((coord (create-router-quiescent-superwave-coordinator
                              c3 obl5 initial-wait-us: 1500 initial-dram-bytes: 8388608
                              initial-energy-uj: 24000 initial-risk-mnats: 78))
                     (cwin  (create-router-hardware-counter-window window-capacity: 6))
                     (spec  (.mix (.o .emit-kernel-source:
                                      (lambda (cfg)
                                        (list (cons 'language 'ascendc-bare-cce)
                                              (cons 'entry-name "kont_rmsnorm_swiglu_cce")
                                              (cons 'source-code
                                                    (call-with-output-string
                                                      (lambda (p) (display "/* AscendC */ " p) (write cfg p))))
                                              (cons 'audit-0ulp-ok? #t)
                                              (cons 'audit-pipe-ok? #t)
                                              (cons 'audit-sram-ok? #t))))
                                  STileRmsNormSwiGluAscendSpec.))
                     (op-nm (.@ spec operator-name))
                     (bk-nm (.@ spec backend))
                     (base-r (.call spec .evaluate-candidate '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
                     (mid-r  (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
                     (fast-r (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
                     (art1   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                               mid-r base-r constraint-rev: 1 constraint-label: "http-rev1"
                               proto-name: 'HttpCounterChampV1.))
                     (art2   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                               fast-r base-r constraint-rev: 2 constraint-label: "http-rev2"
                               proto-name: 'HttpCounterChampV2.))
                     (rec1   "http-counter-pareto:v1")
                     (dig1   (formal-proof-kernel-attest-digest rec1))
                     (rec2   "http-counter-pareto:v2")
                     (dig2   (formal-proof-kernel-attest-digest rec2)))
                ;; 1. Quiescent promotion of V1 via HTTP wire counter samples
                (let ((req1 (hash ("session_id" "http-cp-1")
                                  ("weave_counter_pareto_superwave"
                                   (hash ("action" "record_and_evolve")
                                         ("coordinator" coord)
                                         ("counter_window" cwin)
                                         ("operator_name" op-nm)
                                         ("backend" bk-nm)
                                         ("counter_samples"
                                          (list (hash ("wait_us" 1260) ("dram_bytes" 6200000) ("energy_uj" 20000) ("risk_mnats" 72))
                                                (hash ("wait_us" 1240) ("dram_bytes" 6100000) ("energy_uj" 19800) ("risk_mnats" 71))))
                                         ("candidate_spec" spec)
                                         ("candidate_artifact" art1)
                                         ("canonical_recipe" rec1)
                                         ("claimed_digest" dig1))))))
                  (check (probe-http-jepa-cluster-zero-gpu-ready? req1) => #t)
                  (let-values (((txt fin _w _p _s meta) (execute-http-jepa-cluster-ingress! req1)))
                    (check fin => "stop")
                    (check txt => "HttpCounterChampV1.")
                    (check (hash-ref meta "committed_quiescent") => #t)
                    (check (hash-ref meta "pending_mask") => #b01000)
                    (check (hash-ref meta "recertified_mask") => #b11111)))
                ;; 2. Begin active VSync turn over HTTP -> stage V2 with 0 mid-turn tear -> end turn drains & promotes V2!
                (let ((req-beg (hash ("session_id" "http-cp-1")
                                     ("weave_counter_pareto_superwave"
                                      (hash ("action" "begin_turn")
                                            ("coordinator" coord)
                                            ("operator_spec" spec)
                                            ("m_eff" 16) ("n_layers" 16)))))
                      (req-stg (hash ("session_id" "http-cp-1")
                                     ("weave_counter_pareto_superwave"
                                      (hash ("action" "record_and_evolve")
                                            ("coordinator" coord)
                                            ("counter_window" cwin)
                                            ("operator_name" op-nm)
                                            ("backend" bk-nm)
                                            ("counter_samples"
                                             (list (hash ("wait_us" 980) ("dram_bytes" 5100000) ("energy_uj" 16800) ("risk_mnats" 66))
                                                   (hash ("wait_us" 960) ("dram_bytes" 5000000) ("energy_uj" 16500) ("risk_mnats" 65))))
                                            ("candidate_spec" spec)
                                            ("candidate_artifact" art2)
                                            ("canonical_recipe" rec2)
                                            ("claimed_digest" dig2)))))
                      (req-end (hash ("session_id" "http-cp-1")
                                     ("weave_counter_pareto_superwave"
                                      (hash ("action" "end_turn")
                                            ("coordinator" coord))))))
                  (let-values (((txt-b _fb _wb _pb _sb meta-b) (execute-http-jepa-cluster-ingress! req-beg)))
                    (check txt-b => "HttpCounterChampV1.")
                    (check (> (hash-ref meta-b "eliminated_launches") 0) => #t))
                  (let-values (((txt-s _fs _ws _ps _ss meta-s) (execute-http-jepa-cluster-ingress! req-stg)))
                    (check (hash-ref meta-s "staged_zero_tear") => #t)
                    ;; Active turn still sees V1 (`0` torn mid-turn reads!)
                    (check txt-s => "HttpCounterChampV1."))
                  (let-values (((_te fin-e _we _pe _se meta-e) (execute-http-jepa-cluster-ingress! req-end)))
                    (check fin-e => "quiescent_turn_drained")
                    (check (hash-ref meta-e "quiescent_drained") => #t)))
                ;; 3. Inject hardware counter parity/NaN anomaly over HTTP -> trips circuit breaker & quarantines V2!
                (let ((req-cb (hash ("session_id" "http-cp-1")
                                    ("weave_counter_pareto_superwave"
                                     (hash ("action" "record_and_evolve")
                                           ("coordinator" coord)
                                           ("counter_window" cwin)
                                           ("operator_name" op-nm)
                                           ("backend" bk-nm)
                                           ("counter_samples"
                                            (list (hash ("wait_us" 940) ("dram_bytes" 5000000) ("energy_uj" 16500) ("risk_mnats" 65)
                                                        ("parity_ok" #f) ("nan_inf_count" 1)))))))))
                  (let-values (((txt-c fin-c _wc _pc _sc meta-c) (execute-http-jepa-cluster-ingress! req-cb)))
                    (check fin-c => "counter_circuit_breaker_quarantined")
                    (check (hash-ref meta-c "circuit_breaker_tripped") => #t)
                    (check (hash-ref meta-c "quarantined") => #t)
                    (check txt-c => "HttpCounterChampV1.")))
                ;; 4. Attempting to re-promote quarantined V2 over HTTP fails closed!
                (let ((req-re (hash ("session_id" "http-cp-1")
                                    ("weave_counter_pareto_superwave"
                                     (hash ("action" "record_and_evolve")
                                           ("coordinator" coord)
                                           ("counter_window" cwin)
                                           ("operator_name" op-nm)
                                           ("backend" bk-nm)
                                           ("counter_samples"
                                            (list (hash ("wait_us" 900) ("dram_bytes" 4800000) ("energy_uj" 16000) ("risk_mnats" 62))
                                                  (hash ("wait_us" 890) ("dram_bytes" 4800000) ("energy_uj" 15900) ("risk_mnats" 61))))
                                           ("candidate_spec" spec)
                                           ("candidate_artifact" art2)
                                           ("canonical_recipe" rec2)
                                           ("claimed_digest" dig2))))))
                  (let-values (((_tr fin-r _wr _pr _sr meta-r) (execute-http-jepa-cluster-ingress! req-re)))
                    (check fin-r => "counter_pareto_rejected")
                    (check (hash-ref meta-r "admitted") => #f)
                    (check (hash-ref meta-r "quarantined") => #t)))))))))))
