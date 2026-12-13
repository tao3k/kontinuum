;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine`
;;; File: `runtime/emmu-kv/moe-strata-engine.ss`
;;;
;;; Authoritative single-authority three-tier (Hot-VRAM / Warm-RAM / Cold-NVMe)
;;; sparse MoE expert strata residency, lookahead pinning with caller-owned pin
;;; receipts, monotonic 44-bit epoch progression, Tri-Domain QSBR reclamation
;;; coupled to `lazy-overclock-ctx`, expert-centric route coalescing, and
;;; exact-once lifecycle closure (`EmmuKvStrataResidencyEngine.`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO server imports, ZERO raw mutex locks.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock)

(export +strata-cold+ +strata-warm+ +strata-hot+
        +strata-max-pins+ +strata-epoch-mask+
        strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
        moe-strata-dual-epoch-reclaim-ok?
        moe-strata-tri-domain-reclaim-ok?
        moe-strata-attach-continuation-registry!
        moe-strata-attached-continuation-registry
        moe-strata-attach-current-registry-probe!
        moe-strata-attach-fiber-min-epoch-probe!
        moe-strata-current-epoch
        moe-spec-window-admissible?
        (struct-out moe-strata-table)
        (struct-out moe-strata-coalesce-scratch)
        create-moe-strata-table
        make-moe-strata-coalesce-scratch-for
        moe-strata-closed?
        moe-strata-close!
        moe-strata-bind-overclock-ctx!
        moe-strata-set-quiescent-epochs!
        moe-strata-pin-lookahead-receipt!
        moe-strata-pin-lookahead!
        moe-strata-unpin-receipt!
        moe-strata-unpin-lookahead!
        moe-strata-record-wave!
        moe-strata-reclaim-unpinned!
        moe-strata-reclaim-c4-precedence!
        moe-strata-coalesce-routes-into!
        moe-strata-coalesce-routes
        moe-strata-record-actor-prefetch!
        moe-strata-stats
        EmmuKvStrataResidencyEngine.)

(def +strata-cold+       0)
(def +strata-warm+       1)
(def +strata-hot+        2)
(def +strata-max-pins+   #x3FFF)       ;; 14-bit pin width (0..16383)
(def +strata-epoch-mask+ #xFFFFFFFFFFF) ;; 44-bit unboxed fixnum epoch (60-bit word)

;; Packed 60-bit unboxed atomic residency word:
;;   bits [0..1]   : tier  (0..2)
;;   bits [2..15]  : pins  (0..16383)
;;   bits [16..59] : epoch (44-bit monotonic epoch)
(def (strata-pack-word (tier : :fixnum) (pins : :fixnum) (epoch : :fixnum)) => :fixnum
  (fxior (fxand tier 3)
         (fxarithmetic-shift-left (fxand pins +strata-max-pins+) 2)
         (fxarithmetic-shift-left (fxand epoch +strata-epoch-mask+) 16)))

(def (strata-word-tier (w : :fixnum)) => :fixnum
  (fxand w 3))

(def (strata-word-pins (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 2) +strata-max-pins+))

(def (strata-word-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 16) +strata-epoch-mask+))

;; Dual-quiescent reclamation predicate requiring strict advance past both
;; CPU safepoint and GPU fence epochs.
(def (moe-strata-dual-epoch-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum))
  => :boolean
  (and (fx> cpu-safe-ep retire-ep)
       (fx> gpu-fence-ep retire-ep)))

;; Tri-Domain QSBR reclamation predicate extending dual-quiescent fences with
;; strict dominance over any live parked continuation or fiber epoch.
(def (moe-strata-tri-domain-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum)
                                        (min-parked-ep :? :fixnum := #f))
  => :boolean
  (qsbr-tri-domain-reclaimable? retire-ep cpu-safe-ep gpu-fence-ep min-parked-ep))

(def *strata-hook-mu*         (make-completion-fifo-gate 'emmu-kv-strata-hooks))
(def *strata-parked-cont-reg* #f)
(def *strata-current-reg-probe* #f)
(def *strata-fiber-ep-probe*  #f)

(def (moe-strata-attach-continuation-registry! reg) => :void
  (with-completion-fifo-gate *strata-hook-mu*
    (set! *strata-parked-cont-reg* (if (continuation-registry? reg) reg #f)))
  (void))

(def (moe-strata-attached-continuation-registry)
  (with-completion-fifo-gate *strata-hook-mu*
    *strata-parked-cont-reg*))

(def (moe-strata-attach-current-registry-probe! probe) => :void
  (with-completion-fifo-gate *strata-hook-mu*
    (set! *strata-current-reg-probe* (if (procedure? probe) probe #f)))
  (void))

(def (moe-strata-attach-fiber-min-epoch-probe! probe) => :void
  (with-completion-fifo-gate *strata-hook-mu*
    (set! *strata-fiber-ep-probe* (if (procedure? probe) probe #f)))
  (void))

(def (%combine-min-epoch a b)
  (cond
    ((and (fixnum? a) (fixnum? b)) (fxmin (:- a :fixnum) (:- b :fixnum)))
    ((fixnum? a) a)
    ((fixnum? b) b)
    (else #f)))

(def (%resolve-min-parked-epoch reg-override)
  (let-values (((attached-reg cur-probe fib-probe)
                (if reg-override
                  (values #f #f #f)
                  (with-completion-fifo-gate *strata-hook-mu*
                    (values *strata-parked-cont-reg*
                            *strata-current-reg-probe*
                            *strata-fiber-ep-probe*)))))
    (let* ((dyn-reg (and (procedure? cur-probe) ((:- cur-probe :procedure))))
           (r       (or reg-override dyn-reg attached-reg))
           (reg-min (and (continuation-registry? r) (registry-min-parked-epoch r)))
           (fib-min (and (procedure? fib-probe) ((:- fib-probe :procedure)))))
      (%combine-min-epoch reg-min fib-min))))

;; Speculative expert window traffic break-even gate:
;; strictly requires non-negative traffic terms, `accepted > 0`, and
;; `b_shared + u_uniq * b_expert + b_draft < accepted * (b_shared + k_active * b_expert)`.
(def (moe-spec-window-admissible? (u-uniq : :integer) (accepted : :integer)
                                  (k-active : :integer) (b-shared : :integer)
                                  (b-expert : :integer) (b-draft : :integer))
  => :boolean
  (and (>= u-uniq 0)
       (> accepted 0)
       (>= k-active 0)
       (>= b-shared 0)
       (>= b-expert 0)
       (>= b-draft 0)
       (< (+ b-shared (* u-uniq b-expert) b-draft)
          (* accepted (+ b-shared (* k-active b-expert))))))

(def (%strata-cas-ok? box (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! box exp des (memory-order acquire-release)) exp))

(def (%atomic-advance-max! box (val : :fixnum)) => :fixnum
  (if (fx< val 0)
    (atomic-fxbox-ref box (memory-order acquire))
    (let lp ()
      (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
        (if (fx>= cur val)
          cur
          (if (%strata-cas-ok? box cur val)
            val
            (lp)))))))

;; Lock-free three-tier MoE strata table with exact-once close fence and
;; optional `lazy-overclock-ctx` GPU-fence coupling.
(defstruct moe-strata-table
  ((n-layers              : :fixnum)
   (n-experts             : :fixnum)
   (expert-bytes          : :fixnum)
   (hot-cap-slots         : :fixnum)
   (warm-cap-slots        : :fixnum)
   (entries               : :vector)
   (hot-count             : :object)
   (warm-count            : :object)
   (pinned-hot            : :object)
   (epoch-clock           : :object)
   (lookahead-pins        : :object)
   (cold-prefetched       : :object)
   (lookahead-hits        : :object)
   (cold-stalls           : :object)
   (evict-to-warm         : :object)
   (evict-to-cold         : :object)
   (cas-retries           : :object)
   (coalesced-waves       : :object)
   (coalesced-pairs       : :object)
   (coalesced-uniq        : :object)
   (actor-prefetches      : :object)
   (reclaim-skipped-parked : :object)
   (reclaim-skipped-fence : :object)
   (closed-b              : :object)
   (cpu-safe-ep           : :object)
   (gpu-fence-ep          : :object)
   ctl-mu
   overclock-ctx)
  final: #t)

;; Reusable scratch workspace for hot-path expert-centric route coalescing.
(defstruct moe-strata-coalesce-scratch
  ((n-experts : :fixnum)
   (counts    : :vector)
   (e2u       : :vector)
   (cur       : :vector))
  final: #t)

(def (make-moe-strata-coalesce-scratch-for (n-experts : :fixnum)) => moe-strata-coalesce-scratch
  (let ((ne (fxmax 0 n-experts)))
    (make-moe-strata-coalesce-scratch
      ne
      (make-vector ne 0)
      (make-vector ne -1)
      (make-vector ne 0))))

(def (create-moe-strata-table (n-layers : :fixnum) (n-experts : :fixnum)
                              (expert-bytes : :fixnum)
                              (hot-cap-bytes : :fixnum) (warm-cap-bytes : :fixnum))
  => moe-strata-table
  (let* ((nl    (fxmax 0 n-layers))
         (ne    (fxmax 0 n-experts))
         (eb    (fxmax 0 expert-bytes))
         (hb    (fxmax 0 hot-cap-bytes))
         (wb    (fxmax 0 warm-cap-bytes))
         (total (fx* nl ne))
         (ents  (make-vector total))
         (hcap  (if (fx> eb 0) (fxmin total (fxquotient hb eb)) 0))
         (wcap  (if (fx> eb 0) (fxmin total (fxquotient wb eb)) 0)))
    (let lp ((i 0))
      (when (fx< i total)
        (vector-set! ents i (make-atomic-fxbox (strata-pack-word +strata-cold+ 0 0)))
        (lp (fx+ i 1))))
    (make-moe-strata-table
      nl ne eb hcap wcap ents
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox -1) (make-atomic-fxbox -1)
      (make-completion-fifo-gate 'emmu-kv-strata-ctl) #f)))

(def (moe-strata-closed? (t : moe-strata-table)) => :boolean
  (fx= (atomic-fxbox-ref (moe-strata-table-closed-b t) (memory-order acquire)) 1))

;; Exact-once atomic close fence (`0 -> 1`). Returns `#t` to the single winner.
(def (moe-strata-close! (t : moe-strata-table)) => :boolean
  (%strata-cas-ok? (moe-strata-table-closed-b t) 0 1))

