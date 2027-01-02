;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/jepa-cluster-session-eviction
;;; Plane:     Server.HttpPlane
;;;
;;; Lock-Free (`atomic-box` CAS) Bounded Capacity/TTL Session Eviction,
;;; Write-Ahead Monotonic AGM `DRed` Causal Tombstone Preservation, and
;;; Exact-Once Zero-Zombie `stree-session-arena` Teardown
;;; (`< 240` LOC, zero C/FFI, zero OS mutexes).

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/edvm/speculative-tree-session-arena)

(export
  (struct-out jepa-cluster-session-tombstone)
  jepa-cluster-now-ms
  jepa-cluster-tombstone-lookup
  jepa-cluster-tombstone-merge-cas!
  jepa-cluster-claim-and-destroy-arena!
  jepa-cluster-evict-bounded-cas!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct jepa-cluster-session-tombstone
  ((dred-epoch           : :fixnum)
   (retracted-clause-ids : :list))
  transparent: #t final: #t
  id: tao3k/kontinuum/server/http-plane#jepa-cluster-session-tombstone)

(def (jepa-cluster-now-ms) => :fixnum
  (:- (inexact->exact (floor (fl* (time->seconds (current-time)) 1000.0))) :fixnum))

(def (%str-alist-ref (sid : :string) xs)
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (caar cur) sid) (cdar cur))
      (else (lp (cdr cur))))))

