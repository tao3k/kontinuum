;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Gerbil Scheme thread nurseries, work-stealing parallel combinators,
;;; synchronization barriers, and channels (`:std/sync/nursery`, `:std/sync/barrier`,
;;; `:std/sync/channel`).

(import :std/sync/nursery
        :std/sync/barrier
        :std/sync/channel
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops)

(export thread-runtime-kind
        with-thread-nursery
        spawn-in-nursery
        cancel-nursery!
        nursery-is-cancelled?
        parallel-range
        partition-disjoint-range
        parallel-for-each-range!
        parallel-map-list
        parallel-reduce-list
        make-sync-barrier
        sync-barrier-wait!
        make-msg-channel
        msg-channel-put
        msg-channel-get
        msg-channel-close)

(def (thread-runtime-kind)
  => :symbol
  'unified-threads)

(def (with-thread-nursery (proc : :procedure)) (with-nursery proc))
(def (spawn-in-nursery n (thunk : :procedure)) (nursery-spawn n thunk))
(def (cancel-nursery! n) (nursery-cancel! n))
(def (nursery-is-cancelled? n) => :boolean (nursery-cancelled? n))
(def (parallel-range (s : :fixnum) (e : :fixnum) (f : :procedure)) (parallel-for s e f))
(def (parallel-map-list (f : :procedure) (xs : :list)) => :list (parallel-map f xs))
(def (parallel-reduce-list (f : :procedure) init (comb : :procedure) (xs : :list))
  (parallel-reduce f init comb xs))

(def (make-sync-barrier (n : :fixnum)) (make-barrier n))
(def (sync-barrier-wait! bar) (barrier-post! bar) (barrier-wait! bar))
(def (make-msg-channel (cap : :fixnum := 64)) (make-channel cap))
(def (msg-channel-put ch v) (channel-put ch v))
(def (msg-channel-get ch) (channel-get ch))
(def (msg-channel-close ch) (channel-close ch))

;; Exact zero-gap, zero-overlap static partition of `[0, count)` for lane `wid` of `workers`.
(def (partition-disjoint-range (count : :fixnum) (workers : :fixnum) (wid : :fixnum))
  (if (or (fx<= count 0) (fx<= workers 0) (fx< wid 0) (fx>= wid workers))
    (values 0 0)
    (values (:- (quotient (* count wid) workers) :fixnum)
            (:- (quotient (* count (+ wid 1)) workers) :fixnum))))

;; Unified Gerbil native-thread parallel range dispatch over `[0, count)`:
;; executes lane 0 inline on caller while spawning lanes `1 .. eff-w - 1`
;; inside `with-thread-nursery` directly on Gambit/Gerbil's M:N thread scheduler.
(def (parallel-for-each-range! (count : :fixnum) (workers : :fixnum) (worker-fn : :procedure))
  => :fixnum
  (let ((eff-w (if (fx<= count 0) 0 (fxmin count (fxmax 1 workers)))))
    (cond
     ((fx= eff-w 0) 0)
     ((fx= eff-w 1)
      (worker-fn 0 0 count)
      1)
     (else
      (with-thread-nursery
        (lambda (nursery)
          (let lp ((tid 1))
            (when (fx< tid eff-w)
              (let-values (((lo hi) (partition-disjoint-range count eff-w tid)))
                (when (fx< lo hi)
                  (let ((w tid))
                    (spawn-in-nursery nursery (lambda () (worker-fn w lo hi))))))
              (lp (fx+ tid 1))))
          (let-values (((lo0 hi0) (partition-disjoint-range count eff-w 0)))
            (when (fx< lo0 hi0)
              (worker-fn 0 lo0 hi0)))))
      eff-w))))
