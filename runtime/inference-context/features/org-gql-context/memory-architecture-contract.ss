;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
;;;
;;; Executable Fail-Closed Architectural Boundary & Core-Delegation Contract
;;; (`Theorems 112-117`, ZERO JSON serialization!):
;;;   Binds Kontinuum's memory benchmark architectural laws directly to the
;;;   Tier-1 in-process LeanPoo proof microkernel capability (`FormalProofKernelCap.`,
;;;   `std/contracts/formal-proof-kernel-capability.ss`):
;;;     - Bit 0 (1): `zero-bench-hardcoding` (static source guard forbidding
;;;       benchmark-layer site/widget/workflow micro-hacks, dataset topic group
;;;       maps, and `> 800`-LOC bloat)
;;;     - Bit 1 (2): `core-policy-delegation` (mandatory delegation to
;;;       `MemoryReasoningPolicy.` + `StarCausalOrgKvProjectionPolicy.`)
;;;     - Bit 2 (4): `star-causal-emmu-kv-envelope` (live `org-layer-envelope.ss`
;;;       proof that rendered prompts emit `:EMUU_STRATUM: 0/1/2` for non-prefix
;;;       EMKV2 GPU slab residency)
;;;     - Bit 3 (8): `zero-lossy-comp-and-blind` (`blind-ingest-only? = #t` and
;;;       `oopp-comp-1-count = 0`)
;;;     - Bit 4 (16): `core-epistemic-ownership` (ZERO epistemic parsers or DReD
;;;       engines inside `memory-bench/`; mandatory delegation to core
;;;       `org-gql-context/epistemic-dred-ledger`)
;;;
;;; Strictly Layer-Pure `Runtime.InferenceContext`: ZERO C/FFI imports (goes
;;; exclusively through Tier-1 `FormalProofKernelCap.`), ZERO `memory-bench`
;;; imports, ZERO JSON, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        "./star-causal-org-kv-projector.ss")

(export
  MemoryArchitectureContractPolicy.
  +memory-arch-full-obligation-mask+
  (struct-out ics-memory-arch-contract-receipt)
  ics-memory-arch-forbidden-bench-patterns
  ics-memory-arch-forbidden-core-nl-patterns
  ics-memory-arch-forbidden-org-display-patterns
  ics-audit-memory-bench-source-boundary
  ics-certify-memory-architecture-contract)

(declare (block) (standard-bindings) (extended-bindings))

(def +memory-arch-full-obligation-mask+ 31) ;; bits 0..4 (`#b11111`, Theorems 112-117)

