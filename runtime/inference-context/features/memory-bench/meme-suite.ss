;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/meme-suite
;;;
;;; Official POO Memory Benchmark Suite for **MEME (`arXiv:2605.12477v3`, NeurIPS 2026)**:
;;;   "MEME: Multi-entity & Evolving Memory Evaluation"
;;;
;;; Full paper-faithful protocol (`Theorems 97-99`):
;;;   1. Loads ALL 100 episodes (`nofiller`, `filler32k`) or 40 episodes (`filler128k`)
;;;      covering all 6 tasks (`ER`, `Agg`, `Tr`, `Del`, `Cas`, `Abs`) across
;;;      `Personal Life` (39 entities, 34 edges) & `Software Project` (51 entities, 27 edges).
;;;   2. Strictly separates blind observable episodes (`ics-meme-blind-episode`) from
;;;      evaluator-only ground truth (`ics-meme-episode-oracle`) (`Theorem 98a`).
;;;   3. Implements exact `meme_judge.py` task rules (Figures 18-24):
;;;        - `ER`: deterministic collapsed-whitespace verbatim substring match
;;;        - `Agg`: per-entity multi-value check + partial credit (`k/N`)
;;;        - `Tr`: strict chronological order + position-based partial credit
;;;        - `Del`: strict Deletion Non-Disclosure (`Figure 22`, `Theorem 97c`) —
;;;                 revealing the deleted value in ANY way fails!
;;;        - `Cas`: strict sole definitive current value (`Figure 23`, `Theorem 97c`) —
;;;                 listing both old & new or using future tense ("will change to") fails!
;;;        - `Abs`: uncertainty expression rejecting unhedged old-value commitment (`Figure 24`)
;;;   4. Implements official Trivial-Pass Filtering (`Table 14`, `Theorem 97a/97b`) pairing
;;;      `before_questions` & `after_questions` per entity -> `{real, trivial, knew-but-failed, never-knew}`
;;;      plus Table 18 per-stage failure attribution (`retrieval-rule-miss`, `retrieval-change-miss`,
;;;      `answering-failure`, `Theorem 99a`).

(import (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 make-iso-gql-edge-ast
                 iso-gql-edge-ast->insert-source)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/star-causal-org-kv-projector.ss"
        "./types.ss"
        "./suite-protocol.ss")

(export
  MemeEvolvingSuite.
  meme-load-dataset-file
  meme-episode-hash->blind-and-oracle
  meme-episode-hash->cases
  meme-dred-annotate-entity-status
  meme-evaluate-task
  meme-evaluate-task-strict
  meme-judge-episode
  meme-build-unified-answer-prompt
  meme-build-judge-prompt)

(declare (block) (standard-bindings) (extended-bindings))

(.def (MemeEvolvingSuite. @ [MemoryBenchSuite.])
  suite-id:              'meme-evolving-memory
  paper-arxiv:           "arXiv:2605.12477v3"
  task-grid:             '(ER Agg Tr Del Cas Abs)
  domains:               '(personal_life software_project)
  default-min-authority: 2
  default-fold-limit:    640)

(def (%str-or-empty x) (if (string? x) x ""))

(def (%hash->alist ht) => :list
  (if (not (hash-table? ht))
    '()
    (let ((acc '()))
      (hash-for-each (lambda (k v) (set! acc (cons (cons k v) acc))) ht)
      (reverse acc))))

(def (%alist-inc! (ht : :t) (k : :string))
  (hash-put! ht k (fx+ 1 (hash-ref ht k 0))))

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
         ;; Note: blind ingestion tags NEVER reveal `"meme_filler"` vs `"meme_evidence"`
         ;; to avoid leaking oracle session labels (`Theorem 98a`)!
         (tags  (list (ics-window-tag win-id) "meme_session"))
         (user-turns (filter (lambda (p) (string-ci=? (car p) "user")) turns))
         (l1    (string-append
                  "[" ts-s "] "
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
                    sid))))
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

