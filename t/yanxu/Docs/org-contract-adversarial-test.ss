;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Negative-Mutant & Live Qualification Suite for Kontinuum
;;; Converged S-Expression `org-contract`, Johnny.Decimal Coordinate Algebra,
;;; Multi-Relational Org-Mode Graph (`:RELATIONS:`, `::#custom-id`, `::Symbol`),
;;; Strict Property Schema Registry, Settlement Gates & LLM Consolidation
;;; Conservation (`t/yanxu/Docs/org-contract-adversarial-test.ss`).

(import :std/test
        :std/misc/ports
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .o .ref)
        (only-in :tao3k/kontinuum/dev/verify-docs-contracts
                 verify-docs-directory!
                 evaluate-single-org-document
                 verify-single-org-file!
                 verify-sysml-bindings!
                 verify-active-file-links!)
        (only-in :tao3k/kontinuum/dev/docs-settlement-plan
                 plan-docs-consolidation
                 evaluate-consolidation-conservation
                 verify-consolidation-conservation!))

(export org-contract-adversarial-test
        run-org-adversarial-shard!)

(def (%str-replace-once s old new)
  (let ((n (string-length s)) (m (string-length old)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i m) n) s)
            ((string=? (substring s i (fx+ i m)) old)
             (string-append (substring s 0 i) new (substring s (fx+ i m) n)))
            (else (lp (fx+ i 1)))))))

(def %tmp-seq 0)

