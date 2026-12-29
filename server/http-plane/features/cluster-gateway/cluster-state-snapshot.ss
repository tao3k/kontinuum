;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto Durable
;;; Cluster Control-Plane State Persistence, SHA-256-Sealed A/B Checkpoint &
;;; Zero-Loss EPP Router Crash-Restart Recovery (K8s GIE / Envoy HA Persistence
;;; Aligned; `server/http-plane/features/cluster-gateway/cluster-state-snapshot.ss`, `REQ-IDWR-101`,
;;; 290-Mutant / 48th SysML v2 Milestone, Pure Native EMMU Cache,
;;; POO Prototype Method Inheritance + True `object` Incremental Inheritance +
;;; 3-in-1 Unified `json-proto` Decoder, 100% `:std/encoding/json`).

(export ClusterStateSnapshotContract
        ClusterStateSnapshotBase.
        StateSnapshotProto.
        ClusterFullControlPlaneInterfaceContract
        ClusterFullControlPlaneInterfaceBase.
        StateCheckpointRequestContract
        StateRestoreRequestContract
        ClusterStateSnapshot.
        make-cluster-state-snapshot-state
        cluster-state-snapshot-proto-default
        cluster-state-snapshot-proto-load-file
        cluster-state-snapshot-proto-load-datum
        cluster-state-snapshot-proto->json
        cluster-state-snapshot-unified-interface-json
        cluster-state-snapshot-handle-interface!
        cluster-state-snapshot-checkpoint!
        cluster-state-snapshot-verify-file
        cluster-state-snapshot-restore!
        cluster-state-snapshot-on-start!
        cluster-state-snapshot-on-stop!
        cluster-state-snapshot-reload-proto!
        cluster-state-snapshot-stats-alist
        cluster-state-snapshot-format-metrics
        cluster-state-snapshot-try-http-route!
        cluster-state-snapshot-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def SnapshotPersistenceModeType
  (Union (Exactly "atomic-ab-sealed")
         (Exactly "manual-checkpoint")))

