;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto
;;; Background Health Watch, Automatic Unhealthy-Node Quarantine / Recovery
;;; Circuit Breaker & Proactive Two-Phase Skew-Aware Affinity Rebalance
;;; (K8s GIE InferencePool / SGLang Router Control Plane / Mooncake Store
;;; Aligned; `server/http-plane/features/cluster-gateway/cluster-health-rebalance.ss`, `REQ-IDWR-98`,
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
        cluster-health-rebalance-contract-admitted?
        cluster-health-rebalance-fault-count reset-cluster-health-rebalance-fault-count!)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-predicate!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-take!))

(def *cluster-health-rebalance-fault-count* (make-atomic-fxbox 0))
(def (cluster-health-rebalance-fault-count) (atomic-fxbox-ref *cluster-health-rebalance-fault-count* (memory-order acquire)))
(def (reset-cluster-health-rebalance-fault-count!) (atomic-fxbox-set! *cluster-health-rebalance-fault-count* 0 (memory-order release)) (void))
(def (%cluster-health-rebalance-record-fault-false! _e) (atomic-fxbox-fetch-add! *cluster-health-rebalance-fault-count* 1 (memory-order relaxed)) #f)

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

;; True `object` incremental inheritance derived from `Record` defaults (zero field duplication!).
(def ClusterHealthRebalanceBase.
  (.+ (record-defaults ClusterHealthRebalanceContract)
      (.o watch-id: "k8s-gie-health-rebalance-base")))

(def HealthRebalanceProto.
  (proto-compose
    (json-proto ClusterHealthRebalanceContract "./protocols/cluster-health-rebalance.json")
    ClusterHealthRebalanceBase.))

;; True incremental extension of 3-way `ClusterRouterInterfaceContract` into 4-way!
(def ClusterUnifiedControlInterfaceContract
  (record-extend ClusterRouterInterfaceContract
    (Record health-rebalance: [ClusterHealthRebalanceContract default: ClusterHealthRebalanceBase.])))

(.def (ClusterUnifiedControlInterfaceBase. self [ClusterRouterInterfaceBase.])
  health-rebalance: HealthRebalanceProto.)

(def HealthSweepRequestContract (Record cycles: [Integer default: 1]))
(def RebalanceTriggerRequestContract
  (Record max_moves: [Integer default: 0] max-moves: [Integer default: 0] dry_run: [Bool default: #f] dry-run: [Bool default: #f]))

(def (%validate-hr-invariants proto)
  (let ((wi (.ref proto 'watch-interval-ms)) (ut (.ref proto 'unhealthy-threshold))
        (rt (.ref proto 'recovery-threshold)) (st (.ref proto 'skew-threshold))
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

(.def (ClusterHealthRebalance. self [ControlPlaneProtocolBase.])
  role:          'background-health-watch-quarantine-and-rebalance
  contract:      ClusterHealthRebalanceContract
  base-proto:    ClusterHealthRebalanceBase.
  default-layer: (json-proto ClusterHealthRebalanceContract "./protocols/cluster-health-rebalance.json")
  state-slot:    'health-rebalance-state
  id-slot:       'watch-id
  id-key:        "watch_id"
  proto-key:     "health_rebalance"
  reload-error:  "invalid_health_rebalance_proto"
  validate!:     %validate-hr-invariants)

(def (make-cluster-health-rebalance-state)
  (.o proto-box:            (make-atomic-box (.call ClusterHealthRebalance. default-proto))
      quarantined-map:      (make-hash-table)
      fail-counts:          (make-hash-table)
      ok-counts:            (make-hash-table)
      sweeps-box:           (make-atomic-box 0)
      auto-quarantines-box: (make-atomic-box 0)
      auto-recoveries-box:  (make-atomic-box 0)
      rebalance-moves-box:  (make-atomic-box 0)
      watch-thread-box:     (make-atomic-box #f)))

(def (cluster-health-rebalance-proto-default)
  (.call ClusterHealthRebalance. default-proto))

(def (cluster-health-rebalance-proto-load-file path (base #f))
  (.call ClusterHealthRebalance. load-file path base))

(def (cluster-health-rebalance-proto-load-datum datum (base #f) source: (source "<datum>"))
  (.call ClusterHealthRebalance. load-datum datum base source))

(def (cluster-health-rebalance-proto->json proto)
  (.call ClusterHealthRebalance. ->json proto))

;; Incremental 4-way interface projection extending 3-way `cluster-router-unified-interface-json`.
(def (cluster-health-rebalance-unified-interface-json rpolicy hproto mproto hrproto policy-ver pool-ver backend-protocols-hash)
  (let* ((out (cluster-router-unified-interface-json rpolicy hproto mproto policy-ver pool-ver backend-protocols-hash))
         (eps (hash-get out "endpoints")))
    (hash-put! out "health-rebalance" (.call ClusterHealthRebalance. ->json hrproto))
    (when (hash-table? eps)
      (hash-put! eps "state_evict"           (.ref hrproto 'evict-endpoint))
      (hash-put! eps "health_sweep"          (.ref hrproto 'sweep-endpoint))
      (hash-put! eps "rebalance"             (.ref hrproto 'rebalance-endpoint))
      (hash-put! eps "health_rebalance_load" (.ref hrproto 'watch-load-endpoint)))
    out))

(def (%hr-with-lock r thunk)
  (.call ClusterHealthRebalance. with-lock r thunk))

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
         (string-suffix? suf s))))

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

(def (%hr-hex64-str? s)
  (and (string? s)
       (fx= (string-length s) 64)
       (let lp ((i 0))
         (if (fx>= i 64)
           #t
           (let ((c (string-ref s i)))
             (if (or (and (char>=? c #\0) (char<=? c #\9))
                     (and (char>=? c #\a) (char<=? c #\f))
                     (and (char>=? c #\A) (char<=? c #\F)))
               (lp (fx+ i 1))
               #f))))))

(def (%run-single-health-sweep! r)
  (let* ((hr    (%hr-state r))
         (proto (atomic-box-ref (.@ hr proto-box)))
         (ut    (.ref proto 'unhealthy-threshold))
         (rt    (.ref proto 'recovery-threshold))
         (flast (.ref proto 'forbid-quarantine-last-healthy))
         (bs    (cluster-router-backends r))
         (obs   (map (lambda (b)
                       (let* ((bidx (router-aref b 'idx 0))
                              (url  (router-aref b 'url ""))
                              (drng (cluster-router-backend-draining? r bidx))
                              (drnd (cluster-router-backend-drained? r bidx))
                              (drn  (or drng drnd))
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
                         `((idx . ,bidx) (url . ,url) (draining . ,drn)
                           (draining-only . ,drng) (drained-only . ,drnd)
                           (ready . ,rdy?) (sleeping . ,slp?) (status . ,st))))
                     bs)))
    (%hr-with-lock r
      (lambda ()
        (let ((qmap (.@ hr quarantined-map))
              (fmap (.@ hr fail-counts))
              (omap (.@ hr ok-counts))
              (live-ids (map (lambda (o) (router-aref o 'idx -1)) obs))
              (ready-ids '())
              (drng-ids '())
              (drnd-ids '())
              (slp-ids '())
              (q-ids '())
              (rec-rdy-ids '())
              (fail-br-ids '())
              (newly-q 0)
              (newly-r 0))
          ;; Prune stale entries for deregistered backends
          (let ((stale '()))
            (hash-for-each (lambda (k _v) (unless (member k live-ids) (set! stale (cons k stale)))) qmap)
            (for-each (lambda (k)
                        (hash-remove! qmap k)
                        (hash-remove! fmap k)
                        (hash-remove! omap k))
                      stale))
          ;; Update consecutive ok/fail counters and build EDB facts for Ascent oracle
          (for-each
            (lambda (o)
              (let ((bidx (router-aref o 'idx 0))
                    (drn  (router-aref o 'draining #f))
                    (drng (router-aref o 'draining-only #f))
                    (drnd (router-aref o 'drained-only #f))
                    (slp? (router-aref o 'sleeping #f))
                    (rdy? (router-aref o 'ready #f))
                    (is-q (and (hash-get qmap (router-aref o 'idx 0)) #t)))
                (when rdy? (set! ready-ids (cons bidx ready-ids)))
                (when drng (set! drng-ids (cons bidx drng-ids)))
                (when drnd (set! drnd-ids (cons bidx drnd-ids)))
                (when slp? (set! slp-ids (cons bidx slp-ids)))
                (when is-q (set! q-ids (cons bidx q-ids)))
                (unless drn
                  (if rdy?
                    (let ((oks (+ (or (hash-get omap bidx) 0) 1)))
                      (hash-put! fmap bidx 0)
                      (hash-put! omap bidx oks)
                      (when (and is-q (>= oks rt))
                        (set! rec-rdy-ids (cons bidx rec-rdy-ids))))
                    (let ((fails (+ (or (hash-get fmap bidx) 0) 1)))
                      (hash-put! omap bidx 0)
                      (hash-put! fmap bidx fails)
                      (when (and (not is-q) (>= fails ut))
                        (set! fail-br-ids (cons bidx fail-br-ids))))))))
            obs)
          ;; Stratified `:gerbil-ascent` health/quarantine governance fixpoint (ADR-0181, REQ-JPROTO-102):
          ;; excludes still-quarantined nodes (`oks < rt`) from `effective_healthy` before enforcing
          ;; `forbid-quarantine-last-healthy`!
          (let* ((ev   (ascent-verify-cluster-health-rebalance
                         live-ids ready-ids drng-ids drnd-ids slp-ids
                         q-ids rec-rdy-ids fail-br-ids flast))
                 (rec  (cdr (assoc 'eligible-recover ev)))
                 (qadm (cdr (assoc 'quarantine-admitted ev)))
                 (qblk (cdr (assoc 'quarantine-blocked ev)))
                 (eff  (cdr (assoc 'effective-healthy ev)))
                 (eff-cnt (length eff))
                 (last-guard-blocked (length qblk)))
            (for-each
              (lambda (bidx)
                (when (hash-get qmap bidx)
                  (hash-remove! qmap bidx)
                  (set! newly-r (+ newly-r 1))
                  (atomic-box-update! (.@ hr auto-recoveries-box) (lambda (cur) (+ cur 1)))
                  (atomic-box-update! (.@ r pool-version-box) (lambda (cur) (+ cur 1)))))
              rec)
            (for-each
              (lambda (bidx)
                (unless (hash-get qmap bidx)
                  (hash-put! qmap bidx #t)
                  (set! newly-q (+ newly-q 1))
                  (atomic-box-update! (.@ hr auto-quarantines-box) (lambda (cur) (+ cur 1)))
                  (atomic-box-update! (.@ r pool-version-box) (lambda (cur) (+ cur 1)))))
              qadm)
            (atomic-box-update! (.@ hr sweeps-box) (lambda (cur) (+ cur 1)))
            (atomic-fxbox-set! (.@ r last-healthy-atomic) eff-cnt 'release)
            `((ok . #t)
              (sweeps . ,(atomic-box-ref (.@ hr sweeps-box)))
              (healthy-backends . ,eff-cnt)
              (quarantined-backends . ,(hash-length qmap))
              (newly-quarantined . ,newly-q)
              (newly-recovered . ,newly-r)
              (last-healthy-guard-blocked . ,last-guard-blocked)
              (pool-version . ,(atomic-box-ref (.@ r pool-version-box))))))))))

(def (cluster-router-health-sweep! r (cycles 1))
  (let ((n (max 1 (min 16 (if (integer? cycles) cycles 1)))))
    (let lp ((i 0) (last '((ok . #t))))
      (if (>= i n)
        last
        (lp (+ i 1) (%run-single-health-sweep! r))))))

(def (cluster-health-watch-start! r)
  (let* ((hr (%hr-state r))
         (th (host-thread-make
               (lambda ()
                 (let lp ()
                   (when (atomic-box-ref (.@ r running-box) (memory-order acquire))
                     (let* ((proto (atomic-box-ref (.@ hr proto-box)))
                            (ms    (max 200 (.ref proto 'watch-interval-ms)))
                            (steps (max 1 (quotient ms 200))))
                       (let ((watch-latch (create-event-latch 'cluster-health-watch)))
                         (event-latch-wait-predicate!
                           watch-latch
                           (lambda () (not (atomic-box-ref (.@ r running-box) (memory-order acquire))))
                           (/ (exact->inexact ms) 1000.0)
                           0.05))
                       (when (atomic-box-ref (.@ r running-box) (memory-order acquire))
                         (with-exception-catcher %cluster-health-rebalance-record-fault-false!
                           (lambda () (%run-single-health-sweep! r)))
                         (lp)))))))))
    (atomic-box-set! (.@ hr watch-thread-box) th (memory-order release))
    (host-thread-start! th)
    th))

(def (cluster-health-watch-stop! r)
  (let* ((hr (%hr-state r))
         (th (atomic-box-take! (.@ hr watch-thread-box))))
    (when th
      (with-exception-catcher %cluster-health-rebalance-record-fault-false! (lambda () (host-thread-join! th 1.0))))
    #t))

(def (%compute-skew entries)
  (if (null? entries)
    (values 0 0 0)
    (let lp ((xs (cdr entries))
             (mn (atomic-box-ref (router-aref (car entries) 'count-box (make-atomic-box 0))))
             (mx (atomic-box-ref (router-aref (car entries) 'count-box (make-atomic-box 0)))))
      (if (null? xs)
        (values mn mx (- mx mn))
        (let ((c (atomic-box-ref (router-aref (car xs) 'count-box (make-atomic-box 0)))))
          (lp (cdr xs) (min mn c) (max mx c)))))))

(def (%pick-extreme entries want-max?)
  (let lp ((xs (cdr entries)) (best (car entries)))
    (if (null? xs)
      best
      (let* ((cur (car xs))
             (cb  (atomic-box-ref (router-aref best 'count-box (make-atomic-box 0))))
             (cc  (atomic-box-ref (router-aref cur 'count-box (make-atomic-box 0)))))
        (lp (cdr xs)
            (if (if want-max? (> cc cb) (< cc cb)) cur best))))))

(def (cluster-router-rebalance-cluster! r req-max-moves dry-run? probe-fn update-snap-fn)
  (let* ((hr      (%hr-state r))
         (hrproto (atomic-box-ref (.@ hr proto-box)))
         (policy  (car (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
         (hproto  (atomic-box-ref (.@ r handoff-proto-box)))
         (mproto  (atomic-box-ref (.@ r membership-proto-box)))
         (adm-tok (.@ r admin-token))
         (def-mdl (let ((gr (.@ IdwrMeshGatewayFeatures. governed-reload)))
                    (if gr ((.@ gr active-default-model-id) "qwen4-35b-a3b") "qwen4-35b-a3b")))
         (probes  (probe-fn r policy def-mdl "" "" adm-tok))
         (_       (update-snap-fn r probes))
         ;; Filter rebalance candidates strictly through Ascent `rebalance_eligible` (ADR-0181):
         ;; excludes draining, drained, sleeping, and quarantined backends.
         (elig-ids
           (let ((bids '()) (rids '()) (drng '()) (drnd '()) (slps '()) (qids '()))
             (for-each
               (lambda (pr)
                 (let ((idx (router-aref pr 'idx -1)))
                   (when (and (integer? idx) (>= idx 0))
                     (set! bids (cons idx bids))
                     (when (router-aref pr 'healthy #f) (set! rids (cons idx rids)))
                     (when (router-aref pr 'sleeping #f) (set! slps (cons idx slps)))
                     (when (cluster-router-backend-draining? r idx) (set! drng (cons idx drng)))
                     (when (cluster-router-backend-drained? r idx) (set! drnd (cons idx drnd)))
                     (when (cluster-router-backend-quarantined? r idx) (set! qids (cons idx qids))))))
               probes)
             (cdr (assoc 'rebalance-eligible
                         (ascent-verify-cluster-health-rebalance
                           bids rids drng drnd slps qids '() '() #t)))))
         (active  (let lp ((xs probes) (out '()))
                    (if (null? xs) (reverse out)
                      (let ((pr (car xs)))
                        (lp (cdr xs)
                            (if (and (router-aref pr 'healthy #f)
                                     (member (router-aref pr 'idx -1) elig-ids))
                              (cons pr out) out)))))))
    (if (< (length active) 2)
      `((ok . #t) (status . 200) (rebalanced . #f) (dry-run . ,dry-run?)
        (reason . "insufficient_healthy_backends") (skew-before . 0) (skew-after . 0)
        (planned-moves . 0) (moves-executed . 0) (plan . ())
        (pool-version . ,(atomic-box-ref (.@ r pool-version-box))))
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
                                     (items-box . ,(make-atomic-box itms))
                                     (count-box . ,(make-atomic-box (length itms))))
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
                  (plan . ()) (pool-version . ,(atomic-box-ref (.@ r pool-version-box))))
                (let ((plan '()))
                  (let plan-lp ((k 0))
                    (when (< k cap)
                      (let* ((src   (%pick-extreme entries #t))
                             (dst   (%pick-extreme entries #f))
                             (sc    (atomic-box-ref (router-aref src 'count-box (make-atomic-box 0))))
                             (dc    (atomic-box-ref (router-aref dst 'count-box (make-atomic-box 0))))
                             (sitms (atomic-box-ref (router-aref src 'items-box (make-atomic-box '())))))
                        (when (and (>= (- sc dc) 2) (pair? sitms))
                          (let* ((popped (atomic-box-update/old! (router-aref src 'items-box (make-atomic-box '()))
                                           (lambda (cur) (if (pair? cur) (cdr cur) cur))))
                                 (it     (and (pair? popped) (car popped)))
                                 (rid    (if it (http-json-extract-str it "response_id" "") ""))
                                 (dom    (if it (http-json-extract-int it "tenant_domain" 0) 0)))
                            (if (and it (fx> (string-length rid) 0) (integer? dom) (> dom 0))
                              (begin
                                (atomic-box-update! (router-aref src 'count-box (make-atomic-box 0)) (lambda (c) (- c 1)))
                                (atomic-box-update! (router-aref dst 'count-box (make-atomic-box 0)) (lambda (c) (+ c 1)))
                                (set! plan (cons `((rid . ,rid) (dom . ,dom) (src . ,src) (dst . ,dst)) plan))
                                (plan-lp (+ k 1)))
                              (plan-lp k)))))))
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
                          (pool-version . ,(atomic-box-ref (.@ r pool-version-box))))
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
                                                      (%hr-hex64-str? seal)))
                                         (imp-req (if (and seal-ok (hash-table? env))
                                                    (http-json-encode (list->hash-table `(("envelope" . ,env))))
                                                    ""))
                                         (imp-res (if (> (string-length imp-req) 0)
                                                    (router-backend-http-request dst-b "POST" imp-ep imp-req adm-tok)
                                                    '((ok . #f) (status . 502)))))
                                    (if (not (and (router-aref imp-res 'ok #f) (= (router-aref imp-res 'status 502) 200)))
                                      (set! failed (+ failed 1))
                                      (begin
                                        ;; Stage 3 commit: evict from source ONLY after target SHA-256 import succeeded!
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
                                            (atomic-box-update! (.@ hr rebalance-moves-box) (lambda (cur) (+ cur moved)))
                                            (atomic-fxbox-fetch-add! (.@ r state-migrations-atomic) moved 'acquire-release)
                                            (atomic-box-update! (.@ r pool-version-box) (lambda (cur) (+ cur 1))))
                                          (atomic-box-ref (.@ r pool-version-box))))))
                            `((ok . ,(= failed 0)) (status . ,(if (= failed 0) 200 502))
                              (rebalanced . ,(> moved 0)) (dry-run . #f)
                              (reason . ,(if (= failed 0) "rebalanced" "partial_rebalance_failed"))
                              (skew-before . ,skew-before) (skew-after . ,skew-proj)
                              (planned-moves . ,(length ordered-plan))
                              (moves-executed . ,moved) (failed-moves . ,failed)
                              (plan . ,(reverse done-list))
                              (pool-version . ,pver))))))))))))))))

(def (cluster-router-reload-health-rebalance-proto! r path: (p #f) datum: (d #f))
  (let ((res (.call ClusterHealthRebalance. reload! r p d)))
    (if (router-aref res 'ok #f)
      `((ok . #t) (status . 200)
        (watch-id . ,(router-aref res 'proto-id ""))
        (health-rebalance-json . ,(router-aref res 'proto-json (make-hash-table))))
      res)))

(def (cluster-health-rebalance-stats-alist r)
  (let ((hr (%hr-state r)))
    `((quarantined-backends . ,(cluster-router-quarantined-count r))
      (health-sweeps        . ,(atomic-box-ref (.@ hr sweeps-box)))
      (auto-quarantines     . ,(atomic-box-ref (.@ hr auto-quarantines-box)))
      (auto-recoveries      . ,(atomic-box-ref (.@ hr auto-recoveries-box)))
      (rebalance-moves      . ,(atomic-box-ref (.@ hr rebalance-moves-box))))))

(def (cluster-health-rebalance-format-metrics r)
  (let ((st (cluster-health-rebalance-stats-alist r)))
    (.call ClusterHealthRebalance. format-metrics
      `(("epp_router_quarantined_backends"      "gauge"   ,(router-aref st 'quarantined-backends 0))
        ("epp_router_health_sweeps_total"       "counter" ,(router-aref st 'health-sweeps 0))
        ("epp_router_auto_quarantines_total"    "counter" ,(router-aref st 'auto-quarantines 0))
        ("epp_router_auto_recoveries_total"     "counter" ,(router-aref st 'auto-recoveries 0))
        ("epp_router_rebalance_moves_total"     "counter" ,(router-aref st 'rebalance-moves 0))))))

(def (cluster-health-rebalance-try-http-route! r conn method path body _bearer admin-ok? probe-fn update-snap-fn)
  (let ((post? (string=? method "POST"))
        (resp! (lambda (code pairs) (.call ClusterHealthRebalance. json-resp conn code pairs))))
    (cond
     ((and post? (string=? path "/admin/cluster/health/sweep"))
      (if (not admin-ok?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((p   (.call ClusterHealthRebalance. decode-req HealthSweepRequestContract body "admin-http"))
                   (res (cluster-router-health-sweep! r (.ref p 'cycles))))
              (resp! 200
                `(("ok" . #t) ("cache_engine" . "emmu-cache")
                  ("sweeps" . ,(router-aref res 'sweeps 0))
                  ("healthy_backends" . ,(router-aref res 'healthy-backends 0))
                  ("quarantined_backends" . ,(router-aref res 'quarantined-backends 0))
                  ("newly_quarantined" . ,(router-aref res 'newly-quarantined 0))
                  ("newly_recovered" . ,(router-aref res 'newly-recovered 0))
                  ("last_healthy_guard_blocked" . ,(router-aref res 'last-healthy-guard-blocked 0))
                  ("pool_version" . ,(router-aref res 'pool-version 1))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/rebalance"))
      (if (not admin-ok?) (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((p    (.call ClusterHealthRebalance. decode-req RebalanceTriggerRequestContract body "admin-http"))
                   (mm   (if (> (.ref p 'max_moves) 0) (.ref p 'max_moves) (.ref p 'max-moves)))
                   (dry? (or (.ref p 'dry_run) (.ref p 'dry-run)))
                   (res  (cluster-router-rebalance-cluster! r mm dry? probe-fn update-snap-fn)))
              (resp! (router-aref res 'status 200)
                `(("ok" . ,(router-aref res 'ok #f)) ("cache_engine" . "emmu-cache")
                  ("rebalanced" . ,(router-aref res 'rebalanced #f)) ("dry_run" . ,(router-aref res 'dry-run #f))
                  ("reason" . ,(router-aref res 'reason ""))
                  ("skew_before" . ,(router-aref res 'skew-before 0)) ("skew_after" . ,(router-aref res 'skew-after 0))
                  ("planned_moves" . ,(router-aref res 'planned-moves 0))
                  ("moves_executed" . ,(router-aref res 'moves-executed 0))
                  ("plan" . ,(router-aref res 'plan '()))
                  ("pool_version" . ,(router-aref res 'pool-version 1))))))))
      #t)
     ((and post? (string=? path "/admin/cluster/health-rebalance/load"))
      (.call ClusterHealthRebalance. handle-reload-http! r conn body admin-ok?)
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
