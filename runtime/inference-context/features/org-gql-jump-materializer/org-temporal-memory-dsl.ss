;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-temporal-memory-dsl
;;;
;;; Constitutional Law 11 — Inference Context System Native Org-Mode Agenda DSL,
;;; Dynamic Workflow Policy Compiler & Narrow-Waist `EpistemicDslConvergenceInterface.`
;;; (`org-temporal-memory-dsl.ss`).
;;;
;;; Clean Responsibility Boundary (Rule 7 & Rule 8):
;;;   - Lives strictly inside `Runtime.InferenceContext` (the Inference Context System!):
;;;     owns ALL Org-mode Agenda syntax (`#+TODO:`, `[#A/#B/#C/#D]` priority cookies,
;;;     `SCHEDULED`/`DEADLINE`/`CLOSED` timestamps, hierarchical `:tags:`, and
;;;     `memory-entry-descriptor`).
;;;   - Dispatches DOWNWARD exclusively via thin pure interfaces to:
;;;       * `Reasoning.temporal-causality` (`EpistemicMemoryBeliefReviser.` — pure DRed math),
;;;       * `Reasoning.evidence` (`StrictFourGateCompiler.` — pure 4-Gate `Proto-Ascent-TC`),
;;;       * `Reasoning.evolution` (`EpistemicMemorySelfEvolutionController.` — pure anti-entropy loop).
;;;   - ZERO hardcoded vertical domain keywords in the core (`TODO`/`NEXT`/`WAITING`/`ACTIVE` |
;;;     `DONE`/`CANCELLED` is built-in Org baseline; vertical workflows extend dynamically via
;;;     `(org-workflow ...)` DSL or POO `.mix`!).

(import (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 +org-edit-default-todo-keywords+
                 +org-edit-default-done-keywords+)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution)

(export
  +org-edit-default-todo-keywords+
  +org-edit-default-done-keywords+
  (struct-out memory-entry-descriptor)
  OrgStandardWorkflowPolicy.
  EpistemicDslConvergenceInterface.
  epistemic-dsl-compile-workflow-policy
  epistemic-dsl-workflow-todo-header
  epistemic-org-priority->authority
  epistemic-org-authority->priority
  epistemic-org-timestamp-parts->vt
  epistemic-org-format-timestamp
  epistemic-org-build-planning-pairs
  epistemic-memory-make-descriptor
  epistemic-memory-descriptor->properties)

;; ============================================================================
;; 1. Upstream Org-Mode Baseline Re-Use & Open POO/DSL Workflow Policy
;; ============================================================================