(def ClusterStateSnapshotContract
  (Record
    schema-version:                  [String                      default: "1.0"]
    snapshot-id:                     [String                      default: "k8s-gie-controlplane-snapshot-v1"]
    extends:                         [String                      default: "kontinuum-emmu-v1"]
    persistence-mode:                [SnapshotPersistenceModeType default: "atomic-ab-sealed"]
    checkpoint-endpoint:             [String                      default: "/admin/cluster/state/checkpoint"]
    restore-endpoint:                [String                      default: "/admin/cluster/state/restore"]
    verify-endpoint:                 [String                      default: "/admin/cluster/state/verify"]
    load-endpoint:                   [String                      default: "/admin/cluster/state/snapshot-load"]
    require-integrity-seal:          [(Exactly #t)                default: #t]
    keep-backup-generation:          [(Exactly #t)                default: #t]
    auto-restore-on-startup:         [Bool                        default: #t]
    auto-checkpoint-on-stop:         [Bool                        default: #t]
    auto-fallback-to-prev-on-corrupt:[(Exactly #t)                default: #t]
    emmu-native-only:                [(Exactly #t)                default: #t]))

;; True `object` incremental inheritance derived from `Record` defaults (zero field duplication!).
(def ClusterStateSnapshotBase.
  (.+ (record-defaults ClusterStateSnapshotContract)
      (.o snapshot-id: "k8s-gie-controlplane-snapshot-base")))

(def StateSnapshotProto.
  (proto-compose
    (json-proto ClusterStateSnapshotContract "./protocols/cluster-state-snapshot.json")
    ClusterStateSnapshotBase.))

;; True incremental extension of the 6-way interface Contract & Base into 7-way (zero parent field copy!).
(def ClusterFullControlPlaneInterfaceContract
  (record-extend ClusterControlPlaneInterfaceContract
    (Record state-snapshot: [ClusterStateSnapshotContract default: ClusterStateSnapshotBase.])))

(.def (ClusterFullControlPlaneInterfaceBase. self [ClusterControlPlaneInterfaceBase.])
  state-snapshot: ClusterStateSnapshotBase.)

;; Request Contracts hydrate automatically via 3-in-1 `json-proto-decode` (zero `*RequestBase.` needed!).
(def StateCheckpointRequestContract
  (Record path: [String default: ""] reason: [String default: "manual"]))

(def StateRestoreRequestContract
  (Record path: [String default: ""] allow_fallback: [Bool default: #t] allow-fallback: [Bool default: #t]))

;; True POO Prototype Method Inheritance: inherits `default-proto`, `load-file`,
;; `load-datum`, `->json`, `decode-req`, `with-lock`, `status-line`, `json-resp`,
;; `reload!`, `handle-reload-http!`, and `format-metrics` from `ControlPlaneProtocolBase.`.
(.def (ClusterStateSnapshot. self [ControlPlaneProtocolBase.])
  role:          'cluster-controlplane-state-snapshot-persistence
  contract:      ClusterStateSnapshotContract
  base-proto:    ClusterStateSnapshotBase.
  default-layer: (json-proto ClusterStateSnapshotContract "./protocols/cluster-state-snapshot.json")
  state-slot:    'snapshot-state
  id-slot:       'snapshot-id
  id-key:        "snapshot_id"
  proto-key:     "state_snapshot"
  reload-error:  "invalid_state_snapshot_proto"
  validate!:     (lambda (p)
                   (unless (and (string? (.ref p 'snapshot-id)) (> (string-length (.ref p 'snapshot-id)) 0))
                     (error "cluster-state-snapshot: snapshot-id must be non-empty"))
                   (unless (and (string? (.ref p 'checkpoint-endpoint)) (> (string-length (.ref p 'checkpoint-endpoint)) 0))
                     (error "cluster-state-snapshot: checkpoint-endpoint must be non-empty"))
                   p))

(def (cluster-state-snapshot-proto-default)
  (.call ClusterStateSnapshot. default-proto))

(def (cluster-state-snapshot-proto-load-file path (base #f))
  (.call ClusterStateSnapshot. load-file path base))

(def (cluster-state-snapshot-proto-load-datum datum (base #f) source: (src "inline"))
  (.call ClusterStateSnapshot. load-datum datum base src))

(def (cluster-state-snapshot-proto->json p)
  (.call ClusterStateSnapshot. ->json p))

(def (cluster-state-snapshot-reload-proto! r path: (p #f) datum: (d #f))
  (.call ClusterStateSnapshot. reload! r p d))

;; Incremental 7-way interface projection: inherits all 6 parent protocols & endpoints,
;; extending ONLY with `state-snapshot` and its 4 admin endpoints.
(def (cluster-state-snapshot-unified-interface-json
       policy hproto mproto hrproto tgproto roproto ssproto policy-ver pool-ver backend-proto)
  (let* ((out (cluster-rollout-orchestrator-unified-interface-json
                policy hproto mproto hrproto tgproto roproto policy-ver pool-ver backend-proto))
         (eps (hash-get out "endpoints")))
    (hash-put! out "state-snapshot" (.call ClusterStateSnapshot. ->json ssproto))
    (when (hash-table? eps)
      (hash-put! eps "state_checkpoint"    (.ref ssproto 'checkpoint-endpoint))
      (hash-put! eps "state_restore"       (.ref ssproto 'restore-endpoint))
      (hash-put! eps "state_verify"        (.ref ssproto 'verify-endpoint))
      (hash-put! eps "state_snapshot_load" (.ref ssproto 'load-endpoint)))
    out))

(def (cluster-state-snapshot-handle-interface! r conn bearer)
  (let* ((bproto (let lp ((xs (cluster-router-backends r)))
                   (if (null? xs) #f
                     (let ((res (router-backend-http-request (car xs) "GET" "/v1/protocols" ""
                                                             (or bearer (.@ r admin-token)))))
                       (if (and (router-aref res 'ok #f) (= (router-aref res 'status 502) 200))
                         (http-json-parse (router-aref res 'body ""))
                         (lp (cdr xs))))))))
    (let ((psnap (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
      (http-write-json-response conn "200 OK"
        (cluster-state-snapshot-unified-interface-json
          (car psnap)
          (atomic-box-ref (.@ r handoff-proto-box))
          (atomic-box-ref (.@ r membership-proto-box))
          (atomic-box-ref (.@ (.@ r health-rebalance-state) proto-box))
          (traffic-governance-current-proto r)
          (atomic-box-ref (.@ (.@ r rollout-state) proto-box))
          (atomic-box-ref (.@ (.@ r snapshot-state) proto-box))
          (cdr psnap)
          (atomic-box-ref (.@ r pool-version-box))
          bproto)))))

(def (make-cluster-state-snapshot-state (default-path #f))
  (.o proto-box:              (make-atomic-box (.call ClusterStateSnapshot. default-proto))
      state-file-box:         (make-atomic-box (if (and (string? default-path) (> (string-length default-path) 0))
                                     default-path ""))
      gen-box:                (make-atomic-box 0)
      checkpoints-box:        (make-atomic-box 0)
      restores-box:           (make-atomic-box 0)
      tamper-rejects-box:     (make-atomic-box 0)
      backup-fallbacks-box:   (make-atomic-box 0)
      last-seal-box:          (make-atomic-box "")
      last-restored-from-box: (make-atomic-box "none")
      last-restored-b-box:    (make-atomic-box 0)
      last-restored-o-box:    (make-atomic-box 0)))

(def (%ss-sha256-hex str)
  (let ((buf (make-u8vector 64 0)) (out (make-string 64 #\0)))
    (c-kont-idwr-sha256-hex (if (string? str) str "") buf)
    (let lp ((i 0))
      (when (< i 64)
        (string-set! out i (integer->char (u8vector-ref buf i)))
        (lp (+ i 1))))
    out))

(def (%ss-write-atomic-ab! path text keep-backup?)
  (cluster-write-atomic-ab! path text keep-backup? "ss"))

(def (%ss-resolve-path r override-path)
  (if (and (string? override-path) (> (string-length override-path) 0))
    override-path
    (atomic-box-ref (.@ (.@ r snapshot-state) state-file-box))))

(def (%ss-extract-payload-unlocked r next-gen)
  (let* ((b-list (map (lambda (b)
                        (list->hash-table `(("idx" . ,(router-aref b 'idx 0))
                                            ("url" . ,(router-aref b 'url "")))))
                      (atomic-box-ref (.@ r backends-box))))
         (owners (let ((out '()))
                   (hash-for-each
                     (lambda (k v) (set! out (cons (list->hash-table `(("key" . ,k) ("bidx" . ,v))) out)))
                     (.@ r owner-map))
                   out))
         (tgp    (traffic-governance-current-proto r))
         (csnap  (traffic-governance-canary-snapshot r))
         (ro     (.@ r rollout-state)))
    (list->hash-table
      `(("schema_version"        . "1.0")
        ("cache_engine"          . "emmu-cache")
        ("generation"            . ,next-gen)
        ("pool_version"          . ,(atomic-box-ref (.@ r pool-version-box)))
        ("policy_version"        . ,(cdr (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
        ("next_bidx"             . ,(atomic-box-ref (.@ r next-bidx-box)))
        ("backends"              . ,b-list)
        ("owner_map"             . ,owners)
        ("canary_target"         . ,(vector-ref csnap 1))
        ("canary_weight_percent" . ,(vector-ref csnap 2))
        ("fairness"              . ,(list->hash-table
                                      `(("sheddable-max-cluster-inflight" . ,(.ref tgp 'sheddable-max-cluster-inflight))
                                        ("tenant-cluster-max-rpm"         . ,(.ref tgp 'tenant-cluster-max-rpm))
                                        ("tenant-cluster-burst"           . ,(.ref tgp 'tenant-cluster-burst)))))
        ("rollout"               . ,(list->hash-table
                                      `(("phase"             . ,(atomic-box-ref (.@ ro phase-box)))
                                        ("rollout_id"        . ,(atomic-box-ref (.@ ro rollout-id-box)))
                                        ("baseline_url"      . ,(atomic-box-ref (.@ ro baseline-url-box)))
                                        ("baseline_node_id"  . ,(atomic-box-ref (.@ ro baseline-nid-box)))
                                        ("baseline_idx"      . ,(atomic-box-ref (.@ ro baseline-idx-box)))
                                        ("candidate_url"     . ,(atomic-box-ref (.@ ro candidate-url-box)))
                                        ("candidate_node_id" . ,(atomic-box-ref (.@ ro candidate-nid-box)))
                                        ("candidate_idx"     . ,(atomic-box-ref (.@ ro candidate-idx-box)))
                                        ("steps"             . ,(atomic-box-ref (.@ ro steps-box)))
                                        ("step_index"        . ,(atomic-box-ref (.@ ro step-index-box)))
                                        ("current_weight"    . ,(atomic-box-ref (.@ ro current-weight-box))))))))))

(def (cluster-state-snapshot-checkpoint! r path: (p-path "") reason: (p-reason "manual"))
  (.call ClusterStateSnapshot. with-lock r
    (lambda ()
      (let* ((ss     (.@ r snapshot-state))
             (proto  (atomic-box-ref (.@ ss proto-box)))
             (target (%ss-resolve-path r p-path)))
        (if (= (string-length target) 0)
          '((ok . #f) (status . 400) (error . "state_file_not_configured"))
          (with-exception-catcher
            (lambda (e) `((ok . #f) (status . 500) (error . ,(with-output-to-string (lambda () (display e))))))
            (lambda ()
              (let* ((next-gen (+ (atomic-box-ref (.@ ss gen-box)) 1))
                     (payload  (%ss-extract-payload-unlocked r next-gen))
                     (pay-str  (http-json-encode payload))
                     (seal-hex (%ss-sha256-hex pay-str))
                     (env-str  (http-json-encode
                                 (list->hash-table
                                   `(("schema_version" . "1.0")
                                     ("snapshot_id"    . ,(.ref proto 'snapshot-id))
                                     ("cache_engine"   . "emmu-cache")
                                     ("seal_algorithm" . "sha256")
                                     ("generation"     . ,next-gen)
                                     ("reason"         . ,p-reason)
                                     ("seal_hex"       . ,seal-hex)
                                     ("payload_json"   . ,pay-str)))))
                     (bak-made (%ss-write-atomic-ab! target env-str (.ref proto 'keep-backup-generation))))
                (atomic-box-update! (.@ ss gen-box) (lambda (cur) (max (+ cur 1) next-gen)))
                (atomic-box-update! (.@ ss checkpoints-box) (lambda (cur) (+ cur 1)))
                (atomic-box-set! (.@ ss last-seal-box) seal-hex)
                (atomic-box-update! (.@ ss state-file-box)
                                    (lambda (cur) (if (= (string-length cur) 0) target cur)))
                `((ok . #t) (status . 200) (path . ,target)
                  (backup-path . ,(string-append target ".prev")) (backup-created . ,bak-made)
                  (generation . ,next-gen) (reason . ,p-reason) (seal-hex . ,seal-hex)
                  (backends-count . ,(length (hash-get payload "backends")))
                  (owners-count . ,(length (hash-get payload "owner_map")))
                  (pool-version . ,(atomic-box-ref (.@ r pool-version-box)))
                  (policy-version . ,(cdr (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
                  (canary-weight-percent . ,(vector-ref (traffic-governance-canary-snapshot r) 2)))))))))))

(def (cluster-state-snapshot-verify-file path)
  (if (or (not (string? path)) (= (string-length path) 0) (not (host-storage-file-exists? path)))
    '((ok . #f) (exists . #f) (intact . #f) (tamper-detected . #f) (error . "snapshot_not_found"))
    (with-exception-catcher
      (lambda (e)
        `((ok . #f) (exists . #t) (intact . #f) (tamper-detected . #t)
          (error . ,(string-append "snapshot_corrupt:" (with-output-to-string (lambda () (display e)))))))
      (lambda ()
        (let* ((raw      (host-storage-call-with-input-file path (lambda (p) (read-line p #f))))
               (env      (and (string? raw) (http-json-parse raw)))
               (pay-str  (and (hash-table? env) (hash-get env "payload_json")))
               (seal-hex (and (hash-table? env) (hash-get env "seal_hex")))
               (gen      (and (hash-table? env) (hash-get env "generation"))))
          (cond
           ((or (not (hash-table? env)) (not (string? pay-str)) (= (string-length pay-str) 0)
                (not (string? seal-hex)) (not (= (string-length seal-hex) 64)))
            '((ok . #f) (exists . #t) (intact . #f) (tamper-detected . #t) (error . "envelope_malformed")))
           ((not (string=? (%ss-sha256-hex pay-str) seal-hex))
            '((ok . #f) (exists . #t) (intact . #f) (tamper-detected . #t) (error . "sha256_seal_mismatch")))
           (else
            (let ((payload (http-json-parse pay-str)))
              (if (or (not (hash-table? payload))
                      (not (equal? (hash-get payload "cache_engine") "emmu-cache"))
                      (not (list? (hash-get payload "backends")))
                      (null? (hash-get payload "backends")))
                '((ok . #f) (exists . #t) (intact . #f) (tamper-detected . #t) (error . "payload_invalid"))
                `((ok . #t) (exists . #t) (intact . #t) (tamper-detected . #f)
                  (generation . ,(if (integer? gen) gen 0)) (seal-hex . ,seal-hex)
                  (payload . ,payload) (backends-count . ,(length (hash-get payload "backends")))
                  (owners-count . ,(if (list? (hash-get payload "owner_map"))
                                     (length (hash-get payload "owner_map")) 0))))))))))))

(def (%ss-valid-backend-url? url)
  (and (string? url)
       (> (string-length url) 7)
       (or (http-str-prefix? "http://" url)
           (http-str-prefix? "https://" url))))

;; Pre-mutation fail-closed validation + `:gerbil-ascent` Stratified Datalog
;; topology proof BEFORE mutating a single slot on `r` (ADR-0180, REQ-JPROTO-98).
(def (%ss-validate-payload-for-apply r payload)
  (with-exception-catcher
    (lambda (e)
      `((ok . #f) (error . ,(string-append "snapshot_topology_invalid:"
                                           (with-output-to-string (lambda () (display e)))))))
    (lambda ()
      (let* ((raw-bs (and (hash-table? payload) (hash-get payload "backends")))
             (raw-om (and (hash-table? payload) (hash-get payload "owner_map")))
             (fair-h (and (hash-table? payload) (hash-get payload "fairness")))
             (ro-h   (and (hash-table? payload) (hash-get payload "rollout")))
             (has-cw (and (hash-table? payload) (hash-key? payload "canary_weight_percent")))
             (raw-cw (if has-cw (hash-get payload "canary_weight_percent") 0))
             (cw-val (if (exact-integer? raw-cw) raw-cw -1)))
        (if (or (not (list? raw-bs)) (null? raw-bs))
          '((ok . #f) (error . "snapshot_backends_empty"))
          (let* ((url-seen (make-hash-table))
                 (parsed-b
                  (let lp ((xs raw-bs) (out '()) (bidxs '()) (max-i -1))
                    (if (null? xs)
                      (list #t (reverse out) (reverse bidxs) max-i)
                      (let ((it (car xs)))
                        (if (not (hash-table? it))
                          (list #f "snapshot_backend_not_object" '() -1)
                          (let* ((raw-idx (hash-get it "idx"))
                                 (idx     (if (and (exact-integer? raw-idx) (>= raw-idx 0))
                                            raw-idx #f))
                                 (url     (hash-get it "url")))
                            (cond
                             ((not idx)
                              (list #f "snapshot_backend_idx_invalid" '() -1))
                             ((not (%ss-valid-backend-url? url))
                              (list #f "snapshot_backend_url_invalid" '() -1))
                             ((hash-get url-seen url)
                              (list #f "snapshot_backend_url_duplicate" '() -1))
                             (else
                              (hash-put! url-seen url #t)
                              (lp (cdr xs)
                                  (cons (router-parse-backend-spec url idx) out)
                                  (cons idx bidxs)
                                  (max max-i idx))))))))))
                 (b-ok?    (car parsed-b))
                 (backends (cadr parsed-b))
                 (bidxs    (caddr parsed-b))
                 (max-idx  (cadddr parsed-b)))
            (if (not b-ok?)
              `((ok . #f) (error . ,backends))
              (let ((parsed-om
                     (cond
                      ((not raw-om) (cons #t '()))
                      ((not (list? raw-om)) (cons #f "snapshot_owner_map_invalid"))
                      (else
                       (let lp ((xs raw-om) (acc '()))
                         (if (null? xs)
                           (cons #t (reverse acc))
                           (let ((it (car xs)))
                             (if (not (hash-table? it))
                               (cons #f "snapshot_owner_entry_invalid")
                               (let ((k (hash-get it "key"))
                                     (v (hash-get it "bidx")))
                                 (if (and (string? k) (> (string-length k) 0)
                                          (exact-integer? v) (>= v 0))
                                   (lp (cdr xs) (cons (cons k v) acc))
                                   (cons #f "snapshot_owner_entry_invalid")))))))))))
                (if (not (car parsed-om))
                  `((ok . #f) (error . ,(cdr parsed-om)))
                  (let* ((owner-pairs (cdr parsed-om))
                         (fair-proto  (if (hash-table? fair-h)
                                        (cluster-traffic-governance-proto-load-datum
                                          fair-h (traffic-governance-current-proto r)
                                          source: "snapshot-restore")
                                        #f))
                         (ro-phase    (if (hash-table? ro-h)
                                        (http-json-extract-str ro-h "phase" "idle")
                                        "idle"))
                         (ro-active?  (string=? ro-phase "progressing"))
                         (ro-bidx     (if (hash-table? ro-h)
                                        (let ((v (hash-get ro-h "baseline_idx")))
                                          (if (exact-integer? v) v -1))
                                        -1))
                         (ro-cidx     (if (hash-table? ro-h)
                                        (let ((v (hash-get ro-h "candidate_idx")))
                                          (if (exact-integer? v) v -1))
                                        -1))
                         (raw-steps   (if (and (hash-table? ro-h) (hash-key? ro-h "steps"))
                                        (hash-get ro-h "steps")
                                        '()))
                         (ro-steps    (if (list? raw-steps) raw-steps '(-1)))
                         (ascent-res  (ascent-verify-cluster-snapshot
                                        backend-ids:       bidxs
                                        owner-pairs:       owner-pairs
                                        rollout-active?:   ro-active?
                                        rollout-baseline:  ro-bidx
                                        rollout-candidate: ro-cidx
                                        canary-weight:     cw-val
                                        rollout-steps:     ro-steps)))
                    (if (not (router-aref ascent-res 'ok #f))
                      `((ok . #f)
                        (error . ,(cond
                                   ((pair? (router-aref ascent-res 'dup-backends '()))
                                    "snapshot_duplicate_backend_idx")
                                   ((pair? (router-aref ascent-res 'orphan-owners '()))
                                    "snapshot_orphan_owner_backend")
                                   ((router-aref ascent-res 'rollout-same #f)
                                    "snapshot_rollout_same_node")
                                   ((pair? (router-aref ascent-res 'rollout-orphans '()))
                                    "snapshot_rollout_orphan_node")
                                   ((router-aref ascent-res 'weight-invalid #f)
                                    "snapshot_canary_weight_invalid")
                                   ((router-aref ascent-res 'step-invalid #f)
                                    "snapshot_rollout_steps_invalid")
                                   (else "snapshot_topology_invalid"))))
                      `((ok . #t)
                        (backends    . ,backends)
                        (max-idx     . ,max-idx)
                        (owner-pairs . ,owner-pairs)
                        (fair-proto  . ,fair-proto)
                        (cw-val      . ,cw-val)
                        (ro-h        . ,ro-h)
                        (ro-steps    . ,ro-steps)))))))))))))

(def (%ss-apply-payload-unlocked! r payload gen seal-hex restored-from (preval #f))
  (let ((val (or preval (%ss-validate-payload-for-apply r payload))))
    (if (not (router-aref val 'ok #f))
      (error (router-aref val 'error "snapshot_topology_invalid"))
      (let* ((backends    (router-aref val 'backends '()))
             (max-idx     (router-aref val 'max-idx -1))
             (owner-pairs (router-aref val 'owner-pairs '()))
             (fair-proto  (router-aref val 'fair-proto #f))
             (cw-val      (router-aref val 'cw-val 0))
             (ro-h        (router-aref val 'ro-h #f))
             (ro-steps    (router-aref val 'ro-steps '()))
             (omap        (.@ r owner-map))
             (ro          (.@ r rollout-state))
             (ss          (.@ r snapshot-state))
             (o-cnt       (length owner-pairs)))
        (atomic-box-set! (.@ r backends-box) backends)
        (atomic-box-set! (.@ r next-bidx-box) (max (http-json-extract-int payload "next_bidx" (+ max-idx 1)) (+ max-idx 1)))
        (atomic-box-set! (.@ r pool-version-box) (max 1 (http-json-extract-int payload "pool_version" 1)))
        (let ((new-ver (max 1 (http-json-extract-int payload "policy_version" 1))))
          (atomic-box-update! (.@ r policy-snapshot-atomic)
                              (lambda (cur-snap) (cons (car cur-snap) new-ver))))
        (atomic-fxbox-set! (.@ r last-healthy-atomic) (length backends) 'release)
        (for-each (lambda (k) (hash-remove! omap k)) (hash-keys omap))
        (for-each (lambda (kv) (hash-put! omap (car kv) (cdr kv))) owner-pairs)
        (traffic-governance-install-canary! r (http-json-extract-str payload "canary_target" "") cw-val)
        (when fair-proto
          (traffic-governance-install-proto! r fair-proto))
        (when (hash-table? ro-h)
          (atomic-box-set! (.@ ro phase-box)         (http-json-extract-str ro-h "phase" "idle"))
          (atomic-box-set! (.@ ro rollout-id-box)    (http-json-extract-str ro-h "rollout_id" ""))
          (atomic-box-set! (.@ ro baseline-url-box)  (http-json-extract-str ro-h "baseline_url" ""))
          (atomic-box-set! (.@ ro baseline-nid-box)  (http-json-extract-str ro-h "baseline_node_id" ""))
          (atomic-box-set! (.@ ro baseline-idx-box)  (http-json-extract-int ro-h "baseline_idx" -1))
          (atomic-box-set! (.@ ro candidate-url-box) (http-json-extract-str ro-h "candidate_url" ""))
          (atomic-box-set! (.@ ro candidate-nid-box) (http-json-extract-str ro-h "candidate_node_id" ""))
          (atomic-box-set! (.@ ro candidate-idx-box) (http-json-extract-int ro-h "candidate_idx" -1))
          (atomic-box-set! (.@ ro step-index-box)    (http-json-extract-int ro-h "step_index" -1))
          (atomic-box-set! (.@ ro current-weight-box)(http-json-extract-int ro-h "current_weight" 0))
          (when (pair? ro-steps) (atomic-box-set! (.@ ro steps-box) ro-steps)))
        (atomic-box-update! (.@ ss gen-box) (lambda (cur) (max gen cur)))
        (atomic-box-update! (.@ ss restores-box) (lambda (cur) (+ cur 1)))
        (atomic-box-set! (.@ ss last-seal-box) seal-hex)
        (atomic-box-set! (.@ ss last-restored-from-box) restored-from)
        (atomic-box-set! (.@ ss last-restored-b-box) (length backends))
        (atomic-box-set! (.@ ss last-restored-o-box) o-cnt)
        (let ((csnap (traffic-governance-canary-snapshot r)))
          `((ok . #t) (status . 200) (restored-from . ,restored-from) (generation . ,gen)
            (seal-hex . ,seal-hex) (backends-count . ,(length backends)) (owners-count . ,o-cnt)
            (pool-version . ,(atomic-box-ref (.@ r pool-version-box)))
            (policy-version . ,(cdr (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
            (canary-target . ,(vector-ref csnap 1))
            (canary-weight-percent . ,(vector-ref csnap 2))))))))

(def (cluster-state-snapshot-restore! r path: (p-path "") allow-fallback: (p-fallback #t))
  (.call ClusterStateSnapshot. with-lock r
    (lambda ()
      (let* ((ss       (.@ r snapshot-state))
             (proto    (atomic-box-ref (.@ ss proto-box)))
             (target   (%ss-resolve-path r p-path))
             (bak-path (string-append target ".prev")))
        (if (= (string-length target) 0)
          '((ok . #f) (status . 400) (error . "state_file_not_configured"))
          (let* ((prim     (cluster-state-snapshot-verify-file target))
                 (prim-val (and (router-aref prim 'intact #f)
                                (%ss-validate-payload-for-apply r (router-aref prim 'payload #f))))
                 (prim-ok? (and prim-val (router-aref prim-val 'ok #f)))
                 (prim-tmp (or (router-aref prim 'tamper-detected #f)
                               (and (router-aref prim 'intact #f) (not prim-ok?))))
                 (prim-err (if (and (router-aref prim 'intact #f) (not prim-ok?))
                             (router-aref prim-val 'error "snapshot_topology_invalid")
                             (router-aref prim 'error "snapshot_restore_failed"))))
            (if prim-ok?
              (%ss-apply-payload-unlocked!
                r (router-aref prim 'payload #f) (router-aref prim 'generation 0)
                (router-aref prim 'seal-hex "") "primary" prim-val)
              (begin
                (when prim-tmp
                  (atomic-box-update! (.@ ss tamper-rejects-box) (lambda (cur) (+ cur 1))))
                (if (and p-fallback (.ref proto 'auto-fallback-to-prev-on-corrupt) (host-storage-file-exists? bak-path))
                  (let* ((bak     (cluster-state-snapshot-verify-file bak-path))
                         (bak-val (and (router-aref bak 'intact #f)
                                       (%ss-validate-payload-for-apply r (router-aref bak 'payload #f))))
                         (bak-ok? (and bak-val (router-aref bak-val 'ok #f))))
                    (if bak-ok?
                      (begin
                        (atomic-box-update! (.@ ss backup-fallbacks-box) (lambda (cur) (+ cur 1)))
                        (append
                          (%ss-apply-payload-unlocked!
                            r (router-aref bak 'payload #f) (router-aref bak 'generation 0)
                            (router-aref bak 'seal-hex "") "backup_fallback" bak-val)
                          `((tamper-detected-on-primary . ,prim-tmp))))
                      (begin
                        (atomic-box-update! (.@ ss tamper-rejects-box) (lambda (cur) (+ cur 1)))
                        `((ok . #f) (status . 409) (tamper-detected . #t) (backup-tamper-detected . #t)
                          (error . ,(if (and (router-aref bak 'intact #f) (not bak-ok?))
                                      (router-aref bak-val 'error "backup_topology_invalid")
                                      (router-aref bak 'error "backup_tamper_detected")))))))
                  `((ok . #f) (status . ,(if prim-tmp 409 404))
                    (tamper-detected . ,prim-tmp)
                    (backup-tamper-detected . #f)
                    (error . ,prim-err)))))))))))

(def (cluster-state-snapshot-on-start! r)
  (let* ((ss (.@ r snapshot-state)) (sf (atomic-box-ref (.@ ss state-file-box))))
    (if (and (> (string-length sf) 0) (.ref (atomic-box-ref (.@ ss proto-box)) 'auto-restore-on-startup)
             (or (host-storage-file-exists? sf) (host-storage-file-exists? (string-append sf ".prev"))))
      (cluster-state-snapshot-restore! r path: sf allow-fallback: #t)
      '((ok . #t) (restored-from . "none")))))

(def (cluster-state-snapshot-on-stop! r)
  (let* ((ss (.@ r snapshot-state)) (sf (atomic-box-ref (.@ ss state-file-box))))
    (if (and (> (string-length sf) 0) (.ref (atomic-box-ref (.@ ss proto-box)) 'auto-checkpoint-on-stop))
      (cluster-state-snapshot-checkpoint! r path: sf reason: "graceful_stop")
      '((ok . #t) (skipped . #t)))))

(def (cluster-state-snapshot-stats-alist r)
  (let ((ss (.@ r snapshot-state)))
    `((generation         . ,(atomic-box-ref (.@ ss gen-box)))
      (checkpoints-total  . ,(atomic-box-ref (.@ ss checkpoints-box)))
      (restores-total     . ,(atomic-box-ref (.@ ss restores-box)))
      (tamper-rejects     . ,(atomic-box-ref (.@ ss tamper-rejects-box)))
      (backup-fallbacks   . ,(atomic-box-ref (.@ ss backup-fallbacks-box)))
      (last-restored-from . ,(atomic-box-ref (.@ ss last-restored-from-box)))
      (last-restored-b    . ,(atomic-box-ref (.@ ss last-restored-b-box)))
      (last-restored-o    . ,(atomic-box-ref (.@ ss last-restored-o-box))))))

(def (cluster-state-snapshot-format-metrics r)
  (let ((st (cluster-state-snapshot-stats-alist r)))
    (.call ClusterStateSnapshot. format-metrics
      `(("epp_router_state_snapshot_generation"     "gauge"   ,(router-aref st 'generation 0))
        ("epp_router_state_checkpoints_total"       "counter" ,(router-aref st 'checkpoints-total 0))
        ("epp_router_state_restores_total"          "counter" ,(router-aref st 'restores-total 0))
        ("epp_router_state_tamper_rejects_total"    "counter" ,(router-aref st 'tamper-rejects 0))
        ("epp_router_state_backup_fallbacks_total"  "counter" ,(router-aref st 'backup-fallbacks 0))))))

(def (cluster-state-snapshot-try-http-route! r conn method path body _bearer admin-ok?)
  (let* ((ss    (.@ r snapshot-state))
         (proto (atomic-box-ref (.@ ss proto-box)))
         (resp! (lambda (code pairs) (.call ClusterStateSnapshot. json-resp conn code pairs))))
    (cond
     ((and (string=? method "POST") (string=? path (.ref proto 'checkpoint-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((req   (.call ClusterStateSnapshot. decode-req StateCheckpointRequestContract body "http-checkpoint"))
                   (rpath (.ref req 'path)))
              (if (and (> (string-length rpath) 0) (not (cluster-safe-fs-path? rpath)))
                (resp! 400 '(("ok" . #f) ("error" . "snapshot_path_traversal_rejected")))
                (let ((res (cluster-state-snapshot-checkpoint! r path: rpath reason: (.ref req 'reason))))
                  (resp! (router-aref res 'status 500)
                    `(("ok" . ,(router-aref res 'ok #f)) ("cache_engine" . "emmu-cache")
                      ("path" . ,(router-aref res 'path "")) ("backup_path" . ,(router-aref res 'backup-path ""))
                      ("backup_created" . ,(router-aref res 'backup-created #f))
                      ("generation" . ,(router-aref res 'generation 0)) ("seal_hex" . ,(router-aref res 'seal-hex ""))
                      ("backends_count" . ,(router-aref res 'backends-count 0))
                      ("owners_count" . ,(router-aref res 'owners-count 0))
                      ("pool_version" . ,(router-aref res 'pool-version 1))
                      ("canary_weight_percent" . ,(router-aref res 'canary-weight-percent 0))
                      ("error" . ,(router-aref res 'error ""))))))))))
      #t)
     ((and (string=? method "GET") (string=? path (.ref proto 'verify-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (let* ((sf   (atomic-box-ref (.@ ss state-file-box)))
               (prim (cluster-state-snapshot-verify-file sf))
               (bak  (cluster-state-snapshot-verify-file (string-append sf ".prev")))
               (int? (router-aref prim 'intact #f))
               (tmp? (router-aref prim 'tamper-detected #f)))
          (when tmp?
            (.call ClusterStateSnapshot. with-lock r
              (lambda () (atomic-box-update! (.@ ss tamper-rejects-box) (lambda (cur) (+ cur 1))))))
          (resp! (if int? 200 (if tmp? 409 404))
            `(("ok" . ,int?) ("cache_engine" . "emmu-cache") ("path" . ,sf)
              ("intact" . ,int?) ("tamper_detected" . ,tmp?)
              ("generation" . ,(router-aref prim 'generation 0)) ("seal_hex" . ,(router-aref prim 'seal-hex ""))
              ("backends_count" . ,(router-aref prim 'backends-count 0))
              ("owners_count" . ,(router-aref prim 'owners-count 0))
              ("backup_exists" . ,(router-aref bak 'exists #f)) ("backup_intact" . ,(router-aref bak 'intact #f))
              ("restored_from" . ,(atomic-box-ref (.@ ss last-restored-from-box)))
              ("restored_backends" . ,(atomic-box-ref (.@ ss last-restored-b-box)))
              ("restored_owners" . ,(atomic-box-ref (.@ ss last-restored-o-box)))
              ("error" . ,(router-aref prim 'error ""))))))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'restore-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((req   (.call ClusterStateSnapshot. decode-req StateRestoreRequestContract body "http-restore"))
                   (rpath (.ref req 'path)))
              (if (and (> (string-length rpath) 0) (not (cluster-safe-fs-path? rpath)))
                (resp! 400 '(("ok" . #f) ("error" . "snapshot_path_traversal_rejected")))
                (let ((res (cluster-state-snapshot-restore!
                             r path: rpath
                             allow-fallback: (and (.ref req 'allow_fallback) (.ref req 'allow-fallback)))))
                  (resp! (router-aref res 'status 500)
                    `(("ok" . ,(router-aref res 'ok #f)) ("cache_engine" . "emmu-cache")
                      ("restored_from" . ,(router-aref res 'restored-from "none"))
                      ("generation" . ,(router-aref res 'generation 0)) ("seal_hex" . ,(router-aref res 'seal-hex ""))
                      ("backends_count" . ,(router-aref res 'backends-count 0))
                      ("owners_count" . ,(router-aref res 'owners-count 0))
                      ("pool_version" . ,(router-aref res 'pool-version 1))
                      ("canary_target" . ,(router-aref res 'canary-target ""))
                      ("canary_weight_percent" . ,(router-aref res 'canary-weight-percent 0))
                      ("tamper_detected" . ,(router-aref res 'tamper-detected #f))
                      ("tamper_detected_on_primary" . ,(router-aref res 'tamper-detected-on-primary #f))
                      ("backup_tamper_detected" . ,(router-aref res 'backup-tamper-detected #f))
                      ("error" . ,(router-aref res 'error ""))))))))))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'load-endpoint)))
      (.call ClusterStateSnapshot. handle-reload-http! r conn body admin-ok?)
      #t)
     (else #f))))

(def (cluster-state-snapshot-contract-admitted?
      native-only planes-disjoint ss-loaded ss-inherit iface-has-ss ov-200 bad-400 nonadm-403
      crashes deadlocks ck-g1 ck-g2 vf-200 auto-res res-b res-o res-cw psync-200 pxm-200
      pxm-br psse-d psse-done tmp-409 bak-fb dual-409 fb-sync xt-404 met-ok rec-sys
      distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (= (c-kont-idwr-cluster-state-snapshot-admitted
       (u32vector native-only planes-disjoint ss-loaded ss-inherit iface-has-ss ov-200 bad-400 nonadm-403
                  crashes deadlocks ck-g1 ck-g2 vf-200 auto-res res-b res-o res-cw psync-200 pxm-200
                  pxm-br psse-d psse-done tmp-409 bak-fb dual-409 fb-sync xt-404 met-ok rec-sys
                  distinct-models reloads peak-phys peak-mtl headroom nan-inf))
     1))
