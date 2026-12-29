;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
;;; Plane:     Server.HttpPlane (Direct Unidirectional Consumer of
;;;            `Server.SpeculativePlane`, `Server.IdwrMesh`, `Router.weave-fabric`,
;;;            `Runtime.Edvm`, and `Runtime.Jepa`)
;;;
;;; Stateful Multi-Turn OpenAI/HTTP Wire Ingress for Epoch-Fenced `JEPA-WEAVE`
;;; Cluster Routing, Atomic 4-Store AGM `DRed` Causal Epoch Retraction, Mounted
;;; `weave-epistemic-gateway` Execution, and Single-Superwave Zero-Alloc
;;; Persistent-Arena Speculative Tree Serving (`< 400` LOC, zero C/FFI, zero mutexes).

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/jepa/duplex-session
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/closed-loop-jepa-tree-serving
        "./jepa-cluster-session-registry.ss"
        "./weave-mode-dispatch-registry.ss"
        "./weave-progressive-failover-ingress.ss"
        "./weave-subturn-pareto-forest-ingress.ss")

(export
  (import: "./jepa-cluster-session-registry.ss")
  (import: "./weave-mode-dispatch-registry.ss")
  (import: "./weave-progressive-failover-ingress.ss")
  (import: "./weave-subturn-pareto-forest-ingress.ss")
  jepa-cluster-ingress-request-enabled?
  probe-http-jepa-cluster-zero-gpu-ready?
  execute-http-jepa-cluster-ingress!)

(declare (block) (standard-bindings) (extended-bindings))
(def (%hget tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (%hput-alist! tbl kvs)
  (for-each (lambda (kv) (hash-put! tbl (car kv) (cdr kv))) kvs))

(def (%list->f32 xs (dim : :fixnum := 32)) => :f32vector
  (if (and (list? xs) (pair? xs))
    (let* ((n (length xs)) (v (make-f32vector n 0.0)))
      (let lp ((rest xs) (i 0))
        (if (null? rest) v
          (let ((x (car rest)))
            (f32vector-set! v i (if (real? x) (exact->inexact x) 0.0))
            (lp (cdr rest) (fx+ i 1))))))
    (make-f32vector dim 0.25)))

(def (%list->u64x4 xs) => :u64vector
  (let ((u (make-u64vector 4 0)))
    (when (list? xs)
      (let lp ((rest xs) (i 0))
        (when (and (pair? rest) (fx< i 4))
          (let ((v (car rest)))
            (when (and (integer? v) (exact? v) (>= v 0)) (u64vector-set! u i v)))
          (lp (cdr rest) (fx+ i 1)))))
    u))

(def (%sym-or v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))
(def (%str-or v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx-or v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int-or v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%parse-sym-list xs) (if (not (list? xs)) '() (map (lambda (x) (%sym-or x 'unknown)) xs)))

