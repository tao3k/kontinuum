;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Ascent PLAS + SLA Queue Admission Policy (`compiler/ascent-scheduler/admission.ss`):
;;;   Pure, deterministic, zero-external-dependency Gerbil v0.19 typed module shared
;;;   directly by `compiler/ascent-scheduler/` and `bin/kontinuum-serve.ss`.
;;;   Implements the operational total-order projection of:
;;;     - Quint Spec #11 (`invSlaGuardNoOverload`) & Ascent Rule 11 (`sla_urgent`)
;;;     - Autellix PLAS (Program-Level Attained / Remaining Effective Service)
;;;     - Prefix-locality affinity (warm Radix-TTL / C4 Spine tokens)
;;;     - Bounded anti-starvation aging floor (`aging-ms`, default 2000 ms)
;;;   Strictly deterministic tie-breaking on `enqueue-seq` preserves 0-ULP invariance.
;;;   Zero `Any` types.

(export (struct-out admission-candidate)
        +ascent-sla-urgent-slack-ms+
        +ascent-aging-floor-ms+
        ascent-sla-urgent?
        ascent-aged-starvation?
        ascent-plas-effective-service
        ascent-plas-sla-precedes?
        ascent-order-pending-candidates)

(def +ascent-sla-urgent-slack-ms+ 500)
(def +ascent-aging-floor-ms+ 2000)

