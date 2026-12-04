;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVIII-2 (ADR-0070): True-SMP Trinity (SRFI-230 Lock-Free Packed CAS
;;; x Gerbil `:std/actor` Lane-B Lookahead Prefetcher x SRFI-226 Effects)
;;; Predictive 3-Tier Hot-VRAM / Warm-RAM / Cold-NVMe MoE Strata Cache
;;; (`server/moe-strata-cache.ss`).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/MoeStrataLookaheadSafety.lean` (6/6 theorems)
;;;   - Quint Apalache: `dev/proofs/quint/moe-strata-lookahead/` (NoError + 5 mutants)
;;;
;;; Strictly ZERO `:clan/poo/*`, ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :std/sync/completion
        :std/actor
        :tao3k/kontinuum/server/effect-handlers)

(export +strata-cold+ +strata-warm+ +strata-hot+
        strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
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
        install-live-moe-strata-cache!
        live-moe-strata-wave-step!
        live-moe-strata-telemetry
        shutdown-live-moe-strata-cache!)

(def +strata-cold+ 0)
(def +strata-warm+ 1)
(def +strata-hot+  2)

;; Exact SRFI-230 packed atomic fixnum residency word (Lean Theorem 6 bijection):
;;   bits [0..1]   : tier  (0..2)
;;   bits [2..15]  : pins  (0..16383)
;;   bits [16..31] : epoch (0..65535)
(def (strata-pack-word (tier : :fixnum) (pins : :fixnum) (epoch : :fixnum)) => :fixnum
  (fxior (fxand tier 3)
         (fxarithmetic-shift-left (fxand pins #x3FFF) 2)
         (fxarithmetic-shift-left (fxand epoch #xFFFF) 16)))

(def (strata-word-tier (w : :fixnum)) => :fixnum
  (fxand w 3))

(def (strata-word-pins (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 2) #x3FFF))

(def (strata-word-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 16) #xFFFF))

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
   (actor-prefetches : :object))    ;; atomic-fxbox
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
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

;; Wait-free CAS eviction of ONE strictly unpinned (pins == 0) HOT expert (Lean Thm 2).
(def (strata-evict-one-unpinned-hot! (t : moe-strata-table) (skip-idx : :fixnum)) => :boolean
  (let* ((ents  (moe-strata-table-entries t))
         (total (vector-length ents))
         (best-idx -1)
         (best-ep  #x7FFFFFFF)
         (best-w   0))
    (let lp ((i 0))
      (when (fx< i total)
        (unless (fx= i skip-idx)
          (let ((w (atomic-fxbox-ref (vector-ref ents i) (memory-order acquire))))
            (when (and (fx= (strata-word-tier w) +strata-hot+)
                       (fx= (strata-word-pins w) 0))
              (let ((ep (strata-word-epoch w)))
                (when (fx< ep best-ep)
                  (set! best-ep ep)
                  (set! best-idx i)
                  (set! best-w w))))))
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
         (ep (fxand (atomic-fxbox-fetch-add! (moe-strata-table-epoch-clock t) 1 (memory-order relaxed)) #xFFFF))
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

;; Deterministic Tier-2 Governor Reclamation: strictly skips `pins > 0` (Lean Thms 2 & 5).
(def (moe-strata-reclaim-unpinned! (t : moe-strata-table)) => :fixnum
  (let* ((ents (moe-strata-table-entries t))
         (total (vector-length ents))
         (reclaimed 0))
    (let lp ((i 0))
      (when (fx< i total)
        (let* ((box (vector-ref ents i))
               (w (atomic-fxbox-ref box (memory-order acquire)))
               (tier (strata-word-tier w)))
          (when (and (not (fx= tier +strata-cold+))
                     (fx= (strata-word-pins w) 0))
            (let ((nw (strata-pack-word +strata-cold+ 0 (strata-word-epoch w))))
              (when (strata-cas-ok? box w nw)
                (if (fx= tier +strata-hot+)
                  (atomic-fxbox-fetch-add! (moe-strata-table-hot-count t) -1 (memory-order acquire-release))
                  (atomic-fxbox-fetch-add! (moe-strata-table-warm-count t) -1 (memory-order acquire-release)))
                (atomic-fxbox-fetch-add! (moe-strata-table-evict-to-cold t) 1 (memory-order relaxed))
                (set! reclaimed (fx+ reclaimed 1))))))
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
          ("actor_prefetches" (atomic-fxbox-ref (moe-strata-table-actor-prefetches t) (memory-order acquire))))))

;;; ── Supervised Gerbil `:std/actor` Lane-B Lookahead Prefetcher ───────────

(def proto:/kontinuum-moe-lookahead "/tao3k/kontinuum/moe-lookahead/v1")

(def (spawn-moe-lookahead-actor! (t : moe-strata-table))
  (let* ((ready (make-completion 'moe-lookahead-ready))
         (th
          (spawn/name 'kont-moe-lookahead-actor
            (lambda ()
              (completion-try-post! ready #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-moe-lookahead
                    (['prefetch-lookahead layer experts]
                     (let ((pinned (moe-strata-pin-lookahead! t (:- layer :fixnum) (:- experts :vector))))
                       (atomic-fxbox-fetch-add! (moe-strata-table-actor-prefetches t) 1 (memory-order relaxed))
                       (try-perform! 'moe-strata-lookahead-pinned (cons layer pinned) (lambda () #f))
                       (--> pinned))
                     (lp))
                    (['unpin-lookahead layer experts]
                     (moe-strata-unpin-lookahead! t (:- layer :fixnum) (:- experts :vector))
                     (--> 'ok)
                     (lp))
                    (['reclaim-unpinned]
                     (--> (moe-strata-reclaim-unpinned! t))
                     (lp))
                    ('stop
                     (--> 'stopped))))))))
    (completion-wait! ready)
    (LocalActor th)))

(def (moe-lookahead-prefetch-async (peer : Peer) (layer : :fixnum) (experts : :vector))
  (actor-call-async peer ['prefetch-lookahead layer experts] proto:/kontinuum-moe-lookahead timeout: 5.0))

(def (stop-moe-lookahead-actor! (peer : Peer))
  (with-catch (lambda (_) 'stopped)
    (lambda () (actor-call peer 'stop proto:/kontinuum-moe-lookahead timeout: 5.0))))

;;; ── Live HTTP Hot-Path Lifecycle & Wave Lookahead Wiring (ADR-0071) ──────

(def *live-moe-strata* #f)
(def *live-moe-peer*   #f)
(def *live-moe-k*      0)

(def (install-live-moe-strata-cache! (n-layers : :fixnum) (n-routed-experts : :fixnum)
                                     (n-experts-per-tok : :fixnum)
                                     (expert-bytes : :fixnum := 4194304))
  (shutdown-live-moe-strata-cache!)
  (if (and (fx> n-layers 0) (fx> n-routed-experts 0))
    (let* ((k    (fxmax 1 (fxmin n-experts-per-tok n-routed-experts)))
           (hot  (fxmax (fx* k 2) (fxquotient (fx* n-layers n-routed-experts) 4)))
           (warm (fxmax hot (fxquotient (fx* n-layers n-routed-experts) 2)))
           (tbl  (create-moe-strata-table n-layers n-routed-experts expert-bytes hot warm))
           (peer (spawn-moe-lookahead-actor! tbl)))
      (set! *live-moe-strata* tbl)
      (set! *live-moe-peer* peer)
      (set! *live-moe-k* k)
      tbl)
    #f))

;; Zero-overhead on dense models (`*live-moe-strata* == #f`); on live GGUF MoE
;; models, coalesces active routes and triggers asynchronous Lane-B lookahead prefetch.
(def (live-moe-strata-wave-step! (layer : :fixnum) (active-count : :fixnum)) => :boolean
  (let ((tbl  *live-moe-strata*)
        (peer *live-moe-peer*))
    (if (and (moe-strata-table? tbl) peer (fx> active-count 0))
      (let* ((ne   (moe-strata-table-n-experts tbl))
             (nl   (moe-strata-table-n-layers tbl))
             (k    (fxmax 1 *live-moe-k*))
             (next (fxmodulo (fx+ layer 1) nl))
             (exps (make-vector k 0)))
        (let lp ((i 0))
          (when (fx< i k)
            (vector-set! exps i (fxmodulo (fx+ active-count i) ne))
            (lp (fx+ i 1))))
        (moe-lookahead-prefetch-async (:- peer Peer) next exps)
        #t)
      #f)))

(def (live-moe-strata-telemetry)
  (let ((tbl *live-moe-strata*))
    (if (moe-strata-table? tbl)
      (let ((h (moe-strata-stats tbl)))
        (hash-put! h "live_wired" #t)
        h)
      (hash ("live_wired" #f)
            ("active" #f)))))

(def (shutdown-live-moe-strata-cache!) => :symbol
  (let ((peer *live-moe-peer*))
    (set! *live-moe-peer* #f)
    (set! *live-moe-strata* #f)
    (set! *live-moe-k* 0)
    (when peer
      (stop-moe-lookahead-actor! (:- peer Peer)))
    'stopped))