(def (moe-strata-bind-overclock-ctx! (t : moe-strata-table) ctx) => :void
  (let ((mu (moe-strata-table-ctl-mu t)))
    (with-completion-fifo-gate mu
      (set! (moe-strata-table-overclock-ctx t)
            (if (lazy-overclock-ctx? ctx) ctx #f))))
  (void))

;; Monotonically advance table-bound CPU safepoint and GPU fence epochs (no-op after close).
(def (moe-strata-set-quiescent-epochs! (t : moe-strata-table)
                                       (cpu-safe-ep : :fixnum)
                                       (gpu-fence-ep : :fixnum))
  => :void
  (unless (moe-strata-closed? t)
    (when (fx>= cpu-safe-ep 0)
      (%atomic-advance-max! (moe-strata-table-cpu-safe-ep t)
                            (fxand cpu-safe-ep +strata-epoch-mask+)))
    (when (fx>= gpu-fence-ep 0)
      (%atomic-advance-max! (moe-strata-table-gpu-fence-ep t)
                            (fxand gpu-fence-ep +strata-epoch-mask+))))
  (void))

(def (moe-strata-current-epoch (t : moe-strata-table)) => :fixnum
  (fxand (atomic-fxbox-ref (moe-strata-table-epoch-clock t) (memory-order acquire))
         +strata-epoch-mask+))

(def (%bound-gpu-fence-epoch (t : moe-strata-table)) => :fixnum
  (let* ((tbl-gpu (atomic-fxbox-ref (moe-strata-table-gpu-fence-ep t) (memory-order acquire)))
         (oc-ctx  (with-completion-fifo-gate (moe-strata-table-ctl-mu t)
                    (moe-strata-table-overclock-ctx t)))
         (oc-gpu  (if oc-ctx (lazy-overclock-gpu-fence-epoch oc-ctx) -1)))
    (cond
      ((and (fx>= tbl-gpu 0) (fx>= oc-gpu 0)) (fxmin tbl-gpu oc-gpu))
      ((fx>= tbl-gpu 0) tbl-gpu)
      ((fx>= oc-gpu 0)  oc-gpu)
      (else -1))))

(def (%effective-fence-bound (explicit-ep : :fixnum) (bound-ep : :fixnum) (slot-ep : :fixnum))
  => :fixnum
  (cond
    ((and (fx>= explicit-ep 0) (fx>= bound-ep 0)) (fxmin explicit-ep bound-ep))
    ((fx>= explicit-ep 0) explicit-ep)
    ((fx>= bound-ep 0)    bound-ep)
    (else (fx+ slot-ep 1))))

(def (%strata-evict-one-unpinned-hot! (t : moe-strata-table) (skip-idx : :fixnum)) => :boolean
  (if (moe-strata-closed? t)
    #f
    (let* ((ents  (moe-strata-table-entries t))
           (total (vector-length ents))
           (min-pk (%resolve-min-parked-epoch #f))
           (min-pk-fx (and min-pk (:- min-pk :fixnum)))
           (bound-cpu (atomic-fxbox-ref (moe-strata-table-cpu-safe-ep t) (memory-order acquire)))
           (bound-gpu (%bound-gpu-fence-epoch t))
           (best-idx -1)
           (best-ep  +strata-epoch-mask+)
           (best-w   0))
      (let lp ((i 0))
        (when (fx< i total)
          (unless (fx= i skip-idx)
            (let ((w (atomic-fxbox-ref (vector-ref ents i) (memory-order acquire))))
              (when (and (fx= (strata-word-tier w) +strata-hot+)
                         (fx= (strata-word-pins w) 0))
                (let* ((ep      (strata-word-epoch w))
                       (eff-cpu (%effective-fence-bound -1 bound-cpu ep))
                       (eff-gpu (%effective-fence-bound -1 bound-gpu ep)))
                  (cond
                    ((and min-pk-fx (fx<= min-pk-fx ep))
                     (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-parked t)
                                              1 (memory-order relaxed)))
                    ((not (moe-strata-dual-epoch-reclaim-ok? eff-cpu eff-gpu ep))
                     (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-fence t)
                                              1 (memory-order relaxed)))
                    ((or (fx< best-idx 0) (fx< ep best-ep))
                     (set! best-ep ep)
                     (set! best-idx i)
                     (set! best-w w)))))))
          (lp (fx+ i 1))))
      (if (fx< best-idx 0)
        #f
        (let* ((wbox (moe-strata-table-warm-count t))
               (wcap (moe-strata-table-warm-cap-slots t))
               (to-warm?
                (let wlp ()
                  (let ((cw (atomic-fxbox-ref wbox (memory-order acquire))))
                    (cond
                      ((fx>= cw wcap) #f)
                      ((%strata-cas-ok? wbox cw (fx+ cw 1)) #t)
                      (else
                       (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t)
                                                1 (memory-order relaxed))
                       (wlp))))))
               (dst-tier (if to-warm? +strata-warm+ +strata-cold+))
               (nw (strata-pack-word dst-tier 0 (strata-word-epoch best-w)))
               (vbox (vector-ref ents best-idx)))
          (if (and (not (moe-strata-closed? t)) (%strata-cas-ok? vbox best-w nw))
            (begin
              (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t) -1 (memory-order acquire-release))
              (atomic-fxbox-fetch-add!
                (if to-warm? (moe-strata-table-evict-to-warm t) (moe-strata-table-evict-to-cold t))
                1 (memory-order relaxed))
              #t)
            (begin
              (when to-warm?
                (atomic-fxbox-fetch-add! wbox -1 (memory-order acquire-release)))
              (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
              #f)))))))

(def (%strata-try-reserve-hot! (t : moe-strata-table) (skip-idx : :fixnum)) => :boolean
  (let ((hcap (moe-strata-table-hot-cap-slots t))
        (hbox (moe-strata-table-hot-count t)))
    (if (or (moe-strata-closed? t) (fx<= hcap 0))
      #f
      (let attempt ((a 0))
        (if (or (fx>= a 8) (moe-strata-closed? t))
          #f
          (let clp ()
            (let ((ch (atomic-fxbox-ref hbox (memory-order acquire))))
              (cond
                ((fx< ch hcap)
                 (if (%strata-cas-ok? hbox ch (fx+ ch 1))
                   #t
                   (begin
                     (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                     (clp))))
                ((%strata-evict-one-unpinned-hot! t skip-idx)
                 (attempt (fx+ a 1)))
                (else #f)))))))))

(def (%strata-pin-one-slot! (t : moe-strata-table) (idx : :fixnum) (ep : :fixnum)) => :boolean
  (let ((box (vector-ref (moe-strata-table-entries t) idx)))
    (let spin ((s 0))
      (if (or (fx>= s 16) (moe-strata-closed? t))
        #f
        (let* ((w    (atomic-fxbox-ref box (memory-order acquire)))
               (tier (strata-word-tier w))
               (pins (strata-word-pins w))
               (next-ep (fxmax (strata-word-epoch w) ep)))
          (if (fx>= pins #x3FFE)
            #f
            (cond
              ((fx= tier +strata-hot+)
               (let ((nw (strata-pack-word +strata-hot+ (fx+ pins 1) next-ep)))
                 (if (%strata-cas-ok? box w nw)
                   (begin
                     (when (fx= pins 0)
                       (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t)
                                                1 (memory-order acquire-release)))
                     (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-pins t)
                                              1 (memory-order relaxed))
                     #t)
                   (begin
                     (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t)
                                              1 (memory-order relaxed))
                     (spin (fx+ s 1))))))
              ((%strata-try-reserve-hot! t idx)
               (let ((nw (strata-pack-word +strata-hot+ 1 next-ep)))
                 (if (and (not (moe-strata-closed? t)) (%strata-cas-ok? box w nw))
                   (begin
                     (if (fx= tier +strata-warm+)
                       (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t)
                                                -1 (memory-order acquire-release))
                       (atomic-fxbox-fetch-add! (moe-strata-table-cold-prefetched t)
                                                1 (memory-order relaxed)))
                     (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t)
                                              1 (memory-order acquire-release))
                     (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-pins t)
                                              1 (memory-order relaxed))
                     #t)
                   (begin
                     (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t)
                                              -1 (memory-order acquire-release))
                     (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t)
                                              1 (memory-order relaxed))
                     (spin (fx+ s 1))))))
              (else #f))))))))

;; Caller-owned pin receipt API: returns the exact vector of expert IDs pinned
;; by this call so concurrent waves never steal each other's pins on partial
;; reservation failures or duplicate inputs.
(def (moe-strata-pin-lookahead-receipt! (t : moe-strata-table) (layer : :fixnum) (experts : :vector))
  => :vector
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (n  (vector-length experts)))
    (if (or (moe-strata-closed? t) (fx< layer 0) (fx>= layer nl) (fx<= n 0))
      (vector)
      (let* ((ep (fxand (atomic-fxbox-fetch-add! (moe-strata-table-epoch-clock t)
                                                 1 (memory-order relaxed))
                        +strata-epoch-mask+))
             (buf (make-vector n 0))
             (ok  0))
        (let lp ((k 0))
          (when (fx< k n)
            (let ((e (:- (vector-ref experts k) :fixnum)))
              (when (and (fx>= e 0) (fx< e ne))
                (when (%strata-pin-one-slot! t (fx+ (fx* layer ne) e) ep)
                  (vector-set! buf ok e)
                  (set! ok (fx+ ok 1)))))
            (lp (fx+ k 1))))
        (cond
          ((fx= ok n) buf)
          ((fx= ok 0) (vector))
          (else
           (let ((out (make-vector ok 0)))
             (let cp ((i 0))
               (when (fx< i ok)
                 (vector-set! out i (vector-ref buf i))
                 (cp (fx+ i 1))))
             out)))))))

;; Count-returning lookahead pin entry point (allocates zero receipt vector).
(def (moe-strata-pin-lookahead! (t : moe-strata-table) (layer : :fixnum) (experts : :vector))
  => :fixnum
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (n  (vector-length experts)))
    (if (or (moe-strata-closed? t) (fx< layer 0) (fx>= layer nl) (fx<= n 0))
      0
      (let ((ep (fxand (atomic-fxbox-fetch-add! (moe-strata-table-epoch-clock t)
                                                1 (memory-order relaxed))
                       +strata-epoch-mask+))
            (pinned-ok 0))
        (let lp ((k 0))
          (when (fx< k n)
            (let ((e (:- (vector-ref experts k) :fixnum)))
              (when (and (fx>= e 0) (fx< e ne))
                (when (%strata-pin-one-slot! t (fx+ (fx* layer ne) e) ep)
                  (set! pinned-ok (fx+ pinned-ok 1)))))
            (lp (fx+ k 1))))
        pinned-ok))))

;; Releases held pins (permitted even after close so in-flight receipts drain cleanly).
(def (moe-strata-unpin-lookahead! (t : moe-strata-table) (layer : :fixnum) (experts : :vector)) => :void
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (ents (moe-strata-table-entries t))
         (n (vector-length experts)))
    (when (and (fx>= layer 0) (fx< layer nl))
      (let lp ((k 0))
        (when (fx< k n)
          (let ((e (:- (vector-ref experts k) :fixnum)))
            (when (and (fx>= e 0) (fx< e ne))
              (let ((box (vector-ref ents (fx+ (fx* layer ne) e))))
                (let clp ()
                  (let* ((w (atomic-fxbox-ref box (memory-order acquire)))
                         (pins (strata-word-pins w)))
                    (when (fx> pins 0)
                      (let* ((np (fx- pins 1))
                             (nw (strata-pack-word (strata-word-tier w) np (strata-word-epoch w))))
                        (if (%strata-cas-ok? box w nw)
                          (when (fx= np 0)
                            (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t)
                                                     -1 (memory-order acquire-release)))
                          (begin
                            (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t)
                                                     1 (memory-order relaxed))
                            (clp))))))))))
          (lp (fx+ k 1)))))
    (void)))

(def (moe-strata-unpin-receipt! (t : moe-strata-table) (layer : :fixnum) (receipt : :vector)) => :void
  (moe-strata-unpin-lookahead! t layer receipt))

(def (moe-strata-record-wave! (t : moe-strata-table) (layer : :fixnum) (active-experts : :vector))
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (ents (moe-strata-table-entries t))
         (n (vector-length active-experts))
         (hits 0)
         (stalls 0))
    (when (and (not (moe-strata-closed? t)) (fx>= layer 0) (fx< layer nl))
      (let lp ((k 0))
        (when (fx< k n)
          (let ((e (:- (vector-ref active-experts k) :fixnum)))
            (when (and (fx>= e 0) (fx< e ne))
              (let ((w (atomic-fxbox-ref (vector-ref ents (fx+ (fx* layer ne) e))
                                         (memory-order acquire))))
                (if (fx= (strata-word-tier w) +strata-hot+)
                  (set! hits (fx+ hits 1))
                  (set! stalls (fx+ stalls 1))))))
          (lp (fx+ k 1))))
      (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-hits t) hits (memory-order relaxed))
      (atomic-fxbox-fetch-add! (moe-strata-table-cold-stalls t) stalls (memory-order relaxed)))
    (values hits stalls)))

;; Deterministic Tri-Domain QSBR reclamation across unpinned hot/warm slots,
;; honoring explicit epochs, table-bound fences, bound `lazy-overclock-ctx`,
;; and parked continuation/fiber epochs.
;; RT-33: Fail-closed when `moe-strata-closed?` and attribute skip counters accurately.
(def (moe-strata-reclaim-unpinned! (t : moe-strata-table)
                                   (reg #f)
                                   (cpu-safe-ep : :fixnum := -1)
                                   (gpu-fence-ep : :fixnum := -1))
  => :fixnum
  (if (moe-strata-closed? t)
    0
    (let* ((ents (moe-strata-table-entries t))
           (total (vector-length ents))
           (min-pk (%resolve-min-parked-epoch reg))
           (min-pk-fx (and min-pk (:- min-pk :fixnum)))
           (bound-cpu (atomic-fxbox-ref (moe-strata-table-cpu-safe-ep t) (memory-order acquire)))
           (bound-gpu (%bound-gpu-fence-epoch t))
           (reclaimed 0))
      (let lp ((i 0))
        (when (and (fx< i total) (not (moe-strata-closed? t)))
          (let* ((box (vector-ref ents i))
                 (w (atomic-fxbox-ref box (memory-order acquire)))
                 (tier (strata-word-tier w)))
            (when (and (not (fx= tier +strata-cold+))
                       (fx= (strata-word-pins w) 0))
              (let* ((ep (strata-word-epoch w))
                     (eff-cpu (%effective-fence-bound cpu-safe-ep bound-cpu ep))
                     (eff-gpu (%effective-fence-bound gpu-fence-ep bound-gpu ep)))
                (if (qsbr-tri-domain-reclaimable? ep eff-cpu eff-gpu min-pk-fx)
                  (let ((nw (strata-pack-word +strata-cold+ 0 ep)))
                    (when (and (not (moe-strata-closed? t)) (%strata-cas-ok? box w nw))
                      (if (fx= tier +strata-hot+)
                        (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t)
                                                 -1 (memory-order acquire-release))
                        (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t)
                                                 -1 (memory-order acquire-release)))
                      (atomic-fxbox-fetch-add! (moe-strata-table-evict-to-cold t)
                                               1 (memory-order relaxed))
                      (set! reclaimed (fx+ reclaimed 1))))
                  (begin
                    (when (and min-pk-fx (fx<= min-pk-fx ep))
                      (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-parked t)
                                               1 (memory-order relaxed)))
                    (when (not (moe-strata-dual-epoch-reclaim-ok? eff-cpu eff-gpu ep))
                      (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-fence t)
                                               1 (memory-order relaxed))))))))
          (lp (fx+ i 1))))
      reclaimed)))

;; C4-Precedence weak-expert reclaim (`REQ-DELC-27`): descending rank 255..1, floor rank 0 protected.
(def (moe-strata-reclaim-c4-precedence! (t : moe-strata-table) (target-slots : :fixnum)
                                        (reg #f) (cpu-safe-ep : :fixnum := -1) (gpu-fence-ep : :fixnum := -1))
  => :fixnum
  (if (or (moe-strata-closed? t) (fx<= target-slots 0))
    0
    (let* ((ents (moe-strata-table-entries t)) (total (vector-length ents))
           (ne (fxmax 1 (moe-strata-table-n-experts t)))
           (min-pk (%resolve-min-parked-epoch reg)) (min-pk-fx (and min-pk (:- min-pk :fixnum)))
           (bound-cpu (atomic-fxbox-ref (moe-strata-table-cpu-safe-ep t) (memory-order acquire)))
           (bound-gpu (%bound-gpu-fence-epoch t))
           (octx (with-completion-fifo-gate (moe-strata-table-ctl-mu t) (moe-strata-table-overclock-ctx t)))
           (reclaimed 0))
      (let pick-lp ()
        (when (and (fx< reclaimed target-slots) (not (moe-strata-closed? t)))
          (let ((vic -1) (vic-w 0) (best-r 0) (best-ep #x7FFFFFFFFFFFFFFF))
            (let scan ((i 0))
              (when (fx< i total)
                (let* ((w (atomic-fxbox-ref (vector-ref ents i) (memory-order acquire)))
                       (tier (strata-word-tier w)))
                  (when (and (not (fx= tier +strata-cold+)) (fx= (strata-word-pins w) 0))
                    (let* ((r (if (lazy-overclock-ctx? octx)
                                (lazy-unpack-c4-rank (lazy-slot-word octx (fxquotient i ne) (fxmodulo i ne)))
                                1))
                           (ep (strata-word-epoch w))
                           (ec (%effective-fence-bound cpu-safe-ep bound-cpu ep))
                           (eg (%effective-fence-bound gpu-fence-ep bound-gpu ep)))
                      (when (and (fx> r 0) (qsbr-tri-domain-reclaimable? ep ec eg min-pk-fx))
                        (when (or (fx< vic 0) (fx> r best-r) (and (fx= r best-r) (fx< ep best-ep)))
                          (set! vic i) (set! vic-w w) (set! best-r r) (set! best-ep ep))))))
                (scan (fx+ i 1))))
            (when (fx>= vic 0)
              (let ((box (vector-ref ents vic)) (nw (strata-pack-word +strata-cold+ 0 (strata-word-epoch vic-w))))
                (when (and (not (moe-strata-closed? t)) (%strata-cas-ok? box vic-w nw))
                  (if (fx= (strata-word-tier vic-w) +strata-hot+)
                    (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t) -1 (memory-order acquire-release))
                    (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t) -1 (memory-order acquire-release)))
                  (atomic-fxbox-fetch-add! (moe-strata-table-evict-to-cold t) 1 (memory-order relaxed))
                  (set! reclaimed (fx+ reclaimed 1)))
                (pick-lp))))))
      reclaimed)))

;; Reusable-scratch O(B*K + E) expert-centric route coalescer (canonical token order).
(def (moe-strata-coalesce-routes-into! (t : moe-strata-table)
                                       (scratch : moe-strata-coalesce-scratch)
                                       (top-ids : :vector)
                                       (B : :fixnum)
                                       (top-k : :fixnum))
  (let* ((ne (moe-strata-table-n-experts t))
         (sc-ne (moe-strata-coalesce-scratch-n-experts scratch))
         (vlen (vector-length top-ids)))
    (if (or (moe-strata-closed? t) (fx<= ne 0) (fx< sc-ne ne) (fx<= B 0) (fx<= top-k 0))
      (values 0 (vector) (vector 0) (vector))
      (let* ((pairs  (fxmin (fx* B top-k) vlen))
             (counts (moe-strata-coalesce-scratch-counts scratch))
             (e2u    (moe-strata-coalesce-scratch-e2u scratch))
             (cur    (moe-strata-coalesce-scratch-cur scratch)))
        (let clr ((e 0))
          (when (fx< e ne)
            (vector-set! counts e 0)
            (vector-set! e2u e -1)
            (clr (fx+ e 1))))
        (let lp ((i 0))
          (when (fx< i pairs)
            (let ((e (:- (vector-ref top-ids i) :fixnum)))
              (when (and (fx>= e 0) (fx< e ne))
                (vector-set! counts e (fx+ (:- (vector-ref counts e) :fixnum) 1))))
            (lp (fx+ i 1))))
        (let ((U 0))
          (let lp ((e 0))
            (when (fx< e ne)
              (when (fx> (:- (vector-ref counts e) :fixnum) 0)
                (set! U (fx+ U 1)))
              (lp (fx+ e 1))))
          (let ((uniq (make-vector U 0))
                (offs (make-vector (fx+ U 1) 0))
                (u 0)
                (run 0))
            (let lp ((e 0))
              (when (fx< e ne)
                (let ((cnt (:- (vector-ref counts e) :fixnum)))
                  (when (fx> cnt 0)
                    (vector-set! e2u e u)
                    (vector-set! uniq u e)
                    (vector-set! offs u run)
                    (vector-set! cur u run)
                    (set! run (fx+ run cnt))
                    (set! u (fx+ u 1))))
                (lp (fx+ e 1))))
            (vector-set! offs U run)
            (let ((stok (make-vector run 0)))
              (let blp ((b 0))
                (when (fx< b B)
                  (let klp ((k 0))
                    (when (fx< k top-k)
                      (let ((idx (fx+ (fx* b top-k) k)))
                        (when (fx< idx pairs)
                          (let ((e (:- (vector-ref top-ids idx) :fixnum)))
                            (when (and (fx>= e 0) (fx< e ne))
                              (let ((ui (:- (vector-ref e2u e) :fixnum)))
                                (when (fx>= ui 0)
                                  (let ((pos (:- (vector-ref cur ui) :fixnum)))
                                    (vector-set! stok pos b)
                                    (vector-set! cur ui (fx+ pos 1)))))))))
                      (klp (fx+ k 1))))
                  (blp (fx+ b 1))))
              (when (fx> U 0)
                (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-waves t) 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-pairs t) run (memory-order relaxed))
                (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-uniq t) U (memory-order relaxed)))
              (values U uniq offs stok))))))))

(def (moe-strata-coalesce-routes (t : moe-strata-table) (top-ids : :vector)
                                 (B : :fixnum) (top-k : :fixnum))
  (moe-strata-coalesce-routes-into!
    t (make-moe-strata-coalesce-scratch-for (moe-strata-table-n-experts t))
    top-ids B top-k))

(def (moe-strata-record-actor-prefetch! (t : moe-strata-table)) => :void
  (atomic-fxbox-fetch-add! (moe-strata-table-actor-prefetches t) 1 (memory-order relaxed))
  (void))

(def (moe-strata-stats (t : moe-strata-table))
  (let* ((eb (moe-strata-table-expert-bytes t))
         (hc (fxmax 0 (atomic-fxbox-ref (moe-strata-table-hot-count t) (memory-order acquire))))
         (wc (fxmax 0 (atomic-fxbox-ref (moe-strata-table-warm-count t) (memory-order acquire))))
         (ph (fxmax 0 (fxmin hc (atomic-fxbox-ref (moe-strata-table-pinned-hot t) (memory-order acquire)))))
         (cp (atomic-fxbox-ref (moe-strata-table-coalesced-pairs t) (memory-order acquire)))
         (cu (atomic-fxbox-ref (moe-strata-table-coalesced-uniq t) (memory-order acquire)))
         (oc-bound? (with-completion-fifo-gate (moe-strata-table-ctl-mu t)
                      (and (moe-strata-table-overclock-ctx t) #t))))
    (hash ("hot_count" hc)
          ("warm_count" wc)
          ("pinned_hot" ph)
          ("hot_bytes" (fx* hc eb))
          ("warm_bytes" (fx* wc eb))
          ("lookahead_pins" (atomic-fxbox-ref (moe-strata-table-lookahead-pins t) (memory-order acquire)))
          ("cold_prefetched" (atomic-fxbox-ref (moe-strata-table-cold-prefetched t) (memory-order acquire)))
          ("lookahead_hits" (atomic-fxbox-ref (moe-strata-table-lookahead-hits t) (memory-order acquire)))
          ("reactive_cold_stalls" (atomic-fxbox-ref (moe-strata-table-cold-stalls t) (memory-order acquire)))
          ("evictions_hot_to_warm" (atomic-fxbox-ref (moe-strata-table-evict-to-warm t) (memory-order acquire)))
          ("evictions_to_cold" (atomic-fxbox-ref (moe-strata-table-evict-to-cold t) (memory-order acquire)))
          ("cas_retries" (atomic-fxbox-ref (moe-strata-table-cas-retries t) (memory-order acquire)))
          ("coalesced_waves" (atomic-fxbox-ref (moe-strata-table-coalesced-waves t) (memory-order acquire)))
          ("coalesced_io_amp_x100" (if (fx> cu 0) (fxquotient (fx* cp 100) cu) 100))
          ("actor_prefetches" (atomic-fxbox-ref (moe-strata-table-actor-prefetches t) (memory-order acquire)))
          ("reclaim_skipped_parked_pin" (atomic-fxbox-ref (moe-strata-table-reclaim-skipped-parked t) (memory-order acquire)))
          ("reclaim_skipped_fence" (atomic-fxbox-ref (moe-strata-table-reclaim-skipped-fence t) (memory-order acquire)))
          ("min_parked_continuation_epoch" (or (%resolve-min-parked-epoch #f) -1))
          ("cpu_safe_epoch" (atomic-fxbox-ref (moe-strata-table-cpu-safe-ep t) (memory-order acquire)))
          ("gpu_fence_epoch" (%bound-gpu-fence-epoch t))
          ("overclock_bound" oc-bound?)
          ("closed" (moe-strata-closed? t)))))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (EmmuKvStrataResidencyEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-strata-residency
  implementation-name: 'pure-scheme-emmu-kv-strata-residency-engine
  zero-ffi?: #t
  zero-ulp-exact?: #t
  default-max-pins: +strata-max-pins+)

(def (%strata-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EmmuKvStrataResidencyEngine.)) ctx)
  (qualifier contract-and)
  (let ((nl    (%strata-ctx-get ctx 'n-layers 1))
        (ne    (%strata-ctx-get ctx 'n-experts 1))
        (open? (%strata-ctx-get ctx 'table-open? #t))
        (rec?  (%strata-ctx-get ctx 'caller-owned-receipts? #t)))
    (and (fixnum? nl) (fx> nl 0)
         (fixnum? ne) (fx> ne 0)
         (boolean? open?) open?
         (boolean? rec?) rec?)))

(defmethod/tracked (engine-capabilities (eng (prototype EmmuKvStrataResidencyEngine.)))
  (qualifier policy-append)
  '(caller-owned-pin-receipts
    monotonic-slot-epoch-clock
    tri-domain-qsbr-hot-evict-and-reclaim
    lazy-overclock-gpu-fence-coupling
    exact-once-atomic-close-fence
    non-negative-spec-window-gate
    reusable-scratch-route-coalescing))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvStrataResidencyEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . lookahead-receipt-pinned-strata)
    (tri-domain-qsbr? . #t)
    (coalesce-scratch-reuse? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvStrataResidencyEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . gpu-fence-coupled-strata-residency)
    (tri-domain-qsbr? . #t)
    (coalesce-scratch-reuse? . #t)))
