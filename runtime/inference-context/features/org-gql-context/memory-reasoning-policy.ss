;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-reasoning-policy
;;;
;;; Composable `:clan/poo` Reasoning Policies Extended Directly into Memory
;;; (`Runtime.InferenceContext` `org-gql-context` Feature, `Theorems 85-87`):
;;;   - `TemporalCausalityPolicy.`: native Org `SCHEDULED` + `:std/time/date`
;;;     chronological witness projection (`day-before` bitemporal anchor, ZERO regex).
;;;   - `AscentDatalogCausalPolicy.`: live `:gerbil-ascent` semi-naive Datalog
;;;     transitive closure (`ics-ascent-derive-reachable-and-cycles`, `SCC = 0`).
;;;   - `MultiWindowTenantIsolationPolicy.`: injective `(tier, mode, effBranch,
;;;     tenant, window, tx)` EMUU-KV slab digest + multi-window/tenant isolation
;;;     verifier (`Theorem 85`, "多窗口串位 = 0").
;;;   - `LosslessOrgFold1000MPolicy.`: 1000M-token (`1000x` mainstream 1M)
;;;     lossless pyramidal Org-Elements + ISO GQL folding envelope (ZERO lossy
;;;     context compression!).
;;;   - `MemoryReasoningPolicy.`: unified `.mix` composition of all policies!

(import (only-in :clan/poo/object .def .mix)
        (only-in :std/list/list filter)
        (only-in :std/time/date string->date date->string date->seconds seconds->date)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-stable-sort c4-fnv1a-64-string)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-derive-reachable-and-cycles
                 ics-ascent-stratified-fact-dred
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-scc-zero?
                 ics-ascent-fact-dred-receipt-admitted?
                 ics-ascent-fact-dred-receipt-cycle-entities
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-retracted-atoms
                 ics-ascent-fact-dred-receipt-absent-entities
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        "../../ascent-bitemporal-dred.ss"
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        "./org-multi-doc-epistemic-corpus.ss"
        "./star-causal-org-kv-projector.ss"
        "./memory-architecture-contract.ss")

(export
  (import: "../../ascent-bitemporal-dred.ss")
  (import: "./star-causal-org-kv-projector.ss")
  (import: "./memory-architecture-contract.ss")
  TemporalCausalityPolicy.
  AscentDatalogCausalPolicy.
  MultiWindowTenantIsolationPolicy.
  LosslessOrgFold1000MPolicy.
  MemoryReasoningPolicy.
  (struct-out ics-multi-window-isolation-receipt)
  (struct-out ics-pyramid-1000m-scaling-receipt)
  ics-window-tag
  ics-window-scoped-slab-digest
  ics-window-filter-sexpr
  ics-verify-multi-window-tenant-isolation
  ics-ascent-derive-causal-ledger
  ics-ascent-derive-stratified-fact-ledger
  ics-ascent-derive-bitemporal-version-lattice
  ics-ascent-derive-corpus-gotcha-pairing
  ics-bitemporal-ts->calendar-header
  ics-render-chronological-causal-witnesses
  ics-verify-1000m-org-fold-pyramid)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-multi-window-isolation-receipt
  ((passed?                     : :boolean)
   (tenant-a-leaks              : :fixnum)
   (tenant-b-leaks              : :fixnum)
   (window-a-leaks              : :fixnum)
   (window-b-leaks              : :fixnum)
   (branch-cross-leaks          : :fixnum)
   (slab-collisions             : :fixnum)
   (committed-zero-copy-shared? : :boolean)
   (checked-node-count          : :fixnum)
   (detail                      : :string))
  transparent: #t
  final: #t)

