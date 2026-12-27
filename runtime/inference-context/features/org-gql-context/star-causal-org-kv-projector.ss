;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
;;;
;;; Dataset-Agnostic Star-Causal Org Turn-Envelope Projector (`Theorem 113`):
;;; Projects ANY structured memory slice bundle `(Anchor, Siblings, QueryTail)`
;;; into a schema-valid `context.inference.emmu-kv` Org document consumed directly
;;; by `org-layer-envelope.ss` -> `structural-kv-trigger.ss` -> `EMUU-KV`:
;;;   - Exact 1 Stratum-0 Anchor (`:EMUU_STRATUM: 0`, `>= 48` tokens, fixed per
;;;     domain/episode -> `100%` Anchor GPU slab hit across queries),
;;;   - Independent, content-addressed Stratum-1 Sibling Sections (`:EMUU_STRATUM: 1`,
;;;     `:ID:`, `:C4_RANK:`, optional `:DEPENDS_ON:`) enabling 1-CB non-prefix GPU
;;;     assembly (`mode-1a-star`, `mode-2-reorder`, `mode-3-diff`) even when
;;;     different queries select overlapping subsets in different orders,
;;;   - Stratum-2 Query Tail (`:EMUU_STRATUM: 2`) placed strictly after all
;;;     Stratum-1 sections so ONLY the short question tail triggers delta prefill!
;;;
;;; Strictly Layer-Pure `Runtime.InferenceContext`: ZERO dataset-specific strings,
;;; ZERO `memory-bench` imports, ZERO GPU/C/FFI imports, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim)
        (only-in "./org-contract.ss"
                 ics-org-element-section-spec-id
                 ics-org-element-section-spec-raw-text)
        "./org-layer-envelope.ss")

(export
  StarCausalOrgKvProjectionPolicy.
  (struct-out ics-star-causal-section-input)
  (struct-out ics-star-causal-projection-receipt)
  ics-sanitize-org-section-body
  ics-project-star-causal-org-context
  ics-append-star-causal-query-tail
  ics-verify-star-causal-org-envelope)

(declare (block) (standard-bindings) (extended-bindings))

