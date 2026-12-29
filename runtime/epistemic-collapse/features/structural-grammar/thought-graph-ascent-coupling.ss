;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-ascent-coupling.ss` (RFC-0004 §3.4 <-> §2.3 Closed Loop)
;;;
;;; Algebraic Closed-Loop Bridge uniting `:gerbil-parser` `ThoughtGraphAST`
;;; (`fold-thought-source->holes`, `select-thought-culprit-descendants`,
;;; `apply-span-edits/verified`, `repair-thought-ast-culprit-r0`) with
;;; `:gerbil-ascent` Axiom III+ 60-Bit Conformal Risk Semiring
;;; (`ascent-pack-provenance-60`, `ascent-deduce-conformal-think-state`,
;;; `ascent-think-stream`):
;;;   1. Zero-Regex Fold-Graph -> 60-Bit Conformal Fact Projection:
;;;      Converts `SolvedHole` records directly into epoch-fenced `(s p o prov60)`
;;;      tuples (`prov60 < 2^60` unboxed Gambit fixnum, `cut-pos = hole.byte-start`,
;;;      `0.00 B/op`, `'dfa-constrained` certified mode, zero prose regex).
;;;   2. Exact Culprit Localization & Multi-Hop Transitive Causal-Cone Invalidation:
;;;      Maps `ASCENT`'s maximal-risk `UNSAT` `culprit-cut-pos` back to the exact
;;;      offending `HoleDecl` `G_{j*}`, uses `select-thought-culprit-descendants`
;;;      (`graph-query-select 'descendant-of`) to reset `Cone+(G_{j*})` to `'pending`
;;;      while preserving causally-orthogonal prefix & suffix `solved` lemmas!
;;;   3. Epoch-Fenced CEGAR Step + Unified Irreversible Floor + Bi-Directional `R0`:
;;;      Enforces `culprit.byte-start >= unified-rewind-floor` and
;;;      `(not culprit.effect-irreversible?)`, applies verified UTF-8 multi-edit
;;;      `apply-span-edits/verified`, bumps `lineage-epoch` (`Defect M6` stale-fact
;;;      fence), and emits a 6-Guard `thought-ast-r0-splice-plan`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import (only-in :clan/poo/object .@)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/graph-support/edit
                 span-edit-replace
                 span-edits-normalize
                 apply-span-edits/verified
                 span-edit-result?)
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        "packs.ss"
        "types.ss"
        "registry.ss"
        "engine.ss"
        "grammar-frontends.ss"
        "thought-graph-ast.ss"
        "thought-graph-fold.ss" :std/sync/atomic)

(export
  (struct-out thought-hole-risk-profile)
  (struct-out thought-ascent-cegar-outcome)
  parse-thought-lemma-triple
  thought-holes->conformal-facts
  fold-thought-source->conformal-facts
  locate-culprit-thought-hole-by-cut
  apply-thought-culprit-cone-invalidation/verified
  execute-thought-graph-ascent-cegar-step! thought-graph-ascent-coupling-fault-count reset-thought-graph-ascent-coupling-fault-count!)
(def *thought-graph-ascent-coupling-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-ascent-coupling-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-ascent-coupling-fault-count* (memory-order acquire))) (def (reset-thought-graph-ascent-coupling-fault-count!) => :void (atomic-fxbox-set! *thought-graph-ascent-coupling-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-ascent-coupling-record-fault! _e) (atomic-fxbox-fetch-add! *thought-graph-ascent-coupling-fault-count* 1 (memory-order relaxed)) (void))

