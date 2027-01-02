;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Integration & Red-Team Verification Suite for ADR-0180 (REQ-JPROTO-96..100):
;;;   - REQ-JPROTO-96: Pure-Scheme `:gerbil-ascent` Stratified Datalog Cluster
;;;     Rollout, Drain & Snapshot Topology Governance Cross-Oracle
;;;   - REQ-JPROTO-97: Live `cluster-router-drain-node!` & `cluster-rollout-orchestrator`
;;;     Ascent wiring (last-healthy-node preservation against draining/drained/
;;;     sleeping/quarantined peers, `draining-map` rollback on inventory failure)
;;;   - REQ-JPROTO-98: Fail-Closed Pre-Mutation Cluster State Snapshot Restore,
;;;     Backup-First Atomic A/B Write & HTTP Path-Traversal Guard
;;;   - REQ-JPROTO-99: Wave-4 Pure-Scheme `runtime/emmu-kv/` Lock-Safety,
;;;     Lifecycle & Bounds Hardening (`epoch-continuation-ring`,
;;;     `radix-prefix-cache`, `transport-single-flight`)
;;;   - REQ-JPROTO-100: Atomic PID+Seq Persistence (`packstore-ab-rotation`,
;;;     `packstore-restart-recovery`, `kernel-staging`) & PackStore HTTP Path Guard

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-state-snapshot
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/rotation
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery)

(export ascent-cluster-governance-wavefour-emmu-hardening-and-atomic-persistence-test)

