;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-graph-span-state
;;;
;;; Single-authority `device-graph-span-handle` state record, turn-gate macro,
;;; prefix-slot capture/eviction helpers, and fault telemetry for
;;; `device-graph-span-actuator.ss`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        :clan/poo/object
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/epistemic-collapse/cegar-early-exit-driver
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-sync
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        (only-in :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/telemetry
                 default-device-span-actuator-telemetry-sink)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current))

(export
  *device-graph-span-actuator-fault-count*
  device-graph-span-actuator-fault-count
  reset-device-graph-span-actuator-fault-count!
  %device-graph-span-actuator-record-fault!
  %dg-hook-seq-b
  (struct-out device-graph-span-handle)
  %dg-live-locked?
  %dg-ensure-toks-in!
  %with-dg-turn-gate
  %dg-sync-breaker-hook!
  %dg-demote-shadow-off-lock!
  %dg-list-take
  %dg-list-prefix?
  %dg-lcp-len
  %dg-list-take-rev
  %dg-trec!
  %dg-capture-prompt-end-slot-locked!
  %dg-release-prefix-slot-locked!
  %dg-drain-pending-evict-locked!
  device-graph-span-evict-prefix-cache!
  device-graph-span-shadow-anchor-coord
  device-graph-span-prefix-cache-stats
  device-graph-span-last-begin-stats)

(def *device-graph-span-actuator-fault-count* (make-atomic-fxbox 0))
(def (device-graph-span-actuator-fault-count) => :fixnum
  (atomic-fxbox-ref *device-graph-span-actuator-fault-count* (memory-order acquire)))
(def (reset-device-graph-span-actuator-fault-count!) => :void
  (atomic-fxbox-set! *device-graph-span-actuator-fault-count* 0 (memory-order release)) (void))