(.def MemoryArchitectureContractPolicy.
  policy-id:                    'memory-architecture-contract-policy
  lean-submodule:               'AgmTombstoneIsolationAndCoreOwnershipSafety
  zero-json-proof-admission?:   #t
  formal-proof-kernel-bound?:   #t
  max-source-lines-per-file:    800
  fail-closed?:                 #t)

(defstruct ics-memory-arch-contract-receipt
  ((admitted?               : :boolean)
   (proof-kernel-docked?    : :boolean)
   (certified-mask          : :fixnum)
   (pending-mask            : :fixnum)
   (discharged-mask         : :fixnum)
   (attestation-digest      : :string)
   (bench-violation-count   : :fixnum)
   (bench-violations        : :list)
   (core-policy-delegated?  : :boolean)
   (kv-envelope-admitted?   : :boolean)
   (zero-comp-and-blind?    : :boolean)
   (core-epistemic-owned?   : :boolean)
   (detail                  : :string))
  transparent: #t
  final: #t)

;;; Anti-Hardcoding Checklist (`Theorems 112, 117`):
;;; Mechanically forbids benchmark overfit anti-patterns and natural-language
;;; phrase/verb/domain hardcoding across BOTH `memory-bench/` AND core
;;; `org-gql-context` (`epistemic-dred-ledger.ss`, `star-causal-org-kv-projector.ss`):
;;;   1. Site/widget/workflow micro-hacks
;;;   2. Hardcoded dataset topic-group partition maps
;;;   3. Hardcoded domain-noun normalization dictionaries
;;;   4. Hardcoded benchmark sentence templates
;;;   5. Hardcoded natural-language verb/connective parsers inside `org-gql-context/`
;;;      or `kontinuum-memory-system.ss` (e.g., `" changed to "`, `" switched to "`,
;;;      `" is now "`, `"depends on "`, `"from your memory"`, `"word for word"`).
(def (ics-memory-arch-forbidden-bench-patterns) => :list
  '(;; Category 1: Site/widget/workflow micro-hacks
    "lmev2-workflow-compressor"
    "set ascending direction"
    "set descending direction"
    "combobox 'sort by'"
    "knowledge search"
    "site_servicenow"
    "site_shopping_admin"
    "site_reddit_forum"
    "site_shopping_storefront"
    ;; Category 2: Hardcoded dataset topic-group maps
    "team & coordination"
    "code quality & engineering standards"
    "release & branching process"
    "infrastructure, deployment & operations"
    "health, diet & appointments"
    "personal, home & lifestyle"
    ;; Category 3: Hardcoded domain-noun normalization dictionaries
    "food allergy"
    "health condition"
    "workout facility"
    "incident runbook"
    "dockerfile"
    "team lead"
    "standup format"
    "sleep schedule"
    "lactose"
    "favorite restaurant"
    "got married"
    "left my job"
    ;; Category 4: Hardcoded benchmark sentence templates
    "recently diagnosed"
    "treated and resolved"
    "just moved to "
    "moved our deployment"
    "just migrated to"
    "just accepted a new position"
    "i have a food allergy"
    "i take a medication"
    "logs drain to "
    "for escalations, contact"
    "this is for my "
    "assigned it; if "))

;;; Strict 0-Hardcoding NL Phrase Checklist applied to core `org-gql-context/`
;;; epistemic/projector modules AND `kontinuum-memory-system.ss`!
(def (ics-memory-arch-forbidden-core-nl-patterns) => :list
  '(" changed to "
    " switched to "
    " updated to "
    " replaced with "
    " is now "
    " are now "
    "depends on "
    "determined by "
    "caused by "
    "from your memory"
    "forget that"
    " usually "
    " typically "
    " generally "
    "word for word"
    " will switch to "
    " will change to "))

;;; Rule B (`0 display Org concatenation`): forbids raw `(display ...)` Org
;;; string assembly inside `epistemic-dred-ledger.ss` and
;;; `star-causal-org-kv-projector.ss` (must use declarative Org Templates +
;;; `orgize` AST editing + `OrgContractSchema.`!).
(def (ics-memory-arch-forbidden-org-display-patterns) => :list
  '("(display \"* "
    "(display \"** "
    "(display \"*** "
    "(display \":properties:"
    "(display \"#+"
    "(display \"\\n* "
    "(display \"\\n** "))

