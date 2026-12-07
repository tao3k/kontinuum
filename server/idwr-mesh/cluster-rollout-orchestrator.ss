;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto
;;; Cluster-Wide Zero-Loss Rolling Upgrade Orchestrator (Canary Auto-Promotion,
;;; Health-Gate Automatic Rollback & Coordinated register -> progressive canary
;;; -> health-gate -> proactive drain -> deregister Closed Loop; Argo Rollouts
;;; + K8s Gateway API / GIE InferencePool Aligned;
;;; `server/idwr-mesh/cluster-rollout-orchestrator.ss`, `REQ-IDWR-100`,
;;; 287-Mutant / 47th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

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
        cluster-rollout-orchestrator-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain
        :tao3k/kontinuum/server/idwr-mesh/cluster-health-rebalance
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance)

(.def (ClusterRolloutOrchestrator. self)
  cache-engine: 'emmu-cache
  role:         'cluster-zero-loss-rolling-upgrade-orchestrator)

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

(.def (ClusterRolloutOrchestratorBase. self)
  schema-version:                      "1.0"
  orchestrator-id:                     "k8s-gie-rollout-orchestrator-base"
  extends:                             "kontinuum-emmu-v1"
  rollout-strategy:                    "progressive-canary-zero-loss"
  start-endpoint:                      "/admin/cluster/rollout/start"
  step-endpoint:                       "/admin/cluster/rollout/step"
  status-endpoint:                     "/admin/cluster/rollout/status"
  abort-endpoint:                      "/admin/cluster/rollout/abort"
  load-endpoint:                       "/admin/cluster/rollout/load"
  canary-steps:                        '(50 100)
  auto-register-candidate:             #t
  auto-drain-baseline-on-promote:      #t
  auto-deregister-baseline-on-promote: #t
  auto-rollback-on-unhealthy:          #t
  preserve-sticky-affinity:            #t
  forbid-concurrent-rollout:           #t
  emmu-native-only:                    #t)

(def RolloutOrchestratorProto.
  (proto-compose
    (json-proto ClusterRolloutOrchestratorContract "./protocols/cluster-rollout-orchestrator.json")
    ClusterRolloutOrchestratorBase.))

;; Six-way nested strong-typed POO Record Contract unifying ALL SIX
;; distributed control-plane protocols on `GET /v1/cluster/interface`.
(def ClusterControlPlaneInterfaceContract
  (Record
    schema-version:       [String                             default: "1.0"]
    interface-id:         [String                             default: "kontinuum-unified-cluster-interface-v1"]
    role:                 [(Exactly "cluster-router-epp")     default: "cluster-router-epp"]
    cache-engine:         [(Exactly "emmu-cache")             default: "emmu-cache"]
    emmu-native-only:     [(Exactly #t)                       default: #t]
    policy-version:       [Integer                            default: 1]
    pool-version:         [Integer                            default: 1]
    router-policy:        [ClusterRouterPolicyContract        default: ClusterRouterPolicyBase.]
    state-handoff:        [StateHandoffContract               default: StateHandoffBase.]
    cluster-membership:   [ClusterMembershipDrainContract     default: ClusterMembershipDrainBase.]
    health-rebalance:     [ClusterHealthRebalanceContract     default: ClusterHealthRebalanceBase.]
    traffic-governance:   [ClusterTrafficGovernanceContract   default: ClusterTrafficGovernanceBase.]
    rollout-orchestrator: [ClusterRolloutOrchestratorContract default: ClusterRolloutOrchestratorBase.]))

(.def (ClusterControlPlaneInterfaceBase. self)
  schema-version:       "1.0"
  interface-id:         "kontinuum-unified-cluster-interface-v1"
  role:                 "cluster-router-epp"
  cache-engine:         "emmu-cache"
  emmu-native-only:     #t
  policy-version:       1
  pool-version:         1
  router-policy:        ClusterRouterPolicyBase.
  state-handoff:        StateHandoffBase.
  cluster-membership:   ClusterMembershipDrainBase.
  health-rebalance:     ClusterHealthRebalanceBase.
  traffic-governance:   ClusterTrafficGovernanceBase.
  rollout-orchestrator: ClusterRolloutOrchestratorBase.)

;; Strong-typed POO Record Contracts for HTTP admin rollout requests.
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

(.def (RolloutStartRequestBase. self)
  baseline_url:      ""
  baseline-url:      ""
  baseline_node_id:  ""
  baseline-node-id:  ""
  candidate_url:     ""
  candidate-url:     ""
  candidate_node_id: ""
  candidate-node-id: ""
  steps:             '())

(def RolloutStepRequestContract
  (Record
    force_rollback: [Bool default: #f]
    force-rollback: [Bool default: #f]))

(.def (RolloutStepRequestBase. self)
  force_rollback: #f
  force-rollback: #f)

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

(def (%validate-rollout-proto-bounds! p)
  (%validate-canary-steps! (.ref p 'canary-steps))
  p)

(def (cluster-rollout-orchestrator-proto-default)
  (%validate-rollout-proto-bounds! RolloutOrchestratorProto.))

(def (cluster-rollout-orchestrator-proto-load-file path (base (cluster-rollout-orchestrator-proto-default)))
  (let* ((dir   (path-directory path))
         (fname (path-strip-directory path))
         (layer (json-proto-at ClusterRolloutOrchestratorContract fname (if (string=? dir "") "." dir))))
    (%validate-rollout-proto-bounds! (proto-compose layer base))))

(def (cluster-rollout-orchestrator-proto-load-datum datum (base (cluster-rollout-orchestrator-proto-default))
                                                    source: (src "inline"))
  (%validate-rollout-proto-bounds!
    (proto-compose (json-proto-datum ClusterRolloutOrchestratorContract datum source: src) base)))

(def (cluster-rollout-orchestrator-proto->json p)
  (list->hash-table
    `(("schema-version"                      . ,(.ref p 'schema-version))
      ("orchestrator-id"                     . ,(.ref p 'orchestrator-id))
      ("extends"                             . ,(.ref p 'extends))
      ("rollout-strategy"                    . ,(.ref p 'rollout-strategy))
      ("start-endpoint"                      . ,(.ref p 'start-endpoint))
      ("step-endpoint"                       . ,(.ref p 'step-endpoint))
      ("status-endpoint"                     . ,(.ref p 'status-endpoint))
      ("abort-endpoint"                      . ,(.ref p 'abort-endpoint))
      ("load-endpoint"                       . ,(.ref p 'load-endpoint))
      ("canary-steps"                        . ,(.ref p 'canary-steps))
      ("auto-register-candidate"             . ,(.ref p 'auto-register-candidate))
      ("auto-drain-baseline-on-promote"      . ,(.ref p 'auto-drain-baseline-on-promote))
      ("auto-deregister-baseline-on-promote" . ,(.ref p 'auto-deregister-baseline-on-promote))
      ("auto-rollback-on-unhealthy"          . ,(.ref p 'auto-rollback-on-unhealthy))
      ("preserve-sticky-affinity"            . ,(.ref p 'preserve-sticky-affinity))
      ("forbid-concurrent-rollout"           . ,(.ref p 'forbid-concurrent-rollout))
      ("emmu-native-only"                    . ,(.ref p 'emmu-native-only)))))

(def (cluster-rollout-orchestrator-unified-interface-json
       policy hproto mproto hrproto tgproto roproto policy-ver pool-ver backend-proto)
  (let* ((composed
           (proto-compose
             (.o policy-version:       policy-ver
                 pool-version:         pool-ver
                 router-policy:        policy
                 state-handoff:        hproto
                 cluster-membership:   mproto
                 health-rebalance:     hrproto
                 traffic-governance:   tgproto
                 rollout-orchestrator: roproto)
             ClusterControlPlaneInterfaceBase.))
         (out (proto->json-hash ClusterControlPlaneInterfaceContract composed)))
    (hash-put! out "ok" #t)
    (when (hash-table? backend-proto)
      (hash-put! out "serving_protocols" backend-proto))
    (hash-put! out "endpoints"
      (list->hash-table
        `(("responses"               . "/v1/responses")
          ("protocols"               . "/v1/protocols")
          ("cluster_interface"       . ,(.ref hproto 'interface-endpoint))
          ("cluster_policy"          . "/v1/cluster/policy")
          ("cache_affinity"          . ,(.ref policy 'probe-endpoint))
          ("state_export"            . ,(.ref hproto 'export-endpoint))
          ("state_import"            . ,(.ref hproto 'import-endpoint))
          ("state_evict"             . ,(.ref hrproto 'evict-endpoint))
          ("state_inventory"         . ,(.ref mproto 'inventory-endpoint))
          ("state_handoff_load"      . "/admin/cluster/state-handoff/load")
          ("nodes_register"          . ,(.ref mproto 'register-endpoint))
          ("nodes_drain"             . ,(.ref mproto 'drain-endpoint))
          ("nodes_deregister"        . ,(.ref mproto 'deregister-endpoint))
          ("membership_load"         . "/admin/cluster/membership/load")
          ("health_sweep"            . ,(.ref hrproto 'sweep-endpoint))
          ("rebalance"               . ,(.ref hrproto 'rebalance-endpoint))
          ("health_rebalance_load"   . ,(.ref hrproto 'watch-load-endpoint))
          ("traffic_canary"          . ,(.ref tgproto 'canary-endpoint))
          ("traffic_fairness"        . ,(.ref tgproto 'fairness-endpoint))
          ("traffic_governance_load" . ,(.ref tgproto 'governance-load-endpoint))
          ("rollout_start"           . ,(.ref roproto 'start-endpoint))
          ("rollout_step"            . ,(.ref roproto 'step-endpoint))
          ("rollout_status"          . ,(.ref roproto 'status-endpoint))
          ("rollout_abort"           . ,(.ref roproto 'abort-endpoint))
          ("rollout_load"            . ,(.ref roproto 'load-endpoint))
          ("metrics"                 . "/metrics"))))
    out))

(def (cluster-rollout-orchestrator-handle-interface! r conn bearer)
  (let* ((policy  (unbox (.@ r policy-box)))
         (hproto  (unbox (.@ r handoff-proto-box)))
         (mproto  (unbox (.@ r membership-proto-box)))
         (hrproto (unbox (.@ (.@ r health-rebalance-state) proto-box)))
         (tgproto (unbox (.@ (.@ r traffic-gov-state) proto-box)))
         (roproto (unbox (.@ (.@ r rollout-state) proto-box)))
         (ver     (unbox (.@ r policy-version-box)))
         (pver    (unbox (.@ r pool-version-box)))
         (bproto  (let lp ((xs (cluster-router-backends r)))
                    (if (null? xs) #f
                      (let ((res (router-backend-http-request (car xs) "GET" "/v1/protocols" ""
                                                              (or bearer (.@ r admin-token)))))
                        (if (and (router-aref res 'ok #f) (= (router-aref res 'status 502) 200))
                          (http-json-parse (router-aref res 'body ""))
                          (lp (cdr xs))))))))
    (http-write-json-response conn "200 OK"
      (cluster-rollout-orchestrator-unified-interface-json
        policy hproto mproto hrproto tgproto roproto ver pver bproto))))

(def (make-cluster-rollout-orchestrator-state)
  (let ((def-proto (cluster-rollout-orchestrator-proto-default)))
    (.o proto-box:                 (box def-proto)
        seq-box:                   (box 0)
        phase-box:                 (box "idle")
        rollout-id-box:            (box "")
        baseline-url-box:          (box "")
        baseline-nid-box:          (box "")
        baseline-idx-box:          (box -1)
        candidate-url-box:         (box "")
        candidate-nid-box:         (box "")
        candidate-idx-box:         (box -1)
        steps-box:                 (box (.ref def-proto 'canary-steps))
        step-index-box:            (box -1)
        current-weight-box:        (box 0)
        auto-registered-box:       (box #f)
        evacuated-states-box:      (box 0)
        baseline-deregistered-box: (box #f)
        last-reason-box:           (box "idle")
        rollouts-started-box:      (box 0)
        rollouts-promoted-box:     (box 0)
        rollouts-rolled-back-box:  (box 0))))

(def (%ro-with-lock r thunk)
  (let ((mtx (.@ r mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      thunk
      (lambda () (mutex-unlock! mtx)))))

(def (%ro-nonempty a b)
  (if (and (string? a) (> (string-length a) 0)) a b))

(def (%ro-url-registered? r url)
  (and (string? url) (> (string-length url) 0)
       (let lp ((xs (cluster-router-backends r)))
         (cond ((null? xs) #f)
               ((string=? (router-aref (car xs) 'url "") url) #t)
               (else (lp (cdr xs)))))))

(def (%ro-find-probe probes target-url target-nid)
  (let lp ((xs probes))
    (if (null? xs) #f
      (let* ((pr  (car xs))
             (b   (router-aref pr 'backend #f))
             (url (router-aref b 'url ""))
             (nid (router-aref pr 'node-id "")))
        (if (or (and (> (string-length target-url) 0) (string=? url target-url))
                (and (> (string-length target-nid) 0) (string=? nid target-nid)))
          pr
          (lp (cdr xs)))))))

(def (%ro-set-canary-weight! r cand-url cand-nid weight)
  (let ((payload (http-json-encode
                   (list->hash-table
                     `(("canary_url"     . ,cand-url)
                       ("canary_node_id" . ,cand-nid)
                       ("weight_percent" . ,weight))))))
    (cluster-traffic-governance-set-canary! r payload)))

(def (%ro-probe-healthy? r pr)
  (and pr
       (router-aref pr 'healthy #f)
       (not (router-aref pr 'sleeping #f))
       (not (cluster-router-backend-quarantined? r (router-aref pr 'idx -1)))))

(def (cluster-rollout-orchestrator-status-json r)
  (let ((st (.@ r rollout-state)))
    (%ro-with-lock r
      (lambda ()
        (list->hash-table
          `(("ok"                     . #t)
            ("cache_engine"           . "emmu-cache")
            ("phase"                  . ,(unbox (.@ st phase-box)))
            ("rollout_id"             . ,(unbox (.@ st rollout-id-box)))
            ("baseline_url"           . ,(unbox (.@ st baseline-url-box)))
            ("baseline_node_id"       . ,(unbox (.@ st baseline-nid-box)))
            ("candidate_url"          . ,(unbox (.@ st candidate-url-box)))
            ("candidate_node_id"      . ,(unbox (.@ st candidate-nid-box)))
            ("canary_steps"           . ,(unbox (.@ st steps-box)))
            ("step_index"             . ,(unbox (.@ st step-index-box)))
            ("current_weight_percent" . ,(unbox (.@ st current-weight-box)))
            ("auto_registered"        . ,(unbox (.@ st auto-registered-box)))
            ("evacuated_states"       . ,(unbox (.@ st evacuated-states-box)))
            ("baseline_deregistered"  . ,(unbox (.@ st baseline-deregistered-box)))
            ("last_reason"            . ,(unbox (.@ st last-reason-box)))
            ("pool_version"           . ,(unbox (.@ r pool-version-box)))
            ("rollouts_started"       . ,(unbox (.@ st rollouts-started-box)))
            ("rollouts_promoted"      . ,(unbox (.@ st rollouts-promoted-box)))
            ("rollouts_rolled_back"   . ,(unbox (.@ st rollouts-rolled-back-box)))))))))

(def (cluster-rollout-orchestrator-start! r body probe-fn update-snap-fn)
  (let* ((st    (.@ r rollout-state))
         (proto (unbox (.@ st proto-box))))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((raw     (http-json-parse body))
               (req     (proto-compose (json-proto-datum RolloutStartRequestContract raw source: "admin-rollout-start")
                                       RolloutStartRequestBase.))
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
          (let ((busy? (%ro-with-lock r
                         (lambda ()
                           (and (.ref proto 'forbid-concurrent-rollout)
                                (string=? (unbox (.@ st phase-box)) "progressing"))))))
            (if busy?
              '((ok . #f) (status . 409) (error . "concurrent_rollout_in_progress"))
              (let* ((need-reg? (and (.ref proto 'auto-register-candidate)
                                     (> (string-length c-url) 0)
                                     (not (%ro-url-registered? r c-url))))
                     (reg-res   (if need-reg? (cluster-router-register-node! r c-url) '((ok . #t)))))
                (if (not (router-aref reg-res 'ok #f))
                  `((ok . #f) (status . 400)
                    (error . ,(router-aref reg-res 'error "candidate_auto_register_failed")))
                  (let* ((policy  (unbox (.@ r policy-box)))
                         (adm-tok (.@ r admin-token))
                         (probes  (probe-fn r policy "qwen4-35b-a3b" "" "" adm-tok))
                         (_       (update-snap-fn r probes))
                         (b-pr    (%ro-find-probe probes b-url b-nid))
                         (c-pr    (%ro-find-probe probes c-url c-nid)))
                    (cond
                     ((not b-pr) '((ok . #f) (status . 404) (error . "baseline_node_not_found")))
                     ((not c-pr) '((ok . #f) (status . 404) (error . "candidate_node_not_found")))
                     ((= (router-aref b-pr 'idx -1) (router-aref c-pr 'idx -2))
                      '((ok . #f) (status . 400) (error . "baseline_and_candidate_must_differ")))
                     ((not (%ro-probe-healthy? r c-pr))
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
                          `((ok . #f) (status . 400)
                            (error . ,(router-aref cset 'error "canary_init_failed")))
                          (let ((rid (%ro-with-lock r
                                       (lambda ()
                                         (let* ((seq (+ (unbox (.@ st seq-box)) 1))
                                                (id  (string-append "rollout-" (number->string seq))))
                                           (set-box! (.@ st seq-box) seq)
                                           (set-box! (.@ st phase-box) "progressing")
                                           (set-box! (.@ st rollout-id-box) id)
                                           (set-box! (.@ st baseline-url-box) res-b-url)
                                           (set-box! (.@ st baseline-nid-box) res-b-nid)
                                           (set-box! (.@ st baseline-idx-box) res-b-idx)
                                           (set-box! (.@ st candidate-url-box) res-c-url)
                                           (set-box! (.@ st candidate-nid-box) res-c-nid)
                                           (set-box! (.@ st candidate-idx-box) res-c-idx)
                                           (set-box! (.@ st steps-box) steps)
                                           (set-box! (.@ st step-index-box) 0)
                                           (set-box! (.@ st current-weight-box) w0)
                                           (set-box! (.@ st auto-registered-box) need-reg?)
                                           (set-box! (.@ st evacuated-states-box) 0)
                                           (set-box! (.@ st baseline-deregistered-box) #f)
                                           (set-box! (.@ st last-reason-box) "started")
                                           (set-box! (.@ st rollouts-started-box)
                                                     (+ (unbox (.@ st rollouts-started-box)) 1))
                                           id)))))
                            `((ok . #t) (status . 200) (action . "started")
                              (rollout-id . ,rid) (auto-registered . ,need-reg?)
                              (step-index . 0) (weight-percent . ,w0)
                              (status-json . ,(cluster-rollout-orchestrator-status-json r))))))))))))))))))

(def (%ro-commit-rollback! r st cand-url cand-nid reason)
  (%ro-set-canary-weight! r cand-url cand-nid 0)
  (%ro-with-lock r
    (lambda ()
      (set-box! (.@ st phase-box) "rolled_back")
      (set-box! (.@ st current-weight-box) 0)
      (set-box! (.@ st last-reason-box) reason)
      (set-box! (.@ st rollouts-rolled-back-box)
                (+ (unbox (.@ st rollouts-rolled-back-box)) 1))))
  `((ok . #t) (status . 200) (action . "auto_rolled_back")
    (phase . "rolled_back") (reason . ,reason) (weight-percent . 0)
    (status-json . ,(cluster-rollout-orchestrator-status-json r))))

(def (cluster-rollout-orchestrator-step! r body probe-fn update-snap-fn)
  (let* ((st    (.@ r rollout-state))
         (proto (unbox (.@ st proto-box))))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((trimmed (if (and (string? body) (> (string-length body) 0)) body "{}"))
               (raw     (http-json-parse trimmed))
               (req     (proto-compose (json-proto-datum RolloutStepRequestContract raw source: "admin-rollout-step")
                                       RolloutStepRequestBase.))
               (force?  (or (.ref req 'force_rollback) (.ref req 'force-rollback)))
               (snap    (%ro-with-lock r
                          (lambda ()
                            `((phase    . ,(unbox (.@ st phase-box)))
                              (b-url    . ,(unbox (.@ st baseline-url-box)))
                              (b-nid    . ,(unbox (.@ st baseline-nid-box)))
                              (c-url    . ,(unbox (.@ st candidate-url-box)))
                              (c-nid    . ,(unbox (.@ st candidate-nid-box)))
                              (steps    . ,(unbox (.@ st steps-box)))
                              (step-idx . ,(unbox (.@ st step-index-box))))))))
          (if (not (string=? (router-aref snap 'phase "") "progressing"))
            '((ok . #f) (status . 409) (error . "no_active_rollout"))
            (let* ((b-url    (router-aref snap 'b-url ""))
                   (b-nid    (router-aref snap 'b-nid ""))
                   (c-url    (router-aref snap 'c-url ""))
                   (c-nid    (router-aref snap 'c-nid ""))
                   (steps    (router-aref snap 'steps '(50 100)))
                   (step-idx (router-aref snap 'step-idx 0))
                   (policy   (unbox (.@ r policy-box)))
                   (adm-tok  (.@ r admin-token))
                   (probes   (probe-fn r policy "qwen4-35b-a3b" "" "" adm-tok))
                   (_        (update-snap-fn r probes))
                   (c-pr     (%ro-find-probe probes c-url c-nid))
                   (healthy? (%ro-probe-healthy? r c-pr)))
              (cond
               ((or force? (not healthy?))
                (%ro-commit-rollback! r st c-url c-nid
                  (if force? "forced_rollback" "candidate_unhealthy")))
               ((< (+ step-idx 1) (length steps))
                (let* ((nxt-idx (+ step-idx 1))
                       (nxt-w   (list-ref steps nxt-idx))
                       (cset    (%ro-set-canary-weight! r c-url c-nid nxt-w)))
                  (if (not (router-aref cset 'ok #f))
                    (%ro-commit-rollback! r st c-url c-nid "canary_step_update_failed")
                    (begin
                      (%ro-with-lock r
                        (lambda ()
                          (set-box! (.@ st step-index-box) nxt-idx)
                          (set-box! (.@ st current-weight-box) nxt-w)
                          (set-box! (.@ st last-reason-box) "stepped")))
                      `((ok . #t) (status . 200) (action . "stepped")
                        (phase . "progressing") (step-index . ,nxt-idx) (weight-percent . ,nxt-w)
                        (status-json . ,(cluster-rollout-orchestrator-status-json r)))))))
               (else
                ;; Final zero-loss promotion: evacuate & drain baseline -> deregister baseline -> clear canary.
                (let* ((drain-res (if (.ref proto 'auto-drain-baseline-on-promote)
                                    (cluster-router-drain-node! r b-url b-nid probe-fn update-snap-fn)
                                    '((ok . #t) (evacuated-count . 0)))))
                  (if (not (router-aref drain-res 'ok #f))
                    (let ((rb (%ro-commit-rollback! r st c-url c-nid "baseline_drain_failed")))
                      `((ok . #f) (status . 502) (error . "baseline_drain_failed")
                        (rollback . ,rb)))
                    (let* ((ev-cnt    (router-aref drain-res 'evacuated-count 0))
                           (dereg-res (if (.ref proto 'auto-deregister-baseline-on-promote)
                                        (cluster-router-deregister-node! r b-url b-nid #f probe-fn update-snap-fn)
                                        '((ok . #f))))
                           (dereg-ok? (router-aref dereg-res 'ok #f)))
                      (%ro-set-canary-weight! r c-url c-nid 0)
                      (%ro-with-lock r
                        (lambda ()
                          (set-box! (.@ st phase-box) "promoted")
                          (set-box! (.@ st current-weight-box) 0)
                          (set-box! (.@ st evacuated-states-box) ev-cnt)
                          (set-box! (.@ st baseline-deregistered-box) dereg-ok?)
                          (set-box! (.@ st last-reason-box) "promoted")
                          (set-box! (.@ st rollouts-promoted-box)
                                    (+ (unbox (.@ st rollouts-promoted-box)) 1))))
                      `((ok . #t) (status . 200) (action . "promoted")
                        (phase . "promoted") (evacuated-states . ,ev-cnt)
                        (baseline-deregistered . ,dereg-ok?) (weight-percent . 0)
                        (status-json . ,(cluster-rollout-orchestrator-status-json r)))))))))))))))

(def (cluster-rollout-orchestrator-abort! r)
  (let* ((st   (.@ r rollout-state))
         (snap (%ro-with-lock r
                 (lambda ()
                   `((phase . ,(unbox (.@ st phase-box)))
                     (c-url . ,(unbox (.@ st candidate-url-box)))
                     (c-nid . ,(unbox (.@ st candidate-nid-box))))))))
    (if (not (string=? (router-aref snap 'phase "") "progressing"))
      '((ok . #f) (status . 409) (error . "no_active_rollout"))
      (let ((rb (%ro-commit-rollback! r st (router-aref snap 'c-url "") (router-aref snap 'c-nid "") "manual_abort")))
        `((ok . #t) (status . 200) (action . "aborted")
          (phase . "rolled_back") (reason . "manual_abort")
          (status-json . ,(router-aref rb 'status-json (make-hash-table))))))))

(def (cluster-rollout-orchestrator-reload-proto! r path: (p #f) datum: (d #f))
  (let ((st (.@ r rollout-state)))
    (%ro-with-lock r
      (lambda ()
        (with-exception-catcher
          (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
          (lambda ()
            (let* ((base (unbox (.@ st proto-box)))
                   (nxt  (cond
                          ((and (string? p) (> (string-length p) 0))
                           (cluster-rollout-orchestrator-proto-load-file p base))
                          ((hash-table? d)
                           (cluster-rollout-orchestrator-proto-load-datum d base source: "admin-http"))
                          (else (error "missing_path_or_spec")))))
              (set-box! (.@ st proto-box) nxt)
              `((ok . #t) (status . 200)
                (orchestrator-id . ,(.ref nxt 'orchestrator-id))
                (proto-json . ,(cluster-rollout-orchestrator-proto->json nxt))))))))))

(def (cluster-rollout-orchestrator-stats-alist r)
  (let ((st (.@ r rollout-state)))
    `((rollout-active     . ,(if (string=? (unbox (.@ st phase-box)) "progressing") 1 0))
      (rollout-weight     . ,(unbox (.@ st current-weight-box)))
      (rollouts-started   . ,(unbox (.@ st rollouts-started-box)))
      (rollouts-promoted  . ,(unbox (.@ st rollouts-promoted-box)))
      (rollouts-rolled-back . ,(unbox (.@ st rollouts-rolled-back-box))))))

(def (cluster-rollout-orchestrator-format-metrics r)
  (let* ((st (cluster-rollout-orchestrator-stats-alist r))
         (g  (lambda (k) (number->string (router-aref st k 0)))))
    (string-append
      "# TYPE epp_router_rollout_active gauge\n"
      "epp_router_rollout_active " (g 'rollout-active) "\n"
      "# TYPE epp_router_rollout_step_weight_percent gauge\n"
      "epp_router_rollout_step_weight_percent " (g 'rollout-weight) "\n"
      "# TYPE epp_router_rollouts_started_total counter\n"
      "epp_router_rollouts_started_total " (g 'rollouts-started) "\n"
      "# TYPE epp_router_rollouts_promoted_total counter\n"
      "epp_router_rollouts_promoted_total " (g 'rollouts-promoted) "\n"
      "# TYPE epp_router_rollouts_rolled_back_total counter\n"
      "epp_router_rollouts_rolled_back_total " (g 'rollouts-rolled-back) "\n")))

(def (%ro-http-status-line code)
  (cond ((= code 200) "200 OK")
        ((= code 400) "400 Bad Request")
        ((= code 403) "403 Forbidden")
        ((= code 404) "404 Not Found")
        ((= code 409) "409 Conflict")
        (else "502 Bad Gateway")))

(def (cluster-rollout-orchestrator-try-http-route! r conn method path body bearer admin? probe-fn update-snap-fn)
  (let* ((st        (.@ r rollout-state))
         (proto     (unbox (.@ st proto-box)))
         (ep-start  (.ref proto 'start-endpoint))
         (ep-step   (.ref proto 'step-endpoint))
         (ep-status (.ref proto 'status-endpoint))
         (ep-abort  (.ref proto 'abort-endpoint))
         (ep-load   (.ref proto 'load-endpoint)))
    (cond
     ((and (string=? method "GET") (string=? path ep-status))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (http-write-json-response conn "200 OK" (cluster-rollout-orchestrator-status-json r)))
      #t)
     ((and (string=? method "POST") (string=? path ep-start))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-rollout-orchestrator-start! r body probe-fn update-snap-fn)))
          (if (router-aref res 'ok #f)
            (let ((out (router-aref res 'status-json (make-hash-table))))
              (hash-put! out "action" (router-aref res 'action "started"))
              (http-write-json-response conn "200 OK" out))
            (http-write-json-response conn (%ro-http-status-line (router-aref res 'status 400))
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "rollout_start_failed"))))))))
      #t)
     ((and (string=? method "POST") (string=? path ep-step))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-rollout-orchestrator-step! r body probe-fn update-snap-fn)))
          (if (router-aref res 'ok #f)
            (let ((out (router-aref res 'status-json (make-hash-table))))
              (hash-put! out "action" (router-aref res 'action "stepped"))
              (http-write-json-response conn "200 OK" out))
            (http-write-json-response conn (%ro-http-status-line (router-aref res 'status 400))
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "rollout_step_failed"))))))))
      #t)
     ((and (string=? method "POST") (string=? path ep-abort))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-rollout-orchestrator-abort! r)))
          (if (router-aref res 'ok #f)
            (let ((out (router-aref res 'status-json (make-hash-table))))
              (hash-put! out "action" (router-aref res 'action "aborted"))
              (http-write-json-response conn "200 OK" out))
            (http-write-json-response conn (%ro-http-status-line (router-aref res 'status 409))
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "rollout_abort_failed"))))))))
      #t)
     ((and (string=? method "POST") (string=? path ep-load))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let* ((obj  (http-json-parse body))
               (p    (http-json-extract-str obj "path" ""))
               (spec (hash-get obj "spec"))
               (res  (cond
                      ((> (string-length p) 0) (cluster-rollout-orchestrator-reload-proto! r path: p))
                      ((hash-table? spec)      (cluster-rollout-orchestrator-reload-proto! r datum: spec))
                      (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
          (if (router-aref res 'ok #f)
            (http-write-json-response conn "200 OK"
              (list->hash-table
                `(("ok"                   . #t)
                  ("cache_engine"         . "emmu-cache")
                  ("orchestrator_id"      . ,(router-aref res 'orchestrator-id ""))
                  ("rollout_orchestrator" . ,(router-aref res 'proto-json (make-hash-table))))))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_rollout_proto"))))))))
      #t)
     (else #f))))

(def (cluster-rollout-orchestrator-contract-admitted?
      native-only planes-disjoint ro-loaded ro-inherit iface-ro
      ov-200 bad-400 nonadm-403 crashes deadlocks
      auto-reg conc-409 auto-rb post-rb-base canary-hits stable-hits aff-pin
      step-200 prom-200 evac-cnt base-dereg post-sync post-xm-sse post-xm-bridge
      post-deltas post-done xt-404 metrics-ok rec-sys
      distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint ro-loaded ro-inherit iface-ro
                      ov-200 bad-400 nonadm-403 crashes deadlocks
                      auto-reg conc-409 auto-rb post-rb-base canary-hits stable-hits aff-pin
                      step-200 prom-200 evac-cnt base-dereg post-sync post-xm-sse post-xm-bridge
                      post-deltas post-done xt-404 metrics-ok rec-sys
                      distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-rollout-orchestrator-admitted v) 1)))
