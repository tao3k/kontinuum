;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 18:
;;;   `O(|Delta|)` Incremental Append-Only `KONTGAR1` Delta-Chunk Sedimentation,
;;;   Inter-Wave GPU Holographic MoE Expert Transfer (`Wave w -> Wave w+1`
;;;   `Plane 0` Migration) & Endogenous Anti-Chatter Cross-Turn Experience
;;;   Auto-Sedimentation.
;;;
;;; Verifies Lean 4 Theorems `DC-1a..1c`, `IW-2a..2c`, `AE-3a..3b` and all six
;;; constructive red-team refutations `[RED-NEG-DC-1..6]` across pure CLOS-MOP
;;; policies AND live on-disk multi-chunk `KONTGAR1` delta chains!

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-store
        :tao3k/kontinuum/runtime/residency/epistemic-scale-free-unified-closure)

(export delta-chunk-interwave-holo-pbt-test)

(def (%mk-fact (eid : :string) (body : :string) (dom : :string) (auth : :fixnum) (kt : :fixnum))
  (let ((dig (ics-sediment-sha256-hex body)))
    (make-sediment-fact-record
      (string-append "fact:" eid) eid "rel/pbt" 1 auth "pbt/source"
      'complete 'valid dom 0 999999999999 kt #f #f dig body)))

(def (%mk-valid-law12-rule (dom : :string))
  (make-sediment-rule-record
    "rule-law18-pbt-01"
    "model/proposer-alpha"
    "verifier/endorser-beta"
    3 3 dom 'active-persistent
    "(proto-rule rule-law18-pbt-01 (head (derived ?x)) (body (fact ?x)))"))

(def (%build-law18-base-manifest (n-bg : :fixnum) (dom : :string) (kt : :fixnum))
  (let* ((os (open-output-string)))
    (display "#+TITLE: Law 18 Base Sediment\n\n" os)
    (display (string-append "* ACTIVE Pinned Anchor [#A] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-pin-0\n:EMUU_STRATUM: 0\n:C4_RANK: 3\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
    (display "Pinned anchor: 340 Volts and 14.5 mg/s.\n\n" os)
    (display (string-append "* ACTIVE Obsolete Base Node [#B] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-base-old\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
    (display "Obsolete rating: 110 Volts legacy.\n\n" os)
    (do ((i 0 (fx+ i 1))) ((fx>= i n-bg))
      (let ((id (string-append "sec-bg-" (number->string i))))
        (display (string-append "* ACTIVE Background " id " [#C] :tenant_" dom ":\n") os)
        (display (string-append ":PROPERTIES:\n:ID: " id "\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
        (display "Background archival telemetry record 0123456789abcdef0123456789abcdef for scale-free delta verification.\n\n" os)))
    (let* ((org  (get-output-string os))
           (scn  (org-scan-projection-document org))
           (ext  (ics-extract-org-epistemic-graph-from-scanned scn "law18-pbt.org"))
           (idx  (epistemic-build-org-graph-index
                   (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
           (p-ht (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
           (d-ht (make-hash-table)))
      (hash-for-each (lambda (k v) (hash-put! d-ht k (ics-sediment-sha256-hex v))) p-ht)
      (let ((proj (micro-graphar-compile-index
                    idx generation-id: 1 domain-id: dom
                    payload-by-id: p-ht digest-by-id: d-ht)))
        (sediment-build-snapshot-manifest
          proj ics-sediment-sha256-hex
          root-path: "sediment/law18"
          domain-id: dom
          created-kt: kt
          rules: (list (%mk-valid-law12-rule dom)))))))

(def delta-chunk-interwave-holo-pbt-test
  (test-suite "Constitutional Law 18: O(|Delta|) KONTGAR1 Delta-Chunk & Inter-Wave Holo PBT"

    (test-case "Pillar 1 CLOS-MOP: DeltaSedimentChainPolicy. (DC-1a..1c, [RED-NEG-DC-1..3])"
      (check (.@ DeltaSedimentChainPolicy. zero-historical-rewrite?) => #t)
      (check (.@ DeltaSedimentChainPolicy. zero-full-manifest-reads?) => #t)
      (check (.@ DeltaSedimentChainPolicy. zero-cross-chunk-zombies?) => #t)
      ;; Positive commit: 0 historical bytes rewritten, O(|Delta|) write ratio < 0.01
      (let ((ok (delta-chain-evaluate-commit
                  DeltaSedimentChainPolicy.
                  1201 2521837 2 1400 0 #t #t #t #t #t 0 1)))
        (check (delta-chunk-commit-verdict-admitted? ok) => #t)
        (check (delta-chunk-commit-verdict-reason ok) => 'delta-chunk-commit-admitted)
        (check (delta-chunk-commit-verdict-historical-bytes-rewritten ok) => 0)
        (check (fl< (delta-chunk-commit-verdict-write-amplification-ratio ok) 0.01) => #t))
      ;; [RED-NEG-DC-1] Historical base rewrite rejected fail-closed
      (let ((bad1 (delta-chain-evaluate-commit
                    DeltaSedimentChainPolicy.
                    1201 2521837 2 1400 2521837 #t #t #t #t #t 0 1)))
        (check (delta-chunk-commit-verdict-admitted? bad1) => #f)
        (check (delta-chunk-commit-verdict-reason bad1) => 'historical-base-chunk-rewritten))
      ;; [RED-NEG-DC-2] Broken parent CID rejected fail-closed
      (let ((bad2 (delta-chain-evaluate-commit
                    DeltaSedimentChainPolicy.
                    1201 2521837 1 512 0 #f #t #t #t #t 1 2)))
        (check (delta-chunk-commit-verdict-admitted? bad2) => #f)
        (check (delta-chunk-commit-verdict-reason bad2) => 'broken-parent-cid-link))
      ;; [RED-NEG-DC-3] Cross-chunk zombie revival rejected fail-closed
      (let ((bad3 (delta-chain-evaluate-hydration
                    DeltaSedimentChainPolicy.
                    1201 3 2521837 1200 0 #t 4 1100 1 1 0 5)))
        (check (multi-chunk-hydration-verdict-admitted? bad3) => #f)
        (check (multi-chunk-hydration-verdict-reason bad3) => 'cross-chunk-zombie-in-cut))
      ;; Positive multi-chunk selective hydration
      (let ((hok (delta-chain-evaluate-hydration
                   DeltaSedimentChainPolicy.
                   1201 3 2521837 1200 0 #t 4 1100 1 0 0 5)))
        (check (multi-chunk-hydration-verdict-admitted? hok) => #t)
        (check (fl> (multi-chunk-hydration-verdict-cold-skip-pct hok) 99.9) => #t)))

    (test-case "Pillar 2 CLOS-MOP: InterWaveHologramTransferPolicy. (IW-2a..2c, [RED-NEG-DC-4..5])"
      (check (.@ InterWaveHologramTransferPolicy. zero-cross-tenant-bleed?) => #t)
      (check (.@ InterWaveHologramTransferPolicy. zero-ulp-spine-protected?) => #t)
      (check (.@ InterWaveHologramTransferPolicy. zero-cpu-tape-recompiles?) => #t)
      (let* ((tap-coords '((0 . 7) (0 . 7) (0 . 3) (0 . 19) (1 . 11) (1 . 11) (1 . 4) (2 . 99)))
             (pre-coords '((0 . 3) (2 . 5)))
             (pl (interwave-hologram-plan-transfer
                   InterWaveHologramTransferPolicy.
                   0 1 #t #t 4 0 tap-coords pre-coords 5 +entropy-cert-rank-argmax-invariant+ #t 0)))
        (check (inter-wave-hologram-transfer-plan-admitted? pl) => #t)
        (check (fx> (inter-wave-hologram-transfer-plan-promoted-coord-count pl) 0) => #t)
        (check (fx<= (inter-wave-hologram-transfer-plan-promoted-coord-count pl)
                     +interwave-default-plane0-budget+) => #t)
        ;; Layer 0 hottest coordinate `(0 . 7)` or tied `(0 . 3)` ranked first
        (check (car (inter-wave-hologram-transfer-plan-promoted-coords pl)) => '(0 . 3)))
      ;; [RED-NEG-DC-4] Cross-tenant inter-wave bleed rejected fail-closed
      (let ((bad4 (interwave-hologram-plan-transfer
                    InterWaveHologramTransferPolicy.
                    0 1 #f #t 4 0 '((0 . 7)) '() 5 +entropy-cert-rank-argmax-invariant+ #t 0)))
        (check (inter-wave-hologram-transfer-plan-admitted? bad4) => #f)
        (check (inter-wave-hologram-transfer-plan-reason bad4) => 'cross-tenant-interwave-bleed))
      ;; [RED-NEG-DC-5a] Spine 0-ULP breach rejected fail-closed
      (let ((bad5a (interwave-hologram-plan-transfer
                     InterWaveHologramTransferPolicy.
                     0 1 #t #t 4 0 '((0 . 7)) '() 5 +entropy-cert-rank-argmax-invariant+ #f 0)))
        (check (inter-wave-hologram-transfer-plan-admitted? bad5a) => #f)
        (check (inter-wave-hologram-transfer-plan-reason bad5a) => 'spine-zero-ulp-breached))
      ;; [RED-NEG-DC-5b] CPU tape recompile rejected fail-closed
      (let ((bad5b (interwave-hologram-plan-transfer
                     InterWaveHologramTransferPolicy.
                     0 1 #t #t 4 0 '((0 . 7)) '() 5 +entropy-cert-rank-argmax-invariant+ #t 1)))
        (check (inter-wave-hologram-transfer-plan-admitted? bad5b) => #f)
        (check (inter-wave-hologram-transfer-plan-reason bad5b) => 'cpu-tape-recompile-forbidden))
      ;; Theorem IW-2c: 5-Global MoE (Gemma-4) relaxed below ArgmaxInvariantCert rejected
      (let ((bad5c (interwave-hologram-plan-transfer
                     InterWaveHologramTransferPolicy.
                     0 1 #t #t 4 0 '((0 . 7)) '() 5 +entropy-cert-rank-bounded-kl+ #t 0)))
        (check (inter-wave-hologram-transfer-plan-admitted? bad5c) => #f)
        (check (inter-wave-hologram-transfer-plan-reason bad5c) => 'global-layer-floor-breached)))

    (test-case "Pillar 3 CLOS-MOP: EndogenousExperienceCommitPolicy. (AE-3a..3b, [RED-NEG-DC-6])"
      (check (.@ EndogenousExperienceCommitPolicy. zero-chatter-commit?) => #t)
      (check (.@ EndogenousExperienceCommitPolicy. zero-prompt-injection?) => #t)
      (let* ((mixed (string-append
                      "Sure, happy to help with that!\n"
                      "Let me double check everything for you.\n"
                      "CONFIRMED: Reactor bus voltage = 480 Volts and coolant flow = 22.7 mg/s (SUPERSEDES sec-base-old).\n"))
             (p (endogenous-experience-filter-output
                  EndogenousExperienceCommitPolicy.
                  mixed #f "sec-delta-1" "sec-pin-0" '("sec-base-old") '())))
        (check (endogenous-experience-partition-admitted? p) => #t)
        (check (fx> (endogenous-experience-partition-evicted-chatter-count p) 0) => #t)
        (check (endogenous-experience-partition-chatter-bytes-committed p) => 0)
        (check (endogenous-experience-partition-prompt-injected? p) => #f)
        (check (and (string? (endogenous-experience-partition-admitted-verbatim-body p))
                    (fx> (string-length (endogenous-experience-partition-admitted-verbatim-body p)) 0))
               => #t))
      ;; Pure chatter output: 100% evicted, 0 bytes committed
      (let ((ch (endogenous-experience-filter-output
                  EndogenousExperienceCommitPolicy.
                  "Sure, I understand!\nThank you very much!\n"
                  #f "sec-chatter-only" #f '() '())))
        (check (endogenous-experience-partition-admitted? ch) => #f)
        (check (endogenous-experience-partition-reason ch) => 'all-chatter-evicted)
        (check (endogenous-experience-partition-chatter-bytes-committed ch) => 0)))

    (test-case "Live On-Disk O(|Delta|) KONTGAR1 Delta Chain + Cross-Chunk Defeat & Tamper Gates"
      (let* ((dom  "ops-law18-pbt")
             (kt   202612151200)
             (root (string-append "/tmp/kontinuum-law18-pbt-"
                                  (number->string (host-process-current-pid)) "-"
                                  (number->string (inexact->exact (floor (fl* (host-clock-now-s) 1000.0))))))
             (port (make-persistent-mrr-graphar-sediment-port root))
             (man  (%build-law18-base-manifest 248 dom kt))
             (pub  ((.@ port publish-snapshot!) man))
             (bcid (sediment-publish-receipt-root-cid pub)))
        (check (sediment-publish-receipt-published? pub) => #t)
        ;; Physically DELETE full `snapshot.manifest.v1.sexp` to prove 0 full-manifest reads!
        (host-storage-delete-file (string-append root "/datasets/" bcid "/snapshot.manifest.v1.sexp"))
        (let* ((base-cold-path (string-append root "/datasets/" bcid "/vertex/entity/verbatim_cold/chunk0.kgar"))
               (base-cold-before (host-storage-read-file-u8vector base-cold-path))
               ;; Append Delta 1: new fact + cross-chunk causal edge `sec-pin-0 -> sec-delta-1`
               ;; + defeats base entity `sec-base-old`!
               (d1 (persistent-sediment-append-delta-chunk!
                     root dom
                     (list (%mk-fact "sec-delta-1" "Upgraded bus: 480 Volts and 22.7 mg/s." dom 2 (fx+ kt 10)))
                     delta-edges:
                       (list (make-micro-graphar-edge-record
                               "sec-pin-0" "sec-delta-1" "edge-cross-chunk-1"
                               "rel/pbt" 2 2 "pbt/delta1" 'complete 'valid
                               'supports dom 0 999999999999 (fx+ kt 10)))
                     newly-defeated-ids: '("sec-base-old")
                     base-total-vertices: 250
                     base-total-bytes: (u8vector-length base-cold-before)
                     kt: (fx+ kt 10)))
               (d1-cid (delta-chunk-append-receipt-delta-cid d1))
               ;; Append Delta 2 chaining on top of Delta 1
               (d2 (persistent-sediment-append-delta-chunk!
                     root dom
                     (list (%mk-fact "sec-delta-2" "Cryogenic seal verified at 9900 RPM." dom 2 (fx+ kt 20)))
                     kt: (fx+ kt 20)))
               (d2-cid (delta-chunk-append-receipt-delta-cid d2))
               ;; Crash-before-ref simulation must leave tip cleanly at `d2-cid`
               (cbox (make-atomic-fxbox 1))
               (d3-crash (persistent-sediment-append-delta-chunk!
                           root dom
                           (list (%mk-fact "sec-delta-uncommitted" "Must not appear." dom 2 (fx+ kt 30)))
                           crash-before-ref-box: cbox
                           kt: (fx+ kt 30)))
               (base-cold-after (host-storage-read-file-u8vector base-cold-path)))
          (check (delta-chunk-append-receipt-admitted? d1) => #t)
          (check (delta-chunk-append-receipt-historical-bytes-rewritten d1) => 0)
          (check (delta-chunk-append-receipt-chain-depth-after d1) => 1)
          (check (delta-chunk-append-receipt-parent-cid d1) => bcid)
          (check (delta-chunk-append-receipt-admitted? d2) => #t)
          (check (delta-chunk-append-receipt-parent-cid d2) => d1-cid)
          (check (delta-chunk-append-receipt-chain-depth-after d2) => 2)
          (check (delta-chunk-append-receipt-admitted? d3-crash) => #f)
          (check (delta-chunk-append-receipt-reason d3-crash) => 'simulated-crash-before-delta-ref)
          (check (persistent-sediment-latest-delta-tip-cid root dom) => d2-cid)
          ;; Base cold chunk is 100% bit-identical untouched!
          (check (equal? base-cold-before base-cold-after) => #t)
          ;; Multi-chunk selective cold hydration: request delta1 + delta2 + DEFEATED `sec-base-old`!
          (let* ((hyd (persistent-sediment-selective-cold-hydrate-chain
                        root dom (fx+ kt 30) (fx+ kt 30)
                        '("sec-delta-1" "sec-delta-2" "sec-base-old")))
                 (cells (multi-chunk-cold-hydration-receipt-decoded-cold-cells hyd))
                 (cell-ids (map car cells)))
            (check (multi-chunk-cold-hydration-receipt-admitted? hyd) => #t)
            (check (multi-chunk-cold-hydration-receipt-full-manifest-reads hyd) => 0)
            (check (multi-chunk-cold-hydration-receipt-chain-depth hyd) => 2)
            (check (multi-chunk-cold-hydration-receipt-base-vertices hyd) => 250)
            (check (multi-chunk-cold-hydration-receipt-delta-vertices hyd) => 3)
            (check (multi-chunk-cold-hydration-receipt-base-defeated-by-delta hyd) => 1)
            (check (fx<= (multi-chunk-cold-hydration-receipt-cold-vertices-decoded hyd) 4) => #t)
            ;; `sec-pin-0` woken AUTOMATICALLY via cross-chunk CSC edge `Delta1 -> Base` with full verbatim payload!
            (check (and (member "sec-pin-0" cell-ids) #t) => #t)
            (check (fx> (string-length (micro-graphar-cold-cell-verbatim-payload (cdr (assoc "sec-pin-0" cells)))) 20) => #t)
            (check (and (member "sec-delta-1" cell-ids) #t) => #t)
            (check (and (member "sec-delta-2" cell-ids) #t) => #t)
            (check (member "sec-base-old" cell-ids) => #f)
            (check (length (multi-chunk-cold-hydration-receipt-manifest-rules hyd)) => 1))
          ;; Cross-tenant read must fail closed
          (let ((xt (persistent-sediment-selective-cold-hydrate-chain
                      root "domain/attacker" (fx+ kt 30) (fx+ kt 30) '("sec-delta-1")
                      root-cid: bcid)))
            (check (multi-chunk-cold-hydration-receipt-admitted? xt) => #f)
            (check (multi-chunk-cold-hydration-receipt-reason xt) => 'cross-tenant-domain-mismatch))
          ;; 1-byte tamper on Delta 2 cold chunk must fail closed!
          (let* ((d2-cold-p (string-append root "/delta_chunks/" d2-cid "/vertex/entity/verbatim_cold/chunk0.kgar"))
                 (d2-bytes  (host-storage-read-file-u8vector d2-cold-p)))
            (u8vector-set! d2-bytes 0 (fxxor (u8vector-ref d2-bytes 0) #xFF))
            (host-storage-write-file-u8vector d2-cold-p d2-bytes)
            (let ((bad-hyd (persistent-sediment-selective-cold-hydrate-chain
                             root dom (fx+ kt 30) (fx+ kt 30) '("sec-delta-2"))))
              (check (multi-chunk-cold-hydration-receipt-admitted? bad-hyd) => #f)
              (check (multi-chunk-cold-hydration-receipt-reason bad-hyd)
                     => 'child-chunk-sha256-or-lstat-failed))))))))
