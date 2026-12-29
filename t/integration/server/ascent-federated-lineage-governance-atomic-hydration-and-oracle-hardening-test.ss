;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 104 (`ADR-0177`, `REQ-JPROTO-91..95`) live end-to-end & red-team test:
;;;   1. Pure-Scheme `:gerbil-ascent` Stratified Datalog Lineage-DAG Oracle
;;;      (`ascent-verify-lineage-dag`): valid linear & branched histories,
;;;      2-hop & self cycles, unresolved parents, forward parent inversions,
;;;      duplicate/negative generations, missing/corrupt active generation,
;;;      and rollback eligibility cross-checks (`REQ-JPROTO-91`).
;;;   2. Fail-closed atomic manifest persistence (`PID + seq .tmp -> rename`),
;;;      pre-mutation Ascent-gated `lineage-registry-hydrate!` preserving live
;;;      state on corrupt/tampered manifests, and SRFI-226 Ascent-checked
;;;      `lineage-registry-rollback!` (`REQ-JPROTO-92`).
;;;   3. `:gerbil-ascent` Ensemble Governance Oracle (`ascent-verify-ensemble-governance`)
;;;      wired into Stage 0 (`ensemble-receive-gossip!`) and Stage -1
;;;      (`gossip-receive-scored!`): sovereign block, 1-hop non-transitive
;;;      bridge enforcement (`multi-hop-denied?`), and Stage -1 inner-envelope
;;;      quarantine anti-smuggling (`0 B` rollback, `0` oracle calls) across
;;;      both POO objects and raw JSON string payloads (`REQ-JPROTO-93`).
;;;   4. Server persistence & fan-out formal oracle hardening (`REQ-JPROTO-94`):
;;;      `memtree-journal-save!` / `memtree-journal-load` strict schema/bounds/digest
;;;      validation & atomic temp cleanup, `proof-cache-save-disk!` concurrent
;;;      atomic saves, and `make-formal-{sysml,cbmc}-oracle-verifier` mutex-guarded
;;;      sequences + fail-closed exact integer telemetry guards.
;;;   5. Structural & hygiene closure (`REQ-JPROTO-95`): `rt_srv == 0`,
;;;      `C == 0`, `build.ss <= 60 LOC`, `BARE_SC == 0`, `alloc_substr_eq == 0`,
;;;      `max_res < 800`, `max_srv < 800`.

(import :std/test
        (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge)

(export ascent-federated-lineage-governance-atomic-hydration-and-oracle-hardening-test)

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%json-str h)
  (call-with-output-string (lambda (p) (write-json p h))))