(def (%ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (fx> nl 0) (fx<= nl hl)
         (let ((lh (string-downcase hay)) (ln (string-downcase needle)) (lim (fx- hl nl)))
           (let lp ((i 0))
             (cond ((fx> i lim) #f)
                   ((string=? (substring lh i (fx+ i nl)) ln) #t)
                   (else (lp (fx+ i 1)))))))))

;;; Audits all `.ss` source files in `bench-dir` against the fail-closed
;;; architectural boundary contract (`< 800` LOC/file, ZERO forbidden benchmark
;;; overfit anti-patterns, ZERO cognitive epistemic parser/DReD files inside
;;; `memory-bench/`, and required `org-gql-context` core delegation in
;;; `kontinuum-memory-system.ss`). Returns `(values ok? violations checked-count core-epistemic-ok?)`.
(def (ics-audit-memory-bench-source-boundary (bench-dir : :string))
  (if (not (and (file-exists? bench-dir) (eq? (file-type bench-dir) 'directory)))
    (values #f (list (string-append "BENCH_DIR_MISSING: " bench-dir)) 0 #f)
    (let ((forbidden (ics-memory-arch-forbidden-bench-patterns))
          (forbidden-nl (ics-memory-arch-forbidden-core-nl-patterns))
          (forbidden-cog-files '("blind-epistemic-clause-parser.ss"
                                 "blind-epistemic-dred-ingestor.ss"
                                 "epistemic-clause-parser.ss"))
          (leaks     '())
          (cog-leaks '())
          (checked   0)
          (saw-core-projector? #f)
          (saw-core-ledger?    #f))
      (for-each
        (lambda (name)
          (when (string-suffix? ".ss" name)
            (when (member name forbidden-cog-files)
              (let ((msg (string-append "FORBIDDEN_BENCH_COGNITIVE_MODULE: " name)))
                (set! cog-leaks (cons msg cog-leaks))
                (set! leaks (cons msg leaks))))
            (let ((full (string-append bench-dir "/" name)))
              (set! checked (fx+ checked 1))
              (call-with-input-file full
                (lambda (p)
                  (let lp ((lno 1))
                    (let ((ln (read-line p)))
                      (if (eof-object? ln)
                        (when (fx> (fx- lno 1) 800)
                          (set! leaks (cons (string-append "BENCH_FILE_LOC_EXCEEDED: " name
                                                           " (" (number->string (fx- lno 1)) " > 800)")
                                            leaks)))
                        (begin
                          (when (string=? name "kontinuum-memory-system.ss")
                            (when (%ci-contains? ln "star-causal-org-kv-projector")
                              (set! saw-core-projector? #t))
                            (when (%ci-contains? ln "epistemic-dred-ledger")
                              (set! saw-core-ledger? #t))
                            (for-each
                              (lambda (pat)
                                (when (%ci-contains? ln pat)
                                  (set! leaks (cons (string-append "FORBIDDEN_CORE_NL_HARDCODE(" pat "): "
                                                                   name ":" (number->string lno))
                                                    leaks))))
                              forbidden-nl))
                          (for-each
                            (lambda (pat)
                              (when (%ci-contains? ln pat)
                                (set! leaks (cons (string-append "FORBIDDEN_BENCH_HARDCODE(" pat "): "
                                                                 name ":" (number->string lno))
                                                  leaks))))
                            forbidden)
                          (lp (fx+ lno 1)))))))))))
        (directory-files bench-dir))
      (unless saw-core-projector?
        (set! leaks (cons "CORE_DELEGATION_MISSING: kontinuum-memory-system.ss must delegate to org-gql-context/star-causal-org-kv-projector"
                          leaks)))
      (unless saw-core-ledger?
        (let ((msg "CORE_EPISTEMIC_OWNERSHIP_MISSING: kontinuum-memory-system.ss must delegate to org-gql-context/epistemic-dred-ledger"))
          (set! cog-leaks (cons msg cog-leaks))
          (set! leaks (cons msg leaks))))
      ;; Audit sibling core `org-gql-context` against ZERO NL hardcoding + ZERO clause parser!
      (let ((core-dir (path-expand "../org-gql-context" bench-dir)))
        (when (file-exists? (string-append core-dir "/epistemic-clause-parser.ss"))
          (let ((msg "FORBIDDEN_CORE_NL_PARSER_MODULE: org-gql-context/epistemic-clause-parser.ss"))
            (set! cog-leaks (cons msg cog-leaks))
            (set! leaks (cons msg leaks))))
        (for-each
          (lambda (cname)
            (let ((cfull (string-append core-dir "/" cname)))
              (when (file-exists? cfull)
                (set! checked (fx+ checked 1))
                (call-with-input-file cfull
                  (lambda (p)
                    (let lp ((lno 1))
                      (let ((ln (read-line p)))
                        (if (eof-object? ln)
                          (when (fx> (fx- lno 1) 800)
                            (set! leaks (cons (string-append "CORE_FILE_LOC_EXCEEDED: " cname
                                                             " (" (number->string (fx- lno 1)) " > 800)")
                                              leaks)))
                          (begin
                            (for-each
                              (lambda (pat)
                                (when (%ci-contains? ln pat)
                                  (set! leaks (cons (string-append "FORBIDDEN_CORE_HARDCODE(" pat "): "
                                                                   cname ":" (number->string lno))
                                                    leaks))))
                              (append forbidden forbidden-nl (ics-memory-arch-forbidden-org-display-patterns)))
                            (lp (fx+ lno 1)))))))))))
          '("epistemic-dred-ledger.ss"
            "star-causal-org-kv-projector.ss")))
      (values (null? leaks) (reverse leaks) checked (null? cog-leaks)))))

(def (%fallback-close-pending (prev-cert : :fixnum) (full-mask : :fixnum)
                              (pending-mask : :fixnum) (discharged-mask : :fixnum)) => :fixnum
  (if (and (not (fx= full-mask 0))
           (fx= (fxand prev-cert full-mask) full-mask)
           (fx= (fxand discharged-mask pending-mask) pending-mask))
    full-mask
    0))

;;; Certifies all 5 architectural obligations directly through `FormalProofKernelCap.`
;;; (zero JSON, sub-20ns AOT `closePending` + `attestDigest` when docked!).
(def (ics-certify-memory-architecture-contract
       bench-dir:            (bench-dir : :t := #f)
       core-policy-delegated?: (core-del? : :boolean := #t)
       sample-org-envelope:  (sample-env : :t := #f)
       system-prompt:        (sys-p : :string := "")
       strictly-blind?:      (blind? : :boolean := #t)
       oopp-comp-1-count:    (oopp1 : :fixnum := 0)
       core-epistemic-owned?: (core-epi-arg : :boolean := #t)) => ics-memory-arch-contract-receipt
  (let-values (((b-ok? b-viols _b-cnt b-epi-ok?)
                (if (string? bench-dir)
                  (ics-audit-memory-bench-source-boundary bench-dir)
                  (values #t '() 0 #t))))
    (let* ((kv-rec   (if (string? sample-env)
                       (ics-verify-star-causal-org-envelope sample-env system-prompt: sys-p)
                       #f))
           (kv-ok?   (if (ics-star-causal-projection-receipt? kv-rec)
                       (ics-star-causal-projection-receipt-admitted? kv-rec)
                       #t))
           (zb-ok?   (and blind? (fx= oopp1 0)))
           (epi-ok?  (and core-epi-arg b-epi-ok?))
           (disch    (fxior (if b-ok? 1 0)
                            (if core-del? 2 0)
                            (if kv-ok? 4 0)
                            (if zb-ok? 8 0)
                            (if epi-ok? 16 0)))
           (docked?  (and (active-formal-proof-kernel-capability) #t))
           (dep-msks '(1 2 4 8 16))
           (pend     (if docked?
                       (formal-proof-kernel-pending-mask dep-msks +memory-arch-full-obligation-mask+)
                       +memory-arch-full-obligation-mask+))
           (cert     (if docked?
                       (formal-proof-kernel-close-pending-mask
                         +memory-arch-full-obligation-mask+
                         +memory-arch-full-obligation-mask+
                         pend disch)
                       (%fallback-close-pending
                         +memory-arch-full-obligation-mask+
                         +memory-arch-full-obligation-mask+
                         pend disch)))
           (admit?   (fx= cert +memory-arch-full-obligation-mask+))
           (payload  (string-append "mem-arch-contract|cert=" (number->string cert)
                                    "|disch=" (number->string disch)
                                    "|kv=" (if kv-rec (ics-star-causal-projection-receipt-anchor-digest kv-rec) "none")))
           (digest   (if docked?
                       (formal-proof-kernel-attest-digest payload)
                       (number->string (c4-fnv1a-64-string payload) 16))))
      (make-ics-memory-arch-contract-receipt
        admit? docked? cert pend disch digest
        (length b-viols) b-viols core-del? kv-ok? zb-ok? epi-ok?
        (if admit?
          (if docked? "leanpoo-aot-kernel-contract-certified" "pure-scheme-contract-certified")
          "memory-architecture-contract-rejected")))))