(def (%al a k (d #f))
  (let ((p (and (list? a) (assq k a))))
    (if p (cdr p) d)))

(def (%str-suffix? sfx s)
  (let ((ls (string-length s))
        (lf (string-length sfx)))
    (and (fx>= ls lf)
         (let lp ((i 0))
           (cond ((fx>= i lf) #t)
                 ((char=? (string-ref s (fx+ (fx- ls lf) i)) (string-ref sfx i))
                  (lp (fx+ i 1)))
                 (else #f))))))

(def (%str-contains? hay needle)
  (and (http-str-find-sub hay needle 0) #t))

(def (%tmp-files-in dir)
  (if (not (file-exists? dir))
    '()
    (let lp ((xs (directory-files dir)) (acc '()))
      (if (null? xs)
        acc
        (lp (cdr xs) (if (%str-suffix? ".tmp" (car xs)) (cons (car xs) acc) acc))))))

(def (%sha256-hex-str str)
  (let ((buf (make-u8vector 64 0))
        (out (make-string 64 #\0)))
    (c-kont-idwr-sha256-hex str buf)
    (let lp ((i 0))
      (when (fx< i 64)
        (string-set! out i (integer->char (u8vector-ref buf i)))
        (lp (fx+ i 1))))
    out))

(def (%write-sealed-snapshot! path payload-ht gen)
  (let* ((pay-str  (http-json-encode payload-ht))
         (seal-hex (%sha256-hex-str pay-str))
         (env-str  (http-json-encode
                     (list->hash-table
                       `(("schema_version" . "1.0")
                         ("snapshot_id"    . "p105-redteam-snap")
                         ("cache_engine"   . "emmu-cache")
                         ("seal_algorithm" . "sha256")
                         ("generation"     . ,gen)
                         ("reason"         . "redteam")
                         ("seal_hex"       . ,seal-hex)
                         ("payload_json"   . ,pay-str))))))
    (cluster-write-atomic-file! path env-str "rt")))

(def (%make-probe b healthy? sleeping? inflight)
  `((backend  . ,b)
    (idx      . ,(router-aref b 'idx 0))
    (node-id  . ,(string-append "node-" (number->string (router-aref b 'idx 0))))
    (healthy  . ,healthy?)
    (sleeping . ,sleeping?)
    (inflight . ,inflight)))

(def (%rm-tree-quiet! dir)
  (with-exception-catcher
    (lambda (_e) #f)
    (lambda ()
      (when (file-exists? dir)
        (for-each
          (lambda (f)
            (with-exception-catcher (lambda (_e) #f)
              (lambda () (delete-file (string-append dir "/" f)))))
          (directory-files dir))
        (delete-directory dir)))))

(def ascent-cluster-governance-wavefour-emmu-hardening-and-atomic-persistence-test
  (test-suite "ADR-0180 Ascent Cluster Governance, Wave-4 EMMU-KV Hardening & Atomic Persistence"

    ;; ------------------------------------------------------------------------
    ;; REQ-JPROTO-96: Direct `:gerbil-ascent` Stratified Datalog Dual-Kernel Audit
    ;; ------------------------------------------------------------------------
    (test-case "REQ-JPROTO-96 Ascent rollout/drain & snapshot kernels + path guard"
      ;; Clean 2-node cluster admits both drain(0) and rollout(0 -> 1)
      (let ((ok-r (ascent-verify-cluster-rollout-drain
                    backends: '(0 1) healthy: '(0 1)
                    rollout-pair: '(0 . 1) drain-target: 0)))
        (check (%al ok-r 'ok) => #t)
        (check (%al ok-r 'engine) => 'ascent-stratified-datalog)
        (check (%al ok-r 'rollout-admitted) => #t)
        (check (%al ok-r 'drain-admitted) => #t)
        (check (%al ok-r 'drain-last-healthy-blocked) => #f))

      ;; Peer 1 draining/drained/quarantined/sleeping -> draining 0 MUST be blocked
      ;; AND rollout (0 -> 1) MUST be blocked!
      (for-each
        (lambda (case-spec)
          (let* ((dr  (car case-spec))
                 (dd  (cadr case-spec))
                 (qq  (caddr case-spec))
                 (sl  (cadddr case-spec))
                 (res (ascent-verify-cluster-rollout-drain
                        backends: '(0 1) healthy: '(0 1)
                        draining: dr drained: dd quarantined: qq sleeping: sl
                        rollout-pair: '(0 . 1) drain-target: 0)))
            (check (%al res 'ok) => #f)
            (check (%al res 'drain-admitted) => #f)
            (check (%al res 'drain-last-healthy-blocked) => #t)
            (check (%al res 'rollout-admitted) => #f)
            (check (%al res 'candidate-ineligible) => #t)))
        '(((1) () () ())
          (() (1) () ())
          (() () (1) ())
          (() () () (1))))

      ;; Self-rollout and concurrent rollout fail closed
      (let ((r-same (ascent-verify-cluster-rollout-drain
                      backends: '(0 1) healthy: '(0 1) rollout-pair: '(0 . 0)))
            (r-conc (ascent-verify-cluster-rollout-drain
                      backends: '(0 1) healthy: '(0 1) rollout-pair: '(0 . 1)
                      concurrent-rollout?: #t)))
        (check (%al r-same 'rollout-admitted) => #f)
        (check (%al r-same 'same-node-rollout) => #t)
        (check (%al r-conc 'rollout-admitted) => #f)
        (check (%al r-conc 'concurrent-conflict) => #t))

      ;; Snapshot Ascent kernel: clean vs duplicate, orphan owner, rollout orphan/same, bad weight/steps
      (let ((s-ok   (ascent-verify-cluster-snapshot
                      backend-ids: '(0 1)
                      owner-pairs: '(("t1::r1" . 0) ("t2::r2" . 1))
                      rollout-active?: #t rollout-baseline: 0 rollout-candidate: 1
                      canary-weight: 50 rollout-steps: '(25 50 100)))
            (s-dup  (ascent-verify-cluster-snapshot backend-ids: '(0 0)))
            (s-orph (ascent-verify-cluster-snapshot
                      backend-ids: '(0 1) owner-pairs: '(("t1::r1" . 99))))
            (s-rsam (ascent-verify-cluster-snapshot
                      backend-ids: '(0 1) rollout-active?: #t
                      rollout-baseline: 0 rollout-candidate: 0))
            (s-rorp (ascent-verify-cluster-snapshot
                      backend-ids: '(0 1) rollout-active?: #t
                      rollout-baseline: 0 rollout-candidate: 77))
            (s-wbad (ascent-verify-cluster-snapshot backend-ids: '(0) canary-weight: 101))
            (s-sbad (ascent-verify-cluster-snapshot backend-ids: '(0) rollout-steps: '(50 50))))
        (check (%al s-ok 'ok) => #t)
        (check (%al s-dup 'ok) => #f)
        (check (pair? (%al s-dup 'dup-backends '())) => #t)
        (check (%al s-orph 'ok) => #f)
        (check (pair? (%al s-orph 'orphan-owners '())) => #t)
        (check (%al s-rsam 'ok) => #f)
        (check (%al s-rsam 'rollout-same) => #t)
        (check (%al s-rorp 'ok) => #f)
        (check (pair? (%al s-rorp 'rollout-orphans '())) => #t)
        (check (%al s-wbad 'ok) => #f)
        (check (%al s-wbad 'weight-invalid) => #t)
        (check (%al s-sbad 'ok) => #f)
        (check (%al s-sbad 'step-invalid) => #t))

      ;; Zero-alloc path-traversal guard
      (check (cluster-safe-fs-path? "/tmp/kontinuum-p105/state.json") => #t)
      (check (cluster-safe-fs-path? "") => #f)
      (check (cluster-safe-fs-path? "../etc/passwd") => #f)
      (check (cluster-safe-fs-path? "/tmp/ok/../../etc/passwd") => #f)
      (check (cluster-safe-fs-path? "/tmp/ok/..") => #f)
      (check (cluster-safe-fs-path? "/tmp/ok\\bad") => #f)
      (check (cluster-safe-fs-path? (string-append "/tmp/ok" (string (integer->char 0)) "x")) => #f)
      (check (cluster-safe-fs-path? "/tmp/ok\nbad") => #f))

    ;; ------------------------------------------------------------------------
    ;; REQ-JPROTO-97: Live Router Drain Last-Healthy Guard, Draining-Map Rollback
    ;; & Rollout Ascent Candidate Eligibility
    ;; ------------------------------------------------------------------------
    (test-case "REQ-JPROTO-97 live drain last-healthy guard, draining-map rollback & rollout step"
      (let* ((r (make-cluster-router-epp
                  backends: '("http://127.0.0.1:1" "http://127.0.0.1:2")
                  admin-token: "adm-p105"))
             (bs (cluster-router-backends r))
             (b0 (car bs))
             (b1 (cadr bs))
             (mk-probes (lambda (h0 sl0 h1 sl1)
                          (lambda (_r _pol _m _t _x _tok)
                            (list (%make-probe b0 h0 sl0 0)
                                  (%make-probe b1 h1 sl1 0)))))
             (noop-snap (lambda (_r _ps) (void))))
        ;; Case 1: Peer 1 is already in draining-map (yet probe says healthy=#t)!
        ;; Draining node 0 MUST be rejected 409 cannot_drain_last_healthy_node!
        (hash-put! (.@ r draining-map) 1 #t)
        (let ((dres (cluster-router-drain-node! r "" "node-0" (mk-probes #t #f #t #f) noop-snap)))
          (check (%al dres 'ok) => #f)
          (check (%al dres 'status) => 409)
          (check (%al dres 'error) => "cannot_drain_last_healthy_node")
          (check (cluster-router-backend-draining? r 0) => #f))
        (hash-remove! (.@ r draining-map) 1)

        ;; Case 2: Peer 1 is quarantined -> draining node 0 MUST be rejected 409!
        (hash-put! (.@ (.@ r health-rebalance-state) quarantined-map) 1 #t)
        (let ((dres (cluster-router-drain-node! r "" "node-0" (mk-probes #t #f #t #f) noop-snap)))
          (check (%al dres 'ok) => #f)
          (check (%al dres 'status) => 409)
          (check (%al dres 'error) => "cannot_drain_last_healthy_node"))
        (hash-remove! (.@ (.@ r health-rebalance-state) quarantined-map) 1)

        ;; Case 3: Peer 1 is sleeping -> draining node 0 MUST be rejected 409!
        (let ((dres (cluster-router-drain-node! r "" "node-0" (mk-probes #t #f #t #t) noop-snap)))
          (check (%al dres 'ok) => #f)
          (check (%al dres 'status) => 409)
          (check (%al dres 'error) => "cannot_drain_last_healthy_node"))

        ;; Case 4: Both peers healthy, inventory fetch to 127.0.0.1:1 fails (502) ->
        ;; draining-map MUST be rolled back cleanly (NOT leaked as #t)!
        (let ((dres (cluster-router-drain-node! r "" "node-0" (mk-probes #t #f #t #f) noop-snap)))
          (check (%al dres 'ok) => #f)
          (check (%al dres 'status) => 502)
          (check (%al dres 'error) => "inventory_fetch_failed")
          (check (cluster-router-backend-draining? r 0) => #f))

        ;; Case 5: Rollout start rejects draining candidate via Ascent
        (hash-put! (.@ r draining-map) 1 #t)
        (let* ((body (http-json-encode
                       (list->hash-table
                         '(("baseline_node_id" . "node-0")
                           ("candidate_node_id" . "node-1")
                           ("steps" . (25 100))))))
               (sres (cluster-rollout-orchestrator-start! r body (mk-probes #t #f #t #f) noop-snap)))
          (check (%al sres 'ok) => #f)
          (check (%al sres 'status) => 409)
          (check (%al sres 'error) => "candidate_not_healthy_at_start"))
        (hash-remove! (.@ r draining-map) 1)

        ;; Case 6: Clean rollout start succeeds, then candidate becomes draining ->
        ;; step triggers Ascent automatic rollback!
        (let* ((body (http-json-encode
                       (list->hash-table
                         '(("baseline_node_id" . "node-0")
                           ("candidate_node_id" . "node-1")
                           ("steps" . (25 100))))))
               (sres (cluster-rollout-orchestrator-start! r body (mk-probes #t #f #t #f) noop-snap)))
          (check (%al sres 'ok) => #t)
          (check (%al sres 'weight-percent) => 25)
          (hash-put! (.@ r draining-map) 1 #t)
          (let ((step-res (cluster-rollout-orchestrator-step! r "{}" (mk-probes #t #f #t #f) noop-snap)))
            (check (%al step-res 'ok) => #t)
            (check (%al step-res 'action) => "auto_rolled_back")
            (check (%al step-res 'phase) => "rolled_back")
            (check (%al step-res 'weight-percent) => 0))
          (hash-remove! (.@ r draining-map) 1))))

    ;; ------------------------------------------------------------------------
    ;; REQ-JPROTO-98: Fail-Closed Pre-Mutation Cluster Snapshot Restore & HTTP Path Guard
    ;; ------------------------------------------------------------------------
    (test-case "REQ-JPROTO-98 atomic snapshot pre-mutation validation, .prev fallback & path guard"
      (let* ((dir   (string-append "/tmp/kont-p105-snap-" (number->string (##os-getpid))))
             (spath (string-append dir "/cluster-state.json")))
        (%rm-tree-quiet! dir)
        (create-directory* dir)
        (try
          (let ((r (make-cluster-router-epp
                     backends: '("http://127.0.0.1:19601" "http://127.0.0.1:19602")
                     admin-token: "adm-p105"
                     state-file: spath)))
            (hash-put! (.@ r owner-map) "t1::r1" 0)
            (let ((ck1 (cluster-state-snapshot-checkpoint! r path: spath reason: "gen1")))
              (check (%al ck1 'ok) => #t)
              (check (%al ck1 'generation) => 1)
              (check (%al ck1 'backup-created) => #f))
            (hash-put! (.@ r owner-map) "t2::r2" 1)
            (let ((ck2 (cluster-state-snapshot-checkpoint! r path: spath reason: "gen2")))
              (check (%al ck2 'ok) => #t)
              (check (%al ck2 'generation) => 2)
              (check (%al ck2 'backup-created) => #t)
              (check (file-exists? (string-append spath ".prev")) => #t))
            (check (null? (%tmp-files-in dir)) => #t)

            ;; Poison primary with valid SHA-256 seal + orphan owner (bidx=99), allow-fallback=#f
            ;; Live router owner-map MUST remain intact (2 entries: t1::r1, t2::r2)!
            (%write-sealed-snapshot! spath
              (list->hash-table
                `(("schema_version" . "1.0")
                  ("cache_engine"   . "emmu-cache")
                  ("generation"     . 3)
                  ("backends"       . (,(list->hash-table '(("idx" . 0) ("url" . "http://127.0.0.1:19601")))))
                  ("owner_map"      . (,(list->hash-table '(("key" . "bad::r9") ("bidx" . 99)))))
                  ("canary_weight_percent" . 10)))
              3)
            (let ((res-orph (cluster-state-snapshot-restore! r path: spath allow-fallback: #f)))
              (check (%al res-orph 'ok) => #f)
              (check (%al res-orph 'status) => 409)
              (check (%al res-orph 'error) => "snapshot_orphan_owner_backend")
              (check (length (cluster-router-backends r)) => 2)
              (check (hash-length (.@ r owner-map)) => 2)
              (check (hash-get (.@ r owner-map) "t2::r2") => 1))

            ;; Poison primary with valid SHA-256 seal + invalid fairness bounds (rpm=0), allow-fallback=#f
            ;; Previously this threw HALFWAY AFTER wiping owner-map! Now 0 mutations!
            (%write-sealed-snapshot! spath
              (list->hash-table
                `(("schema_version" . "1.0")
                  ("cache_engine"   . "emmu-cache")
                  ("generation"     . 4)
                  ("backends"       . (,(list->hash-table '(("idx" . 0) ("url" . "http://127.0.0.1:19601")))))
                  ("owner_map"      . (,(list->hash-table '(("key" . "t1::r1") ("bidx" . 0)))))
                  ("canary_weight_percent" . 10)
                  ("fairness"       . ,(list->hash-table '(("tenant-cluster-max-rpm" . 0))))))
              4)
            (let ((res-fair (cluster-state-snapshot-restore! r path: spath allow-fallback: #f)))
              (check (%al res-fair 'ok) => #f)
              (check (%al res-fair 'status) => 409)
              (check (length (cluster-router-backends r)) => 2)
              (check (hash-length (.@ r owner-map)) => 2)
              (check (hash-get (.@ r owner-map) "t2::r2") => 1))

            ;; Poison primary with duplicate backend idx + allow-fallback=#t ->
            ;; automatically falls back to valid .prev (gen 1, 1 owner: t1::r1)!
            (%write-sealed-snapshot! spath
              (list->hash-table
                `(("schema_version" . "1.0")
                  ("cache_engine"   . "emmu-cache")
                  ("generation"     . 5)
                  ("backends"       . (,(list->hash-table '(("idx" . 0) ("url" . "http://127.0.0.1:19601")))
                                       ,(list->hash-table '(("idx" . 0) ("url" . "http://127.0.0.1:19602")))))
                  ("owner_map"      . ())
                  ("canary_weight_percent" . 0)))
              5)
            (let ((res-fb (cluster-state-snapshot-restore! r path: spath allow-fallback: #t)))
              (check (%al res-fb 'ok) => #t)
              (check (%al res-fb 'restored-from) => "backup_fallback")
              (check (%al res-fb 'tamper-detected-on-primary) => #t)
              (check (%al res-fb 'owners-count) => 1)
              (check (hash-get (.@ r owner-map) "t1::r1") => 0))

            ;; HTTP path-traversal guard on POST checkpoint & POST restore
            (let ((p1 (open-output-string))
                  (p2 (open-output-string)))
              (check (cluster-state-snapshot-try-http-route!
                       r p1 "POST" "/admin/cluster/state/checkpoint"
                       "{\"path\":\"/tmp/x/../../etc/passwd\",\"reason\":\"evil\"}"
                       "adm-p105" #t)
                     => #t)
              (check (cluster-state-snapshot-try-http-route!
                       r p2 "POST" "/admin/cluster/state/restore"
                       "{\"path\":\"/tmp/x\\\\evil.json\"}"
                       "adm-p105" #t)
                     => #t)
              (check (%str-contains? (get-output-string p1) "snapshot_path_traversal_rejected") => #t)
              (check (%str-contains? (get-output-string p2) "snapshot_path_traversal_rejected") => #t))
            (check (null? (%tmp-files-in dir)) => #t))
          (finally (%rm-tree-quiet! dir)))))

    ;; ------------------------------------------------------------------------
    ;; REQ-JPROTO-99: Wave-4 Pure-Scheme `runtime/emmu-kv/` Lock, Lifecycle & Bounds
    ;; ------------------------------------------------------------------------
    (test-case "REQ-JPROTO-99 epoch-ring lock safety/lifecycle, radix-cache & transport bounds"
      ;; 1. Epoch continuation ring
      (check (epoch-ring-create 0) => #f)
      (check (epoch-ring-create 3) => #f)
      (check (epoch-ring-create 2097152) => #f)
      (let ((ring (epoch-ring-create 8)))
        (check (epoch-ring? ring) => #t)
        (check (epoch-ring-destroyed? ring) => #f)
        ;; Invalid u64 inputs MUST return 0 fail-closed WITHOUT deadlocking mutex!
        (check (epoch-ring-enqueue! ring -1 1 1) => 0)
        (check (epoch-ring-enqueue! ring 1 -5 1) => 0)
        (check (epoch-ring-enqueue! ring 1 1 (+ #xFFFFFFFFFFFFFFFF 1)) => 0)
        (check (epoch-ring-enqueue! ring "bad" 1 1) => 0)
        ;; Ring mutex is completely healthy: valid enqueue & fresh dequeue work!
        (check (epoch-ring-enqueue! ring 10 20 30) => 1)
        (check (epoch-ring-fence-epoch! ring) => 2)
        (check (epoch-ring-enqueue! ring 10 20 30) => 1)
        ;; First slot is stale epoch 1 (< 2) -> rejected with -2; second slot is fresh epoch 2 -> 62!
        (check (epoch-ring-dequeue-fresh-checksum! ring) => -2)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => 62)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => -1)
        ;; Destroy marks ring closed and blocks all subsequent operations
        (epoch-ring-destroy! ring)
        (check (epoch-ring-destroyed? ring) => #t)
        (check (epoch-ring-enqueue! ring 1 2 3) => 0)
        (check (epoch-ring-dequeue-checksum! ring) => -1)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => -1)
        (check (epoch-ring-fence-epoch! ring) => 0)
        (check (epoch-ring-current-epoch ring) => 0))
      (check (epoch-ring-bench -5) => 0)

      ;; 2. Radix prefix cache bounds & post-destroy lifecycle
      (let* ((arena (emmu-arena-create 16 4096))
             (blk   (emmu-slab-alloc! arena))
             (rc    (radix-create arena 8)))
        (try
          (begin
            (check (radix-cache-destroyed? rc) => #f)
            ;; Invalid u64 inputs fail closed
            (check (radix-insert! rc -1 blk 100) => 0)
            (check (radix-insert! rc 42 blk -10) => 0)
            (check (radix-insert! rc "bad" blk 100) => 0)
            (check (radix-insert! rc 42 blk 100) => 1)
            (check (radix-lookup rc 42 -5) => -1)
            (check (radix-lookup rc 42 105) => blk)
            (check (radix-pin-ttl! rc 42 105 -1) => 0)
            (check (radix-pin-ttl! rc 42 105 50) => 1)
            (check (radix-live-entries rc) => 1)
            ;; Destroy releases retained refcount & blocks subsequent inserts/lookups
            (radix-destroy! rc)
            (check (radix-cache-destroyed? rc) => #t)
            (check (radix-live-entries rc) => 0)
            (check (radix-insert! rc 99 blk 200) => 0)
            (check (radix-lookup rc 42 200) => -1)
            (check (radix-pin-ttl! rc 42 200 10) => 0)
            (check (radix-release! rc 42) => 0)
            (check (radix-evict-lru! rc 999 4) => 0)
            (check (arena-bench-cow-ops -1) => 0)
            (check (bitset-bench-152k 0) => 0))
          (finally
            (emmu-slab-release! arena blk)
            (emmu-arena-destroy! arena))))

      ;; 3. Transport & single-flight input bounds
      (let ((zones (make-u32vector 2 1))
            (digs  (make-u64vector 2 7))
            (out64 (make-u8vector 64 0))
            (zr32  (make-u8vector 32 #xab))
            (k32   (make-u8vector 32 0))
            (caps  (make-s32vector 12 1)))
        (check (mkv-compute-chain! -1 0 1 zones digs out64) => 0)
        (check (mkv-compute-chain! "bad" 0 1 zones digs out64) => 0)
        (check (mkv-compute-chain! 123 -1 1 zones digs out64) => 0)
        (check (mkv-compute-chain! 123 0 1 zones digs out64) => 1)
        (check (sf-compute-key! zr32 -1 1 0 0 1 1 k32) => 0)
        (check (sf-compute-key! zr32 1 1 0 0 "bad" 1 k32) => 0)
        (check (sf-compute-key! zr32 1 1 0 0 1 1 k32) => 1)
        (check (tp-select-driver 0 1 caps 1 -1024 2) => +tp-reject-no-aead+)
        (check (tp-select-driver 0 1 caps 1 "bad" 2) => +tp-reject-no-aead+)
        (check (tp-select-driver 0 1 caps 1 65536 -1) => +tp-reject-no-aead+)))

    ;; ------------------------------------------------------------------------
    ;; REQ-JPROTO-100: PackStore Atomic PID+Seq, PackStore Path Guard & Kernel Staging
    ;; ------------------------------------------------------------------------
    (test-case "REQ-JPROTO-100 packstore atomic persistence, path guard & kernel-staging tmp cleanup"
      (let* ((dir    (string-append "/tmp/kont-p105-ps-" (number->string (##os-getpid))))
             (ab-dst (string-append dir "/manifest.json")))
        (%rm-tree-quiet! dir)
        (create-directory* dir)
        (try
          (begin
            ;; Atomic PID+seq PackStore A/B write leaves zero .tmp files
            (check (> (packstore-ab-write-atomic-bytes! ab-dst "{\"v\":1}") 0) => #t)
            (check (packstore-ab-read-file-string ab-dst) => "{\"v\":1}")
            (check (> (packstore-ab-write-atomic-bytes! ab-dst "{\"v\":2}") 0) => #t)
            (check (packstore-ab-read-file-string ab-dst) => "{\"v\":2}")
            (check (null? (%tmp-files-in dir)) => #t)

            ;; PackStore HTTP routes reject manifest_path traversal BEFORE touching gw!
            (let ((r1 (packstore-restart-try-http-route!
                        #f "POST /v1/mesh/emmu/paged-bank/checkpoint HTTP/1.1"
                        "{\"manifest_path\":\"/tmp/a/../../etc/shadow\"}"))
                  (r2 (packstore-restart-try-http-route!
                        #f "POST /v1/mesh/emmu/paged-bank/rehydrate HTTP/1.1"
                        "{\"manifest_path\":\"/tmp/a\\\\bad.json\"}")))
              (check (car r1) => "400 Bad Request")
              (check (%str-contains? (cdr r1) "manifest_path_traversal_rejected") => #t)
              (check (car r2) => "400 Bad Request")
              (check (%str-contains? (cdr r2) "manifest_path_traversal_rejected") => #t))

            ;; Kernel-staging CAS artifact & receipt atomic PID+seq writes leave zero .tmp files
            (let ((sk (make-staged-msl-kernel
                        "rms-norm" "kont_p105_test_fn" 256 1024
                        "deadbeef01" "kont_p105_test_fn-deadbeef01"
                        "// msl test kernel\n" '(typed-gpu-ast) #f)))
              (check (write-cas-msl-artifact! dir sk) => #f)
              (check (write-cas-msl-artifact! dir sk) => #t)
              (write-cas-receipt! dir sk "staged" 120 95)
              (check (file-exists? (string-append dir "/kont_p105_test_fn-deadbeef01.msl")) => #t)
              (check (file-exists? (string-append dir "/kont_p105_test_fn-deadbeef01.receipt")) => #t)
              (check (null? (%tmp-files-in dir)) => #t))

            (display "ADR-0180-GATE | pure_ascent_cluster=#t | drain_last_healthy=#t | atomic_snap=#t | wave4_emmu=#t | atomic_persist=#t\n"))
          (finally (%rm-tree-quiet! dir)))))))
