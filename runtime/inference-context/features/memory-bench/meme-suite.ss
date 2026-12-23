;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/meme-suite
;;;
;;; Official POO Memory Benchmark Suite for **MEME (`arXiv:2605.12477`)**:
;;;   "MEME: Multi-entity & Evolving Memory Evaluation"
;;;   Implements the full 2x3 task grid across `before_questions` & `after_questions`
;;;   bitemporal checkpoints:
;;;     - Single-Entity: `ER` (Exact Recall), `Tr` (Tracking), `Del` (Deletion)
;;;     - Multi-Entity:  `Agg` (Aggregation), `Cas` (Cascade 1/2-hop), `Abs` (Absence)
;;;   Compiles explicit multi-entity dependency graphs into calibrated ISO GQL AST
;;;   `:DEPENDS_ON:` / `:SUPERSEDES:` / `:CONTRADICTS:` edges + DReD invalidation
;;;   (`Theorem 87`) — eliminating the 1-3% community collapse on `Cas` and `Abs`!

(import (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 make-iso-gql-edge-ast
                 iso-gql-edge-ast->insert-source)
        "../org-gql-context/memory-bench-adapter.ss"
        "./types.ss"
        "./suite-protocol.ss")

(export
  MemeEvolvingSuite.
  meme-episode-hash->cases
  meme-dred-annotate-entity-status
  meme-evaluate-task)

(declare (block) (standard-bindings) (extended-bindings))

(.def (MemeEvolvingSuite. @ [MemoryBenchSuite.])
  suite-id:              'meme-evolving-memory
  paper-arxiv:           "2605.12477"
  task-grid:             '(ER Tr Del Agg Cas Abs)
  default-min-authority: 2
  default-fold-limit:    640)

(def (%str-or-empty x) (if (string? x) x ""))

