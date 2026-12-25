;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-multiturn-memory
;;;
;;; Bounded LRU Multi-Branch ICS Conversation Workspace, Deterministic Stateless-Client
;;; Delta Journal, and `EF-9` Cut-Sufficient Episodic Reasoning Memory Association
;;; (`ICM-1`, `ICM-3`, `ICM-4`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO I/O, ZERO mutable globals.

(import (only-in :std/string/misc string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-branch-cache-key-match?
                 ics-branch-lru-evict-needed?
                 ics-episodic-memory-mode)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-branch-intersects-blast?)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-gql-jump
        "ics-inverted-index.ss")

(export
  (struct-out ics-episodic-memory-entry)
  (struct-out ics-branch-workspace)
  (struct-out ics-branch-pool)
  ics-branch-pool-create
  ics-branch-pool-select!
  ics-branch-journal-lookup
  ics-branch-journal-record!
  ics-branch-journal-clear!
  ics-branch-mounted-ids
  ics-branch-mounted-add!
  ics-branch-mounted-reset!
  ics-branch-record-episodic-pairs!
  ics-branch-maybe-inject-episodic
  ics-format-delta-sections)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-episodic-memory-entry
  ((turn-idx    : :fixnum)
   (digest      : :string)
   (cut-ids     : :list)
   (query-text  : :string)
   (reply-text  : :string)
   (summary     : :string)
   (word-set    : :t))
  transparent: #t
  final: #t)