;; Directly re-uses upstream `+org-edit-default-todo-keywords+` / `+org-edit-default-done-keywords+`
;; from `:orgize/languages/org/modules/org-edit/func` (Rule 4d & Rule 8 SSOT; ZERO local keyword lists!).
(.def OrgStandardWorkflowPolicy.
  workflow-name:           'org-standard
  open-keywords:           +org-edit-default-todo-keywords+
  done-keywords:           +org-edit-default-done-keywords+
  disjunctive-support:     '(mitigates)
  conjunctive-support:     '(depends-on after)
  witness-required-defeat: '(resolves))

;; Compile a declarative S-Expr Org-Workflow DSL (zero `eval`, zero hardcoding!)
;; into a native `:clan/poo/object` prototype extending `OrgStandardWorkflowPolicy.` via `.mix`!
(def (epistemic-dsl-compile-workflow-policy (dsl-expr : :t)
                                            base-policy: (base-policy OrgStandardWorkflowPolicy.))
  (if (not (and (pair? dsl-expr) (eq? (car dsl-expr) 'org-workflow)))
    (error "epistemic-dsl-compile-workflow-policy: expected (org-workflow ...)" dsl-expr)
    (let ((wname (.@ base-policy workflow-name))
          (opens (.@ base-policy open-keywords))
          (dones (.@ base-policy done-keywords))
          (disj  (.@ base-policy disjunctive-support))
          (conj  (.@ base-policy conjunctive-support))
          (witd  (.@ base-policy witness-required-defeat)))
      (for-each
        (lambda (clause)
          (when (pair? clause)
            (case (car clause)
              ((name) (when (pair? (cdr clause)) (set! wname (cadr clause))))
              ((open) (set! opens (cdr clause)))
              ((closed done) (set! dones (cdr clause)))
              ((disjunctive-support) (set! disj (cdr clause)))
              ((conjunctive-support) (set! conj (cdr clause)))
              ((witness-required-defeat) (set! witd (cdr clause))))))
        (cdr dsl-expr))
      (.mix (.o workflow-name: wname
                open-keywords: opens
                done-keywords: dones
                disjunctive-support: disj
                conjunctive-support: conj
                witness-required-defeat: witd)
            base-policy))))

;; Render a policy's native Org `#+TODO: <open...> | <done...>` document directive.
(def (epistemic-dsl-workflow-todo-header policy) => :string
  (let ((opens (:- (.@ policy open-keywords) :list))
        (dones (:- (.@ policy done-keywords) :list)))
    (string-append "#+TODO: " (string-join opens " ") " | " (string-join dones " ") "\n")))

;; ============================================================================
;; 2. Native Org Priority Cookie <-> Authority & Planning Timestamp Codec
;; ============================================================================

(def (%non-empty-str? v) => :boolean
  (and (string? v) (fx> (string-length (string-trim v)) 0)))

;; Native Org Priority Cookie <-> Authority Lattice (`Theorem ME-5a`):
;;   `[#A]` -> 3 (verified telemetry / critical)
;;   `[#B]` -> 2 (signed policy / user rectification)
;;   `[#C]` -> 1 (distilled rule / standard entry)
;;   `[#D]` -> 0 (tentative LLM hypothesis / unverified draft)
(def (epistemic-org-priority->authority (prio : :t)) => :fixnum
  (if (not (string? prio))
    0
    (let ((p (string-upcase (string-trim prio))))
      (cond
        ((string=? p "A") 3)
        ((string=? p "B") 2)
        ((string=? p "C") 1)
        (else 0)))))

(def (epistemic-org-authority->priority (auth : :fixnum))
  (cond
    ((fx>= auth 3) "A")
    ((fx= auth 2)  "B")
    ((fx= auth 1)  "C")
    (else "D")))

;; Convert parsed Org timestamp numeric parts `(y m d hh mm)` into exact
;; order-preserving 64-bit fixnum `YYYYMMDDHHMM` (`Theorem ME-5b`).
(def (epistemic-org-timestamp-parts->vt (y : :fixnum) (m : :fixnum) (d : :fixnum)
                                        (hh : :fixnum := 0) (mm : :fixnum := 0)) => :fixnum
  (fx+ (fx* y 100000000)
       (fx+ (fx* m 1000000)
            (fx+ (fx* d 10000)
                 (fx+ (fx* hh 100) mm)))))

(def (%pad2 (n : :fixnum)) => :string
  (if (fx< n 10)
    (string-append "0" (number->string n))
    (number->string n)))

;; Format a `YYYYMMDDHHMM` fixnum into a native Org active (`<...>`) or inactive (`[...]`) timestamp.
(def (epistemic-org-format-timestamp (vt : :fixnum) active?: (active? : :boolean := #t)) => :string
  (let* ((y   (fxquotient vt 100000000))
         (r1  (fxmodulo vt 100000000))
         (m   (fxquotient r1 1000000))
         (r2  (fxmodulo r1 1000000))
         (d   (fxquotient r2 10000))
         (r3  (fxmodulo r2 10000))
         (hh  (fxquotient r3 100))
         (mm  (fxmodulo r3 100))
         (core (string-append (number->string y) "-" (%pad2 m) "-" (%pad2 d)
                              (if (or (fx> hh 0) (fx> mm 0))
                                (string-append " " (%pad2 hh) ":" (%pad2 mm))
                                ""))))
    (if active?
      (string-append "<" core ">")
      (string-append "[" core "]"))))

;; Pack `CLOSED:` / `DEADLINE:` / `SCHEDULED:` onto ONE single Emacs Org-mode planning line
;; so `org-scan-projection-document` parses EVERY planning timestamp natively!
(def (epistemic-org-build-planning-pairs (scheduled : :t) (deadline : :t) (closed : :t)) => :list
  (let ((entries '()))
    (when (%non-empty-str? closed)
      (set! entries (append entries (list (cons "CLOSED" (string-trim closed))))))
    (when (%non-empty-str? deadline)
      (set! entries (append entries (list (cons "DEADLINE" (string-trim deadline))))))
    (when (%non-empty-str? scheduled)
      (set! entries (append entries (list (cons "SCHEDULED" (string-trim scheduled))))))
    (if (null? entries)
      '()
      (let* ((first-pair (car entries))
             (rest-pairs (cdr entries))
             (joined-val
              (let lp ((rs rest-pairs) (acc (cdr first-pair)))
                (if (null? rs)
                  acc
                  (lp (cdr rs)
                      (string-append acc " " (caar rs) ": " (cdar rs)))))))
        (list (cons (car first-pair) joined-val))))))

;; ============================================================================
;; 3. Structured Org Memory Descriptor (Rendered Strictly via CLOS-MOP `orgize`)
;; ============================================================================

(defstruct memory-entry-descriptor
  ((id              : :string)
   (parent-id       : :t)       ;; `#f` or parent `:ID:`
   (title           : :string)
   (memory-kind     : :symbol)
   (todo-keyword    : :t)       ;; `#f` or native Org TODO/DONE keyword string
   (priority        : :t)       ;; `#f` or `"A"` | `"B"` | `"C"` | `"D"`
   (authority       : :fixnum)  ;; 0..3
   (scheduled       : :t)       ;; `#f` or `"<YYYY-MM-DD [HH:MM]>"`
   (deadline        : :t)       ;; `#f` or `"<YYYY-MM-DD [HH:MM]>"`
   (closed          : :t)       ;; `#f` or `"[YYYY-MM-DD [HH:MM]]"`
   (valid-start     : :t)       ;; `#f` or fallback integer
   (valid-end       : :t)       ;; `#f` or fallback integer
   (tx-time         : :t)       ;; `#f` or fallback integer
   (witness-digest  : :t)
   (evidence-id     : :t)
   (rectifies-ids   : :list)
   (mitigates-ids   : :list)
   (resolves-ids    : :list)
   (invalidates-ids : :list)
   (supersedes-ids  : :list)
   (depends-on-ids  : :list)
   (supports-ids    : :list)
   (tags            : :list)
   (facts           : :list)
   (body            : :string))
  transparent: #t
  final: #t)

(def (epistemic-memory-make-descriptor
       (id : :string)
       (title : :string)
       (memory-kind : :symbol)
       (body : :string)
       parent-id:       (parent-id #f)
       todo-keyword:    (todo-keyword "TODO")
       priority:        (priority 'auto)
       authority:       (authority : :fixnum := 2)
       scheduled:       (scheduled #f)
       deadline:        (deadline #f)
       closed:          (closed #f)
       valid-start:     (valid-start #f)
       valid-end:       (valid-end #f)
       tx-time:         (tx-time #f)
       witness-digest:  (witness-digest #f)
       evidence-id:     (evidence-id #f)
       rectifies-ids:   (rectifies-ids : :list := '())
       mitigates-ids:   (mitigates-ids : :list := '())
       resolves-ids:    (resolves-ids : :list := '())
       invalidates-ids: (invalidates-ids : :list := '())
       supersedes-ids:  (supersedes-ids : :list := '())
       depends-on-ids:  (depends-on-ids : :list := '())
       supports-ids:    (supports-ids : :list := '())
       tags:            (tags : :list := '())
       facts:           (facts : :list := '())) => memory-entry-descriptor
  (let* ((eff-prio (if (eq? priority 'auto) (epistemic-org-authority->priority authority) priority))
         (eff-auth (if (and (not (eq? priority 'auto)) (string? priority))
                     (epistemic-org-priority->authority priority)
                     authority)))
    (make-memory-entry-descriptor
      id parent-id title memory-kind todo-keyword eff-prio eff-auth
      scheduled deadline closed valid-start valid-end tx-time
      witness-digest evidence-id
      rectifies-ids mitigates-ids resolves-ids invalidates-ids supersedes-ids
      depends-on-ids supports-ids tags facts body)))

(def (epistemic-memory-descriptor->properties (desc : memory-entry-descriptor)) => :list
  (using (d desc :- memory-entry-descriptor)
    (let ((props (list (cons "ID" d.id)))
          (has-native-plan? (or (%non-empty-str? d.scheduled)
                                (%non-empty-str? d.deadline)
                                (%non-empty-str? d.closed))))
      (def (add-opt! k v)
        (when (%non-empty-str? v)
          (set! props (append props (list (cons k (string-trim v)))))))
      (def (add-list! k xs)
        (when (pair? xs)
          (set! props (append props (list (cons k (string-join xs " ")))))))
      (when (and (not (string? d.priority)) (fx> d.authority 0))
        (set! props (append props (list (cons "AUTHORITY" (number->string d.authority))))))
      (when (and (not has-native-plan?) (fixnum? d.valid-start))
        (set! props (append props (list (cons "VALID_FROM" (number->string d.valid-start))))))
      (when (and (not has-native-plan?) (fixnum? d.valid-end))
        (set! props (append props (list (cons "VALID_TO" (number->string d.valid-end))))))
      (when (and (not has-native-plan?) (fixnum? d.tx-time))
        (set! props (append props (list (cons "TX_TIME" (number->string d.tx-time))))))
      (add-opt!  "WITNESS_DIGEST" d.witness-digest)
      (add-opt!  "EVIDENCE_ID"    d.evidence-id)
      (add-list! "RECTIFIES"      d.rectifies-ids)
      (add-list! "MITIGATES"      d.mitigates-ids)
      (add-list! "RESOLVES"       d.resolves-ids)
      (add-list! "INVALIDATES"    d.invalidates-ids)
      (add-list! "SUPERSEDES"     d.supersedes-ids)
      (add-list! "DEPENDS_ON"     d.depends-on-ids)
      (add-list! "SUPPORTS"       d.supports-ids)
      (when (pair? d.facts)
        (set! props (append props (list (cons "FACT" (string-join d.facts "; "))))))
      props)))

;; ============================================================================
;; 4. Narrow-Waist Convergent DSL Interface (Owned by `Runtime.InferenceContext`)
;; ============================================================================
;; Dispatches thin pure calls downward to `Reasoning.temporal-causality`,
;; `Reasoning.evidence` (`Proto-Ascent-TC` 4-Gate Meta-Compiler), and
;; `Reasoning.evolution` (`EpistemicMemorySelfEvolutionController.`).
(.def EpistemicDslConvergenceInterface.
  feature-name:           'law11-convergent-narrow-waist-dsl-interface
  org-workflow-base:      OrgStandardWorkflowPolicy.
  compile-org-workflow:   epistemic-dsl-compile-workflow-policy
  render-todo-header:     epistemic-dsl-workflow-todo-header
  make-memory-descriptor: epistemic-memory-make-descriptor
  ascent-meta-compiler:   StrictFourGateCompiler.
  create-ascent-registry: create-proto-rule-registry
  admit-ascent-rule!:     epistemic-dsl-admit-ascent-rule!
  evaluate-ascent!:       proto-ascent-evaluate!
  belief-reviser:         EpistemicMemoryBeliefReviser.
  compute-dred-revision:  epistemic-memory-compute-dred-revision
  evolution-controller:   EpistemicMemorySelfEvolutionController.)