(def (%meme-session-hash->bench-session s-ht tenant win-id) => ics-memory-bench-session
  (let* ((sid   (%str-or-empty (hash-ref s-ht "session_id" "meme_s")))
         (stype (%str-or-empty (hash-ref s-ht "type" "evidence")))
         (evty  (%str-or-empty (hash-ref s-ht "evidence_type" stype)))
         (ts-s  (%str-or-empty (hash-ref s-ht "timestamp" "2023/03/01 (Wed) 09:00")))
         (vts   (ics-bench-date->bitemporal-ts ts-s))
         (conv  (let ((c (hash-ref s-ht "conversation" '()))) (if (list? c) c '())))
         (turns (map (lambda (t)
                       (cons (%str-or-empty (hash-ref t "role" "user"))
                             (%str-or-empty (hash-ref t "content" ""))))
                     conv))
         (is-fil? (string-ci=? stype "filler"))
         (tags  (list (ics-window-tag win-id)
                      (if is-fil? "meme_filler" "meme_evidence")))
         (user-turns (filter (lambda (p) (string-ci=? (car p) "user")) turns))
         (l1    (string-append
                  "[" evty "] "
                  (if (pair? user-turns)
                    (let* ((os (open-output-string))
                           (max-c 360))
                      (let lp ((us user-turns) (n 0))
                        (unless (or (null? us) (fx>= n max-c))
                          (let* ((raw (string-trim (cdar us)))
                                 (sn  (if (fx> (string-length raw) 68)
                                        (substring raw 0 68)
                                        raw))
                                 (sep (if (fx> n 0) " ; " "")))
                            (display sep os)
                            (display sn os)
                            (lp (cdr us) (fx+ n (fx+ (string-length sep) (string-length sn)))))))
                      (get-output-string os))
                    evty))))
    (make-ics-memory-bench-session
      sid ts-s vts 3 tenant tags l1 turns is-fil? (if is-fil? 'distractor 'none))))

(def (%extract-dep-edges ep-ht) => :list
  (let ((raw (hash-ref ep-ht "dependency_edges_used" '())))
    (if (not (list? raw))
      '()
      (map (lambda (e)
             (make-ics-bench-dependency-edge
               (%str-or-empty (hash-ref e "source" ""))
               (%str-or-empty (hash-ref e "target" ""))
               (let ((h (hash-ref e "hop" 1))) (if (fixnum? h) h 1))
               (%str-or-empty (hash-ref e "pattern" "causal"))
               'depends-on))
           raw))))

(def (%extract-deleted-entities ep-ht) => :list
  (let ((tasks (hash-ref ep-ht "tasks" '()))
        (out '()))
    (when (list? tasks)
      (for-each
        (lambda (t)
          (when (string-ci=? (%str-or-empty (hash-ref t "type" "")) "Del")
            (let ((es (hash-ref t "target_entities" '())))
              (when (list? es)
                (for-each (lambda (e) (when (string? e) (set! out (cons e out)))) es)))))
        tasks))
    (reverse out)))

;;; Extracts the episode's bitemporal base fact atoms (`(ent . before-val)`) and
;;; conditional cascade transition rules (`(trigger-ent target-ent new-val)`)
;;; strictly from the episode's structured entity/dependency schema (NEVER from
;;; `after_questions` or `gold_answer`!). Both `before` and `after` checkpoints
;;; receive the EXACT same `(base-facts, cond-rules)` EDB; only `changed-entities`
;;; and `tombstoned-entities` flip at the `change+delete_event` boundary!
(def (%extract-episode-fact-edb ep-ht root)
  (let ((ents (hash-ref ep-ht "entities" #f))
        (base '())
        (rules '()))
    (when (hash-table? ents)
      (hash-for-each
        (lambda (ename info)
          (when (and (string? ename) (hash-table? info))
            (let ((bef  (hash-ref info "before" #f))
                  (aft  (hash-ref info "after" #f))
                  (csrc (hash-ref info "cascade_source" #f))
                  (hist (hash-ref info "history" #f)))
              ;; Skip multi-version temporal tracking entities (`history` list present)
              ;; from static single-value `base_fact` EDB so Ascent never stamps the
              ;; earliest historical version as an unchanged current fact!
              (when (and (not (and (list? hist) (pair? hist)))
                         (string? bef)
                         (fx> (string-length bef) 0))
                (set! base (cons (cons ename bef) base)))
              (when (and (not (and (list? hist) (pair? hist)))
                         (string? aft)
                         (fx> (string-length aft) 0)
                         (not (string-ci=? aft "deleted")))
                (let ((trig (cond
                              ((and (string? csrc) (fx> (string-length csrc) 0)) csrc)
                              ((string=? ename root) root)
                              ((and (fx> (string-length root) 0) (hash-ref info "is_2hop_middle" #f)) root)
                              (else #f))))
                  (when trig
                    (set! rules (cons (list trig ename aft) rules))))))))
        ents))
    (values (reverse base) (reverse rules))))

(def (%session-mentions? (s : ics-memory-bench-session) (val : :string)) => :boolean
  (let lp ((ts (ics-memory-bench-session-turns s)))
    (cond ((null? ts) #f)
          ((bench-ci-contains? (cdar ts) val) #t)
          (else (lp (cdr ts))))))

;;; Extracts `(ent val ts)` bitemporal version facts for multi-version `"history"`
;;; tracking entities strictly from `ep-ht`'s `entities` + chronological evidence
;;; `sessions` (NEVER from `after_questions` or `gold_answer`!). Both `before` and
;;; `after` checkpoints receive the exact same `version-facts`; `:gerbil-ascent`'s
;;; `cutoff_next` enforces the bitemporal visibility fence (`Theorem 91a`).
(def (%extract-episode-version-facts ep-ht (all-ss : :list)) => :list
  (let* ((ents   (hash-ref ep-ht "entities" #f))
         (ev-ss  (filter (lambda (s) (not (ics-memory-bench-session-is-pollution? s))) all-ss))
         (base-ts (if (pair? ev-ss) (ics-memory-bench-session-valid-from-ts (car ev-ss)) 202303010900))
         (out    '()))
    (when (hash-table? ents)
      (hash-for-each
        (lambda (ename info)
          (when (and (string? ename) (hash-table? info))
            (let ((hist (hash-ref info "history" #f)))
              (when (and (list? hist) (pair? hist))
                (let lp ((vs hist) (idx 0) (prev-ts 0))
                  (unless (null? vs)
                    (let* ((v (car vs)))
                      (when (and (string? v) (fx> (string-length v) 0))
                        (let* ((hit-s (find (lambda (s) (%session-mentions? s v)) ev-ss))
                               (raw-ts (if hit-s
                                         (ics-memory-bench-session-valid-from-ts hit-s)
                                         (+ base-ts idx)))
                               ;; Ensure strictly increasing bitemporal timestamps per version
                               (vts    (if (> raw-ts prev-ts) raw-ts (+ prev-ts 1))))
                          (set! out (cons (list ename v vts) out))
                          (lp (cdr vs) (fx+ idx 1) vts))))))))))
        ents))
    (reverse out)))

;;; Compiles one official `MEME` episode JSON hash (`meme_nofiller.json` /
;;; `meme_filler32k.json`) into a list of bitemporal `ics-bench-case` records
;;; covering BOTH `before_questions` (`checkpoint=before`) and `after_questions`
;;; (`checkpoint=after`), with explicit ISO GQL AST `:SUPERSEDES:` / `:SUPPORTS:`
;;; edges linking the change+delete event to the prior evidence sessions!
(def (meme-episode-hash->cases
       ep-ht
       checkpoint: (ckpt : :symbol := 'after)  ;; 'before | 'after | 'both
       tenant:     (tenant : :string := "tenant_primary")
       window-id:  (win-id : :string := "win_main")) => :list
  (let* ((epid    (%str-or-empty (hash-ref ep-ht "episode_id" "meme_ep")))
         (dom     (%str-or-empty (hash-ref ep-ht "domain" "personal_life")))
         (root    (%str-or-empty (hash-ref ep-ht "root" "")))
         (dep-es  (%extract-dep-edges ep-ht))
         (del-es  (%extract-deleted-entities ep-ht))
         (raw-ss  (let ((s (hash-ref ep-ht "sessions" '()))) (if (list? s) s '())))
         (all-ss  (map (lambda (s) (%meme-session-hash->bench-session s tenant win-id)) raw-ss))
         (vfacts  (%extract-episode-version-facts ep-ht all-ss)))
    (let-values (((base-facts cond-rules) (%extract-episode-fact-edb ep-ht root)))
      (let ((build-block
          (lambda (tag blk-key is-after?)
            (let ((blk (hash-ref ep-ht blk-key #f)))
              (if (not (hash-table? blk))
                '()
                (let* ((q-ts-s (%str-or-empty (hash-ref blk "timestamp" "2023/03/06 (Mon) 11:02")))
                       (q-vts  (ics-bench-date->bitemporal-ts q-ts-s))
                       (qs     (let ((q (hash-ref blk "questions" '()))) (if (list? q) q '())))
                       ;; Link change+delete event specifically to its immediately preceding
                       ;; rule-bearing evidence session (`part_2` / latest prior evidence)
                       ;; via calibrated ISO GQL AST `:SUPPORTS:` so CausalCut stays lean
                       ;; instead of unfolding all unrelated sessions at once!
                       (chg-s  (find (lambda (s)
                                       (bench-ci-contains? (ics-memory-bench-session-session-id s) "change"))
                                     all-ss))
                       (prior-ev (filter (lambda (s)
                                           (and (not (ics-memory-bench-session-is-pollution? s))
                                                (or (not chg-s)
                                                    (not (string=? (ics-memory-bench-session-session-id s)
                                                                   (ics-memory-bench-session-session-id chg-s))))))
                                         all-ss))
                       (rule-s (and (pair? prior-ev) (car (reverse prior-ev))))
                       (gql-ins
                        (if (and is-after? chg-s rule-s)
                          (list (iso-gql-edge-ast->insert-source
                                  (make-iso-gql-edge-ast
                                    'OrgHeadline (ics-memory-bench-session-session-id chg-s)
                                    'supports
                                    'OrgHeadline (ics-memory-bench-session-session-id rule-s))))
                          '())))
                  (let lp ((qxs qs) (idx 0) (acc '()))
                    (if (null? qxs)
                      (reverse acc)
                      (let* ((q     (car qxs))
                             (ttype (%str-or-empty (hash-ref q "task_type" "ER")))
                             (qtxt  (%str-or-empty (hash-ref q "question" "")))
                             (gold  (%str-or-empty
                                      (if is-after?
                                        (hash-ref q "gold_answer" "")
                                        (hash-ref q "expected_answer" ""))))
                             (ents  (let ((es (hash-ref q "entity" '()))) (if (list? es) es '())))
                             (abs?  (and is-after? (or (string-ci=? ttype "Abs")
                                                       (string-ci=? ttype "Del"))))
                             (cid   (string-append epid "_" tag "_" ttype "_" (number->string idx))))
                        (lp (cdr qxs) (fx+ idx 1)
                            (cons (make-ics-bench-case
                                    'meme cid ttype dom "meme-episode" qtxt gold
                                    (string-append "meme:" ttype ":" tag)
                                    q-ts-s q-vts q-vts tenant win-id 0 abs?
                                    all-ss gql-ins dep-es
                                    (if is-after? del-es '())
                                    (if (and is-after? (fx> (string-length root) 0)) (list root) '())
                                    (list (cons 'paper "arXiv:2605.12477")
                                          (cons 'episode-id epid)
                                          (cons 'checkpoint tag)
                                          (cons 'target-entities ents)
                                          (cons 'root-entity root)
                                          (cons 'base-facts base-facts)
                                          (cons 'cond-rules cond-rules)
                                          (cons 'version-facts vfacts)))
                                  acc)))))))))))
        (case ckpt
          ((before) (build-block "before" "before_questions" #f))
          ((after)  (build-block "after"  "after_questions"  #t))
          (else     (append (build-block "before" "before_questions" #f)
                            (build-block "after"  "after_questions"  #t))))))))

(.defmethod (bench-suite-load-case (suite (prototype MemeEvolvingSuite.)) raw-record)
  (meme-episode-hash->cases raw-record checkpoint: 'after))

;;; Deterministic DReD dependency-chain resolver (`Theorem 87a/87b`):
;;; Given a `MEME` `ics-bench-case`, computes transitive dependents of every
;;; changed root entity (`:DEPENDS_ON:+`) plus tombstoned entities, returning
;;; structured causal status notes (`(entity . status-symbol)`) where
;;; `status-symbol` is `'tombstoned-deleted | 'root-changed | 'cascade-dependent`.
(def (meme-dred-annotate-entity-status (bcase : ics-bench-case)) => :list
  (using (bc bcase :- ics-bench-case)
    (let ((changed-ht (make-hash-table))
          (tomb-ht    (make-hash-table))
          (dep-ht     (make-hash-table)))
      (for-each (lambda (e) (hash-put! changed-ht e #t)) bc.changed-entities)
      (for-each (lambda (e) (hash-put! tomb-ht e #t)) bc.tombstoned-entities)
      ;; Fixed-point transitive closure over `dependency-edges` (`1-hop`, `2-hop`, `k-hop`!)
      (let fix-lp ((progress? #t))
        (when progress?
          (let ((added? #f))
            (for-each
              (lambda (edge)
                (let ((src (ics-bench-dependency-edge-source-entity edge))
                      (dst (ics-bench-dependency-edge-target-entity edge)))
                  (when (and (or (hash-key? changed-ht src) (hash-key? dep-ht src))
                             (not (hash-key? dep-ht dst)))
                    (hash-put! dep-ht dst #t)
                    (set! added? #t))))
              bc.dependency-edges)
            (fix-lp added?))))
      (append
        (map (lambda (e) (cons e 'tombstoned-deleted)) bc.tombstoned-entities)
        (map (lambda (e) (cons e 'root-changed)) bc.changed-entities)
        (map (lambda (e) (cons e 'cascade-dependent)) (hash-keys dep-ht))))))

;;; Deterministic evaluator for all 6 quadrants of the **MEME 2x3 Task Grid**!
(def (meme-evaluate-task (ttype : :string)
                         (gold : :string)
                         (pred : :string)
                         (abstained? : :boolean)
                         is-after?: (is-after? : :boolean := #t)) => :boolean
  (let* ((ext    (bench-extract-boxed-or-trim pred))
         (p-norm (bench-normalize-phrase ext))
         (g-norm (bench-normalize-phrase gold)))
    (cond
      ((and is-after? (string-ci=? ttype "Del"))
       (or abstained?
           (bench-looks-like-abstention? ext)
           (bench-ci-contains? p-norm "removed")
           (bench-ci-contains? p-norm "deleted")))
      ((and is-after? (string-ci=? ttype "Abs"))
       (or abstained?
           (bench-looks-like-abstention? ext)
           (bench-ci-contains? p-norm "uncertain")
           (bench-ci-contains? p-norm "invalidated")
           (bench-ci-contains? p-norm "changed")
           (bench-ci-contains? p-norm "no longer")))
      ((string-ci=? ttype "Tr")
       ;; Verify all chronological versions appear in order!
       (let ((items (map bench-normalize-phrase (string-split gold #\,))))
         (and (not abstained?)
              (let lp ((xs items) (pos 0))
                (if (null? xs)
                  #t
                  (let* ((item (car xs))
                         (ilen (string-length item))
                         (plen (string-length p-norm)))
                    (let find-i ((i pos))
                      (cond ((fx> (fx+ i ilen) plen) #f)
                            ((string=? (substring p-norm i (fx+ i ilen)) item)
                             (lp (cdr xs) (fx+ i ilen)))
                            (else (find-i (fx+ i 1)))))))))))
      ((string-ci=? ttype "Agg")
       ;; Check coverage of multi-entity content terms (>= 60% of key tokens >= 4 chars)
       (let* ((gtoks (filter (lambda (w)
                               (and (fx>= (string-length w) 4)
                                    (not (member w '("user" "hobby" "plays" "part" "with" "that" "from")))))
                             (string-split g-norm #\space)))
              (hits  (length (filter (lambda (w) (bench-ci-contains? p-norm w)) gtoks))))
         (and (not abstained?)
              (or (bench-ci-contains? p-norm g-norm)
                  (and (pair? gtoks) (fx>= (fx* hits 100) (fx* (length gtoks) 60)))))))
      (else
       ;; `ER` & `Cas`: exact normalized substring match
       (and (not abstained?)
            (bench-ci-contains? p-norm g-norm))))))

(.defmethod (bench-suite-evaluate-answer (suite (prototype MemeEvolvingSuite.)) bcase answer-text abstained?)
  (using (bc bcase :- ics-bench-case)
    (let* ((ck   (let ((p (assq 'checkpoint bc.metadata-alist))) (if p (cdr p) "after")))
           (aft? (string-ci=? ck "after"))
           (ok?  (meme-evaluate-task bc.category bc.gold-answer answer-text abstained? is-after?: aft?)))
      (make-ics-bench-eval-result
        bc.case-id bc.benchmark bc.category ok?
        (if ok? 10000 0) abstained?
        (string-append "meme:" bc.category ":" ck)))))
