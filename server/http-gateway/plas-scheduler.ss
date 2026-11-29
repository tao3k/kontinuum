;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Starvation-Free PLAS (Program-Level Attained Service / SRPT-Aging) Admission,
;;; Fast-Lane Headroom Reservation, and Shortest-Remaining-Prefill-First (SRPF)
;;; Chunk Ordering for `kontinuum-serve` (RFC 0002 Phases G--I; Lean Theorems 11--13).

(import "./serve-types.ss")

(export plas-est-work
        plas-priority-score
        order-pending-for-admission
        can-admit-with-fastlane?
        order-prefillers-srpf)

(def (plas-est-work (s : server-state) (r : gen-req))
  => :fixnum
  (using ((st s :- server-state)
          (rr r :- gen-req))
    (let* ((ps (or (and rr.session-id (hash-get st.session-seqs rr.session-id))
                   (and rr.parent-session-id (hash-get st.session-seqs rr.parent-session-id))))
           (cached (if ps (vector-length (pinned-session-pvec ps)) 0))
           (est-pf (fxmax 1 (fx- rr.plen cached))))
      (fx+ est-pf (fx* rr.max-tokens 8)))))

(def (plas-priority-score (s : server-state) (r : gen-req) (now-sec : :flonum))
  => :fixnum
  (using ((st s :- server-state)
          (rr r :- gen-req))
    (let* ((est-work (plas-est-work st rr))
           (age-ms (if (fl> rr.enqueued-at-s 0.0)
                     (fxmax 0 (inexact->exact (floor (* (- now-sec rr.enqueued-at-s) 1000.0))))
                     0))
           (age-steps (fxquotient age-ms (fxmax 1 st.plas-age-ms))))
      (fxmax 0 (fx- est-work age-steps)))))

(def (%plas-merge (a : :list) (b : :list))
  => :list
  (cond
   ((null? a) b)
   ((null? b) a)
   ((fx<= (caar a) (caar b)) (cons (car a) (%plas-merge (cdr a) b)))
   (else (cons (car b) (%plas-merge a (cdr b))))))

(def (%plas-sort-pairs (xs : :list))
  => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((slow xs) (fast xs) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (%plas-merge (%plas-sort-pairs (reverse left)) (%plas-sort-pairs slow))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

(def (order-pending-for-admission (s : server-state) (pending : :list) (now-sec : :flonum))
  => :list
  (using (st s :- server-state)
    (if (or (not (string=? st.admission-policy "plas"))
            (null? pending)
            (null? (cdr pending)))
      pending
      (map cdr (%plas-sort-pairs
                 (map (lambda ((r :- gen-req))
                        (cons (plas-priority-score st r now-sec) r))
                      pending))))))

;;; Fast-lane headroom predicate (Lean Theorem 12): un-aged monoliths
;;; (`est-work > short-work-thresh` and `score > 0`) are capped at `max-batch - reserve`,
;;; while short interactive requests and fully-aged monoliths (`score == 0`) may
;;; claim up to `max-batch`.
(def (can-admit-with-fastlane? (s : server-state)
                               (r : gen-req)
                               (cur-active : :fixnum)
                               (now-sec : :flonum))
  => :boolean
  (using (st s :- server-state)
    (let* ((plas? (string=? st.admission-policy "plas"))
           (reserve (if plas? st.short-reserve-slots 0))
           (long-cap (fx- st.max-batch reserve))
           (work (if (fx> reserve 0) (plas-est-work st r) 0))
           (score (if (fx> reserve 0) (plas-priority-score st r now-sec) 0))
           (fast-eligible? (or (fx<= work st.short-work-thresh) (fx= score 0))))
      (and (fx< cur-active st.max-batch)
           (or (fx= reserve 0)
               fast-eligible?
               (fx< cur-active long-cap))))))

;;; Shortest-Remaining-Prefill-First (SRPF) ordering for active chunked-prefill
;;; waves under PLAS (Lean Theorem 13): packs short-prompt and COW-hit continuation
;;; branches FIRST into the current chunk budget so their TTFT completes in 1 wave
;;; while still filling the remainder of `s.prefill-chunk` with longer monoliths.
(def (order-prefillers-srpf (s : server-state) (prefillers : :list))
  => :list
  (using (st s :- server-state)
    (if (or (not (string=? st.admission-policy "plas"))
            (null? prefillers)
            (null? (cdr prefillers)))
      prefillers
      (map cdr (%plas-sort-pairs
                 (map (lambda ((r :- gen-req))
                        (using (rr r :- gen-req)
                          (cons (fxmax 0 (fx- (fx- rr.plen 1) rr.prefill-pos)) r)))
                      prefillers))))))
