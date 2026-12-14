;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure functional kernel for Kontinuum's unified Scheme Tile Pipeline
;;; (Gerbil v0.19 typed MOP + POO Flow / Yuanxu functional kernel style).

(import "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))
(export device->code
        effect->code
        task-rows-of
        edge-rows-of
        discover-overlap-pairs
        compute-wave-schedule
        with-finally
        elapsed-us-since)

(def (device->code (dev : :symbol))
  => :fixnum
  (case dev
    ((gpu0)  1)
    ((gpu1)  2)
    ((link0) 3)
    ((amx0)  4)
    (else    0)))

(def (effect->code (eff : :symbol))
  => :fixnum
  (if (eq? eff 'linear-one-shot) 1 0))

(def (task-rows-of (tasks :~ (list-of? tile-task-node?) :- :list))
  => :list
  (:- (map (lambda ((t :- tile-task-node))
             (list t.id (device->code t.device) (effect->code t.effect-kind)))
           tasks)
      :list))

(def (edge-rows-of (tasks :~ (list-of? tile-task-node?) :- :list))
  => :list
  (:- (apply append
             (map (lambda ((t :- tile-task-node))
                    (map (lambda (dep) (list dep t.id)) t.after-ids))
                  tasks))
      :list))

;;; Pure discovery of cross-device concurrent overlap pairs:
;;; distinct devices with no transitive dependency edge between them.
(def (discover-overlap-pairs (tasks :~ (list-of? tile-task-node?) :- :list)
                             (ordered-pairs : :list))
  => :list
  (let outer ((xs tasks :- :list) (acc '() :- :list))
    => :list
    (if (null? xs)
      (:- (reverse acc) :list)
      (using (a (car xs) :- tile-task-node)
        (outer
          (cdr xs)
          (let inner ((ys (cdr xs) :- :list) (iacc acc :- :list))
            => :list
            (if (null? ys)
              iacc
              (using (b (car ys) :- tile-task-node)
                (if (and (not (eq? a.device b.device))
                         (not (member (list a.id b.id) ordered-pairs)))
                  (inner (cdr ys) (cons (list a.id b.id) iacc))
                  (inner (cdr ys) iacc))))))))))

;;; Compute critical-path wave assignments and sequential vs overlapped latency.
(def (compute-wave-schedule (tasks :~ (list-of? tile-task-node?) :- :list))
  (let ((wave-map (make-table))
        (finish-map (make-table)))
    (let relax ((pass 0 :- :fixnum))
      (when (fx< pass (fx+ (length tasks) 1))
        (for-each
          (lambda ((t :- tile-task-node))
            (let* ((deps t.after-ids)
                   (w (if (null? deps)
                        0
                        (+ 1 (foldl (lambda (d m) (max m (table-ref wave-map d 0))) 0 deps))))
                   (start-t (foldl (lambda (d m) (max m (table-ref finish-map d 0))) 0 deps)))
              (table-set! wave-map t.id w)
              (table-set! finish-map t.id (+ start-t t.cost-us))))
          tasks)
        (relax (fx+ pass 1))))
    (let* ((waves (map (lambda ((t :- tile-task-node)) (list t.id (table-ref wave-map t.id 0))) tasks))
           (max-wave (foldl (lambda (w m) (max m (cadr w))) 0 waves))
           (seq-cost (foldl (lambda ((t :- tile-task-node) acc) (+ acc t.cost-us)) 0 tasks))
           (ovl-cost (foldl (lambda ((t :- tile-task-node) m) (max m (table-ref finish-map t.id 0))) 0 tasks)))
      (values (+ max-wave 1) waves seq-cost ovl-cost))))

(def (with-finally (cleanup : :procedure) (thunk : :procedure))
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

(def (elapsed-us-since (t0 : :real))
  => :integer
  (:- (max 1 (inexact->exact (round (* (- (host-clock-now-s) t0) 1000000.0)))) :integer))
