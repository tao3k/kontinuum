;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-radix-prefix-ledger
;;;
;;; Constitutional Law 26 (`RC-1a..1d`, `SAC-22`, `SAC-25`) Live Multi-Branch
;;; Host-RAM Radix-Prefix Ledger for IDWR Serving:
;;;   - Holds strictly bounded (`<= max-branches`) Host-RAM prompt-prefix &
;;;     stratum-boundary metadata (`0 B` GPU memory overhead),
;;;   - Enforces strict fail-closed `(slot-id, epoch)` scope isolation via
;;;     `radix-ledger-branch-lookup-admissible?` (`cross-scope-hits == 0` always),
;;;   - Preserves conversational stratum boundaries across `M-Cone` turns and
;;;     multi-branch topic switches, projecting surviving boundaries into
;;;     attached `CertifiedSuper32` hardware `anchor_mask` (`0` GPU waves,
;;;     `0` tape invalidations).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 radix-ledger-branch-lookup-admissible?)
        "slot-natural-fork-bridge.ss")

(export
  (struct-out radix-prefix-branch-entry)
  (struct-out slot-radix-prefix-ledger)
  create-slot-radix-prefix-ledger
  slot-radix-prefix-ledger-clear!
  slot-radix-prefix-ledger-record-and-project!
  slot-radix-prefix-ledger-sync-anchors!
  slot-radix-prefix-ledger-stats)

(def +radix-ledger-max-prefix-toks+ 2048)

