;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto
;;; Cluster-Wide Zero-Loss Rolling Upgrade Orchestrator (Canary Auto-Promotion,
;;; Health-Gate Automatic Rollback & Coordinated register -> progressive canary
;;; -> health-gate -> proactive drain -> deregister Closed Loop; Argo Rollouts
;;; + K8s Gateway API / GIE InferencePool Aligned;
;;; `server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator.ss`, `REQ-IDWR-100`,
;;; 287-Mutant / 47th SysML v2 Milestone, Pure Native EMMU Cache,
;;; POO Prototype Method Inheritance + True `object` Incremental Inheritance +
;;; 3-in-1 Unified `json-proto` Decoder, 100% `:std/encoding/json`).

(export ClusterRolloutOrchestratorContract
        ClusterRolloutOrchestratorBase.
        RolloutOrchestratorProto.
        ClusterControlPlaneInterfaceContract
        ClusterControlPlaneInterfaceBase.
        RolloutStartRequestContract
        RolloutStepRequestContract
        ClusterRolloutOrchestrator.
        make-cluster-rollout-orchestrator-state
        cluster-rollout-orchestrator-proto-default
        cluster-rollout-orchestrator-proto-load-file
        cluster-rollout-orchestrator-proto-load-datum
        cluster-rollout-orchestrator-proto->json
        cluster-rollout-orchestrator-unified-interface-json
        cluster-rollout-orchestrator-handle-interface!
        cluster-rollout-orchestrator-start!
        cluster-rollout-orchestrator-step!
        cluster-rollout-orchestrator-abort!
        cluster-rollout-orchestrator-status-json
        cluster-rollout-orchestrator-reload-proto!
        cluster-rollout-orchestrator-stats-alist
        cluster-rollout-orchestrator-format-metrics
        cluster-rollout-orchestrator-try-http-route!
        cluster-rollout-orchestrator-contract-admitted?
        cluster-rollout-orchestrator-fault-count reset-cluster-rollout-orchestrator-fault-count!)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def *cluster-rollout-orchestrator-fault-count* (make-atomic-fxbox 0))
