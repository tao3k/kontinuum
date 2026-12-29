;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-graph-span-actuator
;;; Feature:   Portable Device Graph Session Bridge (`DeviceSpanSessionIface`,
;;;            `WaveActuatorIface`, `TreeWaveActuatorIface`,
;;;            `BatchedWaveActuatorIface`, `StratumWaveActuatorIface`) guarded by
;;;            `ResidencyWaveGuard` RAII borrows, dual-anchor async GDN+KV
;;;            continuation, zero-copy Shadow-DRAM anchor convergence, and
;;;            single-wave coalesced M-Cone execution (0 C/FFI, 0 `Any`, 0 raw mutex).

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :clan/poo/object
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/epistemic-wave-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/cegar-early-exit-driver
        (only-in :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
                 create-dyadic-prewarm-coordinator
                 dyadic-prewarm-coordinator?
                 dyadic-prewarm-close!
                 plan-optimal-prefill-chunks)
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-sync
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        "device-span-wave-actuator.ss"
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/mcone-wave-driver
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/stratum-actuator
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-storage-file-exists? host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current))

(export
  (struct-out device-graph-span-handle)
  open-device-graph-span-handle!
  close-device-graph-span-handle!
  device-graph-span-begin-turn!
  device-graph-span-begin-turn-wire!
  device-graph-span-begin-turn-messages!
  device-graph-span-begin-structured-turn!
  device-graph-span-continue-user-turn!
  device-graph-span-last-begin-stats
  device-graph-span-evict-prefix-cache!
  device-graph-span-prefix-cache-stats
  device-graph-span-shadow-anchor-coord
  device-graph-span-session-iface
  device-graph-span-wave-actuator
  device-graph-span-tree-actuator
  device-graph-span-batched-actuator
  device-graph-span-stratum-actuator
  device-graph-span-prompt-tokens
  device-graph-span-first-tok
  device-graph-span-eos-ids
  device-graph-span-decode-piece-fn
  device-graph-span-encode-text-fn
  device-graph-span-neural-draft-fn
  device-graph-span-cegar-stats
  device-graph-span-flush-cegar-tail!
  run-device-graph-sequential-baseline!
  run-device-graph-sequential-baseline-wire!
  run-device-graph-sequential-baseline-encoded! device-graph-span-actuator-fault-count reset-device-graph-span-actuator-fault-count!)
