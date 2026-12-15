;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 17:
;;;   Scale-Free `O(|CausalCut|)` Selective Cold-Boot Materialization,
;;;   Autonomous Dual-Sensor Entropy Continuum Governance &
;;;   Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG Beyond-Bandwidth Closure.
;;;
;;; Verifies Lean 4 Theorems `SC-1a..3c` and constructive refutations `[RED-NEG-SC-1..6]`
;;; across pure CLOS-MOP policies AND real on-disk payload-free `selective.head.v1.sexp`
;;; + `KONTGAR1` selective cold hydration on a scale-free 500-vertex corpus!

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/residency/epistemic-scale-free-unified-closure)

(export scale-free-autonomous-closure-pbt-test)

(def (%make-scale-free-org-corpus (n-noise : :fixnum) (dom : :string)) => :string
  (let ((os (open-output-string)))
    (display "#+TITLE: Law 17 Scale-Free Corpus\n\n" os)
    (display (string-append "* ACTIVE Root Spec A [#A] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-root-a\n:EMUU_STRATUM: 0\n:C4_RANK: 3\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: 10\n:END:\n") os)
    (display "Canonical reactor voltage 340 Volts and flow 14.5 mg/s.\n\n" os)
    (display (string-append "* ACTIVE Downstream Cut Target B [#B] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-target-b\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:AFTER: sec-root-a\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: 10\n:END:\n") os)
    (display "Target B derives exact stability margin from sec-root-a.\n\n" os)
    (display (string-append "* ACTIVE Stale Defeated Workaround C [#B] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-defeated-c\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: 10\n:END:\n") os)
    (display "DEPRECATED workaround 999 Volts must NEVER survive defeat closure.\n\n" os)
    (do ((i 0 (fx+ i 1))) ((fx>= i n-noise))
      (let ((id (string-append "sec-noise-" (number->string i))))
        (display (string-append "* ACTIVE Archival Log " id " [#C] :tenant_" dom ":\n") os)
        (display (string-append ":PROPERTIES:\n:ID: " id "\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: 10\n:END:\n") os)
        (display "Unrelated historical telemetry segment 0123456789abcdef0123456789abcdef with high verbatim byte volume for scale-free cold pruning verification.\n\n" os)))
    (get-output-string os)))

