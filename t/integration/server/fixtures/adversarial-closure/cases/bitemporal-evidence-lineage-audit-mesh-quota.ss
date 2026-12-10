;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Bi-Temporal Causality, Evidence Quarantine,
;;; Lineage Persistence, Cryptographic Audit Chain, Distributed Handoff Mesh &
;;; Tenant Silicon Quota Admission (`REQ-DELC-22`, `RT-46..RT-51`).

(import :std/test
        :std/sync/threads
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh)

(export bitemporal-evidence-lineage-audit-mesh-quota-test)

(def (%mk-fx-dir tag)
  (let ((dir (string-append "/tmp/kont-fx-bela-" tag "-" (number->string (##os-getpid)))))
    (when (file-exists? dir)
      (for-each (lambda (f)
                  (with-catch void (lambda () (delete-file (string-append dir "/" f)))))
                (with-catch (lambda (_) '()) (lambda () (directory-files dir)))))
    (create-directory* dir)
    dir))

(def (%rm-fx-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (f)
                (with-catch void (lambda () (delete-file (string-append dir "/" f)))))
              (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def bitemporal-evidence-lineage-audit-mesh-quota-test
  (test-suite "Adversarial Fixture: Bi-Temporal, Evidence, Lineage, Audit, Mesh & Quota (REQ-DELC-22)"

    (test-case "RT-46: Off-lock invalidation callback (no self-deadlock), NaN price fail-closed, and monotonic reset epoch"
      (let* ((fs (make-live-fact-store))
             (cb-epoch 0)
             (cb-ran? #f))
        (fact-store-upsert! fs "Q-1" #t 50.0 "ok-quote")
        ;; Bind a callback that re-enters `fact-store-epoch` and `fact-store-get`!
        (fact-store-bind-req-dep!
          fs "req-reentrant" "Q-1" 100.0
          (lambda (_fid _ver _v _p _qs)
            (set! cb-epoch (fact-store-epoch fs))
            (set! cb-ran? (and (fact-store-get fs "Q-1") #t))))
        ;; Retract Q-1 -> callback executes cleanly OUTSIDE `s.mu` (zero deadlock!)
        (fact-store-upsert! fs "Q-1" #f 50.0 "retracted")
        (check cb-ran? => #t)
        (check (> cb-epoch 0) => #t)
        ;; Non-finite NaN price MUST fail closed in both invalidation predicate and snapshot check!
        (check (fact-invalidates-branch? #t +nan.0 100.0) => #t)
        (check (fact-invalidates-branch? #t 50.0 +nan.0) => #t)
        (fact-store-upsert! fs "Q-NAN" #t +nan.0 "nan-quote")
        (let ((snap (fact-store-check-snapshot! fs "req-nan" '("Q-NAN") 100.0)))
          (check (car snap) => #f))
        ;; Reset clears req-deps/rev-deps and strictly advances monotonic epoch
        (let ((ep-before (fact-store-epoch fs)))
          (fact-store-reset! fs #t)
          (check (> (fact-store-epoch fs) ep-before) => #t)
          (check (fact-store-get fs "Q-NAN") => #f))))

    (test-case "RT-47: Slice 51 anti-spoof endorsement, zero rejected resurrection, mid-flight decode seal fence, and close"
      (let* ((fs (make-live-fact-store))
             (es (make-live-evidence-store))
             (p1 (hash ("weights_id" 7) ("prefix_layer" 1) ("numeric_mode" 1) ("kv_layout" 1))))
        ;; Seed untrusted quarantined entry proposed by "alice"
        (evidence-store-seal! es 9001 (hash->producer-digest p1) 10 5 '("F-SEC") #t #t #t 12 "secret-claim"
                              "" default-valid-time-domain default-knowledge-time-domain 'observed
                              'untrusted-ingest "alice" '())
        ;; 1. Proposer-spoofing self-endorsement: endorsement claims proposer="bob" while endorser="alice"
        ;;    MUST be rejected as self-endorsement-forbidden!
        (let* ((cc-spoof (hash ("query_digest" 9001) ("producer_digest" p1)
                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                               ("dep_keys" '("F-SEC")) ("policy_authorized" #t) ("taint_clean" #t)
                               ("endorsement" (hash ("proposer" "bob")
                                                    ("endorser" "alice")
                                                    ("bound_cut" "valid-clock:10|knowledge-clock:5")))))
               (r-spoof (evidence-store-execute-or-bypass! es fs cc-spoof "p" 8 (lambda (_p _m) (values "x" 0 #f)))))
          (check (not (string=? (hash-get r-spoof "selected_tier") "tier-bypass")) => #t)
          (check (hash-get (hash-get r-spoof "quarantine") "promoted") => #f)
          (check (hash-get (hash-get r-spoof "quarantine") "reason") => "self-endorsement-forbidden"))
        ;; 2. Mismatched proposer with third-party endorser ("bob" != "alice") MUST also be rejected!
        (let* ((cc-mis (hash ("query_digest" 9001) ("producer_digest" p1)
                             ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                             ("dep_keys" '("F-SEC")) ("policy_authorized" #t) ("taint_clean" #t)
                             ("endorsement" (hash ("proposer" "bob")
                                                  ("endorser" "charlie")
                                                  ("bound_cut" "valid-clock:10|knowledge-clock:5")))))
               (r-mis (evidence-store-execute-or-bypass! es fs cc-mis "p" 8 (lambda (_p _m) (values "x" 0 #f)))))
          (check (hash-get (hash-get r-mis "quarantine") "promoted") => #f)
          (check (hash-get (hash-get r-mis "quarantine") "reason") => "proposer-mismatch-forbidden"))
        ;; 3. Reject quarantined entry -> subsequent valid endorsement MUST NOT resurrect it!
        (let ((r-rej (evidence-store-execute-or-bypass!
                       es fs
                       (hash ("query_digest" 9001) ("producer_digest" p1)
                             ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                             ("dep_keys" '("F-SEC")) ("policy_authorized" #t) ("taint_clean" #t)
                             ("reject_quarantined" #t))
                       "p" 8 (lambda (_p _m) (values "x" 0 #f)))))
          (check (hash-get (hash-get r-rej "quarantine") "memory_tier") => "rejected"))
        (let ((r-res (evidence-store-execute-or-bypass!
                       es fs
                       (hash ("query_digest" 9001) ("producer_digest" p1)
                             ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                             ("dep_keys" '("F-SEC")) ("policy_authorized" #t) ("taint_clean" #t)
                             ("proposer" "alice") ("endorser" "auditor-z")
                             ("endorsement_bound_cut" "valid-clock:10|knowledge-clock:5"))
                       "p" 8 (lambda (_p _m) (values "x" 0 #f)))))
          (check (hash-get (hash-get r-res "quarantine") "promoted") => #f)
          (check (hash-get (hash-get r-res "quarantine") "reason") => "candidate-already-rejected"))
        ;; 4. Mid-flight fact retraction DURING live decode MUST block auto-seal!
        (fact-store-upsert! fs "F-LIVE" #t 10.0 "live" 1 1)
        (let ((r-mid (evidence-store-execute-or-bypass!
                       es fs
                       (hash ("query_digest" 9002) ("producer_digest" p1)
                             ("query_cut" (hash ("valid_time" 2) ("knowledge_time" 2)))
                             ("dep_keys" '("F-LIVE")) ("policy_authorized" #t) ("taint_clean" #t))
                       "p" 8
                       (lambda (_p _m)
                         ;; Retract dependency mid-decode!
                         (fact-store-upsert! fs "F-LIVE" #f 10.0 "retracted-midflight" 3 3)
                         (values "stale-output" 7 #t)))))
          (check (hash-get r-mid "auto_sealed") => #f)
          (check (hash-get r-mid "seal_blocked_reason") => "bitemporal-cone-mutated-during-decode")
          (check (evidence-store-get es 9002 "") => #f))
        ;; 5. Exact-once close fence
        (check (evidence-store-close! es) => #t)
        (check (evidence-store-close! es) => #f)
        (check (evidence-store-closed? es) => #t)
        (let ((s-closed (evidence-store-seal! es 9003 (hash->producer-digest p1) 1 1 '() #t #t #t 4 "x")))
          (check (hash-get s-closed "sealed") => #f)
          (check (hash-get s-closed "reason") => "evidence-store-closed"))))

    (test-case "RT-48: Lineage registry error-safe lock, disk-first rollback, off-lock callback, and champion invariant gate"
      (let* ((dir (%mk-fx-dir "rt48"))
             (mpath (path-expand "lineage-manifest.json" dir))
             (bad-path "/nonexistent-kontinuum-ro-dir/sub/manifest.json")
             (reentered-gen -1)
             (reg #f))
        (unwind-protect
          (begin
            (set! reg
                  (make-lineage-registry
                    "rt48-reg" TelemetryGuardSpec
                    (list (cons "t1" EvolvableTelemetryGuard.))
                    manifest-path: mpath
                    on-activate: (lambda (tid _proto)
                                   ;; Callback re-enters registry! Would deadlock if called inside `mtx`.
                                   (when reg
                                     (set! reentered-gen (lineage-registry-active-generation reg tid))))))
            ;; 1. Invalid tid MUST raise without poisoning `mtx`
            (let ((caught? #f))
              (with-catch (lambda (_) (set! caught? #t))
                (lambda () (lineage-registry-active-proto reg "unknown-tid")))
              (check caught? => #t)
              (check (lineage-registry-active-generation reg "t1") => 0))
            ;; 2. Disk-write failure during promotion MUST roll back in-memory generation (zero split-brain!)
            (let ((io-err? #f))
              (with-catch (lambda (_) (set! io-err? #t))
                (lambda ()
                  (lineage-registry-record-promotion!
                    reg "t1" EvolvableTelemetryGuard. manifest-path: bad-path)))
              (check io-err? => #t)
              (check (lineage-registry-active-generation reg "t1") => 0)
              (check (lineage-registry-promotions-total reg) => 0))
            ;; 3. Valid promotion persists cleanly and invokes `on-activate` OUTSIDE `mtx`
            (lineage-registry-record-promotion! reg "t1" EvolvableTelemetryGuard. manifest-path: mpath)
            (check (lineage-registry-active-generation reg "t1") => 1)
            (check reentered-gen => 1)
            ;; 4. Poisoned auto-evolve champion (drift > 0 or parity < 100 or nan_inf > 0) MUST be rejected!
            (let ((rep (lineage-registry-run-auto-evolve!
                         reg "t1"
                         (lambda ()
                           (.o champion_policy: EvolvableTelemetryGuard.
                               champion_speedup_milli: 2500 champion_accept_pct: 95
                               champion_parity_pct: 92 champion_drift_ppm: 50
                               snapshot_path: "" peak_phys_mb: 128 peak_mtl_mb: 32 nan_inf: 1))
                         force?: #t manifest-path: mpath)))
              (check (.@ rep triggered) => #f)
              (check (.@ rep trigger_reason) => "champion-invariant-rejected")
              (check (lineage-registry-active-generation reg "t1") => 1)))
          (%rm-fx-dir dir))))

    (test-case "RT-49: Audit chain detects forged same-length tail rewrite & deleted rotated archive + atomic SIGHUP reload"
      (let* ((dir (%mk-fx-dir "rt49"))
             (ctrl (make-audit-chain-policy-controller dir max-audit-bytes: 384)))
        (unwind-protect
          (begin
            (append-emmu-audit-entry! ctrl 10 'quota-admit 200 "entry-one")
            (append-emmu-audit-entry! ctrl 10 'quota-admit 200 "entry-two")
            (append-emmu-audit-entry! ctrl 10 'quota-admit 200 "entry-three")
            (let ((v0 (verify-emmu-audit-chain ctrl)))
              (check (cdr (assq 'valid? v0)) => #t))
            (check (> (AuditChainPolicyController-rotations-total ctrl) 0) => #t)
            ;; 1. Deleting rotated archive `emmu-audit.jsonl.1` MUST fail closed!
            (let ((rot-p (path-expand "emmu-audit.jsonl.1" dir)))
              (check (file-exists? rot-p) => #t)
              (delete-file rot-p)
              (let ((v-del (verify-emmu-audit-chain ctrl)))
                (check (cdr (assq 'valid? v-del)) => #f)
                (check (cdr (assq 'status v-del)) => 'rotated-archive-missing)))
            ;; 2. Forging a brand-new valid hash chain of the SAME length on disk MUST fail tail-hash check!
            (let* ((dir2 (%mk-fx-dir "rt49-forge"))
                   (ctrl-real (make-audit-chain-policy-controller dir2 max-audit-bytes: 65536))
                   (dir-fake  (%mk-fx-dir "rt49-fake"))
                   (ctrl-fake (make-audit-chain-policy-controller dir-fake max-audit-bytes: 65536)))
              (unwind-protect
                (begin
                  (append-emmu-audit-entry! ctrl-real 10 'quota-admit 200 "legitimate-audit-op")
                  (append-emmu-audit-entry! ctrl-fake 10 'quota-admit 200 "forged-benign-op")
                  ;; Swap forged file (same seq=1, valid self-consistent SHA-256!) into ctrl-real's directory
                  (let ((fake-bytes (call-with-input-file (path-expand "emmu-audit.jsonl" dir-fake)
                                      (lambda (p) (read-line p #f)))))
                    (call-with-output-file (list path: (path-expand "emmu-audit.jsonl" dir2) truncate: #t)
                      (lambda (p) (display fake-bytes p))))
                  (let ((v-forge (verify-emmu-audit-chain ctrl-real)))
                    (check (cdr (assq 'valid? v-forge)) => #f)
                    (check (cdr (assq 'status v-forge)) => 'hash-tamper)))
                (%rm-fx-dir dir2)
                (%rm-fx-dir dir-fake)))
            ;; 3. Lock-free atomic SIGHUP latch + single-lock reload applies cleanly
            (reset-emmu-sighup-count!)
            (install-emmu-sighup-handler!)
            (stage-pending-sighup-policy! ctrl 8 (* 128 1024 1024) 32768 8192)
            (raise-emmu-sighup-self!)
            (let ((sres (poll-and-apply-sighup-policy-reload! ctrl 10)))
              (check (cdr (assq 'triggered? sres)) => #t)
              (check (cdr (assq 'applied? sres)) => #t)
              (check (cdr (assq 'max-sessions sres)) => 8))
            (restore-emmu-sighup-handler!))
          (%rm-fx-dir dir))))

    (test-case "RT-50: Distributed handoff mesh blocks cross-tenant hijack, epoch downgrade, and hop-count reset"
      (let* ((mesh-a (make-distributed-handoff-mesh "node-a" max-handoff-hops: 2))
             (mesh-b (make-distributed-handoff-mesh "node-b" max-handoff-hops: 2))
             (mesh-c (make-distributed-handoff-mesh "node-c" max-handoff-hops: 2)))
        ;; Register Tenant 100 on mesh-a at epoch 5, hop 1
        (check (distributed-handoff-mesh-register-owned! mesh-a "sess-x" 100 epoch: 5 hop-count: 1) => 5)
        ;; 1. Backward epoch downgrade on register-owned! MUST clamp monotonically (>= 5)
        (check (distributed-handoff-mesh-register-owned! mesh-a "sess-x" 100 epoch: 1 hop-count: 1) => 5)
        ;; 2. Cross-tenant overwrite on register-owned! MUST be rejected
        (let ((hijack-err? #f))
          (with-catch (lambda (_) (set! hijack-err? #t))
            (lambda () (distributed-handoff-mesh-register-owned! mesh-a "sess-x" 200 epoch: 9)))
          (check hijack-err? => #t))
        ;; 3. Legitimate export from node-a -> node-b advances epoch 5 -> 6, hop 1 -> 2
        (let-values (((ok? _st _r env) (distributed-handoff-mesh-export! mesh-a "sess-x" 100 "node-b" override-hop-count: 0)))
          (check ok? => #t)
          ;; override-hop-count: 0 MUST NOT lower recorded hop-count (1 -> 2, NOT 0 -> 1!)
          (check (DistributedHandoffEnvelope-hop-count env) => 2)
          (let-values (((aok? ast _ar aep)
                        (distributed-handoff-mesh-accept!
                          mesh-b "sess-x" 100 "node-a"
                          (DistributedHandoffEnvelope-source-epoch env)
                          (DistributedHandoffEnvelope-target-epoch env)
                          (DistributedHandoffEnvelope-hop-count env)
                          (DistributedHandoffEnvelope-checkpoint-count env)
                          (DistributedHandoffEnvelope-ticket-digest-hex env)
                          (DistributedHandoffEnvelope-envelope-seal-hex env))))
            (check aok? => #t)
            (check ast => 200)
            (check aep => 6)))
        ;; 4. Tenant 200 exports valid self-consistent envelope for SAME session-id "sess-x" at epoch 7
        ;;    and attacks node-b -> MUST be rejected 403 'tenant-mismatch!
        (distributed-handoff-mesh-register-owned! mesh-c "sess-x" 200 epoch: 6 hop-count: 0)
        (let-values (((ok2? _st2 _r2 env2) (distributed-handoff-mesh-export! mesh-c "sess-x" 200 "node-b")))
          (check ok2? => #t)
          (let-values (((hij? hst hrsn hep)
                        (distributed-handoff-mesh-accept!
                          mesh-b "sess-x" 200 "node-c"
                          (DistributedHandoffEnvelope-source-epoch env2)
                          (DistributedHandoffEnvelope-target-epoch env2)
                          (DistributedHandoffEnvelope-hop-count env2)
                          (DistributedHandoffEnvelope-checkpoint-count env2)
                          (DistributedHandoffEnvelope-ticket-digest-hex env2)
                          (DistributedHandoffEnvelope-envelope-seal-hex env2))))
            (check hij? => #f)
            (check hst => 403)
            (check hrsn => 'tenant-mismatch)
            (check hep => 6)))))

    (test-case "RT-51: Tenant silicon quota fails closed on negative bytes/tokens & uses lock-free atomic signals"
      (let* ((dir (%mk-fx-dir "rt51"))
             (ctrl (make-observability-quota-controller max-sessions: 4 max-bytes: 4096 max-tokens: 64)))
        (let-values (((aok? _ac coord) (acquire-graceful-drain-coordinator! dir)))
          (check aok? => #t)
          (unwind-protect
            (begin
              (reset-emmu-signal-latch!)
              ;; Fill tenant 42 to 100% of max-bytes (4096)
              (let-values (((a1? st1 _i1) (admit-tenant-silicon-quota! ctrl coord 42 1 4096 64)))
                (check a1? => #t)
                (check st1 => 200))
              ;; Negative req-bytes / req-tokens MUST fail closed with 400 'reject-invalid (zero free bypass!)
              (let-values (((aneg? stneg ineg) (admit-tenant-silicon-quota! ctrl coord 42 1 -1024 0)))
                (check aneg? => #f)
                (check stneg => 400)
                (check (cdr (assq 'status ineg)) => 'reject-invalid))
              (let-values (((aneg2? stneg2 ineg2) (admit-tenant-silicon-quota! ctrl coord 42 1 0 -5)))
                (check aneg2? => #f)
                (check stneg2 => 400)
                (check (cdr (assq 'status ineg2)) => 'reject-invalid))
              ;; Negative release MUST fail closed without mutating active quota
              (let ((rneg (release-tenant-silicon-quota! ctrl 42 -1 0 0)))
                (check (cdr (assq 'valid? rneg)) => #f)
                (check (cdr (assq 'used-bytes rneg)) => 4096))
              ;; Lock-free signal latch smoke
              (install-emmu-signal-handlers!)
              (raise-emmu-self-signal! 'sigterm)
              (check (poll-emmu-signal-state) => 'sigterm)
              (check (> (emmu-signal-count) 0) => #t)
              (reset-emmu-signal-latch!)
              (restore-emmu-signal-handlers!)
              (release-graceful-drain-coordinator! coord))
            (%rm-fx-dir dir)))))))
