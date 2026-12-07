;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto
;;; Background Health Watch, Automatic Unhealthy-Node Quarantine / Recovery
;;; Circuit Breaker & Proactive Two-Phase Skew-Aware Affinity Rebalance
;;; (K8s GIE InferencePool / SGLang Router Control Plane / Mooncake Store
;;; Aligned; `server/idwr-mesh/cluster-health-rebalance.ss`, `REQ-IDWR-98`,
;;; 281-Mutant / 45th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export ClusterHealthRebalanceContract
        ClusterHealthRebalanceBase.
        HealthRebalanceProto.
        ClusterUnifiedControlInterfaceContract
        ClusterUnifiedControlInterfaceBase.
        HealthSweepRequestContract
        RebalanceTriggerRequestContract
        ClusterHealthRebalance.
        make-cluster-health-rebalance-state
        cluster-health-rebalance-proto-default
        cluster-health-rebalance-proto-load-file
        cluster-health-rebalance-proto-load-datum
        cluster-health-rebalance-proto->json
        cluster-health-rebalance-unified-interface-json
        cluster-router-backend-quarantined?
        cluster-router-quarantined-count
        cluster-router-health-sweep!
        cluster-router-rebalance-cluster!
        cluster-router-reload-health-rebalance-proto!
        cluster-health-watch-start!
        cluster-health-watch-stop!
        cluster-health-rebalance-stats-alist
        cluster-health-rebalance-format-metrics
        cluster-health-rebalance-try-http-route!
        cluster-health-rebalance-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain)

