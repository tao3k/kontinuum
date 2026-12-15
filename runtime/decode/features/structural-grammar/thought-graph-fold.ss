;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-fold.ss` (RFC-0004 §3.4 Zero-CST Fold-Graph & Region Plan)
;;;
;;; High-leverage `:gerbil-parser` execution & event-fold extensions for `ThoughtGraphAST`:
;;;   1. `defregion-plan thought-graph-region-plan` (`:gerbil-parser/language-support/interface`
;;;      & `:gerbil-parser/src/runtime/region-scanner`):
;;;      O(1) memoized structural bracket/quote region jumper skipping `{ ... }`,
;;;      `[ ... ]`, `( ... )`, and escaped UTF-8 string payloads `"..."` without
;;;      full LR re-parsing on multi-thousand-token `<think>` evolutions.
;;;   2. Zero-CST Streaming Event Fold-Graph (`:gerbil-parser/language-support/event-fold/program`):
;;;      `project-thought-artifact->fold-graph` and `fold-thought-source->holes` drive
;;;      `make-fold-graph` + `thought-graph-fold-catalog` directly over `ParseArtifact`
;;;      events, reconstructing exact UTF-8 byte-spanned `thought-ast-hole` records via
;;;      `utf8-byte-slice` with ZERO intermediate CST heap tree allocation.
;;;   3. Supervised Concurrent Parser Actor (`:gerbil-parser/execution/actor`):
;;;      `spawn-thought-graph-parser-actor`, `thought-graph-actor-parse`, and
;;;      `stop-thought-graph-parser-actor!` for parallel `M-Cone` wave parsing.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import :std/encoding/json
        (only-in :gerbil-parser/language-support/interface
                 defregion-plan)
        (only-in :gerbil-parser/src/runtime/region-scanner
                 region-plan?
                 prepare-region-source
                 region-source?
                 region-source-pair-end
                 region-source-quote-end)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-ref
                 parse-artifact-events
                 parse-artifact-success?
                 parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/language-support/event-fold/program
                 make-fold-graph
                 fold-graph-start!
                 fold-graph-token!
                 fold-graph-finish!
                 fold-graph-publish!)
        (only-in :gerbil-parser/graph-support/edit
                 utf8-byte-slice)
        (only-in :gerbil-parser/execution/actor
                 spawn-parser-actor
                 parser-actor-parse
                 parser-actor-stop!)
        "packs.ss"
        "thought-graph-ast.ss" :std/sync/atomic)

(export
  thought-graph-region-plan
  prepare-thought-region-source
  thought-region-document-bounds
  scan-thought-clause-regions-fast
  project-thought-artifact->fold-graph
  fold-graph-bundle->thought-holes
  fold-thought-source->holes
  spawn-thought-graph-parser-actor
  thought-graph-actor-parse
  stop-thought-graph-parser-actor! thought-graph-fold-fault-count reset-thought-graph-fold-fault-count!)
(def *thought-graph-fold-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-fold-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-fold-fault-count* (memory-order acquire))) (def (reset-thought-graph-fold-fault-count!) => :void (atomic-fxbox-set! *thought-graph-fold-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-fold-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *thought-graph-fold-fault-count* 1 (memory-order relaxed)) #f)

;; ============================================================================
;; 1. O(1) Memoized Structural Region Plan (`defregion-plan`)
;; ============================================================================

(defregion-plan thought-graph-region-plan
  (stops ";" "," ":" "=")
  (quotes (#\" #t ()))
  (pairs ("{" #\{ #\} 1)
         ("[" #\[ #\] 1)
         ("(" #\( #\) 1))
  (consume-initial-stop #f))

(def (prepare-thought-region-source (source : :string))
  (prepare-region-source thought-graph-region-plan source))

;; Return `(cons open-brace-char-idx close-brace-end-char-idx)` for the outer
;; `thought { ... }` body using memoized `region-source-pair-end` (quote-safe!),
;; or `#f` if unbalanced.
(def (thought-region-document-bounds (source : :string))
  (let* ((n  (string-length source))
         (b0 (let lp ((i 0))
               (cond
                 ((fx>= i n) #f)
                 ((char=? (string-ref source i) #\{) i)
                 (else (lp (fx+ i 1)))))))
    (if (not b0)
      #f
      (with-catch
        %thought-graph-fold-record-fault-false!
        (lambda ()
          (let* ((rs  (prepare-thought-region-source source))
                 (end (region-source-pair-end rs b0)))
            (and (fixnum? end) (fx> end b0) (cons b0 end))))))))

;; Fast O(N) quote-and-pair-aware semicolon clause splitter inside `thought { ... }`
;; powered by `region-source-pair-end` and `region-source-quote-end` (skips `;`,
;; `{`, `}`, `[`, `]`, `(`, `)` embedded inside UTF-8 string payloads `"..."`).
;; Returns list of `(cons char-start char-end)` clause spans.
(def (scan-thought-clause-regions-fast (source : :string)) => :list
  (let ((bounds (thought-region-document-bounds source)))
    (if (not bounds)
      '()
      (let* ((rs       (prepare-thought-region-source source))
             (body-lo  (fx+ (car bounds) 1))
             (body-hi  (fx- (cdr bounds) 1)))
        (:- (let lp ((i body-lo) (segStart #f) (acc '()))
              (if (fx>= i body-hi)
                (reverse acc)
                (let ((ch (string-ref source i)))
                  (cond
                    ((char-whitespace? ch)
                     (lp (fx+ i 1) segStart acc))
                    ((char=? ch #\")
                     (let ((qend (region-source-quote-end rs i #\")))
                       (if (and (fixnum? qend) (fx> qend i))
                         (lp qend (or segStart i) acc)
                         (reverse acc))))
                    ((or (char=? ch #\[) (char=? ch #\() (char=? ch #\{))
                     (let ((pend (region-source-pair-end rs i)))
                       (if (and (fixnum? pend) (fx> pend i))
                         (lp pend (or segStart i) acc)
                         (reverse acc))))
                    ((char=? ch #\;)
                     (let ((s0 (or segStart i))
                           (s1 (fx+ i 1)))
                       (lp s1 #f (cons (cons s0 s1) acc))))
                    (else
                     (lp (fx+ i 1) (or segStart i) acc))))))
            :list)))))

;; ============================================================================
;; 2. Zero-CST Streaming Event Fold-Graph (`make-fold-graph` + `utf8-byte-slice`)
;; ============================================================================

;; Ordinals strictly match `thought-graph-ast-grammar` `'syntax-kinds` (`0 .. 10`):
;;   0=ThoughtDoc, 1=HoleDecl, 2=PendingHole, 3=SolvedHole, 4=CulpritHole, 5=GoalDecl,
;;   6=Whitespace, 7=String, 8=Identifier, 9=Punctuation, 10=Unknown.
(def (%thought-node-kind->ordinal (k : :symbol))
  (case k
    ((ThoughtDoc)  0)
    ((HoleDecl)    1)
    ((PendingHole) 2)
    ((SolvedHole)  3)
    ((CulpritHole) 4)
    ((GoalDecl)    5)
    (else          #f)))

(def (%thought-reserved-keyword? (lex : :string)) => :boolean
  (or (string=? lex "thought")
      (string=? lex "hole")
      (string=? lex "goal")
      (string=? lex "pending")
      (string=? lex "solved")
      (string=? lex "culprit")))

(def (%thought-token-event->ordinal (tk : :symbol) (lex : :string)) => :fixnum
  (case tk
    ((whitespace) 6)
    ((str)        7)
    ;; Route reserved keywords to punctuation ordinal 9 so `HoleDecl` / `GoalDecl`
    ;; `'Identifier` field captures strictly contain `(id dep_1 ... dep_k)`!
    ((identifier) (if (%thought-reserved-keyword? lex) 9 8))
    ((punctuation keyword) 9)
    (else         10)))

;; Replay `ParseArtifact` events directly through `:gerbil-parser`'s `make-fold-graph`
;; without materializing any CST nodes/fields on the heap!
;; Returns `#(source-utf8-u8vector u32-index-rows folded-records-vector)`.
(def (project-thought-artifact->fold-graph (source : :string) artifact)
  (unless (and (parse-artifact-success? artifact)
               (parse-artifact-valid-for-source? artifact source))
    (error "project-thought-artifact->fold-graph: invalid ParseArtifact" source))
  (let* ((u8   (string->utf8 source))
         (gdig (:- (parse-artifact-ref artifact 'grammar-digest) :string))
         (fg   (make-fold-graph u8 gdig thought-graph-fold-catalog #t #f)))
    (for-each
      (lambda (ev)
        (when (and (vector? ev) (fx> (vector-length ev) 0))
          (let ((tag (vector-ref ev 0)))
            (cond
              ((eq? tag 'start-node)
               (let ((ord (%thought-node-kind->ordinal (:- (vector-ref ev 2) :symbol))))
                 (when ord (fold-graph-start! fg ord))))
              ((eq? tag 'token)
               (let* ((tk  (:- (vector-ref ev 2) :symbol))
                      (lex (:- (vector-ref ev 3) :string))
                      (sb  (:- (vector-ref ev 4) :fixnum))
                      (eb  (:- (vector-ref ev 5) :fixnum)))
                 (fold-graph-token! fg (%thought-token-event->ordinal tk lex) sb eb)))
              ((eq? tag 'finish-node)
               (fold-graph-finish! fg))))))
      (parse-artifact-events artifact))
    (let ((pub (fold-graph-publish! fg)))
      (vector u8 (vector-ref pub 0) (vector-ref pub 1) (vector-ref pub 2)))))

(def (%decode-folded-json-str (u8 : :u8vector) (span-pair : :pair)) => :string
  (let* ((sb  (:- (car span-pair) :fixnum))
         (eb  (:- (cdr span-pair) :fixnum))
         (raw (if (fx> eb sb) (utf8-byte-slice u8 sb eb) "")))
    (if (fx>= (string-length raw) 2)
      (:- (with-catch
            (lambda (_e) (atomic-fxbox-fetch-add! *thought-graph-fold-fault-count* 1 (memory-order relaxed)) (substring raw 1 (fx- (string-length raw) 1)))
            (lambda ()
              (let ((v (read-json (open-input-string raw))))
                (if (string? v) (:- v :string) ""))))
          :string)
      "")))

(def (%extract-group-0-syms (u8 : :u8vector) (fields : :list)) => :list
  (:- (let lp ((xs fields) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let ((fld (car xs)))
            (if (and (pair? fld) (fx= (:- (car fld) :fixnum) 0) (pair? (cdr fld)))
              (let* ((sp  (cadr fld))
                     (sb  (:- (car sp) :fixnum))
                     (eb  (:- (cdr sp) :fixnum))
                     (sym (if (fx> eb sb)
                            (string->symbol (utf8-byte-slice u8 sb eb))
                            'unknown)))
                (lp (cdr xs) (cons sym acc)))
              (lp (cdr xs) acc)))))
      :list))

;; Reconstruct `(values holes goal-id goal-deps)` directly from `fold-graph-publish!`
;; output `#(source-bytes index-meta-0 index-meta-1 records-vec)` with ZERO CST node traversal.
(def (fold-graph-bundle->thought-holes fold-bundle (meta-holes : :list := '()))
  (let* ((u8        (:- (vector-ref fold-bundle 0) :u8vector))
         (recs      (:- (vector-ref fold-bundle 3) :vector))
         (n         (vector-length recs))
         (meta-tbl  (let ((ht (make-hash-table-eq)))
                      (for-each
                        (lambda (mh)
                          (when (thought-ast-hole? mh)
                            (hash-put! ht (thought-ast-hole-id (:- mh thought-ast-hole)) mh)))
                        meta-holes)
                      ht))
         ;; Pass 1: collect child state records `(PendingHole=2, SolvedHole=3, CulpritHole=4)` keyed by parent HoleDecl index
         (state-tbl (make-hash-table-eq)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((r    (:- (vector-ref recs i) :vector))
             (kord (:- (vector-ref r 0) :fixnum))
             (pidx (vector-ref r 1))
             (flds (:- (vector-ref r 5) :list)))
        (when (and (fixnum? pidx) (or (fx= kord 2) (fx= kord 3) (fx= kord 4)))
          (let* ((sp-opt (and (pair? flds) (pair? (car flds)) (pair? (cdar flds)) (cadar flds)))
                 (pay    (if sp-opt (%decode-folded-json-str u8 sp-opt) ""))
                 (st     (cond ((fx= kord 3) 'solved)
                               ((fx= kord 4) 'culprit)
                               (else         'pending))))
            (hash-put! state-tbl pidx (cons st pay))))))
    ;; Pass 2: materialize `thought-ast-hole` list + `(goal-id, goal-deps)` in source order
    (let lp ((i 0) (holes-acc '()) (goal-id 'goal) (goal-deps '()))
      (if (fx>= i n)
        (values (reverse holes-acc) goal-id goal-deps)
        (let* ((r    (:- (vector-ref recs i) :vector))
               (kord (:- (vector-ref r 0) :fixnum))
               (sb   (:- (vector-ref r 2) :fixnum))
               (eb   (:- (vector-ref r 3) :fixnum))
               (flds (:- (vector-ref r 5) :list)))
          (cond
            ((fx= kord 1)
             (let* ((syms  (%extract-group-0-syms u8 flds))
                    (hid   (if (pair? syms) (car syms) 'unknown))
                    (deps  (if (pair? syms) (cdr syms) '()))
                    (st-p  (or (hash-get state-tbl i) (cons 'pending "")))
                    (prev  (hash-get meta-tbl hid))
                    (cmask (if prev (thought-ast-hole-cone-mask (:- prev thought-ast-hole)) 0))
                    (irrev (if prev (thought-ast-hole-effect-irreversible? (:- prev thought-ast-hole)) #f))
                    (h     (make-thought-ast-hole
                             hid deps cmask irrev sb eb
                             (:- (car st-p) :symbol) (:- (cdr st-p) :string))))
               (lp (fx+ i 1) (cons h holes-acc) goal-id goal-deps)))
            ((fx= kord 5)
             (let* ((gsyms (%extract-group-0-syms u8 flds))
                    (gid   (if (pair? gsyms) (car gsyms) 'goal))
                    (gdeps (if (pair? gsyms) (cdr gsyms) '())))
               (lp (fx+ i 1) holes-acc gid gdeps)))
            (else
             (lp (fx+ i 1) holes-acc goal-id goal-deps))))))))

;; End-to-end zero-CST parse + fold-graph projection returning `(values holes goal-id goal-deps fold-bundle)`.
(def (fold-thought-source->holes (source : :string) (meta-holes : :list := '()))
  (let* ((art    (parse-thought-graph source))
         (bundle (project-thought-artifact->fold-graph source art)))
    (let-values (((holes gid gdeps) (fold-graph-bundle->thought-holes bundle meta-holes)))
      (values holes gid gdeps bundle))))

;; ============================================================================
;; 3. Supervised Concurrent Parser Actor (`:gerbil-parser/execution/actor`)
;; ============================================================================

(def (spawn-thought-graph-parser-actor)
  (spawn-parser-actor thought-graph-ast-parser))

(def (thought-graph-actor-parse actor-ref (source : :string) (timeout-s 5.0))
  (parser-actor-parse actor-ref source timeout-s))

(def (stop-thought-graph-parser-actor! actor-ref (timeout-s 5.0))
  (parser-actor-stop! actor-ref timeout-s))
