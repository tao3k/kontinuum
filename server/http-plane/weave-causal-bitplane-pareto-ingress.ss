;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-causal-bitplane-pareto-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.causal-clause-bitplane-governor`
;;;            and down-dispatched `(emmu-kv +dual-view-isolation)` + `(oopp +block-isolated-attention)`
;;;            via `prefix-in`; `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave-causal-bitplane-cut`: Multi-turn causal-clause fold, `8B` dead-branch
;;;      tombstone-filtered `Split-Merkle` migration (`0` Turn-2 body re-prefill, `0`
;;;      dead-branch resurrection), and optional inline `(oopp +block-isolated-attention)`
;;;      `Super32` outward-interval `SGPT × CEGAR` progressive bitplane page-in;
;;;   2. `weave-counter-pareto-superwave`: Closed-loop hardware performance-counter
;;;      sampling into turn-quiescent 4D Pareto `S-Tile-Lang` Super-Wave promotion
;;;      (active-wave `0`-tear staging, quiescent commit, and anomaly circuit-breaker).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/types
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/objects
        "./jepa-cluster-session-eviction.ss"
        "./jepa-cluster-session-registry.ss"
        "./weave-bitplane-dma-counter-gossip-ingress.ss")

(export
  (import: "./weave-bitplane-dma-counter-gossip-ingress.ss")
  http-weave-causal-bitplane-pareto-metrics
  reset-http-weave-causal-bitplane-pareto-metrics!
  weave-causal-bitplane-pareto-payload
  weave-causal-bitplane-pareto-zero-gpu-ready?
  execute-http-weave-causal-bitplane-or-pareto-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwcb-tel-slots+
  '((causal-bitplane-cut-requests . 0) (lossless-firewall-cuts . 1)
    (elided-dead-or-folded-blocks . 2) (inline-super32-prefetches . 3)
    (counter-pareto-requests . 4) (counter-pareto-promotions . 5)
    (counter-circuit-breaker-trips . 6) (cross-tenant-or-quarantine-blocks . 7)))

(def %hwcb-still-sink
  (make-still-telemetry-sink
    8 '(hwcb-cut-reqs hwcb-lossless-cuts hwcb-elided-blks hwcb-super32-prefetches
        hwcb-counter-reqs hwcb-counter-promos hwcb-cb-trips hwcb-firewall-blocks)))

(def (%hwcb-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwcb-still-sink slot delta))
  (void))

(def (%hwcb-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwcb-still-sink slot))) s))

(def (reset-http-weave-causal-bitplane-pareto-metrics!) => :void
  (telemetry-sink-reset! %hwcb-still-sink) (void))

(def (http-weave-causal-bitplane-pareto-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwcb-tel-ref (cdr kv)))) +hwcb-tel-slots+))

(def (%hg tbl (k : :string) (default #f)) (if (hash-table? tbl) (hash-ref tbl k default) default))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))
(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%flo v (fb : :flonum)) => :flonum (if (real? v) (exact->inexact v) fb))
(def (%sym v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))

(def (%merge-cids (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc b))
    (cond ((null? xs) acc) ((memv (car xs) acc) (lp (cdr xs) acc)) (else (lp (cdr xs) (cons (car xs) acc))))))

(def (%parse-think-mode raw) => :symbol
  (if (or (equal? raw "exact-lossless") (equal? raw "exact_lossless") (eq? raw 'exact-lossless))
    'exact-lossless
    'certified-shortcircuit))

(def (%select-peer eps (tenant-id : :string) (domain-u64 : :integer) (target-opt #f))
  (let lp ((xs eps) (fallback #f))
    (if (null? xs) fallback
      (let* ((ep (:- (car xs) weave-peer-handoff-endpoint))
             (wn (weave-peer-handoff-endpoint-worker-node ep)))
        (if (and (string=? (weave-worker-node-weave-tenant-id wn) tenant-id)
                 (= (weave-worker-node-weave-domain-u64 wn) domain-u64)
                 (or (not target-opt) (eq? (weave-worker-node-worker-id wn) target-opt)))
          ep
          (lp (cdr xs) (or fallback ep)))))))

(def (weave-causal-bitplane-pareto-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_causal_bitplane_cut"))
     (values 'weave-causal-bitplane-cut (%hg req-obj "weave_causal_bitplane_cut")))
    ((hash-table? (%hg req-obj "weave_counter_pareto_superwave"))
     (values 'weave-counter-pareto-superwave (%hg req-obj "weave_counter_pareto_superwave")))
    (else (weave-bitplane-dma-counter-gossip-payload req-obj))))

(def (weave-causal-bitplane-pareto-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (cond
        ((eq? mode 'weave-causal-bitplane-cut)
         (eq? (%hg pl "premise_refuted") #t))
        ((eq? mode 'weave-counter-pareto-superwave)
         (or (eq? (%hg pl "premise_refuted") #t)
             (let ((act (%str (%hg pl "action") "record_and_evolve")))
               (or (string=? act "record_and_evolve") (string=? act "end_turn")))))
        (else (weave-bitplane-dma-counter-gossip-zero-gpu-ready? mode pl)))
    #t #f))

(def (%ingest-wire-counter-samples! (cwin : router-hardware-counter-window) raw-samples) => :fixnum
  (if (not (list? raw-samples)) 0
    (let lp ((xs raw-samples) (cnt 0))
      (if (null? xs) cnt
        (let ((it (car xs)))
          (cond
            ((hash-table? it)
             (router-record-hardware-counter-sample!
               cwin
               (%fx (%hg it "wait_us") 1000)
               (%fx (%hg it "dram_bytes") 4194304)
               (%fx (%hg it "energy_uj") 18000)
               (%fx (%hg it "risk_mnats") 70)
               parity-ok?: (not (eq? (%hg it "parity_ok" #t) #f))
               nan-inf-count: (%fx (%hg it "nan_inf_count") 0))
             (lp (cdr xs) (fx+ cnt 1)))
            ((and (list? it) (fx>= (length it) 4))
             (router-record-hardware-counter-sample!
               cwin (car it) (cadr it) (caddr it) (cadddr it)
               parity-ok?: (if (fx>= (length it) 5) (and (list-ref it 4) #t) #t)
               nan-inf-count: (if (fx>= (length it) 6) (list-ref it 5) 0))
             (lp (cdr xs) (fx+ cnt 1)))
            (else (lp (cdr xs) cnt))))))))

(def (execute-http-weave-causal-bitplane-or-pareto-ingress!
       (mode : :symbol) pl meta
       session-id:       (sid : :string := "default-cluster")
       session-state:    (cst #f)
       cluster-registry: (reg #f)
       src-arena:        (src-arena #f)
       base-seq:         (base-seq #f)
       peer-endpoints:   (peer-eps : :list := '()))
  (case mode
    ((weave-causal-bitplane-cut)
     (%hwcb-tel! 0 1)
     (cond
       ((eq? (%hg pl "premise_refuted") #t)
        (%put*! meta '(("ingress_mode" . "weave_causal_bitplane_cut")
                       ("admitted" . #f) ("premise_short_circuited" . #t)))
        (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
       ((or (not (emmu-slab-arena? src-arena)) (not (emmu-seq? base-seq)) (null? peer-eps))
        (%put*! meta '(("ingress_mode" . "weave_causal_bitplane_cut") ("admitted" . #f)))
        (values "[]" "causal_bitplane_cut_unmounted" 0 0 0 meta))
       (else
        (let* ((ten    (%str (%hg pl "weave_tenant_id") "tenant-default"))
               (dom    (%int (%hg pl "weave_domain_u64") 1))
               (tmode  (%parse-think-mode (%hg pl "thinking_mode")))
               (_ltel  (when (eq? tmode 'exact-lossless) (%hwcb-tel! 1 1)))
               (topt   (let ((w (%hg pl "target_worker_id"))) (and w (%sym w 'none))))
               (ep     (%select-peer peer-eps ten dom topt))
               (tmb    (and (jepa-cluster-session-registry? reg)
                            (jepa-cluster-tombstone-lookup
                              (jepa-cluster-session-registry-tombstones-box reg) sid)))
               (wcids  (let ((cs (%hg pl "tombstone_retracted_clauses"))) (if (list? cs) cs '())))
               (tcids  (%merge-cids wcids
                                    (if (jepa-cluster-session-tombstone? tmb)
                                      (jepa-cluster-session-tombstone-retracted-clause-ids tmb)
                                      '())))
               (flens  (let ((fl (%hg pl "isolated_fact_block_lens")))
                         (if (and (list? fl) (pair? fl)) fl '(4))))
               (coact  (let ((ce (%hg pl "observed_coactive_experts")))
                         (if (list? ce) ce '())))
               (rc     (router-execute-causal-clause-filtered-cut!
                         (:- src-arena emmu-slab-arena) (:- base-seq emmu-seq)
                         (:- ep weave-peer-handoff-endpoint)
                         weave-tenant-id: ten weave-domain-u64: dom
                         thinking-mode: tmode
                         tokens-per-block: (%fx (%hg pl "tokens_per_block") 4)
                         prompt-tokens: (%fx (%hg pl "prompt_tokens") 4)
                         isolated-fact-block-lens: flens
                         dead-branch-tokens: (%fx (%hg pl "dead_branch_tokens") 4)
                         live-think-tokens: (%fx (%hg pl "live_think_tokens") 8)
                         answer-tokens: (%fx (%hg pl "answer_tokens") 4)
                         min-think-budget: (%fx (%hg pl "min_think_budget") 3)
                         goal-certified-at-step: (%fx (%hg pl "goal_certified_at_step") 4)
                         observed-coactive-experts: coact
                         model-epoch: (%fx (%hg pl "model_epoch") 1)
                         plasticity-epoch: (%fx (%hg pl "plasticity_epoch") 1)
                         query-l2-norm: (%flo (%hg pl "query_l2_norm") 1.0)
                         observed-margin: (%flo (%hg pl "observed_margin") 5.0)
                         require-exact-0ulp?: (eq? (%hg pl "require_exact_0ulp") #t)
                         tombstone-retracted-clauses: tcids))
               (adm?   (router-causal-clause-cut-receipt-admitted? rc))
               (elid   (router-causal-clause-cut-receipt-elided-dead-or-folded-blocks rc))
               (cwb    (router-causal-clause-cut-receipt-clause-filtered-wire-bytes rc))
               (uwb    (router-causal-clause-cut-receipt-unfiltered-progressive-wire-bytes rc))
               (swb    (router-causal-clause-cut-receipt-split-merkle-full-wire-bytes rc))
               (mwb    (router-causal-clause-cut-receipt-monolithic-wire-bytes rc)))
          (when (fx> elid 0) (%hwcb-tel! 2 elid))
          (unless adm? (%hwcb-tel! 7 1))
          ;; Optional inline `(oopp +block-isolated-attention)` Super32 bitplane prefetch on migrated peer
          (let ((s32-pl (%hg pl "super32_prefetch")))
            (when (and adm? (hash-table? s32-pl)
                       (sgpt-page-table? (%hg s32-pl "sgpt_table"))
                       (f32vector? (%hg s32-pl "query_vec"))
                       (list? (%hg s32-pl "page_keys_alist")))
              (%hwcb-tel! 3 1)
              (let ((prc (router-dispatch-oopp-super32-bitplane-prefetch!
                           (%hg s32-pl "sgpt_table")
                           (%hg s32-pl "query_vec")
                           (%hg s32-pl "page_keys_alist")
                           (%flo (%hg s32-pl "tau_fault") 0.5)
                           (%fx (%hg s32-pl "fault_blocks_cap") 3)
                           weave-tenant-id: ten
                           expected-tenant-id: (%str (%hg s32-pl "expected_tenant_id") ten)
                           delayed-needle-page-id: (%fx (%hg s32-pl "delayed_needle_page_id") -1))))
                (%put*! meta
                  `(("super32_admitted" . ,(oopp-attn.super32-bitplane-attention-receipt-admitted? prc))
                    ("super32_zone0_preserved" . ,(oopp-attn.super32-bitplane-attention-receipt-zone0-pinned-preserved? prc))
                    ("super32_delayed_needle_recalled" . ,(oopp-attn.super32-bitplane-attention-receipt-delayed-needle-recalled? prc))
                    ("super32_dred_zombies_blocked" . ,(oopp-attn.super32-bitplane-attention-receipt-dred-zombies-blocked prc))
                    ("super32_lsb_escalated_pages" . ,(oopp-attn.super32-bitplane-attention-receipt-lsb-escalated-pages prc))
                    ("super32_zero_ulp_winner_parity" . ,(oopp-attn.super32-bitplane-attention-receipt-zero-ulp-winner-parity? prc))
                    ("super32_static_4bit_flipped" . ,(oopp-attn.super32-bitplane-attention-receipt-static-4bit-flipped? prc))
                    ("super32_physical_paged_bytes" . ,(oopp-attn.super32-bitplane-attention-receipt-physical-paged-bytes prc))
                    ("super32_dense_16bit_bytes" . ,(oopp-attn.super32-bitplane-attention-receipt-dense-16bit-bytes prc))
                    ("super32_prefetch_shannon_gain" . ,(oopp-attn.super32-bitplane-attention-receipt-prefetch-shannon-gain prc)))))))
          (%put*! meta
            `(("ingress_mode" . "weave_causal_bitplane_cut")
              ("admitted" . ,adm?)
              ("mode" . ,(symbol->string (router-causal-clause-cut-receipt-mode rc)))
              ("target_worker" . ,(symbol->string (router-causal-clause-cut-receipt-target-worker-id rc)))
              ("exact_lossless_preserved" . ,(router-causal-clause-cut-receipt-exact-lossless-preserved? rc))
              ("turn_close_reason" . ,(symbol->string (router-causal-clause-cut-receipt-turn-close-reason rc)))
              ("think_tokens_emitted" . ,(router-causal-clause-cut-receipt-think-tokens-emitted rc))
              ("oopp_fact_waves_planned" . ,(router-causal-clause-cut-receipt-oopp-fact-waves-planned rc))
              ("moe_experts_unloaded" . ,(router-causal-clause-cut-receipt-moe-experts-unloaded rc))
              ("active_zero_bleed" . ,(router-causal-clause-cut-receipt-active-zero-bleed? rc))
              ("audit_view_exact_recall" . ,(router-causal-clause-cut-receipt-audit-view-exact-recall? rc))
              ("turn_next_reprefill_waves" . ,(router-causal-clause-cut-receipt-turn-next-reprefill-waves rc))
              ("elided_dead_or_folded_blocks" . ,elid)
              ("resurrected_dead_clauses" . ,(router-causal-clause-cut-receipt-resurrected-dead-clauses rc))
              ("clause_filtered_wire_bytes" . ,cwb)
              ("unfiltered_progressive_wire_bytes" . ,uwb)
              ("split_merkle_full_wire_bytes" . ,swb)
              ("monolithic_wire_bytes" . ,mwb)
              ("wire_shannon_gain" . ,(router-causal-clause-cut-receipt-wire-shannon-gain rc))))
          (values (if adm? (symbol->string (router-causal-clause-cut-receipt-target-worker-id rc)) "[]")
                  (if adm? "stop" "causal_bitplane_cut_rejected")
                  (router-causal-clause-cut-receipt-think-tokens-emitted rc)
                  cwb (fxmax 0 (fx- mwb cwb)) meta)))))

    ((weave-counter-pareto-superwave)
     (%hwcb-tel! 4 1)
     (let ((act   (%str (%hg pl "action") "record_and_evolve"))
           (coord (%hg pl "coordinator"))
           (cwin  (%hg pl "counter_window")))
       (cond
         ((eq? (%hg pl "premise_refuted") #t)
          (%put*! meta '(("ingress_mode" . "weave_counter_pareto_superwave")
                         ("admitted" . #f) ("premise_short_circuited" . #t)))
          (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
         ((not (router-quiescent-superwave-coordinator? coord))
          (%put*! meta '(("ingress_mode" . "weave_counter_pareto_superwave") ("admitted" . #f)))
          (values "[]" "counter_pareto_unmounted" 0 0 0 meta))
         ((string=? act "begin_turn")
          (let* ((tr (router-begin-vsync-persistent-superwave-turn!
                       coord
                       (%sym (%hg pl "target") 'ascend-910c)
                       (%sym (%hg pl "layer_arch") 'hybrid-gdn-moe)
                       (%sym (%hg pl "quant_dtype") 'q4_0)
                       (%fx (%hg pl "m_eff") 16)
                       (%fx (%hg pl "n_dim") 1024)
                       (%fx (%hg pl "k_dim") 1024)
                       operator-spec: (%hg pl "operator_spec")
                       n-layers: (%fx (%hg pl "n_layers") 16)))
                 (adm? (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? tr))
                 (phys (router-vsync-superwave-turn-receipt-physical-shannon-bytes tr))
                 (logb (router-vsync-superwave-turn-receipt-logical-unfused-bytes tr)))
            (%put*! meta
              `(("ingress_mode" . "weave_counter_pareto_superwave")
                ("action" . "begin_turn")
                ("admitted" . ,adm?)
                ("active_champion_proto" . ,(symbol->string (router-vsync-superwave-turn-receipt-active-champion-proto tr)))
                ("eliminated_launches" . ,(router-vsync-superwave-turn-receipt-eliminated-launches tr))
                ("superwave_cache_generation" . ,(router-vsync-superwave-turn-receipt-superwave-cache-generation tr))))
            (values (symbol->string (router-vsync-superwave-turn-receipt-active-champion-proto tr))
                    "stop" 1 phys (max 0 (- logb phys)) meta)))
         ((string=? act "end_turn")
          (let* ((dres (router-end-quiescent-superwave-turn! coord))
                 (drn? (and (cdr (assq 'quiescent-drained? dres)) #t))
                 (cgen (cdr (assq 'superwave-cache-generation dres))))
            (%put*! meta
              `(("ingress_mode" . "weave_counter_pareto_superwave")
                ("action" . "end_turn")
                ("admitted" . #t)
                ("quiescent_drained" . ,drn?)
                ("superwave_cache_generation" . ,cgen)))
            (values "[]" "quiescent_turn_drained" 0 64 0 meta)))
         (else
          (let* ((win   (if (router-hardware-counter-window? cwin)
                          cwin
                          (create-router-hardware-counter-window)))
                 (ing   (%ingest-wire-counter-samples! win (%hg pl "counter_samples")))
                 (op-nm (%sym (%hg pl "operator_name") 'rmsnorm-swiglu))
                 (bk-nm (%sym (%hg pl "backend") 'ascend-910c))
                 (ev    (router-closed-loop-counter-pareto-step!
                          coord win op-nm bk-nm
                          candidate-spec: (%hg pl "candidate_spec")
                          candidate-artifact: (%hg pl "candidate_artifact")
                          canonical-recipe: (%str (%hg pl "canonical_recipe") "")
                          claimed-digest: (%str (%hg pl "claimed_digest") "")
                          proof-marshaled-bytes: (%fx (%hg pl "proof_marshaled_bytes") 0)))
                 (adm?  (router-counter-pareto-evolution-receipt-admitted? ev))
                 (trip? (router-counter-pareto-evolution-receipt-circuit-breaker-tripped? ev))
                 (quar? (router-counter-pareto-evolution-receipt-quarantined? ev)))
            (when adm? (%hwcb-tel! 5 1))
            (when trip? (%hwcb-tel! 6 1))
            (when (or (not adm?) quar?) (%hwcb-tel! 7 1))
            (%put*! meta
              `(("ingress_mode" . "weave_counter_pareto_superwave")
                ("action" . ,(symbol->string (router-counter-pareto-evolution-receipt-action ev)))
                ("admitted" . ,adm?)
                ("samples_ingested" . ,ing)
                ("staged_zero_tear" . ,(router-counter-pareto-evolution-receipt-staged-zero-tear? ev))
                ("committed_quiescent" . ,(router-counter-pareto-evolution-receipt-committed-quiescent? ev))
                ("circuit_breaker_tripped" . ,trip?)
                ("quarantined" . ,quar?)
                ("active_champion_proto" . ,(symbol->string (router-counter-pareto-evolution-receipt-active-champion-proto ev)))
                ("superwave_cache_generation" . ,(router-counter-pareto-evolution-receipt-superwave-cache-generation ev))
                ("pending_mask" . ,(router-counter-pareto-evolution-receipt-pending-mask ev))
                ("recertified_mask" . ,(router-counter-pareto-evolution-receipt-recertified-mask ev))))
            (values (symbol->string (router-counter-pareto-evolution-receipt-active-champion-proto ev))
                    (cond (trip? "counter_circuit_breaker_quarantined")
                          (adm? "stop")
                          (else "counter_pareto_rejected"))
                    0 64 (if adm? 32768 0) meta))))))
    (else
     (execute-http-weave-bitplane-dma-or-counter-gossip-ingress!
       mode pl meta
       session-id: sid session-state: cst cluster-registry: reg
       src-arena: src-arena base-seq: base-seq peer-endpoints: peer-eps))))