(.def (ClusterHealthRebalance. self)
  cache-engine: 'emmu-cache
  role:         'background-health-watch-quarantine-and-rebalance)

(def RebalanceStrategyType
  (Union (Exactly "skew-aware-least-loaded")
         (Exactly "round-robin-rebalance")))

(def ClusterHealthRebalanceContract
  (Record
    schema-version:                 [String                default: "1.0"]
    watch-id:                       [String                default: "k8s-gie-health-rebalance-v1"]
    extends:                        [String                default: "kontinuum-emmu-v1"]
    rebalance-strategy:             [RebalanceStrategyType default: "skew-aware-least-loaded"]
    sweep-endpoint:                 [String                default: "/admin/cluster/health/sweep"]
    rebalance-endpoint:             [String                default: "/admin/cluster/rebalance"]
    watch-load-endpoint:            [String                default: "/admin/cluster/health-rebalance/load"]
    evict-endpoint:                 [String                default: "/v1/cluster/state/evict"]
    watch-interval-ms:              [Integer               default: 5000]
    unhealthy-threshold:            [Integer               default: 2]
    recovery-threshold:             [Integer               default: 1]
    skew-threshold:                 [Integer               default: 2]
    max-rebalance-moves:            [Integer               default: 64]
    forbid-quarantine-last-healthy: [(Exactly #t)          default: #t]
    require-envelope-seal:          [(Exactly #t)          default: #t]
    emmu-native-only:               [(Exactly #t)          default: #t]))

(.def (ClusterHealthRebalanceBase. self)
  schema-version:                 "1.0"
  watch-id:                       "k8s-gie-health-rebalance-base"
  extends:                        "kontinuum-emmu-v1"
  rebalance-strategy:             "skew-aware-least-loaded"
  sweep-endpoint:                 "/admin/cluster/health/sweep"
  rebalance-endpoint:             "/admin/cluster/rebalance"
  watch-load-endpoint:            "/admin/cluster/health-rebalance/load"
  evict-endpoint:                 "/v1/cluster/state/evict"
  watch-interval-ms:              5000
  unhealthy-threshold:            2
  recovery-threshold:             1
  skew-threshold:                 2
  max-rebalance-moves:            64
  forbid-quarantine-last-healthy: #t
  require-envelope-seal:          #t
  emmu-native-only:               #t)

(def HealthRebalanceProto.
  (proto-compose
    (json-proto ClusterHealthRebalanceContract "./protocols/cluster-health-rebalance.json")
    ClusterHealthRebalanceBase.))

;; Nested strong-typed POO Record Contract unifying ALL FOUR distributed
;; control-plane protocols (router-policy, state-handoff, cluster-membership,
;; health-rebalance) under ONE schema-checked Record Contract.
(def ClusterUnifiedControlInterfaceContract
  (Record
    schema-version:     [String                         default: "1.0"]
    interface-id:       [String                         default: "kontinuum-unified-cluster-interface-v1"]
    role:               [(Exactly "cluster-router-epp") default: "cluster-router-epp"]
    cache-engine:       [(Exactly "emmu-cache")         default: "emmu-cache"]
    emmu-native-only:   [(Exactly #t)                   default: #t]
    policy-version:     [Integer                        default: 1]
    pool-version:       [Integer                        default: 1]
    router-policy:      [ClusterRouterPolicyContract    default: ClusterRouterPolicyBase.]
    state-handoff:      [StateHandoffContract           default: StateHandoffBase.]
    cluster-membership: [ClusterMembershipDrainContract default: ClusterMembershipDrainBase.]
    health-rebalance:   [ClusterHealthRebalanceContract default: ClusterHealthRebalanceBase.]))

(.def (ClusterUnifiedControlInterfaceBase. self)
  schema-version:     "1.0"
  interface-id:       "kontinuum-unified-cluster-interface-v1"
  role:               "cluster-router-epp"
  cache-engine:       "emmu-cache"
  emmu-native-only:   #t
  policy-version:     1
  pool-version:       1
  router-policy:      (cluster-router-policy-default)
  state-handoff:      (state-handoff-proto-default)
  cluster-membership: (cluster-membership-proto-default)
  health-rebalance:   HealthRebalanceProto.)

;; Strong-typed POO Record Contracts for HTTP admin health-watch & rebalance payloads.
(def HealthSweepRequestContract
  (Record
    cycles: [Integer default: 1]))

(def RebalanceTriggerRequestContract
  (Record
    max_moves: [Integer default: 0]
    max-moves: [Integer default: 0]
    dry_run:   [Bool    default: #f]
    dry-run:   [Bool    default: #f]))

(def (make-cluster-health-rebalance-state)
  (.o proto-box:            (box HealthRebalanceProto.)
      quarantined-map:      (make-hash-table)
      fail-counts:          (make-hash-table)
      ok-counts:            (make-hash-table)
      sweeps-box:           (box 0)
      auto-quarantines-box: (box 0)
      auto-recoveries-box:  (box 0)
      rebalance-moves-box:  (box 0)
      watch-thread-box:     (box #f)))

(def (%validate-hr-invariants proto)
  (unless (.ref proto 'emmu-native-only)
    (error "cluster-health-rebalance: emmu-native-only must remain true"))
  (unless (.ref proto 'forbid-quarantine-last-healthy)
    (error "cluster-health-rebalance: forbid-quarantine-last-healthy must remain true"))
  (unless (.ref proto 'require-envelope-seal)
    (error "cluster-health-rebalance: require-envelope-seal must remain true"))
  (let ((wi (.ref proto 'watch-interval-ms))
        (ut (.ref proto 'unhealthy-threshold))
        (rt (.ref proto 'recovery-threshold))
        (st (.ref proto 'skew-threshold))
        (mm (.ref proto 'max-rebalance-moves)))
    (unless (and (integer? wi) (>= wi 100) (<= wi 300000))
      (error "cluster-health-rebalance: watch-interval-ms out of range [100, 300000]" wi))
    (unless (and (integer? ut) (>= ut 1) (<= ut 32))
      (error "cluster-health-rebalance: unhealthy-threshold out of range [1, 32]" ut))
    (unless (and (integer? rt) (>= rt 1) (<= rt 32))
      (error "cluster-health-rebalance: recovery-threshold out of range [1, 32]" rt))
    (unless (and (integer? st) (>= st 2) (<= st 1024))
      (error "cluster-health-rebalance: skew-threshold out of range [2, 1024]" st))
    (unless (and (integer? mm) (>= mm 1) (<= mm 4096))
      (error "cluster-health-rebalance: max-rebalance-moves out of range [1, 4096]" mm)))
  proto)

(def (cluster-health-rebalance-proto-default)
  HealthRebalanceProto.)

(def (cluster-health-rebalance-proto-load-file path (base HealthRebalanceProto.))
  (let* ((dir   (path-directory path))
         (fname (path-strip-directory path))
         (layer (json-proto-at ClusterHealthRebalanceContract fname (if (string=? dir "") "." dir))))
    (%validate-hr-invariants (proto-compose layer base))))

(def (cluster-health-rebalance-proto-load-datum datum (base HealthRebalanceProto.) source: (source "<datum>"))
  (let ((layer (json-proto-datum ClusterHealthRebalanceContract datum source: source)))
    (%validate-hr-invariants (proto-compose layer base))))

(def (cluster-health-rebalance-proto->json proto)
  (proto->json-hash ClusterHealthRebalanceContract proto))

(def (cluster-health-rebalance-unified-interface-json rpolicy hproto mproto hrproto policy-ver pool-ver backend-protocols-hash)
  (let* ((iface (proto-compose
                  (.o policy-version:     policy-ver
                      pool-version:       pool-ver
                      router-policy:      rpolicy
                      state-handoff:      hproto
                      cluster-membership: mproto
                      health-rebalance:   hrproto)
                  ClusterUnifiedControlInterfaceBase.))
         (out   (proto->json-hash ClusterUnifiedControlInterfaceContract iface)))
    (hash-put! out "ok" #t)
    (when (hash-table? backend-protocols-hash)
      (hash-put! out "serving_protocols" backend-protocols-hash))
    (hash-put! out "endpoints"
      (list->hash-table
        `(("responses"             . "/v1/responses")
          ("protocols"             . "/v1/protocols")
          ("cluster_interface"     . ,(.ref hproto 'interface-endpoint))
          ("cluster_policy"        . "/v1/cluster/policy")
          ("cache_affinity"        . ,(.ref rpolicy 'probe-endpoint))
          ("state_export"          . ,(.ref hproto 'export-endpoint))
          ("state_import"          . ,(.ref hproto 'import-endpoint))
          ("state_evict"           . ,(.ref hrproto 'evict-endpoint))
          ("state_inventory"       . ,(.ref mproto 'inventory-endpoint))
          ("state_handoff_load"    . "/admin/cluster/state-handoff/load")
          ("nodes_register"        . ,(.ref mproto 'register-endpoint))
          ("nodes_drain"           . ,(.ref mproto 'drain-endpoint))
          ("nodes_deregister"      . ,(.ref mproto 'deregister-endpoint))
          ("membership_load"       . "/admin/cluster/membership/load")
          ("health_sweep"          . ,(.ref hrproto 'sweep-endpoint))
          ("rebalance"             . ,(.ref hrproto 'rebalance-endpoint))
          ("health_rebalance_load" . ,(.ref hrproto 'watch-load-endpoint))
          ("metrics"               . "/metrics"))))
    out))

(def (%hr-with-lock r thunk)
  (let ((mtx (.@ r mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      thunk
      (lambda () (mutex-unlock! mtx)))))

(def (%hr-state r) (.@ r health-rebalance-state))

(def (cluster-router-backend-quarantined? r bidx)
  (%hr-with-lock r
    (lambda () (and (hash-get (.@ (%hr-state r) quarantined-map) bidx) #t))))

(def (cluster-router-quarantined-count r)
  (%hr-with-lock r
    (lambda () (hash-length (.@ (%hr-state r) quarantined-map)))))

(def (%hr-string-ends-with? s suf)
  (let ((ls (string-length s))
        (lf (string-length suf)))
    (and (>= ls lf)
         (string=? (substring s (- ls lf) ls) suf))))

(def (%hr-rewire-owner! r rid src-idx dst-idx)
  (%hr-with-lock r
    (lambda ()
      (let ((omap (.@ r owner-map))
            (suf  (string-append "::" rid))
            (hits '()))
        (hash-for-each
          (lambda (k v)
            (when (and (= v src-idx) (%hr-string-ends-with? k suf))
              (set! hits (cons k hits))))
          omap)
        (for-each (lambda (k) (hash-put! omap k dst-idx)) hits)
        (length hits)))))

(def (%run-single-health-sweep! r)
  (let* ((hr    (%hr-state r))
         (proto (unbox (.@ hr proto-box)))
         (ut    (.ref proto 'unhealthy-threshold))
         (rt    (.ref proto 'recovery-threshold))
         (flast (.ref proto 'forbid-quarantine-last-healthy))
         (bs    (cluster-router-backends r))
         (obs   (map (lambda (b)
                       (let* ((bidx (router-aref b 'idx 0))
                              (url  (router-aref b 'url ""))
                              (drn  (or (cluster-router-backend-draining? r bidx)
                                        (cluster-router-backend-drained? r bidx)))
                              (res  (router-backend-http-request b "GET" "/readyz" "" #f))
                              (st   (router-aref res 'status 502))
                              (r200 (and (router-aref res 'ok #f) (= st 200)))
                              (slp? (if r200
                                      (let ((sres (router-backend-http-request b "GET" "/is_sleeping" "" (.@ r admin-token))))
                                        (if (and (router-aref sres 'ok #f) (= (router-aref sres 'status 502) 200))
                                          (http-json-extract-bool (http-json-parse (router-aref sres 'body "")) "is_sleeping" #f)
                                          #f))
                                      #f))
                              (rdy? (and r200 (not slp?))))
                         `((idx . ,bidx) (url . ,url) (draining . ,drn) (ready . ,rdy?) (sleeping . ,slp?) (status . ,st))))
                     bs))
         (ready-cnt (let lp ((xs obs) (n 0))
                      (if (null? xs) n
                        (lp (cdr xs)
                            (if (and (router-aref (car xs) 'ready #f)
                                     (not (router-aref (car xs) 'draining #f)))
                              (+ n 1) n))))))
    (%hr-with-lock r
      (lambda ()
        (let ((qmap (.@ hr quarantined-map))
              (fmap (.@ hr fail-counts))
              (omap (.@ hr ok-counts))
              (live-ids (map (lambda (o) (router-aref o 'idx -1)) obs))
              (newly-q 0)
              (newly-r 0)
              (last-guard-blocked 0))
          ;; Prune stale entries for deregistered backends
          (let ((stale '()))
            (hash-for-each (lambda (k _v) (unless (member k live-ids) (set! stale (cons k stale)))) qmap)
            (for-each (lambda (k)
                        (hash-remove! qmap k)
                        (hash-remove! fmap k)
                        (hash-remove! omap k))
                      stale))
          (for-each
            (lambda (o)
              (let ((bidx (router-aref o 'idx 0))
                    (drn  (router-aref o 'draining #f))
                    (rdy? (router-aref o 'ready #f)))
                (unless drn
                  (if rdy?
                    (let ((oks (+ (or (hash-get omap bidx) 0) 1)))
                      (hash-put! fmap bidx 0)
                      (hash-put! omap bidx oks)
                      (when (and (hash-get qmap bidx) (>= oks rt))
                        (hash-remove! qmap bidx)
                        (set! newly-r (+ newly-r 1))
                        (set-box! (.@ hr auto-recoveries-box) (+ (unbox (.@ hr auto-recoveries-box)) 1))
                        (set-box! (.@ r pool-version-box) (+ (unbox (.@ r pool-version-box)) 1))))
                    (let ((fails (+ (or (hash-get fmap bidx) 0) 1)))
                      (hash-put! omap bidx 0)
                      (hash-put! fmap bidx fails)
                      (when (and (not (hash-get qmap bidx)) (>= fails ut))
                        (if (and flast (<= ready-cnt 0))
                          (set! last-guard-blocked (+ last-guard-blocked 1))
                          (begin
                            (hash-put! qmap bidx #t)
                            (set! newly-q (+ newly-q 1))
                            (set-box! (.@ hr auto-quarantines-box) (+ (unbox (.@ hr auto-quarantines-box)) 1))
                            (set-box! (.@ r pool-version-box) (+ (unbox (.@ r pool-version-box)) 1))))))))))
            obs)
          (set-box! (.@ hr sweeps-box) (+ (unbox (.@ hr sweeps-box)) 1))
          (set-box! (.@ r last-healthy-box) ready-cnt)
          `((ok . #t)
            (sweeps . ,(unbox (.@ hr sweeps-box)))
            (healthy-backends . ,ready-cnt)
            (quarantined-backends . ,(hash-length qmap))
            (newly-quarantined . ,newly-q)
            (newly-recovered . ,newly-r)
            (last-healthy-guard-blocked . ,last-guard-blocked)
            (pool-version . ,(unbox (.@ r pool-version-box)))))))))

(def (cluster-router-health-sweep! r (cycles 1))
  (let ((n (max 1 (min 16 (if (integer? cycles) cycles 1)))))
    (let lp ((i 0) (last '((ok . #t))))
      (if (>= i n)
        last
        (lp (+ i 1) (%run-single-health-sweep! r))))))

(def (cluster-health-watch-start! r)
  (let* ((hr (%hr-state r))
         (th (make-thread
               (lambda ()
                 (let lp ()
                   (when (unbox (.@ r running-box))
                     (let* ((proto (unbox (.@ hr proto-box)))
                            (ms    (max 200 (.ref proto 'watch-interval-ms)))
                            (steps (max 1 (quotient ms 200))))
                       (let slp ((k 0))
                         (when (and (< k steps) (unbox (.@ r running-box)))
                           (thread-sleep! 0.2)
                           (slp (+ k 1))))
                       (when (unbox (.@ r running-box))
                         (with-exception-catcher (lambda (_e) #f)
                           (lambda () (%run-single-health-sweep! r)))
                         (lp)))))))))
    (set-box! (.@ hr watch-thread-box) th)
    (thread-start! th)
    th))

(def (cluster-health-watch-stop! r)
  (let* ((hr (%hr-state r))
         (th (unbox (.@ hr watch-thread-box))))
    (when th
      (with-exception-catcher (lambda (_e) #f) (lambda () (thread-join! th 1.0)))
      (set-box! (.@ hr watch-thread-box) #f))
    #t))

(def (%compute-skew entries)
  (if (null? entries)
    (values 0 0 0)
    (let lp ((xs (cdr entries))
             (mn (unbox (router-aref (car entries) 'count-box (box 0))))
             (mx (unbox (router-aref (car entries) 'count-box (box 0)))))
      (if (null? xs)
        (values mn mx (- mx mn))
        (let ((c (unbox (router-aref (car xs) 'count-box (box 0)))))
          (lp (cdr xs) (min mn c) (max mx c)))))))

(def (%pick-extreme entries want-max?)
  (let lp ((xs (cdr entries)) (best (car entries)))
    (if (null? xs)
      best
      (let* ((cur (car xs))
             (cb  (unbox (router-aref best 'count-box (box 0))))
             (cc  (unbox (router-aref cur 'count-box (box 0)))))
        (lp (cdr xs)
            (if (if want-max? (> cc cb) (< cc cb)) cur best))))))

(def (cluster-router-rebalance-cluster! r req-max-moves dry-run? probe-fn update-snap-fn)
  (let* ((hr      (%hr-state r))
         (hrproto (unbox (.@ hr proto-box)))
         (policy  (unbox (.@ r policy-box)))
         (hproto  (unbox (.@ r handoff-proto-box)))
         (mproto  (unbox (.@ r membership-proto-box)))
         (adm-tok (.@ r admin-token))
         (probes  (probe-fn r policy "qwen4-35b-a3b" "" "" adm-tok))
         (_       (update-snap-fn r probes))
         (active  (let lp ((xs probes) (out '()))
                    (if (null? xs) (reverse out)
                      (lp (cdr xs)
                          (if (router-aref (car xs) 'healthy #f) (cons (car xs) out) out))))))
    (if (< (length active) 2)
      `((ok . #t) (status . 200) (rebalanced . #f) (dry-run . ,dry-run?)
        (reason . "insufficient_healthy_backends") (skew-before . 0) (skew-after . 0)
        (planned-moves . 0) (moves-executed . 0) (plan . ())
        (pool-version . ,(unbox (.@ r pool-version-box))))
      (let* ((inv-ep (.ref mproto 'inventory-endpoint))
             (entries
               (let lp ((xs active) (out '()))
                 (if (null? xs) (reverse out)
                   (let* ((pr  (car xs))
                          (b   (router-aref pr 'backend #f))
                          (res (router-backend-http-request b "GET" inv-ep "" adm-tok)))
                     (if (and (router-aref res 'ok #f) (= (router-aref res 'status 502) 200))
                       (let* ((obj  (http-json-parse (router-aref res 'body "")))
                              (raw  (hash-get obj "items"))
                              (itms (if (list? raw) raw '())))
                         (lp (cdr xs)
                             (cons `((backend   . ,b)
                                     (idx       . ,(router-aref pr 'idx 0))
                                     (node-id   . ,(router-aref pr 'node-id ""))
                                     (items-box . ,(box itms))
                                     (count-box . ,(box (length itms))))
                                   out)))
                       (lp (cdr xs) out)))))))
        (if (< (length entries) 2)
          '((ok . #f) (status . 502) (error . "inventory_fetch_failed"))
          (let-values (((_mn0 _mx0 skew-before) (%compute-skew entries)))
            (let* ((thresh (.ref hrproto 'skew-threshold))
                   (cap-hi (.ref hrproto 'max-rebalance-moves))
                   (cap    (if (and (integer? req-max-moves) (> req-max-moves 0))
                             (min req-max-moves cap-hi)
                             cap-hi)))
              (if (< skew-before thresh)
                `((ok . #t) (status . 200) (rebalanced . #f) (dry-run . ,dry-run?)
                  (reason . "within_skew_threshold") (skew-before . ,skew-before)
                  (skew-after . ,skew-before) (planned-moves . 0) (moves-executed . 0)
                  (plan . ()) (pool-version . ,(unbox (.@ r pool-version-box))))
                (let ((plan '()))
                  (let plan-lp ((k 0))
                    (when (< k cap)
                      (let* ((src   (%pick-extreme entries #t))
                             (dst   (%pick-extreme entries #f))
                             (sc    (unbox (router-aref src 'count-box (box 0))))
                             (dc    (unbox (router-aref dst 'count-box (box 0))))
                             (sitms (unbox (router-aref src 'items-box (box '())))))
                        (when (and (>= (- sc dc) 2) (pair? sitms))
                          (let* ((it  (car sitms))
                                 (rid (http-json-extract-str it "response_id" ""))
                                 (dom (http-json-extract-int it "tenant_domain" 0)))
                            (set-box! (router-aref src 'items-box (box '())) (cdr sitms))
                            (set-box! (router-aref src 'count-box (box 0)) (- sc 1))
                            (set-box! (router-aref dst 'count-box (box 0)) (+ dc 1))
                            (set! plan (cons `((rid . ,rid) (dom . ,dom) (src . ,src) (dst . ,dst)) plan))
                            (plan-lp (+ k 1)))))))
                  (let-values (((_mn1 _mx1 skew-proj) (%compute-skew entries)))
                    (let ((ordered-plan (reverse plan)))
                      (if dry-run?
                        `((ok . #t) (status . 200) (rebalanced . #f) (dry-run . #t)
                          (reason . "dry_run_preview")
                          (skew-before . ,skew-before) (skew-after . ,skew-proj)
                          (planned-moves . ,(length ordered-plan)) (moves-executed . 0)
                          (plan . ,(map (lambda (m)
                                          (list->hash-table
                                            `(("response_id"    . ,(router-aref m 'rid ""))
                                              ("source_node_id" . ,(router-aref (router-aref m 'src '()) 'node-id ""))
                                              ("target_node_id" . ,(router-aref (router-aref m 'dst '()) 'node-id "")))))
                                        ordered-plan))
                          (pool-version . ,(unbox (.@ r pool-version-box))))
                        (let ((exp-ep (.ref hproto 'export-endpoint))
                              (imp-ep (.ref hproto 'import-endpoint))
                              (ev-ep  (.ref hrproto 'evict-endpoint))
                              (moved  0)
                              (failed 0)
                              (done-list '()))
                          (for-each
                            (lambda (m)
                              (let* ((rid     (router-aref m 'rid ""))
                                     (dom     (router-aref m 'dom 0))
                                     (src     (router-aref m 'src '()))
                                     (dst     (router-aref m 'dst '()))
                                     (src-b   (router-aref src 'backend #f))
                                     (dst-b   (router-aref dst 'backend #f))
                                     (src-idx (router-aref src 'idx 0))
                                     (dst-idx (router-aref dst 'idx 0))
                                     (src-nid (router-aref src 'node-id ""))
                                     (dst-nid (router-aref dst 'node-id ""))
                                     (exp-req (http-json-encode
                                                (list->hash-table
                                                  `(("response_id"            . ,rid)
                                                    ("expected_tenant_domain" . ,dom)))))
                                     (exp-res (router-backend-http-request src-b "POST" exp-ep exp-req adm-tok)))
                                (if (not (and (router-aref exp-res 'ok #f) (= (router-aref exp-res 'status 502) 200)))
                                  (set! failed (+ failed 1))
                                  (let* ((eobj    (http-json-parse (router-aref exp-res 'body "")))
                                         (env     (hash-get eobj "envelope"))
                                         (seal    (http-json-extract-str eobj "envelope_sha256" ""))
                                         (seal-ok (or (not (.ref hrproto 'require-envelope-seal))
                                                      (= (string-length seal) 64)))
                                         (imp-req (if (and seal-ok (hash-table? env))
                                                    (http-json-encode (list->hash-table `(("envelope" . ,env))))
                                                    ""))
                                         (imp-res (if (> (string-length imp-req) 0)
                                                    (router-backend-http-request dst-b "POST" imp-ep imp-req adm-tok)
                                                    '((ok . #f) (status . 502)))))
                                    (if (not (and (router-aref imp-res 'ok #f) (= (router-aref imp-res 'status 502) 200)))
                                      (set! failed (+ failed 1))
                                      (begin
                                        ;; Phase 3 commit: evict from source ONLY after target SHA-256 import succeeded!
                                        (router-backend-http-request src-b "POST" ev-ep exp-req adm-tok)
                                        (%hr-rewire-owner! r rid src-idx dst-idx)
                                        (set! moved (+ moved 1))
                                        (set! done-list
                                          (cons (list->hash-table
                                                  `(("response_id"     . ,rid)
                                                    ("source_node_id"  . ,src-nid)
                                                    ("target_node_id"  . ,dst-nid)
                                                    ("envelope_sha256" . ,seal)))
                                                done-list))))))))
                            ordered-plan)
                          (let ((pver (%hr-with-lock r
                                        (lambda ()
                                          (when (> moved 0)
                                            (set-box! (.@ hr rebalance-moves-box)
                                                      (+ (unbox (.@ hr rebalance-moves-box)) moved))
                                            (set-box! (.@ r state-migrations-box)
                                                      (+ (unbox (.@ r state-migrations-box)) moved))
                                            (set-box! (.@ r pool-version-box)
                                                      (+ (unbox (.@ r pool-version-box)) 1)))
                                          (unbox (.@ r pool-version-box))))))
                            `((ok . ,(= failed 0)) (status . ,(if (= failed 0) 200 502))
                              (rebalanced . ,(> moved 0)) (dry-run . #f)
                              (reason . ,(if (= failed 0) "rebalanced" "partial_rebalance_failed"))
                              (skew-before . ,skew-before) (skew-after . ,skew-proj)
                              (planned-moves . ,(length ordered-plan))
                              (moves-executed . ,moved) (failed-moves . ,failed)
                              (plan . ,(reverse done-list))
                              (pool-version . ,pver))))))))))))))))

(def (cluster-router-reload-health-rebalance-proto! r path: (p #f) datum: (d #f))
  (%hr-with-lock r
    (lambda ()
      (with-exception-catcher
        (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
        (lambda ()
          (let* ((hr   (%hr-state r))
                 (base (unbox (.@ hr proto-box)))
                 (nxt  (cond
                        ((and (string? p) (> (string-length p) 0))
                         (cluster-health-rebalance-proto-load-file p base))
                        ((hash-table? d)
                         (cluster-health-rebalance-proto-load-datum d base source: "admin-http"))
                        (else (error "missing_path_or_spec")))))
            (set-box! (.@ hr proto-box) nxt)
            `((ok . #t) (status . 200)
              (watch-id . ,(.ref nxt 'watch-id))
              (health-rebalance-json . ,(cluster-health-rebalance-proto->json nxt)))))))))

(def (cluster-health-rebalance-stats-alist r)
  (let ((hr (%hr-state r)))
    `((quarantined-backends . ,(cluster-router-quarantined-count r))
      (health-sweeps        . ,(unbox (.@ hr sweeps-box)))
      (auto-quarantines     . ,(unbox (.@ hr auto-quarantines-box)))
      (auto-recoveries      . ,(unbox (.@ hr auto-recoveries-box)))
      (rebalance-moves      . ,(unbox (.@ hr rebalance-moves-box))))))

(def (cluster-health-rebalance-format-metrics r)
  (let* ((st (cluster-health-rebalance-stats-alist r))
         (g  (lambda (k) (number->string (router-aref st k 0)))))
    (string-append
      "# TYPE epp_router_quarantined_backends gauge\n"
      "epp_router_quarantined_backends " (g 'quarantined-backends) "\n"
      "# TYPE epp_router_health_sweeps_total counter\n"
      "epp_router_health_sweeps_total " (g 'health-sweeps) "\n"
      "# TYPE epp_router_auto_quarantines_total counter\n"
      "epp_router_auto_quarantines_total " (g 'auto-quarantines) "\n"
      "# TYPE epp_router_auto_recoveries_total counter\n"
      "epp_router_auto_recoveries_total " (g 'auto-recoveries) "\n"
      "# TYPE epp_router_rebalance_moves_total counter\n"
      "epp_router_rebalance_moves_total " (g 'rebalance-moves) "\n")))

(def (%hr-status-str code)
  (case code
    ((200) "200 OK")
    ((400) "400 Bad Request")
    ((403) "403 Forbidden")
    ((502) "502 Bad Gateway")
    (else  "500 Internal Server Error")))

(def (%hr-decode-req contract body)
  (with-exception-catcher
    (lambda (e) `((ok . #f) (error . ,(with-output-to-string (lambda () (display e))))))
    (lambda ()
      (let* ((raw   (if (and (string? body) (> (string-length body) 0)) body "{}"))
             (obj   (http-json-parse raw))
             (proto (json-proto-datum contract obj source: "admin-http")))
        `((ok . #t) (proto . ,proto))))))

(def (%hr-slot proto k dflt)
  (with-exception-catcher (lambda (_e) dflt) (lambda () (.ref proto k))))

(def (cluster-health-rebalance-try-http-route! r conn method path body bearer-tok admin-ok? probe-fn update-snap-fn)
  (let ((post? (string=? method "POST")))
    (cond
     ((and post? (string=? path "/admin/cluster/health/sweep"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((dec (%hr-decode-req HealthSweepRequestContract body)))
          (if (not (router-aref dec 'ok #f))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref dec 'error "invalid_sweep_payload")))))
            (let* ((p      (router-aref dec 'proto #f))
                   (cycles (%hr-slot p 'cycles 1))
                   (res    (cluster-router-health-sweep! r cycles)))
              (http-write-json-response conn "200 OK"
                (list->hash-table
                  `(("ok"                         . #t)
                    ("cache_engine"               . "emmu-cache")
                    ("sweeps"                     . ,(router-aref res 'sweeps 0))
                    ("healthy_backends"           . ,(router-aref res 'healthy-backends 0))
                    ("quarantined_backends"       . ,(router-aref res 'quarantined-backends 0))
                    ("newly_quarantined"          . ,(router-aref res 'newly-quarantined 0))
                    ("newly_recovered"            . ,(router-aref res 'newly-recovered 0))
                    ("last_healthy_guard_blocked" . ,(router-aref res 'last-healthy-guard-blocked 0))
                    ("pool_version"               . ,(router-aref res 'pool-version 1)))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/rebalance"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let ((dec (%hr-decode-req RebalanceTriggerRequestContract body)))
          (if (not (router-aref dec 'ok #f))
            (http-write-json-response conn "400 Bad Request"
              (list->hash-table `(("ok" . #f) ("error" . ,(router-aref dec 'error "invalid_rebalance_payload")))))
            (let* ((p      (router-aref dec 'proto #f))
                   (m1     (%hr-slot p 'max_moves 0))
                   (m2     (%hr-slot p 'max-moves 0))
                   (mm     (if (> m1 0) m1 m2))
                   (dry?   (or (%hr-slot p 'dry_run #f) (%hr-slot p 'dry-run #f)))
                   (res    (cluster-router-rebalance-cluster! r mm dry? probe-fn update-snap-fn))
                   (st     (router-aref res 'status 200)))
              (http-write-json-response conn (%hr-status-str st)
                (list->hash-table
                  `(("ok"             . ,(router-aref res 'ok #f))
                    ("cache_engine"   . "emmu-cache")
                    ("rebalanced"     . ,(router-aref res 'rebalanced #f))
                    ("dry_run"        . ,(router-aref res 'dry-run #f))
                    ("reason"         . ,(router-aref res 'reason ""))
                    ("skew_before"    . ,(router-aref res 'skew-before 0))
                    ("skew_after"     . ,(router-aref res 'skew-after 0))
                    ("planned_moves"  . ,(router-aref res 'planned-moves 0))
                    ("moves_executed" . ,(router-aref res 'moves-executed 0))
                    ("plan"           . ,(router-aref res 'plan '()))
                    ("pool_version"   . ,(router-aref res 'pool-version 1)))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/health-rebalance/load"))
      (if (not admin-ok?)
        (http-write-json-response conn "403 Forbidden"
          (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
        (let* ((obj  (http-json-parse body))
               (pstr (http-json-extract-str obj "path" ""))
               (spec (hash-get obj "spec"))
               (res  (cond
                      ((> (string-length pstr) 0) (cluster-router-reload-health-rebalance-proto! r path: pstr))
                      ((hash-table? spec)         (cluster-router-reload-health-rebalance-proto! r datum: spec))
                      (else '((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
          (http-write-json-response conn (%hr-status-str (router-aref res 'status 400))
            (if (router-aref res 'ok #f)
              (list->hash-table
                `(("ok"               . #t)
                  ("cache_engine"     . "emmu-cache")
                  ("watch_id"         . ,(router-aref res 'watch-id ""))
                  ("health_rebalance" . ,(router-aref res 'health-rebalance-json (make-hash-table)))))
              (list->hash-table
                `(("ok" . #f) ("error" . ,(router-aref res 'error "invalid_health_rebalance_proto"))))))))
      #t)
     (else #f))))

(def (cluster-health-rebalance-contract-admitted?
      native-only planes-disjoint proto-loaded proto-inherit iface-has-hr
      proto-ov-200 proto-bad-400 nonadm-403 crashes deadlocks
      dry-run-200 dry-run-zero-mut rebal-200 rebal-moves skew-reduced
      post-sync-200 post-sse-200 post-xm-ok post-deltas post-done xt-404
      quarantine-ok skip-hot-ok last-guard-ok auto-rec-ok pver-mono
      metrics-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint proto-loaded proto-inherit iface-has-hr
                      proto-ov-200 proto-bad-400 nonadm-403 crashes deadlocks
                      dry-run-200 dry-run-zero-mut rebal-200 rebal-moves skew-reduced
                      post-sync-200 post-sse-200 post-xm-ok post-deltas post-done xt-404
                      quarantine-ok skip-hot-ok last-guard-ok auto-rec-ok pver-mono
                      metrics-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-health-rebalance-admitted v) 1)))
