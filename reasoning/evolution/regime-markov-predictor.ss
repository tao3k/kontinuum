;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Bounded 2nd-Order -> 1st-Order Backoff
;;; Regime Markov Predictor, Convex Lane-Weight Blender & Per-Peer Sybil Quota
;;; (`runtime/evolution/regime-markov-predictor.ss`, ADR-0074 Phases 45–48).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO hardcoded regime enums):
;;;   - `blend-lane-weights-convex`: exact-sum, convex-hull-preserving N-lane blend
;;;     (`RegimeMemoryAgingAndAntiFlap.lean` Thms 4–5).
;;;   - `update-adaptive-prestage-alpha`: closed-loop hit/miss pre-staging alpha
;;;     with 7-miss zero-overhead shutdown & single-hit recovery (Thms 8–10, 12).
;;;   - `make-regime-markov-table`: bounded exponentially-decaying 1st-order AND
;;;     2nd-order `(prev, cur) -> next` Markov predictor with automatic 2nd->1st
;;;     backoff (Thm 15) and cross-epoch per-`(from, origin)` federated transition
;;;     Sybil quota blocking single-peer flooding across arbitrary epochs (Thms 11, 13–14).

(import :std/sync/atomic
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto)

(export blend-lane-weights-convex
        update-adaptive-prestage-alpha
        scale-alpha-by-confidence-x100
        markov-regime-id-valid?
        encode-order2-transition-hint
        parse-transition-hint
        regime-markov-table
        regime-markov-table?
        regime-markov-table-invariants-ok?
        new-regime-markov-table
        markov-record-local!
        markov-seed-federated!
        markov-seed-federated-hint!
        markov-mark-row-drift!
        markov-clear-row-drift!
        markov-row-drifting?
        markov-drifting-row-count
        markov-drift-ttl-expirations
        markov-tx2-key
        markov-predict-backoff
        markov-next-gossip-hint!
        markov-export-json
        markov-restore-json!
        markov-sybil-blocks
        markov-conflict-blocks
        markov-shield-thaws
        markov-tx1-row-count
        markov-tx1-evictions
        markov-tx2-row-count
        markov-tx2-evictions)

(declare (block) (standard-bindings) (extended-bindings))

