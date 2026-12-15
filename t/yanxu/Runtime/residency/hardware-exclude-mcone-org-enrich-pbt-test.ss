;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 9C — Property-Based & Red-Team Test Suite:
;;;   1. Packed GPU `exclude_mask` (`cs32_is_excluded` in `[aw..2*aw)`) across ALL 3
;;;      `CertifiedSuper32` Metal 3 kernel families (`Theorems EX-1a/1b/1c`),
;;;   2. Physical Topology & Block-Boundary Fail-Closed Admission (`Theorems EX-2a..2e`
;;;      & `[RED-NEG-EX-2]`: Pure Global/SWA aligned admission vs Hybrid GDN / SWA-tail /
;;;      unmasked query prefill / partial-block overlap fail-closed `DRed`),
;;;   3. Cross-Session `.org` SSOT Persistence of Calibrated `COMMITTED` LLM Enrichments
;;;      (`Theorems EX-4a/4b` & `[RED-NEG-EX-3..4]`: Cold Session 2 Turn-1 ISO GQL &
;;;      Org-Elements recall of `:SUPPORTS:`, reversed `:AFTER:`, `:ENRICHED_TAGS:`,
;;;      `:PROP:`, `:FACT:`, plus `EPHEMERAL_WHATIF` write-back firewall!).

(import :std/test
        :std/list/list
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/uncompressed-kv-precision-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence)

(export hardware-exclude-mcone-org-enrich-pbt-test)