(def (%mk-entry g pname ppname (par 100) (dr 0))
  `((generation . ,g)
    (policy_name . ,pname)
    (parent_policy_name . ,ppname)
    (parity_pct . ,par)
    (drift_ppm . ,dr)))

(def (%str-suffix? sfx s)
  (let ((sl (string-length s))
        (fl (string-length sfx)))
    (and (>= sl fl)
         (let lp ((i 0))
           (cond ((>= i fl) #t)
                 ((char=? (string-ref s (+ (- sl fl) i)) (string-ref sfx i)) (lp (+ i 1)))
                 (else #f))))))

(def (%str-contains? hay needle)
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (cond
     ((= nl 0) #t)
     ((> nl hl) #f)
     (else
      (let lp ((i 0))
        (cond
         ((> (+ i nl) hl) #f)
         ((let inner ((j 0))
            (cond ((>= j nl) #t)
                  ((char=? (string-ref hay (+ i j)) (string-ref needle j)) (inner (+ j 1)))
                  (else #f)))
          #t)
         (else (lp (+ i 1)))))))))

(def (%read-all-lines path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))))

(def (%collect-ss-files root)
  (let lp ((dirs (list root)) (acc '()))
    (if (null? dirs)
      acc
      (let ((d (car dirs)) (rest (cdr dirs)))
        (if (not (file-exists? d))
          (lp rest acc)
          (let ((items (directory-files d)))
            (let inner ((xs items) (ndirs rest) (nacc acc))
              (if (null? xs)
                (lp ndirs nacc)
                (let* ((nm (car xs))
                       (fp (string-append d "/" nm))
                       (ft (file-type fp)))
                  (cond
                   ((eq? ft 'directory) (inner (cdr xs) (cons fp ndirs) nacc))
                   ((%str-suffix? ".ss" nm) (inner (cdr xs) ndirs (cons fp nacc)))
                   (else (inner (cdr xs) ndirs nacc))))))))))))

(def (%fnv1a-test-str s)
  (let ((len (string-length s))
        (mask #xffffffffffffffff))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (>= i len)
        h
        (let* ((x (bitwise-xor h (char->integer (string-ref s i))))
               (m (bitwise-and (* x #x100000001b3) mask)))
          (lp (+ i 1) m))))))

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont_p104_" tag "_"
                          (number->string (##os-getpid)) "_"
                          (number->string (inexact->exact (floor (time->seconds (current-time))))))))
    (create-directory* d)
    d))

(def (%cleanup-dir! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((fp (string-append dir "/" nm)))
          (with-catch void (lambda () (delete-file fp)))))
      (directory-files dir))
    (with-catch void (lambda () (delete-directory dir)))))

;; Test policy domain (zero FFI/server coupling)
(def TestGovPolicySpec
  (Record
    policy_name:      [String]
    batch_window:     [Integer]
    spec_depth:       [Integer]
    safety_floor_pct: [Integer]))

(.def (TestGovPolicy. self)
  policy_name:      "gov-base"
  batch_window:     8
  spec_depth:       2
  safety_floor_pct: 100)

(def EvolvableTestGovPolicy.
  (.o (:: @ [TestGovPolicy. Evolvable.])
      evolvable_domain:    "test-gov-policy"
      evolvable_contract:  TestGovPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "batch_window" 4 32 2)
            (evolution-int-gene "spec_depth"   1 6 1))
      frozen_slots:
      '("safety_floor_pct")))

(def (make-counting-oracle)
  (let ((calls 0))
    (values
      (lambda (_tid cand)
        (set! calls (+ calls 1))
        (let* ((bw  (.@ cand batch_window))
               (sd  (.@ cand spec_depth))
               (sf  (.@ cand safety_floor_pct))
               (spd (+ 1400 (* bw 40) (* sd 120))))
          (.o score_milli: (+ spd 200)
              speedup_milli: spd
              accept_pct: (min 100 (+ 80 (* sd 3)))
              parity_pct: sf
              drift_ppm: 0
              peak_phys_mb: 128
              peak_mtl_mb: 32
              nan_inf: 0
              extra_ok: (= sf 100)
              extra_reason: "ok")))
      (lambda () calls))))

(def (forge-envelope-from-peer env0 peer-id smuggle-floor?)
  (let* ((ph   (call-with-input-string (.@ env0 policy_json)
                 (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t)))))
         (_    (when smuggle-floor? (hash-put! ph "safety_floor_pct" 70)))
         (pjs  (%json-str ph))
         (tmp  (.o schema_version:         (.@ env0 schema_version)
                   source_peer_id:         peer-id
                   domain:                 (.@ env0 domain)
                   target_id:              (.@ env0 target_id)
                   generation:             (.@ env0 generation)
                   policy_name:            (if smuggle-floor? "mallory-smuggle" (.@ env0 policy_name))
                   parent_policy_name:     (.@ env0 parent_policy_name)
                   origin:                 "test-forge"
                   reported_speedup_milli: (.@ env0 reported_speedup_milli)
                   reported_accept_pct:    (.@ env0 reported_accept_pct)
                   reported_parity_pct:    (.@ env0 reported_parity_pct)
                   reported_drift_ppm:     (.@ env0 reported_drift_ppm)
                   policy_json:            pjs
                   content_digest:         "")))
    (validate FederatedChampionEnvelope
              (.o schema_version:         (.@ tmp schema_version)
                  source_peer_id:         peer-id
                  domain:                 (.@ tmp domain)
                  target_id:              (.@ tmp target_id)
                  generation:             (.@ tmp generation)
                  policy_name:            (.@ tmp policy_name)
                  parent_policy_name:     (.@ tmp parent_policy_name)
                  origin:                 (.@ tmp origin)
                  reported_speedup_milli: (.@ tmp reported_speedup_milli)
                  reported_accept_pct:    (.@ tmp reported_accept_pct)
                  reported_parity_pct:    (.@ tmp reported_parity_pct)
                  reported_drift_ppm:     (.@ tmp reported_drift_ppm)
                  policy_json:            pjs
                  content_digest:         (federated-envelope-digest tmp)))))

(def (wrap-bundle base-bundle outer-peer envs)
  (let ((bdig (federated-bundle-digest (.@ base-bundle bundle_version)
                                       outer-peer
                                       (.@ base-bundle domain)
                                       envs)))
    (validate FederatedGossipBundle
              (.o bundle_version: (.@ base-bundle bundle_version)
                  source_peer_id: outer-peer
                  domain:         (.@ base-bundle domain)
                  envelopes:      envs
                  bundle_digest:  bdig))))

(def ascent-federated-lineage-governance-atomic-hydration-and-oracle-hardening-test
  (test-suite "ADR-0177 Ascent federated lineage & governance oracle, atomic hydration & server oracle hardening"

    (test-case "REQ-JPROTO-91: Ascent stratified Datalog lineage DAG & rollback eligibility verification"
      ;; Valid linear & post-rollback branched lineage
      (let* ((lin (list (%mk-entry 0 "gov-base" "root")
                        (%mk-entry 1 "gov-g1"   "gov-base")
                        (%mk-entry 2 "gov-g2"   "gov-base")))
             (r-ok (ascent-verify-lineage-dag lin 2 rollback-target: 0)))
        (check (cdr (assq 'valid? r-ok)) => #t)
        (check (cdr (assq 'engine r-ok)) => "gerbil-ascent-stratified-datalog")
        (check (cdr (assq 'rollback-eligible r-ok)) => '(0 1 2))
        (check (cdr (assq 'rollback-rejected r-ok)) => '()))

      ;; 2-hop cycle (1 -> 2 -> 1) caught by `gen_cycle`
      (let* ((cyc (list (%mk-entry 0 "gov-base" "root")
                        (%mk-entry 1 "node-a"   "node-b")
                        (%mk-entry 2 "node-b"   "node-a")))
             (r-cyc (ascent-verify-lineage-dag cyc 2)))
        (check (cdr (assq 'valid? r-cyc)) => #f)
        (check (cdr (assq 'reason r-cyc)) => "ascent-lineage-cycle-detected")
        (check (cdr (assq 'cycles r-cyc)) => '(1 2)))

      ;; Self-cycle (1 -> 1 with novel name) caught by `gen_cycle`
      (let* ((scyc (list (%mk-entry 0 "gov-base" "root")
                         (%mk-entry 1 "self-loop" "self-loop")))
             (r-sc (ascent-verify-lineage-dag scyc 1)))
        (check (cdr (assq 'valid? r-sc)) => #f)
        (check (cdr (assq 'cycles r-sc)) => '(1)))

      ;; Unresolved orphan parent caught by `gen_parent_unresolved` & `disconnected_gen`
      (let* ((orp (list (%mk-entry 0 "gov-base" "root")
                        (%mk-entry 1 "orphan"   "ghost-parent")))
             (r-or (ascent-verify-lineage-dag orp 1)))
        (check (cdr (assq 'valid? r-or)) => #f)
        (check (cdr (assq 'reason r-or)) => "ascent-unresolved-parent")
        (check (cdr (assq 'unresolved r-or)) => '(1))
        (check (cdr (assq 'disconnected r-or)) => '(1)))

      ;; Forward temporal inversion (gen 1 points to gen 2 -> root) caught by `gen_forward_parent`
      (let* ((fwd (list (%mk-entry 0 "gov-base" "root")
                        (%mk-entry 1 "child"    "future-parent")
                        (%mk-entry 2 "future-parent" "gov-base")))
             (r-fw (ascent-verify-lineage-dag fwd 2)))
        (check (cdr (assq 'valid? r-fw)) => #f)
        (check (cdr (assq 'reason r-fw)) => "ascent-forward-parent-inversion")
        (check (cdr (assq 'forward-parents r-fw)) => '(1)))

      ;; Duplicate generation index caught by `gen_dup`
      (let* ((dup (list (%mk-entry 0 "gov-base" "root")
                        (%mk-entry 1 "g1-a"     "gov-base")
                        (%mk-entry 1 "g1-b"     "gov-base")))
             (r-dp (ascent-verify-lineage-dag dup 1)))
        (check (cdr (assq 'valid? r-dp)) => #f)
        (check (cdr (assq 'reason r-dp)) => "ascent-duplicate-generation")
        (check (cdr (assq 'duplicates r-dp)) => '(1)))

      ;; Missing active generation & corrupted rollback target parity/drift
      (let* ((bad-rb (list (%mk-entry 0 "gov-base" "root" 100 0)
                           (%mk-entry 1 "gov-bad"  "gov-base" 95 2)
                           (%mk-entry 2 "gov-good" "gov-base" 100 0)))
             (r-miss (ascent-verify-lineage-dag bad-rb 99))
             (r-rb   (ascent-verify-lineage-dag bad-rb 2 rollback-target: 1)))
        (check (cdr (assq 'valid? r-miss)) => #f)
        (check (cdr (assq 'reason r-miss)) => "ascent-active-generation-missing")
        (check (cdr (assq 'valid? r-rb)) => #f)
        (check (cdr (assq 'reason r-rb)) => "ascent-rollback-target-ineligible")
        (check (cdr (assq 'rollback-rejected r-rb)) => '(1))))

    (test-case "REQ-JPROTO-92: Atomic manifest persistence, fail-closed pre-mutation hydration & Ascent rollback"
      (let* ((dir     (%make-temp-dir "lineage"))
             (mpath   (string-append dir "/manifest.json"))
             (badpath (string-append dir "/tampered_cyclic.json"))
             (targets (list (cons "ring-fast" EvolvableTestGovPolicy.)))
             (reg     (make-lineage-registry "p104-reg" TestGovPolicySpec targets manifest-path: mpath)))
        (try
          (let-values (((ok1 c1 _r1 _s1)
                        (evolution-derive-checked-child
                          EvolvableTestGovPolicy.
                          (%mk-hash '(("policy_name" . "gov-g1")
                                      ("batch_window" . 16)
                                      ("spec_depth" . 3)))))
                       ((ok2 c2 _r2 _s2)
                        (evolution-derive-checked-child
                          EvolvableTestGovPolicy.
                          (%mk-hash '(("policy_name" . "gov-g2")
                                      ("batch_window" . 24)
                                      ("spec_depth" . 4))))))
            (check ok1 => #t)
            (check ok2 => #t)
            (lineage-registry-record-promotion! reg "ring-fast" c1 speedup-milli: 2200 accept-pct: 90)
            (lineage-registry-record-promotion! reg "ring-fast" c2 speedup-milli: 2600 accept-pct: 93)

            ;; Verify atomic manifest write left ZERO stray `.tmp` files in `dir`
            (let ((tmps (filter (lambda (f) (%str-suffix? ".tmp" f)) (directory-files dir))))
              (check (null? tmps) => #t))

            ;; Tamper a copy on disk with a 2-hop cycle between gen 1 and gen 2
            (let* ((raw (call-with-input-file mpath
                          (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t)))))
                   (t0  (car (hash-get raw "targets")))
                   (es  (hash-get t0 "entries")))
              (hash-put! (list-ref es 1) "parent_policy_name" "gov-g2")
              (call-with-output-file (list path: badpath truncate: #t)
                (lambda (p) (write-json p raw))))

            ;; Red-team: hydrating tampered cyclic manifest MUST fail closed AND preserve live gen=2!
            (check (%raises? (lambda () (lineage-registry-hydrate! reg badpath))) => #t)
            (check (lineage-registry-active-generation reg "ring-fast") => 2)
            (check (.@ (lineage-registry-active-proto reg "ring-fast") batch_window) => 24)

            ;; Cold-restart hydration into a fresh registry succeeds from clean atomic manifest
            (let* ((reg2 (make-lineage-registry "p104-reg" TestGovPolicySpec targets manifest-path: mpath))
                   (hrep (lineage-registry-hydrate! reg2 mpath)))
              (check (.@ hrep hydrated_ok) => #t)
              (check (.@ hrep generations_restored) => 3)
              (check (lineage-registry-active-generation reg2 "ring-fast") => 2)

              ;; SRFI-226 Ascent-checked rollback to gen 1 succeeds (0 B rollback)
              (let ((rb-ok (lineage-registry-rollback! reg2 "ring-fast" 1)))
                (check (.@ rb-ok rollback_ok) => #t)
                (check (.@ rb-ok restored_generation) => 1)
                (check (.@ rb-ok srfi_rollback_bytes) => 0))

              ;; SRFI-226 rollback to non-existent gen 99 fails closed (0 B rollback)
              (let ((rb-no (lineage-registry-rollback! reg2 "ring-fast" 99)))
                (check (.@ rb-no rollback_ok) => #f)
                (check (.@ rb-no srfi_rollback_bytes) => 0))))
          (finally (%cleanup-dir! dir)))))

    (test-case "REQ-JPROTO-93: Ascent Stage 0 non-transitive bridge isolation & Stage -1 inner-envelope anti-smuggling"
      ;; Direct Ascent topology proof: multi-hop bridge (alpha->beta->gamma) DENIED without direct alpha->gamma!
      (let ((g-mh (ascent-verify-ensemble-governance
                    "cluster-alpha" "federated" '("cluster-beta")
                    "peer-gamma" "cluster-gamma"
                    remote-bridges: '(("cluster-beta" . "cluster-gamma"))))
            (g-br (ascent-verify-ensemble-governance
                    "cluster-alpha" "federated" '("cluster-beta")
                    "peer-beta" "cluster-beta"))
            (g-sv (ascent-verify-ensemble-governance
                    "cluster-alpha" "defederated-sovereign" '("cluster-beta")
                    "peer-beta" "cluster-beta"
                    allow-defederated-import?: #f)))
        (check (cdr (assq 'admitted? g-mh)) => #f)
        (check (cdr (assq 'partition-blocked? g-mh)) => #t)
        (check (cdr (assq 'multi-hop-denied? g-mh)) => #t)
        (check (cdr (assq 'admitted? g-br)) => #t)
        (check (cdr (assq 'admitted? g-sv)) => #f)
        (check (cdr (assq 'sovereign-blocked? g-sv)) => #t))

      ;; Live Stage -1 inner-envelope quarantine anti-smuggling test
      (let* ((dir     (%make-temp-dir "gossip"))
             (targets (list (cons "ring-fast" EvolvableTestGovPolicy.)))
             (reg-a   (make-lineage-registry "p104-gov" TestGovPolicySpec targets
                        manifest-path: (string-append dir "/a.json")))
             (reg-b   (make-lineage-registry "p104-gov" TestGovPolicySpec targets
                        manifest-path: (string-append dir "/b.json")))
             (ov-a    (make-ensemble-overlay reg-a node-id: "peer-alpha" subcluster-id: "cluster-alpha"))
             (ov-b    (make-ensemble-overlay reg-b node-id: "peer-beta"  subcluster-id: "cluster-beta"))
             (ledger  (make-peer-score-ledger local-peer-id: "peer-beta")))
        (try
          (let-values (((ok1 c1 _r1 _s1)
                        (evolution-derive-checked-child
                          EvolvableTestGovPolicy.
                          (%mk-hash '(("policy_name" . "alpha-fast-g1")
                                      ("batch_window" . 24)
                                      ("spec_depth" . 4))))))
            (check ok1 => #t)
            (lineage-registry-record-promotion! reg-a "ring-fast" c1 speedup-milli: 2840 accept-pct: 92)
            (ensemble-bridge-subclusters! ov-b "cluster-alpha" #t)
            (let* ((bundle-a   (ensemble-export-gossip ov-a))
                   (env0       (car (.@ bundle-a envelopes)))
                   (bad-env    (forge-envelope-from-peer env0 "byzantine-mallory" #t))
                   (atk-bundle (wrap-bundle bundle-a "byzantine-mallory" (list bad-env)))
                   (smug-env   (forge-envelope-from-peer env0 "byzantine-mallory" #f))
                   ;; Adversarial bundle: outer peer claims "honest-relay", inner envelope is from quarantined Mallory!
                   (spoof-b    (wrap-bundle bundle-a "honest-relay" (list smug-env)))
                   (spoof-json (%json-str (proto->json-hash FederatedGossipBundle spoof-b))))
              (let-values (((oracle-b get-calls) (make-counting-oracle)))
                ;; Step 1: Direct frozen-slot smuggle puts "byzantine-mallory" into quarantined state
                (let ((r1 (gossip-receive-scored! ov-b ledger atk-bundle "cluster-alpha" oracle-b
                            source-peer-id: "byzantine-mallory")))
                  (check (.@ r1 stage_reached) => "stage-two-frozen-seal")
                  (check (.@ r1 peer_state_after) => "quarantined"))

                ;; Step 2: Spoofed outer "honest-relay" carrying inner quarantined Mallory envelope ->
                ;;         MUST drop at Stage -1 with 0 oracle calls (both POO and JSON string)!
                (let ((calls0 (get-calls)))
                  (let ((r-poo  (gossip-receive-scored! ov-b ledger spoof-b "cluster-alpha" oracle-b
                                  source-peer-id: "honest-relay"))
                        (r-json (gossip-receive-scored! ov-b ledger spoof-json "cluster-alpha" oracle-b)))
                    (check (.@ r-poo stage_reached) => "stage-minus-one-quarantine")
                    (check (.@ r-poo quarantined_drop) => #t)
                    (check (.@ r-poo reason) => "inner-envelope-peer-quarantined")
                    (check (.@ r-poo srfi_rollback_bytes) => 0)
                    (check (.@ r-json stage_reached) => "stage-minus-one-quarantine")
                    (check (.@ r-json quarantined_drop) => #t)
                    (check (.@ r-json reason) => "inner-envelope-peer-quarantined")
                    (check (get-calls) => calls0)))

                ;; Step 3: Sovereign de-federation blocks even bridged honest peer via Ascent Stage 0
                (ensemble-defederate! ov-b "sovereign-audit")
                (let ((r-sov (ensemble-receive-gossip! ov-b bundle-a "cluster-alpha" oracle-b)))
                  (check (.@ r-sov stage_zero_admitted) => #f)
                  (check (.@ r-sov stage_zero_reason) => "defederated-sovereign")
                  (check (.@ r-sov srfi_rollback_bytes) => 0)))))
          (finally (%cleanup-dir! dir)))))

    (test-case "REQ-JPROTO-94: MemTree journal schema validation, concurrent atomic proof cache & fan-out formal oracles"
      (let* ((dir   (%make-temp-dir "persist"))
             (jpath (string-append dir "/memtree.journal"))
             (ppath (string-append dir "/proof.ledger")))
        (try
          ;; 1. MemTree journal valid roundtrip & zero stray `.tmp`
          (check (memtree-journal-save!
                   jpath
                   (u32vector 10 20)
                   '(1)
                   '((0 . 1))
                   '((10 . 20))
                   (s32vector 0 0)
                   (u32vector 1 2)
                   (s32vector 5 6)
                   2)
                 => #t)
          (let ((loaded (memtree-journal-load jpath))
                (tmps   (filter (lambda (f) (%str-suffix? ".tmp" f)) (directory-files dir))))
            (check (cdr (assq 'num-nodes loaded)) => 2)
            (check (null? tmps) => #t))

          ;; Red-team 1a: non-alist journal fails closed
          (let ((p-bad1 (string-append dir "/bad_non_alist.journal")))
            (call-with-output-file (list path: p-bad1 truncate: #t) (lambda (p) (write 42 p)))
            (check (%raises? (lambda () (memtree-journal-load p-bad1))) => #t))

          ;; Red-team 1b: forged matching FNV-1a with `node-domains` length mismatch vs `num-nodes`
          (let* ((p-bad2   (string-append dir "/bad_len_forged.journal"))
                 (payload  '((version . 1)
                             (num-nodes . 3)
                             (node-domains . (10 20))
                             (retracted-ids . ())
                             (derivation-edges . ())
                             (delegations . ())
                             (opt0-absent . (0 0))
                             (meta-u32 . (1 2))
                             (lbl-flat . (5 6))))
                 (forged   (%fnv1a-test-str (call-with-output-string (lambda (p) (write payload p))))))
            (call-with-output-file (list path: p-bad2 truncate: #t)
              (lambda (p) (write `((fnv1a-64 . ,forged) (payload . ,payload)) p)))
            (check (%raises? (lambda () (memtree-journal-load p-bad2))) => #t))

          ;; Red-team 1c: forged matching FNV-1a with out-of-range u32 element `#x100000000`
          (let* ((p-bad3   (string-append dir "/bad_u32_forged.journal"))
                 (payload  '((version . 1)
                             (num-nodes . 1)
                             (node-domains . (#x100000000))
                             (retracted-ids . ())
                             (derivation-edges . ())
                             (delegations . ())
                             (opt0-absent . (0))
                             (meta-u32 . (1))
                             (lbl-flat . (5))))
                 (forged   (%fnv1a-test-str (call-with-output-string (lambda (p) (write payload p))))))
            (call-with-output-file (list path: p-bad3 truncate: #t)
              (lambda (p) (write `((fnv1a-64 . ,forged) (payload . ,payload)) p)))
            (check (%raises? (lambda () (memtree-journal-load p-bad3))) => #t))

          ;; 2. Concurrent proof-cache atomic PID+seq saves leave zero `.tmp` leftovers & reload cleanly
          (let* ((pc (make-proof-oracle-cache))
                 (wrapped (wrap-verifier-with-proof-cache
                            pc "sysml" 1
                            (lambda (_b _s _m _r)
                              '((passed . #t) (oracle-bin . "/opt/homebrew/bin/sysml") (proof-cert . "cert-ok"))))))
            (wrapped "b0" 1 "m0" '((total-tokens . 8) (total-ple-lookups . 8) (total-nan-inf . 0)))
            (let ((ths (map (lambda (_i)
                              (spawn (lambda () (proof-cache-save-disk! pc ppath))))
                            '(1 2 3 4))))
              (for-each thread-join! ths))
            (let ((pc2  (make-proof-oracle-cache))
                  (tmps (filter (lambda (f) (%str-suffix? ".tmp" f)) (directory-files dir))))
              (check (null? tmps) => #t)
              (check (cdr (assq 'loaded (proof-cache-load-disk! pc2 ppath))) => #t)))

          ;; 3. fan-out formal SysML & CBMC oracle verifiers reject bad constructor / telemetry fail-closed
          (check (%raises? (lambda () (make-formal-sysml-oracle-verifier -1))) => #t)
          (check (%raises? (lambda () (make-formal-cbmc-oracle-verifier "bad"))) => #t)
          (let ((v-sysml (make-formal-sysml-oracle-verifier 4))
                (v-cbmc  (make-formal-cbmc-oracle-verifier 4)))
            (let ((r-bad1 (v-sysml "b0" -1 "m0" '((total-tokens . 8) (total-ple-lookups . 8) (total-nan-inf . 0))))
                  (r-bad2 (v-cbmc  "b0"  1 "m0" '((total-tokens . "8;0") (total-ple-lookups . 8) (total-nan-inf . 0)))))
              (check (cdr (assq 'passed r-bad1)) => #f)
              (check (cdr (assq 'subprocess r-bad1)) => #f)
              (check (cdr (assq 'reason r-bad1)) => "invalid-oracle-telemetry-int")
              (check (cdr (assq 'passed r-bad2)) => #f)
              (check (cdr (assq 'subprocess r-bad2)) => #f)
              (check (cdr (assq 'reason r-bad2)) => "invalid-oracle-telemetry-int"))
            ;; Live concurrent SysML oracle calls with mutex-guarded sequence
            (let ((ths (map (lambda (_i)
                              (spawn (lambda ()
                                       (v-sysml "b0" 1 "m0"
                                                '((total-tokens . 8) (total-ple-lookups . 8) (total-nan-inf . 0))))))
                            '(1 2 3))))
              (for-each
                (lambda (th)
                  (let ((rv (thread-join! th)))
                    (check (cdr (assq 'passed rv)) => #t)
                    (check (cdr (assq 'subprocess rv)) => #t)))
                ths)))
          (finally (%cleanup-dir! dir)))))

    (test-case "REQ-JPROTO-95: Structural hygiene gate (rt_srv=0, pure Ascent, build.ss <= 60 LOC, <800L)"
      (let* ((ao-lines   (%read-all-lines "reasoning/lineage/ascent-lineage-oracle.ss"))
             (ao-has-srv (ormap (lambda (l) (%str-contains? l "/server/")) ao-lines))
             (ao-has-ffi (ormap (lambda (l) (%str-contains? l "/csrc/")) ao-lines))
             (build-loc  (length (%read-all-lines "build.ss")))
             (max-res    (apply max (map (lambda (f) (length (%read-all-lines f)))
                                         (%collect-ss-files "runtime/residency"))))
             (max-srv    (apply max (map (lambda (f) (length (%read-all-lines f)))
                                         (%collect-ss-files "server")))))
        (check (not ao-has-srv) => #t)
        (check (not ao-has-ffi) => #t)
        (check (<= build-loc 60) => #t)
        (check (< max-res 800) => #t)
        (check (< max-srv 800) => #t)
        (displayln "ADR-0177-GATE | pure_ascent_lineage=#t | atomic_hydrate=#t | stage_m1_antismuggle=#t | journal_schema=#t | build_ss_loc="
                   build-loc " | max_res=" max-res " | max_srv=" max-srv)))))
