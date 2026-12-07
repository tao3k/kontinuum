;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Declarative Strong-Typed POO Record JSON-Proto Durable
;;; Cluster Control-Plane State Persistence, SHA-256-Sealed A/B Checkpoint &
;;; Zero-Loss EPP Router Crash-Restart Recovery (K8s GIE / Envoy HA Persistence
;;; Aligned; `server/idwr-mesh/cluster-state-snapshot.ss`, `REQ-IDWR-101`,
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
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/controlplane-protocol-base
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain
        :tao3k/kontinuum/server/idwr-mesh/cluster-health-rebalance
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance
        :tao3k/kontinuum/server/idwr-mesh/cluster-rollout-orchestrator)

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
    (http-write-json-response conn "200 OK"
      (cluster-state-snapshot-unified-interface-json
        (unbox (.@ r policy-box))
        (unbox (.@ r handoff-proto-box))
        (unbox (.@ r membership-proto-box))
        (unbox (.@ (.@ r health-rebalance-state) proto-box))
        (unbox (.@ (.@ r traffic-gov-state) proto-box))
        (unbox (.@ (.@ r rollout-state) proto-box))
        (unbox (.@ (.@ r snapshot-state) proto-box))
        (unbox (.@ r policy-version-box))
        (unbox (.@ r pool-version-box))
        bproto))))