(def (cluster-rollout-orchestrator-fault-count) (atomic-fxbox-ref *cluster-rollout-orchestrator-fault-count* (memory-order acquire)))
(def (reset-cluster-rollout-orchestrator-fault-count!) (atomic-fxbox-set! *cluster-rollout-orchestrator-fault-count* 0 (memory-order release)) (void))
(def (%cluster-rollout-orchestrator-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *cluster-rollout-orchestrator-fault-count* 1 (memory-order relaxed)) '())
(def (%ro-default-model-id)
  (let* ((cfg-feat (.@ IdwrMeshGatewayFeatures. governed-reload))
         (mid      ((.@ cfg-feat active-default-model-id) "")))
    (if (and (string? mid) (> (string-length mid) 0)) mid "qwen4-35b-a3b")))

(def RolloutStrategyType
  (Union (Exactly "progressive-canary-zero-loss")
         (Exactly "blue-green-drain")))

(def ClusterRolloutOrchestratorContract
  (Record
    schema-version:                     [String              default: "1.0"]
    orchestrator-id:                    [String              default: "k8s-gie-rollout-orchestrator-v1"]
    extends:                            [String              default: "kontinuum-emmu-v1"]
    rollout-strategy:                   [RolloutStrategyType default: "progressive-canary-zero-loss"]
    start-endpoint:                     [String              default: "/admin/cluster/rollout/start"]
    step-endpoint:                      [String              default: "/admin/cluster/rollout/step"]
    status-endpoint:                    [String              default: "/admin/cluster/rollout/status"]
    abort-endpoint:                     [String              default: "/admin/cluster/rollout/abort"]
    load-endpoint:                      [String              default: "/admin/cluster/rollout/load"]
    canary-steps:                       [(List Integer)      default: '(50 100)]
    auto-register-candidate:            [Bool                default: #t]
    auto-drain-baseline-on-promote:     [Bool                default: #t]
    auto-deregister-baseline-on-promote:[Bool                default: #t]
    auto-rollback-on-unhealthy:         [(Exactly #t)        default: #t]
    preserve-sticky-affinity:           [(Exactly #t)        default: #t]
    forbid-concurrent-rollout:          [(Exactly #t)        default: #t]
    emmu-native-only:                   [(Exactly #t)        default: #t]))

;; True `object` incremental inheritance derived from `Record` defaults (zero field duplication!).
(def ClusterRolloutOrchestratorBase.
  (.+ (record-defaults ClusterRolloutOrchestratorContract)
      (.o orchestrator-id: "k8s-gie-rollout-orchestrator-base")))

(def RolloutOrchestratorProto.
  (proto-compose
    (json-proto ClusterRolloutOrchestratorContract "./protocols/cluster-rollout-orchestrator.json")
    ClusterRolloutOrchestratorBase.))

;; True incremental extension of 5-way `ClusterGovernanceInterfaceContract` into 6-way!
(def ClusterControlPlaneInterfaceContract
  (record-extend ClusterGovernanceInterfaceContract
    (Record rollout-orchestrator: [ClusterRolloutOrchestratorContract default: ClusterRolloutOrchestratorBase.])))

(.def (ClusterControlPlaneInterfaceBase. self [ClusterGovernanceInterfaceBase.])
  rollout-orchestrator: ClusterRolloutOrchestratorBase.)

;; Strong-typed HTTP admin request Contracts hydrated via 3-in-1 `json-proto-decode`.
(def RolloutStartRequestContract
  (Record
    baseline_url:      [String         default: ""]
    baseline-url:      [String         default: ""]
    baseline_node_id:  [String         default: ""]
    baseline-node-id:  [String         default: ""]
    candidate_url:     [String         default: ""]
    candidate-url:     [String         default: ""]
    candidate_node_id: [String         default: ""]
    candidate-node-id: [String         default: ""]
    steps:             [(List Integer) default: '()]))

(def RolloutStepRequestContract
  (Record force_rollback: [Bool default: #f] force-rollback: [Bool default: #f]))

(def (%validate-canary-steps! steps)
  (unless (and (list? steps) (pair? steps) (<= (length steps) 16))
    (error "cluster-rollout-orchestrator: canary-steps must be a non-empty list of 1..16 integers" steps))
  (let lp ((xs steps) (prev 0))
    (when (pair? xs)
      (let ((w (car xs)))
        (unless (and (integer? w) (>= w 1) (<= w 100) (> w prev))
          (error "cluster-rollout-orchestrator: canary-steps must be strictly increasing integers in [1, 100]" steps))
        (lp (cdr xs) w))))
  steps)

;; True POO Prototype Method Inheritance from `ControlPlaneProtocolBase.`.
(.def (ClusterRolloutOrchestrator. self [ControlPlaneProtocolBase.])
  role:          'cluster-zero-loss-rolling-upgrade-orchestrator
  contract:      ClusterRolloutOrchestratorContract
  base-proto:    ClusterRolloutOrchestratorBase.
  default-layer: (json-proto ClusterRolloutOrchestratorContract "./protocols/cluster-rollout-orchestrator.json")
  state-slot:    'rollout-state
  id-slot:       'orchestrator-id
  id-key:        "orchestrator_id"
  proto-key:     "rollout_orchestrator"
  reload-error:  "invalid_rollout_proto"
  validate!:     (lambda (p) (%validate-canary-steps! (.ref p 'canary-steps)) p))

(def (cluster-rollout-orchestrator-proto-default)
  (.call ClusterRolloutOrchestrator. default-proto))

(def (cluster-rollout-orchestrator-proto-load-file path (base #f))
  (.call ClusterRolloutOrchestrator. load-file path base))

(def (cluster-rollout-orchestrator-proto-load-datum datum (base #f) source: (src "inline"))
  (.call ClusterRolloutOrchestrator. load-datum datum base src))

(def (cluster-rollout-orchestrator-proto->json p)
  (.call ClusterRolloutOrchestrator. ->json p))

(def (cluster-rollout-orchestrator-reload-proto! r path: (p #f) datum: (d #f))
  (.call ClusterRolloutOrchestrator. reload! r p d))

;; Incremental 6-way interface projection extending 5-way traffic-governance interface.
(def (cluster-rollout-orchestrator-unified-interface-json
       policy hproto mproto hrproto tgproto roproto policy-ver pool-ver backend-proto)
  (let* ((out (cluster-traffic-governance-unified-interface-json
                policy hproto mproto hrproto tgproto policy-ver pool-ver backend-proto))
         (eps (hash-get out "endpoints")))
    (hash-put! out "rollout-orchestrator" (.call ClusterRolloutOrchestrator. ->json roproto))
    (when (hash-table? eps)
      (hash-put! eps "rollout_start"  (.ref roproto 'start-endpoint))
      (hash-put! eps "rollout_step"   (.ref roproto 'step-endpoint))
      (hash-put! eps "rollout_status" (.ref roproto 'status-endpoint))
      (hash-put! eps "rollout_abort"  (.ref roproto 'abort-endpoint))
      (hash-put! eps "rollout_load"   (.ref roproto 'load-endpoint)))
    out))

(def (cluster-rollout-orchestrator-handle-interface! r conn bearer)
  (let* ((bproto (let lp ((xs (cluster-router-backends r)))
                   (if (null? xs) #f
                     (let ((res (router-backend-http-request (car xs) "GET" "/v1/protocols" ""
                                                             (or bearer (.@ r admin-token)))))
                       (if (and (router-aref res 'ok #f) (= (router-aref res 'status 502) 200))
                         (http-json-parse (router-aref res 'body ""))
                         (lp (cdr xs))))))))
    (let ((psnap (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
      (http-write-json-response conn "200 OK"
        (cluster-rollout-orchestrator-unified-interface-json
          (car psnap)
          (atomic-box-ref (.@ r handoff-proto-box))
          (atomic-box-ref (.@ r membership-proto-box))
          (atomic-box-ref (.@ (.@ r health-rebalance-state) proto-box))
          (traffic-governance-current-proto r)
          (atomic-box-ref (.@ (.@ r rollout-state) proto-box))
          (cdr psnap)
          (atomic-box-ref (.@ r pool-version-box))
          bproto)))))

(def (make-cluster-rollout-orchestrator-state)
  (let ((def-proto (.call ClusterRolloutOrchestrator. default-proto)))
    (.o proto-box:                 (make-atomic-box def-proto)
        seq-box:                   (make-atomic-box 0)
        phase-box:                 (make-atomic-box "idle")
        rollout-id-box:            (make-atomic-box "")
        baseline-url-box:          (make-atomic-box "")
        baseline-nid-box:          (make-atomic-box "")
        baseline-idx-box:          (make-atomic-box -1)
        candidate-url-box:         (make-atomic-box "")
        candidate-nid-box:         (make-atomic-box "")
        candidate-idx-box:         (make-atomic-box -1)
        steps-box:                 (make-atomic-box (.ref def-proto 'canary-steps))
        step-index-box:            (make-atomic-box -1)
        current-weight-box:        (make-atomic-box 0)
        auto-registered-box:       (make-atomic-box #f)
        evacuated-states-box:      (make-atomic-box 0)
        baseline-deregistered-box: (make-atomic-box #f)
        last-reason-box:           (make-atomic-box "idle")
        rollouts-started-box:      (make-atomic-box 0)
        rollouts-promoted-box:     (make-atomic-box 0)
        rollouts-rolled-back-box:  (make-atomic-box 0))))

(def (%ro-nonempty a b) (if (and (string? a) (> (string-length a) 0)) a b))

(def (%ro-url-registered? r url)
  (and (string? url) (> (string-length url) 0)
       (let lp ((xs (cluster-router-backends r)))
         (cond ((null? xs) #f)
               ((string=? (router-aref (car xs) 'url "") url) #t)
               (else (lp (cdr xs)))))))

(def (%ro-find-probe probes target-url target-nid)
  (let lp ((xs probes))
    (if (null? xs) #f
      (let* ((pr  (car xs)) (b (router-aref pr 'backend #f))
             (url (router-aref b 'url "")) (nid (router-aref pr 'node-id "")))
        (if (or (and (> (string-length target-url) 0) (string=? url target-url))
                (and (> (string-length target-nid) 0) (string=? nid target-nid)))
          pr (lp (cdr xs)))))))

(def (%ro-set-canary-weight! r cand-url cand-nid weight)
  (cluster-traffic-governance-set-canary! r
    (http-json-encode (list->hash-table `(("canary_url" . ,cand-url)
                                          ("canary_node_id" . ,cand-nid)
                                          ("weight_percent" . ,weight))))))

(def (%ro-probe-healthy? r pr)
  (and pr (router-aref pr 'healthy #f) (not (router-aref pr 'sleeping #f))
       (not (cluster-router-backend-quarantined? r (router-aref pr 'idx -1)))
       (not (cluster-router-backend-draining? r (router-aref pr 'idx -1)))
       (not (cluster-router-backend-drained? r (router-aref pr 'idx -1)))))

(def (%ro-ascent-eval r probes rollout-pair concurrent?)
  (let* ((locked (.call ClusterRolloutOrchestrator. with-lock r
                   (lambda ()
                     (list (hash-keys (.@ r draining-map))
                           (hash-keys (.@ r drained-map))
                           (with-exception-catcher %cluster-rollout-orchestrator-record-fault-empty-list!
                             (lambda ()
                               (let ((hr (.@ r health-rebalance-state)))
                                 (if hr (hash-keys (.@ hr quarantined-map)) '()))))))))
         (draining-idxs (car locked))
         (drained-idxs  (cadr locked))
         (quar-idxs     (caddr locked))
         (all-idxs      '())
         (healthy-idxs  '())
         (sleeping-idxs '()))
    (for-each
      (lambda (p)
        (let ((idx (router-aref p 'idx -1)))
          (when (and (exact-integer? idx) (>= idx 0))
            (set! all-idxs (cons idx all-idxs))
            (when (router-aref p 'healthy #f)
              (set! healthy-idxs (cons idx healthy-idxs)))
            (when (router-aref p 'sleeping #f)
              (set! sleeping-idxs (cons idx sleeping-idxs))))))
      probes)
    (ascent-verify-cluster-rollout-drain
      backends:            all-idxs
      healthy:             healthy-idxs
      draining:            draining-idxs
      drained:             drained-idxs
      quarantined:         quar-idxs
      sleeping:            sleeping-idxs
      rollout-pair:        rollout-pair
      concurrent-rollout?: concurrent?)))

(def (cluster-rollout-orchestrator-status-json r)
  (let ((st (.@ r rollout-state)))
    (.call ClusterRolloutOrchestrator. with-lock r
      (lambda ()
        (list->hash-table
          `(("ok" . #t) ("cache_engine" . "emmu-cache")
            ("phase"                  . ,(atomic-box-ref (.@ st phase-box)))
            ("rollout_id"             . ,(atomic-box-ref (.@ st rollout-id-box)))
            ("baseline_url"           . ,(atomic-box-ref (.@ st baseline-url-box)))
            ("baseline_node_id"       . ,(atomic-box-ref (.@ st baseline-nid-box)))
            ("candidate_url"          . ,(atomic-box-ref (.@ st candidate-url-box)))
            ("candidate_node_id"      . ,(atomic-box-ref (.@ st candidate-nid-box)))
            ("canary_steps"           . ,(atomic-box-ref (.@ st steps-box)))
            ("step_index"             . ,(atomic-box-ref (.@ st step-index-box)))
            ("current_weight_percent" . ,(atomic-box-ref (.@ st current-weight-box)))
            ("auto_registered"        . ,(atomic-box-ref (.@ st auto-registered-box)))
            ("evacuated_states"       . ,(atomic-box-ref (.@ st evacuated-states-box)))
            ("baseline_deregistered"  . ,(atomic-box-ref (.@ st baseline-deregistered-box)))
            ("last_reason"            . ,(atomic-box-ref (.@ st last-reason-box)))
            ("pool_version"           . ,(atomic-box-ref (.@ r pool-version-box)))
            ("rollouts_started"       . ,(atomic-box-ref (.@ st rollouts-started-box)))
            ("rollouts_promoted"      . ,(atomic-box-ref (.@ st rollouts-promoted-box)))
            ("rollouts_rolled_back"   . ,(atomic-box-ref (.@ st rollouts-rolled-back-box)))))))))

(def (cluster-rollout-orchestrator-start! r body probe-fn update-snap-fn)
  (let* ((st (.@ r rollout-state)) (proto (atomic-box-ref (.@ st proto-box))))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((req     (.call ClusterRolloutOrchestrator. decode-req RolloutStartRequestContract body "admin-rollout-start"))
               (b-url   (%ro-nonempty (.ref req 'baseline_url) (.ref req 'baseline-url)))
               (b-nid   (%ro-nonempty (.ref req 'baseline_node_id) (.ref req 'baseline-node-id)))
               (c-url   (%ro-nonempty (.ref req 'candidate_url) (.ref req 'candidate-url)))
               (c-nid   (%ro-nonempty (.ref req 'candidate_node_id) (.ref req 'candidate-node-id)))
               (req-stp (.ref req 'steps))
               (steps   (%validate-canary-steps! (if (pair? req-stp) req-stp (.ref proto 'canary-steps)))))
          (when (and (= (string-length b-url) 0) (= (string-length b-nid) 0))
            (error "baseline_url or baseline_node_id is required"))
          (when (and (= (string-length c-url) 0) (= (string-length c-nid) 0))
            (error "candidate_url or candidate_node_id is required"))
          (let ((busy? (.call ClusterRolloutOrchestrator. with-lock r
                         (lambda () (and (.ref proto 'forbid-concurrent-rollout)
                                         (string=? (atomic-box-ref (.@ st phase-box)) "progressing"))))))
            (if busy?
              '((ok . #f) (status . 409) (error . "concurrent_rollout_in_progress"))
              (let* ((need-reg? (and (.ref proto 'auto-register-candidate) (> (string-length c-url) 0)
                                     (not (%ro-url-registered? r c-url))))
                     (reg-res   (if need-reg? (cluster-router-register-node! r c-url) '((ok . #t)))))
                (if (not (router-aref reg-res 'ok #f))
                  `((ok . #f) (status . 400) (error . ,(router-aref reg-res 'error "candidate_auto_register_failed")))
                  (let* ((probes (probe-fn r (car (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)) (%ro-default-model-id) "" "" (.@ r admin-token)))
                         (_      (update-snap-fn r probes))
                         (b-pr   (%ro-find-probe probes b-url b-nid))
                         (c-pr   (%ro-find-probe probes c-url c-nid)))
                    (let* ((b-idx      (and b-pr (router-aref b-pr 'idx -1)))
                           (c-idx      (and c-pr (router-aref c-pr 'idx -2)))
                           (ascent-ro  (if (and b-pr c-pr)
                                         (%ro-ascent-eval r probes (cons b-idx c-idx) busy?)
                                         '((rollout-admitted . #f)))))
                      (cond
                       ((not b-pr) '((ok . #f) (status . 404) (error . "baseline_node_not_found")))
                       ((not c-pr) '((ok . #f) (status . 404) (error . "candidate_node_not_found")))
                       ((or (= b-idx c-idx) (router-aref ascent-ro 'same-node-rollout #f))
                        '((ok . #f) (status . 400) (error . "baseline_and_candidate_must_differ")))
                       ((or (not (%ro-probe-healthy? r c-pr))
                            (not (router-aref ascent-ro 'rollout-admitted #f)))
                        '((ok . #f) (status . 409) (error . "candidate_not_healthy_at_start")))
                       (else
                      (let* ((res-b-url (router-aref (router-aref b-pr 'backend #f) 'url b-url))
                             (res-b-nid (router-aref b-pr 'node-id b-nid))
                             (res-b-idx (router-aref b-pr 'idx 0))
                             (res-c-url (router-aref (router-aref c-pr 'backend #f) 'url c-url))
                             (res-c-nid (router-aref c-pr 'node-id c-nid))
                             (res-c-idx (router-aref c-pr 'idx 0))
                             (w0        (car steps))
                             (cset      (%ro-set-canary-weight! r res-c-url res-c-nid w0)))
                        (if (not (router-aref cset 'ok #f))
                          `((ok . #f) (status . 400) (error . ,(router-aref cset 'error "canary_init_failed")))
                          (let ((rid (.call ClusterRolloutOrchestrator. with-lock r
                                       (lambda ()
                                         (let* ((seq (atomic-box-update! (.@ st seq-box) (lambda (c) (+ c 1))))
                                                (id  (string-append "rollout-" (number->string seq))))
                                           (atomic-box-set! (.@ st phase-box) "progressing")
                                           (atomic-box-set! (.@ st rollout-id-box) id)
                                           (atomic-box-set! (.@ st baseline-url-box) res-b-url)
                                           (atomic-box-set! (.@ st baseline-nid-box) res-b-nid)
                                           (atomic-box-set! (.@ st baseline-idx-box) res-b-idx)
                                           (atomic-box-set! (.@ st candidate-url-box) res-c-url)
                                           (atomic-box-set! (.@ st candidate-nid-box) res-c-nid)
                                           (atomic-box-set! (.@ st candidate-idx-box) res-c-idx)
                                           (atomic-box-set! (.@ st steps-box) steps)
                                           (atomic-box-set! (.@ st step-index-box) 0)
                                           (atomic-box-set! (.@ st current-weight-box) w0)
                                           (atomic-box-set! (.@ st auto-registered-box) need-reg?)
                                           (atomic-box-set! (.@ st evacuated-states-box) 0)
                                           (atomic-box-set! (.@ st baseline-deregistered-box) #f)
                                           (atomic-box-set! (.@ st last-reason-box) "started")
                                           (atomic-box-update! (.@ st rollouts-started-box) (lambda (cur) (+ cur 1)))
                                            id)))))
                              `((ok . #t) (status . 200) (action . "started")
                                (rollout-id . ,rid) (auto-registered . ,need-reg?)
                                (step-index . 0) (weight-percent . ,w0)
                                (status-json . ,(cluster-rollout-orchestrator-status-json r)))))))))))))))))))

(def (%ro-commit-rollback! r st cand-url cand-nid reason)
  (%ro-set-canary-weight! r cand-url cand-nid 0)
  (.call ClusterRolloutOrchestrator. with-lock r
    (lambda ()
      (atomic-box-set! (.@ st phase-box) "rolled_back")
      (atomic-box-set! (.@ st current-weight-box) 0)
      (atomic-box-set! (.@ st last-reason-box) reason)
      (atomic-box-update! (.@ st rollouts-rolled-back-box) (lambda (cur) (+ cur 1)))))
  `((ok . #t) (status . 200) (action . "auto_rolled_back")
    (phase . "rolled_back") (reason . ,reason) (weight-percent . 0)
    (status-json . ,(cluster-rollout-orchestrator-status-json r))))

(def (cluster-rollout-orchestrator-step! r body probe-fn update-snap-fn)
  (let* ((st (.@ r rollout-state)) (proto (atomic-box-ref (.@ st proto-box))))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((req    (.call ClusterRolloutOrchestrator. decode-req RolloutStepRequestContract body "admin-rollout-step"))
               (force? (or (.ref req 'force_rollback) (.ref req 'force-rollback)))
               (snap   (.call ClusterRolloutOrchestrator. with-lock r
                         (lambda ()
                           `((phase . ,(atomic-box-ref (.@ st phase-box))) (b-url . ,(atomic-box-ref (.@ st baseline-url-box)))
                             (b-nid . ,(atomic-box-ref (.@ st baseline-nid-box))) (c-url . ,(atomic-box-ref (.@ st candidate-url-box)))
                             (c-nid . ,(atomic-box-ref (.@ st candidate-nid-box))) (steps . ,(atomic-box-ref (.@ st steps-box)))
                             (step-idx . ,(atomic-box-ref (.@ st step-index-box))))))))
          (if (not (string=? (router-aref snap 'phase "") "progressing"))
            '((ok . #f) (status . 409) (error . "no_active_rollout"))
            (let* ((b-url (router-aref snap 'b-url "")) (b-nid (router-aref snap 'b-nid ""))
                   (c-url (router-aref snap 'c-url "")) (c-nid (router-aref snap 'c-nid ""))
                   (steps (router-aref snap 'steps '(50 100))) (step-idx (router-aref snap 'step-idx 0))
                   (probes (probe-fn r (car (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)) (%ro-default-model-id) "" "" (.@ r admin-token)))
                   (_      (update-snap-fn r probes))
                   (b-pr   (%ro-find-probe probes b-url b-nid))
                   (c-pr   (%ro-find-probe probes c-url c-nid))
                   (ascent-step (if (and b-pr c-pr)
                                  (%ro-ascent-eval r probes
                                    (cons (router-aref b-pr 'idx -1) (router-aref c-pr 'idx -2))
                                    #f)
                                  '((rollout-admitted . #f))))
                   (healthy? (and (%ro-probe-healthy? r c-pr)
                                  (router-aref ascent-step 'rollout-admitted #f))))
              (cond
               ((or force? (not healthy?))
                (%ro-commit-rollback! r st c-url c-nid (if force? "forced_rollback" "candidate_unhealthy")))
               ((< (+ step-idx 1) (length steps))
                (let* ((nxt-idx (+ step-idx 1)) (nxt-w (list-ref steps nxt-idx))
                       (cset (%ro-set-canary-weight! r c-url c-nid nxt-w)))
                  (if (not (router-aref cset 'ok #f))
                    (%ro-commit-rollback! r st c-url c-nid "canary_step_update_failed")
                    (begin
                      (.call ClusterRolloutOrchestrator. with-lock r
                        (lambda ()
                          (atomic-box-update! (.@ st step-index-box) (lambda (c) (+ c 1)))
                          (atomic-box-set! (.@ st current-weight-box) nxt-w)
                          (atomic-box-set! (.@ st last-reason-box) "stepped")))
                      `((ok . #t) (status . 200) (action . "stepped")
                        (phase . "progressing") (step-index . ,nxt-idx) (weight-percent . ,nxt-w)
                        (status-json . ,(cluster-rollout-orchestrator-status-json r)))))))
               (else
                (let* ((drain-res (if (.ref proto 'auto-drain-baseline-on-promote)
                                    (cluster-router-drain-node! r b-url b-nid probe-fn update-snap-fn)
                                    '((ok . #t) (evacuated-count . 0)))))
                  (if (not (router-aref drain-res 'ok #f))
                    `((ok . #f) (status . 502) (error . "baseline_drain_failed")
                      (rollback . ,(%ro-commit-rollback! r st c-url c-nid "baseline_drain_failed")))
                    (let* ((ev-cnt    (router-aref drain-res 'evacuated-count 0))
                           (dereg-res (if (.ref proto 'auto-deregister-baseline-on-promote)
                                        (cluster-router-deregister-node! r b-url b-nid #f probe-fn update-snap-fn)
                                        '((ok . #f))))
                           (dereg-ok? (router-aref dereg-res 'ok #f)))
                      (%ro-set-canary-weight! r c-url c-nid 0)
                      (.call ClusterRolloutOrchestrator. with-lock r
                        (lambda ()
                          (atomic-box-set! (.@ st phase-box) "promoted")
                          (atomic-box-set! (.@ st current-weight-box) 0)
                          (atomic-box-set! (.@ st evacuated-states-box) ev-cnt)
                          (atomic-box-set! (.@ st baseline-deregistered-box) dereg-ok?)
                          (atomic-box-set! (.@ st last-reason-box) "promoted")
                          (atomic-box-update! (.@ st rollouts-promoted-box) (lambda (cur) (+ cur 1)))))
                      `((ok . #t) (status . 200) (action . "promoted")
                        (phase . "promoted") (evacuated-states . ,ev-cnt)
                        (baseline-deregistered . ,dereg-ok?) (weight-percent . 0)
                        (status-json . ,(cluster-rollout-orchestrator-status-json r)))))))))))))))

(def (cluster-rollout-orchestrator-abort! r)
  (let* ((st   (.@ r rollout-state))
         (snap (.call ClusterRolloutOrchestrator. with-lock r
                 (lambda ()
                   `((phase . ,(atomic-box-ref (.@ st phase-box))) (c-url . ,(atomic-box-ref (.@ st candidate-url-box)))
                     (c-nid . ,(atomic-box-ref (.@ st candidate-nid-box))))))))
    (if (not (string=? (router-aref snap 'phase "") "progressing"))
      '((ok . #f) (status . 409) (error . "no_active_rollout"))
      (let ((rb (%ro-commit-rollback! r st (router-aref snap 'c-url "") (router-aref snap 'c-nid "") "manual_abort")))
        `((ok . #t) (status . 200) (action . "aborted")
          (phase . "rolled_back") (reason . "manual_abort")
          (status-json . ,(router-aref rb 'status-json (make-hash-table))))))))

(def (cluster-rollout-orchestrator-stats-alist r)
  (let ((st (.@ r rollout-state)))
    `((rollout-active       . ,(if (string=? (atomic-box-ref (.@ st phase-box)) "progressing") 1 0))
      (rollout-weight       . ,(atomic-box-ref (.@ st current-weight-box)))
      (rollouts-started     . ,(atomic-box-ref (.@ st rollouts-started-box)))
      (rollouts-promoted    . ,(atomic-box-ref (.@ st rollouts-promoted-box)))
      (rollouts-rolled-back . ,(atomic-box-ref (.@ st rollouts-rolled-back-box))))))

(def (cluster-rollout-orchestrator-format-metrics r)
  (let ((st (cluster-rollout-orchestrator-stats-alist r)))
    (.call ClusterRolloutOrchestrator. format-metrics
      `(("epp_router_rollout_active"              "gauge"   ,(router-aref st 'rollout-active 0))
        ("epp_router_rollout_step_weight_percent" "gauge"   ,(router-aref st 'rollout-weight 0))
        ("epp_router_rollouts_started_total"      "counter" ,(router-aref st 'rollouts-started 0))
        ("epp_router_rollouts_promoted_total"     "counter" ,(router-aref st 'rollouts-promoted 0))
        ("epp_router_rollouts_rolled_back_total"  "counter" ,(router-aref st 'rollouts-rolled-back 0))))))

(def (cluster-rollout-orchestrator-try-http-route! r conn method path body _bearer admin? probe-fn update-snap-fn)
  (let* ((proto (atomic-box-ref (.@ (.@ r rollout-state) proto-box)))
         (resp! (lambda (code pairs) (.call ClusterRolloutOrchestrator. json-resp conn code pairs)))
         (reply-action!
           (lambda (res dflt-act dflt-err)
             (if (router-aref res 'ok #f)
               (let ((out (router-aref res 'status-json (make-hash-table))))
                 (hash-put! out "action" (router-aref res 'action dflt-act))
                 (http-write-json-response conn "200 OK" out))
               (resp! (router-aref res 'status 400)
                      `(("ok" . #f) ("error" . ,(router-aref res 'error dflt-err))))))))
    (cond
     ((and (string=? method "GET") (string=? path (.ref proto 'status-endpoint)))
      (if (not admin?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (http-write-json-response conn "200 OK" (cluster-rollout-orchestrator-status-json r)))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'start-endpoint)))
      (if (not admin?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (reply-action! (cluster-rollout-orchestrator-start! r body probe-fn update-snap-fn) "started" "rollout_start_failed"))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'step-endpoint)))
      (if (not admin?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (reply-action! (cluster-rollout-orchestrator-step! r body probe-fn update-snap-fn) "stepped" "rollout_step_failed"))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'abort-endpoint)))
      (if (not admin?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (reply-action! (cluster-rollout-orchestrator-abort! r) "aborted" "rollout_abort_failed"))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'load-endpoint)))
      (.call ClusterRolloutOrchestrator. handle-reload-http! r conn body admin?)
      #t)
     (else #f))))

(def (cluster-rollout-orchestrator-contract-admitted?
      native-only planes-disjoint ro-loaded ro-inherit iface-ro
      ov-200 bad-400 nonadm-403 crashes deadlocks
      auto-reg conc-409 auto-rb post-rb-base canary-hits stable-hits aff-pin
      step-200 prom-200 evac-cnt base-dereg post-sync post-xm-sse post-xm-bridge
      post-deltas post-done xt-404 metrics-ok rec-sys
      distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (= (c-kont-idwr-cluster-rollout-orchestrator-admitted
       (u32vector native-only planes-disjoint ro-loaded ro-inherit iface-ro
                  ov-200 bad-400 nonadm-403 crashes deadlocks
                  auto-reg conc-409 auto-rb post-rb-base canary-hits stable-hits aff-pin
                  step-200 prom-200 evac-cnt base-dereg post-sync post-xm-sse post-xm-bridge
                  post-deltas post-done xt-404 metrics-ok rec-sys
                  distinct-models reloads peak-phys peak-mtl headroom nan-inf))
     1))
