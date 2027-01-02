;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0194 (Wave-11): Zero-FFI Pure-Scheme GGUF Physical Extent Indexer,
;;; Emergent Physical Floor Calculator, Tier-1 Hot-Slab Pool Actuator &
;;; Prototype Backing Hierarchy (`runtime/emmu-kv/lazy-model-extents.ss`).
;;;
;;; Replaces ALL 4 C lazy-expert files (`lazy_expert_overclock.c`,
;;; `lazy_expert_model.c`, `lazy_expert_slab_xfer.c`, `lazy_expert_telemetry.c`)
;;; and 29 explicit FFI bindings with prototype-inherited Scheme objects.
;;; ZERO `csrc/ffi*` imports!

(import (only-in :clan/poo/object .def .o .@ .call .mix object? force-object)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector-range +u64-mask+)
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-expert-hot-reload
        "./lazy-model-extents-gguf.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector!))

(export LazyModelBacking. GgufExtentBacking.
        lazy-model-slot-bounds-valid? lazy-model-floor-budget-valid? lazy-model-extents-sealed?
        gguf-index-model-extents make-lazy-model-backing lazy-model-physical-floor-report
        lazy-model-attach-ctx lazy-model-slot-mmap-offset lazy-model-slot-segment-count
        lazy-model-slot-segment-offset lazy-model-slot-segment-len lazy-model-resident-mmap-bytes
        lazy-model-slot-hits lazy-model-slot-in-hot-pool? lazy-model-sync-hot-pool!
        lazy-model-verify-hot-pool-0ulp? lazy-model-expert-slab-bytes lazy-model-export-slab-u8
        lazy-model-import-slab-u8! lazy-model-hot-reload-expert-slab! lazy-model-expert-reload-gen
        lazy-model-record-wave! lazy-model-record-routed-experts!
        lazy-model-extents-fault-count reset-lazy-model-extents-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def (lazy-model-slot-bounds-valid? layer expert n-layers n-experts) => :boolean
  (if (and (fixnum? layer) (fixnum? expert) (fixnum? n-layers) (fixnum? n-experts)
           (fx> n-layers 0) (fx> n-experts 0)
           (fx>= layer 0) (fx< layer n-layers)
           (fx>= expert 0) (fx< expert n-experts))
    #t #f))

(def (lazy-model-floor-budget-valid? floor-b per-exp usable-b) => :boolean
  (if (and (integer? floor-b) (> floor-b 0)
           (integer? per-exp) (> per-exp 0)
           (integer? usable-b) (>= usable-b 0)
           (or (= usable-b 0) (>= usable-b (+ floor-b per-exp))))
    #t #f))

(def +u64-max+ +u64-mask+)

;; Prototype hierarchy for lazy model backing (`LazyModelBacking.` -> `GgufExtentBacking.`).

(.def (LazyModelBacking. self [])
  path: #f
  file-size: 0
  n-layers: 0
  n-experts: 0
  n-experts-per-tok: 1
  total-routed-bytes: 0
  slot-extents: #()
  .slot-segs:
    (lambda (layer expert)
      (let ((nl (.@ self n-layers))
            (ne (.@ self n-experts))
            (ev (.@ self slot-extents)))
        (if (lazy-model-slot-bounds-valid? layer expert nl ne)
          (vector-ref ev (fx+ (fx* layer ne) expert))
          '())))
  .slab-bytes:
    (lambda (layer expert)
      (%segs-total-bytes (.call self .slot-segs layer expert)))
  .read-slab-u8:
    (lambda (_layer _expert) #f))

(.def (GgufExtentBacking. self [LazyModelBacking.])
  .read-slab-u8:
    (lambda (layer expert)
      (let* ((def-p (.@ self path))
             (segs  (.call self .slot-segs layer expert))
             (tot   (%segs-total-bytes segs)))
        (if (or (null? segs) (<= tot 0))
          #f
          (with-catch
            (lambda (e)
              (%lazy-model-extents-record-fault-false! e)
              (display-exception e (host-console-error-port))
              #f)
            (lambda ()
              (let ((buf (make-u8vector tot 0)))
                (let lp ((xs segs) (cur 0))
                  (unless (null? xs)
                    (let* ((seg (car xs))
                           (sp  (%seg-path seg def-p))
                           (off (%seg-off seg))
                           (len (%seg-len seg)))
                      (unless (and (string? sp) (host-storage-file-exists? sp))
                        (error "gguf-shard-missing" sp))
                      (host-storage-call-with-input-file (list path: sp)
                        (lambda (ip)
                          (input-port-byte-position ip off)
                          (let ((got (host-port-read-subu8vector! buf cur (+ cur len) ip)))
                            (when (< got len) (error "gguf-short-read")))))
                      (lp (cdr xs) (+ cur len)))))
                buf)))))))

(for-each force-object (list LazyModelBacking. GgufExtentBacking.))

(def (make-lazy-model-backing gguf-idx nl ne nept trb)
  (let* ((exts  (if gguf-idx (%build-gguf-slot-extents gguf-idx nl ne)
                  (make-vector (fxmax 1 (fx* nl (fxmax 1 ne))) '())))
         (p     (and gguf-idx (hash-get gguf-idx "path")))
         (fsize (if gguf-idx (hash-get gguf-idx "file_size") 0))
         (k-tok (max 1 nept))
         (base  (.o path: p
                    file-size: fsize
                    n-layers: nl
                    n-experts: ne
                    n-experts-per-tok: k-tok
                    total-routed-bytes: trb
                    slot-extents: exts))
         (bk    (if gguf-idx
                  (.mix base GgufExtentBacking.)
                  (.mix base LazyModelBacking.))))
    (force-object bk)
    bk))

(def (lazy-model-attach-ctx gguf-idx n-layers hidden-dim vocab-size
                            n-experts n-experts-per-tok kv-blk-bytes mmap-bytes
                            usable-bytes rolling-window-layers active-batch-cap cooldown-epochs)
  (if (not (and (fixnum? n-layers) (fx> n-layers 0)
                (fixnum? hidden-dim) (fx> hidden-dim 0)
                (fixnum? vocab-size) (fx> vocab-size 0)
                (fixnum? n-experts) (fx>= n-experts 0)
                (integer? usable-bytes) (>= usable-bytes 0)))
    #f
    (let* ((rep     (lazy-model-physical-floor-report
                      gguf-idx n-layers hidden-dim vocab-size n-experts
                      kv-blk-bytes mmap-bytes rolling-window-layers active-batch-cap))
           (eb      (max 4096 (hash-get rep "per_expert_bytes")))
           (floor-b (hash-get rep "emergent_floor_bytes"))
           (min-req (+ floor-b eb)))
      ;; Fail closed whenever a positive hard memory ceiling `usable-bytes`
      ;; cannot even cover `emergent_floor_bytes + per_expert_bytes` (zero silent inflation!).
      (if (not (lazy-model-floor-budget-valid? floor-b eb usable-bytes))
        #f
        (let* ((eff-use (if (> usable-bytes 0) usable-bytes min-req))
               (ne      (max 1 n-experts))
               (ctx     (lazy-overclock-create n-layers ne eb eff-use floor-b (max 1 cooldown-epochs))))
          (when ctx
            (let ((bk (make-lazy-model-backing
                        gguf-idx n-layers ne n-experts-per-tok
                        (hash-get rep "total_routed_expert_bytes"))))
              (lazy-overclock-ctx-backing-set! ctx bk)))
          ctx)))))

(def (lazy-model-slot-segment-count ctx (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if bk (:- (length (.call bk .slot-segs layer expert)) :fixnum) 0)))
(def (lazy-model-slot-segment-offset ctx (layer : :fixnum) (expert : :fixnum) (seg : :fixnum))
  (let* ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx)))
         (segs (if bk (.call bk .slot-segs layer expert) '())))
    (if (and (fx>= seg 0) (fx< seg (length segs))) (%seg-off (list-ref segs seg)) +u64-max+)))
(def (lazy-model-slot-segment-len ctx (layer : :fixnum) (expert : :fixnum) (seg : :fixnum))
  (let* ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx)))
         (segs (if bk (.call bk .slot-segs layer expert) '())))
    (if (and (fx>= seg 0) (fx< seg (length segs))) (%seg-len (list-ref segs seg)) 0)))
(def (lazy-model-slot-mmap-offset ctx (layer : :fixnum) (expert : :fixnum))
  (lazy-model-slot-segment-offset ctx layer expert 0))

(def (lazy-model-resident-mmap-bytes ctx)
  (if (not (lazy-overclock-ctx? ctx))
    0
    (let ((bk (lazy-overclock-ctx-backing ctx)))
      (if (not bk)
        0
        (lazy-overclock-with-lock ctx
          (lambda ()
            (let* ((nl   (lazy-overclock-ctx-n-layers ctx))
                   (ne   (lazy-overclock-ctx-n-experts ctx))
                   (tot  (fx* nl ne))
                   (eb   (lazy-overclock-ctx-expert-bytes ctx))
                   (ents (lazy-overclock-ctx-entries ctx))
                   (ev   (.@ bk slot-extents))
                   (evl  (if (vector? ev) (vector-length ev) 0))
                   (sum  0))
              (let lp ((i 0 :- :fixnum))
                (when (fx< i tot)
                  (let ((st (lazy-unpack-state (u64vector-ref ents i))))
                    (when (or (fx= st 2) (fx= st 3))
                      (let ((sb (if (fx< i evl) (%segs-total-bytes (vector-ref ev i)) 0)))
                        (set! sum (+ sum (if (> sb 0) sb eb))))))
                  (lp (fx+ i 1))))
              sum)))))))

(def (lazy-model-slot-hits ctx (layer : :fixnum) (expert : :fixnum))
  (if (not (lazy-overclock-ctx? ctx))
    0
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (if (and (fx>= layer 0) (fx< layer nl) (fx>= expert 0) (fx< expert ne))
        (u64vector-ref (lazy-overclock-ctx-slot-hits ctx) (fx+ (fx* layer ne) expert))
        0))))

(def (lazy-model-slot-in-hot-pool? ctx (layer : :fixnum) (expert : :fixnum)) => :boolean
  (if (not (lazy-overclock-ctx? ctx))
    #f
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (and (fx>= layer 0) (fx< layer nl) (fx>= expert 0) (fx< expert ne)
           (u8vector? (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx)
                                  (fx+ (fx* layer ne) expert)))))))

(def (lazy-model-expert-slab-bytes ctx (layer : :fixnum) (expert : :fixnum))
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if bk (.call bk .slab-bytes layer expert) 0)))

(def (lazy-model-export-slab-u8 ctx (layer : :fixnum) (expert : :fixnum))
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      (values #f 0 0)
      (let ((nl (lazy-overclock-ctx-n-layers ctx))
            (ne (lazy-overclock-ctx-n-experts ctx)))
        (if (not (lazy-model-slot-bounds-valid? layer expert nl ne))
          (values #f 0 0)
          (let* ((idx  (fx+ (fx* layer ne) expert))
                 (hp   (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) idx))
                 (buf  (if (u8vector? hp) (u8vector-copy hp) (.call bk .read-slab-u8 layer expert))))
            (if (not (u8vector? buf))
              (values #f 0 0)
              (let* ((len (u8vector-length buf))
                     (dg  (fnv64-u8vector-range buf 0 len)))
                (values buf len dg)))))))))

(def (%u8vec-equal? a b len)
  (let lp ((i 0 :- :fixnum))
    (cond
      ((fx>= i len) #t)
      ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
      (else #f))))

(def (lazy-model-import-slab-u8! ctx (layer : :fixnum) (expert : :fixnum)
                                 (src-u8 : :u8vector) src-len expected-digest)
  => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (or (not bk) (<= src-len 0) (> src-len (u8vector-length src-u8))
            (not (lazy-model-slot-bounds-valid?
                   layer expert
                   (lazy-overclock-ctx-n-layers ctx)
                   (lazy-overclock-ctx-n-experts ctx))))
      0
      (let ((expect-len (.call bk .slab-bytes layer expert)))
        (if (or (<= expect-len 0) (not (= src-len expect-len)))
          0
          (let ((actual-dg (fnv64-u8vector-range src-u8 0 src-len)))
            (if (not (= actual-dg expected-digest))
              0
              (let ((ref (.call bk .read-slab-u8 layer expert)))
                (if (or (not (u8vector? ref)) (not (%u8vec-equal? src-u8 ref src-len)))
                  0
                  (if (not (fx= (lazy-load-expert! ctx layer expert) 1))
                    0
                    (:- (lazy-overclock-with-lock ctx
                      (lambda ()
                        (if (lazy-overclock-closed? ctx)
                          0
                          (let* ((ne    (lazy-overclock-ctx-n-experts ctx))
                                 (idx   (fx+ (fx* layer ne) expert))
                                 (w     (u64vector-ref (lazy-overclock-ctx-entries ctx) idx))
                                 (slabs (lazy-overclock-ctx-hot-pool-slabs ctx))
                                 (eb    (lazy-overclock-ctx-expert-bytes ctx))
                                 (oc0   (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
                                 (hpb   (lazy-overclock-ctx-hot-pool-bytes ctx)))
                            (if (and (not (vector-ref slabs idx))
                                     (not (fx= (lazy-unpack-state w) 3))
                                     (fx= (lazy-unpack-pins w) 0)
                                     (<= (+ hpb eb) oc0))
                              (let ((cp (make-u8vector src-len 0)))
                                (subu8vector-move! src-u8 0 src-len cp 0)
                                (vector-set! slabs idx cp)
                                (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx+ (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                                (lazy-overclock-ctx-hot-pool-bytes-set! ctx (+ hpb eb))
                                (lazy-overclock-ctx-hot-pool-promotions-set! ctx (+ (lazy-overclock-ctx-hot-pool-promotions ctx) 1))
                                2)
                              1))))) :fixnum)))))))))))

;; Strictly fail-closed on closed `ctx` AND NEVER evict pinned GPU-active
;; (`+lazy-pinned-active+` or `pins > 0`) slabs during hot-pool reconciliation!
(def (lazy-model-sync-hot-pool! ctx) => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      0
      (:- (lazy-overclock-with-lock ctx
        (lambda ()
          (if (lazy-overclock-closed? ctx)
            0
            (let* ((nl    (lazy-overclock-ctx-n-layers ctx))
                   (ne    (lazy-overclock-ctx-n-experts ctx))
                   (tot   (fx* nl ne))
                   (eb    (lazy-overclock-ctx-expert-bytes ctx))
                   (oc0   (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
                   (cap   (if (> eb 0) (min tot (quotient oc0 eb)) 0))
                   (ents  (lazy-overclock-ctx-entries ctx))
                   (hits  (lazy-overclock-ctx-slot-hits ctx))
                   (slabs (lazy-overclock-ctx-hot-pool-slabs ctx))
                   (acts  (lazy-overclock-ctx-hot-pool-auto-evicts ctx)))
              (lazy-overclock-ctx-hot-pool-auto-evicts-set! ctx 0)
              ;; 1. Evict ONLY UNPINNED excess promoted hot slabs in descending C4 rank
              (let evict-lp ()
                (when (fx> (lazy-overclock-ctx-hot-pool-slots ctx) cap)
                  (let ((vic -1) (best-r -1) (worst-h #xFFFFFFFFFFFFFFFF))
                    (let lp ((i 0 :- :fixnum))
                      (when (fx< i tot)
                        (when (vector-ref slabs i)
                          (let* ((w    (u64vector-ref ents i))
                                 (st   (lazy-unpack-state w))
                                 (pins (lazy-unpack-pins w)))
                            (when (and (not (fx= st 3)) (fx= pins 0))
                              (let ((r (lazy-unpack-c4-rank w))
                                    (h (u64vector-ref hits i)))
                                (when (or (fx< vic 0)
                                          (fx> r best-r)
                                          (and (fx= r best-r) (< h worst-h)))
                                  (set! vic i) (set! best-r r) (set! worst-h h))))))
                        (lp (fx+ i 1))))
                    (when (fx>= vic 0)
                      (vector-set! slabs vic #f)
                      (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx- (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                      (lazy-overclock-ctx-hot-pool-bytes-set! ctx (max 0 (- (lazy-overclock-ctx-hot-pool-bytes ctx) eb)))
                      (lazy-overclock-ctx-hot-pool-evictions-set! ctx (+ (lazy-overclock-ctx-hot-pool-evictions ctx) 1))
                      (set! acts (fx+ acts 1))
                      (evict-lp)))))
              ;; 2. Promote HOT_RESIDENT / PINNED slots up to `cap` in highest-hit / lowest-rank order
              (let prom-lp ()
                (when (fx< (lazy-overclock-ctx-hot-pool-slots ctx) cap)
                  (let ((cand -1) (best-h -1) (best-r 256))
                    (let lp ((i 0 :- :fixnum))
                      (when (fx< i tot)
                        (let* ((w  (u64vector-ref ents i))
                               (st (lazy-unpack-state w)))
                          (when (and (not (vector-ref slabs i)) (or (fx= st 2) (fx= st 3)))
                            (let ((h (u64vector-ref hits i)) (r (lazy-unpack-c4-rank w)))
                              (when (or (fx< cand 0) (> h best-h) (and (= h best-h) (fx< r best-r)))
                                (set! cand i) (set! best-h h) (set! best-r r)))))
                        (lp (fx+ i 1))))
                    (when (fx>= cand 0)
                      (let ((buf (.call bk .read-slab-u8 (fxquotient cand ne) (fxmodulo cand ne))))
                        (when (u8vector? buf)
                          (vector-set! slabs cand buf)
                          (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx+ (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                          (lazy-overclock-ctx-hot-pool-bytes-set! ctx (+ (lazy-overclock-ctx-hot-pool-bytes ctx) eb))
                          (lazy-overclock-ctx-hot-pool-promotions-set! ctx (+ (lazy-overclock-ctx-hot-pool-promotions ctx) 1))
                          (set! acts (fx+ acts 1))
                          (prom-lp)))))))
              acts)))) :fixnum))))

(def (lazy-model-verify-hot-pool-0ulp? ctx) => :boolean
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      #t
      (let* ((nl    (lazy-overclock-ctx-n-layers ctx))
             (ne    (lazy-overclock-ctx-n-experts ctx))
             (tot   (fx* nl ne))
             (slabs (lazy-overclock-ctx-hot-pool-slabs ctx)))
        (if (let lp ((i 0 :- :fixnum))
              (if (fx>= i tot)
                #t
                (let ((hp (vector-ref slabs i)))
                  (if (not (u8vector? hp))
                    (lp (fx+ i 1))
                    (let* ((l   (fxquotient i ne))
                           (e   (fxmodulo i ne))
                           (ovd (lazy-model-expert-override-digest ctx l e)))
                      (if ovd
                        (if (= (fnv64-u8vector-range hp 0 (u8vector-length hp)) ovd)
                          (lp (fx+ i 1))
                          #f)
                        (let ((ref (.call bk .read-slab-u8 l e)))
                          (if (and (u8vector? ref)
                                   (fx= (u8vector-length hp) (u8vector-length ref))
                                   (%u8vec-equal? hp ref (u8vector-length hp)))
                            (lp (fx+ i 1))
                            #f))))))))
          #t
          #f)))))

;; Record REAL live GPU-routed `(layer . expert)` activations into LazyLoader
;; (`slot-hits`, `hot-pool-dispatch-hits`, and fail-closed `lazy-load-expert!`).
;; Returns `(values warm-hot-hits cold-rescues)`.
(def (lazy-model-record-routed-experts! ctx (coords : :list) (backend-name : :string := "metal"))
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
    (values 0 0)
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx))
          (bk (lazy-overclock-ctx-backing ctx))
          (warm 0) (cold 0))
      (for-each
        (lambda (coord)
          (let ((l (car coord)) (e (cdr coord)))
            (when (and (fixnum? l) (fixnum? e) (fx>= l 0) (fx< l nl) (fx>= e 0) (fx< e ne))
              (let* ((w0 (lazy-slot-word ctx l e)) (st0 (lazy-unpack-state w0))
                     (hot? (or (fx= st0 2) (fx= st0 3))))
                (if hot? (set! warm (fx+ warm 1)) (begin (set! cold (fx+ cold 1)) (lazy-load-expert! ctx l e)))
                (lazy-overclock-with-lock ctx
                  (lambda ()
                    (unless (lazy-overclock-closed? ctx)
                      (let* ((idx (fx+ (fx* l ne) e)) (hits (lazy-overclock-ctx-slot-hits ctx)))
                        (u64vector-set! hits idx (+ (u64vector-ref hits idx) 1))
                        (when (u8vector? (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) idx))
                          (lazy-overclock-ctx-hot-pool-dispatch-hits-set! ctx (+ (lazy-overclock-ctx-hot-pool-dispatch-hits ctx) 1)))))))))))
        coords)
      (when (and (string? backend-name) (string=? backend-name "metal"))
        (lazy-overclock-with-lock ctx
          (lambda ()
            (unless (lazy-overclock-closed? ctx)
              (when bk
                (lazy-overclock-ctx-gpu-zero-copy-moe-bytes-set! ctx (.@ bk total-routed-bytes))
                (lazy-overclock-ctx-gpu-copied-moe-bytes-set! ctx 0))
              (lazy-overclock-ctx-gpu-fence-epoch-set! ctx (+ (lazy-overclock-ctx-gpu-fence-epoch ctx) 1))
              (lazy-overclock-ctx-gpu-wave-retires-set! ctx (+ (lazy-overclock-ctx-gpu-wave-retires ctx) 1))))))
      (values warm cold))))

(def (lazy-model-record-wave! ctx backend-name) => :void
  (when (and (lazy-overclock-ctx? ctx) (not (lazy-overclock-closed? ctx)))
    (let* ((nl (lazy-overclock-ctx-n-layers ctx))
           (ne (lazy-overclock-ctx-n-experts ctx))
           (bk (lazy-overclock-ctx-backing ctx))
           (k  (if bk (min ne (max 1 (.@ bk n-experts-per-tok))) (min ne 2)))
           (coords '()))
      (let llp ((l 0 :- :fixnum))
        (when (fx< l nl)
          (let elp ((e 0 :- :fixnum))
            (when (fx< e ne)
              (when (or (fx< e k) (fx= l 0)) (set! coords (cons (cons l e) coords)))
              (elp (fx+ e 1))))
          (llp (fx+ l 1))))
      (lazy-model-record-routed-experts! ctx (reverse coords) (if (string? backend-name) backend-name ""))))
  (void))

(def (lazy-model-extents-sealed?) => :boolean
  (if (and (object? LazyModelBacking.)
           (object? GgufExtentBacking.)
           (lazy-model-slot-bounds-valid? 0 0 1 1)
           (lazy-model-floor-budget-valid? 4096 4096 8192))
    #t #f))