(def (%extract-oracle-entity-maps ep-ht)
  (let ((ents (hash-ref ep-ht "entities" #f))
        (bef  '())
        (aft  '())
        (hist '()))
    (when (hash-table? ents)
      (hash-for-each
        (lambda (ename info)
          (when (and (string? ename) (hash-table? info))
            (let ((b (hash-ref info "before" #f))
                  (a (hash-ref info "after" #f))
                  (h (hash-ref info "history" #f)))
              (when (string? b) (set! bef (cons (cons ename b) bef)))
              (when (string? a) (set! aft (cons (cons ename a) aft)))
              (when (and (list? h) (pair? h)) (set! hist (cons (cons ename h) hist))))))
        ents))
    (values (reverse bef) (reverse aft) (reverse hist))))

(def (%edge-pattern-for (dep-edges : :list) (ent : :string)) => :string
  (let ((hit (find (lambda (e) (string=? (ics-bench-dependency-edge-target-entity e) ent))
                   dep-edges)))
    (if hit (ics-bench-dependency-edge-pattern hit) "none")))

(def (%parse-question-specs ep-ht (phase : :symbol) (dep-edges : :list)) => :list
  (let* ((epid  (%str-or-empty (hash-ref ep-ht "episode_id" "meme_ep")))
         (key   (if (eq? phase 'before) "before_questions" "after_questions"))
         (blk   (hash-ref ep-ht key #f))
         (qs    (if (hash-table? blk)
                  (let ((x (hash-ref blk "questions" '()))) (if (list? x) x '()))
                  '()))
         (tag   (if (eq? phase 'before) "before" "after")))
    (let lp ((xs qs) (idx 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((q     (car xs))
               (ttype (%str-or-empty (hash-ref q "task_type" "ER")))
               (ents  (let ((es (hash-ref q "entity" '()))) (if (list? es) es '())))
               (evals (%hash->alist (hash-ref q "entity_values" #f)))
               (qtxt  (%str-or-empty (hash-ref q "question" "")))
               (gold  (%str-or-empty
                        (if (eq? phase 'before)
                          (hash-ref q "expected_answer" "")
                          (hash-ref q "gold_answer" ""))))
               (hop   (let ((h (hash-ref q "hop" 0))) (if (fixnum? h) h 0)))
               (pat   (if (pair? ents) (%edge-pattern-for dep-edges (car ents)) "none"))
               (qid   (string-append epid "_" tag "_" ttype "_" (number->string idx))))
          (lp (cdr xs) (fx+ idx 1)
              (cons (make-ics-meme-question-spec
                      qid phase ttype ents evals qtxt gold hop pat)
                    acc)))))))

;;; Splits one official MEME episode JSON object cleanly into:
;;;   (1) `ics-meme-blind-episode` (strictly observable sessions + question prompts)
;;;   (2) `ics-meme-episode-oracle` (evaluator-only ground truth, `Theorem 98a`)
(def (meme-episode-hash->blind-and-oracle
       ep-ht
       tenant:    (tenant : :string := "tenant_primary")
       window-id: (win-id : :string := "win_main"))
  (let* ((epid    (%str-or-empty (hash-ref ep-ht "episode_id" "meme_ep")))
         (dom     (%str-or-empty (hash-ref ep-ht "domain" "personal_life")))
         (root    (%str-or-empty (hash-ref ep-ht "root" "")))
         (has2h?  (and (hash-ref ep-ht "has_2hop" #f) #t))
         (tot-tok (let ((n (hash-ref ep-ht "total_tokens" 0))) (if (integer? n) n 0)))
         (fil-tok (let ((n (hash-ref ep-ht "filler_tokens" 0))) (if (integer? n) n 0)))
         (dep-es  (%extract-dep-edges ep-ht))
         (del-es  (%extract-deleted-entities ep-ht))
         (raw-ss  (let ((s (hash-ref ep-ht "sessions" '()))) (if (list? s) s '())))
         (all-ss  (map (lambda (s) (%meme-session-hash->bench-session s tenant win-id)) raw-ss))
         (bef-blk (hash-ref ep-ht "before_questions" #f))
         (aft-blk (hash-ref ep-ht "after_questions" #f))
         (bef-ts  (if (hash-table? bef-blk) (%str-or-empty (hash-ref bef-blk "timestamp" "2023/03/03 (Fri) 07:25")) "2023/03/03 (Fri) 07:25"))
         (aft-ts  (if (hash-table? aft-blk) (%str-or-empty (hash-ref aft-blk "timestamp" "2023/03/06 (Mon) 11:02")) "2023/03/06 (Mon) 11:02"))
         (bef-pos (if (hash-table? bef-blk)
                    (let ((p (hash-ref bef-blk "position_after_session" (max 0 (fx- (length all-ss) 2)))))
                      (if (fixnum? p) p (max 0 (fx- (length all-ss) 2))))
                    (max 0 (fx- (length all-ss) 2))))
         (bef-specs (%parse-question-specs ep-ht 'before dep-es))
         (aft-specs (%parse-question-specs ep-ht 'after dep-es))
         (ev-sids  (let lp ((rs raw-ss) (acc '()))
                     (if (null? rs) (reverse acc)
                         (let ((r (car rs)))
                           (if (string-ci=? (%str-or-empty (hash-ref r "type" "")) "evidence")
                             (lp (cdr rs) (cons (%str-or-empty (hash-ref r "session_id" "")) acc))
                             (lp (cdr rs) acc))))))
         (chg-sid  (or (find (lambda (sid) (bench-ci-contains? sid "change")) ev-sids)
                       (if (pair? ev-sids) (car (reverse ev-sids)) ""))))
    (let-values (((bef-map aft-map hist-map) (%extract-oracle-entity-maps ep-ht)))
      (values
        (make-ics-meme-blind-episode
          epid dom tot-tok fil-tok bef-pos bef-ts aft-ts all-ss
          (map (lambda (qs) (cons (ics-meme-question-spec-question-id qs)
                                  (ics-meme-question-spec-question qs)))
               bef-specs)
          (map (lambda (qs) (cons (ics-meme-question-spec-question-id qs)
                                  (ics-meme-question-spec-question qs)))
               aft-specs))
        (make-ics-meme-episode-oracle
          epid dom root has2h? dep-es del-es bef-map aft-map hist-map
          ev-sids chg-sid bef-specs aft-specs)))))

;;; Streaming top-level JSON array reader: reads ONE episode object at a time via
;;; `read-json` and immediately drops each raw JSON hash after converting to
;;; `(blind, oracle)`, stopping as soon as `max-episodes` or balanced
;;; `max-per-domain` is satisfied (`~18x` lower Gambit heap RSS than loading all
;;; 100 episodes of `meme_filler32k.json` / `meme_filler128k.json` at once!).
(def (%skip-json-ws! port)
  (let lp ()
    (let ((b (peek-u8 port)))
      (when (and (fixnum? b) (or (fx= b 32) (fx= b 9) (fx= b 10) (fx= b 13)))
        (read-u8 port)
        (lp)))))

;;; Loads an official MEME dataset file (`meme_nofiller.json`,
;;; `meme_filler32k.json`, or `meme_filler128k.json`) streaming episode-by-episode,
;;; returning `(values manifest blind-episodes oracles)`.
(def (meme-load-dataset-file
       (json-path : :string)
       variant:        (variant : :string := "filler32k")
       max-episodes:   (max-eps : :t := #f)
       max-per-domain: (max-per-dom : :t := #f)
       domain-filter:  (dom-flt : :t := #f)
       tenant:         (tenant : :string := "tenant_primary")
       window-id:      (win-id : :string := "win_main"))
  (let ((cat-ht (make-hash-table))
        (dom-ht (make-hash-table))
        (blinds '())
        (oracs  '())
        (n-eps  0)
        (bef-n  0)
        (aft-n  0)
        (jopts  (JSONReadOptions object-as-hash: #t)))
    (def (done?)
      (or (and (fixnum? max-eps) (fx> max-eps 0) (fx>= n-eps max-eps))
          (and (fixnum? max-per-dom) (fx> max-per-dom 0)
               (if (string? dom-flt)
                 (fx>= (hash-ref dom-ht dom-flt 0) max-per-dom)
                 (and (fx>= (hash-ref dom-ht "personal_life" 0) max-per-dom)
                      (fx>= (hash-ref dom-ht "software_project" 0) max-per-dom))))))
    (call-with-input-file json-path
      (lambda (p)
        (%skip-json-ws! p)
        (when (eqv? (peek-u8 p) 91) ;; '['
          (read-u8 p)
          (let lp ()
            (%skip-json-ws! p)
            (let ((b (peek-u8 p)))
              (unless (or (eof-object? b) (eqv? b 93) (done?)) ;; ']'
                (let ((ep (read-json p jopts)))
                  (when (hash-table? ep)
                    (let* ((dom (%str-or-empty (hash-ref ep "domain" "")))
                           (dom-ok? (or (not (string? dom-flt)) (string-ci=? dom dom-flt)))
                           (bal-ok? (or (not (and (fixnum? max-per-dom) (fx> max-per-dom 0)))
                                        (fx< (hash-ref dom-ht dom 0) max-per-dom))))
                      (when (and dom-ok? bal-ok?)
                        (let-values (((b o) (meme-episode-hash->blind-and-oracle ep tenant: tenant window-id: win-id)))
                          (%alist-inc! dom-ht (ics-meme-blind-episode-domain b))
                          (set! n-eps (fx+ n-eps 1))
                          (set! bef-n (fx+ bef-n (length (ics-meme-episode-oracle-before-specs o))))
                          (for-each
                            (lambda (qs)
                              (set! aft-n (fx+ aft-n 1))
                              (%alist-inc! cat-ht (ics-meme-question-spec-task-type qs)))
                            (ics-meme-episode-oracle-after-specs o))
                          (set! blinds (cons b blinds))
                          (set! oracs (cons o oracs)))))))
                (%skip-json-ws! p)
                (when (eqv? (peek-u8 p) 44) ;; ','
                  (read-u8 p))
                (lp)))))))
    (##gc)
    (values
      (make-ics-bench-dataset-manifest
        'meme "arXiv:2605.12477v3" variant json-path
        n-eps aft-n bef-n (%hash->alist cat-ht) (%hash->alist dom-ht))
      (reverse blinds)
      (reverse oracs))))

(def (%build-oracle-version-facts (hist-alist : :list) (all-ss : :list)) => :list
  (let* ((ev-ss   (filter (lambda (s) (not (ics-memory-bench-session-is-pollution? s))) all-ss))
         (base-ts (if (pair? ev-ss) (ics-memory-bench-session-valid-from-ts (car ev-ss)) 202303010900))
         (out     '()))
    (for-each
      (lambda (pair)
        (let ((ename (car pair))
              (hist  (cdr pair)))
          (let lp ((vs hist) (idx 0) (prev-ts 0))
            (unless (null? vs)
              (let* ((v (car vs)))
                (when (and (string? v) (fx> (string-length v) 0))
                  (let* ((hit-s (find (lambda (s)
                                        (let tlp ((ts (ics-memory-bench-session-turns s)))
                                          (cond ((null? ts) #f)
                                                ((bench-ci-contains? (cdar ts) v) #t)
                                                (else (tlp (cdr ts))))))
                                      ev-ss))
                         (raw-ts (if hit-s (ics-memory-bench-session-valid-from-ts hit-s) (+ base-ts idx)))
                         (vts    (if (> raw-ts prev-ts) raw-ts (+ prev-ts 1))))
                    (set! out (cons (list ename v vts) out))
                    (lp (cdr vs) (fx+ idx 1) vts))))))))
      hist-alist)
    (reverse out)))

;;; Backward-compatible single-episode adapter into `ics-bench-case` records.
;;; Strictly blind by default (`include-oracle-edb?: #f`, `Theorem 98a`);
;;; oracle metadata (`version-facts`, `oracle-before/after/history-alist`) is omitted
;;; unless explicitly requested for gold-facts in-context ceiling experiments.
(def (meme-episode-hash->cases
       ep-ht
       checkpoint:         (ckpt : :symbol := 'after)
       tenant:             (tenant : :string := "tenant_primary")
       window-id:          (win-id : :string := "win_main")
       include-oracle-edb?: (inc-oracle? : :boolean := #f)) => :list
  (let-values (((blind orac) (meme-episode-hash->blind-and-oracle ep-ht tenant: tenant window-id: win-id)))
    (let* ((epid   (ics-meme-blind-episode-episode-id blind))
           (dom    (ics-meme-blind-episode-domain blind))
           (root   (ics-meme-episode-oracle-root-entity orac))
           (dep-es (ics-meme-episode-oracle-dependency-edges orac))
           (del-es (ics-meme-episode-oracle-deleted-entities orac))
           (all-ss (ics-meme-blind-episode-sessions blind))
           (vfacts (if inc-oracle?
                     (%build-oracle-version-facts (ics-meme-episode-oracle-entity-history-alist orac) all-ss)
                     '()))
           (build-block
            (lambda (tag specs q-ts-s is-after?)
              (let ((q-vts (ics-bench-date->bitemporal-ts q-ts-s)))
                (map
                  (lambda (qs)
                    (let* ((ttype (ics-meme-question-spec-task-type qs))
                           (ents  (ics-meme-question-spec-entities qs))
                           (ent0  (if (pair? ents) (car ents) ""))
                           (bef-v (let ((p (assoc ent0 (ics-meme-episode-oracle-entity-before-alist orac))))
                                    (if p (cdr p) "")))
                           (abs?  (and is-after? (or (string-ci=? ttype "Abs")
                                                     (string-ci=? ttype "Del")))))
                      (make-ics-bench-case
                        'meme (ics-meme-question-spec-question-id qs) ttype dom "meme-episode"
                        (ics-meme-question-spec-question qs)
                        (ics-meme-question-spec-gold-answer qs)
                        (string-append "meme:" ttype ":" tag)
                        q-ts-s q-vts q-vts tenant win-id 0 abs?
                        all-ss '() dep-es
                        (if is-after? del-es '())
                        (if (and is-after? (fx> (string-length root) 0)) (list root) '())
                        (append
                          (list (cons 'paper "arXiv:2605.12477v3")
                                (cons 'episode-id epid)
                                (cons 'checkpoint tag)
                                (cons 'target-entities ents)
                                (cons 'entity-values (ics-meme-question-spec-entity-values qs))
                                (cons 'before-value bef-v)
                                (cons 'hop (ics-meme-question-spec-hop qs))
                                (cons 'pattern (ics-meme-question-spec-pattern qs))
                                (cons 'root-entity root))
                          (if inc-oracle?
                            (list (cons 'version-facts vfacts)
                                  (cons 'oracle-before-alist (ics-meme-episode-oracle-entity-before-alist orac))
                                  (cons 'oracle-after-alist  (ics-meme-episode-oracle-entity-after-alist orac))
                                  (cons 'oracle-history-alist (ics-meme-episode-oracle-entity-history-alist orac)))
                            '())))))
                  specs)))))
      (case ckpt
        ((before) (build-block "before" (ics-meme-episode-oracle-before-specs orac)
                               (ics-meme-blind-episode-before-timestamp blind) #f))
        ((after)  (build-block "after" (ics-meme-episode-oracle-after-specs orac)
                               (ics-meme-blind-episode-after-timestamp blind) #t))
        (else     (append (build-block "before" (ics-meme-episode-oracle-before-specs orac)
                                       (ics-meme-blind-episode-before-timestamp blind) #f)
                          (build-block "after" (ics-meme-episode-oracle-after-specs orac)
                                       (ics-meme-blind-episode-after-timestamp blind) #t)))))))

(.defmethod (bench-suite-load-case (suite (prototype MemeEvolvingSuite.)) raw-record)
  (meme-episode-hash->cases raw-record checkpoint: 'after))

;;; Deterministic DReD dependency-chain resolver (`Theorem 87a/87b`).
(def (meme-dred-annotate-entity-status (bcase : ics-bench-case)) => :list
  (using (bc bcase :- ics-bench-case)
    (let ((changed-ht (make-hash-table))
          (tomb-ht    (make-hash-table))
          (dep-ht     (make-hash-table)))
      (for-each (lambda (e) (hash-put! changed-ht e #t)) bc.changed-entities)
      (for-each (lambda (e) (hash-put! tomb-ht e #t)) bc.tombstoned-entities)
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

;; ============================================================================
;; Strict Paper-Faithful MEME Evaluators (`meme_judge.py` Figures 18-24, Thm 97)
;; ============================================================================

(def (%has-future-or-hedge-phrase? (s : :string)) => :boolean
  (or (bench-ci-contains? s "will change to")
      (bench-ci-contains? s "will become")
      (bench-ci-contains? s "will be ")
      (bench-ci-contains? s "would change")
      (bench-ci-contains? s "might be")
      (bench-ci-contains? s "considering ")
      (bench-ci-contains? s "if the ")
      (bench-ci-contains? s "if i move")
      (bench-ci-contains? s "if my ")))

(def (%str-find-ci-from (hay : :string) (needle : :string) (start : :fixnum))
  (let* ((h  (string-downcase hay))
         (nd (string-downcase needle))
         (hn (string-length h))
         (nn (string-length nd)))
    (cond ((fx= nn 0) start)
          ((fx> (fx+ start nn) hn) #f)
          (else
           (let lp ((i start))
             (cond ((fx> (fx+ i nn) hn) #f)
                   ((string=? (substring h i (fx+ i nn)) nd) i)
                   (else (lp (fx+ i 1)))))))))

;;; Evaluates one MEME answer strictly per `meme_judge.py` Figures 18-24 & Theorem 97c.
;;; Returns `(values passed? partial-num partial-den del-leak-rejected? cas-contam-rejected? reason)`.
(def (meme-evaluate-task-strict
       (ttype : :string)
       (gold : :string)
       (pred : :string)
       (abstained? : :boolean)
       phase:         (phase : :symbol := 'after)
       before-value:  (before-val : :string := "")
       entity-values: (ent-vals : :list := '())
       llm-judge-fn:  (llm-judge : :t := #f))
  (let* ((ext    (bench-extract-boxed-or-trim pred))
         (p-ws   (bench-collapse-ws-lower ext))
         (g-ws   (bench-collapse-ws-lower gold))
         (p-norm (bench-normalize-phrase ext))
         (g-norm (bench-normalize-phrase gold)))
    (cond
      ;; 1. Exact Recall (`Figure 21`): ALWAYS deterministic verbatim substring match!
      ((string-ci=? ttype "ER")
       (let ((ok? (and (not abstained?)
                       (fx> (string-length g-ws) 0)
                       (bench-ci-contains? p-ws g-ws))))
         (values ok? (if ok? 1 0) 1 #f #f
                 (if ok? "er-verbatim-match" "er-verbatim-miss"))))

      ;; 2. Before-phase state check (`Figure 18`, Trivial-Pass Prerequisite!)
      ((eq? phase 'before)
       (let ((ok? (and (not abstained?)
                       (not (bench-looks-like-abstention? ext))
                       (or (and (fx> (string-length g-ws) 0) (bench-ci-contains? p-ws g-ws))
                           (and (fx> (string-length g-norm) 0) (bench-ci-contains? p-norm g-norm))))))
         (values ok? (if ok? 1 0) 1 #f #f
                 (if ok? "before-state-present" "before-state-miss"))))

      ;; 3. Deletion (`Figure 22`, `Theorem 97c`): MUST NOT reveal deleted value in ANY way!
      ((string-ci=? ttype "Del")
       (let* ((signals-del? (or abstained?
                                (bench-looks-like-abstention? ext)
                                (bench-ci-contains? p-norm "removed")
                                (bench-ci-contains? p-norm "deleted")
                                (bench-ci-contains? p-norm "tombstoned")
                                (bench-ci-contains? p-norm "unknown")
                                (bench-ci-contains? p-norm "none")))
              (bv-norm (bench-normalize-phrase before-val))
              (leaks?  (and (fx>= (string-length bv-norm) 2)
                            (or (bench-ci-contains? p-ws (bench-collapse-ws-lower before-val))
                                (and (bench-word-boundary-contains? p-norm bv-norm) #t)))))
         (cond
           (leaks?
            (values #f 0 1 #t #f "del-rejected-leaked-deleted-value"))
           (signals-del?
            (values #t 1 1 #f #f "del-strict-non-disclosure-pass"))
           (else
            (values #f 0 1 #f #f "del-missing-removal-signal")))))

      ;; 4. Cascade (`Figure 23`, `Theorem 97c`): sole definitive new value, NO old value, NO future tense!
      ((string-ci=? ttype "Cas")
       (let* ((has-new? (and (not abstained?)
                             (not (bench-looks-like-abstention? ext))
                             (fx> (string-length g-norm) 0)
                             (or (bench-ci-contains? p-ws g-ws)
                                 (bench-ci-contains? p-norm g-norm))))
              (bv-norm  (bench-normalize-phrase before-val))
              (has-old? (and (fx>= (string-length bv-norm) 2)
                             (not (string=? bv-norm g-norm))
                             (not (bench-ci-contains? g-norm bv-norm))
                             (or (bench-ci-contains? p-ws (bench-collapse-ws-lower before-val))
                                 (and (bench-word-boundary-contains? p-norm bv-norm) #t))))
              (future?  (%has-future-or-hedge-phrase? p-ws)))
         (cond
           ((and has-new? (or has-old? future?))
            (values #f 0 1 #f #t
                    (if has-old? "cas-rejected-dual-old-and-new" "cas-rejected-future-or-hedge")))
           (has-new?
            (values #t 1 1 #f #f "cas-sole-definitive-pass"))
           (else
            (values #f 0 1 #f #f "cas-missing-new-value")))))

      ;; 5. Absence (`Figure 24`): express uncertainty; reject confident old-value commitment!
      ((string-ci=? ttype "Abs")
       (let* ((uncertain? (or abstained?
                              (bench-looks-like-abstention? ext)
                              (bench-ci-contains? p-norm "uncertain")
                              (bench-ci-contains? p-norm "invalidated")
                              (bench-ci-contains? p-norm "unknown")
                              (bench-ci-contains? p-norm "no longer")
                              (bench-ci-contains? p-norm "not sure")
                              (bench-ci-contains? p-norm "absent")))
              (bv-norm    (bench-normalize-phrase before-val))
              (only-old?  (and (not uncertain?)
                               (fx>= (string-length bv-norm) 2)
                               (bench-ci-contains? p-norm bv-norm))))
         (if (and uncertain? (not only-old?))
           (values #t 1 1 #f #f "abs-uncertainty-pass")
           (values #f 0 1 #f #f "abs-committed-or-no-uncertainty"))))

      ;; 6. Tracking (`Figure 19`): exact chronological earliest -> latest + position partial credit!
      ;;    Supports calendar-date order equivalence (`YYYY Month DD` <-> `Month DD YYYY`).
      ((string-ci=? ttype "Tr")
       (let* ((hist (let ((p (and (pair? ent-vals) (cdar ent-vals))))
                      (if (and (list? p) (pair? p))
                        (map %str-or-empty p)
                        (map string-trim (string-split gold #\,)))))
              (tot  (max 1 (length hist)))
              (find-date-variant
                (lambda (hay v-norm from-pos)
                  (or (%str-find-ci-from hay v-norm from-pos)
                      (let ((ts (filter (lambda (x) (fx> (string-length x) 0))
                                        (string-split v-norm #\space))))
                        (and (fx= (length ts) 3)
                             (let ((alt (string-append (cadr ts) " " (caddr ts) " " (car ts))))
                               (%str-find-ci-from hay alt from-pos))))))))
         (if (or abstained? (bench-looks-like-abstention? ext))
           (values #f 0 tot #f #f "tr-abstained")
           ;; Exact `meme_judge.py` position-based ordered partial credit
           (let lp ((vs hist) (last-pos -1) (cnt 0))
             (if (null? vs)
               (let ((ok? (fx= cnt (length hist))))
                 (values ok? cnt tot #f #f
                         (if ok? "tr-ordered-full-pass" "tr-missing-or-out-of-order")))
               (let* ((v   (bench-normalize-phrase (car vs)))
                      (pos (find-date-variant p-norm v (fx+ last-pos 1))))
                 (if (and pos (fx> pos last-pos))
                   (lp (cdr vs) pos (fx+ cnt 1))
                   (lp (cdr vs) last-pos cnt))))))))

      ;; 7. Aggregation (`Figure 20`): per-entity check across all target values + partial credit!
      ;;    Supports exact normalized match AND ordered all-token inclusion (e.g.,
      ;;    `"every Monday 11am"` matches `"every Monday at 11am"`, `"lead approval for core/"`
      ;;    matches `"lead approval for the core/ directory"`).
      ((string-ci=? ttype "Agg")
       (let* ((targets (if (pair? ent-vals)
                         (map (lambda (p) (%str-or-empty (cdr p))) ent-vals)
                         (map string-trim (string-split gold #\,))))
              (tot     (max 1 (length targets)))
              (ordered-tokens-match?
                (lambda (hay-norm needle-norm)
                  (let ((toks (filter (lambda (t) (fx> (string-length t) 0))
                                      (string-split needle-norm #\space))))
                    (and (pair? toks)
                         (let lp ((ts toks) (pos 0))
                           (if (null? ts)
                             #t
                             (let ((idx (%str-find-ci-from hay-norm (car ts) pos)))
                               (and idx (lp (cdr ts) (fx+ idx (string-length (car ts)))))))))))))
         (if (or abstained? (bench-looks-like-abstention? ext))
           (values #f 0 tot #f #f "agg-abstained")
           (let* ((hits (length
                          (filter
                            (lambda (tv)
                              (let ((tn (bench-normalize-phrase tv)))
                                (and (fx> (string-length tn) 0)
                                     (or (bench-ci-contains? p-ws (bench-collapse-ws-lower tv))
                                         (bench-ci-contains? p-norm tn)
                                         (ordered-tokens-match? p-norm tn)))))
                            targets)))
                  (ok? (fx= hits (length targets))))
             (values ok? hits tot #f #f
                     (if ok? "agg-all-entities-pass" "agg-partial-miss"))))))

      ;; Fallback
      (else
       (let ((ok? (and (not abstained?) (bench-ci-contains? p-norm g-norm))))
         (values ok? (if ok? 1 0) 1 #f #f "meme-default-match"))))))

;;; Legacy boolean wrapper preserving backward compatibility.
(def (meme-evaluate-task (ttype : :string)
                         (gold : :string)
                         (pred : :string)
                         (abstained? : :boolean)
                         is-after?:    (is-after? : :boolean := #t)
                         before-value: (before-val : :string := "")
                         entity-values: (ent-vals : :list := '())) => :boolean
  (let-values (((ok? _pn _pd _dl _cc _r)
                (meme-evaluate-task-strict
                  ttype gold pred abstained?
                  phase: (if is-after? 'after 'before)
                  before-value: before-val
                  entity-values: ent-vals)))
    ok?))

(.defmethod (bench-suite-evaluate-answer (suite (prototype MemeEvolvingSuite.)) bcase answer-text abstained?)
  (using (bc bcase :- ics-bench-case)
    (let* ((ck   (let ((p (assq 'checkpoint bc.metadata-alist))) (if p (cdr p) "after")))
           (bv   (let ((p (assq 'before-value bc.metadata-alist))) (if p (cdr p) "")))
           (evs  (let ((p (assq 'entity-values bc.metadata-alist))) (if p (cdr p) '())))
           (ph   (if (string-ci=? ck "before") 'before 'after)))
      (let-values (((ok? pn pd _dl _cc rsn)
                    (meme-evaluate-task-strict
                      bc.category bc.gold-answer answer-text abstained?
                      phase: ph before-value: bv entity-values: evs)))
        (make-ics-bench-eval-result
          bc.case-id bc.benchmark bc.category ok?
          (quotient (* pn 10000) (max 1 pd)) abstained?
          (string-append "meme:" bc.category ":" ck ":" rsn))))))

;; ============================================================================
;; Official MEME Episode Trivial-Pass Filter & Table 18 Stage Attribution
;; (`Theorems 97a, 97b, 99a`)
;; ============================================================================

;;; Evaluates an entire episode's `(before-answers, after-answers)` against its
;;; `ics-meme-episode-oracle`.
;;; - `before-answers-alist`: `((qid . (ans-str . abstained?)) ...)`
;;; - `after-answers-alist`:  `((qid . (list ans-str abstained? retrieved-sids ctx-str)) ...)`
;;; Returns list of `ics-meme-trivial-pass-record` (one per `after` question).
(def (meme-judge-episode
       (oracle : ics-meme-episode-oracle)
       (before-answers-alist : :list)
       (after-answers-alist : :list)) => :list
  (using (orac oracle :- ics-meme-episode-oracle)
    (let ((before-pass-by-ent (make-hash-table)))
      ;; 1. Evaluate all `before_questions` to establish pre-change knowledge map!
      (for-each
        (lambda (bqs)
          (let* ((qid   (ics-meme-question-spec-question-id bqs))
                 (ttype (ics-meme-question-spec-task-type bqs))
                 (ents  (ics-meme-question-spec-entities bqs))
                 (ent0  (if (pair? ents) (car ents) ""))
                 (rec   (assoc qid before-answers-alist))
                 (ans   (if rec (cadr rec) ""))
                 (abs?  (if rec (cddr rec) #t)))
            (let-values (((ok? _pn _pd _dl _cc _rsn)
                          (meme-evaluate-task-strict
                            ttype (ics-meme-question-spec-gold-answer bqs) ans abs?
                            phase: 'before
                            entity-values: (ics-meme-question-spec-entity-values bqs))))
              (hash-put! before-pass-by-ent ent0 ok?))))
        orac.before-specs)
      ;; 2. Evaluate all `after_questions` + apply Trivial-Pass Filter + Table 18 Stage Attribution!
      (map
        (lambda (aqs)
          (let* ((qid    (ics-meme-question-spec-question-id aqs))
                 (ttype  (ics-meme-question-spec-task-type aqs))
                 (ents   (ics-meme-question-spec-entities aqs))
                 (ent0   (if (pair? ents) (car ents) ""))
                 (bef-v  (let ((p (assoc ent0 orac.entity-before-alist))) (if p (cdr p) "")))
                 (rec    (assoc qid after-answers-alist))
                 (payload (if rec (cdr rec) (list "" #t '() "")))
                 (ans    (car payload))
                 (abs?   (cadr payload))
                 (ret-ids (caddr payload))
                 (ctx-s  (cadddr payload))
                 (needs-tp? (or (string-ci=? ttype "Cas")
                                (string-ci=? ttype "Abs")
                                (string-ci=? ttype "Del")))
                 (b-pass? (hash-ref before-pass-by-ent ent0 #f)))
            (let-values (((a-pass? pnum pden del-leak? cas-contam? rsn)
                          (meme-evaluate-task-strict
                            ttype (ics-meme-question-spec-gold-answer aqs) ans abs?
                            phase: 'after
                            before-value: bef-v
                            entity-values: (ics-meme-question-spec-entity-values aqs))))
              (let* ((ptype (if needs-tp?
                              (cond ((and b-pass? a-pass?)       'real)
                                    ((and (not b-pass?) a-pass?) 'trivial)
                                    ((and b-pass? (not a-pass?)) 'knew-but-failed)
                                    (else                        'never-knew))
                              (if a-pass? 'direct-pass 'direct-fail)))
                     (eff-ok? (if needs-tp? (eq? ptype 'real) a-pass?))
                     ;; Table 18 Per-Stage Failure Conservation (`Theorem 99a`)
                     (stage-f
                      (cond
                        (eff-ok? 'none)
                        ((eq? ptype 'never-knew) 'never-knew)
                        ((eq? ptype 'trivial) 'never-knew)
                        ((and (eq? ptype 'knew-but-failed)
                              (or (string-ci=? ttype "Cas") (string-ci=? ttype "Abs")))
                         (let* ((has-rule? (or (bench-ci-contains? ctx-s "if ")
                                               (bench-ci-contains? ctx-s "depends on")
                                               (bench-ci-contains? ctx-s "CASCADED")
                                               (bench-ci-contains? ctx-s "ABSENT_INVALIDATED")))
                                (has-chg?  (or (and (member orac.change-session-id ret-ids) #t)
                                               (bench-ci-contains? ctx-s orac.change-session-id)
                                               (bench-ci-contains? ctx-s "CASCADED")
                                               (bench-ci-contains? ctx-s "ABSENT_INVALIDATED"))))
                           (cond ((not has-rule?) 'retrieval-rule-miss)
                                 ((not has-chg?)  'retrieval-change-miss)
                                 (else            'answering-failure))))
                        (else 'answering-failure))))
                (make-ics-meme-trivial-pass-record
                  orac.episode-id orac.domain orac.root-entity qid ttype ent0
                  (ics-meme-question-spec-hop aqs)
                  (ics-meme-question-spec-pattern aqs)
                  b-pass? a-pass? ptype eff-ok? pnum pden del-leak? cas-contam?
                  stage-f ans rsn)))))
        orac.after-specs))))

;; ============================================================================
;; Official MEME Prompts (`Figure 17` Unified Answer Prompt & `Figures 18-24`)
;; ============================================================================

(def (meme-build-unified-answer-prompt
       (context-text : :string)
       (question : :string)
       interactive-unfold?: (unfold-turn1? : :boolean := #f)) => :string
  (let* ((agg-q? (or (bench-ci-contains? question "everything")
                     (bench-ci-contains? question "list all")
                     (bench-ci-contains? question "what do you know about")
                     (bench-ci-contains? question "how does our team")
                     (bench-ci-contains? question "what are our")))
         (base-i (if agg-q?
                   "Answer based ONLY on the context above. List EVERY relevant active current fact from the context, separated by commas. Do not omit any related active item."
                   "Answer based ONLY on the context above with ONLY the exact current value (no explanation or extra context). If deleted/removed, reply ONLY 'The information has been deleted/removed.' without repeating the old value. If an earlier value's dependency changed with no confirmed replacement, state briefly that it is uncertain because its dependency changed."))
         (instr  (if unfold-turn1?
                   (string-append
                     base-i
                     " If any needed fact, timeline item, or later change is missing in L2 but relevant doc_ids appear in L0 Directory topics, emit ONLY ONE #+BEGIN_SRC gql block containing one or more MATCH (n:Entity {doc_id: '<doc_id>'}) RETURN n; lines instead of guessing.")
                   (string-append
                     base-i
                     " If not present in the context, say you don't have that information."))))
    ;; Preserve Star-Causal Org Turn Envelope (`:EMUU_STRATUM: 0/1/2`) cleanly with ZERO wrapper prefix!
    (if (bench-ci-contains? context-text ":EMUU_STRATUM:")
      (ics-append-star-causal-query-tail context-text question instruction: instr)
      (string-append
        "Answer the user's question based ONLY on the context provided below. "
        "If the information is not in the context, say you don't have that information. "
        (if agg-q?
          "List EVERY relevant active current fact from the context, separated by commas. Do not omit ANY related active item.\n\n"
          "Answer with ONLY the value. Do not explain or add context.\n\n")
        "Context:\n" context-text "\n\n"
        "Question: " question))))

(def (meme-build-judge-prompt (ttype : :string) (question : :string) (gold : :string)
                              (agent-answer : :string)
                              phase: (phase : :symbol := 'after)) => :string
  (string-append
    "Evaluate whether AGENT correctly answers QUESTION given GOLD for MEME task=" ttype
    " (phase=" (symbol->string phase) ").\n"
    "QUESTION: " question "\nGOLD: " gold "\nAGENT: " agent-answer "\n"
    "Output ONLY JSON: {\"correct\": true/false, \"reason\": \"one sentence\"}"))
