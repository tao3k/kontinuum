;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-subturn-pareto-forest-ingress
;;; Plane:     Server.HttpPlane (Unidirectional Consumer of `Router.weave-handoff`,
;;;            `Kernel.tile-schedule`, `Server.IdwrMesh`, and `Server.SpeculativePlane`)
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave-subturn-handoff`: Sub-turn `<think>` zero-copy `Split-Merkle` + decoupled
;;;      `SSM` + `SRFI-226` micro-quantum migration (`0-ULP` continuation parity) and
;;;      heterogeneous `E_iso` fail-closed / `E_univ` `0-Wave` Lemma-Cartridge relay;
;;;   2. `weave-pareto-forest`: Zero-trust `(tenant_id, domain_u64)` multi-agent quotient
;;;      speculative forest single-flight coalescing & quiescent 4D Pareto self-tuning;
;;;   3. `weave-five-plane-retract`: Atomic 5-plane `DRed` revocation across `EMUU-KV`,
;;;      `JEPA` landmarks, `SI-Plasticity` calibrator, `Tier-0` `L0` cartridges, and
;;;      `Kernel` persistent-superwave dispatch cache (`< 400 LOC`, zero C/FFI, zero mutexes).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/closed-loop-jepa-tree-serving
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor)
(export
  http-weave-subturn-forest-metrics
  reset-http-weave-subturn-forest-metrics!
  weave-subturn-forest-payload
  weave-subturn-forest-zero-gpu-ready?
  execute-http-five-plane-dred-retract!
  execute-http-weave-subturn-or-forest-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwsf-tel-slots+
  '((subturn-handoff-requests . 0) (subturn-e-iso-zero-copy-migrations . 1)
    (subturn-e-univ-zero-wave-relays . 2) (pareto-forest-batches . 3)
    (pareto-quiescent-self-tunes . 4) (five-plane-dred-retractions . 5)))

(def %hwsf-still-sink
  (make-still-telemetry-sink
    6 '(hwsf-handoff-reqs hwsf-eiso-mig hwsf-euniv-relay hwsf-forest-batches hwsf-self-tunes hwsf-5plane-retract)))

(def (%hwsf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! %hwsf-still-sink slot delta))
  (void))

(def (%hwsf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwsf-still-sink slot))) s))

(def (reset-http-weave-subturn-forest-metrics!) => :void (telemetry-sink-reset! %hwsf-still-sink) (void))
(def (http-weave-subturn-forest-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwsf-tel-ref (cdr kv)))) +hwsf-tel-slots+))

(def (%hg tbl (k : :string) (default #f)) (if (hash-table? tbl) (hash-ref tbl k default) default))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))
(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%sym v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))

(def (%ls->f32 xs (dim : :fixnum := 32))
  (if (and (list? xs) (pair? xs))
    (let* ((n (length xs)) (v (make-f32vector n 0.0)))
      (let lp ((rs xs) (i 0))
        (if (null? rs) v
          (begin
            (f32vector-set! v i (if (real? (car rs)) (exact->inexact (car rs)) 0.0))
            (lp (cdr rs) (fx+ i 1))))))
    (make-f32vector dim 0.25)))

(def (%ls->u64x4 xs (seed : :integer := #x1357)) => :u64vector
  (let ((u (make-u64vector 4 seed)))
    (when (list? xs)
      (let lp ((rs xs) (i 0))
        (when (and (pair? rs) (fx< i 4))
          (let ((v (car rs)))
            (when (and (integer? v) (exact? v) (>= v 0)) (u64vector-set! u i v)))
          (lp (cdr rs) (fx+ i 1)))))
    u))

(def (%toks->str toks)
  (if (null? toks) "[]"
    (let lp ((xs toks) (acc "["))
      (if (null? (cdr xs))
        (string-append acc (number->string (car xs)) "]")
        (lp (cdr xs) (string-append acc (number->string (car xs)) ","))))))

(def (%parse-spec-nodes raw-branches)
  (if (not (list? raw-branches)) '()
    (let lp ((xs raw-branches) (idx 0) (acc '()))
      (if (null? xs) (reverse acc)
        (let ((b (car xs)))
          (if (not (hash-table? b))
            (lp (cdr xs) (fx+ idx 1) acc)
            (lp (cdr xs) (fx+ idx 1)
                (cons (make-speculative-tree-node
                        (%fx (%hg b "node_id") idx) (%fx (%hg b "parent_id") (if (fx= idx 0) -1 0))
                        (%fx (%hg b "draft_token") 1) (%fx (%hg b "action_code") 1)
                        (%fx (%hg b "clause_id") 0) (%fx (%hg b "step_risk_mnats") 8) #f)
                      acc))))))))

(def (weave-subturn-forest-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_subturn_handoff"))    (values 'weave-subturn-handoff (%hg req-obj "weave_subturn_handoff")))
    ((hash-table? (%hg req-obj "weave_pareto_forest"))      (values 'weave-pareto-forest (%hg req-obj "weave_pareto_forest")))
    ((hash-table? (%hg req-obj "weave_five_plane_retract")) (values 'weave-five-plane-retract (%hg req-obj "weave_five_plane_retract")))
    (else (values #f #f))))

(def (weave-subturn-forest-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (cond
        ((eq? mode 'weave-five-plane-retract) #t)
        ((eq? mode 'weave-subturn-handoff)
         (or (eq? (%hg pl "premise_refuted") #t)
             (eq? (%sym (%hg pl "expected_sort") 'e-iso) 'e-univ)))
        ((eq? mode 'weave-pareto-forest)
         (and (hash-table? (%hg pl "quiescent_self_tune"))
              (null? (or (%hg pl "agents") '()))))
        (else #f))
    #t #f))

;; Atomic 5-Plane `DRed` Retraction (`EMUU-KV` + `JEPA` Landmarks + `SI-Plasticity` +
;; `Tier-0` `L0` Cartridges + `Kernel` Persistent-Superwave Dispatch Cache).
(def (execute-http-five-plane-dred-retract!
       pl meta jrt fnc cal-opt
       base-seq:          (base-seq #f)
       landmark-pyramid:  (pyr-opt #f)
       cluster-workers:   (workers : :list := '())
       oestm-runtime:     (oestm-opt #f)
       consumer-manifold: (cmf-opt #f))
  (%hwsf-tel! 5 1)
  (let* ((cid      (%fx (%hg pl "culprit_clause_id") 1))
         (fkey     (%hg pl "ascent_fact_key"))
         (mf       (and (emmu-seq? base-seq) (seq-edvm-manifold base-seq)))
         (ws       (map weave-jepa-epistemic-worker-epistemic-state workers))
         (gen-pre  (superwave-dispatch-cache-generation))
         (rrc      (spec-plane-retract-session-causal-epoch!
                     cid jrt fnc cal-opt
                     landmark-pyramid: pyr-opt
                     ascent-fact-key: fkey
                     seq-manifold: mf
                     worker-states: ws))
         (_l0-rev  (begin
                     (when (and (oestm-bank? oestm-opt) (edvm-seq-manifold? cmf-opt))
                       (edvm-manifold-sync-oestm-dred! cmf-opt oestm-opt (list cid) cid))
                     (when (and (not (oestm-bank? oestm-opt)) (edvm-seq-manifold? cmf-opt))
                       (edvm-manifold-dred-retract-clause! cmf-opt cid))))
         (gen-post (flush-superwave-dispatch-cache!))
         (zombies  (atomic-dred-revocation-receipt-remaining-zombies rrc)))
    (%put*! meta
      (list (cons "ingress_mode" "weave_five_plane_retract")
            (cons "culprit_clause_id" cid)
            (cons "new_dred_epoch" (atomic-dred-revocation-receipt-new-dred-epoch rrc))
            (cons "calibrator_entries_excised" (atomic-dred-revocation-receipt-calibrator-excised-obs rrc))
            (cons "stale_workers_invalidated" (atomic-dred-revocation-receipt-stale-workers-flagged rrc))
            (cons "superwave_cache_gen_before" gen-pre)
            (cons "superwave_cache_gen_after" gen-post)
            (cons "five_plane_fenced" (and (fx= zombies 0) (fx> gen-post gen-pre)))
            (cons "zombie_entries_remaining" zombies)
            (cons "updated_pyramid" (atomic-dred-revocation-receipt-updated-pyramid rrc))))
    (values "five_plane_epoch_retracted" "retracted" 0 0 65536 meta)))

(def (%run-continuation-steps! dst-model (dseq : emmu-seq) (pos0 : :fixnum) (toks : :list))
  (let lp ((xs toks) (p pos0) (winners '()) (fnvs '()))
    (if (null? xs)
      (values (reverse winners) (reverse fnvs))
      (let-values (((w _logits fnv)
                    (forward-row-step! dst-model dseq p (car xs) #f #t 0 (model-n-layers dst-model) #f)))
        (lp (cdr xs) (fx+ p 1) (cons w winners) (cons fnv fnvs))))))

(def (%find-peer-model (eps : :list) (wid : :symbol) fallback-model)
  (let lp ((xs eps))
    (cond
      ((null? xs) fallback-model)
      ((eq? (weave-worker-node-worker-id
              (weave-peer-handoff-endpoint-worker-node (car xs)))
            wid)
       (or (weave-peer-handoff-endpoint-consumer-model (car xs)) fallback-model))
      (else (lp (cdr xs))))))

(def (%parse-forest-requests raw-agents base-seq (base-pos : :fixnum) (dim : :fixnum))
  (if (not (list? raw-agents)) '()
    (let lp ((xs raw-agents) (idx 0) (acc '()))
      (if (null? xs) (reverse acc)
        (let ((a (car xs)))
          (cond
            ((weave-forest-agent-request? a)
             (lp (cdr xs) (fx+ idx 1) (cons a acc)))
            ((hash-table? a)
             (let* ((aid  (%sym (%hg a "agent_id")
                                (string->symbol (string-append "http-ag-" (number->string idx)))))
                    (tid  (%str (%hg a "tenant_id") "tenant-default"))
                    (dom  (%int (%hg a "domain_u64") 1))
                    (spn  (%fx  (%hg a "spine_digest") 901))
                    (pep  (%fx  (%hg a "plasticity_epoch") 1))
                    (dep  (%fx  (%hg a "dred_epoch") 1))
                    (sgk  (%sym (%hg a "subgoal_key") 'http-shared-subgoal))
                    (cid  (%fx  (%hg a "clause_id") 1))
                    (sq   (or (and (emmu-seq? (%hg a "seq")) (%hg a "seq")) base-seq))
                    (pos  (%fx  (%hg a "base_pos") base-pos))
                    (blks (let ((b (%hg a "split_merkle_blks"))) (if (list? b) b '(1 2 3))))
                    (utks (let ((u (%hg a "utterance_tokens"))) (if (list? u) u '(2 4))))
                    (utxt (%str (%hg a "utterance_text") "multi-agent speculative forest"))
                    (tree (%parse-spec-nodes (%hg a "branches")))
                    (zin  (let ((v (%hg a "initial_latent"))) (and (list? v) (%ls->f32 v dim))))
                    (zgl  (let ((v (%hg a "goal_latent"))) (and (list? v) (%ls->f32 v dim))))
                    (zdp  (let ((v (%hg a "verified_deep_latent"))) (and (list? v) (%ls->f32 v dim))))
                    (fact (%fx  (%hg a "feedback_action_code") 1)))
               (lp (cdr xs) (fx+ idx 1)
                   (cons (make-weave-forest-agent-request
                           aid tid dom spn pep dep sgk cid sq pos blks
                           utks utxt tree zin zgl zdp fact)
                         acc))))
            (else (lp (cdr xs) (fx+ idx 1) acc))))))))

(def (execute-http-weave-subturn-or-forest-ingress!
       (mode : :symbol) pl meta
       model: (model #f) src-arena: (src-arena #f) base-seq: (base-seq #f) base-pos: (base-pos : :fixnum := 0)
       endogenous-router: (rtr-opt #f) peer-endpoints: (peer-eps : :list := '()) tx-federation-rt: (tx-fed #f)
       forest-governor: (fg-opt #f) jepa-runtime: (jrt #f) fence: (fnc #f) calibrator: (cal-opt #f)
       landmark-pyramid: (pyr-opt #f) cluster-workers: (workers : :list := '())
       oestm-runtime: (oestm-opt #f) consumer-manifold: (cmf-opt #f))
  (case mode
    ((weave-five-plane-retract)
     (execute-http-five-plane-dred-retract!
       pl meta jrt fnc cal-opt
       base-seq: base-seq landmark-pyramid: pyr-opt cluster-workers: workers
       oestm-runtime: oestm-opt consumer-manifold: cmf-opt))

    ((weave-subturn-handoff)
     (%hwsf-tel! 0 1)
     (cond
       ((eq? (%hg pl "premise_refuted") #t)
        (hash-put! meta "ingress_mode" "weave_subturn_handoff")
        (hash-put! meta "admitted" #f)
        (hash-put! meta "premise_short_circuited" #t)
        (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
       ((not (and (endogenous-substrate-router? rtr-opt)
                  model
                  (emmu-slab-arena? src-arena)
                  (emmu-seq? base-seq)))
        (hash-put! meta "ingress_mode" "weave_subturn_handoff")
        (hash-put! meta "admitted" #f)
        (values "[]" "subturn_handoff_unmounted" 0 0 0 meta))
       (else
        (let* ((hdim   (fxmax 8 (model-hidden-dim model)))
               (hcur   (%ls->f32 (%hg pl "current_hidden") hdim))
               (asig   (let ((s (%hg pl "anchor_sig256")))
                         (if (u64vector? s) s (%ls->u64x4 s #x2468))))
               (stoks  (%fx  (%hg pl "subturn_tokens") 6))
               (ptxt   (%str (%hg pl "piece_text") "。"))
               (ebnd?  (not (eq? (%hg pl "explicit_boundary" #t) #f)))
               (cid    (%fx  (%hg pl "clause_id") 1))
               (cwid   (%sym (%hg pl "current_worker_id") 'worker-local))
               (tid    (%str (%hg pl "tenant_id") "tenant-default"))
               (dom    (%int (%hg pl "domain_u64") 1))
               (asort  (%sym (%hg pl "source_arch_sort") 'hybrid-ssm-moe))
               (mep    (%fx  (%hg pl "model_epoch") 1))
               (pep    (%fx  (%hg pl "plasticity_epoch") 1))
               (blks   (let ((b (%hg pl "split_merkle_blks"))) (if (list? b) b '())))
               (euniv? (not (eq? (%hg pl "allow_e_univ_fallback" #t) #f)))
               (dthr   (let ((t (%hg pl "drift_threshold_pct"))) (and (fixnum? t) t)))
               (ckey   (%sym (%hg pl "cartridge_route_key") 'http-subturn-e-univ-lemma))
               (cpos   (%fx  (%hg pl "cartridge_query_pos") base-pos))
               (ctok   (%fx  (%hg pl "cartridge_query_tok") 11))
               (cont   (let ((c (%hg pl "continuation_tokens"))) (if (list? c) c '())))
               (rcpt   (router-execute-subturn-weave-physical-handoff!
                         rtr-opt model src-arena base-seq hcur asig stoks peer-eps
                         piece-text: ptxt explicit-boundary?: ebnd? clause-id: cid
                         current-worker-id: cwid weave-tenant-id: tid weave-domain-u64: dom
                         source-arch-sort: asort model-epoch: mep plasticity-epoch: pep
                         split-merkle-blks: blks allow-e-univ-fallback?: euniv?
                         drift-threshold-pct: dthr tx-federation-rt: tx-fed
                         cartridge-route-key: ckey cartridge-query-pos: cpos
                         cartridge-query-tok: ctok))
               (adm?   (router-weave-subturn-handoff-receipt-admitted? rcpt))
               (hmode  (router-weave-subturn-handoff-receipt-handoff-mode rcpt))
               (sel-id (router-weave-subturn-handoff-receipt-selected-worker-id rcpt))
               (dseq   (router-weave-subturn-handoff-receipt-hydrated-seq rcpt))
               (phys   (router-weave-subturn-handoff-receipt-physical-wire-bytes rcpt))
               (mono   (router-weave-subturn-handoff-receipt-monolithic-prefix-bytes rcpt)))
          (when (eq? hmode 'isomorphic-split-merkle-zero-copy) (%hwsf-tel! 1 1))
          (when (eq? hmode 'heterogeneous-e-univ-cartridge-zero-wave) (%hwsf-tel! 2 1))
          (let-values (((wtoks wfnvs)
                        (if (and adm? (emmu-seq? dseq) (pair? cont))
                          (%run-continuation-steps!
                            (%find-peer-model peer-eps sel-id model) dseq base-pos cont)
                          (values '() '()))))
            (%put*! meta
              (list (cons "ingress_mode" "weave_subturn_handoff")
                    (cons "admitted" adm?)
                    (cons "handoff_mode" (symbol->string hmode))
                    (cons "selected_worker" (symbol->string sel-id))
                    (cons "transport_sort" (symbol->string (router-weave-subturn-handoff-receipt-transport-sort rcpt)))
                    (cons "cross_arch_iso_blocked" (router-weave-subturn-handoff-receipt-cross-arch-iso-blocked? rcpt))
                    (cons "reused_merkle_slabs" (router-weave-subturn-handoff-receipt-reused-merkle-slabs rcpt))
                    (cons "delta_shipped_slabs" (router-weave-subturn-handoff-receipt-delta-shipped-slabs rcpt))
                    (cons "preempt_copied_bytes" (router-weave-subturn-handoff-receipt-preempt-copied-bytes rcpt))
                    (cons "interactive_wait_us" (router-weave-subturn-handoff-receipt-interactive-wait-us rcpt))
                    (cons "hydrated_bit_identical" (router-weave-subturn-handoff-receipt-hydrated-bit-identical? rcpt))
                    (cons "shannon_handoff_gain" (router-weave-subturn-handoff-receipt-shannon-handoff-gain rcpt))
                    (cons "continuation_tokens" wtoks)
                    (cons "continuation_fnv64" wfnvs)
                    (cons "hydrated_seq" dseq)
                    (cons "emitted_cartridge" (router-weave-subturn-handoff-receipt-emitted-cartridge rcpt))))
            (let ((wakes (if (eq? hmode 'heterogeneous-e-univ-cartridge-zero-wave)
                           0
                           (length wtoks))))
              (values (if (pair? wtoks) (%toks->str wtoks) (symbol->string sel-id))
                      (cond
                        ((not adm?) "subturn_handoff_rejected")
                        ((eq? hmode 'heterogeneous-e-univ-cartridge-zero-wave)
                         "zero_wave_e_univ_cartridge")
                        (else "stop"))
                      wakes phys (max 0 (- mono phys)) meta)))))))

    ((weave-pareto-forest)
     (if (not (weave-pareto-forest-governor? fg-opt))
       (begin
         (hash-put! meta "ingress_mode" "weave_pareto_forest")
         (hash-put! meta "admitted" #f)
         (values "[]" "forest_governor_unmounted" 0 0 0 meta))
       (let* ((raw-ags (%hg pl "agents"))
              (f-reqs  (%parse-forest-requests raw-ags base-seq base-pos 16))
              (st-pl   (%hg pl "quiescent_self_tune"))
              (brcpt   (and (pair? f-reqs) (begin (%hwsf-tel! 3 1) (weave-forest-serve-multi-agent-batch! fg-opt model f-reqs))))
              (sverd   (and (hash-table? st-pl)
                            (let ((cvec (make-evolution-cost-vector
                                          (not (eq? (%hg st-pl "ordered_spine_0ulp" #t) #f))
                                          (%fx (%hg st-pl "tail_wait_us") 950) (%fx (%hg st-pl "dram_bytes") 393216)
                                          (%fx (%hg st-pl "energy_uj") 14500) (%fx (%hg st-pl "risk_mnats") 68))))
                              (%hwsf-tel! 4 1)
                              (weave-pareto-propose-quiescent-self-tune!
                                fg-opt (%sym (%hg st-pl "candidate_tag") 'http-pareto-policy) cvec
                                new-calibrated-fe-cap: (let ((v (%hg st-pl "new_calibrated_fe_cap"))) (and (fixnum? v) v))
                                new-confirm-turns:     (let ((v (%hg st-pl "new_confirm_turns"))) (and (fixnum? v) v))
                                canonical-recipe:      (let ((v (%hg st-pl "canonical_recipe"))) (and (string? v) v))
                                claimed-digest:        (let ((v (%hg st-pl "claimed_digest"))) (and (string? v) v))
                                proof-marshaled-bytes: (%fx (%hg st-pl "proof_marshaled_bytes") 0))))))
         (hash-put! meta "ingress_mode" "weave_pareto_forest")
         (when brcpt
           (%put*! meta
             (list (cons "admitted_agents" (weave-forest-batch-receipt-admitted-agents brcpt))
                   (cons "tenant_partitions" (weave-forest-batch-receipt-tenant-partitions brcpt))
                   (cons "leader_superwaves" (weave-forest-batch-receipt-leader-superwaves brcpt))
                   (cons "coalesced_followers" (weave-forest-batch-receipt-coalesced-follower-agents brcpt))
                   (cons "cross_tenant_leaks" (weave-forest-batch-receipt-cross-tenant-leaks brcpt))
                   (cons "cross_epoch_alias_faults" (weave-forest-batch-receipt-cross-epoch-alias-faults brcpt))
                   (cons "linear_dma_double_frees" (weave-forest-batch-receipt-linear-dma-double-frees brcpt))
                   (cons "forest_shannon_gain" (weave-forest-batch-receipt-forest-shannon-gain brcpt))
                   (cons "agent_turn_receipts" (weave-forest-batch-receipt-agent-turn-receipts brcpt)))))
         (when sverd
           (%put*! meta
             (list (cons "self_tune_admitted" (pareto-evolution-verdict-admitted? sverd))
                   (cons "self_tune_reason" (symbol->string (pareto-evolution-verdict-reason sverd)))
                   (cons "self_tune_pending_mask" (pareto-evolution-verdict-pending-mask sverd))
                   (cons "self_tune_cert_mask" (pareto-evolution-verdict-cert-mask sverd)))))
         (let* ((wakes (if brcpt (weave-forest-batch-receipt-leader-superwaves brcpt) 0))
                (phys  (if brcpt (weave-forest-batch-receipt-physical-shannon-bytes brcpt) 0))
                (herd  (if brcpt (weave-forest-batch-receipt-uncoalesced-herd-bytes brcpt) 0))
                (first-toks
                  (if (and brcpt (pair? (weave-forest-batch-receipt-agent-turn-receipts brcpt)))
                    (weave-closed-loop-turn-receipt-accepted-tokens
                      (cdar (weave-forest-batch-receipt-agent-turn-receipts brcpt)))
                    '()))
                (adm?  (or (and brcpt (fx> (weave-forest-batch-receipt-admitted-agents brcpt) 0))
                           (and sverd (pareto-evolution-verdict-admitted? sverd)))))
           (hash-put! meta "admitted" adm?)
           (values (%toks->str first-toks)
                   (if adm? "stop" "pareto_forest_rejected")
                   wakes phys (max 0 (- herd phys)) meta)))))

    (else
     (hash-put! meta "ingress_mode" "unsupported")
     (values "" "unsupported_jepa_cluster_mode" 0 0 0 meta))))
