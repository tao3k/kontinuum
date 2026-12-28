;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
;;; Plane:     Server.HttpPlane (Direct Unidirectional Consumer of
;;;            `Server.SpeculativePlane`, `Router.weave-fabric`, `Runtime.Edvm`,
;;;            and `Runtime.Jepa`)
;;;
;;; Live OpenAI/HTTP Wire Ingress for Epoch-Fenced `JEPA-WEAVE` Cluster Routing,
;;; Atomic 4-Store AGM `DRed` Causal Epoch Retraction, and Single-Superwave
;;; Hoisted-Batch SMP Closed-Loop Speculative Tree Serving (`< 400` LOC, zero
;;; C/FFI, zero OS mutexes).

(import :tao3k/kontinuum/std/telemetry/objects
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
        :tao3k/kontinuum/server/idwr-mesh/weave-epistemic-gateway
        :tao3k/kontinuum/server/speculative-plane/closed-loop-jepa-tree-serving
        "./jepa-duplex-serving.ss")

(export
  http-jepa-cluster-ingress-metrics
  reset-http-jepa-cluster-ingress-metrics!
  jepa-cluster-ingress-request-enabled?
  probe-http-jepa-cluster-zero-gpu-ready?
  execute-http-jepa-cluster-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hjci-tel-slots+
  '((ingress-requests . 0)
    (weave-route-requests . 1)
    (epoch-retract-requests . 2)
    (cluster-tree-requests . 3)
    (zero-gpu-short-circuits . 4)
    (stale-epoch-rejections . 5)))

(def %hjci-still-sink
  (make-still-telemetry-sink
    6 '(hjci-reqs hjci-weave hjci-retract hjci-tree hjci-0gpu hjci-stale)))

(def (%hjci-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! %hjci-still-sink slot delta))
  (void))

(def (%hjci-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hjci-still-sink slot))) s))

(def (reset-http-jepa-cluster-ingress-metrics!) => :void
  (telemetry-sink-reset! %hjci-still-sink) (void))

(def (http-jepa-cluster-ingress-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hjci-tel-ref (cdr kv)))) +hjci-tel-slots+))