(def (%str-alist-replace (sid : :string) val xs)
  (let lp ((cur xs) (acc '()) (found? #f))
    (cond
      ((null? cur)
       (if found? (reverse acc) (cons (cons sid val) (reverse acc))))
      ((string=? (caar cur) sid)
       (lp (cdr cur) (cons (cons sid val) acc) #t))
      (else
       (lp (cdr cur) (cons (car cur) acc) found?)))))

(def (%merge-retracted-ids (a : :list) (b : :list)) => :list
  (:- (let lp ((xs a) (acc b))
        (cond
          ((null? xs) acc)
          ((memv (car xs) acc) (lp (cdr xs) acc))
          (else (lp (cdr xs) (cons (car xs) acc)))))
      :list))

(def (jepa-cluster-tombstone-lookup tombstones-box (sid : :string))
  (%str-alist-ref sid (atomic-box-ref tombstones-box (memory-order acquire))))

(def (jepa-cluster-tombstone-merge-cas!
       tombstones-box (sid : :string) (epoch : :fixnum) (retracted-cids : :list))
  => jepa-cluster-session-tombstone
  (:- (let cas-lp ()
        (let* ((cur  (atomic-box-ref tombstones-box (memory-order acquire)))
               (prev (%str-alist-ref sid cur))
               (pe   (if (jepa-cluster-session-tombstone? prev)
                       (jepa-cluster-session-tombstone-dred-epoch prev) 0))
               (pr   (if (jepa-cluster-session-tombstone? prev)
                       (jepa-cluster-session-tombstone-retracted-clause-ids prev) '()))
               (ne   (fxmax pe (fxmax 0 epoch)))
               (nr   (%merge-retracted-ids retracted-cids pr))
               (next (make-jepa-cluster-session-tombstone ne nr))
               (nxs  (%str-alist-replace sid next cur)))
          (if (eq? (atomic-box-compare-and-swap!
                     tombstones-box cur nxs (memory-order acquire-release))
                   cur)
            next
            (cas-lp))))
      jepa-cluster-session-tombstone))

;; Exact-once CAS arena claim & teardown (`0` double-destroy, `0` zombies).
(def (jepa-cluster-claim-and-destroy-arena! arena-box) => :boolean
  (:- (let cas-lp ()
        (let ((ar (atomic-box-ref arena-box (memory-order acquire))))
          (if (not (stree-session-arena? ar))
            #f
            (if (eq? (atomic-box-compare-and-swap!
                       arena-box ar #f (memory-order acquire-release))
                     ar)
              (begin
                (stree-session-arena-destroy! ar)
                #t)
              (cas-lp)))))
      :boolean))

(def (%insert-by-ts (kv : :pair) (ts : :fixnum) (sorted : :list)) => :list
  (:- (let lp ((cur sorted) (acc '()))
        (if (or (null? cur) (fx<= ts (cdar cur)))
          (append (reverse acc) (cons (cons kv ts) cur))
          (lp (cdr cur) (cons (car cur) acc))))
      :list))

(def (%select-eviction-victims
       (alist : :list) (now-ms : :fixnum) (max-sessions : :fixnum)
       (idle-ttl-ms : :fixnum) protected-sid (get-last-access : :procedure))
  (let lp ((xs alist) (expired '()) (live-sorted '()) (live-cnt 0))
    (if (null? xs)
      (let* ((over (if (fx> max-sessions 0) (fxmax 0 (fx- live-cnt max-sessions)) 0)))
        (let pick ((rem live-sorted) (need over) (vics expired))
          (if (or (fx<= need 0) (null? rem))
            vics
            (let* ((kv (caar rem))
                   (sid (car kv)))
              (if (and (string? protected-sid) (string=? sid protected-sid))
                (pick (cdr rem) need vics)
                (pick (cdr rem) (fx- need 1) (cons kv vics)))))))
      (let* ((kv  (car xs))
             (sid (car kv))
             (st  (cdr kv))
             (ts  (get-last-access st))
             (prot? (and (string? protected-sid) (string=? sid protected-sid)))
             (exp?  (and (not prot?)
                         (fx> idle-ttl-ms 0)
                         (fx>= (fx- now-ms ts) idle-ttl-ms))))
        (if exp?
          (lp (cdr xs) (cons kv expired) live-sorted live-cnt)
          (lp (cdr xs) expired (%insert-by-ts kv ts live-sorted) (fx+ live-cnt 1)))))))

(def (%memq-val? st victims)
  (let lp ((vs victims))
    (cond
      ((null? vs) #f)
      ((eq? (cdar vs) st) #t)
      (else (lp (cdr vs))))))

(def (jepa-cluster-evict-bounded-cas!
       sessions-box tombstones-box (now-ms : :fixnum)
       (max-sessions : :fixnum) (idle-ttl-ms : :fixnum) protected-sid
       (get-last-access : :procedure)
       (get-epoch : :procedure)
       (get-retracted : :procedure)
       (get-arena-box : :procedure)
       (on-evict-fn : :procedure))
  (let cas-lp ()
    (let* ((cur (atomic-box-ref sessions-box (memory-order acquire)))
           (victims (%select-eviction-victims
                      cur now-ms max-sessions idle-ttl-ms protected-sid get-last-access)))
      (if (null? victims)
        (values 0 0)
        (begin
          ;; Write-ahead causal tombstone commit STRICTLY BEFORE session removal!
          (for-each
            (lambda (kv)
              (let ((sid (car kv)) (st (cdr kv)))
                (jepa-cluster-tombstone-merge-cas!
                  tombstones-box sid (get-epoch st) (get-retracted st))))
            victims)
          (let ((kept (let flp ((xs cur) (acc '()))
                        (cond
                          ((null? xs) (reverse acc))
                          ((%memq-val? (cdar xs) victims) (flp (cdr xs) acc))
                          (else (flp (cdr xs) (cons (car xs) acc)))))))
            (if (eq? (atomic-box-compare-and-swap!
                       sessions-box cur kept (memory-order acquire-release))
                     cur)
              (let* ((ev-cnt (length victims))
                     (rec-cnt
                       (let rlp ((vs victims) (rc 0))
                         (if (null? vs) rc
                           (rlp (cdr vs)
                                (if (jepa-cluster-claim-and-destroy-arena!
                                      (get-arena-box (cdar vs)))
                                  (fx+ rc 1) rc))))))
                (on-evict-fn ev-cnt rec-cnt)
                (values ev-cnt rec-cnt))
              (cas-lp))))))))
