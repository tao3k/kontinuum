;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT Suite for Constitutional Law 19:
;;;   1. Pure POO/CLOS-MOP `DeltaChainCompactionPolicy.` & `CausalFocalIsolationPolicy.`
;;;      with reactive `trace-slot-dependencies` (`CC-1a..1c`, `FI-2a..2c`, `AC-3a`,
;;;      `[RED-NEG-CF-1..6]`).
;;;   2. On-Disk Crash-Atomic `O(K) -> O(1)` `KONTGAR1` Delta-Chain Compaction
;;;      (`PersistentMrrGraphArDeltaCompactor.`) over a 12-link chain with
;;;      `snapshot.manifest.v1.sexp` PHYSICALLY DELETED, verifying `0 B` base
;;;      mutation (SHA-256 bit-identical), `100%` dead/superseded stripping,
;;;      cross-chunk CSC ancestor wakeup, crash-before-ref recovery, cross-tenant
;;;      isolation, and 1-byte tamper rejection.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-create-directory*
                 host-storage-read-file-u8vector
                 host-storage-write-file-u8vector
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-compactor
        :tao3k/kontinuum/runtime/residency/epistemic-compact-focal-closure)

(export delta-compaction-focal-isolation-pbt-test)

(def (%sha256-hex-u8 (u8 : :u8vector))
  (hex-encode (host-crypto-sha256 u8)))

(def (%mk-fact eid fid body auth kt)
  (make-sediment-fact-record
    fid eid "rel/pbt" 1 auth "pbt/source" 'complete 'valid
    "dom-law19" 0 999999999999 kt #f #f
    (ics-sediment-sha256-hex body) body))