(defstruct admission-candidate
  ((req-idx          :  :fixnum)     ;; caller index into pending list
   (enqueue-seq      :  :fixnum)     ;; strictly monotonic arrival sequence
   (enqueue-ms       :  :integer)    ;; arrival timestamp (ms)
   (deadline-ms      :? :integer)    ;; optional SLA / timeout deadline (ms)
   (est-work-toks    :  :fixnum)     ;; prompt + requested completion tokens
   (warm-prefix-toks :  :fixnum)     ;; known Radix-TTL / C4 cached prefix tokens
   (priority-boost   :  :fixnum))    ;; >0 high, 0 normal, <0 low
  final: #t)

(def (%ascent-stable-sort (xs : :list) (less? : :procedure))
  => :list
  (def (merge a b)
    (cond
     ((null? a) b)
     ((null? b) a)
     ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
     (else (cons (car a) (merge (cdr a) b)))))
  (let ((n (length xs)))
    (if (fx<= n 1)
      xs
      (let* ((half (fxquotient n 2))
             (left (let lp ((k half :- :fixnum) (cur xs :- :list) (acc '() :- :list))
                     => :list
                     (if (fx<= k 0) (reverse acc) (lp (fx- k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (merge (%ascent-stable-sort left less?) (%ascent-stable-sort right less?))))))

(def (ascent-sla-urgent? (cand : admission-candidate)
                         (now-ms : :integer)
                         (slack-thresh-ms : :fixnum := +ascent-sla-urgent-slack-ms+))
  => :boolean
  (using (c cand :- admission-candidate)
    (let ((dl c.deadline-ms))
      (and dl (<= (- dl now-ms) slack-thresh-ms)))))

(def (ascent-aged-starvation? (cand : admission-candidate)
                              (now-ms : :integer)
                              (aging-ms : :fixnum := +ascent-aging-floor-ms+))
  => :boolean
  (using (c cand :- admission-candidate)
    (>= (- now-ms c.enqueue-ms) aging-ms)))

(def (ascent-plas-effective-service (cand : admission-candidate))
  => :fixnum
  (using (c cand :- admission-candidate)
    (fxmax 0 (fx- c.est-work-toks c.warm-prefix-toks))))

;;; Strict deterministic total order for pending queue admission:
;;;   1. Anti-starvation aging floor (`wait >= aging-ms`): oldest enqueue-seq first.
;;;   2. Tight-SLA urgency (`deadline - now <= slack-thresh-ms`) or explicit high priority
;;;      (`priority-boost > 0`): higher urgency/priority first, then earliest deadline.
;;;   3. Explicit low priority (`priority-boost < 0`) yields to normal/high work.
;;;   4. Autellix PLAS shortest effective service (`est-work - warm-prefix`) ascending.
;;;   5. Prefix-locality affinity: larger `warm-prefix-toks` first.
;;;   6. Monotonic `enqueue-seq` tie-breaker.
(def (ascent-plas-sla-precedes? (a : admission-candidate)
                                (b : admission-candidate)
                                (now-ms : :integer)
                                (slack-thresh-ms : :fixnum := +ascent-sla-urgent-slack-ms+)
                                (aging-ms : :fixnum := +ascent-aging-floor-ms+))
  => :boolean
  (using ((ca a :- admission-candidate)
          (cb b :- admission-candidate))
    (let ((ag-a (ascent-aged-starvation? a now-ms aging-ms))
          (ag-b (ascent-aged-starvation? b now-ms aging-ms)))
      (cond
       ((and ag-a (not ag-b)) #t)
       ((and ag-b (not ag-a)) #f)
       ((and ag-a ag-b) (fx< ca.enqueue-seq cb.enqueue-seq))
       (else
        (let* ((u-a (ascent-sla-urgent? a now-ms slack-thresh-ms))
               (u-b (ascent-sla-urgent? b now-ms slack-thresh-ms))
               (tier-a (cond (u-a 2)
                             ((fx> ca.priority-boost 0) 1)
                             ((fx< ca.priority-boost 0) -1)
                             (else 0)))
               (tier-b (cond (u-b 2)
                             ((fx> cb.priority-boost 0) 1)
                             ((fx< cb.priority-boost 0) -1)
                             (else 0))))
          (cond
           ((not (fx= tier-a tier-b)) (fx> tier-a tier-b))
           ;; Within urgent tier, earliest deadline first
           ((and u-a u-b ca.deadline-ms cb.deadline-ms
                 (not (= ca.deadline-ms cb.deadline-ms)))
            (< ca.deadline-ms cb.deadline-ms))
           ;; Within high-priority tier, higher boost first
           ((not (fx= ca.priority-boost cb.priority-boost))
            (fx> ca.priority-boost cb.priority-boost))
           (else
            (let ((svc-a (ascent-plas-effective-service a))
                  (svc-b (ascent-plas-effective-service b)))
              (cond
               ((not (fx= svc-a svc-b)) (fx< svc-a svc-b))
               ((not (fx= ca.warm-prefix-toks cb.warm-prefix-toks))
                (fx> ca.warm-prefix-toks cb.warm-prefix-toks))
               (else (fx< ca.enqueue-seq cb.enqueue-seq))))))))))))

;;; Order a list of `admission-candidate`s by PLAS + SLA + Aging.
;;; Returns `(values ordered-candidates reordered-count urgent-count)`.
(def (ascent-order-pending-candidates (cands : :list)
                                      (now-ms : :integer)
                                      (slack-thresh-ms : :fixnum := +ascent-sla-urgent-slack-ms+)
                                      (aging-ms : :fixnum := +ascent-aging-floor-ms+))
  (let* ((ordered
          (%ascent-stable-sort
            cands
            (lambda (a b)
              (ascent-plas-sla-precedes? a b now-ms slack-thresh-ms aging-ms))))
         (reordered
          (let lp ((orig cands :- :list) (ord ordered :- :list) (cnt 0 :- :fixnum))
            => :fixnum
            (if (or (null? orig) (null? ord))
              cnt
              (lp (cdr orig) (cdr ord)
                  (if (fx= (admission-candidate-enqueue-seq (car orig))
                           (admission-candidate-enqueue-seq (car ord)))
                    cnt
                    (fx+ cnt 1))))))
         (urgent
          (let lp ((xs ordered :- :list) (cnt 0 :- :fixnum))
            => :fixnum
            (if (null? xs)
              cnt
              (lp (cdr xs)
                  (if (ascent-sla-urgent? (car xs) now-ms slack-thresh-ms)
                    (fx+ cnt 1)
                    cnt))))))
    (values ordered reordered urgent)))
