;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Federated Tree-Race Speculative P/D Quorum Dispatch (`pd-tree-race.ss`).
;;;
;;; Launches `K` concurrent speculative SRFI-226 one-shot fibers across candidate
;;; peer DIDs with `0` pinned carriers, harvests bounded 120Hz VSync quanta until
;;; the first winner completes, atomically cancels all `K - 1` losing tickets
;;; (reclaiming arena slots AND pooled scratch slabs exact-once with `0` leaks),
;;; and drains late stale-epoch CQEs cleanly to `inflight == 0`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        "./nm-async-scheduler.ss"
        "./pd-staging-handoff.ss")

(export
  (struct-out pd-tree-race-result)
  pd-staging-dispatch-tree-race!)

(defstruct pd-tree-race-result
  ((status            : :symbol)  ; 'ok | 'fail-closed-empty | 'fail-closed-exhausted
   (winner-peer-did   : :t)       ; winning peer DID string or `#f`
   (winner-index      : :fixnum)
   (handoff-result    : :t)       ; `pd-staging-handoff-result` or `#f`
   (launched-branches : :fixnum)
   (cancelled-losers  : :fixnum)
   (quanta-pumped     : :fixnum))
  id: tao3k/kontinuum#pd-tree-race-result
  final: #t)

(def (%make-ticket-af-vec (k : :fixnum)) => :vector
  (let ((v (make-vector k #f)))
    (let lp ((i 0))
      (when (fx< i k)
        (vector-set! v i (make-atomic-fxbox -1))
        (lp (fx+ i 1))))
    v))

;; Federated Tree-Race Speculative P/D Quorum Dispatch (`0` pinned carriers, `0` leaked slabs/slots).
(def (pd-staging-dispatch-tree-race!
       (coord : pd-staging-handoff-coordinator)
       (peer-dids : :list)
       (actor-name : :string)
       (block-idx : :fixnum)
       (slab-u8 : :u8vector)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       (flops : :integer := 1000000)
       (latency-us : :flonum := 10.0)
       (achieved-gb-s : :flonum := 4.0)
       (max-quanta : :fixnum := 64)) => pd-tree-race-result
  (let ((k (length peer-dids)))
    (if (fx<= k 0)
      (make-pd-tree-race-result 'fail-closed-empty #f -1 #f 0 0 0)
      (let* ((sched      (pd-staging-handoff-scheduler coord))
             (vguard     (pd-staging-handoff-coordinator-vsync-guard coord))
             (peers-vec  (list->vector peer-dids))
             (tkt-afs    (%make-ticket-af-vec k))
             (win-af     (make-atomic-fxbox -1))
             (win-res-ab (make-atomic-box #f)))
        (let lp ((i 0))
          (when (fx< i k)
            (let ((pdid (:- (vector-ref peers-vec i) :string))
                  (taf  (:- (vector-ref tkt-afs i) AtomicFxBox)))
              (staging-nm-scheduler-run-actor!
                sched
                (lambda ()
                  (let ((res (pd-staging-dispatch-kv-handoff-async!
                               coord pdid actor-name block-idx slab-u8
                               raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                               flops latency-us achieved-gb-s #f
                               (lambda (tkt) (atomic-fxbox-set! taf tkt (memory-order release))))))
                    (when (and (eq? (pd-staging-handoff-result-status res) 'ok)
                               (fx= (atomic-fxbox-compare-and-swap! win-af -1 i (memory-order acquire-release)) -1))
                      (atomic-box-set! win-res-ab res (memory-order release)))))))
            (lp (fx+ i 1))))
        ;; Pump bounded 1-ticket VSync quanta until first speculative winner lands so K-1 losers
        ;; are cancelled mid-flight BEFORE their CQEs resume.
        (let ((quanta 0))
          (let pump ()
            (when (and (fx< (atomic-fxbox-ref win-af (memory-order acquire)) 0)
                       (fx< quanta max-quanta))
              (set! quanta (fx+ quanta 1))
              (staging-nm-scheduler-harvest-quantum! sched vguard 1)
              (pump)))
          (let ((widx (atomic-fxbox-ref win-af (memory-order acquire)))
                (cancelled 0))
            (let clp ((i 0))
              (when (fx< i k)
                (unless (fx= i widx)
                  (let ((tkt (atomic-fxbox-ref (:- (vector-ref tkt-afs i) AtomicFxBox) (memory-order acquire))))
                    (when (and (fx>= tkt 0) (pd-staging-cancel-handoff-ticket! coord tkt))
                      (set! cancelled (fx+ cancelled 1)))))
                (clp (fx+ i 1))))
            (staging-nm-scheduler-drain-until-idle! sched vguard max-quanta)
            (if (fx>= widx 0)
              (begin
                (atomic-fxbox-fetch-add!
                  (pd-staging-handoff-coordinator-treerace-wins-af coord)
                  1 (memory-order acquire-release))
                (make-pd-tree-race-result
                  'ok (vector-ref peers-vec widx) widx
                  (atomic-box-ref win-res-ab (memory-order acquire))
                  k cancelled quanta))
              (make-pd-tree-race-result 'fail-closed-exhausted #f -1 #f k cancelled quanta))))))))