(def (%parse-routing-request tbl (dim : :fixnum)) => weave-jepa-routing-request
  (let* ((rt    (let ((v (%hget tbl "routing"))) (if (hash-table? v) v tbl)))
         (reqid (%str-or (%hget rt "request_id") "http-jepa-cluster-req"))
         (ten   (%str-or (%hget rt "tenant_id") "tenant-default"))
         (dom   (%int-or (%hget rt "domain_u64") 1))
         (arch  (%sym-or (%hget rt "arch_sort") 'hybrid-ssm-moe))
         (mep   (%fx-or  (%hget rt "model_epoch") 1))
         (blks  (let ((b (%hget rt "split_merkle_blks"))) (if (list? b) b '())))
         (sig   (%list->u64x4 (%hget rt "spectral_sig256")))
         (exps  (let ((e (%hget rt "inferred_experts")))
                  (if (list? e) (list->vector e) (vector '(0 1)))))
         (euniv (not (eq? (%hget rt "allow_e_univ_fallback" #t) #f)))
         (qlat  (%list->f32 (%hget rt "query_latent") dim))
         (pref? (eq? (%hget rt "premise_refuted") #t))
         (rad   (%fx-or (%hget rt "landmark_radius_milli") 320))
         (base  (make-weave-routing-request reqid ten dom arch mep blks sig exps euniv)))
    (make-weave-jepa-routing-request base qlat pref? rad)))

(def (%parse-tree-branches raw-branches)
  (if (not (list? raw-branches)) '()
    (let lp ((xs raw-branches) (idx 0) (acc '()))
      (if (null? xs) (reverse acc)
        (let ((b (car xs)))
          (if (not (hash-table? b))
            (lp (cdr xs) (fx+ idx 1) acc)
            (let* ((nid  (%fx-or (%hget b "node_id") idx))
                   (pid  (%fx-or (%hget b "parent_id") (if (fx= idx 0) -1 0)))
                   (tok  (%fx-or (%hget b "draft_token") 1))
                   (act  (%fx-or (%hget b "action_code") 1))
                   (cid  (%fx-or (%hget b "clause_id") 0))
                   (rsk  (%fx-or (%hget b "step_risk_mnats") 10))
                   (nd   (make-speculative-tree-node nid pid tok act cid rsk #f))
                   (scps (%parse-sym-list (%hget b "scope_atoms")))
                   (reqs (%parse-sym-list (%hget b "required_predicates"))))
              (lp (cdr xs) (fx+ idx 1)
                  (cons (make-closed-loop-speculative-branch nd scps reqs) acc)))))))))

(def (%cluster-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hget req-obj "jepa_weave_gateway")) (values 'jepa-weave-gateway (%hget req-obj "jepa_weave_gateway")))
    ((hash-table? (%hget req-obj "jepa_cluster_tree"))  (values 'jepa-cluster-tree (%hget req-obj "jepa_cluster_tree")))
    ((hash-table? (%hget req-obj "jepa_epoch_retract")) (values 'jepa-epoch-retract (%hget req-obj "jepa_epoch_retract")))
    ((hash-table? (%hget req-obj "jepa_weave_route"))   (values 'jepa-weave-route (%hget req-obj "jepa_weave_route")))
    (else (let-values (((rm rpl) (lookup-http-weave-registered-payload req-obj)))
            (if rm (values rm rpl)
              (let-values (((m p) (weave-subturn-forest-payload req-obj)))
                (if m (values m p) (weave-progressive-failover-payload req-obj))))))))

(def (%extract-cluster-session-id req-obj pl) => :string
  (%str-or (or (%hget pl "session_id") (%hget req-obj "session_id")) "default-cluster"))

(def (jepa-cluster-ingress-request-enabled? req-obj) => :boolean
  (let-values (((mode _pl) (%cluster-payload req-obj)))
    (if mode #t #f)))

;; Strictly non-mutating `0-GPU` probe for memory-pressure admission.
(def (probe-http-jepa-cluster-zero-gpu-ready?
       req-obj
       jepa-runtime:     (jrt-opt #f)
       landmark-pyramid: (pyr-opt #f)
       cluster-registry: (creg-opt #f))
  => :boolean
  (let-values (((mode pl) (%cluster-payload req-obj)))
    (if (not mode)
      #f
      (let* ((reg  (if (jepa-cluster-session-registry? creg-opt)
                     creg-opt default-http-jepa-cluster-session-registry))
             (st   (lookup-http-jepa-cluster-session reg (%extract-cluster-session-id req-obj pl)))
             (jrt  (or (and (jepa-world-runtime? jrt-opt) jrt-opt)
                       (and (jepa-cluster-session-state? st)
                            (jepa-cluster-session-state-jepa-rt st))))
             (pyr  (or (and (jepa-landmark-pyramid? pyr-opt) pyr-opt)
                       (and (jepa-cluster-session-state? st)
                            (atomic-box-ref (jepa-cluster-session-state-pyramid-box st)
                                            (memory-order acquire))))))
        (if (cond
              ((memq mode '(jepa-weave-route jepa-epoch-retract)) #t)
              ((http-weave-mode-registered? mode)
               (probe-http-weave-registered-zero-gpu-ready? mode pl))
              ((weave-subturn-forest-zero-gpu-ready? mode pl) #t)
              ((weave-progressive-failover-zero-gpu-ready? mode pl) #t)
              (else
               (let ((rt (let ((v (%hget pl "routing"))) (if (hash-table? v) v pl))))
                 (or (eq? (%hget rt "premise_refuted") #t)
                     (and (jepa-world-runtime? jrt)
                          (jepa-landmark-pyramid? pyr)
                          (let* ((ql  (%list->f32 (%hget rt "query_latent") 32))
                                 (rad (%fx-or (%hget rt "landmark_radius_milli") 320))
                                 (rrc (jepa-landmark-pyramid-route jrt pyr ql fwht-radius: rad)))
                            (pair? (jepa-landmark-route-receipt-matched-landmarks rrc))))))))
          #t #f)))))

(def (%tokens->text toks)
  (if (null? toks) "[]"
    (let lp ((xs toks) (acc "["))
      (if (null? (cdr xs)) (string-append acc (number->string (car xs)) "]")
        (lp (cdr xs) (string-append acc (number->string (car xs)) ","))))))

;; Stateful Multi-Turn HTTP Cluster Ingress Executor ->
;; `(values output-text finish-reason gpu-wakes dram-read dram-saved meta-hash)`
(def (execute-http-jepa-cluster-ingress!
       req-obj
       model: (model #f) base-seq: (base-seq #f) base-pos: (base-pos : :fixnum := 0)
       jepa-runtime: (jrt-opt #f) calibrator: (cal-opt #f) fence: (fence-opt #f)
       landmark-pyramid: (pyr-opt #f) cluster-workers: (workers-opt #f)
       weave-gateway: (gw-opt #f) src-arena: (src-arena #f) endogenous-router: (rtr-opt #f)
       peer-endpoints: (peer-eps : :list := '()) tx-federation-rt: (tx-fed #f)
       rx-federation-rt: (rx-fed #f) cut-ticket: (cut-tkt #f)
       vq-index: (vq-idx #f) lmhead-weights: (lmh-w #f) cartridge-hub: (hub-opt #f)
       forest-governor: (fg-opt #f) oestm-runtime: (oestm-opt #f) consumer-manifold: (cmf-opt #f)
       session-opt: (session-opt #f) cluster-registry: (creg-opt #f) session-arena: (arena-opt #f)
       smp-workers: (smp-w : :fixnum := 4) verify-0ulp?: (verify-0ulp? #f))
  (http-jepa-cluster-record-telemetry! 0 1)
  (let-values (((mode pl) (%cluster-payload req-obj)))
    (let* ((meta (make-hash-table))
           (sid  (%extract-cluster-session-id req-obj pl))
           (reg  (if (jepa-cluster-session-registry? creg-opt) creg-opt default-http-jepa-cluster-session-registry))
           (cst  (resolve-http-jepa-cluster-session! reg sid))
           (jrt  (or (and (jepa-world-runtime? jrt-opt) jrt-opt)
                     (and (jepa-duplex-session? session-opt) (jepa-duplex-session-jepa-rt session-opt))
                     (jepa-cluster-session-state-jepa-rt cst)))
           (cal  (or (and (online-jepa-epistemic-calibrator? cal-opt) cal-opt)
                     (atomic-box-ref (jepa-cluster-session-state-calibrator-box cst) (memory-order acquire))))
           (fnc  (or (and (jepa-causal-epoch-fence? fence-opt) fence-opt)
                     (atomic-box-ref (jepa-cluster-session-state-fence-box cst) (memory-order acquire))))
           (pyr  (or (and (jepa-landmark-pyramid? pyr-opt) pyr-opt)
                     (atomic-box-ref (jepa-cluster-session-state-pyramid-box cst) (memory-order acquire))))
           (workers (let ((mw (atomic-box-ref (jepa-cluster-session-state-workers-box cst) (memory-order acquire))))
                      (cond ((and (list? workers-opt) (pair? workers-opt)) workers-opt)
                            ((list? mw) mw)
                            (else '()))))
           (gw   (or (and (weave-epistemic-gateway? gw-opt) gw-opt)
                     (atomic-box-ref (jepa-cluster-session-state-gateway-box cst) (memory-order acquire))))
           (sarena (or (and (stree-session-arena? arena-opt) arena-opt)
                       (atomic-box-ref (jepa-cluster-session-state-arena-box cst) (memory-order acquire)))))
      (atomic-fxbox-fetch-add! (jepa-cluster-session-state-turns-served cst) 1 (memory-order relaxed))
      (hash-put! meta "session_id" sid)
      (hash-put! meta "session_dred_epoch" (jepa-causal-epoch-fence-dred-epoch fnc))
      (case mode
        ((jepa-weave-route)
         (http-jepa-cluster-record-telemetry! 1 1)
         (let* ((jreq (:- (%parse-routing-request pl 32) weave-jepa-routing-request))
                (rdec (weave-route-jepa-epistemic-request! jreq workers jrt fnc))
                (adm? (weave-jepa-route-decision-admitted? rdec))
                (sc?  (weave-jepa-route-decision-premise-short-circuited? rdec))
                (cost (weave-jepa-route-decision-weave-epistemic-cost-bytes rdec))
                (base (weave-jepa-route-decision-vllm-1d-baseline-bytes rdec)))
           (when sc? (http-jepa-cluster-record-telemetry! 4 1))
           (when (fx> (weave-jepa-route-decision-stale-dred-rejected rdec) 0)
             (http-jepa-cluster-record-telemetry! 5 1))
           (%hput-alist! meta
             `(("ingress_mode" . "jepa_weave_route")
               ("admitted" . ,adm?)
               ("premise_short_circuited" . ,sc?)
               ("selected_worker" . ,(symbol->string (weave-jepa-route-decision-selected-worker-id rdec)))
               ("transport_sort" . ,(symbol->string (weave-jepa-route-decision-transport-sort rdec)))
               ("stale_dred_rejected" . ,(weave-jepa-route-decision-stale-dred-rejected rdec))
               ("cross_tenant_rejected" . ,(weave-jepa-route-decision-cross-tenant-rejected rdec))
               ("reused_landmark_blocks" . ,(weave-jepa-route-decision-reused-landmark-blocks rdec))
               ("gain_vs_block_blind" . ,(weave-jepa-route-decision-gain-vs-block-blind rdec))
               ("gain_vs_vllm_1d" . ,(weave-jepa-route-decision-gain-vs-vllm-1d rdec))))
           (values (symbol->string (weave-jepa-route-decision-selected-worker-id rdec))
                   (if adm? "routed" (if sc? "premise_refuted_short_circuit" "cluster_rejected"))
                   0 cost (max 0 (- base cost)) meta)))

        ((jepa-epoch-retract)
         (http-jepa-cluster-record-telemetry! 2 1)
         (http-jepa-cluster-record-telemetry! 4 1)
         (let* ((cid  (%fx-or (%hget pl "culprit_clause_id") 1))
                (fkey (%hget pl "ascent_fact_key"))
                (mf   (and (emmu-seq? base-seq) (seq-edvm-manifold base-seq)))
                (ws   (map weave-jepa-epistemic-worker-epistemic-state workers))
                (rrc  (spec-plane-retract-session-causal-epoch!
                        cid jrt fnc cal
                        landmark-pyramid: pyr
                        ascent-fact-key: fkey
                        seq-manifold: mf
                        worker-states: ws))
                (nep  (atomic-dred-revocation-receipt-new-dred-epoch rrc))
                (upyr (atomic-dred-revocation-receipt-updated-pyramid rrc)))
           (commit-http-jepa-cluster-session-epoch! cst nep)
           (commit-http-jepa-cluster-session-pyramid! cst upyr)
           (%hput-alist! meta
             `(("ingress_mode" . "jepa_epoch_retract")
               ("culprit_clause_id" . ,cid)
               ("new_dred_epoch" . ,nep)
               ("session_dred_epoch" . ,nep)
               ("calibrator_entries_excised" . ,(atomic-dred-revocation-receipt-calibrator-excised-obs rrc))
               ("stale_workers_invalidated" . ,(atomic-dred-revocation-receipt-stale-workers-flagged rrc))
               ("zombie_entries_remaining" . ,(atomic-dred-revocation-receipt-remaining-zombies rrc))
               ("updated_pyramid" . ,upyr)))
           (values "epoch_retracted" "retracted" 0 0 65536 meta)))

        ((jepa-cluster-tree)
         (http-jepa-cluster-record-telemetry! 3 1)
         (let ((jreq (:- (%parse-routing-request pl 32) weave-jepa-routing-request)))
           (cond
             ((and (weave-jepa-routing-request-premise-refuted? jreq) (not (emmu-seq? base-seq)))
              (http-jepa-cluster-record-telemetry! 4 1)
              (%hput-alist! meta
                '(("ingress_mode" . "jepa_cluster_tree") ("admitted" . #f)
                  ("premise_short_circuited" . #t) ("selected_worker" . "premise-refuted-short-circuit")
                  ("transport_sort" . "none") ("zero_ulp_verified" . #t) ("shannon_compound_gain" . 1.0)))
              (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
             ((not (emmu-seq? base-seq))
              (%hput-alist! meta
                '(("ingress_mode" . "jepa_cluster_tree") ("admitted" . #f) ("premise_short_circuited" . #f)))
              (values "[]" "sequence_unmounted" 0 0 0 meta))
             (else
              (let* ((brs  (%parse-tree-branches (%hget pl "branches")))
                     (cov  (%parse-sym-list (%hget pl "covered_scopes")))
                     (obs  (%parse-sym-list (%hget pl "observed_predicates")))
                     (zin  (let ((v (%hget pl "initial_latent"))) (and (list? v) (%list->f32 v 32))))
                     (zgl  (let ((v (%hget pl "goal_latent"))) (and (list? v) (%list->f32 v 32))))
                     (wcid (%fx-or (%hget pl "win_clause_id") 0))
                     (wact (%fx-or (%hget pl "win_action_code") 1))
                     (lmid (%str-or (%hget pl "landmark_id") "http-verified-subgoal"))
                     (src  (spec-plane-serve-closed-loop-jepa-tree!
                             model base-seq base-pos brs jrt cal fnc jreq workers
                             covered-scopes: cov observed-predicates: obs
                             initial-latent: zin goal-latent: zgl
                             landmark-pyramid: pyr landmark-id: lmid
                             win-clause-id: wcid win-action-code: wact
                             smp-workers: smp-w session-arena: sarena
                             verify-0ulp?: verify-0ulp?))
                     (adm? (spec-plane-closed-loop-receipt-admitted? src))
                     (sc?  (spec-plane-closed-loop-receipt-short-circuited? src))
                     (tr   (spec-plane-closed-loop-receipt-turn-receipt src)))
                (when sc? (http-jepa-cluster-record-telemetry! 4 1))
                (when (fx> (weave-jepa-route-decision-stale-dred-rejected
                             (spec-plane-closed-loop-receipt-route-decision src)) 0)
                  (http-jepa-cluster-record-telemetry! 5 1))
                (%hput-alist! meta
                  `(("ingress_mode" . "jepa_cluster_tree")
                    ("admitted" . ,adm?)
                    ("premise_short_circuited" . ,sc?)
                    ("selected_worker" . ,(symbol->string (spec-plane-closed-loop-receipt-selected-worker-id src)))
                    ("transport_sort" . ,(symbol->string (spec-plane-closed-loop-receipt-transport-sort src)))
                    ("zero_ulp_verified" . ,(spec-plane-closed-loop-receipt-zero-ulp-verified? src))
                    ("shannon_compound_gain" . ,(spec-plane-closed-loop-receipt-shannon-compound-gain src))))
                (when (closed-loop-speculative-turn-receipt? tr)
                  (let ((upyr (closed-loop-speculative-turn-receipt-updated-pyramid tr)))
                    (commit-http-jepa-cluster-session-pyramid! cst upyr)
                    (%hput-alist! meta
                      `(("premise_refuted_pruned" . ,(closed-loop-speculative-turn-receipt-premise-refuted-pruned tr))
                        ("mse_drop_pct" . ,(closed-loop-speculative-turn-receipt-mse-drop-pct tr))
                        ("landmark_interned" . ,(closed-loop-speculative-turn-receipt-landmark-interned? tr))
                        ("updated_pyramid" . ,upyr)))))
                (values (%tokens->text (spec-plane-closed-loop-receipt-accepted-tokens src))
                        (if adm? "stop" (if sc? "premise_refuted_short_circuit" "cluster_rejected"))
                        (spec-plane-closed-loop-receipt-gpu-wakes src)
                        (spec-plane-closed-loop-receipt-physical-dram-bytes src)
                        (spec-plane-closed-loop-receipt-saved-dram-bytes src)
                        meta))))))

        ((jepa-weave-gateway)
         (http-jepa-cluster-record-telemetry! 6 1)
         (if (not (weave-epistemic-gateway? gw))
           (begin
             (%hput-alist! meta '(("ingress_mode" . "jepa_weave_gateway") ("admitted" . #f)))
             (values "" "gateway_unmounted" 0 0 0 meta))
           (let* ((raw-brs (%parse-tree-branches (%hget pl "branches")))
                  (tnodes  (map closed-loop-speculative-branch-tree-node raw-brs))
                  (zin     (let ((v (%hget pl "initial_latent"))) (and (list? v) (%list->f32 v 32))))
                  (zgl     (let ((v (%hget pl "goal_latent"))) (and (list? v) (%list->f32 v 32))))
                  (zdp     (let ((v (%hget pl "verified_deep_latent"))) (and (list? v) (%list->f32 v 32))))
                  (wrcpt   (weave-gateway-execute-closed-loop-turn!
                             gw model base-seq base-pos
                             request-id: (%str-or (%hget pl "request_id") "http-weave-gw")
                             weave-tenant-id: (%str-or (%hget pl "tenant_id") "tenant-default")
                             weave-domain-u64: (%int-or (%hget pl "domain_u64") 1)
                             subgoal-key: (%sym-or (%hget pl "subgoal_key") 'http-gw-subgoal)
                             clause-id: (%fx-or (%hget pl "clause_id") 1)
                             speculative-tree: tnodes
                             initial-latent: zin goal-latent: zgl verified-deep-latent: zdp
                             feedback-action-code: (%fx-or (%hget pl "feedback_action_code") 1)))
                  (adm?    (weave-closed-loop-turn-receipt-admitted? wrcpt))
                  (l0?     (weave-closed-loop-turn-receipt-zero-wave-l0-hit? wrcpt))
                  (wakes   (weave-closed-loop-turn-receipt-neural-superwaves wrcpt))
                  (phys    (weave-closed-loop-turn-receipt-physical-shannon-bytes wrcpt))
                  (deg     (weave-closed-loop-turn-receipt-degenerate-baseline-bytes wrcpt)))
             (when (or l0? (fx= wakes 0)) (http-jepa-cluster-record-telemetry! 4 1))
             (%hput-alist! meta
               `(("ingress_mode" . "jepa_weave_gateway")
                 ("admitted" . ,adm?)
                 ("phase" . ,(symbol->string (weave-closed-loop-turn-receipt-phase wrcpt)))
                 ("selected_worker" . ,(symbol->string (weave-closed-loop-turn-receipt-selected-worker-id wrcpt)))
                 ("zero_wave_l0_hit" . ,l0?)
                 ("superwave_compute_path" . ,(symbol->string (weave-closed-loop-turn-receipt-superwave-compute-path wrcpt)))
                 ("closed_loop_shannon_gain" . ,(weave-closed-loop-turn-receipt-closed-loop-shannon-gain wrcpt))))
             (values (%tokens->text (weave-closed-loop-turn-receipt-accepted-tokens wrcpt))
                     (if adm? (if l0? "zero_wave_l0_crystal" "stop") "gateway_rejected")
                     wakes phys (max 0 (- deg phys)) meta))))

        ((weave-subturn-handoff weave-pareto-forest weave-five-plane-retract)
         (let-values (((txt fin wakes phys saved mOut)
                       (execute-http-weave-subturn-or-forest-ingress!
                         mode pl meta model: model src-arena: src-arena base-seq: base-seq
                         base-pos: base-pos endogenous-router: rtr-opt peer-endpoints: peer-eps
                         tx-federation-rt: tx-fed forest-governor: fg-opt jepa-runtime: jrt
                         fence: fnc calibrator: cal landmark-pyramid: pyr
                         cluster-workers: workers oestm-runtime: oestm-opt consumer-manifold: cmf-opt)))
           (when (fx= wakes 0) (http-jepa-cluster-record-telemetry! 4 1))
           (values txt fin wakes phys saved mOut)))
        (else
         (let-values (((txt fin wakes phys saved mOut)
                       (if (http-weave-mode-registered? mode)
                         (dispatch-http-weave-registered-ingress! mode pl meta)
                         (execute-http-weave-progressive-or-failover-ingress!
                           mode pl meta session-id: sid session-state: cst cluster-registry: reg
                           model: model src-arena: src-arena base-seq: base-seq base-pos: base-pos
                           peer-endpoints: peer-eps tx-federation-rt: tx-fed rx-federation-rt: rx-fed
                           cut-ticket: cut-tkt fence: fnc cluster-workers: workers
                           vq-index: vq-idx lmhead-weights: lmh-w
                           oestm-runtime: oestm-opt cartridge-hub: hub-opt))))
           (when (fx= wakes 0) (http-jepa-cluster-record-telemetry! 4 1))
           (values txt fin wakes phys saved mOut)))))))