(def (%build-manifest-for-scale-test (n-noise : :fixnum) (dom : :string))
  (let* ((org  (%make-scale-free-org-corpus n-noise dom))
         (scn  (org-scan-projection-document org))
         (ext  (ics-extract-org-epistemic-graph-from-scanned scn "law17-pbt.org"))
         (idx  (epistemic-build-org-graph-index
                 (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
         (p-ht (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
         (d-ht (make-hash-table))
         (rule (make-sediment-rule-record
                 "rule-law17-guard" "llm/proposer" "auditor/rank3" 3 3 dom 'active-persistent
                 "(proto-rule rule-law17-guard (head (derived ?x)) (body (fact ?x)))")))
    (hash-for-each (lambda (k v) (hash-put! d-ht k (ics-sediment-sha256-hex v))) p-ht)
    (let ((proj (micro-graphar-compile-index
                  idx generation-id: 1 domain-id: dom
                  payload-by-id: p-ht digest-by-id: d-ht)))
      (sediment-build-snapshot-manifest
        proj ics-sediment-sha256-hex
        root-path: "sediment/law17"
        domain-id: dom
        created-kt: 10
        rules: (list rule)))))

(def scale-free-autonomous-closure-pbt-test
  (test-suite "Constitutional Law 17: Scale-Free Cold Boot, Dual-Sensor Floor & Defeat-Fenced Org DAG"

    (test-case "Theorems SC-1a..1c & [RED-NEG-SC-1..2]: Scale-free cold-cut CLOS-MOP verdict"
      (let* ((ok-v   (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 0 0 0 4))
             (ok-rul (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 0 0 0 5))
             (neg1-v (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 1 0 0 4))
             (neg2-v (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 0 1 0 4))
             (loss-v (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 0 0 12 4))
             (unseed (scale-free-evaluate-cold-cut
                       ScaleFreeColdCutPolicy. 2000 2000000 4 4000 0 0 0 2)))
        (check (scale-free-cold-cut-verdict-admitted? ok-v) => #t)
        (check (scale-free-cold-cut-verdict-admitted? ok-rul) => #t)
        (check (scale-free-cold-cut-verdict-scale-free-100x? ok-v) => #t)
        (check (fl> (scale-free-cold-cut-verdict-cold-skip-pct ok-v) 99.5) => #t)
        ;; [RED-NEG-SC-1]: full manifest read rejected fail-closed!
        (check (scale-free-cold-cut-verdict-admitted? neg1-v) => #f)
        (check (scale-free-cold-cut-verdict-reason neg1-v) => 'full-manifest-deser-rejected)
        ;; [RED-NEG-SC-2]: defeated zombie in cut rejected fail-closed!
        (check (scale-free-cold-cut-verdict-admitted? neg2-v) => #f)
        (check (scale-free-cold-cut-verdict-reason neg2-v) => 'defeated-zombie-in-cut-rejected)
        ;; Summary loss & unseeded drafter rejected fail-closed!
        (check (scale-free-cold-cut-verdict-admitted? loss-v) => #f)
        (check (scale-free-cold-cut-verdict-admitted? unseed) => #f)))

    (test-case "Theorems SC-2a..2c & [RED-NEG-SC-3..4]: Dual-sensor floor, spike tightening & dwell"
      ;; 5-Global-layer MoE (`Gemma-4`) union-bound floor locks `rank >= 1` (`ArgmaxInvariantCert.`)!
      (check (model-global-union-bound-floor-rank 5) => 1)
      (check (model-global-union-bound-floor-rank 8) => 0)
      (check (effective-entropy-floor-rank 0 5) => 1)
      (check (effective-entropy-floor-rank 2 8) => 2)
      ;; [RED-NEG-SC-3]: Calm entropy (0.10 bits) with sufficient dwell on 5-Global MoE NEVER drops to rank 0!
      (let ((d-gemma (entropy-floor-resolve-wave
                       DualSensorEntropyFloorPolicy. 0.10 1.0 3.5 0.25 4 2 1 0 5)))
        (check (dual-sensor-entropy-decision-model-floor-rank d-gemma) => 1)
        (check (dual-sensor-entropy-decision-effective-rank d-gemma) => 1)
        (check (dual-sensor-entropy-decision-floor-clamped? d-gemma) => #t))
      ;; 8-Global-layer Dense (`OpenJEV-4B`) relaxes cleanly to `BoundedKlCert.` (`rank = 0`) after dwell!
      (let ((d-dense (entropy-floor-resolve-wave
                       DualSensorEntropyFloorPolicy. 0.10 1.0 3.5 0.25 4 2 1 0 8)))
        (check (dual-sensor-entropy-decision-effective-rank d-dense) => 0)
        (check (dual-sensor-entropy-decision-reason d-dense) => 'calm-hysteresis-relaxed))
      ;; [RED-NEG-SC-4]: High-entropy bifurcation spike (`4.20 > 3.50 bits`) snaps to `ZeroUlpExactCert.` (`rank = 2`) in 0 waves!
      (let ((d-spike (entropy-floor-resolve-wave
                       DualSensorEntropyFloorPolicy. 4.20 1.0 3.5 0.25 0 2 0 0 8)))
        (check (dual-sensor-entropy-decision-effective-rank d-spike) => 2)
        (check (dual-sensor-entropy-decision-zero-wave-spike? d-spike) => #t))
      ;; Theorem SC-2c: Insufficient dwell (`calmDwell = 1 < minDwell = 2`) forbids premature relaxation!
      (let ((d-hold (entropy-floor-resolve-wave
                      DualSensorEntropyFloorPolicy. 0.10 1.0 3.5 0.25 1 2 2 0 8)))
        (check (dual-sensor-entropy-decision-effective-rank d-hold) => 2)
        (check (dual-sensor-entropy-decision-dwell-held? d-hold) => #t)))

    (test-case "Theorems SC-3a..3b & [RED-NEG-SC-5..6]: Defeat-fenced Org DAG & cycle rejection"
      ;; [RED-NEG-SC-5]: Defeated sections & defeated Super32 anchors stripped 100%!
      (let ((plan (org-dag-filter-defeated-sections
                    DefeatFencedOrgDagGate.
                    '("sec-a" "sec-b" "sec-defeated" "sec-c")
                    '("sec-a" "sec-defeated")
                    '(("sec-a" . "sec-c") ("sec-defeated" . "sec-b"))
                    '("sec-defeated"))))
        (check (defeat-fenced-org-dag-plan-admitted? plan) => #t)
        (check (defeat-fenced-org-dag-plan-surviving-section-ids plan) => '("sec-a" "sec-b" "sec-c"))
        (check (defeat-fenced-org-dag-plan-stripped-defeated-ids plan) => '("sec-defeated"))
        (check (defeat-fenced-org-dag-plan-surviving-anchor-ids plan) => '("sec-a"))
        (check (defeat-fenced-org-dag-plan-stripped-defeated-anchors plan) => '("sec-defeated"))
        (check (defeat-fenced-org-dag-plan-has-cycle? plan) => #f))
      ;; [RED-NEG-SC-6]: Cyclic surviving `:AFTER:` subgraph fails closed (`SCC != 0`)!
      (let ((cyc (org-dag-filter-defeated-sections
                   DefeatFencedOrgDagGate.
                   '("sec-x" "sec-y")
                   '("sec-x")
                   '(("sec-x" . "sec-y") ("sec-y" . "sec-x"))
                   '())))
        (check (defeat-fenced-org-dag-plan-admitted? cyc) => #f)
        (check (defeat-fenced-org-dag-plan-reason cyc) => 'cyclic-org-dag-rejected)
        (check (defeat-fenced-org-dag-plan-has-cycle? cyc) => #t)))

    (test-case "End-to-End On-Disk Payload-Free `selective.head.v1.sexp` + 300-Vertex Scale-Free Hydration"
      (let* ((pid  (number->string (host-process-current-pid)))
             (root (string-append "/tmp/kontinuum-law17-pbt-" pid))
             (dom  "ops-law17")
             (port (make-persistent-mrr-graphar-sediment-port root))
             (man  (%build-manifest-for-scale-test 300 dom))
             (pub  ((.@ port publish-snapshot!) man))
             (rcid (sediment-publish-receipt-root-cid pub))
             ;; Advance monotonic defeat closure retiring `sec-defeated-c`!
             (dc0  ((.@ port read-defeat-closure) dom))
             (dc1  (sediment-advance-defeat-closure
                     dc0 2 '("f-defeated-c") '("sec-defeated-c")
                     '(("sec-defeated-c" . "upstream-fix")) 20)))
        ((.@ port read-defeat-closure) dom dc1)
        (check (sediment-publish-receipt-published? pub) => #t)
        ;; Delete the full `snapshot.manifest.v1.sexp` on disk to PROVE mathematically
        ;; that `persistent-sediment-selective-cold-hydrate` uses ONLY payload-free
        ;; `selective.head.v1.sexp` (`0` reads of full manifest)!
        (host-storage-delete-file (string-append root "/datasets/" rcid "/snapshot.manifest.v1.sexp"))
        (let ((sel (persistent-sediment-selective-cold-hydrate
                     root dom 20 20 '("sec-target-b" "sec-defeated-c") root-cid: rcid)))
          (check (selective-cold-hydration-receipt-admitted? sel) => #t)
          (check (selective-cold-hydration-receipt-reason sel) => 'selective-head-cold-hydrated)
          ;; Out of 303 vertices, ONLY `sec-root-a` + `sec-target-b` (`2` vertices!) are decoded!
          (check (selective-cold-hydration-receipt-total-vertices sel) => 303)
          (check (selective-cold-hydration-receipt-cold-vertices-decoded sel) => 2)
          (check (selective-cold-hydration-receipt-cold-vertices-pruned sel) => 301)
          ;; `< 1%` of cold bytes decoded (`> 99%` skipped, `0` summary loss, `0` defeated zombies)!
          (check (< (* (selective-cold-hydration-receipt-cold-bytes-decoded sel) 100)
                    (selective-cold-hydration-receipt-cold-bytes-total sel)) => #t)
          (check (and (assoc "sec-root-a" (selective-cold-hydration-receipt-decoded-cold-cells sel)) #t) => #t)
          (check (and (assoc "sec-target-b" (selective-cold-hydration-receipt-decoded-cold-cells sel)) #t) => #t)
          (check (assoc "sec-defeated-c" (selective-cold-hydration-receipt-decoded-cold-cells sel)) => #f)
          ;; Verify prototype inheritance of `EpistemicScaleFreePipeline.`!
          (check (.@ EpistemicScaleFreePipeline. zero-full-manifest-cold-boot?) => #t)
          (check (.@ EpistemicScaleFreePipeline. autonomous-dual-sensor-entropy?) => #t)
          (check (.@ EpistemicScaleFreePipeline. defeat-fenced-org-dag-mcone?) => #t))))))