(defstruct ics-branch-workspace
  ((root-digest           : :string)
   (corpus-epoch          : :fixnum)
   (tenant-tag            : :fixnum)
   (last-tick             : :fixnum)
   (gql-store             : :t)      ;; `ics-org-gql-store`
   (published-digs        : :t)      ;; ingested turns, scanned specs, inverted index, base fold
   (cumulative-mounted-ht : :t)      ;; `turn-key -> list of all mounted section IDs`
   (delta-journal-ht      : :t)      ;; `"turn-idx|turn-dig" -> injected delta prefix string`
   (episodic-entries      : :list)   ;; oldest-first `<= max-episodic-turns`
   (episodic-seen-ht      : :t)      ;; `assistant-digest -> #t`
   (eviction-watermark    : :fixnum));; monotone hysteresis prefix-preserving compaction floor
  final: #t)

(defstruct ics-branch-pool
  ((max-branches : :fixnum)
   (tick         : :fixnum)
   (branches     : :list)            ;; list of `ics-branch-workspace`
   (hits         : :fixnum)
   (misses       : :fixnum)
   (lru-evicts   : :fixnum))
  final: #t)

(def (ics-branch-pool-create (max-branches : :fixnum := 8)) => ics-branch-pool
  (make-ics-branch-pool (fxmax 2 max-branches) 0 '() 0 0 0))

(def (%make-fresh-workspace (root-dig : :string) (epoch : :fixnum) (tenant : :fixnum) (tick : :fixnum))
  => ics-branch-workspace
  (make-ics-branch-workspace
    root-dig epoch tenant tick
    (create-ics-org-gql-store)
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    '()
    (make-hash-table)
    0))

(def (%evict-lru-workspace (xs : :list)) => :list
  (if (null? xs)
    '()
    (let* ((victim (let lp ((r (cdr xs)) (best (car xs)))
                     (if (null? r) best
                       (let ((cur (:- (car r) ics-branch-workspace)))
                         (lp (cdr r)
                             (if (fx< (ics-branch-workspace-last-tick cur)
                                      (ics-branch-workspace-last-tick (:- best ics-branch-workspace)))
                               cur best)))))))
      (let rm ((r xs) (acc '()) (dropped? #f))
        (if (null? r)
          (reverse acc)
          (if (and (not dropped?) (eq? (car r) victim))
            (rm (cdr r) acc #t)
            (rm (cdr r) (cons (car r) acc) dropped?)))))))

;; Select or allocate the 3-axis isolated `ics-branch-workspace` (`ICM-3`).
;; Returns `(values workspace hit?)`.
(def (ics-branch-pool-select!
       (pool : ics-branch-pool)
       (root-dig : :string)
       (corpus-epoch : :fixnum := 1)
       (tenant-tag : :fixnum := 0))
  (using (p pool :- ics-branch-pool)
    (set! p.tick (fx+ p.tick 1))
    (let lp ((xs p.branches))
      (cond
        ((null? xs)
         (set! p.misses (fx+ p.misses 1))
         (when (ics-branch-lru-evict-needed? (length p.branches) p.max-branches)
           (set! p.branches (%evict-lru-workspace p.branches))
           (set! p.lru-evicts (fx+ p.lru-evicts 1)))
         (let ((ws (%make-fresh-workspace root-dig corpus-epoch tenant-tag p.tick)))
           (set! p.branches (cons ws p.branches))
           (values ws #f)))
        (else
         (let ((ws (:- (car xs) ics-branch-workspace)))
           (if (ics-branch-cache-key-match?
                 (ics-branch-workspace-root-digest ws)
                 (ics-branch-workspace-corpus-epoch ws)
                 (ics-branch-workspace-tenant-tag ws)
                 root-dig corpus-epoch tenant-tag)
             (begin
               (set! (ics-branch-workspace-last-tick ws) p.tick)
               (set! p.hits (fx+ p.hits 1))
               (values ws #t))
             (lp (cdr xs)))))))))

;; Deterministic stateless-client delta journal helpers (`ICM-1`).
(def (%journal-key (turn-idx : :fixnum) (turn-dig : :string)) => :string
  (string-append (number->string turn-idx) "|" turn-dig))

(def (ics-branch-journal-lookup (ws : ics-branch-workspace) (turn-idx : :fixnum) (turn-dig : :string))
  (hash-ref (ics-branch-workspace-delta-journal-ht ws) (%journal-key turn-idx turn-dig) #f))

(def (ics-branch-journal-record! (ws : ics-branch-workspace) (turn-idx : :fixnum) (turn-dig : :string) (delta-prefix : :string)) => :void
  (let ((ht (ics-branch-workspace-delta-journal-ht ws)))
    (when (fx< (hash-length ht) 128)
      (hash-put! ht (%journal-key turn-idx turn-dig) delta-prefix)))
  (void))

(def (ics-branch-journal-clear! (ws : ics-branch-workspace)) => :void
  (hash-clear! (ics-branch-workspace-delta-journal-ht ws))
  (void))

;; Cumulative mounted section set helpers per oversized document turn (`ICM-2`).
(def (ics-branch-mounted-ids (ws : ics-branch-workspace) (doc-key : :string)) => :list
  (hash-ref (ics-branch-workspace-cumulative-mounted-ht ws) doc-key '()))

(def (ics-branch-mounted-add! (ws : ics-branch-workspace) (doc-key : :string) (new-ids : :list)) => :list
  (let* ((ht  (ics-branch-workspace-cumulative-mounted-ht ws))
         (cur (hash-ref ht doc-key '()))
         (nxt (append cur new-ids)))
    (hash-put! ht doc-key nxt)
    nxt))

(def (ics-branch-mounted-reset! (ws : ics-branch-workspace) (doc-key : :string) (init-ids : :list)) => :list
  (hash-put! (ics-branch-workspace-cumulative-mounted-ht ws) doc-key init-ids)
  init-ids)

;; Compact single-line summary for episodic memory injection (`<= max-chars`).
(def (%compact-summary (s : :string) (max-chars : :fixnum)) => :string
  (let* ((n   (string-length s))
         (lim (fxmin n (fxmax 24 max-chars)))
         (out (make-string lim #\space)))
    (let lp ((i 0) (j 0) (prev-ws? #t))
      (if (or (fx>= i n) (fx>= j lim))
        (let ((res (substring out 0 j)))
          (if (and (fx< i n) (fx> j 3))
            (string-append (substring res 0 (fx- j 3)) "...")
            res))
        (let* ((c   (string-ref s i))
               (ws? (or (char=? c #\space) (char=? c #\newline) (char=? c #\return) (char=? c #\tab))))
          (cond
            ((and ws? prev-ws?) (lp (fx+ i 1) j #t))
            (ws?                (string-set! out j #\space) (lp (fx+ i 1) (fx+ j 1) #t))
            (else               (string-set! out j c) (lp (fx+ i 1) (fx+ j 1) #f))))))))

(def (%word-set-from-terms (terms : :list))
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t)) terms)
    ht))

(def (%make-anaphoric-ht)
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t))
      '("previous" "earlier" "prior" "above" "before" "compare" "contrast"
        "both" "recall" "remember" "mentioned" "discussed" "reconcile"
        "combine" "synthesize" "together" "first" "second"
        "之前" "前面" "对比" "结合" "综合" "两者" "上述"))
    ht))

(def +ics-anaphoric-cues+ (%make-anaphoric-ht))

(def (%make-stopword-ht)
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t))
      '("about" "according" "after" "again" "answer" "based" "could" "count"
        "describe" "document" "every" "explain" "fewer" "limit" "maximum"
        "measure" "minimum" "other" "please" "question" "restate" "section"
        "should" "since" "state" "still" "their" "there" "these" "thing"
        "think" "those" "through" "under" "using" "where" "which" "while"
        "words" "would" "write"))
    ht))

(def +ics-stopwords+ (%make-stopword-ht))

;; Record completed `(user, assistant)` turns into bounded episodic memory AND wire
;; causal `SUPPORTS` / `RESONATED_WITH` edges in `ws.gql-store` (`ICM-4`).
(def (ics-branch-record-episodic-pairs!
       (ws : ics-branch-workspace)
       (clean-ts : :list)
       (nids : :list)
       (active-cut-ids : :list)
       (max-episodic : :fixnum := 8)
       (max-summary-chars : :fixnum := 96)) => :fixnum
  (using (w ws :- ics-branch-workspace)
    (let ((nt (length clean-ts))
          (added 0))
      (do ((i 0 (fx+ i 1))) ((fx>= (fx+ i 1) nt))
        (let* ((rc-u (list-ref clean-ts i))
               (rc-a (list-ref clean-ts (fx+ i 1))))
          (when (and (string=? (car rc-u) "user")
                     (string=? (car rc-a) "assistant")
                     (fx> (string-length (cdr rc-a)) 0))
            (let ((adig (number->string (c4-fnv1a-64-string (string-append (number->string i) "|" (cdr rc-a))) 16)))
              (unless (hash-key? w.episodic-seen-ht adig)
                (hash-put! w.episodic-seen-ht adig #t)
                (let* ((qtxt (cdr rc-u))
                       (rtxt (cdr rc-a))
                       (summ (%compact-summary rtxt max-summary-chars))
                       (qsum (%compact-summary qtxt 64))
                       (wset (%word-set-from-terms
                               (ics-extract-query-terms (string-append qsum " " rtxt) 48)))
                       (ent  (make-ics-episodic-memory-entry
                               (fx+ (fxquotient i 2) 1) adig active-cut-ids qsum rtxt summ wset))
                       (all  (append w.episodic-entries (list ent)))
                       (trim (if (fx> (length all) max-episodic) (cdr all) all)))
                  (set! w.episodic-entries trim)
                  (set! added (fx+ added 1))
                  (when (ics-org-gql-store? w.gql-store)
                    (ics-org-gql-add-edge! w.gql-store (list-ref nids (fx+ i 1))
                                           (list-ref nids i) 'SUPPORTS 'symbolic-gql))))))))
      added)))

;; Cut-sufficient, defeat-fenced episodic reasoning memory injection (`ICM-4` / `EF-9`).
;; Returns `(values augmented-prompt injected-count mode)`.
(def (ics-branch-maybe-inject-episodic
       (ws : ics-branch-workspace)
       (prompt-text : :string)
       (turns-evicted? : :boolean)
       (retired-ids : :list)
       (mounted-cut-text : :string)
       (max-inject : :fixnum := 2))
  (using (w ws :- ics-branch-workspace)
    (let* ((kept (let lp ((xs w.episodic-entries) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let ((e (:- (car xs) ics-episodic-memory-entry)))
                       (if (and (pair? retired-ids)
                                (ef-branch-intersects-blast? (ics-episodic-memory-entry-cut-ids e) retired-ids))
                         (lp (cdr xs) acc)
                         (lp (cdr xs) (cons e acc))))))))
      (if (or (not turns-evicted?) (null? kept))
        (values prompt-text 0 (if turns-evicted? 'cut-sufficient-skip 'live-kv-sufficient))
        (let* ((qterms  (ics-extract-query-terms prompt-text 48))
               (anaph?  (let lp ((ts qterms))
                          (and (pair? ts)
                               (or (hash-key? +ics-anaphoric-cues+ (car ts))
                                   (lp (cdr ts))))))
               (cut-ws  (if (fx> (string-length mounted-cut-text) 0)
                          (%word-set-from-terms (ics-extract-query-terms mounted-cut-text 256))
                          #f))
               (novel-q (let lp ((ts qterms) (acc '()))
                          (if (null? ts) acc
                            (let ((t (car ts)))
                              (if (and (fx>= (string-length t) 4)
                                       (not (hash-key? +ics-stopwords+ t))
                                       (or (not cut-ws) (not (hash-key? cut-ws t))))
                                (lp (cdr ts) (cons t acc))
                                (lp (cdr ts) acc))))))
               (scored  (map (lambda (e)
                               (let* ((ew (ics-episodic-memory-entry-word-set (:- e ics-episodic-memory-entry)))
                                      (sc (let slp ((ts novel-q) (n 0))
                                            (if (null? ts) n
                                              (slp (cdr ts) (if (hash-key? ew (car ts)) (fx+ n 1) n))))))
                                 (cons sc e)))
                             kept))
               (best-ov (let lp ((xs scored) (m 0))
                          (if (null? xs) m (lp (cdr xs) (fxmax m (:- (caar xs) :fixnum)))))))
          (let-values (((mode n-inj) (ics-episodic-memory-mode turns-evicted? (length kept) anaph? best-ov max-inject)))
            (if (or (eq? mode 'live-kv-sufficient) (eq? mode 'cut-sufficient-skip) (fx<= n-inj 0))
              (values prompt-text 0 mode)
              (let* ((chosen
                       (if (eq? mode 'novel-overlap-inject)
                         (let ((pos (let lp ((xs (reverse scored)) (acc '()))
                                      (if (or (null? xs) (fx>= (length acc) n-inj))
                                        (reverse acc)
                                        (if (fx> (:- (caar xs) :fixnum) 0)
                                          (lp (cdr xs) (cons (cdar xs) acc))
                                          (lp (cdr xs) acc))))))
                           (if (pair? pos) pos
                             (let ((n (length kept))) (if (fx> n n-inj) (list-tail kept (fx- n n-inj)) kept))))
                         (let ((n (length kept))) (if (fx> n n-inj) (list-tail kept (fx- n n-inj)) kept))))
                     (lines (map (lambda (e)
                                   (let ((r (:- e ics-episodic-memory-entry)))
                                     (string-append "T" (number->string (ics-episodic-memory-entry-turn-idx r))
                                                    ": " (ics-episodic-memory-entry-summary r))))
                                 chosen)))
                (values (string-append "[ICS Episodic Memory] " (string-join lines " | ") "\n" prompt-text)
                        (length chosen) mode)))))))))

;; Render newly woken ICS L3 focal delta section(s) cleanly for append-only Turn-k injection (`ICM-1`).
(def (ics-format-delta-sections (idx : ics-section-inverted-index) (delta-ids : :list)) => :string
  (if (null? delta-ids)
    ""
    (let ((chunks
            (let lp ((ids delta-ids) (acc '()))
              (if (null? ids)
                (reverse acc)
                (let ((sp (ics-inverted-index-lookup-spec idx (:- (car ids) :string))))
                  (if (ics-org-element-section-spec? sp)
                    (lp (cdr ids) (cons (ics-org-element-section-spec-raw-text (:- sp ics-org-element-section-spec)) acc))
                    (lp (cdr ids) acc)))))))
      (if (null? chunks)
        ""
        (string-append "[ICS Focal Delta]\n"
                       (apply string-append chunks)
                       "[/ICS Focal Delta]\n")))))
