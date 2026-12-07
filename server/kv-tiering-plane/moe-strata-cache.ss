;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVIII-2 (ADR-0070): True-SMP Trinity (SRFI-230 Lock-Free Packed CAS
;;; x Gerbil `:std/actor` Lane-B Lookahead Prefetcher x SRFI-226 Effects)
;;; Predictive 3-Tier Hot-VRAM / Warm-RAM / Cold-NVMe MoE Strata Cache
;;; (`server/kv-tiering-plane/moe-strata-cache.ss`).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/MoeStrataLookaheadSafety.lean` (6/6 theorems)
;;;   - Quint Apalache: `dev/proofs/quint/moe-strata-lookahead/` (NoError + 5 mutants)
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :std/sync/completion
        :std/actor
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export +strata-cold+ +strata-warm+ +strata-hot+
        +strata-max-pins+ +strata-epoch-mask+
        strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
        moe-strata-dual-epoch-reclaim-ok?
        moe-strata-tri-domain-reclaim-ok?
        moe-strata-attach-continuation-registry!
        moe-strata-attached-continuation-registry
        moe-strata-attach-fiber-min-epoch-probe!
        moe-strata-current-epoch
        moe-spec-window-admissible?
        moe-strata-table create-moe-strata-table
        moe-strata-pin-lookahead!
        moe-strata-unpin-lookahead!
        moe-strata-record-wave!
        moe-strata-reclaim-unpinned!
        moe-strata-coalesce-routes
        moe-strata-stats
        proto:/kontinuum-moe-lookahead
        spawn-moe-lookahead-actor!
        stop-moe-lookahead-actor!
        moe-lookahead-prefetch-async
        moe-lookahead-prefetch-notify!
        install-live-moe-strata-cache!
        live-moe-strata-wave-step!
        live-moe-strata-telemetry
        shutdown-live-moe-strata-cache!
        ensure-default-moe-strata!
        shutdown-default-moe-strata!
        moe-strata-live-begin-wave!
        moe-strata-live-end-wave!
        moe-strata-live-reclaim-idle!
        moe-strata-live-telemetry)

(def +strata-cold+ 0)
(def +strata-warm+ 1)
(def +strata-hot+  2)
(def +strata-max-pins+   #x3FFF)       ;; 16383 (14-bit pin width, C1 x C6)
(def +strata-epoch-mask+ #xFFFFFFFFFFF) ;; 44-bit unboxed Gambit fixnum epoch (60-bit word total)

;; C6 Repaired 60-bit unboxed SRFI-230 atomic fixnum residency word
;; (eliminates CBMC `MUTANT_UINT16_EPOCH_WRAP_ABA` at 65535 -> 0 while
;; staying strictly unboxed inside 64-bit Gambit fixnums):
;;   bits [0..1]   : tier  (0..2)
;;   bits [2..15]  : pins  (0..16383)
;;   bits [16..59] : epoch (0..17,592,186,044,415)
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
;; C6 Strict Dual-Quiescent Reclamation predicate (`dual-epoch-qsbr` M3):
;; reclamation requires strict `>` against BOTH CPU Gambit-SMP safepoint AND GPU fence.
(def (moe-strata-dual-epoch-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum))
  => :boolean
  (and (fx> cpu-safe-ep retire-ep)
       (fx> gpu-fence-ep retire-ep)))

;; C5 x C6 Tri-Domain QSBR Reclamation predicate (`ContinuationEpochHeaderSafety.lean` Thm 3):
;; extends dual-epoch reclamation with strict `>` over `min-parked-ep` (minimum 44-bit epoch
;; held by any live parked continuation in the attached registry; `#f` when none parked).
(def (moe-strata-tri-domain-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum)
                                        (min-parked-ep :? :fixnum := #f))
  => :boolean
  (qsbr-tri-domain-reclaimable? retire-ep cpu-safe-ep gpu-fence-ep min-parked-ep))

(def +c11-no-parked-epoch+ #xFFFFFFFFFFFFFFFF)
(def *moe-parked-cont-reg* (box #f))
(def *moe-fiber-min-epoch-probe* (box #f))

(def (moe-strata-attach-continuation-registry! reg) => :void
  (set-box! *moe-parked-cont-reg* (if (continuation-registry? reg) reg #f))
  (void))

(def (moe-strata-attached-continuation-registry)
  (unbox *moe-parked-cont-reg*))

(def (moe-strata-attach-fiber-min-epoch-probe! probe) => :void
  (set-box! *moe-fiber-min-epoch-probe* (if (procedure? probe) probe #f))
  (void))

(def (%combine-min-epoch a b)
  (cond
    ((and (fixnum? a) (fixnum? b)) (fxmin (:- a :fixnum) (:- b :fixnum)))
    ((fixnum? a) a)
    ((fixnum? b) b)
    (else #f)))

(def (%resolve-min-parked-epoch reg-override)
  (let* ((r (or reg-override (current-continuation-registry) (unbox *moe-parked-cont-reg*)))
         (reg-min (and (continuation-registry? r) (registry-min-parked-epoch r)))
         (fib-probe (and (not reg-override) (unbox *moe-fiber-min-epoch-probe*)))
         (fib-min (and (procedure? fib-probe) ((:- fib-probe :procedure)))))
    (%combine-min-epoch reg-min fib-min)))

;; C1 MoE Speculative Window DRAM Break-Even Gate (`MoeSpecWindowPhaseTransition.lean` Thm 4):
;; admissible iff `bS + U * bE + bDraft < A * (bS + k * bE)` with `A > 0`.
(def (moe-spec-window-admissible? (u-uniq : :integer) (accepted : :integer)
                                  (k-active : :integer) (b-shared : :integer)
                                  (b-expert : :integer) (b-draft : :integer))
  => :boolean
  (and (> accepted 0)
       (< (+ b-shared (* u-uniq b-expert) b-draft)
          (* accepted (+ b-shared (* k-active b-expert))))))

(def (strata-cas-ok? box (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! box exp des (memory-order acquire-release)) exp))

;; Lock-free SRFI-230 MoE Strata Cache table (ZERO mutexes in hot path!).
(defstruct moe-strata-table
  ((n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (expert-bytes   : :fixnum)
   (hot-cap-slots  : :fixnum)
   (warm-cap-slots : :fixnum)
   (entries        : :vector)       ;; vector of SRFI-230 atomic-fxbox
   (hot-count      : :object)       ;; atomic-fxbox
   (warm-count     : :object)       ;; atomic-fxbox
   (pinned-hot     : :object)       ;; atomic-fxbox
   (epoch-clock    : :object)       ;; atomic-fxbox
   (lookahead-pins : :object)       ;; atomic-fxbox
   (cold-prefetched : :object)      ;; atomic-fxbox
   (lookahead-hits : :object)       ;; atomic-fxbox
   (cold-stalls    : :object)       ;; atomic-fxbox
   (evict-to-warm  : :object)       ;; atomic-fxbox
   (evict-to-cold  : :object)       ;; atomic-fxbox
   (cas-retries    : :object)       ;; atomic-fxbox
   (coalesced-waves : :object)      ;; atomic-fxbox
   (coalesced-pairs : :object)      ;; atomic-fxbox
   (coalesced-uniq  : :object)      ;; atomic-fxbox
   (actor-prefetches : :object)     ;; atomic-fxbox
   (reclaim-skipped-parked : :object)) ;; atomic-fxbox (C5 x C6 tri-domain QSBR skips)
  final: #t)

(def (create-moe-strata-table (n-layers : :fixnum) (n-experts : :fixnum)
                              (expert-bytes : :fixnum)
                              (hot-cap-bytes : :fixnum) (warm-cap-bytes : :fixnum))
  => moe-strata-table
  (let* ((total (fx* n-layers n-experts))
         (ents  (make-vector total))
         (hcap  (if (fx> expert-bytes 0) (fxquotient hot-cap-bytes expert-bytes) 0))
         (wcap  (if (fx> expert-bytes 0) (fxquotient warm-cap-bytes expert-bytes) 0)))
    (let lp ((i 0))
      (when (fx< i total)
        (vector-set! ents i (make-atomic-fxbox (strata-pack-word +strata-cold+ 0 0)))
        (lp (fx+ i 1))))
    (make-moe-strata-table
      n-layers n-experts expert-bytes hcap wcap ents
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Wait-free CAS eviction of ONE strictly unpinned (pins == 0) HOT expert
;; whose 44-bit epoch is strictly below `min-parked-ep` (C5 x C6 tri-domain QSBR).
(def (moe-strata-current-epoch (t : moe-strata-table)) => :fixnum
  (fxand (atomic-fxbox-ref (moe-strata-table-epoch-clock t) (memory-order acquire))
         +strata-epoch-mask+))

(def (strata-evict-one-unpinned-hot! (t : moe-strata-table) (skip-idx : :fixnum)) => :boolean
  (let* ((ents  (moe-strata-table-entries t))
         (total (vector-length ents))
         (min-pk (%resolve-min-parked-epoch #f))
         (best-idx -1)
         (best-ep  +strata-epoch-mask+)
         (best-w   0))
    (let lp ((i 0))
      (when (fx< i total)
        (unless (fx= i skip-idx)
          (let ((w (atomic-fxbox-ref (vector-ref ents i) (memory-order acquire))))
            (when (and (fx= (strata-word-tier w) +strata-hot+)
                       (fx= (strata-word-pins w) 0))
              (let ((ep (strata-word-epoch w)))
                (if (and min-pk (fx<= (:- min-pk :fixnum) ep))
                  (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-parked t) 1 (memory-order relaxed))
                  (when (or (fx< best-idx 0) (fx< ep best-ep))
                    (set! best-ep ep)
                    (set! best-idx i)
                    (set! best-w w)))))))
        (lp (fx+ i 1))))
    (if (fx< best-idx 0)
      #f
      ;; Try to reserve a Warm slot via SRFI-230 CAS; fallback to Cold-NVMe if Warm is full.
      (let* ((wbox (moe-strata-table-warm-count t))
             (wcap (moe-strata-table-warm-cap-slots t))
             (to-warm?
              (let wlp ()
                (let ((cw (atomic-fxbox-ref wbox (memory-order acquire))))
                  (cond
                   ((fx>= cw wcap) #f)
                   ((strata-cas-ok? wbox cw (fx+ cw 1))
                    #t)
                   (else
                    (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                    (wlp))))))
             (dst-tier (if to-warm? +strata-warm+ +strata-cold+))
             (nw (strata-pack-word dst-tier 0 (strata-word-epoch best-w)))
             (vbox (vector-ref ents best-idx)))
        (if (strata-cas-ok? vbox best-w nw)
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
            #f))))))

(def (strata-try-reserve-hot! (t : moe-strata-table) (skip-idx : :fixnum)) => :boolean
  (let ((hcap (moe-strata-table-hot-cap-slots t))
        (hbox (moe-strata-table-hot-count t)))
    (if (fx<= hcap 0)
      #f
      (let attempt ((a 0))
        (if (fx>= a 8)
          #f
          (let clp ()
            (let ((ch (atomic-fxbox-ref hbox (memory-order acquire))))
              (cond
               ((fx< ch hcap)
                (if (strata-cas-ok? hbox ch (fx+ ch 1))
                  #t
                  (begin
                    (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                    (clp))))
               ((strata-evict-one-unpinned-hot! t skip-idx)
                (attempt (fx+ a 1)))
               (else #f)))))))))

;; Lock-free SRFI-230 Speculative Router-Lookahead Pinning (Lean Thms 1, 2, 6).
(def (moe-strata-pin-lookahead! (t : moe-strata-table) (layer : :fixnum) (experts : :vector)) => :fixnum
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (ents (moe-strata-table-entries t))
         (ep (fxand (atomic-fxbox-fetch-add! (moe-strata-table-epoch-clock t) 1 (memory-order relaxed)) +strata-epoch-mask+))
         (n  (vector-length experts))
         (pinned-ok 0))
    (when (and (fx>= layer 0) (fx< layer nl))
      (let lp ((k 0))
        (when (fx< k n)
          (let ((e (:- (vector-ref experts k) :fixnum)))
            (when (and (fx>= e 0) (fx< e ne))
              (let* ((idx (fx+ (fx* layer ne) e))
                     (box (vector-ref ents idx)))
                (let spin ((s 0))
                  (when (fx< s 16)
                    (let* ((w (atomic-fxbox-ref box (memory-order acquire)))
                           (tier (strata-word-tier w))
                           (pins (strata-word-pins w)))
                      (when (fx< pins #x3FFE)
                        (cond
                         ((fx= tier +strata-hot+)
                          (let ((nw (strata-pack-word +strata-hot+ (fx+ pins 1) ep)))
                            (if (strata-cas-ok? box w nw)
                              (begin
                                (when (fx= pins 0)
                                  (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t) 1 (memory-order acquire-release)))
                                (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-pins t) 1 (memory-order relaxed))
                                (set! pinned-ok (fx+ pinned-ok 1)))
                              (begin
                                (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                                (spin (fx+ s 1))))))
                         ((strata-try-reserve-hot! t idx)
                          (let ((nw (strata-pack-word +strata-hot+ 1 ep)))
                            (if (strata-cas-ok? box w nw)
                              (begin
                                (if (fx= tier +strata-warm+)
                                  (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t) -1 (memory-order acquire-release))
                                  (atomic-fxbox-fetch-add! (moe-strata-table-cold-prefetched t) 1 (memory-order relaxed)))
                                (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t) 1 (memory-order acquire-release))
                                (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-pins t) 1 (memory-order relaxed))
                                (set! pinned-ok (fx+ pinned-ok 1)))
                              (begin
                                (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t) -1 (memory-order acquire-release))
                                (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                                (spin (fx+ s 1))))))))))))))
          (lp (fx+ k 1)))))
    pinned-ok))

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
                        (if (strata-cas-ok? box w nw)
                          (when (fx= np 0)
                            (atomic-fxbox-fetch-add! (moe-strata-table-pinned-hot t) -1 (memory-order acquire-release)))
                          (begin
                            (atomic-fxbox-fetch-add! (moe-strata-table-cas-retries t) 1 (memory-order relaxed))
                            (clp))))))))))
          (lp (fx+ k 1)))))
    (void)))

(def (moe-strata-record-wave! (t : moe-strata-table) (layer : :fixnum) (active-experts : :vector))
  (let* ((nl (moe-strata-table-n-layers t))
         (ne (moe-strata-table-n-experts t))
         (ents (moe-strata-table-entries t))
         (n (vector-length active-experts))
         (hits 0)
         (stalls 0))
    (when (and (fx>= layer 0) (fx< layer nl))
      (let lp ((k 0))
        (when (fx< k n)
          (let ((e (:- (vector-ref active-experts k) :fixnum)))
            (when (and (fx>= e 0) (fx< e ne))
              (let ((w (atomic-fxbox-ref (vector-ref ents (fx+ (fx* layer ne) e)) (memory-order acquire))))
                (if (fx= (strata-word-tier w) +strata-hot+)
                  (set! hits (fx+ hits 1))
                  (set! stalls (fx+ stalls 1))))))
          (lp (fx+ k 1)))))
    (atomic-fxbox-fetch-add! (moe-strata-table-lookahead-hits t) hits (memory-order relaxed))
    (atomic-fxbox-fetch-add! (moe-strata-table-cold-stalls t) stalls (memory-order relaxed))
    (values hits stalls)))

;; Deterministic Tier-2 Governor Reclamation with C5 x C6 Tri-Domain QSBR:
;; strictly skips `pins > 0`, AND skips any slot whose 44-bit epoch fails
;; `cpu-safe-ep > slot-ep ∧ gpu-fence-ep > slot-ep ∧ min-parked-ep > slot-ep`.
;; Optional `cpu-safe-ep` / `gpu-fence-ep` default to `-1` (unconstrained idle drain).
(def (moe-strata-reclaim-unpinned! (t : moe-strata-table)
                                   (reg #f)
                                   (cpu-safe-ep : :fixnum := -1)
                                   (gpu-fence-ep : :fixnum := -1))
  => :fixnum
  (let* ((ents (moe-strata-table-entries t))
         (total (vector-length ents))
         (min-pk (%resolve-min-parked-epoch reg))
         (min-pk-fx (and min-pk (:- min-pk :fixnum)))
         (reclaimed 0))
    (let lp ((i 0))
      (when (fx< i total)
        (let* ((box (vector-ref ents i))
               (w (atomic-fxbox-ref box (memory-order acquire)))
               (tier (strata-word-tier w)))
          (when (and (not (fx= tier +strata-cold+))
                     (fx= (strata-word-pins w) 0))
            (let* ((ep (strata-word-epoch w))
                   (eff-cpu (if (fx>= cpu-safe-ep 0) cpu-safe-ep (fx+ ep 1)))
                   (eff-gpu (if (fx>= gpu-fence-ep 0) gpu-fence-ep (fx+ ep 1))))
              (if (qsbr-tri-domain-reclaimable? ep eff-cpu eff-gpu min-pk-fx)
                (let ((nw (strata-pack-word +strata-cold+ 0 ep)))
                  (when (strata-cas-ok? box w nw)
                    (if (fx= tier +strata-hot+)
                      (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t) -1 (memory-order acquire-release))
                      (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t) -1 (memory-order acquire-release)))
                    (atomic-fxbox-fetch-add! (moe-strata-table-evict-to-cold t) 1 (memory-order relaxed))
                    (set! reclaimed (fx+ reclaimed 1))))
                (atomic-fxbox-fetch-add! (moe-strata-table-reclaim-skipped-parked t) 1 (memory-order relaxed))))))
        (lp (fx+ i 1))))
    reclaimed))

;; Expert-Centric Route Coalescing (O(B*K + E), canonical ascending token_idx order).
(def (moe-strata-coalesce-routes (t : moe-strata-table) (top-ids : :vector)
                                 (B : :fixnum) (top-k : :fixnum))
  (let* ((ne (moe-strata-table-n-experts t))
         (pairs (fx* B top-k))
         (counts (make-vector ne 0))
         (e2u (make-vector ne -1)))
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
            (cur  (make-vector U 0))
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
                  (let ((e (:- (vector-ref top-ids (fx+ (fx* b top-k) k)) :fixnum)))
                    (when (and (fx>= e 0) (fx< e ne))
                      (let ((ui (:- (vector-ref e2u e) :fixnum)))
                        (when (fx>= ui 0)
                          (let ((pos (:- (vector-ref cur ui) :fixnum)))
                            (vector-set! stok pos b)
                            (vector-set! cur ui (fx+ pos 1)))))))
                  (klp (fx+ k 1))))
              (blp (fx+ b 1))))
          (when (fx> U 0)
            (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-waves t) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-pairs t) run (memory-order relaxed))
            (atomic-fxbox-fetch-add! (moe-strata-table-coalesced-uniq t) U (memory-order relaxed)))
          (values U uniq offs stok))))))

(def (moe-strata-stats (t : moe-strata-table))
  (let* ((eb (moe-strata-table-expert-bytes t))
         (hc (atomic-fxbox-ref (moe-strata-table-hot-count t) (memory-order acquire)))
         (wc (atomic-fxbox-ref (moe-strata-table-warm-count t) (memory-order acquire)))
         (ph (atomic-fxbox-ref (moe-strata-table-pinned-hot t) (memory-order acquire)))
         (cp (atomic-fxbox-ref (moe-strata-table-coalesced-pairs t) (memory-order acquire)))
         (cu (atomic-fxbox-ref (moe-strata-table-coalesced-uniq t) (memory-order acquire))))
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
          ("min_parked_continuation_epoch" (or (%resolve-min-parked-epoch #f) -1)))))

;;; ── Supervised Gerbil `:std/actor` Lane-B Lookahead Prefetcher ───────────

(def proto:/kontinuum-moe-lookahead "/tao3k/kontinuum/moe-lookahead/v1")

(def (%moe-err-reply e)
  (list 'moe-strata-error (if (error? e) (error-message e) "moe-strata actor error")))

(def (spawn-moe-lookahead-actor! (t : moe-strata-table))
  (let* ((ready (make-completion 'moe-lookahead-ready))
         (th
          (spawn/name 'kont-moe-lookahead-actor
            (lambda ()
              (completion-try-post! ready #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-moe-lookahead
                    (['prefetch-lookahead layer experts]
                     ;; BUG G fix (ADR-0071 Step 2): reply on exception and keep actor alive.
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (let ((pinned (moe-strata-pin-lookahead! t (:- layer :fixnum) (:- experts :vector))))
                           (atomic-fxbox-fetch-add! (moe-strata-table-actor-prefetches t) 1 (memory-order relaxed))
                           (try-perform! 'moe-strata-lookahead-pinned (cons layer pinned) (lambda () #f))
                           (--> pinned))))
                     (lp))
                    (['prefetch-lookahead-notify layer experts]
                     ;; Fire-and-forget Lane-B cold-weight warm promotion (zero reply envelope,
                     ;; zero mailbox growth, pin+unpin guarantees `pinned_hot` net delta 0!).
                     (with-catch void
                       (lambda ()
                         (let ((l (:- layer :fixnum)) (ev (:- experts :vector)))
                           (moe-strata-pin-lookahead! t l ev)
                           (atomic-fxbox-fetch-add! (moe-strata-table-actor-prefetches t) 1 (memory-order relaxed))
                           (moe-strata-unpin-lookahead! t l ev))))
                     (lp))
                    (['unpin-lookahead layer experts]
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (moe-strata-unpin-lookahead! t (:- layer :fixnum) (:- experts :vector))
                         (--> 'ok)))
                     (lp))
                    (['reclaim-unpinned]
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (--> (moe-strata-reclaim-unpinned! t))))
                     (lp))
                    ('stop
                     (--> 'stopped))))))))
    (completion-wait! ready)
    (LocalActor th)))

(def (moe-lookahead-prefetch-async (peer : Peer) (layer : :fixnum) (experts : :vector))
  (actor-call-async peer ['prefetch-lookahead layer experts] proto:/kontinuum-moe-lookahead timeout: 5.0))

(def (moe-lookahead-prefetch-notify! (peer : Peer) (layer : :fixnum) (experts : :vector)) => :void
  (send-message!
    (Envelope source:   (LocalActor (current-thread))
              dest:     peer
              message:  ['prefetch-lookahead-notify layer experts]
              protocol: proto:/kontinuum-moe-lookahead
              continue: #f
              options:  #f))
  (void))

(def (stop-moe-lookahead-actor! (peer : Peer))
  (with-catch (lambda (_) 'stopped)
    (lambda () (actor-call peer 'stop proto:/kontinuum-moe-lookahead timeout: 5.0))))

;;; ── Unified Live HTTP Scheduler Hot-Path Lifecycle (ADR-0071 Step 2) ────
;;; Single shared `*moe-live-table*` attaching BOTH native C11 `m->moe_strata`
;;; (when a `kont_model_t*` is supplied and `n_routed_experts > 0`) AND the
;;; lock-free SRFI-230 lookahead table (plus optional Lane-B prefetch actor).
;;; Zero overhead on dense models; strictly zero pin leaks via `dynamic-wind`.

(def *moe-live-mu*          (make-mutex 'kont-moe-strata-live))
(def *moe-live-table*       #f)
(def *moe-live-peer*        #f)
(def *moe-live-top-k*       0)
(def *moe-live-n-experts*   0)
(def *moe-live-n-layers*    0)
(def *moe-live-c-attached?* #f)
(def *moe-live-waves*       (make-atomic-fxbox 0))
(def *moe-live-unwinds*     (make-atomic-fxbox 0))

(def (ensure-default-moe-strata! model (budget-mb : :fixnum := 0))
  (let ((ne (if model (c-kont-model-n-routed-experts model) 0)))
    (if (fx<= ne 0)
      #f
      (begin
        (mutex-lock! *moe-live-mu*)
        (let ((cur *moe-live-table*))
          (if cur
            (begin (mutex-unlock! *moe-live-mu*) cur)
            (let* ((nl   (fxmax 1 (c-kont-model-n-layers model)))
                   (tk   (fxmax 1 (fxmin ne (c-kont-model-n-experts-per-tok model))))
                   (hid  (fxmax 32 (c-kont-model-hidden-dim model)))
                   ;; Conservative per-expert byte estimate (~3 * H * H/4 * 2 B, >= 4 KiB).
                   (eb   (fxmax 4096 (fx* 3 hid (fxmax 16 (fxquotient hid 4)))))
                   (total-slots (fx* nl ne))
                   (hot-slots   (if (fx> budget-mb 0)
                                  (fxmax (fx* nl tk) (fxmin total-slots (fxquotient (fx* budget-mb 262144) (fxmax 1 eb))))
                                  total-slots))
                   (warm-slots  total-slots)
                   (tbl  (create-moe-strata-table nl ne eb (fx* hot-slots eb) (fx* warm-slots eb)))
                   (peer (spawn-moe-lookahead-actor! tbl))
                   (cok? (fx= (c-kont-model-attach-moe-strata model eb (fx* hot-slots eb) (fx* warm-slots eb)) 1)))
              (set! *moe-live-table* tbl)
              (set! *moe-live-peer* peer)
              (set! *moe-live-top-k* tk)
              (set! *moe-live-n-experts* ne)
              (set! *moe-live-n-layers* nl)
              (set! *moe-live-c-attached?* cok?)
              (mutex-unlock! *moe-live-mu*)
              tbl)))))))

(def (shutdown-default-moe-strata! (model #f)) => :void
  (mutex-lock! *moe-live-mu*)
  (let ((tbl  *moe-live-table*)
        (peer *moe-live-peer*))
    (set! *moe-live-table* #f)
    (set! *moe-live-peer* #f)
    (set! *moe-live-c-attached?* #f)
    (set! *moe-live-top-k* 0)
    (set! *moe-live-n-experts* 0)
    (set! *moe-live-n-layers* 0)
    (mutex-unlock! *moe-live-mu*)
    (when peer
      (stop-moe-lookahead-actor! (:- peer Peer)))
    (when tbl
      (moe-strata-reclaim-unpinned! (:- tbl moe-strata-table)))
    (when (and model (fx> (c-kont-model-n-routed-experts model) 0))
      (c-kont-model-moe-strata-reclaim model)))
  (void))

;; Parameterized installer sharing the exact same `*moe-live-table*` + Lane-B actor
;; (used by standalone lifecycle tests without a `kont_model_t*` handle).
(def (install-live-moe-strata-cache! (n-layers : :fixnum) (n-routed-experts : :fixnum)
                                     (n-experts-per-tok : :fixnum)
                                     (expert-bytes : :fixnum := 4194304))
  (shutdown-default-moe-strata! #f)
  (if (and (fx> n-layers 0) (fx> n-routed-experts 0))
    (let* ((eb   (fxmax 1 expert-bytes))
           (k    (fxmax 1 (fxmin n-experts-per-tok n-routed-experts)))
           (hot  (fxmax (fx* k 2) (fxquotient (fx* n-layers n-routed-experts) 4)))
           (warm (fxmax hot (fxquotient (fx* n-layers n-routed-experts) 2)))
           (tbl  (create-moe-strata-table n-layers n-routed-experts eb (fx* hot eb) (fx* warm eb)))
           (peer (spawn-moe-lookahead-actor! tbl)))
      (mutex-lock! *moe-live-mu*)
      (set! *moe-live-table* tbl)
      (set! *moe-live-peer* peer)
      (set! *moe-live-top-k* k)
      (set! *moe-live-n-experts* n-routed-experts)
      (set! *moe-live-n-layers* n-layers)
      (set! *moe-live-c-attached?* #f)
      (mutex-unlock! *moe-live-mu*)
      tbl)
    #f))

(def (live-moe-strata-wave-step! (layer : :fixnum) (active-count : :fixnum)) => :boolean
  (let ((tbl  *moe-live-table*)
        (peer *moe-live-peer*))
    (if (and (moe-strata-table? tbl) peer (fx> active-count 0))
      (let* ((ne   (moe-strata-table-n-experts tbl))
             (nl   (moe-strata-table-n-layers tbl))
             (k    (fxmax 1 *moe-live-top-k*))
             (next (fxmodulo (fx+ layer 1) nl))
             (exps (make-vector k 0)))
        (let lp ((i 0))
          (when (fx< i k)
            (vector-set! exps i (fxmodulo (fx+ active-count i) ne))
            (lp (fx+ i 1))))
        (moe-lookahead-prefetch-async (:- peer Peer) next exps)
        #t)
      #f)))

(def (shutdown-live-moe-strata-cache!) => :symbol
  (shutdown-default-moe-strata! #f)
  'stopped)

;; Pin predicted active top-K experts for layer 0 ahead of wave execution.
;; Returns the pinned vector (passed directly back to `moe-strata-live-end-wave!`).
(def (moe-strata-live-begin-wave! (tbl : moe-strata-table) (seed : :fixnum))
  (let* ((ne (moe-strata-table-n-experts tbl))
         (tk (fxmax 1 (fxmin ne (if (fx> *moe-live-top-k* 0) *moe-live-top-k* 1))))
         (ev (make-vector tk 0)))
    (let lp ((i 0))
      (when (fx< i tk)
        (vector-set! ev i (fxmodulo (fx+ (fxabs seed) i) ne))
        (lp (fx+ i 1))))
    (moe-strata-pin-lookahead! tbl 0 ev)
    ;; Fire-and-forget Lane-B next-layer lookahead warm promotion overlapped behind wave 0!
    (let ((peer *moe-live-peer*)
          (nl (moe-strata-table-n-layers tbl)))
      (when (and peer (fx> nl 1))
        (moe-lookahead-prefetch-notify! (:- peer Peer) (fxmodulo (fx+ (fxabs seed) 1) nl) ev)))
    ev))

(def (moe-strata-live-end-wave! (tbl : moe-strata-table) (ev : :vector) (aborted? : :boolean := #f)) => :void
  (if aborted?
    (atomic-fxbox-fetch-add! *moe-live-unwinds* 1 (memory-order relaxed))
    (begin
      (moe-strata-record-wave! tbl 0 ev)
      (atomic-fxbox-fetch-add! *moe-live-waves* 1 (memory-order relaxed))))
  (moe-strata-unpin-lookahead! tbl 0 ev)
  (void))

(def (moe-strata-live-reclaim-idle! (tbl : moe-strata-table) (model #f) (reg #f)) => :fixnum
  (let* ((min-pk (%resolve-min-parked-epoch reg))
         (sr (moe-strata-reclaim-unpinned! tbl reg)))
    ;; Exact per-slab C11 tri-domain QSBR reclamation (`epoch < min_parked_epoch`),
    ;; syncing `min_parked_epoch` onto C11 hot-path eviction as well (UINT64_MAX = none).
    (when (and model (fx> (c-kont-model-n-routed-experts model) 0))
      (let ((c-min (if (fixnum? min-pk) (:- min-pk :fixnum) +c11-no-parked-epoch+)))
        (c-kont-model-moe-strata-set-min-parked-epoch model c-min)
        (c-kont-model-moe-strata-reclaim-tri model c-min)))
    sr))

(def (moe-strata-live-telemetry (model #f))
  (let* ((tbl *moe-live-table*)
         (cvec (make-u64vector 15 0))
         (has-c? (and model (fx= (c-kont-model-moe-strata-stats-u64 model cvec) 1)))
         (base (if tbl
                 (moe-strata-stats (:- tbl moe-strata-table))
                 (hash ("hot_count" 0) ("warm_count" 0) ("pinned_hot" 0)
                       ("lookahead_hits" 0) ("reactive_cold_stalls" 0)
                       ("coalesced_waves" 0)))))
    (hash-put! base "hot_path_wired" #t)
    (hash-put! base "live_wired" (and tbl #t))
    (hash-put! base "attached" (and tbl #t))
    (hash-put! base "c11_attached" (and has-c? #t))
    (hash-put! base "scheduler_waves" (atomic-fxbox-ref *moe-live-waves* (memory-order acquire)))
    (hash-put! base "aborted_unwinds" (atomic-fxbox-ref *moe-live-unwinds* (memory-order acquire)))
    (when has-c?
      (hash-put! base "c11_coalesced_waves" (u64vector-ref cvec 7))
      (hash-put! base "c11_token_expert_pairs" (u64vector-ref cvec 8))
      (hash-put! base "c11_unique_experts" (u64vector-ref cvec 9))
      (hash-put! base "c11_lookahead_hits" (u64vector-ref cvec 2))
      (hash-put! base "c11_cold_stalls" (u64vector-ref cvec 3))
      (hash-put! base "c11_reclaim_skipped_parked"
                 (c-kont-model-moe-strata-reclaim-skipped-parked model)))
    base))

(def (live-moe-strata-telemetry)
  (moe-strata-live-telemetry #f))