(def (%mk-tmp-dir name)
  (set! %tmp-seq (fx+ %tmp-seq 1))
  (let ((dir (path-expand (string-append "kont-org-contract-" name "-"
                                         (number->string (getpid)) "-"
                                         (number->string %tmp-seq))
                          (or (getenv "TMPDIR" #f) "/tmp"))))
    (when (file-exists? dir)
      (for-each (lambda (f) (delete-file (path-expand f dir))) (directory-files dir))
      (delete-directory dir))
    (create-directory dir)
    dir))

(def (%rm-tmp-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (f) (delete-file (path-expand f dir))) (directory-files dir))
    (delete-directory dir)))

(def (%with-tmp-files files proc)
  (let ((tmp (%mk-tmp-dir "mut")))
    (try
      (for-each
        (lambda (pair)
          (call-with-output-file (path-expand (car pair) tmp)
            (lambda (p) (display (cdr pair) p))))
        files)
      (proc tmp)
      (finally (%rm-tmp-dir tmp)))))

(def (%validate-mutant-files files (strict-settlement? #f))
  (%with-tmp-files files
    (lambda (tmp)
      (let* ((repo-abs (current-directory))
             (contracts-abs (path-expand "docs/contracts" repo-abs)))
        (let-values (((_nf _ne res)
                      (verify-docs-directory! tmp repo-abs contracts-abs
                                              strict-settlement?: strict-settlement?)))
          (.ref res 'passed?))))))

(def (%mutant-rejected? files (strict-settlement? #f))
  (with-catch (lambda (_) #t)
              (lambda () (not (%validate-mutant-files files strict-settlement?)))))

(def (%raises? thunk)
  (with-catch (lambda (_) #t)
              (lambda () (thunk) #f)))

;; ---------------------------------------------------------------------------
;; 5 Positive Synthetic Settled & Johnny.Decimal Relational Archetypes
;; ---------------------------------------------------------------------------

(def +valid-strict-adr+
  (string-append
    "#+TITLE: ADR-9000: Valid Synthetic Strict ADR\n"
    "#+PROPERTY: ARTIFACT_CLASS adr\n\n"
    "* ADR-9000: Valid Synthetic Strict ADR :adr:sdd:binding:\n"
    ":PROPERTIES:\n"
    ":ID: kont-adr-9000\n"
    ":ARTIFACT_KIND: adr\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.adr.v1\n"
    ":CONTRACT_REF: kontinuum.adr-strict.v1\n"
    ":SDD_KIND: decision\n"
    ":SDD_STATUS: accepted\n"
    ":SDD_VIEWPOINT: runtime\n"
    ":SDD_PARENT: [[id:kont-rfc-0001][RFC-0001]]\n"
    ":END:\n\n"
    "** Context\nMeasured baseline.\n\n"
    "** Decision\nAdopt zero-copy slab contract.\n\n"
    "** Requirements & Scenarios\n\n"
    "*** Requirement: Zero Leak\n"
    "The runtime SHALL free all slabs on shutdown.\n\n"
    "**** Scenario: Clean SIGTERM\n"
    "- WHEN SIGTERM arrives\n"
    "- THEN live slabs SHALL equal 0.\n\n"
    "** Verification & Evidence\n"
    "- Proof: [[file:project.sysml][project.sysml]]\n"))

(def +valid-design-spec+
  (string-append
    "#+TITLE: Engineering Design Spec: Synthetic Valid Design\n"
    "#+PROPERTY: ARTIFACT_CLASS design\n\n"
    "* Engineering Design Spec: Synthetic Valid Design :design:sdd:\n"
    ":PROPERTIES:\n"
    ":ID: kont-design-9000\n"
    ":ARTIFACT_KIND: design\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.design.v1\n"
    ":SDD_KIND: design\n"
    ":SDD_STATUS: accepted\n"
    ":SDD_VIEWPOINT: runtime\n"
    ":SDD_PARENT: [[id:kont-adr-0076][ADR-0076]]\n"
    ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols\n"
    ":END:\n\n"
    "** Architecture & Module Budget\n\n"
    "| Module | Max Lines |\n"
    "|--------+-----------|\n"
    "| dev/verify-docs-contracts.ss | 620L |\n\n"
    "** Requirements & Scenarios\n\n"
    "*** Requirement: Wait-Free 16 KiB SPSC Ring\n"
    ":PROPERTIES:\n"
    ":ID: kont-design-9000-req-1\n"
    ":SYSML_REQ: REQ-SHSC-9\n"
    ":REQ_MODALITY: MUST\n"
    ":END:\n\n"
    "Ring MUST isolate head/tail on 128 B lines.\n\n"
    "**** Scenario: Burst Enqueue\n"
    "- WHEN producer enqueues 64 items\n"
    "- THEN zero mutexes are acquired.\n\n"
    "** Failure Modes & Adversarial Mutants\n"
    "- 64 B false sharing rejected by SysML REQ-SHSC-9.\n\n"
    "** Verification & Exit Criteria\n"
    "- [[file:project.sysml][project.sysml]]\n"))

(def +valid-settled-spec+
  (string-append
    "#+TITLE: 49.01 Wait-Free SPSC Concurrency Fixture\n"
    "#+PROPERTY: ARTIFACT_CLASS design\n\n"
    "* 49.01 Wait-Free SPSC Concurrency Fixture :design:settled:sdd:\n"
    ":PROPERTIES:\n"
    ":ID: kont-design-49-01\n"
    ":CUSTOM_ID: jd-49-01\n"
    ":JD_AREA: 40-49\n"
    ":JD_ID: 49.01\n"
    ":ARTIFACT_KIND: design\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.settled-spec.v1\n"
    ":CONTRACT_REF: kontinuum.settled-spec.v1\n"
    ":SDD_KIND: design\n"
    ":SDD_STATUS: accepted\n"
    ":SDD_VIEWPOINT: runtime\n"
    ":SDD_PARENT: [[id:kont-adr-0076][ADR-0076]]\n"
    ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols\n"
    ":IMPL_INTERFACE: dev/verify-docs-contracts.ss::verify-docs-directory!\n"
    ":SETTLEMENT_FIXTURE: t/yanxu/Docs/org-contract-adversarial-test.ss\n"
    ":LEAN_PROOF: dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean\n"
    ":END:\n\n"
    ":RELATIONS:\n"
    "- UPSTREAM_ADR :: [[id:kont-adr-0076][ADR-0076]]\n"
    "- CODE_ENTRY :: [[file:dev/verify-docs-contracts.ss::verify-docs-directory!][verify-docs-directory!]]\n"
    "- LEAN_THEOREM :: [[file:dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean][SingleHostBarrierAndBatchGraftSafety.lean]]\n"
    ":END:\n\n"
    "** Architecture & Module Budget\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-49-01-budget\n"
    ":END:\n\n"
    "#+begin_invariant\n"
    "SPSC ring buffers MUST align producer and consumer cursors to distinct 128 B lines\n"
    "with zero OS mutex acquisitions on the hot path.\n"
    "#+end_invariant\n\n"
    "| Module | Max Lines |\n"
    "|--------+-----------|\n"
    "| dev/verify-docs-contracts.ss | 620L |\n\n"
    "** Requirements & Scenarios\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-49-01-reqs\n"
    ":END:\n\n"
    "*** Requirement: Wait-Free 16 KiB SPSC Ring\n"
    ":PROPERTIES:\n"
    ":ID: kont-design-49-01-req-1\n"
    ":SYSML_REQ: REQ-SHSC-9\n"
    ":REQ_MODALITY: MUST\n"
    ":END:\n\n"
    "Ring MUST isolate head/tail on 128 B lines.\n\n"
    "**** Scenario: Burst Enqueue\n"
    "- WHEN producer enqueues 64 items\n"
    "- THEN zero mutexes are acquired.\n\n"
    "** Failure Modes & Adversarial Mutants\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-49-01-mutants\n"
    ":END:\n"
    "- False sharing mutant rejected fail-closed.\n\n"
    "** Verification & Settlement Gate\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-49-01-verification\n"
    ":END:\n"
    "- [[file:dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean][Lean Proof]]\n"))

(def +valid-user-guide+
  (string-append
    "#+TITLE: 11.99 Single-Node Apple Silicon Workstation Serve\n"
    "#+PROPERTY: ARTIFACT_CLASS user-guide\n\n"
    "* 11.99 Single-Node Apple Silicon Workstation Serve :user:guide:sdd:\n"
    ":PROPERTIES:\n"
    ":ID: kont-user-11-99\n"
    ":CUSTOM_ID: jd-11-99\n"
    ":JD_AREA: 10-19\n"
    ":JD_ID: 11.99\n"
    ":ARTIFACT_KIND: user-guide\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.user-guide.v1\n"
    ":CONTRACT_REF: kontinuum.user-guide.v1\n"
    ":SDD_KIND: guide\n"
    ":SDD_STATUS: accepted\n"
    ":SDD_PARENT: [[id:kont-doc-root][Docs Root]]\n"
    ":TARGET_PERSONA: workstation-operator\n"
    ":DEPLOYMENT_TOPOLOGY: workstation-bundle\n"
    ":SETTLEMENT_FIXTURE: runtime/residency/manifests/cli-serve-flags.json\n"
    ":END:\n\n"
    ":RELATIONS:\n"
    "- UPSTREAM_ROOT :: [[id:kont-doc-root][00.00 Docs Root]]\n"
    "- PLATFORM_SPEC :: [[file:profiles/platforms/macos-apple-silicon.ss::+kernel-profile-apple8-vpt-amx+][Apple Silicon Profile]]\n"
    ":END:\n\n"
    "** 11.99.10 Environment & Topology Matrix\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-11-99-topology\n"
    ":END:\n\n"
    "#+begin_invariant\n"
    "Every documented CLI flag MUST exist in =runtime/residency/manifests/cli-serve-flags.json=.\n"
    "#+end_invariant\n\n"
    "** 11.99.20 Execution & Boot Procedure\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-11-99-boot\n"
    ":END:\n\n"
    "#+name: synth-user-serve-cmd\n"
    "#+begin_src sh\n"
    "kontinuum serve --model qwen4-35b-a3b --port 8080 --27b-low-ram\n"
    "#+end_src\n\n"
    "** 11.99.30 Verification & Doctor Checks\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-11-99-doctor\n"
    ":END:\n"
    "Run =kontinuum doctor= and confirm [[file:runtime/residency/manifests/cli-serve-flags.json][CLI Flags Manifest]].\n"))

(def +valid-contrib-guide+
  (string-append
    "#+TITLE: 22.99 POO Composite Operator Assembly\n"
    "#+PROPERTY: ARTIFACT_CLASS contrib-guide\n\n"
    "* 22.99 POO Composite Operator Assembly :contrib:guide:sdd:\n"
    ":PROPERTIES:\n"
    ":ID: kont-contrib-22-99\n"
    ":CUSTOM_ID: jd-22-99\n"
    ":JD_AREA: 20-29\n"
    ":JD_ID: 22.99\n"
    ":ARTIFACT_KIND: contrib-guide\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.contrib-guide.v1\n"
    ":CONTRACT_REF: kontinuum.contrib-guide.v1\n"
    ":SDD_KIND: guide\n"
    ":SDD_STATUS: accepted\n"
    ":SDD_VIEWPOINT: kernel\n"
    ":SDD_PARENT: [[id:kont-doc-root][Docs Root]]\n"
    ":ABSTRACTION_LEVEL: poo-composition\n"
    ":POO_CONTRACT: dev/verify-docs-contracts.ss::make-kontinuum-docs-profile\n"
    ":SETTLEMENT_FIXTURE: dev/verify-docs-contracts.ss\n"
    ":END:\n\n"
    ":RELATIONS:\n"
    "- UPSTREAM_ROOT :: [[id:kont-doc-root][00.00 Docs Root]]\n"
    "- POO_PROTOTYPE :: [[file:dev/verify-docs-contracts.ss::make-kontinuum-docs-profile][make-kontinuum-docs-profile]]\n"
    ":END:\n\n"
    "** 22.99.10 Abstraction Boundary & POO Prototype\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-22-99-boundary\n"
    ":END:\n\n"
    "#+begin_invariant\n"
    "Category =22= (=poo-composition=) contributors compose existing POO prototypes\n"
    "without introducing C11/Metal actuator code or legacy compatibility shims.\n"
    "#+end_invariant\n\n"
    "** 22.99.20 Implementation Recipe\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-22-99-recipe\n"
    ":END:\n\n"
    "#+name: synth-contrib-profile\n"
    "#+begin_src scheme\n"
    "(make-kontinuum-docs-profile \"docs/40-49-specs\")\n"
    "#+end_src\n\n"
    "** 22.99.30 Settlement Gate & Adversarial Verification\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-22-99-settlement\n"
    ":END:\n"
    "- Gate: [[file:dev/verify-docs-contracts.ss][verify-docs-contracts.ss]]\n"))

(def +valid-rfc+
  (string-append
    "#+TITLE: 01.99 Synthetic Capability RFC\n"
    "#+PROPERTY: ARTIFACT_CLASS rfc\n\n"
    "* 01.99 Synthetic Capability RFC :rfc:sdd:\n"
    ":PROPERTIES:\n"
    ":ID: kont-rfc-0099\n"
    ":CUSTOM_ID: jd-01-99\n"
    ":JD_AREA: 00-09\n"
    ":JD_ID: 01.99\n"
    ":ARTIFACT_KIND: rfc\n"
    ":PROPERTY_SCHEMA: kontinuum.sdd.rfc.v1\n"
    ":CONTRACT_REF: kontinuum.rfc.v1\n"
    ":SDD_KIND: capability\n"
    ":SDD_STATUS: review\n"
    ":SDD_VIEWPOINT: runtime\n"
    ":SDD_PARENT: [[id:kont-doc-root][00.00 Docs Root]]\n"
    ":LEAN_PROOF: dev/proofs/lean/EmmuTheory.lean\n"
    ":END:\n\n"
    ":RELATIONS:\n"
    "- UPSTREAM_ROOT :: [[id:kont-doc-root][00.00 Docs Root]]\n"
    "- CODE_CONTRACT :: [[file:dev/verify-docs-contracts.ss::verify-docs-directory!][verify-docs-directory!]]\n"
    ":END:\n\n"
    "** 01.99.10 Core Thesis\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-01-99-10\n"
    ":END:\n\n"
    "#+begin_invariant\n"
    "Every new Capability RFC MUST satisfy Johnny.Decimal 01.NN coordinates and relational drawers.\n"
    "#+end_invariant\n\n"
    "** 01.99.20 Requirements & Scenarios\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-01-99-20\n"
    ":END:\n\n"
    "*** Requirement: Fail-Closed RFC Governance\n"
    "All new RFCs SHALL pass kontinuum.rfc.v1 and kontinuum.johnny-decimal.v1.\n\n"
    "**** Scenario: Unstructured RFC Submission\n"
    "- WHEN an LLM emits a non-JD RFC without :RELATIONS: or verification links\n"
    "- THEN verify-docs-contracts SHALL reject it fail-closed.\n\n"
    "** 01.99.30 Verification & Formal Proofs\n"
    ":PROPERTIES:\n"
    ":CUSTOM_ID: jd-01-99-30\n"
    ":END:\n"
    "- [[file:dev/proofs/lean/EmmuTheory.lean][EmmuTheory.lean]]\n"))

(def +sample-consolidation-work-order+
  '(consolidation-work-order
     (order-id "settled-spec:49.01-single-host-silicon-concurrency")
     (action merge-to-settled-spec)
     (target-path "docs/40-49-specs/49.01-single-host-silicon-concurrency.org")
     (target-contract "kontinuum.settled-spec.v1")
     (target-property-schema "kontinuum.sdd.settled-spec.v1")
     (source-count 2)
     (source-total-lines 850)
     (max-target-lines 600)
     (sources ("docs/designs/m7-a.org" "docs/designs/m7-b.org"))
     (must-preserve
       (sysml-packages ("KontinuumSingleHostSiliconConcurrencyProtocols"))
       (sysml-reqs ("REQ-SHSC-9"))
       (live-proof-links ("dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean"))
       (live-code-anchors ("dev/verify-docs-contracts.ss::verify-docs-directory!")))
     (must-excise
       (process-cruft ("settlement.process-cruft:Wave-N"))
       (dead-file-links ("csrc/core/deleted_legacy.c"))
       (contract-defects ()))))

;; ---------------------------------------------------------------------------
;; Parallel Shard Runner (7 Shards: `synth`, `m1-4`, `m5-8`, `m9-13`, `m14-18`, `m19-24`, `m25-30`)
;; ---------------------------------------------------------------------------

(def (run-org-adversarial-shard! shard)
  (def (must-true! label ok?)
    (unless ok? (error "Org adversarial shard failed" shard label)))
  (case shard
    ((synth)
     (must-true! 'valid-adr     (%validate-mutant-files (list (cons "adr-9000.org" +valid-strict-adr+))))
     (must-true! 'valid-design  (%validate-mutant-files (list (cons "design-9000.org" +valid-design-spec+))))
     (must-true! 'valid-settled (%validate-mutant-files (list (cons "49.01-settled.org" +valid-settled-spec+)) #t))
     (must-true! 'valid-user    (%validate-mutant-files (list (cons "11.99-user.org" +valid-user-guide+)) #t))
     (must-true! 'valid-contrib (%validate-mutant-files (list (cons "22.99-contrib.org" +valid-contrib-guide+)) #t))
     (must-true! 'valid-rfc (%validate-mutant-files (list (cons "01.99-rfc.org" +valid-rfc+)) #t))
     (must-true! 'valid-cross-doc-custom-id-relation
                 (%validate-mutant-files
                   (list (cons "11.99-user.org" +valid-user-guide+)
                         (cons "22.99-contrib.org"
                               (%str-replace-once
                                 +valid-contrib-guide+
                                 ":RELATIONS:\n"
                                 ":RELATIONS:\n- USER_BOOT_SECTION :: [[file:11.99-user.org::#jd-11-99-boot][11.99.20 Boot]]\n")))
                   #t))
     (must-true! 'valid-conservation
                 (.ref (evaluate-consolidation-conservation
                         +sample-consolidation-work-order+
                         "docs/40-49-specs/49.01-single-host-silicon-concurrency.org"
                         +valid-settled-spec+)
                       'passed?)))
    ((m1-4)
     (must-true! 'm1 (%mutant-rejected? (list (cons "m1.org" (%str-replace-once +valid-strict-adr+ ":SDD_STATUS: accepted" ":SDD_STATUS: banana")))))
     (must-true! 'm2 (%mutant-rejected? (list (cons "m2.org" (%str-replace-once +valid-strict-adr+ ":SDD_VIEWPOINT: runtime" ":SDD_VIEWPOINT: marketing")))))
     (must-true! 'm3 (%mutant-rejected? (list (cons "m3.org" (string-append (%str-replace-once +valid-strict-adr+ ":SDD_KIND: decision" ":SDD_KIND: view") "\n** Spoofed Child\n:PROPERTIES:\n:ID: kont-adr-9000-spoof\n:SDD_KIND: decision\n:END:\n")))))
     (must-true! 'm4 (%mutant-rejected? (list (cons "m4.org" (%str-replace-once +valid-strict-adr+ ":SDD_PARENT: [[id:kont-rfc-0001][RFC-0001]]" ":SDD_PARENT: RFC-0001"))))))
    ((m5-8)
     (must-true! 'm5 (%mutant-rejected? (list (cons "m5.org" (string-append +valid-strict-adr+ "\nRun from /Users/alice/model.gguf\n")))))
     (must-true! 'm6 (%mutant-rejected? (list (cons "m6a.org" +valid-strict-adr+) (cons "m6b.org" +valid-strict-adr+))))
     (must-true! 'm7 (%mutant-rejected? (list (cons "m7.org" (%str-replace-once +valid-strict-adr+ "[[file:project.sysml][project.sysml]]" "verify later")))))
     (must-true! 'm8 (%mutant-rejected? (list (cons "m8.org" "#+TITLE: RFC-9000: Hollow RFC\n#+PROPERTY: ARTIFACT_CLASS rfc\n\n* RFC-9000: Hollow RFC :rfc:sdd:\n:PROPERTIES:\n:ID: kont-rfc-9000\n:ARTIFACT_KIND: rfc\n:PROPERTY_SCHEMA: kontinuum.sdd.rfc.v1\n:SDD_KIND: capability\n:SDD_STATUS: draft\n:SDD_VIEWPOINT: runtime\n:SDD_PARENT: [[id:kont-doc-root][Root]]\n:END:\n\n** Motivation\nHand-waving.\n\n** Design\nNo behavioral requirements.\n")))))
    ((m9-13)
     (must-true! 'm9  (%mutant-rejected? (list (cons "m9.org" (%str-replace-once +valid-design-spec+ ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols\n" "")))))
     (must-true! 'm10 (%mutant-rejected? (list (cons "m10.org" (%str-replace-once +valid-design-spec+ "** Failure Modes & Adversarial Mutants" "** Notes")))))
     (must-true! 'm11 (%with-tmp-files (list (cons "m11.org" (%str-replace-once +valid-design-spec+ ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols" ":SYSML_PACKAGE: NonExistentSysmlPkg"))) (lambda (tmp) (%raises? (lambda () (verify-sysml-bindings! tmp "."))))))
     (must-true! 'm12 (%with-tmp-files (list (cons "m12.org" (%str-replace-once +valid-design-spec+ ":SYSML_REQ: REQ-SHSC-9" ":SYSML_REQ: REQ-FAKE-999"))) (lambda (tmp) (%raises? (lambda () (verify-sysml-bindings! tmp "."))))))
     (must-true! 'm13 (%with-tmp-files (list (cons "m13.org" "#+TITLE: Target\nhello\n") (cons "m13-rel.org" "#+TITLE: Broken Anchor\n[[file:m13.org::theorem_nonexistent_ghost][Broken]]\n")) (lambda (tmp) (%raises? (lambda () (verify-active-file-links! tmp)))))))
    ((m14-18)
     (must-true! 'm14 (%mutant-rejected? (list (cons "49.01-m14.org" (%str-replace-once +valid-settled-spec+ ":SDD_VIEWPOINT: runtime\n" ":SDD_VIEWPOINT: runtime\n:HALLUCINATED_PROP: foo\n"))) #t))
     (must-true! 'm15 (%mutant-rejected? (list (cons "m15.org" (%str-replace-once +valid-strict-adr+ ":SDD_STATUS: accepted" ":SDD_STATUS: superseded")))))
     (must-true! 'm16 (%mutant-rejected? (list (cons "49.01-m16.org" (string-append +valid-settled-spec+ "\n** Wave-6 Execution Plan\nPhase 3 shrunk from 920L.\n"))) #t))
     (must-true! 'm17 (let ((bloated (let lp ((k 605) (acc +valid-settled-spec+))
                                       (if (fx<= k 0) acc (lp (fx- k 1) (string-append acc "padding line\n"))))))
                        (%mutant-rejected? (list (cons "49.01-m17.org" bloated)) #t)))
     (must-true! 'm18 (%with-tmp-files
                        (list (cons "49.01-s1.org" +valid-settled-spec+)
                              (cons "49.02-s2.org"
                                    (%str-replace-once
                                      (%str-replace-once
                                        (%str-replace-once +valid-settled-spec+ ":ID: kont-design-49-01" ":ID: kont-design-49-02")
                                        ":JD_ID: 49.01" ":JD_ID: 49.02")
                                      "* 49.01 " "* 49.02 ")))
                        (lambda (tmp) (%raises? (lambda () (verify-sysml-bindings! tmp "." unique-package-owners?: #t)))))))
    ((m19-24)
     (must-true! 'm19 (%mutant-rejected? (list (cons "11.99-m19.org" (%str-replace-once +valid-user-guide+ "--27b-low-ram" "--teleport-gpu"))) #t))
     (must-true! 'm20 (%mutant-rejected? (list (cons "11.99-m20.org" (%str-replace-once +valid-user-guide+ ":DEPLOYMENT_TOPOLOGY: workstation-bundle" ":DEPLOYMENT_TOPOLOGY: serverless-lambda"))) #t))
     (must-true! 'm21 (%mutant-rejected? (list (cons "22.99-m21.org" (%str-replace-once +valid-contrib-guide+ ":ABSTRACTION_LEVEL: poo-composition" ":ABSTRACTION_LEVEL: L2-poo-composition"))) #t))
     (must-true! 'm22 (%mutant-rejected? (list (cons "22.99-m22.org" (%str-replace-once +valid-contrib-guide+ "::make-kontinuum-docs-profile" "::nonexistent-ghost-poo-proto"))) #t))
     (must-true! 'm23 (%raises? (lambda ()
                                  (verify-consolidation-conservation!
                                    +sample-consolidation-work-order+
                                    "docs/40-49-specs/49.01-single-host-silicon-concurrency.org"
                                    (%str-replace-once +valid-settled-spec+ ":SYSML_REQ: REQ-SHSC-9\n" "")))))
     (must-true! 'm24 (%raises? (lambda ()
                                  (verify-consolidation-conservation!
                                    +sample-consolidation-work-order+
                                    "docs/40-49-specs/49.01-single-host-silicon-concurrency.org"
                                    (%str-replace-once
                                      (%str-replace-once
                                        (%str-replace-once +valid-settled-spec+
                                                           ":LEAN_PROOF: dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean\n" "")
                                        "- LEAN_THEOREM :: [[file:dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean][SingleHostBarrierAndBatchGraftSafety.lean]]\n" "")
                                      "[[file:dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean][Lean Proof]]"
                                      "[[file:project.sysml][SysML]]"))))))
    ((m25-30)
     (must-true! 'm25a (%mutant-rejected? (list (cons "22.99-bad-area.org" (%str-replace-once +valid-contrib-guide+ ":JD_AREA: 20-29" ":JD_AREA: 10-19"))) #t))
     (must-true! 'm25b (%mutant-rejected? (list (cons "l2-poo-composition.org" +valid-contrib-guide+)) #t))
     (must-true! 'm26 (%mutant-rejected?
                        (list (cons "22.99-no-rel.org"
                                    (%str-replace-once
                                      +valid-contrib-guide+
                                      (string-append
                                        ":RELATIONS:\n"
                                        "- UPSTREAM_ROOT :: [[id:kont-doc-root][00.00 Docs Root]]\n"
                                        "- POO_PROTOTYPE :: [[file:dev/verify-docs-contracts.ss::make-kontinuum-docs-profile][make-kontinuum-docs-profile]]\n"
                                        ":END:\n")
                                      "")))
                        #t))
     (must-true! 'm27 (%mutant-rejected?
                        (list (cons "11.99-no-inv.org"
                                    (%str-replace-once
                                      (%str-replace-once +valid-user-guide+ "#+begin_invariant" "#+begin_quote")
                                      "#+end_invariant" "#+end_quote")))
                        #t))
     (must-true! 'm28 (%mutant-rejected?
                        (list (cons "11.99-user.org" +valid-user-guide+)
                              (cons "22.99-contrib.org"
                                    (%str-replace-once
                                      +valid-contrib-guide+
                                      ":RELATIONS:\n"
                                      ":RELATIONS:\n- GHOST_SECTION :: [[file:11.99-user.org::#jd-11-99-ghost-nonexistent][Ghost]]\n")))
                        #t))
     (must-true! 'm29 (%mutant-rejected?
                        (list (cons "22.99-a.org" +valid-contrib-guide+)
                              (cons "22.99-b.org" (%str-replace-once +valid-contrib-guide+ ":ID: kont-contrib-22-99" ":ID: kont-contrib-22-98")))
                        #t))
     (must-true! 'm30 (%mutant-rejected?
                        (list (cons "22.99-no-sub-cid.org"
                                    (%str-replace-once
                                      +valid-contrib-guide+
                                      ":PROPERTIES:\n:CUSTOM_ID: jd-22-99-recipe\n:END:\n"
                                      "")))
                        #t)))
    ((m31-34)
     ;; M31: New RFC omitting Johnny.Decimal :JD_AREA: / :JD_ID: / :RELATIONS: (legacy non-JD RFC)
     (must-true! 'm31a (%mutant-rejected? (list (cons "rfc-0099.org" +valid-rfc+)) #t))
     (must-true! 'm31b (%mutant-rejected? (list (cons "01.99-bad-cat.org" (%str-replace-once +valid-rfc+ ":JD_ID: 01.99" ":JD_ID: 02.99"))) #t))
     ;; M32: New RFC dropped inside unauthorized legacy directory `docs/rfcs/01.99-rogue.org`
     (must-true! 'm32 (not (.ref (evaluate-single-org-document "docs/rfcs/01.99-rogue.org" +valid-rfc+) 'passed?)))
     ;; M33: New RFC contaminated with `Wave-4` / `Phase 2` LLM construction diary
     (must-true! 'm33 (%mutant-rejected? (list (cons "01.99-wave.org" (string-append +valid-rfc+ "\n** 01.99.40 Wave-4 Rollout\n:PROPERTIES:\n:CUSTOM_ID: jd-01-99-40\n:END:\nPhase 2 diary.\n"))) #t))
     ;; M34: New RFC missing live `[[file:...]]` proof/evidence link in Verification section
     (must-true! 'm34 (%mutant-rejected? (list (cons "01.99-noproof.org" (%str-replace-once +valid-rfc+ "- [[file:dev/proofs/lean/EmmuTheory.lean][EmmuTheory.lean]]" "Paper-only claim with zero links."))) #t)))
    (else (error "Unknown org adversarial shard" shard)))
  (displayln "ORG_ADVERSARIAL_SHARD_OK shard=" shard))

(def org-contract-adversarial-test
  (test-suite "Docs.org-contract-adversarial"
    (test-case "Live Johnny.Decimal docs planes, templates (5), and RFCs (4) pass upgraded S-expression contracts & relational checks"
      (let-values (((nf0 _0 __0) (verify-single-org-file! "docs/README.org"))
                   ((nf1 _1 __1) (verify-docs-directory! "docs/templates"))
                   ((nf2 _2 __2) (verify-docs-directory! "docs/00-09-rfcs")))
        (check (= nf0 1) => #t)
        (check (= nf1 5) => #t)
        (check (= nf2 5) => #t))
      (when (file-exists? "docs/10-19-users")
        (let-values (((nfu _u __u) (verify-docs-directory! "docs/10-19-users" (current-directory) "docs/contracts" strict-settlement?: #t)))
          (check (= nfu 3) => #t)))
      (when (file-exists? "docs/20-29-contributing")
        (let-values (((nfc _c __c) (verify-docs-directory! "docs/20-29-contributing" (current-directory) "docs/contracts" strict-settlement?: #t)))
          (check (= nfc 5) => #t)))
      (when (file-exists? "docs/30-39-architecture")
        (let-values (((nfa _a __a) (verify-docs-directory! "docs/30-39-architecture" (current-directory) "docs/contracts" strict-settlement?: #t)))
          (check (= nfa 5) => #t)))
      (when (file-exists? "docs/40-49-specs")
        (let-values (((nfs _s __s) (verify-docs-directory! "docs/40-49-specs" (current-directory) "docs/contracts" strict-settlement?: #t)))
          (check (= nfs 14) => #t)))
      (when (file-exists? "docs/50-59-decisions")
        (let-values (((nfd _d __d) (verify-docs-directory! "docs/50-59-decisions" (current-directory) "docs/contracts" strict-settlement?: #t)))
          (check (= nfd 9) => #t))))

    (test-case "S-Expression consolidation planner emits clean Johnny.Decimal work orders on live docs/templates & docs/rfcs"
      (let* ((plan (plan-docs-consolidation '("docs/templates" "docs/00-09-rfcs")))
             (nfiles (cadr (assq 'total-scanned-files (cdr plan))))
             (nwos   (cadr (assq 'total-work-orders (cdr plan)))))
        (check (= nfiles 10) => #t)
        (check (= nwos 10) => #t)))

    (test-case "All 5 positive settled archetypes + cross-doc ::#custom-id relations + 30 adversarial mutants across 7 shards pass fail-closed"
      (for-each run-org-adversarial-shard!
                '(synth m1-4 m5-8 m9-13 m14-18 m19-24 m25-30 m31-34)))))