(def (make-cluster-state-snapshot-state (default-path #f))
  (.o proto-box:              (box (.call ClusterStateSnapshot. default-proto))
      state-file-box:         (box (if (and (string? default-path) (> (string-length default-path) 0))
                                     default-path ""))
      gen-box:                (box 0)
      checkpoints-box:        (box 0)
      restores-box:           (box 0)
      tamper-rejects-box:     (box 0)
      backup-fallbacks-box:   (box 0)
      last-seal-box:          (box "")
      last-restored-from-box: (box "none")
      last-restored-b-box:    (box 0)
      last-restored-o-box:    (box 0)))

(def (%ss-sha256-hex str)
  (let ((buf (make-u8vector 64 0)) (out (make-string 64 #\0)))
    (c-kont-idwr-sha256-hex (if (string? str) str "") buf)
    (let lp ((i 0))
      (when (< i 64)
        (string-set! out i (integer->char (u8vector-ref buf i)))
        (lp (+ i 1))))
    out))

(def (%ss-write-atomic-ab! path text keep-backup?)
  (let* ((tmp-path (string-append path ".tmp"))
         (bak-path (string-append path ".prev"))
         (had-prev (file-exists? path)))
    (call-with-output-file tmp-path (lambda (p) (display text p) (force-output p)))
    (when (and keep-backup? had-prev)
      (when (file-exists? bak-path)
        (with-exception-catcher (lambda (_e) #f) (lambda () (delete-file bak-path))))
      (rename-file path bak-path))
    (when (file-exists? path)
      (with-exception-catcher (lambda (_e) #f) (lambda () (delete-file path))))
    (rename-file tmp-path path)
    (and keep-backup? had-prev (file-exists? bak-path))))

(def (%ss-resolve-path r override-path)
  (if (and (string? override-path) (> (string-length override-path) 0))
    override-path
    (unbox (.@ (.@ r snapshot-state) state-file-box))))

(def (%ss-extract-payload-unlocked r next-gen)
  (let* ((b-list (map (lambda (b)
                        (list->hash-table `(("idx" . ,(router-aref b 'idx 0))
                                            ("url" . ,(router-aref b 'url "")))))
                      (unbox (.@ r backends-box))))
         (owners (let ((out '()))
                   (hash-for-each
                     (lambda (k v) (set! out (cons (list->hash-table `(("key" . ,k) ("bidx" . ,v))) out)))
                     (.@ r owner-map))
                   out))
         (tg     (.@ r traffic-gov-state))
         (tgp    (unbox (.@ tg proto-box)))
         (ro     (.@ r rollout-state)))
    (list->hash-table
      `(("schema_version"        . "1.0")
        ("cache_engine"          . "emmu-cache")
        ("generation"            . ,next-gen)
        ("pool_version"          . ,(unbox (.@ r pool-version-box)))
        ("policy_version"        . ,(unbox (.@ r policy-version-box)))
        ("next_bidx"             . ,(unbox (.@ r next-bidx-box)))
        ("backends"              . ,b-list)
        ("owner_map"             . ,owners)
        ("canary_target"         . ,(unbox (.@ tg canary-target-box)))
        ("canary_weight_percent" . ,(unbox (.@ tg canary-weight-box)))
        ("fairness"              . ,(list->hash-table
                                      `(("sheddable-max-cluster-inflight" . ,(.ref tgp 'sheddable-max-cluster-inflight))
                                        ("tenant-cluster-max-rpm"         . ,(.ref tgp 'tenant-cluster-max-rpm))
                                        ("tenant-cluster-burst"           . ,(.ref tgp 'tenant-cluster-burst)))))
        ("rollout"               . ,(list->hash-table
                                      `(("phase"             . ,(unbox (.@ ro phase-box)))
                                        ("rollout_id"        . ,(unbox (.@ ro rollout-id-box)))
                                        ("baseline_url"      . ,(unbox (.@ ro baseline-url-box)))
                                        ("baseline_node_id"  . ,(unbox (.@ ro baseline-nid-box)))
                                        ("baseline_idx"      . ,(unbox (.@ ro baseline-idx-box)))
                                        ("candidate_url"     . ,(unbox (.@ ro candidate-url-box)))
                                        ("candidate_node_id" . ,(unbox (.@ ro candidate-nid-box)))
                                        ("candidate_idx"     . ,(unbox (.@ ro candidate-idx-box)))
                                        ("steps"             . ,(unbox (.@ ro steps-box)))
                                        ("step_index"        . ,(unbox (.@ ro step-index-box)))
                                        ("current_weight"    . ,(unbox (.@ ro current-weight-box))))))))))

(def (cluster-state-snapshot-checkpoint! r path: (p-path "") reason: (p-reason "manual"))
  (.call ClusterStateSnapshot. with-lock r
    (lambda ()
      (let* ((ss     (.@ r snapshot-state))
             (proto  (unbox (.@ ss proto-box)))
             (target (%ss-resolve-path r p-path)))
        (if (= (string-length target) 0)
          '((ok . #f) (status . 400) (error . "state_file_not_configured"))
          (with-exception-catcher
            (lambda (e) `((ok . #f) (status . 500) (error . ,(with-output-to-string (lambda () (display e))))))
            (lambda ()
              (let* ((next-gen (+ (unbox (.@ ss gen-box)) 1))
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
                (set-box! (.@ ss gen-box) next-gen)
                (set-box! (.@ ss checkpoints-box) (+ (unbox (.@ ss checkpoints-box)) 1))
                (set-box! (.@ ss last-seal-box) seal-hex)
                (when (= (string-length (unbox (.@ ss state-file-box))) 0)
                  (set-box! (.@ ss state-file-box) target))
                `((ok . #t) (status . 200) (path . ,target)
                  (backup-path . ,(string-append target ".prev")) (backup-created . ,bak-made)
                  (generation . ,next-gen) (reason . ,p-reason) (seal-hex . ,seal-hex)
                  (backends-count . ,(length (hash-get payload "backends")))
                  (owners-count . ,(length (hash-get payload "owner_map")))
                  (pool-version . ,(unbox (.@ r pool-version-box)))
                  (policy-version . ,(unbox (.@ r policy-version-box)))
                  (canary-weight-percent . ,(unbox (.@ (.@ r traffic-gov-state) canary-weight-box))))))))))))

(def (cluster-state-snapshot-verify-file path)
  (if (or (not (string? path)) (= (string-length path) 0) (not (file-exists? path)))
    '((ok . #f) (exists . #f) (intact . #f) (tamper-detected . #f) (error . "snapshot_not_found"))
    (with-exception-catcher
      (lambda (e)
        `((ok . #f) (exists . #t) (intact . #f) (tamper-detected . #t)
          (error . ,(string-append "snapshot_corrupt:" (with-output-to-string (lambda () (display e)))))))
      (lambda ()
        (let* ((raw      (call-with-input-file path (lambda (p) (read-line p #f))))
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

(def (%ss-apply-payload-unlocked! r payload gen seal-hex restored-from)
  (let* ((parsed-b (let lp ((xs (hash-get payload "backends")) (out '()) (max-i -1))
                     (if (null? xs) (cons (reverse out) max-i)
                       (let* ((it  (car xs))
                              (idx (if (and (hash-table? it) (integer? (hash-get it "idx")))
                                     (hash-get it "idx") (+ max-i 1)))
                              (url (if (and (hash-table? it) (string? (hash-get it "url")))
                                     (hash-get it "url") "")))
                         (if (> (string-length url) 0)
                           (lp (cdr xs) (cons (router-parse-backend-spec url idx) out) (max max-i idx))
                           (lp (cdr xs) out max-i))))))
         (backends (car parsed-b)) (max-idx (cdr parsed-b))
         (omap     (.@ r owner-map))
         (tg       (.@ r traffic-gov-state))
         (ro       (.@ r rollout-state))
         (ss       (.@ r snapshot-state))
         (fair-h   (hash-get payload "fairness"))
         (ro-h     (hash-get payload "rollout"))
         (o-cnt    0))
    (when (null? backends) (error "cluster-state-snapshot: restored backends list is empty"))
    (set-box! (.@ r backends-box) backends)
    (set-box! (.@ r next-bidx-box) (max (http-json-extract-int payload "next_bidx" (+ max-idx 1)) (+ max-idx 1)))
    (set-box! (.@ r pool-version-box) (max 1 (http-json-extract-int payload "pool_version" 1)))
    (set-box! (.@ r policy-version-box) (max 1 (http-json-extract-int payload "policy_version" 1)))
    (set-box! (.@ r last-healthy-box) (length backends))
    (for-each (lambda (k) (hash-remove! omap k)) (hash-keys omap))
    (for-each
      (lambda (it)
        (when (hash-table? it)
          (let ((k (hash-get it "key")) (v (hash-get it "bidx")))
            (when (and (string? k) (> (string-length k) 0) (integer? v))
              (hash-put! omap k v) (set! o-cnt (+ o-cnt 1))))))
      (let ((xs (hash-get payload "owner_map"))) (if (list? xs) xs '())))
    (set-box! (.@ tg canary-target-box) (http-json-extract-str payload "canary_target" ""))
    (set-box! (.@ tg canary-weight-box) (max 0 (min 100 (http-json-extract-int payload "canary_weight_percent" 0))))
    (when (hash-table? fair-h)
      (set-box! (.@ tg proto-box)
                (cluster-traffic-governance-proto-load-datum
                  fair-h (unbox (.@ tg proto-box)) source: "snapshot-restore")))
    (when (hash-table? ro-h)
      (set-box! (.@ ro phase-box)         (http-json-extract-str ro-h "phase" "idle"))
      (set-box! (.@ ro rollout-id-box)    (http-json-extract-str ro-h "rollout_id" ""))
      (set-box! (.@ ro baseline-url-box)  (http-json-extract-str ro-h "baseline_url" ""))
      (set-box! (.@ ro baseline-nid-box)  (http-json-extract-str ro-h "baseline_node_id" ""))
      (set-box! (.@ ro baseline-idx-box)  (http-json-extract-int ro-h "baseline_idx" -1))
      (set-box! (.@ ro candidate-url-box) (http-json-extract-str ro-h "candidate_url" ""))
      (set-box! (.@ ro candidate-nid-box) (http-json-extract-str ro-h "candidate_node_id" ""))
      (set-box! (.@ ro candidate-idx-box) (http-json-extract-int ro-h "candidate_idx" -1))
      (set-box! (.@ ro step-index-box)    (http-json-extract-int ro-h "step_index" -1))
      (set-box! (.@ ro current-weight-box)(http-json-extract-int ro-h "current_weight" 0))
      (let ((stps (hash-get ro-h "steps")))
        (when (and (list? stps) (pair? stps)) (set-box! (.@ ro steps-box) stps))))
    (set-box! (.@ ss gen-box) (max gen (unbox (.@ ss gen-box))))
    (set-box! (.@ ss restores-box) (+ (unbox (.@ ss restores-box)) 1))
    (set-box! (.@ ss last-seal-box) seal-hex)
    (set-box! (.@ ss last-restored-from-box) restored-from)
    (set-box! (.@ ss last-restored-b-box) (length backends))
    (set-box! (.@ ss last-restored-o-box) o-cnt)
    `((ok . #t) (status . 200) (restored-from . ,restored-from) (generation . ,gen)
      (seal-hex . ,seal-hex) (backends-count . ,(length backends)) (owners-count . ,o-cnt)
      (pool-version . ,(unbox (.@ r pool-version-box)))
      (policy-version . ,(unbox (.@ r policy-version-box)))
      (canary-target . ,(unbox (.@ tg canary-target-box)))
      (canary-weight-percent . ,(unbox (.@ tg canary-weight-box))))))

(def (cluster-state-snapshot-restore! r path: (p-path "") allow-fallback: (p-fallback #t))
  (.call ClusterStateSnapshot. with-lock r
    (lambda ()
      (let* ((ss       (.@ r snapshot-state))
             (proto    (unbox (.@ ss proto-box)))
             (target   (%ss-resolve-path r p-path))
             (bak-path (string-append target ".prev")))
        (if (= (string-length target) 0)
          '((ok . #f) (status . 400) (error . "state_file_not_configured"))
          (let ((prim (cluster-state-snapshot-verify-file target)))
            (if (router-aref prim 'intact #f)
              (%ss-apply-payload-unlocked!
                r (router-aref prim 'payload #f) (router-aref prim 'generation 0)
                (router-aref prim 'seal-hex "") "primary")
              (begin
                (when (router-aref prim 'tamper-detected #f)
                  (set-box! (.@ ss tamper-rejects-box) (+ (unbox (.@ ss tamper-rejects-box)) 1)))
                (if (and p-fallback (.ref proto 'auto-fallback-to-prev-on-corrupt) (file-exists? bak-path))
                  (let ((bak (cluster-state-snapshot-verify-file bak-path)))
                    (if (router-aref bak 'intact #f)
                      (begin
                        (set-box! (.@ ss backup-fallbacks-box) (+ (unbox (.@ ss backup-fallbacks-box)) 1))
                        (append
                          (%ss-apply-payload-unlocked!
                            r (router-aref bak 'payload #f) (router-aref bak 'generation 0)
                            (router-aref bak 'seal-hex "") "backup_fallback")
                          `((tamper-detected-on-primary . ,(router-aref prim 'tamper-detected #f)))))
                      (begin
                        (set-box! (.@ ss tamper-rejects-box) (+ (unbox (.@ ss tamper-rejects-box)) 1))
                        `((ok . #f) (status . 409) (tamper-detected . #t) (backup-tamper-detected . #t)
                          (error . ,(router-aref bak 'error "backup_tamper_detected"))))))
                  `((ok . #f) (status . ,(if (router-aref prim 'tamper-detected #f) 409 404))
                    (tamper-detected . ,(router-aref prim 'tamper-detected #f))
                    (backup-tamper-detected . #f)
                    (error . ,(router-aref prim 'error "snapshot_restore_failed"))))))))))))

(def (cluster-state-snapshot-on-start! r)
  (let* ((ss (.@ r snapshot-state)) (sf (unbox (.@ ss state-file-box))))
    (if (and (> (string-length sf) 0) (.ref (unbox (.@ ss proto-box)) 'auto-restore-on-startup)
             (or (file-exists? sf) (file-exists? (string-append sf ".prev"))))
      (cluster-state-snapshot-restore! r path: sf allow-fallback: #t)
      '((ok . #t) (restored-from . "none")))))

(def (cluster-state-snapshot-on-stop! r)
  (let* ((ss (.@ r snapshot-state)) (sf (unbox (.@ ss state-file-box))))
    (if (and (> (string-length sf) 0) (.ref (unbox (.@ ss proto-box)) 'auto-checkpoint-on-stop))
      (cluster-state-snapshot-checkpoint! r path: sf reason: "graceful_stop")
      '((ok . #t) (skipped . #t)))))

(def (cluster-state-snapshot-stats-alist r)
  (let ((ss (.@ r snapshot-state)))
    `((generation         . ,(unbox (.@ ss gen-box)))
      (checkpoints-total  . ,(unbox (.@ ss checkpoints-box)))
      (restores-total     . ,(unbox (.@ ss restores-box)))
      (tamper-rejects     . ,(unbox (.@ ss tamper-rejects-box)))
      (backup-fallbacks   . ,(unbox (.@ ss backup-fallbacks-box)))
      (last-restored-from . ,(unbox (.@ ss last-restored-from-box)))
      (last-restored-b    . ,(unbox (.@ ss last-restored-b-box)))
      (last-restored-o    . ,(unbox (.@ ss last-restored-o-box))))))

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
         (proto (unbox (.@ ss proto-box)))
         (resp! (lambda (code pairs) (.call ClusterStateSnapshot. json-resp conn code pairs))))
    (cond
     ((and (string=? method "POST") (string=? path (.ref proto 'checkpoint-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((req (.call ClusterStateSnapshot. decode-req StateCheckpointRequestContract body "http-checkpoint"))
                   (res (cluster-state-snapshot-checkpoint! r path: (.ref req 'path) reason: (.ref req 'reason))))
              (resp! (router-aref res 'status 500)
                `(("ok" . ,(router-aref res 'ok #f)) ("cache_engine" . "emmu-cache")
                  ("path" . ,(router-aref res 'path "")) ("backup_path" . ,(router-aref res 'backup-path ""))
                  ("backup_created" . ,(router-aref res 'backup-created #f))
                  ("generation" . ,(router-aref res 'generation 0)) ("seal_hex" . ,(router-aref res 'seal-hex ""))
                  ("backends_count" . ,(router-aref res 'backends-count 0))
                  ("owners_count" . ,(router-aref res 'owners-count 0))
                  ("pool_version" . ,(router-aref res 'pool-version 1))
                  ("canary_weight_percent" . ,(router-aref res 'canary-weight-percent 0))
                  ("error" . ,(router-aref res 'error ""))))))))
      #t)
     ((and (string=? method "GET") (string=? path (.ref proto 'verify-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (let* ((sf   (unbox (.@ ss state-file-box)))
               (prim (cluster-state-snapshot-verify-file sf))
               (bak  (cluster-state-snapshot-verify-file (string-append sf ".prev")))
               (int? (router-aref prim 'intact #f))
               (tmp? (router-aref prim 'tamper-detected #f)))
          (when tmp?
            (.call ClusterStateSnapshot. with-lock r
              (lambda () (set-box! (.@ ss tamper-rejects-box) (+ (unbox (.@ ss tamper-rejects-box)) 1)))))
          (resp! (if int? 200 (if tmp? 409 404))
            `(("ok" . ,int?) ("cache_engine" . "emmu-cache") ("path" . ,sf)
              ("intact" . ,int?) ("tamper_detected" . ,tmp?)
              ("generation" . ,(router-aref prim 'generation 0)) ("seal_hex" . ,(router-aref prim 'seal-hex ""))
              ("backends_count" . ,(router-aref prim 'backends-count 0))
              ("owners_count" . ,(router-aref prim 'owners-count 0))
              ("backup_exists" . ,(router-aref bak 'exists #f)) ("backup_intact" . ,(router-aref bak 'intact #f))
              ("restored_from" . ,(unbox (.@ ss last-restored-from-box)))
              ("restored_backends" . ,(unbox (.@ ss last-restored-b-box)))
              ("restored_owners" . ,(unbox (.@ ss last-restored-o-box)))
              ("error" . ,(router-aref prim 'error ""))))))
      #t)
     ((and (string=? method "POST") (string=? path (.ref proto 'restore-endpoint)))
      (if (not admin-ok?)
        (resp! 403 '(("ok" . #f) ("error" . "admin_required")))
        (with-exception-catcher
          (lambda (e) (resp! 400 `(("ok" . #f) ("error" . ,(with-output-to-string (lambda () (display e)))))))
          (lambda ()
            (let* ((req (.call ClusterStateSnapshot. decode-req StateRestoreRequestContract body "http-restore"))
                   (res (cluster-state-snapshot-restore!
                          r path: (.ref req 'path)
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
                  ("error" . ,(router-aref res 'error ""))))))))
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
