;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Negative-Mutant & Live Qualification Suite for Kontinuum
;;; `orgize` Org-SDD, `org-contract`, SysML v2 Traceability & Anti-Drift
;;; (`t/yanxu/Docs/org-contract-adversarial-test.ss`).
;;;
;;; Proves BOTH:
;;;   1. Positive: real `docs/templates/`, `docs/rfcs/`, `docs/designs/`,
;;;      global `:SDD_PARENT:` DAG, live SysML v2 `:SYSML_PACKAGE:`/`:SYSML_REQ:`
;;;      traceability, and active `[[file:...::anchor]]` anti-drift checks pass.
;;;   2. Adversarial (13 negative mutants): EVERY structural, governance,
;;;      SysML v2 binding, and file/anchor drift violation fails closed!

(import :std/test
        :std/misc/ports
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .o .ref)
        (only-in :orgize/languages/org/modules/org-contract/config
                 OrgDirectoryProfile.)
        (only-in :orgize/languages/org/modules/org-contract/directory-runtime
                 org-directory-validate)
        :tao3k/kontinuum/dev/verify-docs-contracts)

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
                                         (number->string %tmp-seq) "-"
                                         (number->string (inexact->exact (floor (time->seconds (current-time))))))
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

(def (%validate-mutant-files files)
  (%with-tmp-files files
    (lambda (tmp)
      (let* ((contracts-abs (path-expand "docs/contracts" (current-directory)))
             (prof (.o (:: @ OrgDirectoryProfile.)
                       workspace: tmp
                       directory: tmp
                       contracts: (.o directory: contracts-abs)))
             (res  (org-directory-validate prof)))
        (.ref res 'passed?)))))

(def (%mutant-rejected? files)
  (with-catch (lambda (_) #t)
              (lambda () (not (%validate-mutant-files files)))))

(def (%raises? thunk)
  (with-catch (lambda (_) #t)
              (lambda () (thunk) #f)))

(def +valid-strict-adr+
  (string-append
    "#+TITLE: ADR-9000: Valid Synthetic Strict ADR\n"
    "#+PROPERTY: ARTIFACT_CLASS adr\n\n"
    "* ADR-9000: Valid Synthetic Strict ADR :adr:sdd:binding:\n"
    ":PROPERTIES:\n"
    ":ID: kont-adr-9000\n"
    ":ARTIFACT_KIND: adr\n"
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
    "- Proof: [[file:../../project.sysml][project.sysml]]\n"))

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
    "| runtime/concurrency/features/actor-worker-pool/pool.ss | 450L |\n\n"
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
    "- [[file:../../project.sysml][project.sysml]]\n"))

(def org-contract-adversarial-test
  (test-suite "Docs.org-contract-adversarial"
    (test-case "Global SDD parent graph is acyclic and referentially complete across all docs/"
      (let-values (((nf ni np) (verify-sdd-parent-edges! "docs")))
        (check (>= nf 133) => #t)
        (check (>= ni 146) => #t)
        (check (>= np 132) => #t)))

    (test-case "Live SysML v2 bindings and active design-spec file/anchor links pass zero-drift checks"
      (let-values (((cp cr ns) (verify-sysml-bindings! "docs" "."))
                   ((cl ca) (verify-active-file-links! "docs/designs")))
        (check (> ns 50) => #t)
        (check (>= cp 4) => #t)
        (check (>= cr 5) => #t)
        (check (>= cl 15) => #t)
        (check (>= ca 10) => #t)))

    (test-case "Valid synthetic strict ADR and engineering design spec pass all orgize contracts"
      (check (%validate-mutant-files (list (cons "adr-9000.org" +valid-strict-adr+))) => #t)
      (check (%validate-mutant-files (list (cons "design-9000.org" +valid-design-spec+))) => #t))

    (test-case "Live docs/templates, docs/rfcs, and docs/designs pass org-directory-validate"
      (let-values (((nf1 _ __) (verify-docs-directory! "docs/templates"))
                   ((nf2 _2 __2) (verify-docs-directory! "docs/rfcs"))
                   ((nf3 _3 __3) (verify-docs-directory! "docs/designs")))
        (check (= nf1 3) => #t)
        (check (= nf2 3) => #t)
        (check (>= nf3 1) => #t)))

    (test-case "Adversarial Mutants 1-13: all hostile ADR, RFC, Design Spec, SysML, and link-drift mutations fail closed"
      ;; Mutant 1: Invalid closed-enum :SDD_STATUS:
      (check (%mutant-rejected?
               (list (cons "m1.org" (%str-replace-once +valid-strict-adr+ ":SDD_STATUS: accepted" ":SDD_STATUS: banana"))))
             => #t)
      ;; Mutant 2: Invalid closed-enum :SDD_VIEWPOINT:
      (check (%mutant-rejected?
               (list (cons "m2.org" (%str-replace-once +valid-strict-adr+ ":SDD_VIEWPOINT: runtime" ":SDD_VIEWPOINT: marketing"))))
             => #t)
      ;; Mutant 3: Child-subtree spoofing root :SDD_KIND: (at-scope anti-spoof proof!)
      (check (%mutant-rejected?
               (list (cons "m3.org"
                           (string-append
                             (%str-replace-once +valid-strict-adr+ ":SDD_KIND: decision" ":SDD_KIND: view")
                             "\n** Spoofed Child\n:PROPERTIES:\n:ID: kont-adr-9000-spoof\n:SDD_KIND: decision\n:END:\n"))))
             => #t)
      ;; Mutant 4: Bare string :SDD_PARENT: without [[id:...]] semantic edge
      (check (%mutant-rejected?
               (list (cons "m4.org" (%str-replace-once +valid-strict-adr+ ":SDD_PARENT: [[id:kont-rfc-0001][RFC-0001]]" ":SDD_PARENT: RFC-0001"))))
             => #t)
      ;; Mutant 5: Host-local path leak in prose (/Users/...)
      (check (%mutant-rejected?
               (list (cons "m5.org" (string-append +valid-strict-adr+ "\nRun from /Users/alice/model.gguf\n"))))
             => #t)
      ;; Mutant 6: Duplicate stable :ID: across two files (fail-closed uniqueness!)
      (check (%mutant-rejected?
               (list (cons "m6a.org" +valid-strict-adr+)
                     (cons "m6b.org" +valid-strict-adr+)))
             => #t)
      ;; Mutant 7: Strict ADR missing Verification link (kills paper-only claims!)
      (check (%mutant-rejected?
               (list (cons "m7.org" (%str-replace-once +valid-strict-adr+ "[[file:../../project.sysml][project.sysml]]" "TODO verify later"))))
             => #t)
      ;; Mutant 8: RFC missing Requirement:/Scenario: behavioral specification
      (check (%mutant-rejected?
               (list (cons "m8.org"
                           (string-append
                             "#+TITLE: RFC-9000: Hollow RFC\n"
                             "#+PROPERTY: ARTIFACT_CLASS rfc\n\n"
                             "* RFC-9000: Hollow RFC :rfc:sdd:\n"
                             ":PROPERTIES:\n"
                             ":ID: kont-rfc-9000\n"
                             ":ARTIFACT_KIND: rfc\n"
                             ":SDD_KIND: capability\n"
                             ":SDD_STATUS: draft\n"
                             ":SDD_VIEWPOINT: runtime\n"
                             ":SDD_PARENT: [[id:kont-doc-root][Root]]\n"
                             ":END:\n\n"
                             "** Motivation\nHand-waving.\n\n"
                             "** Design\nNo behavioral requirements.\n"))))
             => #t)
      ;; Mutant 9: Design Spec missing :SYSML_PACKAGE:
      (check (%mutant-rejected?
               (list (cons "m9.org" (%str-replace-once +valid-design-spec+ ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols\n" ""))))
             => #t)
      ;; Mutant 10: Design Spec missing Failure Modes / Adversarial section
      (check (%mutant-rejected?
               (list (cons "m10.org" (%str-replace-once +valid-design-spec+ "** Failure Modes & Adversarial Mutants" "** Notes"))))
             => #t)
      ;; Mutant 11: Design Spec bound to nonexistent SysML v2 package (fail-closed anti-drift!)
      (check (%with-tmp-files
               (list (cons "m11.org" (%str-replace-once +valid-design-spec+
                                                        ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols"
                                                        ":SYSML_PACKAGE: NonExistentSysmlPkg")))
               (lambda (tmp)
                 (%raises? (lambda () (verify-sysml-bindings! tmp ".")))))
             => #t)
      ;; Mutant 12: Design Spec bound to nonexistent SysML v2 requirement ID (fail-closed anti-drift!)
      (check (%with-tmp-files
               (list (cons "m12.org" (%str-replace-once +valid-design-spec+
                                                        ":SYSML_REQ: REQ-SHSC-9"
                                                        ":SYSML_REQ: REQ-FAKE-999")))
               (lambda (tmp)
                 (%raises? (lambda () (verify-sysml-bindings! tmp ".")))))
             => #t)
      ;; Mutant 13: Design Spec citing a missing ::anchor symbol in an existing Lean file!
      (check (%with-tmp-files
               (list (cons "m13.org"
                           (string-append
                             "[[file:"
                             (path-expand "dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean" (current-directory))
                             "]]"))
                     (cons "m13-rel.org"
                           (string-append
                             "#+TITLE: Broken Anchor\n"
                             "[[file:m13.org::theorem nonexistent_ghost_theorem][Broken]]\n")))
               (lambda (tmp)
                 (%raises? (lambda () (verify-active-file-links! tmp)))))
             => #t))))

;; Atomic shard entrypoint invoked in parallel by FunFlow (`dev/verify-docs-funflow.ss`).
;; Splits the 2 positive synthetic specs + 13 adversarial mutants into 5 independent shards
;; so Actor-Fanout FunFlow executes all 5 simultaneously and caches each in PureCAS.
(def (run-org-adversarial-shard! shard)
  (def (must-true! label ok?)
    (unless ok? (error "Org adversarial shard failed" shard label)))
  (case shard
    ((synth)
     (must-true! 'valid-adr (%validate-mutant-files (list (cons "adr-9000.org" +valid-strict-adr+))))
     (must-true! 'valid-design (%validate-mutant-files (list (cons "design-9000.org" +valid-design-spec+)))))
    ((m1-3)
     (must-true! 'm1 (%mutant-rejected? (list (cons "m1.org" (%str-replace-once +valid-strict-adr+ ":SDD_STATUS: accepted" ":SDD_STATUS: banana")))))
     (must-true! 'm2 (%mutant-rejected? (list (cons "m2.org" (%str-replace-once +valid-strict-adr+ ":SDD_VIEWPOINT: runtime" ":SDD_VIEWPOINT: marketing")))))
     (must-true! 'm3 (%mutant-rejected? (list (cons "m3.org" (string-append (%str-replace-once +valid-strict-adr+ ":SDD_KIND: decision" ":SDD_KIND: view") "\n** Spoofed Child\n:PROPERTIES:\n:ID: kont-adr-9000-spoof\n:SDD_KIND: decision\n:END:\n"))))))
    ((m4-6)
     (must-true! 'm4 (%mutant-rejected? (list (cons "m4.org" (%str-replace-once +valid-strict-adr+ ":SDD_PARENT: [[id:kont-rfc-0001][RFC-0001]]" ":SDD_PARENT: RFC-0001")))))
     (must-true! 'm5 (%mutant-rejected? (list (cons "m5.org" (string-append +valid-strict-adr+ "\nRun from /Users/alice/model.gguf\n")))))
     (must-true! 'm6 (%mutant-rejected? (list (cons "m6a.org" +valid-strict-adr+) (cons "m6b.org" +valid-strict-adr+)))))
    ((m7-9)
     (must-true! 'm7 (%mutant-rejected? (list (cons "m7.org" (%str-replace-once +valid-strict-adr+ "[[file:../../project.sysml][project.sysml]]" "TODO verify later")))))
     (must-true! 'm8 (%mutant-rejected? (list (cons "m8.org" (string-append "#+TITLE: RFC-9000: Hollow RFC\n#+PROPERTY: ARTIFACT_CLASS rfc\n\n* RFC-9000: Hollow RFC :rfc:sdd:\n:PROPERTIES:\n:ID: kont-rfc-9000\n:ARTIFACT_KIND: rfc\n:SDD_KIND: capability\n:SDD_STATUS: draft\n:SDD_VIEWPOINT: runtime\n:SDD_PARENT: [[id:kont-doc-root][Root]]\n:END:\n\n** Motivation\nHand-waving.\n\n** Design\nNo behavioral requirements.\n")))))
     (must-true! 'm9 (%mutant-rejected? (list (cons "m9.org" (%str-replace-once +valid-design-spec+ ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols\n" ""))))))
    ((m10-13)
     (must-true! 'm10 (%mutant-rejected? (list (cons "m10.org" (%str-replace-once +valid-design-spec+ "** Failure Modes & Adversarial Mutants" "** Notes")))))
     (must-true! 'm11 (%with-tmp-files (list (cons "m11.org" (%str-replace-once +valid-design-spec+ ":SYSML_PACKAGE: KontinuumSingleHostSiliconConcurrencyProtocols" ":SYSML_PACKAGE: NonExistentSysmlPkg"))) (lambda (tmp) (%raises? (lambda () (verify-sysml-bindings! tmp "."))))))
     (must-true! 'm12 (%with-tmp-files (list (cons "m12.org" (%str-replace-once +valid-design-spec+ ":SYSML_REQ: REQ-SHSC-9" ":SYSML_REQ: REQ-FAKE-999"))) (lambda (tmp) (%raises? (lambda () (verify-sysml-bindings! tmp "."))))))
     (must-true! 'm13 (%with-tmp-files (list (cons "m13.org" (string-append "[[file:" (path-expand "dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean" (current-directory)) "]]")) (cons "m13-rel.org" "#+TITLE: Broken Anchor\n[[file:m13.org::theorem nonexistent_ghost_theorem][Broken]]\n")) (lambda (tmp) (%raises? (lambda () (verify-active-file-links! tmp)))))))
    (else (error "Unknown org adversarial shard" shard)))
  (displayln "ORG_ADVERSARIAL_SHARD_OK shard=" shard))
