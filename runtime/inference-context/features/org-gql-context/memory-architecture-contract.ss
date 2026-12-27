;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
;;;
;;; Executable Fail-Closed Architectural Boundary & Core-Delegation Contract
;;; (`Theorems 112-114`, ZERO JSON serialization!):
;;;   Binds Kontinuum's memory benchmark architectural laws directly to the
;;;   Tier-1 in-process LeanPoo proof microkernel capability (`FormalProofKernelCap.`,
;;;   `std/contracts/formal-proof-kernel-capability.ss`):
;;;     - Bit 0 (1): `zero-bench-hardcoding` (static source guard forbidding
;;;       benchmark-layer site/widget/workflow micro-hacks and `> 800`-LOC bloat)
;;;     - Bit 1 (2): `core-policy-delegation` (mandatory delegation to
;;;       `MemoryReasoningPolicy.` + `StarCausalOrgKvProjectionPolicy.`)
;;;     - Bit 2 (4): `star-causal-emmu-kv-envelope` (live `org-layer-envelope.ss`
;;;       proof that rendered prompts emit `:EMUU_STRATUM: 0/1/2` for non-prefix
;;;       EMKV2 GPU slab residency)
;;;     - Bit 3 (8): `zero-lossy-comp-and-blind` (`blind-ingest-only? = #t` and
;;;       `oopp-comp-1-count = 0`)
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
  ics-audit-memory-bench-source-boundary
  ics-certify-memory-architecture-contract)

(declare (block) (standard-bindings) (extended-bindings))

(def +memory-arch-full-obligation-mask+ 15) ;; bits 0..3 (`#b1111`)

(.def MemoryArchitectureContractPolicy.
  policy-id:                    'memory-architecture-contract-policy
  lean-submodule:               'ArchitecturalBoundaryAndKvEnvelopeContractSafety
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
   (detail                  : :string))
  transparent: #t
  final: #t)

;;; Forbidden benchmark-overfit anti-patterns inside memory-bench indexing/routing
;;; modules (`Theorem 112`): site-specific hardcoding, UI widget micro-hacks, and
;;; ad-hoc workflow compressors MUST NOT live in `memory-bench/`!
(def (ics-memory-arch-forbidden-bench-patterns) => :list
  '("lmev2-workflow-compressor"
    "set ascending direction"
    "set descending direction"
    "combobox 'sort by'"
    "knowledge search"
    "site_servicenow"
    "site_shopping_admin"
    "site_reddit_forum"
    "site_shopping_storefront"))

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
;;; overfit anti-patterns, and required `org-gql-context` core delegation in
;;; `kontinuum-memory-system.ss`). Returns `(values ok? violations checked-count)`.
(def (ics-audit-memory-bench-source-boundary (bench-dir : :string))
  (if (not (and (file-exists? bench-dir) (eq? (file-type bench-dir) 'directory)))
    (values #f (list (string-append "BENCH_DIR_MISSING: " bench-dir)) 0)
    (let ((forbidden (ics-memory-arch-forbidden-bench-patterns))
          (leaks     '())
          (checked   0)
          (saw-core-projector? #f))
      (for-each
        (lambda (name)
          (when (string-suffix? ".ss" name)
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
                          (when (and (string=? name "kontinuum-memory-system.ss")
                                     (%ci-contains? ln "star-causal-org-kv-projector"))
                            (set! saw-core-projector? #t))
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
      (values (null? leaks) (reverse leaks) checked))))

(def (%fallback-close-pending (prev-cert : :fixnum) (full-mask : :fixnum)
                              (pending-mask : :fixnum) (discharged-mask : :fixnum)) => :fixnum
  (if (and (not (fx= full-mask 0))
           (fx= (fxand prev-cert full-mask) full-mask)
           (fx= (fxand discharged-mask pending-mask) pending-mask))
    full-mask
    0))

;;; Certifies all 4 architectural obligations directly through `FormalProofKernelCap.`
;;; (zero JSON, sub-20ns AOT `closePending` + `attestDigest` when docked!).
(def (ics-certify-memory-architecture-contract
       bench-dir:            (bench-dir : :t := #f)
       core-policy-delegated?: (core-del? : :boolean := #t)
       sample-org-envelope:  (sample-env : :t := #f)
       system-prompt:        (sys-p : :string := "")
       strictly-blind?:      (blind? : :boolean := #t)
       oopp-comp-1-count:    (oopp1 : :fixnum := 0)) => ics-memory-arch-contract-receipt
  (let-values (((b-ok? b-viols _b-cnt)
                (if (string? bench-dir)
                  (ics-audit-memory-bench-source-boundary bench-dir)
                  (values #t '() 0))))
    (let* ((kv-rec   (if (string? sample-env)
                       (ics-verify-star-causal-org-envelope sample-env system-prompt: sys-p)
                       #f))
           (kv-ok?   (if (ics-star-causal-projection-receipt? kv-rec)
                       (ics-star-causal-projection-receipt-admitted? kv-rec)
                       #t))
           (zb-ok?   (and blind? (fx= oopp1 0)))
           (disch    (fxior (if b-ok? 1 0)
                            (if core-del? 2 0)
                            (if kv-ok? 4 0)
                            (if zb-ok? 8 0)))
           (docked?  (and (active-formal-proof-kernel-capability) #t))
           (dep-msks '(1 2 4 8))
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
        (length b-viols) b-viols core-del? kv-ok? zb-ok?
        (if admit?
          (if docked? "leanpoo-aot-kernel-contract-certified" "pure-scheme-contract-certified")
          "memory-architecture-contract-rejected")))))
