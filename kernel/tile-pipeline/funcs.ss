;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure functional kernel for Kontinuum's unified Scheme Tile Pipeline
;;; (POO Flow / Yuanxu functional kernel style). Pure graph projections,
;;; wave-cost folding, and resource-safe execution helpers live here.

(import "./types.ss"
        :kontinuum-native/kontinuum-ffi)
(export device->code
        effect->code
        task-rows-of
        edge-rows-of
        discover-overlap-pairs
        compute-wave-schedule
        with-finally
        elapsed-us-since)

(def (device->code dev)
  (case dev
    ((gpu0)  1)
    ((gpu1)  2)
    ((link0) 3)
    ((amx0)  4)
    (else    0)))

(def (effect->code eff)
  (if (eq? eff 'linear-one-shot) 1 0))

(def (task-rows-of tasks)
  (map (lambda (t)
         (list (tile-task-node-id t)
               (device->code (tile-task-node-device t))
               (effect->code (tile-task-node-effect-kind t))))
       tasks))

(def (edge-rows-of tasks)
  (apply append
         (map (lambda (t)
                (map (lambda (dep) (list dep (tile-task-node-id t)))
                     (tile-task-node-after-ids t)))
              tasks)))

;;; Pure discovery of cross-device concurrent overlap pairs:
;;; distinct devices with no transitive dependency edge between them.
(def (discover-overlap-pairs tasks ordered-pairs)
  (let outer ((xs tasks) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((a (car xs)))
        (outer
          (cdr xs)
          (let inner ((ys (cdr xs)) (iacc acc))
            (if (null? ys)
              iacc
              (let ((b (car ys)))
                (if (and (not (eq? (tile-task-node-device a) (tile-task-node-device b)))
                         (not (member (list (tile-task-node-id a) (tile-task-node-id b)) ordered-pairs)))
                  (inner (cdr ys) (cons (list (tile-task-node-id a) (tile-task-node-id b)) iacc))
                  (inner (cdr ys) iacc))))))))))

;;; Compute critical-path wave assignments and sequential vs overlapped latency.
(def (compute-wave-schedule tasks)
  (let ((wave-map (make-table))
        (finish-map (make-table)))
    (let relax ((pass 0))
      (when (< pass (+ (length tasks) 1))
        (for-each
          (lambda (t)
            (let* ((deps (tile-task-node-after-ids t))
                   (w (if (null? deps)
                        0
                        (+ 1 (foldl (lambda (d m) (max m (table-ref wave-map d 0))) 0 deps))))
                   (start-t (foldl (lambda (d m) (max m (table-ref finish-map d 0))) 0 deps)))
              (table-set! wave-map (tile-task-node-id t) w)
              (table-set! finish-map (tile-task-node-id t) (+ start-t (tile-task-node-cost-us t)))))
          tasks)
        (relax (+ pass 1))))
    (let* ((waves (map (lambda (t) (list (tile-task-node-id t) (table-ref wave-map (tile-task-node-id t) 0))) tasks))
           (max-wave (foldl (lambda (w m) (max m (cadr w))) 0 waves))
           (seq-cost (foldl (lambda (t acc) (+ acc (tile-task-node-cost-us t))) 0 tasks))
           (ovl-cost (foldl (lambda (t m) (max m (table-ref finish-map (tile-task-node-id t) 0))) 0 tasks)))
      (values (+ max-wave 1) waves seq-cost ovl-cost))))

(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

(def (elapsed-us-since t0)
  (max 1 (inexact->exact (round (* (- (time->seconds (current-time)) t0) 1000000.0)))))