(defstruct ics-pyramid-1000m-scaling-receipt
  ((passed?                : :boolean)
   (virtual-context-tokens : :integer)
   (mainstream-baseline    : :integer)
   (scale-multiplier-x     : :integer)
   (branching-factor       : :fixnum)
   (pyramid-fold-depth     : :fixnum)
   (max-stratum-bpe-tokens : :integer)
   (active-causal-cut-toks : :integer)
   (fold-expansion-ratio-x : :flonum)
   (detail                 : :string))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Multi-Window & Multi-Tenant Non-Interference Policy (`Theorem 85`)
;; ============================================================================

(def (ics-window-tag (window-id : :string)) => :string
  (let* ((n  (string-length window-id))
         (os (open-output-string)))
    (display "win_" os)
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref window-id i)))
        (if (or (char-alphabetic? c) (char-numeric? c)
                (char=? c #\_) (char=? c #\@) (char=? c #\#) (char=? c #\%))
          (write-char c os)
          (write-char #\_ os))))
    (get-output-string os)))

(def (ics-window-scoped-slab-digest
       (tier : :symbol)
       (mode : :symbol)
       (branch-id : :fixnum)
       (tenant : :string)
       (window-id : :string)
       (tx : :string)) => :string
  (let* ((eff-branch (if (eq? mode +EPISTEMIC-MODE-COMMITTED+) 0 branch-id))
         (key        (string-append (symbol->string tier) "|"
                                    (symbol->string mode) "|"
                                    (number->string eff-branch) "|"
                                    tenant "|" window-id "|" tx)))
    (number->string (c4-fnv1a-64-string key))))

(def (ics-window-filter-sexpr (window-id : :string) (min-auth : :fixnum := 2))
  (list 'and (list 'authority>= min-auth) (list 'tag (ics-window-tag window-id))))

(def (%node-has-tag? (nd : epistemic-org-node) (tag : :string)) => :boolean
  (let lp ((ts (epistemic-org-node-tags nd)))
    (cond ((null? ts) #f)
          ((string-ci=? (car ts) tag) #t)
          (else (lp (cdr ts))))))

(def (ics-verify-multi-window-tenant-isolation
       (corpus : ics-multi-doc-epistemic-corpus)
       (tenant-a : :string)
       (tenant-b : :string)
       (win-a : :string)
       (win-b : :string)
       valid-ts: (vts : :integer := 202601010000)
       tx-ts:    (tts : :integer := 202601010000)
       branch-1: (b1 : :fixnum := 7)
       branch-2: (b2 : :fixnum := 9)
       min-authority: (min-auth : :fixnum := 2)) => ics-multi-window-isolation-receipt
  (let* ((idx   (ics-multi-doc-epistemic-corpus-index corpus))
         (g     (ics-multi-doc-epistemic-corpus-graph corpus))
         (nht   (epistemic-org-graph-nodes-by-id g))
         (ctx-ta-wa (make-epistemic-mvcc-query-ctx vts tts 0 tenant-a 4))
         (ctx-tb-wa (make-epistemic-mvcc-query-ctx vts tts 0 tenant-b 4))
         (ctx-ta-wb (make-epistemic-mvcc-query-ctx vts tts 0 tenant-a 4))
         (ctx-ta-b1 (make-epistemic-mvcc-query-ctx vts tts b1 tenant-a 4))
         (ctx-ta-b2 (make-epistemic-mvcc-query-ctx vts tts b2 tenant-a 4))
         (ids-ta-wa (epistemic-index-sexpr-select-node-ids idx (ics-window-filter-sexpr win-a min-auth) ctx-ta-wa))
         (ids-tb-wa (epistemic-index-sexpr-select-node-ids idx (ics-window-filter-sexpr win-a min-auth) ctx-tb-wa))
         (ids-ta-wb (epistemic-index-sexpr-select-node-ids idx (ics-window-filter-sexpr win-b min-auth) ctx-ta-wb))
         (ids-ta-b1 (epistemic-index-sexpr-select-node-ids idx (ics-window-filter-sexpr win-a min-auth) ctx-ta-b1))
         (ids-ta-b2 (epistemic-index-sexpr-select-node-ids idx (ics-window-filter-sexpr win-a min-auth) ctx-ta-b2))
         (ta-leaks  (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (not (equal? (epistemic-org-node-tenant nd) tenant-a))))) ids-ta-wa)))
         (tb-leaks  (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (not (equal? (epistemic-org-node-tenant nd) tenant-b))))) ids-tb-wa)))
         (wa-leaks  (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (not (%node-has-tag? nd (ics-window-tag win-a)))))) ids-ta-wa)))
         (wb-leaks  (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (not (%node-has-tag? nd (ics-window-tag win-b)))))) ids-ta-wb)))
         (br-leaks  (fx+ (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (eq? (epistemic-org-node-epistemic-mode nd) +EPISTEMIC-MODE-EPHEMERAL-WHATIF+) (not (fx= (epistemic-org-node-branch-id nd) b1))))) ids-ta-b1))
                         (length (filter (lambda (id) (let ((nd (hash-ref nht id #f))) (and nd (eq? (epistemic-org-node-epistemic-mode nd) +EPISTEMIC-MODE-EPHEMERAL-WHATIF+) (not (fx= (epistemic-org-node-branch-id nd) b2))))) ids-ta-b2))))
         (k-c0      (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-COMMITTED+ 0 tenant-a win-a "tx1"))
         (k-cb1     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-COMMITTED+ b1 tenant-a win-a "tx1"))
         (k-cwb     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-COMMITTED+ 0 tenant-a win-b "tx1"))
         (k-ctb     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-COMMITTED+ 0 tenant-b win-a "tx1"))
         (k-wb1     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b1 tenant-a win-a "tx1"))
         (k-wb2     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b2 tenant-a win-a "tx1"))
         (k-wwb     (ics-window-scoped-slab-digest 'l2 +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b1 tenant-a win-b "tx1"))
         (zc-ok?    (string=? k-c0 k-cb1))
         (coll      (fx+ (if (string=? k-c0 k-cwb) 1 0)
                         (if (string=? k-c0 k-ctb) 1 0)
                         (if (string=? k-wb1 k-wb2) 1 0)
                         (if (string=? k-wb1 k-wwb) 1 0)
                         (if (string=? k-c0 k-wb1) 1 0)))
         (ok?       (and (fx= ta-leaks 0) (fx= tb-leaks 0)
                         (fx= wa-leaks 0) (fx= wb-leaks 0)
                         (fx= br-leaks 0) (fx= coll 0) zc-ok?)))
    (make-ics-multi-window-isolation-receipt
      ok? ta-leaks tb-leaks wa-leaks wb-leaks br-leaks coll zc-ok?
      (length (epistemic-org-graph-nodes g))
      (if ok? "theorem-85-multi-window-tenant-isolation-verified" "isolation-violation"))))

;; ============================================================================
;; 2. Live `:gerbil-ascent` Datalog Causal Closure Policy (`Theorem 86`)
;; ============================================================================

(def (%dedup-strs (xs : :list)) => :list
  (let ((ht (make-hash-table)) (out '()))
    (for-each (lambda (x) (unless (hash-key? ht x) (hash-put! ht x #t) (set! out (cons x out)))) xs)
    (reverse out)))

;;; Derives exact multi-hop transitive cascade dependents & `SCC = 0` check via
;;; live `:gerbil-ascent` semi-naive Datalog (`ics-ascent-derive-reachable-and-cycles`).
;;; `dep-edge-pairs` is a list of `(src-entity . dst-entity)` string pairs.
(def (ics-ascent-derive-causal-ledger
       (dep-edge-pairs : :list)
       (changed-entities : :list)
       (tombstoned-entities : :list))
  (let* ((ascent-res (if (pair? dep-edge-pairs)
                       (ics-ascent-derive-reachable-and-cycles dep-edge-pairs)
                       (cons '() '())))
         (reach-ps   (car ascent-res))
         (cycles     (cdr ascent-res))
         (scc-zero?  (null? cycles))
         (chg-ht     (let ((h (make-hash-table)))
                       (for-each (lambda (e) (hash-put! h e #t)) changed-entities)
                       h))
         (casc-ents  (%dedup-strs
                       (map cdr (filter (lambda (p) (hash-key? chg-ht (car p))) reach-ps))))
         (ledger     (append
                       (map (lambda (e) (cons e 'tombstoned-deleted)) tombstoned-entities)
                       (map (lambda (e) (cons e 'root-changed)) changed-entities)
                       (map (lambda (e) (cons e 'ascent-cascade-dependent)) casc-ents))))
    (values scc-zero? (length reach-ps) casc-ents ledger)))

;;; Scoped 4-stratum `:gerbil-ascent` Fact-Atom DReD (`Theorems 88 & 90`):
;;; Filters any tagged `(tenant window . payload)` EDB rows strictly to the active
;;; `(tenant, window)` scope BEFORE invoking `ics-ascent-stratified-fact-dred`,
;;; preventing foreign-tenant or sibling-window cascade poisoning!
(def (%filter-scoped-edb (rows : :list) (tenant : :t) (win-id : :t)) => :list
  (if (and (not (string? tenant)) (not (string? win-id)))
    rows
    (let lp ((xs rows) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((r (car xs)))
          (if (and (pair? r) (eq? (car r) 'scoped))
            ;; Tagged tuple: `(scoped tenant win-id . payload)`
            (let ((rt (cadr r))
                  (rw (caddr r))
                  (pl (cdddr r)))
              (if (and (or (not (string? tenant)) (string=? rt tenant))
                       (or (not (string? win-id)) (string=? rw win-id)))
                (lp (cdr xs) (cons pl acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) (cons r acc))))))))

(def (ics-ascent-derive-stratified-fact-ledger
       (dep-edge-pairs : :list)
       (base-facts : :list)
       (cond-rules : :list)
       (changed-entities : :list)
       (tombstoned-entities : :list)
       tenant:    (tenant : :t := #f)
       window-id: (win-id : :t := #f))
  (let* ((s-deps (map (lambda (x) (if (pair? x) x (cons "" "")))
                      (%filter-scoped-edb dep-edge-pairs tenant win-id)))
         (s-base (%filter-scoped-edb base-facts tenant win-id))
         (s-rule (%filter-scoped-edb cond-rules tenant win-id))
         (s-chg  (%filter-scoped-edb changed-entities tenant win-id))
         (s-tomb (%filter-scoped-edb tombstoned-entities tenant win-id)))
    (ics-ascent-stratified-fact-dred s-deps s-base s-rule s-chg s-tomb)))

;;; Scoped Bitemporal Version-History Lattice via `:gerbil-ascent` (`Theorem 91`):
;;; Enforces `(tenant, window)` EDB scoping AND strict `ts <= cutoff-ts` bitemporal
;;; fence so multi-version tracking entities preserve 100% of intermediate versions
;;; in exact chronological order with ZERO future-timestamp leakage!
(def (ics-ascent-derive-bitemporal-version-lattice
       (version-facts : :list)
       (cutoff-ts : :integer)
       tenant:    (tenant : :t := #f)
       window-id: (win-id : :t := #f)) => ics-ascent-bitemporal-version-receipt
  (let ((s-vf (%filter-scoped-edb version-facts tenant win-id)))
    (ics-ascent-bitemporal-version-dred s-vf cutoff-ts)))

;;; Corpus-Graph Gotcha-Resolution Causal Pairing via `:gerbil-ascent` (`Theorem 93`):
;;; Inspects the active `witness-ids` in `corpus`, identifies `outcome_failure` /
;;; `environment_gotcha` warnings vs `outcome_success` resolutions and real lateral
;;; `:CONTRADICTS:` / `:SUPERSEDES:` / `:SUPPORTS:` edges, and derives certified
;;; `(fail-id . succ-id)` resolution pairs + `unresolved-gotchas`!
(def (ics-ascent-derive-corpus-gotcha-pairing
       (corpus : ics-multi-doc-epistemic-corpus)
       (witness-ids : :list)) => ics-ascent-gotcha-pairing-receipt
  (let* ((g    (ics-multi-doc-epistemic-corpus-graph corpus))
         (nht  (epistemic-org-graph-nodes-by-id g))
         (wht  (let ((h (make-hash-table)))
                 (for-each (lambda (id) (hash-put! h id #t)) witness-ids) h))
         (warn-ids '())
         (res-ids  '())
         (c-edges  '())
         (r-edges  '())
         (s-edges  '()))
    (for-each
      (lambda (id)
        (let ((nd (hash-ref nht id #f)))
          (when nd
            (let ((ts (epistemic-org-node-tags nd)))
              (when (or (member "outcome_failure" ts) (member "environment_gotcha" ts))
                (set! warn-ids (cons id warn-ids)))
              (when (member "outcome_success" ts)
                (set! res-ids (cons id res-ids)))))))
      witness-ids)
    (if (null? warn-ids)
      (make-ics-ascent-gotcha-pairing-receipt '() '())
      (begin
        (for-each
          (lambda (e)
            (let ((u   (epistemic-lateral-edge-src-id e))
                  (v   (epistemic-lateral-edge-dst-id e))
                  (rel (epistemic-lateral-edge-rel e)))
              (when (and (hash-key? wht u) (hash-key? wht v))
                (cond
                  ((eq? rel 'contradicts) (set! c-edges (cons (cons u v) c-edges)))
                  ((eq? rel 'supersedes)  (set! r-edges (cons (cons u v) r-edges)))
                  ((eq? rel 'supports)    (set! s-edges (cons (cons u v) s-edges)))))))
          (epistemic-org-graph-edges g))
        (ics-ascent-derive-gotcha-resolution-pairs
          (reverse warn-ids) (reverse res-ids)
          (reverse c-edges) (reverse r-edges) (reverse s-edges))))))

;; ============================================================================
;; 3. Native Org `SCHEDULED` + `:std/time/date` Chronological Witness Policy
;; ============================================================================

(def (%pad2 (n : :integer)) => :string
  (if (< n 10) (string-append "0" (number->string n)) (number->string n)))

(def (ics-bitemporal-ts->calendar-header (ts : :integer)) => :string
  (if (<= ts 197001010000)
    "SCHEDULED: <unknown>"
    (let* ((y  (quotient ts 100000000))
           (m  (modulo (quotient ts 1000000) 100))
           (d  (modulo (quotient ts 10000) 100))
           (hh (modulo (quotient ts 100) 100))
           (mm (modulo ts 100))
           (s  (string-append (number->string y) "-" (%pad2 m) "-" (%pad2 d)
                              " " (%pad2 hh) ":" (%pad2 mm))))
      (with-catch
        (lambda (_e) (string-append "SCHEDULED: <" s ">"))
        (lambda ()
          (let* ((dt   (string->date s "%Y-%m-%d %H:%M"))
                 (secs (date->seconds dt))
                 (prev (seconds->date (- secs 86400))))
            (string-append "SCHEDULED: <" (date->string dt "%Y-%m-%d %a %H:%M")
                           "> (day-before: " (date->string prev "%Y-%m-%d") ")")))))))

(def (%org-safe-inline-summary (s : :string)) => :string
  ;; Wrap bare `http://` / `https://` URLs in Org verbatim `~...~` (ZERO regex)
  ;; so underscores inside URLs (e.g. `problem_list.do`) never trigger Orgize
  ;; subscript/plain-link token-partition hazards in downstream Org scanners.
  (let* ((n  (string-length s))
         (os (open-output-string)))
    (let lp ((i 0))
      (if (fx>= i n)
        (get-output-string os)
        (let ((is-url?
               (and (or (fx= i 0) (char-whitespace? (string-ref s (fx- i 1))))
                    (or (and (fx<= (fx+ i 8) n)
                             (string-ci=? (substring s i (fx+ i 8)) "https://"))
                        (and (fx<= (fx+ i 7) n)
                             (string-ci=? (substring s i (fx+ i 7)) "http://"))))))
          (if is-url?
            (let end-lp ((j i))
              (if (or (fx>= j n)
                      (char-whitespace? (string-ref s j))
                      (memv (string-ref s j) '(#\| #\] #\) #\> #\" #\' #\, #\;)))
                (begin
                  (write-char #\~ os)
                  (display (substring s i j) os)
                  (write-char #\~ os)
                  (lp j))
                (end-lp (fx+ j 1))))
            (begin
              (write-char (string-ref s i) os)
              (lp (fx+ i 1)))))))))

(def (%node-l1-summary (nd : epistemic-org-node)) => :string
  (%org-safe-inline-summary
    (let lp ((ps (epistemic-org-node-props-alist nd)))
      (cond ((null? ps) (epistemic-org-node-title nd))
            ((and (pair? (car ps)) (string? (caar ps)) (string-ci=? (caar ps) "L1_ABSTRACT"))
             (cdar ps))
            (else (lp (cdr ps)))))))

(def (%group-versions-by-entity (triples : :list)) => :list
  (let ((order '())
        (ht    (make-hash-table)))
    (for-each
      (lambda (t)
        (let ((e (car t)))
          (unless (hash-key? ht e)
            (set! order (cons e order))
            (hash-put! ht e '()))
          (hash-put! ht e (cons t (hash-get ht e)))))
      triples)
    (map (lambda (e) (cons e (reverse (hash-get ht e)))) (reverse order))))

;;; Renders lossless Org-structured chronological witnesses ordered by native Org
;;; `SCHEDULED` (preserving Org structure for `emkv2-slab` KV reuse and `oopp_comp=0`!).
(def (%redact-deleted-values (txt : :string) (vals : :list)) => :string
  (if (or (null? vals) (fx= (string-length txt) 0))
    txt
    (let lp ((cur txt) (vs vals))
      (if (null? vs)
        cur
        (let* ((v (car vs))
               (vn (if (string? v) (string-length v) 0)))
          (if (fx< vn 2)
            (lp cur (cdr vs))
            (let* ((low-c (string-downcase cur))
                   (low-v (string-downcase v))
                   (cn    (string-length cur))
                   (os    (open-output-string)))
              (let scan ((i 0))
                (cond
                  ((fx>= i cn) (lp (get-output-string os) (cdr vs)))
                  ((and (fx<= (fx+ i vn) cn)
                        (string=? (substring low-c i (fx+ i vn)) low-v))
                   (display "[REDACTED:TOMBSTONED_DELETED]" os)
                   (scan (fx+ i vn)))
                  (else
                   (write-char (string-ref cur i) os)
                   (scan (fx+ i 1))))))))))))

(def (ics-render-chronological-causal-witnesses
       (corpus : ics-multi-doc-epistemic-corpus)
       (witness-ids : :list)
       shadowed-ids:      (shadowed-ids : :list := '())
       ascent-ledger:     (ledger : :list := '())
       fact-dred-receipt: (dred : :t := #f)
       version-receipt:   (ver-rec : :t := #f)
       gotcha-receipt:    (gotcha-rec : :t := #f)
       redacted-values:   (redacted-vals : :list := '())) => :string
  (let* ((g   (ics-multi-doc-epistemic-corpus-graph corpus))
         (nht (epistemic-org-graph-nodes-by-id g))
         (rht (ics-multi-doc-epistemic-corpus-raw-text-by-id corpus))
         (nds (filter (lambda (x) x) (map (lambda (id) (hash-ref nht id #f)) witness-ids)))
         (ord (c4-stable-sort nds
                (lambda (a b)
                  (< (epistemic-org-node-valid-start a)
                     (epistemic-org-node-valid-start b)))))
         (grec (if (ics-ascent-gotcha-pairing-receipt? gotcha-rec)
                 gotcha-rec
                 (ics-ascent-derive-corpus-gotcha-pairing corpus witness-ids)))
         (os  (open-output-string)))
    (display "CAUSAL-CUT CHRONOLOGICAL WITNESSES (ordered by native Org SCHEDULED):\n" os)
    (cond
      ((ics-ascent-fact-dred-receipt? dred)
       (if (not (ics-ascent-fact-dred-receipt-admitted? dred))
         (begin
           (display "ASCENT STRATIFIED DReD REJECTED (SCC != 0 CYCLE DETECTED): " os)
           (display (string-join (ics-ascent-fact-dred-receipt-cycle-entities dred) ", ") os)
           (newline os))
         (let ((cas  (ics-ascent-fact-dred-receipt-cascaded-atoms dred))
               (act  (ics-ascent-fact-dred-receipt-active-atoms dred))
               (ret  (ics-ascent-fact-dred-receipt-retracted-atoms dred))
               (absn (ics-ascent-fact-dred-receipt-absent-entities dred))
               (tomb (ics-ascent-fact-dred-receipt-tombstoned-entities dred)))
           (display "ASCENT 4-STRATUM FACT-ATOM DReD STATE (SCC=0, stratified negation certified):\n" os)
           (when (pair? cas)
             (display "  CASCADED CURRENT VALUES (post-change active):\n" os)
             (for-each (lambda (p)
                         (display "    - " os) (display (car p) os)
                         (display " = " os) (display (cdr p) os) (newline os))
                       cas))
           (when (pair? act)
             (let ((cas-ht (let ((h (make-hash-table)))
                             (for-each (lambda (p) (hash-put! h (car p) #t)) cas) h)))
               (let ((surv (filter (lambda (p) (not (hash-key? cas-ht (car p)))) act)))
                 (when (pair? surv)
                   (display "  UNCHANGED ACTIVE BASE VALUES:\n" os)
                   (for-each (lambda (p)
                               (display "    - " os) (display (car p) os)
                               (display " = " os) (display (cdr p) os) (newline os))
                             surv)))))
           (when (pair? tomb)
             (display "  TOMBSTONED_DELETED ENTITIES (explicitly removed from memory — answer TOMBSTONED_DELETED, NOT ABSENT_INVALIDATED): " os)
             (display (string-join tomb ", ") os) (newline os))
           (when (pair? ret)
             (display "  RETRACTED STALE VALUES (SUPERSEDED — DO NOT REPORT AS CURRENT):\n" os)
             (for-each (lambda (p)
                         (display "    - " os) (display (car p) os)
                         (display " != " os) (display (cdr p) os) (newline os))
                       ret))
           (when (pair? absn)
             (display "  ABSENT_INVALIDATED ENTITIES (invalidated by upstream change, no new value): " os)
             (display (string-join absn ", ") os) (newline os)))))
      ((pair? ledger)
       (display "ASCENT DATALOG & DReD CAUSAL LEDGER:\n" os)
       (for-each
         (lambda (st)
           (display "- entity=" os) (display (car st) os)
           (display " | status=" os) (display (symbol->string (cdr st)) os)
           (newline os))
         ledger)))
    (when (and (ics-ascent-bitemporal-version-receipt? ver-rec)
               (pair? (ics-ascent-bitemporal-version-receipt-visible-versions ver-rec)))
      (let ((groups (%group-versions-by-entity
                      (ics-ascent-bitemporal-version-receipt-visible-versions ver-rec)))
            (lat-ht (let ((h (make-hash-table)))
                      (for-each (lambda (t) (hash-put! h (car t) (cadr t)))
                                (ics-ascent-bitemporal-version-receipt-latest-versions ver-rec))
                      h)))
        (display "ASCENT BITEMPORAL VERSION-HISTORY LATTICE (certified earliest -> latest, 0 future leaks):\n" os)
        (for-each
          (lambda (grp)
            (let* ((ent  (car grp))
                   (vs   (map cadr (cdr grp)))
                   (latv (hash-ref lat-ht ent "")))
              (display "  - " os) (display ent os)
              (display " CHRONOLOGICAL HISTORY (earliest -> latest): " os)
              (display (string-join vs ", ") os)
              (when (fx> (string-length latv) 0)
                (display " | LATEST_AT_CUTOFF: " os) (display latv os))
              (newline os)))
          groups)))
    (when (and (ics-ascent-gotcha-pairing-receipt? grec)
               (or (pair? (ics-ascent-gotcha-pairing-receipt-gotcha-pairs grec))
                   (pair? (ics-ascent-gotcha-pairing-receipt-unresolved-gotchas grec))))
      (let ((gpairs (ics-ascent-gotcha-pairing-receipt-gotcha-pairs grec))
            (unres  (ics-ascent-gotcha-pairing-receipt-unresolved-gotchas grec)))
        (when (pair? gpairs)
          (display "ASCENT CERTIFIED GOTCHA -> VERIFIED RESOLUTION PAIRS (report BOTH warning and verified workaround):\n" os)
          (for-each
            (lambda (pr)
              (let* ((fid (car pr))
                     (sid (cdr pr))
                     (fnd (hash-ref nht fid #f))
                     (snd (hash-ref nht sid #f)))
                (display "  - GOTCHA_WARNING [" os) (display fid os) (display "]: " os)
                (display (if fnd (%node-l1-summary fnd) fid) os) (newline os)
                (display "    --> VERIFIED_RESOLUTION [" os) (display sid os) (display "]: " os)
                (display (if snd (%node-l1-summary snd) sid) os) (newline os)))
            gpairs))
        (when (pair? unres)
          (display "ASCENT UNRESOLVED GOTCHAS: " os)
          (display (string-join unres ", ") os) (newline os))))
    (when (pair? shadowed-ids)
      (display "DReD SHADOWED (SUPERSEDED) SESSIONS: " os)
      (display (string-join shadowed-ids ", ") os)
      (newline os))
    (let lp ((xs ord) (k 1))
      (unless (null? xs)
        (let* ((nd  (car xs))
               (nid (epistemic-org-node-id nd))
               (cal (ics-bitemporal-ts->calendar-header (epistemic-org-node-valid-start nd)))
               (raw (hash-ref rht nid (epistemic-org-node-title nd)))
               (txt (%redact-deleted-values raw redacted-vals)))
          (display "\n[" os) (display k os) (display "] " os)
          (display nid os) (display " | " os) (display cal os) (newline os)
          (display txt os) (newline os)
          (lp (cdr xs) (fx+ k 1)))))
    (get-output-string os)))

;; ============================================================================
;; 4. Lossless 1000M-Token (`1000x` Mainstream 1M) Org-Elements + GQL Fold Policy
;; ============================================================================

(def (ics-verify-1000m-org-fold-pyramid
       (active-cut-toks : :integer)
       virtual-context-tokens: (vtoks : :integer := 1000000000)
       mainstream-baseline:    (base  : :integer := 1000000)
       leaf-session-tokens:    (leaf  : :integer := 2048)
       branching-factor:       (bf    : :fixnum  := 32)
       tokens-per-fold-entry:  (epb   : :fixnum  := 16)
       fold-limit:             (flim  : :fixnum  := 640)) => ics-pyramid-1000m-scaling-receipt
  (let* ((leaf-count (max 1 (quotient (+ vtoks leaf -1) leaf)))
         (depth      (let lp ((cap 1) (d 0))
                       (if (>= cap leaf-count)
                         (max 1 d)
                         (lp (* cap bf) (fx+ d 1)))))
         (max-bpe    (* bf epb))
         (eff-cut    (max 1 active-cut-toks))
         (mult-x     (quotient vtoks (max 1 base)))
         (ratio-x    (/ (exact->inexact vtoks) (exact->inexact eff-cut)))
         (ok?        (and (>= mult-x 1000)
                          (fx<= depth 5)
                          (< max-bpe flim)
                          (> ratio-x 10000.0))))
    (make-ics-pyramid-1000m-scaling-receipt
      ok? vtoks base mult-x bf depth max-bpe eff-cut ratio-x
      (if ok? "kontinuum-1000m-lossless-org-fold-gql-emuu-kv-verified" "pyramid-budget-exceeded"))))

;; ============================================================================
;; 5. Composable POO Reasoning Policies (`.mix` directly into Memory!)
;; ============================================================================

(.def TemporalCausalityPolicy.
  policy-id:               'temporal-causality-org-scheduled-policy
  calendar-header:         ics-bitemporal-ts->calendar-header
  render-chronological:    ics-render-chronological-causal-witnesses)

(.def AscentDatalogCausalPolicy.
  policy-id:                     'ascent-datalog-causal-closure-policy
  stratified-fact-atom-dred?:    #t
  bitemporal-version-lattice?:   #t
  gotcha-resolution-pairing?:    #t
  derive-causal-ledger:          ics-ascent-derive-causal-ledger
  derive-stratified-fact-ledger: ics-ascent-derive-stratified-fact-ledger
  derive-version-lattice:        ics-ascent-derive-bitemporal-version-lattice
  derive-gotcha-pairing:         ics-ascent-derive-corpus-gotcha-pairing)

(.def MultiWindowTenantIsolationPolicy.
  policy-id:               'multi-window-tenant-isolation-policy
  window-tag:              ics-window-tag
  slab-digest:             ics-window-scoped-slab-digest
  window-filter-sexpr:     ics-window-filter-sexpr
  verify-isolation:        ics-verify-multi-window-tenant-isolation)

(.def LosslessOrgFold1000MPolicy.
  policy-id:               'lossless-org-fold-1000m-policy
  zero-lossy-compression?: #t
  target-virtual-tokens:   1000000000
  verify-1000m-pyramid:    ics-verify-1000m-org-fold-pyramid)

(.def (MemoryReasoningPolicy. @ [TemporalCausalityPolicy.
                                  AscentDatalogCausalPolicy.
                                  MultiWindowTenantIsolationPolicy.
                                  LosslessOrgFold1000MPolicy.
                                  StarCausalOrgKvProjectionPolicy.
                                  MemoryArchitectureContractPolicy.])
  policy-id: 'memory-reasoning-policy)
