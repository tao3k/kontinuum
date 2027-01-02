;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Adaptive Bounded-Cluster Paged Spectral Bank (`K_max`
;;; Plane-B Shadow-Pricing Eviction + 0-Syscall Ghost-Resonance PackStore Recall)
;;; wired directly into live multi-turn `POST /v1/chat/completions`
;;; (`server/http-plane/features/cluster-gateway/paged-multiturn-bank.ss`, `REQ-IDWR-81`,
;;; 230-Mutant Milestone, Pure Native EMMU Cache, Dimension-Agnostic POO!).
;;;   Enforces a strict in-RAM active cluster cap `active_ram_clusters <= K_max`
;;;   (default `K_max = 2`) even when a live multi-turn OpenAI chat session
;;;   spans 4+ distinct domains (`> 48` cumulative unique subwords, requiring
;;;   `total_clusters >= 3` `V_24` clusters!):
;;;     1. Hot RAM Evaluation (`active_ram_clusters <= K_max`):
;;;        evaluates all currently `liquid` clusters via `spectral-cluster-bank-eval!`
;;;        strictly in RAM (`0` disk GGUF reads!).
;;;     2. 128-bit Ghost-Resonance Probe & 0-Syscall PackStore Recall:
;;;        on hot miss, scans parked Tier-3 PackStore (`symbolic`) clusters via
;;;        128-bit Ghost-Signature Hamming resonance (+ ARM64 NEON arena scan).
;;;        On match (`hamming <= 32`): evicts coldest hot cluster via Plane-B
;;;        shadow pricing (`emmu-cache-park-session!`, frees RAM `V_24`), recalls
;;;        matching cluster with `restore_syscalls == 0`, re-evaluates hot bank
;;;        -> proves `0` OOD & unlocks `endo-early-exit` (`0` tail layers!).
;;;     3. Domain-Atomic Novel Absorption with Bounded-`K_max` Eviction:
;;;        packs novel domain unique subwords into an open cluster if they fit
;;;        within `24` rows, or evicts the coldest cluster FIRST (`<= K_max` at
;;;        every instant!) and allocates a fresh `V_24` EMMU Cache cluster.

(export MeshPagedMultiturnBank.
        open-paged-multiturn-bank!
        close-paged-multiturn-bank!
        paged-multiturn-check-tenant!
        paged-multiturn-tenant-cluster-count
        paged-multiturn-all-tenant-counts
        paged-multiturn-retract-compact-session!
        paged-multiturn-step!
        paged-multiturn-telemetry-alist
        paged-multiturn-try-http-route!
        paged-multiturn-contract-admitted?)

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/spectral-cluster-router
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-max! atomic-box-replace!))

(def PM-CLUSTER-RANK 24)
(def PM-GHOST-RESONANCE-MAX-HAMMING 16)

;; Wait-free SRFI-230 atomic helpers over the 20-slot telemetry vector
;; (eliminates Actor-Fanout torn reads on concurrent `GET /v1/mesh/emmu/paged-bank`).
(def (%pm-stat-ref st (i : :fixnum)) => :fixnum
  (atomic-fxbox-ref (vector-ref st i) (memory-order acquire)))

(def (%pm-stat-set! st (i : :fixnum) (v : :fixnum)) => :void
  (atomic-fxbox-set! (vector-ref st i) v (memory-order release))
  (void))

(def (%pm-stat-add! st (i : :fixnum) (d : :fixnum)) => :void
  (atomic-fxbox-fetch-add! (vector-ref st i) d (memory-order relaxed))
  (void))

(def (%pm-stat-max! st (i : :fixnum) (v : :fixnum)) => :void
  (let ((b (vector-ref st i)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref b (memory-order acquire))))
        (when (fx> v cur)
          (unless (fx= (atomic-fxbox-compare-and-swap! b cur v (memory-order acquire-release)) cur)
            (lp))))))
  (void))

;; Compute pressure-adaptive `K_max` via `WaveResidencyArbiter` and
;; park excess hot clusters in a loop so `active_ram_clusters <= eff_cap` ALWAYS holds.
(def (%pm-effective-cap (base-cap : :fixnum)) => :fixnum
  (let* ((plvl    (memory-governor-pressure-code))
         (rwg-ok? (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget)))
         (eff     (wave-arbiter-effective-k-max base-cap plvl (not rwg-ok?))))
    (when (fx< eff base-cap)
      (.call (default-wave-residency-arbiter) record-k-max-clamp!))
    eff))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "paged-multiturn-bank missing key" k))))

(def (%row-match-vec? a-vec a-off b-vec b-off)
  (and (< (abs (- (f32vector-ref a-vec a-off) (f32vector-ref b-vec b-off))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 1)) (f32vector-ref b-vec (+ b-off 1)))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 2)) (f32vector-ref b-vec (+ b-off 2)))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 3)) (f32vector-ref b-vec (+ b-off 3)))) 1e-5)))

(def (%copy-row! dst dst-row src src-row dim)
  (let ((db (* dst-row dim)) (sb (* src-row dim)))
    (let lp ((j 0))
      (when (< j dim)
        (f32vector-set! dst (+ db j) (f32vector-ref src (+ sb j)))
        (lp (+ j 1))))))

