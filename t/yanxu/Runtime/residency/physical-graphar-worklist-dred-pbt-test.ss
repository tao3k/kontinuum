;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 14 — Physical Crash-Atomic Columnar `Micro-GraphAr`
;;; Sedimentation, Linear-Time Flat `u32vector` CSR/CSC Worklist `DRed` &
;;; Zero-Cold-Read Cross-Process Hydration PBT Suite
;;; (`t/yanxu/Runtime/residency/physical-graphar-worklist-dred-pbt-test.ss`).
;;;
;;; Covers Pure Lean 4 Theorems `WG-1a..1e`, `CP-1a..1d`, `CP-2a..2b`, `CP-3a..3b`
;;; and Red-Team Refutations `[RED-NEG-WG-1..2]`, `[RED-NEG-CP-1..6]`.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-read-file-u8vector
                 host-storage-write-file-u8vector
                 host-storage-create-directory*)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port)

(export physical-graphar-worklist-dred-pbt-test)

(def (%sorted-strs xs)
  (let lp ((r xs) (acc '()))
    (if (null? r) acc
      (lp (cdr r)
          (let ins ((x (car r)) (ys acc))
            (if (or (null? ys) (string<=? x (car ys)))
              (cons x ys)
              (cons (car ys) (ins x (cdr ys)))))))))

(def (%make-test-org-text)
  (string-append
    "#+TITLE: Law 14 Multi-Edge Cycle and Crash-Atomic Sediment Test Corpus\n\n"
    "* [#A] Invariant Pump Limit :invariant:\n"
    ":PROPERTIES:\n"
    ":ID: inv-pump-limit\n"
    ":EMUU_STRATUM: 0\n"
    ":C4_RANK: 3\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Strict ceiling 420 kPa verified on hardware.\n\n"
    "* [#B] Valve Drift Bug 1 :bug:\n"
    ":PROPERTIES:\n"
    ":ID: bug-valve-1\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 2\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Legacy valve offset bug 1.\n\n"
    "* [#B] Valve Drift Bug 2 :bug:\n"
    ":PROPERTIES:\n"
    ":ID: bug-valve-2\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 2\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Active secondary seal leak bug 2.\n\n"
    "* [#A] Verified Fix For Valve Bug 1 :fix:\n"
    ":PROPERTIES:\n"
    ":ID: fix-valve-1\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 3\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":WITNESS_DIGEST: sha256:fix1-verified\n"
    ":RESOLVES: bug-valve-1\n"
    ":VALID_FROM: 202601050000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601050000\n"
    ":END:\n"
    "Upstream firmware fix resolves bug-valve-1.\n\n"
    "* [#C] Single-Bug Workaround :workaround:\n"
    ":PROPERTIES:\n"
    ":ID: work-single\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":MITIGATES: bug-valve-1\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Compensate ONLY bug-valve-1.\n\n"
    "* [#C] Dual-Bug Workaround :workaround:\n"
    ":PROPERTIES:\n"
    ":ID: work-dual\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":MITIGATES: bug-valve-1 bug-valve-2\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Compensate bug-valve-1 OR bug-valve-2.\n\n"
    "* [#C] Multi-Edge Dependent Blocked :tactic:\n"
    ":PROPERTIES:\n"
    ":ID: dep-multi-blocked\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":DEPENDS_ON: inv-pump-limit bug-valve-1\n"
    ":AFTER: inv-pump-limit\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Depends on inv-pump-limit via both depends-on and after, AND on bug-valve-1.\n\n"
    "* [#C] Multi-Edge Dependent Grounded :tactic:\n"
    ":PROPERTIES:\n"
    ":ID: dep-multi-ok\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":DEPENDS_ON: inv-pump-limit\n"
    ":AFTER: inv-pump-limit\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Depends on inv-pump-limit via both depends-on and after.\n\n"
    "* [#C] Cyclic Zombie A :zombie:\n"
    ":PROPERTIES:\n"
    ":ID: zombie-a\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":DEPENDS_ON: zombie-b\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Mutually depends on zombie-b.\n\n"
    "* [#C] Cyclic Zombie B :zombie:\n"
    ":PROPERTIES:\n"
    ":ID: zombie-b\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":DEPENDS_ON: zombie-a\n"
    ":VALID_FROM: 202601010000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601010000\n"
    ":END:\n"
    "Mutually depends on zombie-a.\n\n"
    "* [#D] Low Authority Challenger :rogue:\n"
    ":PROPERTIES:\n"
    ":ID: rogue-low-auth\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 0\n"
    ":TENANT_DOMAIN: plant-alpha\n"
    ":INVALIDATES: inv-pump-limit\n"
    ":VALID_FROM: 202601050000\n"
    ":VALID_TO: 209912312359\n"
    ":TX_TIME: 202601050000\n"
    ":END:\n"
    "Unprivileged attempt to invalidate inv-pump-limit.\n"))

(def physical-graphar-worklist-dred-pbt-test
  (test-suite "Constitutional Law 14 — Physical Crash-Atomic GraphAr & Linear Worklist DRed PBTs"

    (test-case "WG-1a..1e & [RED-NEG-WG-1..2]: Flat u32vector CSR/CSC Worklist DRed Exact Kleene LFP Equivalence"
      (let* ((ext   (ics-extract-org-epistemic-graph (%make-test-org-text)))
             (graph (ics-org-sexpr-extracted-doc-epistemic-graph ext))
             (idx   (epistemic-build-org-graph-index graph))
             (proj  (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"))
             (ctx   (make-epistemic-mvcc-query-ctx 202601100000 202601100000 0 "plant-alpha" 0))
             (ext-d '(("rogue-low-auth" 2 rule-retired "rule-1")))
             (ref-r (epistemic-memory-compute-dred-revision idx ctx external-defeats: ext-d)))
        (micro-graphar-reset-cold-telemetry! proj)
        (let-values (((wl-r tel)
                      (epistemic-worklist-dred-compute proj idx ctx external-defeats: ext-d)))
          ;; WG-1a: Exact bit-for-bit set equivalence to Kleene LFP!
          (check (%sorted-strs (memory-revision-receipt-grounded-visible-ids wl-r))
                 => (%sorted-strs (memory-revision-receipt-grounded-visible-ids ref-r)))
          (check (%sorted-strs (memory-revision-receipt-direct-defeated-ids wl-r))
                 => (%sorted-strs (memory-revision-receipt-direct-defeated-ids ref-r)))
          (check (%sorted-strs (memory-revision-receipt-transitive-stale-ids wl-r))
                 => (%sorted-strs (memory-revision-receipt-transitive-stale-ids ref-r)))
          (check (%sorted-strs (memory-revision-receipt-rederived-preserved-ids wl-r))
                 => (%sorted-strs (memory-revision-receipt-rederived-preserved-ids ref-r)))
          ;; WG-1b & [RED-NEG-WG-1]: Cyclic zombies 100% eliminated
          (check (member "zombie-a" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
          (check (member "zombie-b" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
          ;; WG-1c: Dual-bug workaround preserved via alt mitigation; single-bug collapsed
          (check (and (member "work-dual" (memory-revision-receipt-grounded-visible-ids wl-r)) #t) => #t)
          (check (member "work-single" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
          ;; WG-1e & [RED-NEG-WG-2]: Parallel multi-edge exact multiplicity
          (check (member "dep-multi-blocked" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
          (check (and (member "dep-multi-ok" (memory-revision-receipt-grounded-visible-ids wl-r)) #t) => #t)
          ;; WG-1d: Linear CSR relaxation bound `<= |E|` AND `0` cold verbatim touches!
          (check (<= (worklist-dred-telemetry-csr-edges-relaxed tel)
                     (worklist-dred-telemetry-edge-count tel)) => #t)
          (check (worklist-dred-telemetry-cold-reads-touched tel) => 0)
          (check (worklist-dred-telemetry-cold-bytes-touched tel) => 0)
          ;; CausalCut wired directly to `graphar-proj:` matches classic path identically!
          (let ((plan-ref (epistemic-resolve-causal-cut idx ctx "MATCH (n:Section {tag: 'tactic'}) RETURN n"
                                                        external-defeats: ext-d))
                (plan-wl  (epistemic-resolve-causal-cut idx ctx "MATCH (n:Section {tag: 'tactic'}) RETURN n"
                                                        external-defeats: ext-d
                                                        graphar-proj: proj)))
            (check (epistemic-causal-cut-plan-admitted? plan-wl) => #t)
            (check (epistemic-causal-cut-plan-mount-order-ids plan-wl)
                   => (epistemic-causal-cut-plan-mount-order-ids plan-ref))))))

    (test-case "CP-2a & [RED-NEG-CP-5]: KONTGAR1 Binary Columnar Codec & Zero-Cold Selective Decode"
      (let* ((ext    (ics-extract-org-epistemic-graph (%make-test-org-text)))
             (idx    (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
             (proj   (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"))
             (hot-b  (micro-graphar-encode-hot-chunk proj))
             (csr-b  (micro-graphar-encode-csr-chunk proj))
             (csc-b  (micro-graphar-encode-csc-chunk proj))
             (cold-b (micro-graphar-encode-cold-chunk proj))
             (dec    (micro-graphar-decode-hot-csr-csc hot-b csr-b csc-b domain-id: "plant-alpha")))
        (check (micro-graphar-projection? dec) => #t)
        (let-values (((dred-r tel)
                      (epistemic-worklist-dred-compute-standalone dec 202601100000 202601100000)))
          (check (worklist-dred-telemetry-cold-reads-touched tel) => 0)
          (check (and (member "inv-pump-limit" (memory-revision-receipt-grounded-visible-ids dred-r)) #t) => #t)
          (check (member "work-single" (memory-revision-receipt-grounded-visible-ids dred-r)) => #f)
          (let* ((vidx (micro-graphar-projection-vertex-index dec))
                 (v0   (micro-graphar-entity->vid vidx "inv-pump-limit")))
            (let-values (((sel cnt dbytes) (micro-graphar-decode-cold-selective cold-b vidx (list v0)))
                         ((all acnt abytes) (micro-graphar-decode-cold-all cold-b vidx)))
              (check cnt => 1)
              (check (> acnt 5) => #t)
              (check (< dbytes abytes) => #t)
              (check (string=? (caar sel) "inv-pump-limit") => #t))))
        ;; Truncated / tampered KONTGAR1 header rejected fail-closed!
        (let ((bad (u8vector-copy hot-b)))
          (u8vector-set! bad 0 0)
          (check (micro-graphar-decode-hot-csr-csc bad csr-b csc-b) => #f))))

    (test-case "CP-1a..3b & [RED-NEG-CP-1..6]: Crash-Atomic On-Disk GraphAr Store, Reboot Recovery & Disposable KONTSLB1 KV Port"
      (let* ((base-dir (string-append "/tmp/kontinuum-law14-pbt-"
                                      (number->string (host-process-current-pid))))
             (sed-dir  (string-append base-dir "/sediment"))
             (kv-dir   (string-append base-dir "/emmu-kv-slabs"))
             (crash-b  (make-atomic-fxbox 0))
             (port1    (make-persistent-mrr-graphar-sediment-port sed-dir crash-before-ref-box: crash-b))
             (kv-port1 (make-persistent-emmu-kv-slab-port kv-dir max-entries: 4))
             (ext      (ics-extract-org-epistemic-graph (%make-test-org-text)))
             (idx      (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
             (proj1    (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"))
             (proj2    (micro-graphar-compile-index idx generation-id: 2 domain-id: "plant-alpha"))
             (man1     (sediment-build-snapshot-manifest
                         proj1 ics-sediment-sha256-hex
                         root-path: sed-dir domain-id: "plant-alpha" created-kt: 202601010000))
             (pub1     ((.@ port1 publish-snapshot!) man1)))
        (host-storage-create-directory* base-dir)
        ;; CP-1b: Gen 1 published cleanly with all 7 children-before-root!
        (check (sediment-publish-receipt-published? pub1) => #t)
        (check (sediment-publish-receipt-children-published pub1) => 7)
        (check (persistent-sediment-latest-root-cid sed-dir "plant-alpha")
               => (sediment-snapshot-manifest-manifest-digest man1))
        ;; CP-1a & [RED-NEG-CP-1]: Simulated crash BEFORE root-ref rename preserves Gen 1!
        (atomic-fxbox-set! crash-b 1 (memory-order release))
        (let* ((man2 (sediment-build-snapshot-manifest
                       proj2 ics-sediment-sha256-hex
                       root-path: sed-dir domain-id: "plant-alpha" created-kt: 202601150000))
               (pub2 ((.@ port1 publish-snapshot!) man2)))
          (check (sediment-publish-receipt-published? pub2) => #f)
          (check (sediment-publish-receipt-reason pub2) => 'simulated-crash-before-root-ref)
          (check (persistent-sediment-latest-root-cid sed-dir "plant-alpha")
                 => (sediment-snapshot-manifest-manifest-digest man1)))
        (atomic-fxbox-set! crash-b 0 (memory-order release))
        ;; CP-2b & [RED-NEG-CP-4]: Monotonic DefeatClosure across fresh rebooted port handle!
        (let ((dc2 (make-sediment-defeat-closure
                     2 '("f2") '("work-single") '(("work-single" . upstream-fix-resolved)) 202601150000)))
          ((.@ port1 read-defeat-closure) "plant-alpha" dc2)
          (let* ((port2 (make-persistent-mrr-graphar-sediment-port sed-dir))
                 (restored ((.@ port2 restore-snapshot) (cons 'latest "plant-alpha")))
                 (after-reg ((.@ port2 read-defeat-closure)
                              "plant-alpha"
                              (make-sediment-defeat-closure 1 '() '() '() 202601010000))))
            (check (sediment-snapshot-manifest? restored) => #t)
            (check (sediment-defeat-closure-latest-generation-id after-reg) => 2)
            (check (and (member "work-single" (sediment-defeat-closure-defeated-entity-ids after-reg)) #t) => #t)
            ;; CP-2a: Selective zero-cold-read hydration on disk prunes defeated/irrelevant vertices!
            (let ((sel-rec (persistent-sediment-selective-cold-hydrate
                             sed-dir "plant-alpha" 202601200000 202601200000 '("inv-pump-limit"))))
              (check (selective-cold-hydration-receipt-admitted? sel-rec) => #t)
              (check (> (selective-cold-hydration-receipt-cold-vertices-pruned sel-rec) 0) => #t)
              (check (< (selective-cold-hydration-receipt-cold-bytes-decoded sel-rec)
                        (selective-cold-hydration-receipt-cold-bytes-total sel-rec)) => #t)
              (check (assoc "work-single" (selective-cold-hydration-receipt-decoded-cold-cells sel-rec)) => #f)
              (check (pair? (assoc "inv-pump-limit"
                                   (selective-cold-hydration-receipt-decoded-cold-cells sel-rec))) => #t))
            ;; Cross-tenant domain mismatch blocked fail-closed!
            (let ((evil-rec (persistent-sediment-selective-cold-hydrate
                              sed-dir "tenant-evil" 202601200000 202601200000 '("inv-pump-limit")
                              root-cid: (sediment-snapshot-manifest-manifest-digest man1))))
              (check (selective-cold-hydration-receipt-admitted? evil-rec) => #f)
              (check (selective-cold-hydration-receipt-reason evil-rec) => 'cross-tenant-domain-mismatch))
            ;; CP-3a & CP-3b & [RED-NEG-CP-6]: Physical KONTSLB1 KV slab store isolation & cross-model fence!
            (let* ((k-m1 (make-physical-emmu-kv-slab-key "openjev-4b-sha" "q4_0" "h-spine-1" "plant-alpha"))
                   (k-m2 (make-physical-emmu-kv-slab-key "gemma-4-26b-sha" "q4_0" "h-spine-1" "plant-alpha"))
                   (pay  (string->bytes "EMMU-KV-TENSOR-SLAB-PAYLOAD-420KPA")))
              (check (string? ((.@ kv-port1 put-slab!) k-m1 pay)) => #t)
              (let ((kv-port2 (make-persistent-emmu-kv-slab-port kv-dir max-entries: 4)))
                (check (equal? ((.@ kv-port2 get-slab) k-m1) pay) => #t)
                (check ((.@ kv-port2 get-slab) k-m2) => #f)
                ((.@ kv-port2 evict-slab!) 'all)
                (check ((.@ kv-port2 get-slab) k-m1) => #f)
                (check (sediment-snapshot-manifest?
                         ((.@ port2 restore-snapshot) (cons 'latest "plant-alpha"))) => #t)))
            ;; CP-1c & [RED-NEG-CP-2]: 1-bit tamper in on-disk `.kgar` chunk fails closed!
            (let* ((hot-p (string-append sed-dir "/datasets/"
                                         (sediment-snapshot-manifest-manifest-digest man1)
                                         "/vertex/entity/structural_hot/chunk0.kgar"))
                   (orig  (host-storage-read-file-u8vector hot-p))
                   (bad   (u8vector-copy orig)))
              (u8vector-set! bad 24 (bitwise-xor (u8vector-ref bad 24) 1))
              (host-storage-write-file-u8vector hot-p bad)
              (check ((.@ port2 restore-snapshot) (cons 'latest "plant-alpha")) => #f)
              (let ((tamper-rec (persistent-sediment-selective-cold-hydrate
                                  sed-dir "plant-alpha" 202601200000 202601200000 '("inv-pump-limit"))))
                (check (selective-cold-hydration-receipt-admitted? tamper-rec) => #f)
                (check (selective-cold-hydration-receipt-reason tamper-rec)
                       => 'child-chunk-sha256-or-lstat-failed)))))))))