(def (%count-occurrences (hay : :string) (ndl : :string)) => :fixnum
  (let ((hn (string-length hay))
        (nn (string-length ndl)))
    (if (or (fx<= nn 0) (fx< hn nn))
      0
      (let lp ((i 0) (cnt 0))
        (if (fx> (fx+ i nn) hn)
          cnt
          (let ((match?
                 (let cmp ((j 0))
                   (cond
                     ((fx>= j nn) #t)
                     ((char=? (string-ref hay (fx+ i j)) (string-ref ndl j)) (cmp (fx+ j 1)))
                     (else #f)))))
            (if match? (lp (fx+ i nn) (fx+ cnt 1)) (lp (fx+ i 1) cnt))))))))

(def +law9c-sample-org+
  (string-append
    "* System Policy Root :policy:\n"
    ":PROPERTIES:\n"
    ":ID: sec-root\n"
    ":EMUU_STRATUM: 0\n"
    ":EPISTEMIC_MODE: committed\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 1\n"
    ":END:\n"
    "Baseline telemetry spec: reactor baseline is 340 Volts.\n\n"
    "** Sensor Alpha Telemetry :telemetry:\n"
    ":PROPERTIES:\n"
    ":ID: sec-a1\n"
    ":EMUU_STRATUM: 1\n"
    ":EPISTEMIC_MODE: committed\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 1\n"
    ":END:\n"
    "Reactor sensor alpha reports nominal 340 Volts.\n\n"
    "** Calibration Override Beta :override:\n"
    ":PROPERTIES:\n"
    ":ID: sec-b2\n"
    ":EMUU_STRATUM: 1\n"
    ":EPISTEMIC_MODE: retracted-superseded\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 2\n"
    ":END:\n"
    "Retracted faulty override claiming 385 Volts.\n\n"
    "** Cryo Loop Gamma :thermal:\n"
    ":PROPERTIES:\n"
    ":ID: sec-c2\n"
    ":EMUU_STRATUM: 1\n"
    ":EPISTEMIC_MODE: committed\n"
    ":AUTHORITY: 0\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 1\n"
    ":END:\n"
    "Cryogenic loop gamma operates at 72.4 Kelvin.\n"))

(def hardware-exclude-mcone-org-enrich-pbt-test
  (test-suite "Constitutional Law 9C — Hardware Exclude Mask, M-Cone & Cross-Session .org SSOT Persistence"

    (test-case "Theorem EX-1a/1b: Emitted Metal 3 CertifiedSuper32 MSL packs cs32_is_excluded across all 3 kernel families"
      (let ((msl (emit-gqa-certified-super32-f16-msl)))
        (check (fx> (string-length msl) 100000) => #t)
        ;; Upper half `[nwords + wi]` disjoint from `anchor_mask[0..nwords)` (`Theorem EX-1a`)
        (check (fx>= (%count-occurrences msl "mask[nwords + wi]") 1) => #t)
        ;; Helper + B=1 (d128/256/512/generic) + Batched/M-Cone/ZeroUlp + Split-K Stage A/B (>= 20 sites!)
        (check (fx>= (%count-occurrences msl "cs32_is_excluded") 20) => #t)))

    (test-case "Theorems EX-2a..2e & [RED-NEG-EX-2]: Fail-closed hardware exclude admission vs GDN/SWA/unmasked/overlap"
      (let* ((scn  (org-scan-projection-document +law9c-sample-org+))
             (ext  (ics-extract-org-epistemic-graph-from-scanned scn "test/law9c.org"))
             (g    (ics-org-sexpr-extracted-doc-epistemic-graph ext))
             (idx  (epistemic-build-org-graph-index g))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 #f 4))
             ;; 32-token aligned directory (`base_len = 3392`), `sec-b2` causal-isolated at `[640, 768)` strictly outside SWA=1024!
             (dir-ok
              (ics-build-uncompressed-kv-directory
                '(("sec-root" "sec-root" 0 0    640  512 committed)
                  ("sec-b2"   "sec-root" 1 640  768  512 retracted-superseded)
                  ("sec-a1"   "sec-root" 1 768  1024 512 committed)
                  ("sec-c2"   "sec-root" 1 1024 3392 512 committed))
                causal-isolated-ids: '("sec-b2")))
             ;; Serial non-isolated directory (`causal-isolated-ids = '()`, `[RED-NEG-EX-5]`!)
             (dir-ser
              (ics-build-uncompressed-kv-directory
                '(("sec-root" "sec-root" 0 0    640  512 committed)
                  ("sec-b2"   "sec-root" 1 640  768  512 retracted-superseded)
                  ("sec-a1"   "sec-root" 1 768  1024 512 committed)
                  ("sec-c2"   "sec-root" 1 1024 3392 512 committed))))
             ;; Unaligned directory: `sec-b2` ends at 750, sharing Super32 block 23 with visible `sec-a1`!
             (dir-ovl
              (ics-build-uncompressed-kv-directory
                '(("sec-root" "sec-root" 0 0    640  512 committed)
                  ("sec-b2"   "sec-root" 1 640  750  512 retracted-superseded)
                  ("sec-a1"   "sec-root" 1 750  1024 512 committed)
                  ("sec-c2"   "sec-root" 1 1024 3392 512 committed))
                causal-isolated-ids: '("sec-b2")))
             ;; SWA-tail directory: `sec-b2` ends at 2560 > 3392 - 1024 = 2368!
             (dir-swa
              (ics-build-uncompressed-kv-directory
                '(("sec-root" "sec-root" 0 0    640  512 committed)
                  ("sec-a1"   "sec-root" 1 640  2432 512 committed)
                  ("sec-b2"   "sec-root" 1 2432 2560 512 retracted-superseded)
                  ("sec-c2"   "sec-root" 1 2560 3392 512 committed))
                causal-isolated-ids: '("sec-b2")))
             (q "MATCH (n:OrgHeadline) WHERE n.id = 'sec-a1' RETURN n.id"))
        ;; 1. Admitted on Pure Global + SWA=1024 (`Gemma-4`) when aligned & outside SWA window (`Theorem EX-2b`)
        (let ((p-ok (ics-plan-uncompressed-kv-hardware-exclude-search
                      idx dir-ok ctx q has-gdn-layers?: #f swa-window: 1024 masked-query-prefill?: #t)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-ok) => #t)
          (check (ics-hardware-exclude-retarget-plan-mode p-ok) => 'in-place-hardware-exclude-retarget)
          (check (ics-hardware-exclude-retarget-plan-base-re-prefill-toks p-ok) => 0)
          (check (ics-hardware-exclude-retarget-plan-kv-compression-loss p-ok) => 0)
          (check (ics-hardware-exclude-retarget-plan-exclude-blocks p-ok) => '(20 21 22 23))
          ;; Zero intersection between anchor-blocks and exclude-blocks
          (check (null? (filter (lambda (b) (member b (ics-hardware-exclude-retarget-plan-exclude-blocks p-ok)))
                                (ics-hardware-exclude-retarget-plan-anchor-blocks p-ok))) => #t))
        ;; 2. `[RED-NEG-EX-2a]` Fail-Closed on Hybrid GDN (`OpenJEV-4B`, `Theorem EX-2c`)
        (let ((p-gdn (ics-plan-uncompressed-kv-hardware-exclude-search
                       idx dir-ok ctx q has-gdn-layers?: #t swa-window: 0 masked-query-prefill?: #t)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-gdn) => #f)
          (check (ics-hardware-exclude-retarget-plan-mode p-gdn) => 'dred-slab-reassembly-required)
          (check (ics-hardware-exclude-retarget-plan-reason p-gdn) => 'hybrid-gdn-requires-dred-reassembly))
        ;; 3. `[RED-NEG-EX-2b]` Fail-Closed when query delta-prefill is unmasked (`Theorem EX-2d`)
        (let ((p-unm (ics-plan-uncompressed-kv-hardware-exclude-search
                       idx dir-ok ctx q has-gdn-layers?: #f swa-window: 1024 masked-query-prefill?: #f)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-unm) => #f)
          (check (ics-hardware-exclude-retarget-plan-mode p-unm) => 'dred-slab-reassembly-required)
          (check (ics-hardware-exclude-retarget-plan-reason p-unm) => 'unmasked-query-prefill-requires-dred))
        ;; 4. `[RED-NEG-EX-2c]` Fail-Closed when retracted section lies inside active SWA=1024 window (`Theorem EX-2e`)
        (let ((p-swa (ics-plan-uncompressed-kv-hardware-exclude-search
                       idx dir-swa ctx q has-gdn-layers?: #f swa-window: 1024 masked-query-prefill?: #t)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-swa) => #f)
          (check (ics-hardware-exclude-retarget-plan-mode p-swa) => 'dred-slab-reassembly-required)
          (check (ics-hardware-exclude-retarget-plan-reason p-swa) => 'swa-tail-retraction-requires-dred))
        ;; 5. `[RED-NEG-EX-2d]` Fail-Closed on unaligned partial Super32 block overlap (`Theorem EX-2a`)
        (let ((p-ovl (ics-plan-uncompressed-kv-hardware-exclude-search
                       idx dir-ovl ctx q has-gdn-layers?: #f swa-window: 1024 masked-query-prefill?: #t)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-ovl) => #f)
          (check (ics-hardware-exclude-retarget-plan-mode p-ovl) => 'dred-slab-reassembly-required)
          (check (ics-hardware-exclude-retarget-plan-reason p-ovl) => 'partial-block-overlap-requires-dred))
        ;; 6. `[RED-NEG-EX-5]` Fail-Closed on serial non-isolated mount with downstream visible KV (`Theorem EX-2f`)
        (let ((p-ser (ics-plan-uncompressed-kv-hardware-exclude-search
                       idx dir-ser ctx q has-gdn-layers?: #f swa-window: 1024 masked-query-prefill?: #t)))
          (check (ics-hardware-exclude-retarget-plan-admitted? p-ser) => #f)
          (check (ics-hardware-exclude-retarget-plan-mode p-ser) => 'dred-slab-reassembly-required)
          (check (ics-hardware-exclude-retarget-plan-reason p-ser) => 'causal-echo-in-downstream-kv-requires-dred))))

    (test-case "Theorems EX-4a/4b & [RED-NEG-EX-3..4]: Cross-session .org SSOT enrichment round-trip & what-if firewall"
      (let* ((scn1  (org-scan-projection-document +law9c-sample-org+))
             (ext1  (ics-extract-org-epistemic-graph-from-scanned scn1 "test/session1.org"))
             (idx1  (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext1)))
             (ctx0  (make-epistemic-mvcc-query-ctx 10 10 0 #f 4))
             (ctx2  (make-epistemic-mvcc-query-ctx 10 10 2 #f 4))
             (llm-lines
               (string-append
                 "ENRICH EDGE sec-a1 -> sec-c2 SUPPORTS\n"
                 "ENRICH EDGE sec-a1 -> sec-c2 AFTER\n"
                 "ENRICH EDGE sec-c2 -> sec-a1 CAUSES\n"
                 "ENRICH TAG sec-c2 thermal-verified\n"
                 "ENRICH PROP sec-c2 CALIBRATION_PASS = v9c\n"
                 "ENRICH PROP sec-root FORBIDDEN_OVERRIDE = hacked\n"))
             (props (append (symbiotic-parse-llm-enrichment-lines llm-lines)
                            (list (make-llm-enrichment-proposal
                                    'add-fact "sec-c2" #f 'cooling '(kelvin . 72.4) 0 "llm-enrichment")))))
        ;; 1. `[RED-NEG-EX-3]` EPHEMERAL_WHATIF (`branch=2`) MUST be blocked from `.org` SSOT persistence!
        (let-values (((_g2 _i2 crec-whatif)
                      (symbiotic-machine-calibrate-enrichments props idx1 ctx2)))
          (let ((pr-wf (ics-persist-calibrated-enrichments-to-org +law9c-sample-org+ crec-whatif)))
            (check (ics-org-enrichment-persist-receipt-admitted? pr-wf) => #f)
            (check (ics-org-enrichment-persist-receipt-reason pr-wf) => 'ephemeral-whatif-writeback-blocked)
            (check (ics-org-enrichment-persist-receipt-updated-org-text pr-wf) => +law9c-sample-org+)
            (check (ics-org-enrichment-persist-receipt-sidecar-files-written pr-wf) => 0)))
        ;; 2. `COMMITTED` (`branch=0`) calibrated enrichments persist atomically via Orgize (`0` sidecars!)
        (let-values (((_g1 _i1 crec-com)
                      (symbiotic-machine-calibrate-enrichments props idx1 ctx0)))
          ;; Cyclic `sec-c2 -> sec-a1 CAUSES` & authority-violating `sec-root` prop rejected; other 5 admitted!
          (check (symbiotic-enrichment-calibration-receipt-admitted-count crec-com) => 5)
          (check (symbiotic-enrichment-calibration-receipt-rejected-count crec-com) => 2)
          (let ((pr-ok (ics-persist-calibrated-enrichments-to-org +law9c-sample-org+ crec-com)))
            (check (ics-org-enrichment-persist-receipt-admitted? pr-ok) => #t)
            (check (ics-org-enrichment-persist-receipt-sidecar-files-written pr-ok) => 0)
            (check (fx>= (ics-org-enrichment-persist-receipt-persisted-count pr-ok) 5) => #t)
            ;; 3. Brand-new COLD Session 2 loads ONLY the persisted `.org` text (`0` sidecars!)
            (let* ((persisted-org (ics-org-enrichment-persist-receipt-updated-org-text pr-ok))
                   (scn2 (org-scan-projection-document persisted-org))
                   (ext2 (ics-extract-org-epistemic-graph-from-scanned scn2 "test/session2-cold.org"))
                   (idx2 (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext2)))
                   (r-sup (symbiotic-machine-calibrate-query
                            "MATCH (s:OrgHeadline)-[:SUPPORTS*1..1]->(n:OrgHeadline) WHERE s.id = 'sec-a1' RETURN n.id"
                            idx2 ctx0))
                   ;; `[RED-NEG-EX-4]` Exact reversed `:AFTER:` direction check (`sec-a1 -> sec-c2`, NOT flipped!)
                   (r-aft (symbiotic-machine-calibrate-query
                            "MATCH (s:OrgHeadline)-[:AFTER*1..1]->(n:OrgHeadline) WHERE s.id = 'sec-a1' RETURN n.id"
                            idx2 ctx0))
                   (r-rev (symbiotic-machine-calibrate-query
                            "MATCH (s:OrgHeadline)-[:AFTER*1..1]->(n:OrgHeadline) WHERE s.id = 'sec-c2' RETURN n.id"
                            idx2 ctx0))
                   (r-tag (symbiotic-machine-calibrate-query '(tag "thermal-verified") idx2 ctx0))
                   (r-prp (symbiotic-machine-calibrate-query '(prop "CALIBRATION_PASS" "v9c") idx2 ctx0)))
              (check (and (member "sec-c2" (symbiotic-query-calibration-receipt-matched-ids r-sup)) #t) => #t)
              (check (and (member "sec-c2" (symbiotic-query-calibration-receipt-matched-ids r-aft)) #t) => #t)
              (check (not (member "sec-a1" (symbiotic-query-calibration-receipt-matched-ids r-rev))) => #t)
              (check (symbiotic-query-calibration-receipt-matched-ids r-tag) => '("sec-c2"))
              (check (symbiotic-query-calibration-receipt-matched-ids r-prp) => '("sec-c2")))))))))