;; Pure-integer exact-sum & convex-hull-preserving N-lane weight blend
;; (`RegimeMemoryAgingAndAntiFlap.lean` Thms 4–5):
;;   - `alpha-x100 = 0` -> exact `lw-cur`; `alpha-x100 = 100` -> exact `lw-next`.
;;   - For every lane `i`, `min(c_i, n_i) <= out_i <= max(c_i, n_i)` (strictly preserves
;;     every lane's floor & never overshoots either endpoint) AND `sum(out) == sum(lw-cur)`!
(def (blend-lane-weights-convex (lw-cur : :list)
                                (lw-next : :list)
                                (alpha-x100 : :integer := 30))
  => :list
  (let ((a (max 0 (min 100 alpha-x100))))
    (cond
     ((or (null? lw-cur) (null? lw-next) (= a 0)) lw-cur)
     ((= a 100)
      (if (and (lane-weights-valid? lw-next)
               (= (length lw-cur) (length lw-next)))
        lw-next
        lw-cur))
     (else
      ;; Single-pass O(N) `eq?` map construction with duplicate-key and non-negative validation.
      (let ((nmap (make-hash-table-eq))
            (cseen (make-hash-table-eq)))
        (let nloop ((xs lw-next) (sn 0) (ncnt 0))
          (cond
           ((null? xs)
            (let cloop ((ys lw-cur) (sc 0) (ccnt 0) (bases '()) (bsum 0))
              (cond
               ((null? ys)
                (if (and (= sc sn) (fx= ccnt ncnt))
                  (let lp ((rs (reverse bases)) (rem (- sc bsum)) (acc '()))
                    (if (null? rs)
                      (reverse acc)
                      (let* ((item  (car rs))
                             (k     (car item))
                             (b     (:- (cadr item) :integer))
                             (slack (:- (caddr item) :integer))
                             (give  (if (and (> rem 0) (> slack 0)) (min rem slack) 0)))
                        (lp (cdr rs) (- rem give) (cons (cons k (+ b give)) acc)))))
                  lw-cur))
               (else
                (let ((e (car ys)))
                  (if (not (and (pair? e) (symbol? (car e)) (integer? (cdr e)) (>= (cdr e) 0)))
                    lw-cur
                    (let* ((k (car e))
                           (c (:- (cdr e) :integer))
                           (n (hash-get nmap k)))
                      (if (or (not n) (hash-key? cseen k))
                        lw-cur
                        (let* ((nv (:- n :integer))
                               (b  (quotient (+ (* c (- 100 a)) (* nv a)) 100))
                               (hi (max c nv)))
                          (hash-put! cseen k #t)
                          (cloop (cdr ys) (+ sc c) (fx+ ccnt 1)
                                 (cons (list k b (- hi b)) bases) (+ bsum b)))))))))))
           (else
            (let ((e (car xs)))
              (if (not (and (pair? e) (symbol? (car e)) (integer? (cdr e)) (>= (cdr e) 0)
                            (not (hash-key? nmap (car e)))))
                lw-cur
                (begin
                  (hash-put! nmap (car e) (cdr e))
                  (nloop (cdr xs) (+ sn (:- (cdr e) :integer)) (fx+ ncnt 1)))))))))))))

;; Closed-loop hit/miss adaptive pre-staging alpha controller
;; (`RegimeMemoryAgingAndAntiFlap.lean` Thms 8–10, 12):
;;   - Bounded strictly in `[0, min(100, max-alpha)]`.
;;   - Prediction HIT grows alpha smoothly toward `max-alpha` (`+ max(1, cap/4)`),
;;     also enabling single-hit shadow-probe re-awakening from `0 -> max(1, cap/4)`.
;;   - Prediction MISS halves alpha (`quotient(cur, 2)`), shutting off pre-staging to `0`
;;     within at most 7 consecutive misses on random/unpredictable workloads!
(def (update-adaptive-prestage-alpha (cur-alpha : :integer)
                                     (max-alpha : :integer)
                                     (hit? : :boolean))
  => :integer
  (let* ((cap (max 0 (min 100 max-alpha)))
         (cur (max 0 (min cap cur-alpha))))
    (cond
     ((<= cap 0) 0)
     (hit? (min cap (+ cur (max 1 (quotient cap 4)))))
     (else (quotient cur 2)))))

;; Pure-integer confidence-modulated pre-staging alpha (`ContextualMarkovFederatedBounds.lean` Thm 1):
;; Scales adaptive `alpha-x100` proportionally by Markov empirical confidence `conf-x100 in [0, 100]`:
;;   - At 100% confidence: full `alpha` (zero slowdown on deterministic cycles).
;;   - At 75% confidence: 0.75 * `alpha` (minimizes pre-staging regret on noisier transitions).
;; Strictly satisfies `0 <= out <= min(100, alpha)` and monotonicity in both `alpha` and `conf`.
(def (scale-alpha-by-confidence-x100 (alpha-x100 : :integer)
                                     (conf-x100 : :integer))
  => :integer
  (let ((a (max 0 (min 100 alpha-x100)))
        (c (max 0 (min 100 conf-x100))))
    (quotient (* a c) 100)))

(def (%string-index-of (s : :string) (pat : :string))
  (let ((slen (string-length s))
        (plen (string-length pat)))
    (if (or (fx= plen 0) (fx< slen plen))
      #f
      (let ((limit (fx- slen plen))
            (c0 (string-ref pat 0)))
        (let lp ((i 0))
          (cond
           ((fx> i limit) #f)
           ((and (char=? (string-ref s i) c0)
                 (let ml ((j 1))
                   (cond
                    ((fx= j plen) #t)
                    ((char=? (string-ref s (fx+ i j)) (string-ref pat j)) (ml (fx+ j 1)))
                    (else #f))))
            i)
           (else (lp (fx+ i 1)))))))))

;; Zero-allocation single-pass regime identifier validator:
;; rejects empty strings, ASCII control chars (<= 31), and internal delimiters ("->", "=>").
(def (markov-regime-id-valid? s) => :boolean
  (if (not (string? s))
    #f
    (let ((len (string-length s)))
      (if (fx= len 0)
        #f
        (:- (let lp ((i 0) (prev-ch #\nul))
              (if (fx>= i len)
                #t
                (let* ((ch   (string-ref s i))
                       (code (char->integer ch)))
                  (cond
                   ((fx<= code 31) #f)
                   ((and (char=? ch #\>)
                         (or (char=? prev-ch #\-) (char=? prev-ch #\=)))
                    #f)
                   (else (lp (fx+ i 1) ch))))))
            :boolean)))))

;; In-place vector insertion sort over `(key . val)` string pairs (zero append/reverse churn).
(def (%sort-str-pairs (xs : :list)) => :list
  (let* ((vec (list->vector xs))
         (n   (vector-length vec)))
    (let lp ((i 1))
      (when (fx< i n)
        (let* ((cur  (vector-ref vec i))
               (ckey (car cur)))
          (let shift ((j (fx- i 1)))
            (if (and (fx>= j 0) (string>? (car (vector-ref vec j)) ckey))
              (begin
                (vector-set! vec (fx+ j 1) (vector-ref vec j))
                (shift (fx- j 1)))
              (vector-set! vec (fx+ j 1) cur))))
        (lp (fx+ i 1))))
    (vector->list vec)))

;; Zero-wire-churn canonical encoding for federated 2nd-order conditional Markov hints
;; carried inside the existing FNV-64-authenticated `predicted_next_regime` string field.
(def (encode-order2-transition-hint (prev-r : :string) (to-r : :string)) => :string
  (unless (and (markov-regime-id-valid? prev-r) (markov-regime-id-valid? to-r))
    (error "invalid regime identifier for order2 transition hint" prev-r to-r))
  (string-append prev-r "=>" to-r))

;; Returns `(values prev-r to-r)` where `prev-r = ""` for 1st-order hints, or `(values #f #f)`
;; if malformed (empty, control chars, embedded `->`, missing side of `=>`, or nested `=>`).
(def (parse-transition-hint hint)
  (if (not (and (string? hint) (fx> (string-length hint) 0)))
    (values #f #f)
    (let ((idx (%string-index-of hint "=>")))
      (if (not idx)
        (if (markov-regime-id-valid? hint)
          (values "" hint)
          (values #f #f))
        (let ((prev-r (substring hint 0 idx))
              (to-r   (substring hint (fx+ idx 2) (string-length hint))))
          (if (and (markov-regime-id-valid? prev-r)
                   (markov-regime-id-valid? to-r))
            (values prev-r to-r)
            (values #f #f)))))))

;; Caller holds the enclosing regime-memory completion gate when mutating/reading this table.
(defstruct regime-markov-table
  (tx1 tx2 tx1-touch tx2-touch peer-quota drifting-rows row-cap fed-peer-cap max-tx1-rows max-tx2-rows
   local-auth-min-obs drift-ttl touch-seq-b sybil-blocks-b conflict-blocks-b shield-thaws-b
   drift-ttl-expirations-b tx1-evictions-b tx2-evictions-b o2-cursors)
  transparent: #t)

(def (new-regime-markov-table (row-cap : :integer := 32)
                              (fed-peer-cap : :integer := 2)
                              (max-tx2-rows : :integer := 64)
                              (max-tx1-rows : :integer := 64)
                              (local-auth-min-obs : :integer := 6)
                              (drift-ttl : :integer := 16))
  (let ((rc (if (>= row-cap 4) row-cap 4))
        (pc (if (>= fed-peer-cap 1) fed-peer-cap 1))
        (m2 (if (>= max-tx2-rows 2) max-tx2-rows 2))
        (m1 (if (>= max-tx1-rows 2) max-tx1-rows 2))
        (ao (if (>= local-auth-min-obs 2) local-auth-min-obs 6))
        (dt (if (>= drift-ttl 1) drift-ttl 16)))
    (make-regime-markov-table (make-hash-table)
                              (make-hash-table)
                              (make-hash-table)
                              (make-hash-table)
                              (make-hash-table)
                              (make-hash-table)
                              rc
                              pc
                              m1
                              m2
                              ao
                              dt
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-atomic-fxbox 0)
                              (make-hash-table))))

(def (%next-touch! (mt : regime-markov-table)) => :integer
  (fx+ 1 (atomic-fxbox-fetch-add! (regime-markov-table-touch-seq-b mt) 1 (memory-order acquire-release))))

(def (%tx2-key (prev-r : :string) (cur-r : :string)) => :string
  (string-append prev-r "->" cur-r))

(def (markov-tx2-key (prev-r : :string) (cur-r : :string)) => :string
  (%tx2-key prev-r cur-r))

;; Bounded drift-epoch TTL (`ContextualMarkovFederatedBounds.lean` Thm 14):
;; Stores `row-key -> (+ cur-seq drift-ttl)`. Stale rows that receive neither hits nor
;; evictions automatically expire and re-lock once `cur-seq >= expiry`.
(def (markov-mark-row-drift! (mt : regime-markov-table) (row-key : :string))
  (when (and (string? row-key) (> (string-length row-key) 0))
    (let ((now (:- (atomic-fxbox-ref (regime-markov-table-touch-seq-b mt) (memory-order acquire)) :integer))
          (ttl (:- (regime-markov-table-drift-ttl mt) :integer)))
      (hash-put! (regime-markov-table-drifting-rows mt) row-key (+ now ttl))))
  (void))

(def (markov-clear-row-drift! (mt : regime-markov-table) (row-key : :string))
  (when (and (string? row-key) (> (string-length row-key) 0))
    (hash-remove! (regime-markov-table-drifting-rows mt) row-key))
  (void))

(def (markov-row-drifting? (mt : regime-markov-table) (row-key : :string)) => :boolean
  (if (not (string? row-key))
    #f
    (let* ((dr  (regime-markov-table-drifting-rows mt))
           (exp (hash-get dr row-key)))
      (cond
       ((not (integer? exp)) #f)
       ((< (:- (atomic-fxbox-ref (regime-markov-table-touch-seq-b mt) (memory-order acquire)) :integer) (:- exp :integer)) #t)
       (else
        (hash-remove! dr row-key)
        (atomic-fxbox-fetch-add! (regime-markov-table-drift-ttl-expirations-b mt) 1 (memory-order relaxed))
        #f)))))

(def (markov-drifting-row-count (mt : regime-markov-table)) => :integer
  (let ((dr  (regime-markov-table-drifting-rows mt))
        (now (:- (atomic-fxbox-ref (regime-markov-table-touch-seq-b mt) (memory-order acquire)) :integer)))
    (for-each
      (lambda (k)
        (let ((exp (hash-get dr k)))
          (when (or (not (integer? exp)) (>= now (:- exp :integer)))
            (hash-remove! dr k)
            (atomic-fxbox-fetch-add! (regime-markov-table-drift-ttl-expirations-b mt) 1 (memory-order relaxed)))))
      (hash-keys dr))
    (:- (hash-length dr) :integer)))

(def (markov-drift-ttl-expirations (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-drift-ttl-expirations-b mt) (memory-order acquire)) :integer))

;; Zero-allocation hash traversal for row totals & LFU-LRU eviction.
(def (%row-total row) => :integer
  (if (not (hash-table? row))
    0
    (let ((acc 0))
      (hash-for-each
        (lambda (_k v)
          (when (integer? v) (set! acc (+ acc v))))
        row)
      (:- acc :integer))))

;; Deterministic LFU-LRU hybrid eviction (`ContextualMarkovFederatedBounds.lean` Thms 4–5):
;; Evicts strictly by `(row-total, last-touch-seq, key)`: preserves heavy backbones (LFU),
;; evicts stale rows ahead of freshly arrived newcomers (LRU, eliminating lexicographic bias),
;; and guarantees `|tbl| <= mcap` & total mass `<= mcap * row-cap`!
(def (%ensure-table-capacity! (mt : regime-markov-table) tbl touch-tbl (key : :string)
                              (mcap : :integer) evict-b (clean-o2? : :boolean))
  (when (and (not (hash-key? tbl key)) (>= (hash-length tbl) mcap))
    (let ((victim #f) (vtot 0) (vts 0)
          (pq (regime-markov-table-peer-quota mt)))
      (hash-for-each
        (lambda (k row)
          (let* ((t  (%row-total row))
                 (ts (let ((v (hash-get touch-tbl k))) (if (integer? v) v 0))))
            (when (or (not victim)
                      (< t vtot)
                      (and (= t vtot) (< ts vts))
                      (and (= t vtot) (= ts vts) (string<? k victim)))
              (set! victim k)
              (set! vtot t)
              (set! vts ts))))
        tbl)
      (when victim
        (hash-remove! tbl victim)
        (hash-remove! touch-tbl victim)
        (hash-remove! pq victim)
        (hash-remove! (regime-markov-table-drifting-rows mt) victim)
        (when clean-o2?
          (hash-remove! (regime-markov-table-o2-cursors mt) victim))
        (atomic-fxbox-fetch-add! evict-b 1 (memory-order relaxed))))))

(def (%ensure-tx1-capacity! (mt : regime-markov-table) (key : :string))
  (%ensure-table-capacity! mt (regime-markov-table-tx1 mt) (regime-markov-table-tx1-touch mt)
                           key (:- (regime-markov-table-max-tx1-rows mt) :integer)
                           (regime-markov-table-tx1-evictions-b mt) #t))

(def (%ensure-tx2-capacity! (mt : regime-markov-table) (key : :string))
  (%ensure-table-capacity! mt (regime-markov-table-tx2 mt) (regime-markov-table-tx2-touch mt)
                           key (:- (regime-markov-table-max-tx2-rows mt) :integer)
                           (regime-markov-table-tx2-evictions-b mt) #f))

(def (%halve-hash-values! h)
  (when (hash-table? h)
    (for-each
      (lambda (k)
        (let* ((v (hash-get h k))
               (nv (if (integer? v) (quotient v 2) 0)))
          (if (> nv 0)
            (hash-put! h k nv)
            (hash-remove! h k))))
      (hash-keys h))))

(def (%record-row! (mt : regime-markov-table) tbl touch-tbl (row-key : :string)
                   (to-r : :string) (cap : :integer) on-halve!)
  (let* ((row (or (hash-get tbl row-key)
                  (let ((h (make-hash-table)))
                    (hash-put! tbl row-key h)
                    h)))
         (tot (%row-total row)))
    ;; Bounded exponential-halving scaling when row reaches `cap` (Thm 7):
    ;; preserves dominance order while adapting in O(log cap) to day/night drift!
    (when (>= tot cap)
      (%halve-hash-values! row)
      (when (procedure? on-halve!) (on-halve!)))
    (let ((old (or (hash-get row to-r) 0)))
      (hash-put! row to-r (+ old 1)))
    (hash-put! touch-tbl row-key (%next-touch! mt))))

(def (%predict-row tbl (row-key : :string) (min-obs : :integer) (min-conf : :integer))
  (let ((row (hash-get tbl row-key)))
    (if (not (hash-table? row))
      (values #f 0 0)
      (let ((tot 0) (best-r #f) (best-c 0))
        (hash-for-each
          (lambda (to-r c)
            (when (and (integer? c) (> c 0))
              (set! tot (+ tot c))
              (when (or (> c best-c)
                        (and (= c best-c) best-r (string<? to-r best-r)))
                (set! best-c c)
                (set! best-r to-r))))
          row)
        (if (or (<= tot 0) (< tot min-obs) (not best-r))
          (values #f 0 tot)
          (let ((conf (quotient (* best-c 100) tot)))
            (if (>= conf min-conf)
              (values best-r conf tot)
              (values #f conf tot))))))))

;; Record a verified local transition into both bounded 1st-order `prev1 -> cur` and
;; (when `prev2` is distinct & non-empty) bounded 2nd-order `(prev2, prev1) -> cur`.
(def (markov-record-local! (mt : regime-markov-table)
                           (prev2-r : :string)
                           (prev1-r : :string)
                           (cur-r : :string))
  (let ((cap (:- (regime-markov-table-row-cap mt) :integer))
        (tx1 (regime-markov-table-tx1 mt))
        (tx2 (regime-markov-table-tx2 mt))
        (t1t (regime-markov-table-tx1-touch mt))
        (t2t (regime-markov-table-tx2-touch mt))
        (pq  (regime-markov-table-peer-quota mt)))
    (when (and (markov-regime-id-valid? prev1-r)
               (markov-regime-id-valid? cur-r)
               (not (string=? prev1-r cur-r)))
      (%ensure-tx1-capacity! mt prev1-r)
      (%record-row! mt tx1 t1t prev1-r cur-r cap
                    (lambda () (%halve-hash-values! (hash-get pq prev1-r))))
      (when (and (markov-regime-id-valid? prev2-r)
                 (not (string=? prev2-r prev1-r)))
        (let ((k2 (%tx2-key prev2-r prev1-r)))
          (%ensure-tx2-capacity! mt k2)
          (%record-row! mt tx2 t2t k2 cur-r cap
                        (lambda () (%halve-hash-values! (hash-get pq k2)))))))))

;; Local-Authority Heterogeneous Conflict Shield (`ContextualMarkovFederatedBounds.lean` Thm 6):
;; Blocks remote hints contradicting settled local authority (`tot >= auth-min-obs` & `conf >= 80%`),
;; while NEVER blocking cold nodes or agreeing peers!
(def (%local-authority-conflicts? (mt : regime-markov-table) tbl (row-key : :string) (to-r : :string))
  => :boolean
  (let ((ao (:- (regime-markov-table-local-auth-min-obs mt) :integer)))
    (let-values (((best _conf _tot) (%predict-row tbl row-key ao 80)))
      (and (string? best) (not (string=? best to-r))))))

(def (%seed-table-with-quota! (mt : regime-markov-table) tbl (row-key : :string)
                              (to-r : :string) (weight : :integer) (origin-id : :string)
                              (is-tx2? : :boolean) (local-drifting? : :boolean := #f))
  (let ((conflicts? (%local-authority-conflicts? mt tbl row-key to-r))
        (eff-drift? (or local-drifting? (markov-row-drifting? mt row-key))))
    (if (and conflicts? (not eff-drift?))
      (begin
        (atomic-fxbox-fetch-add! (regime-markov-table-conflict-blocks-b mt) 1 (memory-order relaxed))
        #f)
      (begin
        ;; Per-row-scoped drift self-thaw (`ContextualMarkovFederatedBounds.lean` Thms 8 & 11):
        ;; thaws ONLY rows that experienced local prediction misses, keeping all other settled
        ;; rows on the same node 100% locked while strictly enforcing per-peer Sybil quota!
        (when (and conflicts? eff-drift?)
          (atomic-fxbox-fetch-add! (regime-markov-table-shield-thaws-b mt) 1 (memory-order relaxed)))
        (let* ((cap   (:- (regime-markov-table-row-cap mt) :integer))
               (pcap  (:- (regime-markov-table-fed-peer-cap mt) :integer))
               (pq    (regime-markov-table-peer-quota mt))
               (ttbl  (if is-tx2? (regime-markov-table-tx2-touch mt) (regime-markov-table-tx1-touch mt)))
               (oid   (if (and (string? origin-id) (> (string-length origin-id) 0))
                        origin-id
                        "anonymous"))
               (prow  (or (hash-get pq row-key)
                          (let ((h (make-hash-table)))
                            (hash-put! pq row-key h)
                            h)))
               (used  (let ((v (hash-get prow oid))) (if (integer? v) v 0)))
               (avail (- pcap used)))
          (if (<= avail 0)
            (begin
              (atomic-fxbox-fetch-add! (regime-markov-table-sybil-blocks-b mt) 1 (memory-order relaxed))
              #f)
            (let ((grant (min avail (max 1 (min 2 weight)))))
              (if is-tx2?
                (%ensure-tx2-capacity! mt row-key)
                (%ensure-tx1-capacity! mt row-key))
              (hash-put! prow oid (+ used grant))
              (let lp ((i 0))
                (when (< i grant)
                  (%record-row! mt tbl ttbl row-key to-r cap
                                (lambda () (%halve-hash-values! (hash-get pq row-key))))
                  (lp (+ i 1))))
              grant)))))))

;; Anti-Sybil bounded federated 1st-order transition seeding (`RegimeMemoryAgingAndAntiFlap.lean` Thms 11, 13–14).
(def (markov-seed-federated! (mt : regime-markov-table)
                             (from-r : :string)
                             (to-r : :string)
                             (weight : :integer := 1)
                             (origin-id : :string := "")
                             (local-drifting? : :boolean := #f))
  (if (not (and (markov-regime-id-valid? from-r)
                (markov-regime-id-valid? to-r)
                (not (string=? from-r to-r))))
    #f
    (%seed-table-with-quota! mt (regime-markov-table-tx1 mt) from-r to-r weight origin-id #f local-drifting?)))

;; Unified federated transition hint seeder (`ContextualMarkovFederatedBounds.lean` Thms 3 & 8):
;; accepts BOTH 1st-order `"target"` hints AND 2nd-order conditional `"prev=>target"` hints,
;; enforcing degenerate-edge rejection, drift-aware local-authority shield, per-peer Sybil quota & `max-tx2-rows`!
(def (markov-seed-federated-hint! (mt : regime-markov-table)
                                  (from-r : :string)
                                  (hint : :string)
                                  (weight : :integer := 1)
                                  (origin-id : :string := "")
                                  (local-drifting? : :boolean := #f))
  (if (not (markov-regime-id-valid? from-r))
    #f
    (let-values (((prev-r to-r) (parse-transition-hint hint)))
      (cond
       ((or (not prev-r) (not to-r) (string=? from-r to-r)) #f)
       ((= (string-length prev-r) 0)
        (markov-seed-federated! mt from-r to-r weight origin-id local-drifting?))
       ((string=? prev-r from-r) #f)
       (else
        (%seed-table-with-quota! mt (regime-markov-table-tx2 mt)
                                 (%tx2-key prev-r from-r) to-r weight origin-id #t local-drifting?))))))

;; Round-robin federated Markov gossip hint selector for `from-r`:
;;   1. If 1st-order `from-r -> next` meets `(min-obs, min-conf)`, emits `"next"`.
;;   2. Otherwise (e.g., 50/50 branching hub `B`), collects all passing 2nd-order branches
;;      `(prev -> from-r) -> next` in deterministic sorted order and emits `"prev=>next"` round-robin!
(def (markov-next-gossip-hint! (mt : regime-markov-table)
                               (from-r : :string)
                               (min-obs : :integer)
                               (min-conf : :integer))
  => :string
  (if (or (not (markov-regime-id-valid? from-r)) (< min-obs 1) (< min-conf 0) (> min-conf 100))
    ""
    (let-values (((p1 _c1 _t1) (%predict-row (regime-markov-table-tx1 mt) from-r min-obs min-conf)))
      (if (and (string? p1) (not (string=? p1 from-r)))
        (:- p1 :string)
        (let* ((tx2    (regime-markov-table-tx2 mt))
               (suffix (string-append "->" from-r))
               (suflen (string-length suffix))
               (cands  '()))
          (hash-for-each
            (lambda (k2 _row)
              (let ((klen (string-length k2)))
                (when (and (fx> klen suflen)
                           (string-suffix? suffix k2))
                  (let ((prev-r (substring k2 0 (fx- klen suflen))))
                    (when (and (markov-regime-id-valid? prev-r) (not (string=? prev-r from-r)))
                      (let-values (((p2 _c2 _t2) (%predict-row tx2 k2 min-obs min-conf)))
                        (when (and (string? p2) (not (string=? p2 from-r)))
                          (set! cands (cons (cons prev-r p2) cands)))))))))
            tx2)
          (if (null? cands)
            ""
            (let* ((sorted (%sort-str-pairs cands))
                   (n      (length sorted))
                   (curs   (regime-markov-table-o2-cursors mt))
                   (idx    (modulo (or (hash-get curs from-r) 0) n))
                   (pick   (list-ref sorted idx)))
              (hash-put! curs from-r (modulo (+ idx 1) n))
              (encode-order2-transition-hint (car pick) (cdr pick)))))))))

;; Hierarchical 2nd-order -> 1st-order backoff predictor (`RegimeMemoryAgingAndAntiFlap.lean` Thm 15):
;; Tries 2nd-order `(prev-r, cur-r)` first to disambiguate branching cycles (`A->B->C` vs `D->B->E`),
;; seamlessly falling back to 1st-order `cur-r` when 2nd-order lacks evidence or confidence.
;; Returns `(values pred conf tot active-order)` where `active-order` is `2`, `1`, or `0`.
(def (markov-predict-backoff (mt : regime-markov-table)
                             (prev-r : :string)
                             (cur-r : :string)
                             (min-obs : :integer)
                             (min-conf : :integer))
  (if (or (< min-obs 1) (< min-conf 0) (> min-conf 100) (not (markov-regime-id-valid? cur-r)))
    (values #f 0 0 0)
    (let ((tx1 (regime-markov-table-tx1 mt))
          (tx2 (regime-markov-table-tx2 mt)))
      (if (and (markov-regime-id-valid? prev-r)
               (not (string=? prev-r cur-r)))
        (let-values (((p2 c2 t2) (%predict-row tx2 (%tx2-key prev-r cur-r) min-obs min-conf)))
          (if p2
            (values p2 c2 t2 2)
            (let-values (((p1 c1 t1) (%predict-row tx1 cur-r min-obs min-conf)))
              (cond
               (p1 (values p1 c1 t1 1))
               ((> t2 t1) (values #f c2 t2 0))
               (else (values #f c1 t1 0))))))
        (let-values (((p1 c1 t1) (%predict-row tx1 cur-r min-obs min-conf)))
          (values p1 c1 t1 (if p1 1 0)))))))

(def (%copy-nested-hash src)
  (let ((out (make-hash-table)))
    (hash-for-each
      (lambda (k row)
        (when (hash-table? row)
          (let ((cp (make-hash-table)))
            (hash-for-each (lambda (tr v) (hash-put! cp tr v)) row)
            (hash-put! out k cp))))
      src)
    out))

(def (markov-export-json (mt : regime-markov-table))
  (values (%copy-nested-hash (regime-markov-table-tx1 mt))
          (%copy-nested-hash (regime-markov-table-tx2 mt))))

(def (%restore-bounded-table! (mt : regime-markov-table) dst touch-tbl src
                              (is-tx2? : :boolean))
  (when (hash-table? src)
    (let ((cap (:- (regime-markov-table-row-cap mt) :integer)))
      (for-each
        (lambda (k)
          (let ((row (hash-get src k)))
            (when (and (string? k) (> (string-length k) 0)
                       (or (not is-tx2?) (%string-index-of k "->"))
                       (hash-table? row))
              (if is-tx2?
                (%ensure-tx2-capacity! mt k)
                (%ensure-tx1-capacity! mt k))
              (let ((drow (or (hash-get dst k)
                              (let ((nh (make-hash-table)))
                                (hash-put! dst k nh)
                                nh))))
                (for-each
                  (lambda (tr)
                    (let ((c (hash-get row tr)))
                      (when (and (string? tr) (> (string-length tr) 0)
                                 (or is-tx2? (not (string=? k tr)))
                                 (integer? c) (> c 0))
                        (hash-put! drow tr (max c (or (hash-get drow tr) 0))))))
                  (hash-keys row))
                (let lp ()
                  (when (> (%row-total drow) cap)
                    (%halve-hash-values! drow)
                    (lp)))
                (hash-put! touch-tbl k (%next-touch! mt))))))
        (hash-keys src)))))

(def (markov-restore-json! (mt : regime-markov-table) tmap1 tmap2)
  (%restore-bounded-table! mt (regime-markov-table-tx1 mt) (regime-markov-table-tx1-touch mt) tmap1 #f)
  (%restore-bounded-table! mt (regime-markov-table-tx2 mt) (regime-markov-table-tx2-touch mt) tmap2 #t)
  (void))

(def (markov-sybil-blocks (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-sybil-blocks-b mt) (memory-order acquire)) :integer))

(def (markov-conflict-blocks (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-conflict-blocks-b mt) (memory-order acquire)) :integer))

(def (markov-shield-thaws (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-shield-thaws-b mt) (memory-order acquire)) :integer))

(def (markov-tx1-row-count (mt : regime-markov-table)) => :integer
  (:- (hash-length (regime-markov-table-tx1 mt)) :integer))

(def (markov-tx1-evictions (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-tx1-evictions-b mt) (memory-order acquire)) :integer))

(def (markov-tx2-row-count (mt : regime-markov-table)) => :integer
  (:- (hash-length (regime-markov-table-tx2 mt)) :integer))

(def (markov-tx2-evictions (mt : regime-markov-table)) => :integer
  (:- (atomic-fxbox-ref (regime-markov-table-tx2-evictions-b mt) (memory-order acquire)) :integer))

(def (regime-markov-table-invariants-ok? (mt : regime-markov-table)) => :boolean
  (let ((rc  (:- (regime-markov-table-row-cap mt) :integer))
        (pc  (:- (regime-markov-table-fed-peer-cap mt) :integer))
        (m1  (:- (regime-markov-table-max-tx1-rows mt) :integer))
        (m2  (:- (regime-markov-table-max-tx2-rows mt) :integer))
        (tx1 (regime-markov-table-tx1 mt))
        (tx2 (regime-markov-table-tx2 mt))
        (ok? #t))
    (if (and (>= rc 4) (>= pc 1) (>= m1 2) (>= m2 2)
             (<= (hash-length tx1) m1)
             (<= (hash-length tx2) m2))
      (begin
        (hash-for-each (lambda (_k r) (when (> (%row-total r) rc) (set! ok? #f))) tx1)
        (hash-for-each (lambda (_k r) (when (> (%row-total r) rc) (set! ok? #f))) tx2)
        (:- ok? :boolean))
      #f)))
