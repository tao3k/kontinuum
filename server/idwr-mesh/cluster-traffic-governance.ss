;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto
;;; Cluster-Wide Priority / Fairness Admission Control & Weighted Canary
;;; Traffic Splitting (K8s Gateway API HTTPRoute Canary + GIE
;;; InferenceObjective Priority + Per-Tenant Cluster Token-Bucket Fairness
;;; Aligned; `server/idwr-mesh/cluster-traffic-governance.ss`, `REQ-IDWR-99`,
;;; 284-Mutant / 46th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export ClusterTrafficGovernanceContract
        ClusterTrafficGovernanceBase.
        TrafficGovernanceProto.
        ClusterGovernanceInterfaceContract
        ClusterGovernanceInterfaceBase.
        CanarySplitRequestContract
        FairnessPolicyRequestContract
        ClusterTrafficGovernance.
        make-cluster-traffic-governance-state
        cluster-traffic-governance-proto-default
        cluster-traffic-governance-proto-load-file
        cluster-traffic-governance-proto-load-datum
        cluster-traffic-governance-proto->json
        cluster-traffic-governance-unified-interface-json
        cluster-traffic-governance-handle-interface!
        cluster-traffic-governance-enter-inflight!
        cluster-traffic-governance-leave-inflight!
        cluster-traffic-governance-admit-request!
        cluster-traffic-governance-apply-canary!
        cluster-traffic-governance-set-canary!
        cluster-traffic-governance-set-fairness!
        cluster-traffic-governance-reload-proto!
        cluster-traffic-governance-stats-alist
        cluster-traffic-governance-format-metrics
        cluster-traffic-governance-try-http-route!
        cluster-traffic-governance-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain
        :tao3k/kontinuum/server/idwr-mesh/cluster-health-rebalance)

