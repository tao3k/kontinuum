;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   ClusterTrafficGovernanceRoutes
;;;
;;; Request admission gate, Ascent-backed epoch-fenced canary lane dispatcher,
;;; admin canary/fairness/reload HTTP routes with fail-closed firewalls, and
;;; Prometheus metrics formatter for Cluster Traffic Governance.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export
  ClusterTrafficGovernance.
  cluster-traffic-governance-handle-interface!
  cluster-traffic-governance-admit-request!
  cluster-traffic-governance-apply-canary!
  cluster-traffic-governance-set-canary!
  cluster-traffic-governance-set-fairness!
  cluster-traffic-governance-reload-proto!
  cluster-traffic-governance-format-metrics
  cluster-traffic-governance-try-http-route!
        cluster-traffic-governance-routes-fault-count reset-cluster-traffic-governance-routes-fault-count!)

(import (only-in :clan/poo/object .def .@ .ref .call)
        :std/sync/atomic
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-state)

(def *cluster-traffic-governance-routes-fault-count* (make-atomic-fxbox 0))
(def (cluster-traffic-governance-routes-fault-count) (atomic-fxbox-ref *cluster-traffic-governance-routes-fault-count* (memory-order acquire)))
(def (reset-cluster-traffic-governance-routes-fault-count!) (atomic-fxbox-set! *cluster-traffic-governance-routes-fault-count* 0 (memory-order release)) (void))
(def (%cluster-traffic-governance-routes-record-fault-false! _e) (atomic-fxbox-fetch-add! *cluster-traffic-governance-routes-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def (%sum-backend-inflight probes)
  (let lp ((xs probes) (acc 0))
    (if (null? xs) acc
      (let ((v (router-aref (car xs) 'inflight 0)))
        (lp (cdr xs) (+ acc (if (and (integer? v) (exact? v) (> v 0)) v 0)))))))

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

(def (cluster-traffic-governance-reload-proto! r path: (p #f) datum: (d #f))
  (with-exception-catcher
    (lambda (e)
      (traffic-governance-bump-firewall-reject! r)
      `((ok . #f) (status . 400)
        (error . ,(with-output-to-string (lambda () (display e))))))
    (lambda ()
      (cond
        ((and (string? p) (> (string-length p) 0))
         (unless (traffic-governance-admin-path-safe? p)
           (error "unsafe_governance_proto_path" p))
         (let-values (((ep nxt)
                       (traffic-governance-update-proto!
                         r (lambda (base) (cluster-traffic-governance-proto-load-file p base))
                         reset-buckets?: #f sync-canary-weight?: #t)))
           `((ok . #t) (status . 200)
             (proto-epoch . ,ep)
             (proto-id . ,(.ref nxt 'governance-id))
             (proto-json . ,(cluster-traffic-governance-proto->json nxt)))))
        ((hash-table? d)
         (let-values (((ep nxt)
                       (traffic-governance-update-proto!
                         r (lambda (base) (cluster-traffic-governance-proto-load-datum d base source: "admin-http"))
                         reset-buckets?: #f sync-canary-weight?: #t)))
           `((ok . #t) (status . 200)
             (proto-epoch . ,ep)
             (proto-id . ,(.ref nxt 'governance-id))
             (proto-json . ,(cluster-traffic-governance-proto->json nxt)))))
        (else (error "missing_path_or_spec"))))))

(def (%handle-reload-http! r conn body admin-ok?)
  (cond
   ((not admin-ok?)
    (traffic-governance-bump-firewall-reject! r)
    (.call ClusterTrafficGovernance. json-resp conn 403 '(("ok" . #f) ("error" . "admin_required"))))
   ((not (traffic-governance-body-within-limit? body))
    (traffic-governance-bump-firewall-reject! r)
    (.call ClusterTrafficGovernance. json-resp conn 400 '(("ok" . #f) ("error" . "payload_too_large"))))
   (else
    (let* ((obj  (with-exception-catcher %cluster-traffic-governance-routes-record-fault-false! (lambda () (http-json-parse body))))
           (p    (if (hash-table? obj) (http-json-extract-str obj "path" "") ""))
           (spec (and (hash-table? obj) (hash-get obj "spec")))
           (res  (cond
                  ((not (hash-table? obj))
                   (traffic-governance-bump-firewall-reject! r)
                   '((ok . #f) (status . 400) (error . "invalid_json")))
                  ((> (string-length p) 0)
                   (cluster-traffic-governance-reload-proto! r path: p))
                  ((hash-table? spec)
                   (cluster-traffic-governance-reload-proto! r datum: spec))
                  (else
                   (traffic-governance-bump-firewall-reject! r)
                   '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
      (if (traffic-governance-alist-ref res 'ok #f)
        (.call ClusterTrafficGovernance. json-resp conn 200
          `(("ok"                 . #t)
            ("cache_engine"       . "emmu-cache")
            ("proto_epoch"        . ,(traffic-governance-alist-ref res 'proto-epoch 1))
            ("governance_id"      . ,(traffic-governance-alist-ref res 'proto-id ""))
            ("traffic_governance" . ,(traffic-governance-alist-ref res 'proto-json (make-hash-table)))))
        (.call ClusterTrafficGovernance. json-resp conn 400
          `(("ok"    . #f)
            ("error" . ,(traffic-governance-alist-ref res 'error "invalid_governance")))))))))

;; POO Prototype inheriting helper methods from ControlPlaneProtocolBase.
;; Overrides reload! and handle-reload-http! to route through atomic epoch-fenced state & firewall.
(.def (ClusterTrafficGovernance. self [ControlPlaneProtocolBase.])
  role:                'cluster-traffic-fairness-priority-and-canary-governance
  contract:            ClusterTrafficGovernanceContract
  base-proto:          ClusterTrafficGovernanceBase.
  default-layer:       (json-proto ClusterTrafficGovernanceContract "./protocols/cluster-traffic-governance.json")
  state-slot:          'traffic-gov-state
  id-slot:             'governance-id
  id-key:              "governance_id"
  proto-key:           "traffic_governance"
  reload-error:        "invalid_governance"
  validate!:           traffic-governance-validate-proto!
  reload!:             (lambda (r path datum)
                         (cluster-traffic-governance-reload-proto! r path: path datum: datum))
  handle-reload-http!: (lambda (r conn body admin-ok?)
                         (%handle-reload-http! r conn body admin-ok?)))

;; Eagerly materialize POO slots on ClusterTrafficGovernance. for fan-out safety.
(for-each (lambda (s) (.ref ClusterTrafficGovernance. s))
          '(role contract base-proto default-layer state-slot id-slot id-key
            proto-key reload-error validate! reload! handle-reload-http!
            decode-req status-line json-resp format-metrics))

(def (cluster-traffic-governance-handle-interface! r conn bearer)
  (let* ((psnap   (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire))
         (policy  (car psnap))
         (hproto  (atomic-box-ref (.@ r handoff-proto-box)))
         (mproto  (atomic-box-ref (.@ r membership-proto-box)))
         (hrproto (atomic-box-ref (.@ (.@ r health-rebalance-state) proto-box)))
         (tgproto (traffic-governance-current-proto r))
         (ver     (cdr psnap))
         (pver    (atomic-box-ref (.@ r pool-version-box)))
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

(def (cluster-traffic-governance-admit-request! r conn req bearer-tok probes pre-inflight)
  (let* ((proto    (traffic-governance-current-proto r))
         (csnap    (traffic-governance-canary-snapshot r))
         (prio-hdr (.ref proto 'priority-header))
         (shed-hdr (.ref proto 'load-shed-header))
         (raw-prio (string-downcase (http-req-header req prio-hdr "standard")))
         (prio     (cond ((string=? raw-prio "critical")  "critical")
                         ((string=? raw-prio "sheddable") "sheddable")
                         (else "standard")))
         (max-shed (.ref proto 'sheddable-max-cluster-inflight))
         (max-rpm  (.ref proto 'tenant-cluster-max-rpm))
         (burst    (.ref proto 'tenant-cluster-burst))
         (c-weight (vector-ref csnap 2))
         (forbid-c (.ref proto 'forbid-shed-critical))
         (safe-pre (if (and (integer? pre-inflight) (exact? pre-inflight) (> pre-inflight 0))
                     pre-inflight
                     0))
         (c-infl   (max safe-pre (%sum-backend-inflight probes)))
         (would-shed? (and (string=? prio "sheddable") (>= c-infl max-shed)))
         (tok-res  (traffic-governance-admit-token! r bearer-tok would-shed?))
         (has-tok? (not (eq? tok-res 'rate-limited)))
         (ev       ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) verify-traffic-admission)
                     prio has-tok? c-infl max-shed max-rpm burst c-weight forbid-c)))
    (cond
     ((router-aref ev 'rate-limited #f)
      (http-write-json-response conn "429 Too Many Requests"
        (list->hash-table
          `(("ok"            . #f)
            ("error"         . "cluster_tenant_rate_limited")
            ("cache_engine"  . "emmu-cache")
            ("governance_id" . ,(.ref proto 'governance-id))))
        extra-headers: '(("Retry-After" . "1")
                         ("X-Router-RateLimit-Scope" . "cluster-fairness")))
      #f)
     ((router-aref ev 'priority-shed #f)
      (traffic-governance-bump-counter! r 'priority-shed-503-box)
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
     ((not (router-aref ev 'admitted #f))
      (http-write-json-response conn "400 Bad Request"
        (list->hash-table
          `(("ok"    . #f)
            ("error" . ,(router-aref ev 'reason "invalid_governance_bounds")))))
      #f)
     (else
      (when (router-aref ev 'critical-protected #f)
        (traffic-governance-bump-counter! r 'critical-admitted-box))
      #t))))

(def (cluster-traffic-governance-apply-canary! r ranked top-loc prev-id)
  (let* ((proto    (traffic-governance-current-proto r))
         (lane-hdr (.ref proto 'canary-header))
         (preserve (.ref proto 'preserve-sticky-affinity-over-canary))
         (csnap    (traffic-governance-canary-snapshot r))
         (obs-ep   (vector-ref csnap 0))
         (target   (vector-ref csnap 1))
         (weight   (vector-ref csnap 2))
         (tgt-nonempty? (and (string? target) (> (string-length target) 0)))
         (sticky-pin?   (and preserve
                             (or (not (string=? top-loc "cold_miss"))
                                 (and (string? prev-id) (> (string-length prev-id) 0)))))
         (b-idxs '()) (m-idxs '()) (drg-idxs '()) (drd-idxs '())
         (slp-idxs '()) (q-idxs '()) (unh-idxs '()))
    (let lp ((xs ranked) (pos 0))
      (when (pair? xs)
        (let* ((pr   (car xs))
               (raw  (router-aref pr 'idx -1))
               (idx  (if (and (integer? raw) (exact? raw) (>= raw 0)) raw pos))
               (hlth (router-aref pr 'healthy #t))
               (slp? (router-aref pr 'sleeping #f)))
          (set! b-idxs (cons idx b-idxs))
          (when (and tgt-nonempty? (%probe-matches-target? pr target))
            (set! m-idxs (cons idx m-idxs)))
          (when (and (>= raw 0) (cluster-router-backend-draining? r raw))
            (set! drg-idxs (cons idx drg-idxs)))
          (when (and (>= raw 0) (cluster-router-backend-drained? r raw))
            (set! drd-idxs (cons idx drd-idxs)))
          (when slp?
            (set! slp-idxs (cons idx slp-idxs)))
          (when (and (>= raw 0) (cluster-router-backend-quarantined? r raw))
            (set! q-idxs (cons idx q-idxs)))
          (when (not hlth)
            (set! unh-idxs (cons idx unh-idxs)))
          (lp (cdr xs) (fx+ pos 1)))))
    (let* ((ev   ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) verify-traffic-canary-plan)
                   b-idxs m-idxs drg-idxs drd-idxs slp-idxs q-idxs unh-idxs
                   weight tgt-nonempty? sticky-pin?))
           (lane (router-aref ev 'lane "stable"))
           (elig (router-aref ev 'canary-eligible '())))
      (cond
       ((string=? lane "stable")
        (cons ranked `((,lane-hdr . "stable"))))
       ((string=? lane "affinity-pinned")
        (traffic-governance-bump-counter! r 'affinity-pinned-box)
        (cons ranked `((,lane-hdr . "affinity-pinned"))))
       ((not (string=? lane "canary-ready"))
        (traffic-governance-bump-counter! r 'canary-fallbacks-box)
        (traffic-governance-bump-counter! r 'stable-routes-box)
        (cons ranked `((,lane-hdr . "stable-canary-fallback"))))
       (else
        (let ((step-res (traffic-governance-step-canary-bresenham! r obs-ep))
              (elig-pred?
                (lambda (pr)
                  (let ((raw (router-aref pr 'idx -1)))
                    (and (%probe-matches-target? pr target)
                         (or (< raw 0) (pair? (memv raw elig))))))))
          (cond
           ((eq? step-res 'canary)
            (traffic-governance-bump-counter! r 'canary-routes-box)
            (cons (%move-matching-first ranked elig-pred?)
                  `((,lane-hdr . "canary"))))
           ((eq? step-res 'stale-epoch)
            (traffic-governance-bump-counter! r 'stable-routes-box)
            (cons ranked `((,lane-hdr . "stable"))))
           (else
            (traffic-governance-bump-counter! r 'stable-routes-box)
            (cons (%move-nonmatching-first ranked elig-pred?)
                  `((,lane-hdr . "stable")))))))))))

(def (cluster-traffic-governance-set-canary! r body)
  (if (not (traffic-governance-body-within-limit? body))
    (begin
      (traffic-governance-bump-firewall-reject! r)
      '((ok . #f) (status . 400) (error . "payload_too_large")))
    (with-exception-catcher
      (lambda (e)
        (traffic-governance-bump-firewall-reject! r)
        `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((req (.call ClusterTrafficGovernance. decode-req CanarySplitRequestContract body "admin-canary"))
               (nid (let ((s (.ref req 'canary_node_id)))
                      (if (> (string-length s) 0) s (.ref req 'canary-node-id))))
               (url (let ((s (.ref req 'canary_url)))
                      (if (> (string-length s) 0) s (.ref req 'canary-url))))
               (tgt (if (> (string-length nid) 0) nid url))
               (w1  (.ref req 'weight_percent))
               (w   (if (>= w1 0) w1 (.ref req 'weight-percent))))
          (unless (and (integer? w) (exact? w) (>= w 0) (<= w +traffic-governance-canary-weight-max+))
            (error "weight_percent must be in [0, 100]" w))
          (when (and (> w 0) (= (string-length tgt) 0))
            (error "canary_node_id or canary_url required when weight_percent > 0"))
          (when (and (> (string-length tgt) 0) (not ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) safe-target-string?) tgt)))
            (error "canary target contains forbidden control or whitespace characters" tgt))
          (let ((nsnap (traffic-governance-install-canary! r tgt w)))
            `((ok . #t) (status . 200)
              (canary-epoch . ,(vector-ref nsnap 0))
              (canary-target . ,(vector-ref nsnap 1))
              (weight-percent . ,(vector-ref nsnap 2)))))))))

(def (cluster-traffic-governance-set-fairness! r body)
  (if (not (traffic-governance-body-within-limit? body))
    (begin
      (traffic-governance-bump-firewall-reject! r)
      '((ok . #f) (status . 400) (error . "payload_too_large")))
    (with-exception-catcher
      (lambda (e)
        (traffic-governance-bump-firewall-reject! r)
        `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((req  (.call ClusterTrafficGovernance. decode-req FairnessPolicyRequestContract body "admin-fairness"))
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
          (let* ((base (traffic-governance-current-proto r))
                 (nxt  (cluster-traffic-governance-proto-load-datum ov base source: "admin-fairness"))
                 (ep   (traffic-governance-install-proto! r nxt reset-buckets?: rst? sync-canary-weight?: #f)))
            `((ok . #t) (status . 200)
              (proto-epoch . ,ep)
              (proto-json . ,(cluster-traffic-governance-proto->json nxt)))))))))

(def (cluster-traffic-governance-format-metrics r)
  (let ((st (cluster-traffic-governance-stats-alist r)))
    (.call ClusterTrafficGovernance. format-metrics
      `(("epp_router_canary_weight_percent"              "gauge"   ,(router-aref st 'canary-weight-percent 0))
        ("epp_router_canary_routes_total"                "counter" ,(router-aref st 'canary-routes 0))
        ("epp_router_stable_routes_total"                "counter" ,(router-aref st 'stable-routes 0))
        ("epp_router_affinity_pinned_over_canary_total"  "counter" ,(router-aref st 'affinity-pinned 0))
        ("epp_router_canary_fallbacks_total"             "counter" ,(router-aref st 'canary-fallbacks 0))
        ("epp_router_cluster_ratelimit_429_total"        "counter" ,(router-aref st 'ratelimit-429 0))
        ("epp_router_priority_shed_503_total"            "counter" ,(router-aref st 'priority-shed-503 0))
        ("epp_router_fairness_overflow_hits_total"       "counter" ,(router-aref st 'overflow-hits 0))
        ("epp_router_stale_canary_aborts_total"          "counter" ,(router-aref st 'stale-canary-aborts 0))))))

(def (cluster-traffic-governance-try-http-route! r conn method path body _bearer admin?)
  (let* ((proto (traffic-governance-current-proto r))
         (resp! (lambda (code pairs) (.call ClusterTrafficGovernance. json-resp conn code pairs))))
    (cond
     ((and (string=? method "POST") (string=? path (.ref proto 'canary-endpoint)))
      (if (not admin?)
        (begin (traffic-governance-bump-firewall-reject! r)
               (resp! 403 '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-traffic-governance-set-canary! r body)))
          (if (router-aref res 'ok #f)
            (resp! 200 `(("ok" . #t) ("cache_engine" . "emmu-cache")
                         ("canary_epoch" . ,(router-aref res 'canary-epoch 1))
                         ("canary_target" . ,(router-aref res 'canary-target ""))
                         ("weight_percent" . ,(router-aref res 'weight-percent 0))))
            (resp! 400 `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_canary")))))))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'fairness-endpoint)))
      (if (not admin?)
        (begin (traffic-governance-bump-firewall-reject! r)
               (resp! 403 '(("ok" . #f) ("error" . "admin_required"))))
        (let ((res (cluster-traffic-governance-set-fairness! r body)))
          (if (router-aref res 'ok #f)
            (resp! 200 `(("ok" . #t) ("cache_engine" . "emmu-cache")
                         ("proto_epoch" . ,(router-aref res 'proto-epoch 1))
                         ("traffic_governance" . ,(router-aref res 'proto-json (make-hash-table)))))
            (resp! 400 `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_fairness")))))))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'governance-load-endpoint)))
      (%handle-reload-http! r conn body admin?)
      #t)
     (else #f))))
