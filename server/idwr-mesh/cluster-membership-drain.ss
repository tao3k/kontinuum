;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative JSON-Proto Dynamic Cluster Membership,
;;; Proactive Zero-Loss Node Drain & Rolling Scale-In/Scale-Out Pool Control
;;; (K8s GIE InferencePool / SGLang Router Control Plane / Mooncake Store
;;; Aligned; `server/idwr-mesh/cluster-membership-drain.ss`, `REQ-IDWR-97`,
;;; 278-Mutant / 44th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export ClusterMembershipDrainContract
        ClusterMembershipDrainBase.
        DynamicPoolDrainProto.
        ClusterRouterInterfaceContract
        ClusterRouterInterfaceBase.
        NodeRegisterRequestContract
        NodeDrainRequestContract
        NodeDeregisterRequestContract
        ClusterMembershipDrain.
        cluster-membership-proto-default
        cluster-membership-proto-load-file
        cluster-membership-proto-load-datum
        cluster-membership-proto->json
        cluster-router-unified-interface-json
        cluster-router-backends
        cluster-router-lookup-backend-by-idx
        cluster-router-backend-draining?
        cluster-router-backend-drained?
        cluster-router-draining-count
        cluster-router-register-node!
        cluster-router-drain-node!
        cluster-router-deregister-node!
        cluster-router-reload-membership-proto!
        cluster-membership-try-http-route!
        cluster-membership-drain-contract-admitted?
        cluster-membership-drain-fault-count reset-cluster-membership-drain-fault-count!)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge active-serve-default-model-id)
        :tao3k/kontinuum/server/idwr-mesh/controlplane-protocol-base
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol)