(def (%mk-org-node id parent-id stratum auth body (defeated? #f))
  (let ((rb (string-length body)))
    (make-epistemic-org-node
      id parent-id (or parent-id id) (if (fx= stratum 0) 1 2) stratum
      (string-append "Heading " id) '("pbt") '() '() '() '() #t
      (if defeated? +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ +EPISTEMIC-MODE-COMMITTED+)
      0 0 999999999999 100 auth "dom-law19" rb rb rb '())))

(def delta-compaction-focal-isolation-pbt-test
  (test-suite "Constitutional Law 19 — Delta-Chain Compaction (O(K)->O(1)) & Query-Scoped Focal Isolation"

    (test-case "1. Pure POO/CLOS-MOP DeltaChainCompactionPolicy. & [RED-NEG-CF-1..3] + AC-3a"
      (let ((ok-v (delta-compaction-evaluate
                    DeltaChainCompactionPolicy.
                    12 1 #t 0 5 5 0 2 5 0 1 1 #t #t #t)))
        (check (delta-compaction-verdict-admitted? ok-v) => #t)
        (check (delta-compaction-verdict-reason ok-v) => 'delta-chain-compacted-o1-admitted)
        (check (pair? (delta-compaction-verdict-observed-slots ok-v)) => #t))
      ;; [RED-NEG-CF-1] Historical base mutation (> 0 bytes rewritten) -> REJECTED
      (let ((v1 (delta-compaction-evaluate
                  DeltaChainCompactionPolicy.
                  12 1 #t 4096 5 5 0 2 5 0 1 1 #t #t #t)))
        (check (delta-compaction-verdict-admitted? v1) => #f)
        (check (delta-compaction-verdict-reason v1) => 'historical-base-mutated-on-compaction))
      ;; [RED-NEG-CF-2] Zombie revival OR verbatim summary loss -> REJECTED
      (let ((v2a (delta-compaction-evaluate
                   DeltaChainCompactionPolicy.
                   12 1 #t 0 5 5 0 2 5 1 1 1 #t #t #t))
            (v2b (delta-compaction-evaluate
                   DeltaChainCompactionPolicy.
                   12 1 #t 0 5 4 64 2 5 0 1 1 #t #t #t)))
        (check (delta-compaction-verdict-admitted? v2a) => #f)
        (check (delta-compaction-verdict-reason v2a) => 'zombie-revived-in-compacted-chunk)
        (check (delta-compaction-verdict-admitted? v2b) => #f)
        (check (delta-compaction-verdict-reason v2b) => 'verbatim-summary-loss-on-compaction))
      ;; [RED-NEG-CF-3] Ref swapped before children OR broken parent != base OR depth != 1 -> REJECTED
      (let ((v3a (delta-compaction-evaluate
                   DeltaChainCompactionPolicy.
                   12 1 #t 0 5 5 0 2 5 0 1 1 #t #f #t))
            (v3b (delta-compaction-evaluate
                   DeltaChainCompactionPolicy.
                   12 1 #f 0 5 5 0 2 5 0 1 1 #t #t #t))
            (v3c (delta-compaction-evaluate
                   DeltaChainCompactionPolicy.
                   12 2 #t 0 5 5 0 2 5 0 1 1 #t #t #t)))
        (check (delta-compaction-verdict-admitted? v3a) => #f)
        (check (delta-compaction-verdict-admitted? v3b) => #f)
        (check (delta-compaction-verdict-admitted? v3c) => #f))
      ;; Theorem AC-3a: threshold trigger enforces O(1) bounded depth
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 7 8) => #f)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 8 8) => #t)
      (check (delta-compaction-should-trigger? DeltaChainCompactionPolicy. 24 8) => #t))

    (test-case "2. Pure CausalFocalIsolationPolicy. (FI-2a..2c, Zero Cross-Entity Bleed & Non-Destructive)"
      (let* ((n-reactor (%mk-org-node "sec-reactor-spec" #f 0 3 "340 Volts and 14.5 mg/s."))
             (n-parent  (%mk-org-node "sec-injector-parent" #f 1 2 "Plasma bus v2 lineage."))
             (n-inject  (%mk-org-node "sec-delta-injector" "sec-injector-parent" 0 2 "515 Volts, 31.2 mg/s, 42000 RPM."))
             (n-optical (%mk-org-node "sec-delta-optical" #f 0 2 "880 nm and 12.4 GHz."))
             (n-dead    (%mk-org-node "sec-defeated-old" #f 1 1 "Obsolete 110 Volts." #t))
             (nodes     (list n-reactor n-parent n-inject n-optical n-dead))
             (nht       (let ((h (make-hash-table)))
                          (for-each (lambda (n) (hash-put! h (epistemic-org-node-id n) n)) nodes)
                          h))
             (edges     (list (make-epistemic-lateral-edge
                                "sec-injector-parent" "sec-delta-injector" 'supports
                                +EPISTEMIC-MODE-COMMITTED+ 0 0 999999999999 100)))
             (idx       (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
             (ctx       (make-epistemic-mvcc-query-ctx 200 200 0 "dom-law19" 4))
             ;; Query `sec-delta-injector` on a 5-Global MoE model (`num-global-layers = 5`)
             (plan-inj  (causal-focal-compute-isolation-plan
                          CausalFocalIsolationPolicy. idx ctx '(id "sec-delta-injector") '() 4 5 0)))
        (check (causal-focal-isolation-plan-admitted? plan-inj) => #t)
        (check (causal-focal-isolation-plan-focal-causal-spine-ids plan-inj)
               => '("sec-injector-parent" "sec-delta-injector"))
        ;; Both unrelated Stratum-0 anchors MUST be isolated (`0` cross-entity bleed!)
        (check (and (member "sec-reactor-spec" (causal-focal-isolation-plan-isolated-non-causal-ids plan-inj)) #t) => #t)
        (check (and (member "sec-delta-optical" (causal-focal-isolation-plan-isolated-non-causal-ids plan-inj)) #t) => #t)
        ;; Defeated node MUST NOT appear in focal spine!
        (check (causal-focal-isolation-plan-defeated-in-focal plan-inj) => 0)
        (check (causal-focal-isolation-plan-focal-sibling-overlap plan-inj) => 0)
        (check (causal-focal-isolation-plan-sibling-bleed-tokens plan-inj) => 0)
        (check (causal-focal-isolation-plan-sibling-persistent-destruction plan-inj) => 0)
        (check (causal-focal-isolation-plan-prompt-injected? plan-inj) => #f)
        ;; 5-Global MoE union-bound floor locked to >= 1 (`ArgmaxInvariantCert.`)
        (check (fx>= (causal-focal-isolation-plan-effective-cert-floor-rank plan-inj) 1) => #t)
        (check (pair? (causal-focal-isolation-plan-observed-slots plan-inj)) => #t)
        ;; Theorem FI-2b: Ephemeral isolation NEVER destroys `sec-reactor-spec`; next query recalls it cleanly!
        (let ((plan-rx (causal-focal-compute-isolation-plan
                         CausalFocalIsolationPolicy. idx ctx '(id "sec-reactor-spec") '() 4 5 0)))
          (check (causal-focal-isolation-plan-admitted? plan-rx) => #t)
          (check (causal-focal-isolation-plan-focal-causal-spine-ids plan-rx) => '("sec-reactor-spec"))
          (check (and (member "sec-delta-injector" (causal-focal-isolation-plan-isolated-non-causal-ids plan-rx)) #t) => #t))
        ;; Theorem FI-2c: Zero-reprefill `Super32` disjoint block mask (spine b=0 protected + shared block boundary safe!)
        (let* ((spans '(("sec-reactor-spec"   0  70)   ;; blocks 0, 1, 2 (shares block 2 with focal!)
                        ("sec-delta-injector" 64 128)  ;; blocks 2, 3 (focal!)
                        ("sec-delta-optical"  128 192)));; blocks 4, 5 (pure sibling!)
               (mplan (super32-focal-compute-mask-plan
                        CausalFocalIsolationPolicy. spans
                        '("sec-delta-injector")
                        '("sec-reactor-spec" "sec-delta-optical")
                        5 0)))
          (check (super32-focal-mask-plan-admitted? mplan) => #t)
          (check (super32-focal-mask-plan-spine-block0-excluded? mplan) => #f)
          (check (super32-focal-mask-plan-focal-exclude-overlap mplan) => 0)
          (check (super32-focal-mask-plan-reprefill-tokens mplan) => 0)
          (check (super32-focal-mask-plan-cpu-tape-recompiles mplan) => 0)
          ;; Spine 0 + focal 2,3 protected; sibling-only blocks 1,4,5 excluded!
          (check (super32-focal-mask-plan-focal-anchor-blocks mplan) => '(0 2 3))
          (check (super32-focal-mask-plan-exclude-sibling-blocks mplan) => '(1 4 5)))))

    (test-case "3. Real On-Disk 12-Delta Chain -> Crash-Atomic O(K)->O(1) Compaction & Cold Hydration"
      (let* ((root (string-append "/tmp/kontinuum-law19-pbt-" (number->string (host-process-current-pid))))
             (dom  "dom-law19")
             (f-base-rx  (%mk-fact "sec-reactor-spec" "bf-rx" "340 Volts and 14.5 mg/s." 3 100))
             (f-base-par (%mk-fact "sec-base-parent"  "bf-pr" "Base causal ancestor specification." 2 100))
             (f-base-obs (%mk-fact "sec-base-obsolete" "bf-ob" "Legacy 120 Volts relay." 2 100))
             (base-facts (list f-base-rx f-base-par f-base-obs))
             (vidx       (micro-graphar-build-vertex-index
                           '("sec-base-obsolete" "sec-base-parent" "sec-reactor-spec")))
             (vc         3)
             (rk-col     (make-u32vector vc 0))
             (st-col     (u8vector 1 1 0))
             (au-col     (u8vector 2 2 3))
             (vs-col     (s64vector 0 0 0))
             (ve-col     (s64vector 999999999999 999999999999 999999999999))
             (kt-col     (s64vector 100 100 100))
             (fl-col     (u32vector +GRAPHAR-FLAG-COMMITTED+
                                    +GRAPHAR-FLAG-COMMITTED+
                                    (bitwise-ior +GRAPHAR-FLAG-COMMITTED+ +GRAPHAR-FLAG-PINNED+)))
             (pb-col     (u32vector (string-length "Legacy 120 Volts relay.")
                                    (string-length "Base causal ancestor specification.")
                                    (string-length "340 Volts and 14.5 mg/s.")))
             (cvec       (vector
                           (make-micro-graphar-cold-cell "sec-base-obsolete" "bf-ob" dom "d1" "Legacy 120 Volts relay.")
                           (make-micro-graphar-cold-cell "sec-base-parent"   "bf-pr" dom "d2" "Base causal ancestor specification.")
                           (make-micro-graphar-cold-cell "sec-reactor-spec"  "bf-rx" dom "d3" "340 Volts and 14.5 mg/s.")))
             (bproj      (micro-graphar-build-from-records
                           vidx
                           (make-micro-graphar-hot-columns rk-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
                           (make-micro-graphar-cold-column-group cvec (make-atomic-fxbox 0) (make-atomic-fxbox 0))
                           '() generation-id: 1))
             (port       (make-persistent-mrr-graphar-sediment-port root))
             (man        (sediment-build-snapshot-manifest
                           bproj ics-sediment-sha256-hex
                           root-path: "sediment/law19-pbt"
                           domain-id: dom
                           created-kt: 100
                           rules: '()))
             (pub        ((.@ port publish-snapshot!) man)))
        (check (sediment-publish-receipt-published? pub) => #t)
        (let* ((base-cid  (sediment-publish-receipt-root-cid pub))
               (base-cold (string-append root "/datasets/" base-cid "/vertex/entity/verbatim_cold/chunk0.kgar"))
               (base-man  (string-append root "/datasets/" base-cid "/snapshot.manifest.v1.sexp"))
               (base-sha0 (%sha256-hex-u8 (host-storage-read-file-u8vector base-cold)))
               (rule-ok   (make-sediment-rule-record
                            "rule-law19-pbt" "llm/proposer" "verifier/endorser" 3 3 dom
                            'active-persistent
                            "(proto-rule (id \"rule-law19-pbt\") (author \"llm/proposer\") (authority 3) (tenant \"dom-law19\") (when (match-proto memory-node (($id ?t) (tag \"tenant_dom-law19\")) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"superseded\")) (witness stratified-defeater-derivation))"))
               (rule-bad  (make-sediment-rule-record
                            "forged-self-endorse" "llm/proposer" "llm/proposer" 3 3 dom
                            'active-persistent
                            "(proto-rule (id \"forged-self-endorse\") (author \"llm/proposer\") (authority 3) (tenant \"dom-law19\") (when (match-proto memory-node (($id ?t)) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"hack\")) (witness stratified-defeater-derivation))")))
          ;; PHYSICALLY DELETE full manifest (`0` full-manifest reads!)
          (host-storage-delete-file base-man)
          ;; Append 12 incremental delta chunks (`K = 12`):
          ;; - Deltas 1, 4, 10 overwrite `sec-delta-injector` (`v1 -> v2 -> v3` latest!)
          ;; - Delta 3 creates `sec-ephemeral-bug`, Delta 7 defeats it (`0` zombies!)
          ;; - Delta 5 defeats base `sec-base-obsolete` (`base-defeated-by-delta = 1`!)
          ;; - Delta 10 attaches cross-chunk edge `sec-base-parent -> sec-delta-injector` + verified Law 12 rule!
          (do ((i 1 (fx+ i 1))) ((fx> i 12))
            (let* ((facts
                     (cond
                       ((fx= i 1)  (list (%mk-fact "sec-delta-injector" "df-inj-1" "400 Volts draft v1." 2 201)))
                       ((fx= i 3)  (list (%mk-fact "sec-ephemeral-bug"  "df-bug-3" "Stale workaround 99 Volts." 2 203)))
                       ((fx= i 4)  (list (%mk-fact "sec-delta-injector" "df-inj-2" "480 Volts draft v2." 2 204)))
                       ((fx= i 10) (list (%mk-fact "sec-delta-injector" "df-inj-3" "515 Volts, 31.2 mg/s, 42000 RPM." 2 210)))
                       ((fx= i 12) (list (%mk-fact "sec-delta-optical"  "df-opt-12" "880 nm and 12.4 GHz." 2 212)))
                       (else       (list (%mk-fact (string-append "sec-delta-turn-" (number->string i))
                                                   (string-append "df-t-" (number->string i))
                                                   (string-append "Verified turn " (number->string i) " telemetry.")
                                                   2 (fx+ 200 i))))))
                   (edges
                     (if (fx= i 10)
                       (list (make-micro-graphar-edge-record
                               "sec-base-parent" "sec-delta-injector" "de-cross-10"
                               "rel/delta" 11 2 "pbt/delta" 'complete 'valid 'supports
                               dom 0 999999999999 210))
                       '()))
                   (defs
                     (cond
                       ((fx= i 5) '("sec-base-obsolete"))
                       ((fx= i 7) '("sec-ephemeral-bug"))
                       (else      '())))
                   (rls (cond
                          ((fx= i 10) (list rule-ok))
                          ((fx= i 11) (list rule-bad))
                          (else       '())))
                   (ar  (persistent-sediment-append-delta-chunk!
                          root dom facts delta-edges: edges newly-defeated-ids: defs
                          delta-rules: rls kt: (fx+ 200 i))))
              (check (delta-chunk-append-receipt-admitted? ar) => #t)
              (check (delta-chunk-append-receipt-chain-depth-after ar) => i)
              (check (delta-chunk-append-receipt-historical-bytes-rewritten ar) => 0)))
          (check (persistent-sediment-delta-chain-depth root dom) => 12)

          ;; Crash-Atomicity Test (`Theorem CC-1c`): crash BEFORE atomic ref swap leaves depth 12 intact!
          (let ((c-sim (persistent-sediment-compact-delta-chain!
                         root dom crash-before-ref-box: (make-atomic-fxbox 1))))
            (check (delta-chain-compaction-receipt-admitted? c-sim) => #f)
            (check (delta-chain-compaction-receipt-reason c-sim) => 'simulated-crash-before-compact-ref)
            (check (persistent-sediment-delta-chain-depth root dom) => 12))

          ;; Cross-Tenant Compaction Attempt -> REJECTED fail-closed!
          (let ((c-xten (persistent-sediment-compact-delta-chain! root "foreign-tenant")))
            (check (delta-chain-compaction-receipt-admitted? c-xten) => #f))

          ;; Real Crash-Atomic `K = 12 -> 1` Compaction (`Theorems CC-1a/1b`)!
          (let ((crec (persistent-sediment-compact-delta-chain! root dom kt: 250)))
            (check (delta-chain-compaction-receipt-admitted? crec) => #t)
            (check (delta-chain-compaction-receipt-compacted? crec) => #t)
            (check (delta-chain-compaction-receipt-chain-depth-before crec) => 12)
            (check (delta-chain-compaction-receipt-chain-depth-after crec) => 1)
            (check (delta-chain-compaction-receipt-historical-base-rewritten crec) => 0)
            (check (delta-chain-compaction-receipt-defeated-vertices-pruned crec) => 1)
            (check (delta-chain-compaction-receipt-superseded-versions-pruned crec) => 2)
            (check (delta-chain-compaction-receipt-zombies-in-compacted crec) => 0)
            (check (delta-chain-compaction-receipt-summary-loss-bytes crec) => 0)
            (check (delta-chain-compaction-receipt-verified-rules-preserved crec) => 1)
            ;; Historical immutable base cold file SHA-256 MUST be 100% bit-identical!
            (check (%sha256-hex-u8 (host-storage-read-file-u8vector base-cold)) => base-sha0)
            ;; Chain depth probe is now strictly `1` (`O(1)`)!
            (check (persistent-sediment-delta-chain-depth root dom) => 1))

          ;; Post-Compaction Multi-Chunk Selective Cold Hydration (`0` manifest reads, `depth = 1`, `0` zombies!)
          (let ((hrcpt (persistent-sediment-selective-cold-hydrate-chain
                         root dom 300 300
                         '("sec-delta-injector" "sec-delta-optical"
                           "sec-ephemeral-bug" "sec-base-obsolete"))))
            (check (multi-chunk-cold-hydration-receipt-admitted? hrcpt) => #t)
            (check (multi-chunk-cold-hydration-receipt-chain-depth hrcpt) => 1)
            (check (multi-chunk-cold-hydration-receipt-full-manifest-reads hrcpt) => 0)
            (check (multi-chunk-cold-hydration-receipt-base-defeated-by-delta hrcpt) => 1)
            (check (length (multi-chunk-cold-hydration-receipt-manifest-rules hrcpt)) => 1)
            (let* ((cells (multi-chunk-cold-hydration-receipt-decoded-cold-cells hrcpt))
                   (find-pay (lambda (eid)
                               (let ((kv (assoc eid cells)))
                                 (and kv (micro-graphar-cold-cell-verbatim-payload (cdr kv)))))))
              ;; Latest v3 verbatim payload preserved losslessly!
              (check (find-pay "sec-delta-injector") => "515 Volts, 31.2 mg/s, 42000 RPM.")
              (check (find-pay "sec-delta-optical")  => "880 nm and 12.4 GHz.")
              ;; Cross-chunk CSC ancestor in Base woken automatically with verbatim payload!
              (check (find-pay "sec-base-parent")    => "Base causal ancestor specification.")
              ;; Defeated delta entity AND delta-defeated base entity 100% absent (`0` zombies!)
              (check (find-pay "sec-ephemeral-bug")  => #f)
              (check (find-pay "sec-base-obsolete")  => #f)))

          ;; Post-Compaction Append continues cleanly (`depth = 1 -> 2`) + 1-byte tamper rejected!
          (let ((ar13 (persistent-sediment-append-delta-chunk!
                        root dom
                        (list (%mk-fact "sec-post-compact" "df-pc-13" "Post-compaction live delta." 2 260))
                        kt: 260)))
            (check (delta-chunk-append-receipt-admitted? ar13) => #t)
            (check (delta-chunk-append-receipt-chain-depth-before ar13) => 1)
            (check (delta-chunk-append-receipt-chain-depth-after ar13) => 2)
            ;; Flip 1 byte in Delta 13 hot chunk -> compaction MUST FAIL CLOSED!
            (let* ((hot-p (string-append root "/delta_chunks/"
                                         (delta-chunk-append-receipt-delta-cid ar13)
                                         "/vertex/entity/structural_hot/chunk0.kgar"))
                   (u8    (host-storage-read-file-u8vector hot-p))
                   (bad   (u8vector-copy u8)))
              (u8vector-set! bad 0 (fxxor (u8vector-ref bad 0) 255))
              (host-storage-write-file-u8vector hot-p bad)
              (let ((ctamp (persistent-sediment-compact-delta-chain! root dom)))
                (check (delta-chain-compaction-receipt-admitted? ctamp) => #f)
                (check (delta-chain-compaction-receipt-reason ctamp) => 'child-chunk-sha256-or-lstat-failed)))))))))
