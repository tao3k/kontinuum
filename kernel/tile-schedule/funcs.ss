;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure functional kernel for Exo 2-style composable scheduling, Legion region
;;; access encoding, and ContinuationSchedule joint cost evaluation.

(export perm->code
        effect-class->code
        cut-policy->code
        symbol->stable-id
        join-symbol-table
        profile-entry-us
        profile-service-us
        profile-peak-pages
        profile-window-feasible?
        profile-window-ticks
        evaluate-layout-trace
        evaluate-online-orphan-decision)

(def (perm->code (perm : :symbol))
  => :fixnum
  (case perm
    ((read)   0)
    ((write)  1)
    ((reduce) 2)
    (else     1)))

(def (effect-class->code (eff : :symbol))
  => :fixnum
  (case eff
    ((pure-cow-multishot) 0)
    ((linear-one-shot)    1)
    ((committed-external) 2)
    (else                 1)))

(def (cut-policy->code (pol : :symbol))
  => :fixnum
  (case pol
    ((keep)   0)
    ((replay) 1)
    (else     0)))

;;; Assign deterministic small integer IDs for Ascent relational tuples.
(def (symbol->stable-id (tbl : :table) (sym : :symbol))
  => :fixnum
  (let ((existing (table-ref tbl sym #f)))
    (if existing
      (:- existing :fixnum)
      (let ((id (fx+ (table-length tbl) 1)))
        (table-set! tbl sym id)
        id))))

(def (join-symbol-table (syms : :list))
  => :table
  (let ((tbl (make-table)))
    (for-each (lambda (s) (symbol->stable-id tbl s)) syms)
    tbl))

;;; Mirror of ContinuationSchedule.lean cost & page-budget equations.
(def (profile-entry-us (forward-us : :integer) (setup-us : :integer) (layout : :symbol))
  => :integer
  (if (eq? layout 'keep)
    (+ forward-us setup-us)
    forward-us))

(def (profile-service-us (restore-us : :integer)
                         (replay-extra-us : :integer)
                         (suffix-us : :integer)
                         (layout : :symbol))
  => :integer
  (if (eq? layout 'keep)
    (+ restore-us suffix-us)
    (+ restore-us replay-extra-us suffix-us)))

(def (profile-peak-pages (base-pages : :integer)
                         (saved-pages : :integer)
                         (lane-pages-keep : :integer)
                         (lane-pages-replay : :integer)
                         (orphan-pages : :integer)
                         (layout : :symbol)
                         (width : :symbol))
  => :integer
  (let ((saved (if (eq? layout 'keep) saved-pages 0))
        (lane  (if (eq? layout 'keep) lane-pages-keep lane-pages-replay))
        (mult  (if (eq? width 'paired) 2 1)))
    (+ base-pages orphan-pages saved (* mult lane))))

(def (profile-window-feasible? (budget-pages : :integer)
                               (base-pages : :integer)
                               (saved-pages : :integer)
                               (lane-pages-keep : :integer)
                               (lane-pages-replay : :integer)
                               (orphan-pages : :integer)
                               (ready-count : :fixnum)
                               (regions-disjoint? : :boolean)
                               (layout : :symbol)
                               (width : :symbol))
  => :boolean
  (let ((peak (profile-peak-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                  orphan-pages layout width)))
    (and (<= peak budget-pages)
         (cond
          ((eq? width 'serial) #t)
          ((eq? width 'paired) (and (fx>= ready-count 2) regions-disjoint?))
          (else #f)))))

(def (profile-window-ticks (restore-us : :integer)
                           (replay-extra-us : :integer)
                           (suffix-us : :integer)
                           (pair-tax-keep-us : :integer)
                           (pair-tax-replay-us : :integer)
                           (ready-count : :fixnum)
                           (layout : :symbol)
                           (width : :symbol))
  => :integer
  (let ((svc (profile-service-us restore-us replay-extra-us suffix-us layout))
        (ptax (if (eq? layout 'keep) pair-tax-keep-us pair-tax-replay-us)))
    (cond
     ((fx<= ready-count 0) 0)
     ((fx= ready-count 1) svc)
     ((eq? width 'paired) (+ svc ptax))
     (else (* ready-count svc)))))

;;; Evaluate a complete demand window trace for a fixed layout and width policy
;;; ('serial, 'paired, or 'adaptive-best).
;;; Each window is a vector: #(ready-count orphan-pages orphan-wait-us disjoint?).
;;; Returns (values feasible? total-us peak-pages wait-used? chosen-widths).
(def (evaluate-layout-trace (forward-us : :integer)
                            (setup-us : :integer)
                            (restore-us : :integer)
                            (replay-extra-us : :integer)
                            (suffix-us : :integer)
                            (pair-tax-keep-us : :integer)
                            (pair-tax-replay-us : :integer)
                            (base-pages : :integer)
                            (saved-pages : :integer)
                            (lane-pages-keep : :integer)
                            (lane-pages-replay : :integer)
                            (cold-peak-pages : :integer)
                            (budget-pages : :integer)
                            (layout : :symbol)
                            (width-mode : :symbol)
                            (windows : :list))
  (let* ((cold-pages (max cold-peak-pages
                          (+ base-pages (if (eq? layout 'keep) saved-pages 0))))
         (cold-ok? (<= cold-pages budget-pages)))
    (if (not cold-ok?)
      (values #f -1 cold-pages #f '())
      (let loop ((ws windows)
                 (acc-us (profile-entry-us forward-us setup-us layout))
                 (max-pk cold-pages)
                 (any-wait? #f)
                 (widths '()))
        (if (null? ws)
          (values #t acc-us max-pk any-wait? (reverse widths))
          (let* ((w (car ws))
                 (ready (vector-ref w 0))
                 (orphans (vector-ref w 1))
                 (wait-us (vector-ref w 2))
                 (disj? (vector-ref w 3))
                 (ser-ok? (profile-window-feasible?
                            budget-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                            orphans ready disj? layout 'serial))
                 (ser-us (if ser-ok?
                           (profile-window-ticks restore-us replay-extra-us suffix-us
                                                 pair-tax-keep-us pair-tax-replay-us
                                                 ready layout 'serial)
                           -1))
                 (ser-pk (profile-peak-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                             orphans layout 'serial))
                 (par-now-ok? (profile-window-feasible?
                                budget-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                orphans ready disj? layout 'paired))
                 (par-now-us (if par-now-ok?
                               (profile-window-ticks restore-us replay-extra-us suffix-us
                                                     pair-tax-keep-us pair-tax-replay-us
                                                     ready layout 'paired)
                               -1))
                 (par-now-pk (profile-peak-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                                 orphans layout 'paired))
                 ;; OnlineContinuationSchedule.lean: waiting `wait-us` frees orphan pages.
                 (par-wait-ok? (and (> orphans 0)
                                    (not par-now-ok?)
                                    (profile-window-feasible?
                                      budget-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                      0 ready disj? layout 'paired)))
                 (par-wait-us (if par-wait-ok?
                                (+ wait-us
                                   (profile-window-ticks restore-us replay-extra-us suffix-us
                                                         pair-tax-keep-us pair-tax-replay-us
                                                         ready layout 'paired))
                                -1))
                 (par-wait-pk (profile-peak-pages base-pages saved-pages lane-pages-keep lane-pages-replay
                                                  0 layout 'paired)))
            (cond
             ((eq? width-mode 'serial)
              (if ser-ok?
                (loop (cdr ws) (+ acc-us ser-us) (max max-pk ser-pk) any-wait? (cons 'serial widths))
                (values #f -1 (max max-pk ser-pk) any-wait? (reverse widths))))
             ((eq? width-mode 'paired)
              (if par-now-ok?
                (loop (cdr ws) (+ acc-us par-now-us) (max max-pk par-now-pk) any-wait? (cons 'paired widths))
                (values #f -1 (max max-pk par-now-pk) any-wait? (reverse widths))))
             (else
              ;; 'adaptive-best (jointly chooses serial vs paired vs wait-then-paired)
              (let* ((cand '())
                     (cand (if ser-ok? (cons (vector ser-us ser-pk #f 'serial) cand) cand))
                     (cand (if par-now-ok? (cons (vector par-now-us par-now-pk #f 'paired) cand) cand))
                     (cand (if par-wait-ok? (cons (vector par-wait-us par-wait-pk #t 'wait-paired) cand) cand)))
                (if (null? cand)
                  (values #f -1 (max max-pk ser-pk) any-wait? (reverse widths))
                  (let ((best (foldl (lambda (c b) (if (< (vector-ref c 0) (vector-ref b 0)) c b))
                                     (car cand) (cdr cand))))
                    (loop (cdr ws)
                          (+ acc-us (vector-ref best 0))
                          (max max-pk (vector-ref best 1))
                          (or any-wait? (vector-ref best 2))
                          (cons (vector-ref best 3) widths)))))))))))))

;;; OnlineContinuationSchedule.lean helper: decide whether waiting `wait-us`
;;; for orphan GPU pin retirement beats immediate serial dispatch.
(def (evaluate-online-orphan-decision (paired-us : :integer)
                                      (serial-us : :integer)
                                      (wait-us : :integer))
  => :symbol
  (if (< (+ paired-us wait-us) serial-us)
    'wait-then-paired
    'dispatch-serial-now))
