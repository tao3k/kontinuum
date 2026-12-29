;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Down-Dispatched `(emmu-kv +dual-view-isolation)` x `(oopp +prefill +block-isolated-attention)`
;;; Causal-Clause Filtered Progressive Bitplane Migration & Outward `Super32` `SGPT x CEGAR`
;;; Delayed-Salience Prefetch (`REQ-EDVM-43`), Coupled with `Router.causal-clause-bitplane-governor`
;;; and `Server.HttpPlane` (`weave-causal-bitplane-pareto-ingress`) Closed-Loop Hardware-Counter
;;; Quiescent 4D Pareto `S-Tile-Lang` Super-Wave Promotion & Anomaly Circuit-Breaker (`REQ-EDVM-44`)
;;; Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@ .call .o .mix)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/runtime/oopp/types
        :tao3k/kontinuum/runtime/oopp/objects
        :tao3k/kontinuum/runtime/oopp/interface
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/types
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/interface
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
        :tao3k/kontinuum/server/http-plane/weave-causal-bitplane-pareto-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-causal-bitplane-and-counter-pareto-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%mk-peer wid tenant-id domain-u64 bpb)
  (let* ((arena (emmu-arena-create 32 bpb))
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

(def (run-live-causal-bitplane-and-counter-pareto-crucible)
  (reset-http-weave-causal-bitplane-pareto-metrics!)
  (flush-superwave-dispatch-cache!)
  (let* ((obl5     (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (c3       (leanpoo-make-c3-graph
                     '(("RouterQuiescentSuperwaveProto."
                        "ShannonSourceChannelContractMixin."
                        "ThermodynamicContinuumMixin."
                        "EpistemicEnvelopeContractMixin.")
                       ("ShannonSourceChannelContractMixin.")
                       ("ThermodynamicContinuumMixin.")
                       ("EpistemicEnvelopeContractMixin."))))
         (oopp-exp (.@ (.@ Oopp core) exports))
         (ccbg-exp (.@ (.@ CausalClauseBitplaneGovernor core) exports))
         (scope?   (and (element? OoppScopeType oopp-exp)
                        (eq? (.@ (validate OoppScopeType oopp-exp) OoppProto.) OoppProto.)
                        (element? RouterCausalClauseBitplaneGovernorScopeType ccbg-exp)
                        (eq? (.@ (validate RouterCausalClauseBitplaneGovernorScopeType ccbg-exp)
                                 RouterCausalClauseBitplaneGovernorProto.)
                             RouterCausalClauseBitplaneGovernorProto.)
                        (shannon-source-channel-contract-valid?
                          RouterCausalClauseBitplaneGovernorProto.)
                        (engine-contract-admissible?
                          RouterCausalClauseBitplaneGovernorProto. 'paper-ccbg)))
         (rec      (router-recertify-causal-clause-bitplane-policy!
                     obl5 new-cegar-margin-bp: 23000 new-tau-cert-mnats: 95))
         (rec-ok?  (and (cdr (assq 'admitted? rec))
                        (fx= (cdr (assq 'pending-mask rec)) #b00100)
                        (fx= (cdr (assq 'recertified-mask rec)) #b11111)
                        (fx= (cdr (assq 'cached-untouched-obligations rec)) 4)))
         (ccb-ok? #f) (ccb-gain 1.0)
         (hcp-ok? #f) (hcp-gain 1.0))

    ;; 1. `REQ-EDVM-43`: Live HTTP `weave_causal_bitplane_cut` + inline `OOPP Super32` prefetch
    (let* ((bpb 256) (dim 16)
           (s-arena (emmu-arena-create 32 bpb))
           (ep      (%mk-peer 'paper-ccb-peer "tenant-paper-ccb" 88 bpb))
           (p-arena (weave-peer-handoff-endpoint-arena ep))
           (p-pool  (weave-peer-handoff-endpoint-canonical-pool ep))
           (reg     (create-http-jepa-cluster-session-registry max-sessions: 1))
           (seq-ll  (emmu-seq-create s-arena 12))
           (seq-cs  (emmu-seq-create s-arena 12))
           (tbl     (sgpt-page-table-create dim ball-leaf-cap: 2))
           (mk-v    (lambda (base a0 a1)
                      (let ((v (make-f32vector dim base)))
                        (f32vector-set! v 0 a0) (f32vector-set! v 1 a1) v)))
           (ins!    (lambda (pid v z0? tier)
                      (let ((lo (make-f32vector dim 0.0)) (hi (make-f32vector dim 0.0)))
                        (let lp ((i 0))
                          (when (fx< i dim)
                            (f32vector-set! lo i (fl- (f32vector-ref v i) 0.02))
                            (f32vector-set! hi i (fl+ (f32vector-ref v i) 0.02))
                            (lp (fx+ i 1))))
                        (sgpt-page-table-insert-block! tbl pid lo hi zone0-anchor?: z0? tier: tier)
                        (cons pid v))))
           (alist   (list (ins! 0 (mk-v 0.10  0.50  0.20) #t 's0-pinned)
                          (ins! 1 (mk-v -0.5 -0.40 -0.30) #f 's2-demoted)
                          (ins! 3 (mk-v 0.05 -2.400090 7.0000) #f 's2-demoted)
                          (ins! 4 (mk-v 0.05 -2.350000 7.0200) #f 's2-demoted)
                          (ins! 5 (mk-v 0.50 -4.000000 9.0000) #f 's0-pinned)))
           (q-tie   (let ((q (make-f32vector dim 0.0)))
                      (f32vector-set! q 0 -0.40) (f32vector-set! q 1 1.00) q)))
      (try
        (sgpt-page-table-dred-defeat! tbl 5)
        (sgpt-page-table-rebuild-balls! tbl)
        (%fill-seq! s-arena seq-ll 7 bpb)
        (%fill-seq! s-arena seq-cs 7 bpb)
        (attach-edvm-manifold! seq-ll (create-edvm-seq-manifold 64 2))
        (let ((mf-cs (attach-edvm-manifold! seq-cs (create-edvm-seq-manifold 64 2)))
              (mbank (create-intent-moe-bank 2 6 base-core-cap: 2 cap-per-layer: 5)))
          (edvm-manifold-set-moe-residency-bank! mf-cs mbank))
        (let ((b0 (make-u8vector bpb 0)))
          (emmu-slab-read-bytes! s-arena (emmu-seq-block-at seq-cs 0) b0 0 bpb)
          (emuu-canonical-pool-intern! p-pool 1 1 0 b0))
        (let ((s1 (resolve-http-jepa-cluster-session! reg "paper-ccb-s1" now-ms: 1000)))
          (commit-http-jepa-cluster-session-epoch! s1 3)
          (resolve-http-jepa-cluster-session! reg "paper-ccb-s2" now-ms: 2000)
          (evict-http-jepa-cluster-sessions! reg now-ms: 3000))
        (let ((r-ll (hash ("session_id" "paper-ccb-ll")
                          ("weave_causal_bitplane_cut"
                           (hash ("weave_tenant_id" "tenant-paper-ccb") ("weave_domain_u64" 88)
                                 ("thinking_mode" "exact-lossless")
                                 ("tokens_per_block" 4) ("live_think_tokens" 8)
                                 ("min_think_budget" 3) ("goal_certified_at_step" 4)))))
              (r-cs (hash ("session_id" "paper-ccb-s1")
                          ("weave_causal_bitplane_cut"
                           (hash ("weave_tenant_id" "tenant-paper-ccb") ("weave_domain_u64" 88)
                                 ("thinking_mode" "certified-shortcircuit")
                                 ("tokens_per_block" 4) ("prompt_tokens" 4)
                                 ("isolated_fact_block_lens" '(4 4))
                                 ("dead_branch_tokens" 4) ("live_think_tokens" 8) ("answer_tokens" 4)
                                 ("min_think_budget" 3) ("goal_certified_at_step" 4)
                                 ("observed_coactive_experts" '(3 4)) ("observed_margin" 5.0)
                                 ("tombstone_retracted_clauses" '(6))
                                 ("super32_prefetch"
                                  (hash ("sgpt_table" tbl) ("query_vec" q-tie)
                                        ("page_keys_alist" alist) ("tau_fault" 1.0)
                                        ("fault_blocks_cap" 3) ("delayed_needle_page_id" 3))))))))
          (let-values (((_tl fl _wl _pl _sl ml)
                        (execute-http-jepa-cluster-ingress!
                          r-ll src-arena: s-arena base-seq: seq-ll peer-endpoints: (list ep)))
                       ((tc fc _wc _pc _sc mc)
                        (execute-http-jepa-cluster-ingress!
                          r-cs cluster-registry: reg src-arena: s-arena
                          base-seq: seq-cs peer-endpoints: (list ep))))
            (set! ccb-gain (hash-ref mc "wire_shannon_gain"))
            (set! ccb-ok?
              (and scope? rec-ok?
                   (string=? fl "stop") (eq? (hash-ref ml "exact_lossless_preserved") #t)
                   (fx= (hash-ref ml "think_tokens_emitted") 8)
                   (string=? fc "stop") (string=? tc "paper-ccb-peer")
                   (fx= (hash-ref mc "oopp_fact_waves_planned") 2)
                   (> (hash-ref mc "moe_experts_unloaded") 0)
                   (eq? (hash-ref mc "active_zero_bleed") #t)
                   (eq? (hash-ref mc "audit_view_exact_recall") #t)
                   (fx= (hash-ref mc "turn_next_reprefill_waves") 0)
                   (>= (hash-ref mc "elided_dead_or_folded_blocks") 2)
                   (fx= (hash-ref mc "resurrected_dead_clauses") 0)
                   (< (hash-ref mc "clause_filtered_wire_bytes")
                      (hash-ref mc "unfiltered_progressive_wire_bytes"))
                   (< (hash-ref mc "unfiltered_progressive_wire_bytes")
                      (hash-ref mc "split_merkle_full_wire_bytes"))
                   (< (hash-ref mc "split_merkle_full_wire_bytes")
                      (hash-ref mc "monolithic_wire_bytes"))
                   (> ccb-gain 2.0)
                   (eq? (hash-ref mc "super32_admitted") #t)
                   (eq? (hash-ref mc "super32_zone0_preserved") #t)
                   (eq? (hash-ref mc "super32_delayed_needle_recalled") #t)
                   (>= (hash-ref mc "super32_dred_zombies_blocked") 1)
                   (eq? (hash-ref mc "super32_static_4bit_flipped") #t)
                   (>= (hash-ref mc "super32_lsb_escalated_pages") 2)
                   (eq? (hash-ref mc "super32_zero_ulp_winner_parity") #t)))))
        (finally
          (destroy-http-jepa-cluster-session-arenas! reg)
          (emmu-seq-release-all! seq-ll)
          (emmu-seq-release-all! seq-cs)
          (emmu-arena-destroy! s-arena)
          (emmu-arena-destroy! p-arena))))

    ;; 2. `REQ-EDVM-44`: Live HTTP `weave_counter_pareto_superwave` closed-loop promotion & circuit-breaker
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
                     mid-r base-r constraint-rev: 1 constraint-label: "paper-rev1"
                     proto-name: 'PaperCounterChampV1.))
           (art2   (crystallize-s-tile-lang-champion
                     spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                     fast-r base-r constraint-rev: 2 constraint-label: "paper-rev2"
                     proto-name: 'PaperCounterChampV2.))
           (rec1   "paper-counter-pareto:v1")
           (dig1   (formal-proof-kernel-attest-digest rec1))
           (rec2   "paper-counter-pareto:v2")
           (dig2   (formal-proof-kernel-attest-digest rec2))
           (req1   (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "record_and_evolve") ("coordinator" coord) ("counter_window" cwin)
                                ("operator_name" op-nm) ("backend" bk-nm)
                                ("counter_samples"
                                 (list (hash ("wait_us" 1260) ("dram_bytes" 6200000) ("energy_uj" 20000) ("risk_mnats" 72))
                                       (hash ("wait_us" 1240) ("dram_bytes" 6100000) ("energy_uj" 19800) ("risk_mnats" 71))))
                                ("candidate_spec" spec) ("candidate_artifact" art1)
                                ("canonical_recipe" rec1) ("claimed_digest" dig1)))))
           (req-b  (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "begin_turn") ("coordinator" coord)
                                ("operator_spec" spec) ("m_eff" 16) ("n_layers" 16)))))
           (req-s  (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "record_and_evolve") ("coordinator" coord) ("counter_window" cwin)
                                ("operator_name" op-nm) ("backend" bk-nm)
                                ("counter_samples"
                                 (list (hash ("wait_us" 980) ("dram_bytes" 5100000) ("energy_uj" 16800) ("risk_mnats" 66))
                                       (hash ("wait_us" 960) ("dram_bytes" 5000000) ("energy_uj" 16500) ("risk_mnats" 65))))
                                ("candidate_spec" spec) ("candidate_artifact" art2)
                                ("canonical_recipe" rec2) ("claimed_digest" dig2)))))
           (req-e  (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "end_turn") ("coordinator" coord)))))
           (req-cb (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "record_and_evolve") ("coordinator" coord) ("counter_window" cwin)
                                ("operator_name" op-nm) ("backend" bk-nm)
                                ("counter_samples"
                                 (list (hash ("wait_us" 940) ("dram_bytes" 5000000) ("energy_uj" 16500) ("risk_mnats" 65)
                                             ("parity_ok" #f) ("nan_inf_count" 1))))))))
           (req-re (hash ("session_id" "paper-cp")
                         ("weave_counter_pareto_superwave"
                          (hash ("action" "record_and_evolve") ("coordinator" coord) ("counter_window" cwin)
                                ("operator_name" op-nm) ("backend" bk-nm)
                                ("counter_samples"
                                 (list (hash ("wait_us" 900) ("dram_bytes" 4800000) ("energy_uj" 16000) ("risk_mnats" 62))
                                       (hash ("wait_us" 890) ("dram_bytes" 4800000) ("energy_uj" 15900) ("risk_mnats" 61))))
                                ("candidate_spec" spec) ("candidate_artifact" art2)
                                ("canonical_recipe" rec2) ("claimed_digest" dig2))))))
      (let*-values (((t1 f1 _w1 _p1 _s1 m1) (execute-http-jepa-cluster-ingress! req1))
                    ((tb _fb _wb _pb _sb mb) (execute-http-jepa-cluster-ingress! req-b))
                    ((ts _fs _ws _ps _ss ms) (execute-http-jepa-cluster-ingress! req-s))
                    ((_te fe _we _pe _se me) (execute-http-jepa-cluster-ingress! req-e))
                    ((tc fc _wc _pc _sc mc) (execute-http-jepa-cluster-ingress! req-cb))
                    ((_tr fr _wr _pr _sr mr) (execute-http-jepa-cluster-ingress! req-re)))
        (set! hcp-gain (/ 1500.0 970.0))
        (set! hcp-ok?
          (and (string=? f1 "stop") (string=? t1 "PaperCounterChampV1.")
               (eq? (hash-ref m1 "committed_quiescent") #t)
               (string=? tb "PaperCounterChampV1.") (> (hash-ref mb "eliminated_launches") 0)
               (eq? (hash-ref ms "staged_zero_tear") #t) (string=? ts "PaperCounterChampV1.")
               (string=? fe "quiescent_turn_drained") (eq? (hash-ref me "quiescent_drained") #t)
               (string=? fc "counter_circuit_breaker_quarantined")
               (eq? (hash-ref mc "circuit_breaker_tripped") #t)
               (string=? tc "PaperCounterChampV1.")
               (string=? fr "counter_pareto_rejected")
               (eq? (hash-ref mr "quarantined") #t)))))
    (values ccb-ok? ccb-gain hcp-ok? hcp-gain)))