(.def (ClusterTrafficGovernance. self)
  cache-engine: 'emmu-cache
  role:         'cluster-traffic-fairness-priority-and-canary-governance)

(def TrafficSplitModeType
  (Union (Exactly "weighted-canary-affinity")
         (Exactly "strict-priority-fair")))

(def ClusterTrafficGovernanceContract
  (Record
    schema-version:                       [String               default: "1.0"]
    governance-id:                        [String               default: "k8s-gie-traffic-fairness-canary-v1"]
    extends:                              [String               default: "kontinuum-emmu-v1"]
    traffic-split-mode:                   [TrafficSplitModeType default: "weighted-canary-affinity"]
    canary-endpoint:                      [String               default: "/admin/cluster/traffic/canary"]
    fairness-endpoint:                    [String               default: "/admin/cluster/traffic/fairness"]
    governance-load-endpoint:             [String               default: "/admin/cluster/traffic/load"]
    canary-header:                        [String               default: "X-Router-Traffic-Lane"]
    priority-header:                      [String               default: "X-Inference-Priority"]
    load-shed-header:                     [String               default: "X-Router-Load-Shed"]
    sheddable-max-cluster-inflight:       [Integer              default: 8]
    tenant-cluster-max-rpm:               [Integer              default: 6000]
    tenant-cluster-burst:                 [Integer              default: 100]
    canary-weight-percent:                [Integer              default: 0]
    preserve-sticky-affinity-over-canary: [(Exactly #t)         default: #t]
    forbid-shed-critical:                 [(Exactly #t)         default: #t]
    emmu-native-only:                     [(Exactly #t)         default: #t]))

(.def (ClusterTrafficGovernanceBase. self)
  schema-version:                       "1.0"
  governance-id:                        "k8s-gie-traffic-fairness-canary-base"
  extends:                              "kontinuum-emmu-v1"
  traffic-split-mode:                   "weighted-canary-affinity"
  canary-endpoint:                      "/admin/cluster/traffic/canary"
  fairness-endpoint:                    "/admin/cluster/traffic/fairness"
  governance-load-endpoint:             "/admin/cluster/traffic/load"
  canary-header:                        "X-Router-Traffic-Lane"
  priority-header:                      "X-Inference-Priority"
  load-shed-header:                     "X-Router-Load-Shed"
  sheddable-max-cluster-inflight:       8
  tenant-cluster-max-rpm:               6000
  tenant-cluster-burst:                 100
  canary-weight-percent:                0
  preserve-sticky-affinity-over-canary: #t
  forbid-shed-critical:                 #t
  emmu-native-only:                     #t)

(def TrafficGovernanceProto.
  (proto-compose
    (json-proto ClusterTrafficGovernanceContract "./protocols/cluster-traffic-governance.json")
    ClusterTrafficGovernanceBase.))

;; Five-way nested strong-typed POO Record Contract unifying ALL FIVE
;; distributed control-plane protocols on `GET /v1/cluster/interface`.
(def ClusterGovernanceInterfaceContract
  (Record
    schema-version:     [String                           default: "1.0"]
    interface-id:       [String                           default: "kontinuum-unified-cluster-interface-v1"]
    role:               [(Exactly "cluster-router-epp")   default: "cluster-router-epp"]
    cache-engine:       [(Exactly "emmu-cache")           default: "emmu-cache"]
    emmu-native-only:   [(Exactly #t)                     default: #t]
    policy-version:     [Integer                          default: 1]
    pool-version:       [Integer                          default: 1]
    router-policy:      [ClusterRouterPolicyContract      default: ClusterRouterPolicyBase.]
    state-handoff:      [StateHandoffContract             default: StateHandoffBase.]
    cluster-membership: [ClusterMembershipDrainContract   default: ClusterMembershipDrainBase.]
    health-rebalance:   [ClusterHealthRebalanceContract   default: ClusterHealthRebalanceBase.]
    traffic-governance: [ClusterTrafficGovernanceContract default: ClusterTrafficGovernanceBase.]))

(.def (ClusterGovernanceInterfaceBase. self)
  schema-version:     "1.0"
  interface-id:       "kontinuum-unified-cluster-interface-v1"
  role:               "cluster-router-epp"
  cache-engine:       "emmu-cache"
  emmu-native-only:   #t
  policy-version:     1
  pool-version:       1
  router-policy:      ClusterRouterPolicyBase.
  state-handoff:      StateHandoffBase.
  cluster-membership: ClusterMembershipDrainBase.
  health-rebalance:   ClusterHealthRebalanceBase.
  traffic-governance: ClusterTrafficGovernanceBase.)

;; Strong-typed POO Record Contracts for HTTP admin control-plane payloads.
(def CanarySplitRequestContract
  (Record
    canary_node_id: [String  default: ""]
    canary-node-id: [String  default: ""]
    canary_url:     [String  default: ""]
    canary-url:     [String  default: ""]
    weight_percent: [Integer default: -1]
    weight-percent: [Integer default: -1]))

(.def (CanarySplitRequestBase. self)
  canary_node_id: ""
  canary-node-id: ""
  canary_url:     ""
  canary-url:     ""
  weight_percent: -1
  weight-percent: -1)

(def FairnessPolicyRequestContract
  (Record
    sheddable_max_cluster_inflight: [Integer default: -1]
    sheddable-max-cluster-inflight: [Integer default: -1]
    tenant_cluster_max_rpm:         [Integer default: -1]
    tenant-cluster-max-rpm:         [Integer default: -1]
    tenant_cluster_burst:           [Integer default: -1]
    tenant-cluster-burst:           [Integer default: -1]
    reset_buckets:                  [Bool    default: #f]
    reset-buckets:                  [Bool    default: #f]))

(.def (FairnessPolicyRequestBase. self)
  sheddable_max_cluster_inflight: -1
  sheddable-max-cluster-inflight: -1
  tenant_cluster_max_rpm:         -1
  tenant-cluster-max-rpm:         -1
  tenant_cluster_burst:           -1
  tenant-cluster-burst:           -1
  reset_buckets:                  #f
  reset-buckets:                  #f)

(def (%validate-traffic-governance-bounds! p)
  (let ((w   (.ref p 'canary-weight-percent))
        (smi (.ref p 'sheddable-max-cluster-inflight))
        (rpm (.ref p 'tenant-cluster-max-rpm))
        (bst (.ref p 'tenant-cluster-burst)))
    (unless (and (integer? w) (>= w 0) (<= w 100))
      (error "cluster-traffic-governance: canary-weight-percent must be in [0, 100]" w))
    (unless (and (integer? smi) (>= smi 0) (<= smi 1024))
      (error "cluster-traffic-governance: sheddable-max-cluster-inflight must be in [0, 1024]" smi))
    (unless (and (integer? rpm) (>= rpm 1) (<= rpm 1000000))
      (error "cluster-traffic-governance: tenant-cluster-max-rpm must be in [1, 1000000]" rpm))
    (unless (and (integer? bst) (>= bst 1) (<= bst 10000))
      (error "cluster-traffic-governance: tenant-cluster-burst must be in [1, 10000]" bst))
    p))

(def (cluster-traffic-governance-proto-default)
  (%validate-traffic-governance-bounds! TrafficGovernanceProto.))

(def (cluster-traffic-governance-proto-load-file path (base (cluster-traffic-governance-proto-default)))
  (let* ((dir   (path-directory path))
         (fname (path-strip-directory path))
         (layer (json-proto-at ClusterTrafficGovernanceContract fname (if (string=? dir "") "." dir))))
    (%validate-traffic-governance-bounds! (proto-compose layer base))))

(def (cluster-traffic-governance-proto-load-datum datum (base (cluster-traffic-governance-proto-default))
                                                 source: (src "inline"))
  (%validate-traffic-governance-bounds!
    (proto-compose (json-proto-datum ClusterTrafficGovernanceContract datum source: src) base)))

(def (cluster-traffic-governance-proto->json p)
  (list->hash-table
    `(("schema-version"                       . ,(.ref p 'schema-version))
      ("governance-id"                        . ,(.ref p 'governance-id))
      ("extends"                              . ,(.ref p 'extends))
      ("traffic-split-mode"                   . ,(.ref p 'traffic-split-mode))
      ("canary-endpoint"                      . ,(.ref p 'canary-endpoint))
      ("fairness-endpoint"                    . ,(.ref p 'fairness-endpoint))
      ("governance-load-endpoint"             . ,(.ref p 'governance-load-endpoint))
      ("canary-header"                        . ,(.ref p 'canary-header))
      ("priority-header"                      . ,(.ref p 'priority-header))
      ("load-shed-header"                     . ,(.ref p 'load-shed-header))
      ("sheddable-max-cluster-inflight"       . ,(.ref p 'sheddable-max-cluster-inflight))
      ("tenant-cluster-max-rpm"               . ,(.ref p 'tenant-cluster-max-rpm))
      ("tenant-cluster-burst"                 . ,(.ref p 'tenant-cluster-burst))
      ("canary-weight-percent"                . ,(.ref p 'canary-weight-percent))
      ("preserve-sticky-affinity-over-canary" . ,(.ref p 'preserve-sticky-affinity-over-canary))
      ("forbid-shed-critical"                 . ,(.ref p 'forbid-shed-critical))
      ("emmu-native-only"                     . ,(.ref p 'emmu-native-only)))))

(def (cluster-traffic-governance-unified-interface-json
       policy hproto mproto hrproto tgproto policy-ver pool-ver backend-proto)
  (let* ((composed
           (proto-compose
             (.o policy-version:     policy-ver
                 pool-version:       pool-ver
                 router-policy:      policy
                 state-handoff:      hproto
                 cluster-membership: mproto
                 health-rebalance:   hrproto
                 traffic-governance: tgproto)
             ClusterGovernanceInterfaceBase.))
         (out (proto->json-hash ClusterGovernanceInterfaceContract composed)))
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
          ("metrics"                 . "/metrics"))))
    out))

(def (cluster-traffic-governance-handle-interface! r conn bearer)
  (let* ((policy  (unbox (.@ r policy-box)))
         (hproto  (unbox (.@ r handoff-proto-box)))
         (mproto  (unbox (.@ r membership-proto-box)))
         (hrproto (unbox (.@ (.@ r health-rebalance-state) proto-box)))
         (tgproto (unbox (.@ (.@ r traffic-gov-state) proto-box)))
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
      (cluster-traffic-governance-unified-interface-json
        policy hproto mproto hrproto tgproto ver pver bproto))))

(def (make-cluster-traffic-governance-state)
  (let ((def-proto (cluster-traffic-governance-proto-default)))
    (.o proto-box:           (box def-proto)
        canary-target-box:   (box "")
        canary-weight-box:   (box (.ref def-proto 'canary-weight-percent))
        canary-acc-box:      (box 0)
        tenant-buckets:      (make-hash-table)
        inflight-box:        (box 0)
        canary-routes-box:   (box 0)
        stable-routes-box:   (box 0)
        affinity-pinned-box: (box 0)
        canary-fallbacks-box:(box 0)
        ratelimit-429-box:   (box 0)
        priority-shed-503-box:(box 0)
        critical-admitted-box:(box 0))))

(def (%tg-bump! r slot delta)
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let ((b (.ref st slot)))
          (set-box! b (+ (unbox b) delta))))
      (lambda () (mutex-unlock! mtx)))))

(def (cluster-traffic-governance-enter-inflight! r)
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let* ((b   (.@ st inflight-box))
               (pre (unbox b)))
          (set-box! b (+ pre 1))
          pre))
      (lambda () (mutex-unlock! mtx)))))

(def (cluster-traffic-governance-leave-inflight! r)
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let* ((b (.@ st inflight-box))
               (v (max 0 (- (unbox b) 1))))
          (set-box! b v)
          v))
      (lambda () (mutex-unlock! mtx)))))

(def (%now-sec)
  (time->seconds (current-time)))

(def (%consume-tenant-token! r bearer-tok)
  (let* ((mtx    (.@ r mtx))
         (st     (.@ r traffic-gov-state))
         (proto  (unbox (.@ st proto-box)))
         (burst  (exact->inexact (.ref proto 'tenant-cluster-burst)))
         (rate   (/ (exact->inexact (.ref proto 'tenant-cluster-max-rpm)) 60.0))
         (tkey   (if (and (string? bearer-tok) (> (string-length bearer-tok) 0))
                   bearer-tok
                   "anonymous"))
         (now    (%now-sec)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let* ((buckets (.@ st tenant-buckets))
               (cur     (hash-get buckets tkey))
               (toks    (if (pair? cur)
                          (min burst (+ (car cur) (* rate (max 0.0 (- now (cdr cur))))))
                          burst)))
          (if (>= toks 1.0)
            (begin
              (hash-put! buckets tkey (cons (- toks 1.0) now))
              #t)
            (begin
              (hash-put! buckets tkey (cons toks now))
              (let ((b (.@ st ratelimit-429-box)))
                (set-box! b (+ (unbox b) 1)))
              #f))))
      (lambda () (mutex-unlock! mtx)))))

(def (%sum-backend-inflight probes)
  (let lp ((xs probes) (acc 0))
    (if (null? xs) acc
      (lp (cdr xs) (+ acc (router-aref (car xs) 'inflight 0))))))

(def (cluster-traffic-governance-admit-request! r conn req bearer-tok probes pre-inflight)
  (let* ((st       (.@ r traffic-gov-state))
         (proto    (unbox (.@ st proto-box)))
         (prio-hdr (.ref proto 'priority-header))
         (shed-hdr (.ref proto 'load-shed-header))
         (raw-prio (string-downcase (http-req-header req prio-hdr "standard")))
         (prio     (cond ((string=? raw-prio "critical")  "critical")
                         ((string=? raw-prio "sheddable") "sheddable")
                         (else "standard")))
         (max-shed (.ref proto 'sheddable-max-cluster-inflight))
         (forbid-c (.ref proto 'forbid-shed-critical))
         (c-infl   (max pre-inflight (%sum-backend-inflight probes))))
    (cond
     ((not (%consume-tenant-token! r bearer-tok))
      (http-write-json-response conn "429 Too Many Requests"
        (list->hash-table
          `(("ok"            . #f)
            ("error"         . "cluster_tenant_rate_limited")
            ("cache_engine"  . "emmu-cache")
            ("governance_id" . ,(.ref proto 'governance-id))))
        extra-headers: '(("Retry-After" . "1")
                         ("X-Router-RateLimit-Scope" . "cluster-fairness")))
      #f)
     ((and (string=? prio "sheddable") (>= c-infl max-shed))
      (%tg-bump! r 'priority-shed-503-box 1)
      (http-write-json-response conn "503 Service Unavailable"
        (list->hash-table
          `(("ok"               . #f)
            ("error"            . "priority_load_shed")
            ("priority"         . ,prio)
            ("cluster_inflight" . ,c-infl)
            ("shed_threshold"   . ,max-shed)
            ("cache_engine"     . "emmu-cache")))
        extra-headers: `((,shed-hdr . "true")
                         ("X-Inference-Priority" . ,prio)))
      #f)
     (else
      (when (and (string=? prio "critical") forbid-c)
        (%tg-bump! r 'critical-admitted-box 1))
      #t))))

(def (%probe-matches-target? pr target)
  (and (string? target)
       (> (string-length target) 0)
       (let ((b   (router-aref pr 'backend #f))
             (idx (router-aref pr 'idx -1)))
         (or (string=? (router-aref pr 'node-id "") target)
             (and (>= idx 0) (string=? (string-append "node-" (number->string idx)) target))
             (and b (string=? (router-aref b 'url "") target))))))

(def (%move-matching-first xs pred)
  (let lp ((rest xs) (matched #f) (others '()))
    (cond ((null? rest)
           (if matched (cons matched (reverse others)) (reverse others)))
          ((and (not matched) (pred (car rest)))
           (lp (cdr rest) (car rest) others))
          (else
           (lp (cdr rest) matched (cons (car rest) others))))))

(def (%move-nonmatching-first xs pred)
  (let lp ((rest xs) (first-non #f) (others '()))
    (cond ((null? rest)
           (if first-non (cons first-non (reverse others)) (reverse others)))
          ((and (not first-non) (not (pred (car rest))))
           (lp (cdr rest) (car rest) others))
          (else
           (lp (cdr rest) first-non (cons (car rest) others))))))

;; Smooth Bresenham weighted canary scheduler with strict sticky EMMU affinity
;; preservation and automatic healthy-peer fallback when canary is unavailable.
(def (cluster-traffic-governance-apply-canary! r ranked top-loc prev-id)
  (let* ((st       (.@ r traffic-gov-state))
         (proto    (unbox (.@ st proto-box)))
         (lane-hdr (.ref proto 'canary-header))
         (preserve (.ref proto 'preserve-sticky-affinity-over-canary))
         (mtx      (.@ r mtx)))
    (let-values (((target weight)
                  (dynamic-wind
                    (lambda () (mutex-lock! mtx))
                    (lambda () (values (unbox (.@ st canary-target-box))
                                       (unbox (.@ st canary-weight-box))))
                    (lambda () (mutex-unlock! mtx)))))
      (cond
       ((or (<= weight 0) (not (string? target)) (= (string-length target) 0))
        (cons ranked `((,lane-hdr . "stable"))))
       ((and preserve
             (or (not (string=? top-loc "cold_miss"))
                 (and (string? prev-id) (> (string-length prev-id) 0))))
        (%tg-bump! r 'affinity-pinned-box 1)
        (cons ranked `((,lane-hdr . "affinity-pinned"))))
       (else
        (let* ((canary-healthy?
                 (let lp ((xs ranked))
                   (cond ((null? xs) #f)
                         ((%probe-matches-target? (car xs) target) #t)
                         (else (lp (cdr xs)))))))
          (if (not canary-healthy?)
            (begin
              (%tg-bump! r 'canary-fallbacks-box 1)
              (%tg-bump! r 'stable-routes-box 1)
              (cons ranked `((,lane-hdr . "stable-canary-fallback"))))
            (let ((pick-canary?
                    (dynamic-wind
                      (lambda () (mutex-lock! mtx))
                      (lambda ()
                        (let* ((ab   (.@ st canary-acc-box))
                               (next (+ (unbox ab) weight)))
                          (if (>= next 100)
                            (begin (set-box! ab (- next 100)) #t)
                            (begin (set-box! ab next) #f))))
                      (lambda () (mutex-unlock! mtx)))))
              (if pick-canary?
                (begin
                  (%tg-bump! r 'canary-routes-box 1)
                  (cons (%move-matching-first ranked (lambda (pr) (%probe-matches-target? pr target)))
                        `((,lane-hdr . "canary"))))
                (begin
                  (%tg-bump! r 'stable-routes-box 1)
                  (cons (%move-nonmatching-first ranked (lambda (pr) (%probe-matches-target? pr target)))
                        `((,lane-hdr . "stable")))))))))))))

(def (cluster-traffic-governance-set-canary! r body)
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((raw (http-json-parse body))
               (req (proto-compose (json-proto-datum CanarySplitRequestContract raw source: "admin-canary")
                                   CanarySplitRequestBase.))
               (nid (let ((s (.ref req 'canary_node_id)))
                      (if (> (string-length s) 0) s (.ref req 'canary-node-id))))
               (url (let ((s (.ref req 'canary_url)))
                      (if (> (string-length s) 0) s (.ref req 'canary-url))))
               (tgt (if (> (string-length nid) 0) nid url))
               (w1  (.ref req 'weight_percent))
               (w   (if (>= w1 0) w1 (.ref req 'weight-percent))))
          (unless (and (integer? w) (>= w 0) (<= w 100))
            (error "weight_percent must be in [0, 100]" w))
          (when (and (> w 0) (= (string-length tgt) 0))
            (error "canary_node_id or canary_url required when weight_percent > 0"))
          (dynamic-wind
            (lambda () (mutex-lock! mtx))
            (lambda ()
              (set-box! (.@ st canary-target-box) tgt)
              (set-box! (.@ st canary-weight-box) w)
              (set-box! (.@ st canary-acc-box) 0))
            (lambda () (mutex-unlock! mtx)))
          `((ok . #t) (status . 200) (canary-target . ,tgt) (weight-percent . ,w)))))))

(def (cluster-traffic-governance-set-fairness! r body)
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((raw  (http-json-parse body))
               (req  (proto-compose (json-proto-datum FairnessPolicyRequestContract raw source: "admin-fairness")
                                    FairnessPolicyRequestBase.))
               (smi1 (.ref req 'sheddable_max_cluster_inflight))
               (smi  (if (>= smi1 0) smi1 (.ref req 'sheddable-max-cluster-inflight)))
               (rpm1 (.ref req 'tenant_cluster_max_rpm))
               (rpm  (if (>= rpm1 0) rpm1 (.ref req 'tenant-cluster-max-rpm)))
               (bst1 (.ref req 'tenant_cluster_burst))
               (bst  (if (>= bst1 0) bst1 (.ref req 'tenant-cluster-burst)))
               (rst? (or (.ref req 'reset_buckets) (.ref req 'reset-buckets)))
               (ov   (make-hash-table)))
          (when (>= smi 0) (hash-put! ov "sheddable-max-cluster-inflight" smi))
          (when (>= rpm 0) (hash-put! ov "tenant-cluster-max-rpm" rpm))
          (when (>= bst 0) (hash-put! ov "tenant-cluster-burst" bst))
          (when (= (hash-length ov) 0)
            (error "at least one fairness field must be provided"))
          (let ((nxt (dynamic-wind
                       (lambda () (mutex-lock! mtx))
                       (lambda ()
                         (let* ((base (unbox (.@ st proto-box)))
                                (np   (cluster-traffic-governance-proto-load-datum ov base source: "admin-fairness")))
                           (set-box! (.@ st proto-box) np)
                           (when rst? (hash-clear! (.@ st tenant-buckets)))
                           np))
                       (lambda () (mutex-unlock! mtx)))))
            `((ok . #t) (status . 200)
              (proto-json . ,(cluster-traffic-governance-proto->json nxt)))))))))

(def (cluster-traffic-governance-reload-proto! r path: (p #f) datum: (d #f))
  (let ((mtx (.@ r mtx))
        (st  (.@ r traffic-gov-state)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (with-exception-catcher
          (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
          (lambda ()
            (let* ((base (unbox (.@ st proto-box)))
                   (nxt  (cond
                          ((and (string? p) (> (string-length p) 0))
                           (cluster-traffic-governance-proto-load-file p base))
                          ((hash-table? d)
                           (cluster-traffic-governance-proto-load-datum d base source: "admin-http"))
                          (else (error "missing_path_or_spec")))))
              (set-box! (.@ st proto-box) nxt)
              (set-box! (.@ st canary-weight-box) (.ref nxt 'canary-weight-percent))
              `((ok . #t) (status . 200)
                (governance-id . ,(.ref nxt 'governance-id))
                (proto-json . ,(cluster-traffic-governance-proto->json nxt)))))))
      (lambda () (mutex-unlock! mtx)))))

(def (cluster-traffic-governance-stats-alist r)
  (let ((st (.@ r traffic-gov-state)))
    `((canary-weight-percent . ,(unbox (.@ st canary-weight-box)))
      (canary-target         . ,(unbox (.@ st canary-target-box)))
      (canary-routes         . ,(unbox (.@ st canary-routes-box)))
      (stable-routes         . ,(unbox (.@ st stable-routes-box)))
      (affinity-pinned       . ,(unbox (.@ st affinity-pinned-box)))
      (canary-fallbacks      . ,(unbox (.@ st canary-fallbacks-box)))
      (ratelimit-429         . ,(unbox (.@ st ratelimit-429-box)))
      (priority-shed-503     . ,(unbox (.@ st priority-shed-503-box)))
      (critical-admitted     . ,(unbox (.@ st critical-admitted-box)))
      (active-inflight       . ,(unbox (.@ st inflight-box))))))

(def (cluster-traffic-governance-format-metrics r)
  (let* ((st (cluster-traffic-governance-stats-alist r))
         (g  (lambda (k) (number->string (router-aref st k 0)))))
    (string-append
      "# TYPE epp_router_canary_weight_percent gauge\n"
      "epp_router_canary_weight_percent " (g 'canary-weight-percent) "\n"
      "# TYPE epp_router_canary_routes_total counter\n"
      "epp_router_canary_routes_total " (g 'canary-routes) "\n"
      "# TYPE epp_router_stable_routes_total counter\n"
      "epp_router_stable_routes_total " (g 'stable-routes) "\n"
      "# TYPE epp_router_affinity_pinned_over_canary_total counter\n"
      "epp_router_affinity_pinned_over_canary_total " (g 'affinity-pinned) "\n"
      "# TYPE epp_router_canary_fallbacks_total counter\n"
      "epp_router_canary_fallbacks_total " (g 'canary-fallbacks) "\n"
      "# TYPE epp_router_cluster_ratelimit_429_total counter\n"
      "epp_router_cluster_ratelimit_429_total " (g 'ratelimit-429) "\n"
      "# TYPE epp_router_priority_shed_503_total counter\n"
      "epp_router_priority_shed_503_total " (g 'priority-shed-503) "\n")))

(def (cluster-traffic-governance-try-http-route! r conn method path body bearer admin?)
  (let* ((st        (.@ r traffic-gov-state))
         (proto     (unbox (.@ st proto-box)))
         (ep-canary (.ref proto 'canary-endpoint))
         (ep-fair   (.ref proto 'fairness-endpoint))
         (ep-load   (.ref proto 'governance-load-endpoint)))
    (cond
     ((and (string=? method "POST") (string=? path ep-canary))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-traffic-governance-set-canary! r body)))
          (if (router-aref res 'ok #f)
            (http-write-json-response conn "200 OK"
              (list->hash-table
                `(("ok"             . #t)
                  ("cache_engine"   . "emmu-cache")
                  ("canary_target"  . ,(router-aref res 'canary-target ""))
                  ("weight_percent" . ,(router-aref res 'weight-percent 0)))))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_canary"))))))))
      #t)
     ((and (string=? method "POST") (string=? path ep-fair))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-traffic-governance-set-fairness! r body)))
          (if (router-aref res 'ok #f)
            (http-write-json-response conn "200 OK"
              (list->hash-table
                `(("ok"                 . #t)
                  ("cache_engine"       . "emmu-cache")
                  ("traffic_governance" . ,(router-aref res 'proto-json (make-hash-table))))))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_fairness"))))))))
      #t)
     ((and (string=? method "POST") (string=? path ep-load))
      (if (not admin?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let* ((obj  (http-json-parse body))
               (p    (http-json-extract-str obj "path" ""))
               (spec (hash-get obj "spec"))
               (res  (cond
                      ((> (string-length p) 0) (cluster-traffic-governance-reload-proto! r path: p))
                      ((hash-table? spec)      (cluster-traffic-governance-reload-proto! r datum: spec))
                      (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
          (if (router-aref res 'ok #f)
            (http-write-json-response conn "200 OK"
              (list->hash-table
                `(("ok"                 . #t)
                  ("cache_engine"       . "emmu-cache")
                  ("governance_id"      . ,(router-aref res 'governance-id ""))
                  ("traffic_governance" . ,(router-aref res 'proto-json (make-hash-table))))))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_governance"))))))))
      #t)
     (else #f))))

(def (cluster-traffic-governance-contract-admitted?
      native-only planes-disjoint tg-loaded tg-inherit iface-tg
      ov-200 bad-400 nonadm-403 crashes deadlocks
      canary-200 canary-hits stable-hits aff-pinned xm-sse-200 xm-bridge
      sse-deltas sse-done canary-fb canary-res fairness-200 ta-429 tb-200
      shed-503 crit-200 xt-404 metrics-ok rec-sys
      distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint tg-loaded tg-inherit iface-tg
                      ov-200 bad-400 nonadm-403 crashes deadlocks
                      canary-200 canary-hits stable-hits aff-pinned xm-sse-200 xm-bridge
                      sse-deltas sse-done canary-fb canary-res fairness-200 ta-429 tb-200
                      shed-503 crit-200 xt-404 metrics-ok rec-sys
                      distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-traffic-governance-admitted v) 1)))
