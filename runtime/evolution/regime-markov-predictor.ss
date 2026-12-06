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

(import :tao3k/kontinuum/runtime/evolution/overclock-pareto)

(export blend-lane-weights-convex
        update-adaptive-prestage-alpha
        regime-markov-table
        regime-markov-table?
        new-regime-markov-table
        markov-record-local!
        markov-seed-federated!
        markov-predict-backoff
        markov-export-json
        markov-restore-json!
        markov-sybil-blocks)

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
      (let* ((sum-c (apply + (map cdr lw-cur)))
             (sum-n (apply + (map cdr lw-next)))
             (ok?   (and (= sum-c sum-n)
                         (= (length lw-cur) (length lw-next))
                         (andmap (lambda (e) (and (assq (car e) lw-next) #t)) lw-cur))))
        (if (not ok?)
          lw-cur
          (let* ((bases (map (lambda (e)
                               (let* ((k  (car e))
                                      (c  (:- (cdr e) :integer))
                                      (n  (:- (cdr (assq k lw-next)) :integer))
                                      (b  (quotient (+ (* c (- 100 a)) (* n a)) 100))
                                      (hi (max c n)))
                                 (list k b (- hi b))))
                             lw-cur))
                 (rem0  (- sum-c (apply + (map cadr bases)))))
            (let lp ((xs bases) (rem rem0) (acc '()))
              (if (null? xs)
                (reverse acc)
                (let* ((item  (car xs))
                       (k     (car item))
                       (b     (:- (cadr item) :integer))
                       (slack (:- (caddr item) :integer))
                       (give  (if (and (> rem 0) (> slack 0)) (min rem slack) 0)))
                  (lp (cdr xs) (- rem give) (cons (cons k (+ b give)) acc))))))))))))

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

;; Caller holds the enclosing regime-memory mutex when mutating/reading this table.
(defstruct regime-markov-table
  (tx1 tx2 peer-quota row-cap fed-peer-cap sybil-blocks-b)
  transparent: #t)

(def (new-regime-markov-table (row-cap : :integer := 32)
                              (fed-peer-cap : :integer := 2))
  (let ((rc (if (>= row-cap 4) row-cap 4))
        (pc (if (>= fed-peer-cap 1) fed-peer-cap 1)))
    (make-regime-markov-table (make-hash-table)
                              (make-hash-table)
                              (make-hash-table)
                              rc
                              pc
                              (box 0))))

(def (%tx2-key (prev-r : :string) (cur-r : :string)) => :string
  (string-append prev-r "->" cur-r))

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

(def (%record-row! tbl (row-key : :string) (to-r : :string) (cap : :integer) on-halve!)
  (let* ((row (or (hash-get tbl row-key)
                  (let ((h (make-hash-table)))
                    (hash-put! tbl row-key h)
                    h)))
         (tot (let lp ((ks (hash-keys row)) (acc 0))
                (if (null? ks)
                  acc
                  (let ((v (hash-get row (car ks))))
                    (lp (cdr ks) (+ acc (if (integer? v) v 0))))))))
    ;; Bounded exponential-halving scaling when row reaches `cap` (Thm 7):
    ;; preserves dominance order while adapting in O(log cap) to day/night drift!
    (when (>= tot cap)
      (%halve-hash-values! row)
      (when (procedure? on-halve!) (on-halve!)))
    (let ((old (or (hash-get row to-r) 0)))
      (hash-put! row to-r (+ old 1)))))

(def (%predict-row tbl (row-key : :string) (min-obs : :integer) (min-conf : :integer))
  (let ((row (hash-get tbl row-key)))
    (if (not (hash-table? row))
      (values #f 0 0)
      (let ((tot 0) (best-r #f) (best-c 0))
        (for-each
          (lambda (to-r)
            (let ((c (hash-get row to-r)))
              (when (and (integer? c) (> c 0))
                (set! tot (+ tot c))
                (when (or (> c best-c)
                          (and (= c best-c) best-r (string<? to-r best-r)))
                  (set! best-c c)
                  (set! best-r to-r)))))
          (hash-keys row))
        (if (or (<= tot 0) (< tot min-obs) (not best-r))
          (values #f 0 tot)
          (let ((conf (quotient (* best-c 100) tot)))
            (if (>= conf min-conf)
              (values best-r conf tot)
              (values #f conf tot))))))))

;; Record a verified local transition into both 1st-order `prev1 -> cur` and
;; (when `prev2` is distinct & non-empty) 2nd-order `(prev2, prev1) -> cur`.
(def (markov-record-local! (mt : regime-markov-table)
                           (prev2-r : :string)
                           (prev1-r : :string)
                           (cur-r : :string))
  (let ((cap (:- (regime-markov-table-row-cap mt) :integer))
        (tx1 (regime-markov-table-tx1 mt))
        (tx2 (regime-markov-table-tx2 mt))
        (pq  (regime-markov-table-peer-quota mt)))
    (when (and (string? prev1-r) (string? cur-r)
               (> (string-length prev1-r) 0)
               (> (string-length cur-r) 0)
               (not (string=? prev1-r cur-r)))
      (%record-row! tx1 prev1-r cur-r cap
                    (lambda () (%halve-hash-values! (hash-get pq prev1-r))))
      (when (and (string? prev2-r)
                 (> (string-length prev2-r) 0)
                 (not (string=? prev2-r prev1-r)))
        (%record-row! tx2 (%tx2-key prev2-r prev1-r) cur-r cap #f)))))

;; Anti-Sybil bounded federated transition seeding (`RegimeMemoryAgingAndAntiFlap.lean` Thms 11, 13–14):
;; Rejects empty/self-loop edges, clamps per-call weight to `[1, 2]`, and enforces a
;; cross-epoch per-`(from-reg, origin-id)` cumulative quota (`fed-peer-cap`, default `2 < min-obs=3`)
;; so 1 Byzantine peer can NEVER unilaterally trigger cold-node prediction across arbitrary epochs!
(def (markov-seed-federated! (mt : regime-markov-table)
                             (from-r : :string)
                             (to-r : :string)
                             (weight : :integer := 1)
                             (origin-id : :string := ""))
  (if (not (and (string? from-r) (string? to-r)
                (> (string-length from-r) 0)
                (> (string-length to-r) 0)
                (not (string=? from-r to-r))))
    #f
    (let* ((cap   (:- (regime-markov-table-row-cap mt) :integer))
           (pcap  (:- (regime-markov-table-fed-peer-cap mt) :integer))
           (tx1   (regime-markov-table-tx1 mt))
           (pq    (regime-markov-table-peer-quota mt))
           (oid   (if (and (string? origin-id) (> (string-length origin-id) 0))
                    origin-id
                    "anonymous"))
           (prow  (or (hash-get pq from-r)
                      (let ((h (make-hash-table)))
                        (hash-put! pq from-r h)
                        h)))
           (used  (let ((v (hash-get prow oid))) (if (integer? v) v 0)))
           (avail (- pcap used)))
      (if (<= avail 0)
        (begin
          (set-box! (regime-markov-table-sybil-blocks-b mt)
                    (+ 1 (:- (unbox (regime-markov-table-sybil-blocks-b mt)) :integer)))
          #f)
        (let ((grant (min avail (max 1 (min 2 weight)))))
          (hash-put! prow oid (+ used grant))
          (let lp ((i 0))
            (when (< i grant)
              (%record-row! tx1 from-r to-r cap
                            (lambda () (%halve-hash-values! (hash-get pq from-r))))
              (lp (+ i 1))))
          grant)))))

;; Hierarchical 2nd-order -> 1st-order backoff predictor (`RegimeMemoryAgingAndAntiFlap.lean` Thm 15):
;; Tries 2nd-order `(prev-r, cur-r)` first to disambiguate branching cycles (`A->B->C` vs `D->B->E`),
;; seamlessly falling back to 1st-order `cur-r` when 2nd-order lacks evidence or confidence.
;; Returns `(values pred conf tot active-order)` where `active-order` is `2`, `1`, or `0`.
(def (markov-predict-backoff (mt : regime-markov-table)
                             (prev-r : :string)
                             (cur-r : :string)
                             (min-obs : :integer)
                             (min-conf : :integer))
  (let ((tx1 (regime-markov-table-tx1 mt))
        (tx2 (regime-markov-table-tx2 mt)))
    (if (and (string? prev-r) (> (string-length prev-r) 0)
             (string? cur-r) (> (string-length cur-r) 0)
             (not (string=? prev-r cur-r)))
      (let-values (((p2 c2 t2) (%predict-row tx2 (%tx2-key prev-r cur-r) min-obs min-conf)))
        (if p2
          (values p2 c2 t2 2)
          (let-values (((p1 c1 t1) (%predict-row tx1 cur-r min-obs min-conf)))
            (values p1 c1 t1 (if p1 1 0)))))
      (let-values (((p1 c1 t1) (%predict-row tx1 cur-r min-obs min-conf)))
        (values p1 c1 t1 (if p1 1 0))))))

(def (%copy-nested-hash src)
  (let ((out (make-hash-table)))
    (for-each
      (lambda (k)
        (let ((row (hash-get src k)))
          (when (hash-table? row)
            (let ((cp (make-hash-table)))
              (for-each (lambda (tr) (hash-put! cp tr (hash-get row tr)))
                        (hash-keys row))
              (hash-put! out k cp)))))
      (hash-keys src))
    out))

(def (markov-export-json (mt : regime-markov-table))
  (values (%copy-nested-hash (regime-markov-table-tx1 mt))
          (%copy-nested-hash (regime-markov-table-tx2 mt))))

(def (%restore-nested-hash! dst src reject-self?)
  (when (hash-table? src)
    (for-each
      (lambda (fr)
        (let ((row (hash-get src fr)))
          (when (and (string? fr) (> (string-length fr) 0) (hash-table? row))
            (let ((drow (or (hash-get dst fr)
                            (let ((nh (make-hash-table)))
                              (hash-put! dst fr nh)
                              nh))))
              (for-each
                (lambda (tr)
                  (let ((c (hash-get row tr)))
                    (when (and (string? tr) (> (string-length tr) 0)
                               (or (not reject-self?) (not (string=? fr tr)))
                               (integer? c) (> c 0))
                      (hash-put! drow tr (max c (or (hash-get drow tr) 0))))))
                (hash-keys row))))))
      (hash-keys src))))

(def (markov-restore-json! (mt : regime-markov-table) tmap1 tmap2)
  (%restore-nested-hash! (regime-markov-table-tx1 mt) tmap1 #t)
  (%restore-nested-hash! (regime-markov-table-tx2 mt) tmap2 #f)
  (void))

(def (markov-sybil-blocks (mt : regime-markov-table)) => :integer
  (:- (unbox (regime-markov-table-sybil-blocks-b mt)) :integer))