(.def StarCausalOrgKvProjectionPolicy.
  policy-id:                 'star-causal-org-kv-projection-policy
  schema-family:             "context.inference.emmu-kv"
  min-anchor-tokens:         48
  position-independent-kv?:  #t
  zero-lossy-compression?:   #t
  dataset-agnostic?:         #t)

(defstruct ics-star-causal-section-input
  ((section-id : :string)
   (title      : :string)
   (body       : :string)
   (c4-rank    : :fixnum)
   (dep-ids    : :list))
  transparent: #t
  final: #t)

(defstruct ics-star-causal-projection-receipt
  ((admitted?         : :boolean)
   (has-org-strata?   : :boolean)
   (single-user-org?  : :boolean)
   (anchor-id         : :string)
   (anchor-digest     : :string)
   (anchor-est-tokens : :fixnum)
   (stratum1-count    : :fixnum)
   (after-edge-count  : :fixnum)
   (detail            : :string))
  transparent: #t
  final: #t)

(def (%sanitize-id-token (s : :string)) => :string
  (let* ((t  (string-trim s))
         (n  (string-length t))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref t i)))
        (if (or (char-alphabetic? c) (char-numeric? c)
                (char=? c #\_) (char=? c #\-) (char=? c #\.))
          (write-char c os)
          (write-char #\_ os))))
    (let ((out (get-output-string os)))
      (if (fx> (string-length out) 0) out "sec_0"))))

;;; Demotes any top-level `* ` headlines inside a section body to `** ` so an
;;; embedded Org outline never fractures its enclosing Stratum-1 slab boundary.
(def (ics-sanitize-org-section-body (body : :string)) => :string
  (let ((lines (string-split body #\newline))
        (os    (open-output-string))
        (first? #t))
    (for-each
      (lambda (ln)
        (unless first? (newline os))
        (set! first? #f)
        (if (and (fx>= (string-length ln) 2)
                 (char=? (string-ref ln 0) #\*)
                 (char=? (string-ref ln 1) #\space))
          (begin (display "** " os) (display (substring ln 2 (string-length ln)) os))
          (display ln os)))
      lines)
    (get-output-string os)))

;;; Ensures the Stratum-0 Anchor carries >= 48 conservative BPE tokens (`>= 192` chars)
;;; so `structural-kv-trigger.ss` NEVER rejects it under `+structural-kv-min-anchor-tokens+` (`32`)!
(def (%ensure-min-anchor-body (anchor-body : :string) (domain-label : :string)) => :string
  (let ((base (string-trim anchor-body)))
    (if (fx>= (string-length base) 210)
      base
      (string-append
        base
        (if (fx> (string-length base) 0) "\n" "")
        "Kontinuum Epistemic Memory Stratum-0 Domain Anchor (" domain-label "). "
        "All Stratum-1 sibling sections below are immutable, content-addressed Org-Fold "
        "knowledge slabs governed by bitemporal Ascent DReD and causal-cut invariance. "
        "Answer strictly from the active non-redacted evidence sections below without fabricating unsupported facts."))))

;;; Projects a stable Stratum-0 Anchor and a list of `ics-star-causal-section-input`
;;; Stratum-1 siblings into a canonical `context.inference.emmu-kv` Org document.
(def (ics-project-star-causal-org-context
       (anchor-id : :string)
       (anchor-title : :string)
       (anchor-body : :string)
       (sections : :list)
       tenant-domain: (tenant-dom : :string := "kontinuum-memory")
       verify-track:  (vtrack : :string := "measure-conserving-splice")
       query-tail:    (q-tail : :t := #f)) => :string
  (let* ((aid   (%sanitize-id-token anchor-id))
         (tdom  (%sanitize-id-token tenant-dom))
         (abody (ics-sanitize-org-section-body (%ensure-min-anchor-body anchor-body tdom)))
         (secs  (if (pair? sections)
                  sections
                  (list (make-ics-star-causal-section-input
                          "empty_evidence" "Observed Evidence" "(no active evidence sections)" 10 '()))))
         (os    (open-output-string)))
    (display "#+EMUU_VERIFY_TRACK: " os) (display vtrack os) (newline os)
    (display "* " os) (display (string-trim anchor-title) os) (newline os)
    (display ":PROPERTIES:\n" os)
    (display ":ID: " os) (display aid os) (newline os)
    (display ":EMUU_STRATUM: 0\n" os)
    (display ":EMUU_VERIFY_TRACK: " os) (display vtrack os) (newline os)
    (display ":TENANT_DOMAIN: " os) (display tdom os) (newline os)
    (display ":END:\n" os)
    (display abody os) (newline os)
    (let ((seen-id (make-hash-table)))
      (hash-put! seen-id aid #t)
      (let lp ((xs secs) (idx 1))
        (unless (null? xs)
          (using (s (car xs) :- ics-star-causal-section-input)
            (let* ((raw-sid (%sanitize-id-token s.section-id))
                   (sid     (if (hash-key? seen-id raw-sid)
                              (string-append raw-sid "_" (number->string idx))
                              raw-sid)))
              (hash-put! seen-id sid #t)
              (newline os)
              (display "* " os) (display (string-trim s.title) os) (newline os)
              (display ":PROPERTIES:\n" os)
              (display ":ID: " os) (display sid os) (newline os)
              (display ":EMUU_STRATUM: 1\n" os)
              (display ":C4_RANK: " os) (display (max 1 s.c4-rank) os) (newline os)
              (when (pair? s.dep-ids)
                (display ":DEPENDS_ON: " os)
                (display (string-join (map %sanitize-id-token s.dep-ids) " ") os)
                (newline os))
              (display ":END:\n" os)
              (display (ics-sanitize-org-section-body s.body) os)
              (newline os)))
          (lp (cdr xs) (fx+ idx 1)))))
    (when (and (string? q-tail) (fx> (string-length (string-trim q-tail)) 0))
      (newline os)
      (display "* Active Query\n" os)
      (display ":PROPERTIES:\n:ID: active_query\n:EMUU_STRATUM: 2\n:END:\n" os)
      (display (ics-sanitize-org-section-body (string-trim q-tail)) os)
      (newline os))
    (get-output-string os)))

;;; Appends a Stratum-2 query tail cleanly onto an existing Star-Causal Org context
;;; WITHOUT adding any leading Markdown prefix that would break `single-user-org?`!
(def (ics-append-star-causal-query-tail
       (org-ctx : :string)
       (question : :string)
       instruction: (instr : :string := "")) => :string
  (let ((os (open-output-string)))
    (display org-ctx os)
    (unless (and (fx> (string-length org-ctx) 0)
                 (char=? (string-ref org-ctx (fx- (string-length org-ctx) 1)) #\newline))
      (newline os))
    (newline os)
    (display "* Active Query\n" os)
    (display ":PROPERTIES:\n:ID: active_query\n:EMUU_STRATUM: 2\n:END:\n" os)
    (display (ics-sanitize-org-section-body (string-trim question)) os)
    (newline os)
    (when (fx> (string-length (string-trim instr)) 0)
      (display (string-trim instr) os)
      (newline os))
    (get-output-string os)))

;;; Live structural verification against `org-layer-envelope.ss` (`Theorem 113a`):
;;; Encodes a `(system, user)` chat wire and proves `has-org-structure? = #t`,
;;; `single-user-org? = #t`, Stratum-0 Anchor >= 32 tokens, and >= 1 Stratum-1 sibling!
(def (ics-verify-star-causal-org-envelope
       (user-org-doc : :string)
       system-prompt: (sys-p : :string := "")) => ics-star-causal-projection-receipt
  (let* ((p1   (string (integer->char 1)))
         (p2   (string (integer->char 2)))
         (wire (if (fx> (string-length sys-p) 0)
                 (string-append p1 "system" p2 sys-p p1 "user" p2 user-org-doc)
                 (string-append p1 "user" p2 user-org-doc)))
         (env  (ics-build-structural-turn-envelope wire))
         (str? (ics-resolved-turn-envelope-has-org-structure? env))
         (sng? (ics-resolved-turn-envelope-single-user-org? env))
         (anc  (ics-resolved-turn-envelope-anchor-section env))
         (aid  (if anc (ics-org-element-section-spec-id anc) ""))
         (adig (ics-resolved-turn-envelope-anchor-digest env))
         (aest (if anc
                 (quotient (string-length (ics-org-element-section-spec-raw-text anc)) 4)
                 0))
         (nsib (length (ics-resolved-turn-envelope-canonical-sections env)))
         (nedg (length (ics-resolved-turn-envelope-after-edges env)))
         (ok?  (and str? sng? (and anc #t) (fx>= aest 32) (fx>= nsib 1))))
    (make-ics-star-causal-projection-receipt
      ok? str? sng? aid adig aest nsib nedg
      (if ok?
        "star-causal-emmu-kv-envelope-admitted"
        "star-causal-emmu-kv-envelope-rejected"))))