(def (%hget tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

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

(def (%sym-or v (fallback : :symbol)) => :symbol
  (cond
    ((symbol? v) v)
    ((string? v) (string->symbol v))
    (else fallback)))

(def (%str-or v (fallback : :string)) => :string
  (if (string? v) v fallback))

(def (%fx-or v (fallback : :fixnum)) => :fixnum
  (if (fixnum? v) v fallback))

(def (%int-or v (fallback : :integer)) => :integer
  (if (and (integer? v) (exact? v)) v fallback))

(def (%parse-sym-list xs)
  (if (not (list? xs)) '()
    (map (lambda (x) (%sym-or x 'unknown)) xs)))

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
    ((hash-table? (%hget req-obj "jepa_weave_gateway"))
     (values 'jepa-weave-gateway (%hget req-obj "jepa_weave_gateway")))
    ((hash-table? (%hget req-obj "jepa_cluster_tree"))
     (values 'jepa-cluster-tree (%hget req-obj "jepa_cluster_tree")))
    ((hash-table? (%hget req-obj "jepa_epoch_retract"))
     (values 'jepa-epoch-retract (%hget req-obj "jepa_epoch_retract")))
    ((hash-table? (%hget req-obj "jepa_weave_route"))
     (values 'jepa-weave-route (%hget req-obj "jepa_weave_route")))
    (else (values #f #f))))

(def (jepa-cluster-ingress-request-enabled? req-obj) => :boolean
  (let-values (((mode _pl) (%cluster-payload req-obj)))
    (if mode #t #f)))

;; Strictly non-mutating `0-GPU` probe for memory-pressure admission.
(def (probe-http-jepa-cluster-zero-gpu-ready?
       req-obj
       jepa-runtime:     (jrt-opt #f)
       landmark-pyramid: (pyr-opt #f))
  => :boolean
  (let-values (((mode pl) (%cluster-payload req-obj)))
    (if (cond
          ((not mode) #f)
          ((memq mode '(jepa-weave-route jepa-epoch-retract)) #t)
          (else
           (let ((rt (let ((v (%hget pl "routing"))) (if (hash-table? v) v pl))))
             (or (eq? (%hget rt "premise_refuted") #t)
                 (and (jepa-world-runtime? jrt-opt)
                      (jepa-landmark-pyramid? pyr-opt)
                      (let* ((ql   (%list->f32 (%hget rt "query_latent") 32))
                             (rad  (%fx-or (%hget rt "landmark_radius_milli") 320))
                             (rrc  (jepa-landmark-pyramid-route jrt-opt pyr-opt ql fwht-radius: rad)))
                        (pair? (jepa-landmark-route-receipt-matched-landmarks rrc))))))))
      #t #f)))

(def (%tokens->text toks)
  (if (null? toks)
    "[]"
    (let lp ((xs toks) (acc "["))
      (if (null? (cdr xs))
        (string-append acc (number->string (car xs)) "]")
        (lp (cdr xs) (string-append acc (number->string (car xs)) ","))))))

;; Live HTTP cluster ingress executor ->
;; `(values output-text finish-reason gpu-wakes dram-read dram-saved meta-hash)`
(def (execute-http-jepa-cluster-ingress!
       req-obj
       model:            (model #f)
       base-seq:         (base-seq #f)
       base-pos:         (base-pos : :fixnum := 0)
       jepa-runtime:     (jrt-opt #f)
       calibrator:       (cal-opt #f)
       fence:            (fence-opt #f)
       landmark-pyramid: (pyr-opt #f)
       cluster-workers:  (workers : :list := '())
       weave-gateway:    (gw-opt #f)
       session-opt:      (session-opt #f)
       smp-workers:      (smp-w : :fixnum := 4)
       verify-0ulp?:     (verify-0ulp? #f))
  (%hjci-tel! 0 1)
  (let-values (((mode pl) (%cluster-payload req-obj)))
    (let* ((meta (make-hash-table))
           (sess (or (and (jepa-duplex-session? session-opt) session-opt)
                     (resolve-jepa-duplex-session!
                       default-http-jepa-session-registry
                       (%str-or (or (%hget pl "session_id") (%hget req-obj "session_id")) "default-cluster")
                       dim: 32 rank: 4)))
           (jrt  (or (and (jepa-world-runtime? jrt-opt) jrt-opt)
                     (jepa-duplex-session-jepa-rt sess)))
           (fnc  (or (and (jepa-causal-epoch-fence? fence-opt) fence-opt)
                     (create-jepa-causal-epoch-fence))))
      (case mode
        ((jepa-weave-route)
         (%hjci-tel! 1 1)
         (let* ((jreq (:- (%parse-routing-request pl 32) weave-jepa-routing-request))
                (rdec (weave-route-jepa-epistemic-request! jreq workers jrt fnc))
                (adm? (weave-jepa-route-decision-admitted? rdec))
                (sc?  (weave-jepa-route-decision-premise-short-circuited? rdec))
                (cost (weave-jepa-route-decision-weave-epistemic-cost-bytes rdec))
                (base (weave-jepa-route-decision-vllm-1d-baseline-bytes rdec)))
           (when sc? (%hjci-tel! 4 1))
           (when (fx> (weave-jepa-route-decision-stale-dred-rejected rdec) 0) (%hjci-tel! 5 1))
           (hash-put! meta "ingress_mode" "jepa_weave_route")
           (hash-put! meta "admitted" adm?)
           (hash-put! meta "premise_short_circuited" sc?)
           (hash-put! meta "selected_worker"
                      (symbol->string (weave-jepa-route-decision-selected-worker-id rdec)))
           (hash-put! meta "transport_sort"
                      (symbol->string (weave-jepa-route-decision-transport-sort rdec)))
           (hash-put! meta "stale_dred_rejected"
                      (weave-jepa-route-decision-stale-dred-rejected rdec))
           (hash-put! meta "cross_tenant_rejected"
                      (weave-jepa-route-decision-cross-tenant-rejected rdec))
           (hash-put! meta "reused_landmark_blocks"
                      (weave-jepa-route-decision-reused-landmark-blocks rdec))
           (hash-put! meta "gain_vs_block_blind"
                      (weave-jepa-route-decision-gain-vs-block-blind rdec))
           (hash-put! meta "gain_vs_vllm_1d"
                      (weave-jepa-route-decision-gain-vs-vllm-1d rdec))
           (values (symbol->string (weave-jepa-route-decision-selected-worker-id rdec))
                   (if adm? "routed" (if sc? "premise_refuted_short_circuit" "cluster_rejected"))
                   0 cost (max 0 (- base cost)) meta)))

        ((jepa-epoch-retract)
         (%hjci-tel! 2 1)
         (%hjci-tel! 4 1)
         (let* ((cid  (%fx-or (%hget pl "culprit_clause_id") 1))
                (fkey (%hget pl "ascent_fact_key"))
                (mf   (and (emmu-seq? base-seq) (seq-edvm-manifold base-seq)))
                (ws   (map weave-jepa-epistemic-worker-epistemic-state workers))
                (rrc  (spec-plane-retract-session-causal-epoch!
                        cid jrt fnc cal-opt
                        landmark-pyramid: pyr-opt
                        ascent-fact-key: fkey
                        seq-manifold: mf
                        worker-states: ws)))
           (hash-put! meta "ingress_mode" "jepa_epoch_retract")
           (hash-put! meta "culprit_clause_id" cid)
           (hash-put! meta "new_dred_epoch" (atomic-dred-revocation-receipt-new-dred-epoch rrc))
           (hash-put! meta "calibrator_entries_excised"
                      (atomic-dred-revocation-receipt-calibrator-excised-obs rrc))
           (hash-put! meta "stale_workers_invalidated"
                      (atomic-dred-revocation-receipt-stale-workers-flagged rrc))
           (hash-put! meta "zombie_entries_remaining"
                      (atomic-dred-revocation-receipt-remaining-zombies rrc))
           (hash-put! meta "updated_pyramid"
                      (atomic-dred-revocation-receipt-updated-pyramid rrc))
           (values "epoch_retracted" "retracted" 0 0 65536 meta)))

        ((jepa-cluster-tree)
         (%hjci-tel! 3 1)
         (let ((jreq (:- (%parse-routing-request pl 32) weave-jepa-routing-request)))
           (cond
             ((and (weave-jepa-routing-request-premise-refuted? jreq) (not (emmu-seq? base-seq)))
              (%hjci-tel! 4 1)
              (hash-put! meta "ingress_mode" "jepa_cluster_tree")
              (hash-put! meta "admitted" #f)
              (hash-put! meta "premise_short_circuited" #t)
              (hash-put! meta "selected_worker" "premise-refuted-short-circuit")
              (hash-put! meta "transport_sort" "none")
              (hash-put! meta "zero_ulp_verified" #t)
              (hash-put! meta "shannon_compound_gain" 1.0)
              (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
             ((not (emmu-seq? base-seq))
              (hash-put! meta "ingress_mode" "jepa_cluster_tree")
              (hash-put! meta "admitted" #f)
              (hash-put! meta "premise_short_circuited" #f)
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
                             model base-seq base-pos brs jrt cal-opt fnc jreq workers
                             covered-scopes: cov observed-predicates: obs
                             initial-latent: zin goal-latent: zgl
                             landmark-pyramid: pyr-opt landmark-id: lmid
                             win-clause-id: wcid win-action-code: wact
                             smp-workers: smp-w verify-0ulp?: verify-0ulp?))
                     (adm? (spec-plane-closed-loop-receipt-admitted? src))
                     (sc?  (spec-plane-closed-loop-receipt-short-circuited? src))
                     (tr   (spec-plane-closed-loop-receipt-turn-receipt src)))
                (when sc? (%hjci-tel! 4 1))
                (when (fx> (weave-jepa-route-decision-stale-dred-rejected
                             (spec-plane-closed-loop-receipt-route-decision src)) 0)
                  (%hjci-tel! 5 1))
                (hash-put! meta "ingress_mode" "jepa_cluster_tree")
                (hash-put! meta "admitted" adm?)
                (hash-put! meta "premise_short_circuited" sc?)
                (hash-put! meta "selected_worker"
                           (symbol->string (spec-plane-closed-loop-receipt-selected-worker-id src)))
                (hash-put! meta "transport_sort"
                           (symbol->string (spec-plane-closed-loop-receipt-transport-sort src)))
                (hash-put! meta "zero_ulp_verified"
                           (spec-plane-closed-loop-receipt-zero-ulp-verified? src))
                (hash-put! meta "shannon_compound_gain"
                           (spec-plane-closed-loop-receipt-shannon-compound-gain src))
                (when (closed-loop-speculative-turn-receipt? tr)
                  (hash-put! meta "premise_refuted_pruned"
                             (closed-loop-speculative-turn-receipt-premise-refuted-pruned tr))
                  (hash-put! meta "mse_drop_pct"
                             (closed-loop-speculative-turn-receipt-mse-drop-pct tr))
                  (hash-put! meta "landmark_interned"
                             (closed-loop-speculative-turn-receipt-landmark-interned? tr))
                  (hash-put! meta "updated_pyramid"
                             (closed-loop-speculative-turn-receipt-updated-pyramid tr)))
                (values (%tokens->text (spec-plane-closed-loop-receipt-accepted-tokens src))
                        (if adm? "stop" (if sc? "premise_refuted_short_circuit" "cluster_rejected"))
                        (spec-plane-closed-loop-receipt-gpu-wakes src)
                        (spec-plane-closed-loop-receipt-physical-dram-bytes src)
                        (spec-plane-closed-loop-receipt-saved-dram-bytes src)
                        meta))))))

        ((jepa-weave-gateway)
         (%hjci-tel! 3 1)
         (if (not (weave-epistemic-gateway? gw-opt))
           (begin
             (hash-put! meta "ingress_mode" "jepa_weave_gateway")
             (hash-put! meta "admitted" #f)
             (values "" "gateway_unmounted" 0 0 0 meta))
           (let* ((raw-brs (%parse-tree-branches (%hget pl "branches")))
                  (tnodes  (map closed-loop-speculative-branch-tree-node raw-brs))
                  (zin     (let ((v (%hget pl "initial_latent"))) (and (list? v) (%list->f32 v 32))))
                  (zgl     (let ((v (%hget pl "goal_latent"))) (and (list? v) (%list->f32 v 32))))
                  (zdp     (let ((v (%hget pl "verified_deep_latent"))) (and (list? v) (%list->f32 v 32))))
                  (wrcpt   (weave-gateway-execute-closed-loop-turn!
                             gw-opt model base-seq base-pos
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
             (when (or l0? (fx= wakes 0)) (%hjci-tel! 4 1))
             (hash-put! meta "ingress_mode" "jepa_weave_gateway")
             (hash-put! meta "admitted" adm?)
             (hash-put! meta "phase" (symbol->string (weave-closed-loop-turn-receipt-phase wrcpt)))
             (hash-put! meta "selected_worker"
                        (symbol->string (weave-closed-loop-turn-receipt-selected-worker-id wrcpt)))
             (hash-put! meta "zero_wave_l0_hit" l0?)
             (hash-put! meta "superwave_compute_path"
                        (symbol->string (weave-closed-loop-turn-receipt-superwave-compute-path wrcpt)))
             (hash-put! meta "closed_loop_shannon_gain"
                        (weave-closed-loop-turn-receipt-closed-loop-shannon-gain wrcpt))
             (values (%tokens->text (weave-closed-loop-turn-receipt-accepted-tokens wrcpt))
                     (if adm? (if l0? "zero_wave_l0_crystal" "stop") "gateway_rejected")
                     wakes phys (max 0 (- deg phys)) meta))))

        (else
         (hash-put! meta "ingress_mode" "unsupported")
         (values "" "unsupported_jepa_cluster_mode" 0 0 0 meta))))))