(def *device-graph-span-actuator-fault-count* (make-atomic-fxbox 0)) (def (device-graph-span-actuator-fault-count) => :fixnum (atomic-fxbox-ref *device-graph-span-actuator-fault-count* (memory-order acquire)))
(def (reset-device-graph-span-actuator-fault-count!) => :void (atomic-fxbox-set! *device-graph-span-actuator-fault-count* 0 (memory-order release)) (void)) (def (%device-graph-span-actuator-record-fault! _e) (atomic-fxbox-fetch-add! *device-graph-span-actuator-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Single-Authority Device Graph Session Handle
;; ============================================================================

(def %dg-hook-seq-b (make-atomic-fxbox 0))

(defstruct device-graph-span-handle
  (sess prog tenc backend
   (eos-ids : :list) (wave-bytes : :integer) fg-opt (track-id : :symbol)
   (pending-tok : :fixnum) (step-seed : :fixnum) (prompt-toks : :list)
   (toks-in : :s32vector) (toks-out : :s32vector) (utf8-buf : :u8vector)
   (turn-mu : AtomicBox) (turn-owner : AtomicBox) closed-b
   ;; Dual-anchor zero-reset GPU KV+GDN state (exact prompt-end + pre-think multi-turn)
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
  final: #t)

(def (%dg-live-locked? (dh : device-graph-span-handle)) => :boolean
  (and (fx= (atomic-fxbox-ref (device-graph-span-handle-closed-b dh) (memory-order acquire)) 0)
       (if (device-graph-span-handle-sess dh) #t #f)))

;; Dynamically size `toks-in` for arbitrary DFA forced-span lengths.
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

;; Sync circuit-breaker eviction hook outside `dh.turn-mu` (lock-order safe).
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

;; Zero-copy Shadow-DRAM demotion strictly outside `dh.turn-mu`.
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

(def (open-device-graph-span-handle! (gguf-path : :string)
                                     (max-seq : :fixnum := 2048)
                                     (tok-path-opt #f)
                                     (fg-opt #f)
                                     (track-id : :symbol := 'primary-gen)
                                     (require-0ulp? : :boolean := #t)
                                     (shadow-coord-opt #f)
                                     (tenant-id : :string := "default-tenant")
                                     (domain-tag : :string := "device-graph-default")
                                     (policy-seal : :string := "default-seal-v1"))
  (let ((budget (residency-wave-guard-snapshot-budget #f #f #f fg-opt track-id)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin
        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 7 1)
        #f)
      (let* ((sess (if (and (string? tok-path-opt) (host-storage-file-exists? tok-path-opt))
                     (open-model-session gguf-path max-seq tok-path-opt)
                     (open-model-session gguf-path max-seq))))
        (if (not sess)
          #f
          (let* ((prog (model-session-graph sess))
                 (_stg (.call (active-graph-pipeline-profile) .stage-all! prog))
                 (tenc (make-metal-tape-encoder prog))
                 (eoss (model-session-eos-ids sess))
                 (act  (make-metal-wave-actuator prog))
                 (bk   (make-actuator-decode-backend
                         act eoss (model-session-mtp-draft-fn sess)
                         #f
                         (lambda (na lslot . rest)
                           (apply model-session-mtp-advance! sess na lslot rest))
                         #f #f require-0ulp?))
                 (wb   (with-catch (lambda (_e) (%device-graph-span-actuator-record-fault! _e) 200000000)
                         (lambda () (max 1048576 (host-file-info-size (host-storage-file-info gguf-path))))))
                 (seq-n (atomic-fxbox-fetch-add! %dg-hook-seq-b 1 (memory-order relaxed)))
                 (sid-s (string-append "dg-prefix-" (number->string seq-n)))
                 (hid  (string->symbol sid-s))
                 (cb   (residency-wave-guard-circuit-breaker))
                 (sc   (cond
                         ((metal-shadow-anchor-coordinator? shadow-coord-opt) shadow-coord-opt)
                         ((metal-shadow-anchor-coordinator? (memory-governor-shadow-anchor-coord))
                          (memory-governor-shadow-anchor-coord))
                         (else (make-metal-shadow-anchor-coordinator))))
                 (pw   (create-dyadic-prewarm-coordinator 'device-graph-dyadic-prewarm))
                 (dh   (let-values (((et-nt ct-nt bl-nt) (model-session-turn-boundary-tokens sess #f))
                                    ((et-th ct-th _bl)   (model-session-turn-boundary-tokens sess #t)))
                         (make-device-graph-span-handle
                           sess prog tenc bk (if (pair? eoss) eoss '(-1)) wb
                           fg-opt track-id 0 1 '()
                           (make-s32vector 64 0) (make-s32vector 64 -1) (make-u8vector 256 0)
                           (make-completion-fifo-gate 'device-graph-span-handle) (make-atomic-box #f) (make-atomic-fxbox 0)
                           -1 0 '() '() "" #f -1 0 '()
                           (:- et-nt :fixnum) (:- et-th :fixnum)
                           (if (list? ct-nt) ct-nt '()) (if (list? ct-th) ct-th '()) (:- bl-nt :fixnum)
                           '() 0 0 0 0 0.0 0 0 0 0 (make-atomic-fxbox 0) hid
                           (make-atomic-box (and (residency-circuit-breaker? cb) cb))
                           sc sid-s tenant-id domain-tag policy-seal 0 0 0 0
                           (create-epistemic-wave-governor 'device-graph-wave-governor)
                           pw
                           (make-hash-table)
                           (create-cegar-exit-session prog tenc)))))
            (with-catch
              (lambda (e)
                (display (string-append "[device-graph-span] dyadic prewarm fault: "
                                        (error-message e) "\n")
                         (host-console-error-port)))
              (lambda () (gpu-prog-prewarm-dyadic-waves! prog tenc pw)))
            (when (residency-circuit-breaker? cb)
              (circuit-breaker-register-evict-hook!
                (:- cb residency-breaker) hid
                (lambda () (device-graph-span-evict-prefix-cache! dh))))
            (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 0 1)
            dh))))))

(def (close-device-graph-span-handle! h) => :void
  (when (device-graph-span-handle? h)
    (using (dh h :- device-graph-span-handle)
      (when (fx= (atomic-fxbox-swap! dh.closed-b 1 (memory-order acquire-release)) 0)
        (let ((old-cb (atomic-box-swap! dh.evict-cb-b #f (memory-order acquire-release))))
          (when (residency-circuit-breaker? old-cb)
            (circuit-breaker-unregister-evict-hook!
              (:- old-cb residency-breaker) dh.evict-hook-id)))
        (%with-dg-turn-gate dh
          (%dg-release-prefix-slot-locked! dh #f)
          (when dh.sess
            (with-catch %device-graph-span-actuator-record-fault! (lambda () (model-session-close! dh.sess)))
            (set! dh.sess #f)))
        (when (metal-shadow-anchor-coordinator? dh.shadow-coord)
          (with-catch %device-graph-span-actuator-record-fault! (lambda () (.call dh.shadow-coord .retire-session! dh.session-id))))
        (when (epistemic-wave-governor? dh.wave-gov)
          (epistemic-wave-governor-close! dh.wave-gov))
        (when (dyadic-prewarm-coordinator? dh.prewarm-coord)
          (dyadic-prewarm-close! dh.prewarm-coord))
        (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 8 1))))
  (void))

(def (%dg-continue! (dh : device-graph-span-handle) (pids : :list) (pfx-len : :fixnum)
                    (anc-pos : :fixnum) snap-fn waves-box)
  (let ((dpf (fxmax 0 (fx- (length pids) pfx-len 1))))
    (atomic-box-set! waves-box (if (fx<= dpf 0) 0 (length (plan-optimal-prefill-chunks dpf))))
    (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                             (device-graph-span-handle-sess dh) pids pfx-len anc-pos snap-fn)))
      (cons (:- tot :fixnum) (:- sv :fixnum)))))

(def (%dg-begin-turn-wire-core! (h : device-graph-span-handle) (wire : :string)
                                (enable-thinking? : :boolean) block-specs-opt
                                (seam-defuse-tokens : :fixnum)
                                tenant-id-opt domain-tag-opt policy-seal-opt) => :boolean
  (using (dh h :- device-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0))
      #f
      (begin
        (%dg-sync-breaker-hook! dh)
        (let* ((eff-tid (if (string? tenant-id-opt) tenant-id-opt dh.tenant-id))
               (eff-dt  (if (string? domain-tag-opt) domain-tag-opt dh.domain-tag))
               (eff-ps  (if (string? policy-seal-opt) policy-seal-opt dh.policy-seal))
               (sc      dh.shadow-coord))
          (let-values (((ok? ev-demote? cap-args)
                        (%with-dg-turn-gate dh
                          (if (not (%dg-live-locked? dh))
                            (values #f #f #f)
                            (let* ((ev-d?  (%dg-drain-pending-evict-locked! dh))
                                   (budget (residency-wave-guard-snapshot-budget #f #f #f dh.fg-opt dh.track-id)))
                              (if (not (residency-wave-budget-admit-gpu-wave? budget))
                                (begin (%dg-trec! 7 1) (values #f ev-d? #f))
                                (let* ((t-beg0     (host-clock-now-s))
                                       (clen       (length dh.prefix-pf-toks))
                                       (mt-len     (length dh.mt-pf-toks))
                                       (exact-hit? (and (eq? enable-thinking? dh.prefix-think?)
                                                        (fx> (string-length dh.prefix-wire) 0)
                                                        (string=? wire dh.prefix-wire)
                                                        (pair? dh.prefix-full-toks)
                                                        (or (fx>= dh.prefix-slot-id 0) (fx> dh.live-kv-len 0))))
                                       (pids       (if exact-hit? dh.prefix-full-toks
                                                     (model-session-encode-chat-tokens dh.sess wire enable-thinking?)))
                                       (n-pids     (length pids))
                                       (splan      (and (metal-shadow-anchor-coordinator? sc)
                                                        (.call sc .plan-turn-resume
                                                               dh.session-id eff-tid eff-dt eff-ps
                                                               pids block-specs-opt seam-defuse-tokens)))
                                       (pmode      (if (metal-turn-resume-plan? splan)
                                                     (metal-turn-resume-plan-mode splan) 'cold-full-prefill))
                                       (tenant-ok? (not (and (metal-turn-resume-plan? splan)
                                                             (eq? (metal-turn-resume-plan-reason splan) 'tenant-isolation-denied))))
                                       (eph-tail   (if enable-thinking? dh.eph-tail-th dh.eph-tail-nt))
                                       (new-anc    (fxmax 0 (fxmin (fx- n-pids 1) (fx- n-pids eph-tail))))
                                       (nominal?   (eq? (residency-wave-budget-pressure budget) 'nominal))
                                       (has-rec?   (and (gpu-prog-has-recurrent? dh.prog) #t))
                                       (cur-pos    (:- (gpu-prog-pos dh.prog) :fixnum))
                                       (live-ok?   (and tenant-ok? (fx> dh.live-kv-len 0) (fx= cur-pos dh.live-kv-len)))
                                       (live-lcp   (if (and live-ok? (fx> n-pids 1))
                                                     (%dg-lcp-len (reverse dh.live-kv-rev) pids (fx- n-pids 1)) 0))
                                       (exact-slot? (and tenant-ok? (fx>= dh.prefix-slot-id 0)
                                                         (fx> clen 0) (fx= clen (fx- n-pids 1))
                                                         (or exact-hit? (%dg-list-prefix? dh.prefix-pf-toks pids))))
                                       (mt-slot?    (and tenant-ok? (not exact-slot?) (fx>= dh.mt-slot-id 0)
                                                         (fx> mt-len 0) (fx< mt-len n-pids)
                                                         (%dg-list-prefix? dh.mt-pf-toks pids)))
                                       (live-exact? (and (not exact-slot?) (not mt-slot?)
                                                         live-ok? (fx> live-lcp 0) (fx= live-lcp dh.live-kv-len)))
                                       (gqa-rewind? (and (not exact-slot?) (not mt-slot?) (not live-exact?)
                                                         live-ok? (not has-rec?) (fx> live-lcp 0) (fx< live-lcp dh.live-kv-len)))
                                       (slot-pfx?   (and tenant-ok? (not exact-slot?) (not mt-slot?)
                                                         (not live-exact?) (not gqa-rewind?)
                                                         (fx>= dh.prefix-slot-id 0) (fx> clen 0) (fx< clen n-pids)
                                                         (%dg-list-prefix? dh.prefix-pf-toks pids)))
                                       (waves-box   (make-atomic-box 0))
                                       (snap-mt!
                                         (lambda ()
                                           (when (and nominal? (fx> new-anc 0) (fx> n-pids 1))
                                             (let* ((pool (model-session-gdn-pool dh.sess))
                                                    (old  dh.mt-slot-id) (nep (fx+ dh.mt-slot-epoch 1))
                                                    (nsid (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                                                            (lambda ()
                                                              (gdn-pool-alloc-and-snapshot-async!
                                                                pool -1 nep (list-ref pids new-anc))))))
                                               (when (fx>= (:- nsid :fixnum) 0)
                                                 (when (fx>= old 0) (with-catch %device-graph-span-actuator-record-fault! (lambda () (gdn-pool-release-slot! pool old))))
                                                 (set! dh.mt-slot-id (:- nsid :fixnum)) (set! dh.mt-slot-epoch nep)
                                                 (set! dh.mt-pf-toks (%dg-list-take pids new-anc)))))))
                                       (cold-run!
                                         (lambda ()
                                           (%dg-release-prefix-slot-locked! dh #f)
                                           (%dg-continue! dh pids 0 new-anc snap-mt! waves-box)))
                                       (restore-or-cold!
                                         (lambda (pool sid sep pfx-len anc-pos allow-snap?)
                                           (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! pool sid 0 sep)))
                                             (if (fx= (:- rc :fixnum) 0)
                                               (%dg-continue! dh pids pfx-len anc-pos
                                                              (and allow-snap? (fx> anc-pos pfx-len) snap-mt!) waves-box)
                                               (cold-run!)))))
                                       (res
                                        (residency-wave-guard-execute!
                                          (lambda ()
                                            (let ((pool (model-session-gdn-pool dh.sess)))
                                              (cond
                                                (exact-slot? (restore-or-cold! pool dh.prefix-slot-id dh.prefix-slot-epoch clen clen #f))
                                                (mt-slot?    (restore-or-cold! pool dh.mt-slot-id dh.mt-slot-epoch mt-len new-anc #t))
                                                ((or live-exact? gqa-rewind?)
                                                 (when gqa-rewind? (gpu-prog-set-pos! dh.prog live-lcp))
                                                 (%dg-continue! dh pids live-lcp new-anc (and (fx> new-anc live-lcp) snap-mt!) waves-box))
                                                (slot-pfx?   (restore-or-cold! pool dh.prefix-slot-id dh.prefix-slot-epoch clen new-anc #t))
                                                (else        (cold-run!)))))
                                          (lambda (_deny) (%dg-trec! 7 1) (cons -99 0))
                                          dh.fg-opt dh.track-id #f waves-box))
                                       (ntok  (:- (car res) :fixnum))
                                       (saved (:- (cdr res) :fixnum))
                                       (beg-ms (* (- (host-clock-now-s) t-beg0) 1000.0)))
                                  (if (fx<= ntok 0)
                                    (values #f ev-d? #f)
                                    (let* ((out-pids (model-session-last-prompt-ids dh.sess))
                                           (op-len   (if (list? out-pids) (length out-pids) 0))
                                           (ftok     (:- (model-session-next-input-tok dh.sess) :fixnum))
                                           (delta    (fxmax 0 (fx- ntok saved)))
                                           (ev2?     (%dg-drain-pending-evict-locked! dh))
                                           (any-ev?  (or ev-d? ev2?))
                                           (cap-info #f))
                                      (set! dh.prompt-toks (if (list? out-pids) out-pids '()))
                                      (set! dh.pending-tok ftok) (set! dh.step-seed 1)
                                      (hash-clear! dh.mcone-holes)
                                      (when (cegar-exit-session? dh.cegar-ctx) (cegar-exit-reset! dh.cegar-ctx))
                                      (if (fx> op-len 1)
                                        (begin (set! dh.live-kv-rev (%dg-list-take-rev out-pids (fx- op-len 1)))
                                               (set! dh.live-kv-len (fx- op-len 1)))
                                        (begin (set! dh.live-kv-rev '()) (set! dh.live-kv-len 0)))
                                      (set! dh.prefix-full-toks (if (list? out-pids) out-pids '()))
                                      (set! dh.prefix-wire wire) (set! dh.prefix-think? enable-thinking?)
                                      (set! dh.last-begin-ntok ntok) (set! dh.last-begin-saved saved)
                                      (set! dh.last-begin-delta delta) (set! dh.last-begin-ms beg-ms)
                                      (when (and (fx= saved 0) (eq? pmode 'dram-shadow-exact))
                                        (set! dh.shadow-resumes (fx+ dh.shadow-resumes 1)))
                                      (when (and (fx= saved 0) (eq? pmode 'dram-compositional-prerope-gdn))
                                        (set! dh.compositional-resumes (fx+ dh.compositional-resumes 1)))
                                      (if (fx> saved 0)
                                        (begin
                                          (set! dh.prefix-hits (fx+ dh.prefix-hits 1))
                                          (set! dh.prefix-tokens-saved (fx+ dh.prefix-tokens-saved saved))
                                          (%dg-trec! 11 1) (%dg-trec! 12 saved)
                                          (when (fx> delta 0) (%dg-trec! 9 delta))
                                          (when (and (not any-ev?) nominal? (list? out-pids) (fx> (fx- op-len 1) clen))
                                            (set! cap-info (%dg-capture-prompt-end-slot-locked! dh out-pids op-len ftok #t))))
                                        (begin
                                          (%dg-trec! 9 ntok)
                                          (when (and (not any-ev?) nominal? (list? out-pids) (fx> op-len 1))
                                            (set! cap-info (%dg-capture-prompt-end-slot-locked! dh out-pids op-len ftok #f)))))
                                      (values #t any-ev? cap-info))))))))))
            (when ev-demote? (%dg-demote-shadow-off-lock! dh))
            (when (and ok? cap-args (metal-shadow-anchor-coordinator? sc))
              (.call sc .capture-anchor!
                     dh.session-id eff-tid eff-dt eff-ps
                     (car cap-args) (cadr cap-args) (caddr cap-args)
                     block-specs-opt 0))
            (when ok? (epistemic-wave-governor-begin-turn! dh.wave-gov)
              (decode-backend-update-lmhead-seeds! dh.backend (cons dh.pending-tok (reverse dh.prompt-toks))))
            (:- ok? :boolean)))))))

(def (device-graph-span-begin-turn-wire! (h : device-graph-span-handle) (wire : :string) (enable-thinking? : :boolean := #f)) => :boolean
  (%dg-begin-turn-wire-core! h wire enable-thinking? #f 0 #f #f #f))

(def (device-graph-span-begin-structured-turn! (h : device-graph-span-handle) (user-text : :string)
                                               (enable-thinking? : :boolean := #f) (block-specs-opt #f)
                                               (seam-defuse-tokens : :fixnum := 0)
                                               (tenant-id-opt #f) (domain-tag-opt #f) (policy-seal-opt #f)) => :boolean
  (%dg-begin-turn-wire-core! h (string-append "\x01;user\x02;" user-text) enable-thinking?
                             block-specs-opt seam-defuse-tokens tenant-id-opt domain-tag-opt policy-seal-opt))

(def (device-graph-span-begin-turn! (h : device-graph-span-handle) (user-text : :string) (enable-thinking? : :boolean := #f)) => :boolean
  (device-graph-span-begin-turn-wire! h (string-append "\x01;user\x02;" user-text) enable-thinking?))

(def (device-graph-span-begin-turn-messages! (h : device-graph-span-handle) (messages : :list) (enable-thinking? : :boolean := #f)) => :boolean
  (device-graph-span-begin-turn-wire! h
    (let lp ((xs messages) (parts '())) => :string
      (if (null? xs) (:- (apply string-append (reverse parts)) :string)
        (let ((m (car xs)))
          (lp (cdr xs) (cons (string-append "\x01;" (if (pair? m) (:- (car m) :string) "user")
                                            "\x02;" (if (pair? m) (:- (cdr m) :string) "")) parts)))))
    enable-thinking?))

;; Continuation-Native Live-Cursor Multi-Turn Append (0-reset, 0-blit)
(def (device-graph-span-continue-user-turn! (h : device-graph-span-handle) (user-text : :string)
                                            (enable-thinking? : :boolean := #f)) => :boolean
  (using (dh h :- device-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0)) (fx<= dh.live-kv-len 0))
      (device-graph-span-begin-turn! h user-text enable-thinking?)
      (begin
        (%dg-sync-breaker-hook! dh)
        (let-values (((ok? ev-demote?)
                      (%with-dg-turn-gate dh
                        (if (not (%dg-live-locked? dh))
                          (values #f #f)
                          (let* ((ev-d?   (%dg-drain-pending-evict-locked! dh))
                                 (budget  (residency-wave-guard-snapshot-budget #f #f #f dh.fg-opt dh.track-id))
                                 (cur-pos (:- (gpu-prog-pos dh.prog) :fixnum)))
                            (cond
                              ((not (residency-wave-budget-admit-gpu-wave? budget))
                               (%dg-trec! 7 1) (values #f ev-d?))
                              ((not (fx= cur-pos dh.live-kv-len)) (values #f ev-d?))
                              (else
                               (let* ((t0       (host-clock-now-s))
                                      (ctoks    (if enable-thinking? dh.close-toks-th dh.close-toks-nt))
                                      (u-enc    (model-session-encode-chat-tokens dh.sess (string-append "\x01;user\x02;" user-text) enable-thinking?))
                                      (u-delta  (if (and (fx> dh.bos-len 0) (pair? u-enc)) (cdr u-enc) u-enc))
                                      (delta    (if (and (memv dh.pending-tok dh.eos-ids) #t)
                                                  (append ctoks u-delta) (cons dh.pending-tok (append ctoks u-delta))))
                                      (dlen     (length delta)) (pf-cnt (fxmax 0 (fx- dlen 1)))
                                      (pf-delta (%dg-list-take delta pf-cnt))
                                      (last-tok (:- (list-ref delta pf-cnt) :fixnum))
                                      (wbox     (make-atomic-box (if (fx<= pf-cnt 0) 0 (length (plan-optimal-prefill-chunks pf-cnt)))))
                                      (rok?     (residency-wave-guard-execute!
                                                  (lambda ()
                                                    (when (cegar-exit-session? dh.cegar-ctx)
                                                      (cegar-exit-flush-tail! dh.cegar-ctx))
                                                    (when (fx> pf-cnt 0) (model-session-forward-hidden! dh.sess pf-delta 64)) #t)
                                                  (lambda (_d) (%dg-trec! 7 1) #f) dh.fg-opt dh.track-id #f wbox))
                                      (beg-ms   (* (- (host-clock-now-s) t0) 1000.0)))
                                 (if (not rok?)
                                   (values #f ev-d?)
                                   (let* ((saved dh.live-kv-len)
                                          (new-rev (let lp ((xs pf-delta) (acc dh.live-kv-rev :- :list)) => :list
                                                     (if (null? xs) acc (lp (cdr xs) (cons (car xs) acc)))))
                                          (new-len (fx+ saved pf-cnt)) (tot (fx+ new-len 1))
                                          (full-p  (append (reverse new-rev) (list last-tok))))
                                     (set! dh.live-kv-rev new-rev) (set! dh.live-kv-len new-len)
                                     (set! dh.pending-tok last-tok) (set! dh.prompt-toks full-p) (set! dh.step-seed 1)
                                     (hash-clear! dh.mcone-holes)
                                     (set! dh.prefix-full-toks full-p) (set! dh.prefix-wire "")
                                     (set! dh.last-begin-ntok tot) (set! dh.last-begin-saved saved)
                                     (set! dh.last-begin-delta dlen) (set! dh.last-begin-ms beg-ms)
                                     (set! dh.prefix-hits (fx+ dh.prefix-hits 1))
                                     (set! dh.prefix-tokens-saved (fx+ dh.prefix-tokens-saved saved))
                                     (%dg-trec! 11 1) (%dg-trec! 12 saved) (when (fx> dlen 0) (%dg-trec! 9 dlen))
                                     (values #t (or ev-d? (%dg-drain-pending-evict-locked! dh)))))))))))))
          (when ev-demote? (%dg-demote-shadow-off-lock! dh))
          (when ok? (epistemic-wave-governor-begin-turn! dh.wave-gov)
            (decode-backend-update-lmhead-seeds! dh.backend (cons dh.pending-tok (reverse dh.prompt-toks))))
          (:- ok? :boolean))))))

(def (device-graph-span-prompt-tokens (h : device-graph-span-handle)) => :list (device-graph-span-handle-prompt-toks h))
(def (device-graph-span-first-tok (h : device-graph-span-handle)) => :fixnum (device-graph-span-handle-pending-tok h))
(def (device-graph-span-eos-ids (h : device-graph-span-handle)) => :list (device-graph-span-handle-eos-ids h))

(def (device-graph-span-decode-piece-fn (h : device-graph-span-handle)) => :procedure
  (using (dh h :- device-graph-span-handle)
    (lambda (tid)
      (if (or (not (fixnum? tid)) (fx< tid 0)
              (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0)))
        ""
        (:- (%with-dg-turn-gate dh
              (if (not (%dg-live-locked? dh))
                ""
                (let ((plen (:- (model-session-decode-token->utf8! dh.sess tid #f dh.utf8-buf) :fixnum)))
                  (if (fx> plen 0) (bytes->string (subu8vector dh.utf8-buf 0 plen)) ""))))
            :string)))))

(def (device-graph-span-encode-text-fn (h : device-graph-span-handle)) => :procedure
  (using (dh h :- device-graph-span-handle)
    (lambda (s)
      (if (or (not (string? s)) (fx= (string-length s) 0)
              (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0)))
        '()
        (:- (%with-dg-turn-gate dh
              (if (not (%dg-live-locked? dh)) '() (model-session-encode-text dh.sess s)))
            :list)))))

;; Surface native MTP head (reduced-K self-drafting purged per 54.02 Theorem 16).
(def (device-graph-span-neural-draft-fn (h : device-graph-span-handle) (_unused-topk : :fixnum := 0))
  (using (dh h :- device-graph-span-handle)
    (if (not dh.backend)
      #f
      (let* ((bk   (:- dh.backend decode-backend))
             (mtpf (decode-backend-mtp-draft-fn bk)))
        (if (procedure? mtpf)
          (lambda (cur max-n) (mtpf cur max-n))
          #f)))))

;; ============================================================================
;; 2. Portable Actuator Interfaces & Stratum DAG Bridge
;; ============================================================================

(def (%dg-exec-coalesced-wave! (self : device-graph-span-handle)
                               sync-s32 sync-n draft-s32 draft-n mcde-ok?)
  (let* ((dn   (fxmax 0 (fxmin 31 (:- draft-n :fixnum))))
         (nn   (fx+ 1 dn))
         (toks (make-s32vector nn 0))
         (pars (make-s32vector nn -1)))
    (when (fx> dn 0)
      (let ((dv (:- draft-s32 :s32vector)))
        (do ((i 0 (fx+ i 1))) ((fx>= i dn))
          (s32vector-set! toks (fx+ i 1) (s32vector-ref dv i))
          (s32vector-set! pars (fx+ i 1) i))))
    (let ((w (%dg-exec-tree-wave! self sync-s32 sync-n toks pars nn mcde-ok?)))
      (vector (vector-ref w 0) (vector-ref w 1) (vector-ref w 2) (vector-ref w 3) (vector-ref w 4)))))

(def (device-graph-span-cegar-stats (h : device-graph-span-handle)) => :list
  (let ((c (device-graph-span-handle-cegar-ctx h)))
    (if (cegar-exit-session? c) (cegar-exit-stats c) '())))

(def (device-graph-span-flush-cegar-tail! (h : device-graph-span-handle)) => :fixnum
  (using (dh h :- device-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0))
      0
      (:- (%with-dg-turn-gate dh
            (if (and (%dg-live-locked? dh) (cegar-exit-session? dh.cegar-ctx))
              (cegar-exit-flush-tail! dh.cegar-ctx)
              0))
          :fixnum))))

(def (%dg-exec-tree-wave! (self : device-graph-span-handle)
                          sync-s32 sync-n tree-toks tree-pars n-nodes mcde-ok?)
  (using (dh self :- device-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0))
      (vector 0 -1 0 #f 0 #f)
      (let-values (((ev-demote? out-vec)
                    (%with-dg-turn-gate dh
                      (if (not (%dg-live-locked? dh))
                        (values #f (vector 0 -1 0 #f 0 #f))
                        (let* ((ev-d? (%dg-drain-pending-evict-locked! dh))
                               (need  (fxmax 64 (fxmax (fxmax 0 (:- sync-n :fixnum)) (fxmax 1 (:- n-nodes :fixnum)))))
                               (tin   (%dg-ensure-toks-in! dh need))
                               (wres  (device-exec-tree-wave!
                                        dh.prog dh.tenc dh.backend dh.eos-ids dh.wave-bytes dh.fg-opt dh.track-id
                                        dh.pending-tok dh.step-seed tin dh.toks-out dh.live-kv-rev dh.live-kv-len
                                        sync-s32 sync-n tree-toks tree-pars n-nodes
                                        (lambda (new-pend new-rev new-len new-seed)
                                          (set! dh.pending-tok new-pend)
                                          (set! dh.live-kv-rev new-rev)
                                          (set! dh.live-kv-len new-len)
                                          (set! dh.step-seed new-seed))
                                        dh.wave-gov mcde-ok? dh.cegar-ctx)))
                          (values ev-d? wres))))))
        (when ev-demote? (%dg-demote-shadow-off-lock! dh))
        out-vec))))

(def (%dg-exec-batched-mcone-wave! (self : device-graph-span-handle)
                                   hole-ids _sync-vecs _sync-lens
                                   _draft-vecs _draft-lens _cone-masks batch-n _mcde-flags)
  (using (dh self :- device-graph-span-handle)
    (let ((bn (fxmax 0 (:- batch-n :fixnum))))
      (if (or (fx<= bn 0)
              (not (fx= (atomic-fxbox-ref dh.closed-b (memory-order acquire)) 0)))
        (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
        (let-values (((ev-demote? out-vec)
                      (%with-dg-turn-gate dh
                        (if (not (%dg-live-locked? dh))
                          (values #f (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))
                          (let* ((ev-d? (%dg-drain-pending-evict-locked! dh))
                                 (_fl   (when (cegar-exit-session? dh.cegar-ctx)
                                          (cegar-exit-flush-tail! dh.cegar-ctx)))
                                 (mres  (device-exec-single-wave-mcone!
                                          dh.prog dh.tenc dh.pending-tok dh.wave-bytes dh.fg-opt dh.track-id
                                          dh.mcone-holes hole-ids bn)))
                            (values ev-d? mres))))))
          (when ev-demote? (%dg-demote-shadow-off-lock! dh))
          out-vec)))))

(implement WaveActuatorIface device-graph-span-handle (exec-coalesced-wave! %dg-exec-coalesced-wave!))
(implement TreeWaveActuatorIface device-graph-span-handle (exec-tree-wave! %dg-exec-tree-wave!))
(implement BatchedWaveActuatorIface device-graph-span-handle (exec-batched-mcone-wave! %dg-exec-batched-mcone-wave!))
(def (device-graph-span-wave-actuator (h : device-graph-span-handle)) (WaveActuatorIface h))
(def (device-graph-span-tree-actuator (h : device-graph-span-handle)) (TreeWaveActuatorIface h))
(def (device-graph-span-batched-actuator (h : device-graph-span-handle)) (BatchedWaveActuatorIface h))

(implement DeviceSpanSessionIface device-graph-span-handle
  (prompt-tokens    device-graph-span-prompt-tokens)
  (first-token      device-graph-span-first-tok)
  (eos-ids          device-graph-span-eos-ids)
  (decode-piece-fn  device-graph-span-decode-piece-fn)
  (wave-actuator    device-graph-span-wave-actuator)
  (batched-actuator device-graph-span-batched-actuator))

(def (device-graph-span-session-iface (h : device-graph-span-handle))
  (DeviceSpanSessionIface h))

(def (device-graph-span-stratum-actuator (h : device-graph-span-handle))
  (using (dh h :- device-graph-span-handle)
    (make-device-stratum-actuator-iface
      dh.prog (:- dh.backend decode-backend) dh.tenc dh.wave-bytes dh.fg-opt 0)))

(def (%run-dg-seq-loop! (h : device-graph-span-handle) (max-tokens : :fixnum) (t0 : :flonum))
  (using (dh h :- device-graph-span-handle)
    (let* ((bk (:- dh.backend decode-backend)) (step-fn (decode-backend-step-fn bk))
           (dec-fn (device-graph-span-decode-piece-fn h)) (eoss dh.eos-ids) (t-dec0 (host-clock-now-s)))
      (let lp ((step 0 :- :fixnum) (in-tok dh.pending-tok :- :fixnum) (ids-rev '()) (parts-rev '()))
        (if (fx>= step max-tokens)
          (values (apply string-append (reverse parts-rev)) (reverse ids-rev) step
                  (* (- (host-clock-now-s) t-dec0) 1000.0) (* (- (host-clock-now-s) t0) 1000.0))
          (let* ((step-res
                  (%with-dg-turn-gate dh
                    (if (not (%dg-live-locked? dh)) (cons -1 1)
                      (let ((r (residency-wave-guard-execute!
                                 (lambda () (let-values (((nt nanf) (step-fn in-tok 0.0 (fx+ 1 step)))) (cons nt nanf)))
                                 (lambda (_deny) (cons -1 1)) dh.fg-opt dh.track-id)))
                        (when (and (fx>= (:- (car r) :fixnum) 0) (fx= (:- (cdr r) :fixnum) 0))
                          (set! dh.live-kv-rev (cons in-tok dh.live-kv-rev))
                          (set! dh.live-kv-len (fx+ dh.live-kv-len 1)))
                        r))))
                 (nt (:- (car step-res) :fixnum)) (nanf (:- (cdr step-res) :fixnum)))
            (if (or (fx< nt 0) (not (fx= nanf 0)) (and (memv nt eoss) #t))
              (values (apply string-append (reverse parts-rev)) (reverse ids-rev) (fx+ step 1)
                      (* (- (host-clock-now-s) t-dec0) 1000.0) (* (- (host-clock-now-s) t0) 1000.0))
              (lp (fx+ step 1) nt (cons nt ids-rev) (cons (dec-fn nt) parts-rev)))))))))

(def (run-device-graph-sequential-baseline-encoded! (h : device-graph-span-handle) (pids : :list) (max-tokens : :fixnum))
  (let ((t0 (host-clock-now-s)))
    (using (dh h :- device-graph-span-handle)
      (%with-dg-turn-gate dh
        (unless (%dg-live-locked? dh) (error "run-device-graph-sequential-baseline-encoded!: handle closed"))
        (%dg-release-prefix-slot-locked! dh #t)
        (let ((nt (:- (model-session-begin-chat-with-encoded-tokens! dh.sess pids) :fixnum)))
          (when (fx<= nt 0) (error "run-device-graph-sequential-baseline-encoded!: prefill failed"))
          (set! dh.pending-tok (:- (model-session-next-input-tok dh.sess) :fixnum))
          (set! dh.live-kv-rev (%dg-list-take-rev pids (fx- (length pids) 1)))
          (set! dh.live-kv-len (fx- (length pids) 1))
          (decode-backend-update-lmhead-seeds! dh.backend (cons dh.pending-tok (reverse pids))))))
    (%run-dg-seq-loop! h max-tokens t0)))

(def (run-device-graph-sequential-baseline-wire! (h : device-graph-span-handle) (turns-wire : :string)
                                                 (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (let ((t0 (host-clock-now-s)))
    (unless (device-graph-span-begin-turn-wire! h turns-wire enable-thinking?)
      (error "run-device-graph-sequential-baseline-wire!: begin-turn failed"))
    (%run-dg-seq-loop! h max-tokens t0)))

(def (run-device-graph-sequential-baseline! (h : device-graph-span-handle) (user-text : :string)
                                            (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (run-device-graph-sequential-baseline-wire! h (string-append "\x01;user\x02;" user-text) max-tokens enable-thinking?))