;; Optional per-hole conformal calibration metadata (`p-hat`, `eps-ece`, `mahal-x100`).
(defstruct thought-hole-risk-profile
  ((hole-id    : :symbol)
   (p-hat      : :real)
   (eps-ece    : :real)
   (mahal-x100 : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-hole-risk-profile)

;; Complete closed-loop outcome of one `ThoughtGraphAST <-> ASCENT` evaluation/CEGAR wave.
(defstruct thought-ascent-cegar-outcome
  ((action                     : :symbol)
   (verdict                    : ascent-think-verdict)
   (conformal-report           : ascent-conformal-report)
   (culprit-id                 : :symbol)
   (invalidated-descendant-ids : :list)
   (preserved-orthogonal-ids   : :list)
   (new-lineage-epoch          : :fixnum)
   r0-splice-plan
   (repaired-source            : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-ascent-cegar-outcome)

;; ============================================================================
;; 1. Zero-Regex Structured Lemma Triple Parser & 60-Bit Conformal Projection
;; ============================================================================

(def (%trim-ws (s : :string)) => :string
  (let* ((n (string-length s))
         (a (let lp ((i 0))
              (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (b (let lp ((i n))
              (if (and (fx> i a) (char-whitespace? (string-ref s (fx- i 1)))) (lp (fx- i 1)) i))))
    (substring s a b)))

(def (%split-by-char (s : :string) (sep : :char)) => :list
  (let ((n (string-length s)))
    (:- (let lp ((i 0) (seg 0) (acc '()))
          (cond
            ((fx>= i n)
             (reverse (cons (%trim-ws (substring s seg n)) acc)))
            ((char=? (string-ref s i) sep)
             (lp (fx+ i 1) (fx+ i 1) (cons (%trim-ws (substring s seg i)) acc)))
            (else
             (lp (fx+ i 1) seg acc))))
        :list)))

;; Parse a solved hole's structured lemma payload `"subj:pred:obj"` (or `"pred:obj"`
;; defaulting `subj = hole-id`, or atomic `"lemma"` -> `(hole-id 'entails lemma)`)
;; deterministically with ZERO regex or prose scanning.
(def (parse-thought-lemma-triple (hole-id : :symbol) (payload : :string)) => :list
  (let* ((clean (%trim-ws payload))
         (parts (filter (lambda (p) (fx> (string-length p) 0))
                        (%split-by-char clean #\:))))
    (cond
      ((fx>= (length parts) 3)
       (list (string->symbol (car parts))
             (string->symbol (cadr parts))
             (string->symbol (caddr parts))))
      ((fx= (length parts) 2)
       (list hole-id
             (string->symbol (car parts))
             (string->symbol (cadr parts))))
      ((fx= (length parts) 1)
       (list hole-id 'entails (string->symbol (car parts))))
      (else
       (list hole-id 'entails 'empty)))))

;; Lower all `'solved` `thought-ast-hole` records into unboxed 60-bit conformal
;; fact tuples `(list subj pred obj prov60)` (`prov60 < 2^60` Gambit fixnum!),
;; anchoring each hypothesis's `cut-pos` to its exact UTF-8 `byte-start`.
;; Holes in `'pending` or `'culprit` state are strictly excluded from positive support.
(def (thought-holes->conformal-facts (holes : :list)
                                     lineage-epoch: (lineage-epoch : :fixnum := 1)
                                     risk-profiles: (risk-profiles : :list := '())
                                     default-risk-milli: (default-risk-milli : :integer := 15))
  => :list
  (let ((prof-tbl (let ((ht (make-hash-table-eq)))
                    (for-each
                      (lambda (rp)
                        (when (thought-hole-risk-profile? rp)
                          (hash-put! ht (thought-hole-risk-profile-hole-id (:- rp thought-hole-risk-profile)) rp)))
                      risk-profiles)
                    ht)))
    (:- (let lp ((xs holes) (acc '()))
          (if (null? xs)
            (reverse acc)
            (using (h (:- (car xs) thought-ast-hole) :- thought-ast-hole)
              (if (not (eq? h.status 'solved))
                (lp (cdr xs) acc)
                (let* ((triple (parse-thought-lemma-triple h.id h.payload))
                       (prof   (hash-get prof-tbl h.id))
                       (rmilli (if prof
                                 (using (p (:- prof thought-hole-risk-profile) :- thought-hole-risk-profile)
                                   (ascent-conformal-lcb-risk-milli p.p-hat p.eps-ece p.mahal-x100))
                                 default-risk-milli))
                       (prov60 (ascent-pack-provenance-60 lineage-epoch h.byte-start rmilli)))
                  (lp (cdr xs)
                      (cons (list (car triple) (cadr triple) (caddr triple) prov60) acc)))))))
        :list)))

;; Zero-CST `fold-graph` fast path: parses `source` through `fold-thought-source->holes`
;; (zero CST heap nodes) and emits `(values conformal-facts holes goal-id goal-deps)`.
(def (fold-thought-source->conformal-facts (source : :string)
                                           meta-holes:    (meta-holes : :list := '())
                                           lineage-epoch: (lineage-epoch : :fixnum := 1)
                                           risk-profiles: (risk-profiles : :list := '())
                                           default-risk-milli: (default-risk-milli : :integer := 15))
  (let-values (((holes gid gdeps _bundle) (fold-thought-source->holes source meta-holes)))
    (values (thought-holes->conformal-facts
              holes
              lineage-epoch: lineage-epoch
              risk-profiles: risk-profiles
              default-risk-milli: default-risk-milli)
            holes gid gdeps)))

;; ============================================================================
;; 2. Culprit Localization & Multi-Hop Transitive Causal-Cone Invalidation
;; ============================================================================

;; Map `ASCENT`'s maximal-risk `UNSAT` `culprit-cut-pos` (`0..65535`) back to the
;; exact offending `thought-ast-hole` whose UTF-8 `[byte-start, byte-end)` contains
;; or starts at `culprit-cut-pos`.
(def (locate-culprit-thought-hole-by-cut (holes : :list) (culprit-cut-pos : :fixnum))
  (or (let exact ((xs holes))
        (cond
          ((null? xs) #f)
          ((fx= (thought-ast-hole-byte-start (:- (car xs) thought-ast-hole)) culprit-cut-pos)
           (car xs))
          (else (exact (cdr xs)))))
      (let containing ((xs holes))
        (cond
          ((null? xs) #f)
          (else
           (using (h (:- (car xs) thought-ast-hole) :- thought-ast-hole)
             (if (and (fx<= h.byte-start culprit-cut-pos) (fx< culprit-cut-pos h.byte-end))
               h
               (containing (cdr xs)))))))))

;; Atomically rewrite `culprit` to `cegar-replacement` AND reset all multi-hop
;; transitive `'solved` descendants in `Cone+(culprit)` (`select-thought-culprit-descendants`)
;; back to `'pending` in one verified UTF-8 `apply-span-edits/verified` transaction!
;; Returns `(values ok? repaired-src descendant-ids preserved-solved-ids culprit-rep-str)`.
(def (apply-thought-culprit-cone-invalidation/verified
       (prev-source : :string)
       (holes : :list)
       (culprit : thought-ast-hole)
       cegar-replacement
       (policy ThoughtGraphUnparserPolicy.))
  (using (c culprit :- thought-ast-hole)
    (let* ((desc-holes (select-thought-culprit-descendants holes c.id 'solved))
           (desc-ids   (map (lambda (d) (thought-ast-hole-id (:- d thought-ast-hole))) desc-holes))
           (preserved  (let lp ((xs holes) (acc '()))
                         (if (null? xs)
                           (reverse acc)
                           (using (h (:- (car xs) thought-ast-hole) :- thought-ast-hole)
                             (if (and (eq? h.status 'solved)
                                      (not (eq? h.id c.id))
                                      (not (memq h.id desc-ids)))
                               (lp (cdr xs) (cons h.id acc))
                               (lp (cdr xs) acc))))))
           (c-rep-hole (if (thought-ast-hole? cegar-replacement)
                         (:- cegar-replacement thought-ast-hole)
                         (make-thought-ast-hole
                           c.id c.deps c.cone-mask c.effect-irreversible?
                           c.byte-start c.byte-end 'culprit (:- cegar-replacement :string))))
           (c-rep-str  (format-thought-ast-hole-clause c-rep-hole policy))
           (raw-edits
             (cons (span-edit-replace c.byte-start c.byte-end c-rep-str
                                      label: (symbol->string c.id))
                   (map (lambda (dh)
                          (using (d (:- dh thought-ast-hole) :- thought-ast-hole)
                            (let ((p-hole (make-thought-ast-hole
                                            d.id d.deps d.cone-mask d.effect-irreversible?
                                            d.byte-start d.byte-end 'pending "")))
                              (span-edit-replace
                                d.byte-start d.byte-end
                                (format-thought-ast-hole-clause p-hole policy)
                                label: (symbol->string d.id)))))
                        desc-holes)))
           (total-u8 (u8vector-length (string->utf8 prev-source))))
      (with-catch
        (lambda (_e) (%thought-graph-ascent-coupling-record-fault! _e) (values #f prev-source desc-ids preserved c-rep-str))
        (lambda ()
          (let* ((norm-eds (span-edits-normalize total-u8 raw-edits))
                 (res      (apply-span-edits/verified
                             prev-source norm-eds
                             (lambda (next-src)
                               (let ((art (parse-thought-graph next-src)))
                                 (unless (and (parse-artifact-success? art)
                                              (parse-artifact-valid-for-source? art next-src))
                                   (error "Culprit-cone SpanEdit failed parse check" next-src))
                                 art)))))
            (if (and (span-edit-result? res) (.@ res verified?))
              (values #t (:- (.@ res source) :string) desc-ids preserved c-rep-str)
              (values #f prev-source desc-ids preserved c-rep-str))))))))

;; ============================================================================
;; 3. End-to-End `ThoughtGraphAST <-> ASCENT` Conformal Deduction & CEGAR Step
;; ============================================================================

(def (execute-thought-graph-ascent-cegar-step!
       (source : :string)
       (spec : ascent-think-spec)
       meta-holes:           (meta-holes : :list := '())
       risk-profiles:        (risk-profiles : :list := '())
       default-risk-milli:   (default-risk-milli : :integer := 15)
       req-id:               (req-id-opt #f)
       lineage-epoch:        (lineage-epoch : :fixnum := 1)
       unified-floor-byte:   (unified-floor-byte : :fixnum := 0)
       rewinds-used:         (rewinds-used : :fixnum := 0)
       max-rewinds:          (max-rewinds : :fixnum := 3)
       est-remaining:        (est-remaining : :fixnum := 256)
       inject-cost:          (inject-cost : :fixnum := 4)
       answer-overhead:      (answer-overhead : :fixnum := 8)
       tau-cert-milli:       (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       completeness-witness?: (completeness-witness? : :boolean := #t)
       cegar-replacement-fn: (cegar-replacement-fn
                               (lambda (culprit _conflicts)
                                 (string-append
                                   "refuted:"
                                   (thought-ast-hole-payload (:- culprit thought-ast-hole)))))
       pinned-snapshot:      (pinned-snapshot #f)
       bpe-codec:            (bpe-codec #f)
       overlay:              (overlay #f)
       cone-id:              (cone-id : :string := "thought-ast-cone"))
  => thought-ascent-cegar-outcome
  (let* ((eff-floor (if (and (string? req-id-opt) (lookup-req-ascent-think-stream req-id-opt))
                      (fxmax unified-floor-byte (ascent-think-unified-rewind-floor req-id-opt))
                      unified-floor-byte)))
    (let-values (((cfacts holes _gid _gdeps)
                  (fold-thought-source->conformal-facts
                    source
                    meta-holes: meta-holes
                    lineage-epoch: lineage-epoch
                    risk-profiles: risk-profiles
                    default-risk-milli: default-risk-milli)))
      (let-values (((vd rep)
                    (ascent-deduce-conformal-think-state
                      spec cfacts 'dfa-constrained
                      est-remaining inject-cost answer-overhead
                      lineage-epoch: lineage-epoch
                      tau-cert-milli: tau-cert-milli
                      completeness-witness?: completeness-witness?
                      rewinds-used: rewinds-used
                      max-rewinds: max-rewinds)))
        (using ((v vd :- ascent-think-verdict)
                (r rep :- ascent-conformal-report))
          (cond
            ;; 1. Goal entailed & conformal risk certified -> collapse `<think>` immediately!
            ((eq? v.action 'short-circuit-think)
             (let ((solved-ids (map (lambda (h) (thought-ast-hole-id (:- h thought-ast-hole)))
                                    (select-thought-holes-by-status holes 'solved))))
               (make-thought-ascent-cegar-outcome
                 'short-circuit-think vd rep 'none '() solved-ids lineage-epoch #f source)))

            ;; 2. Conformal contradiction (`UNSAT`) -> Culprit-Cone Invalidation + Epoch Bump + Bi-Directional `R0`
            ((eq? v.action 'early-rewind-contradiction)
             (let ((culprit (locate-culprit-thought-hole-by-cut holes r.culprit-cut-pos)))
               (if (not culprit)
                 (make-thought-ascent-cegar-outcome
                   'culprit-unmapped-fail-closed vd rep 'none '() '() lineage-epoch #f source)
                 (using (c (:- culprit thought-ast-hole) :- thought-ast-hole)
                   (if (or c.effect-irreversible?
                           (fx< c.byte-start eff-floor)
                           (and (string? req-id-opt)
                                (lookup-req-ascent-think-stream req-id-opt)
                                (not (eq? (ascent-think-request-rewind! req-id-opt c.byte-start)
                                          'rewind-admitted))))
                     (make-thought-ascent-cegar-outcome
                       'floor-or-irreversible-blocked vd rep c.id '() '() lineage-epoch #f source)
                     (let ((rep-spec (cegar-replacement-fn c r.conflicts)))
                       (let-values (((inv-ok? next-src desc-ids pres-ids c-rep-str)
                                     (apply-thought-culprit-cone-invalidation/verified
                                       source holes c rep-spec)))
                         (if (not inv-ok?)
                           (make-thought-ascent-cegar-outcome
                             'span-edit-failed-closed vd rep c.id desc-ids pres-ids lineage-epoch #f source)
                           (let* ((next-ep
                                    (if (and (string? req-id-opt) (lookup-req-ascent-think-stream req-id-opt))
                                      (ascent-think-bump-lineage-epoch! req-id-opt)
                                      (let ((e1 (bitwise-and (fx+ lineage-epoch 1) #xFFF)))
                                        (if (fx= e1 0) 1 e1))))
                                  ;; Suffix holes eligible for `R0`: solved holes strictly after culprit & outside `desc-ids`
                                  (sfx-orth-holes
                                    (filter
                                      (lambda (x)
                                        (using (h (:- x thought-ast-hole) :- thought-ast-hole)
                                          (and (fx>= h.byte-start c.byte-end)
                                               (eq? h.status 'solved)
                                               (not (memq h.id desc-ids)))))
                                      holes))
                                  (r0-plan
                                    (and (null? desc-ids)
                                         (grammar-turn-snapshot? pinned-snapshot)
                                         (BpeCodecIface? bpe-codec)
                                         (AspMarlinSnapshotIface? overlay)
                                         (repair-thought-ast-culprit-r0
                                           thought-graph-ast-parser source c c-rep-str
                                           sfx-orth-holes pinned-snapshot bpe-codec overlay cone-id
                                           all-holes: holes))))
                             (make-thought-ascent-cegar-outcome
                               'cegar-culprit-repaired vd rep c.id desc-ids pres-ids
                               next-ep r0-plan next-src))))))))))

            ;; 3. All other verdicts (`'continue`, `'conformal-risk-exceeded`, `'rewind-budget-exhausted`, etc.)
            (else
             (let ((solved-ids (map (lambda (h) (thought-ast-hole-id (:- h thought-ast-hole)))
                                    (select-thought-holes-by-status holes 'solved))))
               (make-thought-ascent-cegar-outcome
                 v.action vd rep 'none '() solved-ids lineage-epoch #f source)))))))))