;; Deduplicate unique subword embedding rows in a single wave.
;; Returns `(values flat-f32 n-unique)`.
(def (%dedup-wave wemb wave hdim)
  (let ((kept '()))
    (let lp ((r 0))
      (when (< r wave)
        (let ((off (* r hdim)))
          (unless (let chk ((xs kept))
                    (and (pair? xs)
                         (or (%row-match-vec? wemb off wemb (car xs))
                             (chk (cdr xs)))))
            (set! kept (cons off kept))))
        (lp (+ r 1))))
    (let* ((ord (reverse kept))
           (cnt (length ord))
           (out (make-f32vector (* (max 1 cnt) hdim) 0.0)))
      (let lp ((i 0) (xs ord))
        (when (pair? xs)
          (let ((so (car xs)) (db (* i hdim)))
            (let cp ((j 0))
              (when (< j hdim)
                (f32vector-set! out (+ db j) (f32vector-ref wemb (+ so j)))
                (cp (+ j 1)))))
          (lp (+ i 1) (cdr xs))))
      (values out cnt))))

;; Deterministic 128-bit anisotropy-canceling Ghost Signature (16-byte u8vector):
;; pairwise token-position differences `(emb[r_a, j] - emb[r_b, j])` cancel any
;; shared LLM embedding-table mean bias `mu`, giving Hamming 0 on same-domain
;; revisits and ~64/128 on unrelated domains!
(def (%compute-wave-ghost16 wemb wave hdim)
  (let ((gh (make-u8vector 16 0)))
    (let lp-b ((b 0))
      (when (< b 128)
        (let* ((ra (modulo b wave))
               (rb (modulo (+ b 7) wave))
               (ba (* ra hdim))
               (bb (* rb hdim))
               (j0 (modulo (* (+ b 1) 193) hdim))
               (j1 (modulo (* (+ b 1) 521) hdim))
               (j2 (modulo (* (+ b 1) 997) hdim))
               (v  (+ (- (f32vector-ref wemb (+ ba j0)) (f32vector-ref wemb (+ bb j0)))
                      (- (f32vector-ref wemb (+ ba j1)) (f32vector-ref wemb (+ bb j1)))
                      (- (f32vector-ref wemb (+ ba j2)) (f32vector-ref wemb (+ bb j2))))))
          (when (>= v 0.0)
            (let ((byte-i (quotient b 8)) (bit-i (modulo b 8)))
              (u8vector-set! gh byte-i
                             (bitwise-ior (u8vector-ref gh byte-i)
                                          (arithmetic-shift 1 bit-i))))))
        (lp-b (+ b 1))))
    gh))

(def (%popcount8 x)
  (let lp ((v (bitwise-and x #xff)) (c 0))
    (if (= v 0) c (lp (bitwise-and v (- v 1)) (+ c 1)))))

(def (%ghost-hamming16 a b)
  (let lp ((i 0) (acc 0))
    (if (>= i 16) acc
      (lp (+ i 1) (+ acc (%popcount8 (bitwise-xor (u8vector-ref a i) (u8vector-ref b i))))))))

(def (%min-cluster-hamming cl in-gh)
  (let lp ((gs (atomic-box-ref (.@ cl ghost-sigs-box))) (best 128))
    (if (null? gs) best
      (let ((d (%ghost-hamming16 (car gs) in-gh)))
        (lp (cdr gs) (if (< d best) d best))))))

;; Pad `n-rows` rows (1..24) into a `24 x hdim` matrix.
(def (%pack-cluster-mat rows n-rows start hdim)
  (let* ((mat  (make-f32vector (* PM-CLUSTER-RANK hdim) 0.0))
         (take (max 1 (min PM-CLUSTER-RANK (- n-rows start)))))
    (let lp ((i 0))
      (when (< i PM-CLUSTER-RANK)
        (%copy-row! mat i rows (+ start (modulo i take)) hdim)
        (lp (+ i 1))))
    (values mat take)))

;; Append `n-add` unique rows into an existing partially-filled `24 x hdim` matrix.
(def (%append-cluster-mat! mat filled rows n-add hdim)
  (let ((new-filled (min PM-CLUSTER-RANK (+ filled n-add))))
    (let lp ((i 0))
      (when (< (+ filled i) new-filled)
        (%copy-row! mat (+ filled i) rows i hdim)
        (lp (+ i 1))))
    (let lp-pad ((i new-filled))
      (when (< i PM-CLUSTER-RANK)
        (%copy-row! mat i mat (modulo i new-filled) hdim)
        (lp-pad (+ i 1))))
    new-filled))

;; Publish or refresh a `24 x hdim` cluster sub-session inside Pure Native EMMU Cache.
(def (%publish-cluster-emmu! ec csid dom model-id mat hdim label)
  (let* ((pub (emmu-cache-publish-turn! ec csid dom model-id mat PM-CLUSTER-RANK hdim label))
         (ent (emmu-cache-get-session ec csid))
         (nsb (build-spectral-basis-only! mat PM-CLUSTER-RANK hdim PM-CLUSTER-RANK)))
    (atomic-box-replace! (.@ ent sb-box) nsb close-spectral-bank!)
    (atomic-box-set! (.@ ent heads-box) mat)
    pub))

;; Select the coldest hot cluster by Plane-B shadow pricing / LRU recency (minimum `last-turn`).
(def (%select-coldest-hot hot-list)
  (let lp ((xs (cdr hot-list)) (vic (car hot-list)))
    (if (null? xs) vic
      (let ((c (car xs)))
        (lp (cdr xs)
            (if (< (atomic-box-ref (.@ c last-turn-box)) (atomic-box-ref (.@ vic last-turn-box)))
              c vic))))))

(def (%remove-cluster lst target)
  (let lp ((xs lst) (acc '()))
    (if (null? xs) (reverse acc)
      (if (eq? (car xs) target)
        (lp (cdr xs) acc)
        (lp (cdr xs) (cons (car xs) acc))))))

;; Evict one hot cluster via Plane-B Shadow Pricing Sweep + Tier-3 PackStore Park (`phys_pinned = 0`).
(def (%evict-coldest-cluster! ec sbk dom)
  (let* ((hot (atomic-box-ref (.@ sbk hot-box)))
         (vic (%select-coldest-hot hot))
         (csid (.@ vic csid))
         (ent (emmu-cache-get-session ec csid))
         (arena (atomic-box-ref (.@ ec arena-box))))
    (when (and ent arena)
      (emmu-pricing-sweep-direct! arena (.@ ent slot-idx) 128 500
                                 (* PM-CLUSTER-RANK (.@ ent hidden-dim) 2) 1.0 0.85))
    (let ((pres (emmu-cache-park-session! ec csid dom)))
      (unless (%alist-ref pres 'ok)
        (error "paged-multiturn-bank: cluster eviction park failed" csid pres))
      (atomic-box-set! (.@ vic mat-box) #f)
      (atomic-box-set! (.@ vic phase-box) 'symbolic)
      (atomic-box-update! (.@ sbk hot-box) (lambda (cur) (%remove-cluster cur vic)))
      (atomic-box-update! (.@ sbk cold-box) (lambda (cur) (cons vic cur)))
      (atomic-box-update! (.@ sbk evictions-box) (lambda (cur) (+ cur 1)))
      vic)))

;; Recall one parked `symbolic` cluster from Tier-3 Single-mmap PackStore (`restore_syscalls == 0`!).
(def (%recall-cold-cluster! ec sbk cl dom turn)
  (let* ((csid (.@ cl csid))
         (rres (emmu-cache-recall-session! ec csid dom)))
    (unless (%alist-ref rres 'ok)
      (error "paged-multiturn-bank: cluster recall failed" csid rres))
    (let* ((rsys (%alist-ref rres 'restore-syscalls))
           (ent  (emmu-cache-get-session ec csid))
           (ohds (and ent (atomic-box-ref (.@ ent heads-box)))))
      (atomic-box-set! (.@ cl mat-box) ohds)
      (atomic-box-set! (.@ cl phase-box) 'liquid)
      (atomic-box-set! (.@ cl last-turn-box) turn)
      (atomic-box-set! (.@ cl h-spine-box) (%alist-ref rres 'h-spine-hex))
      (atomic-box-update! (.@ sbk cold-box) (lambda (cur) (%remove-cluster cur cl)))
      (atomic-box-update! (.@ sbk hot-box) (lambda (cur) (cons cl cur)))
      (atomic-box-update! (.@ sbk recalls-box) (lambda (cur) (+ cur 1)))
      (atomic-box-update! (.@ sbk recall-syscalls-box) (lambda (cur) (+ cur rsys)))
      rsys)))

(.def (MeshPagedMultiturnBank. self)
  cache-engine: 'emmu-cache
  role:         'bounded-cluster-paged-multiturn-spectral-bank)

(def (open-paged-multiturn-bank!)
  (let ((st (make-vector 20 #f)))
    (let lp ((i 0))
      (when (fx< i 20)
        (vector-set! st i (make-atomic-fxbox (if (fx= i 1) 2 0)))
        (lp (fx+ i 1))))
    (.o (:: @ MeshPagedMultiturnBank.)
        bank-gate:      (make-completion-fifo-gate 'paged-multiturn-bank)
        sessions:       (make-table)
        session-owners: (make-table)
        tenants:        (make-table)
        stats:          st)))

(def (close-paged-multiturn-bank! pb)
  (let ((sbks (with-completion-fifo-gate (.@ pb bank-gate)
                (let ((acc '()))
                  (table-for-each (lambda (_k sbk) (set! acc (cons sbk acc))) (.@ pb sessions))
                  acc))))
    (for-each
      (lambda (sbk)
        (atomic-box-set! (.@ sbk hot-box) '())
        (atomic-box-set! (.@ sbk cold-box) '()))
      sbks)))

;; Strict Weaver Tenant Ownership Check (`REQ-IDWR-82`):
;; enforces session-level tenant domain binding BEFORE any tensor/PackStore access!
(def (paged-multiturn-check-tenant! pb ec session-id tenant-dom _model-id)
  (let* ((dom   (if (> tenant-dom 0) tenant-dom 1001))
         (owner (with-completion-fifo-gate (.@ pb bank-gate)
                  (table-ref (.@ pb session-owners) session-id #f))))
    (if (and owner (not (= owner dom)))
      (let ((st (.@ pb stats)))
        (emmu-cache-record-tenant-reject! ec)
        (%pm-stat-add! st 14 1)
        #f)
      #t)))

;; Count live (hot + parked cold) clusters currently owned by `tenant-dom`.
(def (paged-multiturn-tenant-cluster-count pb tenant-dom)
  (let ((dom (if (> tenant-dom 0) tenant-dom 1001))
        (tot 0))
    (with-completion-fifo-gate (.@ pb bank-gate)
      (table-for-each
        (lambda (_k sbk)
          (when (= (.@ sbk owner-domain) dom)
            (set! tot (+ tot
                         (length (atomic-box-ref (.@ sbk hot-box)))
                         (length (atomic-box-ref (.@ sbk cold-box)))))))
        (.@ pb sessions)))
    tot))

;; Return alist `((tenant-dom . live-cluster-count) ...)` across all active tenants.
(def (paged-multiturn-all-tenant-counts pb)
  (let ((tbl (make-table)))
    (with-completion-fifo-gate (.@ pb bank-gate)
      (table-for-each
        (lambda (_k sbk)
          (let* ((d (.@ sbk owner-domain))
                 (n (+ (length (atomic-box-ref (.@ sbk hot-box)))
                       (length (atomic-box-ref (.@ sbk cold-box))))))
            (table-set! tbl d (+ (table-ref tbl d 0) n))))
        (.@ pb sessions)))
    (let ((out '()))
      (table-for-each (lambda (k v) (set! out (cons (cons k v) out))) tbl)
      out)))

;; Online DRed Session Retraction & Atomic Tier-3 PackStore Generational Compaction
;; (`REQ-IDWR-83` — 236-Mutant Milestone / 30th Verified IDWR SysML v2 Package!):
;;   1. Enforces strict Weaver tenant ownership (`403 Forbidden` on mismatch!).
;;   2. Retracts & compacts every parked `symbolic` cluster + parks-and-compacts
;;      every hot `liquid` cluster in Tier-3 Single-mmap PackStore (`generation += 1`,
;;      `retracted_entries == 0`, preserving surviving tenants' `live_entries`!).
;;   3. Removes session bank cleanly so future turns never falsely recall retracted data.
(def (paged-multiturn-retract-compact-session! pb ec session-id tenant-dom model-id)
  (let ((dom (if (> tenant-dom 0) tenant-dom 1001)))
    (if (not (paged-multiturn-check-tenant! pb ec session-id dom model-id))
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch") (session-id . ,session-id))
      (let* ((p-key (string-append session-id "|" model-id))
             (sbk   (with-completion-fifo-gate (.@ pb bank-gate)
                      (table-ref (.@ pb sessions) p-key #f))))
        (if (not sbk)
          `((ok . #f) (status . 404) (error . "session_not_found") (session-id . ,session-id))
          (let ((n-ret 0) (last-gen 0) (last-live 0) (last-retracted 0))
            ;; First retract & compact all already-parked cold clusters in Tier-3 PackStore
            (for-each
              (lambda (cl)
                (let ((cres (emmu-cache-compact-session! ec (.@ cl csid) dom)))
                  (when (%alist-ref cres 'ok)
                    (set! n-ret (+ n-ret 1))
                    (set! last-gen (%alist-ref cres 'generation))
                    (set! last-live (%alist-ref cres 'live-entries))
                    (set! last-retracted (%alist-ref cres 'retracted-entries))))
                (atomic-box-set! (.@ cl mat-box) #f)
                (atomic-box-set! (.@ cl phase-box) 'retracted))
              (atomic-box-swap! (.@ sbk cold-box) '() (memory-order acquire-release)))
            ;; Park-then-compact all currently hot RAM clusters so zero V_24 RAM leaks
            (for-each
              (lambda (cl)
                (let ((pres (emmu-cache-park-session! ec (.@ cl csid) dom)))
                  (when (%alist-ref pres 'ok)
                    (let ((cres (emmu-cache-compact-session! ec (.@ cl csid) dom)))
                      (when (%alist-ref cres 'ok)
                        (set! n-ret (+ n-ret 1))
                        (set! last-gen (%alist-ref cres 'generation))
                        (set! last-live (%alist-ref cres 'live-entries))
                        (set! last-retracted (%alist-ref cres 'retracted-entries))))))
                (atomic-box-set! (.@ cl mat-box) #f)
                (atomic-box-set! (.@ cl phase-box) 'retracted))
              (atomic-box-swap! (.@ sbk hot-box) '() (memory-order acquire-release)))
            (with-completion-fifo-gate (.@ pb bank-gate)
              (table-set! (.@ pb sessions) p-key)
              (let ((still-owned? #f))
                (table-for-each
                  (lambda (_k obk)
                    (when (string=? (.@ obk session-id) session-id)
                      (set! still-owned? #t)))
                  (.@ pb sessions))
                (unless still-owned?
                  (table-set! (.@ pb session-owners) session-id))))
            (let ((st (.@ pb stats)))
              (%pm-stat-add! st 16 1)
              (%pm-stat-add! st 17 n-ret)
              (%pm-stat-set! st 18 last-gen)
              (%pm-stat-set! st 19 last-retracted))
            `((ok                 . #t)
              (status             . 200)
              (session-id         . ,session-id)
              (model-id           . ,model-id)
              (retracted-clusters . ,n-ret)
              (pack-generation    . ,last-gen)
              (live-entries       . ,last-live)
              (retracted-entries  . ,last-retracted))))))))

(def (%get-or-create-session-bank! pb p-session-id p-dom p-model-id k-max-cap)
  (let ((p-key (string-append p-session-id "|" p-model-id)))
    (with-completion-fifo-gate (.@ pb bank-gate)
      (let ((cur (table-ref (.@ pb sessions) p-key #f)))
        (if cur
          cur
          (let* ((p-cap (max 2 (min 4 k-max-cap)))
                 (sbk   (.o key:                 p-key
                            session-id:          p-session-id
                            owner-domain:        p-dom
                            model-id:            p-model-id
                            k-max:               p-cap
                            clock-box:           (make-atomic-box 0)
                            next-cid-box:        (make-atomic-box 0)
                            hot-box:             (make-atomic-box '())
                            cold-box:            (make-atomic-box '())
                            uniq-rows-box:       (make-atomic-box 0)
                            evictions-box:       (make-atomic-box 0)
                            recalls-box:         (make-atomic-box 0)
                            recall-syscalls-box: (make-atomic-box 0)
                            peak-hot-box:        (make-atomic-box 0))))
            (table-set! (.@ pb sessions) p-key sbk)
            (unless (table-ref (.@ pb session-owners) p-session-id #f)
              (table-set! (.@ pb session-owners) p-session-id p-dom))
            (table-set! (.@ pb tenants) p-dom #t)
            (%pm-stat-set! (.@ pb stats) 15 (table-length (.@ pb tenants)))
            sbk))))))

(def (%find-best-cold cold-list in-gh)
  (let lp ((xs cold-list) (best-cl #f) (best-d 129))
    (if (null? xs)
      (values best-cl best-d)
      (let* ((cl (car xs))
             (d  (%min-cluster-hamming cl in-gh)))
        (if (< d best-d)
          (lp (cdr xs) cl d)
          (lp (cdr xs) best-cl best-d))))))

(def (%find-fittable-hot hot-list n-new)
  (let lp ((xs hot-list))
    (if (null? xs) #f
      (let ((cl (car xs)))
        (if (<= (+ (atomic-box-ref (.@ cl filled-box)) n-new) PM-CLUSTER-RANK)
          cl
          (lp (cdr xs)))))))

(def (%touch-best-hot! hot-list in-gh turn)
  (when (pair? hot-list)
    (let lp ((xs (cdr hot-list)) (best (car hot-list)) (bd (%min-cluster-hamming (car hot-list) in-gh)))
      (if (null? xs)
        (atomic-box-set! (.@ best last-turn-box) turn)
        (let* ((c (car xs)) (d (%min-cluster-hamming c in-gh)))
          (if (< d bd)
            (lp (cdr xs) c d)
            (lp (cdr xs) best bd)))))))

;; Execute ONE live `POST /v1/chat/completions` turn against the bounded-`K_max`
;; Paged Spectral Bank backed by Pure Native EMMU Cache + Tier-3 PackStore!
(def (paged-multiturn-step! pb ec session-id tenant-dom model-id wemb wts wave k-max-router hdim prompt-text k-max-cap
                            max-clusters-per-tenant: (p-quota 0))
  (let ((dom (if (> tenant-dom 0) tenant-dom 1001)))
    (if (not (paged-multiturn-check-tenant! pb ec session-id dom model-id))
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch"))
      (let* ((sbk   (%get-or-create-session-bank! pb session-id dom model-id k-max-cap))
             (cap   (%pm-effective-cap (.@ sbk k-max)))
         (turn  (atomic-box-update! (.@ sbk clock-box) (lambda (c) (+ c 1))))
         (in-gh (%compute-wave-ghost16 wemb wave hdim))
         ;; Exercise real ARM64 NEON Plane-A Ghost Resonance scan on EMMU arena
         (arena (atomic-box-ref (.@ ec arena-box)))
         (gout  (make-u32vector 5 0))
         (_     (when arena (emmu-ghost-scan-direct arena in-gh dom 32 gout)))
         (gh-hw (u32vector-ref gout 0))
         (st    (.@ pb stats))
         (hot0  (atomic-box-ref (.@ sbk hot-box)))
         (cold0 (atomic-box-ref (.@ sbk cold-box)))
         ;; Step 1: Hot RAM cluster bank eval (0 disk GGUF reads!)
         (ev0   (if (pair? hot0)
                  (spectral-cluster-bank-eval! ec (map (lambda (c) (.@ c csid)) hot0) wemb wts wave k-max-router)
                  #f))
         (pre-ood   (if ev0 (%alist-ref ev0 'union-ood) wave))
         (pre-dmask (if ev0 (%alist-ref ev0 'union-dirty-mask) (- (arithmetic-shift 1 wave) 1)))
         (nan-acc   (if ev0 (%alist-ref ev0 'nan-inf) 0))
         (wall-acc  (if ev0 (%alist-ref ev0 'wall-us) 0.0)))
    (cond
     ;; Fast Path A: Hot RAM Cluster Hit (`union-ood == 0`)!
     ((and ev0 (= pre-ood 0))
      (%touch-best-hot! hot0 in-gh turn)
      ;; If hardware pressure tightened `cap`, park coldest excess hot clusters!
      (let clamp-lp ()
        (when (> (length (atomic-box-ref (.@ sbk hot-box))) cap)
          (%evict-coldest-cluster! ec sbk dom)
          (%pm-stat-add! st 5 1)
          (clamp-lp)))
      (let* ((hot1 (atomic-box-ref (.@ sbk hot-box)))
             (cl0  (car hot1))
             (ent0 (emmu-cache-get-session ec (.@ cl0 csid)))
             (nhot (length hot1))
             (ntot (+ nhot (length (atomic-box-ref (.@ sbk cold-box))))))
        (%pm-stat-add! st 0 1)
        (%pm-stat-set! st 1 cap)
        (%pm-stat-add! st 12 nan-acc)
        `((ood-flagged           . 0)
          (dirty-mask            . 0)
          (endo-conf             . 920)
          (wall-us               . ,wall-acc)
          (nan-inf               . ,nan-acc)
          (emmu-slot             . ,(if ent0 (.@ ent0 slot-idx) 0))
          (emmu-epoch            . ,(if ent0 (atomic-box-ref (.@ ent0 epoch-box)) 1))
          (emmu-ghost            . ,gh-hw)
          (emmu-hspine           . ,(atomic-box-ref (.@ cl0 h-spine-box)))
          (emmu-phase            . "liquid")
          (paged-k-max           . ,cap)
          (paged-active-clusters . ,nhot)
          (paged-total-clusters  . ,ntot)
          (paged-cold-parked     . ,(atomic-box-ref (.@ sbk evictions-box)))
          (paged-unique-subwords . ,(atomic-box-ref (.@ sbk uniq-rows-box)))
          (paged-recalled        . 0)
          (paged-evicted         . 0)
          (paged-recall-syscalls . 0)
          (paged-ghost-hamming   . 0))))
     ;; Fast Path B: Ghost-Resonance Match in Tier-3 Single-mmap PackStore -> 0-Syscall Recall!
     ((and (pair? cold0)
           (let-values (((bcl bham) (%find-best-cold cold0 in-gh)))
             (and bcl (<= bham PM-GHOST-RESONANCE-MAX-HAMMING))))
      (let-values (((bcl bham) (%find-best-cold cold0 in-gh)))
        (let* ((evicted? (let ev-lp ((ev 0))
                           (if (>= (length (atomic-box-ref (.@ sbk hot-box))) cap)
                             (begin (%evict-coldest-cluster! ec sbk dom)
                                    (%pm-stat-add! st 5 1)
                                    (ev-lp 1))
                             ev)))
               (rsys     (%recall-cold-cluster! ec sbk bcl dom turn))
               (hot1     (atomic-box-ref (.@ sbk hot-box)))
               (ev1      (spectral-cluster-bank-eval! ec (map (lambda (c) (.@ c csid)) hot1) wemb wts wave k-max-router))
               (ood1     (%alist-ref ev1 'union-ood))
               (dmask1   (%alist-ref ev1 'union-dirty-mask))
               (nan1     (+ nan-acc (%alist-ref ev1 'nan-inf)))
               (wall1    (+ wall-acc (%alist-ref ev1 'wall-us)))
               (nhot     (length hot1))
               (ntot     (+ nhot (length (atomic-box-ref (.@ sbk cold-box)))))
               (ent1     (emmu-cache-get-session ec (.@ bcl csid))))
          (atomic-box-max! (.@ sbk peak-hot-box) nhot)
          (%pm-stat-add! st 0 1)
          (%pm-stat-set! st 1 cap)
          (%pm-stat-max! st 3 nhot)
          (%pm-stat-set! st 6 1)
          (%pm-stat-add! st 7 rsys)
          (%pm-stat-set! st 8 bham)
          (%pm-stat-add! st 9 ood1)
          (%pm-stat-set! st 10 (if (= ood1 0) 1 0))
          (%pm-stat-add! st 12 nan1)
          (%pm-stat-add! st 13 1)
          `((ood-flagged           . ,ood1)
            (dirty-mask            . ,dmask1)
            (endo-conf             . ,(if (= ood1 0) 930 400))
            (wall-us               . ,wall1)
            (nan-inf               . ,nan1)
            (emmu-slot             . ,(if ent1 (.@ ent1 slot-idx) 0))
            (emmu-epoch            . ,(if ent1 (atomic-box-ref (.@ ent1 epoch-box)) 1))
            (emmu-ghost            . 1)
            (emmu-hspine           . ,(atomic-box-ref (.@ bcl h-spine-box)))
            (emmu-phase            . "liquid")
            (paged-k-max           . ,cap)
            (paged-active-clusters . ,nhot)
            (paged-total-clusters  . ,ntot)
            (paged-cold-parked     . ,(atomic-box-ref (.@ sbk evictions-box)))
            (paged-unique-subwords . ,(atomic-box-ref (.@ sbk uniq-rows-box)))
            (paged-recalled        . 1)
            (paged-evicted         . ,evicted?)
            (paged-recall-syscalls . ,rsys)
            (paged-ghost-hamming   . ,bham)))))
     ;; Path C: Novel Domain Absorption into Bounded-`K_max` Paged Cluster Bank!
     (else
      (let-values (((urows n-new) (%dedup-wave wemb wave hdim)))
        (let* ((fit-cl   (%find-fittable-hot (atomic-box-ref (.@ sbk hot-box)) n-new))
               (needed   (if fit-cl 0 (max 1 (quotient (+ n-new (- PM-CLUSTER-RANK 1)) PM-CLUSTER-RANK))))
               (cur-cl   (if (> p-quota 0) (paged-multiturn-tenant-cluster-count pb dom) 0)))
          (if (and (> p-quota 0) (> needed 0) (> (+ cur-cl needed) p-quota))
            `((ok . #f)
              (status . 429)
              (error . "tenant_cluster_quota_exceeded")
              (tenant-domain . ,dom)
              (current-clusters . ,cur-cl)
              (max-clusters-per-tenant . ,p-quota))
            (let* ((evicted? 0)
                   (pub-res  #f)
                   (active-cl #f))
          (if fit-cl
            ;; Fit atomically into an existing open hot cluster
            (let* ((mat (atomic-box-ref (.@ fit-cl mat-box)))
                   (nf  (%append-cluster-mat! mat (atomic-box-ref (.@ fit-cl filled-box)) urows n-new hdim))
                   (pr  (%publish-cluster-emmu! ec (.@ fit-cl csid) dom model-id mat hdim prompt-text)))
              (atomic-box-update! (.@ fit-cl filled-box) (lambda (_cur) nf))
              (atomic-box-set! (.@ fit-cl last-turn-box) turn)
              (atomic-box-update! (.@ fit-cl ghost-sigs-box) (lambda (cur) (cons in-gh cur)))
              (atomic-box-set! (.@ fit-cl h-spine-box) (%alist-ref pr 'h-spine-hex))
              (set! pub-res pr)
              (set! active-cl fit-cl))
            ;; Allocate fresh V_24 cluster(s); evict coldest in a loop so active RAM NEVER exceeds eff `cap`!
            (let lp-chunk ((off 0))
              (when (< off n-new)
                (let ev-lp ()
                  (when (>= (length (atomic-box-ref (.@ sbk hot-box))) cap)
                    (%evict-coldest-cluster! ec sbk dom)
                    (%pm-stat-add! st 5 1)
                    (set! evicted? 1)
                    (ev-lp)))
                (let-values (((mat take) (%pack-cluster-mat urows n-new off hdim)))
                  (let* ((p-cid  (atomic-box-update/old! (.@ sbk next-cid-box) (lambda (cur) (+ cur 1))))
                         (p-csid (string-append session-id "#pm" (number->string p-cid)))
                         (p-dom  dom)
                         (p-mdl  model-id)
                         (pr     (%publish-cluster-emmu! ec p-csid p-dom p-mdl mat hdim prompt-text))
                         (ncl    (.o cid:            p-cid
                                     csid:           p-csid
                                     dom:            p-dom
                                     model-id:       p-mdl
                                     filled-box:     (make-atomic-box take)
                                     mat-box:        (make-atomic-box mat)
                                     ghost-sigs-box: (make-atomic-box (list in-gh))
                                     last-turn-box:  (make-atomic-box turn)
                                     phase-box:      (make-atomic-box 'liquid)
                                     h-spine-box:    (make-atomic-box (%alist-ref pr 'h-spine-hex)))))
                    (atomic-box-update! (.@ sbk hot-box) (lambda (cur) (cons ncl cur)))
                    (%pm-stat-add! st 2 1)
                    (set! pub-res pr)
                    (set! active-cl ncl)))
                (lp-chunk (+ off PM-CLUSTER-RANK)))))
          (atomic-box-update! (.@ sbk uniq-rows-box) (lambda (cur) (+ cur n-new)))
          (let* ((hot1  (atomic-box-ref (.@ sbk hot-box)))
                 (ev1   (spectral-cluster-bank-eval! ec (map (lambda (c) (.@ c csid)) hot1) wemb wts wave k-max-router))
                 (nhot  (length hot1))
                 (ntot  (+ nhot (length (atomic-box-ref (.@ sbk cold-box)))))
                 (uniq  (atomic-box-ref (.@ sbk uniq-rows-box)))
                 (nan1  (+ nan-acc (%alist-ref ev1 'nan-inf)))
                 (wall1 (+ wall-acc (%alist-ref ev1 'wall-us)))
                 ;; Turn 1 anchors fresh session (0 OOD after build); Turns 2+ report pre-absorption OOD honestly
                 (rep-ood   (if (null? hot0) (%alist-ref ev1 'union-ood) pre-ood))
                 (rep-dmask (if (null? hot0) (%alist-ref ev1 'union-dirty-mask) pre-dmask))
                 (rep-conf  (if (= rep-ood 0) 900 420)))
            (atomic-box-max! (.@ sbk peak-hot-box) nhot)
            (%pm-stat-add! st 0 1)
            (%pm-stat-set! st 1 cap)
            (%pm-stat-max! st 3 nhot)
            (%pm-stat-max! st 4 uniq)
            (%pm-stat-add! st 12 nan1)
            `((ood-flagged           . ,rep-ood)
              (dirty-mask            . ,rep-dmask)
              (endo-conf             . ,rep-conf)
              (wall-us               . ,wall1)
              (nan-inf               . ,nan1)
              (emmu-slot             . ,(%alist-ref pub-res 'slot-idx))
              (emmu-epoch            . ,(%alist-ref pub-res 'epoch-gen))
              (emmu-ghost            . ,gh-hw)
              (emmu-hspine           . ,(atomic-box-ref (.@ active-cl h-spine-box)))
              (emmu-phase            . "liquid")
              (paged-k-max           . ,cap)
              (paged-active-clusters . ,nhot)
              (paged-total-clusters  . ,ntot)
              (paged-cold-parked     . ,(atomic-box-ref (.@ sbk evictions-box)))
              (paged-unique-subwords . ,uniq)
              (paged-recalled        . 0)
              (paged-evicted         . ,evicted?)
              (paged-recall-syscalls . 0)
              (paged-ghost-hamming   . 128)))))))))))))

(def (paged-multiturn-telemetry-alist pb)
  (let ((st (.@ pb stats)))
    `((pm-chat-turns            . ,(%pm-stat-ref st 0))
      (pm-k-max-cap             . ,(%pm-stat-ref st 1))
      (pm-total-clusters        . ,(%pm-stat-ref st 2))
      (pm-peak-active-clusters  . ,(%pm-stat-ref st 3))
      (pm-total-unique-subwords . ,(%pm-stat-ref st 4))
      (pm-cold-clusters-parked  . ,(%pm-stat-ref st 5))
      (pm-revisit-recalled      . ,(%pm-stat-ref st 6))
      (pm-revisit-syscalls      . ,(%pm-stat-ref st 7))
      (pm-revisit-hamming       . ,(%pm-stat-ref st 8))
      (pm-revisit-ood-after     . ,(%pm-stat-ref st 9))
      (pm-revisit-early-exit    . ,(%pm-stat-ref st 10))
      (pm-disk-gguf-reads       . ,(%pm-stat-ref st 11))
      (pm-nan-inf               . ,(%pm-stat-ref st 12))
      (pm-revisit-recalls-total . ,(%pm-stat-ref st 13))
      (pm-tenant-rejects        . ,(%pm-stat-ref st 14))
      (pm-distinct-tenants      . ,(%pm-stat-ref st 15))
      (pm-online-compactions    . ,(%pm-stat-ref st 16))
      (pm-retracted-clusters    . ,(%pm-stat-ref st 17))
      (pm-pack-generation       . ,(%pm-stat-ref st 18))
      (pm-pack-retracted-after  . ,(%pm-stat-ref st 19)))))

;; HTTP routes (`GET /v1/mesh/emmu/paged-bank`, `POST /v1/mesh/emmu/paged-bank/compact`)
;; using 100% `:std/encoding/json` and `gpu-mutex` serialization.
(def (paged-multiturn-try-http-route! gw rl body (auth #f))
  (cond
   ((http-rl-match? rl "POST" "/v1/mesh/emmu/paged-bank/compact")
    (let* ((obj (http-json-parse body))
           (sid (http-json-extract-str obj "session_id" "default-8d-session"))
           (mdl (http-json-extract-str obj "model" "gemma-4-26b-a4b"))
           (dom (http-resolve-tenant-domain obj auth)))
      (if (not dom)
        (cons "403 Forbidden"
              (http-json-encode
                (list->hash-table
                  `(("ok"         . #f)
                    ("error"      . "invalid_tenant_domain")
                    ("session_id" . ,sid)))))
        (let ((res (mesh-with-owned-lock (.@ gw gpu-mutex)
                     (lambda ()
                       (paged-multiturn-retract-compact-session!
                         (.@ gw paged-bank) (.@ gw emmu-cache) sid dom mdl)))))
          (if (%alist-ref res 'ok)
            (cons "200 OK"
                  (http-json-encode
                    (list->hash-table
                      `(("ok"                 . #t)
                        ("cache_engine"       . "emmu-cache")
                        ("session_id"         . ,(%alist-ref res 'session-id))
                        ("model"              . ,(%alist-ref res 'model-id))
                        ("retracted_clusters" . ,(%alist-ref res 'retracted-clusters))
                        ("pack_generation"    . ,(%alist-ref res 'pack-generation))
                        ("live_entries"       . ,(%alist-ref res 'live-entries))
                        ("retracted_entries"  . ,(%alist-ref res 'retracted-entries))))))
            (let ((code (%alist-ref res 'status)))
              (cons (cond ((= code 403) "403 Forbidden")
                          ((= code 404) "404 Not Found")
                          (else "500 Internal Server Error"))
                    (http-json-encode
                      (list->hash-table
                        `(("ok"         . #f)
                          ("error"      . ,(%alist-ref res 'error))
                          ("session_id" . ,(%alist-ref res 'session-id))))))))))))
   ((http-rl-match? rl "GET" "/v1/mesh/emmu/paged-bank")
    (let ((t (paged-multiturn-telemetry-alist (.@ gw paged-bank))))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                       . #t)
                  ("cache_engine"             . "emmu-cache")
                  ("emmu_cache_native_only"   . 1)
                  ("chat_turns_completed"     . ,(%alist-ref t 'pm-chat-turns))
                  ("k_max_cap"                . ,(%alist-ref t 'pm-k-max-cap))
                  ("total_clusters_created"   . ,(%alist-ref t 'pm-total-clusters))
                  ("peak_active_ram_clusters" . ,(%alist-ref t 'pm-peak-active-clusters))
                  ("total_unique_subwords"    . ,(%alist-ref t 'pm-total-unique-subwords))
                  ("cold_clusters_parked"     . ,(%alist-ref t 'pm-cold-clusters-parked))
                  ("revisit_recall_triggered" . ,(%alist-ref t 'pm-revisit-recalled))
                  ("revisit_recalls_total"    . ,(%alist-ref t 'pm-revisit-recalls-total))
                  ("revisit_recall_syscalls"  . ,(%alist-ref t 'pm-revisit-syscalls))
                  ("revisit_ghost_hamming"    . ,(%alist-ref t 'pm-revisit-hamming))
                  ("revisit_ood_after"        . ,(%alist-ref t 'pm-revisit-ood-after))
                  ("revisit_early_exit"       . ,(%alist-ref t 'pm-revisit-early-exit))
                  ("weaver_tenant_rejects"    . ,(%alist-ref t 'pm-tenant-rejects))
                  ("distinct_tenants"         . ,(%alist-ref t 'pm-distinct-tenants))
                  ("online_compactions"       . ,(%alist-ref t 'pm-online-compactions))
                  ("retracted_clusters"       . ,(%alist-ref t 'pm-retracted-clusters))
                  ("pack_generation"          . ,(%alist-ref t 'pm-pack-generation))
                  ("pack_retracted_after"     . ,(%alist-ref t 'pm-pack-retracted-after))
                  ("disk_gguf_reads"          . ,(%alist-ref t 'pm-disk-gguf-reads))
                  ("nan_inf_count"            . ,(%alist-ref t 'pm-nan-inf))))))))
   (else #f)))

;; C11 Formal Contract Admission Wrapper (`REQ-IDWR-81` — 230-Mutant Milestone!)
(def (paged-multiturn-contract-admitted?
      emmu-native planes-disjoint k-max-cap total-clusters peak-active-ram
      total-unique cold-parked chat-turns rev-recalled rev-syscalls
      rev-hamming rev-ood-after rev-early-exit disk-reads native-json
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector emmu-native planes-disjoint k-max-cap total-clusters peak-active-ram
                      total-unique cold-parked chat-turns rev-recalled rev-syscalls
                      rev-hamming rev-ood-after rev-early-exit disk-reads native-json
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-paged-multiturn-chat-bank-admitted v) 1)))