(def *cluster-membership-drain-fault-count* (make-atomic-fxbox 0))
(def (cluster-membership-drain-fault-count) (atomic-fxbox-ref *cluster-membership-drain-fault-count* (memory-order acquire)))
(def (reset-cluster-membership-drain-fault-count!) (atomic-fxbox-set! *cluster-membership-drain-fault-count* 0 (memory-order release)) (void))
(def (%cluster-membership-drain-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *cluster-membership-drain-fault-count* 1 (memory-order relaxed)) '())

(def PoolControlModeType
  (Union (Exactly "dynamic-membership-proactive-drain")
         (Exactly "static-pool-drain-only")))

(def EvacuationTargetPolicyType
  (Union (Exactly "least-inflight-round-robin")
         (Exactly "round-robin")))

(def ClusterMembershipDrainContract
  (Record
    schema-version:                    [String                     default: "1.0"]
    membership-id:                     [String                     default: "k8s-gie-dynamic-pool-drain-v1"]
    extends:                           [String                     default: "kontinuum-emmu-v1"]
    pool-control-mode:                 [PoolControlModeType        default: "dynamic-membership-proactive-drain"]
    inventory-endpoint:                [String                     default: "/v1/cluster/state/inventory"]
    register-endpoint:                 [String                     default: "/admin/cluster/nodes/register"]
    drain-endpoint:                    [String                     default: "/admin/cluster/nodes/drain"]
    deregister-endpoint:               [String                     default: "/admin/cluster/nodes/deregister"]
    require-readyz-on-register:        [(Exactly #t)               default: #t]
    forbid-drain-last-healthy:         [(Exactly #t)               default: #t]
    require-drained-before-deregister: [Bool                       default: #t]
    proactive-evacuate-before-sleep:   [(Exactly #t)               default: #t]
    sleep-after-drain:                 [Bool                       default: #t]
    sleep-level:                       [Integer                    default: 1]
    evacuation-target-policy:          [EvacuationTargetPolicyType default: "least-inflight-round-robin"]
    max-evacuate-per-drain:            [Integer                    default: 256]
    require-envelope-seal:             [(Exactly #t)               default: #t]
    emmu-native-only:                  [(Exactly #t)               default: #t]))

;; True `object` incremental inheritance derived from `Record` defaults (zero field duplication!).
(def ClusterMembershipDrainBase.
  (.+ (record-defaults ClusterMembershipDrainContract)
      (.o membership-id: "k8s-gie-dynamic-pool-drain-base")))

(def DynamicPoolDrainProto.
  (proto-compose
    (json-proto ClusterMembershipDrainContract "./protocols/cluster-membership-drain.json")
    ClusterMembershipDrainBase.))

;; True incremental extension of `ClusterInterfaceContract` & `ClusterInterfaceBase.`.
(def ClusterRouterInterfaceContract
  (record-extend ClusterInterfaceContract
    (Record
      role:               [(Exactly "cluster-router-epp") default: "cluster-router-epp"]
      policy-version:     [Integer                        default: 1]
      pool-version:       [Integer                        default: 1]
      cluster-membership: [ClusterMembershipDrainContract default: ClusterMembershipDrainBase.])))

(.def (ClusterRouterInterfaceBase. self [ClusterInterfaceBase.])
  role:               "cluster-router-epp"
  policy-version:     1
  pool-version:       1
  cluster-membership: DynamicPoolDrainProto.)

;; Strong-typed POO Record Contracts for admin membership control-plane payloads.
(def NodeRegisterRequestContract (Record url: [String default: ""]))
(def NodeDrainRequestContract (Record url: [String default: ""] node_id: [String default: ""] node-id: [String default: ""]))
(def NodeDeregisterRequestContract (Record url: [String default: ""] node_id: [String default: ""] node-id: [String default: ""] force: [Bool default: #f]))

(def (%validate-membership-invariants proto)
  (let ((sl (.ref proto 'sleep-level)) (me (.ref proto 'max-evacuate-per-drain)))
    (unless (and (integer? sl) (>= sl 1) (<= sl 2))
      (error "cluster-membership: sleep-level out of range [1, 2]" sl))
    (unless (and (integer? me) (>= me 1) (<= me 4096))
      (error "cluster-membership: max-evacuate-per-drain out of range [1, 4096]" me)))
  proto)

(.def (ClusterMembershipDrain. self [ControlPlaneProtocolBase.])
  role:          'dynamic-pool-membership-and-proactive-drain
  contract:      ClusterMembershipDrainContract
  base-proto:    ClusterMembershipDrainBase.
  default-layer: (json-proto ClusterMembershipDrainContract "./protocols/cluster-membership-drain.json")
  id-slot:       'membership-id
  validate!:     %validate-membership-invariants)

(def (cluster-router-unified-interface-json rpolicy hproto mproto policy-ver pool-ver backend-protocols-hash)
  (let* ((iface (proto-compose
                  (.o policy-version:     policy-ver
                      pool-version:       pool-ver
                      router-policy:      rpolicy
                      state-handoff:      hproto
                      cluster-membership: mproto)
                  ClusterRouterInterfaceBase.))
         (out   (proto->json-hash ClusterRouterInterfaceContract iface)))
    (hash-put! out "ok" #t)
    (when (hash-table? backend-protocols-hash)
      (hash-put! out "serving_protocols" backend-protocols-hash))
    (hash-put! out "endpoints"
      (list->hash-table
        `(("responses"           . "/v1/responses")
          ("protocols"           . "/v1/protocols")
          ("cluster_interface"   . ,(.ref hproto 'interface-endpoint))
          ("cluster_policy"      . "/v1/cluster/policy")
          ("cache_affinity"      . ,(.ref rpolicy 'probe-endpoint))
          ("state_export"        . ,(.ref hproto 'export-endpoint))
          ("state_import"        . ,(.ref hproto 'import-endpoint))
          ("state_inventory"     . ,(.ref mproto 'inventory-endpoint))
          ("state_handoff_load"  . "/admin/cluster/state-handoff/load")
          ("nodes_register"      . ,(.ref mproto 'register-endpoint))
          ("nodes_drain"         . ,(.ref mproto 'drain-endpoint))
          ("nodes_deregister"    . ,(.ref mproto 'deregister-endpoint))
          ("membership_load"     . "/admin/cluster/membership/load")
          ("metrics"             . "/metrics"))))
    out))

(def (cluster-membership-proto-default)
  (.call ClusterMembershipDrain. default-proto))

(def (cluster-membership-proto-load-file path (base #f))
  (.call ClusterMembershipDrain. load-file path base))

(def (cluster-membership-proto-load-datum datum (base #f) source: (source "<datum>"))
  (.call ClusterMembershipDrain. load-datum datum base source))

(def (cluster-membership-proto->json proto)
  (.call ClusterMembershipDrain. ->json proto))

(def (%with-router-lock r thunk)
  (.call ClusterMembershipDrain. with-lock r thunk))

(def (cluster-router-backends r)
  (%with-router-lock r (lambda () (atomic-box-ref (.@ r backends-box)))))

(def (cluster-router-lookup-backend-by-idx r bidx)
  (let lp ((xs (cluster-router-backends r)))
    (cond ((null? xs) #f)
          ((= (router-aref (car xs) 'idx -1) bidx) (car xs))
          (else (lp (cdr xs))))))

(def (cluster-router-backend-draining? r bidx)
  (%with-router-lock r (lambda () (and (hash-get (.@ r draining-map) bidx) #t))))

(def (cluster-router-backend-drained? r bidx)
  (%with-router-lock r (lambda () (and (hash-get (.@ r drained-map) bidx) #t))))

(def (cluster-router-draining-count r)
  (%with-router-lock r (lambda () (hash-length (.@ r draining-map)))))

(def (%valid-http-url? url)
  (and (string? url)
       (> (string-length url) 8)
       (string-prefix? "http://" url)))

(def (%string-ends-with? s suf)
  (let ((ls (string-length s))
        (lf (string-length suf)))
    (and (>= ls lf)
         (string-suffix? suf s))))

(def (%rewire-owner-map-for-rid! r rid src-idx dst-idx)
  (%with-router-lock r
    (lambda ()
      (let ((omap (.@ r owner-map))
            (suf  (string-append "::" rid))
            (hits '()))
        (hash-for-each
          (lambda (k v)
            (when (and (= v src-idx) (%string-ends-with? k suf))
              (set! hits (cons k hits))))
          omap)
        (for-each (lambda (k) (hash-put! omap k dst-idx)) hits)
        (length hits)))))

(def (%find-backend-by-target r probes target-url target-nid)
  (let lp ((xs probes))
    (if (null? xs)
      #f
      (let* ((pr  (car xs))
             (b   (router-aref pr 'backend #f))
             (url (router-aref b 'url ""))
             (nid (router-aref pr 'node-id "")))
        (if (or (and (> (string-length target-url) 0) (string=? url target-url))
                (and (> (string-length target-nid) 0) (string=? nid target-nid)))
          pr
          (lp (cdr xs)))))))

(def (cluster-router-register-node! r url)
  (let ((mproto (atomic-box-ref (.@ r membership-proto-box))))
    (cond
     ((not (%valid-http-url? url))
      '((ok . #f) (status . 400) (error . "invalid_backend_url")))
     ((let lp ((xs (cluster-router-backends r)))
        (cond ((null? xs) #f)
              ((string=? (router-aref (car xs) 'url "") url) #t)
              (else (lp (cdr xs)))))
      '((ok . #f) (status . 400) (error . "duplicate_backend_url")))
     (else
      (let* ((cand    (router-parse-backend-spec url 0))
             (ready?  (if (.ref mproto 'require-readyz-on-register)
                        (let ((res (router-backend-http-request cand "GET" "/readyz" "" #f)))
                          (and (router-aref res 'ok #f) (= (router-aref res 'status 502) 200)))
                        #t)))
        (if (not ready?)
          '((ok . #f) (status . 400) (error . "backend_readyz_failed"))
          (%with-router-lock r
            (lambda ()
              (let* ((cur  (atomic-box-ref (.@ r backends-box)))
                     (dup? (let lp ((xs cur))
                             (cond ((null? xs) #f)
                                   ((string=? (router-aref (car xs) 'url "") url) #t)
                                   (else (lp (cdr xs)))))))
                (if dup?
                  '((ok . #f) (status . 400) (error . "duplicate_backend_url"))
                  (let* ((bidx (atomic-box-ref (.@ r next-bidx-box)))
                         (spec (router-parse-backend-spec url bidx))
                         (nxt  (append cur (list spec)))
                         (pver (+ (atomic-box-ref (.@ r pool-version-box)) 1)))
                    (atomic-box-set! (.@ r next-bidx-box) (+ bidx 1))
                    (atomic-box-set! (.@ r backends-box) nxt)
                    (atomic-box-set! (.@ r pool-version-box) pver)
                    (atomic-box-set! (.@ r registrations-box) (+ (atomic-box-ref (.@ r registrations-box)) 1))
                    (atomic-fxbox-fetch-add! (.@ r last-healthy-atomic) 1 'acquire-release)
                    `((ok . #t) (status . 200) (backend-idx . ,bidx)
                      (url . ,url) (pool-version . ,pver) (node-count . ,(length nxt))))))))))))))

(def (%sort-peers-least-inflight peers)
  (let lp ((xs peers) (sorted '()))
    (if (null? xs)
      sorted
      (lp (cdr xs)
          (let ins ((item (car xs)) (ys sorted))
            (cond ((null? ys) (list item))
                  ((< (router-aref item 'inflight 0) (router-aref (car ys) 'inflight 0))
                   (cons item ys))
                  (else (cons (car ys) (ins item (cdr ys))))))))))

(def (%router-quarantined-idxs r)
  (with-exception-catcher %cluster-membership-drain-record-fault-empty-list!
    (lambda ()
      (let ((hr (.@ r health-rebalance-state)))
        (if hr
          (%with-router-lock r
            (lambda ()
              (hash-keys (.@ hr quarantined-map))))
          '())))))

(def (%router-drain-ascent-eval r probes src-idx)
  (let* ((st-pair (%with-router-lock r
                    (lambda ()
                      (cons (hash-keys (.@ r draining-map))
                            (hash-keys (.@ r drained-map))))))
         (draining-idxs (car st-pair))
         (drained-idxs  (cdr st-pair))
         (quar-idxs     (%router-quarantined-idxs r))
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
      backends:     all-idxs
      healthy:      healthy-idxs
      draining:     draining-idxs
      drained:      drained-idxs
      quarantined:  quar-idxs
      sleeping:     sleeping-idxs
      drain-target: src-idx)))

(def (cluster-router-drain-node! r target-url target-nid probe-fn update-snap-fn)
  (let* ((policy  (car (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
         (hproto  (atomic-box-ref (.@ r handoff-proto-box)))
         (mproto  (atomic-box-ref (.@ r membership-proto-box)))
         (adm-tok (.@ r admin-token))
         (probes  (probe-fn r policy (active-serve-default-model-id "qwen4-35b-a3b") "" "" adm-tok))
         (src-pr  (%find-backend-by-target r probes target-url target-nid)))
    (update-snap-fn r probes)
    (if (not src-pr)
      '((ok . #f) (status . 404) (error . "target_node_not_found"))
      (let* ((src-b       (router-aref src-pr 'backend #f))
             (src-idx     (router-aref src-pr 'idx 0))
             (src-url     (router-aref src-b 'url ""))
             (src-nid     (router-aref src-pr 'node-id ""))
             (ascent-res  (%router-drain-ascent-eval r probes src-idx))
             (elig-idxs   (router-aref ascent-res 'eligible-nodes '()))
             (drain-ok?   (router-aref ascent-res 'drain-admitted #f))
             (peers       (%sort-peers-least-inflight
                            (let lp ((xs probes) (out '()))
                              (if (null? xs) (reverse out)
                                (let* ((p   (car xs))
                                       (idx (router-aref p 'idx -1)))
                                  (lp (cdr xs)
                                      (if (and (not (= idx src-idx))
                                               (member idx elig-idxs))
                                        (cons p out) out))))))))
        (if (and (.ref mproto 'forbid-drain-last-healthy)
                 (or (not drain-ok?) (null? peers)))
          '((ok . #f) (status . 409) (error . "cannot_drain_last_healthy_node"))
          (let ((was-draining? (%with-router-lock r
                                 (lambda ()
                                   (let ((prev (and (hash-get (.@ r draining-map) src-idx) #t)))
                                     (hash-put! (.@ r draining-map) src-idx #t)
                                     prev)))))
            (let* ((inv-ep  (.ref mproto 'inventory-endpoint))
                   (exp-ep  (.ref hproto 'export-endpoint))
                   (imp-ep  (.ref hproto 'import-endpoint))
                   (max-ev  (.ref mproto 'max-evacuate-per-drain))
                   (inv-res (router-backend-http-request src-b "GET" inv-ep "" adm-tok)))
              (if (not (and (router-aref inv-res 'ok #f) (= (router-aref inv-res 'status 502) 200)))
                (begin
                  (unless was-draining?
                    (%with-router-lock r (lambda () (hash-remove! (.@ r draining-map) src-idx))))
                  '((ok . #f) (status . 502) (error . "inventory_fetch_failed")))
                (let* ((inv-obj  (http-json-parse (router-aref inv-res 'body "")))
                       (raw-itms (hash-get inv-obj "items"))
                       (items    (if (list? raw-itms) raw-itms '()))
                       (n-peers  (length peers))
                       (ev-ok    0)
                       (ev-fail  0)
                       (targets  '()))
                  (let lp ((xs items) (k 0))
                    (when (and (pair? xs) (< k max-ev))
                      (let* ((it      (car xs))
                             (rid     (http-json-extract-str it "response_id" ""))
                             (dom     (http-json-extract-int it "tenant_domain" 0))
                             (dst-pr  (list-ref peers (modulo k n-peers)))
                             (dst-b   (router-aref dst-pr 'backend #f))
                             (dst-idx (router-aref dst-pr 'idx 0))
                             (dst-nid (router-aref dst-pr 'node-id ""))
                             (exp-req (http-json-encode
                                        (list->hash-table
                                          `(("response_id"            . ,rid)
                                            ("expected_tenant_domain" . ,dom)))))
                             (exp-res (router-backend-http-request src-b "POST" exp-ep exp-req adm-tok)))
                        (if (not (and (router-aref exp-res 'ok #f) (= (router-aref exp-res 'status 502) 200)))
                          (set! ev-fail (+ ev-fail 1))
                          (let* ((eobj    (http-json-parse (router-aref exp-res 'body "")))
                                 (env     (hash-get eobj "envelope"))
                                 (imp-req (if (hash-table? env)
                                            (http-json-encode (list->hash-table `(("envelope" . ,env))))
                                            ""))
                                 (imp-res (if (> (string-length imp-req) 0)
                                            (router-backend-http-request dst-b "POST" imp-ep imp-req adm-tok)
                                            '((ok . #f) (status . 502)))))
                            (if (and (router-aref imp-res 'ok #f) (= (router-aref imp-res 'status 502) 200))
                              (begin
                                (%rewire-owner-map-for-rid! r rid src-idx dst-idx)
                                (set! ev-ok (+ ev-ok 1))
                                (unless (member dst-nid targets)
                                  (set! targets (cons dst-nid targets))))
                              (set! ev-fail (+ ev-fail 1))))))
                      (lp (cdr xs) (+ k 1))))
                  (if (> ev-fail 0)
                    `((ok . #f) (status . 502) (error . "partial_evacuation_failed")
                      (evacuated-count . ,ev-ok) (failed-count . ,ev-fail))
                    (let* ((slept? (if (.ref mproto 'sleep-after-drain)
                                     (let* ((sl-ep (string-append "/sleep?level="
                                                     (number->string (.ref mproto 'sleep-level))))
                                            (sres  (router-backend-http-request src-b "POST" sl-ep "" adm-tok)))
                                       (and (router-aref sres 'ok #f) (= (router-aref sres 'status 502) 200)))
                                     #f))
                           (pver   (%with-router-lock r
                                     (lambda ()
                                       (hash-put! (.@ r drained-map) src-idx #t)
                                       (let ((nv (+ (atomic-box-ref (.@ r pool-version-box)) 1)))
                                         (atomic-box-set! (.@ r pool-version-box) nv)
                                         (atomic-box-set! (.@ r evacuations-box)
                                                   (+ (atomic-box-ref (.@ r evacuations-box)) ev-ok))
                                         (atomic-fxbox-fetch-add! (.@ r state-migrations-atomic) ev-ok 'acquire-release)
                                         nv)))))
                      (update-snap-fn r (probe-fn r policy (active-serve-default-model-id "qwen4-35b-a3b") "" "" adm-tok))
                      `((ok . #t) (status . 200) (node-state . "drained")
                        (source-node-id . ,src-nid) (source-url . ,src-url)
                        (evacuated-count . ,ev-ok) (target-nodes . ,(reverse targets))
                        (slept . ,slept?) (pool-version . ,pver)))))))))))))

(def (cluster-router-deregister-node! r target-url target-nid force? probe-fn update-snap-fn)
  (let* ((policy  (car (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
         (mproto  (atomic-box-ref (.@ r membership-proto-box)))
         (adm-tok (.@ r admin-token))
         (probes  (probe-fn r policy (active-serve-default-model-id "qwen4-35b-a3b") "" "" adm-tok))
         (src-pr  (%find-backend-by-target r probes target-url target-nid)))
    (if (not src-pr)
      '((ok . #f) (status . 404) (error . "target_node_not_found"))
      (let* ((src-b   (router-aref src-pr 'backend #f))
             (src-idx (router-aref src-pr 'idx 0))
             (src-url (router-aref src-b 'url ""))
             (src-nid (router-aref src-pr 'node-id ""))
             (cur-bs  (cluster-router-backends r)))
        (cond
         ((<= (length cur-bs) 1)
          '((ok . #f) (status . 409) (error . "cannot_deregister_last_node")))
         ((and (.ref mproto 'require-drained-before-deregister)
               (not force?)
               (not (cluster-router-backend-drained? r src-idx)))
          '((ok . #f) (status . 409) (error . "node_not_drained")))
         (else
          (let ((pver (%with-router-lock r
                        (lambda ()
                          (let ((rem (let lp ((xs (atomic-box-ref (.@ r backends-box))) (out '()))
                                       (if (null? xs) (reverse out)
                                         (lp (cdr xs)
                                             (if (= (router-aref (car xs) 'idx -1) src-idx)
                                               out (cons (car xs) out)))))))
                            (atomic-box-set! (.@ r backends-box) rem)
                            (hash-remove! (.@ r draining-map) src-idx)
                            (hash-remove! (.@ r drained-map) src-idx)
                            (let ((nv (+ (atomic-box-ref (.@ r pool-version-box)) 1)))
                              (atomic-box-set! (.@ r pool-version-box) nv)
                              (atomic-box-set! (.@ r deregistrations-box)
                                        (+ (atomic-box-ref (.@ r deregistrations-box)) 1))
                              nv))))))
            (update-snap-fn r (probe-fn r policy (active-serve-default-model-id "qwen4-35b-a3b") "" "" adm-tok))
            `((ok . #t) (status . 200) (deregistered-url . ,src-url)
              (deregistered-node-id . ,src-nid) (pool-version . ,pver)
              (node-count . ,(length (cluster-router-backends r)))))))))))

(def (cluster-router-reload-membership-proto! r path: (p #f) datum: (d #f))
  (%with-router-lock r
    (lambda ()
      (with-exception-catcher
        (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
        (lambda ()
          (let* ((base (atomic-box-ref (.@ r membership-proto-box)))
                 (nxt  (cond
                        ((and (string? p) (> (string-length p) 0))
                         (cluster-membership-proto-load-file p base))
                        ((hash-table? d)
                         (cluster-membership-proto-load-datum d base source: "admin-http"))
                        (else (error "missing_path_or_spec")))))
            (atomic-box-set! (.@ r membership-proto-box) nxt)
            `((ok . #t) (status . 200)
              (membership-id . ,(.ref nxt 'membership-id))
              (membership-json . ,(cluster-membership-proto->json nxt)))))))))

(def (%status-str code)
  (case code
    ((200) "200 OK")
    ((400) "400 Bad Request")
    ((403) "403 Forbidden")
    ((404) "404 Not Found")
    ((409) "409 Conflict")
    ((502) "502 Bad Gateway")
    (else  "500 Internal Server Error")))

(def (%decode-admin-req contract body)
  (with-exception-catcher
    (lambda (e)
      `((ok . #f) (error . ,(with-output-to-string (lambda () (display e))))))
    (lambda ()
      (let* ((obj   (http-json-parse body))
             (proto (json-proto-datum contract obj source: "admin-http")))
        `((ok . #t) (proto . ,proto))))))

(def (%proto-slot proto k dflt)
  (with-exception-catcher (lambda (_e) dflt) (lambda () (.ref proto k))))

(def (cluster-membership-try-http-route! r conn method path body bearer-tok admin-ok? probe-fn update-snap-fn)
  (let ((post? (string=? method "POST")))
    (cond
     ((and post? (string=? path "/admin/cluster/nodes/register"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((dec (%decode-admin-req NodeRegisterRequestContract body)))
          (if (not (router-aref dec 'ok #f))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref dec 'error "invalid_register_payload")))))
            (let* ((p   (router-aref dec 'proto #f))
                   (url (%proto-slot p 'url ""))
                   (res (cluster-router-register-node! r url))
                   (st  (router-aref res 'status 400)))
              (http-write-json-response conn (%status-str st)
                (if (router-aref res 'ok #f)
                  (list->hash-table
                    `(("ok"           . #t)
                      ("cache_engine" . "emmu-cache")
                      ("backend_idx"  . ,(router-aref res 'backend-idx 0))
                      ("url"          . ,(router-aref res 'url ""))
                      ("pool_version" . ,(router-aref res 'pool-version 1))
                      ("node_count"   . ,(router-aref res 'node-count 1))))
                  (list->hash-table
                    `(("ok" . #f) ("error" . ,(router-aref res 'error "register_failed"))))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/nodes/drain"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((dec (%decode-admin-req NodeDrainRequestContract body)))
          (if (not (router-aref dec 'ok #f))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref dec 'error "invalid_drain_payload")))))
            (let* ((p   (router-aref dec 'proto #f))
                   (url (%proto-slot p 'url ""))
                   (nid (let ((s1 (%proto-slot p 'node_id "")))
                          (if (> (string-length s1) 0) s1 (%proto-slot p 'node-id ""))))
                   (res (cluster-router-drain-node! r url nid probe-fn update-snap-fn))
                   (st  (router-aref res 'status 400)))
              (http-write-json-response conn (%status-str st)
                (if (router-aref res 'ok #f)
                  (list->hash-table
                    `(("ok"              . #t)
                      ("cache_engine"    . "emmu-cache")
                      ("node_state"      . ,(router-aref res 'node-state "drained"))
                      ("source_node_id"  . ,(router-aref res 'source-node-id ""))
                      ("source_url"      . ,(router-aref res 'source-url ""))
                      ("evacuated_count" . ,(router-aref res 'evacuated-count 0))
                      ("target_nodes"    . ,(router-aref res 'target-nodes '()))
                      ("slept"           . ,(router-aref res 'slept #f))
                      ("pool_version"    . ,(router-aref res 'pool-version 1))))
                  (list->hash-table
                    `(("ok" . #f) ("error" . ,(router-aref res 'error "drain_failed"))))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/nodes/deregister"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((dec (%decode-admin-req NodeDeregisterRequestContract body)))
          (if (not (router-aref dec 'ok #f))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref dec 'error "invalid_deregister_payload")))))
            (let* ((p     (router-aref dec 'proto #f))
                   (url   (%proto-slot p 'url ""))
                   (nid   (let ((s1 (%proto-slot p 'node_id "")))
                            (if (> (string-length s1) 0) s1 (%proto-slot p 'node-id ""))))
                   (force (%proto-slot p 'force #f))
                   (res   (cluster-router-deregister-node! r url nid force probe-fn update-snap-fn))
                   (st    (router-aref res 'status 400)))
              (http-write-json-response conn (%status-str st)
                (if (router-aref res 'ok #f)
                  (list->hash-table
                    `(("ok"                   . #t)
                      ("cache_engine"         . "emmu-cache")
                      ("deregistered_url"     . ,(router-aref res 'deregistered-url ""))
                      ("deregistered_node_id" . ,(router-aref res 'deregistered-node-id ""))
                      ("pool_version"         . ,(router-aref res 'pool-version 1))
                      ("node_count"           . ,(router-aref res 'node-count 1))))
                  (list->hash-table
                    `(("ok" . #f) ("error" . ,(router-aref res 'error "deregister_failed"))))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/membership/load"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let* ((obj  (http-json-parse body))
               (path (http-json-extract-str obj "path" ""))
               (spec (hash-get obj "spec"))
               (res  (cond
                      ((> (string-length path) 0) (cluster-router-reload-membership-proto! r path: path))
                      ((hash-table? spec)         (cluster-router-reload-membership-proto! r datum: spec))
                      (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
          (http-write-json-response conn (%status-str (router-aref res 'status 400))
            (if (router-aref res 'ok #f)
              (list->hash-table
                `(("ok"                 . #t)
                  ("cache_engine"       . "emmu-cache")
                  ("membership_id"      . ,(router-aref res 'membership-id ""))
                  ("cluster_membership" . ,(router-aref res 'membership-json (make-hash-table)))))
              (list->hash-table
                `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_membership_proto"))))))))
      #t)
     (else #f))))

(def (cluster-membership-drain-contract-admitted?
      native-only planes-disjoint proto-loaded proto-inherit iface-has-mem
      proto-ov-200 proto-bad-400 nonadm-403 reg-200 reg-bad-400 pver-mono
      crashes deadlocks inv-sfree drain-200 evac-cnt post-sync-200 post-sse-200
      post-xm-ok post-deltas post-done xt-404 dereg-act-409 dereg-drn-200
      last-drn-409 metrics-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint proto-loaded proto-inherit iface-has-mem
                      proto-ov-200 proto-bad-400 nonadm-403 reg-200 reg-bad-400 pver-mono
                      crashes deadlocks inv-sfree drain-200 evac-cnt post-sync-200 post-sse-200
                      post-xm-ok post-deltas post-done xt-404 dereg-act-409 dereg-drn-200
                      last-drn-409 metrics-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-membership-drain-admitted v) 1)))