(def (%device-graph-span-actuator-record-fault! _e)
  (atomic-fxbox-fetch-add! *device-graph-span-actuator-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Single-Authority Device Graph Session Handle & Prefix-Slot Lifecycle
;; ============================================================================

(def %dg-hook-seq-b (make-atomic-fxbox 0))

(defstruct device-graph-span-handle
  (sess prog tenc backend
   (eos-ids : :list) (wave-bytes : :integer) fg-opt (track-id : :symbol)
   (pending-tok : :fixnum) (step-seed : :fixnum) (prompt-toks : :list)
   (toks-in : :s32vector) (toks-out : :s32vector) (utf8-buf : :u8vector)
   (turn-mu : AtomicBox) (turn-owner : AtomicBox) closed-b
   (prefix-slot-id : :fixnum) (prefix-slot-epoch : :fixnum)
   (prefix-pf-toks : :list) (prefix-full-toks : :list)
   (prefix-wire : :string) (prefix-think? : :boolean)
   (mt-slot-id : :fixnum) (mt-slot-epoch : :fixnum) (mt-pf-toks : :list)
   (eph-tail-nt : :fixnum) (eph-tail-th : :fixnum)
   (close-toks-nt : :list) (close-toks-th : :list) (bos-len : :fixnum)
   (live-kv-rev : :list) (live-kv-len : :fixnum)
   (last-begin-ntok : :fixnum) (last-begin-saved : :fixnum)
   (last-begin-delta : :fixnum) (last-begin-ms : :flonum)
   (prefix-hits : :fixnum) (prefix-tokens-saved : :fixnum)
   (prefix-evictions : :fixnum) (prefix-evict-ack : :fixnum)
   prefix-evict-req-b (evict-hook-id : :symbol) evict-cb-b
   shadow-coord (session-id : :string) (tenant-id : :string)
   (domain-tag : :string) (policy-seal : :string)
   (shadow-demotions : :fixnum) (shadow-resumes : :fixnum)
   (compositional-resumes : :fixnum) (anchor-advances : :fixnum)
   wave-gov prewarm-coord (mcone-holes : :t) cegar-ctx)
  transparent: #t
  final: #t)

(def (%dg-live-locked? (dh : device-graph-span-handle)) => :boolean
  (and (fx= (atomic-fxbox-ref (device-graph-span-handle-closed-b dh) (memory-order acquire)) 0)
       (if (device-graph-span-handle-sess dh) #t #f)))

(def (%dg-ensure-toks-in! (dh : device-graph-span-handle) (need : :fixnum)) => :s32vector
  (let ((cur (device-graph-span-handle-toks-in dh)))
    (if (fx<= need (s32vector-length cur))
      cur
      (let* ((cap (fxmax need (fx* (s32vector-length cur) 2)))
             (nv  (make-s32vector cap 0)))
        (set! (device-graph-span-handle-toks-in dh) nv)
        nv))))

(defrules %with-dg-turn-gate ()
  ((_ dh body ...)
   (let ((__dh dh))
     (with-completion-fifo-gate (device-graph-span-handle-turn-mu __dh)
       (dynamic-wind
         (lambda () (atomic-box-set! (device-graph-span-handle-turn-owner __dh) (host-thread-current) (memory-order release)))
         (lambda () body ...)
         (lambda () (atomic-box-set! (device-graph-span-handle-turn-owner __dh) #f (memory-order release))))))))

(def (%dg-sync-breaker-hook! (dh : device-graph-span-handle)) => :void
  (let* ((cur-cb (residency-wave-guard-circuit-breaker))
         (cb-val (and (residency-circuit-breaker? cur-cb) cur-cb))
         (old-cb (atomic-box-ref (device-graph-span-handle-evict-cb-b dh) (memory-order acquire))))
    (when (and cb-val (not (eq? cb-val old-cb))
               (fx= (atomic-fxbox-ref (device-graph-span-handle-closed-b dh) (memory-order acquire)) 0))
      (when (eq? (atomic-box-compare-and-swap! (device-graph-span-handle-evict-cb-b dh) old-cb cb-val (memory-order acquire-release)) old-cb)
        (when (residency-circuit-breaker? old-cb)
          (circuit-breaker-unregister-evict-hook!
            (:- old-cb residency-breaker) (device-graph-span-handle-evict-hook-id dh)))
        (circuit-breaker-register-evict-hook!
          (:- cb-val residency-breaker) (device-graph-span-handle-evict-hook-id dh)
          (lambda () (device-graph-span-evict-prefix-cache! dh))))))
  (void))

(def (%dg-demote-shadow-off-lock! (dh : device-graph-span-handle)) => :void
  (let ((sc (device-graph-span-handle-shadow-coord dh)))
    (when (metal-shadow-anchor-coordinator? sc)
      (.call sc .demote-on-breaker-trip! (device-graph-span-handle-session-id dh))))
  (void))

(def (%dg-list-take xs (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '())) => :list
    (if (or (fx<= n 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%dg-list-prefix? pref xs) => :boolean
  (let lp ((a pref) (b xs)) => :boolean
    (cond ((null? a) #t) ((null? b) #f)
          ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (lp (cdr a) (cdr b))) (else #f))))

(def (%dg-lcp-len (a : :list) (b : :list) (limit : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (fx>= k limit) (null? xs) (null? ys)
            (not (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))))
      k (lp (cdr xs) (cdr ys) (fx+ k 1)))))

(def (%dg-list-take-rev (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '() :- :list)) => :list
    (if (or (fx<= n 0) (null? cur)) acc (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%dg-trec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink slot delta) (void))

(def (%dg-capture-prompt-end-slot-locked! (dh : device-graph-span-handle)
                                          (out-pids : :list) (op-len : :fixnum)
                                          (ftok : :fixnum) (advance? : :boolean))
  (using (m dh :- device-graph-span-handle)
    (let* ((pool    (model-session-gdn-pool m.sess))
           (old-ex  m.prefix-slot-id)
           (next-ep (fx+ m.prefix-slot-epoch 1))
           (sid     (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                      (lambda () (gdn-pool-alloc-and-snapshot-async! pool -1 next-ep ftok)))))
      (if (fx< (:- sid :fixnum) 0)
        #f
        (begin
          (when (fx>= old-ex 0)
            (with-catch %device-graph-span-actuator-record-fault! (lambda () (gdn-pool-release-slot! pool old-ex))))
          (let ((pf-toks (%dg-list-take out-pids (fx- op-len 1))))
            (set! m.prefix-slot-id (:- sid :fixnum))
            (set! m.prefix-slot-epoch next-ep)
            (set! m.prefix-pf-toks pf-toks)
            (when advance? (set! m.anchor-advances (fx+ m.anchor-advances 1)))
            (list (:- sid :fixnum) next-ep pf-toks)))))))

(def (%dg-release-prefix-slot-locked! (dh : device-graph-span-handle) (count-evict? : :boolean)) => :boolean
  (using (m dh :- device-graph-span-handle)
    (let* ((sid m.prefix-slot-id) (msid m.mt-slot-id)
           (had? (or (fx>= sid 0) (fx>= msid 0) (fx> m.live-kv-len 0))))
      (when m.sess
        (let ((pool (model-session-gdn-pool m.sess)))
          (when (fx>= sid 0) (with-catch %device-graph-span-actuator-record-fault! (lambda () (gdn-pool-release-slot! pool sid))))
          (when (fx>= msid 0) (with-catch %device-graph-span-actuator-record-fault! (lambda () (gdn-pool-release-slot! pool msid))))))
      (set! m.prefix-slot-id -1) (set! m.prefix-pf-toks '()) (set! m.prefix-full-toks '())
      (set! m.prefix-wire "") (set! m.prefix-think? #f) (set! m.mt-slot-id -1) (set! m.mt-pf-toks '())
      (when count-evict?
        (hash-clear! m.mcone-holes)
        (when (cegar-exit-session? m.cegar-ctx) (cegar-exit-reset! m.cegar-ctx))
        (set! m.live-kv-rev '()) (set! m.live-kv-len 0)
        (when m.sess (with-catch %device-graph-span-actuator-record-fault! (lambda () (model-session-reset! m.sess)))))
      (when (and had? count-evict?)
        (set! m.prefix-evictions (fx+ m.prefix-evictions 1))
        (when (metal-shadow-anchor-coordinator? m.shadow-coord)
          (set! m.shadow-demotions (fx+ m.shadow-demotions 1)))
        (%dg-trec! 13 1))
      had?)))

(def (%dg-drain-pending-evict-locked! (dh : device-graph-span-handle)) => :boolean
  (let ((req (:- (atomic-fxbox-ref (device-graph-span-handle-prefix-evict-req-b dh) (memory-order acquire)) :fixnum)))
    (if (not (fx= req (device-graph-span-handle-prefix-evict-ack dh)))
      (begin (set! (device-graph-span-handle-prefix-evict-ack dh) req) (%dg-release-prefix-slot-locked! dh #t))
      #f)))

(def (device-graph-span-evict-prefix-cache! (h : device-graph-span-handle)) => :boolean
  (using (dh h :- device-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0))
      #f
      (begin
        (atomic-fxbox-fetch-add! dh.prefix-evict-req-b 1 (memory-order acquire-release))
        (if (eq? (atomic-box-ref dh.turn-owner (memory-order acquire)) (host-thread-current))
          (begin (%dg-demote-shadow-off-lock! dh) #t)
          (let ((had? (:- (%with-dg-turn-gate dh
                            (if (not (%dg-live-locked? dh)) #f
                              (let ((was? (or (fx>= dh.prefix-slot-id 0) (fx>= dh.mt-slot-id 0) (fx> dh.live-kv-len 0))))
                                (%dg-drain-pending-evict-locked! dh) was?))) :boolean)))
            (when had? (%dg-demote-shadow-off-lock! dh))
            had?))))))

(def (device-graph-span-shadow-anchor-coord (h : device-graph-span-handle))
  (device-graph-span-handle-shadow-coord h))

(def (device-graph-span-prefix-cache-stats (h : device-graph-span-handle)) => :list
  (using (dh h :- device-graph-span-handle)
    (let-values (((evicted? base-stats)
                  (%with-dg-turn-gate dh
                    (values (%dg-drain-pending-evict-locked! dh)
                            `((cached? . ,(or (fx>= dh.prefix-slot-id 0) (fx>= dh.mt-slot-id 0) (fx> dh.live-kv-len 0)))
                              (slot-id . ,dh.prefix-slot-id) (mt-slot-id . ,dh.mt-slot-id)
                              (live-kv-len . ,dh.live-kv-len) (epoch . ,dh.prefix-slot-epoch)
                              (prefix-len . ,(fxmax (length dh.prefix-pf-toks) (fxmax (length dh.mt-pf-toks) dh.live-kv-len)))
                              (hits . ,dh.prefix-hits) (tokens-saved . ,dh.prefix-tokens-saved)
                              (evictions . ,dh.prefix-evictions) (shadow-demotions . ,dh.shadow-demotions)
                              (shadow-resumes . ,dh.shadow-resumes) (compositional-resumes . ,dh.compositional-resumes)
                              (anchor-advances . ,dh.anchor-advances))))))
      (when evicted? (%dg-demote-shadow-off-lock! dh))
      (let* ((sc dh.shadow-coord)
             (sinfo (and (metal-shadow-anchor-coordinator? sc)
                         (.call sc .session-info dh.session-id)))
             (sh? (and (pair? sinfo) (let ((t (cdr (assq 'tier sinfo)))) (or (eq? t 'dual-shadow) (eq? t 'dram-only))))))
        (append base-stats `((shadow-cached? . ,(if sh? #t #f))))))))

(def (device-graph-span-last-begin-stats (h : device-graph-span-handle)) => :list
  (using (dh h :- device-graph-span-handle)
    (:- (%with-dg-turn-gate dh
          `((prompt-tokens . ,dh.last-begin-ntok) (prefix-saved . ,dh.last-begin-saved)
            (delta-prefill . ,dh.last-begin-delta) (begin-ms . ,dh.last-begin-ms)))
        :list)))