(defstruct radix-prefix-branch-entry
  ((slot-id      : :fixnum)
   (epoch        : :fixnum)
   (toks         : :list)
   (boundaries   : :list)
   (last-use-seq : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#radix-prefix-branch-entry)

(defstruct slot-radix-prefix-ledger
  ((max-branches          : :fixnum)
   (seq                   : :fixnum)
   (branches              : :list)
   lcp-hits-b
   cross-scope-rejects-b
   cross-scope-hits-b
   evictions-b
   anchors-pinned-b)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#slot-radix-prefix-ledger)

(def (create-slot-radix-prefix-ledger (max-branches : :fixnum := 16)) => slot-radix-prefix-ledger
  (make-slot-radix-prefix-ledger
    (fxmax 1 max-branches) 0 '()
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%take-bounded (xs : :list) (lim : :fixnum)) => :list
  (let lp ((r xs) (k lim) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%list-lcp (a : :list) (b : :list)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%merge-boundaries (a : :list) (b : :list) (lim : :fixnum)) => :list
  (def (ins (x : :fixnum) (xs : :list)) => :list
    (cond
      ((null? xs) (list x))
      ((fx< x (:- (car xs) :fixnum)) (cons x xs))
      ((fx= x (:- (car xs) :fixnum)) xs)
      (else (cons (car xs) (ins x (cdr xs))))))
  (let lp ((xs (append a b)) (acc '()))
    (if (null? xs)
      acc
      (let ((v (car xs)))
        (lp (cdr xs)
            (if (and (fixnum? v) (fx> (:- v :fixnum) 0) (fx< (:- v :fixnum) lim))
              (ins (:- v :fixnum) acc)
              acc))))))

(def (%evict-lru-branch (xs : :list)) => :list
  (if (null? xs)
    '()
    (let* ((min-e (let lp ((r (cdr xs)) (best (car xs)))
                    (if (null? r)
                      best
                      (let ((cur (car r)))
                        (lp (cdr r)
                            (if (fx< (radix-prefix-branch-entry-last-use-seq cur)
                                     (radix-prefix-branch-entry-last-use-seq best))
                              cur
                              best)))))))
      (let rm ((r xs) (acc '()) (dropped? #f))
        (if (null? r)
          (reverse acc)
          (if (and (not dropped?) (eq? (car r) min-e))
            (rm (cdr r) acc #t)
            (rm (cdr r) (cons (car r) acc) dropped?)))))))

(def (slot-radix-prefix-ledger-clear! ledger) => :fixnum
  (if (not (slot-radix-prefix-ledger? ledger))
    0
    (using (lg ledger :- slot-radix-prefix-ledger)
      (let ((n (length lg.branches)))
        (when (fx> n 0)
          (set! lg.branches '())
          (atomic-fxbox-fetch-add! lg.evictions-b n (memory-order acquire-release)))
        n))))

;; Record current turn's prompt prefix & stratum boundaries in Host-RAM (`0 B` GPU),
;; finding the longest same-`(slot, epoch)` prefix match under Law 26 `SAC-25`.
;; Returns `(values merged-boundaries best-lcp)`.
(def (slot-radix-prefix-ledger-record-and-project!
       (ledger : slot-radix-prefix-ledger)
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean))
  (using (lg ledger :- slot-radix-prefix-ledger)
    (let* ((pfx     (%take-bounded prompt-toks +radix-ledger-max-prefix-toks+))
           (cur-len (length lg.branches))
           (best-e  #f)
           (best-l  0))
      (when (pair? pfx)
        (for-each
          (lambda (e)
            (let ((lcp (%list-lcp (radix-prefix-branch-entry-toks e) pfx)))
              (when (fx> lcp 0)
                (let ((esl (radix-prefix-branch-entry-slot-id e))
                      (eep (radix-prefix-branch-entry-epoch e)))
                  (if (radix-ledger-branch-lookup-admissible?
                        req-slot esl req-epoch eep lcp total-toks evict-pending?
                        lg.max-branches cur-len)
                    (when (fx> lcp best-l)
                      (set! best-l lcp)
                      (set! best-e e))
                    (when (or (not (fx= req-slot esl)) (not (fx= req-epoch eep)))
                      (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))))))))
          lg.branches))
      (when (fx> best-l 0)
        (atomic-fxbox-fetch-add! lg.lcp-hits-b 1 (memory-order acquire-release)))
      (let* ((inherited (if best-e (radix-prefix-branch-entry-boundaries best-e) '()))
             (bnds      (%merge-boundaries extra-boundaries
                                           (if (fx> saved-toks 0) (cons saved-toks inherited) inherited)
                                           total-toks)))
        (when (and (not evict-pending?) (fx> req-slot 0) (fx= req-slot live-slot)
                   (fx>= req-epoch 0) (fx= req-epoch live-epoch) (pair? pfx))
          (set! lg.seq (fx+ lg.seq 1))
          (let ((new-e (make-radix-prefix-branch-entry req-slot req-epoch pfx bnds lg.seq)))
            (if (and best-e (fx= best-l (length (radix-prefix-branch-entry-toks best-e))))
              ;; Monotonic extension of the same branch: replace in place (0 extra slots).
              (set! lg.branches
                    (cons new-e (let rm ((r lg.branches) (acc '()))
                                  (if (null? r) (reverse acc)
                                    (if (eq? (car r) best-e)
                                      (rm (cdr r) acc)
                                      (rm (cdr r) (cons (car r) acc)))))))
              (begin
                (when (fx>= (length lg.branches) lg.max-branches)
                  (set! lg.branches (%evict-lru-branch lg.branches))
                  (atomic-fxbox-fetch-add! lg.evictions-b 1 (memory-order acquire-release)))
                (set! lg.branches (cons new-e lg.branches))))))
        (values bnds (fxmax saved-toks best-l))))))

(def (slot-radix-prefix-ledger-sync-anchors!
       ledger c4-opt
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean)
       (max-anchors : :fixnum := 16)) => :fixnum
  (if (not (slot-radix-prefix-ledger? ledger))
    (slot-natural-fork-sync-stratum-anchors!
      c4-opt extra-boundaries saved-toks total-toks max-anchors
      req-slot: req-slot live-slot: live-slot
      req-epoch: req-epoch live-epoch: live-epoch
      evict-pending?: evict-pending?)
    (let-values (((bnds _lcp)
                  (slot-radix-prefix-ledger-record-and-project!
                    ledger req-slot live-slot req-epoch live-epoch
                    prompt-toks extra-boundaries saved-toks total-toks evict-pending?)))
      (let ((pinned (slot-natural-fork-sync-stratum-anchors!
                      c4-opt bnds saved-toks total-toks max-anchors
                      req-slot: req-slot live-slot: live-slot
                      req-epoch: req-epoch live-epoch: live-epoch
                      evict-pending?: evict-pending?)))
        (atomic-fxbox-set! (slot-radix-prefix-ledger-anchors-pinned-b ledger)
                           pinned (memory-order release))
        pinned))))

(def (slot-radix-prefix-ledger-stats ledger) => :list
  (if (not (slot-radix-prefix-ledger? ledger))
    '()
    (using (lg ledger :- slot-radix-prefix-ledger)
      `((branches-tracked    . ,(length lg.branches))
        (max-branches        . ,lg.max-branches)
        (lcp-hits            . ,(atomic-fxbox-ref lg.lcp-hits-b (memory-order acquire)))
        (cross-scope-rejects . ,(atomic-fxbox-ref lg.cross-scope-rejects-b (memory-order acquire)))
        (cross-scope-hits    . ,(atomic-fxbox-ref lg.cross-scope-hits-b (memory-order acquire)))
        (evictions           . ,(atomic-fxbox-ref lg.evictions-b (memory-order acquire)))
        (anchors-pinned      . ,(atomic-fxbox-ref lg.anchors-pinned-b (memory-order acquire)))))))
